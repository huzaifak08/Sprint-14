import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// The rows of an Excel file's first sheet, as text. An .xlsx file is a zip
/// with XML inside. Throws a [FormatException] if it isn't one.
List<List<String>> readXlsx(Uint8List file) {
  final Archive zip;
  try {
    zip = ZipDecoder().decodeBytes(file);
  } catch (_) {
    throw const FormatException('Not an Excel file');
  }
  XmlDocument? part(String name) {
    final content = zip.find(name)?.readBytes();
    return content == null ? null : XmlDocument.parse(utf8.decode(content));
  }

  final sheet = part(_firstSheet(part) ?? '');
  if (sheet == null) throw const FormatException('Not an Excel file');

  final shared = [
    for (final si
        in part('xl/sharedStrings.xml')?.rootElement.childElements ??
            const <XmlElement>[])
      _text(si),
  ];
  final rows = <List<String>>[];
  for (final row in sheet.findAllElements('row', namespace: '*')) {
    // Empty rows are left out too.
    final number = int.tryParse(row.getAttribute('r') ?? '') ?? 0;
    if (number > 100000) break;
    while (rows.length < number - 1) {
      rows.add(const []);
    }
    final cells = <String>[];
    for (final c in row.childElements.where((e) => e.localName == 'c')) {
      // Empty cells are left out, so a cell says where it is ("C7").
      final at = _column(c.getAttribute('r')) ?? cells.length;
      if (at > 200) break;
      while (cells.length <= at) {
        cells.add('');
      }
      final value = _child(c, 'v')?.innerText ?? '';
      cells[at] = switch (c.getAttribute('t')) {
        's' => shared.elementAtOrNull(int.tryParse(value) ?? -1) ?? '',
        'inlineStr' => _text(_child(c, 'is')),
        'e' => '', // "#REF!"
        _ => value,
      }.trim();
    }
    rows.add(cells);
  }
  return rows;
}

/// Which file is the first sheet: the workbook names a relation, which names
/// the file.
String? _firstSheet(XmlDocument? Function(String name) part) {
  final sheet = part(
    'xl/workbook.xml',
  )?.findAllElements('sheet', namespace: '*').firstOrNull;
  final id = sheet?.attributes
      .where((a) => a.localName == 'id' && a.name.prefix != null)
      .firstOrNull
      ?.value;
  final target = part('xl/_rels/workbook.xml.rels')?.rootElement.childElements
      .where((r) => r.getAttribute('Id') == id)
      .firstOrNull
      ?.getAttribute('Target');
  if (target == null) return null;
  return target.startsWith('/') ? target.substring(1) : 'xl/$target';
}

XmlElement? _child(XmlElement of, String name) =>
    of.childElements.where((e) => e.localName == name).firstOrNull;

/// A text can be in pieces of different looks. "rPh" is how to pronounce it.
String _text(XmlElement? of) {
  if (of == null) return '';
  return [
    for (final e in of.childElements)
      if (e.localName == 't')
        e.innerText
      else if (e.localName == 'r')
        _child(e, 't')?.innerText ?? '',
  ].join();
}

/// "C7" is in column 2.
int? _column(String? cell) {
  final letters = RegExp('^[A-Z]{1,3}').stringMatch(cell ?? '');
  if (letters == null) return null;
  return letters.codeUnits.fold(0, (n, c) => n * 26 + c - 64) - 1;
}
