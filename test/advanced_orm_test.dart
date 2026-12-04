import 'dart:io';

import 'package:laravel_dart_framework/database.dart';
import 'package:laravel_dart_framework/generators.dart';
import 'package:laravel_dart_framework/laravel.dart';
import 'package:test/test.dart';

final class AuditObserver extends ModelObserver {
  AuditObserver({this.fail = false});
  final bool fail;
  @override
  Future<void> after(ModelChange change, DatabaseSession tx) async {
    await QueryBuilder(
      tx,
      'adv_audit',
    ).insertOnly({'action': change.operation.name});
    if (fail) throw StateError('Audit failed');
  }
}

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
  test('explicit casts reject malformed data and preserve exact decimals', () {
    expect(Casts.integer('123'), 123);
    expect(Casts.boolean(0), isFalse);
    expect(Casts.decimal('123.456789012345'), '123.456789012345');
    expect(Casts.utcDateTime('2026-01-01 00:00:00').isUtc, isTrue);
    expect(() => Casts.decimal(0.1), throwsFormatException);
    expect(() => Casts.boolean('bad'), throwsFormatException);
  });

  for (final driver in ['sqlite', 'postgres', 'mysql']) {
    test(driver + ': advanced queries, scoped whereHas, joins, nested relations, observers', () async {
      final db = testConnection(driver);
      Future<void> cleanup() async {
        for (final name in [
          'adv_notes',
          'adv_children',
          'adv_parents',
          'adv_audit',
        ]) {
          await db.execute(
            'DROP TABLE IF EXISTS ' +
                quoteIdentifier(name, dialect: dialectOf(db)),
          );
        }
      }

      addTearDown(() async {
        try {
          await cleanup();
        } finally {
          await db.close();
        }
      });
      await cleanup();
      final schema = Schema(db);
      await schema.create('adv_parents', (t) {
        t.id();
        t.text('name');
      });
      await schema.create('adv_children', (t) {
        t.id();
        t.foreignId('parent_id', referencesTable: 'adv_parents');
        t.integer('company_id');
        t.integer('amount');
        t.timestamp('deleted_at', nullable: true);
      });
      await schema.create('adv_notes', (t) {
        t.id();
        t.foreignId('child_id', referencesTable: 'adv_children');
        t.text('body');
      });
      await schema.create('adv_audit', (t) {
        t.id();
        t.text('action');
      });
      final parent = Model<Row>(
        table: 'adv_parents',
        decode: (r) => r,
        fillable: ['name'],
        observers: [AuditObserver()],
      );
      final child = Model<Row>(
        table: 'adv_children',
        decode: (r) => r,
        fillable: ['parent_id', 'amount'],
        scope: {'company_id': 7},
        softDeletes: true,
      );
      final note = Model<Row>(
        table: 'adv_notes',
        decode: (r) => r,
        fillable: ['child_id', 'body'],
      );
      final a = await parent.using(db).create({'name': 'A'});
      final b = await parent.using(db).create({'name': 'B'});
      final c = await child.using(db).create({
        'parent_id': a['id'],
        'amount': 12,
      });
      await note.using(db).create({'child_id': c['id'], 'body': 'note'});
      await QueryBuilder(
        db,
        'adv_children',
      ).insertOnly({'parent_id': b['id'], 'company_id': 8, 'amount': 50});
      final matched = await parent
          .query(db)
          .whereHas(
            child,
            localKey: 'id',
            foreignKey: 'parent_id',
            constraints: (q) => q.whereBetween('amount', 10, 20),
          )
          .get();
      expect(matched.map((r) => r['name']), ['A']);
      expect(
        (await child.query(db).aggregate(Aggregate.sum, 'amount')).toString(),
        '12',
      );
      final joins = await JoinQuery(
        db,
        'adv_parents',
        'adv_children',
        leftKey: 'id',
        rightKey: 'parent_id',
        columns: [
          const JoinColumn(JoinSide.left, 'name', 'parent'),
          const JoinColumn(JoinSide.right, 'amount', 'total'),
        ],
      ).get(rightWhere: {'company_id': 7});
      expect(joins.single, {'parent': 'A', 'total': 12});
      final tree = await parent
          .query(db)
          .orderBy('id')
          .withNestedMany(
            HasMany<Row, Row>(
              child,
              parentKey: (r) => r['id'],
              foreignKey: 'parent_id',
            ),
            HasMany<Row, Row>(
              note,
              parentKey: (r) => r['id'],
              foreignKey: 'child_id',
            ),
          );
      expect(tree.first.related.single.related.single['body'], 'note');
      expect(tree.last.related, isEmpty);
      final failing = Model<Row>(
        table: 'adv_parents',
        decode: (r) => r,
        fillable: ['name'],
        observers: [AuditObserver(fail: true)],
      );
      await expectLater(
        failing.using(db).create({'name': 'Rollback'}),
        throwsStateError,
      );
      expect(await parent.query(db).count(), 2);
      expect(await QueryBuilder(db, 'adv_audit').count(), 2);
      expect(
        await parent.using(db).update(a['id']!, {'name': 'Updated'}),
        isTrue,
      );
      expect(await QueryBuilder(db, 'adv_audit').count(), 3);
      await child.using(db).delete(c['id']!);
      expect(
        await parent
            .query(db)
            .whereHas(child, localKey: 'id', foreignKey: 'parent_id')
            .count(),
        0,
      );
    }, skip: driverEnabled(driver) ? false : 'Database integration disabled.');
  }

  test('generators refuse overwrites and unsafe names', () async {
    final root = await Directory.systemTemp.createTemp('laravel_generator_');
    addTearDown(() => root.delete(recursive: true));
    Future<int> run(List<String> args) => Console(
      Application.configure(routes: (_) {}),
      commands: GeneratorCommands(root: root).commands,
      write: (_) {},
      error: (_) {},
    ).run(args);
    expect(await run(['make:model', 'Product', 'products']), 0);
    final generated = File(root.path + '/lib/app/models/product.dart');
    final before = await generated.readAsString();
    expect(before, contains('Model<Product>'));
    expect(await run(['make:model', 'Product', 'other']), 1);
    expect(await generated.readAsString(), before);
    expect(await run(['make:model', '../Bad', 'products']), 2);
    expect(await run(['make:migration', 'CreateOrders']), 0);
    final migrations = await Directory(root.path + '/lib/database/migrations')
        .list()
        .toList();
    expect(migrations.single.path, endsWith('_create_orders.dart'));
    expect(
      await File(migrations.single.path).readAsString(),
      contains('UnimplementedError'),
    );
  });
}
