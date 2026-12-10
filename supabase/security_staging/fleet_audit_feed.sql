BEGIN;

-- An invoker read keeps each source journal's own RLS and grants in effect.
CREATE FUNCTION public.list_fleet_audit(
  p_company_id uuid,
  p_before_at timestamptz DEFAULT NULL,
  p_before_id uuid DEFAULT NULL,
  p_before_source text DEFAULT NULL
)
RETURNS TABLE (
  id uuid,
  source text,
  event_type text,
  actor_id uuid,
  subject_id uuid,
  previous_value text,
  current_value text,
  recorded_at timestamptz
)
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $$
  SELECT event.*
  FROM (
    SELECT a.id, 'issue'::text AS source, 'issue_status'::text AS event_type,
           a.actor_user_id AS actor_id, a.issue_id AS subject_id,
           a.previous_status AS previous_value, a.current_status AS current_value,
           a.recorded_at
    FROM public.fleet_issue_audit a
    WHERE a.company_id = p_company_id
    UNION ALL
    SELECT a.id, 'role', 'role_changed', a.actor_user_id, a.member_user_id,
           a.role_before, a.role_after, a.recorded_at
    FROM public.fleet_member_role_audit a
    WHERE a.company_id = p_company_id
    UNION ALL
    SELECT a.id, 'access', a.event_type, a.actor_user_id, a.subject_id,
           NULL::text, a.member_role, a.recorded_at
    FROM public.fleet_access_audit a
    WHERE a.company_id = p_company_id
  ) AS event
  WHERE p_before_at IS NULL
     OR (event.recorded_at, event.id, event.source)
        < (p_before_at, p_before_id, p_before_source)
  ORDER BY event.recorded_at DESC, event.id DESC, event.source DESC
  LIMIT 51;
$$;

REVOKE ALL ON FUNCTION public.list_fleet_audit(uuid, timestamptz, uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.list_fleet_audit(uuid, timestamptz, uuid, text)
  TO authenticated;

COMMIT;
