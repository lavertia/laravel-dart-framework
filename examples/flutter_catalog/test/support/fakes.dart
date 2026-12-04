import 'dart:async';
import 'dart:math' as math;

import 'package:laravel_flutter/laravel_flutter.dart';
import 'package:laravel_flutter_catalog/features/catalog/application/catalog_cubit.dart';

AuthSession testSession({String role = 'admin', int id = 1}) => AuthSession(
  user: UserDto(
    id: id,
    email: '$role@example.test',
    role: role,
    emailVerified: true,
  ),
  expiresAt: DateTime.now().add(const Duration(hours: 1)),
);

final class FakeAuthGateway implements LaravelAuthGateway {
  FakeAuthGateway({AuthSession? session}) : _session = session;
  AuthSession? _session;
  final _changes = StreamController<AuthSession?>.broadcast(sync: true);
  Future<AuthSession>? loginResult;
  Object? loginError;
  int loginCalls = 0;
  int logoutCalls = 0;

  @override
  AuthSession? get session => _session;
  @override
  Stream<AuthSession?> get sessionChanges => _changes.stream;

  void setSession(AuthSession? session) {
    _session = session;
    _changes.add(session);
  }

  @override
  Future<AuthSession?> restoreSession() async => _session;
  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    loginCalls++;
    if (loginError case final error?) throw error;
    final session = await (loginResult ?? Future.value(testSession()));
    setSession(session);
    return session;
  }

  @override
  Future<void> logout() async {
    logoutCalls++;
    setSession(null);
  }

  @override
  Future<void> clearSession({AuthSession? expectedSession}) async {
    if (expectedSession == null || identical(expectedSession, _session)) {
      setSession(null);
    }
  }

  Future<void> close() => _changes.close();
}

final class FakeCatalogGateway implements CatalogGateway {
  FakeCatalogGateway({int count = 12})
    : rows = List.generate(
        count,
        (index) => ProductDto(
          id: index + 1,
          name: 'Product ${index + 1}',
          sku: 'SKU-${index + 1}',
        ),
      );

  final List<ProductDto> rows;
  final requestedPages = <int>[];
  Future<PageDto<ProductDto>> Function(int page, int perPage)? onList;
  Future<void>? writeBarrier;
  Object? listError;
  Object? writeError;
  int createCalls = 0;
  int updateCalls = 0;
  int deleteCalls = 0;

  @override
  Future<PageDto<ProductDto>> list({int page = 1, int perPage = 10}) async {
    requestedPages.add(page);
    if (onList case final handler?) return handler(page, perPage);
    if (listError case final error?) throw error;
    return PageDto<ProductDto>(
      items: rows.skip((page - 1) * perPage).take(perPage),
      total: rows.length,
      currentPage: page,
      perPage: perPage,
      lastPage: math.max(1, (rows.length / perPage).ceil()),
    );
  }

  Future<void> _write() async {
    await writeBarrier;
    if (writeError case final error?) throw error;
  }

  @override
  Future<ProductDto> create({required String name, required String sku}) async {
    createCalls++;
    await _write();
    final product = ProductDto(
      id: rows.fold<int>(0, (value, row) => math.max(value, row.id)) + 1,
      name: name,
      sku: sku,
    );
    rows.add(product);
    return product;
  }

  @override
  Future<ProductDto> update(int id, {required String name}) async {
    updateCalls++;
    await _write();
    final index = rows.indexWhere((row) => row.id == id);
    final old = rows[index];
    return rows[index] = ProductDto(
      id: old.id,
      name: name,
      sku: old.sku,
      categoryId: old.categoryId,
      category: old.category,
    );
  }

  @override
  Future<void> delete(int id) async {
    deleteCalls++;
    await _write();
    rows.removeWhere((row) => row.id == id);
  }
}
