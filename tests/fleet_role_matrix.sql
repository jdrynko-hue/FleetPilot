-- Run against the disposable Supabase replay. All fixtures are rolled back.
BEGIN;

INSERT INTO auth.users (id, email)
SELECT ('9b7c85ee-9c2b-49d9-8d51-5bb27340000' || n)::uuid,
       'fleet-role-matrix-' || n || '@example.invalid'
FROM generate_series(1, 7) AS n;

INSERT INTO public.companies (id, name) VALUES
  ('3fec16ff-48f6-47c7-bc0c-5261c3900001', 'Synthetic role matrix A'),
  ('3fec16ff-48f6-47c7-bc0c-5261c3900002', 'Synthetic role matrix B');

INSERT INTO public.company_members (company_id, user_id, role)
SELECT ('3fec16ff-48f6-47c7-bc0c-5261c390000' || company)::uuid,
       ('9b7c85ee-9c2b-49d9-8d51-5bb27340000' || account)::uuid, role
FROM (VALUES (1,1,'owner'), (1,2,'admin'), (1,3,'manager'),
             (1,4,'viewer'), (1,5,'driver'), (2,6,'owner')) AS members(company,account,role);

INSERT INTO public.drivers (id, company_id, name)
SELECT id, id, name FROM public.companies
WHERE id IN ('3fec16ff-48f6-47c7-bc0c-5261c3900001', '3fec16ff-48f6-47c7-bc0c-5261c3900002');

INSERT INTO public.vehicles (id, company_id, registration, current_driver_id)
SELECT id, company_id, 'ROLE-MATRIX', id FROM public.drivers
WHERE id IN ('3fec16ff-48f6-47c7-bc0c-5261c3900001', '3fec16ff-48f6-47c7-bc0c-5261c3900002');

INSERT INTO public.issues (company_id, vehicle_id, title)
SELECT company_id, id, 'Synthetic issue' FROM public.vehicles
WHERE id IN ('3fec16ff-48f6-47c7-bc0c-5261c3900001', '3fec16ff-48f6-47c7-bc0c-5261c3900002');

UPDATE public.issues SET status = 'in_progress'
WHERE company_id IN ('3fec16ff-48f6-47c7-bc0c-5261c3900001', '3fec16ff-48f6-47c7-bc0c-5261c3900002');

INSERT INTO public.repairs (company_id, vehicle_id)
SELECT company_id, id FROM public.vehicles
WHERE id IN ('3fec16ff-48f6-47c7-bc0c-5261c3900001', '3fec16ff-48f6-47c7-bc0c-5261c3900002');

INSERT INTO public.fleet_documents (company_id, vehicle_id, storage_path)
SELECT company_id, id, company_id || '/' || id || '/role-matrix.pdf' FROM public.vehicles
WHERE id IN ('3fec16ff-48f6-47c7-bc0c-5261c3900001', '3fec16ff-48f6-47c7-bc0c-5261c3900002');

INSERT INTO public.driver_vehicle_checks (company_id, vehicle_id, driver_id, checks)
SELECT company_id, id, current_driver_id,
       '{"tyres":true,"brakes":true,"lights":true,"mirrors":true,"windscreen":true,
         "fluids":true,"body":true,"seatbelts":true,"load":true}'::jsonb
FROM public.vehicles
WHERE id IN ('3fec16ff-48f6-47c7-bc0c-5261c3900001', '3fec16ff-48f6-47c7-bc0c-5261c3900002');

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims', '{"aal":"aal2"}', true);
DO $matrix$
DECLARE
  fleet_a constant uuid := '3fec16ff-48f6-47c7-bc0c-5261c3900001';
  fleet_b constant uuid := '3fec16ff-48f6-47c7-bc0c-5261c3900002';
  actor record;
  uid uuid;
  tbl text;
  tenant_column text;
  write_column text;
  operation text;
  own_rows integer;
  foreign_rows integer;
  expected integer;
  changed integer;
  invites_allowed boolean;
  target_fleet uuid;
BEGIN
  FOR actor IN
    SELECT * FROM (VALUES
      (1,'owner',fleet_a,true,true,5), (2,'admin',fleet_a,true,true,5),
      (3,'manager',fleet_a,true,true,5), (4,'viewer',fleet_a,true,false,5),
      (5,'driver',fleet_a,false,false,1), (6,'owner',fleet_b,true,true,1),
      (7,'non-member',NULL::uuid,false,false,0)
    ) AS roles(account, label, company_id, reads_fleet, writes_fleet, member_rows)
  LOOP
    uid := ('9b7c85ee-9c2b-49d9-8d51-5bb27340000' || actor.account)::uuid;
    PERFORM set_config('request.jwt.claim.sub', uid::text, true);

    IF (SELECT count(*) FROM public.companies WHERE id IN (fleet_a, fleet_b))
         <> (actor.company_id IS NOT NULL)::integer
       OR EXISTS (SELECT FROM public.companies
                  WHERE id IN (fleet_a, fleet_b) AND id IS DISTINCT FROM actor.company_id)
       OR (SELECT count(*) FROM public.company_members WHERE company_id IN (fleet_a, fleet_b))
         <> actor.member_rows
       OR EXISTS (SELECT FROM public.company_members
                  WHERE company_id IN (fleet_a, fleet_b)
                    AND (company_id IS DISTINCT FROM actor.company_id
                         OR (actor.label = 'driver' AND user_id <> uid))) THEN
      RAISE EXCEPTION 'Unexpected company or membership visibility for %', actor.label;
    END IF;

    expected := actor.reads_fleet::integer;
    FOREACH tbl IN ARRAY ARRAY[
      'company_subscriptions', 'drivers', 'vehicles', 'issues', 'repairs',
      'vehicle_assignments', 'fleet_documents', 'driver_vehicle_checks'
    ] LOOP
      EXECUTE format(
        'SELECT count(*) FILTER (WHERE company_id = $1),
                count(*) FILTER (WHERE company_id IS DISTINCT FROM $1)
           FROM public.%I WHERE company_id IN ($2, $3)', tbl
      ) INTO own_rows, foreign_rows USING actor.company_id, fleet_a, fleet_b;
      IF own_rows <> expected OR foreign_rows <> 0 THEN
        RAISE EXCEPTION '%: % returned % own and % foreign rows, expected % own and zero foreign',
          actor.label, tbl, own_rows, foreign_rows, expected;
      END IF;
    END LOOP;

    IF (SELECT count(*) FROM public.fleet_issue_audit WHERE company_id IN (fleet_a, fleet_b))
         <> actor.writes_fleet::integer
       OR EXISTS (SELECT FROM public.fleet_issue_audit
                  WHERE company_id IN (fleet_a, fleet_b)
                    AND company_id IS DISTINCT FROM actor.company_id)
       OR (SELECT count(*) FROM public.fleet_access_audit
           WHERE company_id IN (fleet_a, fleet_b) AND event_type = 'member_added')
         <> (CASE WHEN actor.label IN ('owner', 'admin') THEN actor.member_rows ELSE 0 END)
       OR EXISTS (SELECT FROM public.fleet_access_audit
                  WHERE company_id IN (fleet_a, fleet_b)
                    AND company_id IS DISTINCT FROM actor.company_id) THEN
      RAISE EXCEPTION 'Unexpected audit visibility for %', actor.label;
    END IF;

    IF (SELECT count(*) FROM public.list_company_members(fleet_a))
         <> (CASE WHEN actor.reads_fleet AND actor.company_id = fleet_a THEN actor.member_rows ELSE 0 END)
       OR (SELECT count(*) FROM public.list_company_members(fleet_b))
         <> (CASE WHEN actor.reads_fleet AND actor.company_id = fleet_b THEN actor.member_rows ELSE 0 END) THEN
      RAISE EXCEPTION 'Unexpected membership RPC visibility for %', actor.label;
    END IF;

    FOREACH target_fleet IN ARRAY ARRAY[fleet_a, fleet_b] LOOP
      invites_allowed := true;
      BEGIN
        PERFORM public.list_company_invites(target_fleet);
      EXCEPTION WHEN insufficient_privilege THEN
        invites_allowed := false;
      END;
      IF invites_allowed IS DISTINCT FROM
         (target_fleet IS NOT DISTINCT FROM actor.company_id AND actor.label IN ('owner', 'admin')) THEN
        RAISE EXCEPTION 'Unexpected invitation RPC access for % to %', actor.label, target_fleet;
      END IF;
    END LOOP;

    UPDATE public.vehicles SET notes = 'Synthetic edit by ' || actor.label
    WHERE id = actor.company_id;
    GET DIAGNOSTICS changed = ROW_COUNT;
    IF changed <> actor.writes_fleet::integer THEN
      RAISE EXCEPTION 'Unexpected own-fleet vehicle write for %', actor.label;
    END IF;

    -- Each listed table has a fixture in both fleets. A client may be rejected
    -- by grants or RLS, but a cross-fleet operation must never touch a row.
    FOR tbl, tenant_column, write_column IN
      SELECT * FROM (VALUES
        ('companies', 'id', 'name'),
        ('company_members', 'company_id', 'role'),
        ('company_subscriptions', 'company_id', 'status'),
        ('drivers', 'company_id', 'name'),
        ('vehicles', 'company_id', 'notes'),
        ('issues', 'company_id', 'title'),
        ('repairs', 'company_id', 'description'),
        ('vehicle_assignments', 'company_id', 'ends_at'),
        ('fleet_documents', 'company_id', 'storage_path'),
        ('driver_vehicle_checks', 'company_id', 'checks'),
        ('fleet_issue_audit', 'company_id', 'current_status'),
        ('fleet_access_audit', 'company_id', 'event_type')
      ) AS tenant_tables(table_name, tenant_key, writable_field)
    LOOP
      FOREACH operation IN ARRAY ARRAY[
        format('UPDATE public.%I SET %I = %I', tbl, write_column, write_column),
        format('DELETE FROM public.%I', tbl)
      ] LOOP
        BEGIN
          EXECUTE operation || format(
            ' WHERE %1$I IN ($1, $2) AND %1$I IS DISTINCT FROM $3', tenant_column
          ) USING fleet_a, fleet_b, actor.company_id;
          GET DIAGNOSTICS changed = ROW_COUNT;
          IF changed <> 0 THEN
            RAISE EXCEPTION '% touched % rows outside the fleet for %',
              operation, changed, actor.label;
          END IF;
        EXCEPTION WHEN insufficient_privilege THEN
          NULL;
        END;
      END LOOP;
    END LOOP;
    FOREACH target_fleet IN ARRAY ARRAY[fleet_a, fleet_b] LOOP
      IF target_fleet IS DISTINCT FROM actor.company_id THEN
        BEGIN
          INSERT INTO public.vehicles (company_id, registration)
          VALUES (target_fleet, 'ROLE-MATRIX-FOREIGN');
          RAISE EXCEPTION 'Cross-company vehicle creation allowed for %', actor.label;
        EXCEPTION WHEN insufficient_privilege THEN
          NULL;
        END;
      END IF;
    END LOOP;
    RAISE NOTICE 'PASS: % (account %), including cross-company writes and deletions',
      actor.label, actor.account;
  END LOOP;
END;
$matrix$;
RESET ROLE;

DO $anonymous$
BEGIN
  IF has_function_privilege('anon', 'public.list_company_members(uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.list_company_invites(uuid)', 'EXECUTE')
     OR EXISTS (
       SELECT FROM unnest(ARRAY[
         'companies', 'company_members', 'company_subscriptions', 'drivers', 'vehicles',
         'issues', 'repairs', 'vehicle_assignments', 'fleet_documents', 'driver_vehicle_checks',
         'fleet_issue_audit', 'fleet_access_audit'
       ]) AS checked(table_name)
       WHERE has_table_privilege('anon', 'public.' || checked.table_name, 'SELECT,INSERT,UPDATE,DELETE')
     ) THEN
    RAISE EXCEPTION 'Unexpected anonymous Fleet data access';
  END IF;
END;
$anonymous$;
ROLLBACK;
