import 'package:flutter/material.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view_model.dart';
import 'package:digital_munshi/views/business_views/expense_view/components/expense_categories.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/views/business_views/expense_view/components/expense_form_sheet.dart';

class ExpenseTile extends ConsumerWidget {
  final ExpenseModel expense;
  const ExpenseTile({super.key, required this.expense});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final access = ref.watch(businessAccessProvider(expense.businessId));
    final canEdit = access.can(Permission.expensesEdit);
    final canDelete = access.canDeleteExpense(expense);
    // Time in the business's zone, matching the day it's listed under.
    final offset = ref
        .watch(singleBusinessProvider(expense.businessId))
        .value
        ?.settings
        .utcOffsetMinutes;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: glassPanel(
        Theme.of(context),
        BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(15),
          // 🔥 SINGLE TAP: EDIT
          onTap: canEdit ? () => _showEditSheet(context) : null,
          // 🔥 LONG PRESS: DELETE
          onLongPress: canDelete
              ? () => _showDeleteConfirmation(context, ref)
              : null,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 18,
                  backgroundColor: theme.colorScheme.primary.withValues(
                    alpha: 0.08,
                  ),
                  child: Icon(
                    expenseCategoryIcon(expense.category),
                    size: 16,
                    color: theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        expenseTitle(
                          expense.category,
                          expense.note,
                        ).toUpperCase(),
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                      Row(
                        children: [
                          Text(
                            DateFormat(
                              'hh:mm a',
                            ).format(inBusinessZone(expense.dateTime, offset)),
                            style: TextStyle(
                              color: theme.colorScheme.outline,
                              fontSize: 10,
                            ),
                          ),
                          const SizedBox(width: 6),
                          // 🔥 SYNC INDICATOR
                          Icon(
                            expense.isSynced
                                ? Icons.cloud_done_rounded
                                : Icons.sync_rounded,
                            size: 12,
                            color: expense.isSynced
                                ? Colors.green.withValues(alpha: 0.7)
                                : theme
                                      .colorScheme
                                      .tertiary, // Orange from your theme
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Text(
                  "-${expense.amount.toInt()}",
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    color: Colors.redAccent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showEditSheet(BuildContext context) {
    showAppSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => ExpenseFormSheet(
        businessId: expense.businessId,
        existingExpense: expense,
      ),
    );
  }

  void _showDeleteConfirmation(BuildContext context, WidgetRef ref) {
    showAppDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Delete Expense?"),
        content: const Text(
          "This action will remove the record from your ledger.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("CANCEL"),
          ),
          TextButton(
            onPressed: () {
              ref
                  .read(expenseProvider(expense.businessId).notifier)
                  .deleteExpense(expense.id, expense.businessId);
              Navigator.pop(context);
            },
            child: const Text("DELETE", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }
}
