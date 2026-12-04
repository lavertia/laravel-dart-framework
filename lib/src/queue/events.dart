import 'dart:async';

import 'contract.dart';

typedef EventListener = FutureOr<void> Function(Map<String, Object?> payload);

/// Explicit local event listener registry. Listeners run in order and errors
/// propagate. Queue fan-out is opt-in, not a distributed atomic broadcast.
final class EventBus {
  EventBus(Map<String, List<EventListener>> listeners)
    : _listeners = Map.unmodifiable(
        listeners.map(
          (k, v) =>
              MapEntry(QueueRules.name(k), List<EventListener>.unmodifiable(v)),
        ),
      );
  final Map<String, List<EventListener>> _listeners;

  Future<void> emit(String event, Map<String, Object?> payload) async {
    QueueRules.name(event);
    final encoded = QueueRules.payload(payload);
    for (final listener in _listeners[event] ?? const <EventListener>[]) {
      await listener(QueueRules.decode(encoded));
    }
  }
}

final class QueuedEventBus {
  QueuedEventBus(this.queue, Map<String, List<String>> listeners)
    : _listeners = Map.unmodifiable(
        listeners.map((k, v) {
          final names = v.map(QueueRules.name).toSet();
          if (names.length != v.length || names.length > 32)
            throw ArgumentError('Invalid event listeners.');
          return MapEntry(QueueRules.name(k), List<String>.unmodifiable(names));
        }),
      );
  final QueueStore queue;
  final Map<String, List<String>> _listeners;

  /// Stable event ID plus handler name deduplicates repeated fan-out while
  /// tombstones are retained. Retry the same ID if a partial dispatch fails.
  Future<int> emit(
    String event,
    Map<String, Object?> payload, {
    required String eventId,
  }) async {
    QueueRules.name(event);
    if (!RegExp(r'^[A-Za-z0-9_-]{1,48}$').hasMatch(eventId))
      throw ArgumentError('Invalid event ID.');
    var count = 0;
    for (final listener in _listeners[event] ?? const <String>[]) {
      if (await queue.dispatch(
        Job(listener, {
          'event': event,
          'data': payload,
        }, id: 'event:' + eventId + ':' + listener),
      ))
        count++;
    }
    return count;
  }
}
