import 'package:laravel_dart_framework/database.dart';
import 'package:test/test.dart';

final class Recorder implements DatabaseSession {
  final statements = <SqlQuery>[];
  @override
  Future<QueryResult> execute(
    String sql, {
    List<Object?> parameters = const [],
  }) async {
    statements.add(SqlQuery(sql, parameters));
    return QueryResult([], 0);
  }
}

void main() {
  test(
    'whereIn binds values, preserves null predicates and handles empty input',
    () {
      final db = Recorder();
      final base = QueryBuilder(db, 'users').where('active', true);
      final query = base
          .whereIn('name', ["O'Reilly", 'example'])
          .where('deleted_at', null)
          .toSelect();
      expect(
        query.sql,
        r'SELECT * FROM "users" WHERE "active" = $1 AND "name" IN ($2, $3) AND "deleted_at" IS NULL',
      );
      expect(query.parameters, [true, "O'Reilly", 'example']);
      expect(base.whereIn('id', <int>[]).toSelect().sql, contains('AND 1 = 0'));
      expect(base.toSelect().parameters, [true]);
      expect(
        () => base.whereIn('id', List.generate(1001, (i) => i)),
        throwsArgumentError,
      );
    },
  );

  test('fillable and scope definitions reject protected fields', () async {
    final db = Recorder();
    expect(
      () => Model<Row>(table: 'users', decode: (row) => row, fillable: ['id']),
      throwsArgumentError,
    );
    final model = Model<Row>(
      table: 'users',
      decode: (row) => row,
      fillable: ['name'],
      softDeletes: true,
      timestamps: true,
      scope: {'company_id': 7},
    );
    final repo = model.using(db);
    await expectLater(
      repo.create({'name': 'x', 'company_id': 8}),
      throwsArgumentError,
    );
    await expectLater(
      repo.update(1, {'deleted_at': null}),
      throwsArgumentError,
    );
    expect(db.statements, isEmpty);
    expect(await repo.update(1, {'name': 'New'}), isFalse);
    expect(
      db.statements.single.sql,
      contains(
        r'WHERE "company_id" = $3 AND "deleted_at" IS NULL AND "id" = $4',
      ),
    );
    expect(db.statements.single.parameters[2], 7);
  });

  test('invalid foreign key action is rejected before SQL', () async {
    final db = Recorder();
    await expectLater(
      Schema(db).create('children', (table) {
        table.foreignId(
          'parent_id',
          referencesTable: 'parents',
          onDelete: ReferentialAction.setNull,
        );
      }),
      throwsArgumentError,
    );
    expect(db.statements, isEmpty);
  });

  test('empty eager loads issue no SQL', () async {
    final db = Recorder();
    final model = Model<Row>(
      table: 'children',
      decode: (row) => row,
      fillable: ['parent_id'],
    );
    final relation = HasMany<Row, Row>(
      model,
      parentKey: (row) => row['id'],
      foreignKey: 'parent_id',
    );
    expect(await relation.load(db, []), isEmpty);
    expect(db.statements, isEmpty);
  });
  test(
    'eager loads batch distinct keys and refuse a different session',
    () async {
      final db = Recorder();
      final other = Recorder();
      final model = Model<Row>(
        table: 'children',
        decode: (row) => row,
        fillable: ['parent_id'],
      );
      final relation = HasMany<Row, Row>(
        model,
        parentKey: (row) => row['id'],
        foreignKey: 'parent_id',
      );
      final parents = <Row>[
        for (var i = 0; i < 501; i++) {'id': i},
        {'id': 0},
      ];
      final result = await relation.load(db, parents);
      expect(result.length, 502);
      expect(db.statements.length, 2);
      expect(db.statements[0].parameters.length, 500);
      expect(db.statements[1].parameters, [500]);
      await expectLater(
        model.query(db).withRelation(other, relation),
        throwsArgumentError,
      );
      expect(other.statements, isEmpty);
      expect(db.statements.length, 2);
    },
  );
}
