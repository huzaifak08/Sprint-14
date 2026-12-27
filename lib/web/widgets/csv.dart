/// Rows as a CSV file that Excel and Google Sheets open correctly: numbers
/// stay numbers, Urdu text shows (byte order mark), and text that looks like
/// a formula isn't run as one.
String toCsv(List<String> header, Iterable<List<Object>> rows) {
  final out = StringBuffer('\u{FEFF}');
  for (final row in <List<Object>>[header, ...rows]) {
    out
      ..write(row.map(_cell).join(','))
      ..write('\r\n');
  }
  return '$out';
}

String _cell(Object value) {
  if (value is num) {
    return value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(2);
  }
  var text = '$value';
  if (text.startsWith(RegExp(r'[=+\-@\t\r]'))) text = "'$text";
  return text.contains(RegExp('[",\r\n]'))
      ? '"${text.replaceAll('"', '""')}"'
      : text;
}
