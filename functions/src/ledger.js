// Pure sale maths shared by the sale trigger and the cost migration.
// Mirrors lib/models/sale_model.dart and lib/helpers/stock_ledger.dart:
// keep the two in step.

const EPS = 1e-9;

/** Meter and Gazz products are sold by length. */
function isLinear(unitType) {
  return unitType === 'Meter' || unitType === 'Gazz';
}

function num(v, fallback = 0) {
  return typeof v === 'number' && Number.isFinite(v) ? v : fallback;
}

/** Stock units one sale line consumes: pieces, or total length. */
function effectiveQuantity(item) {
  const quantity = num(item.quantity, 1);
  return isLinear(item.unitType) ? quantity * num(item.measurement, 1) : quantity;
}

/**
 * Stock a sale consumes (productId -> units). Empty for a missing sale,
 * one that doesn't track stock, or lines that don't track stock.
 */
function stockEffects(sale) {
  const effects = {};
  if (!sale || sale.stockTracked !== true || !Array.isArray(sale.items)) {
    return effects;
  }
  for (const item of sale.items) {
    if (!item || item.tracksStock !== true || !item.productId) continue;
    const units = effectiveQuantity(item);
    if (units === 0) continue;
    effects[item.productId] = (effects[item.productId] || 0) + units;
  }
  return effects;
}

/** after - before per product (positive = more stock used). Zeros dropped. */
function stockDelta(before, after) {
  const delta = {};
  for (const id of new Set([...Object.keys(before), ...Object.keys(after)])) {
    const d = (after[id] || 0) - (before[id] || 0);
    if (Math.abs(d) > EPS) delta[id] = d;
  }
  return delta;
}

/**
 * Stock this sale should be considered to have applied already.
 *
 * - Seen before: whatever the last run recorded.
 * - First sight of a sale created by an app version that moves stock on
 *   the server (`stockByServer`): nothing applied yet.
 * - First sight of an older sale: its creator's app moved stock itself, so
 *   treat its current effects as applied (never count it twice).
 */
function appliedStock(sale, financials) {
  if (financials && financials.appliedStock) return financials.appliedStock;
  if (sale && sale.stockByServer === true) return {};
  return stockEffects(sale);
}

/**
 * Cost and profit for a sale.
 *
 * Unit costs are a snapshot: a product line keeps the cost recorded the
 * first time it was seen, so later price changes never rewrite an old
 * sale's profit. New lines take the product's current cost.
 *
 * @param sale            the sale document data
 * @param previousCosts   productId -> unit cost already recorded for it
 * @param currentCosts    productId -> current cost price
 * @param previousProfit  stored profit, kept for sales without item lines
 */
function computeFinancials(sale, previousCosts = {}, currentCosts = {}, previousProfit) {
  const items = Array.isArray(sale.items) ? sale.items : [];
  const revenue = num(sale.soldAtPrice);

  // Sales recorded before item lines existed only stored a total profit.
  if (items.length === 0) {
    const profit = num(previousProfit, num(sale.profit));
    return { itemCosts: {}, totalCost: revenue - profit, profit };
  }

  const itemCosts = {};
  let totalCost = 0;
  for (const item of items) {
    const id = item.productId;
    if (!id) continue;
    if (!(id in itemCosts)) {
      // Recorded snapshot first, then a cost still carried on the line by
      // an older app version, then today's cost price.
      if (id in previousCosts) itemCosts[id] = num(previousCosts[id]);
      else if (typeof item.unitCost === 'number') itemCosts[id] = item.unitCost;
      else itemCosts[id] = num(currentCosts[id]);
    }
    totalCost += itemCosts[id] * effectiveQuantity(item);
  }
  return { itemCosts, totalCost, profit: revenue - totalCost };
}

/** True when sale data still carries cost fields that must not be readable by staff. */
function hasCostFields(sale) {
  if (!sale) return false;
  if ('profit' in sale) return true;
  return Array.isArray(sale.items) && sale.items.some((i) => i && 'unitCost' in i);
}

/** Sale items with the cost field removed. */
function stripItemCosts(items) {
  if (!Array.isArray(items)) return items;
  return items.map((i) => {
    if (!i || typeof i !== 'object') return i;
    // eslint-disable-next-line no-unused-vars
    const { unitCost, ...rest } = i;
    return rest;
  });
}

module.exports = {
  isLinear,
  effectiveQuantity,
  stockEffects,
  stockDelta,
  appliedStock,
  computeFinancials,
  hasCostFields,
  stripItemCosts,
};
