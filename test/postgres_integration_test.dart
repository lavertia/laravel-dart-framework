import 'dart:io';

import 'package:laravel_dart_framework/database.dart';
import 'package:laravel_dart_framework/laravel.dart';
import 'package:test/test.dart';

final class CreateUsers extends Migration {
  const CreateUsers();
  @override
  String get name => '0001_create_users';
  @override
  Future<void> up(DatabaseSession tx) async {
    await Schema(tx).create('users', (table) {
      table.id();
      table.text('name');
      table.text('email', unique: true);
      table.timestamp('deleted_at', nullable: true);
    });
    await Schema(tx).index('users_name_idx', 'users', ['name']);
  }

  @override
  Future<void> down(DatabaseSession tx) => Schema(tx).drop('users');
}

final class CreateNotes extends Migration {
  const CreateNotes({this.fail = false});
  final bool fail;
  @override
  String get name => '0002_create_notes';
  @override
  Future<void> up(DatabaseSession tx) async {
    await Schema(tx).create('notes', (table) {
      table.id();
      table.text('body');
    });
    if (fail) throw StateError('Migration failure');
  }

  @override
  Future<void> down(DatabaseSession tx) => Schema(tx).drop('notes');
}

void main() {
  final enabled = Platform.environment['RUN_POSTGRES_TESTS'] == '1';
  group(
    'PostgreSQL integration',
    () {
      late DatabaseManager manager;
      late DatabaseConnection db;
      setUp(() async {
        final config = PostgresConfig.fromEnvironment(
          Environment.load(path: null),
        );
        if (!config.database.endsWith('_test')) {
          throw StateError(
            'Integration tests require a dedicated _test database.',
          );
        }
        manager = DatabaseManager({
          'default': () => PostgresConnection(config),
        });
        db = manager.connection();
        await db.execute('DROP TABLE IF EXISTS notes');
        await db.execute('DROP TABLE IF EXISTS users');
        await db.execute('DROP TABLE IF EXISTS laravel_migrations');
      });
      tearDown(() => manager.close());

      test(
        'migrations, typed CRUD, pagination, transaction rollback and guards',
        () async {
          final migrator = Migrator(db, [const CreateUsers()]);
          expect(await migrator.migrate(), ['0001_create_users']);
          expect(await migrator.migrate(), isEmpty);
          expect((await migrator.status()).single.applied, isTrue);

          final users = manager.table('users');
          final input = "Robert'); DROP TABLE users; --";
          final user = await users.insert({
            'name': input,
            'email': 'a@example.test',
          });
          expect(user['name'], input);
          final id = user['id'] as int;
          final typed = ModelQuery(users, (row) => row['name'] as String);
          expect(await typed.where('id', id).first(), input);
          await users.insert({'name': 'Second', 'email': 'b@example.test'});
          final page = await typed.orderBy('id').paginate(perPage: 1);
          expect(page.items, [input]);
          expect(page.total, 2);
          expect(page.lastPage, 2);
          expect(await users.where('id', id).update({'name': 'Updated'}), 1);
          expect((await users.where('id', id).first())?['name'], 'Updated');
          expect(await users.where('deleted_at', null).count(), 2);

          DatabaseSession? expired;
          await expectLater(
            db.transaction<void>((tx) async {
              expired = tx;
              await QueryBuilder(
                tx,
                'users',
              ).insert({'name': 'Rollback', 'email': 'r@example.test'});
              await expectLater(db.execute('SELECT 1'), throwsStateError);
              await expectLater(
                db.transaction<void>((_) async {}),
                throwsStateError,
              );
              throw StateError('rollback');
            }),
            throwsStateError,
          );
          expect(await users.count(), 2);
          await expectLater(expired!.execute('SELECT 1'), throwsStateError);
          expect(await users.where('id', id).delete(), 1);
          expect(await users.count(), 1);
          expect(await migrator.rollback(), ['0001_create_users']);
          expect((await migrator.status()).single.applied, isFalse);
        },
      );

      test(
        'failed batch rolls back DDL and history; concurrent runs serialize',
        () async {
          final failing = Migrator(db, [
            const CreateUsers(),
            const CreateNotes(fail: true),
          ]);
          await expectLater(failing.migrate(), throwsStateError);
          final tables = await db.execute(
            "SELECT to_regclass('public.users') AS users",
          );
          expect(tables.rows.single['users'], isNull);
          final migrator = Migrator(db, [
            const CreateUsers(),
            const CreateNotes(),
          ]);
          final results = await Future.wait([
            migrator.migrate(),
            migrator.migrate(),
          ]);
          expect(results.map((x) => x.length).toList()..sort(), [0, 2]);
          expect(await migrator.rollback(), [
            '0002_create_notes',
            '0001_create_users',
          ]);
        },
      );

      test('provider closes its named pool on application shutdown', () async {
        final app = Application.configure(
          providers: [DatabaseServiceProvider(manager)],
          routes: (_) {},
        );
        await app.boot();
        expect(app.container.make<DatabaseManager>(), same(manager));
        await app.shutdown();
        expect(() => manager.connection(), throwsStateError);
        await expectLater(db.execute('SELECT 1'), throwsStateError);
      });
    },
    skip: enabled
        ? false
        : 'Set RUN_POSTGRES_TESTS=1 for a dedicated PostgreSQL test database.',
  );
}
