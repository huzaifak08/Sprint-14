import 'dart:io';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// The letters used in PDFs. PDF's own fonts have no Urdu; Windows' Arial has.
class PdfFonts {
  final Uint8List? regular;
  final Uint8List? bold;
  const PdfFonts({this.regular, this.bold});

  static Future<PdfFonts> ofWindows() async {
    final folder = '${Platform.environment['SystemRoot']}\\Fonts';
    Future<Uint8List?> read(String name) async {
      final file = File('$folder\\$name');
      return await file.exists() ? file.readAsBytes() : null;
    }

    return PdfFonts(
      regular: await read('arial.ttf'),
      bold: await read('arialbd.ttf'),
    );
  }

  pw.ThemeData get theme => pw.ThemeData.withFont(
    base: regular == null
        ? pw.Font.helvetica()
        : pw.Font.ttf(ByteData.sublistView(regular!)),
    bold: bold == null
        ? pw.Font.helveticaBold()
        : pw.Font.ttf(ByteData.sublistView(bold!)),
  );
}

/// Hebrew and Arabic letters, and with them Urdu's.
final _rightToLeft = RegExp('[\u0590-\u08FF\uFB1D-\uFDFF\uFE70-\uFEFF]');

const pdfInk = PdfColor.fromInt(0xFF1A2233);
const pdfMuted = PdfColor.fromInt(0xFF6B7385);
const pdfLine = PdfColor.fromInt(0xFFE3E8F2);
const pdfBlue = PdfColor.fromInt(0xFF1F56D6);

/// [text] in its own direction, which joins Urdu letters the right way.
pw.Widget pdfText(
  String text, {
  double size = 9,
  bool bold = false,
  PdfColor color = pdfInk,
  bool right = false,
}) => pw.Text(
  // The money signs' minus isn't in every font.
  text.replaceAll('\u2212', '-'),
  textDirection: _rightToLeft.hasMatch(text)
      ? pw.TextDirection.rtl
      : pw.TextDirection.ltr,
  textAlign: right ? pw.TextAlign.right : pw.TextAlign.left,
  style: pw.TextStyle(
    fontSize: size,
    color: color,
    fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
  ),
);
