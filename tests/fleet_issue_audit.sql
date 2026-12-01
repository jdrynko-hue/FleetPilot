\set ON_ERROR_STOP on
CREATE ROLE anon;
CREATE ROLE authenticated;
CREATE SCHEMA auth;
CREATE TABLE auth.users(id uuid PRIMARY KEY);
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE
  AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
GRANT USAGE ON SCHEMA auth TO authenticated;
\ir ../supabase/migrations/001_fleetpilot.sql
\ir ../supabase/security_staging/fleet_issue_audit.sql

BEGIN;
INSERT INTO auth.users SELECT ('10000000-0000-0000-0000-00000000000'||n)::uuid FROM generate_series(1,3) g(n);
INSERT INTO public.companies(id,name) SELECT id,'QA company' FROM auth.users ORDER BY id LIMIT 2;
INSERT INTO public.company_members(company_id,user_id,role) SELECT id,id,'owner' FROM public.companies;
INSERT INTO public.company_members(company_id,user_id,role)
  VALUES ('10000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000003','viewer');
INSERT INTO public.vehicles(id,company_id,registration) SELECT id,id,'QA' FROM public.companies;
INSERT INTO public.issues(id,company_id,vehicle_id,title) SELECT id,id,id,'Sensitive fake description' FROM public.companies;
SELECT set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
UPDATE public.issues SET status='booked' WHERE company_id=auth.uid();
UPDATE public.issues SET status='booked' WHERE company_id=auth.uid();
UPDATE public.issues SET title='Another fake description' WHERE company_id=auth.uid();
SELECT set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000002',true);
UPDATE public.issues SET status='in_progress' WHERE company_id=auth.uid();
SET LOCAL ROLE authenticated;
DO $$
BEGIN
  IF (SELECT count(*) FROM public.fleet_issue_audit) <> 1 OR
     NOT EXISTS (SELECT 1 FROM public.fleet_issue_audit WHERE actor_user_id=auth.uid() AND current_status='in_progress') THEN
    RAISE EXCEPTION 'Audit boundary failed for second company';
  END IF;
  IF has_table_privilege(current_user,'public.fleet_issue_audit','INSERT')
     OR has_table_privilege(current_user,'public.fleet_issue_audit','UPDATE')
     OR has_table_privilege(current_user,'public.fleet_issue_audit','DELETE')
     OR has_function_privilege(current_user,'public.record_fleet_issue_status()','EXECUTE') THEN
    RAISE EXCEPTION 'Client can modify or forge audit data';
  END IF;
  PERFORM set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
  IF (SELECT count(*) FROM public.fleet_issue_audit) <> 1 OR
     NOT EXISTS (SELECT 1 FROM public.fleet_issue_audit WHERE actor_user_id=auth.uid() AND previous_status='open' AND current_status='booked') THEN
    RAISE EXCEPTION 'Audit boundary or duplicate detection failed for first company';
  END IF;
  PERFORM set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000003',true);
  IF EXISTS (SELECT 1 FROM public.fleet_issue_audit) THEN
    RAISE EXCEPTION 'Viewer can read the audit log';
  END IF;
END $$;
RESET ROLE;
SET LOCAL ROLE anon;
DO $$
BEGIN
  IF has_table_privilege(current_user,'public.fleet_issue_audit','SELECT') THEN
    RAISE EXCEPTION 'Guest can read the audit log';
  END IF;
END $$;
ROLLBACK;
