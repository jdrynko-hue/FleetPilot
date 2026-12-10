#!/usr/bin/env node
// Creates the 18 Flotaryx Garage prices in Stripe and prints the SQL that
// registers them. Prices follow the owner-approved list of 2026-11-01
// (excl. VAT, one workshop location, yearly = 10 x monthly).
//
//   STRIPE_SECRET_KEY=sk_test_... node scripts/garage_stripe_prices.mjs            # dry run
//   STRIPE_SECRET_KEY=sk_test_... node scripts/garage_stripe_prices.mjs --apply    # Sandbox
//   STRIPE_SECRET_KEY=sk_live_... node scripts/garage_stripe_prices.mjs --apply --confirm-live
//
// Safe to re-run: prices are found by lookup_key and never duplicated.
// Existing prices are NOT modified; a Stripe price's amount cannot be edited.
import { pathToFileURL } from 'node:url';

const monthly = { starter: { gbp: 39, eur: 45, pln: 99 }, team: { gbp: 79, eur: 89, pln: 219 }, pro: { gbp: 139, eur: 159, pln: 399 } };
const titles = { starter: 'Starter', team: 'Team', pro: 'Pro' };

export function buildCatalog() {
  const rows = [];
  for (const [plan, byCurrency] of Object.entries(monthly)) {
    for (const [currency, amount] of Object.entries(byCurrency)) {
      for (const interval of ['month', 'year']) {
        rows.push({
          plan, currency, interval,
          amountMinor: amount * 100 * (interval === 'year' ? 10 : 1),
          lookupKey: `flotaryx_garage_${plan}_${currency}_${interval}`,
          nickname: `Garage ${titles[plan]} ${currency.toUpperCase()} per ${interval}`,
        });
      }
    }
  }
  return rows;
}

export function modeOf(key) {
  if (/^(sk|rk)_test_[A-Za-z0-9]+$/.test(key ?? '')) return 'test';
  if (/^(sk|rk)_live_[A-Za-z0-9]+$/.test(key ?? '')) return 'live';
  return null;
}

export function registrationSql(mode, found) {
  const values = found.map(f => `  ('${f.priceId}', '${f.plan}', '${f.currency}', '${f.interval}', '${mode}')`).join(',\n');
  return `insert into garage_private.billing_prices (stripe_price_id, plan_code, currency, billing_interval, stripe_mode) values\n${values};\n`;
}

export async function run({ key, apply, confirmLive, fetchImpl = fetch, log = console.log }) {
  const mode = modeOf(key);
  if (!mode) throw new Error('Set STRIPE_SECRET_KEY to a Stripe test or live secret key.');
  if (mode === 'live' && apply && !confirmLive) throw new Error('Live prices need --confirm-live (and the owner\'s approval).');
  const catalog = buildCatalog();
  log(`Stripe mode: ${mode}. ${apply ? 'APPLYING' : 'Dry run (nothing is created)'}.`);
  for (const c of catalog) log(`  ${c.lookupKey.padEnd(36)} ${(c.amountMinor / 100).toFixed(2).padStart(9)} ${c.currency.toUpperCase()} / ${c.interval}`);
  if (!apply) return { mode, created: 0, found: [] };

  const call = async (path, form, idempotencyKey) => {
    const response = await fetchImpl('https://api.stripe.com/v1' + path, {
      method: form ? 'POST' : 'GET',
      headers: { Authorization: 'Bearer ' + key, ...(form ? { 'Content-Type': 'application/x-www-form-urlencoded' } : {}),
        ...(idempotencyKey ? { 'Idempotency-Key': idempotencyKey } : {}) },
      ...(form ? { body: form } : {}),
    });
    const body = await response.json();
    if (!response.ok) throw new Error(`Stripe ${path} failed: ${response.status} ${body?.error?.code ?? ''}`);
    return body;
  };

  const query = catalog.map(c => 'lookup_keys[]=' + c.lookupKey).join('&');
  const existing = (await call('/prices?limit=100&active=true&' + query)).data;
  const byKey = new Map(existing.map(p => [p.lookup_key, p]));
  let productId = existing[0]?.product;
  if (!productId) {
    const product = await call('/products', new URLSearchParams({
      name: 'Flotaryx Garage', 'metadata[product]': 'garage',
      tax_code: 'txcd_10103001',
      description: 'Flotaryx Garage workshop subscription, one workshop location',
    }));
    productId = product.id;
    log('Created product ' + productId);
  }

  const found = [];
  let created = 0;
  for (const c of catalog) {
    let price = byKey.get(c.lookupKey);
    if (price) {
      const same = price.unit_amount === c.amountMinor && price.currency === c.currency
        && price.recurring?.interval === c.interval && price.tax_behavior === 'exclusive';
      if (!same) throw new Error(`Existing price ${c.lookupKey} differs from the approved list. Archive it in Stripe and re-run.`);
    } else {
      price = await call('/prices', new URLSearchParams({
        product: productId, currency: c.currency, unit_amount: String(c.amountMinor),
        'recurring[interval]': c.interval, tax_behavior: 'exclusive', lookup_key: c.lookupKey, nickname: c.nickname,
        'metadata[product]': 'garage', 'metadata[plan_code]': c.plan,
      }), `flotaryx:garage:price:${mode}:${c.lookupKey}`);
      created++;
    }
    found.push({ ...c, priceId: price.id });
  }
  log(`\nPrices ready: ${found.length} (${created} created).\n\nRegister them in the database (run once):\n`);
  log(registrationSql(mode, found));
  return { mode, created, found };
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  run({ key: process.env.STRIPE_SECRET_KEY, apply: process.argv.includes('--apply'), confirmLive: process.argv.includes('--confirm-live') })
    .catch(error => { console.error(error.message); process.exit(1); });
}
