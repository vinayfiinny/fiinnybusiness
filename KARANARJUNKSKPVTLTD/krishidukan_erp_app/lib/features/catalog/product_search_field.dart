import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../widgets/form_bits.dart';
import '../../widgets/record_suggestions.dart';
import 'catalog_repository.dart';
import 'product.dart';

/// Products are drawn from productsProvider, which is scoped to the signed-in
/// business and excludes deleted products.
class ProductSearchField extends ConsumerWidget {
  const ProductSearchField({
    super.key,
    required this.controller,
    required this.onSelected,
    this.decoration = const InputDecoration(
      labelText: 'Search products',
      prefixIcon: Icon(Icons.search),
      isDense: true,
    ),
    this.validator,
    this.onChanged,
    this.excludeId,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final ValueChanged<Product> onSelected;
  final InputDecoration decoration;
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onChanged;
  final String? excludeId;
  final bool autofocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(productsProvider);
    final products = state.isLoading || state.hasError
        ? const <Product>[]
        : state.valueOrNull ?? const <Product>[];
    return RecordSuggestions<Product>(
      controller: controller,
      fieldBuilder: (focus) => TextFormField(
        controller: controller,
        focusNode: focus,
        autofocus: autofocus,
        decoration: decoration,
        validator: validator,
        onChanged: onChanged,
        textCapitalization: TextCapitalization.words,
      ),
      matches: (query) => suggestProducts(
        products.where((product) => product.id != excludeId),
        query,
      ),
      title: (product) => product.name,
      detail: (product) => [
        if (product.mfgCompany.isNotEmpty) product.mfgCompany,
        if (product.productNumber.isNotEmpty) product.productNumber,
        'Stock ${fmtQty(product.stock)} ${product.baseUnit}',
      ].join('  ·  '),
      onSelected: onSelected,
    );
  }
}

Iterable<Product> suggestProducts(
    Iterable<Product> products, String query) sync* {
  if (query.isEmpty) return;
  final otherMatches = <Product>[];
  for (final product in products) {
    final name = product.name.trim().toLowerCase();
    if (name.isEmpty) continue;
    if (name.startsWith(query)) {
      yield product;
    } else if (name.contains(query) ||
        product.mfgCompany.toLowerCase().contains(query) ||
        product.barcode.toLowerCase().startsWith(query) ||
        product.productNumber.toLowerCase().startsWith(query)) {
      otherMatches.add(product);
    }
  }
  yield* otherMatches;
}
