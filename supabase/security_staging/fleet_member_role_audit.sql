-- Private QA and disposable replay. Records changes to existing Fleet roles.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE public.fleet_member_role_audit (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies(id) ON DELETE CASCADE,
  member_user_id uuid NOT NULL,
  actor_user_id uuid,
  role_before text NOT NULL,
  role_after text NOT NULL,
  recorded_at timestamptz NOT NULL DEFAULT statement_timestamp(),
  CHECK (role_before <> role_after)
);
ALTER TABLE public.fleet_member_role_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.fleet_member_role_audit FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.fleet_member_role_audit TO authenticated;

CREATE INDEX fleet_member_role_audit_company_time_idx
  ON public.fleet_member_role_audit(company_id, recorded_at DESC);
CREATE POLICY fleet_member_role_audit_read ON public.fleet_member_role_audit
  FOR SELECT TO authenticated
  USING (public.has_company_role(company_id, ARRAY['owner','admin']));

CREATE FUNCTION fleet_qa_invites.record_member_role_change()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  INSERT INTO public.fleet_member_role_audit
    (company_id, member_user_id, actor_user_id, role_before, role_after)
  VALUES (NEW.company_id, NEW.user_id, auth.uid(), OLD.role, NEW.role);
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION fleet_qa_invites.record_member_role_change()
  FROM PUBLIC, anon, authenticated;

CREATE TRIGGER record_member_role_change
  AFTER UPDATE OF role ON public.company_members
  FOR EACH ROW
  WHEN (OLD.company_id = NEW.company_id AND OLD.user_id = NEW.user_id
        AND OLD.role IS DISTINCT FROM NEW.role)
  EXECUTE FUNCTION fleet_qa_invites.record_member_role_change();

COMMIT;
