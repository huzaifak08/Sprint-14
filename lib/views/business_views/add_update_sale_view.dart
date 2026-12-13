import 'package:flutter/material.dart';
import 'package:digital_munshi/components/app_sheet.dart';
import 'package:digital_munshi/helpers/glass_theme.dart';
import 'package:digital_munshi/helpers/theme_widgets.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/components/category_selector.dart';
import 'package:digital_munshi/helpers/app_data.dart';
import 'package:digital_munshi/helpers/number_input.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/product_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/business_provider/business_provider.dart';
import 'package:digital_munshi/providers/current_user_provider/current_user_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi/providers/stock_provider/stock_provider.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view_model.dart';

class AddUpdateSaleView extends ConsumerStatefulWidget {
  final String businessId;
  final SaleModel? sale;

  const AddUpdateSaleView({super.key, required this.businessId, this.sale});

  @override
  ConsumerState<AddUpdateSaleView> createState() => _AddUpdateSaleViewState();
}

class _AddUpdateSaleViewState extends ConsumerState<AddUpdateSaleView> {
  bool _isTheyaFilter = false;

  final List<_SaleBasketItem> _basketItems = [];

  final TextEditingController _billingController = TextEditingController();

  /// The sale's date and time as wall-clock time in the business's time
  /// zone (see [inBusinessZone]), so the picked day is the business's day.
  late DateTime _selectedDate;

  /// True once the user picked another day.
  bool _dateChanged = false;

  bool _saveAndAddAnother = false;

  bool _isEditMode = false;

  bool _isInitialized = false;

  double _totalMSRP = 0.0;

  double _totalCost = 0.0;

  double _profit = 0.0;

  /// Line prices when the user started editing the total; the new total is
  /// spread over the lines in these proportions. Reset when a line changes.
  List<double>? _spreadBase;

  /// New sales move stock. Sales recorded before stock tracking existed
  /// stay untracked when edited, so hand-counted stock isn't disturbed.
  bool get _tracksStock => widget.sale?.stockTracked ?? true;

  /// Stock the sale being edited already takes (added back when checking
  /// how much is available for the edited version).
  Map<String, double> get _originalStockUse =>
      widget.sale?.stockEffects ?? const {};

  @override
  void initState() {
    super.initState();

    _isEditMode = widget.sale != null;

    _selectedDate = inBusinessZone(
      _isEditMode ? widget.sale!.dateTime : DateTime.now(),
      _offset,
    );

    // Start on the business's default category (Theya / Inside).
    _isTheyaFilter = _settings?.defaultTheya ?? false;
  }

  BusinessAccess get _access =>
      ref.watch(businessAccessProvider(widget.businessId));

  /// An existing sale opened by someone without `sales.edit` is shown
  /// read-only (they may still be allowed to delete it).
  bool get _readOnly => _isEditMode && !_access.can(Permission.salesEdit);

  bool get _canDelete => _isEditMode && _access.canDeleteSale(widget.sale!);

  bool get _showProfit => _access.can(Permission.salesViewProfit);

  BusinessSettings? get _settings =>
      ref.read(singleBusinessProvider(widget.businessId)).value?.settings;

  int? get _offset => _settings?.utcOffsetMinutes;

  /// When the sale happened. Unchanged dates keep their exact moment (now
  /// for a new sale); a picked day keeps the original time of day (the
  /// current one for a new sale) instead of falling back to midnight.
  DateTime _saleMoment() {
    if (!_dateChanged) {
      return _isEditMode ? widget.sale!.dateTime : DateTime.now();
    }
    final time = _isEditMode
        ? _selectedDate
        : inBusinessZone(DateTime.now(), _offset);
    return entryMoment(_selectedDate, time, _offset);
  }

  @override
  void dispose() {
    _billingController.dispose();

    for (final item in _basketItems) {
      item.dispose();
    }

    super.dispose();
  }

  void _initializeEditData(List<ProductModel> products) {
    if (_isInitialized || widget.sale == null) return;
    _isInitialized = true;

    final sale = widget.sale!;
    final items = sale.items.isNotEmpty
        ? sale.items
        : _legacyItems(sale, products);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;

      setState(() {
        _basketItems.clear();
        _basketItems.addAll(items.map(_SaleBasketItem.fromItem));
        _recalculate();
      });
    });
  }

  /// Rebuilds lines for a sale recorded before per-item lines existed.
  /// Only totals were stored then, so quantities are a best guess and the
  /// cost of products deleted since is shared out from the stored profit,
  /// keeping the sale's profit unchanged unless the user edits it.
  List<SaleItem> _legacyItems(SaleModel sale, List<ProductModel> products) {
    final byId = {for (final p in products) p.id: p};
    final isMulti = sale.productIds.length > 1;
    final items = <SaleItem>[];
    final missing = <int>[];

    for (var i = 0; i < sale.productIds.length; i++) {
      final id = sale.productIds[i];
      final product = byId[id];
      final title = i < sale.productTitles.length
          ? sale.productTitles[i]
          : (product?.title ?? 'Unknown item');
      final unitType = product?.unitType ?? 'Piece';
      if (product == null) missing.add(items.length);
      items.add(
        SaleItem(
          productId: id,
          title: title,
          unitType: unitType,
          quantity: isMulti ? 1 : sale.quantity,
          measurement: isLinearUnit(unitType) ? sale.measurement : 1,
          unitCost: product?.retailPrice ?? 0,
          unitMsrp: product?.msrpPrice ?? 0,
          tracksStock: false,
          lineTotal: 0, // Shared out below.
        ),
      );
    }

    if (missing.isNotEmpty) {
      final knownCost = items.fold<double>(
        0,
        (sum, item) => sum + item.totalCost,
      );
      final storedCost = sale.soldAtPrice - sale.profit;
      final share = ((storedCost - knownCost) / missing.length).clamp(
        0.0,
        double.infinity,
      );
      for (final index in missing) {
        final item = items[index];
        final units = item.effectiveQuantity == 0 ? 1 : item.effectiveQuantity;
        items[index] = SaleItem(
          productId: item.productId,
          title: item.title,
          unitType: item.unitType,
          quantity: item.quantity,
          measurement: item.measurement,
          unitCost: share / units,
          unitMsrp: share / units,
          tracksStock: false,
          lineTotal: 0, // Shared out below.
        );
      }
    }

    // Only the bill was stored: one line is the whole bill, several share
    // it by list value (equally when there is none).
    final listSum = items.fold<double>(0, (s, i) => s + i.totalMsrp);
    return [
      for (final item in items)
        item.copyWith(
          lineTotal: items.length == 1
              ? sale.soldAtPrice
              : listSum > 0
              ? sale.soldAtPrice * item.totalMsrp / listSum
              : sale.soldAtPrice / items.length,
        ),
    ];
  }

  /// Recomputes the totals from the lines. The total bill field shows the
  /// sum of the lines, except while the user is typing in it
  /// ([keepTotalText]).
  void _recalculate({bool keepTotalText = false}) {
    double collectiveMsrp = 0;
    double collectiveCost = 0;
    double linesTotal = 0;

    for (final item in _basketItems) {
      final line = item.toItem();
      collectiveMsrp += line.totalMsrp;
      collectiveCost += line.totalCost;
      linesTotal += line.lineTotal;
    }

    setState(() {
      if (!keepTotalText) {
        _billingController.text = _basketItems.isEmpty ? '' : _fmt(linesTotal);
      }
      _totalMSRP = collectiveMsrp;
      _totalCost = collectiveCost;
      _profit = linesTotal - collectiveCost;
    });
  }

  /// A line's quantity, measurement or price changed.
  void _onLineChanged(_SaleBasketItem item, {bool priceTyped = false}) {
    if (priceTyped) {
      item.priceEdited = true;
    } else {
      item.followListPrice();
    }
    _spreadBase = null;
    _recalculate();
  }

  /// The user typed a new total bill: spread it over the lines in the
  /// proportions they had when editing the total began (by list value if
  /// those are all 0, equally if that is 0 too). The last line takes the
  /// rounding so the lines always add up to the total.
  void _spreadTotal(String text) {
    final total = parseAmount(text);
    if (total == null || total < 0 || _basketItems.isEmpty) {
      _recalculate(keepTotalText: true);
      return;
    }
    final lines = _basketItems.map((e) => e.toItem()).toList();
    _spreadBase ??= [for (final l in lines) l.lineTotal];

    var weights = _spreadBase!;
    if (weights.fold<double>(0, (s, w) => s + w) <= 0) {
      weights = [for (final l in lines) l.totalMsrp];
    }
    if (weights.fold<double>(0, (s, w) => s + w) <= 0) {
      weights = [for (final _ in lines) 1.0];
    }
    final weightSum = weights.fold<double>(0, (s, w) => s + w);

    double round(double v) =>
        total % 1 == 0 ? v.roundToDouble() : (v * 100).roundToDouble() / 100;

    var assigned = 0.0;
    for (var i = 0; i < _basketItems.length; i++) {
      final isLast = i == _basketItems.length - 1;
      final value = isLast
          ? total - assigned
          : round(total * weights[i] / weightSum);
      assigned += value;
      _basketItems[i].priceController.text = _fmt(value);
      _basketItems[i].priceEdited = true;
    }
    _recalculate(keepTotalText: true);
  }

  /// Adds or removes a basket line.
  void _onBasketChanged() {
    _spreadBase = null;
    _recalculate();
  }

  void _resetForm() {
    for (final item in _basketItems) {
      item.dispose();
    }

    final preservedDate = _selectedDate;

    setState(() {
      _basketItems.clear();
      _spreadBase = null;

      _billingController.clear();

      /// 🔥 Preserve selected date in bulk mode
      _selectedDate = preservedDate;

      _totalMSRP = 0;
      _totalCost = 0;
      _profit = 0;
    });
  }

  /// Stock left for [productId] for this sale: what's on hand plus what
  /// the sale being edited already took.
  double _allowedStock(String productId, Map<String, double> levels) {
    return (levels[productId] ?? 0) + (_originalStockUse[productId] ?? 0);
  }

  /// Basket lines that need more stock than is left.
  List<String> _stockShortfalls(Map<String, double> levels) {
    if (!_tracksStock) return const [];
    final shortfalls = <String>[];
    for (final item in _basketItems) {
      if (!item.tracksStock) continue;
      final needed = item.toItem().effectiveQuantity;
      final allowed = _allowedStock(item.productId, levels);
      if (needed > allowed + 1e-9) {
        shortfalls.add(
          "${item.title}: needs ${_fmt(needed)}, only "
          "${_fmt(allowed < 0 ? 0 : allowed)} left",
        );
      }
    }
    return shortfalls;
  }

  /// Returns an error message, or null when the form can be saved.
  String? _validate() {
    if (_basketItems.isEmpty) return "Add at least one product.";
    for (final item in _basketItems) {
      final qty = parseAmount(item.qtyController.text);
      if (qty == null || qty <= 0) {
        return "Enter a quantity above 0 for ${item.title}.";
      }
      if (item.isLinear) {
        final m = parseAmount(item.measurementController.text);
        if (m == null || m <= 0) {
          return "Enter a measurement above 0 for ${item.title}.";
        }
      }
      // 0 is allowed (an item given free).
      final price = parseAmount(item.priceController.text);
      if (price == null || price < 0) {
        return "Enter a price for ${item.title} (0 or more).";
      }
    }
    final total = _basketItems.fold<double>(
      0,
      (s, e) => s + e.toItem().lineTotal,
    );
    if (total <= 0) return "The total bill must be above 0.";
    return null;
  }

  Future<void> _submit(Map<String, double> stockLevels) async {
    final error = _validate();
    if (error != null) {
      AppToast.error(error);
      return;
    }

    final shortfalls = _stockShortfalls(stockLevels);
    if (shortfalls.isNotEmpty) {
      final allowOverStock = _settings?.allowOverStockSales ?? true;
      if (!allowOverStock) {
        await _showStockBlocked(shortfalls);
        return;
      }
      if (!await _confirmOverStock(shortfalls)) return;
    }
    if (!mounted) return;

    final items = _basketItems.map((e) => e.toItem()).toList();
    final firstLinear = items.where((i) => i.isLinear).firstOrNull;
    // The lines are the bill.
    final billing = items.fold<double>(0, (s, i) => s + i.lineTotal);
    final uid = ref.read(currentUserProvider).value?.uid ?? '';

    final sale = SaleModel(
      id: _isEditMode ? widget.sale!.id : AppData.shared.uuid.v4(),
      businessId: widget.businessId,
      productIds: items.map((e) => e.productId).toList(),
      productTitles: items.map((e) => e.title).toList(),
      soldAtPrice: billing,
      profit: billing - items.fold<double>(0, (s, i) => s + i.totalCost),
      // Totals kept for older app versions that don't read `items`.
      quantity: items.fold<double>(0, (s, i) => s + i.quantity),
      measurement: firstLinear?.measurement ?? 1.0,
      dateTime: _saleMoment(),
      items: items,
      recordedById: (_isEditMode && widget.sale!.recordedById.isNotEmpty)
          ? widget.sale!.recordedById
          : uid,
      recordedAt: _isEditMode ? widget.sale!.recordedAt : null,
      stockTracked: _tracksStock,
      isSynced: false,
      isDeleted: false,
    );

    if (_isEditMode) {
      await ref.read(saleProvider(widget.businessId).notifier).updateSale(sale);
    } else {
      await ref.read(saleProvider(widget.businessId).notifier).recordSale(sale);
    }
    if (!mounted) return;

    if (_saveAndAddAnother && !_isEditMode) {
      _resetForm();

      AppToast.success('Sale recorded');

      return;
    }

    Navigator.pop(context);
  }

  /// Shown instead of [_confirmOverStock] when the business setting
  /// "Allow sales beyond stock" is off.
  Future<void> _showStockBlocked(List<String> shortfalls) {
    return showAppDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text("Not enough stock"),
        content: Text(
          "${shortfalls.join('\n')}\n\nThis business doesn't allow sales "
          "beyond stock. Restock the product or lower the quantity.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text("OK"),
          ),
        ],
      ),
    );
  }

  Future<bool> _confirmOverStock(List<String> shortfalls) async {
    final result = await showAppDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text("Not enough stock"),
        content: Text(
          "${shortfalls.join('\n')}\n\nRecord the sale anyway? Stock will "
          "go below zero until you correct it in the product.",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("CANCEL"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("RECORD ANYWAY"),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  String get _currency =>
      ref.watch(singleBusinessProvider(widget.businessId)).value?.currency ??
      'PKR';

  static String _fmt(double v) =>
      v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final productState = ref.watch(productProvider(widget.businessId));
    final stockLevels =
        ref.watch(stockLevelsProvider(widget.businessId)).value ??
        const <String, double>{};

    productState.whenData((products) => _initializeEditData(products));

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      appBar: _buildHeader(theme),
      body: productState.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text("Error: $e")),
        data: (products) {
          final filteredProducts = products
              .where(
                (p) =>
                    p.isTheya == _isTheyaFilter &&
                    p.isAvailableForSale(stockLevels[p.id] ?? p.currentStock),
              )
              .toList();

          return Column(
            children: [
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  children: [
                    if (_readOnly) _buildReadOnlyNotice(theme),
                    IgnorePointer(
                      ignoring: _readOnly,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildSectionLabel("TRANSACTION DATE"),

                          _buildDatePicker(theme),

                          _buildSectionLabel("SELECT PRODUCTS"),

                          CategorySelector(
                            isTheya: _isTheyaFilter,
                            onChanged: (val) {
                              FocusScope.of(context).unfocus();

                              setState(() {
                                _isTheyaFilter = val;
                              });
                            },
                          ),

                          const SizedBox(height: 12),

                          _ProductDropdown(
                            key: ValueKey(_isTheyaFilter),
                            products: filteredProducts,
                            selectedIds: _basketItems
                                .map((e) => e.productId)
                                .toSet(),
                            onSelected: (product) {
                              final exists = _basketItems.any(
                                (e) => e.productId == product.id,
                              );

                              if (exists) return;

                              _basketItems.add(
                                _SaleBasketItem.fromProduct(product),
                              );
                              _onBasketChanged();
                            },
                          ),

                          _buildSectionLabel("BASKET"),

                          _buildBasket(theme, stockLevels),

                          _buildSectionLabel("COLLECTIVE BILLING"),

                          _buildBillingField(theme),

                          const SizedBox(height: 28),

                          if (_basketItems.isNotEmpty) _buildProfitCard(theme),

                          if (!_isEditMode) _buildBulkToggle(theme),
                        ],
                      ),
                    ),

                    const SizedBox(height: 40),
                  ],
                ),
              ),

              if (!_readOnly) _buildSubmitButton(theme, stockLevels),
            ],
          );
        },
      ),
    );
  }

  AppBar _buildHeader(ThemeData theme) {
    return AppBar(
      title: Text(
        !_isEditMode
            ? "RECORD SALE"
            : (_readOnly ? "SALE DETAILS" : "UPDATE SALE"),
        style: const TextStyle(
          fontWeight: FontWeight.w900,
          fontSize: 14,
          letterSpacing: 2,
        ),
      ),
      centerTitle: true,
      elevation: 0,
      backgroundColor: barColor(theme, theme.colorScheme.surface),
      actions: [
        if (_canDelete)
          IconButton(
            icon: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.red.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.delete_outline,
                color: Colors.red,
                size: 20,
              ),
            ),
            onPressed: () => _confirmDelete(context),
          ),
      ],
    );
  }

  void _confirmDelete(BuildContext context) {
    showAppDialog(
      context: context,
      builder: (_) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text("Remove Sale?"),
          content: const Text(
            "This sale will permanently be removed from your device and database.",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("CANCEL"),
            ),
            TextButton(
              onPressed: () {
                if (widget.sale != null) {
                  ref
                      .read(saleProvider(widget.businessId).notifier)
                      .deleteSale(widget.sale!.id, widget.businessId);
                }

                Navigator.pop(context);

                Navigator.pop(context);
              },
              child: const Text("DELETE", style: TextStyle(color: Colors.red)),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDatePicker(ThemeData theme) {
    return InkWell(
      onTap: () async {
        // Today in the business's zone (may be ahead of this phone's).
        final today = inBusinessZone(DateTime.now(), _offset);
        final d = await showDatePicker(
          context: context,
          builder: glassDialogBuilder,
          initialDate: _selectedDate,
          firstDate: DateTime(2020),
          lastDate: DateTime(today.year, today.month, today.day, 23, 59),
        );

        if (d != null) {
          setState(() {
            _selectedDate = DateTime(
              d.year,
              d.month,
              d.day,
              _selectedDate.hour,
              _selectedDate.minute,
              _selectedDate.second,
            );
            _dateChanged = true;
          });
        }
      },
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.3,
          ),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Icon(
              Icons.calendar_today,
              size: 18,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(width: 12),
            Text(
              DateFormat('EEEE, MMM d, yyyy').format(_selectedDate),
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBasket(ThemeData theme, Map<String, double> stockLevels) {
    if (_basketItems.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: theme.dividerColor.withValues(alpha: 0.1)),
        ),
        child: const Center(
          child: Text(
            "Basket is empty",
            style: TextStyle(color: Colors.grey, fontSize: 12),
          ),
        ),
      );
    }

    return Column(
      children: _basketItems.map((item) {
        final bool isLinear = item.isLinear;
        final showStock = _tracksStock && item.tracksStock;
        final allowed = _allowedStock(item.productId, stockLevels);
        final short = showStock && item.toItem().effectiveQuantity > allowed;

        return Container(
          margin: const EdgeInsets.only(bottom: 14),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: theme.colorScheme.primary.withValues(alpha: 0.06),
            ),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title.toUpperCase(),
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 12,
                          ),
                        ),
                        if (showStock)
                          Text(
                            "IN STOCK: ${_fmt(allowed < 0 ? 0 : allowed)}"
                            "${isLinear ? ' ${item.unitType}' : ''}",
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: short ? Colors.red : Colors.grey,
                            ),
                          ),
                      ],
                    ),
                  ),
                  GestureDetector(
                    onTap: () {
                      _basketItems.remove(item);
                      _onBasketChanged();
                      // Dispose after the frame that stops showing it.
                      WidgetsBinding.instance.addPostFrameCallback(
                        (_) => item.dispose(),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.red.withValues(alpha: 0.08),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        Icons.delete_outline,
                        color: Colors.redAccent,
                        size: 18,
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 18),

              Row(
                children: [
                  Expanded(
                    child: _inputCard(
                      theme,
                      label: "QUANTITY",
                      controller: item.qtyController,
                      onChanged: (_) => _onLineChanged(item),
                    ),
                  ),

                  if (isLinear) const SizedBox(width: 12),

                  if (isLinear)
                    Expanded(
                      child: _inputCard(
                        theme,
                        label: "MEASUREMENT (${item.unitType.toUpperCase()})",
                        controller: item.measurementController,
                        onChanged: (_) => _onLineChanged(item),
                      ),
                    ),
                ],
              ),

              const SizedBox(height: 12),

              _inputCard(
                theme,
                label: "PRICE ($_currency)",
                controller: item.priceController,
                onChanged: (_) => _onLineChanged(item, priceTyped: true),
              ),

              _buildLineHints(item.toItem()),

              if (isLinear) ...[
                const SizedBox(height: 18),

                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          "LINEAR MEASUREMENT",
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w900,
                            color: Colors.grey,
                          ),
                        ),
                        Text(
                          "${item.measurementController.text} ${item.unitType}",
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),

                    Slider(
                      value: (() {
                        final parsed =
                            parseAmount(item.measurementController.text) ?? 1;

                        return parsed.clamp(0.25, 20.0);
                      })(),
                      min: 0.25,
                      max: 20,
                      divisions: 79,
                      activeColor: theme.colorScheme.primary,
                      inactiveColor: theme.colorScheme.primary.withValues(
                        alpha: 0.15,
                      ),
                      onChanged: (v) {
                        HapticFeedback.selectionClick();
                        item.measurementController.text = v.toStringAsFixed(2);
                        _onLineChanged(item);
                      },
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildBillingField(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _inputCard(
          theme,
          label: "TOTAL BILL ($_currency)",
          controller: _billingController,
          onChanged: _spreadTotal,
        ),
        if (_basketItems.length > 1)
          const Padding(
            padding: EdgeInsets.only(top: 6, left: 4),
            child: Text(
              "The sum of the line prices. Changing it spreads the new "
              "total over the lines.",
              style: TextStyle(fontSize: 11, color: Colors.grey),
            ),
          ),
      ],
    );
  }

  /// Under a line's price: price per piece / metre, discount against the
  /// list price, and a below-cost warning for people who can see cost.
  Widget _buildLineHints(SaleItem line) {
    final unit = line.isLinear ? line.unitType : 'pc';
    final hints = <String>[
      if (line.effectiveQuantity > 0 && line.effectiveQuantity != 1)
        "≈ $_currency ${_fmt(line.unitPrice)} / $unit",
      if (line.discount > 0.005)
        "${_fmt(line.discount)} off list ${_fmt(line.totalMsrp)}"
      else if (line.discount < -0.005)
        "${_fmt(-line.discount)} above list ${_fmt(line.totalMsrp)}"
      else
        "At list price",
    ];
    final belowCost = _showProfit && line.lineTotal < line.totalCost - 0.005;

    return Padding(
      padding: const EdgeInsets.only(top: 8, left: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            hints.join(' • '),
            style: const TextStyle(fontSize: 11, color: Colors.grey),
          ),
          if (belowCost)
            Text(
              "Below cost ($_currency ${_fmt(line.totalCost)})",
              style: const TextStyle(
                fontSize: 11,
                color: Colors.red,
                fontWeight: FontWeight.w700,
              ),
            ),
        ],
      ),
    );
  }

  Widget _inputCard(
    ThemeData theme, {
    required String label,
    required TextEditingController controller,
    required Function(String) onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w900,
              color: Colors.grey,
              letterSpacing: 1,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            controller: controller,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: onChanged,
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18),
            decoration: const InputDecoration(
              border: InputBorder.none,
              isCollapsed: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProfitCard(ThemeData theme) {
    final healthy = _profit >= 0;
    // Total bill = profit + cost (see _recalculate).
    final discount = _totalMSRP - (_profit + _totalCost);

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.1)),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                "COLLECTIVE MSRP",
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w900,
                  color: Colors.grey,
                ),
              ),
              Text(
                "$_currency ${_totalMSRP.toStringAsFixed(0)}",
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Colors.grey,
                ),
              ),
            ],
          ),

          if (discount.abs() > 0.005) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  discount > 0 ? "DISCOUNT" : "ABOVE LIST",
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    color: Colors.grey,
                  ),
                ),
                Text(
                  "$_currency ${_fmt(discount.abs())}",
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: discount > 0 ? Colors.orange : Colors.green,
                  ),
                ),
              ],
            ),
          ],

          if (_showProfit) ...[
            const Divider(height: 28),

            Row(
              children: [
                _statBlock(
                  "YOUR COST",
                  "$_currency ${_totalCost.toStringAsFixed(0)}",
                  theme.colorScheme.onSurface,
                ),
                _statBlock(
                  healthy ? "NET PROFIT" : "NET LOSS",
                  "$_currency ${_profit.toStringAsFixed(0)}",
                  healthy ? Colors.green : Colors.red,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildReadOnlyNotice(ThemeData theme) {
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          Icon(Icons.lock_outline, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _canDelete
                  ? "You can't edit sales. You can delete this one today because you recorded it."
                  : "You can view this sale but not change it.",
              style: const TextStyle(fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _statBlock(String label, String value, Color color) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 9,
              fontWeight: FontWeight.w900,
              color: Colors.grey,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 16,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBulkToggle(ThemeData theme) {
    return SwitchListTile.adaptive(
      value: _saveAndAddAnother,
      onChanged: (v) {
        setState(() {
          _saveAndAddAnother = v;
        });
      },
      title: const Text(
        "Bulk Mode",
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
      ),
      secondary: Icon(Icons.layers_outlined, color: theme.colorScheme.primary),
      contentPadding: EdgeInsets.zero,
    );
  }

  Widget _buildSubmitButton(ThemeData theme, Map<String, double> stockLevels) {
    return Container(
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        MediaQuery.of(context).padding.bottom + 12,
      ),
      child: SizedBox(
        width: double.infinity,
        height: 58,
        child: ElevatedButton(
          onPressed: _basketItems.isEmpty ? null : () => _submit(stockLevels),
          style: ElevatedButton.styleFrom(
            backgroundColor: theme.colorScheme.primary,
            foregroundColor: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
          ),
          child: Text(
            _isEditMode ? "SAVE CHANGES" : "RECORD TRANSACTION",
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
        ),
      ),
    );
  }

  Widget _buildSectionLabel(String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8, top: 16),
      child: Text(
        label,
        style: const TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w900,
          color: Colors.grey,
          letterSpacing: 1.5,
        ),
      ),
    );
  }
}

/// One editable basket line. Prices are a snapshot: taken from the product
/// when it is added, or from the saved sale when editing.
class _SaleBasketItem {
  final String productId;
  final String title;
  final String unitType;
  final double unitCost;
  final double unitMsrp;
  final bool tracksStock;

  final TextEditingController qtyController;

  final TextEditingController measurementController;

  /// What the customer pays for this line.
  final TextEditingController priceController;

  /// True once the price was set by hand (typed, or from spreading the
  /// total). Until then it follows list price × quantity.
  bool priceEdited;

  _SaleBasketItem({
    required this.productId,
    required this.title,
    required this.unitType,
    required this.unitCost,
    required this.unitMsrp,
    required this.tracksStock,
    double quantity = 1,
    double measurement = 1,
    double? lineTotal,
  }) : qtyController = TextEditingController(
         text: quantity.toStringAsFixed(quantity % 1 == 0 ? 0 : 2),
       ),
       measurementController = TextEditingController(
         text: measurement.toStringAsFixed(2),
       ),
       priceController = TextEditingController(),
       priceEdited = lineTotal != null {
    priceController.text = _fmtAmount(
      lineTotal ??
          unitMsrp *
              (isLinearUnit(unitType) ? quantity * measurement : quantity),
    );
  }

  factory _SaleBasketItem.fromProduct(ProductModel product) {
    return _SaleBasketItem(
      productId: product.id,
      title: product.title,
      unitType: product.unitType,
      unitCost: product.retailPrice,
      unitMsrp: product.msrpPrice,
      tracksStock: product.tracksStock,
    );
  }

  factory _SaleBasketItem.fromItem(SaleItem item) {
    return _SaleBasketItem(
      productId: item.productId,
      title: item.title,
      unitType: item.unitType,
      unitCost: item.unitCost,
      unitMsrp: item.unitMsrp,
      tracksStock: item.tracksStock,
      quantity: item.quantity,
      measurement: item.measurement,
      lineTotal: item.lineTotal,
    );
  }

  bool get isLinear => isLinearUnit(unitType);

  /// Price follows list price × quantity until set by hand.
  void followListPrice() {
    if (priceEdited) return;
    priceController.text = _fmtAmount(toItem().totalMsrp);
  }

  SaleItem toItem() {
    return SaleItem(
      productId: productId,
      title: title,
      unitType: unitType,
      quantity: parseAmount(qtyController.text) ?? 0,
      measurement: isLinear
          ? (parseAmount(measurementController.text) ?? 0)
          : 1,
      unitCost: unitCost,
      unitMsrp: unitMsrp,
      tracksStock: tracksStock,
      lineTotal: parseAmount(priceController.text) ?? 0,
    );
  }

  void dispose() {
    qtyController.dispose();
    measurementController.dispose();
    priceController.dispose();
  }
}

String _fmtAmount(double v) =>
    v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

class _ProductDropdown extends StatefulWidget {
  final List<ProductModel> products;

  final Set<String> selectedIds;

  final Function(ProductModel) onSelected;

  const _ProductDropdown({
    super.key,
    required this.products,
    required this.selectedIds,
    required this.onSelected,
  });

  @override
  State<_ProductDropdown> createState() => _ProductDropdownState();
}

class _ProductDropdownState extends State<_ProductDropdown> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final products = [...widget.products];

    products.sort(
      (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
    );

    return DropdownButtonFormField<ProductModel>(
      initialValue: null,
      isExpanded: true,
      hint: const Text("Tap to add item...", style: TextStyle(fontSize: 13)),
      decoration: InputDecoration(
        filled: true,
        fillColor: theme.colorScheme.surfaceContainerHighest.withValues(
          alpha: 0.3,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        prefixIcon: const Icon(Icons.add_shopping_cart_rounded),
      ),
      items: products.map((p) {
        final alreadySelected = widget.selectedIds.contains(p.id);

        return DropdownMenuItem<ProductModel>(
          value: p,
          enabled: !alreadySelected,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  "${p.title.toUpperCase()} (${p.classification})",
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: alreadySelected ? Colors.grey : null,
                  ),
                ),
              ),
              if (alreadySelected)
                const Icon(Icons.check_circle, color: Colors.green, size: 16),
            ],
          ),
        );
      }).toList(),
      onChanged: (val) {
        if (val == null) return;

        widget.onSelected(val);

        Future.microtask(() {
          if (mounted) {
            setState(() {});
          }
        });
      },
    );
  }
}
