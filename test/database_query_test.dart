import 'package:laravel_dart_framework/database.dart';
import 'package:test/test.dart';

final class RecordingSession implements DatabaseSession {
  final queries = <SqlQuery>[];
  @override
  Future<QueryResult> execute(
    String sql, {
    List<Object?> parameters = const [],
  }) async {
    queries.add(SqlQuery(sql, parameters));
    return QueryResult([], 1);
  }
}

void main() {
  test('immutable queries, null handling and bound values', () {
    final db = RecordingSession();
    final base = QueryBuilder(db, 'users');
    final query = base
        .where('email', "x' OR 1=1 --")
        .where('deleted_at', null)
        .orderBy('id', descending: true)
        .limit(10)
        .offset(20);
    final compiled = query.toSelect();
    expect(
      compiled.sql,
      r'SELECT * FROM "users" WHERE "email" = $1 AND "deleted_at" IS NULL ORDER BY "id" DESC LIMIT $2 OFFSET $3',
    );
    expect(compiled.parameters, ["x' OR 1=1 --", 10, 20]);
    expect(base.toSelect().sql, 'SELECT * FROM "users"');
    expect(() => base.where('id; DROP TABLE users', 1), throwsArgumentError);
    expect(
      () => base.where('id', null, comparison: Comparison.greater),
      throwsArgumentError,
    );
  });

  test('writes are guarded and parameters are ordered', () async {
    final db = RecordingSession();
    final base = QueryBuilder(db, 'users');
    await expectLater(base.delete(), throwsStateError);
    await expectLater(base.update({'name': 'x'}), throwsStateError);
    await expectLater(base.where('id', 7).limit(1).delete(), throwsStateError);
    expect(await base.where('id', 7).update({'name': "O'Reilly"}), 1);
    expect(
      db.queries.single.sql,
      r'UPDATE "users" SET "name" = $1 WHERE "id" = $2',
    );
    expect(db.queries.single.parameters, ["O'Reilly", 7]);
  });

  test('TLS config rejects unverified remote database', () {
    expect(
      () => PostgresConfig(
        host: 'database.example',
        database: 'db',
        username: 'user',
        password: '',
        tls: false,
      ),
      throwsFormatException,
    );
  });
}
