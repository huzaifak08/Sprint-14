import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/product_model.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/business_role.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi_windows/products/import_products_page.dart';
import 'package:digital_munshi_windows/products/product_rows.dart';
import 'package:digital_munshi_windows/products/xlsx.dart';

final _business = BusinessModel(
  id: 'b1',
  name: 'Web test',
  type: 'Shop',
  currency: 'PKR',
  createdAt: DateTime(2026),
  ownerId: 'u1',
  participantIds: const [],
  isSynced: true,
  isDeleted: false,
);

final _shirt = ProductModel(
  id: 'p1',
  businessId: 'b1',
  title: 'Shirt',
  isTheya: true,
  classification: 'Fixed',
  retailPrice: 450,
  msrpPrice: 900,
  unitType: 'Piece',
  currentStock: 2,
  isSynced: true,
  isDeleted: false,
);

final _added = <(ProductModel, double)>[];

class _Products extends ProductNotifier {
  @override
  Future<List<ProductModel>> build(String businessId) async => [_shirt];

  @override
  Future<void> addProduct(
    ProductModel product, {
    double initialStock = 0,
  }) async => _added.add((product, initialStock));
}

List<ProductRow> _read(List<List<String>> rows, {bool withCosts = true}) =>
    readProductRows(
      rows,
      business: _business,
      existing: [_shirt],
      withCosts: withCosts,
    );

void main() {
  final file = File('test/files/products.xlsx').readAsBytesSync();

  test('reads an Excel file', () {
    final rows = readXlsx(file);
    expect(rows[2], ['Product', 'Place', 'Cost', 'Price', 'Stock']);
    expect(rows[3].take(5), ['Red shawl', 'Theya', '400', '1,200', '3']);
    expect(rows[4], ['1001', '', '10', '20', '2.5', '', 'far away']);
    expect(rows[5].first, 'قمیض');
    expect(
      () => readXlsx(Uint8List.fromList([1, 2, 3])),
      throwsFormatException,
    );
  });

  test('takes the good rows, and says what is wrong with the others', () {
    final rows = _read(readXlsx(file));
    expect(
      [for (final r in rows) (r.number, r.product.title, r.problem)],
      [
        (4, 'Red shawl', null),
        (5, '1001', null),
        (6, 'قمیض', null),
        (7, 'shirt', 'Already there, with the same name'),
        (8, 'Cheap', 'The price is below the cost'),
        (9, 'Odd', 'The price is not a number'),
      ],
    );
    expect(rows[0].product.msrpPrice, 1200);
    expect(rows[0].product.isTheya, isTrue);
    expect(rows[1].stock, 2.5);
    expect(rows[1].product.isTheya, isFalse); // the business's default
  });

  test('fills in what is left out', () {
    final [fabric, buttons, twice] = _read([
      ['NAME', 'Rate', 'Cost', 'Qty', 'Unit', 'Type'],
      ['Fabric', '10', '5', '', 'meter', ''],
      ['Buttons', '10', '5', '9', '', 'matching'],
      ['fabric ', '10', '5', '', '', ''],
    ]);
    expect(fabric.product.classification, 'Open');
    expect(fabric.product.unitType, 'Meter');
    expect(buttons.product.classification, 'Matching');
    expect(buttons.stock, 0); // not counted
    expect(twice.problem, contains('same name'));
  });

  test('costs only for people who may see them', () {
    final rows = [
      ['Product', 'Price', 'Cost'],
      ['Cap', '10', '50'],
    ];
    expect(_read(rows).single.problem, contains('below the cost'));
    final row = _read(rows, withCosts: false).single;
    expect(row.problem, isNull);
    expect(row.product.retailPrice, 0);
  });

  test('says what the sheet needs', () {
    expect(() => _read([]), throwsFormatException);
    expect(
      () => _read([
        ['Product', 'Colour'],
      ]),
      throwsFormatException,
    );
    expect(
      () => _read([
        ['Product', 'Price', 'Cost'],
      ]),
      throwsFormatException,
    );
  });

  test('the example file works', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final example = await rootBundle.load('assets/products-example.xlsx');
    final rows = _read(readXlsx(Uint8List.sublistView(example)));
    expect(rows, hasLength(3));
    expect(rows.map((r) => r.problem).nonNulls, isEmpty);
  });

  testWidgets('choose, look, add', (tester) async {
    _added.clear();
    Uint8List? chosen;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          productProvider('b1').overrideWith(_Products.new),
          businessAccessProvider('b1').overrideWithValue(
            BusinessAccess(userId: 'u1', role: BusinessRoles.owner),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: ImportProductsPage(
            business: _business,
            choose: () async => chosen,
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose file')); // changed their mind
    await tester.pump();
    expect(find.text('Choose file'), findsOneWidget);

    chosen = Uint8List.fromList([1, 2, 3]);
    await tester.tap(find.text('Choose file'));
    await tester.pumpAndSettle();
    expect(find.textContaining("can't be read"), findsOneWidget);

    chosen = file;
    await tester.tap(find.text('Choose file'));
    await tester.pumpAndSettle();
    expect(find.text('3 products to add · 3 left out'), findsOneWidget);
    expect(find.text('Row 9: The price is not a number'), findsOneWidget);
    expect(_added, isEmpty);

    await tester.tap(find.text('Add 3 products'));
    await tester.pumpAndSettle();
    expect(
      [for (final (p, stock) in _added) (p.title, stock)],
      [('Red shawl', 3.0), ('1001', 2.5), ('قمیض', 0.0)],
    );
    await tester.pump(const Duration(seconds: 5)); // the message goes away
  });
}
