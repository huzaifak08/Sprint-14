import 'dart:developer' as dev;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:digital_munshi/components/app_toast.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/permissions/permission.dart';
import 'package:digital_munshi/providers/business_access_provider/business_access_provider.dart';
import 'package:digital_munshi/providers/product_provider/product_provider.dart';
import 'package:digital_munshi_windows/extras/windows_extras.dart';
import 'package:digital_munshi_windows/products/product_rows.dart';
import 'package:digital_munshi_windows/products/xlsx.dart';

/// Adds products from an Excel file: choose it, see what would be added, then
/// add.
class ImportProductsPage extends ConsumerStatefulWidget {
  final BusinessModel business;

  /// Lets the user choose a file; tests give their own.
  final Future<Uint8List?> Function() choose;
  const ImportProductsPage({
    super.key,
    required this.business,
    this.choose = _chooseFile,
  });

  static Future<Uint8List?> _chooseFile() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['xlsx'],
    );
    return files.firstOrNull?.readAsBytes();
  }

  @override
  ConsumerState<ImportProductsPage> createState() => _ImportProductsPageState();
}

class _ImportProductsPageState extends ConsumerState<ImportProductsPage> {
  static const _example = 'assets/products-example.xlsx';
  static const _mostRows = 1000;
  static final _number = NumberFormat('#,##0.##');

  List<ProductRow>? _rows;
  String? _problem;

  /// How many are added so far; null when not adding.
  int? _added;

  bool get _seesCosts => ref
      .read(businessAccessProvider(widget.business.id))
      .can(Permission.salesViewProfit);

  Future<void> _choose() async {
    List<ProductRow>? rows;
    String? problem;
    try {
      final file = await widget.choose();
      if (file == null || !mounted) return;
      final existing = await ref.read(
        productProvider(widget.business.id).future,
      );
      if (!mounted) return;
      rows = readProductRows(
        readXlsx(file),
        business: widget.business,
        existing: existing,
        withCosts: _seesCosts,
      );
      if (rows.length > _mostRows) {
        rows = null;
        problem = 'At most ${_number.format(_mostRows)} products at a time.';
      }
    } on FormatException catch (e) {
      problem = e.message == 'Not an Excel file'
          ? "This file can't be read. In Excel, save it as an Excel "
                'Workbook (.xlsx).'
          : e.message;
    } catch (e) {
      dev.log('Reading the Excel file failed: $e', name: 'Windows');
      problem = "This file can't be opened. Is it open in Excel?";
    }
    if (!mounted) return;
    setState(() {
      _rows = rows;
      _problem = problem;
    });
  }

  Future<void> _add(List<ProductRow> rows) async {
    final notifier = ref.read(productProvider(widget.business.id).notifier);
    setState(() => _added = 0);
    try {
      for (final row in rows) {
        await notifier.addProduct(row.product, initialStock: row.stock);
        if (mounted) setState(() => _added = _added! + 1);
      }
    } catch (e) {
      dev.log('Adding products failed: $e', name: 'Windows');
      AppToast.error('Not all products were added. Choose the file again.');
      if (mounted) {
        setState(() {
          _added = null;
          _rows = null;
        });
      }
      return;
    }
    AppToast.success('${_products(rows.length)} added');
    if (mounted) Navigator.pop(context);
  }

  static String _products(int n) =>
      '${_number.format(n)} ${n == 1 ? 'product' : 'products'}';

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final good = [
      for (final r in rows ?? const <ProductRow>[])
        if (r.problem == null) r,
    ];
    final adding = _added != null;
    return PopScope(
      canPop: !adding,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          automaticallyImplyLeading: false,
          title: const Text('Add products from Excel'),
          actions: [
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.close_rounded),
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 16,
            children: [
              if (rows == null) _help(context) else _found(context, rows, good),
              if (rows != null)
                Expanded(
                  child: ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (context, i) => _row(context, rows[i]),
                  ),
                )
              else
                const Spacer(),
              Row(
                spacing: 12,
                children: [
                  OutlinedButton(
                    onPressed: adding ? null : _choose,
                    child: Text(
                      rows == null ? 'Choose file' : 'Choose another file',
                    ),
                  ),
                  if (rows == null)
                    TextButton(
                      onPressed: _saveExample,
                      child: const Text('Save an example file'),
                    ),
                  const Spacer(),
                  if (good.isNotEmpty)
                    FilledButton(
                      onPressed: adding ? null : () => _add(good),
                      child: Text(
                        adding
                            ? 'Adding $_added of ${good.length}'
                            : 'Add ${_products(good.length)}',
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _saveExample() => saveFile(
    'products-example.xlsx',
    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    () async => Uint8List.sublistView(await rootBundle.load(_example)),
  );

  Widget _help(BuildContext context) {
    final muted = TextStyle(color: Theme.of(context).hintColor);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        Text(
          'One product per row. The first row says what is in each column: '
          'Product, Price${_seesCosts ? ', Cost' : ''}, and if you like Stock, '
          'Type, Unit and Place.',
        ),
        Text(
          'You see what will be added first. Products that you already have '
          'stay as they are.',
          style: muted,
        ),
        if (_problem case final problem?)
          Text(
            problem,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }

  Widget _found(
    BuildContext context,
    List<ProductRow> rows,
    List<ProductRow> good,
  ) {
    final left = rows.length - good.length;
    return Text(
      [
        '${_products(good.length)} to add',
        if (left > 0) '${_number.format(left)} left out',
      ].join(' · '),
      style: const TextStyle(fontWeight: FontWeight.w700),
    );
  }

  Widget _row(BuildContext context, ProductRow row) {
    final p = row.product;
    final colors = Theme.of(context).colorScheme;
    final problem = row.problem;
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        problem == null ? Icons.check_rounded : Icons.block_rounded,
        color: problem == null ? colors.primary : colors.error,
      ),
      title: Text(
        p.title.isEmpty ? 'Row ${row.number}' : p.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        problem == null
            ? [
                p.classification,
                p.unitType,
                p.isTheya ? 'Theya' : 'Inside',
                if (p.tracksStock) 'stock ${_number.format(row.stock)}',
              ].join(' · ')
            : 'Row ${row.number}: $problem',
        style: problem == null ? null : TextStyle(color: colors.error),
      ),
      trailing: problem != null
          ? null
          : Text(
              [
                _number.format(p.msrpPrice),
                if (_seesCosts) 'cost ${_number.format(p.retailPrice)}',
              ].join('\n'),
              textAlign: TextAlign.end,
            ),
    );
  }
}
