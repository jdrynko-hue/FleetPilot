-- Private QA and disposable replay. No invitation email or code is copied.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE public.fleet_access_audit (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies(id) ON DELETE CASCADE,
  actor_user_id uuid,
  event_type text NOT NULL CHECK (event_type IN (
    'invite_created', 'invite_accepted', 'invite_revoked', 'invite_expired',
    'member_added', 'member_removed'
  )),
  subject_id uuid NOT NULL,
  member_role text NOT NULL,
  recorded_at timestamptz NOT NULL DEFAULT statement_timestamp()
);
ALTER TABLE public.fleet_access_audit ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.fleet_access_audit FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.fleet_access_audit TO authenticated;

CREATE INDEX fleet_access_audit_company_time_idx
  ON public.fleet_access_audit(company_id, recorded_at DESC);
CREATE POLICY fleet_access_audit_read ON public.fleet_access_audit
  FOR SELECT TO authenticated
  USING (public.has_company_role(company_id, ARRAY['owner','admin']));

CREATE FUNCTION fleet_qa_invites.record_invite_event()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE event_type text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    event_type := 'invite_created';
  ELSE
    event_type := CASE NEW.status
      WHEN 'accepted' THEN 'invite_accepted'
      WHEN 'revoked' THEN 'invite_revoked'
      WHEN 'expired' THEN 'invite_expired'
    END;
    IF event_type IS NULL THEN
      RETURN NEW;
    END IF;
  END IF;

  INSERT INTO public.fleet_access_audit
    (company_id, actor_user_id, event_type, subject_id, member_role)
  VALUES (NEW.company_id, auth.uid(), event_type, NEW.id, NEW.role);
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION fleet_qa_invites.record_invite_event()
  FROM PUBLIC, anon, authenticated;

CREATE TRIGGER record_invite_created
  AFTER INSERT ON public.company_invites
  FOR EACH ROW EXECUTE FUNCTION fleet_qa_invites.record_invite_event();
CREATE TRIGGER record_invite_status
  AFTER UPDATE OF status ON public.company_invites
  FOR EACH ROW
  WHEN (OLD.company_id = NEW.company_id AND OLD.id = NEW.id
        AND OLD.status IS DISTINCT FROM NEW.status)
  EXECUTE FUNCTION fleet_qa_invites.record_invite_event();

CREATE FUNCTION fleet_qa_invites.record_membership_event()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.fleet_access_audit
      (company_id, actor_user_id, event_type, subject_id, member_role)
    VALUES (NEW.company_id, auth.uid(), 'member_added', NEW.user_id, NEW.role);
    RETURN NEW;
  END IF;

  -- A company delete also cascades to its journal. Preserve that operation.
  INSERT INTO public.fleet_access_audit
    (company_id, actor_user_id, event_type, subject_id, member_role)
  SELECT OLD.company_id, auth.uid(), 'member_removed', OLD.user_id, OLD.role
  WHERE EXISTS (SELECT FROM public.companies WHERE id = OLD.company_id);
  RETURN OLD;
END;
$$;
REVOKE ALL ON FUNCTION fleet_qa_invites.record_membership_event()
  FROM PUBLIC, anon, authenticated;

CREATE TRIGGER record_membership_event
  AFTER INSERT OR DELETE ON public.company_members
  FOR EACH ROW EXECUTE FUNCTION fleet_qa_invites.record_membership_event();

COMMIT;
