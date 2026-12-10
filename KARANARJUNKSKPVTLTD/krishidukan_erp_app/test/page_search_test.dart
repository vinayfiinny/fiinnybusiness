import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishidukan_erp/app/native_shortcuts.dart';
import 'package:krishidukan_erp/app/navigation.dart';
import 'package:krishidukan_erp/app/tab_screens.dart';
import 'package:krishidukan_erp/core/access.dart';
import 'package:krishidukan_erp/core/roles.dart';
import 'package:krishidukan_erp/features/auth/auth_repository.dart';
import 'package:krishidukan_erp/features/catalog/products_screen.dart';
import 'package:krishidukan_erp/features/subscription/subscription_repository.dart';
import 'package:krishidukan_erp/widgets/page_search.dart';

final _field = find.byWidgetPredicate((widget) =>
    widget is TextField && widget.decoration?.hintText == 'Search pages');

void main() {
  PageSearchItem page(String name,
          {List<String> keywords = const [], VoidCallback? onOpen}) =>
      PageSearchItem(
        title: name,
        icon: Icons.description_outlined,
        keywords: keywords,
        onOpen: onOpen ?? () {},
      );

  test('title matches rank before aliases; all query words must match', () {
    final pages = [
      page('Bills', keywords: ['invoices', 'history']),
      page('New B2B invoice', keywords: ['GST wholesale']),
      page('Stock', keywords: ['inventory', 'products']),
    ];
    expect(matchPages(pages, ' InVoIcE '), [pages[1], pages[0]]);
    expect(matchPages(pages, ' b2b   GST '), [pages[1]]);
    expect(matchPages(pages, 'inventory invoice'), isEmpty);
    expect(matchPages(pages, ' \t '), pages);
  });

  test('staff search uses the same role and plan gates as the menu', () {
    List<String> titles(String role, Set<String> screens,
        {bool invites = false}) {
      final sub = TenantSubscription(
        status: SubStatus.active,
        planId: 'team',
        planName: 'Team',
        screens: screens,
      );
      return staffSearchPages(
        Access(can: Capabilities.of(role), sub: sub, planLoaded: true),
        canInviteRetailers: invites,
        openTab: (_) {},
        push: (_) {},
      ).map((item) => item.title).toList();
    }

    final owner = titles('admin', {'worklist', 'inventory'}, invites: true);
    expect(
        owner,
        containsAll([
          'Stock',
          'New B2B invoice',
          'Supplier ledger',
          'Retailer portal access',
        ]));
    expect(owner, isNot(contains('New POS bill')));

    final sales = titles('sales', {'pos', 'worklist'});
    expect(sales, contains('Customers'));
    expect(sales, isNot(contains('New POS bill')));
    expect(sales, isNot(contains('New B2B invoice')));
    expect(sales, isNot(contains('Stock')));
    expect(sales, isNot(contains('Retailer portal access')));
  });

  testWidgets(
      'compact button animates open, focuses input and collapses on back',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 568);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: PageSearchScope(
        pages: [page('Stock')],
        child: const Scaffold(
          body: SafeArea(
            child:
                Align(alignment: Alignment.topRight, child: PageSearchButton()),
          ),
        ),
      ),
    ));

    expect(_field, findsNothing);
    await tester.tap(find.byTooltip('Search pages'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    final panel = find.ancestor(
      of: find.byType(SearchBar),
      matching: find.byWidgetPredicate((widget) =>
          widget is Material && widget.clipBehavior == Clip.antiAlias),
    );
    final partialWidth = tester.getSize(panel).width;
    await tester.pumpAndSettle();
    final fullWidth = tester.getSize(panel).width;
    expect(partialWidth, lessThan(fullWidth));
    expect(tester.testTextInput.isVisible, isTrue);

    await tester.enterText(_field, 'missing');
    await tester.pumpAndSettle();
    expect(find.text('No matching pages'), findsOneWidget);
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    expect(tester.getSize(panel).width, lessThan(fullWidth));
    await tester.pumpAndSettle();
    expect(_field, findsNothing);

    await tester.tap(find.byTooltip('Search pages'));
    await tester.pumpAndSettle();
    expect(find.text('Stock'), findsOneWidget);
    expect(find.text('missing'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('search updates when access changes and submits a valid result',
      (tester) async {
    final opened = <String>[];
    final pages = ValueNotifier<List<PageSearchItem>>([
      page('Stock', onOpen: () => opened.add('Stock')),
      page('Supplier ledger', onOpen: () => opened.add('Supplier ledger')),
    ]);
    addTearDown(pages.dispose);
    await tester.pumpWidget(MaterialApp(
      home: ValueListenableBuilder(
        valueListenable: pages,
        builder: (_, value, child) =>
            PageSearchScope(pages: value, child: child!),
        child: const Scaffold(body: PageSearchButton()),
      ),
    ));
    await tester.tap(find.byTooltip('Search pages'));
    await tester.pumpAndSettle();
    await tester.enterText(_field, 'supplier');
    await tester.pumpAndSettle();
    expect(find.text('Supplier ledger'), findsOneWidget);

    pages.value = [pages.value.first];
    await tester.pumpAndSettle();
    expect(find.text('Supplier ledger'), findsNothing);
    expect(find.text('No matching pages'), findsOneWidget);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(opened, isEmpty);

    await tester.enterText(_field, 'stock');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(opened, ['Stock']);
    expect(_field, findsNothing);
  });

  testWidgets('owner search navigates through standalone and shell tabs',
      (tester) async {
    const plan = TenantSubscription(
      status: SubStatus.active,
      planId: 'team',
      planName: 'Team',
      screens: {'inventory'},
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [
        appUserProvider.overrideWith((ref) async => null),
        authStateProvider.overrideWith((ref) => Stream.value(null)),
        accessProvider.overrideWithValue(
          Access(can: Capabilities.of('admin'), sub: plan, planLoaded: true),
        ),
      ],
      child: MaterialApp(
        home: StaffPageSearchScope(
          child: Consumer(builder: (context, ref, _) {
            final selected = ref.watch(currentTabProvider);
            return Scaffold(
              body: Column(
                children: [
                  const PageSearchButton(),
                  Text('Current tab ${selected.name}'),
                ],
              ),
            );
          }),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Search pages').hitTestable());
    await tester.pumpAndSettle();
    await tester.enterText(_field, 'inventory');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Stock'));
    await tester.pumpAndSettle();
    expect(find.byType(ProductsScreen).hitTestable(), findsOneWidget);

    await tester.tap(find.byTooltip('Search pages').hitTestable());
    await tester.pumpAndSettle();
    await tester.enterText(_field, 'order history');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Bills'));
    await tester.pumpAndSettle();

    expect(find.byType(ProductsScreen), findsNothing);
    expect(find.text('Current tab bills'), findsOneWidget);
  });
}
