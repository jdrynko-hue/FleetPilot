-- Disposable Supabase only. Simulates Auth's assurance claim at the DB boundary.
BEGIN;

INSERT INTO auth.users (id, email) VALUES
  ('632c86fd-00a6-4d08-975a-cf6d7bb02201', 'fleet-mfa-owner@example.invalid'),
  ('632c86fd-00a6-4d08-975a-cf6d7bb02202', 'fleet-mfa-manager@example.invalid');

INSERT INTO public.companies (id, name) VALUES
  ('822f7a3a-dd83-446d-9e95-fd0abc221001', 'MFA Fleet A'),
  ('822f7a3a-dd83-446d-9e95-fd0abc221002', 'MFA Fleet B');

INSERT INTO public.company_members (company_id, user_id, role) VALUES
  ('822f7a3a-dd83-446d-9e95-fd0abc221001', '632c86fd-00a6-4d08-975a-cf6d7bb02201', 'owner'),
  ('822f7a3a-dd83-446d-9e95-fd0abc221001', '632c86fd-00a6-4d08-975a-cf6d7bb02202', 'manager'),
  ('822f7a3a-dd83-446d-9e95-fd0abc221002', '632c86fd-00a6-4d08-975a-cf6d7bb02201', 'manager');

INSERT INTO public.vehicles (id, company_id, registration)
SELECT id, id, 'MFA-TEST' FROM public.companies
WHERE id IN ('822f7a3a-dd83-446d-9e95-fd0abc221001', '822f7a3a-dd83-446d-9e95-fd0abc221002');

SET LOCAL ROLE authenticated;
DO $test$
DECLARE
  fleet_a constant uuid := '822f7a3a-dd83-446d-9e95-fd0abc221001';
  fleet_b constant uuid := '822f7a3a-dd83-446d-9e95-fd0abc221002';
  owner_a constant uuid := '632c86fd-00a6-4d08-975a-cf6d7bb02201';
  manager_a constant uuid := '632c86fd-00a6-4d08-975a-cf6d7bb02202';
  claims jsonb;
  fleet_a_document text := fleet_a || '/' || fleet_a || '/123456789012.pdf';
BEGIN
  PERFORM set_config('request.jwt.claim.sub', owner_a::text, true);
  FOREACH claims IN ARRAY ARRAY['{}'::jsonb, '{"aal":"aal1"}'::jsonb] LOOP
    PERFORM set_config('request.jwt.claims', claims::text, true);
    IF NOT EXISTS (SELECT FROM public.company_members WHERE company_id = fleet_a AND user_id = owner_a)
       OR NOT EXISTS (SELECT FROM public.companies WHERE id = fleet_a) THEN
      RAISE EXCEPTION 'Owner cannot discover their membership and enter the MFA screen';
    END IF;
    IF EXISTS (SELECT FROM public.vehicles WHERE company_id = fleet_a)
       OR EXISTS (SELECT FROM public.list_company_members(fleet_a))
       OR EXISTS (SELECT FROM public.company_subscriptions WHERE company_id = fleet_a)
       OR fleet_qa_private.can_access_document_object(fleet_a_document, false)
       OR garage_private.is_fleet_manager(fleet_a)
       OR EXISTS (SELECT FROM public.fleet_access_audit WHERE company_id = fleet_a) THEN
      RAISE EXCEPTION 'Owner without AAL2 can read privileged Fleet data';
    END IF;
    UPDATE public.vehicles SET notes = 'Denied' WHERE company_id = fleet_a;
    IF FOUND THEN RAISE EXCEPTION 'Owner without AAL2 can write Fleet data'; END IF;
    BEGIN
      PERFORM public.create_company_invite(fleet_a, 'mfa-invite@example.invalid', 'viewer');
      RAISE EXCEPTION 'Owner without AAL2 can create invitations';
    EXCEPTION WHEN insufficient_privilege THEN
      NULL;
    END;
    IF NOT EXISTS (SELECT FROM public.vehicles WHERE company_id = fleet_b) THEN
      RAISE EXCEPTION 'Owner role in Fleet A changed manager access in Fleet B';
    END IF;
  END LOOP;

  PERFORM set_config('request.jwt.claims', '{"aal":"aal2"}', true);
  UPDATE public.vehicles SET notes = 'AAL2 verified' WHERE company_id = fleet_a;
  IF NOT FOUND OR (SELECT count(*) FROM public.list_company_members(fleet_a)) <> 2
     OR NOT EXISTS (SELECT FROM public.fleet_access_audit WHERE company_id = fleet_a)
     OR NOT fleet_qa_private.can_access_document_object(fleet_a_document, true)
     OR NOT garage_private.is_fleet_manager(fleet_a) THEN
    RAISE EXCEPTION 'Verified owner lost Fleet permissions';
  END IF;
  PERFORM public.create_company_invite(fleet_a, 'mfa-invite@example.invalid', 'viewer');

  PERFORM set_config('request.jwt.claim.sub', manager_a::text, true);
  PERFORM set_config('request.jwt.claims', '{"aal":"aal1"}', true);
  UPDATE public.vehicles SET notes = 'Manager access preserved' WHERE company_id = fleet_a;
  IF NOT FOUND OR EXISTS (SELECT FROM public.vehicles WHERE company_id = fleet_b)
     OR NOT fleet_qa_private.can_access_document_object(fleet_a_document, true)
     OR NOT garage_private.is_fleet_manager(fleet_a) THEN
    RAISE EXCEPTION 'Manager permissions or tenant isolation regressed';
  END IF;
END;
$test$;
ROLLBACK;
SELECT 'PASS: Fleet owner AAL2 and role isolation.' AS result;
