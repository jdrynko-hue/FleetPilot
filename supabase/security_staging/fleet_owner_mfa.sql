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

-- Apply the same owner gate to Storage and Fleet-to-Garage authorization.
CREATE OR REPLACE FUNCTION fleet_qa_private.can_access_document_object(
  p_name text, p_write boolean
) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $fn$
DECLARE
  v_company uuid;
  v_vehicle uuid;
BEGIN
  IF (SELECT auth.uid()) IS NULL OR p_name IS NULL OR
    p_name !~ (
      '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/' ||
      '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/' ||
      '[0-9]{10,20}\.(pdf|jpg|jpeg|png|webp|heic|heif|doc|docx)$'
    ) THEN
    RETURN FALSE;
  END IF;
  v_company := split_part(p_name,'/',1)::uuid;
  v_vehicle := split_part(p_name,'/',2)::uuid;
  RETURN EXISTS (
    SELECT 1
    FROM public.vehicles v
    JOIN public.companies c ON c.id=v.company_id
    WHERE v.company_id=v_company AND v.id=v_vehicle
      AND c.is_active
      AND public.has_company_role(v_company, CASE WHEN p_write
        THEN ARRAY['owner','admin','manager']::text[]
        ELSE ARRAY['owner','admin','manager','viewer']::text[]
      END)
  );
END;
$fn$;

CREATE OR REPLACE FUNCTION garage_private.is_fleet_manager(p_company uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT public.has_company_role(p_company, ARRAY['owner','admin','manager'])
    AND EXISTS (
      SELECT 1 FROM public.companies c WHERE c.id = p_company AND c.is_active
    );
$$;

COMMIT;
