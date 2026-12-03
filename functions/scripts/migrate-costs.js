/* One-time migration: move cost data out of documents every team member
 * can read, into documents only people allowed to see profit can read.
 *
 *   products/{id}.retailPrice           -> productCosts/{id}.retailPrice
 *   sales/{id}.profit, items[].unitCost -> saleFinancials/{id}
 *
 * saleFinancials.appliedStock is set to each sale's current stock use: that
 * stock was already moved by the phone that recorded the sale, so the sale
 * trigger must not move it again.
 *
 * Safe to run more than once (already-migrated documents are skipped).
 *
 * Run with credentials for the project, e.g.:
 *   gcloud auth application-default login
 *   GOOGLE_CLOUD_PROJECT=sprint14-d3ab2 npm run migrate:costs            # dry run
 *   GOOGLE_CLOUD_PROJECT=sprint14-d3ab2 npm run migrate:costs -- --write
 */
const { initializeApp } = require('firebase-admin/app');
const { getFirestore, FieldValue } = require('firebase-admin/firestore');
const { stockEffects, stripItemCosts } = require('../src/ledger');

const WRITE = process.argv.includes('--write');

initializeApp();
const db = getFirestore();

/** Commits in chunks (a batch holds at most 500 writes). */
class Writer {
  constructor() {
    this.batch = db.batch();
    this.count = 0;
    this.total = 0;
  }
  async add(fn) {
    fn(this.batch);
    this.count += 1;
    this.total += 1;
    if (this.count >= 200) await this.flush();
  }
  async flush() {
    if (this.count > 0 && WRITE) await this.batch.commit();
    this.batch = db.batch();
    this.count = 0;
  }
}

function salesCosts(sale) {
  const itemCosts = {};
  let totalCost = 0;
  for (const item of Array.isArray(sale.items) ? sale.items : []) {
    if (!item || !item.productId) continue;
    const cost = typeof item.unitCost === 'number' ? item.unitCost : 0;
    if (!(item.productId in itemCosts)) itemCosts[item.productId] = cost;
    const qty = typeof item.quantity === 'number' ? item.quantity : 1;
    const length = typeof item.measurement === 'number' ? item.measurement : 1;
    const linear = item.unitType === 'Meter' || item.unitType === 'Gazz';
    totalCost += cost * (linear ? qty * length : qty);
  }
  const revenue = typeof sale.soldAtPrice === 'number' ? sale.soldAtPrice : 0;
  const profit = typeof sale.profit === 'number' ? sale.profit : revenue - totalCost;
  // Sales without item lines only know their total profit.
  if (!Array.isArray(sale.items) || sale.items.length === 0) {
    totalCost = revenue - profit;
  }
  return { revenue, profit, totalCost, itemCosts };
}

async function migrateBusiness(businessRef, writer, stats) {
  const products = await businessRef.collection('products').get();
  for (const doc of products.docs) {
    const data = doc.data();
    if (!('retailPrice' in data)) continue;
    stats.products += 1;
    await writer.add((b) => {
      b.set(
        businessRef.collection('productCosts').doc(doc.id),
        { retailPrice: data.retailPrice ?? 0, updatedAt: FieldValue.serverTimestamp() },
        { merge: true },
      );
      b.update(doc.ref, { retailPrice: FieldValue.delete() });
    });
  }

  const sales = await businessRef.collection('sales').get();
  for (const doc of sales.docs) {
    const sale = doc.data();
    const finRef = businessRef.collection('saleFinancials').doc(doc.id);
    const hasCosts =
      'profit' in sale ||
      (Array.isArray(sale.items) && sale.items.some((i) => i && 'unitCost' in i));
    if (!hasCosts) continue;
    stats.sales += 1;
    const money = salesCosts(sale);
    // Written in the same batch, so the trigger sees financials first.
    await writer.add((b) => {
      b.set(finRef, {
        ...money,
        appliedStock: stockEffects(sale),
        updatedAt: FieldValue.serverTimestamp(),
      });
      b.update(doc.ref, {
        profit: FieldValue.delete(),
        items: stripItemCosts(sale.items ?? []),
      });
    });
  }
}

async function main() {
  const stats = { businesses: 0, products: 0, sales: 0 };
  const writer = new Writer();
  const businesses = await db.collection('businesses').get();
  for (const business of businesses.docs) {
    stats.businesses += 1;
    await migrateBusiness(business.ref, writer, stats);
  }
  await writer.flush();
  console.log(WRITE ? 'Migrated:' : 'Dry run (pass --write to apply):', stats);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
