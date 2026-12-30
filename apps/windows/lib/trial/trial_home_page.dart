import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/cache/sync/pending_sync.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/providers/auth_provider/auth_provider.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi/views/business_views/add_update_sale_view.dart';
import 'package:digital_munshi/views/business_views/expense_view/components/expense_form_sheet.dart';
import 'package:digital_munshi/web/dashboard/web_panel.dart';
import 'package:digital_munshi/web/widgets/web_side_panel.dart';
import 'package:digital_munshi_windows/sync/upload_watcher.dart';

/// One business's latest sales and expenses, with the phone's own forms to
/// add more, and whether everything has reached the cloud.
class TrialHomePage extends ConsumerStatefulWidget {
  const TrialHomePage({super.key});

  @override
  ConsumerState<TrialHomePage> createState() => _TrialHomePageState();
}

class _TrialHomePageState extends ConsumerState<TrialHomePage> {
  late final UploadWatcher _uploads;
  String? _businessId;
  bool _signingOut = false;

  @override
  void initState() {
    super.initState();
    _uploads = UploadWatcher(upload: () => syncAllPending(ref.read));
  }

  @override
  void dispose() {
    _uploads.dispose();
    super.dispose();
  }

  void _refresh(String businessId) {
    ref.invalidate(businessProvider);
    ref.invalidate(productProvider(businessId));
    ref.invalidate(saleProvider(businessId));
    ref.invalidate(expenseProvider(businessId));
  }

  Future<void> _signOut() async {
    setState(() => _signingOut = true);
    await ref.read(authControllerProvider.notifier).logout();
  }

  @override
  Widget build(BuildContext context) {
    final businesses =
        ref.watch(businessProvider).value ?? const <BusinessModel>[];
    final business =
        businesses.where((b) => b.id == _businessId).firstOrNull ??
        businesses.firstOrNull;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Digital Munshi · Windows trial'),
        actions: [
          UploadStatusLabel(_uploads),
          IconButton(
            tooltip: 'Refresh',
            onPressed: business == null ? null : () => _refresh(business.id),
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: 'Sign out',
            onPressed: _signingOut ? null : _signOut,
            icon: const Icon(Icons.logout_rounded),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: business == null
          ? const Center(child: Text('No businesses yet, or still loading…'))
          : Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _toolbar(business, businesses),
                  const SizedBox(height: 20),
                  Expanded(child: _BusinessLists(business)),
                ],
              ),
            ),
    );
  }

  Widget _toolbar(BusinessModel business, List<BusinessModel> all) {
    final access = ref.watch(businessAccessProvider(business.id));
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        DropdownMenu<String>(
          key: ValueKey(business.id),
          width: 280,
          label: const Text('Business'),
          initialSelection: business.id,
          requestFocusOnTap: false,
          onSelected: (id) => setState(() => _businessId = id),
          dropdownMenuEntries: [
            for (final b in all) DropdownMenuEntry(value: b.id, label: b.name),
          ],
        ),
        if (access.can(Permission.salesCreate))
          FilledButton.icon(
            onPressed: () => showWebPanel<void>(
              context,
              form: true,
              width: 540,
              builder: (_) => AddUpdateSaleView(businessId: business.id),
            ),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Record sale'),
          ),
        if (access.can(Permission.expensesCreate))
          FilledButton.tonalIcon(
            onPressed: () => showWebPanel<void>(
              context,
              form: true,
              title: 'New expense',
              builder: (_) => ExpenseFormSheet(businessId: business.id),
            ),
            icon: const Icon(Icons.add_rounded),
            label: const Text('Add expense'),
          ),
      ],
    );
  }
}

/// "All saved", "Uploading…" or "Offline · saved on this PC".
class UploadStatusLabel extends StatelessWidget {
  final UploadWatcher uploads;
  const UploadStatusLabel(this.uploads, {super.key});

  static (IconData, String) describe(UploadStatus s) => switch (s) {
    UploadStatus(online: true, waiting: false) => (
      Icons.cloud_done_outlined,
      'All saved',
    ),
    UploadStatus(online: true, waiting: true) => (
      Icons.cloud_upload_outlined,
      'Uploading…',
    ),
    UploadStatus(online: false, waiting: false) => (
      Icons.cloud_off_rounded,
      'Offline',
    ),
    UploadStatus(online: false, waiting: true) => (
      Icons.cloud_off_rounded,
      'Offline · saved on this PC',
    ),
  };

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: uploads,
    builder: (context, status, _) {
      final (icon, text) = describe(status);
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Icon(icon, size: 18),
            const SizedBox(width: 8),
            Text(text),
          ],
        ),
      );
    },
  );
}

class _BusinessLists extends ConsumerWidget {
  final BusinessModel business;
  const _BusinessLists(this.business);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = ref.watch(businessAccessProvider(business.id));
    final sales = ref.watch(saleProvider(business.id)).value ?? const [];
    final expenses = ref.watch(expenseProvider(business.id)).value ?? const [];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: _LatestList('Latest sales', [
            for (final s in sales.take(_LatestList.length))
              _Entry(
                s.productTitles.join(', '),
                money(business.currency, s.soldAtPrice),
                s.dateTime,
                s.isSynced,
              ),
          ]),
        ),
        if (access.can(Permission.expensesView)) ...[
          const SizedBox(width: 20),
          Expanded(
            child: _LatestList('Latest expenses', [
              for (final e in expenses.take(_LatestList.length))
                _Entry(
                  e.category,
                  money(business.currency, e.amount),
                  e.dateTime,
                  e.isSynced,
                ),
            ]),
          ),
        ],
      ],
    );
  }
}

@immutable
class _Entry {
  final String title;
  final String amount;
  final DateTime date;
  final bool inCloud;
  const _Entry(this.title, this.amount, this.date, this.inCloud);
}

class _LatestList extends StatelessWidget {
  static const length = 50;
  static final _date = DateFormat('d MMM yyyy, h:mm a');

  final String title;
  final List<_Entry> entries;
  const _LatestList(this.title, this.entries);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return WebPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Expanded(
            child: entries.isEmpty
                ? Center(
                    child: Text(
                      'Nothing here yet',
                      style: TextStyle(color: theme.hintColor),
                    ),
                  )
                : ListView.builder(
                    itemCount: entries.length,
                    itemBuilder: (context, i) => _row(theme, entries[i]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _row(ThemeData theme, _Entry e) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Tooltip(
      message: e.inCloud ? 'In the cloud' : 'Only on this PC so far',
      child: Icon(
        e.inCloud ? Icons.cloud_done_outlined : Icons.schedule_rounded,
        size: 20,
        color: e.inCloud ? theme.hintColor : theme.colorScheme.tertiary,
      ),
    ),
    title: Text(e.title, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(_date.format(e.date)),
    trailing: Text(e.amount, style: theme.textTheme.titleSmall),
  );
}
