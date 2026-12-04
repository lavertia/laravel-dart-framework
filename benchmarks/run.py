#!/usr/bin/env python3
"""Reproducible loopback microbenchmarks. Python standard library only.
CPU/RSS measurements require Linux /proc and are null on other platforms.
These transport baselines do not establish full-framework performance parity.
"""
import argparse
import datetime
import json
import hashlib
import os
from pathlib import Path
import platform
import signal
import subprocess
import time
import urllib.request

ROOT = Path(__file__).resolve().parents[1]


def command_version(command):
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, timeout=20)
    return (result.stdout or result.stderr).strip().splitlines()[0]


def process_sample(group):
    if not Path('/proc/self/stat').exists():
        return None
    ticks = os.sysconf('SC_CLK_TCK')
    cpu, rss = {}, 0
    for path in Path('/proc').glob('[0-9]*/stat'):
        try:
            text = path.read_text()
            pid = int(path.parent.name)
            fields = text[text.rindex(')') + 2:].split()
            if int(fields[2]) != group:
                continue
            cpu[pid] = (int(fields[11]) + int(fields[12])) / ticks
            rss += int(fields[21]) * os.sysconf('SC_PAGE_SIZE')
        except (OSError, ValueError, IndexError):
            continue
    return cpu, rss


def wait_ready(process, port):
    for _ in range(150):
        if process.poll() is not None:
            raise RuntimeError('Reference server exited during startup; inspect result log.')
        try:
            with urllib.request.urlopen(f'http://127.0.0.1:{port}/up', timeout=.2) as response:
                if json.load(response) == {'status': 'ok'}:
                    return
        except (OSError, ValueError):
            pass
        time.sleep(.1)
    raise RuntimeError('Reference server did not become ready.')


def run_cell(process, port, endpoint, count, concurrency):
    # Verify semantic output before starting the timed workload.
    with urllib.request.urlopen(f'http://127.0.0.1:{port}/{endpoint}', timeout=5) as response:
        expected = {'message': 'Hello, world!', 'items': [1, 2, 3]} if endpoint == 'json' else {'primes': 2262}
        if json.load(response) != expected:
            raise RuntimeError('Mismatched reference response.')
    before = process_sample(process.pid)
    observed = dict(before[0]) if before else {}
    peak_rss = before[1] if before else None
    start = time.monotonic()
    load = subprocess.Popen([str(ROOT / 'build/benchmark-client'), f'http://127.0.0.1:{port}/{endpoint}', str(count), str(concurrency)], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    try:
        deadline = start + max(120, count / 10)
        while load.poll() is None:
            if time.monotonic() > deadline:
                raise RuntimeError('Load-generator deadline exceeded.')
            sample = process_sample(process.pid)
            if sample:
                for pid, value in sample[0].items():
                    observed[pid] = max(observed.get(pid, 0), value)
                peak_rss = max(peak_rss or 0, sample[1])
            time.sleep(.02)
        stdout, stderr = load.communicate(timeout=5)
        final_sample = process_sample(process.pid)
        if final_sample:
            for pid, value in final_sample[0].items():
                observed[pid] = max(observed.get(pid, 0), value)
            peak_rss = max(peak_rss or 0, final_sample[1])
        elapsed = time.monotonic() - start
        if load.returncode != 0:
            raise RuntimeError(f'Load generator failed ({load.returncode}): {stderr[:300]} {stdout[:500]}')
        result = json.loads(stdout)
        cpu = sum(value - before[0].get(pid, 0) for pid, value in observed.items()) if before else None
        result.update(endpoint=endpoint, server_cpu_seconds=cpu,
                      server_cpu_percent_one_core=100 * cpu / elapsed if cpu is not None else None,
                      server_cpu_percent_machine=100 * cpu / elapsed / (os.cpu_count() or 1) if cpu is not None else None,
                      server_sampled_peak_rss_bytes=peak_rss, resource_window_seconds=elapsed,
                      resource_window_includes='50 warmup requests, load-generator startup and measured requests')
        if result['errors']:
            raise RuntimeError('Nonzero HTTP errors.')
        return result
    finally:
        if load.poll() is None:
            load.kill()
            load.wait(timeout=5)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--requests', type=int, default=5000)
    parser.add_argument('--concurrency', default='8,32')
    parser.add_argument('--repeats', type=int, default=3)
    parser.add_argument('--output', default='benchmarks/results/comparison.json')
    parser.add_argument('--php', default='php')
    parser.add_argument('--port', type=int, default=18090)
    args = parser.parse_args()
    concurrency = [int(value) for value in args.concurrency.split(',')]
    if not 1 <= args.requests <= 100000 or not 1 <= args.repeats <= 10 or any(c < 1 or c > min(256, args.requests) for c in concurrency):
        parser.error('Invalid bounded benchmark settings.')
    variants = [
        ('dart-1', [str(ROOT / 'build/benchmark-server/bundle/bin/benchmark_server')], {'HTTP_WORKERS': '1'}, 'Dart AOT framework, one worker isolate'),
        ('dart-2', [str(ROOT / 'build/benchmark-server/bundle/bin/benchmark_server')], {'HTTP_WORKERS': '2'}, 'Dart AOT framework, two shared-listener worker isolates'),
        ('go-2', [str(ROOT / 'build/benchmark-go')], {'HTTP_WORKERS': '2'}, 'Go net/http, GOMAXPROCS=2'),
        ('rust-2', [str(ROOT / 'benchmarks/rust/target/release/laravel-dart-benchmark-reference')], {'HTTP_WORKERS': '2'}, 'Rust Axum, Tokio worker_threads=2'),
        ('php-dev-2', [args.php, '-n', '-S', f'127.0.0.1:{args.port}', str(ROOT / 'benchmarks/php/server.php')], {'PHP_CLI_SERVER_WORKERS': '2'}, 'PHP development HTTP server; 2 configured fork workers plus master; no Laravel or Octane'),
    ]
    out = ROOT / args.output
    out.parent.mkdir(parents=True, exist_ok=True)
    report = {
        'timestamp_utc': datetime.datetime.now(datetime.timezone.utc).isoformat(),
        'platform': platform.platform(), 'logical_processors': os.cpu_count(),
        'source_commit': command_version(['git', 'rev-parse', 'HEAD']),
        'source_worktree_dirty': bool(subprocess.run(['git', 'status', '--porcelain'], cwd=ROOT, capture_output=True, text=True, check=True).stdout.strip()),
        'source_files_sha256': {
            str(path.relative_to(ROOT)): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in sorted([ROOT / 'bin/benchmark_server.dart', ROOT / 'tool/benchmark.dart', * (ROOT / 'lib').rglob('*.dart'), ROOT / 'benchmarks/run.py', ROOT / 'benchmarks/go/main.go', ROOT / 'benchmarks/php/server.php', ROOT / 'benchmarks/rust/src/main.rs', ROOT / 'benchmarks/rust/Cargo.lock'])
        },
        'versions': {'dart': command_version(['dart', '--version']), 'go': command_version(['go', 'version']),
                     'rust': command_version(['rustc', '--version']), 'php': command_version([args.php, '-n', '-v'])},
        'method': {'requests': args.requests, 'concurrency': concurrency, 'repeats': args.repeats, 'warmup_per_cell': 50,
                   'connection_policy': 'HTTP/1.1; client requests keepalive; PHP development server may close connections',
                   'resource_measurement': '/proc process-group CPU and sampled aggregate resident memory, not proportional set size',
                   'limits': ['Same-host client competes with servers for CPU; no isolated CPUs.',
                              'Transport and fixed CPU microbenchmarks only, not SQL/TLS/auth/app workloads.',
                              'PHP development server is not a production PHP/Laravel benchmark.',
                              'Worker/concurrency models and response middleware differ; do not infer language superiority.',
                              'Closed-loop request-count load; no coordinated-omission correction.',
                              'CPU/RSS unavailable on macOS; null does not mean zero.']},
        'results': [],
    }
    try:
        for name, command, extra, model in variants:
            env = {**os.environ, 'PORT': str(args.port), **extra}
            log_path = out.parent / f'{name}.log'
            with log_path.open('w') as log:
                process = subprocess.Popen(command, cwd=ROOT, env=env, stdout=log, stderr=log, start_new_session=True)
                try:
                    wait_ready(process, args.port)
                    for endpoint in ['json', 'cpu']:
                        for c in concurrency:
                            for repeat in range(args.repeats):
                                result = run_cell(process, args.port, endpoint, args.requests, c)
                                result.update(variant=name, server_model=model, repeat=repeat + 1)
                                report['results'].append(result)
                                print(f"{name} /{endpoint} c={c} r={repeat+1}: {result['successful_requests_per_second']:.1f} req/s", flush=True)
                                out.write_text(json.dumps(report, indent=2) + '\n')
                finally:
                    try:
                        os.killpg(process.pid, signal.SIGTERM)
                    except ProcessLookupError:
                        pass
                    try:
                        process.wait(timeout=35)
                    except subprocess.TimeoutExpired:
                        os.killpg(process.pid, signal.SIGKILL)
                        process.wait(timeout=5)
                    # PHP forks can outlive their master; always reap the group.
                    try:
                        os.killpg(process.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
        report['status'] = 'complete'
    except Exception as error:
        report['status'] = 'failed'
        report['error'] = str(error)
        raise
    finally:
        out.write_text(json.dumps(report, indent=2) + '\n')


if __name__ == '__main__':
    main()
