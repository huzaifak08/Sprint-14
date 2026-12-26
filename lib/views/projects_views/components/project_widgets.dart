import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/theme_widgets.dart';
import 'package:digital_munshi/models/project_model.dart';
import 'package:digital_munshi/models/project_stage.dart';

/// Copies [text] and confirms with a toast.
Future<void> copyToClipboard(String text, String label) async {
  await Clipboard.setData(ClipboardData(text: text));
  AppToast.success("$label copied");
}

/// Uppercase, letter-spaced section label used across the project screens.
class ProjectSectionLabel extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const ProjectSectionLabel(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 20, 4, 10),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text.toUpperCase(),
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.5,
                color: theme.colorScheme.outline,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// Bordered surface card that groups related rows.
///
/// A [Material] (not a decorated Container) so ListTiles and InkWells
/// inside it draw their background and ripple on the card itself.
class ProjectCardShell extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  const ProjectCardShell({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GlassPane(
      borderRadius: BorderRadius.circular(18),
      child: Material(
        color: panelColor(Theme.of(context)),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.5)),
        ),
        child: Padding(padding: padding, child: child),
      ),
    );
  }
}

/// Paid / unpaid pill.
class PaymentChip extends StatelessWidget {
  final PaymentStatus status;
  final bool onPrimary;
  const PaymentChip({super.key, required this.status, this.onPrimary = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final paid = status == PaymentStatus.paid;
    final color = onPrimary
        ? theme.colorScheme.onPrimary
        : (paid ? positiveMoneyColor(theme) : negativeMoneyColor(theme));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: onPrimary ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            paid ? Icons.verified_rounded : Icons.schedule_rounded,
            size: 12,
            color: color,
          ),
          const SizedBox(width: 4),
          Text(
            paid ? "PAID" : "UNPAID",
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w900,
              letterSpacing: 1,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Rounded avatar with the app's initial.
class ProjectAvatar extends StatelessWidget {
  final String appName;
  final double size;
  final bool onPrimary;
  const ProjectAvatar({
    super.key,
    required this.appName,
    this.size = 48,
    this.onPrimary = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final name = appName.trim();
    final fg = onPrimary ? cs.onPrimary : cs.primary;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: fg.withValues(alpha: onPrimary ? 0.18 : 0.1),
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: Text(
        name.isEmpty ? "?" : name[0].toUpperCase(),
        style: TextStyle(
          color: fg,
          fontSize: size * 0.42,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

/// Label + value row with optional masking and a copy button.
class ProjectInfoRow extends StatefulWidget {
  final IconData icon;
  final String label;
  final String value;
  final bool secret;
  final bool copyable;

  const ProjectInfoRow({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.secret = false,
    this.copyable = false,
  });

  @override
  State<ProjectInfoRow> createState() => _ProjectInfoRowState();
}

class _ProjectInfoRowState extends State<ProjectInfoRow> {
  late bool _hidden = widget.secret;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final empty = widget.value.isEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(widget.icon, size: 18, color: cs.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.label,
                  style: TextStyle(fontSize: 11, color: cs.outline),
                ),
                const SizedBox(height: 2),
                Text(
                  empty ? "Not set" : (_hidden ? "••••••••" : widget.value),
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: empty ? cs.outline : cs.onSurface,
                    letterSpacing: _hidden && !empty ? 2 : null,
                  ),
                ),
              ],
            ),
          ),
          if (widget.secret && !empty)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: _hidden ? "Show" : "Hide",
              icon: Icon(
                _hidden
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 18,
              ),
              onPressed: () => setState(() => _hidden = !_hidden),
            ),
          if (widget.copyable && !empty)
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: "Copy",
              icon: const Icon(Icons.copy_rounded, size: 18),
              onPressed: () => copyToClipboard(widget.value, widget.label),
            ),
        ],
      ),
    );
  }
}

/// "PKR 45,000".
String formatPkr(int amount) =>
    "PKR ${NumberFormat.decimalPattern('en_US').format(amount)}";

/// Icon of each project stage.
IconData stageIcon(ProjectStage stage) => switch (stage) {
  ProjectStage.accountCreated => Icons.person_add_alt_1_rounded,
  ProjectStage.appSubmitted => Icons.upload_rounded,
  ProjectStage.closedTesting => Icons.science_outlined,
  ProjectStage.productionApplied => Icons.send_rounded,
  ProjectStage.productionGranted => Icons.verified_outlined,
  ProjectStage.released => Icons.rocket_launch_rounded,
  ProjectStage.iarcReceived => Icons.workspace_premium_outlined,
};

/// What the card and header say about where a project stands, e.g.
/// "Closed testing · day 5 of 14" or "Released · day 3, waiting for IARC".
String stageStatus(ProjectModel p, {DateTime? now}) {
  final stage = p.currentStage;
  switch (stage) {
    case ProjectStage.closedTesting:
      final day = p.testingDay(now: now)!;
      return day > closedTestingDays
          ? "Closed testing · day $day, apply for production"
          : "Closed testing · day $day of $closedTestingDays";
    case ProjectStage.released:
      final days = p.daysWaitingForIarc(now: now) ?? 0;
      return "Released · ${_days(days)}, waiting for IARC";
    case ProjectStage.iarcReceived:
      return "Done · IARC on ${DateFormat('d MMM yyyy').format(p.finishedAt!)}";
    default:
      return "${stage.label} · ${_days(p.daysInStage(now: now))}";
  }
}

String _days(int days) => days == 0
    ? "today"
    : "$days ${days == 1 ? 'day' : 'days'}";

/// Live hint under a "today's testing day" field: when the test started
/// and which day is day 14.
class TestingDayPreview extends StatelessWidget {
  final TextEditingController controller;
  const TestingDayPreview({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final day = int.tryParse(value.text.trim());
        final String text;
        if (day == null || day < 1) {
          text = "Leave empty until closed testing starts";
        } else {
          final today = ProjectModel.dateOnly(DateTime.now());
          final start = today.subtract(Duration(days: day - 1));
          final last = start.add(const Duration(days: closedTestingDays - 1));
          final f = DateFormat('EEE d MMM');
          text = "Started ${f.format(start)} · day $closedTestingDays is "
              "${f.format(last)}";
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
          child: Row(
            children: [
              Icon(Icons.info_outline_rounded, size: 14, color: cs.outline),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(fontSize: 11, color: cs.outline),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
