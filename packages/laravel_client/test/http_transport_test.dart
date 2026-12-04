@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:laravel_client/laravel_client.dart';
import 'package:test/test.dart';

import 'support.dart';

Future<HttpServer> fixture(Future<void> Function(HttpRequest) handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    try {
      await handler(request);
    } on SocketException {
      /* Client aborted a deliberately bounded response. */
    } on HttpException {
      /* Client aborted a deliberately bounded response. */
    }
  });
  addTearDown(() => server.close(force: true));
  return server;
}

LaravelClient serverClient(
  HttpServer server, {
  Duration timeout = const Duration(seconds: 2),
  int maxResponseBytes = 1048576,
}) {
  final client = LaravelClient(
    baseUrl: Uri.parse('http://127.0.0.1:${server.port}'),
    allowInsecureLoopback: true,
    clock: () => now,
    requestTimeout: timeout,
    maxResponseBytes: maxResponseBytes,
  );
  addTearDown(client.close);
  return client;
}

Future<void> send(
  HttpRequest request,
  Object? value, {
  int status = 200,
}) async {
  request.response.statusCode = status;
  request.response.headers.contentType = ContentType.json;
  if (status != 204) request.response.write(jsonEncode(value));
  await request.response.close();
}

void main() {
  test(
    'real HTTP login, protected catalog, /me, and logout round-trip',
    () async {
      var revoked = false;
      final seen = <String>[];
      final server = await fixture((request) async {
        seen.add('${request.method} ${request.uri.path}');
        if (request.uri.path == '/api/identity/login') {
          expect(request.headers.value('authorization'), isNull);
          expect(jsonDecode(await utf8.decoder.bind(request).join()), {
            'email': 'a@example.test',
            'password': 'secret',
          });
          await send(request, {
            'user': userA,
            'token': tokenA,
            'expires_at': expiry.toIso8601String(),
          });
          return;
        }
        expect(request.headers.value('authorization'), 'Bearer $tokenA');
        expect(request.headers.value('cookie'), isNull);
        if (revoked) {
          await send(request, {}, status: 401);
          return;
        }
        switch (request.uri.path) {
          case '/api/identity/me':
            await send(request, {'user': userA});
          case '/api/products':
            await send(request, {
              'data': [product],
              'total': 1,
              'current_page': 1,
              'per_page': 25,
              'last_page': 1,
            });
          case '/api/identity/logout':
            revoked = true;
            await send(request, null, status: 204);
          default:
            await send(request, {}, status: 404);
        }
      });
      final client = serverClient(server);
      expect(
        (await client.auth.login(
          email: 'a@example.test',
          password: 'secret',
        )).user.email,
        'a@example.test',
      );
      expect((await client.auth.me()).id, 1);
      expect((await client.products.list()).items.single.sku, 'COF');
      await client.auth.logout();
      expect(revoked, isTrue);
      expect(client.auth.session, isNull);
      expect(seen, [
        'POST /api/identity/login',
        'GET /api/identity/me',
        'GET /api/products',
        'POST /api/identity/logout',
      ]);
    },
  );
  test(
    '307 cannot replay a password body or bearer token to another server',
    () async {
      var targetHits = 0;
      final target = await fixture((request) async {
        targetHits++;
        await send(request, {});
      });
      var authenticated = false;
      final source = await fixture((request) async {
        await request.drain<void>();
        if (request.uri.path == '/api/identity/login' && !authenticated) {
          request.response.statusCode = 307;
          request.response.headers.set(
            'location',
            'http://127.0.0.1:${target.port}/collect',
          );
          await request.response.close();
        } else if (request.uri.path == '/api/identity/login') {
          await send(request, {
            'user': userA,
            'token': tokenA,
            'expires_at': expiry.toIso8601String(),
          });
        } else {
          expect(request.headers.value('authorization'), 'Bearer $tokenA');
          request.response.statusCode = 307;
          request.response.headers.set(
            'location',
            'http://127.0.0.1:${target.port}/collect',
          );
          await request.response.close();
        }
      });
      final client = serverClient(source);
      await expectLater(
        client.auth.login(email: 'a@example.test', password: 'secret'),
        throwsA(
          isA<ApiTransportException>().having(
            (e) => e.kind,
            'kind',
            ApiTransportFailure.redirect,
          ),
        ),
      );
      authenticated = true;
      await client.auth.login(email: 'a@example.test', password: 'secret');
      await expectLater(
        client.auth.me(),
        throwsA(
          isA<ApiTransportException>().having(
            (e) => e.kind,
            'kind',
            ApiTransportFailure.redirect,
          ),
        ),
      );
      expect(targetHits, 0);
    },
  );
  test('streamed payload is stopped at the configured byte cap', () async {
    final server = await fixture((request) async {
      request.response.headers.contentType = ContentType.json;
      request.response.write('"');
      for (var i = 0; i < 10; i++) {
        request.response.write('x' * 256);
        await request.response.flush();
      }
      request.response.write('"');
      await request.response.close();
    });
    final client = serverClient(server, maxResponseBytes: 1024);
    await expectLater(
      client.requestJson('GET', '/large', authenticated: false),
      throwsA(
        isA<ApiTransportException>().having(
          (e) => e.kind,
          'kind',
          ApiTransportFailure.oversized,
        ),
      ),
    );
  });
  test(
    'declared excessive content length is rejected before body completion',
    () async {
      final server = await fixture((request) async {
        request.response.headers.contentType = ContentType.json;
        request.response.contentLength = 4096;
        request.response.add(List.filled(4096, 32));
        await request.response.close();
      });
      final client = serverClient(server, maxResponseBytes: 1024);
      await expectLater(
        client.requestJson('GET', '/large', authenticated: false),
        throwsA(
          isA<ApiTransportException>().having(
            (e) => e.kind,
            'kind',
            ApiTransportFailure.oversized,
          ),
        ),
      );
    },
  );
  test('absolute deadline stops a continuously trickling response', () async {
    final server = await fixture((request) async {
      request.response.headers.contentType = ContentType.json;
      request.response.write('"');
      await request.response.flush();
      for (var i = 0; i < 30; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        request.response.write('a');
        await request.response.flush();
      }
      request.response.write('"');
      await request.response.close();
    });
    final client = serverClient(
      server,
      timeout: const Duration(milliseconds: 120),
    );
    final watch = Stopwatch()..start();
    await expectLater(
      client.requestJson('GET', '/trickle', authenticated: false),
      throwsA(
        isA<ApiTransportException>().having(
          (e) => e.kind,
          'kind',
          ApiTransportFailure.timeout,
        ),
      ),
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
  });
  test(
    'server-supplied sensitive error text is never used as diagnostics',
    () async {
      final server = await fixture(
        (request) => send(request, {
          'message': 'password=secret&authorization=$tokenA',
        }, status: 500),
      );
      final client = serverClient(server);
      try {
        await client.requestJson('GET', '/error', authenticated: false);
        fail('Expected error');
      } on ApiHttpException catch (e) {
        expect(e.statusCode, 500);
        expect(e.toString(), isNot(contains('secret')));
        expect(e.toString(), isNot(contains(tokenA)));
      }
    },
  );
}
