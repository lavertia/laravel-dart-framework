// Self-contained native/AOT verification fixture. No real user credentials.
import 'dart:convert';
import 'dart:io';

import 'package:laravel_client/laravel_client.dart';

Future<void> main() async {
  final token = 'ld_${'s' * 43}';
  final expiresAt = DateTime.now().toUtc().add(const Duration(minutes: 5));
  const user = {
    'id': 1,
    'email': 'smoke@example.test',
    'role': 'member',
    'email_verified': true,
  };
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final sockets = <WebSocket>[];
  var revoked = false;
  server.listen((request) async {
    final path = request.uri.path;
    if (path != '/api/identity/login' &&
        (revoked ||
            request.headers.value('authorization') != 'Bearer $token')) {
      request.response.statusCode = 401;
      await request.response.close();
      return;
    }
    if (path == '/api/broadcast/token/notifications') {
      final socket = await WebSocketTransformer.upgrade(
        request,
        compression: CompressionOptions.compressionOff,
      );
      sockets.add(socket);
      socket.listen((_) {}, onError: (Object _) {});
      socket.add(
        jsonEncode({
          'event': 'notification.created',
          'data': {'id': 'smoke:1'},
        }),
      );
      return;
    }
    request.response.headers.contentType = ContentType.json;
    switch (path) {
      case '/api/identity/login':
        final body = jsonDecode(await utf8.decoder.bind(request).join());
        if (body is! Map || body['password'] != 'fixture-only')
          throw StateError('Invalid fixture login.');
        request.response.write(
          jsonEncode({
            'user': user,
            'token': token,
            'expires_at': expiresAt.toIso8601String(),
          }),
        );
      case '/api/identity/me':
        request.response.write(jsonEncode({'user': user}));
      case '/api/products':
        request.response.write(
          jsonEncode({
            'data': [
              {'id': 1, 'name': 'Coffee', 'sku': 'COF', 'category_id': null},
            ],
            'total': 1,
            'current_page': 1,
            'per_page': 25,
            'last_page': 1,
          }),
        );
      case '/api/identity/logout':
        revoked = true;
        request.response.statusCode = 204;
      default:
        request.response.statusCode = 404;
    }
    await request.response.close();
  });
  final client = LaravelClient(
    baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
    allowInsecureLoopback: true,
  );
  try {
    final session = await client.auth.login(
      email: 'smoke@example.test',
      password: 'fixture-only',
    );
    if (session.user.id != 1 || (await client.auth.me()).id != 1)
      throw StateError('Auth fixture mismatch.');
    if ((await client.products.list()).items.single.sku != 'COF')
      throw StateError('Catalog fixture mismatch.');
    final connection = await client.notifications.watch();
    final event = await connection.events.first.timeout(
      const Duration(seconds: 3),
    );
    if (event.data['id'] != 'smoke:1')
      throw StateError('Notification fixture mismatch.');
    await connection.done;
    await client.auth.logout();
    if (!revoked || client.auth.session != null)
      throw StateError('Logout fixture mismatch.');
  } finally {
    await client.close();
    for (final socket in sockets) {
      try {
        await socket.close().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    await server.close(force: true);
  }
  print('Native client smoke passed: auth, catalog, WebSocket, logout.');
}
