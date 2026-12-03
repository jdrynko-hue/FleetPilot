import assert from 'node:assert/strict';
import { randomBytes, randomUUID } from 'node:crypto';
import { readFile, writeFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { setTimeout as delay } from 'node:timers/promises';

const sandbox = 'acct_1UUsQM2VsSHVzjn3';
const stripeKey = process.env.GARAGE_QA_STRIPE_SECRET_KEY;
const workspace = randomUUID();
const tag = `garage-e2e-${workspace}`;
const hour = 3600;
const iso = seconds => new Date(seconds * 1000).toISOString();
const evidence = { sandbox, database: 'disposable PostgreSQL', workspace, steps: [] };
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
  if (!/^(sk|rk)_test_[A-Za-z0-9]+$/.test(stripeKey ?? '')) {
    throw new Error('Missing or invalid Stripe Sandbox key');
  }
  const [account, balance] = await Promise.all([stripe('account'), stripe('balance')]);
  if (account.id !== sandbox || balance.livemode !== false) throw new Error('Stripe account is outside the Garage QA Sandbox');
  const prices = await stripe('prices?active=true&lookup_keys[]=flotaryx_garage_starter_eur_month');
  if (prices.data.length !== 1) throw new Error('Expected one Garage Starter monthly EUR price');
  const price = sandboxObject(prices.data[0], 'price');
  if (price.currency !== 'eur' || price.unit_amount !== 4500 || price.tax_behavior !== 'exclusive'
      || price.recurring?.interval !== 'month' || price.recurring?.interval_count !== 1) {
    throw new Error('Garage QA price differs from Starter EUR/month');
  }
  evidence.steps.push({ stage, livemode: false, price: price.id });
  return price.id;
}

async function assertCheckoutConflict(db, ownerId) {
  const ownerSession = randomBytes(32).toString('base64url');
  const serviceKey = randomBytes(32).toString('base64url');
  const env = { GARAGE_BILLING_ENABLED: 'true', GARAGE_BILLING_MODE: 'test', STRIPE_SECRET_KEY: 'sk_test_fixture',
    SUPABASE_URL: 'http://garage-fixture.invalid', SUPABASE_ANON_KEY: 'anon-fixture', SUPABASE_SERVICE_ROLE_KEY: serviceKey };
  const nativeFetch = globalThis.fetch;
  const rpc = {
    garage_billing_context: ['p_actor', 'p_workspace', 'p_mode'],
    garage_billing_reserve_checkout: ['p_actor', 'p_workspace', 'p_plan', 'p_interval', 'p_mode'],
  };
  await db.query("SELECT set_config('request.jwt.claim.role','service_role',false)");
  let handler;
  globalThis.Deno = { env: { get: key => env[key] }, serve: fn => { handler = fn; } };
  globalThis.fetch = async (url, init) => {
    const target = new URL(url);
    assert.ok(target.origin === env.SUPABASE_URL, 'Checkout conflict attempted outside the isolated fixture');
    if (target.pathname === '/auth/v1/user') {
      assert.ok(init.headers.Authorization === `Bearer ${ownerSession}`, 'Missing in-memory owner session');
      return Response.json({ id: ownerId, email: `${tag}@example.invalid`, email_confirmed_at: iso(Math.floor(Date.now() / 1000)) });
    }
    const name = target.pathname.split('/').at(-1);
    assert.ok(Object.hasOwn(rpc, name) && init.headers.Authorization === `Bearer ${serviceKey}`, 'Unexpected isolated billing RPC');
    const args = JSON.parse(init.body);
    const params = rpc[name].map((_, index) => `$${index + 1}`).join(',');
    try {
      const { rows: [row] } = await db.query(`SELECT public.${name}(${params}) AS result`, rpc[name].map(key => args[key]));
      return Response.json(row.result);
    } catch (error) {
      return Response.json({ message: error.message }, { status: 400 });
    }
  };

  let server;
  try {
    await import('../supabase/functions/flotaryx-garage-billing/index.ts');
    server = createServer(async (incoming, outgoing) => {
      try {
        const request = new Request('http://127.0.0.1/garage', {
          method: incoming.method, headers: incoming.headers, body: incoming, duplex: 'half',
        });
        const response = await handler(request);
        outgoing.writeHead(response.status, Object.fromEntries(response.headers));
        outgoing.end(await response.text());
      } catch {
        outgoing.writeHead(500).end();
      }
    });
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    const response = await nativeFetch(`http://127.0.0.1:${server.address().port}/garage`, {
      method: 'POST', headers: { Authorization: `Bearer ${ownerSession}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({ action: 'checkout', workspace_id: workspace, plan_code: 'starter', billing_interval: 'month' }),
      redirect: 'error', signal: AbortSignal.timeout(10_000),
    });
    const result = await response.json();
    assert.ok(response.status === 409 && result.error === 'This workshop already has a subscription. Use the billing portal.',
      'The Garage HTTP handler did not reject an active subscription with 409');
    return { http: response.status, message: result.error };
  } finally {
    globalThis.fetch = nativeFetch;
    delete globalThis.Deno;
    if (server?.listening) await new Promise(resolve => server.close(resolve));
  }
}

export async function verifyGarageTimeline(price, customer, trial, active, activeClock, cases, recovered) {
  const { PGlite } = await import('@electric-sql/pglite');
  const db = new PGlite();
  const ownerId = randomUUID();
  const realNow = Date.now;
  try {
    for (const path of ['tests/garage_billing_reminders_fixture.sql',
      'supabase/migrations/20261203130000_flotaryx_garage_billing_production.sql',
      'supabase/migrations/20261203140000_flotaryx_garage_billing_past_due_grace.sql']) {
      await db.exec(await readFile(new URL(`../${path}`, import.meta.url), 'utf8'));
    }
    await db.exec("UPDATE garage_private.billing_settings SET billing_mode = 'test'");
    await db.query("INSERT INTO public.garage_workspaces (id,owner_user_id,name,country,currency) VALUES ($1,$2,$3,'DE','EUR')",
      [workspace, ownerId, tag]);
    await db.query("INSERT INTO garage_private.billing_prices (stripe_price_id,plan_code,currency,billing_interval,stripe_mode) VALUES ($1,'starter','eur','month','test')", [price]);
    await db.query("SELECT set_config('request.jwt.claim.role','service_role',false)");
    await db.query("SELECT public.garage_billing_save_customer($1,'test',$2)", [workspace, customer]);

    async function apply(snapshot, clockTime) {
      Date.now = () => clockTime * 1000;
      await db.query("SELECT set_config('request.jwt.claim.role','service_role',false)");
      const periodEnd = snapshot.items?.data?.[0]?.current_period_end ?? snapshot.current_period_end;
      assert.ok(Number.isSafeInteger(periodEnd), 'Stripe snapshot did not include a billing period');
      const { rows: [saved] } = await db.query(`SELECT public.garage_billing_apply_subscription_event(
        $1, 'customer.subscription.updated', 'test', $2, $3, $4, $5, $6, $7, $8, false, now()) AS result`,
      [`evt_QAGarage${randomBytes(12).toString('hex')}`, workspace, customer, snapshot.id, price, snapshot.status,
        iso(snapshot.trial_end), iso(periodEnd)]);
      assert.ok(saved.result === 'applied', 'Isolated PostgreSQL did not accept the Stripe snapshot');
    }

    async function ownerEntitlement() {
      await db.query("SELECT set_config('request.jwt.claim.role','authenticated',false), set_config('request.jwt.claim.sub',$1,false)", [ownerId]);
      await db.exec('SET ROLE authenticated');
      const { rows: [result] } = await db.query('SELECT extract(epoch FROM now())::int AS clock, public.garage_workspace_entitlement($1) AS access', [workspace]);
      await db.exec('RESET ROLE');
      return result;
    }

    await apply(trial, trial.trial_end - 7 * 24 * hour);
    const trialAccess = (await ownerEntitlement()).access;
    assert.ok(trialAccess.status === 'trialing' && trialAccess.entitled === true, 'Synthetic Garage owner did not get trial access');
    await apply(active, activeClock);
    const conflict = await assertCheckoutConflict(db, ownerId);
    for (const entry of cases) {
      await apply(entry.snapshot, entry.clock);
      const { rows: [persisted] } = await db.query('SELECT extract(epoch FROM past_due_since)::int AS since FROM garage_private.billing_subscriptions WHERE workspace_id=$1', [workspace]);
      assert.ok(persisted.since === cases[0].clock, 'A repeated past_due snapshot changed the start of grace');
      const result = await ownerEntitlement();
      assert.ok(result.clock === entry.clock && result.access.status === 'past_due'
        && result.access.payment_issue === true, 'Isolated owner RPC differs from Stripe clock or status');
      entry.result.entitled = result.access.entitled;
      entry.result.inGrace = result.access.in_grace;
      entry.result.paymentIssue = result.access.payment_issue;
      entry.result.graceEndsAt = result.access.grace_ends_at;
    }

    await apply(recovered, cases.at(-1).clock + 1);
    const { rows: [persisted] } = await db.query('SELECT past_due_since FROM garage_private.billing_subscriptions WHERE workspace_id=$1', [workspace]);
    const recovery = (await ownerEntitlement()).access;
    assert.ok(persisted.past_due_since === null && recovery.status === 'active' && recovery.entitled === true
      && recovery.payment_issue === false && recovery.in_grace === false, 'Paid invoice did not reset Garage grace');
    return { trial: { status: trialAccess.status, entitled: trialAccess.entitled }, conflict,
      results: cases.map(entry => entry.result), recovery: { status: recovery.status, entitled: recovery.entitled, paymentIssue: recovery.payment_issue, pastDueSince: null } };
  } finally {
    Date.now = realNow;
    await db.close();
  }
}


async function run() {
  try {
    const price = await verifySandbox();
    stage = 'Create synthetic Stripe Sandbox clock and customer';
    const statusIs = value => state => state.status === value;
    const initial = Math.floor(Date.now() / 1000);
    clock = sandboxObject(await stripe('test_helpers/test_clocks', { name: tag, frozen_time: String(initial) }), 'clock');
    const customer = sandboxObject(await stripe('customers', {
      name: tag, test_clock: clock.id, 'metadata[qa_run]': tag,
    }), 'cus');

    stage = 'Sandbox trial and paid renewal';
    const visa = await attachTestCard(customer.id, 'pm_card_visa');
    const trial = sandboxObject(await stripe('subscriptions', {
      customer: customer.id, 'items[0][price]': price, 'items[0][quantity]': '1',
      trial_period_days: '7', default_payment_method: visa,
      'metadata[product]': 'garage-isolated-e2e', 'metadata[qa_run]': tag,
    }), 'sub');
    assert.ok(trial.status === 'trialing' && trial.trial_end - initial === 7 * 24 * hour, 'Expected a seven-day Sandbox trial');
    const activeClock = await advance(trial.trial_end + 24 * hour);
    const subPath = `subscriptions/${trial.id}`;
    const active = await eventually('Stripe active subscription', async () => sandboxObject(await stripe(subPath), 'sub'), statusIs('active'));
    assert.ok(/^in_[A-Za-z0-9]+$/.test(active.latest_invoice ?? ''), 'Missing paid Sandbox invoice ID');
    const paidInvoice = sandboxObject(await stripe(`invoices/${active.latest_invoice}`), 'in');
    assert.ok(paidInvoice.status === 'paid' && paidInvoice.amount_paid > 0, 'Missing first paid Sandbox invoice');
    evidence.steps.push({ stage, subscription: trial.id, paidInvoice: paidInvoice.id });

    stage = 'Failed renewal and three-day Garage grace';
    const ended = active.items?.data?.[0]?.current_period_end ?? active.current_period_end;
    assert.ok(Number.isSafeInteger(ended) && ended > trial.trial_end, 'Missing end of the paid Stripe period');
    const decline = await attachTestCard(customer.id, 'pm_card_chargeCustomerFail');
    sandboxObject(await stripe(subPath, { default_payment_method: decline }), 'sub');
    const firstFailure = (await advance(ended + 2 * hour)).frozen_time;
    const cases = [];
    for (const [minutes, expected] of [[0, true], [71 * 60 + 59, true], [72 * 60 + 1, false]]) {
      const clockTime = minutes === 0 ? firstFailure : (await advance(firstFailure + minutes * 60)).frozen_time;
      const overdue = await eventually('Stripe past_due', async () => sandboxObject(await stripe(subPath), 'sub'), statusIs('past_due'));
      assert.ok(/^in_[A-Za-z0-9]+$/.test(overdue.latest_invoice ?? ''), 'Missing Sandbox renewal invoice ID');
      const invoice = sandboxObject(await stripe(`invoices/${overdue.latest_invoice}`), 'in');
      assert.ok(invoice.attempt_count > 0 && invoice.status === 'open' && invoice.amount_remaining > 0, 'Missing attempted, unpaid Sandbox invoice');
      cases.push({ snapshot: overdue, clock: clockTime,
        result: { minutes, expected, invoice: invoice.id, clock: iso(clockTime) } });
    }
    const renewal = cases.at(-1).result.invoice;
    const settled = sandboxObject(await stripe(`invoices/${renewal}/pay`, { payment_method: visa }), 'in');
    assert.ok(settled.status === 'paid' && settled.amount_remaining === 0, 'Sandbox invoice payment did not clear the balance');
    const recovered = await eventually('Stripe recovery to active', async () => sandboxObject(await stripe(subPath), 'sub'), statusIs('active'));
    const verified = await verifyGarageTimeline(price, customer.id, trial, active, activeClock.frozen_time, cases, recovered);
    evidence.steps.push({ stage, firstFailure: iso(firstFailure), ...verified });
    assert.ok(verified.results.every(check => check.expected === check.entitled && check.expected === check.inGrace),
      'Garage past_due entitlement differs from the three-day rule');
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
}

if (import.meta.main) await run();
