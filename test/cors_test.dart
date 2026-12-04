import 'package:laravel_dart_framework/laravel.dart';
import 'package:laravel_dart_framework/testing.dart';
import 'package:test/test.dart';

void main() {
  test('header removal preserves ordinary and upgrade responses', () {
    final response = Response.json({'value': 1}, status: 201)
        .withHeader('x-keep', 'yes')
        .withHeader('access-control-allow-credentials', 'true')
        .withoutHeader('Access-Control-Allow-Credentials');
    expect(response.status, 201);
    expect(response.body, '{"value":1}');
    expect(response.headers['x-keep'], 'yes');
    expect(response.headers['content-type'], 'application/json; charset=utf-8');
    expect(response.headers['access-control-allow-credentials'], isNull);
    final upgrade = Response.websocket((_) async {});
    final filtered = upgrade
        .withHeader('x-remove', 'yes')
        .withoutHeader('X-REMOVE');
    expect(filtered.onUpgrade, same(upgrade.onUpgrade));
    expect(filtered.status, 101);
    expect(filtered.headers, upgrade.headers);
  });
  test('CORS requires exact bounded origins and explicit local HTTP', () {
    for (final origin in [
      '*',
      'https://*.example.test',
      'null',
      'https://',
      'https://app.test/',
      'https://user:secret@app.test',
      'https://app.test?x=1',
      'https://app.test#x',
      'http://app.test',
      'http://127.0.0.1',
    ]) {
      expect(() => CorsPolicy(origins: [origin]), throwsArgumentError);
    }
    expect(() => CorsPolicy(origins: []), throwsArgumentError);
    expect(
      () => CorsPolicy(origins: ['https://app.test'], headers: ['cookie']),
      throwsArgumentError,
    );
    expect(
      () => CorsPolicy(origins: ['https://app.test'], pathPrefixes: ['/']),
      throwsArgumentError,
    );
    expect(
      CorsPolicy(
        origins: ['http://127.0.0.1:7357'],
        allowLocalHttp: true,
      ).origins,
      {'http://127.0.0.1:7357'},
    );
  });

  group('HTTP policy', () {
    late TestClient client;
    var mutations = 0;
    setUp(() async {
      mutations = 0;
      client = await TestClient.start(
        Application.configure(
          middleware: [
            CorsPolicy(origins: ['https://app.test']).middleware,
          ],
          routes: (router) {
            router.get('/up', (_) => Response.text('ok'));
            router.get('/apiary', (_) => Response.text('outside'));
            router.get(
              '/api/products',
              (_) =>
                  Response.json({'data': []})
                      .withHeader('vary', 'Accept-Encoding'),
            );
            router.get(
              '/api/downstream-credentials',
              (_) =>
                  Response.json({'data': []})
                      .withHeader('access-control-allow-credentials', 'true'),
            );
            router.post('/api/products', (_) {
              mutations++;
              return Response.json({'id': 1}, status: 201);
            });
            router.get(
              '/api/private',
              (_) => throw const HttpFailure(401, 'Unauthenticated.'),
            );
            router.get(
              '/api/limited',
              (_) => throw const HttpFailure(
                429,
                'Too many requests.',
                headers: {'retry-after': '60'},
              ),
            );
            router.post(
              '/api/validate',
              (_) => throw ValidationFailure({
                'name': ['Required.'],
              }),
            );
            router.get(
              '/api/fail',
              (_) => throw StateError('secret implementation detail'),
            );
          },
        ),
      );
    });
    tearDown(() => client.close());

    test('native callers and unrelated paths retain their behavior', () async {
      final native = await client.request('GET', '/api/products');
      expect(native.status, 200);
      expect(native.headers['access-control-allow-origin'], isNull);
      expect(native.headers['vary']!.join(','), contains('Origin'));
      for (final path in ['/up', '/apiary']) {
        final response = await client.request(
          'GET',
          path,
          headers: {'origin': 'https://hostile.test'},
        );
        expect(response.status, 200);
        expect(response.headers['access-control-allow-origin'], isNull);
      }
    });

    test('untrusted origins cannot reach mutations', () async {
      for (final origin in [
        'https://hostile.test',
        'https://app.test.hostile.test',
        'null',
        'https://app.test, https://hostile.test',
      ]) {
        final response = await client.request(
          'POST',
          '/api/products',
          headers: {'origin': origin},
        );
        expect(response.status, 403);
        expect(response.headers['access-control-allow-origin'], isNull);
      }
      expect(mutations, 0);
    });

    test('preflight is handled without invoking protected routes', () async {
      final response = await client.request(
        'OPTIONS',
        '/api/products',
        headers: {
          'origin': 'https://app.test',
          'access-control-request-method': 'POST',
          'access-control-request-headers': 'Authorization, Content-Type',
        },
      );
      expect(response.status, 204);
      expect(response.body, isEmpty);
      expect(response.headers['access-control-allow-origin'], [
        'https://app.test',
      ]);
      expect(response.headers['access-control-allow-credentials'], isNull);
      expect(response.headers['access-control-max-age'], ['600']);
      expect(
        response.headers['vary']!.join(','),
        contains('Access-Control-Request-Headers'),
      );
      expect(mutations, 0);
    });

    test(
      'approved origins cannot enable cookie credentials downstream',
      () async {
        final response = await client.request(
          'GET',
          '/api/downstream-credentials',
          headers: {'origin': 'https://app.test'},
        );
        expect(response.status, 200);
        expect(response.headers['access-control-allow-origin'], [
          'https://app.test',
        ]);
        expect(response.headers['access-control-allow-credentials'], isNull);
      },
    );

    test(
      'preflight rejects unsupported methods, headers and malformed lists',
      () async {
        for (final request in [
          {'access-control-request-method': 'TRACE'},
          {
            'access-control-request-method': 'POST',
            'access-control-request-headers': 'cookie',
          },
          {
            'access-control-request-method': 'POST',
            'access-control-request-headers': 'authorization,',
          },
          {
            'access-control-request-method': 'POST',
            'access-control-request-headers': 'x-admin',
          },
        ]) {
          final response = await client.request(
            'OPTIONS',
            '/api/products',
            headers: {'origin': 'https://app.test', ...request},
          );
          expect(response.status, 403);
          expect(response.headers['access-control-allow-origin'], isNull);
        }
        expect(mutations, 0);
      },
    );

    test('approved origin preserves Vary and can read safe errors', () async {
      final list = await client.request(
        'GET',
        '/api/products',
        headers: {'origin': 'https://app.test'},
      );
      expect(list.headers['vary']!.join(','), contains('Accept-Encoding'));
      expect(list.headers['vary']!.join(','), contains('Origin'));
      for (final entry in {
        '/api/private': 401,
        '/api/limited': 429,
        '/api/fail': 500,
        '/api/missing': 404,
      }.entries) {
        final response = await client.request(
          'GET',
          entry.key,
          headers: {'origin': 'https://app.test'},
        );
        expect(response.status, entry.value);
        expect(response.headers['access-control-allow-origin'], [
          'https://app.test',
        ]);
        expect(response.headers['cache-control'], ['no-store']);
        expect(response.body, isNot(contains('secret implementation')));
        if (entry.value == 429) expect(response.headers['retry-after'], ['60']);
      }
      final validation = await client.request(
        'POST',
        '/api/validate',
        headers: {'origin': 'https://app.test'},
      );
      expect(validation.status, 422);
      expect((validation.json() as Map)['errors'], {
        'name': ['Required.'],
      });
      expect(validation.headers['access-control-allow-origin'], [
        'https://app.test',
      ]);
    });
  });
}
