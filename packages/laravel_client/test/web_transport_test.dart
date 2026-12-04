@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:laravel_client/laravel_client.dart';
import 'package:test/test.dart';

@JS('location.hostname')
external String get hostname;
@JS('document.cookie')
external set cookie(String value);

Future<LaravelClient> browserClient({
  int maxResponseBytes = 1048576,
  Duration timeout = const Duration(seconds: 3),
}) async {
  final channel = spawnHybridUri('web_fixture.dart');
  final port = await channel.stream.first as int;
  final client = LaravelClient(
    baseUrl: Uri(scheme: 'http', host: hostname, port: port),
    allowInsecureLoopback: true,
    maxResponseBytes: maxResponseBytes,
    requestTimeout: timeout,
  );
  addTearDown(client.close);
  return client;
}

void main() {
  test(
    'real browser Fetch performs bearer login/me/logout with CORS preflight',
    () async {
      final client = await browserClient();
      expect(
        (await client.auth.login(
          email: 'a@example.test',
          password: 'browser-test-secret',
        )).user.id,
        1,
      );
      expect((await client.auth.me()).email, 'a@example.test');
      await expectLater(client.notifications.watch(), throwsUnsupportedError);
      await client.auth.logout();
      expect(client.auth.session, isNull);
    },
  );
  test('browser requests omit ambient cookies', () async {
    final client = await browserClient();
    cookie = 'ambient_session=not-a-bearer; Path=/; SameSite=Lax';
    addTearDown(() {
      cookie = 'ambient_session=; Path=/; Max-Age=0';
    });
    final result = await client.requestJson(
      'GET',
      '/cookie-check',
      authenticated: false,
    ) as Map;
    expect(result['cookie'], isNull);
  });
  test(
    'Fetch redirect:error prevents a 307 password replay even on same origin',
    () async {
      final client = await browserClient();
      await expectLater(
        client.requestJson(
          'POST',
          '/redirect',
          body: {'password': 'browser-test-secret'},
          authenticated: false,
        ),
        throwsA(isA<ApiTransportException>()),
      );
      final result = await client.requestJson(
        'GET',
        '/stats',
        authenticated: false,
      ) as Map;
      expect(result['redirect_hits'], 0);
    },
  );
  test(
    'browser response bytes are bounded for buffered and streamed bodies',
    () async {
      final client = await browserClient(maxResponseBytes: 1024);
      for (final path in ['/large', '/stream']) {
        await expectLater(
          client.requestJson('GET', path, authenticated: false),
          throwsA(
            isA<ApiTransportException>().having(
              (e) => e.kind,
              'kind',
              ApiTransportFailure.oversized,
            ),
          ),
        );
      }
    },
  );
  test(
    'browser absolute deadline aborts a continuously trickling response',
    () async {
      final client = await browserClient(
        timeout: const Duration(milliseconds: 200),
      );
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
    },
  );
}
