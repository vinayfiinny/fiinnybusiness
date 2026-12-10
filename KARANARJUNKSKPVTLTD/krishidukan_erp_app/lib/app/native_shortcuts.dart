import 'package:flutter/material.dart';

import '../core/access.dart';
import '../features/billing/b2b_invoice_screen.dart';
import '../features/billing/pos_screen.dart';
import '../features/business/expenses_screen.dart';
import '../features/business/online_orders_screen.dart';
import '../features/business/stock_movements_screen.dart';
import '../features/business/suppliers_screen.dart';
import '../features/khata/khata_screen.dart';
import '../features/portal_access/portal_access_screen.dart';
import '../widgets/page_search.dart';
import 'navigation.dart';

class NativeShortcut {
  const NativeShortcut(this.title, this.icon, this.screen, this.keywords);

  final String title;
  final IconData icon;
  final Widget screen;
  final List<String> keywords;
}

List<NativeShortcut> billingShortcuts(Access access) => [
      if (access.pos)
        const NativeShortcut('New POS bill', Icons.add_shopping_cart_rounded,
            PosScreen(), ['counter sale', 'cash bill', 'create invoice']),
      if (access.b2b)
        const NativeShortcut('New B2B invoice', Icons.note_add_outlined,
            B2bInvoiceScreen(), ['gst invoice', 'wholesale', 'create bill']),
    ];

List<NativeShortcut> ledgerShortcuts(Access access) => [
      if (access.khata)
        const NativeShortcut('Khata (Udhari)', Icons.menu_book_outlined,
            KhataScreen(), ['credit', 'ledger', 'customer payments']),
      if (access.suppliers)
        const NativeShortcut('Supplier ledger', Icons.local_shipping_outlined,
            SuppliersScreen(), ['purchase', 'vendor']),
      if (access.stockMovements)
        const NativeShortcut('Stock movement', Icons.swap_vert_rounded,
            StockMovementsScreen(), ['inventory', 'stock history']),
      if (access.expenses)
        const NativeShortcut('Expenses', Icons.receipt_outlined,
            ExpensesScreen(), ['spending', 'expense']),
      if (access.onlineOrders)
        const NativeShortcut('Online orders', Icons.shopping_bag_outlined,
            OnlineOrdersScreen(), ['online sales', 'dispatch']),
    ];

const retailerAccessShortcut = NativeShortcut(
  'Retailer portal access',
  Icons.storefront_outlined,
  PortalAccessScreen(),
  ['invite retailer', 'portal account'],
);

const _tabKeywords = <AppTab, List<String>>{
  AppTab.home: ['dashboard', 'overview', 'reports'],
  AppTab.bills: ['invoices', 'sales history', 'order history'],
  AppTab.dues: ['receivables', 'outstanding', 'payments'],
  AppTab.business: ['balance', 'reports', 'analytics'],
  AppTab.account: ['profile', 'settings', 'subscription'],
  AppTab.sell: ['billing', 'sales'],
  AppTab.customers: ['buyers', 'partners', 'retailers'],
  AppTab.stock: ['products', 'inventory', 'catalog'],
};

List<PageSearchItem> staffSearchPages(
  Access access, {
  required bool canInviteRetailers,
  required ValueChanged<AppTab> openTab,
  required ValueChanged<Widget> push,
}) =>
    [
      for (final tab in tabsFor(access))
        PageSearchItem(
          title: tabMeta[tab]!.drawerLabel,
          icon: tabMeta[tab]!.icon,
          keywords: [tabMeta[tab]!.barLabel, ..._tabKeywords[tab]!],
          onOpen: () => openTab(tab),
        ),
      for (final link in [
        ...billingShortcuts(access),
        ...ledgerShortcuts(access),
        if (canInviteRetailers) retailerAccessShortcut,
      ])
        PageSearchItem(
          title: link.title,
          icon: link.icon,
          keywords: link.keywords,
          onOpen: () => push(link.screen),
        ),
    ];
