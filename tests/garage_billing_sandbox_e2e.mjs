import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { writeFile } from 'node:fs/promises';
import { setTimeout as delay } from 'node:timers/promises';

const qa = 'https://fyestmquqvkdebxxbcky.supabase.co';
const sandbox = 'acct_1UUsQM2VsSHVzjn3';
const stripeKey = process.env.GARAGE_QA_STRIPE_SECRET_KEY;
const publicKey = process.env.GARAGE_QA_SUPABASE_PUBLISHABLE_KEY;
const serviceKey = process.env.GARAGE_QA_SUPABASE_SERVICE_ROLE_KEY;
const workspace = randomUUID();
const tag = `garage-e2e-${workspace}`;
const hour = 3600;
const iso = seconds => new Date(seconds * 1000).toISOString();
const evidence = { sandbox, project: new URL(qa).hostname, workspace, steps: [] };
let stage = 'Sandbox preflight';
let clock;

async function request(url, { method = 'GET', headers, body, status = 200 }) {
  const response = await fetch(url, { method, headers, body, redirect: 'error', signal: AbortSignal.timeout(20_000) });
  if (response.status !== status) {
    throw new Error(`${method} ${new URL(url).pathname}: HTTP ${response.status}, expected ${status}`);
  }
  return status === 204 ? null : response.json();
}

function stripe(path, values, method = values ? 'POST' : 'GET') {
  return request('https://api.stripe.com/v1/' + path, {
    method,
    headers: { Authorization: `Bearer ${stripeKey}` },
    body: values ? new URLSearchParams(values) : undefined,
  });
}

function supabase(path, { body, key = serviceKey, token = key, status, headers } = {}) {
  return request(qa + path, {
    method: body === undefined ? 'GET' : 'POST', status,
    headers: { apikey: key, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json', ...headers },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
}

function rpc(name, body, owner) {
  return supabase('/rest/v1/rpc/' + name, { body, ...(owner ? { key: publicKey, token: owner } : {}) });
}

async function eventually(label, read, ready) {
  const deadline = Date.now() + 90_000;
  do {
    const value = await read();
    if (ready(value)) return value;
    await delay(2500);
  } while (Date.now() < deadline);
  throw new Error(`Timed out waiting for ${label}`);
}

function sandboxObject(object, prefix) {
  if (object.livemode !== false || !new RegExp(`^${prefix}_[A-Za-z0-9]+$`).test(object.id)) {
    throw new Error(`Expected a verified Stripe Sandbox ${prefix} object`);
  }
  return object;
}

async function advance(frozenTime) {
  const path = `test_helpers/test_clocks/${clock.id}`;
  sandboxObject(await stripe(`${path}/advance`, { frozen_time: String(frozenTime) }), 'clock');
  return eventually('the clock to reach the requested time', async () => sandboxObject(await stripe(path), 'clock'),
    value => value.status === 'ready' && value.frozen_time === frozenTime);
}

async function attachTestCard(customer, testMethod) {
  return sandboxObject(await stripe(`payment_methods/${testMethod}/attach`, { customer }), 'pm').id;
}

async function verifySandbox() {
  if (!/^(sk|rk)_test_[A-Za-z0-9]+$/.test(stripeKey ?? '') || !publicKey || !serviceKey || publicKey === serviceKey) {
    throw new Error('Missing Garage QA credentials or an invalid Stripe Sandbox key');
  }
  const [account, balance, prices, hooks] = await Promise.all([
    stripe('account'), stripe('balance'), stripe('prices?active=true&lookup_keys[]=flotaryx_garage_starter_gbp_month'),
    stripe('webhook_endpoints?limit=100'),
  ]);
  if (account.id !== sandbox || balance.livemode !== false) throw new Error('Stripe account is outside the Garage QA Sandbox');
  if (!hooks.data.some(hook => hook.livemode === false && hook.status === 'enabled'
      && hook.url === `${qa}/functions/v1/flotaryx-garage-stripe-webhook`
      && (hook.enabled_events.includes('*') || ['customer.subscription.created', 'customer.subscription.updated']
        .every(event => hook.enabled_events.includes(event))))) {
    throw new Error('No enabled Garage QA webhook for subscription events in the verified Sandbox');
  }
  if (prices.data.length !== 1) throw new Error('Expected one Garage Starter monthly GBP price');
  const price = sandboxObject(prices.data[0], 'price');
  if (price.currency !== 'gbp' || price.unit_amount !== 3900 || price.tax_behavior !== 'exclusive'
      || price.recurring?.interval !== 'month' || price.recurring?.interval_count !== 1) {
    throw new Error('Garage QA price differs from Starter GBP/month');
  }
  evidence.steps.push({ stage, livemode: false, price: price.id });
  return price.id;
}

async function createOwner() {
  const email = `${tag}@example.invalid`;
  const password = `Qa0!${randomBytes(32).toString('base64url')}`;
  const owner = await supabase('/auth/v1/admin/users', { body: { email, password, email_confirm: true } });
  const session = await supabase('/auth/v1/token?grant_type=password', { key: publicKey, body: { email, password } });
  assert.ok(session.user?.id === owner.id && typeof session.access_token === 'string', 'Synthetic owner sign-in failed');
  await supabase('/rest/v1/garage_workspaces', {
    key: publicKey, token: session.access_token, status: 201, headers: { Prefer: 'return=minimal' },
    body: { id: workspace, owner_user_id: owner.id, name: tag, country: 'GB', currency: 'GBP' },
  });
  return session.access_token;
}

try {
  const price = await verifySandbox();
  stage = 'Create synthetic Garage owner and workshop';
  const owner = await createOwner();
  const entitlement = () => rpc('garage_workspace_entitlement', { p_workspace: workspace }, owner);
  const statusIs = value => state => state.status === value;
  const initial = Math.floor(Date.now() / 1000);
  clock = sandboxObject(await stripe('test_helpers/test_clocks', { name: tag, frozen_time: String(initial) }), 'clock');
  const customer = sandboxObject(await stripe('customers', {
    name: tag, test_clock: clock.id, 'metadata[workspace_id]': workspace, 'metadata[product]': 'garage',
  }), 'cus');
  assert.ok(await rpc('garage_billing_save_customer', { p_workspace: workspace, p_mode: 'test', p_customer: customer.id })
    === customer.id, 'Garage QA did not store the Sandbox customer');

  stage = 'Trial and owner entitlement on hosted QA';
  const visa = await attachTestCard(customer.id, 'pm_card_visa');
  const trial = sandboxObject(await stripe('subscriptions', {
    customer: customer.id, 'items[0][price]': price, 'items[0][quantity]': '1',
    trial_period_days: '7', default_payment_method: visa,
    'metadata[workspace_id]': workspace, 'metadata[product]': 'garage', 'metadata[qa_run]': tag,
  }), 'sub');
  assert.ok(trial.status === 'trialing' && trial.trial_end - initial === 7 * 24 * hour, 'Expected a seven-day Sandbox trial');
  const trialAccess = await eventually(stage, entitlement, statusIs('trialing'));
  assert.ok(trialAccess.entitled === true, 'The authenticated Garage owner did not get trial access');
  evidence.steps.push({ stage, subscription: trial.id, status: trialAccess.status, entitled: trialAccess.entitled });

  stage = 'Paid renewal and hosted Checkout conflict';
  await advance(trial.trial_end + 2 * hour);
  const subPath = `subscriptions/${trial.id}`;
  const active = await eventually('Stripe active subscription', async () => sandboxObject(await stripe(subPath), 'sub'), statusIs('active'));
  assert.ok((await eventually(stage, entitlement, statusIs('active'))).entitled === true, 'Expected active Garage entitlement');
  const conflict = await supabase('/functions/v1/flotaryx-garage-billing', {
    key: publicKey, token: owner, status: 409,
    body: { action: 'checkout', workspace_id: workspace, plan_code: 'starter', billing_interval: 'month' },
  });
  assert.ok(conflict?.error === 'This workshop already has a subscription. Use the billing portal.', 'The hosted 409 did not report a duplicate subscription');
  evidence.steps.push({ stage, http: 409, message: conflict.error });

  stage = 'Failed renewal and two-day Garage tolerance';
  const ended = active.items?.data?.[0]?.current_period_end ?? active.current_period_end;
  assert.ok(Number.isSafeInteger(ended) && ended > trial.trial_end, 'Missing end of the paid Stripe period');
  const decline = await attachTestCard(customer.id, 'pm_card_chargeCustomerFail');
  sandboxObject(await stripe(subPath, { default_payment_method: decline }), 'sub');
  const cases = [];
  for (const [hours, expected] of [[47, true], [49, false]]) {
    const frozen = await advance(ended + hours * hour);
    const overdue = await eventually('Stripe past_due', async () => sandboxObject(await stripe(subPath), 'sub'), statusIs('past_due'));
    assert.ok(/^in_[A-Za-z0-9]+$/.test(overdue.latest_invoice ?? ''), 'Missing Sandbox renewal invoice ID');
    const invoice = sandboxObject(await stripe(`invoices/${overdue.latest_invoice}`), 'in');
    assert.ok(invoice.attempt_count > 0 && invoice.status === 'open' && invoice.amount_remaining > 0, 'Missing attempted, unpaid Sandbox invoice');
    assert.ok((await eventually('hosted Garage past_due', entitlement, statusIs('past_due'))).payment_issue === true, 'Missing payment issue');

    // Hosted PostgreSQL keeps wall time. Project the elapsed test-clock time
    // onto this synthetic workshop through the test-mode service-role RPC.
    const periodEnd = iso(Math.floor(Date.now() / 1000) - (frozen.frozen_time - ended));
    const saved = await rpc('garage_billing_apply_subscription_event', {
      p_event_id: `evt_QAGarage${randomBytes(12).toString('hex')}`, p_event_type: 'qa.test_clock.projection',
      p_mode: 'test', p_workspace: workspace, p_customer: customer.id, p_subscription: overdue.id,
      p_price: price, p_status: overdue.status, p_trial_end: iso(trial.trial_end), p_period_end: periodEnd,
      p_cancel_at_period_end: false, p_observed_at: new Date().toISOString(),
    });
    assert.ok(saved === 'applied', 'Test-clock projection did not apply');
    const access = await entitlement();
    assert.ok(access.status === 'past_due' && access.payment_issue === true
      && Date.parse(access.current_period_end) === Date.parse(periodEnd), 'Unexpected hosted state after test-clock projection');
    cases.push({ hours, expected, entitled: access.entitled, invoice: invoice.id, clock: frozen.frozen_time });
  }
  evidence.steps.push({ stage, paidPeriodEnd: iso(ended), cases });
  assert.ok(cases.every(check => check.expected === check.entitled), 'Garage past_due entitlement differs from the two-day rule');
  evidence.result = 'PASS';
} catch (error) {
  evidence.result = 'FAIL';
  evidence.failure = { stage, reason: error.message };
  process.exitCode = 1;
} finally {
  if (clock) {
    evidence.clock = clock.id;
    try {
      await stripe(`test_helpers/test_clocks/${clock.id}`, undefined, 'DELETE');
    } catch {
      evidence.clockCleanup = 'Stripe did not confirm deletion of the synthetic clock';
    }
  }
  await writeFile('garage-billing-qa-result.json', JSON.stringify(evidence, null, 2) + '\n');
  console.log(`${evidence.result}: Garage Sandbox E2E${evidence.failure ? ` (${evidence.failure.stage}: ${evidence.failure.reason})` : ''}`);
}
