import 'connection.dart';
import 'query.dart';

/// A typed data mapper, not dynamic Active Record. Models explicitly declare
/// hydration and writable attributes. No reflection, compatible with AOT.
final class ModelQuery<T> {
  ModelQuery(this.query, this.decode);
  final QueryBuilder query;
  final T Function(Row) decode;

  ModelQuery<T> where(
    String column,
    Object? value, {
    Comparison comparison = Comparison.equal,
  }) => ModelQuery(query.where(column, value, comparison: comparison), decode);
  ModelQuery<T> orderBy(String column, {bool descending = false}) =>
      ModelQuery(query.orderBy(column, descending: descending), decode);

  Future<List<T>> get() async => (await query.get()).map(decode).toList();
  Future<T?> first() async {
    final row = await query.first();
    return row == null ? null : decode(row);
  }

  Future<Page<T>> paginate({int page = 1, int perPage = 25}) async {
    final result = await query.paginate(page: page, perPage: perPage);
    return Page(
      result.items.map(decode),
      result.total,
      result.page,
      result.perPage,
    );
  }

  Future<T> create(Map<String, Object?> values) async =>
      decode(await query.insert(values));
}
