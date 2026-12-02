-- Apply only with an MFA-enabled Fleet client and a verified recovery path.
BEGIN;

CREATE OR REPLACE FUNCTION public.has_company_role(_company_id uuid, _roles text[])
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.company_members cm
    WHERE cm.company_id = _company_id
      AND cm.user_id = auth.uid()
      AND cm.role = ANY(_roles)
      AND (cm.role <> 'owner' OR (SELECT auth.jwt()->>'aal') = 'aal2')
  );
$$;

COMMIT;
