import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:laravel_dart_framework/laravel.dart';

Application _application() => Application.configure(
  routes: (router) {
    router.get(
      '/up',
      (_) => Response.json({'worker': Isolate.current.debugName}),
    );
    router.get('/slow', (_) async {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      return Response.text('drained');
    });
    router.get('/crash', (_) {
      Timer.run(() => throw StateError('intentional smoke failure'));
      return Response.text('crashing');
    });
  },
);

void _check(bool condition, String message) {
  if (!condition) throw StateError(message);
}

Future<String> _get(int port, String path) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(
      Uri.parse('http://127.0.0.1:$port$path'),
    );
    final response = await request.close();
    _check(response.statusCode == 200, 'Unexpected HTTP status.');
    return await utf8.decoder.bind(response).join();
  } finally {
    client.close(force: true);
  }
}

Future<({Process process, int port, int metrics})> _child() async {
  final executable = Platform.resolvedExecutable;
  final isDart =
      executable.endsWith('/dart') || executable.endsWith('\\dart.exe');
  final process = await Process.start(executable, [
    if (isDart) ...['run', Platform.script.toFilePath()],
    '--serve',
  ]);
  final ready = Completer<Map<String, dynamic>>();
  process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(
    (line) {
      if (line.startsWith('{') && !ready.isCompleted) {
        ready.complete(jsonDecode(line) as Map<String, dynamic>);
      }
    },
  );
  unawaited(process.stderr.drain<void>());
  final address = await ready.future.timeout(
    const Duration(seconds: 20),
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      throw TimeoutException('Child failed to become ready.');
    },
  );
  return (
    process: process,
    port: address['port'] as int,
    metrics: address['metrics'] as int,
  );
}

Future<void> main(List<String> arguments) async {
  if (arguments.contains('--serve')) {
    final server = await ServerSupervisor.start(
      factory: _application,
      config: SupervisorConfig(
        port: 0,
        workers: 2,
        shutdownTimeout: const Duration(seconds: 2),
      ),
      metrics: MetricsConfig(port: 0),
    );
    stdout.writeln(
      jsonEncode({'port': server.port, 'metrics': server.metricsPort}),
    );
    exit(await server.runUntilSignal());
  }
  final server = await ServerSupervisor.start(
    factory: _application,
    config: SupervisorConfig(port: 0, workers: 2),
    metrics: MetricsConfig(port: 0),
  );
  try {
    final results = await Future.wait(
      List.generate(40, (_) => _get(server.port, '/up')),
    );
    final workers = results
        .map((body) => (jsonDecode(body) as Map)['worker'])
        .toSet();
    _check(workers.length == 2, 'Both workers must accept requests.');
    final metrics = await _get(server.metricsPort!, '/metrics');
    _check(
      metrics.contains('laravel_dart_http_requests_total 40'),
      'Aggregate metrics mismatch.',
    );
  } finally {
    await server.shutdown();
  }
  _check(await server.done == 0, 'Unclean normal shutdown.');

  if (!Platform.isWindows) {
    final child = await _child();
    try {
      final response = _get(child.port, '/slow');
      var active = false;
      for (var i = 0; i < 100; i++) {
        final metrics = await _get(child.metrics, '/metrics');
        if (metrics.contains('laravel_dart_http_requests_active 1')) {
          active = true;
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      _check(active, 'Missing active request before SIGTERM.');
      _check(
        child.process.kill(ProcessSignal.sigterm),
        'Could not send SIGTERM.',
      );
      _check(
        await response == 'drained',
        'SIGTERM interrupted accepted request.',
      );
      _check(
        await child.process.exitCode.timeout(const Duration(seconds: 5)) == 0,
        'SIGTERM shutdown failed.',
      );
    } finally {
      child.process.kill(ProcessSignal.sigkill);
    }

    final crashChild = await _child();
    try {
      try {
        await _get(crashChild.port, '/crash');
      } catch (_) {}
      _check(
        await crashChild.process.exitCode.timeout(const Duration(seconds: 5)) ==
            1,
        'Worker failure must terminate the process with nonzero status.',
      );
    } finally {
      crashChild.process.kill(ProcessSignal.sigkill);
    }
  }
  stdout.writeln(
    'Runtime smoke passed: two workers, aggregate metrics, graceful SIGTERM, fail-fast crash.',
  );
}
