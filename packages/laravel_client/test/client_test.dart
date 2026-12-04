import 'dart:async';
import 'dart:convert';

import 'package:laravel_client/laravel_client.dart';
import 'package:test/test.dart';

import 'support.dart';

Matcher transportFailure(ApiTransportFailure kind) =>
    isA<ApiTransportException>().having((e) => e.kind, 'kind', kind);

void main() {
  test(
    'requires an unambiguous HTTPS API origin and explicit local HTTP flags',
    () async {
      for (final url in [
        'http://api.example.test',
        'https://api.example.test/api',
        'https://user:secret@api.example.test',
        'https://api.example.test?x=1',
        'https://api.example.test#x',
        'https://a%40b',
        'https://a%2fb',
        'https://api.example.test:0',
        'file:///x',
      ]) {
        expect(
          () => LaravelClient(baseUrl: Uri.parse(url)),
          throwsArgumentError,
          reason: url,
        );
      }
      for (final url in [
        'http://127.0.0.1:8080',
        'http://localhost:8080',
        'http://[::1]:8080',
      ]) {
        expect(
          () => LaravelClient(baseUrl: Uri.parse(url)),
          throwsArgumentError,
        );
        await LaravelClient(
          baseUrl: Uri.parse(url),
          allowInsecureLoopback: true,
        ).close();
      }
      expect(
        () => LaravelClient(
          baseUrl: Uri.parse('http://10.0.2.2:8080'),
          allowInsecureLoopback: true,
        ),
        throwsArgumentError,
      );
      await LaravelClient(
        baseUrl: Uri.parse('http://10.0.2.2:8080'),
        allowInsecureAndroidEmulator: true,
      ).close();
      expect(
        () => LaravelClient(
          baseUrl: Uri.parse('http://10.0.2.3:8080'),
          allowInsecureAndroidEmulator: true,
        ),
        throwsArgumentError,
      );
    },
  );
  test(
    'rejects absolute, traversal, and encoded separator paths before sending',
    () async {
      final transport = FakeTransport((_) => jsonResponse({}));
      final client = fakeClient(transport);
      addTearDown(client.close);
      for (final path in [
        'https://evil.test/path',
        '//evil.test/path',
        '/a/../outside',
        '/a/%2e%2e/outside',
        '/a/%2f/outside',
        '/a/%5c/outside',
        '/a/%00',
        '/a?token=foo',
        '/a#foo',
        '/a/%zz',
      ]) {
        await expectLater(
          client.requestJson('GET', path, authenticated: false),
          throwsArgumentError,
          reason: path,
        );
      }
      expect(transport.requests, isEmpty);
      await client.requestJson(
        'GET',
        '/api/a%3Ab',
        query: {'query': 'a&b=x'},
        authenticated: false,
      );
      expect(transport.requests.single.uri.path, '/api/a%3Ab');
      expect(transport.requests.single.uri.queryParameters['query'], 'a&b=x');
    },
  );
  test(
    'login, typed endpoints, and logout match actual starter wire shapes',
    () async {
      final store = MemoryTokenStore();
      final events = <AuthSession?>[];
      final transport = FakeTransport((request) {
        switch ((request.method, request.uri.path)) {
          case ('POST', '/api/identity/login'):
            expect(request.headers.containsKey('authorization'), isFalse);
            expect(jsonDecode(utf8.decode(request.body!)), {
              'email': 'a@example.test',
              'password': 'secret',
            });
            return loginResponse();
          case ('GET', '/api/identity/me'):
            return jsonResponse({'user': userA});
          case ('GET', '/api/products'):
            expect(request.uri.queryParameters, {
              'page': '2',
              'per_page': '10',
            });
            return jsonResponse({
              'data': [product],
              'total': 11,
              'current_page': 2,
              'per_page': 10,
              'last_page': 2,
            });
          case ('POST', '/api/products'):
            expect(jsonDecode(utf8.decode(request.body!)), {
              'name': 'Coffee',
              'sku': 'COF',
              'category_id': null,
            });
            return jsonResponse(product, status: 201);
          case ('PATCH', '/api/products/1'):
            expect(jsonDecode(utf8.decode(request.body!)), {'name': 'Beans'});
            return jsonResponse({...product, 'name': 'Beans'});
          case ('GET', '/api/products/1'):
            return jsonResponse(product);
          case ('DELETE', '/api/products/1'):
            return jsonResponse(null, status: 204);
          case ('GET', '/api/categories'):
            return jsonResponse({
              'data': [
                {'id': 1, 'name': 'Pantry'},
              ],
              'total': 1,
              'current_page': 1,
              'per_page': 100,
              'last_page': 1,
            });
          case ('POST', '/api/categories'):
            return jsonResponse({'id': 1, 'name': 'Pantry'}, status: 201);
          case ('GET', '/api/notifications'):
            return jsonResponse({
              'data': [
                {
                  'id': 'order:1',
                  'title': 'Ready',
                  'body': 'Collect',
                  'created_at_ms': 0,
                  'read_at_ms': null,
                },
              ],
              'unread': 1,
            });
          case ('POST', '/api/notifications/order%3A1/read'):
            return jsonResponse(null, status: 204);
          case ('POST', '/api/identity/logout'):
            return jsonResponse(null, status: 204);
          default:
            throw StateError(
              'Unexpected request ${request.method} ${request.uri.path}',
            );
        }
      });
      final client = fakeClient(transport, store: store);
      addTearDown(client.close);
      final subscription = client.auth.sessionChanges.listen(events.add);
      addTearDown(subscription.cancel);
      final session = await client.auth.login(
        email: 'a@example.test',
        password: 'secret',
      );
      expect(session.user.id, 1);
      expect(session.expiresAt, expiry);
      expect((await store.read())!.origin, client.baseUrl.origin);
      expect(session.toString(), isNot(contains(tokenA)));
      expect((await client.auth.me()).id, 1);
      expect(
        (await client.products.list(page: 2, perPage: 10)).items.single.sku,
        'COF',
      );
      expect((await client.products.create(name: 'Coffee', sku: 'COF')).id, 1);
      expect((await client.products.update(1, name: 'Beans')).name, 'Beans');
      expect((await client.products.find(1)).category, isNull);
      await client.products.delete(1);
      expect((await client.categories.list()).items.single.name, 'Pantry');
      await client.categories.create(name: 'Pantry');
      expect((await client.notifications.inbox()).unread, 1);
      await client.notifications.markRead('order:1');
      await client.auth.logout();
      expect(client.auth.session, isNull);
      expect(await store.read(), isNull);
      expect(
        transport.requests
            .skip(1)
            .every((r) => r.headers['authorization'] == 'Bearer $tokenA'),
        isTrue,
      );
      await expectLater(
        client.auth.me(),
        throwsA(isA<ApiUnauthorizedException>()),
      );
      await Future<void>.delayed(Duration.zero);
      expect(events.first!.user.id, 1);
      expect(events.last, isNull);
    },
  );
  test(
    'recovery commands use only supported routes and request fields',
    () async {
      final transport = FakeTransport(
        (r) => jsonResponse(
          null,
          status:
              r.uri.path.endsWith('/verify') || r.uri.path.endsWith('/reset')
              ? 204
              : 202,
        ),
      );
      final client = fakeClient(transport);
      addTearDown(client.close);
      await client.auth.register(email: 'a@example.test', password: 'secret');
      await client.auth.resendVerification(email: 'a@example.test');
      await client.auth.forgotPassword(email: 'a@example.test');
      await client.auth.verifyEmail(token: 'proof', password: 'secret');
      await client.auth.resetPassword(token: 'proof', password: 'secret');
      expect(transport.requests.map((r) => r.uri.path), [
        '/api/identity/register',
        '/api/identity/verification/resend',
        '/api/identity/password/forgot',
        '/api/identity/verify',
        '/api/identity/password/reset',
      ]);
      expect(
        transport.requests.every(
          (r) => !r.headers.containsKey('authorization'),
        ),
        isTrue,
      );
    },
  );
  test(
    'restore verifies matching-origin token and ignores foreign credentials',
    () async {
      final store = MemoryTokenStore();
      await store.write(savedToken());
      final transport = FakeTransport((r) {
        expect(r.headers['authorization'], 'Bearer $tokenA');
        return jsonResponse({'user': userA});
      });
      final client = fakeClient(transport, store: store);
      addTearDown(client.close);
      expect((await client.auth.restoreSession())!.user.id, 1);
      final other = fakeClient(
        transport,
        store: await _savedStore(
          savedToken(origin: 'https://other.example.test'),
        ),
      );
      addTearDown(other.close);
      expect(await other.auth.restoreSession(), isNull);
      await expectLater(
        other.auth.me(),
        throwsA(isA<ApiUnauthorizedException>()),
      );
      expect(transport.requests.length, 1);
    },
  );
  test(
    'expired persisted credential is cleared without a network request',
    () async {
      final store = await _savedStore(savedToken(expired: true));
      final transport = FakeTransport((_) => throw StateError('Must not send'));
      final client = fakeClient(transport, store: store);
      addTearDown(client.close);
      expect(await client.auth.restoreSession(), isNull);
      expect(await store.read(), isNull);
      expect(transport.requests, isEmpty);
    },
  );
  test('offline restore preserves credential while unauthorized restore removes it', () async {
    final store = await _savedStore(savedToken());
    final offline = fakeClient(
      FakeTransport((_) => throw StateError('secret $tokenA')),
      store: store,
    );
    addTearDown(offline.close);
    await expectLater(
      offline.auth.restoreSession(),
      throwsA(transportFailure(ApiTransportFailure.network)),
    );
    expect(await store.read(), isNotNull);
    final revoked = fakeClient(
      FakeTransport((_) => jsonResponse({}, status: 401)),
      store: store,
    );
    addTearDown(revoked.close);
    expect(await revoked.auth.restoreSession(), isNull);
    expect(await store.read(), isNull);
  });
  test(
    'typed errors retain only bounded validation fields and safe request id',
    () async {
      const password = 'top-secret-password';
      final transport = FakeTransport(
        (_) => jsonResponse(
          {
            'message': '$tokenA $password',
            'errors': {
              'password': ['Invalid $password\nvalue', 'again'],
              'unsafe key': ['no'],
              'long': ['x' * 800],
            },
          },
          status: 422,
          headers: {'x-request-id': 'a' * 32},
        ),
      );
      final client = fakeClient(transport);
      addTearDown(client.close);
      try {
        await client.auth.login(email: 'a@example.test', password: password);
        fail('Expected error');
      } on ApiValidationException catch (e) {
        expect(e.fields['password']!.first, 'Invalid [redacted] value');
        expect(e.fields.containsKey('unsafe key'), isFalse);
        expect(e.fields['long']!.first.length, 512);
        expect(e.requestId, 'a' * 32);
        expect(e.toString(), isNot(contains(password)));
        expect(e.toString(), isNot(contains(tokenA)));
        expect(() => e.fields.clear(), throwsUnsupportedError);
        expect(() => e.fields['password']!.clear(), throwsUnsupportedError);
      }
    },
  );
  test(
    'status mapping never exposes server messages, URLs, or transport errors',
    () async {
      final types = <int, Matcher>{
        401: isA<ApiUnauthorizedException>(),
        403: isA<ApiForbiddenException>(),
        404: isA<ApiNotFoundException>(),
        409: isA<ApiConflictException>(),
        422: isA<ApiValidationException>(),
        429: isA<ApiRateLimitException>(),
        500: isA<ApiHttpException>(),
      };
      for (final entry in types.entries) {
        final client = fakeClient(
          FakeTransport(
            (_) => jsonResponse(
              {'message': tokenA},
              status: entry.key,
              headers: {'x-request-id': tokenA, 'retry-after': '30'},
            ),
          ),
        );
        try {
          await client.requestJson('GET', '/error', authenticated: false);
          fail('Expected failure');
        } on ApiException catch (e) {
          expect(e, entry.value);
          expect(e.statusCode, entry.key);
          expect(e.requestId, isNull);
          expect(e.toString(), isNot(contains(tokenA)));
          if (e is ApiRateLimitException) expect(e.retryAfterSeconds, 30);
        } finally {
          await client.close();
        }
      }
    },
  );
  test(
    'rejects redirects, malformed JSON, and wrong response content type',
    () async {
      for (final response in [
        jsonResponse({}, status: 307),
        TransportResponse(
          statusCode: 200,
          headers: {'content-type': 'application/json'},
          body: utf8.encode('{bad'),
        ),
        TransportResponse(
          statusCode: 200,
          headers: {'content-type': 'text/html'},
          body: utf8.encode('{}'),
        ),
        TransportResponse(statusCode: 204, body: [1]),
      ]) {
        final client = fakeClient(FakeTransport((_) => response));
        await expectLater(
          client.requestJson('GET', '/bad', authenticated: false),
          throwsA(isA<ApiTransportException>()),
        );
        await client.close();
      }
    },
  );
  test(
    'request and response size limits reject before decoding or persisting',
    () async {
      final transport = FakeTransport((_) => jsonResponse('x' * 2048));
      final client = fakeClient(
        transport,
        maxResponseBytes: 1024,
        maxRequestBytes: 1024,
      );
      addTearDown(client.close);
      await expectLater(
        client.requestJson(
          'POST',
          '/large',
          body: {'value': 'x' * 2048},
          authenticated: false,
        ),
        throwsA(transportFailure(ApiTransportFailure.oversized)),
      );
      expect(transport.requests, isEmpty);
      await expectLater(
        client.requestJson('GET', '/large', authenticated: false),
        throwsA(transportFailure(ApiTransportFailure.oversized)),
      );
    },
  );
  test('total timeout cancels transport even if it never completes', () async {
    final transport = ControlledTransport();
    final client = fakeClient(
      transport,
      requestTimeout: const Duration(milliseconds: 50),
    );
    addTearDown(client.close);
    await expectLater(
      client.requestJson('GET', '/slow', authenticated: false),
      throwsA(transportFailure(ApiTransportFailure.timeout)),
    );
    expect(transport.requests.single.cancellation.isCancelled, isTrue);
    transport.responses.single.complete(jsonResponse({}));
  });
  test(
    'concurrency is bounded and client close promptly cancels in-flight work',
    () async {
      final transport = ControlledTransport();
      final client = fakeClient(transport, maxConcurrentRequests: 1);
      final pending = client.requestJson('GET', '/slow', authenticated: false);
      final checked = expectLater(
        pending,
        throwsA(transportFailure(ApiTransportFailure.cancelled)),
      );
      await transport.waitFor(1);
      await expectLater(
        client.requestJson('GET', '/second', authenticated: false),
        throwsA(isA<ApiException>()),
      );
      expect(transport.requests.length, 1);
      await client.close();
      await checked;
      expect(transport.closed, isTrue);
      transport.responses.single.complete(jsonResponse({}));
      await expectLater(
        client.requestJson('GET', '/after', authenticated: false),
        throwsA(transportFailure(ApiTransportFailure.cancelled)),
      );
      await client.close();
    },
  );
  test('invalid auth wire contract cannot store credentials', () async {
    final store = MemoryTokenStore();
    final client = fakeClient(
      FakeTransport(
        (_) => jsonResponse({
          'user': userA,
          'token': 'bad',
          'expires_at': expiry.toIso8601String(),
        }),
      ),
      store: store,
    );
    addTearDown(client.close);
    await expectLater(
      client.auth.login(email: 'a@example.test', password: 'secret'),
      throwsA(transportFailure(ApiTransportFailure.invalidResponse)),
    );
    expect(await store.read(), isNull);
    expect(client.auth.session, isNull);
  });
  test(
    'public transport and credential diagnostics redact bodies and tokens',
    () async {
      final transport = FakeTransport((_) => loginResponse());
      final client = fakeClient(transport);
      addTearDown(client.close);
      await client.auth.login(email: 'a@example.test', password: 'secret');
      expect(transport.requests.single.toString(), isNot(contains('secret')));
      expect(loginResponse().toString(), isNot(contains(tokenA)));
      expect(savedToken().toString(), isNot(contains(tokenA)));
      expect(
        () => transport.requests.single.headers.clear(),
        throwsUnsupportedError,
      );
      expect(
        () => transport.requests.single.body![0] = 0,
        throwsUnsupportedError,
      );
    },
  );
}

Future<MemoryTokenStore> _savedStore(StoredToken token) async {
  final store = MemoryTokenStore();
  await store.write(token);
  return store;
}
