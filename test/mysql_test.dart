import 'dart:io';

import 'package:laravel_dart_framework/database.dart';
import 'package:test/test.dart';

final class CreateItems extends Migration {
  const CreateItems({this.fail = false});
  final bool fail;
  @override
  String get name => '0001_create_items';
  @override
  Future<void> up(DatabaseSession tx) async {
    await Schema(tx).create('mysql_items', (t) {
      t.id();
      t.text('name');
      t.string('sku', unique: true);
      t.timestamps();
      t.timestamp('deleted_at', nullable: true);
    });
    if (fail) throw StateError('Interrupted migration');
  }

  @override
  Future<void> down(DatabaseSession tx) => Schema(tx).drop('mysql_items');
}

void main() {
  test('MySQL parameter and identifier grammar', () {
    final db = MysqlConnection(
      MysqlConfig(
        host: '127.0.0.1',
        database: 'test',
        username: 'test',
        password: '',
        tls: false,
      ),
    );
    addTearDown(db.close);
    final sql = QueryBuilder(
      db,
      'items',
    ).whereIn('id', [1, 2]).offset(3).toSelect();
    expect(
      sql.sql,
      'SELECT * FROM ' +
          quoteIdentifier('items', dialect: SqlDialect.mysql) +
          ' WHERE ' +
          quoteIdentifier('id', dialect: SqlDialect.mysql) +
          ' IN (?, ?) LIMIT 18446744073709551615 OFFSET ?',
    );
    expect(sql.parameters, [1, 2, 3]);
    expect(
      () => MysqlConfig(
        host: 'remote.test',
        database: 'db',
        username: 'user',
        password: '',
        tls: false,
      ),
      throwsFormatException,
    );
  });

  group(
    'MySQL integration',
    () {
      late MysqlConnection db;
      setUp(() async {
        final e = Platform.environment;
        final database = e['MYSQL_DATABASE']!;
        if (!database.endsWith('_test'))
          throw StateError('Dedicated test database required.');
        db = MysqlConnection(
          MysqlConfig(
            host: e['MYSQL_HOST']!,
            database: database,
            username: e['MYSQL_USERNAME']!,
            password: e['MYSQL_PASSWORD']!,
            port: int.parse(e['MYSQL_PORT']!),
            tls: true,
            caFile: e['MYSQL_SSL_CA']!,
          ),
        );
        final tls = await db.execute("SHOW SESSION STATUS LIKE 'Ssl_cipher'");
        expect(tls.rows.single.values.last.toString(), isNotEmpty);
        await db.execute('DROP TABLE IF EXISTS mysql_children');
        await db.execute('DROP TABLE IF EXISTS mysql_items');
        await db.execute('DROP TABLE IF EXISTS laravel_migrations');
      });
      tearDown(() => db.close());

      test('CRUD, prepared parameters, relations, rollback, expiry and same-value updates', () async {
        final migrator = Migrator(db, [const CreateItems()]);
        final runs = await Future.wait([
          migrator.migrate(),
          migrator.migrate(),
        ]);
        expect(runs.map((r) => r.length).toList()..sort(), [0, 1]);
        final model = Model<Row>(
          table: 'mysql_items',
          decode: (row) => row,
          fillable: ['name', 'sku'],
          timestamps: true,
          softDeletes: true,
        );
        final repo = model.using(db);
        final item = await repo.create({'name': "x' OR 1=1 --", 'sku': 'A'});
        final id = item['id'] as int;
        expect(item['name'], "x' OR 1=1 --");
        expect(await model.query(db).whereIn('id', [id]).count(), 1);
        expect(await repo.update(id, {'name': 'Updated'}), isTrue);
        expect(await repo.update(id, {'name': 'Updated'}), isTrue);
        expect(await repo.update(id + 99, {'name': 'Missing'}), isFalse);
        await expectLater(
          repo.create({'name': 'duplicate', 'sku': 'A'}),
          throwsA(isA<MysqlFailure>().having((e) => e.code, 'code', 1062)),
        );
        await Schema(db).create('mysql_children', (t) {
          t.id();
          t.foreignId('item_id', referencesTable: 'mysql_items');
          t.text('name');
        });
        await Schema(db)
            .index('mysql_children_item_idx', 'mysql_children', ['item_id']);
        await QueryBuilder(
          db,
          'mysql_children',
        ).insertOnly({'item_id': id, 'name': 'child'});
        final child = Model<Row>(
          table: 'mysql_children',
          decode: (r) => r,
          fillable: ['name'],
        );
        final loaded = await model
            .query(db)
            .withRelation(
              db,
              HasMany<Row, Row>(
                child,
                parentKey: (r) => r['id'],
                foreignKey: 'item_id',
              ),
            );
        expect(loaded.single.related.single['name'], 'child');
        DatabaseSession? expired;
        await expectLater(
          db.transaction<void>((tx) async {
            expired = tx;
            await model.using(tx).create({'name': 'Rollback', 'sku': 'B'});
            await expectLater(
              tx.execute('CREATE TABLE bad (id INT)'),
              throwsArgumentError,
            );
            await expectLater(db.execute('SELECT 1'), throwsStateError);
            throw StateError('rollback');
          }),
          throwsStateError,
        );
        expect(await model.query(db).count(), 1);
        await expectLater(expired!.execute('SELECT 1'), throwsStateError);
        await Schema(db).drop('mysql_children');
        expect(await repo.delete(id), isTrue);
        expect(await repo.find(id), isNull);
        expect(await repo.restore(id), isTrue);
        expect(await migrator.rollback(), ['0001_create_items']);
      });

      test(
        'dirty marker blocks migration after partially applied DDL',
        () async {
          await expectLater(
            Migrator(db, [const CreateItems(fail: true)]).migrate(),
            throwsStateError,
          );
          final rows = await QueryBuilder(db, 'laravel_migrations').get();
          expect(rows.single['state'], 'applying');
          expect(await QueryBuilder(db, 'mysql_items').count(), 0);
          final healthy = Migrator(db, [const CreateItems()]);
          await expectLater(healthy.migrate(), throwsStateError);
          await expectLater(healthy.status(), throwsStateError);
          await expectLater(healthy.rollback(), throwsStateError);
        },
      );
    },
    skip: Platform.environment['RUN_MYSQL_TESTS'] == '1'
        ? false
        : 'Requires dedicated MySQL test database.',
  );
}
