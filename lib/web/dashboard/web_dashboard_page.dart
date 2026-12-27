import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:digital_munshi/cache/sync/cloud_loads.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/models/product_model.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/participant_provider/participant_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view_model.dart'
    show inBusinessZone;
import 'package:digital_munshi/web/dashboard/dashboard_figures.dart';
import 'package:digital_munshi/web/dashboard/web_charts.dart';
import 'package:digital_munshi/web/dashboard/web_panel.dart';
import 'package:digital_munshi/web/dashboard/web_period.dart';
import 'package:digital_munshi/web/dashboard/web_period_picker.dart';
import 'package:digital_munshi/web/dashboard/web_shell.dart';
import 'package:digital_munshi/web/web_auth.dart';

/// Coming back to the page after this long refreshes it.
const _staleAfter = Duration(minutes: 5);

/// The signed-in start page: one business's figures for a period.
///
/// Read-only. It must not write anything by itself; in particular, unlike
/// the phone, it doesn't fill in a business's missing time zone.
class WebDashboardPage extends ConsumerStatefulWidget {
  final WebAuth auth;
  final WebAccount account;
  const WebDashboardPage({
    super.key,
    required this.auth,
    required this.account,
  });

  @override
  ConsumerState<WebDashboardPage> createState() => _WebDashboardPageState();
}

class _WebDashboardPageState extends ConsumerState<WebDashboardPage> {
  static const _lastBusinessKey = 'web_last_business';

  late final AppLifecycleListener _lifecycle;
  bool _ready = false;

  /// The business last opened; the first in the list if it's gone.
  String? _businessId;

  /// Null: the business's own default period.
  WebPeriod? _period;

  /// When the figures were last asked for.
  DateTime _askedAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (DateTime.now().difference(_askedAt) >= _staleAfter) _refresh();
      },
    );
    CloudLoads.all.addListener(_loadsChanged);
    _readLastBusiness();
  }

  void _loadsChanged() => setState(() {});

  @override
  void dispose() {
    CloudLoads.all.removeListener(_loadsChanged);
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _readLastBusiness() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _businessId = prefs.getString(_lastBusinessKey);
    } catch (_) {
      // Browser storage is blocked: opens the first business.
    }
    if (mounted) setState(() => _ready = true);
  }

  Future<void> _open(BusinessModel business) async {
    final seen = CloudLoads.all.value.containsKey(
      CloudLoads.sales(business.id),
    );
    setState(() {
      _businessId = business.id;
      _period = null;
      _askedAt = DateTime.now();
    });
    if (seen) _refresh(); // the first time, opening it downloads everything
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastBusinessKey, business.id);
    } catch (_) {
      // Only means it isn't remembered.
    }
  }

  BusinessModel? _current(List<BusinessModel> businesses) =>
      businesses.where((b) => b.id == _businessId).firstOrNull ??
      businesses.firstOrNull;

  DateTime _today(BusinessModel business, [DateTime? at]) =>
      inBusinessZone(at ?? DateTime.now(), business.settings.utcOffsetMinutes);

  /// Downloads everything again.
  void _refresh() {
    final before = _askedAt;
    _askedAt = DateTime.now();

    if (ref.read(currentUserProvider).value == null) {
      ref.invalidate(currentUserProvider); // the businesses follow it
    } else {
      ref.invalidate(businessProvider);
    }
    final business = _current(ref.read(businessProvider).value ?? const []);
    if (business != null) {
      final id = business.id;
      final access = ref.read(businessAccessProvider(id));
      _period = _period?.movedTo(_today(business, before), _today(business));
      if (access.isMember) {
        ref.read(saleProvider(id).notifier).loadSales(id);
        if (access.can(Permission.productsView)) {
          ref.read(productProvider(id).notifier).loadProducts(id);
        }
        if (access.can(Permission.expensesView)) {
          ref.invalidate(expenseProvider(id));
        }
      } else {
        ref.invalidate(participantProvider(id));
      }
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final loads = CloudLoads.all.value;

    // Failures from before the latest try don't count: it's still running.
    bool failedNow(String key) =>
        (loads[key]?.failed ?? false) && loads[key]!.finishedSince(_askedAt);
    final loading = _Loading(key: ValueKey(_askedAt), onRetry: _refresh);

    final businesses = ref.watch(businessProvider).value ?? const [];
    final business = _ready ? _current(businesses) : null;

    if (business == null) {
      final list = loads[CloudLoads.businesses];
      final Widget body;
      if (!_ready) {
        body = const _Loading();
      } else if (failedNow(CloudLoads.user) ||
          failedNow(CloudLoads.businesses)) {
        body = _Message(
          title: "Couldn't load your businesses",
          text: 'Check your internet connection and try again.',
          onRetry: _refresh,
        );
      } else if (list?.loadedAt != null) {
        body = _Message(
          title: 'No businesses yet',
          text:
              'Create one in the phone app, or ask to be added to a team. '
              'Then refresh.',
          retryLabel: 'Refresh',
          onRetry: _refresh,
        );
      } else {
        body = loading;
      }
      return _shell(businesses, null, body);
    }

    final access = ref.watch(businessAccessProvider(business.id));
    // Until the role is known nothing is loaded: what is downloaded depends
    // on it.
    if (!access.isMember) {
      return _shell(businesses, business, loading);
    }
    // Costs and expenses are only downloaded for people allowed to see them,
    // so fetch again when that changes.
    ref.listen(businessAccessProvider(business.id), (old, now) {
      if (old != null &&
          old.isMember &&
          now.isMember &&
          old.can(Permission.salesViewProfit) !=
              now.can(Permission.salesViewProfit)) {
        _refresh();
      }
    });

    final today = _today(business);
    final period =
        _period ??
        WebPeriod.opening(business.settings.defaultDashboardPeriod, today);
    final needed = [
      CloudLoads.sales(business.id),
      if (access.can(Permission.productsView)) CloudLoads.products(business.id),
      if (access.can(Permission.expensesView)) CloudLoads.expenses(business.id),
    ];
    final missing = needed.where((k) => loads[k]?.loadedAt == null);
    final failed = needed.any(failedNow);

    return _shell(
      businesses,
      business,
      _Content(
        business: business,
        access: access,
        period: period,
        missing: missing.isNotEmpty,
        failed: failed,
        loading: loading,
        loadedAt: missing.isNotEmpty
            ? null
            : needed
                  .map((k) => loads[k]!.loadedAt!)
                  .reduce((a, b) => a.isBefore(b) ? a : b),
        onRetry: _refresh,
      ),
      picker: WebPeriodPicker(
        period: period,
        today: today,
        onChanged: (p) => setState(() => _period = p),
      ),
      refreshing: needed.any(
        (k) => !(loads[k]?.finishedSince(_askedAt) ?? false),
      ),
    );
  }

  Widget _shell(
    List<BusinessModel> businesses,
    BusinessModel? business,
    Widget body, {
    Widget? picker,
    bool refreshing = false,
  }) => WebShell(
    auth: widget.auth,
    account: widget.account,
    businesses: businesses,
    business: business,
    onBusiness: _open,
    periodPicker: picker,
    onRefresh: picker == null ? null : _refresh,
    refreshing: refreshing,
    body: body,
  );
}

class _Content extends ConsumerWidget {
  final BusinessModel business;
  final BusinessAccess access;
  final WebPeriod period;

  /// Something hasn't been downloaded even once.
  final bool missing;

  /// The latest download of something failed.
  final bool failed;

  /// Shown while something is [missing].
  final Widget loading;
  final DateTime? loadedAt;
  final VoidCallback onRetry;

  const _Content({
    required this.business,
    required this.access,
    required this.period,
    required this.missing,
    required this.failed,
    required this.loading,
    required this.loadedAt,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final seesProducts = access.can(Permission.productsView);
    final seesExpenses = access.can(Permission.expensesView);
    final seesProfit = access.can(Permission.salesViewProfit);

    // Watching these is what starts the downloads.
    final sales = ref.watch(saleProvider(business.id)).value ?? const [];
    final products = seesProducts
        ? ref.watch(productProvider(business.id)).value ?? const []
        : const <ProductModel>[];
    final expenses = seesExpenses
        ? ref.watch(expenseProvider(business.id)).value ?? const []
        : const <ExpenseModel>[];

    // Never show zeros for figures that aren't there yet.
    if (missing) {
      return failed
          ? _Message(
              title: "Couldn't load ${business.name}",
              text: 'Check your internet connection and try again.',
              onRetry: onRetry,
            )
          : loading;
    }

    final figures = DashboardFigures.of(
      sales: sales,
      expenses: expenses,
      period: period,
      offsetMinutes: business.settings.utcOffsetMinutes,
    );
    final currency = business.currency;
    final week = period.kind == WebPeriodKind.day ? ' · 7 days' : '';

    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 860;
        final edge = box.maxWidth >= 700 ? 24.0 : 16.0;
        final charts = [
          WebChartCard(
            title: 'Sales trend$week',
            currency: currency,
            figures: figures,
            compare: false,
          ),
          if (seesExpenses)
            WebChartCard(
              title: 'Sales and expenses$week',
              currency: currency,
              figures: figures,
              compare: true,
            ),
        ];
        return ListView(
          padding: EdgeInsets.fromLTRB(edge, 20, edge, 32),
          children: [
            if (failed) ...[
              _RefreshFailed(loadedAt: loadedAt!, onRetry: onRetry),
              const SizedBox(height: 14),
            ],
            _Cards(
              cards: [
                _StatCard(
                  icon: Icons.receipt_long_rounded,
                  label: 'Sales',
                  value: money(currency, figures.sales),
                  detail: _count(figures.saleCount, 'sale', 'sales'),
                ),
                if (seesProfit)
                  _StatCard(
                    icon: Icons.trending_up_rounded,
                    label: seesExpenses ? 'Net profit' : 'Gross profit',
                    value: money(
                      currency,
                      seesExpenses ? figures.net : figures.gross,
                    ),
                    detail: seesExpenses
                        ? 'Gross ${money(currency, figures.gross)}'
                        : 'Before expenses',
                  ),
                if (seesExpenses)
                  _StatCard(
                    icon: Icons.payments_rounded,
                    label: 'Expenses',
                    value: money(currency, figures.expenses),
                    detail: _count(figures.expenseCount, 'expense', 'expenses'),
                  ),
                if (seesProducts)
                  _stockCard(StockFigures.of(products, sales), seesProfit),
              ],
            ),
            const SizedBox(height: 16),
            if (wide && charts.length > 1)
              Row(
                children: [
                  Expanded(child: charts[0]),
                  const SizedBox(width: 16),
                  Expanded(child: charts[1]),
                ],
              )
            else
              for (final chart in charts)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: chart,
                ),
          ],
        );
      },
    );
  }

  Widget _stockCard(StockFigures stock, bool seesCost) {
    final short = stock.low + stock.soldOut;
    final low = short == 0
        ? 'Nothing low'
        : [
            if (stock.low > 0) '${stock.low} low',
            if (stock.soldOut > 0) '${stock.soldOut} sold out',
          ].join(', ');
    return _StatCard(
      icon: Icons.inventory_2_rounded,
      label: seesCost ? 'Stock now, at cost' : 'Low stock now',
      value: seesCost ? money(business.currency, stock.valueAtCost) : '$short',
      detail: seesCost
          ? low
          : 'of ${_count(stock.products, 'product', 'products')}',
      warn: short > 0,
    );
  }

  static String _count(int n, String one, String many) =>
      '${NumberFormat('#,##0').format(n)} ${n == 1 ? one : many}';
}

/// Four in a row when there's room, else two.
class _Cards extends StatelessWidget {
  final List<Widget> cards;
  const _Cards({required this.cards});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final phone = box.maxWidth < 700;
        final gap = phone ? 10.0 : 16.0;
        final perRow = phone ? 2 : cards.length;
        final width = (box.maxWidth - gap * (perRow - 1)) / perRow;
        final alone = phone && cards.length.isOdd;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final (i, card) in cards.indexed)
              SizedBox(
                // An odd one out takes the whole row.
                width: alone && i == cards.length - 1 ? box.maxWidth : width,
                child: card,
              ),
          ],
        );
      },
    );
  }
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final String detail;
  final bool warn;

  const _StatCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.detail,
    this.warn = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = TextStyle(fontSize: 13, color: theme.hintColor);
    return WebPanel(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 17, color: theme.hintColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: muted,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 34,
            width: double.infinity,
            child: FittedBox(
              alignment: Alignment.centerLeft,
              fit: BoxFit.scaleDown,
              child: Text(value, style: theme.textTheme.headlineSmall),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              if (warn) ...[
                Icon(
                  Icons.warning_amber_rounded,
                  size: 15,
                  color: Colors.amber.shade400,
                ),
                const SizedBox(width: 5),
              ],
              Expanded(
                child: Text(
                  detail,
                  style: muted.copyWith(fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RefreshFailed extends StatelessWidget {
  final DateTime loadedAt;
  final VoidCallback onRetry;
  const _RefreshFailed({required this.loadedAt, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return WebPanel(
      padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
      child: Row(
        children: [
          Icon(Icons.cloud_off_rounded, size: 18, color: Colors.amber.shade400),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              "Couldn't refresh. These figures are from "
              '${DateFormat('h:mm a').format(loadedAt)}.',
            ),
          ),
          TextButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ),
    );
  }
}

/// A spinner; offers [onRetry] when it takes unusually long.
class _Loading extends StatefulWidget {
  final VoidCallback? onRetry;
  const _Loading({super.key, this.onRetry});

  @override
  State<_Loading> createState() => _LoadingState();
}

class _LoadingState extends State<_Loading> {
  Timer? _timer;
  bool _long = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(
      const Duration(seconds: 20),
      () => setState(() => _long = true),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final onRetry = widget.onRetry;
    if (!_long || onRetry == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return _Message(
      title: 'Still loading…',
      text: 'This is taking longer than usual.',
      onRetry: onRetry,
    );
  }
}

class _Message extends StatelessWidget {
  final String title;
  final String text;
  final String retryLabel;
  final VoidCallback onRetry;
  const _Message({
    required this.title,
    required this.text,
    required this.onRetry,
    this.retryLabel = 'Try again',
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                text,
                textAlign: TextAlign.center,
                style: TextStyle(color: theme.hintColor),
              ),
              const SizedBox(height: 20),
              FilledButton(onPressed: onRetry, child: Text(retryLabel)),
            ],
          ),
        ),
      ),
    );
  }
}
