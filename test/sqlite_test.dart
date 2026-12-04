import 'dart:async';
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
    await Schema(tx).create('items', (t) {
      t.id();
      t.text('name');
      t.boolean('enabled');
      t.timestamps();
      t.timestamp('deleted_at', nullable: true);
    });
    if (fail) throw StateError('failed migration');
  }

  @override
  Future<void> down(DatabaseSession tx) => Schema(tx).drop('items');
}

void main() {
  late SqliteConnection db;
  setUp(() => db = SqliteConnection(SqliteConfig(path: ':memory:')));
  tearDown(() => db.close());

  test(
    'dialect parameters, offset without limit, CRUD and typed bindings',
    () async {
      expect(dialectOf(db), SqlDialect.sqlite);
      final q = QueryBuilder(
        db,
        'items',
      ).whereIn('id', [1, 2]).offset(1).toSelect();
      expect(
        q.sql,
        'SELECT * FROM "items" WHERE "id" IN (?1, ?2) LIMIT -1 OFFSET ?3',
      );
      expect(q.parameters, [1, 2, 1]);
      await Migrator(db, [const CreateItems()]).migrate();
      final model = Model<Row>(
        table: 'items',
        decode: (row) => row,
        fillable: ['name', 'enabled'],
        softDeletes: true,
        timestamps: true,
      );
      final repo = model.using(db);
      final row = await repo.create({'name': "x' OR 1=1 --", 'enabled': true});
      final id = row['id'] as int;
      expect(row['enabled'], 1);
      expect(DateTime.parse(row['created_at'] as String).isUtc, isTrue);
      expect(await repo.update(id, {'name': 'Updated'}), isTrue);
      expect(await repo.update(id + 1, {'name': 'Missing'}), isFalse);
      expect(await repo.delete(id), isTrue);
      expect(await repo.find(id), isNull);
      expect(await repo.restore(id), isTrue);
      expect((await repo.find(id))?['name'], 'Updated');
      expect(await repo.query().orderBy('id').paginate(), isA<Page<Row>>());
      expect((await db.execute('SELECT 1 AS n')).affectedRows, 0);
    },
  );

  test(
    'transactions serialize outside calls, roll back and invalidate sessions',
    () async {
      await Migrator(db, [const CreateItems()]).migrate();
      final entered = Completer<void>();
      final release = Completer<void>();
      DatabaseSession? expired;
      final transaction = db.transaction<void>((tx) async {
        expired = tx;
        expect(dialectOf(tx), SqlDialect.sqlite);
        await tx.execute(
          "INSERT INTO items (name, enabled, created_at, updated_at) VALUES ('rollback', 1, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)",
        );
        await expectLater(db.execute('SELECT 1'), throwsStateError);
        entered.complete();
        await release.future;
        throw StateError('rollback');
      });
      final observed = expectLater(transaction, throwsStateError);
      await entered.future;
      var completed = false;
      final outside = QueryBuilder(db, 'items').count().then((n) {
        completed = true;
        return n;
      });
      await Future<void>.delayed(Duration.zero);
      expect(completed, isFalse);
      release.complete();
      await observed;
      expect(await outside, 0);
      await expectLater(expired!.execute('SELECT 1'), throwsStateError);
    },
  );

  test('migration rollback, constraint enforcement and serialized concurrent migrations', () async {
    final failed = Migrator(db, [const CreateItems(fail: true)]);
    await expectLater(failed.migrate(), throwsStateError);
    expect(
      (await db.execute("SELECT name FROM sqlite_master WHERE name = 'items'"))
          .rows,
      isEmpty,
    );
    final migrator = Migrator(db, [const CreateItems()]);
    final results = await Future.wait([migrator.migrate(), migrator.migrate()]);
    expect(results.map((r) => r.length).toList()..sort(), [0, 1]);
    await Schema(db).create('children', (t) {
      t.id();
      t.foreignId('item_id', referencesTable: 'items');
    });
    await expectLater(
      QueryBuilder(db, 'children').insert({'item_id': 999}),
      throwsA(isA<SqliteFailure>()),
    );
    await Schema(db).drop('children');
    expect(await migrator.rollback(), ['0001_create_items']);
    expect((await migrator.status()).single.applied, isFalse);
  });

  test('file persistence, independent worker locking and close', () async {
    final dir = await Directory.systemTemp.createTemp('lavertia_sqlite_');
    addTearDown(() => dir.delete(recursive: true));
    final path = dir.path + '/test.sqlite';
    final first = SqliteConnection(SqliteConfig(path: path));
    final second = SqliteConnection(SqliteConfig(path: path));
    try {
      final a = Migrator(first, [const CreateItems()]);
      final b = Migrator(second, [const CreateItems()]);
      // Initialize the second worker after WAL mode is configured by the first.
      await a.status();
      await b.status();
      final runs = await Future.wait([a.migrate(), b.migrate()]);
      expect(runs.map((r) => r.length).toList()..sort(), [0, 1]);
      await first.execute(
        'INSERT INTO items (name, enabled, created_at, updated_at) VALUES (?1, ?2, CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)',
        parameters: ['Persisted', 1],
      );
      expect(
        (await QueryBuilder(second, 'items').first())?['name'],
        'Persisted',
      );
    } finally {
      await first.close();
      await second.close();
    }
    final reopened = SqliteConnection(SqliteConfig(path: path));
    try {
      expect(await QueryBuilder(reopened, 'items').count(), 1);
    } finally {
      await reopened.close();
    }
    await expectLater(reopened.execute('SELECT 1'), throwsStateError);
  });
}
