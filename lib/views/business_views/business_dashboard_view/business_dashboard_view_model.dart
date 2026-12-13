import 'package:flutter_riverpod/legacy.dart';
import 'package:digital_munshi/models/sale_model.dart';

enum DashboardFilterType { all, daily, monthly, yearly }

/// [moment] as wall-clock time in the business's time zone
/// ([offsetMinutes] from UTC, see `BusinessSettings.utcOffsetMinutes`), so
/// "which day" is the same on every phone. Null uses this device's zone.
DateTime inBusinessZone(DateTime moment, int? offsetMinutes) {
  if (offsetMinutes == null) return moment.toLocal();
  final t = moment.toUtc().add(Duration(minutes: offsetMinutes));
  return DateTime(
    t.year,
    t.month,
    t.day,
    t.hour,
    t.minute,
    t.second,
    t.millisecond,
  );
}

/// The moment a business-zone wall-clock time ([wallClock], as returned by
/// [inBusinessZone] or picked on a calendar) stands for. Reverses
/// [inBusinessZone]. Null [offsetMinutes] reads it in this device's zone.
DateTime fromBusinessZone(DateTime wallClock, int? offsetMinutes) {
  if (offsetMinutes == null) {
    return DateTime(
      wallClock.year,
      wallClock.month,
      wallClock.day,
      wallClock.hour,
      wallClock.minute,
      wallClock.second,
      wallClock.millisecond,
    );
  }
  return DateTime.utc(
    wallClock.year,
    wallClock.month,
    wallClock.day,
    wallClock.hour,
    wallClock.minute,
    wallClock.second,
    wallClock.millisecond,
  ).subtract(Duration(minutes: offsetMinutes)).toLocal();
}

/// A backdated entry's moment: [day] (business-zone date) at the
/// [timeOfDay] wall clock, never later than [now].
DateTime entryMoment(
  DateTime day,
  DateTime timeOfDay,
  int? offsetMinutes, {
  DateTime? now,
}) {
  final moment = fromBusinessZone(
    DateTime(
      day.year,
      day.month,
      day.day,
      timeOfDay.hour,
      timeOfDay.minute,
      timeOfDay.second,
    ),
    offsetMinutes,
  );
  final limit = now ?? DateTime.now();
  return moment.isAfter(limit) ? limit : moment;
}

/// Whether [moment] falls in the period the dashboard is showing.
/// [selected] is a business-zone date (see [inBusinessZone]).
bool matchesPeriod(
  DateTime moment,
  DashboardFilterType filter,
  DateTime selected, {
  int? offsetMinutes,
}) {
  final date = inBusinessZone(moment, offsetMinutes);
  switch (filter) {
    case DashboardFilterType.daily:
      return date.year == selected.year &&
          date.month == selected.month &&
          date.day == selected.day;
    case DashboardFilterType.monthly:
      return date.year == selected.year && date.month == selected.month;
    case DashboardFilterType.yearly:
      return date.year == selected.year;
    case DashboardFilterType.all:
      return true;
  }
}

/// Heading for the summary card's profit figure.
String periodProfitLabel(DashboardFilterType filter) {
  switch (filter) {
    case DashboardFilterType.daily:
      return "DAILY NET PROFIT";
    case DashboardFilterType.monthly:
      return "MONTHLY NET PROFIT";
    case DashboardFilterType.yearly:
      return "YEARLY NET PROFIT";
    case DashboardFilterType.all:
      return "ALL-TIME NET PROFIT";
  }
}

/// One point of the revenue trend chart.
class TrendPoint {
  /// Start of the bucket (a day or the first day of a month).
  final DateTime start;
  final double revenue;
  const TrendPoint(this.start, this.revenue);
}

/// Revenue trend buckets for the chosen period:
/// * daily   - the 7 days ending on the selected day
/// * monthly - each day of the selected month
/// * yearly  - each month of the selected year
/// * all     - each month from the first sale to the last
/// [valueOf] is what a sale adds to its bucket (default: its whole bill;
/// with a product filter, only the matching lines).
List<TrendPoint> revenueTrend(
  List<SaleModel> sales,
  DashboardFilterType filter,
  DateTime selected, {
  DateTime? now,
  int? offsetMinutes,
  double Function(SaleModel sale)? valueOf,
}) {
  DateTime zoned(DateTime d) => inBusinessZone(d, offsetMinutes);
  final List<DateTime> starts;
  final bool byMonth;
  switch (filter) {
    case DashboardFilterType.daily:
      byMonth = false;
      final day = DateTime(selected.year, selected.month, selected.day);
      starts = [
        for (var i = 6; i >= 0; i--) DateTime(day.year, day.month, day.day - i),
      ];
    case DashboardFilterType.monthly:
      byMonth = false;
      final days = DateTime(selected.year, selected.month + 1, 0).day;
      starts = [
        for (var d = 1; d <= days; d++)
          DateTime(selected.year, selected.month, d),
      ];
    case DashboardFilterType.yearly:
      byMonth = true;
      starts = [for (var m = 1; m <= 12; m++) DateTime(selected.year, m)];
    case DashboardFilterType.all:
      byMonth = true;
      if (sales.isEmpty) return const [];
      var first = zoned(sales.first.dateTime);
      var last = first;
      for (final s in sales) {
        final d = zoned(s.dateTime);
        if (d.isBefore(first)) first = d;
        if (d.isAfter(last)) last = d;
      }
      starts = [];
      for (
        var m = DateTime(first.year, first.month);
        !m.isAfter(DateTime(last.year, last.month));
        m = DateTime(m.year, m.month + 1)
      ) {
        starts.add(m);
      }
  }

  // Never chart the future (e.g. the rest of the current month or year).
  final today = zoned(now ?? DateTime.now());
  final lastStart = byMonth
      ? DateTime(today.year, today.month)
      : DateTime(today.year, today.month, today.day);
  starts.removeWhere((s) => s.isAfter(lastStart));

  final totals = {for (final start in starts) start: 0.0};
  for (final sale in sales) {
    final d = zoned(sale.dateTime);
    final key = byMonth
        ? DateTime(d.year, d.month)
        : DateTime(d.year, d.month, d.day);
    if (totals.containsKey(key)) {
      totals[key] = totals[key]! + (valueOf?.call(sale) ?? sale.soldAtPrice);
    }
  }
  return [for (final start in starts) TrendPoint(start, totals[start]!)];
}

// =========================================================================
// PER-PRODUCT SUMMARY
// =========================================================================

/// Lines of [sale] for the products in [productIds].
List<SaleItem> matchingLines(SaleModel sale, Set<String> productIds) => [
  for (final l in sale.summaryLines)
    if (productIds.contains(l.productId)) l,
];

/// Whether [sale] sold any of [productIds].
bool saleHasProducts(SaleModel sale, Set<String> productIds) =>
    sale.summaryLines.any((l) => productIds.contains(l.productId));

/// What one product did over a set of sales.
class ProductStats {
  final String productId;

  /// Title on its most recent sale line (callers prefer the product's
  /// current title when it still exists).
  final String title;
  final String unitType;

  /// Pieces, or metres / gaz for products sold by length.
  final double units;
  final double revenue;
  final double cost;

  /// List price × units: what it would have brought at list price.
  final double listValue;

  /// Sales that contain it.
  final int saleCount;

  const ProductStats({
    required this.productId,
    required this.title,
    required this.unitType,
    required this.units,
    required this.revenue,
    required this.cost,
    required this.listValue,
    required this.saleCount,
  });

  double get gross => revenue - cost;
  double get avgPrice => units == 0 ? 0 : revenue / units;
  double get discount => listValue - revenue;
}

/// Combined figures for the selected products, plus one [rows] entry per
/// product (highest revenue first).
class ProductSummary {
  final List<ProductStats> rows;

  /// Sales that contain at least one of the products (a sale with two of
  /// them counts once).
  final int saleCount;

  const ProductSummary({required this.rows, required this.saleCount});

  double get revenue => rows.fold(0, (s, r) => s + r.revenue);
  double get cost => rows.fold(0, (s, r) => s + r.cost);
  double get gross => revenue - cost;
  double get listValue => rows.fold(0, (s, r) => s + r.listValue);
  double get discount => listValue - revenue;

  /// Units only add up when every product uses the same unit.
  double? get units {
    if (rows.isEmpty) return 0;
    final unit = rows.first.unitType;
    if (rows.any((r) => r.unitType != unit)) return null;
    return rows.fold<double>(0, (s, r) => s + r.units);
  }
}

/// Per-product figures for [productIds] over [sales] (already filtered to
/// the period on screen).
ProductSummary summarizeProducts(
  Iterable<SaleModel> sales,
  Set<String> productIds,
) {
  final units = <String, double>{};
  final revenue = <String, double>{};
  final cost = <String, double>{};
  final list = <String, double>{};
  final count = <String, int>{};
  final title = <String, String>{};
  final unit = <String, String>{};
  final latest = <String, DateTime>{};
  var saleCount = 0;

  for (final sale in sales) {
    final lines = matchingLines(sale, productIds);
    if (lines.isEmpty) continue;
    saleCount++;
    final seen = <String>{};
    for (final l in lines) {
      final id = l.productId;
      units[id] = (units[id] ?? 0) + l.effectiveQuantity;
      revenue[id] = (revenue[id] ?? 0) + l.lineTotal;
      cost[id] = (cost[id] ?? 0) + l.totalCost;
      list[id] = (list[id] ?? 0) + l.totalMsrp;
      if (seen.add(id)) count[id] = (count[id] ?? 0) + 1;
      final at = latest[id];
      if (at == null || sale.dateTime.isAfter(at)) {
        latest[id] = sale.dateTime;
        if (l.title.isNotEmpty) title[id] = l.title;
        unit[id] = l.unitType;
      }
    }
  }

  final rows = [
    for (final id in units.keys)
      ProductStats(
        productId: id,
        title: title[id] ?? '',
        unitType: unit[id] ?? 'Piece',
        units: units[id]!,
        revenue: revenue[id]!,
        cost: cost[id]!,
        listValue: list[id]!,
        saleCount: count[id]!,
      ),
  ]..sort((a, b) => b.revenue.compareTo(a.revenue));
  return ProductSummary(rows: rows, saleCount: saleCount);
}

/// The part of [periodExpenses] carried by products that brought in
/// [selectedRevenue] out of the period's [periodRevenue] (a share by
/// revenue, not a real cost of the products).
double expenseShare({
  required double selectedRevenue,
  required double periodRevenue,
  required double periodExpenses,
}) {
  if (periodRevenue <= 0 || selectedRevenue <= 0) return 0;
  final share = (selectedRevenue / periodRevenue).clamp(0.0, 1.0);
  return periodExpenses * share;
}

/// Chart heading for the chosen period.
String trendTitle(DashboardFilterType filter) {
  switch (filter) {
    case DashboardFilterType.daily:
      return "REVENUE • LAST 7 DAYS";
    case DashboardFilterType.monthly:
      return "REVENUE • BY DAY";
    case DashboardFilterType.yearly:
    case DashboardFilterType.all:
      return "REVENUE • BY MONTH";
  }
}

class DashboardUiState {
  final bool isSearching;
  final bool isSelectionMode;
  final String searchQuery;
  final DashboardFilterType activeFilter;
  final DateTime selectedDate;
  final Set<String> selectedIds;

  /// Products the dashboard is narrowed to (empty = all sales).
  final Set<String> productFilter;

  /// The business's time zone (minutes from UTC); null = this device's.
  /// Decides which day a sale or expense belongs to.
  final int? utcOffsetMinutes;

  DashboardUiState({
    this.isSearching = false,
    this.isSelectionMode = false,
    this.searchQuery = "",
    this.activeFilter = DashboardFilterType.daily,
    DateTime? selectedDate,
    this.selectedIds = const {},
    this.productFilter = const {},
    this.utcOffsetMinutes,
  }) : selectedDate = selectedDate ?? DateTime.now();

  DashboardUiState copyWith({
    bool? isSearching,
    bool? isSelectionMode,
    String? searchQuery,
    DashboardFilterType? activeFilter,
    DateTime? selectedDate,
    Set<String>? selectedIds,
    Set<String>? productFilter,
  }) {
    return DashboardUiState(
      isSearching: isSearching ?? this.isSearching,
      isSelectionMode: isSelectionMode ?? this.isSelectionMode,
      searchQuery: searchQuery ?? this.searchQuery,
      activeFilter: activeFilter ?? this.activeFilter,
      selectedDate: selectedDate ?? this.selectedDate,
      selectedIds: selectedIds ?? this.selectedIds,
      productFilter: productFilter ?? this.productFilter,
      utcOffsetMinutes: utcOffsetMinutes,
    );
  }
}

class DashboardUiNotifier extends StateNotifier<DashboardUiState> {
  DashboardUiNotifier() : super(DashboardUiState());

  void toggleSearch() =>
      state = state.copyWith(isSearching: !state.isSearching, searchQuery: "");
  void updateSearch(String q) => state = state.copyWith(searchQuery: q);
  void setFilter(DashboardFilterType t) =>
      state = state.copyWith(activeFilter: t, selectedIds: {});

  /// Uses the business's time zone and opens on its today.
  void setTimeZone(int? offsetMinutes) {
    final today = inBusinessZone(DateTime.now(), offsetMinutes);
    state = DashboardUiState(
      isSearching: state.isSearching,
      isSelectionMode: state.isSelectionMode,
      searchQuery: state.searchQuery,
      activeFilter: state.activeFilter,
      selectedDate: DateTime(today.year, today.month, today.day),
      selectedIds: const {},
      productFilter: state.productFilter,
      utcOffsetMinutes: offsetMinutes,
    );
  }

  /// Narrows the dashboard to [productIds] (empty shows every sale).
  /// Hand-picked sales are cleared, as they may no longer be listed.
  void setProductFilter(Set<String> productIds) =>
      state = state.copyWith(productFilter: productIds, selectedIds: {});

  void removeProduct(String productId) =>
      setProductFilter({...state.productFilter}..remove(productId));

  /// Long press on a sale: start selecting, with that sale picked.
  void startSelection(String id) =>
      state = state.copyWith(isSelectionMode: true, selectedIds: {id});

  /// Leaves selection mode.
  void clearSelection() =>
      state = state.copyWith(isSelectionMode: false, selectedIds: {});

  /// Picks or unpicks a sale; unpicking the last one leaves selection mode.
  void toggleId(String id) {
    final newIds = Set<String>.from(state.selectedIds);
    if (!newIds.remove(id)) newIds.add(id);
    state = state.copyWith(
      selectedIds: newIds,
      isSelectionMode: newIds.isNotEmpty,
    );
  }

  /// Steps the selected period back (-1) or forward (+1).
  ///
  /// Daily: moves to the nearest past day in [saleDays] (days with at least
  /// one sale), or forward to today, which is always reachable. Months and
  /// years step one at a time. The future is never selectable.
  void adjustDate(int offset, {Set<DateTime> saleDays = const {}}) {
    final next = steppedDate(
      state.activeFilter,
      state.selectedDate,
      offset,
      saleDays,
      offsetMinutes: state.utcOffsetMinutes,
    );
    if (next == null) return;
    state = state.copyWith(selectedDate: next, selectedIds: {});
  }
}

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// Calendar days (date only, business zone) with at least one sale.
Set<DateTime> saleDaysOf(Iterable<SaleModel> sales, {int? offsetMinutes}) => {
  for (final s in sales) _dateOnly(inBusinessZone(s.dateTime, offsetMinutes)),
};

/// Where the ‹ / › arrows lead from [current], or null if nowhere
/// (see [DashboardUiNotifier.adjustDate]).
DateTime? steppedDate(
  DashboardFilterType filter,
  DateTime current,
  int offset,
  Set<DateTime> saleDays, {
  DateTime? now,
  int? offsetMinutes,
}) {
  final today = _dateOnly(inBusinessZone(now ?? DateTime.now(), offsetMinutes));
  switch (filter) {
    case DashboardFilterType.daily:
      final day = _dateOnly(current);
      if (offset < 0) {
        DateTime? best;
        for (final d in saleDays) {
          if (d.isBefore(day) && (best == null || d.isAfter(best))) best = d;
        }
        return best;
      }
      if (!day.isBefore(today)) return null;
      var best = today;
      for (final d in saleDays) {
        if (d.isAfter(day) && d.isBefore(best)) best = d;
      }
      return best;
    case DashboardFilterType.monthly:
      final next = DateTime(current.year, current.month + offset);
      return next.isAfter(DateTime(today.year, today.month)) ? null : next;
    case DashboardFilterType.yearly:
      final next = DateTime(current.year + offset);
      return next.year > today.year ? null : next;
    case DashboardFilterType.all:
      return null;
  }
}

/// Disposed when the dashboard closes, so filters and selections never carry
/// over from one business to another.
final dashboardUiProvider =
    StateNotifierProvider.autoDispose<DashboardUiNotifier, DashboardUiState>(
      (ref) => DashboardUiNotifier(),
    );
