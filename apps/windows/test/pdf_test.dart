import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi_windows/pdf/pdf_fonts.dart';
import 'package:digital_munshi_windows/pdf/receipt_pdf.dart';
import 'package:digital_munshi_windows/pdf/report_pdf.dart';

SaleItem _item(
  String title,
  double quantity,
  double total, {
  String unit = 'Piece',
  double length = 1,
}) => SaleItem(
  productId: title,
  title: title,
  unitType: unit,
  quantity: quantity,
  measurement: length,
  unitCost: 111,
  unitMsrp: 999,
  tracksStock: true,
  lineTotal: total,
);

void main() {
  // Fonts with Urdu letters, when this PC has them (PDF_TEST_FONTS=folder).
  PdfFonts fonts() {
    final folder = Platform.environment['PDF_TEST_FONTS'];
    return folder == null
        ? const PdfFonts()
        : PdfFonts(
            regular: File('$folder/DejaVuSans.ttf').readAsBytesSync(),
            bold: File('$folder/DejaVuSans-Bold.ttf').readAsBytesSync(),
          );
  }

  /// To look at: build/<name>.pdf.
  void keep(String name, List<int> pdf) {
    expect(String.fromCharCodes(pdf.take(5)), '%PDF-');
    File('build/$name.pdf')
      ..parent.createSync()
      ..writeAsBytesSync(pdf);
  }

  test('a receipt shows what was paid, never the cost or list price', () async {
    final receipt = Receipt.of(
      BusinessModel(
        id: 'b1',
        name: 'Web test',
        type: 'Shop',
        currency: 'PKR',
        createdAt: DateTime(2026),
        ownerId: 'u1',
        participantIds: const [],
        settings: const BusinessSettings(utcOffsetMinutes: 300),
        isSynced: true,
        isDeleted: false,
      ),
      SaleModel(
        id: '0a1b2c3d-4e5f-6789',
        businessId: 'b1',
        productIds: const ['a', 'b'],
        productTitles: const ['a', 'b'],
        soldAtPrice: 12500,
        profit: 777,
        quantity: 2,
        measurement: 1,
        dateTime: DateTime.utc(2026, 12, 30, 20),
        items: [
          _item('White shirt', 2, 3000),
          _item('Fabric', 2, 9500, unit: 'Meter', length: 2.5),
          if (Platform.environment['PDF_TEST_FONTS'] != null)
            _item('سفید قمیض بڑی', 1, 0),
        ],
        isSynced: true,
        isDeleted: false,
      ),
    );
    expect(receipt.number, '0A1B2C3D');
    expect(receipt.date, '31 Dec 2026, 1:00 AM'); // the business's own time
    expect(receipt.total, 'PKR 12,500');
    expect(receipt.lines.take(2), [
      (product: 'White shirt', quantity: '2', price: '1,500', total: '3,000'),
      (
        product: 'Fabric',
        quantity: '2 x 2.50 Meter',
        price: '1,900',
        total: '9,500',
      ),
    ]);
    keep('receipt', await buildReceiptPdf(receipt, fonts()));
  });

  test('a long list becomes many pages, quickly', () async {
    final watch = Stopwatch()..start();
    final pdf = await buildReportPdf(
      Report(
        title: 'Sales',
        detail: 'Web test · December 2026',
        total: '3,000 sales · PKR 12,500 · profit \u22124,000',
        fileName: 'sales',
        columns: const [
          (label: 'Date', flex: 3, numeric: false),
          (label: 'Products', flex: 4, numeric: false),
          (label: 'Quantity', flex: 2, numeric: false),
          (label: 'Sold for', flex: 2, numeric: true),
          (label: 'Recorded by', flex: 2, numeric: false),
        ],
        rows: [
          for (var i = 0; i < 3000; i++)
            [
              '30 Dec 2026, 5:00 PM',
              'White shirt $i, a scarf',
              '2',
              '$i',
              'Ali',
            ],
        ],
      ),
      fonts(),
    );
    printOnFailure('${watch.elapsed}');
    expect(watch.elapsed, lessThan(const Duration(seconds: 30)));
    keep('report', pdf);
  });

  test('an empty list is one page', () async {
    keep(
      'empty',
      await buildReportPdf(
        const Report(
          title: 'Sales',
          detail: '',
          total: '0 sales',
          fileName: 'sales',
          columns: [(label: 'Date', flex: 1, numeric: false)],
          rows: [],
        ),
        const PdfFonts(),
      ),
    );
  });
}
