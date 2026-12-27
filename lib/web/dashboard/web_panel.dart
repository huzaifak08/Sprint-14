import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// A plain translucent card: no blur of its own, which keeps the page light.
class WebPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  const WebPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(padding: padding, child: child),
    );
  }
}

final _whole = NumberFormat('#,##0');
final _short = NumberFormat.compact();

/// "PKR 12,500". Whole amounts, as on the phone.
String money(String currency, double value) {
  final rounded = value.round();
  return '${rounded < 0 ? '−' : ''}$currency ${_whole.format(rounded.abs())}';
}

/// "12.5K", for chart axes.
String shortNumber(double value) => _short.format(value);
