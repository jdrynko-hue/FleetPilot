// Flotaryx: daily reminder e-mail worker.
// verify_jwt=false: the cron job supplies a private challenge that is checked
// against Postgres (see checkSecret).
//
// REMINDERS_MODE=test (default): legacy behaviour. Only reminders addressed to
//   RESEND_TEST_EMAIL are sent, from onboarding@resend.dev.
// REMINDERS_MODE=live: sends to real, opted-in recipients, from
//   REMINDERS_FROM, which must be an address on flotaryx.com.

const reply = (code: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), {
    status: code,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" },
  });

const base = Deno.env.get("SUPABASE_URL");
const legacy = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const serviceKey = legacy ?? (() => {
  try {
    return JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") || "{}")["default"];
  } catch { return undefined; }
})();

async function rpc(name: string, params: Record<string, unknown> = {}): Promise<unknown> {
  if (!base || !serviceKey) throw new Error("Missing internal configuration");
  const result = await fetch(`${base}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: {
      apikey: serviceKey,
      Authorization: `Bearer ${serviceKey}`,
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
    },
    body: JSON.stringify(params),
  });
  if (!result.ok) {
    console.error(`Flotaryx RPC ${name} failed with HTTP ${result.status}`);
    throw new Error(`Database operation ${name} failed`);
  }
  return await result.json();
}

async function checkSecret(provided: string | null): Promise<boolean> {
  if (!base || !serviceKey || !provided || provided.length > 128) return false;
  const answer = await fetch(
    `${base}/rest/v1/fleetpilot_scheduler_config?select=secret&id=eq.1`,
    { headers: { apikey: serviceKey, Authorization: `Bearer ${serviceKey}` } },
  );
  if (!answer.ok) return false;
  const rows = await answer.json();
  const expected = rows?.[0]?.secret;
  if (typeof expected !== "string") return false;
  const encoder = new TextEncoder();
  const [left, right] = await Promise.all([
    crypto.subtle.digest("SHA-256", encoder.encode(provided)),
    crypto.subtle.digest("SHA-256", encoder.encode(expected)),
  ]);
  let difference = 0;
  const a = new Uint8Array(left), b = new Uint8Array(right);
  for (let i = 0; i < a.length; i++) difference |= a[i] ^ b[i];
  return difference === 0;
}

type Notification = {
  notification_id: string;
  recipient_email: string;
  recipient_locale?: string;
  notification_kind: string;
  vehicle_registration: string;
  deadline_date: string | null;
  deadline_mileage: number | null;
  reminder_stage: number;
};

type Copy = {
  kinds: Record<string, string>;
  overdue: string; today: string; tomorrow: string; inDays: (n: number) => string;
  mileageLeft: (n: number) => string; mileageOver: string; mileageReached: string;
  vehicle: string; dueDate: string; mileageTarget: string; open: string; footer: string;
};

const copies: Record<string, Copy> = {
  en: {
    kinds: { mot: "Inspection (MOT)", insurance: "Insurance", service_date: "Service", service_mileage: "Service (mileage)" },
    overdue: "overdue", today: "due today", tomorrow: "due tomorrow", inDays: (n) => `due in ${n} days`,
    mileageLeft: (n) => `within ${n} of the service mileage`, mileageOver: "service mileage exceeded",
    mileageReached: "service mileage reached",
    vehicle: "Vehicle", dueDate: "Due date", mileageTarget: "Service mileage target",
    open: "Open Flotaryx to review and update the vehicle:",
    footer: "You receive this because e-mail reminders are enabled in your Flotaryx notification settings. You can turn them off there at any time.",
  },
  pl: {
    kinds: { mot: "Przegląd techniczny", insurance: "Ubezpieczenie", service_date: "Serwis", service_mileage: "Serwis (przebieg)" },
    overdue: "po terminie", today: "termin dzisiaj", tomorrow: "termin jutro", inDays: (n) => `termin za ${n} dni`,
    mileageLeft: (n) => `do przebiegu serwisowego zostało ok. ${n}`, mileageOver: "przekroczono przebieg serwisowy",
    mileageReached: "osiągnięto przebieg serwisowy",
    vehicle: "Pojazd", dueDate: "Termin", mileageTarget: "Przebieg serwisowy",
    open: "Otwórz Flotaryx, aby sprawdzić i zaktualizować pojazd:",
    footer: "Otrzymujesz tę wiadomość, ponieważ w ustawieniach powiadomień Flotaryx włączono przypomnienia e-mail. Możesz je w każdej chwili wyłączyć w tych ustawieniach.",
  },
};

export function buildMessage(item: Notification, appUrl: string): { subject: string; text: string } {
  const c = copies[String(item.recipient_locale ?? "en").toLowerCase()] ?? copies.en;
  const kind = c.kinds[item.notification_kind] ?? item.notification_kind;
  const stage = item.reminder_stage;
  let when: string;
  if (item.notification_kind === "service_mileage") {
    when = stage < 0 ? c.mileageOver : stage === 0 ? c.mileageReached : c.mileageLeft(stage);
  } else {
    when = stage < 0 ? c.overdue : stage === 0 ? c.today : stage === 1 ? c.tomorrow : c.inDays(stage);
  }
  const target = item.deadline_date
    ? `${c.dueDate}: ${item.deadline_date}`
    : `${c.mileageTarget}: ${item.deadline_mileage ?? "-"}`;
  // Text-only: the registration is user-supplied, so no HTML is ever generated.
  const subject = `Flotaryx: ${item.vehicle_registration} — ${kind} (${when})`;
  const text = `${kind}: ${when}\n${c.vehicle}: ${item.vehicle_registration}\n${target}\n\n${c.open}\n${appUrl}\n\n${c.footer}`;
  return { subject, text };
}

const fromPattern = /^(?:[^<>@\r\n]{1,60} <)?[a-z0-9._+-]{1,64}@flotaryx\.com>?$/i;

Deno.serve(async (req: Request): Promise<Response> => {
  if (req.method !== "POST") return reply(405, { error: "POST required" });
  try {
    if (!(await checkSecret(req.headers.get("x-fleetpilot-cron-key")))) {
      return reply(401, { error: "Unauthorized" });
    }
  } catch {
    return reply(503, { error: "Authentication unavailable" });
  }

  const live = Deno.env.get("REMINDERS_MODE") === "live";
  const resendKey = Deno.env.get("RESEND_API_KEY");
  const testEmail = Deno.env.get("RESEND_TEST_EMAIL")?.trim();
  const fromLive = Deno.env.get("REMINDERS_FROM")?.trim();
  const appUrl = Deno.env.get("REMINDERS_APP_URL")?.trim() || "https://flotaryx.com/app/";
  const throttle = Number(Deno.env.get("REMINDERS_THROTTLE_MS") ?? "550");
  const budgetMs = Number(Deno.env.get("REMINDERS_MAX_SECONDS") ?? "90") * 1000;

  if (!resendKey) return reply(503, { error: "Email is not configured" });
  if (live && (!fromLive || !fromPattern.test(fromLive))) {
    return reply(503, { error: "Live sender must be an address on flotaryx.com" });
  }
  if (!live && !testEmail) return reply(503, { error: "Email is not configured" });
  const from = live ? fromLive! : "Flotaryx <onboarding@resend.dev>";

  const started = Date.now();
  let sent = 0, failed = 0, processed = 0, created = 0;
  try {
    created = Number(await rpc("fleetpilot_generate_notifications")) || 0;
    while (Date.now() - started < budgetMs) {
      const list = live
        ? await rpc("fleetpilot_claim_email_alerts", { _batch_size: 25 })
        : await rpc("fleetpilot_claim_test_email_alerts", { _test_email: testEmail, _batch_size: 10 });
      if (!Array.isArray(list)) throw new Error("Unexpected queue response");
      if (list.length === 0) break;
      for (const item of list as Notification[]) {
        const { subject, text } = buildMessage(item, appUrl);
        let delivered = false, reason = "provider error";
        try {
          const send = await fetch("https://api.resend.com/emails", {
            method: "POST",
            headers: {
              Authorization: `Bearer ${resendKey}`,
              "Content-Type": "application/json",
              "Idempotency-Key": `fleetpilot-notification-${item.notification_id}`,
            },
            body: JSON.stringify({ from, to: [live ? item.recipient_email : testEmail], subject, text }),
          });
          delivered = send.ok;
          if (!send.ok) reason = `HTTP ${send.status}`;
        } catch {
          reason = "network error";
        }
        await rpc("fleetpilot_complete_email_alert", {
          _notification_id: item.notification_id,
          _delivered: delivered,
          _error: delivered ? null : reason,
        });
        processed++;
        if (delivered) sent++; else failed++;
        if (throttle > 0) await new Promise((resolve) => setTimeout(resolve, throttle));
      }
    }
    return reply(200, { ok: true, mode: live ? "live" : "test", notifications_generated: created, processed, sent, failed });
  } catch (error) {
    console.error("Flotaryx reminder worker failure", String(error).slice(0, 160));
    return reply(500, { error: "Reminder process failed", processed, sent, failed });
  }
});
