import 'dart:io';

import 'package:laravel_dart_framework/auth.dart';
import 'package:laravel_dart_framework/database.dart';
import 'package:laravel_dart_framework/laravel.dart';
import 'package:laravel_dart_framework/testing.dart';
import 'package:test/test.dart';

Future<TestClient> _client(List<String> trusted) => TestClient.start(
  Application.configure(
    middleware: [TrustedProxies(trusted).middleware],
    routes: (router) {
      router.get(
        '/peer',
        (request) => Response.json({
          'peer': request.peerAddress,
          'socket': request.socketPeerAddress,
        }),
      );
    },
  ),
);

void main() {
  test('proxy trust is exact numeric allowlist; canonical forms match', () {
    for (final invalid in [
      '*',
      '127.0.0.0/8',
      'localhost',
      '',
      '0.0.0.0',
      '::',
      '127.0.0.1:80',
      '[::1]',
      'fe80::1%lo',
    ]) {
      expect(() => TrustedProxies([invalid]), throwsArgumentError);
    }
    expect(
      () => TrustedProxies(List.filled(65, '127.0.0.1')),
      throwsArgumentError,
    );
    expect(ClientAddress(InternetAddress('0:0:0:0:0:0:0:1')).value, '::1');
    expect(
      ClientAddress(InternetAddress('::ffff:127.0.0.1')).value,
      '127.0.0.1',
    );
  });

  test('direct untrusted callers cannot spoof their rate-limit peer', () async {
    final client = await _client(['10.0.0.1']);
    addTearDown(client.close);
    for (final forged in [
      '198.51.100.8',
      'malformed, unknown',
      List.filled(17, '1.1.1.1').join(','),
    ]) {
      final response = await client.request(
        'GET',
        '/peer',
        headers: {'x-forwarded-for': forged},
      );
      expect(response.status, 200);
      expect(response.json(), {'peer': '127.0.0.1', 'socket': '127.0.0.1'});
    }
  });

  test(
    'trusted chain walks right to left; never trusts a spoofed left prefix',
    () async {
      final client = await _client([
        '::ffff:127.0.0.1',
        '10.0.0.2',
        '0:0:0:0:0:0:0:1',
      ]);
      addTearDown(client.close);
      final result = await client.request(
        'GET',
        '/peer',
        headers: {'x-forwarded-for': '192.0.2.9, 198.51.100.8, ::1, 10.0.0.2'},
      );
      expect(result.status, 200);
      expect(result.json(), {'peer': '198.51.100.8', 'socket': '127.0.0.1'});
      final direct = await client.request('GET', '/peer');
      expect(direct.json(), {'peer': '127.0.0.1', 'socket': '127.0.0.1'});
    },
  );

  test(
    'malformed or excessive trusted forwarding headers fail closed',
    () async {
      final client = await _client(['127.0.0.1']);
      addTearDown(client.close);
      for (final header in [
        '',
        'unknown',
        '198.51.100.8,',
        '198.51.100.8:80',
        '[::1]',
        '0.0.0.0',
        List.filled(17, '1.1.1.1').join(','),
        List.filled(1025, '1').join(),
      ]) {
        final result = await client.request(
          'GET',
          '/peer',
          headers: {'x-forwarded-for': header},
        );
        expect(
          result.status,
          400,
          reason: 'Must reject malformed/oversized chain.',
        );
      }
    },
  );

  test(
    'SQL rate limiter separates resolved clients behind one trusted socket',
    () async {
      final db = SqliteConnection(SqliteConfig(path: ':memory:'));
      addTearDown(db.close);
      await const CreateRateLimits().up(db);
      final limiter = SqlRateLimiter(() => db);
      final client = await TestClient.start(
        Application.configure(
          middleware: [
            TrustedProxies(['127.0.0.1']).middleware,
          ],
          routes: (router) {
            router.get('/limited', (request) async {
              await limiter.require(
                'peer:${request.peerAddress}',
                limit: 1,
                window: const Duration(minutes: 1),
              );
              return Response.text('ok');
            });
          },
        ),
      );
      addTearDown(client.close);
      Future<TestResponse> hit(String address) => client.request(
        'GET',
        '/limited',
        headers: {'x-forwarded-for': address},
      );
      expect((await hit('198.51.100.8')).status, 200);
      expect((await hit('198.51.100.8')).status, 429);
      expect((await hit('198.51.100.9')).status, 200);
    },
  );
}
