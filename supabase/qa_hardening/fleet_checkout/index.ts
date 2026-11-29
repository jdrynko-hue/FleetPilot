const qaOrigin = "https://flotaryx-qa-preview.jakub-drynko.chatgpt.site";
const qaDatabase = "https://fyestmquqvkdebxxbcky.supabase.co";
const eurozone = new Set([
  "AT", "BE", "BG", "HR", "CY", "EE", "FI", "FR", "DE", "GR", "IE", "IT",
  "LV", "LT", "LU", "MT", "NL", "PT", "SK", "SI", "ES"
]);
const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function errorMessage(status: number) {
  return status === 401 ? "Please sign in again" : status === 403 ? "Not authorized to manage billing" : "An operation failed";
}
Deno.serve(async (req: Request): Promise<Response> => {
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const qaEnabled = Deno.env.get("FLOTARYX_FLEET_QA_CHECKOUT");
  const allowedOrigin = qaOrigin;
  const cors = {
    "Access-Control-Allow-Origin": allowedOrigin,
    "Access-Control-Allow-Headers": "authorization, apikey, x-client-info, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin",
  };
  function reply(data: Record<string, unknown>, status = 200): Response {
    return new Response(JSON.stringify(data), {
      status, headers: { ...cors, "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store" },
    });
  }

  // The private portal is opt-in and can only use the designated QA project.
  if (supabaseUrl !== qaDatabase || qaEnabled !== "true") return reply({ error: "Test billing is not configured" }, 503);
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return reply({ error: "POST required" }, 405);
  if (req.headers.get("origin") && req.headers.get("origin") !== allowedOrigin) {
    return reply({ error: "Origin not allowed" }, 403);
  }
  const stripeKey = Deno.env.get("FLOTARYX_FLEET_QA_STRIPE_SECRET_KEY");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  if (!stripeKey || !stripeKey.startsWith("sk_test_") || !supabaseUrl || !anonKey) {
    return reply({ error: "Test billing is not configured" }, 503);
  }
  const authorization = req.headers.get("Authorization") || "";
  if (!/^Bearer \S+$/.test(authorization)) return reply({ error: "Sign-in required" }, 401);
  let input: Record<string, unknown>;
  try {
    input = await req.json();
    if (!input || typeof input !== "object" || Array.isArray(input)) throw new Error("Invalid payload");
  } catch {
    return reply({ error: "Invalid JSON" }, 400);
  }
  // A business-only purchase must be expressly confirmed by the purchaser.
  if (input.business_purchase_confirmed !== true) {
    return reply({ error: "Business purchase confirmation is required" }, 400);
  }
  if (input.vat_registered !== undefined && typeof input.vat_registered !== "boolean") {
    return reply({ error: "VAT registration must be true or false" }, 400);
  }
  // Business eligibility and VAT registration are separate decisions.
  const vatRegistered = input.vat_registered === true;
  const companyId = input.company_id;
  const planCode = input.plan_code;
  const interval = input.billing_interval;
  const requestedCount = input.vehicle_count;
  if (typeof companyId !== "string" || !uuidPattern.test(companyId)
    || !["starter","pro","business"].includes(String(planCode))
    || !["month","year"].includes(String(interval))
    || (requestedCount !== undefined && (!Number.isInteger(requestedCount) || Number(requestedCount) < 1))) {
    return reply({ error: "Invalid company, plan, interval, or vehicle count" }, 400);
  }
  const authHeaders = { "apikey": anonKey, "Authorization": authorization };
  async function readRows(table: string, params: Record<string,string>): Promise<Record<string,unknown>[]> {
    const url = new URL(supabaseUrl + "/rest/v1/" + table);
    for (const [k,v] of Object.entries(params)) url.searchParams.set(k, v);
    const response = await fetch(url.toString(), { headers: authHeaders });
    if (!response.ok) throw new Error("Database lookup failed");
    const rows = await response.json();
    if (!Array.isArray(rows)) throw new Error("Database response invalid");
    return rows;
  }
  try {
    const profileResponse = await fetch(supabaseUrl + "/auth/v1/user", { headers: authHeaders });
    if (!profileResponse.ok) return reply({ error: "Authentication expired" }, 401);
    const user = await profileResponse.json();
    if (!user || typeof user.id !== "string" || typeof user.email !== "string" || !user.email.includes("@")) {
      return reply({ error: "Verified account email required" }, 401);
    }
    const memberships = await readRows("company_members", {
      select: "role", company_id: "eq." + companyId, user_id: "eq." + user.id,
    });
    if (!memberships.some(m => m.role === "owner" || m.role === "admin")) {
      return reply({ error: "Only fleet owners and administrators can manage subscriptions" }, 403);
    }
    const companies = await readRows("companies", {
      select: "country,currency", id: "eq." + companyId,
    });
    if (companies.length !== 1) return reply({ error: "Company not found" }, 404);
    const country = String(companies[0].country || "").trim().toUpperCase();
    const currency = country === "GB" ? "gbp" : country === "PL" ? "pln" : eurozone.has(country) ? "eur" : null;
    if (!currency) return reply({ error: "Billing in your company's country is not available yet" }, 409);
    const subscriptions = await readRows("company_subscriptions", {
      select: "status,billing_provider,stripe_customer_id,stripe_subscription_id,trial_ends_at",
      company_id: "eq." + companyId,
    });
    if (subscriptions.length !== 1) return reply({ error: "Company subscription is missing" }, 409);
    const current = subscriptions[0];
    // Private QA trials are granted by Supabase before the first paid Checkout.
    // A new or previously reserved Checkout must not collect payment early.
    if (current.billing_provider === "manual" && current.status === "trialing") {
      const trialEnd = typeof current.trial_ends_at === "string" ? Date.parse(current.trial_ends_at) : NaN;
      if (!Number.isFinite(trialEnd)) {
        return reply({ error: "Unable to confirm your fleet trial end date", code: "fleet_trial_unverified" }, 409);
      }
      if (trialEnd > Date.now()) {
        return reply({
          error: "Paid checkout opens after your fleet trial ends",
          code: "fleet_trial_active",
          trial_ends_at: current.trial_ends_at,
        }, 409);
      }
    }
    if (current.billing_provider === "stripe" && typeof current.stripe_subscription_id === "string"
      && current.stripe_subscription_id.length > 0) {
      // Restart is permitted only after verifying that the old Stripe TEST
      // subscription is actually canceled. Database state alone is insufficient.
      if (current.status !== "canceled" || !/^sub_[a-zA-Z0-9]+$/.test(current.stripe_subscription_id)
          || typeof current.stripe_customer_id !== "string"
          || !/^cus_[a-zA-Z0-9]+$/.test(current.stripe_customer_id)) {
        return reply({ error: "A Stripe subscription already exists. Use billing management to change it." }, 409);
      }
      const oldResponse = await fetch(
        "https://api.stripe.com/v1/subscriptions/" + encodeURIComponent(current.stripe_subscription_id),
        { headers: { Authorization: "Bearer " + stripeKey } },
      );
      if (!oldResponse.ok) {
        return reply({ error: "Cannot verify the previous subscription. Try again later." }, 502);
      }
      const oldSubscription = await oldResponse.json();
      if (oldSubscription.livemode !== false
          || oldSubscription.id !== current.stripe_subscription_id
          || oldSubscription.status !== "canceled"
          || oldSubscription.customer !== current.stripe_customer_id
          || oldSubscription.metadata?.company_id !== companyId) {
        return reply({ error: "The previous subscription is not confirmed canceled for this company." }, 409);
      }
    }
    const prices = await readRows("flotaryx_billing_prices", {
      select: "stripe_price_id,included_vehicles,max_vehicles,base_amount_minor,extra_vehicle_amount_minor",
      plan_code: "eq." + planCode, currency: "eq." + currency,
      billing_interval: "eq." + interval, stripe_mode: "eq.test", is_current: "eq.true",
    });
    if (prices.length !== 1) return reply({ error: "This subscription price is not available" }, 404);
    const price = prices[0];
    const included = Number(price.included_vehicles), max = Number(price.max_vehicles);
    const activeVehicles = await readRows("vehicles", {
      select: "id", company_id: "eq." + companyId, is_active: "eq.true", limit: "101",
    });
    const count = requestedCount === undefined
      ? Math.max(included, activeVehicles.length, 1)
      : Number(requestedCount);
    if (!Number.isInteger(count) || count < activeVehicles.length || count < 1 || count > max) {
      return reply({ error: "Vehicle count must cover your active fleet and stay within plan limits",
        active_vehicles: activeVehicles.length, maximum: max }, 400);
    }
    // Reserve a single checkout per fleet atomically in Postgres, even when
    // different devices request different plans concurrently.
    async function reserveCheckout(): Promise<Record<string, unknown> | null> {
      const response = await fetch(supabaseUrl + "/rest/v1/rpc/flotaryx_reserve_test_checkout", {
        method: "POST",
        headers: { ...authHeaders, "Content-Type": "application/json" },
        body: JSON.stringify({
          _company_id: companyId,
          _plan_code: String(planCode),
          _billing_interval: String(interval),
          _vehicle_count: count,
        }),
      });
      if (!response.ok) {
        console.error("Checkout reservation failed", response.status);
        return null;
      }
      return await response.json() ?? {};
    }

    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!serviceKey) return reply({ error: "Checkout preparation is unavailable" }, 503);
    const serviceHeaders = { apikey: serviceKey, Authorization: "Bearer " + serviceKey };
    async function releaseExpiredCheckout(): Promise<"released" | "retained" | "unavailable"> {
      const url = new URL(supabaseUrl + "/rest/v1/flotaryx_test_checkout_reservations");
      url.searchParams.set("company_id", "eq." + companyId);
      url.searchParams.set("select", "attempt_id,stripe_session_id,initiated_by,checkout_url");
      const response = await fetch(url.toString(), {
        headers: serviceHeaders,
      });
      if (!response.ok) return "unavailable";
      const rows = await response.json();
      if (!Array.isArray(rows) || rows.length !== 1) return "retained";
      const previous = rows[0];
      const sessionId = previous.stripe_session_id;
      if (typeof previous.attempt_id !== "string" || !uuidPattern.test(previous.attempt_id)
        || typeof previous.initiated_by !== "string" || !uuidPattern.test(previous.initiated_by)
        || typeof sessionId !== "string" || checkoutId(previous.checkout_url) !== sessionId) {
        return "retained";
      }

      const lookup = await fetch("https://api.stripe.com/v1/checkout/sessions/" + encodeURIComponent(sessionId), {
        headers: { Authorization: "Bearer " + stripeKey },
      });
      if (!lookup.ok) return "unavailable";
      const session = await lookup.json();
      // Incomplete, paid, mismatched, and unknown attempts keep the lock.
      if (session?.id !== sessionId || session.livemode !== false || session.mode !== "subscription"
        || session.status !== "expired" || session.payment_status !== "unpaid"
        || session.subscription !== null || session.client_reference_id !== companyId
        || session.metadata?.company_id !== companyId
        || session.metadata?.user_id !== previous.initiated_by) {
        return "retained";
      }

      const release = await fetch(supabaseUrl + "/rest/v1/rpc/flotaryx_release_expired_qa_checkout", {
        method: "POST",
        headers: { ...serviceHeaders, "Content-Type": "application/json" },
        body: JSON.stringify({
          _company_id: companyId, _attempt_id: previous.attempt_id,
          _session_id: sessionId, _actor_id: user.id,
        }),
      });
      if (!release.ok) return "unavailable";
      return (await release.json()) === true ? "released" : "retained";
    }

    let reservation = await reserveCheckout();
    if (!reservation) return reply({ error: "Checkout cannot be reserved for this fleet" }, 409);

    const releaseAndReserve = async () => {
      const result = await releaseExpiredCheckout();
      if (result === "unavailable") {
        return reply({ error: "Cannot verify or reconcile the previous checkout. Try again later." }, 502);
      }
      if (result === "released") reservation = await reserveCheckout();
      if (result !== "released" || reservation?.state !== "reserved") {
        return reply({ error: "Another checkout is already in progress for this fleet." }, 409);
      }
      return null;
    };

    if (reservation.state === "busy") {
      const blocked = await releaseAndReserve();
      if (blocked) return blocked;
    }
    if (!reservation || !["reserved", "ready"].includes(String(reservation.state))) {
      return reply({ error: "Invalid checkout reservation response" }, 503);
    }
    // Keep the POST request and its idempotency key unchanged. Verify actual
    // Stripe state by GET on both recovery and creation before returning a URL.
    let sessionExpiry = Date.parse(String(reservation.session_expires_at || ""));
    const quantity = planCode === "starter" ? 1 : count;
    const fleet = encodeURIComponent(companyId);
    const successUrl = `${allowedOrigin}/app/?billing=success&fleet=${fleet}&session_id={CHECKOUT_SESSION_ID}`;
    const cancelUrl = `${allowedOrigin}/app/?billing=cancel&fleet=${fleet}`;
    function checkoutId(url: unknown): string | null {
      if (typeof url !== "string") return null;
      try {
        const parsed = new URL(url);
        if (parsed.origin !== "https://checkout.stripe.com" || parsed.username || parsed.password) return null;
        return parsed.pathname.match(/^\/(?:c|g)\/pay\/(cs_test_[A-Za-z0-9]+)$/)?.[1] ?? null;
      } catch { return null; }
    }
    async function verifiedCheckout(sessionId: string, url: string): Promise<boolean | null> {
      const response = await fetch(
        "https://api.stripe.com/v1/checkout/sessions/" + encodeURIComponent(sessionId) + "?expand[]=line_items",
        { headers: { Authorization: "Bearer " + stripeKey } },
      );
      if (!response.ok) return null;
      const session = await response.json();
      const metadata = session?.metadata;
      const lines = session?.line_items;
      const line = Array.isArray(lines?.data) && lines.data.length === 1 ? lines.data[0] : null;
      return session?.id === sessionId && session.url === url
        && session.success_url === successUrl && session.cancel_url === cancelUrl
        && session.mode === "subscription" && session.livemode === false && session.status === "open"
        && session.client_reference_id === companyId && session.currency === currency
        && Number.isFinite(sessionExpiry) && session.expires_at === Math.floor(sessionExpiry / 1000)
        && session.expires_at > Date.now() / 1000
        && session.adaptive_pricing?.enabled === false
        && (session.managed_payments == null || session.managed_payments.enabled === false)
        && session.automatic_tax?.enabled === true
        && (session.tax_id_collection?.enabled ?? false) === vatRegistered
        && metadata?.company_id === companyId && metadata.user_id === user.id
        && metadata.plan_code === planCode && metadata.vehicle_count === String(count)
        && metadata.currency === currency && metadata.billing_interval === interval
        && metadata.vat_registered === String(vatRegistered)
        && (typeof current.stripe_customer_id !== "string" || !current.stripe_customer_id.startsWith("cus_")
          || session.customer === current.stripe_customer_id)
        && lines?.has_more === false && line?.quantity === quantity
        && line.price?.id === price.stripe_price_id && line.price.currency === currency
        && line.price.recurring?.interval === interval && line.price.recurring.interval_count === 1;
    }
    if (reservation.state === "ready") {
      const checkoutUrl = reservation.checkout_url;
      const sessionId = checkoutId(checkoutUrl);
      if (typeof checkoutUrl !== "string" || !sessionId) return reply({ error: "Invalid reserved Stripe URL" }, 503);
      const verified = await verifiedCheckout(sessionId, checkoutUrl);
      if (verified === null) return reply({ error: "Cannot verify the previous checkout" }, 502);
      if (verified) return reply({ url: checkoutUrl, mode: "test", reused: true });
      const blocked = await releaseAndReserve();
      if (blocked) return blocked;
      if (!reservation) return reply({ error: "Checkout reservation unavailable" }, 503);
      sessionExpiry = Date.parse(String(reservation.session_expires_at || ""));
    }
    const attemptId = reservation.attempt_id;
    if (typeof attemptId !== "string" || !uuidPattern.test(attemptId)
        || !Number.isFinite(sessionExpiry) || sessionExpiry < Date.now() + 30 * 60 * 1000) {
      // A reservation near its expiration should never cause an invalid Stripe request.
      return reply({ error: "Checkout reservation is not ready. Try again after it expires." }, 409);
    }

    const form = new URLSearchParams();
    form.set("mode", "subscription");
    form.set("success_url", successUrl);
    form.set("cancel_url", cancelUrl);
    form.set("client_reference_id", companyId);
    form.set("line_items[0][price]", String(price.stripe_price_id));
    form.set("line_items[0][quantity]", String(quantity));
    form.set("billing_address_collection", "required");
    // Sandbox-only direct Checkout is required to control currency and the
    // optional VAT-ID form. Managed Payments mandates adaptive pricing.
    // This function rejects live keys; production billing is separate.
    form.set("managed_payments[enabled]", "false");
    // Use the selected GBP/PLN/EUR price without IP-based conversion.
    form.set("adaptive_pricing[enabled]", "false");
    form.set("tax_id_collection[enabled]", String(vatRegistered));
    if (vatRegistered) form.set("tax_id_collection[required]", "if_supported");
    // Mirror production Checkout: Stripe computes the appropriate test tax.
    form.set("automatic_tax[enabled]", "true");
    form.set("locale", "auto");
    form.set("expires_at", String(Math.floor(sessionExpiry / 1000)));
    for (const [k,v] of Object.entries({
      company_id: companyId, user_id: user.id,
      plan_code: String(planCode), vehicle_count: String(count), currency, billing_interval: String(interval),
      vat_registered: String(vatRegistered),
    })) {
      form.set("metadata[" + k + "]", v);
      form.set("subscription_data[metadata][" + k + "]", v);
    }
    if (typeof current.stripe_customer_id === "string" && current.stripe_customer_id.startsWith("cus_")) {
      form.set("customer", current.stripe_customer_id);
      // Calculate tax from the billing address entered in this Checkout,
      // and retain the legal business name when collecting a tax ID.
      form.set("customer_update[address]", "auto");
      if (vatRegistered) form.set("customer_update[name]", "auto");
    } else {
      form.set("customer_email", user.email);
    }
    // The reservation ID stays constant for all retries of the same purchase,
    // so Stripe's idempotency works across callers and request windows.
    const checkoutKey = "flotaryx:sandbox:checkout-v2:" + attemptId;
    // Bind the exact outgoing request before its first external side effect.
    // A timeout must not let later catalog, VAT or customer changes reuse this
    // attempt with different parameters. Deploy only with the reviewed seal RPC.
    const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(
      JSON.stringify({ method: "POST", path: "/v1/checkout/sessions", key: checkoutKey, body: form.toString() }),
    ));
    const fingerprint = Array.from(new Uint8Array(digest), b => b.toString(16).padStart(2, "0")).join("");
    const seal = await fetch(supabaseUrl + "/rest/v1/rpc/flotaryx_seal_test_checkout", {
      method: "POST",
      headers: { ...serviceHeaders, "Content-Type": "application/json" },
      body: JSON.stringify({ _actor_id: user.id, _company_id: companyId,
        _attempt_id: attemptId, _request_sha256: fingerprint }),
    });
    if (!seal.ok) return reply({ error: "Checkout preparation is unavailable. Please retry." }, 503);
    if ((await seal.json()) !== true) {
      return reply({ error: "The previous checkout requires reconciliation before its billing details can change." }, 409);
    }
    // Hashing and the durable seal (including its response body) can consume
    // the creation window. Recheck the exact whole-second expiry sent to Stripe
    // without extending the sealed request or replacing an uncertain attempt.
    if (Math.floor(sessionExpiry / 1000) * 1000 < Date.now() + 30 * 60 * 1000) {
      return reply({ error: "Checkout creation window has elapsed. The previous attempt must be reconciled." }, 409);
    }
    const stripeResponse = await fetch("https://api.stripe.com/v1/checkout/sessions", {
      method: "POST",
      headers: {
        "Authorization": "Bearer " + stripeKey,
        "Content-Type": "application/x-www-form-urlencoded",
        "Idempotency-Key": checkoutKey,
      },
      body: form,
    });
    const checkout = await stripeResponse.json();
    if (!stripeResponse.ok || !checkout || checkoutId(checkout.url) !== checkout.id
        || typeof checkout.id !== "string" || !/^cs_test_[A-Za-z0-9]+$/.test(checkout.id)) {
      console.error("Stripe Checkout rejected request with status", stripeResponse.status);
      return reply({ error: "Unable to start test checkout" }, 502);
    }
    if (await verifiedCheckout(checkout.id, checkout.url) !== true) {
      return reply({ error: "Cannot verify the prepared checkout. Retry the same purchase." }, 502);
    }
    // Store the Stripe session before returning it to the user. If this fails,
    // a retry uses the same attempt key and can recover without another charge.
    const saved = await fetch(
      supabaseUrl + "/rest/v1/rpc/flotaryx_finalize_test_checkout", {
        method: "POST",
        headers: {
          apikey: serviceKey,
          Authorization: "Bearer " + serviceKey,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          _company_id: companyId,
          _attempt_id: attemptId,
          _session_id: checkout.id,
          _checkout_url: checkout.url,
        }),
      },
    );
    if (!saved.ok || (await saved.json()) !== true) {
      console.error("Checkout session could not be finalized", saved.status);
      return reply({ error: "Checkout finalization failed. Please retry." }, 503);
    }
    return reply({
      url: checkout.url, session_id: checkout.id, mode: "test",
      currency, plan_code: planCode, vehicle_count: count,
      amount_minor: Number(price.base_amount_minor) + Math.max(count - included,0) * Number(price.extra_vehicle_amount_minor),
    });
  } catch (error) {
    console.error("Stripe Checkout function failed:", error instanceof Error ? error.message : "Unknown error");
    return reply({ error: "Unable to prepare subscription checkout" }, 503);
  }
});

