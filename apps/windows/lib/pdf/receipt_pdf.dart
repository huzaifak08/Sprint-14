import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view_model.dart'
    show inBusinessZone;
import 'package:digital_munshi/web/dashboard/web_panel.dart' show money;
import 'package:digital_munshi_windows/pdf/pdf_fonts.dart';

/// Short, and the same every time the sale's receipt is saved.
String receiptNumber(SaleModel sale) {
  final id = sale.id.replaceAll(RegExp('[^A-Za-z0-9]'), '').toUpperCase();
  return id.length > 8 ? id.substring(0, 8) : id;
}

/// What a customer gets: what was sold and for how much. Never what it cost,
/// the profit or the list price.
class Receipt {
  final String business;
  final String number;
  final String date;
  final List<({String product, String quantity, String price, String total})>
  lines;
  final String total;

  const Receipt({
    required this.business,
    required this.number,
    required this.date,
    required this.lines,
    required this.total,
  });

  factory Receipt.of(BusinessModel business, SaleModel sale) {
    String amount(double v) =>
        NumberFormat(v % 1 == 0 ? '#,##0' : '#,##0.00').format(v);
    return Receipt(
      business: business.name,
      number: receiptNumber(sale),
      date: DateFormat('d MMM yyyy, h:mm a').format(
        inBusinessZone(sale.dateTime, business.settings.utcOffsetMinutes),
      ),
      lines: [
        for (final item in sale.summaryLines)
          (
            product: item.title.trim().isEmpty ? 'Product' : item.title.trim(),
            quantity: !item.isLinear
                ? amount(item.quantity)
                : [
                    if (item.quantity != 1) '${amount(item.quantity)} x',
                    '${amount(item.measurement)} ${item.unitType}',
                  ].join(' '),
            price: amount(item.unitPrice),
            total: amount(item.lineTotal),
          ),
      ],
      total: money(business.currency, sale.soldAtPrice),
    );
  }
}

/// [receipt] on A5 pages.
Future<Uint8List> buildReceiptPdf(Receipt receipt, PdfFonts fonts) {
  final doc = pw.Document(title: 'Receipt ${receipt.number}', creator: appName);
  pw.TableRow row(
    ({String product, String quantity, String price, String total}) line, {
    bool heading = false,
  }) => pw.TableRow(
    decoration: pw.BoxDecoration(
      border: pw.Border(
        bottom: pw.BorderSide(color: heading ? pdfMuted : pdfLine, width: 0.7),
      ),
    ),
    children: [
      for (final (i, text) in [
        line.product,
        line.quantity,
        line.price,
        line.total,
      ].indexed)
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 6),
          child: pdfText(
            text,
            bold: heading,
            color: heading ? pdfMuted : pdfInk,
            right: i > 0,
          ),
        ),
    ],
  );

  doc.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a5,
      margin: const pw.EdgeInsets.all(30),
      theme: fonts.theme,
      build: (_) => [
        pdfText(receipt.business, size: 18, bold: true),
        pw.SizedBox(height: 10),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pdfText('Receipt ${receipt.number}', bold: true, color: pdfBlue),
            pdfText(receipt.date, color: pdfMuted),
          ],
        ),
        pw.SizedBox(height: 14),
        pw.Table(
          columnWidths: const {
            0: pw.FlexColumnWidth(4),
            1: pw.FlexColumnWidth(2.2),
            2: pw.FlexColumnWidth(1.8),
            3: pw.FlexColumnWidth(2),
          },
          children: [
            row((
              product: 'Product',
              quantity: 'Quantity',
              price: 'Price',
              total: 'Total',
            ), heading: true),
            for (final line in receipt.lines) row(line),
          ],
        ),
        pw.SizedBox(height: 14),
        pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pdfText('Total', size: 13, bold: true),
            pdfText(receipt.total, size: 13, bold: true),
          ],
        ),
      ],
    ),
  );
  return doc.save();
}
