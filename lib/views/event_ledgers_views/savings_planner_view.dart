import 'package:flutter/material.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/number_input.dart';
import 'package:digital_munshi/helpers/theme_widgets.dart';
import 'package:digital_munshi/models/savings_entry_model.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/providers/event_ledger_provider/event_ledger_provider.dart';
import 'package:digital_munshi/providers/savings_provider/savings_provider.dart';

import 'event_kinds.dart';

final _money = NumberFormat('#,##0.##');
String _fmt(double v) => _money.format(v);
final _shortDate = DateFormat('EEE, d MMM');
final _longDate = DateFormat('EEE, d MMM yyyy');

String _timeOfDay(int minuteOfDay) => DateFormat(
  'h:mm a',
).format(DateTime(2000, 1, 1, minuteOfDay ~/ 60, minuteOfDay % 60));

String _days(int n) => n == 1 ? '1 day' : '$n days';

/// "Due today", "Tomorrow", "In 5 days", "3 days overdue"...
String _dueLabel(int days) {
  if (days < -1) return '${-days} days overdue';
  if (days == -1) return 'Due yesterday';
  if (days == 0) return 'Due today';
  if (days == 1) return 'Tomorrow';
  return 'In $days days';
}

/// Urgency colour for a due date: red when late, warm when close.
Color _dueColor(ThemeData theme, int? days) {
  if (days == null) return theme.hintColor;
  if (days < 0) return negativeMoneyColor(theme);
  if (days <= 3) return theme.colorScheme.tertiary;
  return theme.colorScheme.primary;
}

/// The Savings Planner: what you need to pay, when, and what's done.
class SavingsPlannerView extends ConsumerStatefulWidget {
  final String eventId;
  const SavingsPlannerView({super.key, required this.eventId});

  @override
  ConsumerState<SavingsPlannerView> createState() => _SavingsPlannerViewState();
}

class _SavingsPlannerViewState extends ConsumerState<SavingsPlannerView> {
  bool _syncing = false;
  bool _showDone = false;

  Future<void> _sync({bool showResult = true}) async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      await ref.read(eventLedgerProvider.notifier).forceRefresh();
      if (showResult) AppToast.success('Synced');
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _openSheet({SavingsEntryModel? entry}) {
    showAppSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: sheetColor(Theme.of(context)),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => SavingsEntrySheet(eventId: widget.eventId, entry: entry),
    );
  }

  Future<void> _toggleDone(SavingsEntryModel entry) async {
    HapticFeedback.lightImpact();
    final notifier = ref.read(savingsEntriesProvider(widget.eventId).notifier);
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();

    if (entry.isDone) {
      await notifier.markNotDone(entry);
      return;
    }
    final next = await notifier.markDone(entry);
    final nextDue = next?.dueDate;
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
        content: Text(
          nextDue == null
              ? "'${entry.title}' marked done"
              : "'${entry.title}' done · next one on ${_shortDate.format(nextDue)}",
        ),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () => notifier.markNotDone(entry, plannedNext: next),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ledgerAsync = ref.watch(singleEventLedgerProvider(widget.eventId));
    final entriesAsync = ref.watch(savingsEntriesProvider(widget.eventId));
    final entries = entriesAsync.value ?? const <SavingsEntryModel>[];
    final hasUnsynced = entries.any((e) => !e.isSynced);
    final now = DateTime.now();

    // Group by where each one stands today.
    final groups = {
      for (final s in SavingsStatus.values) s: <SavingsEntryModel>[],
    };
    for (final e in entries) {
      groups[e.statusAt(now)]!.add(e);
    }
    int byDue(SavingsEntryModel a, SavingsEntryModel b) =>
        a.dueDate!.compareTo(b.dueDate!);
    groups[SavingsStatus.overdue]!.sort(byDue);
    groups[SavingsStatus.upcoming]!.sort(byDue);
    groups[SavingsStatus.noDate]!.sort(
      (a, b) => b.createdAt.compareTo(a.createdAt),
    );
    groups[SavingsStatus.done]!.sort(
      (a, b) => (b.doneAt ?? b.createdAt).compareTo(a.doneAt ?? a.createdAt),
    );

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        title: ledgerAsync.when(
          data: (ledger) => Row(
            children: [
              Icon(
                eventLabelIcon(ledger),
                size: 20,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ledger.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                    Text(
                      'SAVINGS PLANNER · ${ledger.type.toUpperCase()}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        letterSpacing: 1,
                        color: theme.colorScheme.primary,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          loading: () => const Text("Loading..."),
          error: (_, _) => const Text("Event not found"),
        ),
        actions: [
          IconButton(
            tooltip: hasUnsynced ? 'Sync (changes pending)' : 'Sync',
            onPressed: _syncing ? null : _sync,
            icon: _syncing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Badge(
                    isLabelVisible: hasUnsynced,
                    smallSize: 8,
                    backgroundColor: theme.colorScheme.primary,
                    child: Icon(
                      Icons.sync_rounded,
                      color: theme.colorScheme.primary,
                    ),
                  ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'plan_payment',
        backgroundColor: theme.colorScheme.primary,
        foregroundColor: theme.colorScheme.onPrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        icon: const Icon(Icons.add_rounded),
        label: const Text(
          'Plan payment',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        onPressed: () => _openSheet(),
      ),
      body: RefreshIndicator(
        onRefresh: () => _sync(showResult: false),
        child: entriesAsync.isLoading && entries.isEmpty
            ? const Center(child: CircularProgressIndicator())
            : CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                    sliver: SliverToBoxAdapter(
                      child: _PlannerHero(
                        summary: computeSavingsSummary(entries, now),
                        now: now,
                      ),
                    ),
                  ),
                  if (entries.isEmpty)
                    SliverToBoxAdapter(
                      child: _EmptyPlanner(onAdd: () => _openSheet()),
                    )
                  else ...[
                    ..._section(
                      theme,
                      title: 'Overdue',
                      icon: Icons.error_outline_rounded,
                      color: negativeMoneyColor(theme),
                      items: groups[SavingsStatus.overdue]!,
                      now: now,
                    ),
                    ..._section(
                      theme,
                      title: 'Upcoming',
                      icon: Icons.event_rounded,
                      color: theme.colorScheme.primary,
                      items: groups[SavingsStatus.upcoming]!,
                      now: now,
                    ),
                    ..._section(
                      theme,
                      title: 'No date',
                      icon: Icons.event_busy_rounded,
                      color: theme.hintColor,
                      items: groups[SavingsStatus.noDate]!,
                      now: now,
                    ),
                    ..._section(
                      theme,
                      title: 'Done',
                      icon: Icons.task_alt_rounded,
                      color: positiveMoneyColor(theme),
                      items: groups[SavingsStatus.done]!,
                      now: now,
                      collapsible: true,
                    ),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: 100)),
                ],
              ),
      ),
    );
  }

  List<Widget> _section(
    ThemeData theme, {
    required String title,
    required IconData icon,
    required Color color,
    required List<SavingsEntryModel> items,
    required DateTime now,
    bool collapsible = false,
  }) {
    if (items.isEmpty) return const [];
    final total = items.fold<double>(0, (sum, e) => sum + e.amount);
    final expanded = !collapsible || _showDone;

    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 22, 16, 8),
        sliver: SliverToBoxAdapter(
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: collapsible
                ? () => setState(() => _showDone = !_showDone)
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Icon(icon, size: 18, color: color),
                  const SizedBox(width: 8),
                  Text(
                    title.toUpperCase(),
                    style: TextStyle(
                      fontSize: 12,
                      letterSpacing: 1.2,
                      fontWeight: FontWeight.w900,
                      color: color,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 1,
                    ),
                    decoration: ShapeDecoration(
                      shape: const StadiumBorder(),
                      color: color.withValues(alpha: 0.12),
                    ),
                    child: Text(
                      '${items.length}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: color,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _fmt(total),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: theme.hintColor,
                    ),
                  ),
                  if (collapsible) ...[
                    const SizedBox(width: 4),
                    AnimatedRotation(
                      turns: expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: Icon(
                        Icons.expand_more_rounded,
                        color: theme.hintColor,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
      if (expanded)
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.separated(
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, i) => _EntryTile(
              key: ValueKey(items[i].id),
              entry: items[i],
              now: now,
              onToggle: () => _toggleDone(items[i]),
              onTap: () => _openSheet(entry: items[i]),
            ),
          ),
        ),
    ];
  }
}

// =========================================================================
// HERO SUMMARY
// =========================================================================
class _PlannerHero extends StatelessWidget {
  final SavingsSummary summary;
  final DateTime now;
  const _PlannerHero({required this.summary, required this.now});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final on = cs.onPrimary;

    final (status, statusIcon) = summary.overdueCount > 0
        ? ('${summary.overdueCount} overdue', Icons.warning_amber_rounded)
        : summary.openCount == 0
        ? ('All paid up', Icons.check_circle_rounded)
        : ('On track', Icons.event_available_rounded);

    final next = summary.nextDue;
    final nextDays = next?.daysUntilDue(now);
    final progress = summary.monthProgress;

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [cs.primary, Color.lerp(cs.primary, Colors.black, 0.28)!],
        ),
        boxShadow: [
          BoxShadow(
            color: cs.primary.withValues(alpha: 0.25),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: ShapeDecoration(
                  shape: const StadiumBorder(),
                  color: on.withValues(alpha: 0.15),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(statusIcon, size: 14, color: on),
                    const SizedBox(width: 6),
                    Text(
                      status,
                      style: TextStyle(
                        color: on,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              Icon(Icons.savings_rounded, color: on.withValues(alpha: 0.5)),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            'STILL TO PAY',
            style: TextStyle(
              color: on.withValues(alpha: 0.7),
              fontSize: 10,
              letterSpacing: 1.4,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              _fmt(summary.stillToPay),
              style: TextStyle(
                color: on,
                fontSize: 38,
                fontWeight: FontWeight.w900,
                letterSpacing: -1,
              ),
            ),
          ),
          Text(switch (summary.openCount) {
            0 => 'Nothing left to pay',
            1 => '1 planned payment',
            final n => '$n planned payments',
          }, style: TextStyle(color: on.withValues(alpha: 0.75), fontSize: 12)),
          if (progress != null) ...[
            const SizedBox(height: 16),
            Row(
              children: [
                Text(
                  DateFormat('MMMM').format(now),
                  style: TextStyle(
                    color: on.withValues(alpha: 0.8),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const Spacer(),
                Text(
                  summary.leftThisMonth <= 0
                      ? 'All done this month'
                      : '${(progress * 100).toStringAsFixed(0)}% · '
                            '${_fmt(summary.leftThisMonth)} left',
                  style: TextStyle(
                    color: on,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: progress),
                duration: const Duration(milliseconds: 500),
                curve: Curves.easeOutCubic,
                builder: (_, value, _) => LinearProgressIndicator(
                  value: value,
                  minHeight: 8,
                  color: on,
                  backgroundColor: on.withValues(alpha: 0.18),
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              _glassStat(
                on,
                Icons.schedule_rounded,
                'Next due',
                next == null
                    ? '—'
                    : nextDays == 0
                    ? 'Today'
                    : DateFormat('d MMM').format(next.dueDate!),
                caption: next?.title,
              ),
              const SizedBox(width: 8),
              _glassStat(
                on,
                Icons.error_outline_rounded,
                'Overdue',
                summary.overdueCount == 0 ? '0' : _fmt(summary.overdueAmount),
                caption: summary.overdueCount == 0
                    ? 'Nothing late'
                    : summary.overdueCount == 1
                    ? '1 payment'
                    : '${summary.overdueCount} payments',
              ),
              const SizedBox(width: 8),
              _glassStat(
                on,
                Icons.task_alt_rounded,
                'Paid',
                _fmt(summary.doneThisMonth),
                caption: 'This month',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _glassStat(
    Color on,
    IconData icon,
    String label,
    String value, {
    String? caption,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: on.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 14, color: on.withValues(alpha: 0.85)),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: on.withValues(alpha: 0.8),
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: TextStyle(
                  color: on,
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            if (caption != null)
              Text(
                caption,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: on.withValues(alpha: 0.7),
                  fontSize: 10,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// =========================================================================
// EMPTY STATE
// =========================================================================
class _EmptyPlanner extends StatelessWidget {
  final VoidCallback onAdd;
  const _EmptyPlanner({required this.onAdd});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget step(IconData icon, String text) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: theme.colorScheme.primary),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
        ],
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 32, 24, 0),
      child: Column(
        children: [
          const Text(
            'Plan your first payment',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 6),
          Text(
            'Write down what you need to pay, and when.',
            textAlign: TextAlign.center,
            style: TextStyle(color: theme.hintColor, fontSize: 13),
          ),
          const SizedBox(height: 20),
          step(Icons.payments_rounded, 'Add the amount and what it is for'),
          step(
            Icons.notifications_active_rounded,
            'Pick a date and get reminded a few days before',
          ),
          step(
            Icons.autorenew_rounded,
            'Make it repeat for bills and subscriptions',
          ),
          step(Icons.task_alt_rounded, 'Tick it off when it is paid'),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add_rounded),
            label: const Text('Plan a payment'),
          ),
        ],
      ),
    );
  }
}

// =========================================================================
// ENTRY TILE
// =========================================================================
class _EntryTile extends StatelessWidget {
  final SavingsEntryModel entry;
  final DateTime now;
  final VoidCallback onToggle;
  final VoidCallback onTap;

  const _EntryTile({
    super.key,
    required this.entry,
    required this.now,
    required this.onToggle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final done = entry.isDone;
    final days = entry.daysUntilDue(now);
    final dueColor = done ? positiveMoneyColor(theme) : _dueColor(theme, days);
    final due = entry.dueDate;

    final String whenText;
    if (done) {
      whenText = entry.doneAt == null
          ? 'Paid'
          : 'Paid ${DateFormat('d MMM').format(entry.doneAt!)}';
    } else if (due == null) {
      whenText = 'No date';
    } else {
      final label = _dueLabel(days!);
      whenText = days.abs() <= 1 ? label : '$label · ${_shortDate.format(due)}';
    }

    return GlassPane(
      borderRadius: BorderRadius.circular(16),
      child: Material(
        color: panelColor(Theme.of(context)),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(6, 10, 16, 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: (done ? theme.dividerColor : dueColor).withValues(
                  alpha: done ? 0.5 : 0.22,
                ),
                width: 1.2,
              ),
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: done ? 'Mark as not done' : 'Mark as done',
                  onPressed: onToggle,
                  icon: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    transitionBuilder: (child, anim) =>
                        ScaleTransition(scale: anim, child: child),
                    child: done
                        ? Icon(
                            Icons.check_circle_rounded,
                            key: const ValueKey('done'),
                            size: 28,
                            color: positiveMoneyColor(theme),
                          )
                        : Icon(
                            Icons.radio_button_unchecked_rounded,
                            key: const ValueKey('open'),
                            size: 28,
                            color: dueColor.withValues(alpha: 0.8),
                          ),
                  ),
                ),
                const SizedBox(width: 2),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                          color: done ? theme.hintColor : null,
                          decoration: done ? TextDecoration.lineThrough : null,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            whenText,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: dueColor,
                            ),
                          ),
                          if (entry.repeat != SavingsRepeat.none)
                            _Badge(
                              icon: Icons.autorenew_rounded,
                              text: entry.repeat.label,
                            ),
                          if (entry.hasReminder && !done)
                            _Badge(
                              icon: Icons.notifications_active_outlined,
                              text:
                                  '${_days(entry.reminderDaysBefore!)} before',
                            ),
                          if (!entry.isSynced)
                            Icon(
                              Icons.cloud_off_rounded,
                              size: 13,
                              color: theme.hintColor,
                            ),
                        ],
                      ),
                      if ((entry.note ?? '').isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          entry.note!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color: theme.hintColor,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _fmt(entry.amount),
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 16,
                    color: done ? theme.hintColor : null,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  final IconData icon;
  final String text;
  const _Badge({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).hintColor;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 3),
        Text(text, style: TextStyle(fontSize: 11, color: color)),
      ],
    );
  }
}

// =========================================================================
// ADD / EDIT SHEET
// =========================================================================
class SavingsEntrySheet extends ConsumerStatefulWidget {
  final String eventId;
  final SavingsEntryModel? entry;
  const SavingsEntrySheet({super.key, required this.eventId, this.entry});

  @override
  ConsumerState<SavingsEntrySheet> createState() => _SavingsEntrySheetState();
}

class _SavingsEntrySheetState extends ConsumerState<SavingsEntrySheet> {
  final _amount = TextEditingController();
  final _title = TextEditingController();
  final _note = TextEditingController();

  DateTime? _due;
  SavingsRepeat _repeat = SavingsRepeat.none;
  bool _remind = false;
  int _reminderDays = 2;
  int _reminderMinute = defaultReminderMinuteOfDay;
  bool _saving = false;
  String? _amountError;
  String? _titleError;

  bool get _isEdit => widget.entry != null;

  @override
  void initState() {
    super.initState();
    final e = widget.entry;
    if (e == null) return;
    _amount.text = _money.format(e.amount);
    _title.text = e.title;
    _note.text = e.note ?? '';
    _due = e.dueDate;
    _repeat = e.repeat;
    _remind = e.hasReminder;
    _reminderDays = e.reminderDaysBefore ?? 2;
    _reminderMinute = e.reminderMinuteOfDay;
  }

  @override
  void dispose() {
    _amount.dispose();
    _title.dispose();
    _note.dispose();
    super.dispose();
  }

  /// When the reminder would go off with the current choices.
  DateTime? get _reminderAt {
    final due = _due;
    if (due == null || !_remind) return null;
    return DateTime(
      due.year,
      due.month,
      due.day - _reminderDays,
      _reminderMinute ~/ 60,
      _reminderMinute % 60,
    );
  }

  Future<void> _pickDate() async {
    final today = dateOnly(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      builder: glassDialogBuilder,
      initialDate: _due ?? today.add(const Duration(days: 7)),
      firstDate: DateTime(today.year - 1),
      lastDate: DateTime(today.year + 10),
      helpText: 'Expected date',
    );
    if (picked == null) return;
    setState(() {
      // First date picked: turn the reminder on, it's what most want.
      if (_due == null && !_isEdit) _remind = true;
      _due = picked;
    });
  }

  Future<void> _pickTime() async {
    final picked = await showTimePicker(
      context: context,
      builder: glassDialogBuilder,
      initialTime: TimeOfDay(
        hour: _reminderMinute ~/ 60,
        minute: _reminderMinute % 60,
      ),
      helpText: 'Remind me at',
    );
    if (picked != null) {
      setState(() => _reminderMinute = picked.hour * 60 + picked.minute);
    }
  }

  Future<void> _customDays() async {
    final controller = TextEditingController(
      text: reminderDayChoices.contains(_reminderDays) ? '' : '$_reminderDays',
    );
    final days = await showAppDialog<int>(
      context: context,
      builder: (ctx) {
        void submit() {
          final n = int.tryParse(controller.text.trim());
          if (n != null && n >= 1 && n <= 365) Navigator.pop(ctx, n);
        }

        return AlertDialog(
          title: const Text('Remind me before'),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(3),
            ],
            onSubmitted: (_) => submit(),
            decoration: InputDecoration(
              suffixText: 'days before',
              helperText: 'From 1 to 365',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(onPressed: submit, child: const Text('Set')),
          ],
        );
      },
    );
    controller.dispose();
    if (days != null) setState(() => _reminderDays = days);
  }

  Future<void> _save() async {
    final amount = parseAmount(_amount.text);
    final title = _title.text.trim();
    setState(() {
      _amountError = amount == null || amount <= 0
          ? 'Enter an amount above 0'
          : null;
      _titleError = title.isEmpty ? "Say what it's for" : null;
    });
    if (_amountError != null || _titleError != null) return;

    final uid = ref.read(authControllerProvider).value?.uid;
    if (uid == null) return;
    final navigator = Navigator.of(context);
    final notifier = ref.read(savingsEntriesProvider(widget.eventId).notifier);
    setState(() => _saving = true);

    final note = _note.text.trim();
    final hasDate = _due != null;
    final remind = hasDate && _remind;
    final repeat = hasDate ? _repeat : SavingsRepeat.none;

    final existing = widget.entry;
    if (existing == null) {
      await notifier.add(
        SavingsEntryModel(
          id: const Uuid().v4(),
          eventId: widget.eventId,
          createdById: uid,
          title: title,
          amount: amount!,
          note: note.isEmpty ? null : note,
          dueDate: _due,
          reminderDaysBefore: remind ? _reminderDays : null,
          reminderMinuteOfDay: _reminderMinute,
          repeat: repeat,
          createdAt: DateTime.now(),
          isSynced: false,
        ),
      );
    } else {
      await notifier.edit(
        existing.copyWith(
          title: title,
          amount: amount,
          note: note.isEmpty ? null : note,
          clearNote: note.isEmpty,
          dueDate: _due,
          clearDueDate: !hasDate,
          reminderDaysBefore: remind ? _reminderDays : null,
          clearReminder: !remind,
          reminderMinuteOfDay: _reminderMinute,
          repeat: repeat,
        ),
      );
    }
    navigator.pop();
    AppToast.success(_isEdit ? 'Saved' : 'Added to your plan');
  }

  Future<void> _delete() async {
    final entry = widget.entry!;
    final navigator = Navigator.of(context);
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete payment?'),
        content: Text(
          "'${entry.title}' and its reminder will be removed. "
          "This can't be undone.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref
        .read(savingsEntriesProvider(widget.eventId).notifier)
        .remove(entry.id);
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final hasDate = _due != null;
    final remindAt = _reminderAt;
    final reminderPassed =
        remindAt != null && !remindAt.isAfter(DateTime.now());
    final customDays = !reminderDayChoices.contains(_reminderDays);
    OutlineInputBorder border() =>
        OutlineInputBorder(borderRadius: BorderRadius.circular(12));

    Widget label(String text) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          letterSpacing: 1.2,
          fontWeight: FontWeight.w800,
          color: theme.hintColor,
        ),
      ),
    );

    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    _isEdit ? 'Edit payment' : 'Plan a payment',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                if (_isEdit)
                  IconButton(
                    tooltip: 'Delete',
                    onPressed: _saving ? null : _delete,
                    icon: Icon(Icons.delete_outline_rounded, color: cs.error),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _amount,
              autofocus: !_isEdit,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
              onChanged: (_) {
                if (_amountError != null) setState(() => _amountError = null);
              },
              decoration: InputDecoration(
                labelText: 'Amount',
                hintText: '0',
                errorText: _amountError,
                prefixIcon: const Icon(Icons.payments_rounded),
                border: border(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _title,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) {
                if (_titleError != null) setState(() => _titleError = null);
              },
              decoration: InputDecoration(
                labelText: "What's it for?",
                hintText: 'e.g. Claude subscription, Rent',
                errorText: _titleError,
                prefixIcon: const Icon(Icons.label_outline_rounded),
                border: border(),
              ),
            ),
            const SizedBox(height: 20),
            label('EXPECTED DATE'),
            Material(
              color: hasDate
                  ? cs.primary.withValues(alpha: 0.08)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: _pickDate,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                  constraints: const BoxConstraints(minHeight: 56),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: hasDate
                          ? cs.primary.withValues(alpha: 0.5)
                          : cs.outline.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.calendar_month_rounded,
                        color: hasDate ? cs.primary : theme.hintColor,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          hasDate
                              ? _longDate.format(_due!)
                              : 'Add a date (optional)',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: hasDate ? FontWeight.w700 : null,
                            color: hasDate ? null : theme.hintColor,
                          ),
                        ),
                      ),
                      if (hasDate)
                        IconButton(
                          tooltip: 'Remove date',
                          onPressed: () => setState(() => _due = null),
                          icon: Icon(
                            Icons.close_rounded,
                            color: theme.hintColor,
                          ),
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: Icon(
                            Icons.chevron_right_rounded,
                            color: theme.hintColor,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            if (!hasDate)
              Padding(
                padding: const EdgeInsets.only(top: 8, left: 4),
                child: Text(
                  'Add a date to make it repeat or get a reminder.',
                  style: TextStyle(fontSize: 12, color: theme.hintColor),
                ),
              ),
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              alignment: Alignment.topCenter,
              child: !hasDate
                  ? const SizedBox(width: double.infinity)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 20),
                        label('REPEAT'),
                        ChipTheme(
                          data: themedChips(theme),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final r in SavingsRepeat.values)
                                ChoiceChip(
                                  label: Text(r.label),
                                  selected: _repeat == r,
                                  onSelected: (_) =>
                                      setState(() => _repeat = r),
                                ),
                            ],
                          ),
                        ),
                        if (_repeat != SavingsRepeat.none)
                          Padding(
                            padding: const EdgeInsets.only(top: 8, left: 4),
                            child: Text(
                              'When you mark it done, the next one is planned '
                              'for ${_longDate.format(nextDueAfter(_due!, _repeat)!)}.',
                              style: TextStyle(
                                fontSize: 12,
                                color: theme.hintColor,
                              ),
                            ),
                          ),
                        const SizedBox(height: 12),
                        _reminderCard(
                          theme,
                          remindAt: remindAt,
                          reminderPassed: reminderPassed,
                          customDays: customDays,
                        ),
                      ],
                    ),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: _note,
              textCapitalization: TextCapitalization.sentences,
              maxLines: 2,
              minLines: 1,
              decoration: InputDecoration(
                labelText: 'Note (optional)',
                prefixIcon: const Icon(Icons.notes_rounded),
                border: border(),
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      )
                    : Text(
                        _isEdit ? 'Save changes' : 'Add to plan',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _reminderCard(
    ThemeData theme, {
    required DateTime? remindAt,
    required bool reminderPassed,
    required bool customDays,
  }) {
    final cs = theme.colorScheme;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: _remind
            ? cs.primary.withValues(alpha: 0.06)
            : Colors.transparent,
        border: Border.all(
          color: _remind
              ? cs.primary.withValues(alpha: 0.35)
              : cs.outline.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            value: _remind,
            onChanged: (v) => setState(() => _remind = v),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            secondary: Icon(
              _remind
                  ? Icons.notifications_active_rounded
                  : Icons.notifications_off_outlined,
              color: _remind ? cs.primary : theme.hintColor,
            ),
            title: const Text(
              'Remind me',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              _remind
                  ? '${_days(_reminderDays)} before, at ${_timeOfDay(_reminderMinute)}'
                  : 'A notification on this phone',
              style: const TextStyle(fontSize: 12),
            ),
          ),
          if (_remind)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ChipTheme(
                    data: themedChips(theme),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final d in reminderDayChoices)
                          ChoiceChip(
                            label: Text('${_days(d)} before'),
                            selected: _reminderDays == d,
                            onSelected: (_) =>
                                setState(() => _reminderDays = d),
                          ),
                        ChoiceChip(
                          avatar: customDays
                              ? null
                              : const Icon(Icons.edit_rounded, size: 16),
                          label: Text(
                            customDays
                                ? '${_days(_reminderDays)} before'
                                : 'Custom',
                          ),
                          selected: customDays,
                          onSelected: (_) => _customDays(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    onPressed: _pickTime,
                    style: OutlinedButton.styleFrom(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.schedule_rounded, size: 18),
                    label: Text('At ${_timeOfDay(_reminderMinute)}'),
                  ),
                  if (remindAt != null) ...[
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          reminderPassed
                              ? Icons.info_outline_rounded
                              : Icons.event_available_rounded,
                          size: 16,
                          color: reminderPassed
                              ? cs.tertiary
                              : positiveMoneyColor(theme),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            reminderPassed
                                ? 'That time has already passed, so no '
                                      'reminder will go off. Pick fewer days.'
                                : "We'll remind you on "
                                      '${_shortDate.format(remindAt)} at '
                                      '${_timeOfDay(_reminderMinute)}.',
                            style: TextStyle(
                              fontSize: 12,
                              color: reminderPassed
                                  ? cs.tertiary
                                  : theme.hintColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}
