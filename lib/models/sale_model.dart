import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';

/// Meter and Gazz products are sold by length.
bool isLinearUnit(String unitType) => unitType == 'Meter' || unitType == 'Gazz';

/// One product line inside a sale, with the prices it was sold at.
///
/// Costs are a snapshot taken when the sale was recorded, so later price
/// changes (or deleting the product) never rewrite an old sale's profit.
class SaleItem {
  final String productId;
  final String title;
  final String unitType;

  /// Pieces sold.
  final double quantity;

  /// Length per piece for Meter/Gazz products, 1 for everything else.
  final double measurement;

  /// Cost (retail) price per unit at the time of sale.
  final double unitCost;

  /// List (MSRP) price per unit at the time of sale.
  final double unitMsrp;

  /// Whether this product's stock was counted when the sale was recorded
  /// ('Matching' products are unlimited and are not counted).
  final bool tracksStock;

  /// What the customer paid for this line. The sale's bill is the sum of
  /// its lines, so revenue per product is exact.
  final double lineTotal;

  const SaleItem({
    required this.productId,
    required this.title,
    required this.unitType,
    required this.quantity,
    required this.measurement,
    required this.unitCost,
    required this.unitMsrp,
    required this.tracksStock,
    required this.lineTotal,
  });

  bool get isLinear => isLinearUnit(unitType);

  /// Stock units this line consumes: pieces, or total length for Meter/Gazz.
  double get effectiveQuantity => isLinear ? quantity * measurement : quantity;

  double get totalCost => unitCost * effectiveQuantity;
  double get totalMsrp => unitMsrp * effectiveQuantity;

  /// Gross profit of this line (meaningful only when the cost is known).
  double get lineProfit => lineTotal - totalCost;

  /// Price per piece / per metre actually charged.
  double get unitPrice =>
      effectiveQuantity == 0 ? 0 : lineTotal / effectiveQuantity;

  /// How much below the list price this line was sold (negative = above).
  double get discount => totalMsrp - lineTotal;

  SaleItem copyWith({
    double? quantity,
    double? measurement,
    double? unitCost,
    double? lineTotal,
  }) {
    return SaleItem(
      productId: productId,
      title: title,
      unitType: unitType,
      quantity: quantity ?? this.quantity,
      measurement: measurement ?? this.measurement,
      unitCost: unitCost ?? this.unitCost,
      unitMsrp: unitMsrp,
      tracksStock: tracksStock,
      lineTotal: lineTotal ?? this.lineTotal,
    );
  }

  Map<String, dynamic> toMap() => {
    'productId': productId,
    'title': title,
    'unitType': unitType,
    'quantity': quantity,
    'measurement': measurement,
    'unitCost': unitCost,
    'unitMsrp': unitMsrp,
    'tracksStock': tracksStock,
    'lineTotal': lineTotal,
  };

  /// For Firestore: everything except the cost, which only the server
  /// stores (in `saleFinancials`, readable by people allowed to see it).
  Map<String, dynamic> toCloudMap() => toMap()..remove('unitCost');

  /// This line with its cost filled in from the private financials.
  SaleItem withUnitCost(double cost) => copyWith(unitCost: cost);

  /// Reads one line. [fallbackLineTotal] is used for lines recorded before
  /// line totals existed (see [parseItems]).
  factory SaleItem.fromMap(
    Map<String, dynamic> map, {
    double fallbackLineTotal = 0,
  }) {
    return SaleItem(
      productId: map['productId']?.toString() ?? '',
      title: map['title']?.toString() ?? '',
      unitType: map['unitType']?.toString() ?? 'Piece',
      quantity: (map['quantity'] as num?)?.toDouble() ?? 1.0,
      measurement: (map['measurement'] as num?)?.toDouble() ?? 1.0,
      unitCost: (map['unitCost'] as num?)?.toDouble() ?? 0.0,
      unitMsrp: (map['unitMsrp'] as num?)?.toDouble() ?? 0.0,
      tracksStock: map['tracksStock'] == true,
      lineTotal: (map['lineTotal'] as num?)?.toDouble() ?? fallbackLineTotal,
    );
  }

  /// Reads a sale's lines. Lines saved before line totals existed get one:
  /// a single line is the whole [bill]; several lines share the bill by
  /// list value (equally when there is no list value). Mirrors
  /// `lineTotals` in functions/src/ledger.js.
  static List<SaleItem> parseItems(Iterable<Map> raw, double bill) {
    final maps = [for (final m in raw) Map<String, dynamic>.from(m)];
    final lines = [for (final m in maps) SaleItem.fromMap(m)];
    final missing = [
      for (var i = 0; i < maps.length; i++)
        if (maps[i]['lineTotal'] is! num) i,
    ];
    if (missing.isEmpty) return lines;

    var known = 0.0;
    for (var i = 0; i < lines.length; i++) {
      if (!missing.contains(i)) known += lines[i].lineTotal;
    }
    final remaining = bill - known;
    final listValue = missing.fold<double>(
      0,
      (total, i) => total + lines[i].totalMsrp,
    );
    for (final i in missing) {
      final share = listValue > 0
          ? lines[i].totalMsrp / listValue
          : 1 / missing.length;
      lines[i] = lines[i].copyWith(lineTotal: remaining * share);
    }
    return lines;
  }
}

class SaleModel {
  final String id;
  final String businessId;
  final List<String> productIds;
  final List<String> productTitles;
  final double soldAtPrice;
  final double profit;

  /// Total pieces. Kept for older app versions and sales recorded before
  /// [items] existed; new code should read [items].
  final double quantity;

  /// Measurement of the first Meter/Gazz line (legacy, see [quantity]).
  final double measurement;
  final DateTime dateTime;

  /// Per-product lines. Empty for sales recorded before items existed.
  final List<SaleItem> items;

  /// UID of whoever recorded the sale (kept when it is edited).
  /// Empty for sales recorded before this was tracked.
  final String recordedById;

  /// When the sale was first recorded (not its [dateTime], which can be
  /// backdated). Decides "same day" for deleting own sales. Null for sales
  /// recorded before this was tracked.
  final DateTime? recordedAt;

  /// True when this sale adjusts product stock. Sales recorded before stock
  /// tracking existed stay false, so editing or deleting them never moves
  /// stock that was counted by hand.
  final bool stockTracked;

  /// Last local edit time, used to keep the newest edit when two devices
  /// change the same sale.
  final DateTime? updatedAt;

  /// Local only: the stock use the cloud currently reflects for this sale
  /// (productId -> units). Used to work out stock changes still waiting to
  /// be uploaded.
  final Map<String, double> syncedStock;

  final bool isSynced;
  final DateTime? lastSyncAttempt;
  final bool isDeleted;

  SaleModel({
    required this.id,
    required this.businessId,
    required this.productIds,
    required this.productTitles,
    required this.soldAtPrice,
    required this.profit,
    required this.quantity,
    required this.measurement,
    required this.dateTime,
    this.items = const [],
    this.recordedById = '',
    this.recordedAt,
    this.stockTracked = false,
    this.updatedAt,
    this.syncedStock = const {},
    required this.isSynced,
    this.lastSyncAttempt,
    required this.isDeleted,
  });

  /// Stock this sale consumes (productId -> units). Empty when the sale does
  /// not track stock or is deleted.
  Map<String, double> get stockEffects {
    if (!stockTracked || isDeleted) return const {};
    final effects = <String, double>{};
    for (final item in items) {
      if (!item.tracksStock || item.effectiveQuantity == 0) continue;
      effects[item.productId] =
          (effects[item.productId] ?? 0) + item.effectiveQuantity;
    }
    return effects;
  }

  /// Lines to use for per-product figures. Sales recorded before lines
  /// existed only kept totals: their products share the bill and cost
  /// equally, one line of [quantity] for a single product, 1 each otherwise.
  List<SaleItem> get summaryLines {
    if (items.isNotEmpty || productIds.isEmpty) return items;
    final n = productIds.length;
    final cost = (soldAtPrice - profit) / n;
    return [
      for (var i = 0; i < n; i++)
        () {
          final qty = n == 1 ? quantity : 1.0;
          return SaleItem(
            productId: productIds[i],
            title: i < productTitles.length ? productTitles[i] : '',
            unitType: 'Piece',
            quantity: qty,
            measurement: 1,
            unitCost: qty == 0 ? 0 : cost / qty,
            // List price unknown: counts as sold at list (no discount).
            unitMsrp: qty == 0 ? 0 : soldAtPrice / n / qty,
            tracksStock: false,
            lineTotal: soldAtPrice / n,
          );
        }(),
    ];
  }

  /// Short quantity text for lists, e.g. "3 pcs", "2 × 2.5 Meter", "3 items".
  String get quantityLabel {
    if (items.isEmpty) return _fmt(quantity);
    if (items.length > 1) return '${items.length} items';
    final item = items.first;
    if (item.isLinear) {
      final length = '${_fmt(item.measurement)} ${item.unitType}';
      return item.quantity == 1 ? length : '${_fmt(item.quantity)} × $length';
    }
    return '${_fmt(item.quantity)} pcs';
  }

  static String _fmt(double v) =>
      v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  SaleModel copyWith({
    String? id,
    String? businessId,
    List<String>? productIds,
    List<String>? productTitles,
    double? soldAtPrice,
    double? profit,
    double? quantity,
    double? measurement,
    DateTime? dateTime,
    List<SaleItem>? items,
    String? recordedById,
    DateTime? recordedAt,
    bool? stockTracked,
    DateTime? updatedAt,
    Map<String, double>? syncedStock,
    bool? isSynced,
    DateTime? lastSyncAttempt,
    bool? isDeleted,
  }) {
    return SaleModel(
      id: id ?? this.id,
      businessId: businessId ?? this.businessId,
      productIds: productIds ?? this.productIds,
      productTitles: productTitles ?? this.productTitles,
      soldAtPrice: soldAtPrice ?? this.soldAtPrice,
      profit: profit ?? this.profit,
      quantity: quantity ?? this.quantity,
      measurement: measurement ?? this.measurement,
      dateTime: dateTime ?? this.dateTime,
      items: items ?? this.items,
      recordedById: recordedById ?? this.recordedById,
      recordedAt: recordedAt ?? this.recordedAt,
      stockTracked: stockTracked ?? this.stockTracked,
      updatedAt: updatedAt ?? this.updatedAt,
      syncedStock: syncedStock ?? this.syncedStock,
      isSynced: isSynced ?? this.isSynced,
      lastSyncAttempt: lastSyncAttempt ?? this.lastSyncAttempt,
      isDeleted: isDeleted ?? this.isDeleted,
    );
  }

  // ===================== FIRESTORE =====================
  /// The sale as stored in Firestore. Carries no cost data: profit and unit
  /// costs are worked out by the server and kept in `saleFinancials`.
  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'businessId': businessId,
      'productIds': productIds,
      'productTitles': productTitles,
      'soldAtPrice': soldAtPrice,
      'quantity': quantity,
      'measurement': measurement,
      'dateTime': Timestamp.fromDate(dateTime),
      'items': items.map((i) => i.toCloudMap()).toList(),
      'recordedById': recordedById,
      'recordedAt': recordedAt != null ? Timestamp.fromDate(recordedAt!) : null,
      'stockTracked': stockTracked,
      'updatedAt': updatedAt != null ? Timestamp.fromDate(updatedAt!) : null,
    };
  }

  factory SaleModel.fromMap(Map<String, dynamic> map) {
    return SaleModel(
      id: map['id'] ?? '',
      businessId: map['businessId'] ?? '',
      productIds: map['productIds'] is List
          ? List<String>.from(map['productIds'])
          : [map['productId']?.toString() ?? ''],
      productTitles: map['productTitles'] is List
          ? List<String>.from(map['productTitles'])
          : [map['productTitle']?.toString() ?? ''],
      soldAtPrice: (map['soldAtPrice'] as num?)?.toDouble() ?? 0.0,
      profit: (map['profit'] as num?)?.toDouble() ?? 0.0,
      quantity: (map['quantity'] as num?)?.toDouble() ?? 1.0,
      measurement: (map['measurement'] as num?)?.toDouble() ?? 1.0,
      dateTime: (map['dateTime'] as Timestamp).toDate(),
      items: map['items'] is List
          ? SaleItem.parseItems(
              (map['items'] as List).whereType<Map>(),
              (map['soldAtPrice'] as num?)?.toDouble() ?? 0.0,
            )
          : const [],
      recordedById: map['recordedById']?.toString() ?? '',
      recordedAt: map['recordedAt'] is Timestamp
          ? (map['recordedAt'] as Timestamp).toDate()
          : null,
      stockTracked: map['stockTracked'] == true,
      updatedAt: map['updatedAt'] is Timestamp
          ? (map['updatedAt'] as Timestamp).toDate()
          : null,
      isSynced: true,
      lastSyncAttempt: null,
      isDeleted: false,
    );
  }

  /// Fills in cost and profit from the sale's private financials document
  /// (`saleFinancials/{id}`: `profit`, `itemCosts` productId -> unit cost).
  SaleModel withFinancials(Map<String, dynamic>? financials) {
    if (financials == null) return this;
    final costs = financials['itemCosts'];
    return copyWith(
      profit: (financials['profit'] as num?)?.toDouble() ?? profit,
      items: costs is Map
          ? [
              for (final item in items)
                item.withUnitCost(
                  (costs[item.productId] as num?)?.toDouble() ?? item.unitCost,
                ),
            ]
          : items,
    );
  }

  // ===================== LOCAL DB (SQLite) =====================
  Map<String, dynamic> toJsonDb() {
    return {
      'id': id,
      'businessId': businessId,
      // JSON so titles containing commas survive the round trip.
      'productIds': jsonEncode(productIds),
      'productTitles': jsonEncode(productTitles),
      'soldAtPrice': soldAtPrice,
      'profit': profit,
      'quantity': quantity,
      'measurement': measurement,
      'dateTime': dateTime.toIso8601String(),
      'items': jsonEncode(items.map((i) => i.toMap()).toList()),
      'recordedById': recordedById,
      'recordedAt': recordedAt?.toIso8601String(),
      'stockTracked': stockTracked ? 1 : 0,
      'updatedAt': updatedAt?.toIso8601String(),
      'syncedStock': jsonEncode(syncedStock),
      'isSynced': isSynced ? 1 : 0,
      'lastSyncAttempt': lastSyncAttempt?.toIso8601String(),
      'isDeleted': isDeleted ? 1 : 0,
    };
  }

  factory SaleModel.fromJsonDb(Map<String, dynamic> json) {
    return SaleModel(
      id: json['id'],
      businessId: json['businessId'] ?? '',
      productIds: _parseDbList(json['productIds'] ?? json['productId']),
      productTitles: _parseDbList(
        json['productTitles'] ?? json['productTitle'],
      ),
      soldAtPrice: (json['soldAtPrice'] as num?)?.toDouble() ?? 0.0,
      profit: (json['profit'] as num?)?.toDouble() ?? 0.0,
      quantity: (json['quantity'] as num?)?.toDouble() ?? 1.0,
      measurement: (json['measurement'] as num?)?.toDouble() ?? 1.0,
      dateTime: DateTime.parse(json['dateTime']),
      items: _parseItems(
        json['items'],
        (json['soldAtPrice'] as num?)?.toDouble() ?? 0.0,
      ),
      recordedById: json['recordedById']?.toString() ?? '',
      recordedAt: json['recordedAt'] != null
          ? DateTime.tryParse(json['recordedAt'].toString())
          : null,
      stockTracked: (json['stockTracked'] ?? 0) == 1,
      updatedAt: json['updatedAt'] != null
          ? DateTime.tryParse(json['updatedAt'].toString())
          : null,
      syncedStock: _parseStockMap(json['syncedStock']),
      isSynced: (json['isSynced'] ?? 0) == 1,
      lastSyncAttempt: json['lastSyncAttempt'] != null
          ? DateTime.parse(json['lastSyncAttempt'])
          : null,
      isDeleted: (json['isDeleted'] ?? 0) == 1,
    );
  }

  /// Reads a list column: JSON for new rows, comma-separated for old rows.
  static List<String> _parseDbList(dynamic value) {
    if (value == null) return [];
    if (value is List) return List<String>.from(value);
    final str = value.toString();
    if (str.isEmpty) return [];
    if (str.startsWith('[')) {
      try {
        return List<String>.from(jsonDecode(str) as List);
      } catch (_) {
        // Fall through to the legacy format.
      }
    }
    return str.split(',');
  }

  static List<SaleItem> _parseItems(dynamic value, double bill) {
    if (value == null || value.toString().isEmpty) return const [];
    try {
      return SaleItem.parseItems(
        (jsonDecode(value.toString()) as List).whereType<Map>(),
        bill,
      );
    } catch (_) {
      return const [];
    }
  }

  static Map<String, double> _parseStockMap(dynamic value) {
    if (value == null || value.toString().isEmpty) return const {};
    try {
      final decoded = jsonDecode(value.toString()) as Map;
      return {
        for (final e in decoded.entries)
          e.key.toString(): (e.value as num).toDouble(),
      };
    } catch (_) {
      return const {};
    }
  }
}
