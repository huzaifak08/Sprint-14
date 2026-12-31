import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/helpers/theme_widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:digital_munshi/helpers/number_input.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view_model.dart';
import 'package:digital_munshi/views/business_views/expense_view/components/expense_categories.dart';

/// Adds an expense, or edits [existingExpense].
///
/// Days are the business's days (its saved time zone), the same as on the
/// dashboard and the expense log on every phone.
class ExpenseFormSheet extends ConsumerStatefulWidget {
  final String businessId;
  final ExpenseModel? existingExpense;

  /// Business-zone day a new expense is recorded on (defaults to today).
  final DateTime? initialDate;

  const ExpenseFormSheet({
    super.key,
    required this.businessId,
    this.existingExpense,
    this.initialDate,
  });

  @override
  ConsumerState<ExpenseFormSheet> createState() => _ExpenseFormSheetState();
}

class _ExpenseFormSheetState extends ConsumerState<ExpenseFormSheet> {
  late TextEditingController amountController;
  late TextEditingController noteController;
  late String selectedCategory;

  /// The day shown, as a business-zone wall-clock date and time.
  late DateTime selectedDate;

  /// True once the user picked another day.
  bool _dateChanged = false;

  bool get _isEdit => widget.existingExpense != null;

  int? get _offset => ref
      .read(singleBusinessProvider(widget.businessId))
      .value
      ?.settings
      .utcOffsetMinutes;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingExpense;
    final amount = existing?.amount;
    amountController = TextEditingController(
      text: amount == null
          ? ""
          : (amount % 1 == 0
                ? amount.toStringAsFixed(0)
                : amount.toStringAsFixed(2)),
    );
    noteController = TextEditingController(text: existing?.note ?? "");
    selectedCategory = existing?.category ?? "Tea";

    if (existing != null) {
      selectedDate = inBusinessZone(existing.dateTime, _offset);
    } else {
      final now = inBusinessZone(DateTime.now(), _offset);
      final day = widget.initialDate ?? now;
      selectedDate = DateTime(
        day.year,
        day.month,
        day.day,
        now.hour,
        now.minute,
        now.second,
      );
      // A day other than today counts as backdated.
      _dateChanged = !DateUtils.isSameDay(day, now);
    }
  }

  @override
  void dispose() {
    amountController.dispose();
    noteController.dispose();
    super.dispose();
  }

  String get _currency =>
      ref.watch(singleBusinessProvider(widget.businessId)).value?.currency ??
      'PKR';

  /// Changes the day, keeping the time of day.
  Future<void> _pickDate() async {
    final today = inBusinessZone(DateTime.now(), _offset);
    final picked = await showDatePicker(
      context: context,
      builder: glassDialogBuilder,
      initialDate: selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime(today.year, today.month, today.day, 23, 59),
    );
    if (picked == null || !mounted) return;
    setState(() {
      selectedDate = DateTime(
        picked.year,
        picked.month,
        picked.day,
        selectedDate.hour,
        selectedDate.minute,
        selectedDate.second,
      );
      _dateChanged = true;
    });
  }

  /// When the expense happened: unchanged dates keep their exact moment
  /// (now for a new expense); a picked day keeps the time of day.
  DateTime _moment() {
    if (!_dateChanged) {
      return widget.existingExpense?.dateTime ?? DateTime.now();
    }
    return entryMoment(selectedDate, selectedDate, _offset);
  }

  void _save() {
    final user = ref.read(currentUserProvider).value;
    if (user == null) return;
    final amount = parseAmount(amountController.text);
    if (amount == null || amount <= 0) {
      AppToast.error("Enter an amount above 0.");
      return;
    }
    final note = noteController.text.trim();
    final keepNote = selectedCategory == "Other" && note.isNotEmpty;
    final dateTime = _moment();

    final notifier = ref.read(expenseProvider(widget.businessId).notifier);
    final existing = widget.existingExpense;
    if (existing == null) {
      notifier.addExpense(
        ExpenseModel(
          id: AppData.shared.uuid.v4(),
          businessId: widget.businessId,
          category: selectedCategory,
          note: keepNote ? note : null,
          amount: amount,
          dateTime: dateTime,
          recordedById: user.uid,
          isSynced: false,
          isDeleted: false,
        ),
      );
    } else {
      notifier.updateExpense(
        existing.copyWith(
          category: selectedCategory,
          note: keepNote ? note : null,
          clearNote: !keepNote,
          amount: amount,
          dateTime: dateTime,
        ),
      );
    }
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      decoration: BoxDecoration(
        color: sheetFill(theme),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom + 32,
        left: 24,
        right: 24,
        top: 32,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _isEdit ? "EDIT EXPENSE" : "RECORD OUTFLOW",
              style: TextStyle(
                fontWeight: FontWeight.w900,
                letterSpacing: 1.5,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 24),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 4,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
              ),
              itemCount: expenseCategories.length,
              itemBuilder: (context, index) {
                final cat = expenseCategories[index];
                final isSelected = selectedCategory == cat.name;
                return GestureDetector(
                  onTap: () {
                    setState(() => selectedCategory = cat.name);
                    Feedback.forTap(context);
                  },
                  child: Column(
                    children: [
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: isSelected
                              ? theme.colorScheme.primary
                              : theme.colorScheme.primary.withValues(
                                  alpha: 0.1,
                                ),
                        ),
                        child: Icon(
                          cat.icon,
                          size: 20,
                          color: isSelected
                              ? theme.colorScheme.onPrimary
                              : theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        cat.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: isSelected
                              ? FontWeight.bold
                              : FontWeight.normal,
                          color: isSelected
                              ? theme.colorScheme.primary
                              : theme.colorScheme.onSurface,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 12),
            if (selectedCategory == "Other") ...[
              TextField(
                controller: noteController,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: "Description",
                  hintText: "e.g., Shop repairs, cleaning...",
                  prefixIcon: const Icon(Icons.edit_note_rounded),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(15),
                  ),
                  filled: true,
                  fillColor: theme.colorScheme.primary.withValues(alpha: 0.05),
                ),
              ),
              const SizedBox(height: 16),
            ],
            Material(
              type: MaterialType.transparency,
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.calendar_today_rounded),
                title: Text(
                  DateFormat('EEEE, d MMM yyyy').format(selectedDate),
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                trailing: const Icon(Icons.edit_calendar_rounded),
                onTap: _pickDate,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: amountController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              decoration: InputDecoration(
                labelText: "Amount ($_currency)",
                prefixIcon: const Icon(Icons.payments_outlined),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(15),
                ),
                filled: true,
                fillColor: theme.colorScheme.primary.withValues(alpha: 0.05),
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 58,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.colorScheme.primary,
                  foregroundColor: theme.colorScheme.onPrimary,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
                onPressed: _save,
                child: Text(
                  _isEdit ? "UPDATE ENTRY" : "FINALIZE ENTRY",
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
