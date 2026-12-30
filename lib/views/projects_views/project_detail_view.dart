import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/helpers/app_platform.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/helpers/theme_widgets.dart';
import 'package:digital_munshi/models/project_stage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/project_model.dart';
import 'package:digital_munshi/providers/project_provider/project_provider.dart';
import 'package:digital_munshi/views/projects_views/components/project_widgets.dart';
import 'package:digital_munshi/views/projects_views/components/releases_section.dart';
import 'package:digital_munshi/views/projects_views/components/share_project_sheet.dart';
import 'package:digital_munshi/views/projects_views/project_form_view.dart';

/// Read view of one project. Follows live updates, so edits made in the
/// form show here as soon as they're saved.
class ProjectDetailView extends ConsumerWidget {
  final ProjectModel project;
  const ProjectDetailView({super.key, required this.project});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live =
        ref
            .watch(projectProvider)
            .value
            ?.where((p) => p.id == project.id)
            .firstOrNull ??
        project;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          live.appName.toUpperCase(),
          style: const TextStyle(
            fontWeight: FontWeight.w900,
            fontSize: 14,
            letterSpacing: 2,
          ),
        ),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: "Download or share PDF",
            icon: const Icon(Icons.picture_as_pdf_outlined),
            onPressed: () => showShareProjectSheet(context, live),
          ),
          IconButton(
            tooltip: "Edit",
            icon: const Icon(Icons.edit_rounded),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => ProjectFormView(project: live)),
            ),
          ),
          IconButton(
            tooltip: "Delete",
            icon: Icon(
              Icons.delete_outline_rounded,
              color: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => _confirmDelete(context, ref, live),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
        children: [
          _HeroHeader(project: live),
          const ProjectSectionLabel("Stages"),
          _StagesCard(project: live),
          _NextStepButton(project: live),
          if (showsReleases) ReleasesSection(project: live),
          const ProjectSectionLabel("Client account"),
          ProjectCardShell(
            child: Column(
              children: [
                ProjectInfoRow(
                  icon: Icons.person_rounded,
                  label: "Owner",
                  value: live.owner,
                ),
                ProjectInfoRow(
                  icon: Icons.inventory_2_outlined,
                  label: "Package name",
                  value: live.packageName,
                  copyable: true,
                ),
                ProjectInfoRow(
                  icon: Icons.alternate_email_rounded,
                  label: "Email",
                  value: live.email,
                  copyable: true,
                ),
                ProjectInfoRow(
                  icon: Icons.lock_rounded,
                  label: "Password",
                  value: live.password,
                  secret: true,
                  copyable: true,
                ),
                ProjectInfoRow(
                  icon: Icons.key_rounded,
                  label: "Keystore password",
                  value: live.keystorePassword,
                  secret: true,
                  copyable: true,
                ),
              ],
            ),
          ),
          _BackupCodesSection(codes: live.backupCodes),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    ProjectModel project,
  ) async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete project?"),
        content: Text(
          "\"${project.appName}\" and all its details will be permanently removed.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("CANCEL"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              "DELETE",
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    // Not awaited: offline, the delete applies locally right away and only
    // completes once uploaded. A rejection still surfaces as a toast.
    ref
        .read(projectProvider.notifier)
        .deleteProject(project.id)
        .catchError(
          (Object e) => AppToast.error("Couldn't delete ${project.appName}."),
        );
    Navigator.pop(context);
    AppToast.success("${project.appName} deleted");
  }
}

class _HeroHeader extends StatelessWidget {
  final ProjectModel project;
  const _HeroHeader({required this.project});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final onPrimary = cs.onPrimary;

    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [cs.primary, cs.primary.withValues(alpha: 0.78)],
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: cs.primary.withValues(alpha: 0.3),
            blurRadius: 15,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Hero(
                tag: 'project_avatar_${project.id}',
                child: ProjectAvatar(
                  appName: project.appName,
                  size: 56,
                  onPrimary: true,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      project.appName,
                      style: TextStyle(
                        color: onPrimary,
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      project.owner,
                      style: TextStyle(
                        color: onPrimary.withValues(alpha: 0.75),
                        fontSize: 13,
                      ),
                    ),
                    if (project.amountPkr case final amount?) ...[
                      const SizedBox(height: 6),
                      Text(
                        formatPkr(amount),
                        style: TextStyle(
                          color: onPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              PaymentChip(status: project.paymentStatus, onPrimary: true),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Icon(stageIcon(project.currentStage), size: 16, color: onPrimary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  stageStatus(project),
                  style: TextStyle(
                    color: onPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Every stage with the date it was reached; tap one to change it.
class _StagesCard extends ConsumerWidget {
  final ProjectModel project;
  const _StagesCard({required this.project});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cs = Theme.of(context).colorScheme;
    final date = DateFormat('EEE, d MMM yyyy');
    final current = project.currentStage;
    final stages = ProjectStage.values;

    return ProjectCardShell(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          for (final stage in stages)
            Builder(
              builder: (context) {
                final at = project.dateOf(stage);
                final isCurrent = stage == current;
                // Days spent in a finished stage: until the next reached one.
                final nextAt = stages
                    .skip(stage.index + 1)
                    .map(project.dateOf)
                    .whereType<DateTime>()
                    .firstOrNull;
                final color = at == null
                    ? cs.outline
                    : isCurrent
                    ? cs.primary
                    : positiveMoneyColor(Theme.of(context));
                return ListTile(
                  dense: true,
                  leading: Icon(
                    at == null ? stageIcon(stage) : Icons.check_circle_rounded,
                    color: color,
                    size: 22,
                  ),
                  title: Text(
                    stage.label,
                    style: TextStyle(
                      fontWeight: isCurrent ? FontWeight.w900 : FontWeight.w600,
                      color: at == null ? cs.outline : cs.onSurface,
                    ),
                  ),
                  subtitle: Text(
                    _subtitle(stage, at, nextAt, date),
                    style: TextStyle(fontSize: 11, color: cs.outline),
                  ),
                  trailing: Icon(
                    Icons.edit_calendar_outlined,
                    size: 18,
                    color: cs.outline,
                  ),
                  onTap: () => editProjectStage(context, ref, project, stage),
                );
              },
            ),
        ],
      ),
    );
  }

  String _subtitle(
    ProjectStage stage,
    DateTime? at,
    DateTime? nextAt,
    DateFormat date,
  ) {
    if (at == null) {
      return switch (stage) {
        ProjectStage.closedTesting => "Tap to enter today's testing day",
        ProjectStage.productionGranted => "Claude marks it from Google's email",
        ProjectStage.iarcReceived => "Claude marks it from IARC's email",
        _ => "Not yet",
      };
    }
    final parts = <String>[date.format(at)];
    if (stage == ProjectStage.closedTesting) {
      final last = project.testingLastDay!;
      parts.add("day $closedTestingDays: ${DateFormat('d MMM').format(last)}");
    }
    final days = ProjectModel.daysBetween(at, nextAt ?? DateTime.now());
    if (stage != ProjectStage.iarcReceived) {
      parts.add(
        nextAt == null
            ? (days == 0 ? 'today' : '$days ${days == 1 ? 'day' : 'days'} so far')
            : "$days ${days == 1 ? 'day' : 'days'}",
      );
    }
    return parts.join(" · ");
  }
}

/// One tap for the next step, e.g. "Mark production applied (today)".
class _NextStepButton extends ConsumerWidget {
  final ProjectModel project;
  const _NextStepButton({required this.project});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final next = project.currentStage.next;
    if (next == null) return const SizedBox.shrink();
    final label = next == ProjectStage.closedTesting
        ? "ENTER TESTING DAY"
        : "MARK ${next.label.toUpperCase()} TODAY";
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        icon: Icon(stageIcon(next), size: 18),
        label: Text(
          label,
          style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 1),
        ),
        onPressed: () {
          if (next == ProjectStage.closedTesting) {
            editProjectStage(context, ref, project, next);
          } else {
            ref.read(projectProvider.notifier).markReached(project.id, next);
            AppToast.success("${next.label}: today");
          }
        },
      ),
    );
  }
}

/// Changes when [stage] was reached: the testing day for closed testing,
/// otherwise today, a picked date, or not reached.
Future<void> editProjectStage(
  BuildContext context,
  WidgetRef ref,
  ProjectModel project,
  ProjectStage stage,
) async {
  final notifier = ref.read(projectProvider.notifier);
  if (stage == ProjectStage.closedTesting) {
    final day = await _askTestingDay(context, project);
    if (day == null) return;
    await notifier.setTestingDay(project.id, day == 0 ? null : day);
    if (!showsReleases || !context.mounted) return;
    final saved = ref
        .read(projectProvider)
        .value
        ?.where((p) => p.id == project.id)
        .firstOrNull;
    if (saved != null) await askSecondReleaseDay(context, ref, saved);
    return;
  }

  final at = project.dateOf(stage);
  final choice = await showAppSheet<String>(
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
              stage.label,
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
            ),
          ),
          if (stage != ProjectStage.accountCreated)
            ListTile(
              leading: const Icon(Icons.today_rounded),
              title: const Text("Reached today"),
              onTap: () => Navigator.pop(sheetContext, 'today'),
            ),
          ListTile(
            leading: const Icon(Icons.edit_calendar_outlined),
            title: const Text("Pick the date"),
            onTap: () => Navigator.pop(sheetContext, 'pick'),
          ),
          if (at != null && stage != ProjectStage.accountCreated)
            ListTile(
              leading: Icon(
                Icons.undo_rounded,
                color: Theme.of(sheetContext).colorScheme.error,
              ),
              title: const Text("Not reached yet"),
              onTap: () => Navigator.pop(sheetContext, 'clear'),
            ),
        ],
      ),
    ),
  );
  if (choice == null || !context.mounted) return;

  switch (choice) {
    case 'today':
      await notifier.setStageDate(project.id, stage, DateTime.now());
    case 'clear':
      await notifier.setStageDate(project.id, stage, null);
    case 'pick':
      final picked = await showDatePicker(
        context: context,
        builder: glassDialogBuilder,
        initialDate: at ?? DateTime.now(),
        firstDate: DateTime(2000),
        lastDate: DateTime.now().add(const Duration(days: 1)),
      );
      if (picked == null) return;
      await notifier.setStageDate(project.id, stage, picked);
  }
}

/// Today's testing day: a number, 0 to remove the test, null to cancel.
Future<int?> _askTestingDay(BuildContext context, ProjectModel project) {
  final controller = TextEditingController(
    text: project.testingDay()?.toString(),
  );
  return showAppDialog<int>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text("Closed testing"),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(3),
            ],
            decoration: const InputDecoration(
              labelText: "Today is testing day",
              hintText: "e.g. 5",
            ),
          ),
          const SizedBox(height: 10),
          TestingDayPreview(controller: controller),
        ],
      ),
      actions: [
        if (project.testingStart != null)
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 0),
            child: const Text("REMOVE"),
          ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text("CANCEL"),
        ),
        TextButton(
          onPressed: () {
            final day = int.tryParse(controller.text.trim());
            if (day == null || day < 1) return;
            Navigator.pop(dialogContext, day);
          },
          child: const Text("SAVE"),
        ),
      ],
    ),
  );
}

class _BackupCodesSection extends StatefulWidget {
  final List<String> codes;
  const _BackupCodesSection({required this.codes});

  @override
  State<_BackupCodesSection> createState() => _BackupCodesSectionState();
}

class _BackupCodesSectionState extends State<_BackupCodesSection> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final codes = widget.codes;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ProjectSectionLabel(
          "Backup codes (${codes.length})",
          trailing: codes.isEmpty
              ? null
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: _hidden ? "Show codes" : "Hide codes",
                      icon: Icon(
                        _hidden
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 18,
                      ),
                      onPressed: () => setState(() => _hidden = !_hidden),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: "Copy all",
                      icon: const Icon(Icons.copy_all_rounded, size: 18),
                      onPressed: () =>
                          copyToClipboard(codes.join('\n'), "Backup codes"),
                    ),
                  ],
                ),
        ),
        ProjectCardShell(
          padding: const EdgeInsets.all(14),
          child: codes.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    "No backup codes saved",
                    style: TextStyle(color: cs.outline),
                  ),
                )
              : Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final code in codes)
                      Material(
                        color: cs.primary.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => copyToClipboard(code, "Code"),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            child: Text(
                              _hidden ? "••••••••" : code,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.2,
                                color: cs.primary,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}
