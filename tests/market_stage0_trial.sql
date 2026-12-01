-- For the isolated local replay only. Uses disposable synthetic companies and rolls back.
\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE
  demo_company uuid;
  market_record record;
BEGIN
  FOR market_record IN SELECT country_code,currency FROM public.markets ORDER BY country_code LOOP
    INSERT INTO public.companies(name,country,currency)
      VALUES ('Stage 0 trial ' || market_record.country_code,market_record.country_code,market_record.currency)
      RETURNING id INTO demo_company;
    IF NOT EXISTS (
      SELECT FROM public.company_subscriptions WHERE company_id=demo_company
        AND status='trialing' AND trial_ends_at-trial_started_at=interval '7 days'
    ) THEN RAISE EXCEPTION 'Seven-day trial was not created for %',market_record.country_code; END IF;
  END LOOP;
END $$;
SELECT country_code,'7-day trial passed' AS local_fixture_result FROM public.markets ORDER BY country_code;
ROLLBACK;
