import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishidukan_erp/features/auth/auth_repository.dart';
import 'package:krishidukan_erp/features/billing/b2b_invoice_screen.dart';
import 'package:krishidukan_erp/features/catalog/catalog_repository.dart';
import 'package:krishidukan_erp/features/catalog/product.dart';

void main() {
  testWidgets('select a catalog suggestion and apply a valid product discount',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final catalog = [
      Product.fromDoc('fertilizer', {
        'name': 'Urea Gold',
        'retailerPrice': 118,
        'gstPct': 18,
        'productNumber': 'KA-123',
      }),
      Product.fromDoc('seed', {'name': 'Maize Seed'}),
    ];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appUserProvider.overrideWith((ref) async => null),
        productsProvider.overrideWith((ref) => Stream.value(catalog)),
      ],
      child: const MaterialApp(home: B2bInvoiceScreen()),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Find'), findsOneWidget);
    final search = find.widgetWithText(TextFormField, 'Search products');
    await tester.ensureVisible(search);
    await tester.enterText(search, 'ka-12');
    await tester.pumpAndSettle();
    expect(find.text('Maize Seed'), findsNothing);
    await tester.tap(find.text('Urea Gold'));
    await tester.pumpAndSettle();

    final discount = find.widgetWithText(TextField, 'Discount %');
    await tester.ensureVisible(discount);
    await tester.enterText(discount, '101');
    await tester.pumpAndSettle();
    expect(find.text('Enter 0 to 100'), findsOneWidget);
    final done = find.widgetWithText(FilledButton, 'Done');
    expect(tester.widget<FilledButton>(done).onPressed, isNull);

    await tester.enterText(discount, '12.5');
    await tester.pumpAndSettle();
    expect(find.text('− ₹14.75'), findsOneWidget);
    expect(find.text('₹103.25'), findsOneWidget);
    await tester.ensureVisible(done);
    await tester.tap(done);
    await tester.pumpAndSettle();

    expect(find.text('12.5% discount · −₹14.75'), findsOneWidget);
    expect(find.text('Product discounts'), findsOneWidget);
  });
}
