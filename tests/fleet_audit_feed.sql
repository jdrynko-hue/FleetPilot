BEGIN;

INSERT INTO auth.users (id, email) VALUES
  ('6d0261dd-8f32-4f64-b2c1-d31c64500001', 'audit-feed-owner@example.invalid'),
  ('6d0261dd-8f32-4f64-b2c1-d31c64500002', 'audit-feed-admin@example.invalid'),
  ('6d0261dd-8f32-4f64-b2c1-d31c64500003', 'audit-feed-manager@example.invalid'),
  ('6d0261dd-8f32-4f64-b2c1-d31c64500004', 'audit-feed-viewer@example.invalid'),
  ('6d0261dd-8f32-4f64-b2c1-d31c64500005', 'audit-feed-driver@example.invalid');

INSERT INTO public.companies (id, name) VALUES
  ('28eba42c-8276-45ce-be39-796f6f100001', 'Audit feed A'),
  ('28eba42c-8276-45ce-be39-796f6f100002', 'Audit feed B');

INSERT INTO public.company_members (company_id, user_id, role)
SELECT '28eba42c-8276-45ce-be39-796f6f100001',
       ('6d0261dd-8f32-4f64-b2c1-d31c6450000' || account)::uuid, role
FROM (VALUES (1,'owner'), (2,'admin'), (3,'manager'), (4,'viewer'), (5,'driver')) AS roles(account, role);

INSERT INTO public.fleet_issue_audit (id, company_id, issue_id, previous_status, current_status, recorded_at)
SELECT ('fe98252b-3487-4b33-af14-377e8f7' || lpad(n::text, 5, '0'))::uuid,
       '28eba42c-8276-45ce-be39-796f6f100001', gen_random_uuid(), 'open', 'closed',
       '2026-01-01T00:00:00Z'
FROM generate_series(1, 51) AS n;
INSERT INTO public.fleet_issue_audit (company_id, issue_id, previous_status, current_status)
VALUES ('28eba42c-8276-45ce-be39-796f6f100002', gen_random_uuid(), 'open', 'closed');

-- Match an issue's timestamp and UUID to exercise the source tie-breaker.
INSERT INTO public.fleet_member_role_audit (id, company_id, member_user_id, role_before, role_after, recorded_at)
VALUES ('fe98252b-3487-4b33-af14-377e8f700007', '28eba42c-8276-45ce-be39-796f6f100001',
        '6d0261dd-8f32-4f64-b2c1-d31c64500004', 'viewer', 'manager', '2026-01-01T00:00:00Z');

SET LOCAL ROLE authenticated;
DO $test$
DECLARE
  fleet_a constant uuid := '28eba42c-8276-45ce-be39-796f6f100001';
  fleet_b constant uuid := '28eba42c-8276-45ce-be39-796f6f100002';
  account integer;
  cursor_event record;
BEGIN
  PERFORM set_config('request.jwt.claims', '{"aal":"aal2"}', true);
  FOR account IN 1..2 LOOP
    PERFORM set_config('request.jwt.claim.sub', '6d0261dd-8f32-4f64-b2c1-d31c6450000' || account, true);
    IF (SELECT count(*) FROM public.list_fleet_audit(fleet_a)) <> 51
       OR EXISTS (SELECT FROM public.list_fleet_audit(fleet_b))
       OR (SELECT count(*) FROM public.list_fleet_audit(fleet_a) WHERE source = 'access') <> 5 THEN
      RAISE EXCEPTION 'Owner/admin audit visibility or page size is incorrect';
    END IF;
    SELECT a.* INTO STRICT cursor_event FROM public.list_fleet_audit(fleet_a) a
    ORDER BY a.recorded_at DESC, a.id DESC, a.source DESC OFFSET 49 LIMIT 1;
    IF cursor_event.source <> 'role'
       OR (SELECT count(*) FROM public.list_fleet_audit(
         fleet_a, cursor_event.recorded_at, cursor_event.id, cursor_event.source
       )) <> 7
       OR NOT EXISTS (SELECT FROM public.list_fleet_audit(
         fleet_a, cursor_event.recorded_at, cursor_event.id, cursor_event.source
       ) WHERE source = 'issue' AND id = cursor_event.id) THEN
      RAISE EXCEPTION 'Audit keyset cursor lost an event or repeated a page';
    END IF;
  END LOOP;

  FOR account IN 3..5 LOOP
    PERFORM set_config('request.jwt.claim.sub', '6d0261dd-8f32-4f64-b2c1-d31c6450000' || account, true);
    IF (SELECT count(*) FROM public.list_fleet_audit(fleet_a)) <> (CASE WHEN account = 3 THEN 51 ELSE 0 END)
       OR EXISTS (SELECT FROM public.list_fleet_audit(fleet_a) WHERE source <> 'issue')
       OR EXISTS (SELECT FROM public.list_fleet_audit(fleet_b)) THEN
      RAISE EXCEPTION 'Audit feed widened access for account %', account;
    END IF;
  END LOOP;

  PERFORM set_config('request.jwt.claim.sub', '6d0261dd-8f32-4f64-b2c1-d31c64500001', true);
  PERFORM set_config('request.jwt.claims', '{"aal":"aal1"}', true);
  IF EXISTS (SELECT FROM public.list_fleet_audit(fleet_a))
     OR has_function_privilege('anon', 'public.list_fleet_audit(uuid,timestamptz,uuid,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Audit feed bypassed MFA or exposed anonymous execution';
  END IF;
END;
$test$;
ROLLBACK;

SELECT 'PASS: Fleet audit feed preserves source RLS, MFA, and stable pagination.' AS result;
