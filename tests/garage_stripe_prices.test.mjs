import assert from 'node:assert/strict';
import { test } from 'node:test';
import { buildCatalog, modeOf, registrationSql, run } from '../scripts/garage_stripe_prices.mjs';

const quiet = () => {};
function fakeStripe({ existing = [] } = {}) {
  const calls = [];
  const fetchImpl = async (url, init = {}) => {
    const u = new URL(url);
    calls.push({ path: u.pathname, method: init.method, body: init.body, headers: init.headers });
    const json = (b, status = 200) => new Response(JSON.stringify(b), { status });
    if (u.pathname === '/v1/prices' && init.method === 'GET') return json({ data: existing });
    if (u.pathname === '/v1/products') return json({ id: 'prod_mock' });
    if (u.pathname === '/v1/prices') {
      const f = init.body; return json({ id: 'price_' + f.get('lookup_key').replaceAll('_', ''), lookup_key: f.get('lookup_key') });
    }
    throw new Error('unexpected ' + url);
  };
  return { fetchImpl, calls };
}

test('catalog matches the approved list: 18 prices, yearly = 10 x monthly', () => {
  const catalog = buildCatalog();
  assert.equal(catalog.length, 18);
  const get = (p, c, i) => catalog.find(r => r.plan === p && r.currency === c && r.interval === i).amountMinor;
  assert.deepEqual([get('starter', 'gbp', 'month'), get('starter', 'eur', 'month'), get('starter', 'pln', 'month')], [3900, 4500, 9900]);
  assert.deepEqual([get('team', 'gbp', 'month'), get('team', 'eur', 'month'), get('team', 'pln', 'month')], [7900, 8900, 21900]);
  assert.deepEqual([get('pro', 'gbp', 'month'), get('pro', 'eur', 'month'), get('pro', 'pln', 'month')], [13900, 15900, 39900]);
  assert.deepEqual([get('pro', 'gbp', 'year'), get('team', 'eur', 'year'), get('starter', 'pln', 'year')], [139000, 89000, 99000]);
  assert.equal(new Set(catalog.map(r => r.lookupKey)).size, 18);
});

test('key mode detection', () => {
  assert.deepEqual(['sk_test_abc', 'rk_live_abc', 'sk_nope', undefined].map(modeOf), ['test', 'live', null, null]);
});

test('dry run never calls Stripe', async () => {
  const { fetchImpl, calls } = fakeStripe();
  const result = await run({ key: 'sk_test_x', apply: false, fetchImpl, log: quiet });
  assert.equal(calls.length, 0); assert.equal(result.created, 0);
});

test('live needs an explicit confirmation, a bad key is refused', async () => {
  const { fetchImpl, calls } = fakeStripe();
  await assert.rejects(run({ key: 'sk_live_x', apply: true, fetchImpl, log: quiet }), /confirm-live/);
  await assert.rejects(run({ key: 'nope', apply: true, fetchImpl, log: quiet }), /STRIPE_SECRET_KEY/);
  assert.equal(calls.length, 0);
});

test('apply creates one product and 18 tax-exclusive prices with idempotency keys', async () => {
  const { fetchImpl, calls } = fakeStripe();
  const result = await run({ key: 'sk_test_x', apply: true, fetchImpl, log: quiet });
  assert.equal(result.created, 18);
  const products = calls.filter(c => c.path === '/v1/products');
  assert.equal(products.length, 1);
  assert.equal(products[0].body.get('tax_code'), 'txcd_10103001');
  const prices = calls.filter(c => c.path === '/v1/prices' && c.method === 'POST');
  assert.equal(prices.length, 18);
  for (const p of prices) {
    assert.equal(p.body.get('tax_behavior'), 'exclusive');
    assert.equal(p.body.get('product'), 'prod_mock');
    assert.ok(p.headers['Idempotency-Key'].startsWith('flotaryx:garage:price:test:'));
  }
  assert.equal(prices.find(p => p.body.get('lookup_key') === 'flotaryx_garage_pro_pln_year').body.get('unit_amount'), '399000');
});

test('re-running creates nothing and an edited price is reported, not silently reused', async () => {
  const catalog = buildCatalog();
  const exact = catalog.map(c => ({ id: 'price_' + c.lookupKey.replaceAll('_', ''), lookup_key: c.lookupKey, product: 'prod_old',
    unit_amount: c.amountMinor, currency: c.currency, tax_behavior: 'exclusive', recurring: { interval: c.interval } }));
  let stripe = fakeStripe({ existing: exact });
  const again = await run({ key: 'sk_test_x', apply: true, fetchImpl: stripe.fetchImpl, log: quiet });
  assert.equal(again.created, 0); assert.equal(again.found.length, 18);
  assert.equal(stripe.calls.some(c => c.method === 'POST'), false);
  const wrong = exact.map((p, i) => i === 3 ? { ...p, unit_amount: p.unit_amount + 100 } : p);
  stripe = fakeStripe({ existing: wrong });
  await assert.rejects(run({ key: 'sk_test_x', apply: true, fetchImpl: stripe.fetchImpl, log: quiet }), /differs from the approved list/);
  const inclusive = exact.map((p, i) => i === 0 ? { ...p, tax_behavior: 'inclusive' } : p);
  stripe = fakeStripe({ existing: inclusive });
  await assert.rejects(run({ key: 'sk_test_x', apply: true, fetchImpl: stripe.fetchImpl, log: quiet }), /differs/);
});

test('printed SQL registers all prices in the right mode', async () => {
  const { fetchImpl } = fakeStripe();
  const { found } = await run({ key: 'sk_test_x', apply: true, fetchImpl, log: quiet });
  const sql = registrationSql('test', found);
  assert.equal((sql.match(/^  \('price_/gm) ?? []).length, 18);
  assert.ok(sql.includes("'pro', 'pln', 'year', 'test'"));
});
