-- Defense in depth for the Stripe event writer.
--
-- flotaryx_apply_stripe_subscription_event() is SECURITY DEFINER and already
-- rejects every caller except service_role inside its body, but no migration
-- restricted who may EXECUTE it, so a database built from this repository
-- would leave EXECUTE with PUBLIC (the PostgreSQL default). Only the Stripe
-- webhook Edge Function (service_role) should ever call it.
--
-- Re-running is harmless; if the live ACL is already this strict it is a no-op.

REVOKE ALL ON FUNCTION public.flotaryx_apply_stripe_subscription_event(
  text, text, uuid, text, text, text, text, integer,
  timestamp with time zone, timestamp with time zone, boolean
) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.flotaryx_apply_stripe_subscription_event(
  text, text, uuid, text, text, text, text, integer,
  timestamp with time zone, timestamp with time zone, boolean
) TO service_role;
