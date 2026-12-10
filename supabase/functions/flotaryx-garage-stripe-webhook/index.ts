// Flotaryx Garage: Stripe webhook (verify_jwt = false; authenticated by the
// Stripe signature). Events are never trusted as such: the subscription is
// read back from Stripe and only that snapshot is stored.
//
// Point a dedicated Stripe endpoint at this function (not the Fleet one) for:
// checkout.session.completed, customer.subscription.created/updated/deleted.
// Subscriptions without metadata.product = "garage" (e.g. Fleet) are ignored.

const interested = new Set([
  'checkout.session.completed', 'customer.subscription.created',
  'customer.subscription.updated', 'customer.subscription.deleted',
]);
const uuidRe = /^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
const reply = (body: Record<string, unknown>, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'no-store' },
});

function hexBytes(hex: string): Uint8Array | null {
  if (!/^[a-fA-F0-9]{64}$/.test(hex)) return null;
  const out = new Uint8Array(32);
  for (let i = 0; i < 32; i++) out[i] = parseInt(hex.substring(i * 2, i * 2 + 2), 16);
  return out;
}
function equal(a: Uint8Array, b: Uint8Array): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  return diff === 0;
}
async function validSignature(raw: string, header: string, secret: string): Promise<boolean> {
  const fields = header.split(',').map((x) => x.trim());
  const time = fields.find((x) => x.startsWith('t='))?.slice(2);
  const signatures = fields.filter((x) => x.startsWith('v1=')).map((x) => x.slice(3));
  if (!time || !/^\d{10,15}$/.test(time) || signatures.length === 0) return false;
  if (Math.abs(Date.now() / 1000 - Number(time)) > 300) return false;
  const key = await crypto.subtle.importKey('raw', new TextEncoder().encode(secret),
    { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const expected = new Uint8Array(await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(time + '.' + raw)));
  return signatures.some((s) => {
    const received = hexBytes(s);
    return received !== null && equal(expected, received);
  });
}
const iso = (v: unknown) => typeof v === 'number' && v > 1e9 ? new Date(v * 1000).toISOString() : null;

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method !== 'POST') return reply({ error: 'POST required' }, 405);
  if (Deno.env.get('GARAGE_BILLING_ENABLED') !== 'true') return reply({ error: 'Garage billing is not enabled yet' }, 503);

  const mode = Deno.env.get('GARAGE_BILLING_MODE') === 'live' ? 'live' : 'test';
  const stripeKey = Deno.env.get(mode === 'live' ? 'STRIPE_LIVE_SECRET_KEY' : 'STRIPE_SECRET_KEY') ?? '';
  const signingSecret = Deno.env.get(mode === 'live' ? 'GARAGE_STRIPE_LIVE_WEBHOOK_SECRET' : 'GARAGE_STRIPE_WEBHOOK_SECRET') ?? '';
  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const keyOk = mode === 'live' ? /^(sk|rk)_live_[A-Za-z0-9]+$/.test(stripeKey) : /^(sk|rk)_test_[A-Za-z0-9]+$/.test(stripeKey);
  if (!keyOk || !signingSecret.startsWith('whsec_') || !supabaseUrl || !serviceKey) {
    return reply({ error: 'Webhook not configured' }, 503);
  }

  const raw = await req.text();
  if (raw.length > 1_000_000) return reply({ error: 'Payload too large' }, 413);
  if (!(await validSignature(raw, req.headers.get('stripe-signature') || '', signingSecret))) {
    return reply({ error: 'Signature invalid' }, 400);
  }
  let event: Record<string, any>;
  try { event = JSON.parse(raw); } catch { return reply({ error: 'Invalid JSON' }, 400); }
  if (event.livemode !== (mode === 'live')) return reply({ error: 'Event belongs to another Stripe mode' }, 400);
  if (!interested.has(String(event.type))) return reply({ received: true, ignored: true });
  if (!/^evt_[A-Za-z0-9]+$/.test(String(event.id ?? ''))) return reply({ error: 'Invalid event ID' }, 400);

  let subscriptionId: unknown;
  if (event.type === 'checkout.session.completed') {
    const session = event.data?.object;
    if (session?.mode !== 'subscription') return reply({ received: true, ignored: true });
    if (session?.metadata?.product !== 'garage') return reply({ received: true, ignored: true });
    subscriptionId = session.subscription;
  } else {
    subscriptionId = event.data?.object?.id;
  }
  if (typeof subscriptionId !== 'string' || !/^sub_[A-Za-z0-9]+$/.test(subscriptionId)) {
    return reply({ error: 'Subscription ID missing' }, 400);
  }

  try {
    const observedAt = new Date().toISOString();
    const fetched = await fetch('https://api.stripe.com/v1/subscriptions/' + encodeURIComponent(subscriptionId),
      { headers: { Authorization: 'Bearer ' + stripeKey } });
    if (!fetched.ok) {
      console.error('Garage subscription fetch failed', fetched.status);
      return reply({ error: 'Unable to retrieve subscription' }, 502);
    }
    const sub = await fetched.json();
    if (sub.livemode !== (mode === 'live') || sub.id !== subscriptionId) {
      return reply({ error: 'Subscription environment mismatch' }, 400);
    }
    if (sub.metadata?.product !== 'garage') return reply({ received: true, ignored: true });

    const workspaceId = String(sub.metadata?.workspace_id ?? '');
    if (!uuidRe.test(workspaceId)) return reply({ error: 'Missing workshop mapping' }, 422);
    if (event.type === 'checkout.session.completed' && event.data.object.client_reference_id !== workspaceId) {
      return reply({ error: 'Checkout and subscription disagree' }, 422);
    }
    const items = sub.items?.data;
    if (!Array.isArray(items) || items.length !== 1 || items[0].quantity !== 1) {
      return reply({ error: 'Expected exactly one subscription item' }, 422);
    }
    const priceId = typeof items[0].price === 'string' ? items[0].price : items[0].price?.id;
    const customerId = typeof sub.customer === 'string' ? sub.customer : sub.customer?.id;
    if (!/^price_[A-Za-z0-9]+$/.test(String(priceId ?? '')) || !/^cus_[A-Za-z0-9]+$/.test(String(customerId ?? ''))) {
      return reply({ error: 'Invalid subscription identifiers' }, 422);
    }
    // Newer API versions put the period on the item, older ones on the subscription.
    const periodEnd = iso(items[0].current_period_end) ?? iso(sub.current_period_end);
    // Customer Portal can schedule cancellation with cancel_at alone.
    const cancelAtPeriodEnd = sub.cancel_at_period_end === true ||
      (sub.status !== 'canceled' && periodEnd !== null && iso(sub.cancel_at) === periodEnd);

    const saved = await fetch(`${supabaseUrl}/rest/v1/rpc/garage_billing_apply_subscription_event`, {
      method: 'POST',
      headers: { apikey: serviceKey, Authorization: `Bearer ${serviceKey}`, 'Content-Type': 'application/json' },
      body: JSON.stringify({
        p_event_id: event.id, p_event_type: event.type, p_mode: mode, p_workspace: workspaceId,
        p_customer: customerId, p_subscription: subscriptionId, p_price: priceId, p_status: sub.status,
        p_trial_end: iso(sub.trial_end), p_period_end: periodEnd,
        p_cancel_at_period_end: cancelAtPeriodEnd, p_observed_at: observedAt,
      }),
    });
    if (!saved.ok) {
      console.error('Garage subscription sync failed', saved.status, (await saved.text()).slice(0, 150));
      return reply({ error: 'Subscription sync failed' }, 503);
    }
    return reply({ received: true, result: await saved.json() });
  } catch (error) {
    console.error('Garage webhook failed', error instanceof Error ? error.message : 'unknown');
    return reply({ error: 'Processing unavailable' }, 503);
  }
});
