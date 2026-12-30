import 'dart:math';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi_windows/pdf/pdf_fonts.dart';

/// Rows laid out together. One table of thousands of rows takes minutes.
const _block = 40;

/// [report] as an A4 list, on as many pages as it needs.
Future<Uint8List> buildReportPdf(Report report, PdfFonts fonts) {
  final doc = pw.Document(title: report.title, creator: appName);
  final wide = report.columns.length > 4;
  doc.addPage(
    pw.MultiPage(
      pageFormat: wide ? PdfPageFormat.a4.landscape : PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      maxPages: 20 + report.rows.length,
      theme: fonts.theme,
      header: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          if (context.pageNumber == 1) ...[
            pdfText(report.title, size: 20, bold: true),
            pw.SizedBox(height: 3),
            pdfText(report.detail, size: 10, color: pdfMuted),
            pw.SizedBox(height: 10),
            pdfText(report.total, size: 11, bold: true, color: pdfBlue),
            pw.SizedBox(height: 12),
          ],
          _table(report, [
            [for (final c in report.columns) c.label],
          ], heading: true),
        ],
      ),
      footer: (context) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 10),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pdfText(appName, size: 8, color: pdfMuted),
            pdfText(
              'Page ${context.pageNumber} of ${context.pagesCount}',
              size: 8,
              color: pdfMuted,
            ),
          ],
        ),
      ),
      build: (_) => [
        for (var i = 0; i < report.rows.length; i += _block)
          _table(
            report,
            report.rows.sublist(i, min(i + _block, report.rows.length)),
          ),
      ],
    ),
  );
  return doc.save();
}

pw.Widget _table(
  Report report,
  List<List<String>> rows, {
  bool heading = false,
}) => pw.Table(
  columnWidths: {
    for (final (i, c) in report.columns.indexed)
      i: pw.FlexColumnWidth(c.flex.toDouble()),
  },
  children: [
    for (final row in rows)
      pw.TableRow(
        decoration: pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(
              color: heading ? pdfMuted : pdfLine,
              width: 0.7,
            ),
          ),
        ),
        children: [
          for (final (i, text) in row.indexed)
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 4,
                vertical: 5,
              ),
              child: pdfText(
                text,
                bold: heading,
                color: heading ? pdfMuted : pdfInk,
                right: report.columns[i].numeric,
              ),
            ),
        ],
      ),
  ],
);
