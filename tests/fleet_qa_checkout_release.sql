-- Run on disposable PostgreSQL after the release migration. Never on a hosted project.
DO $test$
DECLARE
  fleet constant uuid := '00000000-0000-0000-0000-000000000001';
  owner_id constant uuid := '00000000-0000-0000-0000-000000000002';
  first_attempt constant uuid := '00000000-0000-0000-0000-000000000003';
  next_attempt constant uuid := '00000000-0000-0000-0000-000000000004';
  stranger constant uuid := '00000000-0000-0000-0000-000000000005';
  function_name constant text := 'public.flotaryx_release_expired_qa_checkout(uuid,uuid,text,uuid)';
BEGIN
  IF has_function_privilege('anon', function_name, 'EXECUTE')
     OR has_function_privilege('authenticated', function_name, 'EXECUTE')
     OR NOT has_function_privilege('service_role', function_name, 'EXECUTE') THEN
    RAISE EXCEPTION 'Incorrect release RPC grants';
  END IF;

  INSERT INTO public.companies VALUES (fleet);
  INSERT INTO public.company_members VALUES (fleet, owner_id, 'owner');
  INSERT INTO public.company_subscriptions VALUES (fleet, 'trialing', NULL);
  INSERT INTO public.flotaryx_test_checkout_reservations
    VALUES (fleet, first_attempt, 'cs_test_Old', 'sandbox-test-url');
  PERFORM set_config('request.jwt.claim.role', 'service_role', true);

  IF public.flotaryx_release_expired_qa_checkout(fleet, first_attempt, 'cs_test_Old', stranger)
    OR public.flotaryx_release_expired_qa_checkout(fleet, first_attempt, 'cs_live_Old', owner_id)
    OR public.flotaryx_release_expired_qa_checkout(fleet, first_attempt, 'cs_test_Other', owner_id) THEN
    RAISE EXCEPTION 'Unrelated verification removed the reservation';
  END IF;

  UPDATE public.company_subscriptions SET status = 'active', stripe_subscription_id = 'sub_active';
  IF public.flotaryx_release_expired_qa_checkout(fleet, first_attempt, 'cs_test_Old', owner_id) THEN
    RAISE EXCEPTION 'An active purchase did not preserve the reservation';
  END IF;
  UPDATE public.company_subscriptions SET status = 'trialing', stripe_subscription_id = NULL;

  IF NOT public.flotaryx_release_expired_qa_checkout(fleet, first_attempt, 'cs_test_Old', owner_id) THEN
    RAISE EXCEPTION 'The exact finalized reservation was not released';
  END IF;
  IF EXISTS (SELECT FROM public.flotaryx_test_checkout_reservations WHERE company_id = fleet) THEN
    RAISE EXCEPTION 'The released reservation remains present';
  END IF;
  INSERT INTO public.flotaryx_test_checkout_reservations
    VALUES (fleet, next_attempt, NULL, NULL);
  IF public.flotaryx_release_expired_qa_checkout(fleet, first_attempt, 'cs_test_Old', owner_id)
     OR NOT EXISTS (SELECT FROM public.flotaryx_test_checkout_reservations WHERE attempt_id = next_attempt) THEN
    RAISE EXCEPTION 'Stale verification affected the new attempt';
  END IF;
END;
$test$;
