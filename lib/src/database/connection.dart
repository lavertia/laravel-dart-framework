typedef Row = Map<String, Object?>;

final class QueryResult {
  QueryResult(Iterable<Row> rows, this.affectedRows)
      : rows = List.unmodifiable(rows.map((row) => Map<String, Object?>.unmodifiable(row)));
  final List<Row> rows;
  final int affectedRows;
}

/// SQL is trusted application code; all external values belong in parameters.
/// The initial grammar uses PostgreSQL positional placeholders.
abstract interface class DatabaseSession {
  Future<QueryResult> execute(String sql, {List<Object?> parameters = const []});
}

abstract interface class DatabaseConnection implements DatabaseSession {
  Future<T> transaction<T>(Future<T> Function(DatabaseSession tx) action);
  Future<void> close();
}
