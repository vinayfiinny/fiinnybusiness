import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/access.dart';

import '../features/analytics/bills_screen.dart';
import '../features/analytics/position_screen.dart';
import '../features/analytics/receivables_screen.dart';
import '../features/billing/sell_screen.dart';
import '../features/catalog/products_screen.dart';
import '../features/customers/customers_screen.dart';
import '../features/home/home_screen.dart';
import '../features/profile/profile_screen.dart';
import '../features/portal_access/portal_access_repository.dart';
import '../widgets/page_search.dart';
import 'native_shortcuts.dart';
import 'navigation.dart';

/// The widget behind each [AppTab]. One map, used by the shell (tabs) and the
/// drawer (screens opened as pages), so the two can never drift apart.
Widget screenForTab(AppTab tab) => switch (tab) {
      AppTab.home => const HomeScreen(),
      AppTab.bills => const BillsScreen(),
      AppTab.dues => const ReceivablesScreen(),
      AppTab.business => const PositionScreen(),
      AppTab.account => const ProfileScreen(),
      AppTab.sell => const SellScreen(),
      AppTab.customers => const CustomersScreen(),
      AppTab.stock => const ProductsScreen(),
    };

/// Use the same set of destinations from the tab shell and standalone tabs.
class StaffPageSearchScope extends ConsumerWidget {
  const StaffPageSearchScope(
      {super.key, required this.child, this.standaloneTab});

  final Widget child;
  final AppTab? standaloneTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(accessProvider);
    if (access == null) return child;
    final canInvite = ref.watch(canInviteRetailersProvider) == true;
    final stack = stackTabsFor(access);
    final navigator = Navigator.of(context);

    void push(Widget screen) {
      navigator.push(MaterialPageRoute<void>(builder: (_) => screen));
    }

    return PageSearchScope(
      pages: staffSearchPages(
        access,
        canInviteRetailers: canInvite,
        push: push,
        openTab: (tab) {
          if (tab == standaloneTab) return;
          if (stack.contains(tab)) {
            ref.read(currentTabProvider.notifier).state = tab;
          }
          if (standaloneTab != null) {
            navigator.popUntil((route) => route.isFirst);
          }
          if (!stack.contains(tab)) push(TabPage(tab));
        },
      ),
      child: child,
    );
  }
}

/// A tab screen opened as a normal page (owners reach Sell / Customers / Stock
/// from the drawer). The screens bring their own Scaffold, so this only adds
/// the bar with the back arrow.
class TabPage extends StatelessWidget {
  const TabPage(this.tab, {super.key});

  final AppTab tab;

  @override
  Widget build(BuildContext context) => StaffPageSearchScope(
        standaloneTab: tab,
        child: Scaffold(
          appBar: AppBar(title: Text(tabMeta[tab]!.drawerLabel)),
          body: screenForTab(tab),
        ),
      );
}
