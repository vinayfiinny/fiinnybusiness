import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../widgets/record_suggestions.dart';
import 'customer.dart';
import 'customers_repository.dart';

class CustomerNameField extends ConsumerWidget {
  const CustomerNameField({
    super.key,
    required this.controller,
    required this.label,
    required this.onSelected,
    this.onChanged,
    this.onEditingComplete,
  });

  final TextEditingController controller;
  final String label;
  final ValueChanged<Customer> onSelected;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onEditingComplete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(customersProvider);
    final customers = state.isLoading || state.hasError
        ? const <Customer>[]
        : state.valueOrNull ?? const <Customer>[];

    return RecordSuggestions<Customer>(
      controller: controller,
      fieldBuilder: (focus) => TextField(
        controller: controller,
        focusNode: focus,
        textCapitalization: TextCapitalization.words,
        decoration: InputDecoration(labelText: label, isDense: true),
        onChanged: onChanged,
        onEditingComplete: onEditingComplete,
      ),
      matches: (query) =>
          customers.where((c) => c.name.toLowerCase().contains(query)),
      title: (customer) => customer.name,
      detail: (customer) => [customer.phone, customer.placeLine]
          .where((s) => s.isNotEmpty)
          .join('  ·  '),
      onSelected: onSelected,
    );
  }
}
