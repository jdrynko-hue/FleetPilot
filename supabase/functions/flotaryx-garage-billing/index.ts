// Flotaryx Garage: subscription Checkout and Customer Portal.
//
// GARAGE_BILLING_ENABLED must be exactly "true", otherwise every call is
// refused. GARAGE_BILLING_MODE is "test" (default) or "live" and must match
// the Stripe key prefix and the database's billing_settings.billing_mode.
// Never send a service key or Stripe key to the browser.

const uuidRe = /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
const json = (cors: Record<string, string>, body: Record<string, unknown>, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' },
  });

// PostgREST error text -> HTTP status and a message that is safe to show.
const dbErrors: Record<string, [number, string]> = {
  'Workshop owner required': [403, 'Only the workshop owner can manage the subscription'],
  'Workshop not found': [404, 'Workshop not found'],
  garage_subscription_exists: [409, 'This workshop already has a subscription. Use the billing portal.'],
  garage_checkout_pending: [409, 'A checkout for another plan is still open. Try again in a few minutes.'],
  garage_price_unavailable: [404, 'This plan is not available yet'],
  garage_currency_unavailable: [409, 'Billing is not available in this workshop\'s currency'],
};

type Row = Record<string, any>;

export function appOrigin(raw: string | undefined): string | null {
  try {
    const u = new URL(raw || 'https://flotaryx.com');
    if (u.protocol !== 'https:' || u.pathname !== '/' || u.search || u.hash || u.username) return null;
    return u.origin;
  } catch { return null; }
}

Deno.serve(async (request: Request): Promise<Response> => {
  const origin = appOrigin(Deno.env.get('GARAGE_APP_ORIGIN'));
  const cors = {
    'Access-Control-Allow-Origin': origin ?? 'https://flotaryx.com',
    'Access-Control-Allow-Headers': 'authorization, apikey, x-client-info, content-type',
    'Access-Control-Allow-Methods': 'POST, OPTIONS',
    'Vary': 'Origin',
  };
  const reply = (body: Record<string, unknown>, status = 200) => json(cors, body, status);

  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers: cors });
  if (request.method !== 'POST') return reply({ error: 'POST required' }, 405);
  const callerOrigin = request.headers.get('origin');
  if (callerOrigin && callerOrigin !== origin) return reply({ error: 'Origin not allowed' }, 403);
  if (Deno.env.get('GARAGE_BILLING_ENABLED') !== 'true') {
    return reply({ error: 'Garage billing is not enabled yet' }, 503);
  }

  const mode = Deno.env.get('GARAGE_BILLING_MODE') === 'live' ? 'live' : 'test';
  const stripeKey = Deno.env.get(mode === 'live' ? 'STRIPE_LIVE_SECRET_KEY' : 'STRIPE_SECRET_KEY') ?? '';
  const keyOk = mode === 'live' ? /^(sk|rk)_live_[A-Za-z0-9]+$/.test(stripeKey)
                                : /^(sk|rk)_test_[A-Za-z0-9]+$/.test(stripeKey);
  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!origin || !keyOk || !supabaseUrl || !anonKey || !serviceKey || anonKey === serviceKey) {
    return reply({ error: 'Garage billing is not configured' }, 503);
  }

  const authorization = request.headers.get('Authorization') || '';
  if (!/^Bearer \S+$/.test(authorization)) return reply({ error: 'Sign-in required' }, 401);
  let input: Row;
  try {
    input = await request.json();
    if (!input || typeof input !== 'object' || Array.isArray(input)) throw new Error('bad');
  } catch { return reply({ error: 'Invalid JSON' }, 400); }
  const action = input.action;
  const workspaceId = input.workspace_id;
  if (!['checkout', 'portal'].includes(action) || typeof workspaceId !== 'string' || !uuidRe.test(workspaceId)) {
    return reply({ error: 'Invalid workshop or action' }, 400);
  }

  class DbError extends Error {
    status: number;
    publicMessage: string;
    constructor(status: number, publicMessage: string) {
      super(publicMessage);
      this.status = status;
      this.publicMessage = publicMessage;
    }
  }
  const rpc = async (name: string, args: Row): Promise<any> => {
    const result = await fetch(`${supabaseUrl}/rest/v1/rpc/${name}`, {
      method: 'POST',
      headers: { apikey: serviceKey, Authorization: `Bearer ${serviceKey}`, 'Content-Type': 'application/json' },
      body: JSON.stringify(args),
    });
    const body = await result.json().catch(() => null);
    if (!result.ok) {
      const text = String(body?.message ?? '');
      const known = Object.entries(dbErrors).find(([key]) => text.includes(key));
      if (known) throw new DbError(known[1][0], known[1][1]);
      console.error('Garage billing RPC failed', name, result.status);
      throw new Error('database');
    }
    return body;
  };
  const stripe = async (path: string, form?: URLSearchParams, idempotencyKey?: string): Promise<{ ok: boolean; status: number; body: Row }> => {
    const response = await fetch('https://api.stripe.com/v1' + path, {
      method: form ? 'POST' : 'GET',
      headers: {
        Authorization: 'Bearer ' + stripeKey,
        ...(form ? { 'Content-Type': 'application/x-www-form-urlencoded' } : {}),
        ...(idempotencyKey ? { 'Idempotency-Key': idempotencyKey } : {}),
      },
      ...(form ? { body: form } : {}),
    });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) console.error('Garage Stripe error', response.status, body?.error?.code ?? 'unknown');
    return { ok: response.ok, status: response.status, body };
  };

  try {
    const authResponse = await fetch(`${supabaseUrl}/auth/v1/user`, { headers: { apikey: anonKey, Authorization: authorization } });
    if (!authResponse.ok) return reply({ error: 'Session expired' }, 401);
    const user = await authResponse.json();
    if (typeof user?.id !== 'string' || !uuidRe.test(user.id) || typeof user.email !== 'string'
        || !user.email.includes('@') || !user.email_confirmed_at) {
      return reply({ error: 'A confirmed account e-mail is required' }, 401);
    }

    const context = await rpc('garage_billing_context', { p_actor: user.id, p_workspace: workspaceId, p_mode: mode });

    if (action === 'portal') {
      if (typeof context.customer_id !== 'string' || !/^cus_[A-Za-z0-9]+$/.test(context.customer_id)) {
        return reply({ error: 'No billing account exists for this workshop yet' }, 409);
      }
      const form = new URLSearchParams({ customer: context.customer_id, return_url: `${origin}/app/?portal=garage` });
      const portal = await stripe('/billing_portal/sessions', form);
      if (!portal.ok || !String(portal.body.url ?? '').startsWith('https://billing.stripe.com/')) {
        return reply({ error: 'The Stripe Customer Portal is not enabled' }, 409);
      }
      return reply({ url: portal.body.url });
    }

    // ---- checkout ----
    if (!['starter', 'team', 'pro'].includes(input.plan_code) || !['month', 'year'].includes(input.billing_interval)) {
      return reply({ error: 'Invalid plan or billing interval' }, 400);
    }
    const reservation = await rpc('garage_billing_reserve_checkout', {
      p_actor: user.id, p_workspace: workspaceId, p_plan: input.plan_code,
      p_interval: input.billing_interval, p_mode: mode,
    });
    const nowSeconds = Math.floor(Date.now() / 1000);
    if (typeof reservation?.attempt_id !== 'string' || !uuidRe.test(reservation.attempt_id)
        || !Number.isSafeInteger(reservation.expires_at)) {
      return reply({ error: 'Checkout reservation is invalid' }, 409);
    }
    if (reservation.state === 'ready' && typeof reservation.checkout_url === 'string'
        && reservation.checkout_url.startsWith('https://checkout.stripe.com/')
        && reservation.expires_at > nowSeconds + 300) {
      return reply({ url: reservation.checkout_url, mode, resumed: true });
    }
    if (reservation.expires_at < nowSeconds + 31 * 60) {
      return reply({ error: 'Checkout reservation is about to expire. Try again shortly.' }, 409);
    }

    // The database's catalog is the source of truth: Stripe must agree with it.
    const priceId = String(reservation.price_id ?? '');
    const price = await stripe('/prices/' + encodeURIComponent(priceId));
    const p = price.body;
    if (!price.ok || p.id !== priceId || p.livemode !== (mode === 'live') || p.active !== true
        || p.currency !== reservation.currency || p.unit_amount !== Number(reservation.amount_minor)
        || p.billing_scheme !== 'per_unit' || p.type !== 'recurring'
        || p.recurring?.interval !== input.billing_interval || p.recurring?.interval_count !== 1
        || p.recurring?.usage_type !== 'licensed') {
      console.error('Garage price does not match the catalog');
      return reply({ error: 'This plan is temporarily unavailable' }, 409);
    }
    // Prices are quoted excl. VAT. Stripe Tax adds VAT only on top of "exclusive" prices.
    if (p.tax_behavior !== 'exclusive') {
      console.error('Garage price tax_behavior is not exclusive');
      return reply({ error: 'This plan is temporarily unavailable' }, 409);
    }

    let customerId: string | null = context.customer_id ?? null;
    if (!customerId) {
      const created = await stripe('/customers', new URLSearchParams({
        email: user.email, name: String(context.workspace_name ?? '').slice(0, 120),
        'metadata[workspace_id]': workspaceId, 'metadata[product]': 'garage',
      }), `flotaryx:garage:customer:${mode}:${workspaceId}`);
      if (!created.ok || !/^cus_[A-Za-z0-9]+$/.test(String(created.body.id ?? '')) || created.body.livemode !== (mode === 'live')) {
        return reply({ error: 'Unable to prepare the billing account' }, 502);
      }
      customerId = await rpc('garage_billing_save_customer', { p_workspace: workspaceId, p_mode: mode, p_customer: created.body.id });
    }
    if (typeof customerId !== 'string' || !/^cus_[A-Za-z0-9]+$/.test(customerId)) {
      return reply({ error: 'Unable to prepare the billing account' }, 502);
    }

    const attemptId = reservation.attempt_id;
    const form = new URLSearchParams();
    form.set('mode', 'subscription');
    form.set('customer', customerId);
    form.set('client_reference_id', workspaceId);
    form.set('line_items[0][price]', priceId);
    form.set('line_items[0][quantity]', '1');
    form.set('success_url', `${origin}/app/?portal=garage&garage_billing=success&session_id={CHECKOUT_SESSION_ID}`);
    form.set('cancel_url', `${origin}/app/?portal=garage&garage_billing=cancel`);
    form.set('expires_at', String(reservation.expires_at));
    // Currency comes from the workshop, never from the visitor's location.
    form.set('adaptive_pricing[enabled]', 'false');
    form.set('managed_payments[enabled]', 'false');
    form.set('locale', 'auto');
    // Stripe Tax: address is required to compute VAT; the business may add a VAT ID.
    form.set('automatic_tax[enabled]', 'true');
    form.set('billing_address_collection', 'required');
    form.set('customer_update[address]', 'auto');
    form.set('customer_update[name]', 'auto');
    form.set('tax_id_collection[enabled]', 'true');
    // The card is collected up front, also for the trial.
    form.set('payment_method_collection', 'always');
    if (Number(reservation.trial_days) === 7) form.set('subscription_data[trial_period_days]', '7');
    for (const [k, v] of Object.entries({ workspace_id: workspaceId, product: 'garage', attempt_id: attemptId })) {
      form.set(`metadata[${k}]`, v);
      form.set(`subscription_data[metadata][${k}]`, v);
    }

    const session = await stripe('/checkout/sessions', form, `flotaryx:garage:checkout:${mode}:${attemptId}`);
    const s = session.body;
    let host = '';
    try { host = new URL(String(s.url)).host; } catch { /* handled below */ }
    if (!session.ok || !/^cs_(test|live)_[A-Za-z0-9]+$/.test(String(s.id ?? '')) || s.livemode !== (mode === 'live')
        || s.mode !== 'subscription' || host !== 'checkout.stripe.com' || s.customer !== customerId
        || s.client_reference_id !== workspaceId) {
      return reply({ error: 'Unable to start checkout' }, 502);
    }
    const saved = await rpc('garage_billing_save_checkout', { p_attempt: attemptId, p_session: s.id, p_url: s.url });
    if (saved !== true) return reply({ error: 'Checkout could not be saved. Please retry.' }, 503);
    return reply({ url: s.url, mode, trial_days: Number(reservation.trial_days) });
  } catch (error) {
    if (error instanceof DbError) return reply({ error: error.publicMessage }, error.status);
    console.error('Garage billing failed', error instanceof Error ? error.message : 'unknown');
    return reply({ error: 'Garage billing is temporarily unavailable' }, 503);
  }
});
