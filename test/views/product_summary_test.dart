import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view_model.dart';

SaleItem line(
  String id, {
  double qty = 1,
  double measurement = 1,
  String unit = 'Piece',
  double cost = 100,
  double msrp = 200,
  required double total,
  String? title,
}) => SaleItem(
  productId: id,
  title: title ?? id,
  unitType: unit,
  quantity: qty,
  measurement: measurement,
  unitCost: cost,
  unitMsrp: msrp,
  tracksStock: true,
  lineTotal: total,
);

int _n = 0;
SaleModel sale(List<SaleItem> items, {DateTime? at}) => SaleModel(
  id: 's${_n++}',
  businessId: 'b',
  productIds: [for (final i in items) i.productId],
  productTitles: [for (final i in items) i.title],
  soldAtPrice: items.fold(0, (s, i) => s + i.lineTotal),
  profit: items.fold(0, (s, i) => s + i.lineProfit),
  quantity: 1,
  measurement: 1,
  dateTime: at ?? DateTime(2026, 12, 1, 10),
  items: items,
  stockTracked: true,
  isSynced: true,
  isDeleted: false,
);

void main() {
  final sales = [
    sale([line('shirt', qty: 2, total: 360)]), // 20 off list 400
    sale([
      line('shirt', total: 200),
      line('jeans', cost: 800, msrp: 1500, total: 1400),
    ]),
    sale([line('cap', total: 50)]),
  ];

  test('case 1: one product over the period', () {
    final s = summarizeProducts(sales, {'shirt'});
    final shirt = s.rows.single;
    expect(shirt.units, 3);
    expect(shirt.revenue, 560);
    expect(shirt.cost, 300);
    expect(shirt.gross, 260);
    expect(shirt.saleCount, 2);
    expect(shirt.avgPrice, closeTo(186.67, 0.01));
    expect(shirt.discount, 40); // list 600
    expect(s.saleCount, 2);
    expect(s.units, 3);
  });

  test('case 2: several products, combined and per product', () {
    final s = summarizeProducts(sales, {'shirt', 'jeans'});
    expect(s.rows.map((r) => r.productId), ['jeans', 'shirt']); // by revenue
    expect(s.revenue, 1960);
    expect(s.gross, 1960 - 300 - 800);
    // The mixed sale counts once in the total, once per product.
    expect(s.saleCount, 2);
    expect(s.rows.first.saleCount, 1);
    // The cap's sale and line are left out.
    expect(s.rows.any((r) => r.productId == 'cap'), isFalse);
  });

  test('units only add up for the same unit', () {
    final mixed = [
      sale([line('shirt', total: 100)]),
      sale([
        line('lawn', unit: 'Meter', qty: 1, measurement: 2.5, total: 500),
      ]),
    ];
    final s = summarizeProducts(mixed, {'shirt', 'lawn'});
    expect(s.units, isNull);
    expect(s.rows.firstWhere((r) => r.productId == 'lawn').units, 2.5);
  });

  test('title comes from the most recent sale', () {
    final s = summarizeProducts([
      sale([line('p', total: 1, title: 'Old')], at: DateTime(2026, 1, 1)),
      sale([line('p', total: 1, title: 'New')], at: DateTime(2026, 2, 1)),
    ], {'p'});
    expect(s.rows.single.title, 'New');
  });

  test('matching lines and the chart value only count picked products', () {
    final mixed = sales[1];
    expect(saleHasProducts(mixed, {'jeans'}), isTrue);
    expect(saleHasProducts(sales[2], {'jeans'}), isFalse);
    expect(matchingLines(mixed, {'jeans'}).single.lineTotal, 1400);

    final points = revenueTrend(
      [mixed],
      DashboardFilterType.daily,
      DateTime(2026, 12, 1),
      now: DateTime(2026, 12, 1, 12),
      valueOf: (s) => matchingLines(
        s,
        {'shirt'},
      ).fold(0.0, (sum, l) => sum + l.lineTotal),
    );
    expect(points.last.revenue, 200);
  });

  test('sales recorded before item lines still count', () {
    final legacy = SaleModel(
      id: 'old',
      businessId: 'b',
      productIds: const ['shirt'],
      productTitles: const ['Shirt'],
      soldAtPrice: 300,
      profit: 100,
      quantity: 2,
      measurement: 1,
      dateTime: DateTime(2026, 1, 1),
      isSynced: true,
      isDeleted: false,
    );
    final s = summarizeProducts([legacy], {'shirt'});
    expect(s.rows.single.units, 2);
    expect(s.rows.single.revenue, 300);
    expect(s.rows.single.gross, closeTo(100, 1e-9));
  });

  test('expense share follows the share of revenue', () {
    expect(
      expenseShare(
        selectedRevenue: 250,
        periodRevenue: 1000,
        periodExpenses: 400,
      ),
      100,
    );
    expect(
      expenseShare(selectedRevenue: 0, periodRevenue: 1000, periodExpenses: 400),
      0,
    );
    expect(
      expenseShare(selectedRevenue: 50, periodRevenue: 0, periodExpenses: 400),
      0,
    );
  });
}
