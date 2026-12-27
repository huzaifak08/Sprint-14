import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/models/product_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view_model.dart';
import 'package:digital_munshi/web/dashboard/dashboard_figures.dart';
import 'package:digital_munshi/web/dashboard/web_period.dart';

SaleModel _sale(DateTime at, double price, double profit) => SaleModel(
  id: '$at$price',
  businessId: 'b',
  productIds: const [],
  productTitles: const [],
  soldAtPrice: price,
  profit: profit,
  quantity: 1,
  measurement: 1,
  dateTime: at,
  isSynced: true,
  isDeleted: false,
);

ExpenseModel _expense(DateTime at, double amount) => ExpenseModel(
  id: '$at$amount',
  businessId: 'b',
  category: 'Tea',
  amount: amount,
  dateTime: at,
  recordedById: 'u',
  isSynced: true,
  isDeleted: false,
);

ProductModel _product(double stock, {String type = 'Fixed'}) => ProductModel(
  id: '$stock$type',
  businessId: 'b',
  title: 'x',
  isTheya: true,
  classification: type,
  retailPrice: 100,
  msrpPrice: 150,
  unitType: 'Piece',
  currentStock: stock,
  isSynced: true,
  isDeleted: false,
);

void main() {
  final now = DateTime.utc(2026, 12, 27, 9);
  const offset = 300;
  final sales = [
    for (var i = 0; i < 400; i++)
      _sale(
        now.subtract(Duration(hours: i * 31 % 9000)),
        100.0 + i,
        10.0 + i % 7,
      ),
  ];
  final expenses = [
    for (var i = 0; i < 60; i++)
      _expense(now.subtract(Duration(hours: i * 77 % 6000)), 5.0 + i),
  ];

  // The web figures must be the phone's.
  final today = inBusinessZone(now, offset);
  final cases = <(DashboardFilterType, WebPeriod, DateTime)>[
    for (final d in [today, DateTime(2026, 11, 3), DateTime(2026, 2, 28)]) ...[
      (DashboardFilterType.daily, WebPeriod.day(d), d),
      (DashboardFilterType.monthly, WebPeriod.month(d), d),
      (DashboardFilterType.yearly, WebPeriod.year(d), d),
      (DashboardFilterType.all, WebPeriod.all, d),
    ],
  ];
  for (final (filter, period, date) in cases) {
    test('same figures as the phone: ${filter.name} $date', () {
      final web = DashboardFigures.of(
        sales: sales,
        expenses: expenses,
        period: period,
        offsetMinutes: offset,
        now: now,
      );
      bool matches(DateTime d) =>
          matchesPeriod(d, filter, date, offsetMinutes: offset);
      final s = sales.where((s) => matches(s.dateTime));
      final e = expenses.where((e) => matches(e.dateTime));
      expect(web.saleCount, s.length);
      expect(web.sales, s.fold<double>(0, (t, s) => t + s.soldAtPrice));
      expect(web.gross, s.fold<double>(0, (t, s) => t + s.profit));
      expect(web.expenses, e.fold<double>(0, (t, e) => t + e.amount));
      expect(web.net, web.gross - web.expenses);

      final trend = revenueTrend(
        sales,
        filter,
        date,
        now: now,
        offsetMinutes: offset,
      );
      expect(
        [for (final b in web.buckets) (b.start, b.sales)],
        [for (final t in trend) (t.start, t.revenue)],
      );
    });
  }

  test('a day belongs to the business time zone', () {
    // 20:30 UTC on the 26th is already the 27th at UTC+5.
    final figures = DashboardFigures.of(
      sales: [_sale(DateTime.utc(2026, 12, 26, 20, 30), 50, 5)],
      expenses: const [],
      period: WebPeriod.day(DateTime(2026, 12, 27)),
      offsetMinutes: offset,
      now: now,
    );
    expect(figures.sales, 50);
    expect(figures.buckets.last.sales, 50);
  });

  test('a custom range counts only its own days, in both views', () {
    for (final to in [DateTime(2026, 2, 5), DateTime(2026, 6, 20)]) {
      final period = WebPeriod.custom(DateTime(2026, 1, 15), to);
      final f = DashboardFigures.of(
        sales: sales,
        expenses: expenses,
        period: period,
        offsetMinutes: offset,
        now: now,
      );
      expect(f.byMonth, to.month == 6);
      expect(f.saleCount, greaterThan(0));
      expect(f.buckets.fold<double>(0, (t, b) => t + b.sales), f.sales);
      expect(f.buckets.fold<double>(0, (t, b) => t + b.expenses), f.expenses);
    }
  });

  test('nothing recorded', () {
    final f = DashboardFigures.of(
      sales: const [],
      expenses: const [],
      period: WebPeriod.all,
      offsetMinutes: null,
    );
    expect(f.buckets, isEmpty);
    expect(f.net, 0);
  });

  test('stock: value at cost, low and sold out', () {
    final stock = StockFigures.of([
      _product(10),
      _product(2),
      _product(0),
      _product(-1), // oversold: worth nothing, not less
      _product(0, type: 'Matching'), // not counted
    ], const []);
    expect(stock.valueAtCost, 1200);
    expect(stock.low, 1);
    expect(stock.soldOut, 2);
    expect(stock.products, 5);
  });

  test('stepping never reaches the future', () {
    final day = WebPeriod.day(today);
    expect(day.step(1, today), isNull);
    expect(day.step(-1, today)!.label(today), 'Yesterday');
    expect(
      WebPeriod.month(DateTime(2026, 3, 31)).step(-1, today)!.label(today),
      'February 2026',
    );
    expect(WebPeriod.year(today).step(1, today), isNull);
    expect(WebPeriod.all.step(-1, today), isNull);
  });

  test('today follows the clock past midnight, a chosen day stays', () {
    final tomorrow = DateTime(2026, 12, 28);
    expect(
      WebPeriod.day(today).movedTo(today, tomorrow),
      WebPeriod.day(tomorrow),
    );
    final old = WebPeriod.day(DateTime(2026, 12, 1));
    expect(old.movedTo(today, tomorrow), old);
  });
}
