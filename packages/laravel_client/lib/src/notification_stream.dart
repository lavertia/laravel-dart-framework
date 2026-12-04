import 'notification_stream_stub.dart'
    if (dart.library.io) 'notification_stream_io.dart'
    as platform;

/// One receive-only native connection. Logout, expiry, and disposal close it.
abstract interface class NotificationConnection {
  Stream<BroadcastEvent> get events;
  Future<void> get done;
  Future<void> close();
}

/// Validated immutable JSON from the starter's authenticated notification hub.
final class BroadcastEvent {
  BroadcastEvent._(this.event, this.data);
  final String event;
  final Map<String, Object?> data;

  factory BroadcastEvent.fromJson(Object? value) {
    if (value is! Map<String, dynamic> ||
        value.length != 2 ||
        value['event'] is! String ||
        !RegExp(r'^[A-Za-z0-9:._-]{1,128}$')
            .hasMatch(value['event'] as String) ||
        value['data'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid notification event.');
    }
    var nodes = 0;
    Object? freeze(Object? input, int depth) {
      if (++nodes > 2048 || depth > 16) {
        throw const FormatException('Notification data exceeds its limits.');
      }
      if (input == null || input is String || input is bool || input is int) {
        return input;
      }
      if (input is double && input.isFinite) return input;
      if (input is List) {
        return List<Object?>.unmodifiable([
          for (final item in input) freeze(item, depth + 1),
        ]);
      }
      if (input is Map<String, dynamic>) {
        return Map<String, Object?>.unmodifiable({
          for (final entry in input.entries)
            entry.key: freeze(entry.value, depth + 1),
        });
      }
      throw const FormatException('Invalid notification data.');
    }

    return BroadcastEvent._(
      value['event'] as String,
      freeze(value['data'], 0) as Map<String, Object?>,
    );
  }

  @override
  String toString() => 'BroadcastEvent($event, data: <redacted>)';
}

/// Internal platform factory; LaravelClient supplies an origin-bound token.
Future<NotificationConnection> openNotificationStream(
  Uri uri,
  String bearerToken, {
  required bool Function() isCurrent,
  required Stream<void> invalidations,
  Duration timeout = const Duration(seconds: 10),
}) {
  if (!['ws', 'wss'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.path != '/api/broadcast/token/notifications' ||
      !RegExp(r'^[A-Za-z0-9._~-]{1,2048}$').hasMatch(bearerToken) ||
      timeout <= Duration.zero ||
      timeout > const Duration(seconds: 30)) {
    throw ArgumentError('Invalid native notification configuration.');
  }
  return platform.openNativeNotificationStream(
    uri,
    bearerToken,
    isCurrent: isCurrent,
    invalidations: invalidations,
    timeout: timeout,
  );
}
