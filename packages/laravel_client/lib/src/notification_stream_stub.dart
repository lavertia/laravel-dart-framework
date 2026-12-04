import 'notification_stream.dart';

Future<NotificationConnection> openNativeNotificationStream(
  Uri uri,
  String bearerToken, {
  required bool Function() isCurrent,
  required Stream<void> invalidations,
  required Duration timeout,
}) async {
  throw UnsupportedError(
    'Bearer notification streams require a native Dart platform. '
    'Use the authenticated HTTP notification inbox on the web.',
  );
}
