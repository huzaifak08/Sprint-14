import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/models/project_model.dart';
import 'package:digital_munshi/views/projects_views/components/project_widgets.dart';

/// Project summary tile in the Projects list.
class ProjectCard extends StatelessWidget {
  final ProjectModel project;
  final VoidCallback onTap;
  const ProjectCard({super.key, required this.project, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final attention = project.needsAttention();

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GlassPane(
        borderRadius: BorderRadius.circular(18),
        child: Material(
          color: panelColor(Theme.of(context)),
          borderRadius: BorderRadius.circular(18),
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: cs.outlineVariant.withValues(alpha: 0.5),
                ),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Hero(
                        tag: 'project_avatar_${project.id}',
                        child: ProjectAvatar(appName: project.appName),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              project.appName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 16,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    project.owner,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: cs.outline,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                // Same sync indicator as the other ledgers.
                                Tooltip(
                                  message: project.isSynced
                                      ? "Synced"
                                      : "Waiting to sync",
                                  child: Icon(
                                    project.isSynced
                                        ? Icons.cloud_done_rounded
                                        : Icons.sync_rounded,
                                    size: 13,
                                    color: project.isSynced
                                        ? Colors.green.withValues(alpha: 0.7)
                                        : cs.tertiary,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      PaymentChip(status: project.paymentStatus),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Icon(
                        stageIcon(project.currentStage),
                        size: 14,
                        color: attention ? cs.tertiary : cs.primary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          stageStatus(project),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            color: attention ? cs.tertiary : cs.onSurface,
                          ),
                        ),
                      ),
                      if (project.amountPkr case final amount?) ...[
                        const SizedBox(width: 8),
                        Text(
                          formatPkr(amount),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            color: cs.outline,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
