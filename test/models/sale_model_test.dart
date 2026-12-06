import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/models/sale_model.dart';

SaleItem item(
  String id, {
  String unit = 'Piece',
  double qty = 1,
  double measurement = 1,
  double cost = 100,
  double msrp = 150,
  bool tracks = true,
  double? total,
}) => SaleItem(
  productId: id,
  title: 'Item $id',
  unitType: unit,
  quantity: qty,
  measurement: measurement,
  unitCost: cost,
  unitMsrp: msrp,
  tracksStock: tracks,
  lineTotal: total ?? msrp * (unit == 'Piece' ? qty : qty * measurement),
);

SaleModel sale({
  List<SaleItem> items = const [],
  bool tracked = true,
  bool deleted = false,
  List<String>? titles,
}) => SaleModel(
  id: 's1',
  businessId: 'b1',
  productIds: items.map((i) => i.productId).toList(),
  productTitles: titles ?? items.map((i) => i.title).toList(),
  soldAtPrice: 500,
  profit: 100,
  quantity: 1,
  measurement: 1,
  dateTime: DateTime(2026, 5, 1, 10),
  items: items,
  stockTracked: tracked,
  isSynced: false,
  isDeleted: deleted,
);

void main() {
  group('SaleItem', () {
    test('linear units consume quantity × measurement', () {
      final cloth = item('a', unit: 'Meter', qty: 2, measurement: 2.5);
      expect(cloth.effectiveQuantity, 5);
      expect(cloth.totalCost, 500);
    });

    test('pieces consume their quantity only', () {
      expect(item('a', qty: 3, measurement: 9).effectiveQuantity, 3);
    });
  });

  group('stockEffects', () {
    test('sums tracked items per product', () {
      final s = sale(
        items: [
          item('a', qty: 2),
          item('b', unit: 'Gazz', qty: 1, measurement: 3),
          item('m', qty: 4, tracks: false), // Matching: unlimited
        ],
      );
      expect(s.stockEffects, {'a': 2.0, 'b': 3.0});
    });

    test('untracked (pre-stock) and deleted sales take no stock', () {
      expect(sale(items: [item('a')], tracked: false).stockEffects, isEmpty);
      expect(sale(items: [item('a')], deleted: true).stockEffects, isEmpty);
    });
  });

  group('SQLite round trip', () {
    test('keeps items, titles with commas and synced stock', () {
      final original = sale(
        items: [item('a', qty: 2), item('b', unit: 'Meter', measurement: 1.5)],
        titles: ['Lawn, 3-PC', 'Silk'],
      ).copyWith(syncedStock: {'a': 2.0}, recordedById: 'u1');

      final restored = SaleModel.fromJsonDb(original.toJsonDb());

      expect(restored.productTitles, ['Lawn, 3-PC', 'Silk']);
      expect(restored.items.length, 2);
      expect(restored.items[1].measurement, 1.5);
      expect(restored.items[1].unitType, 'Meter');
      expect(restored.syncedStock, {'a': 2.0});
      expect(restored.recordedById, 'u1');
      expect(restored.stockTracked, isTrue);
    });

    test('reads legacy comma-separated rows', () {
      final row = sale(items: [item('a')]).toJsonDb()
        ..['productIds'] = 'p1,p2'
        ..['productTitles'] = 'One,Two'
        ..remove('items')
        ..remove('syncedStock')
        ..remove('stockTracked');

      final restored = SaleModel.fromJsonDb(row);
      expect(restored.productIds, ['p1', 'p2']);
      expect(restored.productTitles, ['One', 'Two']);
      expect(restored.items, isEmpty);
      expect(restored.stockTracked, isFalse);
    });
  });

  group('line totals', () {
    test('line figures: profit, price per unit, discount', () {
      final cloth = item('a', unit: 'Meter', measurement: 2.5, total: 300);
      expect(cloth.lineProfit, 50); // 300 - 2.5 m × 100
      expect(cloth.unitPrice, 120);
      expect(cloth.discount, 75); // list 375
    });

    test('survive the cloud and SQLite round trips', () {
      final s = sale(items: [item('a', total: 120), item('b', total: 0)]);
      final row = SaleModel.fromJsonDb(s.toJsonDb());
      expect(row.items.map((i) => i.lineTotal), [120, 0]);
      final cloud = s.items.first.toCloudMap();
      expect(cloud['lineTotal'], 120);
      expect(cloud.containsKey('unitCost'), isFalse);
    });

    test('older lines: one line is the bill, several share by list value', () {
      final one = SaleItem.parseItems([
        {'productId': 'a', 'quantity': 1, 'unitMsrp': 150},
      ], 500);
      expect(one.single.lineTotal, 500);

      final shared = SaleItem.parseItems([
        {'productId': 'a', 'quantity': 2, 'unitMsrp': 300},
        {'productId': 'b', 'quantity': 1, 'unitMsrp': 200},
      ], 1000);
      expect(shared.map((i) => i.lineTotal), [750, 250]);

      final equal = SaleItem.parseItems([
        {'productId': 'a'},
        {'productId': 'b'},
      ], 100);
      expect(equal.map((i) => i.lineTotal), [50, 50]);

      // Lines that have a total keep it; the rest share what's left.
      final mixed = SaleItem.parseItems([
        {'productId': 'a', 'lineTotal': 400},
        {'productId': 'b', 'quantity': 1, 'unitMsrp': 10},
      ], 1000);
      expect(mixed.map((i) => i.lineTotal), [400, 600]);
    });

    test('summaryLines rebuilds lines for sales recorded before items', () {
      final single = sale().copyWith(
        productIds: ['p'],
        productTitles: ['Suit'],
        quantity: 3,
      );
      final line = single.summaryLines.single;
      expect(line.productId, 'p');
      expect(line.quantity, 3);
      expect(line.lineTotal, 500);
      expect(line.lineProfit, closeTo(100, 1e-9));
      expect(line.discount, closeTo(0, 1e-9));

      final pair = sale().copyWith(productIds: ['p', 'q']);
      expect(pair.summaryLines.map((l) => l.lineTotal), [250, 250]);
      expect(pair.summaryLines.map((l) => l.quantity), [1, 1]);
    });
  });

  test('quantityLabel describes the basket', () {
    expect(sale(items: [item('a', qty: 3)]).quantityLabel, '3 pcs');
    expect(
      sale(
        items: [item('a', unit: 'Meter', qty: 2, measurement: 2.5)],
      ).quantityLabel,
      '2 × 2.50 Meter',
    );
    expect(sale(items: [item('a'), item('b')]).quantityLabel, '2 items');
  });
}
