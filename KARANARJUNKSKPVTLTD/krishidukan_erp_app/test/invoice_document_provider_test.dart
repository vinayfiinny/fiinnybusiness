import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishidukan_erp/features/portal/invoice_design.dart';
import 'package:krishidukan_erp/features/portal/invoice_document_provider.dart';

void main() {
  test('an open invoice follows changes to the web branding document',
      () async {
    final branding = StreamController<Map<String, dynamic>?>();
    const id = 'saved-invoice';
    final provider = invoiceDocumentProvider(id);
    final container = ProviderContainer(overrides: [
      invoiceOrderProvider(id).overrideWith((ref) => Stream.value({
            'invoiceType': 'B2B_GST',
            'orderNumber': 'B2B-101',
          })),
      invoiceBrandingProvider.overrideWith((ref) => branding.stream),
    ]);
    addTearDown(() async {
      container.dispose();
      await branding.close();
    });

    final original = Completer<InvoiceDocument>();
    final updated = Completer<InvoiceDocument>();
    container.listen(provider, (previous, next) {
      final invoice = next.asData?.value;
      if (invoice == null) return;
      if (invoice.html.contains('Original business name') &&
          !original.isCompleted) {
        original.complete(invoice);
      }
      if (invoice.html.contains('New business name') && !updated.isCompleted) {
        updated.complete(invoice);
      }
    });
    branding.add({'businessName': 'Original business name'});
    final first = await original.future.timeout(const Duration(seconds: 3));
    expect(first.html, contains('B2B-101'));

    branding.add({'businessName': 'New business name'});
    final second = await updated.future.timeout(const Duration(seconds: 3));
    expect(second.html, contains('B2B-101'));
    expect(second.html, isNot(contains('Original business name')));
  });

  test('only saved B2B invoice designs resolve to a published document', () {
    final order = {
      'invoiceType': 'B2B_GST',
      'invoiceDesign': {'id': 'b2b_a4', 'version': 3.0},
    };
    expect(savedInvoiceDesign(order), (id: 'b2b_a4', version: 3));
    expect(savedInvoiceDesign({...order, 'invoiceType': 'POS'}), isNull);
    expect(savedInvoiceDesign({...order, 'invoiceDesign': null}), isNull);
    expect(
      savedInvoiceDesign({
        ...order,
        'invoiceDesign': {'id': 'b2b_a4', 'version': 0},
      }),
      isNull,
    );
  });
}
