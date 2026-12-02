BEGIN;

CREATE SCHEMA fleet_audit_private;
REVOKE ALL ON SCHEMA fleet_audit_private FROM PUBLIC, anon, authenticated, service_role;

CREATE TABLE fleet_audit_private.retention_holds (
  company_id uuid NOT NULL REFERENCES public.companies(id) ON DELETE CASCADE,
  source text NOT NULL CHECK (source IN ('issue', 'role', 'access')),
  event_id uuid NOT NULL,
  case_reference text NOT NULL CHECK (length(btrim(case_reference)) BETWEEN 1 AND 120),
  placed_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  PRIMARY KEY (company_id, source, event_id)
);
ALTER TABLE fleet_audit_private.retention_holds ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON fleet_audit_private.retention_holds FROM PUBLIC, anon, authenticated, service_role;

CREATE FUNCTION fleet_audit_private.place_hold(
  p_company_id uuid, p_source text, p_event_id uuid, p_case_reference text
)
RETURNS void
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE
  present boolean;
BEGIN
  -- Serialize a hold with pruning, including the existence check.
  LOCK TABLE fleet_audit_private.retention_holds IN SHARE ROW EXCLUSIVE MODE;
  CASE p_source
    WHEN 'issue' THEN
      SELECT EXISTS (SELECT FROM public.fleet_issue_audit
                     WHERE company_id = p_company_id AND id = p_event_id) INTO present;
    WHEN 'role' THEN
      SELECT EXISTS (SELECT FROM public.fleet_member_role_audit
                     WHERE company_id = p_company_id AND id = p_event_id) INTO present;
    WHEN 'access' THEN
      SELECT EXISTS (SELECT FROM public.fleet_access_audit
                     WHERE company_id = p_company_id AND id = p_event_id) INTO present;
    ELSE
      RAISE EXCEPTION 'Unknown audit source' USING ERRCODE = '22023';
  END CASE;
  IF NOT present THEN
    RAISE EXCEPTION 'Audit event not found in the specified company' USING ERRCODE = 'P0002';
  END IF;

  INSERT INTO fleet_audit_private.retention_holds
    (company_id, source, event_id, case_reference)
  VALUES (p_company_id, p_source, p_event_id, btrim(p_case_reference))
  ON CONFLICT (company_id, source, event_id) DO NOTHING;
END;
$$;
REVOKE ALL ON FUNCTION fleet_audit_private.place_hold(uuid, text, uuid, text)
  FROM PUBLIC, anon, authenticated, service_role;

CREATE INDEX fleet_issue_audit_retention_idx ON public.fleet_issue_audit(recorded_at, id);
CREATE INDEX fleet_member_role_audit_retention_idx ON public.fleet_member_role_audit(recorded_at, id);
CREATE INDEX fleet_access_audit_retention_idx ON public.fleet_access_audit(recorded_at, id);

CREATE FUNCTION fleet_audit_private.prune_expired()
RETURNS TABLE (issue_count bigint, role_count bigint, access_count bigint)
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $$
DECLARE
  cutoff constant timestamptz :=
    ((statement_timestamp() AT TIME ZONE 'UTC') - interval '12 months') AT TIME ZONE 'UTC';
BEGIN
  LOCK TABLE fleet_audit_private.retention_holds IN SHARE ROW EXCLUSIVE MODE;

  DELETE FROM public.fleet_issue_audit a
  WHERE a.id IN (
    SELECT e.id FROM public.fleet_issue_audit e
    WHERE e.recorded_at <= cutoff
      AND NOT EXISTS (
        SELECT FROM fleet_audit_private.retention_holds h
        WHERE h.company_id = e.company_id AND h.source = 'issue' AND h.event_id = e.id
      )
    ORDER BY e.recorded_at, e.id
    LIMIT 5000
  );
  GET DIAGNOSTICS issue_count = ROW_COUNT;

  DELETE FROM public.fleet_member_role_audit a
  WHERE a.id IN (
    SELECT e.id FROM public.fleet_member_role_audit e
    WHERE e.recorded_at <= cutoff
      AND NOT EXISTS (
        SELECT FROM fleet_audit_private.retention_holds h
        WHERE h.company_id = e.company_id AND h.source = 'role' AND h.event_id = e.id
      )
    ORDER BY e.recorded_at, e.id
    LIMIT 5000
  );
  GET DIAGNOSTICS role_count = ROW_COUNT;

  DELETE FROM public.fleet_access_audit a
  WHERE a.id IN (
    SELECT e.id FROM public.fleet_access_audit e
    WHERE e.recorded_at <= cutoff
      AND NOT EXISTS (
        SELECT FROM fleet_audit_private.retention_holds h
        WHERE h.company_id = e.company_id AND h.source = 'access' AND h.event_id = e.id
      )
    ORDER BY e.recorded_at, e.id
    LIMIT 5000
  );
  GET DIAGNOSTICS access_count = ROW_COUNT;

  RETURN NEXT;
END;
$$;
REVOKE ALL ON FUNCTION fleet_audit_private.prune_expired()
  FROM PUBLIC, anon, authenticated, service_role;

COMMIT;
