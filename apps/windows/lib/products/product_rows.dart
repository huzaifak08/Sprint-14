import 'package:uuid/uuid.dart';
import 'package:digital_munshi/helpers/number_input.dart';
import 'package:digital_munshi/models/business_model.dart';
import 'package:digital_munshi/models/product_model.dart';
import 'package:digital_munshi/models/sale_model.dart' show isLinearUnit;

/// One row of the file: a product to add, or why it can't be.
class ProductRow {
  /// As Excel counts them.
  final int number;
  final ProductModel product;
  final double stock;
  final String? problem;
  const ProductRow(this.number, this.product, this.stock, this.problem);
}

/// The columns, and the headings they are known by. First what the app's own
/// export of products uses.
const _headings = {
  'title': ['product', 'name', 'title', 'item', 'product name'],
  'price': ['price', 'sale price', 'selling price', 'msrp', 'rate'],
  'cost': ['cost', 'our cost', 'cost price', 'purchase price', 'buying price'],
  'stock': ['stock', 'quantity', 'qty', 'pieces'],
  'type': ['type', 'stock behavior'],
  'unit': ['unit'],
  'place': ['place', 'category'],
};

/// Reads a sheet's [rows] with the rules of the product form. Throws a
/// [FormatException] in plain words when the sheet can't be used at all.
///
/// Costs are left out unless this person may see them ([withCosts]).
List<ProductRow> readProductRows(
  List<List<String>> rows, {
  required BusinessModel business,
  required Iterable<ProductModel> existing,
  required bool withCosts,
}) {
  // A title or an empty row may come first.
  final start = rows.indexWhere((r) => _columns(r).containsKey('title'));
  final columns = start < 0 ? const <String, int>{} : _columns(rows[start]);
  if (!columns.containsKey('price')) {
    throw const FormatException(
      'The first row needs the headings "Product" and "Price".',
    );
  }

  String key(String title, bool theya) =>
      '$theya ${title.trim().toLowerCase()}';
  final taken = {for (final p in existing) key(p.title, p.isTheya)};
  final found = <ProductRow>[];
  for (final (i, row) in rows.indexed.skip(start + 1)) {
    if (row.every((c) => c.isEmpty)) continue;
    String cell(String column) {
      final at = columns[column];
      return at == null ? '' : row.elementAtOrNull(at) ?? '';
    }

    /// The choice that the cell names, [or] that when it's empty. Null if it
    /// names something else.
    String? choice(String column, List<String> choices, String or) {
      final text = cell(column).toLowerCase();
      if (text.isEmpty) return or;
      return choices.where((c) => c.toLowerCase() == text).firstOrNull;
    }

    final title = cell('title');
    final price = parseAmount(cell('price'));
    final cost = withCosts ? parseAmount(cell('cost')) : 0.0;
    final unit = choice('unit', const ['Piece', 'Meter', 'Gazz'], 'Piece');
    final type = choice('type', const [
      'Fixed',
      'Open',
      'Matching',
    ], unit != null && isLinearUnit(unit) ? 'Open' : 'Fixed');
    final place = choice('place', const [
      'Theya',
      'Inside',
    ], business.settings.defaultTheya ? 'Theya' : 'Inside');
    final counted = type != 'Matching';
    final stock = !counted || cell('stock').isEmpty
        ? 0.0
        : parseAmount(cell('stock'));

    final theya = place == 'Theya';
    final problem = title.isEmpty
        ? 'No name'
        : price == null || price < 0
        ? 'The price is not a number'
        : cost == null || cost < 0
        ? 'The cost is not a number'
        : withCosts && price < cost
        ? 'The price is below the cost'
        : stock == null || stock < 0
        ? 'The stock is not a number'
        : unit == null
        ? 'The unit must be Piece, Meter or Gazz'
        : type == null
        ? 'The type must be Fixed, Open or Matching'
        : place == null
        ? 'The place must be Theya or Inside'
        : !taken.add(key(title, theya))
        ? 'Already there, with the same name'
        : null;
    found.add(
      ProductRow(
        i + 1,
        ProductModel(
          id: const Uuid().v4(),
          businessId: business.id,
          title: title,
          isTheya: theya,
          classification: type ?? 'Fixed',
          retailPrice: cost ?? 0,
          msrpPrice: price ?? 0,
          unitType: unit ?? 'Piece',
          currentStock: 0,
          isSynced: false,
          isDeleted: false,
        ),
        stock ?? 0,
        problem,
      ),
    );
  }
  if (found.isEmpty) {
    throw const FormatException('There are no products below the headings.');
  }
  return found;
}

Map<String, int> _columns(List<String> row) => {
  for (final MapEntry(key: column, value: names) in _headings.entries)
    if (row.indexWhere((c) => names.contains(c.toLowerCase())) case final at
        when at >= 0)
      column: at,
};
