-- Local and private staging only. Synthetic scenarios, no customer data or Auth accounts.
BEGIN;
CREATE SCHEMA market_private;
REVOKE ALL ON SCHEMA market_private FROM PUBLIC, anon, authenticated;
CREATE TABLE market_private.demo_scenarios (
 country_code text PRIMARY KEY REFERENCES public.markets(country_code),
 fleet jsonb NOT NULL,
 garage jsonb NOT NULL,
 booking jsonb NOT NULL
);
ALTER TABLE market_private.demo_scenarios ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON market_private.demo_scenarios FROM PUBLIC, anon, authenticated;
INSERT INTO market_private.demo_scenarios(country_code,fleet,garage,booking)
SELECT country_code,
 jsonb_build_object('name','Demo Fleet ' || country_code,'currency',currency,
   'trial_days',configuration->'trial_days',
   'vehicles',jsonb_build_array(
    jsonb_build_object('reference','DEMO-' || country_code || '-01','inspection_due_in_days',1),
    jsonb_build_object('reference','DEMO-' || country_code || '-02','inspection_due_in_days',-1),
    jsonb_build_object('reference','DEMO-' || country_code || '-03','inspection_due_in_days',60))),
 jsonb_build_object('name','Demo Garage ' || country_code,'service','brakes',
   'quote_minor',12500,'currency',currency,'stage','quote_pending'),
 jsonb_build_object('source','synthetic','service','brakes','state','requested',
   'locale',locale,'timezone',configuration->>'timezone')
FROM public.markets WHERE status='staging';
COMMIT;
