import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

enum WebPeriodKind { day, month, year, all, custom }

/// The dates the dashboard shows. Dates are calendar days in the business's
/// time zone (see `inBusinessZone`), both ends included.
@immutable
class WebPeriod {
  final WebPeriodKind kind;

  /// First and last day; null only for all time.
  final DateTime? from;
  final DateTime? to;

  const WebPeriod._(this.kind, this.from, this.to);

  static const all = WebPeriod._(WebPeriodKind.all, null, null);

  factory WebPeriod.day(DateTime d) {
    final day = _date(d);
    return WebPeriod._(WebPeriodKind.day, day, day);
  }

  factory WebPeriod.month(DateTime d) => WebPeriod._(
    WebPeriodKind.month,
    DateTime(d.year, d.month),
    DateTime(d.year, d.month + 1, 0),
  );

  factory WebPeriod.year(DateTime d) => WebPeriod._(
    WebPeriodKind.year,
    DateTime(d.year),
    DateTime(d.year, 12, 31),
  );

  factory WebPeriod.custom(DateTime from, DateTime to) =>
      WebPeriod._(WebPeriodKind.custom, _date(from), _date(to));

  /// The period a business opens on (`BusinessSettings.defaultDashboardPeriod`).
  factory WebPeriod.opening(String setting, DateTime today) =>
      switch (setting) {
        'monthly' => WebPeriod.month(today),
        'yearly' => WebPeriod.year(today),
        'all' => all,
        _ => WebPeriod.day(today),
      };

  static DateTime _date(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Whether [wallClock] (business zone) falls in the period.
  bool contains(DateTime wallClock) {
    final day = _date(wallClock);
    final from = this.from;
    final to = this.to;
    return (from == null || !day.isBefore(from)) &&
        (to == null || !day.isAfter(to));
  }

  /// The day, month or year before (-1) or after (+1); null when there is
  /// none (all time, a custom range, or the future).
  WebPeriod? step(int by, DateTime today) {
    final d = from;
    if (d == null) return null;
    final next = switch (kind) {
      WebPeriodKind.day => WebPeriod.day(DateTime(d.year, d.month, d.day + by)),
      WebPeriodKind.month => WebPeriod.month(DateTime(d.year, d.month + by)),
      WebPeriodKind.year => WebPeriod.year(DateTime(d.year + by)),
      _ => null,
    };
    return next == null || next.from!.isAfter(today) ? null : next;
  }

  /// This period on [newToday], if it was the current one on [oldToday]:
  /// "today" follows the clock when the page stays open past midnight.
  WebPeriod movedTo(DateTime oldToday, DateTime newToday) {
    if (!contains(oldToday)) return this;
    return switch (kind) {
      WebPeriodKind.day => WebPeriod.day(newToday),
      WebPeriodKind.month => WebPeriod.month(newToday),
      WebPeriodKind.year => WebPeriod.year(newToday),
      _ => this,
    };
  }

  /// For the page's address: `today`, `month`, `year` and `all` keep meaning
  /// the current ones; others are written out.
  String toAddress(DateTime today) {
    final from = this.from;
    final to = this.to;
    if (from == null || to == null) return 'all';
    final day = DateFormat('yyyy-MM-dd', 'en_US');
    return switch (kind) {
      WebPeriodKind.day =>
        this == WebPeriod.day(today) ? 'today' : day.format(from),
      WebPeriodKind.month =>
        this == WebPeriod.month(today)
            ? 'month'
            : DateFormat('yyyy-MM', 'en_US').format(from),
      WebPeriodKind.year =>
        this == WebPeriod.year(today) ? 'year' : '${from.year}',
      _ => '${day.format(from)}_${day.format(to)}',
    };
  }

  /// Reads [toAddress] back; null when it makes no sense.
  static WebPeriod? fromAddress(String text, DateTime today) {
    switch (text) {
      case 'all':
        return all;
      case 'today':
        return WebPeriod.day(today);
      case 'month':
        return WebPeriod.month(today);
      case 'year':
        return WebPeriod.year(today);
    }
    if (RegExp(r'^\d{4}$').hasMatch(text)) {
      return WebPeriod.year(DateTime(int.parse(text)));
    }
    if (RegExp(r'^\d{4}-\d\d$').hasMatch(text)) {
      final month = DateTime.tryParse('$text-01');
      return month == null ? null : WebPeriod.month(month);
    }
    final days = [for (final d in text.split('_')) DateTime.tryParse(d)];
    return switch (days) {
      [final day?] => WebPeriod.day(day),
      [final from?, final to?] when !to.isBefore(from) => WebPeriod.custom(
        from,
        to,
      ),
      _ => null,
    };
  }

  String label(DateTime today) {
    final from = this.from;
    final to = this.to;
    if (from == null || to == null) return 'All time';
    switch (kind) {
      case WebPeriodKind.month:
        return DateFormat('MMMM yyyy').format(from);
      case WebPeriodKind.year:
        return '${from.year}';
      case WebPeriodKind.custom when from != to:
        final start = DateFormat(from.year == to.year ? 'd MMM' : 'd MMM yyyy');
        return '${start.format(from)} – ${DateFormat('d MMM yyyy').format(to)}';
      default:
        if (from == _date(today)) return 'Today';
        if (from == DateTime(today.year, today.month, today.day - 1)) {
          return 'Yesterday';
        }
        return DateFormat('EEE d MMM yyyy').format(from);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is WebPeriod &&
      other.kind == kind &&
      other.from == from &&
      other.to == to;

  @override
  int get hashCode => Object.hash(kind, from, to);
}
