import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/participant_provider/participant_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi/views/business_views/add_update_sale_view.dart';
import 'package:digital_munshi/views/business_views/business_settings_view.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view_model.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/components/date_filter_controls.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/components/header_section.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/components/sales_data_table.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/components/summary_card.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/components/weekly_trend_chart.dart';
import 'package:digital_munshi/views/business_views/expense_view/expense_view.dart';
import 'package:digital_munshi/views/business_views/manage_products_view.dart';

class BusinessDashboardView extends ConsumerStatefulWidget {
  final String businessId;
  const BusinessDashboardView({super.key, required this.businessId});

  @override
  ConsumerState<BusinessDashboardView> createState() =>
      _BusinessDashboardViewState();
}

class _BusinessDashboardViewState extends ConsumerState<BusinessDashboardView>
    with WidgetsBindingObserver {
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initLogic();
    _applyBusinessDefaults();
  }

  /// Opens on the period chosen in the business settings, and records the
  /// business's time zone the first time someone allowed to change settings
  /// opens a business created before time zones were stored.
  Future<void> _applyBusinessDefaults() async {
    try {
      final business = await ref.read(
        singleBusinessProvider(widget.businessId).future,
      );
      if (!mounted) return;
      final period = DashboardFilterType.values.byName(
        business.settings.defaultDashboardPeriod,
      );
      final notifier = ref.read(dashboardUiProvider.notifier);
      if (ref.read(dashboardUiProvider).activeFilter != period) {
        notifier.setFilter(period);
      }
      // Days follow the business's time zone, the same on every phone.
      notifier.setTimeZone(business.settings.utcOffsetMinutes);

      final canEditSettings = ref
          .read(businessAccessProvider(widget.businessId))
          .can(Permission.settingsEdit);
      if (business.settings.utcOffsetMinutes == null && canEditSettings) {
        await ref
            .read(businessProvider.notifier)
            .updateBusiness(
              business.copyWith(
                settings: business.settings.copyWith(
                  utcOffsetMinutes: DateTime.now().timeZoneOffset.inMinutes,
                ),
              ),
            );
      }
    } catch (_) {
      // Business not available (e.g. just deleted): keep the default.
    }
  }

  @override
  void dispose() {
    _connectivitySub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _initLogic() {
    _connectivitySub = Connectivity().onConnectivityChanged.listen((result) {
      if (!mounted) return;
      // Check if any connection exists to trigger sync
      if (result.any((r) => r != ConnectivityResult.none)) {
        ref.read(businessProvider.notifier).syncPending();
        ref
            .read(productProvider(widget.businessId).notifier)
            .syncPending(widget.businessId);
        ref
            .read(participantProvider(widget.businessId).notifier)
            .syncPendingParticipants();
        ref
            .read(saleProvider(widget.businessId).notifier)
            .syncPending(widget.businessId);
        ref
            .read(expenseProvider(widget.businessId).notifier)
            .syncPending(widget.businessId);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final saleState = ref.watch(saleProvider(widget.businessId));
    final productState = ref.watch(productProvider(widget.businessId));
    final uiState = ref.watch(dashboardUiProvider);
    final access = ref.watch(businessAccessProvider(widget.businessId));

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      floatingActionButton: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (access.can(Permission.expensesView))
            _buildFab(
              context,
              theme,
              "EXPENSE",
              () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => ExpenseView(businessId: widget.businessId),
                ),
              ),
            ),

          const SizedBox(width: 12),

          if (access.can(Permission.salesCreate))
            _buildFab(
              context,
              theme,
              "SALE",
              () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      AddUpdateSaleView(businessId: widget.businessId),
                ),
              ),
            ),
        ],
      ),
      body: saleState.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, s) => Center(child: Text("Error: $e")),
        data: (allSales) {
          final allProducts = productState.value ?? [];

          // Search applies to every period; the chart needs sales outside
          // the selected day too (e.g. the last 7 days).
          final searchedSales = allSales.where((sale) {
            if (uiState.searchQuery.isNotEmpty) {
              final q = uiState.searchQuery.toLowerCase();

              // 1. Check if any title in the basket matches search
              final titleMatch = sale.productTitles.any(
                (title) => title.toLowerCase().contains(q),
              );

              // 2. Check if any associated product category/type matches
              final metaMatch = allProducts
                  .where((p) => sale.productIds.contains(p.id))
                  .any(
                    (p) =>
                        p.classification.toLowerCase().contains(q) ||
                        (p.isTheya ? "theya" : "inside").contains(q),
                  );

              return titleMatch || metaMatch;
            }
            return true;
          }).toList();

          final filteredSales = searchedSales
              .where(
                (sale) => matchesPeriod(
                  sale.dateTime,
                  uiState.activeFilter,
                  uiState.selectedDate,
                  offsetMinutes: uiState.utcOffsetMinutes,
                ),
              )
              .toList();

          return CustomScrollView(
            physics: const BouncingScrollPhysics(),
            slivers: [
              _buildAppBar(context, ref, uiState, widget.businessId, theme),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
                sliver: SliverList(
                  delegate: SliverChildListDelegate([
                    SummaryCard(
                      sales: filteredSales,
                      businessId: widget.businessId,
                    ),
                    const SizedBox(height: 24),
                    WeeklyTrendChart(sales: searchedSales),
                    const SizedBox(height: 24),
                    DateFilterControls(
                      saleDays: saleDaysOf(
                        allSales,
                        offsetMinutes: uiState.utcOffsetMinutes,
                      ),
                    ),
                    const SizedBox(height: 32),
                    HeaderSection(
                      uiState: uiState,
                      count: filteredSales.length,
                    ),
                    const SizedBox(height: 12),
                    SalesDataTable(
                      sales: filteredSales,
                      businessId: widget.businessId,
                    ),
                  ]),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildFab(
    BuildContext context,
    ThemeData theme,
    String title,
    VoidCallback onPressed,
  ) {
    return FloatingActionButton.extended(
      heroTag: null, // 🔥 FIX: Prevents lag and multiple hero tag exceptions
      onPressed: onPressed,
      backgroundColor: theme.colorScheme.primary,
      foregroundColor: theme.colorScheme.onPrimary,
      elevation: 4,
      icon: const Icon(Icons.add_shopping_cart_rounded, size: 20),
      label: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w900,
          letterSpacing: 1.2,
          fontSize: 12,
        ),
      ),
    );
  }

  Widget _buildAppBar(
    BuildContext context,
    WidgetRef ref,
    DashboardUiState ui,
    String businessId,
    ThemeData theme,
  ) {
    final notifier = ref.read(dashboardUiProvider.notifier);
    final businessState = ref.watch(singleBusinessProvider(businessId));
    final access = ref.watch(businessAccessProvider(widget.businessId));

    if (ui.isSearching) {
      return SliverAppBar(
        pinned: true,
        backgroundColor: theme.colorScheme.surface,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: notifier.toggleSearch,
        ),
        title: TextField(
          autofocus: true,
          style: TextStyle(color: theme.colorScheme.onSurface),
          decoration: InputDecoration(
            hintText: "Search in basket titles...",
            border: InputBorder.none,
            hintStyle: TextStyle(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
            ),
          ),
          onChanged: notifier.updateSearch,
        ),
      );
    }
    return SliverAppBar(
      pinned: true,
      backgroundColor: theme.scaffoldBackgroundColor,
      surfaceTintColor: Colors.transparent,
      title: Text(
        businessState.maybeWhen(
          skipLoadingOnReload: true,
          data: (business) => business.name,
          orElse: () => "BUSINESS",
        ),
        style: const TextStyle(
          fontWeight: FontWeight.w900,
          fontSize: 14,
          letterSpacing: 2,
        ),
      ),
      actions: [
        if (access.can(Permission.productsManage))
          IconButton(
            tooltip: 'Manage products',
            icon: const Icon(Icons.layers_outlined),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) =>
                    ManageProductsView(businessId: widget.businessId),
              ),
            ),
          ),
        IconButton(
          icon: Icon(
            ui.isSelectionMode
                ? Icons.check_circle
                : Icons.check_circle_outline,
            color: ui.isSelectionMode ? theme.colorScheme.primary : null,
          ),
          onPressed: notifier.toggleSelectionMode,
        ),
        IconButton(
          icon: const Icon(Icons.search),
          onPressed: notifier.toggleSearch,
        ),
        IconButton(
          tooltip: 'Business settings',
          icon: const Icon(Icons.settings_outlined),
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  BusinessSettingsView(businessId: widget.businessId),
            ),
          ),
        ),
        const SizedBox(width: 8),
      ],
    );
  }
}
