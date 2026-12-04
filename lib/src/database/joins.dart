import 'connection.dart';
import 'query.dart';

enum JoinType { inner, left }

enum JoinSide { left, right }

final class JoinColumn {
  const JoinColumn(this.side, this.name, this.alias);
  final JoinSide side;
  final String name, alias;
}

/// Read-only two-table join with explicit aliases, equality key and bound
/// predicates. This is trusted low-level SQL, not an automatically scoped ORM.
final class JoinQuery {
  JoinQuery(
    this.session,
    this.leftTable,
    this.rightTable, {
    required this.leftKey,
    required this.rightKey,
    this.type = JoinType.inner,
    required Iterable<JoinColumn> columns,
    this.limit = 100,
  }) : columns = List.unmodifiable(columns) {
    if (this.columns.isEmpty || limit < 1 || limit > 10000) {
      throw ArgumentError('Invalid join projection or limit.');
    }
    final aliases = <String>{};
    for (final column in this.columns) {
      _quote(column.name);
      _quote(column.alias);
      if (!aliases.add(column.alias))
        throw ArgumentError('Duplicate join projection alias.');
    }
    for (final name in [leftTable, rightTable, leftKey, rightKey]) {
      _quote(name);
    }
  }

  final DatabaseSession session;
  final String leftTable, rightTable, leftKey, rightKey;
  final JoinType type;
  final List<JoinColumn> columns;
  final int limit;

  String _quote(String name) =>
      quoteIdentifier(name, dialect: dialectOf(session));
  String _column(JoinSide side, String name) =>
      (side == JoinSide.left ? 'l.' : 'r.') + _quote(name);

  SqlQuery compile({
    Map<String, Object?> leftWhere = const {},
    Map<String, Object?> rightWhere = const {},
    String? orderByLeft,
  }) {
    final params = <Object?>[];
    final filters = <String>[];
    void add(JoinSide side, Map<String, Object?> conditions) {
      for (final entry in conditions.entries) {
        final column = _column(side, entry.key);
        if (entry.value == null) {
          filters.add(column + ' IS NULL');
        } else {
          params.add(entry.value);
          filters.add(
            column + ' = ' + dialectOf(session).parameter(params.length),
          );
        }
      }
    }

    add(JoinSide.left, leftWhere);
    add(JoinSide.right, rightWhere);
    final sql = StringBuffer(
      'SELECT ' +
          columns
              .map(
                (column) =>
                    _column(column.side, column.name) +
                    ' AS ' +
                    _quote(column.alias),
              )
              .join(', ') +
          ' FROM ' +
          _quote(leftTable) +
          ' AS l ' +
          (type == JoinType.left ? 'LEFT JOIN ' : 'INNER JOIN ') +
          _quote(rightTable) +
          ' AS r ON ' +
          _column(JoinSide.left, leftKey) +
          ' = ' +
          _column(JoinSide.right, rightKey),
    );
    if (filters.isNotEmpty) sql.write(' WHERE ' + filters.join(' AND '));
    if (orderByLeft != null)
      sql.write(' ORDER BY ' + _column(JoinSide.left, orderByLeft));
    params.add(limit);
    sql.write(' LIMIT ' + dialectOf(session).parameter(params.length));
    return SqlQuery(sql.toString(), params);
  }

  Future<List<Row>> get({
    Map<String, Object?> leftWhere = const {},
    Map<String, Object?> rightWhere = const {},
    String? orderByLeft,
  }) async {
    final query = compile(
      leftWhere: leftWhere,
      rightWhere: rightWhere,
      orderByLeft: orderByLeft,
    );
    return (await session.execute(
      query.sql,
      parameters: query.parameters,
    )).rows;
  }
}
