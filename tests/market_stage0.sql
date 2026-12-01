\set ON_ERROR_STOP on
BEGIN;

DO $$
BEGIN
  IF EXISTS (
    SELECT FROM (VALUES ('markets','public'), ('demo_scenarios','market_private')) names(table_name,schema_name)
    WHERE NOT EXISTS (SELECT FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
      WHERE n.nspname=names.schema_name AND c.relname=names.table_name AND c.relrowsecurity)
  ) THEN RAISE EXCEPTION 'Market and private demo tables require RLS'; END IF;

  IF (SELECT count(*) FROM public.markets) <> 12 OR
     (SELECT count(*) FROM market_private.demo_scenarios) <> 12 OR
     EXISTS (SELECT FROM public.markets m LEFT JOIN market_private.demo_scenarios s USING (country_code)
       WHERE s.country_code IS NULL OR m.status <> 'staging'
        OR m.feature_flags @> '{"booking":true}' OR m.release_gates @> '{"stripe_live_owner_approved":true}'
        OR m.configuration->'vehicle_data'->>'mode' <> 'manual'
        OR m.configuration->>'trial_days' <> '7'
        OR jsonb_array_length(s.fleet->'vehicles') <> 3
        OR s.garage->>'currency' <> m.currency OR s.booking->>'locale' <> m.locale) THEN
    RAISE EXCEPTION 'Market or demo coverage does not match the staging contract';
  END IF;

  IF (SELECT array_agg(country_code ORDER BY country_code) FROM public.markets WHERE checkout_currency IS NULL)
     IS DISTINCT FROM ARRAY['CZ','HU','RO','UA'] THEN
    RAISE EXCEPTION 'Unexpected current Checkout scope';
  END IF;

  BEGIN
    UPDATE public.markets SET status='live' WHERE country_code='GB';
    RAISE EXCEPTION 'Market became live with approval gates closed';
  EXCEPTION WHEN check_violation THEN NULL;
  END;
END $$;

SET LOCAL ROLE anon;
DO $$
BEGIN
  BEGIN
    PERFORM country_code FROM public.markets LIMIT 1;
    RAISE EXCEPTION 'Anonymous market catalog access granted';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
RESET ROLE;

SET LOCAL ROLE authenticated;
DO $$
BEGIN
  IF (SELECT count(*) FROM public.markets) <> 12 THEN
    RAISE EXCEPTION 'Authenticated reference catalog is not readable';
  END IF;
  BEGIN
    UPDATE public.markets SET status='draft' WHERE country_code='GB';
    RAISE EXCEPTION 'Client can change market status';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  BEGIN
    PERFORM country_code FROM market_private.demo_scenarios LIMIT 1;
    RAISE EXCEPTION 'Client can read private staging fixtures';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
END $$;
RESET ROLE;

SELECT m.country_code,m.locale,m.currency,
       coalesce(m.checkout_currency,'blocked') AS checkout_currency,
       m.status,(s.country_code IS NOT NULL) AS demo_seeded
FROM public.markets m LEFT JOIN market_private.demo_scenarios s USING (country_code)
ORDER BY m.country_code;
ROLLBACK;
