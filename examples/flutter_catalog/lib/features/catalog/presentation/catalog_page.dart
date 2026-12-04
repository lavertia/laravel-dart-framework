import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:laravel_flutter/laravel_flutter.dart';

import '../../../core/i18n/failure_message.dart';
import '../../../core/i18n/generated/translations.g.dart';
import '../application/catalog_cubit.dart';
import 'product_form_page.dart';

final class CatalogPage extends StatelessWidget {
  const CatalogPage({required this.user, super.key});
  final UserDto user;
  bool get _canWrite => user.role == 'admin';

  Future<void> _edit(BuildContext context, {ProductDto? product}) async {
    final cubit = context.read<CatalogCubit>();
    cubit.clearFailure();
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => BlocProvider.value(
          value: cubit,
          child: ProductFormPage(product: product),
        ),
      ),
    );
    if (context.mounted && saved == true) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(Translations.of(context).saved)));
    }
  }

  Future<void> _delete(BuildContext context, ProductDto product) async {
    final text = Translations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(text.deleteTitle),
        content: Text(text.deleteBody(name: product.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(text.cancel),
          ),
          FilledButton(
            key: const Key('confirm-delete-button'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(text.delete),
          ),
        ],
      ),
    );
    if (!context.mounted || confirmed != true) return;
    final deleted = await context.read<CatalogCubit>().delete(product);
    if (context.mounted && deleted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(text.deleted)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = Translations.of(context);
    return BlocBuilder<CatalogCubit, CatalogState>(
      builder: (context, state) {
        final busy = state.loading || state.saving;
        final page = state.page;
        return LayoutBuilder(
          builder: (context, constraints) {
            final wide = constraints.maxWidth >= 760;
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1180),
                child: Padding(
                  padding: EdgeInsets.all(wide ? 32 : 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 16,
                        runSpacing: 12,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                text.catalog,
                                style: Theme.of(context)
                                    .textTheme
                                    .headlineMedium,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                user.email,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ],
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                key: const Key('refresh-products-button'),
                                tooltip: text.refresh,
                                onPressed: busy
                                    ? null
                                    : () => context.read<CatalogCubit>().load(),
                                icon: const Icon(Icons.refresh),
                              ),
                              if (_canWrite)
                                FilledButton.icon(
                                  key: const Key('new-product-button'),
                                  onPressed: busy ? null : () => _edit(context),
                                  icon: const Icon(Icons.add),
                                  label: Text(text.newProduct),
                                ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(
                        _canWrite
                            ? text.catalogSubtitle
                            : text.permissionNotice,
                      ),
                      const SizedBox(height: 20),
                      if (busy) const LinearProgressIndicator(),
                      if (state.failure case final failure?) ...[
                        Material(
                          color: Theme.of(context).colorScheme.errorContainer,
                          borderRadius: BorderRadius.circular(12),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Semantics(
                                    liveRegion: true,
                                    child: Text(
                                      failureMessage(text, failure),
                                      key: const Key('catalog-error'),
                                    ),
                                  ),
                                ),
                                TextButton(
                                  onPressed: busy
                                      ? null
                                      : () =>
                                            context.read<CatalogCubit>().load(),
                                  child: Text(text.retry),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      Expanded(
                        child: page == null
                            ? Center(
                                child: Text(
                                  state.loading
                                      ? text.loading
                                      : text.errorTitle,
                                ),
                              )
                            : page.items.isEmpty
                            ? Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.inventory_2_outlined,
                                      size: 52,
                                    ),
                                    const SizedBox(height: 16),
                                    Text(
                                      text.emptyTitle,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleLarge,
                                    ),
                                    const SizedBox(height: 8),
                                    Text(text.emptyBody),
                                  ],
                                ),
                              )
                            : wide
                            ? _table(context, page.items, busy)
                            : _list(context, page.items, busy),
                      ),
                      if (page != null)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(top: 14),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  text.pageOf(
                                    page: page.currentPage,
                                    pages: page.lastPage,
                                    total: page.total,
                                  ),
                                  key: const Key('pagination-label'),
                                ),
                              ),
                              IconButton(
                                key: const Key('previous-page-button'),
                                tooltip: text.previous,
                                onPressed: busy || page.currentPage <= 1
                                    ? null
                                    : () => context.read<CatalogCubit>().load(
                                        page: page.currentPage - 1,
                                      ),
                                icon: const Icon(Icons.chevron_left),
                              ),
                              IconButton(
                                key: const Key('next-page-button'),
                                tooltip: text.next,
                                onPressed:
                                    busy || page.currentPage >= page.lastPage
                                    ? null
                                    : () => context.read<CatalogCubit>().load(
                                        page: page.currentPage + 1,
                                      ),
                                icon: const Icon(Icons.chevron_right),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _actions(BuildContext context, ProductDto product, bool busy) {
    final text = Translations.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          key: Key('edit-product-${product.id}'),
          tooltip: text.edit,
          onPressed: busy ? null : () => _edit(context, product: product),
          icon: const Icon(Icons.edit_outlined),
        ),
        IconButton(
          key: Key('delete-product-${product.id}'),
          tooltip: text.delete,
          onPressed: busy ? null : () => _delete(context, product),
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    );
  }

  Widget _table(BuildContext context, List<ProductDto> products, bool busy) {
    final text = Translations.of(context);
    return SingleChildScrollView(
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          columns: [
            DataColumn(label: Text(text.productName)),
            DataColumn(label: Text(text.sku)),
            DataColumn(label: Text(text.category)),
            if (_canWrite) DataColumn(label: Text(text.edit)),
          ],
          rows: products
              .map(
                (product) => DataRow(
                  key: ValueKey<String>('product-${product.id}'),
                  cells: [
                    DataCell(
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 300),
                        child: Text(
                          product.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    DataCell(Text(product.sku)),
                    DataCell(
                      Text(product.category?.name ?? text.uncategorized),
                    ),
                    if (_canWrite) DataCell(_actions(context, product, busy)),
                  ],
                ),
              )
              .toList(),
        ),
      ),
    );
  }

  Widget _list(BuildContext context, List<ProductDto> products, bool busy) =>
      ListView.separated(
        itemCount: products.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final product = products[index];
          return ListTile(
            key: ValueKey<String>('product-${product.id}'),
            contentPadding: const EdgeInsets.symmetric(vertical: 8),
            title: Text(
              product.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(product.sku),
            trailing: _canWrite ? _actions(context, product, busy) : null,
          );
        },
      );
}
