import 'dart:async';

import 'contract.dart';

typedef JobHandler = FutureOr<void> Function(JobContext context);

enum WorkerResult { idle, completed, released, lostLease, timedOut }

final class JobContext {
  JobContext._(this._queue, this._lease) : _data = _lease.record.data;
  final QueueStore _queue;
  final JobLease _lease;
  Map<String, Object?> _data;
  bool _active = true;
  String get id => _lease.record.id;
  int get attempt => _lease.record.attempts;
  Map<String, Object?> get data => _data;
  bool get active => _active;
  void ensureActive() {
    if (!_active) throw StateError('Job context is no longer active.');
  }

  Future<void> checkpoint(Map<String, Object?> data) async {
    ensureActive();
    final encoded = QueueRules.payload(data);
    if (!await _queue.checkpoint(_lease, QueueRules.decode(encoded))) {
      _active = false;
      throw StateError('Job lease lost.');
    }
    ensureActive();
    _data = QueueRules.decode(encoded);
  }
}

/// Trusted registered handlers, no dynamic deserialization or arbitrary code.
/// A timed-out Dart Future cannot be forcibly cancelled. Stop the worker,
/// invalidate context and let the lease expire; supervisor must terminate the
/// process if work continues. External side effects must be idempotent.
final class QueueWorker {
  QueueWorker(
    this.queue,
    Map<String, JobHandler> handlers, {
    this.timeout = const Duration(seconds: 30),
    this.lease = const Duration(seconds: 60),
    this.backoff = const Duration(seconds: 5),
  }) : handlers = Map.unmodifiable(handlers) {
    QueueRules.lease(lease);
    QueueRules.delay(backoff);
    if (timeout <= Duration.zero ||
        lease - timeout < const Duration(seconds: 1)) {
      throw ArgumentError(
        'Lease must exceed handler timeout by at least one second.',
      );
    }
    for (final name in handlers.keys) {
      QueueRules.name(name);
    }
  }
  final QueueStore queue;
  final Map<String, JobHandler> handlers;
  final Duration timeout, lease, backoff;
  bool _running = false, _halted = false;

  Future<WorkerResult> runOnce() async {
    if (_running || _halted) throw StateError('Worker is busy or stopped.');
    _running = true;
    try {
      final claim = await queue.reserve(lease);
      if (claim == null) return WorkerResult.idle;
      final handler = handlers[claim.record.name];
      if (handler == null) {
        return await queue.fail(claim, 'unknown-handler', permanent: true)
            ? WorkerResult.released
            : WorkerResult.lostLease;
      }
      final context = JobContext._(queue, claim);
      var timedOut = false;
      try {
        await Future<void>.sync(() => handler(context)).timeout(
          timeout,
          onTimeout: () {
            timedOut = true;
            context._active = false;
            throw TimeoutException('Job deadline exceeded.');
          },
        );
      } catch (_) {
        context._active = false;
        if (timedOut) {
          _halted = true;
          return WorkerResult.timedOut;
        }
        final ms = (backoff.inMilliseconds * claim.record.attempts)
            .clamp(0, const Duration(days: 30).inMilliseconds)
            .toInt();
        return await queue.fail(
              claim,
              'handler-error',
              retryDelay: Duration(milliseconds: ms),
            )
            ? WorkerResult.released
            : WorkerResult.lostLease;
      } finally {
        context._active = false;
      }
      return await queue.complete(claim)
          ? WorkerResult.completed
          : WorkerResult.lostLease;
    } finally {
      _running = false;
    }
  }
}
