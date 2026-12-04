import 'connection.dart';
import 'query.dart';

/// Typed, explicit model definition. No runtime reflection or global DB state.
/// Equality scopes are bound to this immutable definition and enforced on reads
/// and writes. They are not a replacement for tenant authorization or RLS.
final class Model<T> {
  Model({
    required this.table,
    required this.decode,
    required Iterable<String> fillable,
    this.primaryKey = 'id',
    this.softDeletes = false,
    this.timestamps = false,
    Map<String, Object> scope = const {},
  })  : fillable = Set.unmodifiable(fillable),
        scope = Map.unmodifiable(scope) {
    quoteIdentifier(table);
    quoteIdentifier(primaryKey);
    final reserved = _reserved;
    for (final name in this.fillable) {
      quoteIdentifier(name);
      if (reserved.contains(name) || this.scope.containsKey(name)) {
        throw ArgumentError('Protected field in fillable list: ' + name);
      }
    }
    for (final entry in this.scope.entries) {
      quoteIdentifier(entry.key);
      if (reserved.contains(entry.key) ||
          (entry.value is! String && entry.value is! int && entry.value is! bool)) {
        throw ArgumentError('Invalid model scope.');
      }
    }
  }

  final String table;
  final T Function(Row) decode;
  final Set<String> fillable;
  final String primaryKey;
  final bool softDeletes;
  final bool timestamps;
  final Map<String, Object> scope;

  Set<String> get _reserved => {
    primaryKey,
    if (softDeletes) 'deleted_at',
    if (timestamps) ...['created_at', 'updated_at'],
  };

  /// A fresh, scoped query, optionally including logically deleted rows.
  QueryBuilder rows(DatabaseSession session, {bool withTrashed = false}) {
    var query = QueryBuilder(session, table);
    for (final entry in scope.entries) {
      query = query.where(entry.key, entry.value);
    }
    if (softDeletes && !withTrashed) query = query.where('deleted_at', null);
    return query;
  }

  OrmQuery<T> query(DatabaseSession session, {bool withTrashed = false}) =>
      OrmQuery._(rows(session, withTrashed: withTrashed), decode);

  Repository<T> using(DatabaseSession session) => Repository._(this, session);

  Map<String, Object?> _attributes(Map<String, Object?> values) {
    if (values.isEmpty) throw ArgumentError('Attributes must not be empty.');
    for (final name in values.keys) {
      if (!fillable.contains(name)) {
        throw ArgumentError('Attribute is not fillable: ' + name);
      }
    }
    return Map.of(values);
  }
}

/// Read-only typed selection; all modifications go through a repository.
final class OrmQuery<T> {
  const OrmQuery._(this._query, this._decode);
  final QueryBuilder _query;
  final T Function(Row) _decode;

  DatabaseSession get session => _query.session;

  OrmQuery<T> where(String column, Object? value,
          {Comparison comparison = Comparison.equal}) =>
      OrmQuery._(_query.where(column, value, comparison: comparison), _decode);

  OrmQuery<T> whereIn(String column, Iterable<Object> values) =>
      OrmQuery._(_query.whereIn(column, values), _decode);

  OrmQuery<T> orderBy(String column, {bool descending = false}) =>
      OrmQuery._(_query.orderBy(column, descending: descending), _decode);

  OrmQuery<T> limit(int value) => OrmQuery._(_query.limit(value), _decode);

  Future<List<T>> get() async =>
      List.unmodifiable((await _query.get()).map(_decode));

  Future<T?> first() async {
    final row = await _query.first();
    return row == null ? null : _decode(row);
  }

  Future<int> count() => _query.count();

  Future<Page<T>> paginate({int page = 1, int perPage = 25}) async {
    final result = await _query.paginate(page: page, perPage: perPage);
    return Page(result.items.map(_decode), result.total, result.page, result.perPage);
  }
}

/// Explicit session (root connection or transaction) for every operation.
/// Updates and deletes always include a primary-key predicate and model scope.
final class Repository<T> {
  const Repository._(this.model, this.session);
  final Model<T> model;
  final DatabaseSession session;

  OrmQuery<T> query({bool withTrashed = false}) =>
      model.query(session, withTrashed: withTrashed);

  Future<T?> find(Object id, {bool withTrashed = false}) =>
      query(withTrashed: withTrashed).where(model.primaryKey, id).first();

  QueryBuilder _byId(Object id, {bool withTrashed = false}) =>
      model.rows(session, withTrashed: withTrashed).where(model.primaryKey, id);

  Future<T> create(Map<String, Object?> values) async {
    final attributes = model._attributes(values)..addAll(model.scope);
    if (model.timestamps) {
      final now = DateTime.now().toUtc();
      attributes['created_at'] = now;
      attributes['updated_at'] = now;
    }
    final row = await QueryBuilder(session, model.table).insert(attributes, returningKey: model.primaryKey);
    return model.decode(row);
  }

  Future<bool> update(Object id, Map<String, Object?> values) async {
    final attributes = model._attributes(values);
    if (model.timestamps) attributes['updated_at'] = DateTime.now().toUtc();
    if (dialectOf(session) == SqlDialect.mysql) {
      Future<bool> updateLocked(DatabaseSession tx) async {
        final query = model.rows(tx).where(model.primaryKey, id);
        if (await query.firstForUpdate() == null) return false;
        await query.update(attributes);
        return true;
      }
      final current = session;
      if (current is DatabaseConnection) return current.transaction(updateLocked);
      return updateLocked(current);
    }
    return await _byId(id).update(attributes) == 1;
  }

  Future<bool> delete(Object id) async {
    final query = _byId(id);
    if (!model.softDeletes) return await query.delete() == 1;
    final now = DateTime.now().toUtc();
    return await query.update({
      'deleted_at': now,
      if (model.timestamps) 'updated_at': now,
    }) == 1;
  }

  QueryBuilder _trashed(Object id) {
    if (!model.softDeletes) throw StateError('Model does not use soft deletes.');
    return _byId(id, withTrashed: true).where('deleted_at', null,
        comparison: Comparison.notEqual);
  }

  Future<bool> restore(Object id) async =>
      await _trashed(id).update({
        'deleted_at': null,
        if (model.timestamps) 'updated_at': DateTime.now().toUtc(),
      }) == 1;

  /// Only an already soft-deleted row can be permanently deleted.
  Future<bool> forceDelete(Object id) async => await _trashed(id).delete() == 1;
}
