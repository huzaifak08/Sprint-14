import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/helpers/theme_widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/product_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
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
import 'package:digital_munshi/views/business_views/business_dashboard_view/components/product_filter_bar.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/components/product_summary_card.dart';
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

    // Back leaves selection mode before leaving the screen.
    return PopScope(
      canPop: !uiState.isSelectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) ref.read(dashboardUiProvider.notifier).clearSelection();
      },
      child: Scaffold(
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
            final productFilter = uiState.productFilter;
            bool inPeriod(SaleModel sale) => matchesPeriod(
              sale.dateTime,
              uiState.activeFilter,
              uiState.selectedDate,
              offsetMinutes: uiState.utcOffsetMinutes,
            );

            // Search and the product filter apply to every period; the chart
            // needs sales outside the selected day too (e.g. the last 7 days).
            final searchedSales = allSales.where((sale) {
              if (productFilter.isNotEmpty &&
                  !saleHasProducts(sale, productFilter)) {
                return false;
              }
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

            final filteredSales = searchedSales.where(inPeriod).toList();

            // With a product filter, money figures count only those products'
            // lines, not the rest of a mixed basket.
            double Function(SaleModel)? matchingRevenue;
            if (productFilter.isNotEmpty) {
              matchingRevenue = (sale) => matchingLines(
                sale,
                productFilter,
              ).fold(0.0, (s, l) => s + l.lineTotal);
            }

            return CustomScrollView(
              physics: const BouncingScrollPhysics(),
              slivers: [
                _buildAppBar(
                  context,
                  ref,
                  uiState,
                  widget.businessId,
                  theme,
                  allSales,
                ),
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                      ProductFilterBar(
                        options: _productOptions(allProducts, allSales),
                      ),
                      const SizedBox(height: 12),
                      if (productFilter.isEmpty)
                        SummaryCard(
                          sales: filteredSales,
                          businessId: widget.businessId,
                        )
                      else
                        ProductSummaryCard(
                          sales: filteredSales,
                          // Every sale in the period, for the expense share.
                          periodRevenue: allSales
                              .where(inPeriod)
                              .fold(0.0, (s, sale) => s + sale.soldAtPrice),
                          businessId: widget.businessId,
                          products: {for (final p in allProducts) p.id: p},
                        ),
                      const SizedBox(height: 24),
                      WeeklyTrendChart(
                        sales: searchedSales,
                        valueOf: matchingRevenue,
                      ),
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
                        productFilter: productFilter,
                      ),
                    ]),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Products for the filter: current ones (by title), then deleted ones
  /// that still appear in sales.
  List<ProductOption> _productOptions(
    List<ProductModel> products,
    List<SaleModel> sales,
  ) {
    final current = [...products]
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    final known = {for (final p in products) p.id};
    final deleted = <String, String>{};
    for (final sale in sales) {
      for (final l in sale.summaryLines) {
        if (l.productId.isEmpty || known.contains(l.productId)) continue;
        deleted.putIfAbsent(l.productId, () => l.title);
      }
    }
    return [
      for (final p in current)
        ProductOption(
          id: p.id,
          title: p.title,
          subtitle: "${p.isTheya ? 'Theya' : 'Inside'} • ${p.classification}",
        ),
      for (final e in deleted.entries)
        ProductOption(
          id: e.key,
          title: e.value.isEmpty ? 'Unknown product' : e.value,
          subtitle: "Deleted • only in past sales",
          isDeleted: true,
        ),
    ];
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

  /// Deletes the selected sales the user may delete, after asking.
  Future<void> _confirmDeleteSelected(
    BuildContext context,
    int selected,
    int deletable,
  ) async {
    final skipped = selected - deletable;
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text("Delete $deletable sale${deletable == 1 ? '' : 's'}?"),
        content: Text(
          "They'll be removed from this device and the database, and their "
          "stock goes back to the products. This can't be undone."
          "${skipped > 0 ? "\n\n$skipped of the selected sales can't be "
                    "deleted by you and will be kept." : ''}",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("CANCEL"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("DELETE", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final ids = ref.read(dashboardUiProvider).selectedIds;
    final count = await ref
        .read(saleProvider(widget.businessId).notifier)
        .deleteSales(ids, widget.businessId);
    if (!mounted) return;
    ref.read(dashboardUiProvider.notifier).clearSelection();
    AppToast.success("$count sale${count == 1 ? '' : 's'} deleted");
  }

  Widget _buildAppBar(
    BuildContext context,
    WidgetRef ref,
    DashboardUiState ui,
    String businessId,
    ThemeData theme,
    List<SaleModel> sales,
  ) {
    final notifier = ref.read(dashboardUiProvider.notifier);
    final businessState = ref.watch(singleBusinessProvider(businessId));
    final access = ref.watch(businessAccessProvider(widget.businessId));

    // Sales picked by long press: count, delete, close.
    if (ui.isSelectionMode) {
      final picked = sales.where((s) => ui.selectedIds.contains(s.id));
      final deletable = picked.where(access.canDeleteSale).length;
      return SliverAppBar(
        pinned: true,
        flexibleSpace: glassBarBlur(theme),
        backgroundColor: theme.colorScheme.primary,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          tooltip: 'Cancel selection',
          icon: const Icon(Icons.close_rounded),
          onPressed: notifier.clearSelection,
        ),
        title: Text(
          "${ui.selectedIds.length} SELECTED",
          style: const TextStyle(
            fontWeight: FontWeight.w900,
            fontSize: 14,
            letterSpacing: 2,
          ),
        ),
        actions: [
          IconButton(
            tooltip: deletable == 0
                ? "You can't delete these sales"
                : 'Delete selected',
            icon: const Icon(Icons.delete_outline_rounded),
            color: Colors.red,
            onPressed: deletable == 0
                ? null
                : () =>
                      _confirmDeleteSelected(context, picked.length, deletable),
          ),
          const SizedBox(width: 8),
        ],
      );
    }

    if (ui.isSearching) {
      return SliverAppBar(
        pinned: true,
        flexibleSpace: glassBarBlur(theme),
        backgroundColor: barColor(theme, theme.colorScheme.surface),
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
      flexibleSpace: glassBarBlur(theme),
      backgroundColor: barColor(theme, theme.scaffoldBackgroundColor),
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
