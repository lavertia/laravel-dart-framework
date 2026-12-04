typedef Row = Map<String, Object?>;

final class QueryResult {
  QueryResult(Iterable<Row> rows, this.affectedRows)
      : rows = List.unmodifiable(rows.map((row) => Map<String, Object?>.unmodifiable(row)));
  final List<Row> rows;
  final int affectedRows;
}

/// SQL is trusted application code; all external values belong in parameters.
/// Use the session dialect's positional placeholders for raw SQL.
abstract interface class DatabaseSession {
  Future<QueryResult> execute(String sql, {List<Object?> parameters = const []});
}

abstract interface class DatabaseConnection implements DatabaseSession {
  Future<T> transaction<T>(Future<T> Function(DatabaseSession tx) action);
  Future<void> close();
}

enum SqlDialect {
  postgres,
  sqlite;

  String parameter(int position) {
    if (position < 1) throw ArgumentError('Parameter positions start at one.');
    return (this == SqlDialect.postgres ? r'$' : '?') + position.toString();
  }

  String get timestampType => this == SqlDialect.postgres ? 'TIMESTAMPTZ' : 'TEXT';
}

/// Existing sessions and test doubles default to PostgreSQL. Wrappers around
/// SQLite must implement this interface and forward the underlying dialect.
abstract interface class DialectAwareSession implements DatabaseSession {
  SqlDialect get dialect;
}

SqlDialect dialectOf(DatabaseSession session) =>
    session is DialectAwareSession ? session.dialect : SqlDialect.postgres;
