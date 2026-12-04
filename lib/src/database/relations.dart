import 'connection.dart';
import 'orm.dart';
import 'query.dart';

/// A batched relation returns one aligned result per parent (including nulls
/// and empty collections). Explicit loading avoids hidden per-row I/O.
abstract interface class Relation<P, R> {
  Future<List<R>> load(DatabaseSession session, List<P> parents);
}

typedef Related<P, R> = ({P model, R related});

extension EagerLoading<P> on OrmQuery<P> {
  Future<List<Related<P, R>>> withRelation<R>(
    DatabaseSession session,
    Relation<P, R> relation,
  ) async {
    if (!identical(session, this.session)) {
      throw ArgumentError('Eager loading must use the same database session.');
    }
    final parents = await this.get();
    return loadRelation(session, parents, relation);
  }
}

/// Use the same connection or transaction for the parent and related queries.
Future<List<Related<P, R>>> loadRelation<P, R>(
  DatabaseSession session,
  List<P> parents,
  Relation<P, R> relation,
) async {
  final snapshot = List<P>.unmodifiable(parents);
  final related = await relation.load(session, snapshot);
  if (related.length != snapshot.length) {
    throw StateError('Relation returned the wrong number of results.');
  }
  return List.unmodifiable([
    for (var i = 0; i < snapshot.length; i++)
      (model: snapshot[i], related: related[i]),
  ]);
}

List<Object> _keys<P>(List<P> parents, Object? Function(P) key) {
  final values = <Object>{};
  for (final parent in parents) {
    final value = key(parent);
    if (value != null) values.add(_key(value));
  }
  return values.toList(growable: false);
}

Object _key(Object value) {
  if (value is! int && value is! String) {
    throw ArgumentError('Relation keys must be integers or strings.');
  }
  return value;
}

Future<List<Row>> _fetch(
  QueryBuilder base,
  String column,
  List<Object> keys,
  String order,
) async {
  const batchSize = 500;
  final result = <Row>[];
  for (var start = 0; start < keys.length; start += batchSize) {
    final end = start + batchSize < keys.length
        ? start + batchSize
        : keys.length;
    result.addAll(
      await base.whereIn(column, keys.sublist(start, end)).orderBy(order).get(),
    );
  }
  return result;
}

Map<Object, List<T>> _group<T>(
  List<Row> rows,
  String key,
  T Function(Row) decode,
) {
  final grouped = <Object, List<T>>{};
  for (final row in rows) {
    final value = row[key];
    if (value == null) continue;
    (grouped[_key(value)] ??= []).add(decode(row));
  }
  return grouped;
}

Map<Object, T> _unique<T>(Map<Object, List<T>> groups) {
  final result = <Object, T>{};
  for (final entry in groups.entries) {
    if (entry.value.length != 1) {
      throw StateError('A to-one relation returned multiple rows for a key.');
    }
    result[entry.key] = entry.value.single;
  }
  return result;
}

final class HasMany<P, C> implements Relation<P, List<C>> {
  HasMany(this.related, {required this.parentKey, required this.foreignKey}) {
    quoteIdentifier(foreignKey);
  }
  final Model<C> related;
  final Object? Function(P) parentKey;
  final String foreignKey;

  @override
  Future<List<List<C>>> load(DatabaseSession session, List<P> parents) async {
    final rows = await _fetch(
      related.rows(session),
      foreignKey,
      _keys(parents, parentKey),
      related.primaryKey,
    );
    final grouped = _group(rows, foreignKey, related.decode);
    return [
      for (final parent in parents)
        List<C>.unmodifiable(grouped[parentKey(parent)] ?? <C>[]),
    ];
  }
}

final class HasOne<P, C> implements Relation<P, C?> {
  HasOne(this.related, {required this.parentKey, required this.foreignKey}) {
    quoteIdentifier(foreignKey);
  }
  final Model<C> related;
  final Object? Function(P) parentKey;
  final String foreignKey;

  @override
  Future<List<C?>> load(DatabaseSession session, List<P> parents) async {
    final rows = await _fetch(
      related.rows(session),
      foreignKey,
      _keys(parents, parentKey),
      related.primaryKey,
    );
    final grouped = _unique(_group(rows, foreignKey, related.decode));
    return [for (final parent in parents) grouped[parentKey(parent)]];
  }
}

final class BelongsTo<P, C> implements Relation<P, C?> {
  BelongsTo(this.related, {required this.foreignKey, String? ownerKey})
    : ownerKey = ownerKey ?? related.primaryKey {
    quoteIdentifier(this.ownerKey);
  }
  final Model<C> related;
  final Object? Function(P) foreignKey;
  final String ownerKey;

  @override
  Future<List<C?>> load(DatabaseSession session, List<P> parents) async {
    final rows = await _fetch(
      related.rows(session),
      ownerKey,
      _keys(parents, foreignKey),
      related.primaryKey,
    );
    final grouped = _unique(_group(rows, ownerKey, related.decode));
    return [for (final parent in parents) grouped[foreignKey(parent)]];
  }
}

final class BelongsToMany<P, C> implements Relation<P, List<C>> {
  BelongsToMany(
    this.related, {
    required this.parentKey,
    required this.pivotTable,
    required this.foreignPivotKey,
    required this.relatedPivotKey,
    String? ownerKey,
    Map<String, Object> pivotScope = const {},
  }) : ownerKey = ownerKey ?? related.primaryKey,
       pivotScope = Map.unmodifiable(pivotScope) {
    for (final name in [
      pivotTable,
      foreignPivotKey,
      relatedPivotKey,
      this.ownerKey,
    ]) {
      quoteIdentifier(name);
    }
    if (foreignPivotKey == relatedPivotKey) {
      throw ArgumentError('Pivot keys must be distinct.');
    }
    for (final name in this.pivotScope.keys) {
      quoteIdentifier(name);
    }
  }

  final Model<C> related;
  final Object? Function(P) parentKey;
  final String pivotTable;
  final String foreignPivotKey;
  final String relatedPivotKey;
  final String ownerKey;
  final Map<String, Object> pivotScope;

  @override
  Future<List<List<C>>> load(DatabaseSession session, List<P> parents) async {
    var pivot = QueryBuilder(
      session,
      pivotTable,
    ).select([foreignPivotKey, relatedPivotKey]);
    for (final entry in pivotScope.entries) {
      pivot = pivot.where(entry.key, entry.value);
    }
    final links = await _fetch(
      pivot,
      foreignPivotKey,
      _keys(parents, parentKey),
      relatedPivotKey,
    );
    final associations = <Object, Set<Object>>{};
    final allKeys = <Object>{};
    for (final link in links) {
      final parent = link[foreignPivotKey];
      final child = link[relatedPivotKey];
      if (parent == null || child == null) continue;
      (associations[_key(parent)] ??= {}).add(_key(child));
      allKeys.add(_key(child));
    }
    final rows = await _fetch(
      related.rows(session),
      ownerKey,
      allKeys.toList(growable: false),
      related.primaryKey,
    );
    final models = _unique(_group(rows, ownerKey, related.decode));
    return [
      for (final parent in parents)
        List<C>.unmodifiable([
          for (final id in associations[parentKey(parent)] ?? <Object>{})
            if (models.containsKey(id)) models[id] as C,
        ]),
    ];
  }
}

typedef NestedRelated<P, C, R> = ({P model, List<Related<C, R>> related});

/// Two-level batched eager loading. No child-by-child I/O, including when the
/// same child is attached to multiple parents. Both relations use one session.
Future<List<NestedRelated<P, C, R>>> loadNestedMany<P, C, R>(
  DatabaseSession session,
  List<P> parents,
  Relation<P, List<C>> first,
  Relation<C, R> second,
) async {
  final outer = await loadRelation(session, parents, first);
  final children = <C>[for (final item in outer) ...item.related];
  final inner = await loadRelation(session, children, second);
  var offset = 0;
  final result = <NestedRelated<P, C, R>>[];
  for (final item in outer) {
    final end = offset + item.related.length;
    result.add((
      model: item.model,
      related: List.unmodifiable(inner.sublist(offset, end)),
    ));
    offset = end;
  }
  return List.unmodifiable(result);
}

extension NestedEagerLoading<P> on OrmQuery<P> {
  Future<List<NestedRelated<P, C, R>>> withNestedMany<C, R>(
    Relation<P, List<C>> first,
    Relation<C, R> second,
  ) async => loadNestedMany(session, await get(), first, second);
}
