import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:laravel_flutter/laravel_flutter.dart';

import '../../../core/i18n/failure_message.dart';
import '../../../core/i18n/generated/translations.g.dart';
import '../application/catalog_cubit.dart';

final class ProductFormPage extends StatefulWidget {
  const ProductFormPage({this.product, super.key});
  final ProductDto? product;
  @override
  State<ProductFormPage> createState() => _ProductFormPageState();
}

final class _ProductFormPageState extends State<ProductFormPage> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.product?.name ?? '');
  late final _sku = TextEditingController(text: widget.product?.sku ?? '');
  @override
  void dispose() {
    _name.dispose();
    _sku.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_form.currentState!.validate()) return;
    final saved = await context.read<CatalogCubit>().save(
      product: widget.product,
      name: _name.text,
      sku: _sku.text,
    );
    if (mounted && saved) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final text = Translations.of(context);
    return BlocBuilder<CatalogCubit, CatalogState>(
      builder: (context, state) {
        return PopScope(
          canPop: !state.saving,
          child: Scaffold(
            appBar: AppBar(
              title: Text(
                widget.product == null ? text.newProduct : text.editProduct,
              ),
            ),
            body: SafeArea(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 600),
                    child: Form(
                      key: _form,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (state.failure case final failure?) ...[
                            Semantics(
                              liveRegion: true,
                              child: Text(
                                failureMessage(text, failure),
                                key: const Key('product-error'),
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ),
                            const SizedBox(height: 20),
                          ],
                          TextFormField(
                            key: const Key('product-name-field'),
                            controller: _name,
                            enabled: !state.saving,
                            autofocus: true,
                            maxLength: 200,
                            textInputAction: widget.product == null
                                ? TextInputAction.next
                                : TextInputAction.done,
                            onFieldSubmitted: widget.product == null
                                ? null
                                : (_) => _submit(),
                            decoration: InputDecoration(
                              labelText: text.productName,
                            ),
                            validator: (value) =>
                                value == null ||
                                    value.trim().isEmpty ||
                                    value.trim().length > 200
                                ? text.nameRequired
                                : null,
                          ),
                          const SizedBox(height: 20),
                          TextFormField(
                            key: const Key('sku-field'),
                            controller: _sku,
                            enabled: !state.saving,
                            readOnly: widget.product != null,
                            maxLength: 64,
                            textInputAction: TextInputAction.done,
                            onFieldSubmitted: (_) => _submit(),
                            decoration: InputDecoration(
                              labelText: text.sku,
                              helperText: widget.product != null
                                  ? text.skuImmutable
                                  : null,
                              helperMaxLines: 3,
                            ),
                            validator: (value) =>
                                value == null ||
                                    value.trim().isEmpty ||
                                    value.trim().length > 64
                                ? text.skuRequired
                                : null,
                          ),
                          const SizedBox(height: 24),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              TextButton(
                                onPressed: state.saving
                                    ? null
                                    : () => Navigator.of(context).pop(false),
                                child: Text(text.cancel),
                              ),
                              const SizedBox(width: 12),
                              FilledButton.icon(
                                key: const Key('save-product-button'),
                                onPressed: state.saving ? null : _submit,
                                icon: state.saving
                                    ? const SizedBox.square(
                                        dimension: 16,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Icon(Icons.check),
                                label: Text(
                                  state.saving ? text.saving : text.save,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
