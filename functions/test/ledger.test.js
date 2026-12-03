const test = require('node:test');
const assert = require('node:assert/strict');
const {
  stockEffects,
  stockDelta,
  appliedStock,
  computeFinancials,
  hasCostFields,
  stripItemCosts,
} = require('../src/ledger');

const line = (over = {}) => ({
  productId: 'p1',
  unitType: 'Piece',
  quantity: 2,
  measurement: 1,
  tracksStock: true,
  ...over,
});

test('stock effects count pieces and length, skip untracked', () => {
  const sale = {
    stockTracked: true,
    items: [
      line(),
      line({ productId: 'cloth', unitType: 'Meter', quantity: 2, measurement: 2.5 }),
      line({ productId: 'free', tracksStock: false }),
      line(), // same product twice adds up
    ],
  };
  assert.deepEqual(stockEffects(sale), { p1: 4, cloth: 5 });
  assert.deepEqual(stockEffects({ ...sale, stockTracked: false }), {});
  assert.deepEqual(stockEffects(null), {});
});

test('delta drops zeros and gives stock back on removal', () => {
  assert.deepEqual(stockDelta({ a: 2, b: 1 }, { a: 2, c: 3 }), { b: -1, c: 3 });
});

test('applied stock: recorded > new server sale > old phone-applied sale', () => {
  const sale = { stockTracked: true, items: [line()] };
  assert.deepEqual(appliedStock(sale, { appliedStock: { p1: 1 } }), { p1: 1 });
  assert.deepEqual(appliedStock({ ...sale, stockByServer: true }, null), {});
  // Older sale seen for the first time: its phone already moved the stock.
  assert.deepEqual(appliedStock(sale, null), { p1: 2 });
});

test('reconciling twice never moves stock twice', () => {
  const sale = { stockTracked: true, stockByServer: true, items: [line()] };
  const first = stockDelta(appliedStock(sale, null), stockEffects(sale));
  assert.deepEqual(first, { p1: 2 });
  const fin = { appliedStock: stockEffects(sale) };
  assert.deepEqual(stockDelta(appliedStock(sale, fin), stockEffects(sale)), {});
  // Deleting the sale (doc gone) gives the stock back once.
  assert.deepEqual(stockDelta(appliedStock(null, fin), stockEffects(null)), { p1: -2 });
});

test('costs: snapshot, then line cost, then current price', () => {
  const sale = {
    soldAtPrice: 1000,
    items: [
      line({ productId: 'old' }), // 2 pcs, snapshot 100
      line({ productId: 'legacy', unitCost: 50 }), // 2 pcs, line cost 50
      line({ productId: 'new' }), // 2 pcs, current 30
    ],
  };
  const r = computeFinancials(sale, { old: 100 }, { old: 999, new: 30, legacy: 999 });
  assert.deepEqual(r.itemCosts, { old: 100, legacy: 50, new: 30 });
  assert.equal(r.totalCost, 360);
  assert.equal(r.profit, 640);
});

test('sales without lines keep their stored profit', () => {
  assert.deepEqual(computeFinancials({ soldAtPrice: 500, items: [] }, {}, {}, 120), {
    itemCosts: {},
    totalCost: 380,
    profit: 120,
  });
});

test('cost fields are detected and stripped', () => {
  assert.equal(hasCostFields({ items: [line()] }), false);
  assert.equal(hasCostFields({ profit: 1, items: [] }), true);
  assert.equal(hasCostFields({ items: [line({ unitCost: 3 })] }), true);
  assert.deepEqual(stripItemCosts([line({ unitCost: 3 })]), [line()]);
});
