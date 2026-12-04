# Comparative benchmark lab

These are reproducible HTTP/JSON and fixed CPU **microbenchmarks**, not a claim of production capacity or Laravel/PHP parity. They run the Dart framework in native AOT with one and two HTTP isolates, Go `net/http` with GOMAXPROCS=2, Rust Axum/Tokio with two runtime threads, and PHP's development HTTP server with two configured fork workers plus its master. The PHP reference does **not** load Laravel, PHP-FPM, Octane or RoadRunner.

All implementations return the same decoded `/json` object and count primes through 20,000 at `/cpu` (2262). The harness checks those outputs first. It records 50 warmups per cell, request count, concurrency, repetitions, successful requests/s, p50/p95/p99 and errors. Variants execute sequentially with the same client. CPU and RSS are sampled from the server's process group on Linux; they are null on macOS. The Dart load generator's RSS is separately labelled.

## Reproduce on macOS or Linux

Install Dart >=3.13 (tested 3.14.2), Go, Rust and PHP. On a Mac with Homebrew:

```bash
brew install dart go rust php python
```

From the framework checkout:

```bash
dart pub get --enforce-lockfile
dart build cli --target=bin/benchmark_server.dart --output=build/benchmark-server
dart compile exe tool/benchmark.dart -o build/benchmark-client
go build -o build/benchmark-go benchmarks/go/main.go
cargo build --release --locked --manifest-path benchmarks/rust/Cargo.toml
python3 benchmarks/run.py --requests 5000 --concurrency 8,32 --repeats 3
```

For the small CI verification workload:

```bash
python3 benchmarks/run.py --requests 300 --concurrency 8 --repeats 1
```

JSON and per-server logs go to `benchmarks/results/`. `--output` chooses another report, `--port` changes the loopback listener, and `--php` chooses the PHP executable. Rust dependencies are fixed by the committed Cargo.lock. Record the Git revision and whether the working tree is dirty; never publish unreviewed changes as the release's measured results.

## Read the result correctly

- `requests_per_second` counts all attempted requests; `successful_requests_per_second` excludes failures. Any nonzero errors fail the harness.
- CPU percentages use one core as100%; a multi-threaded server may exceed100%. The machine percentage divides by logical CPU count.
- The resource window includes client startup and warmup as well as measurement. It differs from the load generator's timed request window.
- RSS sums per-process resident pages and may double count shared pages; it is not proportional set size.20ms sampling can miss short peaks.
- Client and server share a host and CPU; fixed-count closed-loop load can conceal queueing under open-loop overload (coordinated omission).
- Middleware, connection reuse, process models and concurrency differ. PHP's development server may close connections and is not a production baseline. Results cannot establish a universal faster language/framework.
- This excludes databases, auth hashing, queues, network TLS, production traffic, and long-duration stability. Repeat with the real application behind its actual proxy before sizing a deployment.

The `benchmarks` CI job uploads raw reports. The main correctness workflow remains the gate for framework API behavior.
