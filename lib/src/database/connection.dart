typedef Row = Map<String, Object?>;

final class QueryResult {
  QueryResult(Iterable<Row> rows, this.affectedRows, {this.lastInsertId})
    : rows = List.unmodifiable(
        rows.map((row) => Map<String, Object?>.unmodifiable(row)),
      );
  final List<Row> rows;
  final int affectedRows;
  final int? lastInsertId;
}

/// SQL is trusted application code; all external values belong in parameters.
/// Use the session dialect's positional placeholders for raw SQL.
abstract interface class DatabaseSession {
  Future<QueryResult> execute(
    String sql, {
    List<Object?> parameters = const [],
  });
}

abstract interface class DatabaseConnection implements DatabaseSession {
  Future<T> transaction<T>(Future<T> Function(DatabaseSession tx) action);
  Future<void> close();
}

enum SqlDialect {
  postgres,
  sqlite,
  mysql;

  String parameter(int position) {
    if (position < 1) throw ArgumentError('Parameter positions start at one.');
    if (this == SqlDialect.mysql) return '?';
    return (this == SqlDialect.postgres ? r'$' : '?') + position.toString();
  }

  String get timestampType => switch (this) {
    SqlDialect.postgres => 'TIMESTAMPTZ',
    SqlDialect.sqlite => 'TEXT',
    SqlDialect.mysql => 'DATETIME(6)',
  };
}

/// Existing sessions and test doubles default to PostgreSQL. Wrappers around
/// SQLite must implement this interface and forward the underlying dialect.
abstract interface class DialectAwareSession implements DatabaseSession {
  SqlDialect get dialect;
}

SqlDialect dialectOf(DatabaseSession session) =>
    session is DialectAwareSession ? session.dialect : SqlDialect.postgres;

/// MySQL DDL cannot be wrapped in the normal transaction contract.
/// The implementation must pin a session, take a named lock and release it.
abstract interface class NonTransactionalMigrationConnection
    implements DatabaseConnection {
  Future<T> migrationSession<T>(Future<T> Function(DatabaseSession) action);
}
