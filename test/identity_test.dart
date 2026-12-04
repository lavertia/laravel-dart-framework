import 'dart:io';

import 'package:laravel_dart_framework/auth.dart';
import 'package:laravel_dart_framework/database.dart';
import 'package:laravel_dart_framework/laravel.dart';
import 'package:laravel_dart_framework/testing.dart';
import 'package:test/test.dart';

const password = 'first sufficiently long test password';
const replacement = 'different sufficiently long test password';
const migrations = <Migration>[
  CreateAuthTokens(),
  CreateIdentity(),
  CreateAuthSessions(),
  CreateRateLimits(),
];

DatabaseConnection connect(String driver) {
  final e = Platform.environment;
  if (driver == 'sqlite')
    return SqliteConnection(SqliteConfig(path: ':memory:'));
  if (driver == 'postgres') {
    final config = PostgresConfig.fromEnvironment(Environment.load(path: null));
    if (!config.database.endsWith('_test'))
      throw StateError('Dedicated test database required.');
    return PostgresConnection(config);
  }
  final name = e['MYSQL_DATABASE']!;
  if (!name.endsWith('_test'))
    throw StateError('Dedicated test database required.');
  return MysqlConnection(
    MysqlConfig(
      host: e['MYSQL_HOST']!,
      database: name,
      username: e['MYSQL_USERNAME']!,
      password: e['MYSQL_PASSWORD']!,
      port: int.parse(e['MYSQL_PORT']!),
      tls: true,
      caFile: e['MYSQL_SSL_CA']!,
    ),
  );
}

Future<void> cleanup(DatabaseSession db) async {
  for (final name in [
    'identity_challenges',
    'identity_users',
    'auth_tokens',
    'auth_sessions',
    'rate_limits',
  ]) {
    await db.execute(
      'DROP TABLE IF EXISTS ' + quoteIdentifier(name, dialect: dialectOf(db)),
    );
  }
}

Roles roles() => Roles({
  'member': ['profile:read'],
  'admin': ['profile:read', 'products:write'],
}, defaultRole: 'member');

Matcher status(int code) =>
    isA<HttpFailure>().having((e) => e.status, 'status', code);

void main() {
  for (final driver in ['sqlite', 'postgres', 'mysql']) {
    final enabled =
        driver == 'sqlite' ||
        Platform.environment[driver == 'postgres'
                ? 'RUN_POSTGRES_TESTS'
                : 'RUN_MYSQL_TESTS'] ==
            '1';
    group(
      driver + ' identity',
      () {
        late DatabaseConnection db;
        late DateTime now;
        late List<IdentityNotice> notices;
        late IdentityService identity;
        setUp(() async {
          db = connect(driver);
          await cleanup(db);
          for (final migration in migrations) {
            await migration.up(db);
          }
          now = DateTime.utc(2026, 12, 4);
          notices = [];
          identity = IdentityService(
            () => db,
            roles: roles(),
            clock: () => now,
            delivery: (notice) async {
              notices.add(notice);
            },
          );
        });
        tearDown(() async {
          try {
            await cleanup(db);
          } finally {
            await db.close();
          }
        });

        test('registration, verification, password reset, stamp revocation and roles', () async {
          await identity.register(
            ' Alice@Example.test ',
            password,
            peer: 'peer',
          );
          expect(notices.single.email, 'alice@example.test');
          final first = notices.single.token;
          await identity.register('alice@example.test', password, peer: 'peer');
          expect(notices.length, 1);
          await expectLater(
            identity.login('alice@example.test', password, peer: 'peer'),
            throwsA(status(401)),
          );
          await identity.requestChallenge(
            'alice@example.test',
            IdentityPurpose.verify,
            peer: 'peer',
          );
          final second = notices.last.token;
          expect(
            await identity.verifyEmail(first, replacement, peer: 'peer'),
            isFalse,
          );
          expect(
            await identity.verifyEmail(second, replacement, peer: 'peer'),
            isTrue,
          );
          expect(
            await identity.verifyEmail(second, replacement, peer: 'peer'),
            isFalse,
          );
          await expectLater(
            identity.login('alice@example.test', password, peer: 'peer'),
            throwsA(status(401)),
          );
          final bearer = await identity.login(
            'alice@example.test',
            replacement,
            peer: 'peer',
          );
          final session = await identity.login(
            'alice@example.test',
            replacement,
            peer: 'peer',
            kind: CredentialKind.session,
          );
          expect(bearer.account.role, 'member');
          expect(
            bearer.account.toJson().keys,
            isNot(contains('password_hash')),
          );
          expect(
            (await identity.authenticate(
              bearer.token.plaintext,
              CredentialKind.bearer,
            ))?.principal.can('profile:read'),
            isTrue,
          );
          expect(
            await identity.authenticate(
              bearer.token.plaintext,
              CredentialKind.session,
            ),
            isNull,
          );
          expect(
            await identity.authenticate(
              session.token.plaintext,
              CredentialKind.bearer,
            ),
            isNull,
          );
          expect(
            (await QueryBuilder(db, 'auth_sessions').get()).single.values,
            isNot(contains(session.token.plaintext)),
          );
          await identity.requestChallenge(
            'absent@example.test',
            IdentityPurpose.reset,
            peer: 'peer',
          );
          expect(notices.length, 2);
          await identity.requestChallenge(
            'alice@example.test',
            IdentityPurpose.reset,
            peer: 'peer',
          );
          final proof = notices.last.token;
          final reset = await Future.wait([
            identity.resetPassword(proof, password, peer: 'peer'),
            identity.resetPassword(proof, password, peer: 'peer'),
          ]);
          expect(reset.where((v) => v).length, 1);
          expect(
            await identity.authenticate(
              bearer.token.plaintext,
              CredentialKind.bearer,
            ),
            isNull,
          );
          expect(
            await identity.authenticate(
              session.token.plaintext,
              CredentialKind.session,
            ),
            isNull,
          );
          now = now.add(const Duration(minutes: 2));
          final restored = await identity.login(
            'alice@example.test',
            password,
            peer: 'peer',
          );
          await identity.setRole(restored.account.id, 'admin');
          expect(
            await identity.authenticate(
              restored.token.plaintext,
              CredentialKind.bearer,
            ),
            isNull,
          );
          final admin = await identity.login(
            'alice@example.test',
            password,
            peer: 'peer',
          );
          expect(
            (await identity.authenticate(
              admin.token.plaintext,
              CredentialKind.bearer,
            ))?.principal.can('products:write'),
            isTrue,
          );
          await identity.setEnabled(admin.account.id, false);
          expect(
            await identity.authenticate(
              admin.token.plaintext,
              CredentialKind.bearer,
            ),
            isNull,
          );
        }, timeout: const Timeout(Duration(minutes: 2)));

        test(
          'shared limiter admits exactly the limit under concurrent calls',
          () async {
            final limits = [
              identity.limiter,
              SqlRateLimiter(() => db, clock: () => now),
            ];
            final results = await Future.wait(
              List.generate(
                12,
                (i) => limits[i % 2].hit(
                  'shared',
                  limit: 4,
                  window: const Duration(seconds: 10),
                ),
              ),
            );
            expect(results.where((r) => r.allowed).length, 4);
            expect(
              results
                  .where((r) => !r.allowed)
                  .every((r) => r.retryAfterSeconds == 10),
              isTrue,
            );
            now = now.add(const Duration(seconds: 10));
            expect(
              (await limits.first.hit(
                'shared',
                limit: 4,
                window: const Duration(seconds: 10),
              )).allowed,
              isTrue,
            );
            now = now.add(const Duration(seconds: 10));
            expect(await limits.first.pruneExpired(), 1);
          },
        );
      },
      skip: enabled
          ? false
          : 'Requires dedicated database integration instance.',
    );
  }

  test(
    'HTTP login, cookie rotation, CSRF, logout, role policy and rate limit',
    () async {
      final db = SqliteConnection(SqliteConfig(path: ':memory:'));
      addTearDown(db.close);
      for (final migration in migrations) {
        await migration.up(db);
      }
      final identity = IdentityService(() => db, roles: roles());
      await identity.provision('user@example.test', password);
      final sessions = SessionConfig('https://app.example.test');
      final app = Application.configure(
        routes: (r) {
          r.group(
            '/identity',
            IdentityRoutes(identity, sessions: sessions).register,
          );
          r.post(
            '/write',
            (_) => Response.json({'ok': true}),
            middleware: [
              IdentityGuard(identity).middleware,
              Gate.ability('products:write'),
            ],
          );
        },
      );
      final client = await TestClient.start(app);
      addTearDown(client.close);
      const input = {'email': 'user@example.test', 'password': password};
      final denied = await client.request(
        'POST',
        '/identity/session/login',
        json: input,
      );
      expect(denied.status, 403);
      const origin = 'https://app.example.test';
      final session = await client.request(
        'POST',
        '/identity/session/login',
        json: input,
        headers: {'origin': origin},
      );
      expect(session.status, 200);
      final cookieHeader = session.headers['set-cookie']!.single;
      expect(cookieHeader, startsWith('__Host-ld_session=ls_'));
      expect(cookieHeader, contains('Secure'));
      expect(cookieHeader, contains('HttpOnly'));
      expect(cookieHeader, contains('SameSite=Lax'));
      final cookie = cookieHeader.split(';').first;
      final csrf = (session.json() as Map)['csrf_token'] as String;
      expect(
        (await client.request(
          'GET',
          '/identity/session/me',
          headers: {'cookie': cookie},
        )).status,
        200,
      );
      expect(
        (await client.request(
          'POST',
          '/identity/session/logout',
          headers: {'cookie': cookie, 'origin': origin},
        )).status,
        403,
      );
      expect(
        (await client.request(
          'POST',
          '/identity/session/logout',
          headers: {
            'cookie': cookie,
            'origin': 'https://evil.test',
            'x-csrf-token': csrf,
          },
        )).status,
        403,
      );
      final newSession = await client.request(
        'POST',
        '/identity/session/login',
        json: input,
        headers: {'origin': origin, 'cookie': cookie},
      );
      final newCookie = newSession.headers['set-cookie']!.single
          .split(';')
          .first;
      final newCsrf = (newSession.json() as Map)['csrf_token'] as String;
      expect(newCookie, isNot(cookie));
      expect(
        (await client.request(
          'GET',
          '/identity/session/me',
          headers: {'cookie': cookie},
        )).status,
        401,
      );
      expect(
        (await client.request(
          'POST',
          '/identity/session/logout',
          headers: {
            'cookie': newCookie,
            'origin': origin,
            'x-csrf-token': csrf,
          },
        )).status,
        403,
      );
      final loggedOut = await client.request(
        'POST',
        '/identity/session/logout',
        headers: {
          'cookie': newCookie,
          'origin': origin,
          'x-csrf-token': newCsrf,
        },
      );
      expect(loggedOut.status, 204);
      expect(loggedOut.headers['set-cookie']!.single, contains('Max-Age=0'));
      expect(
        (await client.request(
          'GET',
          '/identity/session/me',
          headers: {'cookie': newCookie},
        )).status,
        401,
      );
      final login = await client.request(
        'POST',
        '/identity/login',
        json: input,
      );
      expect(login.status, 200);
      final token = (login.json() as Map)['token'] as String;
      final auth = {'authorization': 'Bearer ' + token};
      expect(
        (await client.request('POST', '/write', headers: auth)).status,
        403,
      );
      expect(
        (await client.request(
          'POST',
          '/identity/password/change',
          headers: auth,
          json: {'current_password': password, 'password': replacement},
        )).status,
        204,
      );
      expect(
        (await client.request('GET', '/identity/me', headers: auth)).status,
        401,
      );
      for (var i = 0; i < 2; i++) {
        expect(
          (await client.request('POST', '/identity/login', json: input)).status,
          401,
        );
      }
      final throttled = await client.request(
        'POST',
        '/identity/login',
        json: input,
      );
      expect(throttled.status, 429);
      expect(throttled.headers['retry-after'], isNotEmpty);
      expect(throttled.headers['cache-control'], ['no-store']);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test('session config rejects insecure nonloopback origins', () {
    expect(
      () =>
          SessionConfig('http://app.example.test', allowInsecureLoopback: true),
      throwsArgumentError,
    );
    expect(
      () => SessionConfig('https://app.example.test/path'),
      throwsArgumentError,
    );
    expect(
      SessionConfig(
        'http://127.0.0.1:8080',
        allowInsecureLoopback: true,
      ).cookieName,
      'ld_session_dev',
    );
  });
}
