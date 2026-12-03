import assert from 'node:assert/strict';
import { test, beforeEach } from 'node:test';

const WORKSPACE = '8f44275b-963c-4d1f-a648-824e84ddb4d8';
const USER = '11111111-2222-4333-8444-555555555555';
const ATTEMPT = 'aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee';
const json = (body, status = 200) => new Response(JSON.stringify(body), { status });

let handler, env, calls, scenario;
globalThis.Deno = { serve: cb => { handler = cb; }, env: { get: k => env[k] } };

const baseEnv = () => ({
  GARAGE_BILLING_ENABLED: 'true', GARAGE_BILLING_MODE: 'test', STRIPE_SECRET_KEY: 'sk_test_mock',
  SUPABASE_URL: 'https://qa.supabase.test', SUPABASE_ANON_KEY: 'anon_mock', SUPABASE_SERVICE_ROLE_KEY: 'service_mock',
});
const reservation = (over = {}) => ({
  attempt_id: ATTEMPT, state: 'reserved', session_id: null, checkout_url: null,
  expires_at: Math.floor(Date.now() / 1000) + 85 * 60, price_id: 'price_mock', currency: 'gbp',
  amount_minor: 7900, trial_days: 7, ...over,
});
const stripePrice = (over = {}) => ({
  id: 'price_mock', livemode: false, active: true, currency: 'gbp', unit_amount: 7900, billing_scheme: 'per_unit',
  type: 'recurring', tax_behavior: 'exclusive', recurring: { interval: 'month', interval_count: 1, usage_type: 'licensed' }, ...over,
});

globalThis.fetch = async (url, init = {}) => {
  const u = new URL(url);
  const body = init.body && typeof init.body === 'string' && !(init.body instanceof URLSearchParams) && init.headers?.['Content-Type'] === 'application/json'
    ? JSON.parse(init.body) : init.body;
  calls.push({ host: u.host, path: u.pathname, method: init.method ?? 'GET', body, headers: init.headers ?? {} });
  if (u.pathname === '/auth/v1/user') return scenario.user === null ? json({}, 401)
    : json(scenario.user ?? { id: USER, email: 'owner@example.test', email_confirmed_at: '2026-12-01T00:00:00Z' });
  if (u.pathname.startsWith('/rest/v1/rpc/')) {
    const name = u.pathname.split('/').pop();
    const forced = scenario.rpcError?.[name];
    if (forced) return json({ message: forced }, 400);
    if (name === 'garage_billing_context') return json({ workspace_name: 'Main Garage', customer_id: scenario.customer ?? null, currency: 'gbp' });
    if (name === 'garage_billing_reserve_checkout') return json(scenario.reservation ?? reservation());
    if (name === 'garage_billing_save_customer') return json(body.p_customer);
    if (name === 'garage_billing_save_checkout') return json(true);
    throw new Error('unexpected rpc ' + name);
  }
  if (u.host === 'api.stripe.com') {
    if (u.pathname.startsWith('/v1/prices/')) return json(scenario.price ?? stripePrice());
    if (u.pathname === '/v1/customers') return json({ id: 'cus_new', livemode: false });
    if (u.pathname === '/v1/checkout/sessions') return json(scenario.session ?? {
      id: 'cs_test_abc', url: 'https://checkout.stripe.com/c/pay/cs_test_abc', livemode: false, mode: 'subscription',
      customer: scenario.customer ?? 'cus_new', client_reference_id: WORKSPACE });
    if (u.pathname === '/v1/billing_portal/sessions') return json({ url: 'https://billing.stripe.com/p/session/x' });
  }
  throw new Error('unexpected request ' + url);
};

await import('../supabase/functions/flotaryx-garage-billing/index.ts');

const call = (payload, { headers = {}, method = 'POST' } = {}) => handler(new Request('https://x.test/', {
  method, headers: { Authorization: 'Bearer user_token', 'Content-Type': 'application/json', ...headers },
  body: method === 'POST' ? JSON.stringify(payload) : undefined }));
const checkout = (over = {}) => call({ action: 'checkout', workspace_id: WORKSPACE, plan_code: 'team', billing_interval: 'month', ...over });
const stripeForm = path => calls.find(c => c.path === path)?.body;

beforeEach(() => { env = baseEnv(); calls = []; scenario = {}; });

test('refuses everything until explicitly enabled and configured', async () => {
  env.GARAGE_BILLING_ENABLED = 'false';
  assert.equal((await checkout()).status, 503);
  env = baseEnv(); env.GARAGE_BILLING_MODE = 'live';             // live mode, but only a test key present
  assert.equal((await checkout()).status, 503);
  env = baseEnv(); env.GARAGE_BILLING_MODE = 'live'; env.STRIPE_LIVE_SECRET_KEY = 'sk_test_wrong';
  assert.equal((await checkout()).status, 503);
  env = baseEnv(); env.SUPABASE_ANON_KEY = env.SUPABASE_SERVICE_ROLE_KEY;
  assert.equal((await checkout()).status, 503);
  env = baseEnv(); env.GARAGE_APP_ORIGIN = 'http://insecure.example';
  assert.equal((await checkout()).status, 503);
  assert.equal(calls.length, 0);
});

test('request validation and caller checks', async () => {
  assert.equal((await call({}, { method: 'GET' })).status, 405);
  assert.equal((await call({ action: 'checkout', workspace_id: WORKSPACE, plan_code: 'team', billing_interval: 'month' },
    { headers: { Origin: 'https://evil.test' } })).status, 403);
  assert.equal((await call({ action: 'checkout', workspace_id: 'nope' })).status, 400);
  assert.equal((await checkout({ plan_code: 'enterprise' })).status, 400);
  assert.equal((await checkout({ billing_interval: 'week' })).status, 400);
  assert.equal((await call({ action: 'delete', workspace_id: WORKSPACE })).status, 400);
  assert.equal((await handler(new Request('https://x.test/', { method: 'POST', body: '{}' }))).status, 401);
  scenario.user = null; assert.equal((await checkout()).status, 401);
  scenario.user = { id: USER, email: 'owner@example.test', email_confirmed_at: null };
  assert.equal((await checkout()).status, 401);
});

test('checkout: 7-day trial with card, Stripe Tax, one location, server-chosen currency', async () => {
  const response = await checkout();
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.deepEqual([body.url, body.mode, body.trial_days], ['https://checkout.stripe.com/c/pay/cs_test_abc', 'test', 7]);
  const form = stripeForm('/v1/checkout/sessions');
  const get = k => form.get(k);
  assert.equal(get('mode'), 'subscription');
  assert.equal(get('customer'), 'cus_new');
  assert.equal(get('line_items[0][price]'), 'price_mock');
  assert.equal(get('line_items[0][quantity]'), '1');
  assert.equal(get('subscription_data[trial_period_days]'), '7');
  assert.equal(get('payment_method_collection'), 'always');
  assert.equal(get('automatic_tax[enabled]'), 'true');
  assert.equal(get('billing_address_collection'), 'required');
  assert.equal(get('customer_update[address]'), 'auto');
  assert.equal(get('tax_id_collection[enabled]'), 'true');
  assert.equal(get('adaptive_pricing[enabled]'), 'false');
  assert.equal(get('metadata[workspace_id]'), WORKSPACE);
  assert.equal(get('subscription_data[metadata][product]'), 'garage');
  assert.equal(get('subscription_data[metadata][attempt_id]'), ATTEMPT);
  assert.equal(get('success_url').startsWith('https://flotaryx.com/app/?portal=garage&garage_billing=success'), true);
  assert.equal(calls.find(c => c.path === '/v1/checkout/sessions').headers['Idempotency-Key'], `flotaryx:garage:checkout:test:${ATTEMPT}`);
  assert.equal(calls.find(c => c.path === '/v1/customers').headers['Idempotency-Key'], `flotaryx:garage:customer:test:${WORKSPACE}`);
  // nothing from the request body decides price, currency or trial
  assert.equal(JSON.stringify([...form.entries()]).includes('gbp'), false);
});

test('no second trial for a workshop that already used it', async () => {
  scenario.reservation = reservation({ trial_days: 0 });
  assert.equal((await checkout()).status, 200);
  assert.equal(stripeForm('/v1/checkout/sessions').has('subscription_data[trial_period_days]'), false);
});

test('an existing Stripe customer is reused, none is created', async () => {
  scenario.customer = 'cus_existing';
  assert.equal((await checkout()).status, 200);
  assert.equal(calls.some(c => c.path === '/v1/customers'), false);
  assert.equal(stripeForm('/v1/checkout/sessions').get('customer'), 'cus_existing');
});

test('the Stripe price must match the catalog and be tax-exclusive', async () => {
  for (const bad of [{ unit_amount: 1 }, { currency: 'eur' }, { active: false }, { livemode: true }, { tax_behavior: 'inclusive' },
    { tax_behavior: 'unspecified' }, { billing_scheme: 'tiered' }, { recurring: { interval: 'year', interval_count: 1, usage_type: 'licensed' } },
    { recurring: { interval: 'month', interval_count: 2, usage_type: 'licensed' } }, { recurring: { interval: 'month', interval_count: 1, usage_type: 'metered' } }]) {
    calls = []; scenario.price = stripePrice(bad);
    assert.equal((await checkout()).status, 409, JSON.stringify(bad));
    assert.equal(calls.some(c => c.path === '/v1/checkout/sessions'), false);
  }
});

test('a Stripe session that does not match is not handed to the browser', async () => {
  for (const bad of [{ livemode: true }, { mode: 'payment' }, { client_reference_id: 'x' }, { customer: 'cus_other' },
    { url: 'https://evil.test/c/pay/cs_test_abc' }, { id: 'sess_1' }]) {
    scenario.session = { id: 'cs_test_abc', url: 'https://checkout.stripe.com/c/pay/cs_test_abc', livemode: false,
      mode: 'subscription', customer: 'cus_new', client_reference_id: WORKSPACE, ...bad };
    assert.equal((await checkout()).status, 502, JSON.stringify(bad));
  }
});

test('database rules are surfaced with the right status', async () => {
  const cases = [['Workshop owner required', 403], ['garage_subscription_exists', 409], ['garage_checkout_pending', 409],
    ['garage_price_unavailable', 404], ['garage_currency_unavailable', 409], ['Workshop not found', 404]];
  for (const [message, status] of cases) {
    scenario.rpcError = { garage_billing_context: message };
    assert.equal((await checkout()).status, status, message);
  }
  scenario.rpcError = { garage_billing_context: 'something internal and secret' };
  const response = await checkout();
  assert.equal(response.status, 503);
  assert.equal((await response.text()).includes('secret'), false);
});

test('a ready session is resumed without calling Stripe', async () => {
  scenario.reservation = reservation({ state: 'ready', checkout_url: 'https://checkout.stripe.com/c/pay/cs_test_prev' });
  const body = await (await checkout()).json();
  assert.deepEqual([body.url, body.resumed], ['https://checkout.stripe.com/c/pay/cs_test_prev', true]);
  assert.equal(calls.some(c => c.host === 'api.stripe.com'), false);
});

test('a reservation that is about to expire is not sent to Stripe', async () => {
  scenario.reservation = reservation({ expires_at: Math.floor(Date.now() / 1000) + 10 * 60 });
  assert.equal((await checkout()).status, 409);
  assert.equal(calls.some(c => c.host === 'api.stripe.com'), false);
});

test('customer portal needs an existing billing account and an owner', async () => {
  const portal = () => call({ action: 'portal', workspace_id: WORKSPACE });
  assert.equal((await portal()).status, 409);
  scenario.customer = 'cus_existing';
  const body = await (await portal()).json();
  assert.equal(body.url, 'https://billing.stripe.com/p/session/x');
  assert.equal(stripeForm('/v1/billing_portal/sessions').get('customer'), 'cus_existing');
  scenario.rpcError = { garage_billing_context: 'Workshop owner required' };
  assert.equal((await portal()).status, 403);
});

test('secrets never appear in responses', async () => {
  const text = await (await checkout()).text();
  for (const secret of ['sk_test_mock', 'service_mock', 'anon_mock']) assert.equal(text.includes(secret), false);
});
