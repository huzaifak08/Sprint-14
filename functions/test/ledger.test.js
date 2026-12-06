const test = require('node:test');
const assert = require('node:assert/strict');
const {
  stockEffects,
  stockDelta,
  appliedStock,
  lineTotals,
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
    revenue: 500,
    itemCosts: {},
    itemProfits: {},
    totalCost: 380,
    profit: 120,
  });
});

test('line totals are the bill when every line has one', () => {
  const sale = {
    soldAtPrice: 999, // stale total: the lines win
    items: [
      line({ productId: 'shirt', lineTotal: 1800 }), // 2 pcs
      line({ productId: 'jeans', quantity: 1, lineTotal: 2500 }),
    ],
  };
  assert.deepEqual(lineTotals(sale), { totals: [1800, 2500], explicit: true });
  const r = computeFinancials(sale, { shirt: 500, jeans: 1500 });
  assert.equal(r.revenue, 4300);
  assert.equal(r.totalCost, 2500);
  assert.equal(r.profit, 1800);
  assert.deepEqual(r.itemProfits, { shirt: 800, jeans: 1000 });
});

test('older lines without totals: one line is the bill, several share by list value', () => {
  assert.deepEqual(lineTotals({ soldAtPrice: 700, items: [line()] }), {
    totals: [700],
    explicit: false,
  });
  const shared = lineTotals({
    soldAtPrice: 1000,
    items: [
      line({ productId: 'a', unitMsrp: 300 }), // list 600
      line({ productId: 'b', quantity: 1, unitMsrp: 200 }), // list 200
    ],
  });
  assert.deepEqual(shared, { totals: [750, 250], explicit: false });
  // No list value: equal shares.
  assert.deepEqual(
    lineTotals({ soldAtPrice: 100, items: [line({ productId: 'a' }), line({ productId: 'b' })] })
      .totals,
    [50, 50],
  );
  // Stored bill is kept as revenue for such sales.
  assert.equal(computeFinancials({ soldAtPrice: 700, items: [line()] }).revenue, 700);
});

test('a product on two lines adds up its profit', () => {
  const r = computeFinancials(
    { items: [line({ lineTotal: 300 }), line({ lineTotal: 200 })] },
    { p1: 100 },
  );
  assert.deepEqual(r.itemProfits, { p1: 100 }); // 500 - 4 pcs × 100
});

test('cost fields are detected and stripped', () => {
  assert.equal(hasCostFields({ items: [line()] }), false);
  assert.equal(hasCostFields({ profit: 1, items: [] }), true);
  assert.equal(hasCostFields({ items: [line({ unitCost: 3 })] }), true);
  assert.deepEqual(stripItemCosts([line({ unitCost: 3 })]), [line()]);
});
