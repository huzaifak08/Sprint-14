import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:digital_munshi/cache/sync/cloud_loads.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/providers/event_ledger_provider/event_ledger_provider.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/ledger_provider/ledger_provider.dart';
import 'package:digital_munshi/providers/participant_provider/participant_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/providers/project_provider/project_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view_model.dart'
    show inBusinessZone;
import 'package:digital_munshi/web/browser/browser.dart';
import 'package:digital_munshi/web/business/business_pages.dart'
    deferred as business_pages;
import 'package:digital_munshi/web/dashboard/web_dashboard.dart';
import 'package:digital_munshi/web/dashboard/web_period.dart';
import 'package:digital_munshi/web/dashboard/web_period_picker.dart';
import 'package:digital_munshi/web/dashboard/web_shell.dart';
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi/web/pages/web_invites.dart';
import 'package:digital_munshi/web/personal/personal_pages.dart'
    deferred as personal_pages;
import 'package:digital_munshi/web/personal/web_profile_page.dart'
    deferred as profile_page;
import 'package:digital_munshi/web/web_address.dart';
import 'package:digital_munshi/web/web_auth.dart';
import 'package:digital_munshi/web/web_photo.dart';
import 'package:digital_munshi/web/web_section.dart';
import 'package:digital_munshi/web/widgets/web_messages.dart';

/// Coming back to the page after this long refreshes it.
const _staleAfter = Duration(minutes: 5);

/// A refresh that takes longer has failed: a connection can hang without ever
/// giving an answer. If one still comes, it's shown.
const _longest = Duration(seconds: 45);

/// Everything behind the sign-in: keeps which page, business and dates are
/// open, and downloads what they show.
///
/// Opening pages must not write anything; in particular, unlike the phone,
/// this doesn't fill in a business's missing time zone.
class WebHomePage extends ConsumerStatefulWidget {
  final WebAuth auth;
  final WebAccount account;

  /// What to open first.
  final WebAddress address;

  /// Only in the Windows app.
  final Widget? updateButton;
  const WebHomePage({
    super.key,
    required this.auth,
    required this.account,
    this.address = const WebAddress(),
    this.updateButton,
  });

  @override
  ConsumerState<WebHomePage> createState() => _WebHomePageState();
}

class _WebHomePageState extends ConsumerState<WebHomePage> {
  static const _lastBusinessKey = 'web_last_business';

  late final AppLifecycleListener _lifecycle;
  bool _ready = false;

  late WebSection _section = widget.address.section;

  /// The open event or project.
  late String? _openId = widget.address.openId;
  final _search = TextEditingController();
  final _searchFocus = FocusNode();

  /// The business last opened; the first in the list if it's gone.
  late String? _businessId = widget.address.businessId;

  /// Null: the business's own default period.
  WebPeriod? _period;

  /// The address's dates, until the business's time zone is known.
  late String? _addressDates = _section.isPersonal
      ? null
      : widget.address.dates;
  late WebPeriod _ledgerPeriod =
      (_section == WebSection.ledger
          ? WebPeriod.fromAddress(widget.address.dates ?? '', DateTime.now())
          : null) ??
      WebPeriod.all;

  /// When the figures were last asked for.
  DateTime _askedAt = DateTime.now();

  /// When a refresh last asked for each download. Each has its own time, as
  /// a refresh only downloads what the open page shows.
  final _asked = <String, DateTime>{};
  Timer? _giveUp;

  /// Downloading the pages' code. Started again after a failure.
  Future<void>? _pages;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onResume: () {
        if (DateTime.now().difference(_askedAt) >= _staleAfter) _refresh();
      },
    );
    CloudLoads.all.addListener(_rebuild);
    _search.addListener(_rebuild);
    DesktopExtras.chats.addListener(_openChats);
    _readLastBusiness();
  }

  void _rebuild() => setState(() {});

  /// A chat was chosen on another page or in a notification.
  void _openChats() {
    if (DesktopExtras.chats.open != null && _section != WebSection.chats) {
      _goTo(WebSection.chats);
    }
  }

  @override
  void dispose() {
    CloudLoads.all.removeListener(_rebuild);
    DesktopExtras.chats.removeListener(_openChats);
    _lifecycle.dispose();
    _giveUp?.cancel();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _readLastBusiness() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _businessId ??= prefs.getString(_lastBusinessKey);
    } catch (_) {
      // Browser storage is blocked: opens the first business.
    }
    if (mounted) setState(() => _ready = true);
  }

  Future<void> _loadPages() => _pages ??=
      Future.wait([
        business_pages.loadLibrary(),
        personal_pages.loadLibrary(),
        profile_page.loadLibrary(),
      ]).onError((e, st) {
        _pages = null;
        Error.throwWithStackTrace(e!, st);
      });

  /// Runs [action] once the pages' code is there.
  Future<void> _withPages(void Function(BuildContext context) action) async {
    try {
      await _loadPages();
    } catch (_) {
      AppToast.error("Couldn't open that. Check your connection.");
      return;
    }
    if (mounted) action(context);
  }

  Future<void> _open(String businessId) async {
    final seen = CloudLoads.all.value.containsKey(CloudLoads.sales(businessId));
    setState(() {
      _businessId = businessId;
      _period = null;
      _addressDates = null;
      _askedAt = DateTime.now();
      if (_section.isPersonal) {
        _section = WebSection.dashboard;
        _openId = null;
      }
    });
    _showAddress();
    if (seen) _refresh(); // the first time, opening it downloads everything
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastBusinessKey, businessId);
    } catch (_) {
      // Only means it isn't remembered.
    }
  }

  void _goTo(WebSection section, {bool keepSearch = false}) {
    if (!keepSearch) _search.clear();
    setState(() {
      if (section != _section) _openId = null;
      _section = section;
    });
    _showAddress();
  }

  /// Keeps the browser's address on what is open, so that reloading the page
  /// comes back to it.
  void _showAddress() {
    if (_section.isPersonal) {
      WebAddress(
        section: _section,
        openId: _openId,
        dates: _section == WebSection.ledger && _ledgerPeriod != WebPeriod.all
            ? _ledgerPeriod.toAddress(DateTime.now())
            : null,
      ).show();
      return;
    }
    final business = _current(ref.read(businessProvider).value ?? const []);
    WebAddress(
      section: _section,
      businessId: business?.id ?? _businessId,
      dates: business == null || !_section.hasPeriod
          ? _addressDates
          : _period?.toAddress(_today(business)),
    ).show();
  }

  BusinessModel? _current(List<BusinessModel> businesses) =>
      businesses.where((b) => b.id == _businessId).firstOrNull ??
      businesses.firstOrNull;

  DateTime _today(BusinessModel business, [DateTime? at]) =>
      inBusinessZone(at ?? DateTime.now(), business.settings.utcOffsetMinutes);

  /// The Windows app's keys. [canSearch], [canRefresh]: as the top bar shows.
  bool _onKey(
    LogicalKeyboardKey key,
    bool ctrl, {
    required WebSection section,
    required BusinessModel? business,
    required BusinessAccess access,
    required bool canSearch,
    required bool canRefresh,
  }) {
    if (ctrl && key == LogicalKeyboardKey.keyN) {
      if (section.isPersonal) {
        _withPages((context) => personal_pages.openNew(context, section));
      } else if (business != null) {
        _withPages(
          (context) =>
              business_pages.openNew(context, section, business.id, access),
        );
      }
    } else if (ctrl && key == LogicalKeyboardKey.keyF && canSearch) {
      _searchFocus.requestFocus();
      _search.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _search.text.length,
      );
    } else if (key == LogicalKeyboardKey.f5 && canRefresh) {
      _refresh();
    } else if (key == LogicalKeyboardKey.escape && _search.text.isNotEmpty) {
      _search.clear();
    } else {
      return false;
    }
    return true;
  }

  /// Downloads what the open page shows again.
  void _refresh() {
    final before = _askedAt;
    _askedAt = DateTime.now();
    _ledgerPeriod = _ledgerPeriod.movedTo(before, _askedAt);
    void ask(String key) => _asked[key] = _askedAt;

    if (ref.read(currentUserProvider).value == null) {
      ask(CloudLoads.user);
      ask(CloudLoads.businesses);
      ref.invalidate(currentUserProvider); // the businesses follow it
    } else if (_section == WebSection.ledger) {
      ask(CloudLoads.ledger);
      ref.invalidate(ledgerProvider);
    } else if (_section == WebSection.events) {
      ask(CloudLoads.events);
      ref.invalidate(eventLedgerProvider);
    } else if (_section == WebSection.profile) {
      ask(CloudLoads.user);
      ref.read(currentUserProvider.notifier).refresh();
      ref.invalidate(storedPhotoProvider);
    } else if (_section == WebSection.projects) {
      ask(CloudLoads.projects);
      ref.invalidate(projectProvider);
    } else {
      ask(CloudLoads.businesses);
      ref.invalidate(businessProvider);
    }
    final business = _current(ref.read(businessProvider).value ?? const []);
    if (business != null && !_section.isPersonal) {
      final id = business.id;
      final access = ref.read(businessAccessProvider(id));
      _period = _period?.movedTo(_today(business, before), _today(business));
      if (access.isMember) {
        ask(CloudLoads.sales(id));
        ref.read(saleProvider(id).notifier).loadSales(id);
        if (access.can(Permission.productsView)) {
          ask(CloudLoads.products(id));
          ref.read(productProvider(id).notifier).loadProducts(id);
        }
        if (access.can(Permission.expensesView)) {
          ask(CloudLoads.expenses(id));
          ref.invalidate(expenseProvider(id));
        }
      } else {
        ref.invalidate(participantProvider(id));
      }
    }
    _giveUp?.cancel();
    _giveUp = Timer(_longest, () {
      _asked.keys.where(_isRunning).toList().forEach(CloudLoads.failed);
    });
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final businesses = ref.watch(businessProvider).value ?? const [];
    final business = _ready ? _current(businesses) : null;
    final access = business == null
        ? BusinessAccess.none
        : ref.watch(businessAccessProvider(business.id));

    // A page the role can't open (any more), or another business's role.
    // Until it's known who this is, the address's page stays.
    final ownsApp = ref.watch(isAppOwnerProvider);
    final knownUser = ref.watch(currentUserProvider).value != null;
    final section =
        (access.isMember && !_section.allowed(access)) ||
            (_section == WebSection.projects && !ownsApp && knownUser)
        ? WebSection.dashboard
        : _section;
    final view = section.isPersonal
        ? _personal(section)
        : _business(section, business, access);

    return PopScope(
      // The browser's back button returns to the dashboard first.
      canPop: section == WebSection.dashboard,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _goTo(WebSection.dashboard);
      },
      child: PageKeys(
        onKey: (key, ctrl) => _onKey(
          key,
          ctrl,
          section: section,
          business: business,
          access: access,
          canSearch: view.showsData && section.hasSearch,
          canRefresh: view.canRefresh,
        ),
        child: WebShell(
          auth: widget.auth,
          account: widget.account,
          updateButton: widget.updateButton,
          section: section,
          sections: [
            for (final s in WebSection.values)
              if (switch (s) {
                WebSection.projects => ownsApp,
                WebSection.chats => DesktopExtras.app != null,
                _ =>
                  s.isPersonal ||
                      s == WebSection.dashboard ||
                      (access.isMember && s.allowed(access)),
              })
                s,
          ],
          onSection: _goTo,
          businesses: businesses,
          business: business,
          onBusiness: (b) => _open(b.id),
          onNewBusiness: () => _withPages(
            (context) =>
                business_pages.openBusinessForm(context, onCreated: _open),
          ),
          onEditBusiness:
              business != null && access.can(Permission.businessEdit)
              ? () => _withPages(
                  (context) =>
                      business_pages.openBusinessEdit(context, business),
                )
              : null,
          onSettings: business != null && access.isMember
              ? () => _withPages(
                  (context) =>
                      business_pages.openBusinessSettings(context, business.id),
                )
              : null,
          onActivity: business != null && access.can(Permission.activityView)
              ? () => _withPages(
                  (context) =>
                      business_pages.openActivity(context, business.id),
                )
              : null,
          search: view.showsData && section.hasSearch ? _search : null,
          searchFocus: _searchFocus,
          periodPicker: view.picker,
          onRefresh: view.canRefresh ? _refresh : null,
          refreshing: view.refreshing,
          body: Column(
            children: [
              WebInvites(onJoined: _open),
              Expanded(child: view.body),
            ],
          ),
        ),
      ),
    );
  }

  /// Whether the first download of [key], or the latest refresh of it, hasn't
  /// finished yet.
  bool _isRunning(String key) {
    final load = CloudLoads.all.value[key];
    if (load == null) return true;
    final asked = _asked[key];
    return asked != null && !load.finishedSince(asked);
  }

  /// Failures from before the latest try don't count: it's still running.
  bool _failedNow(String key) =>
      (CloudLoads.all.value[key]?.failed ?? false) && !_isRunning(key);

  Widget get _loading => WebLoading(key: ValueKey(_askedAt), onRetry: _refresh);

  Widget _couldntLoad(String what) => WebMessage(
    title: "Couldn't load $what",
    text: 'Check your internet connection and try again.',
    onRetry: _refresh,
  );

  /// [content] once everything in [needed] has been downloaded.
  _View _loaded(
    List<String> needed, {
    required String what,
    required Widget Function() content,
    Widget? picker,
    bool canFail = true,
  }) {
    final loads = CloudLoads.all.value;
    final failed = needed.any(_failedNow);
    final missing = needed.any((k) => loads[k]?.loadedAt == null);
    return _View(
      picker: picker,
      canRefresh: true,
      showsData: !missing,
      refreshing: needed.any(_isRunning),
      // Never show zeros for figures that aren't there yet.
      body: missing
          ? (failed && canFail ? _couldntLoad(what) : _loading)
          : Column(
              children: [
                if (failed)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: WebRefreshFailed(
                      loadedAt: needed
                          .map((k) => loads[k]!.loadedAt!)
                          .reduce((a, b) => a.isBefore(b) ? a : b),
                      onRetry: _refresh,
                    ),
                  ),
                Expanded(child: content()),
              ],
            ),
    );
  }

  _View _personal(WebSection section) {
    if (section == WebSection.chats) {
      return _View(body: DesktopExtras.app!.chatsPage());
    }
    // Watching is what starts the download.
    final (key, _) = switch (section) {
      WebSection.events => (CloudLoads.events, ref.watch(eventLedgerProvider)),
      WebSection.profile => (CloudLoads.user, null),
      WebSection.projects => (CloudLoads.projects, ref.watch(projectProvider)),
      _ => (CloudLoads.ledger, ref.watch(ledgerProvider)),
    };
    return _loaded(
      [key],
      what: 'your ${section.label.toLowerCase()}',
      picker: section.hasPeriod
          ? WebPeriodPicker(
              period: _ledgerPeriod,
              today: DateTime.now(),
              onChanged: (p) {
                setState(() => _ledgerPeriod = p);
                _showAddress();
              },
            )
          : null,
      content: () => _Deferred(
        load: _loadPages,
        builder: () => section == WebSection.profile
            ? profile_page.WebProfilePage(
                auth: widget.auth,
                account: widget.account,
              )
            : personal_pages.PersonalPage(
                key: ValueKey(section),
                section: section,
                period: _ledgerPeriod,
                query: _search.text.trim(),
                openId: _openId,
                onOpened: (id) {
                  if (_section != section || _openId == id) return;
                  _openId = id;
                  _showAddress();
                },
              ),
      ),
    );
  }

  _View _business(
    WebSection section,
    BusinessModel? business,
    BusinessAccess access,
  ) {
    if (business == null) {
      return _View(canRefresh: _ready, body: _noBusiness());
    }
    // Until the role is known nothing is loaded: what is downloaded depends
    // on it.
    if (!access.isMember) return _View(canRefresh: true, body: _loading);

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

    final id = business.id;
    ref.listen(
      businessProvider.select(
        (all) => all.value?.where((b) => b.id == id).firstOrNull?.isSynced,
      ),
      (was, now) {
        if (was == false &&
            now == true &&
            CloudLoads.all.value[CloudLoads.sales(id)]?.loadedAt == null) {
          _refresh();
        }
      },
    );
    // Watching is what starts the downloads.
    ref.watch(saleProvider(id));
    if (access.can(Permission.productsView)) ref.watch(productProvider(id));
    if (access.can(Permission.expensesView)) ref.watch(expenseProvider(id));

    final today = _today(business);
    if (_addressDates case final dates?) {
      _period = WebPeriod.fromAddress(dates, today);
      _addressDates = null;
    }
    final period =
        _period ??
        WebPeriod.opening(business.settings.defaultDashboardPeriod, today);
    final query = _search.text.trim();
    return _loaded(
      switch (section) {
        WebSection.team => const [],
        WebSection.sales => [CloudLoads.sales(id)],
        WebSection.products => [CloudLoads.products(id)],
        WebSection.expenses => [CloudLoads.expenses(id)],
        _ => [
          CloudLoads.sales(id),
          if (access.can(Permission.productsView)) CloudLoads.products(id),
          if (access.can(Permission.expensesView)) CloudLoads.expenses(id),
        ],
      },
      what: business.name,
      // A new business has nothing to load until it's saved.
      canFail: business.isSynced,
      picker: section.hasPeriod
          ? WebPeriodPicker(
              period: period,
              today: today,
              onChanged: (p) {
                setState(() => _period = p);
                _showAddress();
              },
            )
          : null,
      content: () {
        if (section == WebSection.dashboard) {
          _loadPages().ignore(); // so the other pages open at once
          if (query.isEmpty) {
            return WebDashboard(
              business: business,
              access: access,
              period: period,
            );
          }
        }
        return _Deferred(
          load: _loadPages,
          builder: () => section == WebSection.dashboard
              ? business_pages.BusinessSearchResults(
                  business: business,
                  access: access,
                  query: query,
                  onSeeAll: (s) {
                    // The results cover all dates.
                    if (s.hasPeriod) _period = WebPeriod.all;
                    _goTo(s, keepSearch: true);
                  },
                )
              : business_pages.BusinessPage(
                  key: ValueKey((id, section)),
                  section: section,
                  business: business,
                  access: access,
                  period: period,
                  query: query,
                ),
        );
      },
    );
  }

  Widget _noBusiness() {
    if (!_ready) return const WebLoading();
    if (_failedNow(CloudLoads.user) || _failedNow(CloudLoads.businesses)) {
      return _couldntLoad('your businesses');
    }
    if (CloudLoads.all.value[CloudLoads.businesses]?.loadedAt == null) {
      return _loading;
    }
    return WebMessage(
      title: 'No businesses yet',
      text: 'Create one, or ask to be added to a team.',
      retryLabel: 'New business',
      onRetry: () => _withPages(
        (context) => business_pages.openBusinessForm(context, onCreated: _open),
      ),
    );
  }
}

/// What the shell shows for the open page.
class _View {
  final Widget body;
  final Widget? picker;
  final bool canRefresh;
  final bool refreshing;

  /// Its data is there, so it can be searched.
  final bool showsData;
  const _View({
    required this.body,
    this.picker,
    this.canRefresh = false,
    this.refreshing = false,
    this.showsData = false,
  });
}

/// Shows [builder] once the code it needs is downloaded.
class _Deferred extends StatefulWidget {
  final Future<void> Function() load;
  final Widget Function() builder;
  const _Deferred({required this.load, required this.builder});

  @override
  State<_Deferred> createState() => _DeferredState();
}

class _DeferredState extends State<_Deferred> {
  late final Future<void> _loading = widget.load();

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _loading,
    builder: (context, load) {
      if (load.hasError) {
        // Offline, or a newer version was published since the page opened.
        return const WebMessage(
          title: "Couldn't open this page",
          text: 'Reload to try again.',
          retryLabel: 'Reload',
          onRetry: reloadPage,
        );
      }
      return load.connectionState == ConnectionState.done
          ? widget.builder()
          : const WebLoading();
    },
  );
}
