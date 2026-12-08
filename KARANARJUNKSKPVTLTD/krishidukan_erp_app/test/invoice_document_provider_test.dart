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

  test('a failed settings read stops export until the invoice recovers',
      () async {
    final branding = StreamController<Map<String, dynamic>?>();
    const id = 'offline-invoice';
    final provider = invoiceDocumentProvider(id);
    final container = ProviderContainer(overrides: [
      invoiceOrderProvider(id).overrideWith((ref) => Stream.value({
            'invoiceType': 'B2B_GST',
            'orderNumber': 'B2B-102',
          })),
      invoiceBrandingProvider.overrideWith((ref) => branding.stream),
    ]);
    addTearDown(() async {
      container.dispose();
      await branding.close();
    });

    final states = StreamController<AsyncValue<InvoiceDocument?>>();
    addTearDown(states.close);
    container.listen(provider, (_, next) => states.add(next));

    final error = TimeoutException('Could not load invoice data.');
    branding.addError(error);
    final failed = await states.stream
        .firstWhere((state) => state.hasError)
        .timeout(const Duration(seconds: 3));
    expect(failed.error, same(error));
    expect(failed.asData, isNull);

    final recovered = Completer<InvoiceDocument>();
    container.listen(provider, (_, next) {
      final invoice = next.asData?.value;
      if (invoice != null && !recovered.isCompleted) {
        recovered.complete(invoice);
      }
    });
    branding.add({'businessName': 'Restored business'});
    final invoice = await recovered.future.timeout(const Duration(seconds: 3));
    expect(invoice.html, contains('Restored business'));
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
