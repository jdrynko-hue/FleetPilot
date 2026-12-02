\set ON_ERROR_STOP 1
BEGIN;
DO $restore$
BEGIN
  IF NOT EXISTS (
    SELECT FROM fleet_audit_private.retention_holds h
    JOIN public.fleet_issue_audit a
      ON a.id = h.event_id AND a.company_id = h.company_id
    JOIN public.issues i ON i.id = a.issue_id AND i.company_id = a.company_id
    WHERE h.source = 'issue' AND h.case_reference = 'RESTORE-CASE'
      AND a.recorded_at < now() - interval '12 months'
      AND a.current_status = 'closed' AND i.status = 'closed'
  ) THEN RAISE EXCEPTION 'Missing restored audit event or incident hold'; END IF;
  IF has_function_privilege('authenticated', 'fleet_audit_private.prune_expired()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.list_fleet_audit(uuid,timestamptz,uuid,text)', 'EXECUTE')
  THEN RAISE EXCEPTION 'Restore expanded audit execution grants'; END IF;

  PERFORM fleet_audit_private.prune_expired();
  IF NOT EXISTS (
    SELECT FROM fleet_audit_private.retention_holds h
    JOIN public.fleet_issue_audit a ON a.id = h.event_id AND a.company_id = h.company_id
    WHERE h.source = 'issue' AND h.case_reference = 'RESTORE-CASE'
  ) THEN RAISE EXCEPTION 'Restored hold did not protect the expired audit event'; END IF;

  PERFORM set_config('flotaryx.restore_company', (
    SELECT id::text FROM public.companies WHERE name = 'Restore rehearsal Fleet'
  ), true);
END
$restore$;

SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" = '4f5c23ff-7dc4-4959-a732-2e46d602d70c';
SET LOCAL "request.jwt.claims" = '{"aal":"aal1"}';
DO $owner$
DECLARE fleet uuid := current_setting('flotaryx.restore_company')::uuid;
BEGIN
  IF EXISTS (SELECT FROM public.list_fleet_audit(fleet))
  THEN RAISE EXCEPTION 'Restored audit admitted the owner without MFA'; END IF;
  PERFORM set_config('request.jwt.claims', '{"aal":"aal2"}', true);
  IF NOT EXISTS (
    SELECT FROM public.list_fleet_audit(fleet)
    WHERE source = 'issue' AND current_value = 'closed'
  ) THEN RAISE EXCEPTION 'Owner with MFA could not read the restored audit'; END IF;

  PERFORM set_config('request.jwt.claim.sub', '85e78ab6-d802-409d-ab23-7e9b6e75e543', true);
  IF EXISTS (SELECT FROM public.list_fleet_audit(fleet))
  THEN RAISE EXCEPTION 'Restored audit exposed data to another account'; END IF;
END
$owner$;
ROLLBACK;
SELECT 'PASS: restored Fleet audit, retention hold, MFA and grants.' AS result;
