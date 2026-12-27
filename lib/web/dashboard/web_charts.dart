import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/web/dashboard/dashboard_figures.dart';
import 'package:digital_munshi/web/dashboard/web_panel.dart';

// Told apart by colour-blind readers too, and clear on the dark panels.
const _salesColor = Color(0xFF0A84FF);
const _expensesColor = Color(0xFFD98200);

const _tooltip = Color(0xFF26262E);

/// A titled chart that can also be read as a table.
class WebChartCard extends StatefulWidget {
  final String title;
  final String currency;
  final DashboardFigures figures;

  /// Adds the expenses (sales against expenses, as bars); otherwise the
  /// sales trend alone, as a line.
  final bool compare;

  const WebChartCard({
    super.key,
    required this.title,
    required this.currency,
    required this.figures,
    required this.compare,
  });

  @override
  State<WebChartCard> createState() => _WebChartCardState();
}

class _WebChartCardState extends State<WebChartCard> {
  bool _table = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final buckets = widget.figures.buckets;
    final empty = buckets.every(
      (b) => b.sales == 0 && (!widget.compare || b.expenses == 0),
    );
    return WebPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                tooltip: _table ? 'Show chart' : 'Show as table',
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => _table = !_table),
                icon: Icon(
                  _table ? Icons.show_chart_rounded : Icons.table_rows_outlined,
                  size: 20,
                  color: theme.hintColor,
                ),
              ),
            ],
          ),
          SizedBox(
            height: 34,
            child: widget.compare
                ? const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _Key(color: _salesColor, label: 'Sales'),
                      SizedBox(width: 18),
                      _Key(color: _expensesColor, label: 'Expenses'),
                    ],
                  )
                : null,
          ),
          SizedBox(
            height: 240,
            child: empty
                ? Center(
                    child: Text(
                      'Nothing recorded in this period',
                      style: TextStyle(color: theme.hintColor),
                    ),
                  )
                : _table
                ? _BucketTable(
                    figures: widget.figures,
                    currency: widget.currency,
                    expenses: widget.compare,
                  )
                : _Plot(
                    figures: widget.figures,
                    currency: widget.currency,
                    compare: widget.compare,
                  ),
          ),
        ],
      ),
    );
  }
}

class _Key extends StatelessWidget {
  final Color color;
  final String label;
  const _Key({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 7),
        Text(label, style: const TextStyle(fontSize: 13)),
      ],
    );
  }
}

/// "14 Dec" or "Dec 2026".
String _name(DashboardFigures figures, DateTime start) =>
    DateFormat(figures.byMonth ? 'MMM yyyy' : 'd MMM').format(start);

class _Plot extends StatelessWidget {
  final DashboardFigures figures;
  final String currency;
  final bool compare;
  const _Plot({
    required this.figures,
    required this.currency,
    required this.compare,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final buckets = figures.buckets;
    final highest = buckets.fold<double>(
      0,
      (m, b) => max(m, compare ? max(b.sales, b.expenses) : b.sales),
    );
    final lowest = buckets.fold<double>(
      0,
      (m, b) => min(m, compare ? min(b.sales, b.expenses) : b.sales),
    );
    final step = _niceStep(max(highest, -lowest));
    final top = max(step, (highest / step).ceil() * step);
    final bottom = (lowest / step).floor() * step;

    return LayoutBuilder(
      builder: (context, box) {
        const axisWidth = 46.0;
        final width = box.maxWidth - axisWidth;
        // Room for each date under the chart.
        final fits = max(1, width ~/ 58);
        final every = (buckets.length / fits).ceil();
        final axis = TextStyle(fontSize: 11, color: theme.hintColor);
        final yearsShown = buckets.first.start.year != buckets.last.start.year;

        final titles = FlTitlesData(
          topTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          leftTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: axisWidth,
              interval: step,
              getTitlesWidget: (value, _) =>
                  Text(shortNumber(value), style: axis),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 26,
              interval: 1,
              getTitlesWidget: (value, meta) {
                final i = value.round();
                if (i != value || i < 0 || i >= buckets.length) {
                  return const SizedBox();
                }
                if (i % every != 0) return const SizedBox();
                final format = !figures.byMonth
                    ? 'd MMM'
                    : yearsShown
                    ? "MMM ''yy"
                    : 'MMM';
                return SideTitleWidget(
                  meta: meta,
                  child: Text(
                    DateFormat(format).format(buckets[i].start),
                    style: axis,
                  ),
                );
              },
            ),
          ),
        );
        final grid = FlGridData(
          drawVerticalLine: false,
          horizontalInterval: step,
          getDrawingHorizontalLine: (value) => FlLine(
            color: Colors.white.withValues(alpha: value == 0 ? 0.22 : 0.07),
            strokeWidth: 1,
          ),
        );
        return compare
            ? _bars(width, titles, grid, top, bottom)
            : _line(titles, grid, top, bottom);
      },
    );
  }

  static const _tipDate = TextStyle(fontSize: 12, color: Color(0xA3EBEBF5));
  static const _tipValue = TextStyle(
    fontSize: 13,
    fontWeight: FontWeight.w700,
    color: Colors.white,
  );

  Widget _line(
    FlTitlesData titles,
    FlGridData grid,
    double top,
    double bottom,
  ) {
    final buckets = figures.buckets;
    return LineChart(
      duration: Duration.zero,
      LineChartData(
        minY: bottom,
        maxY: top,
        titlesData: titles,
        gridData: grid,
        borderData: FlBorderData(show: false),
        lineTouchData: LineTouchData(
          touchSpotThreshold: double.infinity,
          getTouchedSpotIndicator: (_, spots) => [
            for (final _ in spots)
              TouchedSpotIndicatorData(
                FlLine(
                  color: Colors.white.withValues(alpha: 0.3),
                  strokeWidth: 1,
                ),
                FlDotData(
                  getDotPainter: (_, _, _, _) => FlDotCirclePainter(
                    radius: 5,
                    color: _salesColor,
                    strokeWidth: 2,
                    strokeColor: _tooltip,
                  ),
                ),
              ),
          ],
          touchTooltipData: LineTouchTooltipData(
            maxContentWidth: 220,
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipColor: (_) => _tooltip,
            getTooltipItems: (spots) => [
              for (final s in spots)
                LineTooltipItem(
                  '${_name(figures, buckets[s.spotIndex].start)}\n',
                  _tipDate,
                  children: [
                    TextSpan(text: money(currency, s.y), style: _tipValue),
                  ],
                ),
            ],
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: [
              for (final (i, b) in buckets.indexed)
                FlSpot(i.toDouble(), b.sales),
            ],
            color: _salesColor,
            barWidth: 2,
            isStrokeCapRound: true,
            isStrokeJoinRound: true,
            dotData: FlDotData(show: buckets.length == 1),
            belowBarData: BarAreaData(
              show: true,
              applyCutOffY: true,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  _salesColor.withValues(alpha: 0.28),
                  _salesColor.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bars(
    double width,
    FlTitlesData titles,
    FlGridData grid,
    double top,
    double bottom,
  ) {
    final buckets = figures.buckets;
    // Two bars, 2 px apart, in about 60 % of each date's space.
    final bar = ((width / buckets.length * 0.62 - 2) / 2).clamp(1.0, 18.0);
    final radius = Radius.circular(min(4, bar / 2));
    BarChartRodData rod(double value, Color color) => BarChartRodData(
      toY: value,
      color: color,
      width: bar,
      borderRadius: value < 0
          ? BorderRadius.vertical(bottom: radius)
          : BorderRadius.vertical(top: radius),
    );
    return BarChart(
      duration: Duration.zero,
      BarChartData(
        minY: bottom,
        maxY: top,
        titlesData: titles,
        gridData: grid,
        borderData: FlBorderData(show: false),
        barGroups: [
          for (final (i, b) in buckets.indexed)
            BarChartGroupData(
              x: i,
              barsSpace: 2,
              barRods: [
                rod(b.sales, _salesColor),
                rod(b.expenses, _expensesColor),
              ],
            ),
        ],
        barTouchData: BarTouchData(
          touchExtraThreshold: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: 300,
          ),
          touchTooltipData: BarTouchTooltipData(
            maxContentWidth: 220,
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipColor: (_) => _tooltip,
            getTooltipItem: (_, i, _, _) => BarTooltipItem(
              _name(figures, buckets[i].start),
              _tipDate,
              textAlign: TextAlign.start,
              children: [
                TextSpan(
                  text: '\nSales  ${money(currency, buckets[i].sales)}',
                  style: _tipValue,
                ),
                TextSpan(
                  text: '\nExpenses  ${money(currency, buckets[i].expenses)}',
                  style: _tipValue,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// A round step that gives about four lines up to [highest].
  static double _niceStep(double highest) {
    if (highest <= 0) return 1;
    final raw = highest / 4;
    final unit = pow(10, (log(raw) / ln10).floor()).toDouble();
    for (final m in [1, 2, 2.5, 5]) {
      if (raw <= unit * m) return unit * m;
    }
    return unit * 10;
  }
}

class _BucketTable extends StatelessWidget {
  final DashboardFigures figures;
  final String currency;
  final bool expenses;
  const _BucketTable({
    required this.figures,
    required this.currency,
    required this.expenses,
  });

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(fontSize: 12, color: Theme.of(context).hintColor);
    Widget row(List<String> cells, [TextStyle? style]) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          for (final (i, cell) in cells.indexed)
            Expanded(
              child: Text(
                cell,
                textAlign: i == 0 ? TextAlign.start : TextAlign.end,
                style: style ?? const TextStyle(fontSize: 13),
              ),
            ),
        ],
      ),
    );
    final buckets = figures.buckets.reversed.toList(); // newest first
    return Column(
      children: [
        row([
          figures.byMonth ? 'Month' : 'Day',
          'Sales',
          if (expenses) 'Expenses',
        ], muted),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            itemCount: buckets.length,
            itemBuilder: (_, i) => row([
              _name(figures, buckets[i].start),
              money(currency, buckets[i].sales),
              if (expenses) money(currency, buckets[i].expenses),
            ]),
          ),
        ),
      ],
    );
  }
}
