import 'package:flutter/material.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/helpers/theme_widgets.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/providers/event_ledger_provider/event_ledger_provider.dart';
import 'package:uuid/uuid.dart';
import 'package:digital_munshi/models/event_ledger_model.dart';
import 'package:digital_munshi/models/event_participant_model.dart';
import 'event_kinds.dart';
import 'event_ledgers_dashboard_view.dart';
import 'savings_planner_view.dart';

/// The screen that opens an event, which depends on its kind.
Widget eventScreenFor(EventLedgerModel ledger) => ledger.isSavings
    ? SavingsPlannerView(eventId: ledger.id)
    : EventLedgersDashboardView(eventId: ledger.id);

class EventLedgersView extends ConsumerStatefulWidget {
  /// Shows an event; null opens it as a new page. The web version shows it
  /// beside the list.
  final ValueChanged<EventLedgerModel>? onOpen;
  const EventLedgersView({super.key, this.onOpen});

  @override
  ConsumerState<EventLedgersView> createState() => _EventLedgersViewState();
}

class _EventLedgersViewState extends ConsumerState<EventLedgersView> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ledgersAsync = ref.watch(eventLedgerProvider);
    final myUid = ref.watch(authControllerProvider).value?.uid;

    return Scaffold(
      body: ledgersAsync.when(
        data: (ledgersList) {
          return RefreshIndicator(
            // Uploads pending changes AND fetches events shared by others.
            onRefresh: () =>
                ref.read(eventLedgerProvider.notifier).forceRefresh(),
            child: ledgersList.isEmpty
                ? ListView(
                    // Scrollable so pull-to-refresh also works when empty.
                    padding: const EdgeInsets.fromLTRB(20, 32, 20, 96),
                    children: [_buildEmptyHubState(theme)],
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                    itemCount: ledgersList.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      final ledger = ledgersList[index];
                      return _EventLedgerCard(
                        ledger: ledger,
                        isOwner: ledger.creatorId == myUid,
                        onOpen: () {
                          final onOpen = widget.onOpen;
                          if (onOpen != null) return onOpen(ledger);
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => eventScreenFor(ledger),
                            ),
                          );
                        },
                        onEdit: () => _showCreateLedgerBottomSheet(
                          context,
                          existingLedger: ledger,
                        ),
                        onDelete: () => _confirmDeleteDialog(context, ledger),
                      );
                    },
                  ),
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(child: Text("Couldn't load events: $err")),
      ),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'new_event_ledger',
        backgroundColor: theme.colorScheme.primary,
        foregroundColor: theme.colorScheme.onPrimary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        icon: const Icon(Icons.add_rounded),
        label: const Text(
          "New Event",
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        onPressed: () => _showCreateLedgerBottomSheet(context),
      ),
    );
  }

  Widget _buildEmptyHubState(ThemeData theme) {
    return Column(
      children: [
        Icon(
          Icons.event_note_rounded,
          size: 64,
          color: theme.colorScheme.primary.withValues(alpha: 0.35),
        ),
        const SizedBox(height: 16),
        const Text(
          "No events yet",
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900),
        ),
        const SizedBox(height: 6),
        Text(
          "Pick the kind that fits what you want to track.",
          textAlign: TextAlign.center,
          style: TextStyle(color: theme.hintColor, fontSize: 13),
        ),
        const SizedBox(height: 20),
        for (final info in EventKindInfo.all) ...[
          _KindOption(
            info: info,
            selected: false,
            onTap: () =>
                _showCreateLedgerBottomSheet(context, initialKind: info.id),
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }

  void _confirmDeleteDialog(BuildContext context, EventLedgerModel ledger) {
    final what = ledger.isSavings
        ? "all of its planned payments and reminders"
        : "all of its members and transactions";
    showAppDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text("Delete event?"),
        content: Text(
          "'${ledger.title}' and $what will be deleted. This can't be undone.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text("Cancel"),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialogContext).colorScheme.error,
              foregroundColor: Theme.of(dialogContext).colorScheme.onError,
            ),
            onPressed: () {
              ref.read(eventLedgerProvider.notifier).deleteLedger(ledger.id);
              Navigator.pop(dialogContext);
            },
            child: const Text("Delete"),
          ),
        ],
      ),
    );
  }

  void _showCreateLedgerBottomSheet(
    BuildContext context, {
    EventLedgerModel? existingLedger,
    String? initialKind,
  }) {
    showAppSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: sheetColor(Theme.of(context)),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => _CreateEventLedgerSheet(
        existingLedger: existingLedger,
        initialKind: initialKind,
        onOpen: widget.onOpen,
      ),
    );
  }
}

// =========================================================================
// LEDGER CARD
// =========================================================================
class _EventLedgerCard extends StatelessWidget {
  final EventLedgerModel ledger;
  final bool isOwner;
  final VoidCallback onOpen;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const _EventLedgerCard({
    required this.ledger,
    required this.isOwner,
    required this.onOpen,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = EventKindInfo.of(ledger.kind).accent(theme);

    return GlassPane(
      borderRadius: BorderRadius.circular(16),
      child: Material(
        color: panelColor(Theme.of(context)),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onOpen,
          onLongPress: isOwner ? () => _showOwnerMenu(context) : null,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 4, 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: accent.withValues(alpha: 0.18),
                width: 1.5,
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(eventLabelIcon(ledger), color: accent),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ledger.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          EventKindPill(kind: ledger.kind),
                          Flexible(
                            child: Text(
                              '  ${_titleCase(ledger.type)} · '
                              '${DateFormat('d MMM yyyy').format(ledger.createdAt)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11,
                                color: theme.hintColor,
                              ),
                            ),
                          ),
                          if (!ledger.isSynced) ...[
                            const SizedBox(width: 6),
                            Icon(
                              Icons.cloud_off_rounded,
                              size: 13,
                              color: theme.hintColor,
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                if (isOwner)
                  PopupMenuButton<String>(
                    icon: Icon(Icons.more_vert_rounded, color: theme.hintColor),
                    onSelected: (action) {
                      if (action == 'edit') onEdit();
                      if (action == 'delete') onDelete();
                    },
                    itemBuilder: (context) => _menuItems(theme),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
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
    );
  }

  List<PopupMenuEntry<String>> _menuItems(ThemeData theme) => [
    const PopupMenuItem(
      value: 'edit',
      child: Row(
        children: [
          Icon(Icons.edit_outlined, size: 18),
          SizedBox(width: 8),
          Text("Edit title"),
        ],
      ),
    ),
    PopupMenuItem(
      value: 'delete',
      child: Row(
        children: [
          Icon(
            Icons.delete_outline_rounded,
            size: 18,
            color: theme.colorScheme.error,
          ),
          const SizedBox(width: 8),
          Text("Delete", style: TextStyle(color: theme.colorScheme.error)),
        ],
      ),
    ),
  ];

  void _showOwnerMenu(BuildContext context) {
    final theme = Theme.of(context);
    showAppSheet(
      context: context,
      showDragHandle: true,
      backgroundColor: sheetColor(theme),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              ledger.title,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            ListTile(
              leading: const Icon(Icons.edit_rounded),
              title: const Text("Edit title"),
              onTap: () {
                Navigator.pop(sheetContext);
                onEdit();
              },
            ),
            ListTile(
              leading: Icon(
                Icons.delete_sweep_rounded,
                color: theme.colorScheme.error,
              ),
              title: Text(
                "Delete event",
                style: TextStyle(
                  color: theme.colorScheme.error,
                  fontWeight: FontWeight.bold,
                ),
              ),
              onTap: () {
                Navigator.pop(sheetContext);
                onDelete();
              },
            ),
          ],
        ),
      ),
    );
  }
}

String _titleCase(String s) => s.isEmpty
    ? s
    : s
          .split(' ')
          .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
          .join(' ');

// =========================================================================
// KIND OPTION (create sheet + empty state)
// =========================================================================
class _KindOption extends StatelessWidget {
  final EventKindInfo info;
  final bool selected;
  final VoidCallback onTap;

  const _KindOption({
    required this.info,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = info.accent(theme);

    return Material(
      color: selected
          ? accent.withValues(alpha: 0.08)
          : theme.colorScheme.surface,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: selected
                  ? accent
                  : theme.colorScheme.outline.withValues(alpha: 0.25),
              width: selected ? 2 : 1.2,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(info.icon, color: accent),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      info.label,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      info.tagline,
                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: selected
                    ? Icon(
                        Icons.check_circle_rounded,
                        key: const ValueKey('on'),
                        color: accent,
                      )
                    : Icon(
                        Icons.chevron_right_rounded,
                        key: const ValueKey('off'),
                        color: theme.hintColor,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// =========================================================================
// BOTTOM SHEET: CREATE / EDIT
// =========================================================================
class _CreateEventLedgerSheet extends ConsumerStatefulWidget {
  final EventLedgerModel? existingLedger;
  final String? initialKind;
  final ValueChanged<EventLedgerModel>? onOpen;
  const _CreateEventLedgerSheet({
    this.existingLedger,
    this.initialKind,
    this.onOpen,
  });

  @override
  ConsumerState<_CreateEventLedgerSheet> createState() =>
      _CreateEventLedgerSheetState();
}

class _CreateEventLedgerSheetState
    extends ConsumerState<_CreateEventLedgerSheet> {
  final _titleController = TextEditingController();
  final _customTypeController = TextEditingController();

  late String _kind;
  String? _selectedLabel;
  bool _isCustomLabel = false;
  bool _isSaving = false;
  String? _titleError;
  String? _typeError;

  bool get _isEditMode => widget.existingLedger != null;
  EventKindInfo get _info => EventKindInfo.of(_kind);

  @override
  void initState() {
    super.initState();
    final existing = widget.existingLedger;
    _kind = existing?.kind ?? EventKind.normalize(widget.initialKind);
    _selectedLabel = _info.labels.first;
    if (existing != null) _titleController.text = existing.title;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _customTypeController.dispose();
    super.dispose();
  }

  void _pickKind(String kind) {
    if (kind == _kind) return;
    setState(() {
      _kind = kind;
      _selectedLabel = _info.labels.first;
      _isCustomLabel = false;
      _typeError = null;
    });
  }

  Future<void> _save() async {
    final authUser = ref.read(authControllerProvider).value;
    final title = _titleController.text.trim();
    final type = _isCustomLabel
        ? _customTypeController.text.trim()
        : (_selectedLabel ?? '');

    setState(() {
      _titleError = title.isEmpty ? 'Give the event a name' : null;
      _typeError = !_isEditMode && type.isEmpty ? 'Enter a label' : null;
    });
    if (_titleError != null || _typeError != null) return;
    if (authUser == null) return;

    // Capture the navigator before any await so we never use a stale context.
    final navigator = Navigator.of(context);
    setState(() => _isSaving = true);

    if (_isEditMode) {
      await ref
          .read(eventLedgerProvider.notifier)
          .updateLedger(widget.existingLedger!.copyWith(title: title));
      navigator.pop();
      return;
    }

    final newLedger = EventLedgerModel(
      id: const Uuid().v4(),
      title: title,
      creatorId: authUser.uid,
      type: type.toLowerCase(),
      kind: _kind,
      createdAt: DateTime.now(),
      isSynced: false,
    );
    await ref.read(eventLedgerProvider.notifier).addLedger(newLedger);

    // Only Split Expenses has people in it.
    if (!newLedger.isSavings) {
      await ref
          .read(eventParticipantsRosterProvider(newLedger.id).notifier)
          .addParticipant(
            EventParticipantModel(
              id: const Uuid().v4(),
              eventId: newLedger.id,
              userId: authUser.uid,
              displayName: "You",
              joinedAt: DateTime.now(),
              isSynced: false,
            ),
          );
    }

    final onOpen = widget.onOpen;
    navigator.pop();
    if (onOpen != null) return onOpen(newLedger);
    navigator.push(
      MaterialPageRoute(builder: (_) => eventScreenFor(newLedger)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final info = _info;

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
                    _isEditMode ? "Edit event" : "New event",
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                // The kind is fixed once created.
                if (_isEditMode) EventKindPill(kind: _kind),
              ],
            ),
            if (!_isEditMode) ...[
              const SizedBox(height: 4),
              Text(
                "What do you want to track?",
                style: TextStyle(color: theme.hintColor, fontSize: 13),
              ),
              const SizedBox(height: 14),
              for (final k in EventKindInfo.all) ...[
                _KindOption(
                  info: k,
                  selected: k.id == _kind,
                  onTap: () => _pickKind(k.id),
                ),
                const SizedBox(height: 10),
              ],
              const SizedBox(height: 8),
            ] else
              const SizedBox(height: 16),
            TextField(
              controller: _titleController,
              autofocus: _isEditMode,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) {
                if (_titleError != null) setState(() => _titleError = null);
              },
              decoration: InputDecoration(
                labelText: "Event name",
                hintText: info.titleHint,
                errorText: _titleError,
                prefixIcon: Icon(info.icon),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            // The label is fixed after creation too.
            if (!_isEditMode) ...[
              const SizedBox(height: 18),
              Text(
                "LABEL",
                style: TextStyle(
                  fontSize: 11,
                  letterSpacing: 1.2,
                  fontWeight: FontWeight.w800,
                  color: theme.hintColor,
                ),
              ),
              const SizedBox(height: 8),
              ChipTheme(
                data: themedChips(theme),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final label in info.labels)
                      ChoiceChip(
                        label: Text(label),
                        selected: !_isCustomLabel && _selectedLabel == label,
                        onSelected: (_) => setState(() {
                          _selectedLabel = label;
                          _isCustomLabel = false;
                          _typeError = null;
                        }),
                      ),
                    ChoiceChip(
                      avatar: _isCustomLabel
                          ? null
                          : const Icon(Icons.add_rounded, size: 18),
                      label: const Text("Custom"),
                      selected: _isCustomLabel,
                      onSelected: (_) => setState(() => _isCustomLabel = true),
                    ),
                  ],
                ),
              ),
              AnimatedSize(
                duration: const Duration(milliseconds: 180),
                child: _isCustomLabel
                    ? Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: TextField(
                          controller: _customTypeController,
                          autofocus: true,
                          textCapitalization: TextCapitalization.words,
                          onChanged: (_) {
                            if (_typeError != null) {
                              setState(() => _typeError = null);
                            }
                          },
                          decoration: InputDecoration(
                            labelText: "Custom label",
                            errorText: _typeError,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      )
                    : const SizedBox(width: double.infinity),
              ),
            ],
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
                onPressed: _isSaving ? null : _save,
                child: _isSaving
                    ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      )
                    : Text(
                        _isEditMode ? "Save" : "Create & open",
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
