import assert from 'node:assert/strict';
import { test, beforeEach } from 'node:test';
import { createHmac } from 'node:crypto';

const WORKSPACE = '8f44275b-963c-4d1f-a648-824e84ddb4d8';
const SECRET = 'whsec_mock_only';
const json = (body, status = 200) => new Response(JSON.stringify(body), { status });

let handler, env, calls, scenario;
globalThis.Deno = { serve: cb => { handler = cb; }, env: { get: k => env[k] } };
const baseEnv = () => ({
  GARAGE_BILLING_ENABLED: 'true', GARAGE_BILLING_MODE: 'test', STRIPE_SECRET_KEY: 'sk_test_mock',
  GARAGE_STRIPE_WEBHOOK_SECRET: SECRET, SUPABASE_URL: 'https://qa.supabase.test', SUPABASE_SERVICE_ROLE_KEY: 'service_mock',
});
const subscription = (over = {}) => ({
  id: 'sub_mock', livemode: false, status: 'trialing', customer: 'cus_mock', cancel_at_period_end: false,
  trial_end: 1796000000, metadata: { workspace_id: WORKSPACE, product: 'garage' },
  items: { data: [{ id: 'si_1', quantity: 1, price: { id: 'price_mock' }, current_period_end: 1796000000 }] }, ...over,
});
globalThis.fetch = async (url, init = {}) => {
  const u = new URL(url);
  calls.push({ path: u.pathname, body: init.body ? (u.pathname.startsWith('/rest') ? JSON.parse(init.body) : init.body) : undefined });
  if (u.pathname === '/v1/subscriptions/sub_mock') return scenario.stripeDown ? json({}, 500) : json(scenario.subscription ?? subscription());
  if (u.pathname === '/rest/v1/rpc/garage_billing_apply_subscription_event') {
    return scenario.rpcFails ? new Response('boom', { status: 400 }) : json(scenario.rpcResult ?? 'applied');
  }
  throw new Error('unexpected request ' + url);
};
await import('../supabase/functions/flotaryx-garage-stripe-webhook/index.ts');

const event = (type, object, over = {}) => ({ id: 'evt_mock1', type, livemode: false, data: { object }, ...over });
const subEvent = (over = {}) => event('customer.subscription.updated', { id: 'sub_mock' }, over);
const send = (payload, { secret = SECRET, time = Math.floor(Date.now() / 1000), header, method = 'POST' } = {}) => {
  const raw = typeof payload === 'string' ? payload : JSON.stringify(payload);
  const sig = header ?? `t=${time},v1=${createHmac('sha256', secret).update(`${time}.${raw}`).digest('hex')}`;
  return handler(new Request('https://x.test/', { method, headers: { 'stripe-signature': sig }, body: method === 'POST' ? raw : undefined }));
};
const rpcCall = () => calls.find(c => c.path === '/rest/v1/rpc/garage_billing_apply_subscription_event')?.body;
beforeEach(() => { env = baseEnv(); calls = []; scenario = {}; });

test('disabled or misconfigured: nothing is processed', async () => {
  env.GARAGE_BILLING_ENABLED = 'nope'; assert.equal((await send(subEvent())).status, 503);
  env = baseEnv(); env.GARAGE_STRIPE_WEBHOOK_SECRET = 'not_a_secret'; assert.equal((await send(subEvent())).status, 503);
  env = baseEnv(); env.STRIPE_SECRET_KEY = 'sk_live_mock'; assert.equal((await send(subEvent())).status, 503);
  env = baseEnv(); env.GARAGE_BILLING_MODE = 'live'; assert.equal((await send(subEvent())).status, 503);
  assert.equal((await send(subEvent(), { method: 'GET' })).status, 405);
  assert.equal(calls.length, 0);
});

test('signature: wrong secret, tampering, replay window and malformed headers are rejected', async () => {
  assert.equal((await send(subEvent(), { secret: 'whsec_other' })).status, 400);
  assert.equal((await send(subEvent(), { time: Math.floor(Date.now() / 1000) - 3600 })).status, 400);
  assert.equal((await send(subEvent(), { header: 'garbage' })).status, 400);
  assert.equal((await send(subEvent(), { header: `t=${Math.floor(Date.now() / 1000)},v1=${'0'.repeat(64)}` })).status, 400);
  const raw = JSON.stringify(subEvent()); const t = Math.floor(Date.now() / 1000);
  const sig = createHmac('sha256', SECRET).update(`${t}.${raw}`).digest('hex');
  assert.equal((await send(raw.replace('sub_mock', 'sub_evil'), { header: `t=${t},v1=${sig}` })).status, 400);
  assert.equal(calls.length, 0);
});

test('events from the other Stripe mode are refused', async () => {
  assert.equal((await send(subEvent({ livemode: true }))).status, 400);
  scenario.subscription = subscription({ livemode: true });
  assert.equal((await send(subEvent())).status, 400);
  assert.equal(rpcCall(), undefined);
});

test('unrelated events and non-Garage subscriptions are acknowledged and ignored', async () => {
  assert.deepEqual(await (await send(event('invoice.paid', { id: 'in_1' }))).json(), { received: true, ignored: true });
  assert.equal((await (await send(event('checkout.session.completed', { mode: 'payment' }))).json()).ignored, true);
  assert.equal((await (await send(event('checkout.session.completed',
    { mode: 'subscription', subscription: 'sub_mock', metadata: { company_id: 'x' } }))).json()).ignored, true); // Fleet checkout
  scenario.subscription = subscription({ metadata: { company_id: WORKSPACE } });                                  // Fleet subscription
  assert.equal((await (await send(subEvent())).json()).ignored, true);
  assert.equal(rpcCall(), undefined);
});

test('a verified subscription snapshot is stored with the data read from Stripe', async () => {
  const response = await send(subEvent());
  assert.equal(response.status, 200);
  assert.equal((await response.json()).result, 'applied');
  const args = rpcCall();
  assert.deepEqual([args.p_event_id, args.p_mode, args.p_workspace, args.p_customer, args.p_subscription, args.p_price, args.p_status],
    ['evt_mock1', 'test', WORKSPACE, 'cus_mock', 'sub_mock', 'price_mock', 'trialing']);
  assert.equal(args.p_trial_end, new Date(1796000000 * 1000).toISOString());
  assert.equal(args.p_period_end, new Date(1796000000 * 1000).toISOString());
  assert.equal(args.p_cancel_at_period_end, false);
  assert.ok(Date.parse(args.p_observed_at) > Date.now() - 5000);
});

test('portal cancellation uses the period end even when Stripe only sets cancel_at', async () => {
  for (const [cancelAt, expected] of [[1796000000, true], [1796000600, false], [null, false]]) {
    calls = [];
    scenario.subscription = subscription({ status: 'active', cancel_at: cancelAt });
    assert.equal((await send(subEvent())).status, 200);
    assert.equal(rpcCall().p_cancel_at_period_end, expected);
  }
  scenario.subscription = subscription({ status: 'active', cancel_at_period_end: true });
  calls = [];
  assert.equal((await send(subEvent())).status, 200);
  assert.equal(rpcCall().p_cancel_at_period_end, true);
});

test('checkout.session.completed is handled and must agree with the subscription', async () => {
  const completed = (ref) => event('checkout.session.completed',
    { mode: 'subscription', subscription: 'sub_mock', client_reference_id: ref, metadata: { product: 'garage' } });
  assert.equal((await send(completed(WORKSPACE))).status, 200);
  assert.equal(rpcCall().p_workspace, WORKSPACE);
  calls = [];
  assert.equal((await send(completed('00000000-0000-4000-8000-000000000000'))).status, 422);
  assert.equal(rpcCall(), undefined);
});

test('deleted and canceled subscriptions are recorded', async () => {
  scenario.subscription = subscription({ status: 'canceled', trial_end: null });
  assert.equal((await send(event('customer.subscription.deleted', { id: 'sub_mock' }))).status, 200);
  assert.deepEqual([rpcCall().p_status, rpcCall().p_trial_end], ['canceled', null]);
});

test('malformed subscriptions are rejected without touching the database', async () => {
  for (const bad of [
    { metadata: { product: 'garage' } },
    { metadata: { product: 'garage', workspace_id: 'not-a-uuid' } },
    { items: { data: [] } },
    { items: { data: [{ id: 'si_1', quantity: 2, price: { id: 'price_mock' } }, ] } },
    { items: { data: [{ id: 'si_1', quantity: 1, price: { id: 'price_mock' } }, { id: 'si_2', quantity: 1, price: { id: 'price_2' } }] } },
    { items: { data: [{ id: 'si_1', quantity: 1, price: { id: 'oops' } }] } },
    { customer: 'nope' },
  ]) {
    calls = []; scenario.subscription = subscription(bad);
    assert.equal((await send(subEvent())).status, 422, JSON.stringify(bad));
    assert.equal(rpcCall(), undefined);
  }
});

test('failures are retryable (5xx), duplicates and stale snapshots are accepted', async () => {
  scenario.stripeDown = true; assert.equal((await send(subEvent())).status, 502);
  scenario.stripeDown = false; scenario.rpcFails = true; assert.equal((await send(subEvent())).status, 503);
  scenario.rpcFails = false;
  for (const result of ['duplicate', 'stale']) {
    scenario.rpcResult = result;
    const response = await send(subEvent());
    assert.equal(response.status, 200);
    assert.equal((await response.json()).result, result);
  }
});

test('live mode uses live keys and the live webhook secret', async () => {
  env = { ...baseEnv(), GARAGE_BILLING_MODE: 'live', STRIPE_LIVE_SECRET_KEY: 'sk_live_mock', GARAGE_STRIPE_LIVE_WEBHOOK_SECRET: 'whsec_live' };
  scenario.subscription = subscription({ livemode: true });
  assert.equal((await send(subEvent({ livemode: true }), { secret: 'whsec_live' })).status, 200);
  assert.equal(rpcCall().p_mode, 'live');
  calls = [];
  assert.equal((await send(subEvent({ livemode: true }), { secret: SECRET })).status, 400);   // test secret must not work in live
});
