import 'connection.dart';

enum Aggregate {
  sum('SUM'),
  average('AVG'),
  min('MIN'),
  max('MAX');

  const Aggregate(this.sql);
  final String sql;
}

enum Comparison {
  equal('='),
  notEqual('<>'),
  greater('>'),
  greaterOrEqual('>='),
  less('<'),
  lessOrEqual('<='),
  like('LIKE');

  const Comparison(this.sql);
  final String sql;
}

/// Only simple identifiers are supported. No user-supplied SQL fragments.
String quoteIdentifier(
  String identifier, {
  SqlDialect dialect = SqlDialect.postgres,
}) {
  if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,62}$').hasMatch(identifier)) {
    throw ArgumentError('Invalid SQL identifier.');
  }
  final quote = dialect == SqlDialect.mysql ? '`' : '"';
  return quote + identifier + quote;
}

final class SqlQuery {
  SqlQuery(this.sql, Iterable<Object?> parameters)
    : parameters = List.unmodifiable(parameters);
  final String sql;
  final List<Object?> parameters;
}

typedef _Predicate = ({
  String column,
  Comparison comparison,
  Object? value,
  bool inList,
});

final class _RelatedFilter {
  const _RelatedFilter(this.query, this.foreignKey);
  final QueryBuilder query;
  final String foreignKey;
}

typedef _Order = ({String column, bool descending});

final class Page<T> {
  Page(Iterable<T> items, this.total, this.page, this.perPage)
    : items = List.unmodifiable(items);
  final List<T> items;
  final int total;
  final int page;
  final int perPage;
  int get lastPage => total == 0 ? 1 : (total + perPage - 1) ~/ perPage;
}

/// Immutable dialect-aware query builder. Values are always bound separately.
final class QueryBuilder {
  QueryBuilder(this.session, this.tableName)
    : _columns = const [],
      _filters = const [],
      _orders = const [],
      _limit = null,
      _offset = null {
    _quote(tableName);
  }

  QueryBuilder._(
    this.session,
    this.tableName,
    this._columns,
    this._filters,
    this._orders,
    this._limit,
    this._offset,
  );

  final DatabaseSession session;
  String _quote(String name) =>
      quoteIdentifier(name, dialect: dialectOf(session));
  final String tableName;
  final List<String> _columns;
  final List<_Predicate> _filters;
  final List<_Order> _orders;
  final int? _limit;
  final int? _offset;

  QueryBuilder select(List<String> columns) {
    if (columns.isEmpty) throw ArgumentError('Expected at least one column.');
    columns.forEach(_quote);
    return QueryBuilder._(
      session,
      tableName,
      List.unmodifiable(columns),
      _filters,
      _orders,
      _limit,
      _offset,
    );
  }

  QueryBuilder where(
    String column,
    Object? value, {
    Comparison comparison = Comparison.equal,
  }) {
    _quote(column);
    if (value == null &&
        comparison != Comparison.equal &&
        comparison != Comparison.notEqual) {
      throw ArgumentError('NULL requires equal or notEqual.');
    }
    return QueryBuilder._(
      session,
      tableName,
      _columns,
      [
        ..._filters,
        (column: column, comparison: comparison, value: value, inList: false),
      ],
      _orders,
      _limit,
      _offset,
    );
  }

  /// Empty lists match no rows. Use bounded batches for large key sets.
  QueryBuilder whereIn(String column, Iterable<Object> values) {
    _quote(column);
    final items = List<Object>.unmodifiable(values);
    if (items.length > 1000) {
      throw ArgumentError(
        'whereIn supports at most 1000 values per predicate.',
      );
    }
    return QueryBuilder._(
      session,
      tableName,
      _columns,
      [
        ..._filters,
        (
          column: column,
          comparison: Comparison.equal,
          value: items,
          inList: true,
        ),
      ],
      _orders,
      _limit,
      _offset,
    );
  }

  /// Correlated EXISTS using an explicit relation query and validated keys.
  QueryBuilder whereHas(
    String localKey,
    QueryBuilder related,
    String foreignKey,
  ) {
    _quote(localKey);
    _quote(foreignKey);
    if (!identical(session, related.session)) {
      throw ArgumentError('Relation filter must use the same session.');
    }
    if (related._columns.isNotEmpty ||
        related._orders.isNotEmpty ||
        related._limit != null ||
        related._offset != null) {
      throw ArgumentError('Relation filter accepts predicates only.');
    }
    return QueryBuilder._(
      session,
      tableName,
      _columns,
      [
        ..._filters,
        (
          column: localKey,
          comparison: Comparison.equal,
          value: _RelatedFilter(related, foreignKey),
          inList: false,
        ),
      ],
      _orders,
      _limit,
      _offset,
    );
  }

  QueryBuilder whereBetween(String column, Object lower, Object upper) => where(
    column,
    lower,
    comparison: Comparison.greaterOrEqual,
  ).where(column, upper, comparison: Comparison.lessOrEqual);

  QueryBuilder orderBy(String column, {bool descending = false}) {
    _quote(column);
    return QueryBuilder._(
      session,
      tableName,
      _columns,
      _filters,
      [..._orders, (column: column, descending: descending)],
      _limit,
      _offset,
    );
  }

  QueryBuilder limit(int value) {
    if (value < 1) throw ArgumentError('Limit must be positive.');
    return QueryBuilder._(
      session,
      tableName,
      _columns,
      _filters,
      _orders,
      value,
      _offset,
    );
  }

  QueryBuilder offset(int value) {
    if (value < 0) throw ArgumentError('Offset must not be negative.');
    return QueryBuilder._(
      session,
      tableName,
      _columns,
      _filters,
      _orders,
      _limit,
      value,
    );
  }

  String _where(List<Object?> parameters, {String? qualifier, int depth = 0}) {
    if (_filters.isEmpty) return '';
    return ' WHERE ' +
        _filters
            .map((filter) {
              final value = filter.value;
              final column =
                  (qualifier == null ? '' : _quote(qualifier) + '.') +
                  _quote(filter.column);
              if (value is _RelatedFilter) {
                final outer = qualifier ?? tableName;
                var alias = 'laravel_related_' + depth.toString();
                while (alias == outer) {
                  alias = alias + '_x';
                }
                final child = value.query;
                final childWhere = child._where(
                  parameters,
                  qualifier: alias,
                  depth: depth + 1,
                );
                return 'EXISTS (SELECT 1 FROM ' +
                    _quote(child.tableName) +
                    ' AS ' +
                    _quote(alias) +
                    ' WHERE ' +
                    _quote(alias) +
                    '.' +
                    _quote(value.foreignKey) +
                    ' = ' +
                    _quote(outer) +
                    '.' +
                    _quote(filter.column) +
                    (childWhere.isEmpty
                        ? ''
                        : ' AND ' + childWhere.substring(7)) +
                    ')';
              }
              if (filter.inList) {
                final values = filter.value as List<Object>;
                if (values.isEmpty) return '1 = 0';
                final placeholders = <String>[];
                for (final value in values) {
                  parameters.add(value);
                  placeholders.add(
                    dialectOf(session).parameter(parameters.length),
                  );
                }
                return column + ' IN (' + placeholders.join(', ') + ')';
              }
              if (filter.value == null) {
                return column +
                    (filter.comparison == Comparison.equal
                        ? ' IS NULL'
                        : ' IS NOT NULL');
              }
              parameters.add(filter.value);
              return column +
                  ' ' +
                  filter.comparison.sql +
                  ' ' +
                  dialectOf(session).parameter(parameters.length);
            })
            .join(' AND ');
  }

  SqlQuery toSelect() {
    final parameters = <Object?>[];
    final columns = _columns.isEmpty ? '*' : _columns.map(_quote).join(', ');
    final buffer = StringBuffer(
      'SELECT ' + columns + ' FROM ' + _quote(tableName) + _where(parameters),
    );
    if (_orders.isNotEmpty) {
      buffer.write(
        ' ORDER BY ' +
            _orders
                .map(
                  (order) =>
                      _quote(order.column) +
                      (order.descending ? ' DESC' : ' ASC'),
                )
                .join(', '),
      );
    }
    if (_limit != null) {
      parameters.add(_limit);
      buffer.write(' LIMIT ' + dialectOf(session).parameter(parameters.length));
    }
    if (_offset != null) {
      if (_limit == null) {
        if (dialectOf(session) == SqlDialect.sqlite) buffer.write(' LIMIT -1');
        if (dialectOf(session) == SqlDialect.mysql)
          buffer.write(' LIMIT 18446744073709551615');
      }
      parameters.add(_offset);
      buffer.write(
        ' OFFSET ' + dialectOf(session).parameter(parameters.length),
      );
    }
    return SqlQuery(buffer.toString(), parameters);
  }

  Future<QueryResult> _run(SqlQuery query) =>
      session.execute(query.sql, parameters: query.parameters);

  Future<List<Row>> get() async => (await _run(toSelect())).rows;

  Future<Row?> first() async {
    final rows = await limit(1).get();
    return rows.isEmpty ? null : rows.first;
  }

  /// Counts the filtered set, ignoring order, projection, limit and offset.
  Future<int> count() async {
    final parameters = <Object?>[];
    final result = await _run(
      SqlQuery(
        'SELECT COUNT(*) AS total FROM ' +
            _quote(tableName) +
            _where(parameters),
        parameters,
      ),
    );
    return result.rows.single['total'] as int;
  }

  /// Driver-native value (including decimal strings); use Casts explicitly.
  Future<Object?> aggregate(Aggregate function, String column) async {
    final parameters = <Object?>[];
    final query = SqlQuery(
      'SELECT ' +
          function.sql +
          '(' +
          _quote(column) +
          ') AS value FROM ' +
          _quote(tableName) +
          _where(parameters),
      parameters,
    );
    return (await _run(query)).rows.single['value'];
  }

  Future<Page<Row>> paginate({int page = 1, int perPage = 25}) async {
    if (page < 1 || page > 1000000 || perPage < 1 || perPage > 1000) {
      throw ArgumentError('Invalid pagination bounds.');
    }
    if (_orders.isEmpty)
      throw StateError('Pagination requires explicit ordering.');
    if (_limit != null || _offset != null) {
      throw StateError('Pagination cannot be combined with limit or offset.');
    }
    final total = await count();
    final rows = await limit(perPage).offset((page - 1) * perPage).get();
    return Page(rows, total, page, perPage);
  }

  SqlQuery _insertQuery(Map<String, Object?> values, {bool returning = false}) {
    if (values.isEmpty) throw ArgumentError('Insert requires values.');
    if (_filters.isNotEmpty ||
        _orders.isNotEmpty ||
        _columns.isNotEmpty ||
        _limit != null ||
        _offset != null) {
      throw StateError('Insert requires an unmodified table query.');
    }
    final columns = values.keys.map(_quote).join(', ');
    final placeholders = List.generate(
      values.length,
      (i) => dialectOf(session).parameter(i + 1),
    ).join(', ');
    return SqlQuery(
      'INSERT INTO ' +
          _quote(tableName) +
          ' (' +
          columns +
          ') VALUES (' +
          placeholders +
          ')' +
          (returning ? ' RETURNING *' : ''),
      values.values,
    );
  }

  Future<int> insertOnly(Map<String, Object?> values) async =>
      (await _run(_insertQuery(values))).affectedRows;

  /// MySQL emulates RETURNING by reading the unique primary key within the
  /// same transaction. Keyless/pivot tables must use insertOnly instead.
  Future<Row> insert(
    Map<String, Object?> values, {
    String returningKey = 'id',
  }) async {
    if (dialectOf(session) != SqlDialect.mysql) {
      return (await _run(_insertQuery(values, returning: true))).rows.single;
    }
    _quote(returningKey);
    final statement = _insertQuery(values);
    Future<Row> insertAndRead(DatabaseSession tx) async {
      final result = await tx.execute(
        statement.sql,
        parameters: statement.parameters,
      );
      final key = values[returningKey] ?? result.lastInsertId;
      if (key == null || key == 0 || result.affectedRows != 1) {
        throw StateError(
          'MySQL insert requires a unique supplied or generated key.',
        );
      }
      final row = await QueryBuilder(
        tx,
        tableName,
      ).where(returningKey, key).first();
      if (row == null) throw StateError('Inserted row was not found.');
      return row;
    }

    final current = session;
    if (current is DatabaseConnection)
      return current.transaction(insertAndRead);
    return insertAndRead(current);
  }

  /// Lock a single selected row within an explicit MySQL/PostgreSQL transaction.
  Future<Row?> firstForUpdate() async {
    if (session is DatabaseConnection ||
        dialectOf(session) == SqlDialect.sqlite) {
      throw StateError('Row locking requires an explicit server transaction.');
    }
    final query = limit(1).toSelect();
    final rows = (await _run(
      SqlQuery(query.sql + ' FOR UPDATE', query.parameters),
    )).rows;
    return rows.isEmpty ? null : rows.first;
  }

  void _guardWrite() {
    if (_filters.any((filter) => filter.value is _RelatedFilter)) {
      throw StateError(
        'whereHas is read-only; select keys and mutate explicitly.',
      );
    }
    if (_filters.isEmpty)
      throw StateError('Unfiltered update/delete is forbidden.');
    if (_orders.isNotEmpty ||
        _columns.isNotEmpty ||
        _limit != null ||
        _offset != null) {
      throw StateError(
        'Projection, order and pagination are unsupported for mutations.',
      );
    }
  }

  Future<int> update(Map<String, Object?> values) async {
    _guardWrite();
    if (values.isEmpty) throw ArgumentError('Update requires values.');
    final parameters = <Object?>[];
    final assignments = values.entries
        .map((entry) {
          final column = _quote(entry.key);
          parameters.add(entry.value);
          return column +
              ' = ' +
              dialectOf(session).parameter(parameters.length);
        })
        .join(', ');
    final sql =
        'UPDATE ' +
        _quote(tableName) +
        ' SET ' +
        assignments +
        _where(parameters);
    return (await _run(SqlQuery(sql, parameters))).affectedRows;
  }

  Future<int> delete() async {
    _guardWrite();
    final parameters = <Object?>[];
    final sql = 'DELETE FROM ' + _quote(tableName) + _where(parameters);
    return (await _run(SqlQuery(sql, parameters))).affectedRows;
  }
}
