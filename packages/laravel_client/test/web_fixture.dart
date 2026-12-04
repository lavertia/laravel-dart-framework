// VM half of browser hybrid tests; never included in application bundles.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:stream_channel/stream_channel.dart';

Future<void> hybridMain(StreamChannel<Object?> channel) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  var redirectHits = 0;
  final token = 'ld_${'a' * 43}';
  var revoked = false;
  server.listen((request) async {
    try {
      final origin = request.headers.value('origin');
      if (origin != null)
        request.response.headers.set('access-control-allow-origin', origin);
      request.response.headers.set(
        'access-control-allow-headers',
        'authorization, content-type',
      );
      request.response.headers.set(
        'access-control-allow-methods',
        'GET, POST, PATCH, DELETE, OPTIONS',
      );
      request.response.headers.set(
        'access-control-expose-headers',
        'x-request-id, retry-after',
      );
      if (request.method == 'OPTIONS') {
        request.response.statusCode = 204;
        await request.response.close();
        return;
      }
      request.response.headers.contentType = ContentType.json;
      Future<void> json(Object? value, {int status = 200}) async {
        request.response.statusCode = status;
        if (status != 204) request.response.write(jsonEncode(value));
        await request.response.close();
      }

      switch (request.uri.path) {
        case '/api/identity/login':
          final data = jsonDecode(await utf8.decoder.bind(request).join());
          if (data is! Map || data['password'] != 'browser-test-secret') {
            await json({}, status: 422);
            return;
          }
          await json({
            'user': {
              'id': 1,
              'email': 'a@example.test',
              'role': 'member',
              'email_verified': true,
            },
            'token': token,
            'expires_at': DateTime.now()
                .toUtc()
                .add(const Duration(hours: 8))
                .toIso8601String(),
          });
        case '/api/identity/me':
          if (request.headers.value('authorization') != 'Bearer $token' ||
              revoked) {
            await json({}, status: 401);
            return;
          }
          await json({
            'user': {
              'id': 1,
              'email': 'a@example.test',
              'role': 'member',
              'email_verified': true,
            },
          });
        case '/api/identity/logout':
          revoked = true;
          await json(null, status: 204);
        case '/cookie-check':
          await json({'cookie': request.headers.value('cookie')});
        case '/redirect':
          await request.drain<void>();
          request.response.statusCode = 307;
          request.response.headers.set('location', '/collected');
          await request.response.close();
        case '/collected':
          redirectHits++;
          await json({});
        case '/stats':
          await json({'redirect_hits': redirectHits});
        case '/large':
          request.response.write(jsonEncode('x' * 4096));
          await request.response.close();
        case '/stream':
          request.response.write('"');
          for (var i = 0; i < 8; i++) {
            request.response.write('x' * 256);
            await request.response.flush();
          }
          request.response.write('"');
          await request.response.close();
        case '/trickle':
          request.response.write('"');
          await request.response.flush();
          for (var i = 0; i < 30; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 30));
            request.response.write('a');
            await request.response.flush();
          }
          request.response.write('"');
          await request.response.close();
        default:
          await json({}, status: 404);
      }
    } on HttpException {
      /* Expected response cancellation in limit tests. */
    } on SocketException {
      /* Expected response cancellation in limit tests. */
    }
  });
  channel.sink.add(server.port);
  await channel.stream.drain<void>();
  await server.close(force: true);
}
