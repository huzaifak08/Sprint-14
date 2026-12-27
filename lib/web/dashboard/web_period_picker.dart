import 'package:flutter/material.dart';
import 'package:digital_munshi/web/dashboard/web_period.dart';

/// ‹ [period] ›: tapping the middle offers today, this month, this year,
/// all time and custom dates.
class WebPeriodPicker extends StatelessWidget {
  final WebPeriod period;

  /// Today in the business's time zone.
  final DateTime today;
  final ValueChanged<WebPeriod> onChanged;

  const WebPeriodPicker({
    super.key,
    required this.period,
    required this.today,
    required this.onChanged,
  });

  Future<void> _pickDates(BuildContext context) async {
    final first = DateTime(2000);
    final picked = await showDateRangePicker(
      context: context,
      firstDate: first,
      lastDate: DateTime(today.year, today.month, today.day),
      currentDate: today,
      initialDateRange: switch ((period.from, period.to)) {
        (final from?, final to?) when !to.isAfter(today) => DateTimeRange(
          start: from,
          end: to,
        ),
        _ => null,
      },
      builder: (context, child) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440, maxHeight: 640),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: child,
          ),
        ),
      ),
    );
    if (picked != null) onChanged(WebPeriod.custom(picked.start, picked.end));
  }

  @override
  Widget build(BuildContext context) {
    final back = period.step(-1, today);
    final forward = period.step(1, today);
    final steps =
        period.kind != WebPeriodKind.all && period.kind != WebPeriodKind.custom;
    Widget arrow(IconData icon, String tooltip, WebPeriod? to) => IconButton(
      tooltip: tooltip,
      onPressed: to == null ? null : () => onChanged(to),
      icon: Icon(icon),
    );
    MenuItemButton item(IconData icon, String label, VoidCallback onTap) =>
        MenuItemButton(
          leadingIcon: Icon(icon, size: 18),
          onPressed: onTap,
          child: Text(label),
        );

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (steps) arrow(Icons.chevron_left_rounded, 'Earlier', back),
        Flexible(
          child: MenuAnchor(
            menuChildren: [
              item(
                Icons.today_rounded,
                'Today',
                () => onChanged(WebPeriod.day(today)),
              ),
              item(
                Icons.calendar_view_month_rounded,
                'This month',
                () => onChanged(WebPeriod.month(today)),
              ),
              item(
                Icons.calendar_today_rounded,
                'This year',
                () => onChanged(WebPeriod.year(today)),
              ),
              item(
                Icons.all_inclusive_rounded,
                'All time',
                () => onChanged(WebPeriod.all),
              ),
              item(
                Icons.date_range_rounded,
                'Choose dates…',
                () => _pickDates(context),
              ),
            ],
            builder: (context, menu, _) => OutlinedButton.icon(
              onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              icon: const Icon(Icons.date_range_rounded, size: 18),
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      period.label(today),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const Icon(Icons.arrow_drop_down_rounded),
                ],
              ),
            ),
          ),
        ),
        if (steps) arrow(Icons.chevron_right_rounded, 'Later', forward),
      ],
    );
  }
}
