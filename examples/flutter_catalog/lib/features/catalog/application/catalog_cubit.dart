import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:laravel_flutter/laravel_flutter.dart';

abstract interface class CatalogGateway {
  Future<PageDto<ProductDto>> list({int page = 1, int perPage = 10});
  Future<ProductDto> create({required String name, required String sku});
  Future<ProductDto> update(int id, {required String name});
  Future<void> delete(int id);
}

final class ClientCatalogGateway implements CatalogGateway {
  const ClientCatalogGateway(this.client);
  final LaravelClient client;
  @override
  Future<PageDto<ProductDto>> list({int page = 1, int perPage = 10}) =>
      client.products.list(page: page, perPage: perPage);
  @override
  Future<ProductDto> create({required String name, required String sku}) =>
      client.products.create(name: name, sku: sku);
  @override
  Future<ProductDto> update(int id, {required String name}) =>
      client.products.update(id, name: name);
  @override
  Future<void> delete(int id) => client.products.delete(id);
}

enum CatalogStatus { initial, loading, ready, failed }

final class CatalogState {
  const CatalogState({
    this.status = CatalogStatus.initial,
    this.page,
    this.failure,
    this.saving = false,
  });
  final CatalogStatus status;
  final PageDto<ProductDto>? page;
  final LaravelFailure? failure;
  final bool saving;
  bool get loading =>
      status == CatalogStatus.initial || status == CatalogStatus.loading;
}

/// A session-scoped Cubit. A new sign-in receives a fresh instance and catalog.
final class CatalogCubit extends Cubit<CatalogState> {
  CatalogCubit(this._catalog) : super(const CatalogState());
  final CatalogGateway _catalog;
  int _revision = 0;

  Future<void> load({int? page}) async {
    if (isClosed || state.saving) return;
    final revision = ++_revision;
    final target = page ?? state.page?.currentPage ?? 1;
    emit(CatalogState(status: CatalogStatus.loading, page: state.page));
    try {
      final result = await _catalog.list(page: target);
      if (!isClosed && revision == _revision) {
        emit(CatalogState(status: CatalogStatus.ready, page: result));
      }
    } catch (error) {
      if (!isClosed && revision == _revision) {
        emit(
          CatalogState(
            status: CatalogStatus.failed,
            page: state.page,
            failure: LaravelFailure.from(error),
          ),
        );
      }
    }
  }

  void clearFailure() {
    if (!isClosed && !state.saving) {
      emit(CatalogState(status: state.status, page: state.page));
    }
  }

  Future<bool> save({
    ProductDto? product,
    required String name,
    required String sku,
  }) => _mutate(() async {
    if (product == null) {
      await _catalog.create(name: name.trim(), sku: sku.trim());
    } else {
      await _catalog.update(product.id, name: name.trim());
    }
  });

  Future<bool> delete(ProductDto product) =>
      _mutate(() => _catalog.delete(product.id), deleting: true);

  Future<bool> _mutate(
    Future<void> Function() action, {
    bool deleting = false,
  }) async {
    if (isClosed || state.saving) return false;
    final revision = ++_revision;
    final previous = state.page;
    emit(CatalogState(status: state.status, page: previous, saving: true));
    try {
      await action();
      if (isClosed || revision != _revision) return false;
      emit(CatalogState(status: CatalogStatus.ready, page: previous));
      // The mutation succeeded even if refreshing the list subsequently fails.
      // Never silently retry a write after an ambiguous network failure.
      final nextPage =
          deleting &&
              previous != null &&
              previous.items.length == 1 &&
              previous.currentPage > 1
          ? previous.currentPage - 1
          : previous?.currentPage ?? 1;
      await load(page: nextPage);
      return true;
    } catch (error) {
      if (!isClosed && revision == _revision) {
        emit(
          CatalogState(
            status: state.status,
            page: previous,
            failure: LaravelFailure.from(error),
          ),
        );
      }
      return false;
    }
  }

  @override
  Future<void> close() {
    ++_revision;
    return super.close();
  }
}
