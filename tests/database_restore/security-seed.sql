\set ON_ERROR_STOP 1
BEGIN;
SET LOCAL ROLE authenticated;
SET LOCAL "request.jwt.claim.sub" = '4f5c23ff-7dc4-4959-a732-2e46d602d70c';
SET LOCAL "request.jwt.claims" = '{"aal":"aal2"}';

UPDATE public.issues SET status = 'closed'
WHERE title = 'Restore rehearsal issue'
RETURNING id AS issue_id, company_id AS fleet_id \gset

RESET ROLE;
UPDATE public.fleet_issue_audit
SET recorded_at = now() - interval '13 months'
WHERE issue_id = :'issue_id' AND company_id = :'fleet_id'
RETURNING id AS audit_id \gset

SELECT fleet_audit_private.place_hold(:'fleet_id', 'issue', :'audit_id', 'RESTORE-CASE');
COMMIT;
