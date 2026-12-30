import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/helpers/stock_ledger.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/expense_model.dart';
import 'package:digital_munshi/models/product_model.dart';
import 'package:digital_munshi/models/sale_model.dart';
import 'package:digital_munshi/permissions/business_access.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/providers/expense_provider/expense_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi/providers/sale_provider/sale_provider.dart';
import 'package:digital_munshi/providers/user_provider/user_provider.dart';
import 'package:digital_munshi/views/business_views/activity_log_view.dart';
import 'package:digital_munshi/views/business_views/add_update_product_view.dart';
import 'package:digital_munshi/views/business_views/add_update_sale_view.dart';
import 'package:digital_munshi/views/business_views/business_dashboard_view/business_dashboard_view_model.dart'
    show inBusinessZone;
import 'package:digital_munshi/views/business_views/business_settings_view.dart';
import 'package:digital_munshi/views/business_views/expense_view/components/expense_categories.dart';
import 'package:digital_munshi/views/business_views/expense_view/components/expense_form_sheet.dart';
import 'package:digital_munshi/views/business_views/participants_management_view.dart';
import 'package:digital_munshi/web/business/business_form.dart';
import 'package:digital_munshi/web/dashboard/web_panel.dart';
import 'package:digital_munshi/web/dashboard/web_period.dart';
import 'package:digital_munshi/web/desktop_extras.dart';
import 'package:digital_munshi/web/web_section.dart';
import 'package:digital_munshi/web/widgets/web_side_panel.dart';
import 'package:digital_munshi/web/widgets/web_table.dart';

// This library is loaded after the dashboard (see web_home_page.dart), so
// the phone's forms don't slow down the first load.

final _number = NumberFormat('#,##0');
final _dateTime = DateFormat('d MMM yyyy, h:mm a');
final _sheetDate = DateFormat('yyyy-MM-dd HH:mm');
final _fileDate = DateFormat('yyyy-MM-dd');

String _count(int n, String one, String many) =>
    '${_number.format(n)} ${n == 1 ? one : many}';

String _quantity(double v) =>
    v % 1 == 0 ? _number.format(v) : v.toStringAsFixed(2);

/// "web-test-sales-2026-12-27".
String _fileName(BusinessModel business, String what) {
  final name = business.name
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return [
    if (name.isNotEmpty) name,
    what,
    _fileDate.format(DateTime.now()),
  ].join('-');
}

// ===================== FORMS =====================

void openSale(BuildContext context, String businessId, [SaleModel? sale]) =>
    showWebPanel(
      context,
      form: true,
      width: 540,
      builder: (_) => AddUpdateSaleView(businessId: businessId, sale: sale),
    );

void openProduct(
  BuildContext context,
  String businessId, [
  ProductModel? product,
]) => showWebPanel(
  context,
  form: true,
  builder: (_) =>
      AddUpdateProductView(businessId: businessId, product: product),
);

void openExpense(
  BuildContext context,
  String businessId, [
  ExpenseModel? expense,
]) => showWebPanel(
  context,
  form: true,
  title: expense == null ? 'New expense' : 'Expense',
  builder: (_) =>
      ExpenseFormSheet(businessId: businessId, existingExpense: expense),
);

void openBusinessForm(
  BuildContext context, {
  ValueChanged<String>? onCreated,
}) => showWebPanel(
  context,
  form: true,
  title: 'New business',
  builder: (_) => WebBusinessForm(onCreated: onCreated),
);

void openBusinessEdit(BuildContext context, BusinessModel business) =>
    showWebPanel(
      context,
      form: true,
      title: 'Edit business',
      builder: (_) => WebBusinessForm(business: business),
    );

void openBusinessSettings(BuildContext context, String businessId) =>
    showWebPanel(
      context,
      width: 560,
      builder: (_) => BusinessSettingsView(businessId: businessId),
    );

void openActivity(BuildContext context, String businessId) => showWebPanel(
  context,
  width: 560,
  builder: (_) => ActivityLogView(businessId: businessId),
);

/// Opens the form of the main button on [section]; on other pages, a sale's.
void openNew(
  BuildContext context,
  WebSection section,
  String businessId,
  BusinessAccess access,
) {
  final (allowed, open) = switch (section) {
    WebSection.products => (Permission.productsManage, openProduct),
    WebSection.expenses => (Permission.expensesCreate, openExpense),
    _ => (Permission.salesCreate, openSale),
  };
  if (access.can(allowed)) open(context, businessId);
}

// ===================== PAGES =====================

/// The page for [section], one of the business's own.
class BusinessPage extends StatelessWidget {
  final WebSection section;
  final BusinessModel business;
  final BusinessAccess access;
  final WebPeriod period;
  final String query;

  const BusinessPage({
    super.key,
    required this.section,
    required this.business,
    required this.access,
    required this.period,
    required this.query,
  });

  @override
  Widget build(BuildContext context) => switch (section) {
    WebSection.products => _ProductsPage(page: this),
    WebSection.expenses => _ExpensesPage(page: this),
    WebSection.team => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ParticipantsManagementView(businessId: business.id),
      ),
    ),
    _ => _SalesPage(page: this),
  };

  /// What a list covers, on paper.
  String get coverage => [
    business.name,
    if (section.hasPeriod) period.label(zoned(DateTime.now())),
    if (query.isNotEmpty) '“$query”',
  ].join(' · ');

  DateTime zoned(DateTime date) =>
      inBusinessZone(date, business.settings.utcOffsetMinutes);

  /// A column with the day and time, in the business's time zone.
  WebColumn<T> dateColumn<T>(DateTime Function(T row) dateOf) => WebColumn(
    'Date',
    flex: 3,
    text: (r) => _dateTime.format(zoned(dateOf(r))),
    sortBy: dateOf,
    export: (r) => _sheetDate.format(zoned(dateOf(r))),
  );

  WebColumn<T> moneyColumn<T>(
    String label,
    double Function(T row) amountOf, {
    Color? Function(T row)? color,
  }) => WebColumn(
    label,
    numeric: true,
    text: (r) => _number.format(amountOf(r).round()),
    sortBy: amountOf,
    export: amountOf,
    color: color,
  );
}

/// Names of the people who recorded something, as far as they're known.
Map<String, String> _names(WidgetRef ref, Iterable<String> ids) => {
  for (final id in {...ids})
    if (id.isNotEmpty) id: ref.watch(userProfileProvider(id)).value?.name ?? '',
};

/// Adds "Recorded by" and its filter.
class _People {
  final Map<String, String> names;
  final String? chosen;
  final ValueChanged<String?> onChanged;
  const _People(this.names, this.chosen, this.onChanged);

  String nameOf(String id) => names[id] ?? '';

  WebColumn<T> column<T>(String Function(T row) idOf) => WebColumn(
    'Recorded by',
    text: (r) => nameOf(idOf(r)),
    sortBy: (r) => nameOf(idOf(r)).toLowerCase(),
  );

  List<Widget> get filter => [
    if (names.length > 1)
      WebFilter<String?>(
        label: 'Recorded by',
        value: chosen,
        options: [
          (value: null, label: 'Everyone'),
          for (final e in names.entries)
            if (e.value.isNotEmpty) (value: e.key, label: e.value),
        ],
        onChanged: onChanged,
      ),
  ];
}

Widget _addButton(String label, VoidCallback onPressed) => Tooltip(
  message: DesktopExtras.app == null ? '' : 'Ctrl+N',
  child: FilledButton.icon(
    onPressed: onPressed,
    icon: const Icon(Icons.add_rounded, size: 18),
    label: Text(label),
  ),
);

class _SalesPage extends ConsumerStatefulWidget {
  final BusinessPage page;
  const _SalesPage({required this.page});

  @override
  ConsumerState<_SalesPage> createState() => _SalesPageState();
}

class _SalesPageState extends ConsumerState<_SalesPage> {
  String? _by;

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final id = page.business.id;
    final access = page.access;
    final all = ref.watch(saleProvider(id)).value ?? const <SaleModel>[];
    final people = _People(
      _names(ref, all.map((s) => s.recordedById)),
      _by,
      (by) => setState(() => _by = by),
    );
    final rows = [
      for (final s in all)
        if (page.period.contains(page.zoned(s.dateTime)) &&
            (_by == null || s.recordedById == _by) &&
            matchesSearch(page.query, saleTexts(s, people.names)))
          s,
    ];
    final profit = access.can(Permission.salesViewProfit);
    final currency = page.business.currency;
    double sum(double Function(SaleModel) of) =>
        rows.fold(0, (t, s) => t + of(s));

    return WebTable<SaleModel>(
      rows: rows,
      idOf: (s) => s.id,
      isUnsaved: (s) => !s.isSynced,
      descending: true,
      total: [
        _count(rows.length, 'sale', 'sales'),
        money(currency, sum((s) => s.soldAtPrice)),
        if (profit) 'profit ${money(currency, sum((s) => s.profit))}',
      ].join(' · '),
      columns: [
        page.dateColumn((s) => s.dateTime),
        WebColumn(
          'Products',
          flex: 4,
          text: saleTitle,
          sortBy: (s) => saleTitle(s).toLowerCase(),
        ),
        WebColumn('Quantity', text: (s) => s.quantityLabel),
        page.moneyColumn('Sold for', (s) => s.soldAtPrice),
        if (profit) page.moneyColumn('Profit', (s) => s.profit),
        people.column((s) => s.recordedById),
      ],
      summary: (s) => WebRowSummary(
        title: saleTitle(s),
        detail: _dateTime.format(page.zoned(s.dateTime)),
        value: _number.format(s.soldAtPrice.round()),
        valueDetail: profit
            ? 'profit ${_number.format(s.profit.round())}'
            : s.quantityLabel,
      ),
      filters: people.filter,
      action: access.can(Permission.salesCreate)
          ? _addButton('Record sale', () => openSale(context, id))
          : null,
      // Opens read-only for people who can't edit.
      onOpen: (s) => openSale(context, id, s),
      canDelete:
          access.can(Permission.salesDeleteAny) ||
              access.can(Permission.salesDeleteOwn)
          ? access.canDeleteSale
          : null,
      onDelete: (selected) async {
        final what = _count(selected.length, 'sale', 'sales');
        final ok = await confirmWeb(
          context,
          title: 'Delete $what?',
          text: "Their stock is given back. This can't be undone.",
          action: 'Delete',
        );
        if (!ok) return false;
        final n = await ref.read(saleProvider(id).notifier).deleteSales({
          for (final s in selected) s.id,
        }, id);
        AppToast.success('${_count(n, 'sale', 'sales')} deleted');
        return true;
      },
      rowAction: switch (DesktopExtras.app) {
        final app? => (
          icon: Icons.receipt_long_outlined,
          tooltip: 'Save receipt (PDF)',
          onPressed: (s) => app.saveReceipt(page.business, s),
        ),
        null => null,
      },
      report: (title: 'Sales', detail: page.coverage),
      exportName: _fileName(page.business, 'sales'),
      emptyText: all.isEmpty ? 'No sales yet' : 'No sales match',
    );
  }
}

String saleTitle(SaleModel s) {
  final titles = s.productTitles.where((t) => t.trim().isNotEmpty);
  return titles.isEmpty ? 'Sale' : titles.join(', ');
}

/// What a search looks through.
List<String?> saleTexts(SaleModel s, [Map<String, String> names = const {}]) =>
    [
      ...s.productTitles,
      s.soldAtPrice.toStringAsFixed(0),
      names[s.recordedById],
    ];

enum _Stock { all, low, soldOut }

class _ProductsPage extends ConsumerStatefulWidget {
  final BusinessPage page;
  const _ProductsPage({required this.page});

  @override
  ConsumerState<_ProductsPage> createState() => _ProductsPageState();
}

class _ProductsPageState extends ConsumerState<_ProductsPage> {
  _Stock _stock = _Stock.all;
  bool? _theya;

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final id = page.business.id;
    final all = ref.watch(productProvider(id)).value ?? const <ProductModel>[];
    // Sales that aren't uploaded yet have already taken their stock.
    final pending = pendingStockUse(
      (ref.watch(saleProvider(id)).value ?? const <SaleModel>[]).where(
        (s) => !s.isSynced,
      ),
    );
    final stock = {for (final p in all) p.id: availableStock(p, pending)};
    bool soldOut(ProductModel p) => p.tracksStock && stock[p.id]! <= 0;
    bool low(ProductModel p) =>
        p.tracksStock && !soldOut(p) && stock[p.id]! <= p.lowStockThreshold;

    final rows = [
      for (final p in all)
        if (matchesSearch(page.query, productTexts(p)) &&
            (_theya == null || p.isTheya == _theya) &&
            switch (_stock) {
              _Stock.all => true,
              _Stock.low => low(p),
              _Stock.soldOut => soldOut(p),
            })
          p,
    ];
    final costs = page.access.can(Permission.salesViewProfit);
    final manage = page.access.can(Permission.productsManage);
    final value = rows.fold<double>(
      0,
      (t, p) => p.tracksStock && stock[p.id]! > 0
          ? t + stock[p.id]! * p.retailPrice
          : t,
    );
    final unit = {
      for (final p in all) p.id: p.unitType == 'Piece' ? 'pcs' : p.unitType,
    };
    String status(ProductModel p) => !p.tracksStock
        ? 'Not counted'
        : soldOut(p)
        ? 'Sold out'
        : low(p)
        ? 'Low'
        : 'In stock';
    String amount(ProductModel p) =>
        p.tracksStock ? '${_quantity(stock[p.id]!)} ${unit[p.id]}' : '–';
    final colors = Theme.of(context).colorScheme;
    Color? tint(ProductModel p) => soldOut(p)
        ? colors.error
        : low(p)
        ? Colors.amber.shade400
        : null;

    return WebTable<ProductModel>(
      rows: rows,
      idOf: (p) => p.id,
      isUnsaved: (p) => !p.isSynced,
      total: [
        _count(rows.length, 'product', 'products'),
        if (costs) 'stock ${money(page.business.currency, value)} at cost',
      ].join(' · '),
      columns: [
        WebColumn(
          'Product',
          flex: 4,
          text: (p) => p.title,
          sortBy: (p) => p.title.toLowerCase(),
        ),
        WebColumn(
          'Type',
          text: (p) => p.classification,
          sortBy: (p) => p.classification,
        ),
        WebColumn(
          'Place',
          text: (p) => p.isTheya ? 'Theya' : 'Inside',
          sortBy: (p) => p.isTheya ? 'Theya' : 'Inside',
        ),
        if (costs) page.moneyColumn('Cost', (p) => p.retailPrice),
        page.moneyColumn('Price', (p) => p.msrpPrice),
        WebColumn(
          'Stock',
          numeric: true,
          text: amount,
          sortBy: (p) => p.tracksStock ? stock[p.id]! : double.infinity,
          export: (p) => p.tracksStock ? stock[p.id]! : '',
        ),
        WebColumn('Status', text: status, sortBy: status, color: tint),
      ],
      summary: (p) => WebRowSummary(
        title: p.title,
        detail: [
          p.classification,
          _number.format(p.msrpPrice.round()),
        ].join(' · '),
        value: amount(p),
        valueDetail: status(p),
        valueColor: tint(p),
      ),
      filters: [
        WebFilter(
          label: 'Stock',
          value: _stock,
          options: const [
            (value: _Stock.all, label: 'All'),
            (value: _Stock.low, label: 'Low'),
            (value: _Stock.soldOut, label: 'Sold out'),
          ],
          onChanged: (v) => setState(() => _stock = v),
        ),
        WebFilter<bool?>(
          label: 'Place',
          value: _theya,
          options: const [
            (value: null, label: 'All'),
            (value: true, label: 'Theya'),
            (value: false, label: 'Inside'),
          ],
          onChanged: (v) => setState(() => _theya = v),
        ),
      ],
      action: manage
          ? Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                if (DesktopExtras.app case final app?)
                  OutlinedButton.icon(
                    onPressed: () => app.importProducts(context, page.business),
                    icon: const Icon(Icons.upload_file_rounded, size: 18),
                    label: const Text('From Excel'),
                  ),
                _addButton('Add product', () => openProduct(context, id)),
              ],
            )
          : null,
      onOpen: manage ? (p) => openProduct(context, id, p) : null,
      canDelete: manage ? (_) => true : null,
      onDelete: (selected) async {
        final what = _count(selected.length, 'product', 'products');
        final ok = await confirmWeb(
          context,
          title: 'Delete $what?',
          text: "Sales already recorded keep them. This can't be undone.",
          action: 'Delete',
        );
        if (!ok) return false;
        final notifier = ref.read(productProvider(id).notifier);
        for (final p in selected) {
          await notifier.deleteProduct(p.id, id);
        }
        AppToast.success('$what deleted');
        return true;
      },
      report: (title: 'Products', detail: page.coverage),
      exportName: _fileName(page.business, 'products'),
      emptyText: all.isEmpty ? 'No products yet' : 'No products match',
    );
  }
}

List<String?> productTexts(ProductModel p) => [
  p.title,
  p.classification,
  p.isTheya ? 'Theya' : 'Inside',
  p.msrpPrice.toStringAsFixed(0),
];

class _ExpensesPage extends ConsumerStatefulWidget {
  final BusinessPage page;
  const _ExpensesPage({required this.page});

  @override
  ConsumerState<_ExpensesPage> createState() => _ExpensesPageState();
}

class _ExpensesPageState extends ConsumerState<_ExpensesPage> {
  String? _by;
  String? _category;

  @override
  Widget build(BuildContext context) {
    final page = widget.page;
    final id = page.business.id;
    final access = page.access;
    final all = ref.watch(expenseProvider(id)).value ?? const <ExpenseModel>[];
    final people = _People(
      _names(ref, all.map((e) => e.recordedById)),
      _by,
      (by) => setState(() => _by = by),
    );
    final categories = {for (final e in all) e.category}.toList()..sort();
    final rows = [
      for (final e in all)
        if (page.period.contains(page.zoned(e.dateTime)) &&
            (_by == null || e.recordedById == _by) &&
            (_category == null || e.category == _category) &&
            matchesSearch(page.query, expenseTexts(e, people.names)))
          e,
    ];

    return WebTable<ExpenseModel>(
      rows: rows,
      idOf: (e) => e.id,
      isUnsaved: (e) => !e.isSynced,
      descending: true,
      total: [
        _count(rows.length, 'expense', 'expenses'),
        money(page.business.currency, rows.fold(0, (t, e) => t + e.amount)),
      ].join(' · '),
      columns: [
        page.dateColumn((e) => e.dateTime),
        WebColumn(
          'Category',
          text: (e) => e.category,
          sortBy: (e) => e.category.toLowerCase(),
        ),
        WebColumn('Note', flex: 3, text: (e) => e.note ?? ''),
        page.moneyColumn('Amount', (e) => e.amount),
        people.column((e) => e.recordedById),
      ],
      summary: (e) => WebRowSummary(
        title: expenseTitle(e.category, e.note),
        detail: _dateTime.format(page.zoned(e.dateTime)),
        value: _number.format(e.amount.round()),
        valueDetail: people.nameOf(e.recordedById),
      ),
      filters: [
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
        ...people.filter,
      ],
      action: access.can(Permission.expensesCreate)
          ? _addButton('Add expense', () => openExpense(context, id))
          : null,
      onOpen: access.can(Permission.expensesEdit)
          ? (e) => openExpense(context, id, e)
          : null,
      canDelete:
          access.can(Permission.expensesDeleteAny) ||
              access.can(Permission.expensesDeleteOwn)
          ? access.canDeleteExpense
          : null,
      onDelete: (selected) async {
        final what = _count(selected.length, 'expense', 'expenses');
        final ok = await confirmWeb(
          context,
          title: 'Delete $what?',
          text: "This can't be undone.",
          action: 'Delete',
        );
        if (!ok) return false;
        final notifier = ref.read(expenseProvider(id).notifier);
        for (final e in selected) {
          await notifier.deleteExpense(e.id, id);
        }
        AppToast.success('$what deleted');
        return true;
      },
      report: (title: 'Expenses', detail: page.coverage),
      exportName: _fileName(page.business, 'expenses'),
      emptyText: all.isEmpty ? 'No expenses yet' : 'No expenses match',
    );
  }
}

List<String?> expenseTexts(
  ExpenseModel e, [
  Map<String, String> names = const {},
]) => [e.category, e.note, e.amount.toStringAsFixed(0), names[e.recordedById]];

/// What matches a search on the dashboard, a few of each.
class BusinessSearchResults extends ConsumerWidget {
  final BusinessModel business;
  final BusinessAccess access;
  final String query;

  /// Opens a page with the same search.
  final ValueChanged<WebSection> onSeeAll;

  const BusinessSearchResults({
    super.key,
    required this.business,
    required this.access,
    required this.query,
    required this.onSeeAll,
  });

  static const _shown = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = business.id;
    String date(DateTime d) => DateFormat(
      'd MMM yyyy',
    ).format(inBusinessZone(d, business.settings.utcOffsetMinutes));
    final sales = [
      for (final s in ref.watch(saleProvider(id)).value ?? const <SaleModel>[])
        if (matchesSearch(query, saleTexts(s))) s,
    ]..sort((a, b) => b.dateTime.compareTo(a.dateTime));
    final products = access.can(Permission.productsView)
        ? [
            for (final p
                in ref.watch(productProvider(id)).value ??
                    const <ProductModel>[])
              if (matchesSearch(query, productTexts(p))) p,
          ]
        : const <ProductModel>[];
    final expenses = access.can(Permission.expensesView)
        ? ([
            for (final e
                in ref.watch(expenseProvider(id)).value ??
                    const <ExpenseModel>[])
              if (matchesSearch(query, expenseTexts(e))) e,
          ]..sort((a, b) => b.dateTime.compareTo(a.dateTime)))
        : const <ExpenseModel>[];

    List<Widget> group<T>(
      WebSection section,
      List<T> found,
      (String, String, String) Function(T) texts,
      void Function(T)? open,
    ) => [
      if (found.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: WebPanel(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  ListTile(
                    dense: true,
                    leading: Icon(section.icon, size: 20),
                    title: Text(
                      section.label,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    trailing: TextButton(
                      onPressed: () => onSeeAll(section),
                      child: Text('See all (${_number.format(found.length)})'),
                    ),
                  ),
                  for (final item in found.take(_shown))
                    () {
                      final (title, detail, value) = texts(item);
                      return ListTile(
                        dense: true,
                        onTap: open == null ? null : () => open(item),
                        title: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(detail),
                        trailing: Text(value),
                      );
                    }(),
                ],
              ),
            ),
          ),
        ),
    ];

    final currency = business.currency;
    final groups = [
      ...group<ProductModel>(
        WebSection.products,
        products,
        (p) => (p.title, p.classification, money(currency, p.msrpPrice)),
        access.can(Permission.productsManage)
            ? (p) => openProduct(context, id, p)
            : null,
      ),
      ...group<SaleModel>(
        WebSection.sales,
        sales,
        (s) => (saleTitle(s), date(s.dateTime), money(currency, s.soldAtPrice)),
        (s) => openSale(context, id, s),
      ),
      ...group<ExpenseModel>(
        WebSection.expenses,
        expenses,
        (e) => (
          expenseTitle(e.category, e.note),
          date(e.dateTime),
          money(currency, e.amount),
        ),
        access.can(Permission.expensesEdit)
            ? (e) => openExpense(context, id, e)
            : null,
      ),
    ];
    if (groups.isEmpty) {
      return Center(
        child: Text(
          'Nothing matches “$query”',
          style: TextStyle(color: Theme.of(context).hintColor),
        ),
      );
    }
    return ListView(padding: const EdgeInsets.all(20), children: groups);
  }
}
