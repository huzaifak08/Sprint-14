import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/helpers/theme_widgets.dart';
import 'package:digital_munshi/models/project_model.dart';
import 'package:digital_munshi/models/project_releases.dart';
import 'package:digital_munshi/models/project_stage.dart';
import 'package:digital_munshi/providers/project_provider/project_provider.dart';
import 'package:digital_munshi/views/projects_views/components/project_widgets.dart';

/// The closed testing releases: which are done and when the next is planned.
/// Tap one to record, correct or undo it. Not in the Windows app.
class ReleasesSection extends ConsumerWidget {
  final ProjectModel project;
  const ReleasesSection({super.key, required this.project});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final releases = project.releases;

    return Column(
      children: [
        ProjectSectionLabel(
          "Releases",
          trailing: Text(
            "${releases.used} of $maxTestingReleases used",
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: cs.outline,
            ),
          ),
        ),
        ProjectCardShell(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              for (var n = 1; n <= maxTestingReleases; n++)
                _ReleaseTile(
                  project: project,
                  number: n,
                  onTap: () => _onTap(context, ref, n),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _onTap(BuildContext context, WidgetRef ref, int number) async {
    final releases = project.releases;
    final notifier = ref.read(projectProvider.notifier);
    final name = "${releaseOrdinal(number)} release";

    if (releases.isDone(number)) {
      final choice = await _choose(context, name, {
        'edit': (Icons.edit_rounded, "Correct it"),
        if (number == releases.used)
          'undo': (Icons.undo_rounded, "Not uploaded yet"),
      });
      if (choice == 'undo') {
        await notifier.undoLastRelease(project.id);
        return;
      }
      if (choice != 'edit' || !context.mounted) return;
    } else if (number != releases.next) {
      AppToast.info(ReleaseError.order.message);
      return;
    } else if (number == 2 && _mustChooseDay(project)) {
      final choice = await _choose(context, name, {
        'record': (Icons.check_circle_outline_rounded, "Record as uploaded"),
        'plan': (Icons.event_outlined, "Choose the day to upload it"),
      });
      if (choice == null || !context.mounted) return;
      if (choice == 'plan') {
        await askSecondReleaseDay(context, ref, project);
        return;
      }
    }

    final release = await showAppDialog<TestingRelease>(
      context: context,
      builder: (_) => _ReleaseDialog(project: project, number: number),
    );
    if (release == null) return;
    try {
      if (releases.isDone(number)) {
        await notifier.correctRelease(project.id, release);
      } else {
        await notifier.recordRelease(project.id, release);
      }
      AppToast.success("$name saved");
    } on ReleaseError catch (e) {
      AppToast.error(e.message);
    }
  }

  Future<String?> _choose(
    BuildContext context,
    String title,
    Map<String, (IconData, String)> choices,
  ) => showAppSheet<String>(
    context: context,
    showDragHandle: true,
    backgroundColor: sheetColor(Theme.of(context)),
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
            ),
          ),
          for (final MapEntry(key: id, value: (icon, label)) in choices.entries)
            ListTile(
              leading: Icon(icon),
              title: Text(label),
              onTap: () => Navigator.pop(sheetContext, id),
            ),
        ],
      ),
    ),
  );
}

/// Testing is on, but the 2nd release has no day and none can be worked out.
bool _mustChooseDay(ProjectModel p) =>
    p.currentStage == ProjectStage.closedTesting &&
    !p.releases.isDone(2) &&
    p.secondReleaseDay == null &&
    (p.testingDay() ?? 0) <= closedTestingDays;

/// Asks for the 2nd release's day when testing is too far along to plan it
/// (from day 11). Does nothing when a day is known.
Future<void> askSecondReleaseDay(
  BuildContext context,
  WidgetRef ref,
  ProjectModel project,
) async {
  if (!_mustChooseDay(project)) return;
  final today = project.testingDay()!;
  final date = DateFormat('EEE d MMM');
  final day = await showAppDialog<int>(
    context: context,
    builder: (dialogContext) => SimpleDialog(
      title: const Text("When will you upload the 2nd release?"),
      children: [
        for (var d = today < 1 ? 1 : today; d <= closedTestingDays; d++)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, d),
            child: Text(
              "Day $d · ${date.format(project.dateOfTestingDay(d)!)}"
              "${d == today ? ' (today)' : ''}",
            ),
          ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text("Decide later"),
        ),
      ],
    ),
  );
  if (day == null) return;
  await ref.read(projectProvider.notifier).setSecondReleaseDay(project.id, day);
}

class _ReleaseTile extends StatelessWidget {
  final ProjectModel project;
  final int number;
  final VoidCallback onTap;
  const _ReleaseTile({
    required this.project,
    required this.number,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final done = project.releases.isDone(number);
    final isNext = number == project.releases.next;
    return ListTile(
      dense: true,
      leading: Icon(
        done ? Icons.check_circle_rounded : Icons.upload_rounded,
        color: done
            ? positiveMoneyColor(Theme.of(context))
            : isNext
            ? cs.primary
            : cs.outline,
        size: 22,
      ),
      title: Text(
        "${releaseOrdinal(number)} release",
        style: TextStyle(
          fontWeight: isNext ? FontWeight.w900 : FontWeight.w600,
          color: done || isNext ? cs.onSurface : cs.outline,
        ),
      ),
      subtitle: Text(
        _status(),
        style: TextStyle(fontSize: 11, color: cs.outline),
      ),
      trailing: Icon(
        done ? Icons.edit_outlined : Icons.add_task_rounded,
        size: 18,
        color: cs.outline,
      ),
      onTap: onTap,
    );
  }

  String _status() {
    final date = DateFormat('EEE, d MMM yyyy');
    if (project.releases.isDone(number)) {
      final release = project.releases.done[number - 1];
      final day = project.testingDayOn(release.date);
      return [
        day == null || day < 1 ? "Done" : "Done, day $day",
        date.format(release.date),
        if (release.version.isNotEmpty) release.version,
      ].join(" · ");
    }
    if (project.currentStage != ProjectStage.closedTesting) {
      return number == 1 ? "Not recorded" : "Not uploaded";
    }
    if (number == 1) return "Tap to record it";
    final day = project.plannedReleaseDay(number);
    if (day == null) return "Tap to choose the day";
    return "Planned for day $day · "
        "${date.format(project.dateOfTestingDay(day)!)}";
  }
}

/// Date and version of one release.
class _ReleaseDialog extends StatefulWidget {
  final ProjectModel project;
  final int number;
  const _ReleaseDialog({required this.project, required this.number});

  @override
  State<_ReleaseDialog> createState() => _ReleaseDialogState();
}

class _ReleaseDialogState extends State<_ReleaseDialog> {
  late final TestingRelease? _recorded =
      widget.project.releases.isDone(widget.number)
      ? widget.project.releases.done[widget.number - 1]
      : null;
  late DateTime _date =
      _recorded?.date ??
      (widget.number == 1 ? widget.project.testingStart : null) ??
      ProjectModel.dateOnly(DateTime.now());
  late final _name = TextEditingController(text: _recorded?.versionName);
  late final _code = TextEditingController(
    text: _recorded?.versionCode?.toString(),
  );

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      builder: glassDialogBuilder,
      initialDate: _date.isAfter(now) ? now : _date,
      firstDate: DateTime(2000),
      lastDate: now,
    );
    if (picked != null && mounted) setState(() => _date = picked);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text("${releaseOrdinal(widget.number)} release"),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text("Uploaded on"),
            subtitle: Text(DateFormat('EEE, d MMM yyyy').format(_date)),
            trailing: const Icon(Icons.edit_calendar_outlined, size: 18),
            onTap: _pickDate,
          ),
          TextField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: "Version name (optional)",
              hintText: "e.g. 1.0.2",
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _code,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(10),
            ],
            decoration: const InputDecoration(
              labelText: "Version code (optional)",
              hintText: "e.g. 3",
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text("CANCEL"),
      ),
      TextButton(
        onPressed: () => Navigator.pop(
          context,
          TestingRelease(
            number: widget.number,
            date: _date,
            versionName: _name.text.trim(),
            versionCode: int.tryParse(_code.text.trim()),
          ),
        ),
        child: const Text("SAVE"),
      ),
    ],
  );
}
