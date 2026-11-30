BEGIN;

CREATE SCHEMA IF NOT EXISTS fleet_billing_internal;
REVOKE ALL ON SCHEMA fleet_billing_internal FROM PUBLIC, anon, authenticated;
CREATE SEQUENCE fleet_billing_internal.stripe_snapshot_version AS bigint CACHE 1;

ALTER TABLE public.company_subscriptions
  ADD COLUMN sandbox_stripe_write_version bigint NOT NULL DEFAULT 0;

CREATE FUNCTION public.flotaryx_begin_stripe_subscription_sync()
RETURNS text
LANGUAGE sql
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT pg_catalog.nextval('fleet_billing_internal.stripe_snapshot_version')::text;
$$;

CREATE FUNCTION public.flotaryx_apply_stripe_subscription_event(
  _event_id text, _event_type text, _company_id uuid, _stripe_customer_id text,
  _stripe_subscription_id text, _stripe_price_id text, _stripe_status text,
  _stripe_quantity integer, _current_period_start timestamptz,
  _current_period_end timestamptz, _cancel_at_period_end boolean, _read_version bigint
)
RETURNS boolean
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  _write_version bigint;
BEGIN
  IF _read_version IS NULL OR _read_version <= 0 THEN
    RAISE EXCEPTION 'Invalid Stripe snapshot version';
  END IF;

  SELECT sandbox_stripe_write_version
    INTO STRICT _write_version
    FROM public.company_subscriptions
    WHERE company_id = _company_id
    FOR UPDATE;

  -- A commit after this request began reading Stripe invalidates its snapshot.
  -- The webhook returns a retryable error and reads Stripe again on redelivery.
  IF _write_version > _read_version THEN
    IF EXISTS (
      SELECT 1 FROM public.flotaryx_stripe_processed_events
      WHERE event_id = _event_id AND company_id = _company_id
    ) THEN
      RETURN false;
    END IF;

    RAISE EXCEPTION 'Stripe subscription changed while reading the snapshot'
      USING ERRCODE = '40001';
  END IF;

  IF NOT public.flotaryx_apply_stripe_subscription_event(
    _event_id, _event_type, _company_id, _stripe_customer_id,
    _stripe_subscription_id, _stripe_price_id, _stripe_status, _stripe_quantity,
    _current_period_start, _current_period_end, _cancel_at_period_end
  ) THEN
    RETURN false;
  END IF;

  UPDATE public.company_subscriptions
    SET sandbox_stripe_write_version =
      pg_catalog.nextval('fleet_billing_internal.stripe_snapshot_version')
    WHERE company_id = _company_id;
  RETURN true;
END;
$$;

-- Keep the original reconciliation rules as an owner-only implementation
-- detail. Old webhook instances return a retryable error during the cutover.
REVOKE ALL ON FUNCTION public.flotaryx_apply_stripe_subscription_event(
  text, text, uuid, text, text, text, text, integer, timestamptz, timestamptz, boolean
) FROM PUBLIC, anon, authenticated, service_role;
REVOKE ALL ON FUNCTION public.flotaryx_begin_stripe_subscription_sync()
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.flotaryx_apply_stripe_subscription_event(
  text, text, uuid, text, text, text, text, integer, timestamptz, timestamptz, boolean, bigint
) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.flotaryx_begin_stripe_subscription_sync() TO service_role;
GRANT EXECUTE ON FUNCTION public.flotaryx_apply_stripe_subscription_event(
  text, text, uuid, text, text, text, text, integer, timestamptz, timestamptz, boolean, bigint
) TO service_role;

COMMIT;
