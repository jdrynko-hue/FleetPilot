CREATE FUNCTION public.garage_booking_linked_workshop(p_workspace uuid)
RETURNS TABLE (
  workspace_id uuid,
  name text,
  city text,
  country text,
  time_zone text,
  services text[],
  address text,
  postcode text,
  distance_miles numeric
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF auth.uid() IS NULL
     OR auth.jwt() ->> 'is_anonymous' = 'true' THEN
    RAISE EXCEPTION 'Sign-in required' USING ERRCODE = '42501';
  END IF;

  SELECT w.id, w.name, p.city, w.country, p.time_zone, p.services
    INTO workspace_id, name, city, country, time_zone, services
  FROM public.garage_booking_profiles AS p
  JOIN public.garage_workspaces AS w ON w.id = p.workspace_id
  WHERE p.workspace_id = p_workspace AND p.listed;

  IF NOT FOUND THEN
    RETURN;
  END IF;

  IF pg_catalog.to_regclass('garage_private.booking_directory_locations')
       IS NOT NULL THEN
    SELECT l.address,
           pg_catalog.left(l.postcode, -3) || ' ' ||
             pg_catalog.right(l.postcode, 3)
      INTO address, postcode
    FROM garage_private.booking_directory_locations AS l
    WHERE l.workspace_id = p_workspace;
  END IF;

  RETURN NEXT;
END;
$function$;

CREATE FUNCTION public.garage_fleet_linkable_workshops(
  p_company uuid,
  p_city text
)
RETURNS TABLE (
  workspace_id uuid,
  name text,
  city text,
  country text,
  time_zone text,
  services text[]
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $function$
BEGIN
  IF auth.uid() IS NULL
     OR auth.jwt() ->> 'is_anonymous' = 'true'
     OR garage_private.is_fleet_manager(p_company) IS DISTINCT FROM TRUE THEN
    RAISE EXCEPTION 'Fleet manager required' USING ERRCODE = '42501';
  END IF;

  IF p_city IS NULL
     OR pg_catalog.length(pg_catalog.btrim(p_city)) NOT BETWEEN 2 AND 80 THEN
    RAISE EXCEPTION 'A city of 2 to 80 characters is required'
      USING ERRCODE = '22023';
  END IF;

  RETURN QUERY
  SELECT w.id, w.name, p.city, w.country, p.time_zone, p.services
  FROM public.garage_booking_profiles AS p
  JOIN public.garage_workspaces AS w ON w.id = p.workspace_id
  WHERE p.listed
    AND pg_catalog.lower(p.city) = pg_catalog.lower(pg_catalog.btrim(p_city))
  ORDER BY p.city, w.name, w.id
  LIMIT 30;
END;
$function$;

REVOKE EXECUTE ON FUNCTION
  public.garage_booking_linked_workshop(uuid),
  public.garage_fleet_linkable_workshops(uuid, text)
FROM PUBLIC, anon, service_role;

GRANT EXECUTE ON FUNCTION
  public.garage_booking_linked_workshop(uuid),
  public.garage_fleet_linkable_workshops(uuid, text)
TO authenticated;
