// Static guard for the past_due grace migration (the behaviour itself is
// covered by tests/garage_billing_grace.sql on a real Postgres).
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';

const file = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8');
const sql = file('supabase/migrations/20261203140000_flotaryx_garage_billing_past_due_grace.sql');
const code = sql.replace(/--[^\n]*/g, '');
const base = file('supabase/migrations/20261203130000_flotaryx_garage_billing_production.sql');

test('migration sorts after the billing migration and only touches garage_private plus two functions', () => {
  assert.ok('20261203140000' > '20261203130000');
  const alters = [...code.matchAll(/alter table\s+([\w.]+)/gi)].map(m => m[1]);
  assert.deepEqual(alters, ['garage_private.billing_subscriptions']);
  assert.equal(/create policy|create trigger|drop table|drop function/i.test(code), false);
  const fns = [...code.matchAll(/create or replace function\s+([\w.]+)/gi)].map(m => m[1]).sort();
  assert.deepEqual(fns, ['public.garage_billing_apply_subscription_event', 'public.garage_workspace_entitlement']);
});

test('grace is exactly 3 days, past_due only, measured from past_due_since', () => {
  assert.equal([...code.matchAll(/interval '72 hours'/g)].length, 2); // the check and grace_ends_at
  assert.match(code, /sub\.status = 'past_due'/);
  assert.match(code, /sub\.past_due_since \+ interval '72 hours'/);
  assert.doesNotMatch(code, /'unpaid'\)\s*\n?\s*and sub\.past_due_since/);
  // the 2-day tolerance for delayed renewal webhooks is kept for trialing/active
  assert.match(code, /sub\.status in \('trialing', 'active'\)/);
  assert.match(code, /current_period_end > now\(\) - interval '2 days'/);
});

test('apply function keeps its original guards and signature', () => {
  const pick = (s) => s.slice(s.indexOf('create or replace function public.garage_billing_apply_subscription_event('),
    s.indexOf('$function$;', s.indexOf('as $function$', s.indexOf('garage_billing_apply_subscription_event('))));
  const orig = pick(base), next = pick(code);
  for (const guard of ["auth.role() is distinct from 'service_role'", "'duplicate'", "'stale'",
    'garage_price_mismatch', 'garage_customer_mismatch', 'garage_subscription_conflict',
    'billing_trial_claims', "state = 'completed'"]) {
    assert.ok(orig.includes(guard) && next.includes(guard), guard);
  }
  assert.equal(orig.slice(0, orig.indexOf('as $function$')), next.slice(0, next.indexOf('as $function$')));
});

test('grants are re-issued: apply is service_role only, entitlement is member-callable', () => {
  assert.match(code, /grant execute on function public\.garage_billing_apply_subscription_event\([^)]*\)\s*to service_role;/);
  assert.match(code, /revoke all on function public\.garage_billing_apply_subscription_event\([^)]*\)\s*from public, anon, authenticated;/);
  assert.match(code, /grant execute on function public\.garage_workspace_entitlement\(uuid\) to authenticated, service_role;/);
  assert.match(code, /revoke all on function public\.garage_workspace_entitlement\(uuid\) from public, anon;/);
  assert.match(code, /'in_grace'/);
  assert.match(code, /'grace_ends_at'/);
});
