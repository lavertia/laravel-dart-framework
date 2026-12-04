import 'connection.dart';
import 'query.dart';

enum ModelOperation { create, update, delete, restore, forceDelete }

/// Observer callbacks run inside the write transaction, before commit.
/// They may write an audit record using the supplied session; they must not
/// deliver external side effects or recursively mutate the observed model.
abstract class ModelObserver {
  const ModelObserver();
  Future<void> before(ModelChange change, DatabaseSession tx) async {}
  Future<void> after(ModelChange change, DatabaseSession tx) async {}
}

final class ModelChange {
  ModelChange(this.operation, this.table, this.id, Iterable<String> columns)
    : columns = Set.unmodifiable(columns);
  final ModelOperation operation;
  final String table;
  final Object? id;
  final Set<String> columns;
}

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
    Iterable<ModelObserver> observers = const [],
  }) : fillable = Set.unmodifiable(fillable),
       scope = Map.unmodifiable(scope),
       observers = List.unmodifiable(observers) {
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
          (entry.value is! String &&
              entry.value is! int &&
              entry.value is! bool)) {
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
  final List<ModelObserver> observers;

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

  OrmQuery<T> where(
    String column,
    Object? value, {
    Comparison comparison = Comparison.equal,
  }) =>
      OrmQuery._(_query.where(column, value, comparison: comparison), _decode);

  OrmQuery<T> whereIn(String column, Iterable<Object> values) =>
      OrmQuery._(_query.whereIn(column, values), _decode);

  OrmQuery<T> whereBetween(String column, Object lower, Object upper) =>
      OrmQuery._(_query.whereBetween(column, lower, upper), _decode);

  OrmQuery<T> whereHas<C>(
    Model<C> related, {
    required String localKey,
    required String foreignKey,
    QueryBuilder Function(QueryBuilder)? constraints,
  }) {
    // Append constraints to the scoped base query only. An arbitrary callback
    // could replace it, so require that it preserves the related scope.
    final base = related.rows(session);
    final query = constraints == null ? base : constraints(base);
    // Trusted application code supplies constraints; never use external keys.
    if (!identical(query.session, session) ||
        query.tableName != related.table) {
      throw ArgumentError(
        'Relation constraint must keep the same session and table.',
      );
    }
    // Reapply model scope/soft-delete visibility even if the callback replaced
    // the base query. Duplicate equality predicates are harmless but avoid
    // exposing a raw constraint callback by requiring explicit whereHas base.
    var scoped = query;
    if (!identical(query, base)) {
      for (final entry in related.scope.entries) {
        scoped = scoped.where(entry.key, entry.value);
      }
      if (related.softDeletes) scoped = scoped.where('deleted_at', null);
    }
    return OrmQuery._(_query.whereHas(localKey, scoped, foreignKey), _decode);
  }

  Future<Object?> aggregate(Aggregate function, String column) =>
      _query.aggregate(function, column);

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
    return Page(
      result.items.map(_decode),
      result.total,
      result.page,
      result.perPage,
    );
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

  Future<R> _observe<R>(
    ModelOperation operation,
    Object? id,
    Iterable<String> columns,
    Future<R> Function(DatabaseSession) action,
    bool Function(R) changed,
  ) async {
    final observers = model.observers;
    if (observers.isEmpty) return action(session);
    final event = ModelChange(operation, model.table, id, columns);
    Future<R> run(DatabaseSession tx) async {
      for (final observer in observers) {
        await observer.before(event, tx);
      }
      final result = await action(tx);
      if (changed(result)) {
        for (final observer in observers) {
          await observer.after(event, tx);
        }
      }
      return result;
    }

    final current = session;
    if (current is DatabaseConnection) return current.transaction(run);
    return run(current);
  }

  Future<T> create(Map<String, Object?> values) async {
    final attributes = model._attributes(values)..addAll(model.scope);
    if (model.timestamps) {
      final now = DateTime.now().toUtc();
      attributes['created_at'] = now;
      attributes['updated_at'] = now;
    }
    return _observe<T>(ModelOperation.create, null, attributes.keys, (
      tx,
    ) async {
      final row = await QueryBuilder(
        tx,
        model.table,
      ).insert(attributes, returningKey: model.primaryKey);
      return model.decode(row);
    }, (_) => true);
  }

  Future<bool> update(Object id, Map<String, Object?> values) async {
    final attributes = model._attributes(values);
    if (model.timestamps) attributes['updated_at'] = DateTime.now().toUtc();
    return _observe<bool>(ModelOperation.update, id, attributes.keys, (
      tx,
    ) async {
      Future<bool> updateLocked(DatabaseSession inner) async {
        final query = model.rows(inner).where(model.primaryKey, id);
        if (dialectOf(inner) == SqlDialect.mysql) {
          if (await query.firstForUpdate() == null) return false;
          await query.update(attributes);
          return true;
        }
        return await query.update(attributes) == 1;
      }

      if (dialectOf(tx) == SqlDialect.mysql && tx is DatabaseConnection) {
        return tx.transaction(updateLocked);
      }
      return updateLocked(tx);
    }, (value) => value);
  }

  Future<bool> delete(Object id) async {
    final now = DateTime.now().toUtc();
    final attributes = <String, Object?>{
      'deleted_at': now,
      if (model.timestamps) 'updated_at': now,
    };
    return _observe<bool>(
      ModelOperation.delete,
      id,
      model.softDeletes ? attributes.keys : [],
      (tx) async {
        final query = model.rows(tx).where(model.primaryKey, id);
        if (!model.softDeletes) return await query.delete() == 1;
        return await query.update(attributes) == 1;
      },
      (value) => value,
    );
  }

  QueryBuilder _trashed(DatabaseSession tx, Object id) {
    if (!model.softDeletes)
      throw StateError('Model does not use soft deletes.');
    return model
        .rows(tx, withTrashed: true)
        .where(model.primaryKey, id)
        .where('deleted_at', null, comparison: Comparison.notEqual);
  }

  Future<bool> restore(Object id) async {
    if (!model.softDeletes)
      throw StateError('Model does not use soft deletes.');
    final attributes = <String, Object?>{
      'deleted_at': null,
      if (model.timestamps) 'updated_at': DateTime.now().toUtc(),
    };
    return _observe<bool>(
      ModelOperation.restore,
      id,
      attributes.keys,
      (tx) async => await _trashed(tx, id).update(attributes) == 1,
      (value) => value,
    );
  }

  /// Only an already soft-deleted row can be permanently deleted.
  Future<bool> forceDelete(Object id) async {
    if (!model.softDeletes)
      throw StateError('Model does not use soft deletes.');
    return _observe<bool>(
      ModelOperation.forceDelete,
      id,
      [],
      (tx) async => await _trashed(tx, id).delete() == 1,
      (value) => value,
    );
  }
}
