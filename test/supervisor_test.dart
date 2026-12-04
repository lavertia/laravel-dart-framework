import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:laravel_dart_framework/laravel.dart';
import 'package:test/test.dart';

Application _workerApp() => Application.configure(
  routes: (router) {
    router.get(
      '/up',
      (_) => Response.json({'worker': Isolate.current.debugName}),
    );
    router.get('/slow', (_) async {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      return Response.text('finished');
    });
    router.get('/crash', (_) {
      Timer.run(() => throw StateError('deliberate worker failure'));
      return Response.text('crashing');
    });
    router.get('/stall', (_) {
      Timer(const Duration(milliseconds: 50), () {
        final timer = Stopwatch()..start();
        while (timer.elapsed < const Duration(seconds: 4)) {
          // Deliberately block this worker's event loop for readiness regression.
        }
      });
      return Response.text('stall scheduled');
    });
    router.get('/never', (_) async {
      await Completer<void>().future;
      return Response.text('unreachable');
    });
  },
);

Application _brokenApp() => throw StateError('deliberate startup failure');

Application _secondWorkerFails() {
  if (Isolate.current.debugName == 'laravel-http-1') {
    throw StateError('second worker startup failed');
  }
  return _workerApp();
}

Future<Application> _slowStartup() async {
  await Future<void>.delayed(const Duration(seconds: 5));
  return _workerApp();
}

final class _DrainProvider extends ServiceProvider {
  _DrainProvider(this.events);
  final List<String> events;
  @override
  void shutdown(Application app) {
    events.add('provider stopped');
  }
}

Future<({int status, String body})> _get(
  int port,
  String path, {
  String? token,
}) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(
      Uri.parse('http://127.0.0.1:$port$path'),
    );
    request.persistentConnection = false;
    if (token != null) request.headers.set('authorization', 'Bearer $token');
    final response = await request.close();
    return (
      status: response.statusCode,
      body: await utf8.decoder.bind(response).join(),
    );
  } finally {
    client.close(force: true);
  }
}

Future<void> _active(ServerSupervisor supervisor) async {
  for (var i = 0; i < 100; i++) {
    if ((await supervisor.snapshot())['active'] == 1) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('Expected an active request.');
}

void main() {
  test('runtime config rejects unsafe admin binds and unbounded workers', () {
    expect(() => SupervisorConfig(workers: 0), throwsArgumentError);
    expect(() => SupervisorConfig(workers: 65), throwsArgumentError);
    expect(() => SupervisorConfig(host: 'example.com'), throwsArgumentError);
    expect(() => MetricsConfig(host: '0.0.0.0'), throwsArgumentError);
    expect(() => MetricsConfig(host: '::'), throwsArgumentError);
    expect(() => MetricsConfig(bearerToken: 'short'), throwsArgumentError);
    expect(MetricsConfig(host: '::1').host, '::1');
  });

  test(
    'two isolates share one listener; aggregate authenticated metrics',
    () async {
      final token = List.filled(40, 'x').join();
      final supervisor = await ServerSupervisor.start(
        factory: _workerApp,
        config: SupervisorConfig(port: 0, workers: 2),
        metrics: MetricsConfig(port: 0, bearerToken: token),
      );
      addTearDown(supervisor.shutdown);
      expect(supervisor.isReady, isTrue);
      final replies = await Future.wait(
        List.generate(40, (_) => _get(supervisor.port, '/up')),
      );
      expect(replies.every((reply) => reply.status == 200), isTrue);
      expect(
        replies
            .map((reply) => (jsonDecode(reply.body) as Map)['worker'])
            .toSet()
            .length,
        2,
      );
      final snapshot = await supervisor.snapshot();
      expect(snapshot['requests'], 40);
      expect(snapshot['workers_ready'], 2);
      expect(snapshot['active'], 0);
      expect((await _get(supervisor.metricsPort!, '/metrics')).status, 401);
      expect(
        (await _get(supervisor.metricsPort!, '/ready', token: token)).status,
        200,
      );
      final metrics = await _get(
        supervisor.metricsPort!,
        '/metrics',
        token: token,
      );
      expect(metrics.status, 200);
      expect(metrics.body, contains('laravel_dart_http_requests_total 40'));
      expect(
        metrics.body,
        contains(
          'laravel_dart_http_request_duration_seconds_bucket{le="+Inf"} 40',
        ),
      );
      expect(metrics.body, isNot(contains('/up')));
    },
  );

  test(
    'graceful drain completes accepted request before provider cleanup',
    () async {
      final events = <String>[];
      final entered = Completer<void>(), release = Completer<void>();
      final app = Application.configure(
        providers: [_DrainProvider(events)],
        routes: (router) {
          router.get('/hold', (_) async {
            entered.complete();
            await release.future;
            events.add('handler finished');
            return Response.text('finished');
          });
        },
      );
      final server = await app.serve(port: 0);
      final response = _get(server.port, '/hold');
      await entered.future;
      final stopping = app.shutdown(timeout: const Duration(seconds: 3));
      expect(app.isReady, isFalse);
      expect(events, isEmpty);
      release.complete();
      expect((await response).body, 'finished');
      await stopping;
      expect(events, ['handler finished', 'provider stopped']);
    },
  );

  test(
    'application deadline reports timeout without disposing under running code',
    () async {
      final events = <String>[];
      final entered = Completer<void>(), release = Completer<void>();
      final app = Application.configure(
        providers: [_DrainProvider(events)],
        routes: (router) {
          router.get('/hold', (_) async {
            entered.complete();
            await release.future;
            return Response.text('finished');
          });
        },
      );
      final server = await app.serve(port: 0);
      final response = _get(
        server.port,
        '/hold',
      ).then<void>((_) {}, onError: (Object _) {});
      await entered.future;
      await expectLater(
        app.shutdown(timeout: const Duration(milliseconds: 50)),
        throwsA(isA<TimeoutException>()),
      );
      expect(events, isEmpty);
      expect(app.isReady, isFalse);
      release.complete();
      await response;
      for (var i = 0; i < 100 && events.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(events, ['provider stopped']);
    },
  );

  test(
    'worker group drains all isolates and readiness turns false immediately',
    () async {
      final supervisor = await ServerSupervisor.start(
        factory: _workerApp,
        config: SupervisorConfig(port: 0, workers: 2),
        metrics: MetricsConfig(port: 0),
      );
      final request = _get(supervisor.port, '/slow');
      await _active(supervisor);
      final stopping = supervisor.shutdown();
      expect(supervisor.isReady, isFalse);
      expect((await _get(supervisor.metricsPort!, '/ready')).status, 503);
      expect((await request).body, 'finished');
      await stopping;
      expect(await supervisor.done, 0);
      await supervisor.shutdown();
    },
  );

  test('idle keep-alive connections do not hold shutdown open', () async {
    final app = Application.configure(
      routes: (router) {
        router.get('/up', (_) => Response.text('up'));
      },
    );
    final server = await app.serve(port: 0);
    final client = HttpClient();
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(
      Uri.parse('http://127.0.0.1:${server.port}/up'),
    );
    final response = await request.close();
    await response.drain<void>();
    await app.shutdown(timeout: const Duration(seconds: 1));
  });

  test('WebSocket shutdown closes peers before provider cleanup', () async {
    final events = <String>[];
    final app = Application.configure(
      providers: [_DrainProvider(events)],
      routes: (router) {
        router.get(
          '/ws',
          (_) => Response.websocket((socket) async {
            await socket.drain<void>();
            events.add('socket finished');
          }),
        );
      },
    );
    final server = await app.serve(port: 0);
    final socket = await WebSocket.connect('ws://127.0.0.1:${server.port}/ws');
    final closed = socket.drain<void>();
    await app.shutdown(timeout: const Duration(seconds: 2));
    await closed;
    expect(socket.closeCode, WebSocketStatus.goingAway);
    expect(events, ['socket finished', 'provider stopped']);
  });

  test(
    'startup failure and startup deadline are reported and cleaned up',
    () async {
      await expectLater(
        ServerSupervisor.start(
          factory: _brokenApp,
          config: SupervisorConfig(port: 0),
        ),
        throwsStateError,
      );
      final timer = Stopwatch()..start();
      await expectLater(
        ServerSupervisor.start(
          factory: _slowStartup,
          config: SupervisorConfig(
            port: 0,
            startupTimeout: const Duration(milliseconds: 50),
          ),
        ),
        throwsStateError,
      );
      expect(timer.elapsed, lessThan(const Duration(seconds: 3)));
    },
  );

  test(
    'spawn message rejection does not wait for a nonexistent worker',
    () async {
      final unsendable = ReceivePort();
      addTearDown(unsendable.close);
      Application invalidFactory() {
        if (unsendable.hashCode == 0) throw StateError('unreachable');
        return _workerApp();
      }

      final timer = Stopwatch()..start();
      await expectLater(
        ServerSupervisor.start(
          factory: invalidFactory,
          config: SupervisorConfig(
            port: 0,
            shutdownTimeout: const Duration(seconds: 2),
          ),
        ),
        throwsStateError,
      );
      expect(timer.elapsed, lessThan(const Duration(seconds: 1)));
    },
  );

  test('later worker startup failure closes earlier shared listener', () async {
    final reservation = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final port = reservation.port;
    await reservation.close();
    await expectLater(
      ServerSupervisor.start(
        factory: _secondWorkerFails,
        config: SupervisorConfig(port: port, workers: 2),
      ),
      throwsStateError,
    );
    final rebound = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    await rebound.close();
  });

  test(
    'unhandled worker failure shuts down the entire group with nonzero status',
    () async {
      final supervisor = await ServerSupervisor.start(
        factory: _workerApp,
        config: SupervisorConfig(port: 0, workers: 2),
      );
      try {
        await _get(supervisor.port, '/crash');
      } catch (_) {}
      expect(await supervisor.done.timeout(const Duration(seconds: 5)), 1);
      expect(supervisor.isReady, isFalse);
      await expectLater(supervisor.shutdown(), throwsStateError);
    },
  );

  test(
    'readiness detects a stalled worker while liveness remains available',
    () async {
      final supervisor = await ServerSupervisor.start(
        factory: _workerApp,
        config: SupervisorConfig(
          port: 0,
          shutdownTimeout: const Duration(milliseconds: 100),
        ),
        metrics: MetricsConfig(port: 0),
      );
      expect((await _get(supervisor.port, '/stall')).status, 200);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      final readiness = _get(supervisor.metricsPort!, '/ready');
      expect((await _get(supervisor.metricsPort!, '/live')).status, 200);
      expect((await readiness).status, 503);
      await expectLater(supervisor.shutdown(), throwsStateError);
      expect(await supervisor.done, 1);
    },
  );

  test(
    'stuck worker request is bounded and reported as failed shutdown',
    () async {
      final supervisor = await ServerSupervisor.start(
        factory: _workerApp,
        config: SupervisorConfig(
          port: 0,
          shutdownTimeout: const Duration(milliseconds: 50),
        ),
      );
      final response = _get(
        supervisor.port,
        '/never',
      ).then<void>((_) {}, onError: (Object _) {});
      await _active(supervisor);
      final timer = Stopwatch()..start();
      await expectLater(supervisor.shutdown(), throwsStateError);
      expect(timer.elapsed, lessThan(const Duration(seconds: 3)));
      expect(await supervisor.done, 1);
      await response;
    },
  );
}
