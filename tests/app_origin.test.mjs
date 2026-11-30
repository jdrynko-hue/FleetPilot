import assert from 'node:assert/strict';
import { test } from 'node:test';
import { mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { pathToFileURL } from 'node:url';

// The sandbox Checkout and billing-manage functions accept browser calls only from one
// origin. FLOTARYX_APP_ORIGIN may override it for a test site; invalid values must be ignored.
const companyId = '8f44275b-963c-4d1f-a648-824e84ddb4d8';
const baseEnv = {
  STRIPE_SECRET_KEY: 'sk_test_mock', SUPABASE_URL: 'https://qa.supabase.test',
  SUPABASE_ANON_KEY: 'mock_anon', SUPABASE_SERVICE_ROLE_KEY: 'mock_service',
};
let counter = 0;
const workdir = mkdtempSync(join(tmpdir(), 'flotaryx-origin-'));
let postedForm;

async function load(fn, override, overrides = {}) {
  let handler;
  const env = { ...baseEnv, FLOTARYX_APP_ORIGIN: override, ...overrides };
  globalThis.Deno = { serve: (cb) => { handler = cb; }, env: { get: (key) => env[key] } };
  // Each case needs a fresh module instance; Node caches by path, so import a private copy.
  const source = readFileSync(new URL(`../supabase/functions/${fn}/index.ts`, import.meta.url), 'utf8');
  const copy = join(workdir, `${fn}-${counter++}.ts`);
  writeFileSync(copy, source);
  await import(pathToFileURL(copy).href);
  return handler;
}

test('Fleet QA billing management accepts only its preview origin and dedicated Sandbox key', async () => {
  const fn = 'flotaryx-billing-manage';
  const qaUrl = 'https://fyestmquqvkdebxxbcky.supabase.co';
  const qaOrigin = 'https://flotaryx-qa-preview.jakub-drynko.chatgpt.site';
  const missingQaKey = await load(fn, 'https://flotaryx.com', { SUPABASE_URL: qaUrl });
  assert.equal((await call(missingQaKey, qaOrigin)).status, 503);

  const configured = await load(fn, 'https://flotaryx.com', {
    SUPABASE_URL: qaUrl, FLOTARYX_FLEET_QA_STRIPE_SECRET_KEY: 'sk_test_mock_qa',
  });
  assert.equal((await call(configured, 'https://flotaryx.com')).status, 403);
  assert.equal((await call(configured, qaOrigin)).status, 400);
  const preflight = await configured(new Request(qaUrl + '/fn', { method: 'OPTIONS' }));
  assert.equal(preflight.headers.get('Access-Control-Allow-Origin'), qaOrigin);
});
const call = (handler, origin) => handler(new Request('https://qa.supabase.test/fn', {
  method: 'POST',
  headers: { Authorization: 'Bearer mock', 'Content-Type': 'application/json', ...(origin ? { Origin: origin } : {}) },
  body: '{}',
}));
const FUNCTIONS = ['flotaryx-create-checkout', 'flotaryx-billing-manage'];

for (const fn of FUNCTIONS) {
  test(`${fn}: production origin is the default`, async () => {
    const handler = await load(fn);
    assert.notEqual((await call(handler, 'https://flotaryx.com')).status, 403);
    assert.equal((await call(handler, 'https://qa.example.com')).status, 403);
  });

  test(`${fn}: a valid override replaces the production origin`, async () => {
    const handler = await load(fn, 'https://qa.example.com');
    assert.notEqual((await call(handler, 'https://qa.example.com')).status, 403);
    assert.equal((await call(handler, 'https://flotaryx.com')).status, 403);
    const preflight = await handler(new Request('https://qa.supabase.test/fn', { method: 'OPTIONS' }));
    assert.equal(preflight.headers.get('Access-Control-Allow-Origin'), 'https://qa.example.com');
  });

  test(`${fn}: invalid overrides are ignored`, async () => {
    for (const bad of ['http://qa.example.com', 'https://qa.example.com/', 'https://qa.example.com/path',
      'https://', 'https://qa.example.com:99999', 'https://user@qa.example.com', 'javascript:alert(1)', 'https://qa example.com', 'https://evil.com?x=1', '*', 'qa.example.com']) {
      const handler = await load(fn, bad);
      assert.notEqual((await call(handler, 'https://flotaryx.com')).status, 403, bad);
      assert.equal((await call(handler, bad)).status, 403, bad);
    }
  });
}

globalThis.fetch = async (url, init = {}) => {
  const parsed = new URL(String(url));
  const path = parsed.pathname;
  const json = (body, status = 200) => new Response(JSON.stringify(body), { status });
  if (path === '/auth/v1/user') return json({ id: companyId, email: 'qa@example.com' });
  if (path === '/rest/v1/company_members') return json([{ role: 'owner' }]);
  if (path === '/rest/v1/companies') return json([{ country: 'GB', currency: 'GBP' }]);
  if (path === '/rest/v1/company_subscriptions') return json([{ status: 'trialing', billing_provider: 'internal' }]);
  if (path === '/rest/v1/flotaryx_billing_prices') return json([{ stripe_price_id: 'price_mock', included_vehicles: 10, max_vehicles: 25, base_amount_minor: 5900, extra_vehicle_amount_minor: 500 }]);
  if (path === '/rest/v1/vehicles') return json([]);
  if (path === '/rest/v1/rpc/flotaryx_reserve_test_checkout') return json({
    state: 'reserved', attempt_id: companyId,
    session_expires_at: new Date(Date.now() + 35 * 60 * 1000).toISOString(),
    checkout_url: 'https://checkout.stripe.com/c/pay/cs_test_mock#qa',
  });
  if (path === '/v1/checkout/sessions') {
    postedForm = new URLSearchParams(init.body);
    return json({ id: 'cs_test_mock', url: 'https://checkout.stripe.com/c/pay/cs_test_mock#qa' });
  }
  if (path === '/rest/v1/rpc/flotaryx_finalize_test_checkout') return json(true);
  throw new Error('Unexpected test request: ' + path);
};

for (const [override, expected] of [[undefined, 'https://flotaryx.com'], ['https://qa.example.com', 'https://qa.example.com'], ['http://bad.example', 'https://flotaryx.com']]) {
  test(`Checkout return URLs follow the allowed origin (${override ?? 'default'})`, async () => {
    const handler = await load('flotaryx-create-checkout', override);
    postedForm = null;
    const response = await handler(new Request('https://qa.supabase.test/checkout', {
      method: 'POST',
      headers: { Authorization: 'Bearer mock_jwt', Origin: expected, 'Content-Type': 'application/json' },
      body: JSON.stringify({ company_id: companyId, plan_code: 'pro', billing_interval: 'month', vehicle_count: 10, business_purchase_confirmed: true }),
    }));
    assert.equal(response.status, 200, JSON.stringify(await response.clone().json()));
    assert.ok(postedForm.get('success_url').startsWith(expected + '/app/?billing=success&fleet='));
    assert.ok(postedForm.get('cancel_url').startsWith(expected + '/app/?billing=cancel&fleet='));
  });
}
