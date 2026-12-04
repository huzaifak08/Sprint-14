import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/components/app_network_image.dart';
import 'package:digital_munshi/models/activity_entry.dart';
import 'package:digital_munshi/models/participant_model.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/participant_provider/participant_provider.dart';
import 'package:digital_munshi/providers/user_provider/user_provider.dart';
import 'package:digital_munshi/services/activity_service.dart';

/// Who did what in a business, newest first, filterable by area and by
/// person. Needs the `activity.view` permission (checked by the caller and
/// enforced by the rules).
class ActivityLogView extends ConsumerStatefulWidget {
  final String businessId;
  const ActivityLogView({super.key, required this.businessId});

  @override
  ConsumerState<ActivityLogView> createState() => _ActivityLogViewState();
}

class _ActivityLogViewState extends ConsumerState<ActivityLogView> {
  final _service = ActivityService();
  final _scroll = ScrollController();

  String? _category;
  String? _actorId;

  final List<ActivityEntry> _entries = [];
  DocumentSnapshot<Map<String, dynamic>>? _cursor;
  bool _hasMore = true;
  bool _loading = false;
  Object? _error;

  /// Bumped on every filter change so replies to an old query are dropped.
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 400) _loadMore();
    });
    _reload();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    _generation++;
    setState(() {
      _entries.clear();
      _cursor = null;
      _hasMore = true;
      _error = null;
      _loading = false;
    });
    await _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore) return;
    final generation = _generation;
    setState(() => _loading = true);
    try {
      final page = await _service.fetchPage(
        widget.businessId,
        category: _category,
        actorId: _actorId,
        after: _cursor,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _entries.addAll(page.entries);
        _cursor = page.cursor;
        _hasMore = page.hasMore;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  void _setFilter({String? category, String? actorId}) {
    _category = category;
    _actorId = actorId;
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final team = ref.watch(participantProvider(widget.businessId)).value ?? [];
    final ownerId = ref
        .watch(singleBusinessProvider(widget.businessId))
        .value
        ?.ownerId;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          "Activity",
          style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: -0.5),
        ),
        centerTitle: false,
        actions: [
          _PersonFilter(
            ownerId: ownerId,
            team: team.where((p) => p.hasJoined || p.isDeclined).toList(),
            selected: _actorId,
            onChanged: (id) => _setFilter(category: _category, actorId: id),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final c in [null, ...ActivityCategory.all])
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 6,
                    ),
                    child: ChoiceChip(
                      label: Text(_categoryLabel(c)),
                      selected: _category == c,
                      onSelected: (_) =>
                          _setFilter(category: c, actorId: _actorId),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(child: _buildList(context)),
        ],
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    if (_entries.isEmpty) {
      if (_loading) return const Center(child: CircularProgressIndicator());
      if (_error != null) {
        return _Message(
          icon: Icons.cloud_off_rounded,
          text: "Couldn't load the activity. Check your connection.",
          action: TextButton(onPressed: _reload, child: const Text("Retry")),
        );
      }
      return const _Message(
        icon: Icons.history_rounded,
        text:
            "Nothing here yet. Sales, expenses, product and team changes "
            "will show up as they happen.",
      );
    }

    // Day headers between entries of different days.
    final rows = <Widget>[];
    DateTime? day;
    for (final e in _entries) {
      final d = DateUtils.dateOnly(e.createdAt);
      if (day != d) {
        day = d;
        rows.add(_DayHeader(day: d));
      }
      rows.add(_EntryTile(entry: e));
    }
    if (_loading) {
      rows.add(
        const Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    } else if (_error != null) {
      rows.add(
        Center(
          child: TextButton(
            onPressed: _loadMore,
            child: const Text("Couldn't load more. Retry"),
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView(
        controller: _scroll,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: 32),
        children: rows,
      ),
    );
  }

  static String _categoryLabel(String? c) => switch (c) {
    null => 'All',
    ActivityCategory.sales => 'Sales',
    ActivityCategory.expenses => 'Expenses',
    ActivityCategory.products => 'Products',
    ActivityCategory.team => 'Team',
    _ => 'Business',
  };
}

/// Filter by person: everyone, the owner, or a team member.
class _PersonFilter extends ConsumerWidget {
  final String? ownerId;
  final List<ParticipantModel> team;
  final String? selected;
  final ValueChanged<String?> onChanged;

  const _PersonFilter({
    required this.ownerId,
    required this.team,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ids = [?ownerId, for (final p in team) p.userId];
    return PopupMenuButton<String>(
      tooltip: 'Filter by person',
      icon: Icon(
        selected == null ? Icons.person_search_outlined : Icons.person_rounded,
        color: selected == null ? null : Theme.of(context).colorScheme.primary,
      ),
      onSelected: (v) => onChanged(v.isEmpty ? null : v),
      itemBuilder: (context) => [
        CheckedPopupMenuItem(
          value: '',
          checked: selected == null,
          child: const Text('Everyone'),
        ),
        for (final id in ids)
          CheckedPopupMenuItem(
            value: id,
            checked: selected == id,
            child: _PersonName(userId: id, isOwner: id == ownerId),
          ),
      ],
    );
  }
}

class _PersonName extends ConsumerWidget {
  final String userId;
  final bool isOwner;
  const _PersonName({required this.userId, required this.isOwner});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(userProvider(userId)).value;
    final name = (user?.name.isNotEmpty ?? false) ? user!.name : 'Member';
    return Text(isOwner ? '$name (Owner)' : name);
  }
}

class _DayHeader extends StatelessWidget {
  final DateTime day;
  const _DayHeader({required this.day});

  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(DateTime.now());
    final label = day == today
        ? 'Today'
        : day == today.subtract(const Duration(days: 1))
        ? 'Yesterday'
        : DateFormat('EEEE, d MMMM y').format(day);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
      child: Text(
        label.toUpperCase(),
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w900,
          letterSpacing: 1.2,
          color: Theme.of(
            context,
          ).colorScheme.onSecondary.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}

class _EntryTile extends ConsumerWidget {
  final ActivityEntry entry;
  const _EntryTile({required this.entry});

  static final _time = DateFormat('h:mm a');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final (icon, color) = _look(entry.type);
    // Current photo if we can get it; the name stored with the entry
    // otherwise (people who left still read correctly).
    final user = ref.watch(userProvider(entry.actorId)).value;
    final name = entry.actorName.isNotEmpty
        ? entry.actorName
        : (user?.name ?? 'Someone');

    return ListTile(
      leading: Stack(
        clipBehavior: Clip.none,
        children: [
          AppNetworkImage(
            path: user?.profilePic,
            size: 40,
            isCircle: true,
            fallbackLetter: name.isNotEmpty ? name[0] : '?',
          ),
          Positioned(
            right: -4,
            bottom: -4,
            child: CircleAvatar(
              radius: 10,
              backgroundColor: theme.colorScheme.surface,
              child: Icon(icon, size: 13, color: color),
            ),
          ),
        ],
      ),
      title: Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: name,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            TextSpan(text: ' ${entry.summary}'),
          ],
        ),
        style: const TextStyle(fontSize: 14),
      ),
      subtitle: Text(
        _time.format(entry.createdAt),
        style: const TextStyle(fontSize: 11),
      ),
    );
  }

  static (IconData, Color) _look(String type) => switch (type) {
    'sale.created' => (Icons.point_of_sale_rounded, Colors.green),
    'sale.edited' => (Icons.edit_rounded, Colors.blue),
    'sale.deleted' => (Icons.delete_outline_rounded, Colors.red),
    'expense.created' => (Icons.receipt_long_rounded, Colors.orange),
    'expense.edited' => (Icons.edit_rounded, Colors.blue),
    'expense.deleted' => (Icons.delete_outline_rounded, Colors.red),
    'product.created' => (Icons.add_box_outlined, Colors.teal),
    'product.edited' => (Icons.edit_rounded, Colors.blue),
    'product.stockAdjusted' => (Icons.inventory_2_outlined, Colors.indigo),
    'product.deleted' => (Icons.delete_outline_rounded, Colors.red),
    'team.permissionGranted' => (Icons.add_moderator_outlined, Colors.green),
    'team.permissionRevoked' => (
      Icons.remove_moderator_outlined,
      Colors.orange,
    ),
    'team.removed' => (Icons.person_remove_outlined, Colors.red),
    'team.left' => (Icons.logout_rounded, Colors.blueGrey),
    'team.suspended' => (Icons.lock_outline_rounded, Colors.red),
    _ when type.startsWith('team.') => (Icons.group_outlined, Colors.indigo),
    _ => (Icons.settings_outlined, Colors.blueGrey),
  };
}

class _Message extends StatelessWidget {
  final IconData icon;
  final String text;
  final Widget? action;
  const _Message({required this.icon, required this.text, this.action});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 56, color: Colors.grey),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center),
            ?action,
          ],
        ),
      ),
    );
  }
}
