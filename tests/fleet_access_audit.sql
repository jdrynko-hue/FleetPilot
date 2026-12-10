-- Disposable Supabase or private QA inside this transaction. No email delivery.
BEGIN;

INSERT INTO auth.users (id, email, email_confirmed_at)
SELECT ('ab6ac37d-5291-4527-831c-47f65c18631' || n)::uuid,
       'fleet-access-audit-' || n || '@example.invalid', now()
FROM generate_series(1, 5) AS n;

INSERT INTO public.companies (id, name) VALUES
  ('64971bc2-e542-470f-921a-953fd0e64aa1', 'Synthetic access audit Fleet A'),
  ('64971bc2-e542-470f-921a-953fd0e64aa2', 'Synthetic access audit Fleet B');

INSERT INTO public.company_members (company_id, user_id, role) VALUES
  ('64971bc2-e542-470f-921a-953fd0e64aa1', 'ab6ac37d-5291-4527-831c-47f65c186311', 'owner'),
  ('64971bc2-e542-470f-921a-953fd0e64aa1', 'ab6ac37d-5291-4527-831c-47f65c186312', 'admin'),
  ('64971bc2-e542-470f-921a-953fd0e64aa2', 'ab6ac37d-5291-4527-831c-47f65c186315', 'owner');

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"aal":"aal2"}', true);
DO $test$
DECLARE
  fleet_a constant uuid := '64971bc2-e542-470f-921a-953fd0e64aa1';
  fleet_b constant uuid := '64971bc2-e542-470f-921a-953fd0e64aa2';
  owner_a constant uuid := 'ab6ac37d-5291-4527-831c-47f65c186311';
  admin_a constant uuid := 'ab6ac37d-5291-4527-831c-47f65c186312';
  recipient constant uuid := 'ab6ac37d-5291-4527-831c-47f65c186313';
  owner_b constant uuid := 'ab6ac37d-5291-4527-831c-47f65c186315';
  accepted_code uuid;
  accepted_id uuid;
  revoked_id uuid;
BEGIN
  PERFORM set_config('request.jwt.claim.sub', owner_a::text, true);
  accepted_code := public.create_company_invite(fleet_a, 'fleet-access-audit-3@example.invalid', 'viewer');
  PERFORM public.create_company_invite(fleet_a, 'fleet-access-audit-4@example.invalid', 'manager');
  SELECT id INTO STRICT accepted_id FROM public.list_company_invites(fleet_a)
    WHERE email = 'fleet-access-audit-3@example.invalid';
  SELECT id INTO STRICT revoked_id FROM public.list_company_invites(fleet_a)
    WHERE email = 'fleet-access-audit-4@example.invalid';

  PERFORM set_config('request.jwt.claim.sub', admin_a::text, true);
  PERFORM public.revoke_company_invite(revoked_id);
  PERFORM public.revoke_company_invite(revoked_id);

  PERFORM set_config('request.jwt.claim.sub', recipient::text, true);
  IF public.accept_company_invite(accepted_code) IS DISTINCT FROM fleet_a THEN
    RAISE EXCEPTION 'Invitation did not create a Fleet member';
  END IF;
  IF EXISTS (SELECT FROM public.fleet_access_audit) THEN
    RAISE EXCEPTION 'Fleet viewer can read access history';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', owner_a::text, true);
  PERFORM public.remove_company_member(fleet_a, recipient);

  IF (SELECT count(*) FROM public.fleet_access_audit) <> 8 OR
     (SELECT count(*) FROM public.fleet_access_audit
      WHERE event_type = 'invite_created' AND actor_user_id = owner_a) <> 2
     OR NOT EXISTS (
       SELECT FROM public.fleet_access_audit WHERE subject_id = accepted_id
       AND event_type = 'invite_accepted' AND actor_user_id = recipient AND member_role = 'viewer'
     ) OR NOT EXISTS (
       SELECT FROM public.fleet_access_audit WHERE subject_id = revoked_id
       AND event_type = 'invite_revoked' AND actor_user_id = admin_a AND member_role = 'manager'
     ) OR NOT EXISTS (
       SELECT FROM public.fleet_access_audit WHERE subject_id = recipient
       AND event_type = 'member_added' AND actor_user_id = recipient AND member_role = 'viewer'
     ) OR NOT EXISTS (
       SELECT FROM public.fleet_access_audit WHERE subject_id = recipient
       AND event_type = 'member_removed' AND actor_user_id = owner_a AND member_role = 'viewer'
     ) THEN
    RAISE EXCEPTION 'Missing or duplicate access events';
  END IF;
  IF EXISTS (SELECT FROM public.fleet_access_audit WHERE subject_id = accepted_code) THEN
    RAISE EXCEPTION 'Invitation secret was copied into the journal';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', admin_a::text, true);
  IF (SELECT count(*) FROM public.fleet_access_audit) <> 8 THEN
    RAISE EXCEPTION 'Fleet admin cannot read all own company events';
  END IF;
  PERFORM set_config('request.jwt.claim.sub', owner_b::text, true);
  IF (SELECT count(*) FROM public.fleet_access_audit) <> 1 OR
     EXISTS (SELECT FROM public.fleet_access_audit WHERE company_id <> fleet_b) THEN
    RAISE EXCEPTION 'Fleet B can see a different company journal';
  END IF;
END;
$test$;
RESET ROLE;

-- Removing a Fleet still removes its dependent records, including its journal.
DELETE FROM public.companies WHERE id = '64971bc2-e542-470f-921a-953fd0e64aa2';
DO $grants$
BEGIN
  IF EXISTS (SELECT FROM public.fleet_access_audit
             WHERE company_id = '64971bc2-e542-470f-921a-953fd0e64aa2') THEN
    RAISE EXCEPTION 'Company deletion left orphaned activity';
  END IF;
  IF has_table_privilege('anon', 'public.fleet_access_audit', 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
     OR has_table_privilege('authenticated', 'public.fleet_access_audit', 'INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER')
     OR EXISTS (
       SELECT FROM pg_catalog.pg_proc p
       JOIN pg_catalog.pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'fleet_qa_invites'
         AND p.proname IN ('record_invite_event', 'record_membership_event')
         AND (has_function_privilege('anon', p.oid, 'EXECUTE')
              OR has_function_privilege('authenticated', p.oid, 'EXECUTE'))
     ) THEN
    RAISE EXCEPTION 'Unexpected client privileges for access history';
  END IF;
END;
$grants$;
ROLLBACK;

SELECT 'PASS: Fleet invitation and membership audit, tenant isolation and cascade cleanup.' AS result;
