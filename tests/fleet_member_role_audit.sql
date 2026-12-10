-- Synthetic only, after the isolated migration replay. No invitation is issued.
BEGIN;

INSERT INTO auth.users (id)
SELECT ('8745e017-0be8-4ad9-a75f-58fa5161010' || n)::uuid FROM generate_series(1, 8) AS n;
INSERT INTO public.companies (id, name) VALUES
  ('53755204-4ab3-4d4e-b248-53923ca27001', 'Synthetic audit Fleet A'),
  ('53755204-4ab3-4d4e-b248-53923ca27002', 'Synthetic audit Fleet B');

INSERT INTO public.company_members (company_id, user_id, role) VALUES
  ('53755204-4ab3-4d4e-b248-53923ca27001', '8745e017-0be8-4ad9-a75f-58fa51610101', 'owner'),
  ('53755204-4ab3-4d4e-b248-53923ca27001', '8745e017-0be8-4ad9-a75f-58fa51610102', 'admin'),
  ('53755204-4ab3-4d4e-b248-53923ca27001', '8745e017-0be8-4ad9-a75f-58fa51610103', 'manager'),
  ('53755204-4ab3-4d4e-b248-53923ca27001', '8745e017-0be8-4ad9-a75f-58fa51610104', 'viewer'),
  ('53755204-4ab3-4d4e-b248-53923ca27001', '8745e017-0be8-4ad9-a75f-58fa51610105', 'driver'),
  ('53755204-4ab3-4d4e-b248-53923ca27002', '8745e017-0be8-4ad9-a75f-58fa51610106', 'owner'),
  ('53755204-4ab3-4d4e-b248-53923ca27002', '8745e017-0be8-4ad9-a75f-58fa51610107', 'manager');

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"aal":"aal2"}', true);
DO $test$
DECLARE
  fleet_a constant uuid := '53755204-4ab3-4d4e-b248-53923ca27001';
  fleet_b constant uuid := '53755204-4ab3-4d4e-b248-53923ca27002';
  a_owner constant uuid := '8745e017-0be8-4ad9-a75f-58fa51610101';
  a_admin constant uuid := '8745e017-0be8-4ad9-a75f-58fa51610102';
  a_manager constant uuid := '8745e017-0be8-4ad9-a75f-58fa51610103';
  a_viewer constant uuid := '8745e017-0be8-4ad9-a75f-58fa51610104';
  a_driver constant uuid := '8745e017-0be8-4ad9-a75f-58fa51610105';
  b_owner constant uuid := '8745e017-0be8-4ad9-a75f-58fa51610106';
  b_manager constant uuid := '8745e017-0be8-4ad9-a75f-58fa51610107';
  outsider constant uuid := '8745e017-0be8-4ad9-a75f-58fa51610108';
  hidden_user uuid;
BEGIN
  PERFORM set_config('request.jwt.claim.sub', a_owner::text, true);
  PERFORM public.update_company_member_role(fleet_a, a_viewer, 'manager');
  PERFORM public.update_company_member_role(fleet_a, a_viewer, 'manager');

  PERFORM set_config('request.jwt.claim.sub', a_admin::text, true);
  PERFORM public.update_company_member_role(fleet_a, a_viewer, 'viewer');
  IF (SELECT count(*) FROM public.fleet_member_role_audit) <> 2 OR
     NOT EXISTS (
       SELECT FROM public.fleet_member_role_audit
       WHERE company_id = fleet_a AND member_user_id = a_viewer
         AND actor_user_id = a_owner AND role_before = 'viewer' AND role_after = 'manager'
         AND recorded_at >= transaction_timestamp()
     ) OR NOT EXISTS (
       SELECT FROM public.fleet_member_role_audit
       WHERE company_id = fleet_a AND member_user_id = a_viewer
         AND actor_user_id = a_admin AND role_before = 'manager' AND role_after = 'viewer'
     ) THEN
    RAISE EXCEPTION 'Expected one journal entry for each actual role change';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', b_owner::text, true);
  PERFORM public.update_company_member_role(fleet_b, b_manager, 'viewer');
  IF (SELECT count(*) FROM public.fleet_member_role_audit) <> 1 OR
     EXISTS (SELECT FROM public.fleet_member_role_audit WHERE company_id <> fleet_b) THEN
    RAISE EXCEPTION 'Fleet B owner must see only Fleet B entries';
  END IF;
  PERFORM set_config('request.jwt.claim.sub', a_owner::text, true);
  IF (SELECT count(*) FROM public.fleet_member_role_audit) <> 2 OR
     EXISTS (SELECT FROM public.fleet_member_role_audit WHERE company_id <> fleet_a) THEN
    RAISE EXCEPTION 'Fleet A owner must see only Fleet A entries';
  END IF;

  FOREACH hidden_user IN ARRAY ARRAY[a_manager, a_viewer, a_driver, outsider] LOOP
    PERFORM set_config('request.jwt.claim.sub', hidden_user::text, true);
    IF EXISTS (SELECT FROM public.fleet_member_role_audit) THEN
      RAISE EXCEPTION 'Non-administrator can read role history';
    END IF;
  END LOOP;

END;
$test$;
RESET ROLE;

DO $grants$
BEGIN
  IF has_table_privilege('authenticated', 'public.fleet_member_role_audit', 'INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
     OR has_table_privilege('anon', 'public.fleet_member_role_audit', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
     OR has_function_privilege('authenticated', 'fleet_qa_invites.record_member_role_change()', 'EXECUTE')
     OR has_function_privilege('anon', 'fleet_qa_invites.record_member_role_change()', 'EXECUTE') THEN
    RAISE EXCEPTION 'Unexpected client privileges for role history';
  END IF;
END;
$grants$;
ROLLBACK;

SELECT 'PASS: Fleet role audit records actors, ignores no-ops and isolates two companies.' AS result;
