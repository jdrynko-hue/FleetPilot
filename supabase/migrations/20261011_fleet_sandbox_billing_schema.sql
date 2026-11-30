-- Reconstruct the hosted Fleet billing prerequisites on a disposable database.
-- Price IDs and amounts are provisioned separately for each Stripe environment.
BEGIN;

ALTER TABLE public.company_subscriptions
  ADD COLUMN IF NOT EXISTS billing_currency text,
  ADD COLUMN IF NOT EXISTS billable_vehicle_count integer,
  ADD COLUMN IF NOT EXISTS latest_stripe_event_id text;

CREATE TABLE IF NOT EXISTS public.flotaryx_billing_prices (
  stripe_price_id text PRIMARY KEY,
  plan_code text NOT NULL REFERENCES public.saas_plans(code),
  currency text NOT NULL CHECK (currency IN ('gbp', 'eur', 'pln')),
  billing_interval text NOT NULL CHECK (billing_interval IN ('month', 'year')),
  stripe_mode text NOT NULL CHECK (stripe_mode IN ('test', 'live')),
  included_vehicles integer NOT NULL CHECK (included_vehicles >= 1),
  max_vehicles integer NOT NULL CHECK (max_vehicles >= included_vehicles),
  base_amount_minor bigint NOT NULL CHECK (base_amount_minor >= 0),
  extra_vehicle_amount_minor bigint NOT NULL CHECK (extra_vehicle_amount_minor >= 0),
  is_current boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.flotaryx_billing_prices ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.flotaryx_billing_prices FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.flotaryx_billing_prices TO anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.flotaryx_billing_prices TO service_role;

DROP POLICY IF EXISTS read_current_billing_prices ON public.flotaryx_billing_prices;
CREATE POLICY read_current_billing_prices ON public.flotaryx_billing_prices
  FOR SELECT TO anon, authenticated USING (is_current);

CREATE TABLE IF NOT EXISTS public.flotaryx_stripe_processed_events (
  event_id text PRIMARY KEY,
  event_type text NOT NULL,
  company_id uuid NOT NULL REFERENCES public.companies(id) ON DELETE CASCADE,
  processed_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.flotaryx_stripe_processed_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.flotaryx_stripe_processed_events FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.flotaryx_stripe_processed_events TO service_role;

COMMIT;
