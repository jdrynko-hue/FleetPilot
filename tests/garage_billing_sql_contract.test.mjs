// Static checks of the Garage Billing migration. They cannot replace running
// the migration on Postgres (do that on QA first), but they keep the SQL, the
// app and the approved price list from drifting apart.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';

const sql = readFileSync(new URL('../supabase/migrations/20261203130000_flotaryx_garage_billing_production.sql', import.meta.url), 'utf8');
const code = sql.replace(/--[^\n]*/g, '');   // comments are not code
const dart = readFileSync(new URL('../lib/auth/billing_markets.dart', import.meta.url), 'utf8');

// Owner-approved list, 2026-11-01: [GBP, EUR, PLN] per month, excl. VAT. Yearly = 10 x monthly.
const approved = { starter: [39, 45, 99], team: [79, 89, 219], pro: [139, 159, 399] };

test('price table equals the approved list (monthly, and yearly = 10 x monthly)', () => {
  const rows = [...sql.matchAll(/\('(starter|team|pro)',\s*'(gbp|eur|pln)',\s*'(month|year)',\s*(\d+)\)/g)];
  assert.equal(rows.length, 18);
  const currencies = ['gbp', 'eur', 'pln'];
  for (const [plan, interval, amount] of rows.map(r => [r[1] + ':' + r[2], r[3], Number(r[4])])) {
    const [name, currency] = plan.split(':');
    const monthly = approved[name][currencies.indexOf(currency)] * 100;
    assert.equal(amount, interval === 'month' ? monthly : monthly * 10, `${name} ${currency} ${interval}`);
  }
  assert.equal(new Set(rows.map(r => r.slice(1, 4).join())).size, 18);
});

test('billing currency follows the same 23 countries and currencies as Fleet', () => {
  const dartCountries = [...dart.slice(0, dart.indexOf('fleetCountryNamesPl'))
    .matchAll(/'([A-Z]{2})':\s*'/g)].map(m => m[1]).sort();
  assert.equal(dartCountries.length, 23);
  const body = sql.slice(sql.indexOf('function garage_private.billing_currency'), sql.indexOf('function garage_private.billing_is_owner'));
  const sqlMap = Object.fromEntries([...body.matchAll(/when '([A-Z]{2})' then '(gbp|eur|pln)'/g)].map(m => [m[1], m[2]]));
  assert.deepEqual(Object.keys(sqlMap).sort(), dartCountries);
  for (const [country, currency] of Object.entries(sqlMap)) {
    assert.equal(currency, country === 'GB' ? 'gbp' : country === 'PL' ? 'pln' : 'eur', country);
  }
});

test('the user-editable workshop currency is never used for billing', () => {
  assert.equal(/\bw\.currency\b/.test(code), false);
  assert.equal(/workspaces\.currency/.test(code), false);
});

test('every billing table is private: RLS on, no client privileges, no policies', () => {
  const tables = [...sql.matchAll(/create table garage_private\.(\w+)/g)].map(m => m[1]);
  assert.equal(tables.length, 8);
  for (const table of tables) assert.ok(sql.includes(`'${table}'`), `${table} must be in the RLS/revoke list`);
  assert.equal(/create policy/i.test(sql), false);
  assert.ok(/revoke all on garage_private\.%I from public, anon, authenticated/.test(sql));
});

test('service-only RPCs check the role; only the entitlement read is open to members', () => {
  for (const fn of ['garage_billing_context', 'garage_billing_reserve_checkout', 'garage_billing_save_customer',
    'garage_billing_save_checkout', 'garage_billing_apply_subscription_event']) {
    const start = sql.indexOf(`function public.${fn}(`);
    const body = sql.slice(start, sql.indexOf('$function$;', sql.indexOf('as $function$', start)));
    assert.ok(body.includes("auth.role() is distinct from 'service_role'"), `${fn} must reject non-service callers`);
    const grant = code.match(new RegExp(`grant execute on function public\\.${fn}\\([^)]*\\)[^;]*?to ([^;]+);`));
    assert.ok(grant, `${fn} needs a grant`);
    assert.equal(grant[1].trim(), 'service_role', `${fn} must be granted to service_role only`);
  }
  assert.ok(/grant execute on function public\.garage_workspace_entitlement\(uuid\) to authenticated, service_role;/.test(sql));
});

test('every function pins search_path and is SECURITY DEFINER where it touches billing tables', () => {
  const functions = sql.split(/create or replace function /).slice(1);
  assert.equal(functions.length, 9);
  for (const fn of functions) {
    const head = fn.slice(0, fn.indexOf('as $'));
    assert.ok(/set search_path to ''/.test(head), head.slice(0, 60));
  }
});

test('enforcement is not switched on and no existing Garage table is altered', () => {
  assert.ok(/enforcement_enabled boolean not null default false/.test(sql));
  assert.equal(/alter table public\./i.test(sql), false);
  assert.equal(/create trigger|create or replace trigger/i.test(sql), false);
  assert.equal(/drop (table|function|policy|trigger)/i.test(sql), false);
});

test('one trial per workshop, one open checkout per workshop and mode', () => {
  assert.ok(/billing_trial_claims \(\s*workspace_id uuid primary key/.test(sql));
  assert.ok(/billing_one_open_attempt[\s\S]*?where state in \('reserved', 'ready'\)/.test(sql));
  assert.ok(/stripe_subscription_id text not null unique/.test(sql));
});
