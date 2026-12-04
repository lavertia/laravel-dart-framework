import 'dart:io';

import 'package:laravel_dart_framework/auth.dart';
import 'package:laravel_dart_framework/database.dart';
import 'package:laravel_dart_framework/laravel.dart';
import 'package:laravel_dart_framework/testing.dart';
import 'package:test/test.dart';

DatabaseConnection testConnection(String driver) {
  final env = Platform.environment;
  if (driver == 'sqlite')
    return SqliteConnection(SqliteConfig(path: ':memory:'));
  if (driver == 'postgres') {
    final config = PostgresConfig.fromEnvironment(Environment.load(path: null));
    if (!config.database.endsWith('_test'))
      throw StateError('Dedicated test database required.');
    return PostgresConnection(config);
  }
  final database = env['MYSQL_DATABASE']!;
  if (!database.endsWith('_test'))
    throw StateError('Dedicated test database required.');
  return MysqlConnection(
    MysqlConfig(
      host: env['MYSQL_HOST']!,
      database: database,
      username: env['MYSQL_USERNAME']!,
      password: env['MYSQL_PASSWORD']!,
      port: int.parse(env['MYSQL_PORT']!),
      tls: true,
      caFile: env['MYSQL_SSL_CA']!,
    ),
  );
}

bool driverEnabled(String driver) =>
    driver == 'sqlite' ||
    Platform.environment[driver == 'postgres'
            ? 'RUN_POSTGRES_TESTS'
            : 'RUN_MYSQL_TESTS'] ==
        '1';

void main() {
  test(
    'Argon2id hashes use unique salts, fixed cost and reject invalid strings',
    () async {
      final hasher = PasswordHasher(maxConcurrent: 1);
      final first = hasher.hash('strong test password');
      await expectLater(hasher.hash('other'), throwsA(isA<PasswordBusy>()));
      final a = await first;
      final b = await hasher.hash('strong test password');
      expect(a, startsWith(r'$argon2id$v=19$m=19456,t=2,p=1$'));
      expect(a, isNot(b));
      expect(await hasher.verify('strong test password', a), isTrue);
      expect(await hasher.verify('wrong password', a), isFalse);
      expect(
        await hasher.verify(
          'strong test password',
          a.replaceFirst('19456', '999999999'),
        ),
        isFalse,
      );
      expect(await hasher.verify('x', 'malformed'), isFalse);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  for (final driver in ['sqlite', 'postgres', 'mysql']) {
    test(driver + ': hashed persistent tokens, expiry, revocation and active-subject check', () async {
      final db = testConnection(driver);
      addTearDown(() async {
        try {
          await db.execute('DROP TABLE IF EXISTS auth_tokens');
        } finally {
          await db.close();
        }
      });
      await db.execute('DROP TABLE IF EXISTS auth_tokens');
      // Do not share the migration ledger with parallel database integration files.
      await const CreateAuthTokens().up(db);
      var now = DateTime.utc(2026, 12, 4);
      final service = TokenService(SqlTokenStore(db), clock: () => now);
      final issued = await service.issue('user:7', [
        'profile:read',
      ], ttl: const Duration(minutes: 1));
      final stored = (await QueryBuilder(db, 'auth_tokens').get()).single;
      expect(stored['digest'], matches(RegExp(r'^[a-f0-9]{64}$')));
      expect(stored.values, isNot(contains(issued.plaintext)));
      expect(
        (await service.authenticate(
          issued.plaintext,
          activeSubject: (_) => true,
        ))?.subject,
        'user:7',
      );
      expect(
        await service.authenticate(
          issued.plaintext,
          activeSubject: (_) => false,
        ),
        isNull,
      );
      expect(
        await service.authenticate('bad-token', activeSubject: (_) => true),
        isNull,
      );
      now = now.add(const Duration(minutes: 1));
      expect(
        await service.authenticate(
          issued.plaintext,
          activeSubject: (_) => true,
        ),
        isNull,
      );
      final second = await service.issue('user:7', ['profile:read']);
      expect(await service.revoke(second.plaintext), isTrue);
      expect(await service.revoke(second.plaintext), isFalse);
      expect(
        await service.authenticate(
          second.plaintext,
          activeSubject: (_) => true,
        ),
        isNull,
      );
      final third = await service.issue('user:7', []);
      expect(await service.revokeSubject('user:7'), 2);
      expect(
        await service.authenticate(third.plaintext, activeSubject: (_) => true),
        isNull,
      );
    }, skip: driverEnabled(driver) ? false : 'Database integration disabled.');
  }

  test('bearer middleware isolates concurrent identities and policies deny by default', () async {
    final db = SqliteConnection(SqliteConfig(path: ':memory:'));
    addTearDown(db.close);
    await Migrator(db, [const CreateAuthTokens()]).migrate();
    final service = TokenService(SqlTokenStore(db));
    final alice = await service.issue('alice', ['profile:read']);
    final bob = await service.issue('bob', ['profile:read']);
    final noAbility = await service.issue('alice', []);
    final guard = BearerAuth(
      service,
      activeSubject: (s) => s == 'alice' || s == 'bob',
    );
    final app = Application.configure(
      routes: (r) {
        r.get('/private/{owner}', (request) async {
          await Gate.authorize(
            request,
            'profile:read',
            request.params['owner']!,
            (principal, owner) => principal.subject == owner,
          );
          return Response.json({'subject': Gate.principal(request).subject});
        }, middleware: [guard.middleware]);
      },
    );
    final client = await TestClient.start(app);
    addTearDown(client.close);
    Future<TestResponse> read(String owner, String token) => client.request(
      'GET',
      '/private/' + owner,
      headers: {'authorization': 'Bearer ' + token},
    );
    final missing = await client.request('GET', '/private/alice');
    expect(missing.status, 401);
    expect(missing.headers['www-authenticate'], ['Bearer']);
    final forbidden = await read('alice', noAbility.plaintext);
    expect(forbidden.status, 403);
    expect(forbidden.headers['cache-control'], ['no-store']);
    expect((await read('alice', bob.plaintext)).status, 403);
    expect(
      (await read(
        'alice',
        alice.plaintext + ', Bearer ' + bob.plaintext,
      )).status,
      401,
    );
    final responses = await Future.wait([
      read('alice', alice.plaintext),
      read('bob', bob.plaintext),
    ]);
    expect(responses.map((response) => response.json()), [
      {'subject': 'alice'},
      {'subject': 'bob'},
    ]);
    expect(responses.every((response) => response.status == 200), isTrue);
  });
}
