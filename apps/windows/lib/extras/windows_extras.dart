import 'dart:developer' as dev;
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/chat_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi/web/widgets/web_side_panel.dart';
import 'package:digital_munshi_windows/chat/chats_page.dart';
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

  @override
  Widget chatsPage() => const ChatsPage();

  @override
  Widget unreadChats() => const UnreadChats();

  static const _runner = MethodChannel('digital_munshi/files');

  /// Straight to Windows (runner/media_tools.cpp), not through a command line
  /// as open_filex does: the other person chose the name, and one like
  /// "a&b.pdf" would run a command there.
  @override
  Future<bool> openFile(String path) async {
    try {
      var file = File(path);
      if (!ChatFile.allowed(path) && !path.endsWith('.mp4')) return false;
      // Most programs can't open a longer path.
      if (path.length > 240) {
        final name = p.basenameWithoutExtension(path);
        final folder = await (await getTemporaryDirectory()).createTemp('dm');
        file = await file.copy(
          p.join(
            folder.path,
            '${name.characters.take(40)}${p.extension(path)}',
          ),
        );
      }
      return await _runner.invokeMethod<bool>('open', file.path) ?? false;
    } catch (e) {
      dev.log('File not opened: $e', name: 'Windows');
      return false;
    }
  }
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
