BEGIN;
INSERT INTO public.companies (name, country, currency, created_by)
VALUES ('Disposable Fleet billing test', 'GB', 'GBP', '10000000-0000-4000-8000-000000000001');

DO $verify$
DECLARE
  event_writer regprocedure := 'public.flotaryx_apply_stripe_subscription_event(text,text,uuid,text,text,text,text,integer,timestamptz,timestamptz,boolean)'::regprocedure;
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
END;
$verify$;
ROLLBACK;
