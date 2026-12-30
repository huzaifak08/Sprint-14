import 'dart:developer' as dev;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi/web/widgets/web_side_panel.dart';
import 'package:digital_munshi_windows/pdf/pdf_fonts.dart';
import 'package:digital_munshi_windows/pdf/receipt_pdf.dart';
import 'package:digital_munshi_windows/pdf/report_pdf.dart';
import 'package:digital_munshi_windows/products/import_products_page.dart';

/// What this app adds to the website's pages.
class WindowsExtras extends DesktopExtras {
  // Made in the background: a long list takes a while.
  @override
  Future<void> saveReport(Report report) => _savePdf(
    report.fileName,
    () async => compute(_report, (report, await PdfFonts.ofWindows())),
  );

  @override
  Future<void> saveReceipt(BusinessModel business, SaleModel sale) => _savePdf(
    'receipt-${receiptNumber(sale)}',
    () async => compute(_receipt, (
      Receipt.of(business, sale),
      await PdfFonts.ofWindows(),
    )),
  );

  static Future<Uint8List> _report((Report, PdfFonts) of) =>
      buildReportPdf(of.$1, of.$2);

  static Future<Uint8List> _receipt((Receipt, PdfFonts) of) =>
      buildReceiptPdf(of.$1, of.$2);

  @override
  void importProducts(BuildContext context, BusinessModel business) =>
      showWebPanel<void>(
        context,
        form: true,
        width: 640,
        builder: (_) => ImportProductsPage(business: business),
      );
}

Future<void> _savePdf(String name, Future<Uint8List> Function() build) =>
    saveFile('$name.pdf', 'application/pdf', build);

/// Asks where to save a file, and saves it.
Future<void> saveFile(
  String name,
  String mimeType,
  Future<Uint8List> Function() content,
) async {
  try {
    final saved = await FilePicker.saveFile(
      fileName: name,
      bytes: await content(),
      mimeType: mimeType,
    );
    if (saved != null) AppToast.success('File saved');
  } catch (e, stack) {
    dev.log(
      'Saving a file failed',
      name: 'Windows',
      error: e,
      stackTrace: stack,
    );
    AppToast.error("Couldn't save the file. Is it open in another program?");
  }
}
