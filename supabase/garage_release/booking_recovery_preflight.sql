-- Read-only checks for the incremental Booking recovery migration.
-- Run with psql -X -v ON_ERROR_STOP=1 on the reviewed target.
DO $preflight$
DECLARE
  request_fn regprocedure := to_regprocedure(
    'public.garage_booking_request_once(uuid,uuid,text,text,text,text,text,text,timestamptz)');
  request_keys regclass := to_regclass('garage_private.booking_request_keys');
BEGIN
  IF to_regclass('garage_private.booking_closed_request_keys') IS NOT NULL
     OR to_regprocedure('public.garage_booking_resolve_request(uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'Existing Booking recovery objects require explicit drift review';
  END IF;
  IF request_keys IS NULL OR request_fn IS NULL
     OR to_regprocedure('garage_private.booking_verified_email()') IS NULL THEN
    RAISE EXCEPTION 'Booking durable keys and verified-email checks must exist first';
  END IF;
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = request_keys)
     OR has_table_privilege('anon', request_keys, 'SELECT,INSERT,UPDATE,DELETE')
     OR has_table_privilege('authenticated', request_keys, 'SELECT,INSERT,UPDATE,DELETE')
     OR has_function_privilege('anon', request_fn, 'EXECUTE')
     OR NOT has_function_privilege('authenticated', request_fn, 'EXECUTE')
     OR NOT (SELECT prosecdef FROM pg_proc WHERE oid = request_fn)
     OR pg_get_functiondef(request_fn) NOT LIKE '%garage_private.booking_request_keys%' THEN
    RAISE EXCEPTION 'Booking durable request ACL or implementation differs from the reviewed baseline';
  END IF;
END $preflight$;
