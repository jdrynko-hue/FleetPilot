import assert from 'node:assert/strict';
import { createHmac, randomUUID } from 'node:crypto';
import { writeFile } from 'node:fs/promises';
import { chromium } from 'playwright';

const project = 'https://fyestmquqvkdebxxbcky.supabase.co';
const origin = 'https://flotaryx-qa-preview.jakub-drynko.chatgpt.site';
const publicKey = process.env.FLEET_QA_SUPABASE_PUBLISHABLE_KEY;
const serviceKey = process.env.FLEET_QA_SUPABASE_SERVICE_ROLE_KEY;
const stripeKey = process.env.FLEET_QA_STRIPE_SECRET_KEY;
const signingSecret = process.env.FLEET_QA_STRIPE_WEBHOOK_SECRET;
const report = [];
let checkpoint;

async function step(name, expected, run) {
  try {
    checkpoint = undefined;
    const evidence = await run();
    report.push({ step: name, expected, result: 'PASS', evidence });
  } catch (error) {
    report.push({ step: name, expected, observed: error.name, checkpoint, result: 'FAIL' });
    throw error;
  }
}

async function request(url, { method = 'GET', headers = {}, body, expected = 200, raw = false } = {}) {
  const response = await fetch(url, {
    method, headers, body, redirect: 'error', signal: AbortSignal.timeout(20_000),
  });
  assert.equal(response.status, expected, `${method} ${url.origin}${url.pathname} returned HTTP ${response.status}`);
  if (response.status === 204) return null;
  return raw ? response.text() : response.json();
}

function supabase(path, { token = serviceKey, key = serviceKey, method, body, expected, appOrigin } = {}) {
  return request(new URL(path, project), {
    method, expected, body: body === undefined ? undefined : JSON.stringify(body),
    headers: {
      apikey: key, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json',
      ...(appOrigin ? { Origin: origin } : {}),
      ...(method === 'PATCH' ? { Prefer: 'return=minimal' } : {}),
    },
  });
}

function stripe(path, { form, method, raw } = {}) {
  return request(new URL('/v1/' + path, 'https://api.stripe.com'), {
    method, raw,
    body: form === undefined ? undefined : new URLSearchParams(form),
    headers: { Authorization: `Bearer ${stripeKey}` },
  });
}

async function eventually(read, accepts) {
  const deadline = Date.now() + 90_000;
  while (Date.now() < deadline) {
    const value = await read();
    if (accepts(value)) return value;
    await new Promise(resolve => setTimeout(resolve, 3000));
  }
  throw new Error('QA state did not reach the expected result');
}

const checkout = (token, company, expected = 200) => supabase('/functions/v1/flotaryx-create-checkout', {
  method: 'POST', token, key: publicKey, appOrigin: true, expected,
  body: { company_id: company, plan_code: 'starter', billing_interval: 'month', vehicle_count: 5,
    business_purchase_confirmed: true, vat_registered: false },
});

async function createOwner() {
  const nonce = randomUUID();
  const email = `fleet-e2e-${nonce}@example.com`;
  const password = randomUUID() + 'Qa0!';
  await supabase('/auth/v1/admin/users', {
    method: 'POST', body: { email, password, email_confirm: true },
  });
  const session = await supabase('/auth/v1/token?grant_type=password', {
    method: 'POST', token: publicKey, key: publicKey, body: { email, password },
  });
  return session.access_token;
}

async function createCompany(token) {
  const company = await supabase('/rest/v1/rpc/create_company_for_current_user', {
    method: 'POST', token, key: publicKey,
    body: { _name: `Fleet billing E2E ${randomUUID()}`, _country: 'GB', _currency: 'GBP' },
  });
  assert.match(company, /^[a-f0-9-]{36}$/);
  return company;
}

async function subscription(company) {
  const rows = await supabase(`/rest/v1/company_subscriptions?company_id=eq.${company}`);
  assert.equal(rows.length, 1);
  return rows[0];
}

async function hasFleetAccess(token, company) {
  const rows = await supabase('/rest/v1/rpc/get_company_entitlements', {
    method: 'POST', token, key: publicKey, body: { _company_id: company },
  });
  assert.equal(rows.length, 1);
  assert.equal(typeof rows[0].is_access_active, 'boolean');
  return rows[0].is_access_active;
}

async function expireTrial(company) {
  await supabase(`/rest/v1/company_subscriptions?company_id=eq.${company}&billing_provider=eq.manual&status=eq.trialing`, {
    method: 'PATCH', body: { trial_ends_at: new Date(Date.now() - 60_000).toISOString() }, expected: 204,
  });
  assert.ok(Date.parse((await subscription(company)).trial_ends_at) < Date.now());
}

async function sessionFromCheckout(response, company) {
  const url = new URL(response.url);
  assert.equal(url.origin, 'https://checkout.stripe.com');
  const id = url.pathname.match(/^\/(?:c|g)\/pay\/(cs_test_[A-Za-z0-9]+)$/)?.[1];
  assert.ok(id, 'Expected a Stripe Sandbox Checkout Session');
  const session = await stripe(`checkout/sessions/${id}`);
  assert.equal(session.livemode, false);
  assert.equal(session.client_reference_id, company);
  assert.equal(session.currency, 'gbp');
  assert.equal(session.cancel_url, `${origin}/app/?billing=cancel&fleet=${company}`);
  assert.equal(session.success_url, `${origin}/app/?billing=success&fleet=${company}&session_id={CHECKOUT_SESSION_ID}`);
  return { url, session };
}

async function fillCard(page, number) {
  const form = page.frameLocator('iframe[title="Secure embedded form frame"]');
  const card = form.locator('input[name="number"]');
  const cardOption = form.getByRole('button', { name: 'Card', exact: true });
  checkpoint = 'choose card';
  await cardOption.or(card).first().waitFor();
  if (!await card.isVisible()) await cardOption.click();

  // Stripe localizes the accessible labels according to the browser locale.
  // These field names were verified on the hosted Fleet Sandbox form.
  checkpoint = 'fill card number';
  await card.fill(number);
  checkpoint = 'fill card expiry';
  await form.locator('input[name="expiry"]').fill('1234');
  checkpoint = 'fill card security code';
  await form.locator('input[name="cvc"]').fill('123');

  checkpoint = 'fill billing address';
  await form.locator('input[name="name"]').fill('Fleet Sandbox test');
  await form.locator('select[name="country"]').selectOption('GB');
  const manualAddress = form.getByText(/enter address manually/i);
  if (await manualAddress.isVisible()) await manualAddress.click();
  await form.locator('input[name="addressLine1"]').fill('1 Test Street');
  await form.locator('input[name="locality"]').fill('London');
  await form.locator('input[name="postalCode"]').fill('SW1A 1AA');

  checkpoint = 'submit Stripe test card';
  await form.getByRole('button', { name: 'Pay and subscribe', exact: true }).click();
  return form;
}

async function verifyReplay(company, sessionId) {
  const events = await stripe('events?type=checkout.session.completed&limit=100');
  const event = events.data.find(item => item.livemode === false && item.data.object.id === sessionId);
  assert.ok(event, 'Expected the original sandbox checkout.session.completed event');
  const eventRows = () => supabase(`/rest/v1/flotaryx_stripe_processed_events?event_id=eq.${event.id}&company_id=eq.${company}`);
  const before = await eventually(eventRows, rows => rows.length === 1);
  const payload = await stripe(`events/${event.id}`, { raw: true });
  const original = JSON.parse(payload);
  assert.equal(original.livemode, false);
  assert.equal(original.data.object.client_reference_id, company);
  const timestamp = Math.floor(Date.now() / 1000);
  const signature = createHmac('sha256', signingSecret).update(`${timestamp}.${payload}`).digest('hex');
  const subscriptionBefore = await subscription(company);
  await request(new URL('/functions/v1/flotaryx-stripe-webhook', project), {
    method: 'POST', body: payload,
    headers: { 'Content-Type': 'application/json', 'Stripe-Signature': `t=${timestamp},v1=${signature}` },
  });
  assert.deepEqual(await eventRows(), before);
  const current = await subscription(company);
  for (const key of ['status', 'stripe_subscription_id', 'current_period_start', 'current_period_end']) {
    assert.equal(current[key], subscriptionBefore[key]);
  }
  return { event: event.id, ledgerRows: 1, status: current.status };
}

let browser;
try {
  await step('Preflight', 'QA project, Sandbox key and QA webhook signing secret supplied', async () => {
    assert.ok(publicKey && serviceKey && stripeKey?.startsWith('sk_test_') && signingSecret?.startsWith('whsec_'));
    const account = await stripe('account');
    assert.equal(account.id, process.env.FLEET_QA_STRIPE_ACCOUNT_ID);
    return { project, stripeAccount: account.id };
  });
  const token = await createOwner();
  const company = await createCompany(token);
  await step('Trial', 'New trial is exactly seven days; Checkout rejects payment during trial', async () => {
    const row = await subscription(company);
    assert.equal(row.status, 'trialing');
    assert.equal(Date.parse(row.trial_ends_at) - Date.parse(row.trial_started_at), 7 * 86400_000);
    assert.equal((await checkout(token, company, 409)).code, 'fleet_trial_active');
    return { trialDays: 7, checkoutStatus: 409 };
  });
  await expireTrial(company);
  browser = await chromium.launch();
  const paid = await sessionFromCheckout(await checkout(token, company), company);
  await step('First payment', 'Test card returned to QA; active subscription and matching paid GBP invoice', async () => {
    const page = await browser.newPage({ locale: 'en-GB' });
    try {
      await page.goto(paid.url.href);
      await fillCard(page, '4242424242424242');
      checkpoint = 'wait for success return to QA';
      await page.waitForURL(url => url.origin === origin
        && url.searchParams.get('billing') === 'success'
        && url.searchParams.get('fleet') === company
        && url.searchParams.get('session_id') === paid.session.id, { timeout: 60_000 });
    } finally {
      await page.close();
    }
    checkpoint = 'verify webhook and paid invoice';
    const row = await eventually(() => subscription(company), entry => entry.status === 'active');
    const session = await stripe(`checkout/sessions/${paid.session.id}`);
    assert.equal(session.payment_status, 'paid');
    assert.equal(row.stripe_subscription_id, session.subscription);
    assert.equal(row.stripe_customer_id, session.customer);
    assert.equal(row.billing_currency, 'gbp');
    assert.ok(Date.parse(row.current_period_end) > Date.parse(row.current_period_start));
    const invoice = await stripe(`invoices/${session.invoice}`);
    assert.equal(invoice.currency, 'gbp');
    assert.equal(invoice.livemode, false);
    assert.equal(invoice.status, 'paid');
    assert.ok(invoice.amount_paid > 0);
    assert.equal(await hasFleetAccess(token, company), true);
    return { invoice: invoice.id, currency: invoice.currency, amountPaidMinor: invoice.amount_paid, access: true };
  });
  await step('Duplicate delivery', 'Original signed Sandbox event created no additional ledger row or access change',
    () => verifyReplay(company, paid.session.id));
  await step('Second purchase', 'An active subscription rejects another Checkout with HTTP 409', async () => {
    await checkout(token, company, 409);
    return { checkoutStatus: 409 };
  });

  const declinedCompany = await createCompany(token);
  await expireTrial(declinedCompany);
  const declined = await sessionFromCheckout(await checkout(token, declinedCompany), declinedCompany);
  await step('Decline and cancel', 'Declined test card left Fleet unpaid; canceled Checkout can be restarted', async () => {
    const page = await browser.newPage({ locale: 'en-GB' });
    try {
      await page.goto(declined.url.href);
      const form = await fillCard(page, '4000000000000002');
      checkpoint = 'confirm card decline';
      await form.getByText(/card was declined|card has been declined/i).first().waitFor({ timeout: 45_000 });
      checkpoint = 'return from cancelled Checkout';
      await page.getByRole('link', { name: /back to flotaryx fleet qa/i }).click();
      await page.waitForURL(url => url.origin === origin
        && url.searchParams.get('billing') === 'cancel'
        && url.searchParams.get('fleet') === declinedCompany);
    } finally {
      await page.close();
    }
    assert.equal((await subscription(declinedCompany)).billing_provider, 'manual');
    assert.equal(await hasFleetAccess(token, declinedCompany), false);
    const expired = await stripe(`checkout/sessions/${declined.session.id}/expire`, { method: 'POST' });
    assert.equal(expired.status, 'expired');
    await supabase(`/rest/v1/flotaryx_test_checkout_reservations?company_id=eq.${declinedCompany}&stripe_session_id=eq.${declined.session.id}`, {
      method: 'PATCH', body: { reservation_expires_at: new Date(Date.now() - 60_000).toISOString() }, expected: 204,
    });
    const restarted = await sessionFromCheckout(await checkout(token, declinedCompany), declinedCompany);
    assert.notEqual(restarted.session.id, declined.session.id);
    await stripe(`checkout/sessions/${restarted.session.id}/expire`, { method: 'POST' });
    return { originalSession: expired.status, newSessionConfirmed: true, access: false };
  });
} catch (error) {
  console.error('Fleet Sandbox QA failed:', error.name);
  process.exitCode = 1;
} finally {
  await browser?.close();
  await writeFile('fleet-billing-qa-result.json', JSON.stringify(report, null, 2) + '\n');
}
