-- Fleet Stripe Sandbox: retire only the exact finalized reservation whose Stripe session
-- the authenticated Edge Function has verified as expired and unpaid.
BEGIN;
SET LOCAL lock_timeout = '5s';

CREATE OR REPLACE FUNCTION public.flotaryx_release_expired_test_checkout(
  _company_id uuid, _attempt_id uuid, _session_id text, _actor_id uuid
) RETURNS boolean
LANGUAGE plpgsql SECURITY INVOKER
SET search_path = ''
AS $function$
BEGIN
  IF auth.role() IS DISTINCT FROM 'service_role' THEN
    RAISE EXCEPTION 'Service role required';
  END IF;
  IF _company_id IS NULL OR _attempt_id IS NULL OR _actor_id IS NULL
     OR _session_id IS NULL OR _session_id !~ '^cs_test_[A-Za-z0-9]+$' THEN
    RETURN false;
  END IF;

  -- Same lock order as the reservation RPC. A stale verification must not
  -- remove a reservation created by a concurrent request.
  PERFORM 1 FROM public.companies WHERE id = _company_id FOR UPDATE;
  IF NOT FOUND OR NOT EXISTS (
    SELECT FROM public.company_members
    WHERE company_id = _company_id AND user_id = _actor_id
      AND role IN ('owner', 'admin')
  ) THEN RETURN false; END IF;

  -- Synchronize with subscription reconciliation for this fleet.
  PERFORM 1 FROM public.company_subscriptions
  WHERE company_id = _company_id
    AND (stripe_subscription_id IS NULL OR status = 'canceled')
  FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;

  DELETE FROM public.flotaryx_test_checkout_reservations
  WHERE company_id = _company_id AND attempt_id = _attempt_id
    AND stripe_session_id = _session_id AND checkout_url IS NOT NULL;
  RETURN FOUND;
END;
$function$;

REVOKE ALL ON FUNCTION public.flotaryx_release_expired_test_checkout(uuid, uuid, text, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.flotaryx_release_expired_test_checkout(uuid, uuid, text, uuid)
  TO service_role;
COMMIT;
