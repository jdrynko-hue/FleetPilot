BEGIN;
INSERT INTO public.companies (name, country, currency, created_by)
VALUES ('Disposable Fleet billing test', 'GB', 'GBP', '10000000-0000-4000-8000-000000000001');

INSERT INTO public.flotaryx_billing_prices (
  stripe_price_id, plan_code, currency, billing_interval, stripe_mode,
  included_vehicles, max_vehicles, base_amount_minor, extra_vehicle_amount_minor
) VALUES ('price_disposable_fleet_test', 'starter', 'gbp', 'month', 'test', 5, 5, 2900, 0);

DO $verify$
DECLARE
  fleet_id uuid := (SELECT id FROM public.companies WHERE name = 'Disposable Fleet billing test');
  legacy_writer regprocedure := 'public.flotaryx_apply_stripe_subscription_event(text,text,uuid,text,text,text,text,integer,timestamptz,timestamptz,boolean)'::regprocedure;
  event_writer regprocedure := 'public.flotaryx_apply_stripe_subscription_event(text,text,uuid,text,text,text,text,integer,timestamptz,timestamptz,boolean,bigint)'::regprocedure;
  sync_start regprocedure := 'public.flotaryx_begin_stripe_subscription_sync()'::regprocedure;
  older_read bigint;
  newer_read bigint;
BEGIN
  IF to_regclass('public.flotaryx_billing_prices') IS NULL
     OR to_regclass('public.flotaryx_stripe_processed_events') IS NULL
     OR to_regprocedure('public.flotaryx_reserve_test_checkout(uuid,text,text,integer)') IS NULL
     OR to_regprocedure('public.flotaryx_finalize_test_checkout(uuid,uuid,text,text)') IS NULL
  THEN RAISE EXCEPTION 'Fleet billing schema prerequisites are missing';
  END IF;

  IF has_function_privilege('anon', event_writer, 'EXECUTE')
     OR has_function_privilege('authenticated', event_writer, 'EXECUTE')
     OR NOT has_function_privilege('service_role', event_writer, 'EXECUTE')
     OR has_function_privilege('service_role', legacy_writer, 'EXECUTE')
     OR has_function_privilege('anon', legacy_writer, 'EXECUTE')
     OR has_function_privilege('authenticated', legacy_writer, 'EXECUTE')
     OR has_function_privilege('anon', sync_start, 'EXECUTE')
     OR has_function_privilege('authenticated', sync_start, 'EXECUTE')
     OR NOT has_function_privilege('service_role', sync_start, 'EXECUTE')
     OR has_table_privilege('anon', 'public.flotaryx_stripe_processed_events', 'SELECT')
     OR has_table_privilege('authenticated', 'public.flotaryx_stripe_processed_events', 'INSERT')
  THEN RAISE EXCEPTION 'Fleet billing event access must be restricted';
  END IF;

  IF NOT EXISTS (
    SELECT FROM public.company_subscriptions s
    JOIN public.companies c ON c.id = s.company_id
    WHERE c.name = 'Disposable Fleet billing test'
      AND s.trial_started_at = now()
      AND s.trial_ends_at = now() + interval '7 days'
      AND s.plan_code = 'trial' AND s.status = 'trialing'
  ) THEN RAISE EXCEPTION 'A new Fleet company must receive a seven-day trial';
  END IF;
  PERFORM set_config('request.jwt.claim.role', 'service_role', true);
  older_read := public.flotaryx_begin_stripe_subscription_sync()::bigint;
  IF NOT public.flotaryx_apply_stripe_subscription_event(
    'evt_disposable_fleet_test', 'checkout.session.completed', fleet_id,
    'cus_disposableFleetTest', 'sub_disposableFleetTest', 'price_disposable_fleet_test',
    'active', 1, now(), now() + interval '1 month', false, older_read
  ) THEN RAISE EXCEPTION 'The first synthetic Stripe event should activate the Fleet';
  END IF;

  IF public.flotaryx_apply_stripe_subscription_event(
    'evt_disposable_fleet_test', 'checkout.session.completed', fleet_id,
    'cus_disposableFleetTest', 'sub_disposableFleetTest', 'price_disposable_fleet_test',
    'active', 1, now(), now() + interval '1 month', false, older_read
  ) OR (SELECT count(*) FROM public.flotaryx_stripe_processed_events WHERE company_id = fleet_id) <> 1
    OR NOT EXISTS (
      SELECT FROM public.company_subscriptions
      WHERE company_id = fleet_id AND status = 'active' AND billing_currency = 'gbp'
    )
  THEN RAISE EXCEPTION 'A duplicate event must preserve a single ledger row and GBP access';
  END IF;
  older_read := public.flotaryx_begin_stripe_subscription_sync()::bigint;
  newer_read := public.flotaryx_begin_stripe_subscription_sync()::bigint;
  PERFORM public.flotaryx_apply_stripe_subscription_event(
    'evt_recovery_newer', 'customer.subscription.updated', fleet_id,
    'cus_disposableFleetTest', 'sub_disposableFleetTest', 'price_disposable_fleet_test',
    'active', 1, now(), now() + interval '1 month', false, newer_read);
  BEGIN
    PERFORM public.flotaryx_apply_stripe_subscription_event(
      'evt_recovery_older', 'customer.subscription.updated', fleet_id,
      'cus_disposableFleetTest', 'sub_disposableFleetTest', 'price_disposable_fleet_test',
      'past_due', 1, now(), now() + interval '1 month', false, older_read);
    RAISE EXCEPTION 'A stale snapshot must be retried';
  EXCEPTION WHEN serialization_failure THEN NULL;
  END;

  IF EXISTS (SELECT 1 FROM public.flotaryx_stripe_processed_events WHERE event_id = 'evt_recovery_older')
     OR (SELECT status FROM public.company_subscriptions WHERE company_id = fleet_id) <> 'active'
  THEN RAISE EXCEPTION 'Stale snapshots must preserve active access and remain retryable'; END IF;

  -- Redelivery has the same event ID, with a fresh Stripe snapshot.
  IF NOT public.flotaryx_apply_stripe_subscription_event(
    'evt_recovery_older', 'customer.subscription.updated', fleet_id,
    'cus_disposableFleetTest', 'sub_disposableFleetTest', 'price_disposable_fleet_test',
    'active', 1, now(), now() + interval '1 month', false,
    public.flotaryx_begin_stripe_subscription_sync()::bigint)
  THEN RAISE EXCEPTION 'Fresh redelivery should reconcile after the conflict'; END IF;
END;
$verify$;
ROLLBACK;
