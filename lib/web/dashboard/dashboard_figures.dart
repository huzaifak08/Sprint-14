import 'package:digital_munshi/helpers/stock_ledger.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/models/product_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view_model.dart';
import 'package:digital_munshi/web/dashboard/web_period.dart';

/// One day or month of the charts.
class ChartBucket {
  final DateTime start;
  final double sales;
  final double expenses;
  const ChartBucket(this.start, this.sales, this.expenses);
}

/// The dashboard's money figures for one period, worked out as on the phone:
/// sales = what was charged, gross = the sales' profit, net = gross minus
/// expenses.
class DashboardFigures {
  final int saleCount;
  final double sales;
  final double gross;
  final int expenseCount;
  final double expenses;

  /// Oldest first, never in the future. For a single day: the 7 days ending
  /// on it.
  final List<ChartBucket> buckets;

  /// Buckets are months (otherwise days).
  final bool byMonth;

  const DashboardFigures._({
    required this.saleCount,
    required this.sales,
    required this.gross,
    required this.expenseCount,
    required this.expenses,
    required this.buckets,
    required this.byMonth,
  });

  double get net => gross - expenses;

  factory DashboardFigures.of({
    required List<SaleModel> sales,
    required List<ExpenseModel> expenses,
    required WebPeriod period,
    required int? offsetMinutes,
    DateTime? now,
  }) {
    DateTime zoned(DateTime d) => inBusinessZone(d, offsetMinutes);
    final saleDates = [for (final s in sales) zoned(s.dateTime)];
    final expenseDates = [for (final e in expenses) zoned(e.dateTime)];

    var saleCount = 0;
    var charged = 0.0;
    var gross = 0.0;
    for (var i = 0; i < sales.length; i++) {
      if (!period.contains(saleDates[i])) continue;
      saleCount++;
      charged += sales[i].soldAtPrice;
      gross += sales[i].profit;
    }
    var expenseCount = 0;
    var spent = 0.0;
    for (var i = 0; i < expenses.length; i++) {
      if (!period.contains(expenseDates[i])) continue;
      expenseCount++;
      spent += expenses[i].amount;
    }

    final (starts, byMonth) = _starts(
      period,
      zoned(now ?? DateTime.now()),
      saleDates.followedBy(expenseDates),
    );
    DateTime bucketOf(DateTime d) =>
        byMonth ? DateTime(d.year, d.month) : DateTime(d.year, d.month, d.day);

    // A custom range can start or end inside a month; the other periods are
    // whole buckets (a day's chart also shows the days before it).
    bool charted(DateTime d) =>
        period.kind != WebPeriodKind.custom || period.contains(d);
    final salesIn = {for (final s in starts) s: 0.0};
    final expensesIn = {for (final s in starts) s: 0.0};
    void add(Map<DateTime, double> to, DateTime date, double amount) {
      final key = bucketOf(date);
      final total = to[key];
      if (total != null && charted(date)) to[key] = total + amount;
    }

    for (var i = 0; i < sales.length; i++) {
      add(salesIn, saleDates[i], sales[i].soldAtPrice);
    }
    for (var i = 0; i < expenses.length; i++) {
      add(expensesIn, expenseDates[i], expenses[i].amount);
    }

    return DashboardFigures._(
      saleCount: saleCount,
      sales: charged,
      gross: gross,
      expenseCount: expenseCount,
      expenses: spent,
      buckets: [
        for (final s in starts) ChartBucket(s, salesIn[s]!, expensesIn[s]!),
      ],
      byMonth: byMonth,
    );
  }

  static (List<DateTime>, bool byMonth) _starts(
    WebPeriod period,
    DateTime today,
    Iterable<DateTime> dates,
  ) {
    var first = period.from;
    var last = period.to;
    if (period.kind == WebPeriodKind.day) {
      first = DateTime(first!.year, first.month, first.day - 6);
    } else if (period.kind == WebPeriodKind.all) {
      if (dates.isEmpty) return (const [], true);
      first = dates.reduce((a, b) => a.isBefore(b) ? a : b);
      last = dates.reduce((a, b) => a.isAfter(b) ? a : b);
    }
    if (last!.isAfter(today)) last = today;

    final byMonth = switch (period.kind) {
      WebPeriodKind.day || WebPeriodKind.month => false,
      WebPeriodKind.year || WebPeriodKind.all => true,
      WebPeriodKind.custom => last.difference(first!).inDays > 62,
    };
    final starts = <DateTime>[];
    var at = byMonth
        ? DateTime(first!.year, first.month)
        : DateTime(first!.year, first.month, first.day);
    while (!at.isAfter(last)) {
      starts.add(at);
      at = byMonth
          ? DateTime(at.year, at.month + 1)
          : DateTime(at.year, at.month, at.day + 1);
    }
    return (starts, byMonth);
  }
}

/// What is on the shelves now, whatever the period.
class StockFigures {
  /// Counted stock at cost price (0 when costs aren't visible).
  final double valueAtCost;

  /// Products at or below their low-stock level, but not sold out.
  final int low;

  final int soldOut;
  final int products;

  const StockFigures._(this.valueAtCost, this.low, this.soldOut, this.products);

  factory StockFigures.of(List<ProductModel> products, List<SaleModel> sales) {
    final pending = pendingStockUse(sales.where((s) => !s.isSynced));
    var value = 0.0;
    var low = 0;
    var soldOut = 0;
    var count = 0;
    for (final p in products) {
      if (p.isDeleted) continue;
      count++;
      if (!p.tracksStock) continue;
      final stock = availableStock(p, pending);
      if (stock > 0) value += stock * p.retailPrice;
      if (stock <= 0) {
        soldOut++;
      } else if (stock <= p.lowStockThreshold) {
        low++;
      }
    }
    return StockFigures._(value, low, soldOut, count);
  }
}
