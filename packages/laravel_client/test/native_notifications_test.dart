@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'package:laravel_client/laravel_client.dart';
import 'package:test/test.dart';

import 'support.dart';

Future<HttpServer> wsFixture(Future<void> Function(HttpRequest) handler) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    try {
      await handler(request);
    } on HttpException {
      /* The client may abort a pending handshake. */
    } on SocketException {
      /* The client may abort a pending handshake. */
    }
  });
  addTearDown(() => server.close(force: true));
  return server;
}

Future<LaravelClient> streamClient(
  HttpServer server, {
  TokenStore? store,
  DateTime? expiresAt,
}) async {
  final base = Uri.parse('http://127.0.0.1:${server.port}');
  store ??= MemoryTokenStore();
  await store.write(
    StoredToken(
      value: tokenA,
      expiresAt:
          expiresAt ?? DateTime.now().toUtc().add(const Duration(minutes: 5)),
      origin: base.origin,
    ),
  );
  final client = LaravelClient(
    baseUrl: base,
    allowInsecureLoopback: true,
    tokenStore: store,
    transport: FakeTransport(
      (request) => request.uri.path.endsWith('/logout')
          ? jsonResponse(null, status: 204)
          : jsonResponse({'user': userA}),
    ),
  );
  addTearDown(client.close);
  return client;
}

Future<WebSocket> upgrade(HttpRequest request) async {
  expect(request.uri.toString(), '/api/broadcast/token/notifications');
  expect(request.headers.value('authorization'), 'Bearer $tokenA');
  expect(request.headers.value('origin'), isNull);
  final socket = await WebSocketTransformer.upgrade(
    request,
    compression: CompressionOptions.compressionOff,
  );
  // Reading allows the peer's close frame to complete the protocol handshake.
  socket.listen((_) {}, onError: (Object _) {});
  return socket;
}

void main() {
  test('receives validated immutable events; /me does not close the same credential', () async {
    final connected = Completer<WebSocket>();
    final server = await wsFixture((request) async {
      connected.complete(await upgrade(request));
    });
    final client = await streamClient(server);
    final connection = await client.notifications.watch();
    final socket = await connected.future;
    await client.auth.me();
    final event = connection.events.first;
    socket.add(
      jsonEncode({
        'event': 'notification.created',
        'data': {
          'id': 'order:1',
          'tags': ['ready'],
          'nested': {'value': 1},
        },
      }),
    );
    final value = await event;
    expect(value.event, 'notification.created');
    expect(value.data['id'], 'order:1');
    expect(() => value.data.clear(), throwsUnsupportedError);
    expect(() => (value.data['tags'] as List).clear(), throwsUnsupportedError);
    expect(() => (value.data['nested'] as Map).clear(), throwsUnsupportedError);
    expect(value.toString(), isNot(contains('order:1')));
    // first() cancels its subscription, which closes this receive-only stream.
    await connection.done.timeout(const Duration(seconds: 3));
  });
  test('only one pending or active stream is permitted per client', () async {
    final server = await wsFixture((request) async {
      await upgrade(request);
    });
    final client = await streamClient(server);
    final pending = client.notifications.watch();
    await expectLater(
      client.notifications.watch(),
      throwsA(isA<ApiException>()),
    );
    final connection = await pending;
    await expectLater(
      client.notifications.watch(),
      throwsA(isA<ApiException>()),
    );
    await connection.close();
    await Future<void>.delayed(Duration.zero);
    final reopened = await client.notifications.watch();
    await reopened.close();
  });
  test('logout and client disposal close idle upgraded sockets', () async {
    final server = await wsFixture((request) async {
      await upgrade(request);
    });
    final client = await streamClient(server);
    final connection = await client.notifications.watch();
    await client.auth.logout();
    await connection.done.timeout(const Duration(seconds: 3));
    final other = await streamClient(server);
    final next = await other.notifications.watch();
    await other.close();
    await next.done.timeout(const Duration(seconds: 3));
  });
  test(
    'expiry closes an idle connection without waiting for a message',
    () async {
      final server = await wsFixture((request) async {
        await upgrade(request);
      });
      final client = await streamClient(
        server,
        expiresAt: DateTime.now().toUtc().add(
          const Duration(milliseconds: 300),
        ),
      );
      final connection = await client.notifications.watch();
      await connection.done.timeout(const Duration(seconds: 3));
    },
  );
  test(
    'a 307 handshake never forwards bearer credentials to a second host',
    () async {
      var targetHits = 0;
      final target = await wsFixture((request) async {
        targetHits++;
        request.response.statusCode = 400;
        await request.response.close();
      });
      final source = await wsFixture((request) async {
        expect(request.headers.value('authorization'), 'Bearer $tokenA');
        request.response.statusCode = 307;
        request.response.headers.set(
          'location',
          'http://127.0.0.1:${target.port}/collect',
        );
        await request.response.close();
      });
      final client = await streamClient(source);
      await expectLater(
        client.notifications.watch(),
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
  test('invalid WebSocket acceptance proof is rejected', () async {
    final server = await wsFixture((request) async {
      request.response.statusCode = 101;
      request.response.headers.set('connection', 'Upgrade');
      request.response.headers.set('upgrade', 'websocket');
      request.response.headers.set('sec-websocket-accept', 'invalid');
      await request.response.close();
    });
    final client = await streamClient(server);
    await expectLater(
      client.notifications.watch(),
      throwsA(
        isA<ApiTransportException>().having(
          (e) => e.kind,
          'kind',
          ApiTransportFailure.invalidResponse,
        ),
      ),
    );
  });
  test('a 401 handshake clears only the current credential', () async {
    final server = await wsFixture((request) async {
      request.response.statusCode = 401;
      await request.response.close();
    });
    final store = MemoryTokenStore();
    final client = await streamClient(server, store: store);
    await expectLater(
      client.notifications.watch(),
      throwsA(isA<ApiUnauthorizedException>()),
    );
    expect(await store.read(), isNull);
    expect(client.auth.session, isNull);
  });
  test('pending handshake has an absolute deadline', () async {
    final received = Completer<void>();
    final server = await wsFixture((request) async {
      received.complete();
      await request.drain<void>();
    });
    final client = await streamClient(server);
    final watch = expectLater(
      client.notifications.watch(timeout: const Duration(milliseconds: 80)),
      throwsA(
        isA<ApiTransportException>().having(
          (e) => e.kind,
          'kind',
          ApiTransportFailure.timeout,
        ),
      ),
    );
    await received.future;
    await watch;
  });
  test(
    'session clearing cancels a pending handshake before its deadline',
    () async {
      final received = Completer<void>();
      final server = await wsFixture((request) async {
        received.complete();
        await request.drain<void>();
      });
      final client = await streamClient(server);
      final watch = expectLater(
        client.notifications.watch(),
        throwsA(isA<ApiSessionChangedException>()),
      );
      await received.future;
      await client.auth.clearSession();
      await watch.timeout(const Duration(seconds: 1));
    },
  );
  test('client disposal cancels and awaits a pending handshake', () async {
    final received = Completer<void>();
    final server = await wsFixture((request) async {
      received.complete();
      await request.drain<void>();
    });
    final client = await streamClient(server);
    final watch = expectLater(
      client.notifications.watch(),
      throwsA(isA<ApiSessionChangedException>()),
    );
    await received.future;
    await client.close().timeout(const Duration(seconds: 1));
    await watch;
  });
  test(
    'binary or malformed event data fails closed with sanitized errors',
    () async {
      for (final message in <Object>[
        [1, 2, 3],
        '{"secret":"$tokenA"}',
        jsonEncode({
          'event': 'message',
          'data': {'deep': _nested(18)},
        }),
      ]) {
        final connected = Completer<WebSocket>();
        final server = await wsFixture((request) async {
          connected.complete(await upgrade(request));
        });
        final client = await streamClient(server);
        final connection = await client.notifications.watch();
        final checked = expectLater(
          connection.events,
          emitsError(
            isA<ApiTransportException>().having(
              (e) => e.toString(),
              'diagnostics',
              isNot(contains(tokenA)),
            ),
          ),
        );
        (await connected.future).add(message);
        await checked;
        await connection.done.timeout(const Duration(seconds: 3));
      }
    },
  );
  test(
    'oversized frames close the connection without delivering payload',
    () async {
      final connected = Completer<WebSocket>();
      final server = await wsFixture((request) async {
        connected.complete(await upgrade(request));
      });
      final client = await streamClient(server);
      final connection = await client.notifications.watch();
      var delivered = 0;
      final subscription = connection.events.listen(
        (_) => delivered++,
        onError: (Object _) {},
      );
      addTearDown(subscription.cancel);
      (await connected.future).add(
        jsonEncode({
          'event': 'large',
          'data': {'body': 'x' * 20000},
        }),
      );
      await connection.done.timeout(const Duration(seconds: 3));
      expect(delivered, 0);
    },
  );
  test('paused subscriber backlog is capped at 32 events', () async {
    final connected = Completer<WebSocket>();
    final server = await wsFixture((request) async {
      connected.complete(await upgrade(request));
    });
    final client = await streamClient(server);
    final connection = await client.notifications.watch();
    final errors = <Object>[];
    var delivered = 0;
    final subscription = connection.events.listen(
      (_) => delivered++,
      onError: errors.add,
    );
    subscription.pause();
    final socket = await connected.future;
    for (var i = 0; i < 40; i++) {
      socket.add(
        jsonEncode({
          'event': 'notification.created',
          'data': {'index': i},
        }),
      );
    }
    await connection.done.timeout(const Duration(seconds: 3));
    subscription.resume();
    await Future<void>.delayed(Duration.zero);
    expect(delivered, 0);
    expect(
      errors.single,
      isA<ApiTransportException>().having(
        (e) => e.kind,
        'kind',
        ApiTransportFailure.oversized,
      ),
    );
    await subscription.cancel();
  });
  test(
    'close destroys an upgraded peer that never acknowledges a close frame',
    () async {
      final peerClosed = Completer<void>();
      final server = await wsFixture((request) async {
        final key = request.headers.value('sec-websocket-key')!;
        request.response.statusCode = 101;
        request.response.headers
          ..set('connection', 'Upgrade')
          ..set('upgrade', 'websocket')
          ..set(
            'sec-websocket-accept',
            base64Encode(
              sha1
                  .convert(
                    utf8.encode('${key}258EAFA5-E914-47DA-95CA-C5AB0DC85B11'),
                  )
                  .bytes,
            ),
          );
        final raw = await request.response.detachSocket();
        addTearDown(raw.destroy);
        raw.listen(
          (_) {},
          onError: (Object _) {},
          onDone: () {
            if (!peerClosed.isCompleted) peerClosed.complete();
          },
        );
      });
      final client = await streamClient(server);
      final connection = await client.notifications.watch();
      await connection.close().timeout(const Duration(seconds: 3));
      await peerClosed.future.timeout(const Duration(seconds: 1));
    },
  );
}

Object? _nested(int depth) =>
    depth == 0 ? null : {'nested': _nested(depth - 1)};
