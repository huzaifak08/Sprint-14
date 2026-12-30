import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/theme_widgets.dart';
import 'package:digital_munshi/models/event_ledger_model.dart';
import 'package:digital_munshi/models/ledger_model.dart';
import 'package:digital_munshi/models/project_model.dart';
import 'package:digital_munshi/providers/event_ledger_provider/event_ledger_provider.dart';
import 'package:digital_munshi/providers/ledger_provider/ledger_provider.dart';
import 'package:digital_munshi/providers/project_provider/project_provider.dart';
import 'package:digital_munshi/views/add_or_update_ledger_view.dart';
import 'package:digital_munshi/views/event_ledgers_views/event_ledgers_view.dart';
import 'package:digital_munshi/views/ledger_view/ledger_view_model.dart';
import 'package:digital_munshi/views/projects_views/components/project_widgets.dart';
import 'package:digital_munshi/views/projects_views/project_detail_view.dart';
import 'package:digital_munshi/views/projects_views/project_form_view.dart';
import 'package:digital_munshi/web/dashboard/web_panel.dart';
import 'package:digital_munshi/web/dashboard/web_period.dart';
import 'package:digital_munshi/web/web_section.dart';
import 'package:digital_munshi/web/widgets/web_side_panel.dart';
import 'package:digital_munshi/web/widgets/web_table.dart';

// Loaded after the dashboard, like business_pages.dart.

final _number = NumberFormat('#,##0');
final _amount = NumberFormat('#,##0.##');
final _date = DateFormat('d MMM yyyy');
final _dateTime = DateFormat('d MMM yyyy, h:mm a');
final _sheetDate = DateFormat('yyyy-MM-dd HH:mm');
final _fileDate = DateFormat('yyyy-MM-dd');

String _count(int n, String one, String many) =>
    '${_number.format(n)} ${n == 1 ? one : many}';

/// The page for [section], one of the person's own.
class PersonalPage extends StatelessWidget {
  final WebSection section;
  final WebPeriod period;
  final String query;

  /// The event or project to start with.
  final String? openId;

  /// Told which event or project is open now; null for none.
  final ValueChanged<String?> onOpened;
  const PersonalPage({
    super.key,
    required this.section,
    required this.period,
    required this.query,
    required this.openId,
    required this.onOpened,
  });

  @override
  Widget build(BuildContext context) => switch (section) {
    WebSection.events => _EventsPage(openId: openId, onOpened: onOpened),
    WebSection.projects => _ProjectsPage(
      query: query,
      openId: openId,
      onOpened: onOpened,
    ),
    _ => _LedgerPage(period: period, query: query),
  };
}

/// Opens the form of the main button on [section], if it has one.
void openNew(BuildContext context, WebSection section) => switch (section) {
  WebSection.ledger => _openEntry(context),
  WebSection.projects => _openNewProject(context),
  _ => null,
};

void _openNewProject(BuildContext context) =>
    showWebPanel(context, form: true, builder: (_) => const ProjectFormView());

// ===================== LEDGER =====================

void _openEntry(BuildContext context, [LedgerModel? ledger]) => showWebPanel(
  context,
  form: true,
  builder: (_) => AddOrUpdateLedgerView(ledger: ledger),
);

class _LedgerPage extends ConsumerStatefulWidget {
  final WebPeriod period;
  final String query;
  const _LedgerPage({required this.period, required this.query});

  @override
  ConsumerState<_LedgerPage> createState() => _LedgerPageState();
}

class _LedgerPageState extends ConsumerState<_LedgerPage> {
  bool? _income;
  String? _category;

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(ledgerProvider).value ?? const <LedgerModel>[];
    // Same search as on the phone: words, and amounts like ">500".
    final found = applyLedgerQuery(all, LedgerQuery(text: widget.query));
    final rows = [
      for (final l in found)
        if (widget.period.contains(l.dateTime.toLocal()) &&
            (_income == null || l.isIncome == _income) &&
            (_category == null || l.category == _category))
          l,
    ];
    final categories = {for (final l in all) l.category}.toList()..sort();
    final theme = Theme.of(context);
    Color tint(LedgerModel l) =>
        l.isIncome ? positiveMoneyColor(theme) : negativeMoneyColor(theme);
    double total(bool income) =>
        rows.fold(0, (t, l) => l.isIncome == income ? t + l.amount : t);
    final came = total(true);
    final went = total(false);

    return Column(
      children: [
        _Totals(income: came, expense: went),
        Expanded(
          child: WebTable<LedgerModel>(
            rows: rows,
            idOf: (l) => l.id ?? '',
            isUnsaved: (l) => !l.isSynced,
            descending: true,
            total: _count(rows.length, 'entry', 'entries'),
            columns: [
              WebColumn(
                'Date',
                flex: 3,
                text: (l) => _dateTime.format(l.dateTime.toLocal()),
                sortBy: (l) => l.dateTime,
                export: (l) => _sheetDate.format(l.dateTime.toLocal()),
              ),
              WebColumn(
                'Title',
                flex: 3,
                text: (l) => l.title,
                sortBy: (l) => l.title.toLowerCase(),
              ),
              WebColumn(
                'Category',
                text: (l) => l.category,
                sortBy: (l) => l.category.toLowerCase(),
              ),
              WebColumn(
                'Paid by',
                text: (l) => l.paymentMethod,
                sortBy: (l) => l.paymentMethod.toLowerCase(),
              ),
              WebColumn('Note', flex: 3, text: (l) => l.note ?? ''),
              WebColumn(
                'Amount',
                numeric: true,
                text: _signed,
                sortBy: _value,
                export: _value,
                color: tint,
              ),
            ],
            summary: (l) => WebRowSummary(
              title: l.title,
              detail: '${_date.format(l.dateTime.toLocal())} · ${l.category}',
              value: _signed(l),
              valueDetail: l.paymentMethod,
              valueColor: tint(l),
            ),
            filters: [
              WebFilter<bool?>(
                label: 'Type',
                value: _income,
                options: const [
                  (value: null, label: 'All'),
                  (value: true, label: 'Income'),
                  (value: false, label: 'Expense'),
                ],
                onChanged: (v) => setState(() => _income = v),
              ),
              if (categories.length > 1)
                WebFilter<String?>(
                  label: 'Category',
                  value: _category,
                  options: [
                    (value: null, label: 'All'),
                    for (final c in categories) (value: c, label: c),
                  ],
                  onChanged: (v) => setState(() => _category = v),
                ),
            ],
            action: FilledButton.icon(
              onPressed: () => _openEntry(context),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Add entry'),
            ),
            onOpen: (l) => _openEntry(context, l),
            canDelete: (_) => true,
            onDelete: (selected) async {
              final what = _count(selected.length, 'entry', 'entries');
              final ok = await confirmWeb(
                context,
                title: 'Delete $what?',
                text: "This can't be undone.",
                action: 'Delete',
              );
              if (!ok) return false;
              await ref.read(ledgerProvider.notifier).deleteLedgers({
                for (final l in selected) ?l.id,
              });
              AppToast.success('$what deleted');
              return true;
            },
            report: (
              title: 'Ledger',
              detail: widget.period.label(DateTime.now()),
            ),
            exportName: 'ledger-${_fileDate.format(DateTime.now())}',
            emptyText: all.isEmpty ? 'No entries yet' : 'No entries match',
          ),
        ),
      ],
    );
  }

  static double _value(LedgerModel l) => l.isIncome ? l.amount : -l.amount;
  static String _signed(LedgerModel l) =>
      '${l.isIncome ? '+' : '−'}${_amount.format(l.amount)}';
}

class _Totals extends StatelessWidget {
  final double income;
  final double expense;
  const _Totals({required this.income, required this.expense});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final net = income - expense;
    Widget card(String label, double value, Color color) => Expanded(
      child: WebPanel(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Text(label, style: TextStyle(fontSize: 13, color: theme.hintColor)),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                '${value < 0 ? '−' : ''}${_amount.format(value.abs())}',
                style: theme.textTheme.titleLarge?.copyWith(color: color),
              ),
            ),
          ],
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final edge = box.maxWidth >= 700 ? 24.0 : 16.0;
        return Padding(
          padding: EdgeInsets.fromLTRB(edge, 16, edge, 0),
          child: Row(
            spacing: 10,
            children: [
              card('Income', income, positiveMoneyColor(theme)),
              card('Expense', expense, negativeMoneyColor(theme)),
              card('Balance', net, theme.colorScheme.onSurface),
            ],
          ),
        );
      },
    );
  }
}

// ===================== EVENTS =====================

/// The phone's events list; with room, the open event is shown beside it.
class _EventsPage extends ConsumerStatefulWidget {
  final String? openId;
  final ValueChanged<String?> onOpened;
  const _EventsPage({required this.openId, required this.onOpened});

  @override
  ConsumerState<_EventsPage> createState() => _EventsPageState();
}

class _EventsPageState extends ConsumerState<_EventsPage> {
  late String? _openId = widget.openId;

  /// Still to be opened on a phone, where an event is a page of its own.
  late String? _toReopen = widget.openId;

  Future<void> _openPage(EventLedgerModel event) async {
    widget.onOpened(event.id);
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => eventScreenFor(event)));
    if (mounted) widget.onOpened(null);
  }

  @override
  Widget build(BuildContext context) {
    final events = ref.watch(eventLedgerProvider).value ?? const [];
    final open = events.where((e) => e.id == _openId).firstOrNull;
    return LayoutBuilder(
      builder: (context, box) {
        final narrow = box.maxWidth < 720;
        if (_toReopen != null && open != null) {
          _toReopen = null;
          if (narrow) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _openPage(open);
            });
          }
        }
        if (narrow) return EventLedgersView(onOpen: _openPage);
        final media = MediaQuery.of(context);
        final listWidth = (box.maxWidth * 0.38).clamp(300.0, 400.0);
        Widget sized(double width, Widget child) => SizedBox(
          width: width,
          // The phone's screens lay themselves out for the screen's width.
          child: MediaQuery(
            data: media.copyWith(size: Size(width, box.maxHeight)),
            child: child,
          ),
        );
        return Row(
          children: [
            sized(
              listWidth,
              EventLedgersView(
                onOpen: (event) {
                  setState(() => _openId = event.id);
                  widget.onOpened(event.id);
                },
              ),
            ),
            const VerticalDivider(width: 1),
            sized(
              box.maxWidth - listWidth - 1,
              open == null
                  ? Center(
                      child: Text(
                        events.isEmpty
                            ? 'Create an event to start'
                            : 'Choose an event',
                        style: TextStyle(color: Theme.of(context).hintColor),
                      ),
                    )
                  : Padding(
                      key: ValueKey(open.id),
                      padding: const EdgeInsets.only(left: 12),
                      child: eventScreenFor(open),
                    ),
            ),
          ],
        );
      },
    );
  }
}

// ===================== PROJECTS =====================

enum _ProjectState { all, active, finished }

class _ProjectsPage extends ConsumerStatefulWidget {
  final String query;
  final String? openId;
  final ValueChanged<String?> onOpened;
  const _ProjectsPage({
    required this.query,
    required this.openId,
    required this.onOpened,
  });

  @override
  ConsumerState<_ProjectsPage> createState() => _ProjectsPageState();
}

class _ProjectsPageState extends ConsumerState<_ProjectsPage> {
  _ProjectState _state = _ProjectState.all;
  PaymentStatus? _payment;
  late String? _toReopen = widget.openId;

  Future<void> _open(ProjectModel project) async {
    widget.onOpened(project.id);
    await showWebPanel<void>(
      context,
      width: 560,
      builder: (_) => ProjectDetailView(project: project),
    );
    if (mounted) widget.onOpened(null);
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(projectProvider).value ?? const <ProjectModel>[];
    if (_toReopen case final id?) {
      final project = all.where((p) => p.id == id).firstOrNull;
      if (project != null) {
        _toReopen = null;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _open(project);
        });
      }
    }
    final rows = [
      for (final p in all)
        if ((_payment == null || p.paymentStatus == _payment) &&
            switch (_state) {
              _ProjectState.all => true,
              _ProjectState.active => p.isActive,
              _ProjectState.finished => !p.isActive,
            } &&
            matchesSearch(widget.query, [
              p.appName,
              p.owner,
              p.packageName,
              p.email,
            ]))
          p,
    ];
    double sum(Iterable<ProjectModel> of) =>
        of.fold(0, (t, p) => t + (p.amountPkr ?? 0));
    String paid(ProjectModel p) => p.isPaid ? 'Paid' : 'Unpaid';
    Color? tint(ProjectModel p) =>
        p.needsAttention() ? Colors.amber.shade400 : null;

    // Passwords, keystores and backup codes are neither listed nor exported.
    return WebTable<ProjectModel>(
      rows: rows,
      idOf: (p) => p.id,
      isUnsaved: (p) => !p.isSynced,
      sortColumn: 3,
      descending: true,
      total: [
        _count(rows.length, 'project', 'projects'),
        money('PKR', sum(rows)),
        'unpaid ${money('PKR', sum(rows.where((p) => !p.isPaid)))}',
      ].join(' · '),
      columns: [
        WebColumn(
          'App',
          flex: 3,
          text: (p) => p.appName,
          sortBy: (p) => p.appName.toLowerCase(),
        ),
        WebColumn(
          'Owner',
          text: (p) => p.owner,
          sortBy: (p) => p.owner.toLowerCase(),
        ),
        WebColumn(
          'Stage',
          flex: 5,
          text: stageStatus,
          sortBy: (p) => p.currentStage.index,
          color: tint,
        ),
        WebColumn(
          'Started',
          text: (p) => _date.format(p.createdAt),
          sortBy: (p) => p.createdAt,
          export: (p) => _fileDate.format(p.createdAt),
        ),
        WebColumn('Payment', text: paid, sortBy: paid),
        WebColumn(
          'Amount',
          numeric: true,
          text: (p) => p.amountPkr == null ? '' : _number.format(p.amountPkr),
          sortBy: (p) => p.amountPkr ?? 0,
          export: (p) => p.amountPkr ?? '',
        ),
      ],
      summary: (p) => WebRowSummary(
        title: p.appName,
        detail: stageStatus(p),
        value: p.amountPkr == null ? '' : _number.format(p.amountPkr),
        valueDetail: paid(p),
      ),
      filters: [
        WebFilter(
          label: 'Show',
          value: _state,
          options: const [
            (value: _ProjectState.all, label: 'All'),
            (value: _ProjectState.active, label: 'Active'),
            (value: _ProjectState.finished, label: 'Finished'),
          ],
          onChanged: (v) => setState(() => _state = v),
        ),
        WebFilter<PaymentStatus?>(
          label: 'Payment',
          value: _payment,
          options: const [
            (value: null, label: 'All'),
            (value: PaymentStatus.paid, label: 'Paid'),
            (value: PaymentStatus.unpaid, label: 'Unpaid'),
          ],
          onChanged: (v) => setState(() => _payment = v),
        ),
      ],
      action: FilledButton.icon(
        onPressed: () => _openNewProject(context),
        icon: const Icon(Icons.add_rounded, size: 18),
        label: const Text('Add project'),
      ),
      onOpen: _open,
      exportName: 'projects-${_fileDate.format(DateTime.now())}',
      emptyText: all.isEmpty ? 'No projects yet' : 'No projects match',
    );
  }
}
