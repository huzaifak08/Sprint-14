import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/models/product_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/stock_provider/stock_provider.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view_model.dart';

/// Summary of the products picked in the dashboard's product filter, for
/// the period on screen: combined figures, then one row per product.
///
/// Net profit carries the products' share of the period's expenses (by
/// revenue), shown as such; product rows show gross only.
class ProductSummaryCard extends ConsumerWidget {
  /// Sales in the period that contain a picked product.
  final List<SaleModel> sales;

  /// Revenue of every sale in the period, for the expense share.
  final double periodRevenue;
  final String businessId;

  /// Current products by id (deleted ones are missing).
  final Map<String, ProductModel> products;

  const ProductSummaryCard({
    super.key,
    required this.sales,
    required this.periodRevenue,
    required this.businessId,
    required this.products,
  });

  static String _fmt(double v) =>
      v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  static String _unit(String unitType) =>
      unitType == 'Piece' ? 'pcs' : unitType;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final ui = ref.watch(dashboardUiProvider);
    final access = ref.watch(businessAccessProvider(businessId));
    final showProfit = access.can(Permission.salesViewProfit);
    final showStock = access.can(Permission.productsView);
    final stock =
        ref.watch(stockLevelsProvider(businessId)).value ??
        const <String, double>{};
    final currency =
        ref.watch(singleBusinessProvider(businessId)).value?.currency ?? 'PKR';

    final hasSelection = ui.isSelectionMode && ui.selectedIds.isNotEmpty;
    final target = hasSelection
        ? sales.where((s) => ui.selectedIds.contains(s.id)).toList()
        : sales;
    final summary = summarizeProducts(target, ui.productFilter);

    // Picked products with no sales in the period still get a row, so
    // their stock is visible.
    final rows = [
      ...summary.rows,
      for (final id in ui.productFilter)
        if (!summary.rows.any((r) => r.productId == id))
          ProductStats(
            productId: id,
            title: products[id]?.title ?? '',
            unitType: products[id]?.unitType ?? 'Piece',
            units: 0,
            revenue: 0,
            cost: 0,
            listValue: 0,
            saleCount: 0,
          ),
    ];

    // Expenses aren't tied to products: carry a share by revenue. A
    // hand-picked set of sales has no matching expenses.
    double share = 0;
    double periodExpenses = 0;
    if (!hasSelection) {
      periodExpenses = (ref.watch(expenseProvider(businessId)).value ?? [])
          .where(
            (e) => matchesPeriod(
              e.dateTime,
              ui.activeFilter,
              ui.selectedDate,
              offsetMinutes: ui.utcOffsetMinutes,
            ),
          )
          .fold(0.0, (s, e) => s + e.amount);
      share = expenseShare(
        selectedRevenue: summary.revenue,
        periodRevenue: periodRevenue,
        periodExpenses: periodExpenses,
      );
    }
    final net = summary.gross - share;
    final sharePct = periodRevenue > 0 && summary.revenue > 0
        ? (summary.revenue / periodRevenue * 100).clamp(0, 100)
        : 0;

    String titleOf(ProductStats r) =>
        products[r.productId]?.title ??
        (r.title.isNotEmpty ? r.title : 'Unknown product');

    final single = rows.length == 1 ? rows.first : null;
    final heading = single != null
        ? titleOf(single).toUpperCase()
        : "${rows.length} PRODUCTS";
    final units = summary.units;

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: glassPanel(
        Theme.of(context),
        BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: theme.colorScheme.primary.withValues(alpha: 0.1),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 20,
              offset: const Offset(0, 10),
            ),
          ],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            heading,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.2,
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            showProfit
                ? (hasSelection ? "SELECTED GROSS PROFIT" : "NET PROFIT")
                : (hasSelection ? "SELECTED REVENUE" : "REVENUE"),
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.5,
              color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            "$currency ${(showProfit ? net : summary.revenue).toStringAsFixed(0)}",
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w900,
              color: theme.colorScheme.primary,
            ),
          ),
          if (showProfit && !hasSelection && share > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                "After $currency ${share.toStringAsFixed(0)} share of "
                "expenses (${sharePct.toStringAsFixed(0)}% of revenue × "
                "$currency ${periodExpenses.toStringAsFixed(0)})",
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 24,
            runSpacing: 12,
            children: [
              if (showProfit) ...[
                _stat(theme, "REVENUE", "$currency ${_fmt(summary.revenue)}"),
                _stat(
                  theme,
                  "GROSS",
                  "$currency ${_fmt(summary.gross)}",
                  color: summary.gross >= 0 ? Colors.green : Colors.red,
                ),
              ],
              if (units != null)
                _stat(
                  theme,
                  "UNITS SOLD",
                  "${_fmt(units)} ${_unit(rows.first.unitType)}",
                ),
              _stat(theme, "SALES", "${summary.saleCount}"),
              if (single != null && showStock)
                _stat(theme, "STOCK LEFT", _stockText(single.productId, stock)),
            ],
          ),
          if (summary.revenue > 0) ...[
            const SizedBox(height: 12),
            Text(
              [
                if (single != null && single.units > 0)
                  "Avg $currency ${_fmt(single.avgPrice)} / "
                      "${single.unitType == 'Piece' ? 'pc' : single.unitType}",
                _discountText(summary.discount, currency),
              ].join(' • '),
              style: const TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ],
          if (single == null) ...[
            const SizedBox(height: 16),
            const Divider(height: 1),
            for (final r in rows)
              _row(
                theme,
                r,
                titleOf(r),
                currency: currency,
                showProfit: showProfit,
                stockText: showStock ? _stockText(r.productId, stock) : null,
              ),
          ],
        ],
      ),
    );
  }

  String _discountText(double discount, String currency) {
    if (discount > 0.5) return "$currency ${_fmt(discount)} below list";
    if (discount < -0.5) return "$currency ${_fmt(-discount)} above list";
    return "At list price";
  }

  /// Stock on hand now, whatever the period ("Unlimited" for Matching,
  /// "—" for deleted products).
  String _stockText(String productId, Map<String, double> stock) {
    final product = products[productId];
    if (product == null) return "—";
    if (!product.tracksStock) return "Unlimited";
    final left = stock[productId] ?? product.currentStock;
    return "${_fmt(left)} ${_unit(product.unitType)}";
  }

  Widget _row(
    ThemeData theme,
    ProductStats r,
    String title, {
    required String currency,
    required bool showProfit,
    String? stockText,
  }) {
    final details = [
      "${_fmt(r.units)} ${_unit(r.unitType)}",
      "${r.saleCount} sale${r.saleCount == 1 ? '' : 's'}",
      if (r.units > 0)
        "avg ${_fmt(r.avgPrice)}/${r.unitType == 'Piece' ? 'pc' : r.unitType}",
      if (stockText != null) "stock $stockText",
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title.toUpperCase(),
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  details.join(' • '),
                  style: const TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                "$currency ${_fmt(r.revenue)}",
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  fontSize: 13,
                ),
              ),
              if (showProfit)
                Text(
                  "${r.gross >= 0 ? '+' : ''}${_fmt(r.gross)} gross",
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: r.gross >= 0 ? Colors.green : Colors.red,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stat(ThemeData theme, String label, String value, {Color? color}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w900,
            letterSpacing: 1,
            color: Colors.grey,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w900,
            color: color ?? theme.colorScheme.onSurface,
          ),
        ),
      ],
    );
  }
}
