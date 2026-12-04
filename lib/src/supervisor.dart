import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'application.dart';
import 'metrics.dart';

/// Supply a top-level or static factory. Each isolate creates and owns its own
/// connections and services. Never capture a live Application or database pool.
typedef ApplicationFactory = FutureOr<Application> Function();

final class SupervisorConfig {
  SupervisorConfig({
    this.host = '127.0.0.1',
    this.port = 8080,
    this.workers = 1,
    this.startupTimeout = const Duration(seconds: 30),
    this.shutdownTimeout = const Duration(seconds: 30),
  }) {
    if (InternetAddress.tryParse(host) == null ||
        port < 0 ||
        port > 65535 ||
        workers < 1 ||
        workers > 64 ||
        startupTimeout <= Duration.zero ||
        startupTimeout > const Duration(minutes: 2) ||
        shutdownTimeout <= Duration.zero ||
        shutdownTimeout > const Duration(minutes: 5)) {
      throw ArgumentError('Invalid server supervisor configuration.');
    }
  }

  final String host;
  final int port, workers;
  final Duration startupTimeout, shutdownTimeout;
}

/// AOT-compatible, fail-fast isolate group using dart:io shared listening.
/// Worker failures stop the entire group; use a service manager to restart it.
/// There are no hidden retries or automatic migrations/schedulers per worker.
final class ServerSupervisor {
  ServerSupervisor._(this.config);

  static Future<ServerSupervisor> start({
    required ApplicationFactory factory,
    SupervisorConfig? config,
    MetricsConfig? metrics,
  }) async {
    final supervisor = ServerSupervisor._(config ?? SupervisorConfig());
    supervisor._messages.listen(supervisor._message);
    try {
      await supervisor
          ._start(factory, metrics)
          .timeout(supervisor.config.startupTimeout);
      return supervisor;
    } catch (_) {
      supervisor._failed = true;
      try {
        await supervisor.shutdown();
      } catch (_) {}
      throw StateError('HTTP worker group failed to start.');
    }
  }

  final SupervisorConfig config;
  final ReceivePort _messages = ReceivePort();
  final List<_Worker> _workers = [];
  final Completer<int> _done = Completer<int>();
  final Map<int, _SnapshotRequest> _snapshots = {};
  MetricsListener? _metrics;
  Future<void>? _shutdownFuture;
  Future<Map<String, Object?>>? _pendingSnapshot;
  bool _stopping = false, _failed = false, _started = false;
  int _port = 0, _requestId = 0;

  int get port => _port;
  int get workerCount => config.workers;
  int? get metricsPort => _metrics?.port;
  bool get isReady =>
      _started &&
      !_stopping &&
      !_failed &&
      _workers.length == config.workers &&
      _workers.every((worker) => worker.ready && !worker.exited.isCompleted);
  Future<int> get done => _done.future;

  Future<void> _start(
    ApplicationFactory factory,
    MetricsConfig? metrics,
  ) async {
    _port = config.port;
    for (var index = 0; index < config.workers; index++) {
      if (_stopping) throw StateError('Supervisor stopped during startup.');
      final worker = _Worker(index);
      _workers.add(worker);
      // Startup can fail before Isolate.spawn itself completes. Observe the
      // completer immediately, while still propagating it to the start caller.
      unawaited(
        worker.started.future.then<void>(
          (_) {},
          onError: (Object _, StackTrace __) {},
        ),
      );
      worker.errors.listen((_) {
        if (!worker.stopReported.isCompleted) worker.stopReported.complete();
        _fail();
      });
      worker.exits.listen((_) {
        worker.ready = false;
        if (!worker.exited.isCompleted) worker.exited.complete();
        if (!worker.started.isCompleted)
          worker.started.completeError(
            StateError('Worker exited before ready.'),
          );
        if (!_stopping) {
          if (!worker.stopReported.isCompleted) worker.stopReported.complete();
          _fail();
        }
      });
      try {
        worker.isolate = await Isolate.spawn(
          _workerMain,
          _WorkerLaunch(
            factory,
            config.host,
            _port,
            index,
            config.shutdownTimeout,
            _messages.sendPort,
          ),
          onError: worker.errors.sendPort,
          onExit: worker.exits.sendPort,
          errorsAreFatal: true,
          debugName: 'laravel-http-$index',
        );
      } catch (_) {
        // No isolate exists to emit an exit notification when spawn itself
        // rejects the message (for example a captured socket/ReceivePort).
        if (!worker.exited.isCompleted) worker.exited.complete();
        if (!worker.stopReported.isCompleted) worker.stopReported.complete();
        if (!worker.started.isCompleted) {
          worker.started.completeError(
            StateError('Worker could not be spawned.'),
          );
        }
        rethrow;
      }
      if (_stopping) {
        worker.isolate!.kill(priority: Isolate.immediate);
        throw StateError('Supervisor stopped while spawning a worker.');
      }
      await worker.started.future;
      if (index == 0) _port = worker.port;
    }
    if (metrics != null) {
      _metrics = await MetricsListener.start(
        config: metrics,
        snapshot: snapshot,
        ready: () => isReady,
      );
    }
    if (_stopping) {
      await _metrics?.close();
      throw StateError('Supervisor stopped during listener startup.');
    }
    _started = true;
  }

  void _message(dynamic message) {
    if (message is! Map || message['worker'] is! int) return;
    final index = message['worker'] as int;
    if (index < 0 || index >= _workers.length) return;
    final worker = _workers[index];
    switch (message['type']) {
      case 'ready':
        worker.control = message['control'] as SendPort;
        worker.port = message['port'] as int;
        worker.ready = true;
        if (!worker.started.isCompleted) worker.started.complete();
        if (_stopping) worker.control!.send('shutdown');
        break;
      case 'failed':
        worker.ready = false;
        if (!worker.started.isCompleted)
          worker.started.completeError(StateError('Worker startup failed.'));
        _fail();
        break;
      case 'stopped':
        worker.stoppedCleanly = message['ok'] == true;
        if (!worker.stopReported.isCompleted) worker.stopReported.complete();
        if (!worker.stoppedCleanly) _failed = true;
        break;
      case 'snapshot':
        final request = _snapshots[message['request']];
        if (request == null) return;
        request.results[index] = Map<String, Object?>.from(
          message['value'] as Map,
        );
        if (request.results.length == request.expected &&
            !request.completed.isCompleted) {
          request.completed.complete();
        }
        break;
    }
  }

  void _fail() {
    _failed = true;
    unawaited(shutdown().catchError((Object _) {}));
  }

  /// Aggregate worker counters. Concurrent scrapes share one bounded request.
  /// A stalled worker fails the scrape instead of returning fabricated zeros.
  Future<Map<String, Object?>> snapshot() {
    final pending = _pendingSnapshot;
    if (pending != null) return pending;
    final request = _collectSnapshot();
    _pendingSnapshot = request;
    unawaited(
      request.then<void>(
        (_) => _pendingSnapshot = null,
        onError: (Object _, StackTrace __) {
          _pendingSnapshot = null;
        },
      ),
    );
    return request;
  }

  Future<Map<String, Object?>> _collectSnapshot() async {
    final live = _workers
        .where((worker) => worker.ready && !worker.exited.isCompleted)
        .toList();
    if (live.isEmpty) {
      if (!_done.isCompleted) throw StateError('No ready HTTP workers.');
      return PrometheusMetrics.aggregate(
        const [],
        configured: config.workers,
        ready: 0,
      );
    }
    final id = ++_requestId;
    final request = _SnapshotRequest(live.length);
    _snapshots[id] = request;
    try {
      for (final worker in live) {
        worker.control!.send(['snapshot', id]);
      }
      await request.completed.future.timeout(const Duration(seconds: 2));
      return PrometheusMetrics.aggregate(
        request.results.values,
        configured: config.workers,
        ready: isReady ? live.length : 0,
      );
    } finally {
      _snapshots.remove(id);
    }
  }

  /// Stops admission, drains workers, then closes the administrative listener.
  /// Exceeding the deadline kills remaining isolates and reports failure.
  Future<void> shutdown() => _shutdownFuture ??= _shutdown();

  Future<void> _shutdown() async {
    _stopping = true;
    for (final worker in _workers) {
      if (worker.control != null) {
        worker.control!.send('shutdown');
      } else {
        worker.isolate?.kill(priority: Isolate.immediate);
      }
    }
    try {
      await Future.wait(
        _workers.map((worker) async {
          await worker.exited.future;
          if (worker.control != null) await worker.stopReported.future;
        }),
      ).timeout(config.shutdownTimeout + const Duration(seconds: 1));
    } on TimeoutException {
      _failed = true;
    } finally {
      for (final worker in _workers) {
        if (!worker.exited.isCompleted)
          worker.isolate?.kill(priority: Isolate.immediate);
        if (!worker.stoppedCleanly) _failed = true;
        worker.errors.close();
        worker.exits.close();
      }
      await _metrics?.close();
      _messages.close();
      if (!_done.isCompleted) _done.complete(_failed ? 1 : 0);
    }
    if (_failed)
      throw StateError(
        'HTTP worker group stopped with a failure or shutdown timeout.',
      );
  }

  /// Listen for SIGINT/SIGTERM and return 0 only after a clean drain.
  Future<int> runUntilSignal() async {
    final subscriptions = <StreamSubscription<ProcessSignal>>[];
    void stop(ProcessSignal _) {
      unawaited(shutdown().catchError((Object _) {}));
    }

    subscriptions.add(ProcessSignal.sigint.watch().listen(stop));
    if (!Platform.isWindows)
      subscriptions.add(ProcessSignal.sigterm.watch().listen(stop));
    try {
      return await done;
    } finally {
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
    }
  }
}

final class _Worker {
  _Worker(this.index);
  final int index;
  final ReceivePort errors = ReceivePort(), exits = ReceivePort();
  final Completer<void> started = Completer<void>(), exited = Completer<void>();
  final Completer<void> stopReported = Completer<void>();
  Isolate? isolate;
  SendPort? control;
  int port = 0;
  bool ready = false, stoppedCleanly = false;
}

final class _WorkerLaunch {
  const _WorkerLaunch(
    this.factory,
    this.host,
    this.port,
    this.index,
    this.timeout,
    this.parent,
  );
  final ApplicationFactory factory;
  final String host;
  final int port, index;
  final Duration timeout;
  final SendPort parent;
}

final class _SnapshotRequest {
  _SnapshotRequest(this.expected);
  final int expected;
  final Map<int, Map<String, Object?>> results = {};
  final Completer<void> completed = Completer<void>();
}

Future<void> _workerMain(_WorkerLaunch launch) async {
  final control = ReceivePort();
  Application? app;
  var stopping = false;
  void send(Map<String, Object?> message) =>
      launch.parent.send({'worker': launch.index, ...message});
  Future<void> stop() async {
    if (stopping) return;
    stopping = true;
    var ok = true;
    try {
      await app?.shutdown(timeout: launch.timeout);
    } catch (_) {
      ok = false;
    }
    send({'type': 'stopped', 'ok': ok});
    control.close();
    Isolate.exit();
  }

  control.listen((dynamic message) {
    if (message == 'shutdown') {
      unawaited(stop());
    } else if (message is List &&
        message.length == 2 &&
        message[0] == 'snapshot' &&
        app != null) {
      send({
        'type': 'snapshot',
        'request': message[1],
        'value': app.runtime.snapshot(),
      });
    }
  });
  try {
    app = await launch.factory();
    final server = await app.serve(
      address: InternetAddress(launch.host),
      port: launch.port,
      shared: true,
    );
    send({'type': 'ready', 'port': server.port, 'control': control.sendPort});
  } catch (_) {
    send({'type': 'failed'});
    await stop();
  }
}
