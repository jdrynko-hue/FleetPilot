// Keeps the Flutter subscription page aligned with the SQL catalogue and the
// Edge function. Flutter itself is not needed: the Dart sources are parsed.
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (p) => readFileSync(new URL(`../${p}`, import.meta.url), 'utf8');
const sql = read('supabase/migrations/20261203130000_flotaryx_garage_billing_production.sql');
const repo = read('lib/garage/garage_billing_repository.dart');
const text = read('lib/garage/garage_billing_text.dart');
const hub = read('lib/ecosystem/ecosystem_module_hub.dart');
const config = read('lib/core/app_config.dart');
const edge = read('supabase/functions/flotaryx-garage-billing/index.ts');
const LANGS = ['pl', 'en', 'de', 'sk', 'cs', 'hu', 'ro', 'es', 'fr', 'it', 'uk', 'pt'];

test('Dart monthly prices equal the SQL catalogue, yearly is 10x', () => {
  const sqlMonthly = {};
  for (const m of sql.matchAll(/\('(starter|team|pro)',\s*'(gbp|eur|pln)',\s*'(month|year)',\s*(\d+)\)/g)) {
    sqlMonthly[`${m[2]}/${m[1]}/${m[3]}`] = Number(m[4]);
  }
  assert.equal(Object.keys(sqlMonthly).length, 18);
  const block = repo.slice(repo.indexOf('garageMonthlyMinor'), repo.indexOf('/// Yearly'));
  let seen = 0;
  for (const c of block.matchAll(/'(gbp|eur|pln)':\s*\{([^}]*)\}/g)) {
    for (const p of c[2].matchAll(/'(starter|team|pro)':\s*(\d+)/g)) {
      seen++;
      assert.equal(Number(p[2]), sqlMonthly[`${c[1]}/${p[1]}/month`], `${c[1]} ${p[1]} month`);
      assert.equal(Number(p[2]) * 10, sqlMonthly[`${c[1]}/${p[1]}/year`], `${c[1]} ${p[1]} year`);
    }
  }
  assert.equal(seen, 9);
  assert.match(repo, /'year' => monthly \* 10/);
});

test('every language has all 24 keys with equal placeholders to English', () => {
  const keys = [...text.slice(text.indexOf('keys = <String>['), text.indexOf('];')).matchAll(/'(\w+)'/g)].map((m) => m[1]);
  assert.equal(keys.length, 24);
  const lists = {};
  for (const lang of LANGS) {
    const start = text.indexOf(`'${lang}': [`);
    assert.ok(start > 0, lang);
    const end = text.indexOf('],', start);
    lists[lang] = [...text.slice(start, end).matchAll(/^\s{6}"((?:[^"\\]|\\.)*)",$/gm)].map((m) => m[1]);
    assert.equal(lists[lang].length, keys.length, lang);
  }
  const ph = (s) => (s.match(/\{\w+\}/g) || []).sort().join();
  for (const lang of LANGS) {
    lists[lang].forEach((s, i) => {
      assert.ok(s.trim().length > 0, `${lang} ${keys[i]}`);
      assert.equal(ph(s), ph(lists.en[i]), `${lang} ${keys[i]} placeholders`);
      if (lang !== 'en' && !['monthly'].includes(keys[i]) && s.length > 12) {
        assert.notEqual(s, lists.en[i], `${lang} ${keys[i]} is still English`);
      }
    });
  }
});

test('request body matches what the Edge function reads', () => {
  for (const field of ['action', 'workspace_id', 'plan_code', 'billing_interval']) {
    assert.ok(repo.includes(`'${field}'`), field);
    assert.ok(edge.includes(field === 'action' ? 'input.action' : field === 'workspace_id' ? 'input.workspace_id' : `input.${field}`), field);
  }
  assert.match(repo, /flotaryx-garage-billing/);
  assert.match(repo, /garage_workspace_entitlement/);
  assert.match(repo, /'p_workspace'/);
});

test('Stripe return URLs and error texts the screen relies on exist in the function', () => {
  assert.match(edge, /garage_billing=success/);
  const entry = read('lib/auth/portal_entry.dart');
  const authGate = read('lib/auth/auth_gate.dart');
  const gate = read('lib/ecosystem/ecosystem_gate.dart');
  assert.match(entry, /garage_billing'\] == 'success'/);
  assert.match(authGate, /isGarageCheckoutReturn\(launchUri\)/);
  assert.match(gate, /returnedFromCheckout: true/);
  for (const phrase of ['already has a subscription', 'still open', 'currency', 'not available']) {
    assert.ok(edge.includes(phrase), phrase);
  }
});

test('the page is opt-in per backend, owner only, and never touches the Fleet form', () => {
  assert.match(config, /FLOTARYX_GARAGE_BILLING'/);
  assert.match(config, /FLOTARYX_GARAGE_BILLING_PRODUCTION'/);
  assert.match(hub, /destination\.canConfigure && AppConfig\.garageBillingEnabled/);
  assert.doesNotMatch(read('lib/garage/garage_billing_screen.dart'), /company\/billing_screen|flotaryx-create-checkout|flotaryx-live/);
  // No client code may write the billing schema directly.
  assert.doesNotMatch(repo + read('lib/garage/garage_billing_screen.dart'), /garage_private|client\.from\(/);
});
