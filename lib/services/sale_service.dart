import 'dart:developer' as dev;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/cache/sync/sync_utils.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/helpers/stock_ledger.dart';
import 'package:digital_munshi/models/sale_model.dart';

/// Outcome of uploading one sale.
class SaleSyncResult {
  /// False when the cloud already had a newer edit of this sale; the local
  /// change was dropped and [newerCloudSale] should replace it.
  final bool applied;
  final SaleModel? newerCloudSale;

  /// How the server will move stock for this upload (productId -> units
  /// used; negative gives stock back). Applied to the local stock mirror
  /// straight away so stock looks right before the next refresh.
  final Map<String, double> stockDelta;

  /// Stock use the cloud reflects for this sale once the server has run.
  final Map<String, double> syncedStock;

  const SaleSyncResult({
    required this.applied,
    this.newerCloudSale,
    this.stockDelta = const {},
    this.syncedStock = const {},
  });
}

class SaleService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final String uid;

  SaleService({required this.uid});

  CollectionReference<Map<String, dynamic>> _saleRef(String businessId) =>
      _firestore
          .collection(businessesCollection)
          .doc(businessId)
          .collection(salesCollection);

  CollectionReference<Map<String, dynamic>> _financialsRef(String businessId) =>
      _firestore
          .collection(businessesCollection)
          .doc(businessId)
          .collection(saleFinancialsCollection);

  /// Uploads (or deletes, when `sale.isDeleted`) a sale.
  ///
  /// Only the sale itself is written: the `onSaleWritten` Cloud Function
  /// moves product stock and works out cost and profit on the server, so
  /// phones never write stock or costs for sales.
  ///
  /// If the cloud copy was edited more recently than [sale], nothing is
  /// written and the newer cloud copy is returned instead. Throws (e.g.
  /// `permission-denied`) when the rules refuse the change.
  Future<SaleSyncResult> syncSale(SaleModel sale) {
    final saleDoc = _saleRef(sale.businessId).doc(sale.id);

    return _firestore.runTransaction((tx) async {
      final snap = await tx.get(saleDoc);
      final data = snap.data();
      final cloudSale = data == null
          ? null
          : SaleModel.fromMap({...data, 'id': snap.id});

      if (cloudSale != null &&
          isNewerEdit(cloudSale.updatedAt, sale.updatedAt)) {
        return SaleSyncResult(applied: false, newerCloudSale: cloudSale);
      }

      final after = sale.stockEffects; // empty when deleted

      // This very edit is already in the cloud: an earlier upload went
      // through but its reply was lost. Writing it again would count as an
      // edit (needing sales.edit) and be refused for staff.
      if (!sale.isDeleted && isSameEdit(cloudSale?.updatedAt, sale.updatedAt)) {
        return SaleSyncResult(
          applied: true,
          // What the server moved for it, from what this phone last knew.
          stockDelta: stockDelta(sale.syncedStock, after),
          syncedStock: after,
        );
      }

      final delta = stockDelta(
        cloudSale?.stockEffects ?? const <String, double>{},
        after,
      );

      if (sale.isDeleted) {
        if (snap.exists) tx.delete(saleDoc);
      } else if (!snap.exists) {
        // New sale: stamped by the server as recorded by me, now. The rules
        // check both, so "same day" can't be faked by a device clock.
        tx.set(saleDoc, {
          ...sale.toMap(),
          'recordedById': uid,
          'recordedAt': FieldValue.serverTimestamp(),
          'stockByServer': true,
        });
      } else {
        // Edit: who recorded it, when, and how its stock is handled stay
        // as they are in the cloud.
        tx.set(
          saleDoc,
          sale.toMap()
            ..remove('recordedById')
            ..remove('recordedAt'),
          SetOptions(merge: true),
        );
      }

      return SaleSyncResult(
        applied: true,
        stockDelta: snap.exists || !sale.isDeleted ? delta : const {},
        syncedStock: after,
      );
    });
  }

  /// Every sale of the business, newest first. With [includeFinancials]
  /// (people allowed to see profit) each sale gets its cost and profit
  /// from `saleFinancials`; otherwise profit and costs are 0.
  Future<List<SaleModel>> getBusinessSales(
    String businessId, {
    bool includeFinancials = false,
  }) async {
    try {
      final results = await Future.wait([
        _saleRef(businessId).orderBy('dateTime', descending: true).get(),
        if (includeFinancials) _financialsRef(businessId).get(),
      ]);
      final financials = includeFinancials
          ? {for (final d in results[1].docs) d.id: d.data()}
          : const <String, Map<String, dynamic>>{};
      return results[0].docs.map((doc) {
        return SaleModel.fromMap({
          ...doc.data(),
          'id': doc.id,
        }).withFinancials(financials[doc.id]);
      }).toList();
    } catch (err) {
      dev.log("Error fetching sales: $err", name: "SaleService");
      rethrow;
    }
  }

  /// The cloud copy of one sale, or null if it doesn't exist.
  Future<SaleModel?> getSale(String businessId, String saleId) async {
    final snap = await _saleRef(businessId).doc(saleId).get();
    final data = snap.data();
    return data == null ? null : SaleModel.fromMap({...data, 'id': snap.id});
  }
}
