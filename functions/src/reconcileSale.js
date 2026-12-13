const { FieldValue } = require('firebase-admin/firestore');
const {
  stockEffects,
  stockDelta,
  appliedStock,
  lineTotals,
  computeFinancials,
  hasCostFields,
  stripItemCosts,
} = require('./ledger');

const num = (v) => (typeof v === 'number' && Number.isFinite(v) ? v : 0);

/**
 * Brings product stock and the sale's private financials in line with the
 * sale as it is NOW.
 *
 * Reads the sale fresh inside a transaction instead of trusting the event,
 * so it is safe however often and in whatever order triggers arrive:
 * stock moves by (wanted - already applied), and the applied amount is
 * stored in `saleFinancials/{saleId}` together with cost and profit.
 *
 * Cost data lives only in `saleFinancials` (readable by people allowed to
 * see profit); any cost fields found on the sale itself are removed.
 */
async function reconcileSale(db, businessId, saleId) {
  const business = db.collection('businesses').doc(businessId);
  const saleRef = business.collection('sales').doc(saleId);
  const finRef = business.collection('saleFinancials').doc(saleId);

  return db.runTransaction(async (tx) => {
    const [businessSnap, saleSnap, finSnap] = await Promise.all([
      tx.get(business), tx.get(saleRef), tx.get(finRef),
    ]);
    const sale = saleSnap.exists ? saleSnap.data() : null;
    const fin = finSnap.exists ? finSnap.data() : null;

    // Business gone or being deleted: write nothing (a record written now
    // would outlive the deletion), just clear what this sale left.
    if (!businessSnap.exists || businessSnap.get('deletedAt')) {
      if (fin) tx.delete(finRef);
      return { skipped: 'business deleted', delta: {} };
    }

    const desired = stockEffects(sale);
    const delta = stockDelta(appliedStock(sale, fin), desired);

    // ---- reads (a transaction needs all of them before any write) ----
    const deltaIds = Object.keys(delta);
    const productSnaps = await Promise.all(
      deltaIds.map((id) => tx.get(business.collection('products').doc(id))),
    );

    const previousCosts = (fin && fin.itemCosts) || {};
    const newIds = sale && Array.isArray(sale.items)
      ? [...new Set(sale.items.map((i) => i && i.productId).filter(Boolean))]
          .filter((id) => !(id in previousCosts))
      : [];
    const costSnaps = await Promise.all(
      newIds.map((id) => tx.get(business.collection('productCosts').doc(id))),
    );
    const currentCosts = {};
    costSnaps.forEach((snap, i) => {
      const cost = snap.exists ? snap.get('retailPrice') : undefined;
      if (typeof cost === 'number') currentCosts[newIds[i]] = cost;
    });

    // ---- writes ----
    productSnaps.forEach((snap, i) => {
      if (!snap.exists) return; // deleted product: nothing to adjust
      const current = snap.get('currentStock');
      const stock = typeof current === 'number' ? current : 0;
      tx.update(snap.ref, { currentStock: stock - delta[deltaIds[i]] });
    });

    if (!sale) {
      if (fin) tx.delete(finRef);
      return { deleted: true, delta };
    }

    const money = computeFinancials(
      sale,
      previousCosts,
      currentCosts,
      fin && typeof fin.profit === 'number' ? fin.profit : undefined,
    );
    tx.set(finRef, {
      revenue: money.revenue,
      profit: money.profit,
      totalCost: money.totalCost,
      itemCosts: money.itemCosts,
      itemProfits: money.itemProfits,
      appliedStock: desired,
      updatedAt: FieldValue.serverTimestamp(),
    });

    const saleFix = {};
    if (hasCostFields(sale)) {
      saleFix.profit = FieldValue.delete();
      saleFix.items = stripItemCosts(sale.items);
    }
    // The lines are the bill: correct a total that doesn't add up.
    if (lineTotals(sale).explicit && Math.abs(num(sale.soldAtPrice) - money.revenue) > 0.005) {
      saleFix.soldAtPrice = money.revenue;
    }
    if (Object.keys(saleFix).length) tx.update(saleRef, saleFix);

    return { deleted: false, delta, profit: money.profit };
  });
}

module.exports = { reconcileSale };
