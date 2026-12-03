import 'dart:developer' as dev;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:digital_munshi/cache/sync/sync_utils.dart';
import 'package:digital_munshi/helpers/constants.dart';
import 'package:digital_munshi/models/product_model.dart';

/// Outcome of uploading one product.
class ProductSyncResult {
  /// Product stock in the cloud after the transaction.
  final double cloudStock;

  /// False when the cloud had a newer edit of the product's details; those
  /// were kept and returned in [newerCloudProduct].
  final bool fieldsApplied;
  final ProductModel? newerCloudProduct;

  /// True when the pending stock adjustment is now in the cloud (applied by
  /// this call, or by an earlier attempt whose reply was lost).
  final bool adjustmentSettled;

  const ProductSyncResult({
    required this.cloudStock,
    required this.fieldsApplied,
    this.newerCloudProduct,
    required this.adjustmentSettled,
  });
}

class ProductService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  final String uid;

  ProductService({required this.uid});

  /// Path: businesses/{businessId}/products
  CollectionReference<Map<String, dynamic>> _productRef(String businessId) =>
      _firestore
          .collection(businessesCollection)
          .doc(businessId)
          .collection(productsCollection);

  /// Path: businesses/{businessId}/productCosts — cost prices, readable only
  /// by people who may see profit.
  CollectionReference<Map<String, dynamic>> _costRef(String businessId) =>
      _firestore
          .collection(businessesCollection)
          .doc(businessId)
          .collection(productCostsCollection);

  /// Uploads a product's details and any pending stock adjustment in one
  /// transaction. With [includeCosts] its cost price goes to productCosts
  /// in the same transaction.
  ///
  /// Stock is never written as a plain value: the adjustment is added to
  /// the cloud figure, so stock moved by sales on other devices is kept.
  /// Each adjustment carries an id stored on the product, so a retried
  /// upload is not applied twice.
  Future<ProductSyncResult> syncProduct(
    ProductModel product, {
    bool includeCosts = false,
  }) {
    final doc = _productRef(product.businessId).doc(product.id);
    final costDoc = _costRef(product.businessId).doc(product.id);

    return _firestore.runTransaction((tx) async {
      final snap = await tx.get(doc);
      final data = snap.data();

      final cloudStock = (data?['currentStock'] as num?)?.toDouble() ?? 0;
      final cloudUpdatedAt = data?['updatedAt'] is Timestamp
          ? (data!['updatedAt'] as Timestamp).toDate()
          : null;
      final cloudIsNewer =
          data != null && isNewerEdit(cloudUpdatedAt, product.updatedAt);

      final adjustmentId = product.stockAdjustmentId;
      final hasAdjustment =
          adjustmentId != null && product.pendingStockDelta != 0;
      final alreadyApplied =
          hasAdjustment && data?['lastStockAdjustmentId'] == adjustmentId;

      final update = <String, dynamic>{};
      if (!cloudIsNewer) update.addAll(product.toMap());

      var stock = cloudStock;
      if (hasAdjustment && !alreadyApplied) {
        stock = cloudStock + product.pendingStockDelta;
        update['currentStock'] = stock;
        update['lastStockAdjustmentId'] = adjustmentId;
      } else if (data == null) {
        update['currentStock'] = stock;
      }

      if (update.isNotEmpty) {
        tx.set(doc, update, SetOptions(merge: true));
      }
      if (includeCosts && !cloudIsNewer) {
        tx.set(costDoc, {
          'retailPrice': product.retailPrice,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      }

      return ProductSyncResult(
        cloudStock: stock,
        fieldsApplied: !cloudIsNewer,
        // The cloud copy carries no cost; keep the one we have.
        newerCloudProduct: cloudIsNewer
            ? ProductModel.fromMap({
                ...data,
                'id': snap.id,
                'retailPrice': product.retailPrice,
              })
            : null,
        adjustmentSettled: hasAdjustment,
      );
    });
  }

  /// All products of a business. Cost prices are merged in only with
  /// [includeCosts] (the reader must be allowed to see profit); otherwise
  /// they are 0.
  Future<List<ProductModel>> getBusinessProducts(
    String businessId, {
    bool includeCosts = false,
  }) async {
    try {
      final results = await Future.wait([
        _productRef(businessId).get(),
        if (includeCosts) _costRef(businessId).get(),
      ]);
      final costs = <String, Object?>{
        if (includeCosts)
          for (final d in results[1].docs) d.id: d.data()['retailPrice'],
      };
      return results[0].docs.map((doc) {
        return ProductModel.fromMap({
          ...doc.data(),
          'id': doc.id,
          if (costs.containsKey(doc.id)) 'retailPrice': costs[doc.id],
        });
      }).toList();
    } catch (err) {
      dev.log("Error fetching products: $err");
      throw Exception(err.toString());
    }
  }

  /// The cloud copy of one product (cost merged in with [includeCosts]),
  /// or null if it doesn't exist.
  Future<ProductModel?> getProduct(
    String businessId,
    String productId, {
    bool includeCosts = false,
  }) async {
    final snap = await _productRef(businessId).doc(productId).get();
    final data = snap.data();
    if (data == null) return null;
    final cost = includeCosts
        ? (await _costRef(businessId).doc(productId).get()).data()
        : null;
    return ProductModel.fromMap({
      ...data,
      'id': snap.id,
      if (cost != null) 'retailPrice': cost['retailPrice'],
    });
  }

  /// Deletes a product from the cloud, with its cost price when
  /// [includeCosts] (only people who may see costs can delete them).
  Future<bool> deleteProduct({
    required String businessId,
    required String productId,
    bool includeCosts = false,
  }) async {
    try {
      final batch = _firestore.batch()
        ..delete(_productRef(businessId).doc(productId));
      if (includeCosts) batch.delete(_costRef(businessId).doc(productId));
      await batch.commit();
      return true;
    } catch (e) {
      if (isPermissionDenied(e)) rethrow;
      dev.log("Cloud Delete Product Error: $e", name: "ProductService");
      return false;
    }
  }
}
