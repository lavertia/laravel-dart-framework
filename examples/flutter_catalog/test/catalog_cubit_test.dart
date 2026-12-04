import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:laravel_flutter/laravel_flutter.dart';
import 'package:laravel_flutter_catalog/features/catalog/application/catalog_cubit.dart';

import 'support/fakes.dart';

void main() {
  test('a late page response cannot replace a newer navigation', () async {
    final first = Completer<PageDto<ProductDto>>();
    final second = Completer<PageDto<ProductDto>>();
    final gateway = FakeCatalogGateway()
      ..onList = (page, _) => page == 1 ? first.future : second.future;
    final cubit = CatalogCubit(gateway);
    addTearDown(cubit.close);
    final earlier = cubit.load(page: 1);
    final latest = cubit.load(page: 2);
    second.complete(
      PageDto(
        items: const [ProductDto(id: 2, name: 'Newer', sku: 'N')],
        total: 2,
        currentPage: 2,
        perPage: 1,
        lastPage: 2,
      ),
    );
    await latest;
    first.complete(
      PageDto(
        items: const [ProductDto(id: 1, name: 'Older', sku: 'O')],
        total: 2,
        currentPage: 1,
        perPage: 1,
        lastPage: 2,
      ),
    );
    await earlier;
    expect(cubit.state.page?.currentPage, 2);
    expect(cubit.state.page?.items.single.name, 'Newer');
  });

  test(
    'a failed reload preserves data and distinguishes forbidden from network',
    () async {
      final gateway = FakeCatalogGateway();
      final cubit = CatalogCubit(gateway);
      addTearDown(cubit.close);
      await cubit.load();
      gateway.listError = const ApiForbiddenException();
      await cubit.load();
      expect(cubit.state.status, CatalogStatus.failed);
      expect(cubit.state.page?.items, hasLength(10));
      expect(cubit.state.failure?.kind, LaravelFailureKind.forbidden);
      gateway.listError = const ApiRateLimitException(retryAfterSeconds: 12);
      await cubit.load();
      expect(cubit.state.failure?.kind, LaravelFailureKind.rateLimited);
      expect(cubit.state.failure?.retryAfterSeconds, 12);
    },
  );

  test(
    'pending writes reject duplicate submissions and do not auto-retry',
    () async {
      final gate = Completer<void>();
      final gateway = FakeCatalogGateway()..writeBarrier = gate.future;
      final cubit = CatalogCubit(gateway);
      addTearDown(cubit.close);
      await cubit.load();
      final first = cubit.save(name: 'New', sku: 'NEW');
      expect(await cubit.save(name: 'New', sku: 'NEW'), isFalse);
      expect(cubit.state.saving, isTrue);
      expect(gateway.createCalls, 1);
      gateway.writeError = const ApiTransportException(
        ApiTransportFailure.timeout,
      );
      gate.complete();
      expect(await first, isFalse);
      expect(gateway.createCalls, 1);
      expect(cubit.state.saving, isFalse);
      expect(cubit.state.failure?.kind, LaravelFailureKind.network);
    },
  );

  test(
    'successful mutation remains successful if list refresh fails',
    () async {
      final gateway = FakeCatalogGateway();
      final cubit = CatalogCubit(gateway);
      addTearDown(cubit.close);
      await cubit.load();
      gateway.listError = const ApiTransportException(
        ApiTransportFailure.network,
      );
      expect(await cubit.save(name: '  Created  ', sku: ' NEW '), isTrue);
      expect(gateway.rows.last.name, 'Created');
      expect(gateway.rows.last.sku, 'NEW');
      expect(gateway.createCalls, 1);
      expect(cubit.state.failure?.kind, LaravelFailureKind.network);
    },
  );

  test(
    'deleting the last row on a page returns to a valid previous page',
    () async {
      final gateway = FakeCatalogGateway(count: 11);
      final cubit = CatalogCubit(gateway);
      addTearDown(cubit.close);
      await cubit.load(page: 2);
      expect(await cubit.delete(cubit.state.page!.items.single), isTrue);
      expect(cubit.state.page?.currentPage, 1);
      expect(cubit.state.page?.total, 10);
      expect(gateway.deleteCalls, 1);
    },
  );

  test(
    'editing retains SKU and does not navigate away from a one-row last page',
    () async {
      final gateway = FakeCatalogGateway(count: 11);
      final cubit = CatalogCubit(gateway);
      addTearDown(cubit.close);
      await cubit.load(page: 2);
      final product = cubit.state.page!.items.single;
      expect(
        await cubit.save(product: product, name: 'Renamed', sku: 'IGNORED'),
        isTrue,
      );
      expect(cubit.state.page?.currentPage, 2);
      expect(cubit.state.page?.items.single.sku, product.sku);
      expect(cubit.state.page?.items.single.name, 'Renamed');
    },
  );

  test('closing a session discards late API results', () async {
    final result = Completer<PageDto<ProductDto>>();
    final gateway = FakeCatalogGateway()..onList = (_, _) => result.future;
    final cubit = CatalogCubit(gateway);
    final pending = cubit.load();
    await cubit.close();
    result.complete(
      PageDto(
        items: const [],
        total: 0,
        currentPage: 1,
        perPage: 10,
        lastPage: 1,
      ),
    );
    await pending;
    expect(cubit.state.page, isNull);
  });
}
