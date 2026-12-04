import 'connection.dart';

enum Comparison {
  equal('='), notEqual('<>'), greater('>'), greaterOrEqual('>='),
  less('<'), lessOrEqual('<='), like('LIKE');
  const Comparison(this.sql);
  final String sql;
}

/// Only simple identifiers are supported. No user-supplied SQL fragments.
String quoteIdentifier(String identifier) {
  if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,62}$').hasMatch(identifier)) {
    throw ArgumentError('Invalid SQL identifier.');
  }
  return '"' + identifier + '"';
}

final class SqlQuery {
  SqlQuery(this.sql, Iterable<Object?> parameters)
      : parameters = List.unmodifiable(parameters);
  final String sql;
  final List<Object?> parameters;
}

typedef _Predicate = ({String column, Comparison comparison, Object? value, bool inList});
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

/// Immutable PostgreSQL query builder. Values are always bound separately.
final class QueryBuilder {
  QueryBuilder(this.session, this.tableName)
      : _columns = const [], _filters = const [], _orders = const [],
        _limit = null, _offset = null {
    quoteIdentifier(tableName);
  }

  QueryBuilder._(this.session, this.tableName, this._columns, this._filters,
      this._orders, this._limit, this._offset);

  final DatabaseSession session;
  final String tableName;
  final List<String> _columns;
  final List<_Predicate> _filters;
  final List<_Order> _orders;
  final int? _limit;
  final int? _offset;

  QueryBuilder select(List<String> columns) {
    if (columns.isEmpty) throw ArgumentError('Expected at least one column.');
    columns.forEach(quoteIdentifier);
    return QueryBuilder._(session, tableName, List.unmodifiable(columns),
        _filters, _orders, _limit, _offset);
  }

  QueryBuilder where(String column, Object? value,
      {Comparison comparison = Comparison.equal}) {
    quoteIdentifier(column);
    if (value == null && comparison != Comparison.equal &&
        comparison != Comparison.notEqual) {
      throw ArgumentError('NULL requires equal or notEqual.');
    }
    return QueryBuilder._(session, tableName, _columns,
        [..._filters, (column: column, comparison: comparison, value: value, inList: false)],
        _orders, _limit, _offset);
  }

  /// Empty lists match no rows. Use bounded batches for large key sets.
  QueryBuilder whereIn(String column, Iterable<Object> values) {
    quoteIdentifier(column);
    final items = List<Object>.unmodifiable(values);
    if (items.length > 1000) {
      throw ArgumentError('whereIn supports at most 1000 values per predicate.');
    }
    return QueryBuilder._(session, tableName, _columns, [
      ..._filters,
      (column: column, comparison: Comparison.equal, value: items, inList: true),
    ], _orders, _limit, _offset);
  }

  QueryBuilder orderBy(String column, {bool descending = false}) {
    quoteIdentifier(column);
    return QueryBuilder._(session, tableName, _columns, _filters,
        [..._orders, (column: column, descending: descending)], _limit, _offset);
  }

  QueryBuilder limit(int value) {
    if (value < 1) throw ArgumentError('Limit must be positive.');
    return QueryBuilder._(session, tableName, _columns, _filters, _orders,
        value, _offset);
  }

  QueryBuilder offset(int value) {
    if (value < 0) throw ArgumentError('Offset must not be negative.');
    return QueryBuilder._(session, tableName, _columns, _filters, _orders,
        _limit, value);
  }

  String _where(List<Object?> parameters) {
    if (_filters.isEmpty) return '';
    return ' WHERE ' + _filters.map((filter) {
      final column = quoteIdentifier(filter.column);
      if (filter.inList) {
        final values = filter.value as List<Object>;
        if (values.isEmpty) return '1 = 0';
        final placeholders = <String>[];
        for (final value in values) {
          parameters.add(value);
          placeholders.add(r'
        return column + (filter.comparison == Comparison.equal
            ? ' IS NULL' : ' IS NOT NULL');
      }
      parameters.add(filter.value);
      return column + ' ' + filter.comparison.sql + ' ' +
          r'$' + parameters.length.toString();
    }).join(' AND ');
  }

  SqlQuery toSelect() {
    final parameters = <Object?>[];
    final columns = _columns.isEmpty ? '*' : _columns.map(quoteIdentifier).join(', ');
    final buffer = StringBuffer('SELECT ' + columns + ' FROM ' +
        quoteIdentifier(tableName) + _where(parameters));
    if (_orders.isNotEmpty) {
      buffer.write(' ORDER BY ' + _orders.map((order) =>
          quoteIdentifier(order.column) + (order.descending ? ' DESC' : ' ASC')).join(', '));
    }
    if (_limit != null) {
      parameters.add(_limit);
      buffer.write(' LIMIT ' + r'$' + parameters.length.toString());
    }
    if (_offset != null) {
      parameters.add(_offset);
      buffer.write(' OFFSET ' + r'$' + parameters.length.toString());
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
    final result = await _run(SqlQuery(
        'SELECT COUNT(*) AS total FROM ' + quoteIdentifier(tableName) +
            _where(parameters), parameters));
    return result.rows.single['total'] as int;
  }

  Future<Page<Row>> paginate({int page = 1, int perPage = 25}) async {
    if (page < 1 || page > 1000000 || perPage < 1 || perPage > 1000) {
      throw ArgumentError('Invalid pagination bounds.');
    }
    if (_orders.isEmpty) throw StateError('Pagination requires explicit ordering.');
    if (_limit != null || _offset != null) {
      throw StateError('Pagination cannot be combined with limit or offset.');
    }
    final total = await count();
    final rows = await limit(perPage).offset((page - 1) * perPage).get();
    return Page(rows, total, page, perPage);
  }

  Future<Row> insert(Map<String, Object?> values) async {
    if (values.isEmpty) throw ArgumentError('Insert requires values.');
    if (_filters.isNotEmpty || _orders.isNotEmpty || _columns.isNotEmpty ||
        _limit != null || _offset != null) {
      throw StateError('Insert requires an unmodified table query.');
    }
    final columns = values.keys.map(quoteIdentifier).join(', ');
    final placeholders = List.generate(values.length, (i) => r'$' + (i + 1).toString()).join(', ');
    final result = await _run(SqlQuery('INSERT INTO ' + quoteIdentifier(tableName) +
        ' (' + columns + ') VALUES (' + placeholders + ') RETURNING *', values.values));
    return result.rows.single;
  }

  void _guardWrite() {
    if (_filters.isEmpty) throw StateError('Unfiltered update/delete is forbidden.');
    if (_orders.isNotEmpty || _columns.isNotEmpty || _limit != null || _offset != null) {
      throw StateError('Projection, order and pagination are unsupported for mutations.');
    }
  }

  Future<int> update(Map<String, Object?> values) async {
    _guardWrite();
    if (values.isEmpty) throw ArgumentError('Update requires values.');
    final parameters = <Object?>[];
    final assignments = values.entries.map((entry) {
      final column = quoteIdentifier(entry.key);
      parameters.add(entry.value);
      return column + ' = ' + r'$' + parameters.length.toString();
    }).join(', ');
    final sql = 'UPDATE ' + quoteIdentifier(tableName) + ' SET ' +
        assignments + _where(parameters);
    return (await _run(SqlQuery(sql, parameters))).affectedRows;
  }

  Future<int> delete() async {
    _guardWrite();
    final parameters = <Object?>[];
    final sql = 'DELETE FROM ' + quoteIdentifier(tableName) + _where(parameters);
    return (await _run(SqlQuery(sql, parameters))).affectedRows;
  }
}
 + parameters.length.toString());
        }
        return column + ' IN (' + placeholders.join(', ') + ')';
      }
      if (filter.value == null) {
        return column + (filter.comparison == Comparison.equal
            ? ' IS NULL' : ' IS NOT NULL');
      }
      parameters.add(filter.value);
      return column + ' ' + filter.comparison.sql + ' ' +
          r'$' + parameters.length.toString();
    }).join(' AND ');
  }

  SqlQuery toSelect() {
    final parameters = <Object?>[];
    final columns = _columns.isEmpty ? '*' : _columns.map(quoteIdentifier).join(', ');
    final buffer = StringBuffer('SELECT ' + columns + ' FROM ' +
        quoteIdentifier(tableName) + _where(parameters));
    if (_orders.isNotEmpty) {
      buffer.write(' ORDER BY ' + _orders.map((order) =>
          quoteIdentifier(order.column) + (order.descending ? ' DESC' : ' ASC')).join(', '));
    }
    if (_limit != null) {
      parameters.add(_limit);
      buffer.write(' LIMIT ' + r'$' + parameters.length.toString());
    }
    if (_offset != null) {
      parameters.add(_offset);
      buffer.write(' OFFSET ' + r'$' + parameters.length.toString());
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
    final result = await _run(SqlQuery(
        'SELECT COUNT(*) AS total FROM ' + quoteIdentifier(tableName) +
            _where(parameters), parameters));
    return result.rows.single['total'] as int;
  }

  Future<Page<Row>> paginate({int page = 1, int perPage = 25}) async {
    if (page < 1 || page > 1000000 || perPage < 1 || perPage > 1000) {
      throw ArgumentError('Invalid pagination bounds.');
    }
    if (_orders.isEmpty) throw StateError('Pagination requires explicit ordering.');
    if (_limit != null || _offset != null) {
      throw StateError('Pagination cannot be combined with limit or offset.');
    }
    final total = await count();
    final rows = await limit(perPage).offset((page - 1) * perPage).get();
    return Page(rows, total, page, perPage);
  }

  Future<Row> insert(Map<String, Object?> values) async {
    if (values.isEmpty) throw ArgumentError('Insert requires values.');
    if (_filters.isNotEmpty || _orders.isNotEmpty || _columns.isNotEmpty ||
        _limit != null || _offset != null) {
      throw StateError('Insert requires an unmodified table query.');
    }
    final columns = values.keys.map(quoteIdentifier).join(', ');
    final placeholders = List.generate(values.length, (i) => r'$' + (i + 1).toString()).join(', ');
    final result = await _run(SqlQuery('INSERT INTO ' + quoteIdentifier(tableName) +
        ' (' + columns + ') VALUES (' + placeholders + ') RETURNING *', values.values));
    return result.rows.single;
  }

  void _guardWrite() {
    if (_filters.isEmpty) throw StateError('Unfiltered update/delete is forbidden.');
    if (_orders.isNotEmpty || _columns.isNotEmpty || _limit != null || _offset != null) {
      throw StateError('Projection, order and pagination are unsupported for mutations.');
    }
  }

  Future<int> update(Map<String, Object?> values) async {
    _guardWrite();
    if (values.isEmpty) throw ArgumentError('Update requires values.');
    final parameters = <Object?>[];
    final assignments = values.entries.map((entry) {
      final column = quoteIdentifier(entry.key);
      parameters.add(entry.value);
      return column + ' = ' + r'$' + parameters.length.toString();
    }).join(', ');
    final sql = 'UPDATE ' + quoteIdentifier(tableName) + ' SET ' +
        assignments + _where(parameters);
    return (await _run(SqlQuery(sql, parameters))).affectedRows;
  }

  Future<int> delete() async {
    _guardWrite();
    final parameters = <Object?>[];
    final sql = 'DELETE FROM ' + quoteIdentifier(tableName) + _where(parameters);
    return (await _run(SqlQuery(sql, parameters))).affectedRows;
  }
}
