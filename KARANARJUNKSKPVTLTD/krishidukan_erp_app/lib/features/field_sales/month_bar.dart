import 'package:flutter/material.dart';

import '../../app/theme.dart';
import 'field_sales_models.dart';

/// "‹ December 2026 ›". Stops at [latest], by default the current month.
class MonthBar extends StatelessWidget {
  const MonthBar(
      {super.key, required this.month, required this.onChanged, this.latest});
  final String month;
  final String? latest;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final max = latest ?? istDateKey().substring(0, 7);
    return Row(children: [
      IconButton(
          tooltip: 'Previous month',
          icon: const Icon(Icons.chevron_left_rounded),
          onPressed: () => onChanged(previousMonth(month))),
      Expanded(
          child: Text(fmtMonth(month),
              textAlign: TextAlign.center, style: AppText.section)),
      IconButton(
          tooltip: 'Next month',
          icon: const Icon(Icons.chevron_right_rounded),
          onPressed: month.compareTo(max) >= 0
              ? null
              : () => onChanged(nextMonth(month))),
    ]);
  }
}
