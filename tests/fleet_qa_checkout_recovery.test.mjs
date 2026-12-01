import assert from 'node:assert/strict';
import { test } from 'node:test';

const project = 'https://fyestmquqvkdebxxbcky.supabase.co';
const origin = 'https://flotaryx-qa-preview.jakub-drynko.chatgpt.site';
const company = '00000000-0000-0000-0000-000000000001';
const actor = '00000000-0000-0000-0000-000000000002';
const oldAttempt = '00000000-0000-0000-0000-000000000003';
const newAttempt = '00000000-0000-0000-0000-000000000004';
const oldId = 'cs_test_Old';
const newId = 'cs_test_New';
const stripeUrl = id => 'https://checkout.stripe.com/c/pay/' + id + '#qa';
const baseEnv = {
  SUPABASE_URL: project,
  FLOTARYX_FLEET_QA_CHECKOUT: 'true',
  FLOTARYX_FLEET_QA_STRIPE_SECRET_KEY: 'sk_test_mock',
  SUPABASE_ANON_KEY: 'mock_anon',
  SUPABASE_SERVICE_ROLE_KEY: 'mock_service',
};
let handler;
let config = baseEnv;
globalThis.Deno = { serve: callback => { handler = callback; }, env: { get: key => config[key] } };
await import('../supabase/qa_hardening/fleet_checkout/index.ts');
const json = (body, status = 200) => new Response(JSON.stringify(body), { status });

async function exercise(options = {}) {
  config = { ...baseEnv, ...options.env };
  const calls = [];
  const deadline = Math.floor(Date.now() / 1000) + 35 * 60;
  let reserveCount = 0;
  const terminal = {
    id: oldId, status: 'expired', livemode: false, mode: 'subscription',
    payment_status: 'unpaid', subscription: null, client_reference_id: company,
    metadata: { company_id: company, user_id: actor },
    ...options.stripeSession,
  };
  globalThis.fetch = async (url, init = {}) => {
    const parsed = new URL(String(url));
    const path = parsed.pathname;
    calls.push(path);
    if (path === '/auth/v1/user') return json({ id: actor, email: 'owner@example.com' });
    if (path === '/rest/v1/company_members') return json([{ role: options.role ?? 'owner' }]);
    if (path === '/rest/v1/companies') return json([{ country: 'GB' }]);
    if (path === '/rest/v1/company_subscriptions') {
      return json([{ status: 'trialing', billing_provider: 'manual', trial_ends_at: '2026-01-01T00:00:00Z' }]);
    }
    if (path === '/rest/v1/flotaryx_billing_prices') {
      return json([{ stripe_price_id: 'price_mock', included_vehicles: 5, max_vehicles: 5, base_amount_minor: 2900, extra_vehicle_amount_minor: 0 }]);
    }
    if (path === '/rest/v1/vehicles') return json([]);
    if (path === '/rest/v1/rpc/flotaryx_reserve_test_checkout') {
      if (++reserveCount === 1) return json(options.ready
        ? { state: 'ready', checkout_url: stripeUrl(oldId), session_expires_at: new Date(deadline * 1000).toISOString() }
        : { state: 'busy' });
      return json({ state: 'reserved', attempt_id: newAttempt, session_expires_at: new Date(deadline * 1000).toISOString() });
    }
    if (path === '/rest/v1/flotaryx_test_checkout_reservations') {
      assert.equal(parsed.searchParams.get('company_id'), 'eq.' + company);
      assert.equal(init.headers.Authorization, 'Bearer mock_service');
      return json([{ attempt_id: oldAttempt, initiated_by: actor,
        stripe_session_id: options.unknown ? null : oldId, checkout_url: stripeUrl(oldId) }]);
    }
    if (path === '/v1/checkout/sessions/' + oldId) {
      assert.equal(init.headers.Authorization, 'Bearer sk_test_mock');
      return json(terminal, options.stripeStatus ?? 200);
    }
    if (path === '/rest/v1/rpc/flotaryx_release_expired_qa_checkout') {
      assert.equal(init.headers.Authorization, 'Bearer mock_service');
      assert.deepEqual(JSON.parse(init.body), {
        _company_id: company, _attempt_id: oldAttempt, _session_id: oldId, _actor_id: actor,
      });
      return json(!options.stale);
    }
    if (path === '/rest/v1/rpc/flotaryx_seal_test_checkout' ||
        path === '/rest/v1/rpc/flotaryx_finalize_test_checkout') return json(true);
    if (path === '/v1/checkout/sessions') {
      assert.equal(init.headers['Idempotency-Key'], 'flotaryx:sandbox:checkout-v2:' + newAttempt);
      return json({ id: newId, url: stripeUrl(newId) });
    }
    if (path === '/v1/checkout/sessions/' + newId) {
      return json({
        id: newId, url: stripeUrl(newId), livemode: false, mode: 'subscription', status: 'open',
        client_reference_id: company, currency: 'gbp', expires_at: deadline,
        success_url: origin + '/app/?billing=success&fleet=' + company + '&session_id={CHECKOUT_SESSION_ID}',
        cancel_url: origin + '/app/?billing=cancel&fleet=' + company,
        adaptive_pricing: { enabled: false }, automatic_tax: { enabled: true },
        metadata: { company_id: company, user_id: actor, plan_code: 'starter', vehicle_count: '5',
          currency: 'gbp', billing_interval: 'month', vat_registered: 'false' },
        line_items: { has_more: false, data: [{ quantity: 1,
          price: { id: 'price_mock', currency: 'gbp', recurring: { interval: 'month', interval_count: 1 } } }] },
      });
    }
    throw new Error('Unexpected request ' + path);
  };
  const response = await handler(new Request(origin, {
    method: 'POST',
    headers: { Origin: origin, Authorization: 'Bearer mock_user' },
    body: JSON.stringify({ company_id: company, plan_code: 'starter', billing_interval: 'month',
      vehicle_count: 5, business_purchase_confirmed: true }),
  }));
  return { status: response.status, body: await response.json(), calls };
}

const releasePath = '/rest/v1/rpc/flotaryx_release_expired_qa_checkout';
const createPath = '/v1/checkout/sessions';

for (const ready of [false, true]) {
  test('a verified expired unpaid session starts a fresh checkout from ' + (ready ? 'ready' : 'busy'), async () => {
    const result = await exercise({ ready });
    assert.equal(result.status, 200, JSON.stringify(result.body));
    assert.equal(result.body.session_id, newId);
    assert.equal(result.calls.filter(x => x === releasePath).length, 1);
    assert.equal(result.calls.filter(x => x === createPath).length, 1);
  });
}
for (const [label, options, expected] of [
  ['open session', { stripeSession: { status: 'open' } }, 409],
  ['complete session', { stripeSession: { status: 'complete' } }, 409],
  ['paid session', { stripeSession: { payment_status: 'paid' } }, 409],
  ['linked subscription', { stripeSession: { subscription: 'sub_existing' } }, 409],
  ['wrong company', { stripeSession: { client_reference_id: actor } }, 409],
  ['wrong actor', { stripeSession: { metadata: { company_id: company, user_id: company } } }, 409],
  ['Live session', { stripeSession: { livemode: true } }, 409],
  ['unknown Stripe result', { stripeStatus: 502 }, 502],
  ['missing finalized session', { unknown: true }, 409],
  ['non-owner', { role: 'manager' }, 403],
  ['wrong Supabase project', { env: { SUPABASE_URL: 'https://example.test' } }, 503],
]) {
  test(label + ' cannot release or recreate Checkout', async () => {
    const result = await exercise(options);
    assert.equal(result.status, expected);
    assert.ok(!result.calls.includes(releasePath));
    assert.ok(!result.calls.includes(createPath));
  });
}
test('a stale comparison cannot start another checkout', async () => {
  const result = await exercise({ stale: true });
  assert.equal(result.status, 409);
  assert.ok(result.calls.includes(releasePath));
  assert.ok(!result.calls.includes(createPath));
});
