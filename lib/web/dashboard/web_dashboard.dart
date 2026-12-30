import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/models/product_model.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view_model.dart'
    show inBusinessZone;
import 'package:digital_munshi/web/dashboard/dashboard_figures.dart';
import 'package:digital_munshi/web/dashboard/web_charts.dart';
import 'package:digital_munshi/web/dashboard/web_panel.dart';
import 'package:digital_munshi/web/dashboard/web_period.dart';
import 'package:digital_munshi/web/desktop_extras.dart';

/// One business's figures for a period. Shown once they're downloaded.
class WebDashboard extends ConsumerWidget {
  final BusinessModel business;
  final BusinessAccess access;
  final WebPeriod period;

  const WebDashboard({
    super.key,
    required this.business,
    required this.access,
    required this.period,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seesProducts = access.can(Permission.productsView);
    final seesExpenses = access.can(Permission.expensesView);
    final seesProfit = access.can(Permission.salesViewProfit);

    final sales = ref.watch(saleProvider(business.id)).value ?? const [];
    final products = seesProducts
        ? ref.watch(productProvider(business.id)).value ?? const []
        : const <ProductModel>[];
    final expenses = seesExpenses
        ? ref.watch(expenseProvider(business.id)).value ?? const []
        : const <ExpenseModel>[];

    final figures = DashboardFigures.of(
      sales: sales,
      expenses: expenses,
      period: period,
      offsetMinutes: business.settings.utcOffsetMinutes,
    );
    final currency = business.currency;
    final week = period.kind == WebPeriodKind.day ? ' · 7 days' : '';

    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 860;
        final edge = box.maxWidth >= 700 ? 24.0 : 16.0;
        final charts = [
          WebChartCard(
            title: 'Sales trend$week',
            currency: currency,
            figures: figures,
            compare: false,
          ),
          if (seesExpenses)
            WebChartCard(
              title: 'Sales and expenses$week',
              currency: currency,
              figures: figures,
              compare: true,
            ),
        ];
        return ListView(
          padding: EdgeInsets.fromLTRB(edge, 20, edge, 32),
          children: [
            _Cards(
              cards: [
                _StatCard(
                  icon: Icons.receipt_long_rounded,
                  label: 'Sales',
                  value: money(currency, figures.sales),
                  detail: _count(figures.saleCount, 'sale', 'sales'),
                ),
                if (seesProfit)
                  _StatCard(
                    icon: Icons.trending_up_rounded,
                    label: seesExpenses ? 'Net profit' : 'Gross profit',
                    value: money(
                      currency,
                      seesExpenses ? figures.net : figures.gross,
                    ),
                    detail: seesExpenses
                        ? 'Gross ${money(currency, figures.gross)}'
                        : 'Before expenses',
                  ),
                if (seesExpenses)
                  _StatCard(
                    icon: Icons.payments_rounded,
                    label: 'Expenses',
                    value: money(currency, figures.expenses),
                    detail: _count(figures.expenseCount, 'expense', 'expenses'),
                  ),
                if (seesProducts)
                  _stockCard(StockFigures.of(products, sales), seesProfit),
              ],
            ),
            const SizedBox(height: 16),
            if (DesktopExtras.app case final app?)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed: () => app.saveReport(
                      _report(
                        figures,
                        expenses: seesExpenses,
                        profit: seesProfit,
                      ),
                    ),
                    icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                    label: const Text('Save report (PDF)'),
                  ),
                ),
              ),
            if (wide && charts.length > 1)
              Row(
                children: [
                  Expanded(child: charts[0]),
                  const SizedBox(width: 16),
                  Expanded(child: charts[1]),
                ],
              )
            else
              for (final chart in charts)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: chart,
                ),
          ],
        );
      },
    );
  }

  /// The figures, and what each day or month adds to them.
  Report _report(
    DashboardFigures figures, {
    required bool expenses,
    required bool profit,
  }) {
    final currency = business.currency;
    final date = DateFormat(figures.byMonth ? 'MMMM yyyy' : 'EEE, d MMM yyyy');
    final label = period.label(
      inBusinessZone(DateTime.now(), business.settings.utcOffsetMinutes),
    );
    return Report(
      title: 'Business report',
      detail: '${business.name} · $label',
      total: [
        'Sales ${money(currency, figures.sales)}',
        if (expenses) 'Expenses ${money(currency, figures.expenses)}',
        if (profit) 'Gross profit ${money(currency, figures.gross)}',
        if (profit && expenses) 'Net profit ${money(currency, figures.net)}',
      ].join(' · '),
      fileName: 'report-${DateFormat('yyyy-MM-dd').format(DateTime.now())}',
      columns: [
        (label: figures.byMonth ? 'Month' : 'Day', flex: 3, numeric: false),
        (label: 'Sales', flex: 2, numeric: true),
        if (expenses) (label: 'Expenses', flex: 2, numeric: true),
      ],
      rows: [
        for (final b in figures.buckets)
          // A day's chart also has the days before it.
          if (period.kind != WebPeriodKind.day || period.contains(b.start))
            [
              date.format(b.start),
              money(currency, b.sales),
              if (expenses) money(currency, b.expenses),
            ],
      ],
    );
  }

  Widget _stockCard(StockFigures stock, bool seesCost) {
    final short = stock.low + stock.soldOut;
    final low = short == 0
        ? 'Nothing low'
        : [
            if (stock.low > 0) '${stock.low} low',
            if (stock.soldOut > 0) '${stock.soldOut} sold out',
          ].join(', ');
    return _StatCard(
      icon: Icons.inventory_2_rounded,
      label: seesCost ? 'Stock now, at cost' : 'Low stock now',
      value: seesCost ? money(business.currency, stock.valueAtCost) : '$short',
      detail: seesCost
          ? low
          : 'of ${_count(stock.products, 'product', 'products')}',
      warn: short > 0,
    );
  }

  static String _count(int n, String one, String many) =>
      '${NumberFormat('#,##0').format(n)} ${n == 1 ? one : many}';
}

/// Four in a row when there's room, else two.
class _Cards extends StatelessWidget {
  final List<Widget> cards;
  const _Cards({required this.cards});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final phone = box.maxWidth < 700;
        final gap = phone ? 10.0 : 16.0;
        final perRow = phone ? 2 : cards.length;
        final width = (box.maxWidth - gap * (perRow - 1)) / perRow;
        final alone = phone && cards.length.isOdd;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (i, card) in cards.indexed)
              SizedBox(
                // An odd one out takes the whole row.
                width: alone && i == cards.length - 1 ? box.maxWidth : width,
                child: card,
              ),
          ],
        );
      },
    );
  }
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final String detail;
  final bool warn;

  const _StatCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.detail,
    this.warn = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = TextStyle(fontSize: 13, color: theme.hintColor);
    return WebPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 17, color: theme.hintColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: muted,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 34,
            width: double.infinity,
            child: FittedBox(
              alignment: Alignment.centerLeft,
              fit: BoxFit.scaleDown,
              child: Text(value, style: theme.textTheme.headlineSmall),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              if (warn) ...[
                Icon(
                  Icons.warning_amber_rounded,
                  size: 15,
                  color: Colors.amber.shade400,
                ),
                const SizedBox(width: 5),
              ],
              Expanded(
                child: Text(
                  detail,
                  style: muted.copyWith(fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
