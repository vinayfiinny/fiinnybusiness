import 'field_sales_models.dart';

/// The periods offered on the manager's screen and the rep's reports.
enum SalesPeriod { today, week, month30, month, lastMonth }

extension SalesPeriodX on SalesPeriod {
  String get label => switch (this) {
        SalesPeriod.today => 'Today',
        SalesPeriod.week => '7 days',
        SalesPeriod.month30 => '30 days',
        SalesPeriod.month => 'This month',
        SalesPeriod.lastMonth => 'Last month',
      };

  /// First and last day.
  (String, String) get range {
    final today = istDateKey();
    final last = previousMonth(today.substring(0, 7));
    return switch (this) {
      SalesPeriod.today => (today, today),
      SalesPeriod.week => (istDaysAgo(6), today),
      SalesPeriod.month30 => (istDaysAgo(29), today),
      SalesPeriod.month => (istMonthStart(), today),
      SalesPeriod.lastMonth => ('$last-01', monthEnd(last)),
    };
  }
}
