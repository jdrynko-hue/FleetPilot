-- Additive Stage 1 starting point. Captures only future issue status transitions.
BEGIN;

CREATE TABLE public.fleet_issue_audit (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies(id) ON DELETE CASCADE,
  issue_id uuid NOT NULL,
  actor_user_id uuid,
  previous_status text NOT NULL,
  current_status text NOT NULL,
  recorded_at timestamptz NOT NULL DEFAULT now(),
  CHECK (previous_status <> current_status)
);
ALTER TABLE public.fleet_issue_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.fleet_issue_audit FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.fleet_issue_audit TO authenticated;
CREATE INDEX fleet_issue_audit_company_time_idx
  ON public.fleet_issue_audit(company_id, recorded_at DESC);
CREATE POLICY fleet_issue_audit_read ON public.fleet_issue_audit
  FOR SELECT TO authenticated
  USING (public.has_company_role(company_id, ARRAY['owner','admin','manager']));

CREATE FUNCTION public.record_fleet_issue_status()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
BEGIN
  INSERT INTO public.fleet_issue_audit (company_id, issue_id, actor_user_id, previous_status, current_status)
  VALUES (NEW.company_id, NEW.id, auth.uid(), OLD.status, NEW.status);
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.record_fleet_issue_status() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER record_fleet_issue_status
  AFTER UPDATE OF status ON public.issues FOR EACH ROW
  WHEN (OLD.company_id = NEW.company_id AND OLD.status IS DISTINCT FROM NEW.status)
  EXECUTE FUNCTION public.record_fleet_issue_status();
COMMIT;
