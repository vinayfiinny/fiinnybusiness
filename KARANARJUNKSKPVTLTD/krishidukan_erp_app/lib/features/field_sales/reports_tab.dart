import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme.dart';
import '../../core/format.dart';
import '../../widgets/form_bits.dart';
import '../../widgets/ui.dart';
import 'field_sales_models.dart';
import 'field_sales_repository.dart';
import 'period.dart';

/// The rep's own work over a period, in numbers.
class ReportsTab extends ConsumerStatefulWidget {
  const ReportsTab({super.key, required this.uid});
  final String? uid;

  @override
  ConsumerState<ReportsTab> createState() => _ReportsTabState();
}

class _ReportsTabState extends ConsumerState<ReportsTab> {
  static const _periods = [
    SalesPeriod.week,
    SalesPeriod.month,
    SalesPeriod.lastMonth,
  ];
  SalesPeriod _period = SalesPeriod.month;

  @override
  Widget build(BuildContext context) {
    final (from, to) = _period.range;
    final key = (from, to, widget.uid);
    final sessions = ref.watch(fsSessionsProvider(key));
    final visits = ref.watch(fsVisitsProvider(key));
    final attendance = ref.watch(fsAttendanceProvider(key));
    final expenses = ref.watch(fsExpensesProvider(key));
    final all = <AsyncValue<Object?>>[sessions, visits, attendance, expenses];
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 110),
      children: [
        ChoiceRow(
          options: [for (final p in _periods) p.label],
          selected: _period.label,
          onSelected: (x) => setState(
            () => _period = _periods.firstWhere((p) => p.label == x),
          ),
        ),
        const SizedBox(height: 6),
        Text('${fmtDateKey(from)} – ${fmtDateKey(to)}', style: AppText.label),
        const SizedBox(height: 12),
        if (all.any((x) => x.hasError))
          Text(
            'Could not load your report. Check your connection.',
            style: AppText.body.copyWith(color: AppColors.critical),
          )
        else if (all.any((x) => !x.hasValue))
          const Center(child: CircularProgressIndicator())
        else
          ..._report(
            SalesReport(
              sessions: sessions.value!,
              visits: visits.value!,
              attendance: attendance.value!,
              expenses: expenses.value!,
            ),
          ),
      ],
    );
  }

  List<Widget> _report(SalesReport r) => [
    _pair(
      StatTile(
        label: 'Visits',
        value: '${r.visitCount}',
        icon: Icons.storefront_rounded,
        color: AppColors.primary,
        sub: '${r.visitsPerDay.toStringAsFixed(1)} per day worked',
      ),
      StatTile(
        label: 'Stores',
        value: '${r.stores}',
        icon: Icons.store_mall_directory_rounded,
        color: AppColors.b2b,
        sub: 'different stores',
      ),
    ),
    _pair(
      StatTile(
        label: 'Days worked',
        value: '${r.daysWorked}',
        icon: Icons.event_available_rounded,
        color: AppColors.good,
        sub: r.minutes == 0 ? null : fmtMinutes(r.minutes),
      ),
      StatTile(
        label: 'Distance',
        value: '${r.km} km',
        icon: Icons.route_rounded,
        color: AppColors.online,
      ),
    ),
    _pair(
      StatTile(
        label: 'Orders',
        value: fmtInrCompact(r.orders),
        icon: Icons.shopping_bag_rounded,
        color: AppColors.pos,
      ),
      StatTile(
        label: 'Collected',
        value: fmtInrCompact(r.collected),
        icon: Icons.payments_rounded,
        color: AppColors.good,
      ),
    ),
    _pair(
      StatTile(
        label: 'Expenses',
        value: fmtInrCompact(r.claimed),
        icon: Icons.receipt_long_rounded,
        color: AppColors.warning,
        sub: 'claimed',
      ),
      StatTile(
        label: 'Pending',
        value: fmtInrCompact(r.pending),
        icon: Icons.hourglass_top_rounded,
        color: AppColors.warning,
        sub: 'awaiting approval',
      ),
    ),
    if (r.visitCount > 0) ...[
      const SectionHeader('Visits per day'),
      AppCard(
        child: Column(
          children: [
            for (final d in r.byDay.keys.toList()..sort())
              _bar(fmtDateKey(d), r.byDay[d]!, r.byDay.values),
          ],
        ),
      ),
      const SectionHeader('What the visits were for'),
      AppCard(
        child: Column(
          children: [
            for (final e in r.byPurpose.entries)
              _bar(visitPurposes[e.key] ?? e.key, e.value, r.byPurpose.values),
          ],
        ),
      ),
    ],
  ];

  Widget _pair(Widget a, Widget b) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: a),
          const SizedBox(width: 10),
          Expanded(child: b),
        ],
      ),
    ),
  );

  Widget _bar(String label, int n, Iterable<int> all) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        Expanded(flex: 2, child: Text(label, style: AppText.label)),
        const SizedBox(width: 8),
        Expanded(
          flex: 3,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: LinearProgressIndicator(
              value: n / all.reduce((a, b) => a > b ? a : b),
              minHeight: 9,
              color: AppColors.primary,
              backgroundColor: AppColors.border,
            ),
          ),
        ),
        SizedBox(
          width: 30,
          child: Text(
            '$n',
            textAlign: TextAlign.right,
            style: AppText.body.copyWith(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
}
