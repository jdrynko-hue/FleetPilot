import assert from 'node:assert/strict';
import { test, beforeEach } from 'node:test';

let handler;
let env;
let queue;
let calls;
const json = (body, status = 200) => new Response(JSON.stringify(body), { status });

globalThis.Deno = {
  serve: callback => { handler = callback; },
  env: { get: key => env[key] },
};
env = { SUPABASE_URL: 'https://prod.supabase.test', SUPABASE_SERVICE_ROLE_KEY: 'mock_service' };

globalThis.fetch = async (url, init = {}) => {
  const u = new URL(url);
  if (u.pathname === '/rest/v1/fleetpilot_scheduler_config') return json([{ secret: 'cron-secret' }]);
  if (u.pathname === '/rest/v1/rpc/fleetpilot_generate_notifications') return json(2);
  if (u.pathname === '/rest/v1/rpc/fleetpilot_claim_test_email_alerts'
    || u.pathname === '/rest/v1/rpc/fleetpilot_claim_email_alerts') {
    calls.push({ rpc: u.pathname.split('/').pop(), body: JSON.parse(init.body) });
    return json(queue.shift() ?? []);
  }
  if (u.pathname === '/rest/v1/rpc/fleetpilot_complete_email_alert') {
    calls.push({ rpc: 'complete', body: JSON.parse(init.body) });
    return json(true);
  }
  if (u.hostname === 'api.resend.com') {
    const body = JSON.parse(init.body);
    calls.push({ resend: body, key: init.headers['Idempotency-Key'] });
    return body.to[0] === 'bad@example.test' ? json({}, 422) : json({ id: 'email_mock' });
  }
  throw new Error('Unexpected request ' + url);
};

await import('../supabase/functions/fleetpilot-daily-reminders/index.ts');

const item = (over = {}) => ({
  notification_id: 'n-1', recipient_email: 'owner@example.test', recipient_locale: 'pl',
  notification_kind: 'mot', vehicle_registration: 'AB12 CDE',
  deadline_date: '2026-12-10', deadline_mileage: null, reminder_stage: 7, ...over,
});
const post = (key = 'cron-secret', method = 'POST') =>
  handler(new Request('https://x.test/', { method, headers: key ? { 'x-fleetpilot-cron-key': key } : {} }));

beforeEach(() => {
  calls = []; queue = [];
  env = {
    SUPABASE_URL: 'https://prod.supabase.test', SUPABASE_SERVICE_ROLE_KEY: 'mock_service',
    RESEND_API_KEY: 're_mock', RESEND_TEST_EMAIL: 'me@example.test', REMINDERS_THROTTLE_MS: '0',
  };
});

test('requires POST and a valid cron key', async () => {
  assert.equal((await post('cron-secret', 'GET')).status, 405);
  assert.equal((await post(null)).status, 401);
  assert.equal((await post('wrong')).status, 401);
  assert.deepEqual(calls, []);
});

test('default (test) mode only claims the test recipient and uses the Resend sandbox sender', async () => {
  queue = [[item({ recipient_email: 'me@example.test' })]];
  const response = await post();
  const body = await response.json();
  assert.equal(response.status, 200);
  assert.equal(body.mode, 'test');
  assert.equal(calls.find(c => c.rpc === 'fleetpilot_claim_test_email_alerts').body._test_email, 'me@example.test');
  assert.equal(calls.some(c => c.rpc === 'fleetpilot_claim_email_alerts'), false);
  const mail = calls.find(c => c.resend).resend;
  assert.equal(mail.from, 'Flotaryx <onboarding@resend.dev>');
  assert.deepEqual(mail.to, ['me@example.test']);
});

test('live mode refuses a missing or foreign sender address', async () => {
  env.REMINDERS_MODE = 'live';
  assert.equal((await post()).status, 503);
  env.REMINDERS_FROM = 'Flotaryx <reminders@example.com>';
  assert.equal((await post()).status, 503);
  env.REMINDERS_FROM = 'Flotaryx <reminders@flotaryx.com.evil.test>';
  assert.equal((await post()).status, 503);
  assert.equal(calls.some(c => c.resend), false);
});

test('live mode sends to real recipients in their language and completes each alert', async () => {
  env.REMINDERS_MODE = 'live';
  env.REMINDERS_FROM = 'Flotaryx <reminders@flotaryx.com>';
  queue = [[
    item(),
    item({ notification_id: 'n-2', recipient_email: 'bad@example.test', recipient_locale: 'en', reminder_stage: -1 }),
    item({ notification_id: 'n-3', recipient_email: 'km@example.test', recipient_locale: 'de',
      notification_kind: 'service_mileage', deadline_date: null, deadline_mileage: 90000, reminder_stage: 500 }),
  ]];
  const body = await (await post()).json();
  assert.deepEqual([body.mode, body.processed, body.sent, body.failed], ['live', 3, 2, 1]);
  const mails = calls.filter(c => c.resend).map(c => c.resend);
  assert.equal(mails[0].from, 'Flotaryx <reminders@flotaryx.com>');
  assert.deepEqual(mails[0].to, ['owner@example.test']);
  assert.match(mails[0].subject, /Przegląd techniczny.*termin za 7 dni/);
  assert.match(mails[1].subject, /MOT.*overdue/);
  assert.match(mails[2].text, /Service mileage target: 90000/); // unsupported locale falls back to English
  assert.equal(calls.find(c => c.resend).key, 'fleetpilot-notification-n-1');
  const done = calls.filter(c => c.rpc === 'complete').map(c => c.body);
  assert.deepEqual(done.map(d => d._delivered), [true, false, true]);
  assert.equal(done[1]._error, 'HTTP 422');
  assert.equal(calls.some(c => c.rpc === 'fleetpilot_claim_test_email_alerts'), false);
});

test('live mode keeps claiming until the queue is empty', async () => {
  env.REMINDERS_MODE = 'live';
  env.REMINDERS_FROM = 'reminders@flotaryx.com';
  queue = [[item()], [item({ notification_id: 'n-9' })]];
  const body = await (await post()).json();
  assert.equal(body.processed, 2);
  assert.equal(calls.filter(c => c.rpc === 'fleetpilot_claim_email_alerts').length, 3);
});

test('messages are plain text and never echo secrets', async () => {
  env.REMINDERS_MODE = 'live';
  env.REMINDERS_FROM = 'reminders@flotaryx.com';
  queue = [[item({ vehicle_registration: '<b>X</b>' })]];
  const response = await post();
  const text = JSON.stringify(calls.find(c => c.resend).resend);
  assert.equal('html' in calls.find(c => c.resend).resend, false);
  assert.equal((await response.text()).includes('re_mock'), false);
  assert.equal(text.includes('mock_service'), false);
});
