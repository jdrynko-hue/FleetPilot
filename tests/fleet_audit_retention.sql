BEGIN;

INSERT INTO public.companies (id, name) VALUES
  ('4562fae2-82bb-4f89-9ac2-7e4f56848001', 'Retention Fleet A'),
  ('4562fae2-82bb-4f89-9ac2-7e4f56848002', 'Retention Fleet B');

DO $test$
DECLARE
  fleet_a constant uuid := '4562fae2-82bb-4f89-9ac2-7e4f56848001';
  fleet_b constant uuid := '4562fae2-82bb-4f89-9ac2-7e4f56848002';
  event uuid;
  events uuid[] := ARRAY[gen_random_uuid(), gen_random_uuid(), gen_random_uuid()];
  old constant timestamptz := now() - interval '12 months 2 days';
  recent constant timestamptz := now() - interval '12 months' + interval '2 days';
  pruned record;
BEGIN
  INSERT INTO public.vehicles (id, company_id, registration) VALUES (fleet_a, fleet_a, 'RETENTION');
  INSERT INTO public.issues (id, company_id, vehicle_id, title)
  VALUES (fleet_a, fleet_a, fleet_a, 'Original issue stays');

  FOREACH event IN ARRAY events LOOP
    INSERT INTO public.fleet_issue_audit
      (id, company_id, issue_id, previous_status, current_status, recorded_at)
    VALUES (event, fleet_a, fleet_a, 'open', 'closed', CASE WHEN event = events[3] THEN recent ELSE old END);

    INSERT INTO public.fleet_member_role_audit
      (id, company_id, member_user_id, role_before, role_after, recorded_at)
    VALUES (event, fleet_a, gen_random_uuid(), 'manager', 'viewer', CASE WHEN event = events[3] THEN recent ELSE old END);

    INSERT INTO public.fleet_access_audit
      (id, company_id, event_type, subject_id, member_role, recorded_at)
    VALUES (event, fleet_a, 'member_added', gen_random_uuid(), 'viewer', CASE WHEN event = events[3] THEN recent ELSE old END);
  END LOOP;

  PERFORM fleet_audit_private.place_hold(fleet_a, 'issue', events[1], 'QA-CASE');
  PERFORM fleet_audit_private.place_hold(fleet_a, 'access', events[2], 'QA-CASE');
  BEGIN
    PERFORM fleet_audit_private.place_hold(fleet_b, 'role', events[1], 'QA-WRONG-COMPANY');
    RAISE EXCEPTION 'Hold accepted a different company';
  EXCEPTION WHEN no_data_found THEN
    NULL;
  END;

  SELECT * INTO STRICT pruned FROM fleet_audit_private.prune_expired();
  IF (pruned.issue_count, pruned.role_count, pruned.access_count) IS DISTINCT FROM (1::bigint, 2::bigint, 1::bigint)
     OR NOT EXISTS (SELECT FROM public.fleet_issue_audit WHERE id = events[1])
     OR NOT EXISTS (SELECT FROM public.fleet_access_audit WHERE id = events[2])
     OR NOT EXISTS (SELECT FROM public.issues WHERE id = fleet_a)
     OR EXISTS (SELECT FROM unnest(ARRAY['anon', 'authenticated', 'service_role']) AS roles(app_role)
                WHERE has_function_privilege(app_role, 'fleet_audit_private.prune_expired()', 'EXECUTE')
                   OR has_function_privilege(app_role, 'fleet_audit_private.place_hold(uuid,text,uuid,text)', 'EXECUTE')
                   OR has_table_privilege(app_role, 'fleet_audit_private.retention_holds', 'SELECT,INSERT,UPDATE,DELETE')) THEN
    RAISE EXCEPTION 'Unexpected retention counts, hold, role access or source-record removal';
  END IF;

  DELETE FROM fleet_audit_private.retention_holds WHERE company_id = fleet_a AND source = 'issue' AND event_id = events[1];
  SELECT * INTO STRICT pruned FROM fleet_audit_private.prune_expired();
  IF (pruned.issue_count, pruned.role_count, pruned.access_count) IS DISTINCT FROM (1::bigint, 0::bigint, 0::bigint)
     OR NOT EXISTS (SELECT FROM public.fleet_issue_audit WHERE id = events[3])
     OR NOT EXISTS (SELECT FROM public.fleet_member_role_audit WHERE id = events[3])
     OR NOT EXISTS (SELECT FROM public.fleet_access_audit WHERE id = events[3]) THEN
    RAISE EXCEPTION 'Released hold was not pruned or recent records were touched';
  END IF;
END;
$test$;
ROLLBACK;
SELECT 'PASS: 12-month retention, event-specific holds, role isolation, and source data preservation.' AS result;
