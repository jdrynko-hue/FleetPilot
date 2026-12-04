import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { once } from 'node:events';
import { createRequire } from 'node:module';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { extname, resolve, sep } from 'node:path';

const { chromium } = createRequire(resolve(process.env.GARAGE_VISUAL_PLAYWRIGHT_DIR, 'package.json'))('playwright-core');
const assets = resolve('build/garage-visual-app');
const output = resolve('build/garage-billing-visual');
const types = { '.html':'text/html', '.js':'text/javascript', '.wasm':'application/wasm',
  '.json':'application/json', '.ttf':'font/ttf', '.otf':'font/otf', '.png':'image/png' };
const scenarios = ['none', 'trialing', 'active-cancel', 'past-due', 'canceled', 'non-owner', 'unsupported'];
const markets = [
  { language: 'en', country: 'GB', currency: 'gbp', price: '£39',
    ownerOnly: 'Only the workshop owner can manage the subscription.',
    unavailable: 'Subscriptions are not available for this country yet.' },
  { language: 'pl', country: 'PL', currency: 'pln', price: '99 zł',
    ownerOnly: 'Subskrypcją może zarządzać tylko właściciel warsztatu.',
    unavailable: 'Subskrypcje nie są jeszcze dostępne dla tego kraju.' },
  { language: 'de', country: 'DE', currency: 'eur', price: '€45',
    ownerOnly: 'Nur der Werkstattinhaber kann das Abo verwalten.',
    unavailable: 'Abos sind für dieses Land noch nicht verfügbar.' },
];

function fixture(scenario, currency) {
  const common = { entitled: false, enforced: false, currency, status: null, payment_issue: false };
  const plan = { plan_code: 'starter', billing_interval: 'month', current_period_end: '2027-01-20T12:00:00Z' };
  switch (scenario) {
    case 'trialing': return {...common, ...plan, status: 'trialing', entitled: true, trial_end: '2027-01-07T12:00:00Z'};
    case 'active-cancel': return {...common, ...plan, status: 'active', entitled: true, cancel_at_period_end: true};
    case 'past-due': return {...common, ...plan, status: 'past_due', payment_issue: true};
    case 'canceled': return {...common, ...plan, status: 'canceled'};
    default: return common;
  }
}

const server = createServer(async (req, res) => {
  const path = new URL(req.url, 'http://127.0.0.1').pathname;
  const absolute = resolve(assets, '.' + (path === '/' ? '/index.html' : path));
  if (!absolute.startsWith(assets + sep)) return res.writeHead(404).end();
  try { res.writeHead(200, { 'Content-Type': types[extname(absolute)] ?? 'application/octet-stream' }).end(await readFile(absolute)); }
  catch { res.writeHead(404).end(); }
});

await mkdir(output, {recursive:true});
server.listen(0, '127.0.0.1');
await once(server, 'listening');
const origin = `http://127.0.0.1:${server.address().port}`;
const browser = await chromium.launch({executablePath: process.env.GARAGE_VISUAL_CHROMIUM, headless:true});
const manifest = [];
try {
  for (const market of markets) {
    for (const [width,height] of [[320,900],[1280,960]]) {
      const context = await browser.newContext({ viewport: {width,height}, deviceScaleFactor: 1, serviceWorkers: 'block' });
      try {
        for (const scenario of scenarios) {
          const page = await context.newPage();
          try {
            const errors = [];
            let entitlementReads = 0;
            page.on('pageerror', e => errors.push(e.message));
            page.on('console', e => { if (/overflowed by|EXCEPTION CAUGHT/.test(e.text())) errors.push(e.text()); });
            await page.route('**/*', async route => {
              const url = new URL(route.request().url());
              if (url.origin !== origin) return route.abort();
              if (url.pathname === '/rest/v1/rpc/garage_workspace_entitlement') {
                const request = route.request();
                assert.equal(request.method(), 'POST');
                assert.equal(request.postDataJSON().p_workspace, '00000000-0000-4000-8000-000000000101');
                entitlementReads++;
                return route.fulfill({json: fixture(scenario, market.currency)});
              }
              return route.continue();
            });
            const url = new URL('/', origin);
            url.search = new URLSearchParams({scenario, language: market.language, country: scenario === 'unsupported' ? 'US' : market.country});
            const read = page.waitForResponse(res => res.url().endsWith('/rest/v1/rpc/garage_workspace_entitlement') && res.ok());
            await page.goto(url.href);
            await read;
            // The mocked response can arrive before Flutter publishes the loaded semantics.
            const readyText = {
              'non-owner': market.ownerOnly,
              unsupported: market.unavailable,
            }[scenario] ?? market.price;
            await page.waitForFunction(expected =>
              Array.from(document.querySelectorAll('flt-semantics')).some(el =>
                `${el.textContent ?? ''} ${el.getAttribute('aria-label') ?? ''}`.includes(expected)),
              readyText, { timeout: 15_000 });
            const semantics = await page.locator('flt-semantics').evaluateAll(els => els.map(el => `${el.textContent ?? ''} ${el.getAttribute('aria-label') ?? ''}`).join(' '));
            const country = url.searchParams.get('country');
            if (['none','trialing','active-cancel','past-due','canceled'].includes(scenario)) assert.ok(semantics.includes(market.price), `${scenario}: missing price ${market.price}`);
            if (scenario === 'unsupported' || scenario === 'non-owner') assert.ok(!semantics.includes(market.price), `${scenario}: plans exposed`);
            assert.equal(entitlementReads, 1);
            assert.deepEqual(errors, [], `${market.language}/${width}/${scenario}`);
            const filename = `${market.language}-${country}-${scenario}-${width}.png`;
            await page.screenshot({path: resolve(output,filename), animations:'disabled'});
            manifest.push({file:filename, locale:market.language, country, scenario, width, height, entitlementReads, layoutErrors:errors.length});
          } finally { await page.close(); }
        }
      } finally { await context.close(); }
    }
  }
  assert.equal(manifest.length,42);
  await writeFile(resolve(output,'manifest.json'), JSON.stringify(manifest,null,2)+'\n');
  console.log(`Verified ${manifest.length} Garage screenshots with mocked HTTP.`);
} finally {
  await browser.close();
  await new Promise((resolve,reject) => server.close(e => e ? reject(e) : resolve()));
}
