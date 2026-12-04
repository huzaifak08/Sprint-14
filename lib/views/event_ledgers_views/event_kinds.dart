import 'package:flutter/material.dart';
import 'package:digital_munshi/models/event_ledger_model.dart';

/// How each event kind is named and shown. One place, so the create sheet,
/// the list and the screens always say the same thing.
class EventKindInfo {
  final String id;
  final String label;
  final String tagline;
  final IconData icon;

  /// Labels offered when creating (a custom one can always be typed).
  final List<String> labels;

  /// Example title shown in the create sheet.
  final String titleHint;

  const EventKindInfo({
    required this.id,
    required this.label,
    required this.tagline,
    required this.icon,
    required this.labels,
    required this.titleHint,
  });

  /// Accent for this kind: the app's primary colour for Split Expenses,
  /// its warm tertiary colour for Savings Planner.
  Color accent(ThemeData theme) => id == EventKind.savings
      ? theme.colorScheme.tertiary
      : theme.colorScheme.primary;

  static const split = EventKindInfo(
    id: EventKind.split,
    label: 'Split Expenses',
    tagline: 'Share costs with people and settle up',
    icon: Icons.groups_rounded,
    labels: ['Hostel', 'Trip', 'Function'],
    titleHint: 'e.g. Room 302, Swat Trip 2026',
  );

  static const savings = EventKindInfo(
    id: EventKind.savings,
    label: 'Savings Planner',
    tagline: 'Plan what you need to pay and get reminded',
    icon: Icons.savings_rounded,
    labels: ['Bills', 'Subscriptions', 'Goals'],
    titleHint: 'e.g. Monthly bills, New phone',
  );

  static const all = [split, savings];

  static EventKindInfo of(String kind) =>
      kind == EventKind.savings ? savings : split;
}

/// Icon for an event's label (Hostel, Trip, Bills...), falling back to its
/// kind's icon for custom labels.
IconData eventLabelIcon(EventLedgerModel ledger) {
  switch (ledger.type.toLowerCase()) {
    case 'hostel':
      return Icons.hotel_rounded;
    case 'trip':
      return Icons.terrain_rounded;
    case 'function':
      return Icons.celebration_rounded;
    case 'bills':
      return Icons.receipt_long_rounded;
    case 'subscriptions':
      return Icons.autorenew_rounded;
    case 'goals':
      return Icons.flag_rounded;
    default:
      return ledger.isSavings
          ? Icons.savings_rounded
          : Icons.folder_special_rounded;
  }
}

/// Small rounded pill naming an event's kind, e.g. on list cards.
class EventKindPill extends StatelessWidget {
  final String kind;
  const EventKindPill({super.key, required this.kind});

  @override
  Widget build(BuildContext context) {
    final info = EventKindInfo.of(kind);
    final color = info.accent(Theme.of(context));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: ShapeDecoration(
        shape: const StadiumBorder(),
        color: color.withValues(alpha: 0.12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(info.icon, size: 11, color: color),
          const SizedBox(width: 4),
          Text(
            info.label.toUpperCase(),
            style: TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.6,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
