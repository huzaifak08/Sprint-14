import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/sale_model.dart';

/// What the Windows app adds to the website's pages. It sets [app] when it
/// starts. On the website that stays null, and none of this is shown there.
abstract class DesktopExtras {
  static DesktopExtras? app;

  /// Saves a list as a PDF.
  Future<void> saveReport(Report report);

  /// Saves a customer's receipt as a PDF.
  Future<void> saveReceipt(BusinessModel business, SaleModel sale);

  /// Adds many products from an Excel file.
  void importProducts(BuildContext context, BusinessModel business);

  /// [label], in the Windows app followed by the key that does the same.
  static String withKey(String label, String key) =>
      app == null ? label : '$label ($key)';
}

/// A list on paper, as it is on the screen.
class Report {
  final String title;

  /// "Web test · December 2026".
  final String detail;

  /// "42 sales · PKR 12,500".
  final String total;

  /// Without extension.
  final String fileName;
  final List<({String label, int flex, bool numeric})> columns;
  final List<List<String>> rows;

  const Report({
    required this.title,
    required this.detail,
    required this.total,
    required this.fileName,
    required this.columns,
    required this.rows,
  });
}

/// Handles keys while the page or panel around [child] is the top one,
/// wherever the focus is. Only in the Windows app: a browser has its own
/// meaning for them.
class PageKeys extends StatefulWidget {
  /// Whether the key was handled.
  final bool Function(LogicalKeyboardKey key, bool ctrl) onKey;
  final Widget child;
  const PageKeys({super.key, required this.onKey, required this.child});

  @override
  State<PageKeys> createState() => _PageKeysState();
}

class _PageKeysState extends State<PageKeys> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handle);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handle);
    super.dispose();
  }

  bool _handle(KeyEvent event) {
    if (DesktopExtras.app == null || event is! KeyDownEvent) return false;
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    final keys = HardwareKeyboard.instance;
    // AltGr counts as Ctrl+Alt, and types letters.
    if (keys.isAltPressed) return false;
    return widget.onKey(event.logicalKey, keys.isControlPressed);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
