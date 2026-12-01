-- First QA pilot. Requires Garage 007 and 015. Existing booking RPCs are preserved.
BEGIN;

CREATE TABLE garage_private.booking_postcode_districts (
 district text PRIMARY KEY,
 easting integer NOT NULL,
 northing integer NOT NULL
);
-- ONS data via Postcodes.io, Open Government Licence v3.0. District centres
-- verified against https://www.spansense.co.uk/locationPlan/postcodes/.
-- Contains OS data and National Statistics data © Crown copyright and database
-- right 2026, and Royal Mail data © Royal Mail copyright and database right 2026.
INSERT INTO garage_private.booking_postcode_districts VALUES
 ('LU1',508366,220695), ('LU2',510567,222838), ('LU3',507222,224516),
 ('LU4',505461,223306), ('LU5',502253,224765), ('LU6',500714,220915),
 ('LU7',492119,224098);

CREATE TABLE garage_private.booking_directory_locations (
 workspace_id uuid PRIMARY KEY REFERENCES public.garage_booking_profiles(workspace_id) ON DELETE CASCADE,
 address text NOT NULL CHECK (length(address) BETWEEN 4 AND 160),
 postcode text NOT NULL CHECK (postcode ~ '^LU[1-7][0-9][A-Z]{2}$'),
 district text REFERENCES garage_private.booking_postcode_districts(district)
   GENERATED ALWAYS AS (left(postcode,-3)) STORED
);
ALTER TABLE garage_private.booking_postcode_districts ENABLE ROW LEVEL SECURITY;
ALTER TABLE garage_private.booking_directory_locations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON garage_private.booking_postcode_districts,
 garage_private.booking_directory_locations FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.garage_booking_directory_profile(p_workspace uuid)
RETURNS TABLE(workspace_id uuid,city text,time_zone text,services text[],
 duration_minutes integer,listed boolean,address text,postcode text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$
 SELECT p.workspace_id,p.city,p.time_zone,p.services,p.duration_minutes,p.listed,l.address,
        CASE WHEN l.postcode IS NOT NULL THEN left(l.postcode,-3)||' '||right(l.postcode,3) END
 FROM public.garage_booking_profile(p_workspace) p
 LEFT JOIN garage_private.booking_directory_locations l ON l.workspace_id=p.workspace_id;
$$;

CREATE FUNCTION public.garage_booking_directory_save(
 p_workspace uuid,p_city text,p_time_zone text,p_services text[],p_duration integer,
 p_listed boolean,p_address text,p_postcode text
) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=''
AS $$
DECLARE
 v_postcode text:=upper(regexp_replace(coalesce(p_postcode,''),'[[:space:]]','','g'));
 v_address text:=btrim(coalesce(p_address,''));
BEGIN
 -- Delegates validation and owner authorization before updating either record.
 -- Both updates commit together, including when the directory validation fails.
 PERFORM public.garage_booking_configure(p_workspace,p_city,p_time_zone,p_services,p_duration,p_listed);
 IF v_address='' AND v_postcode='' THEN
  DELETE FROM garage_private.booking_directory_locations WHERE workspace_id=p_workspace;
  RETURN true;
 END IF;
 IF length(v_address) NOT BETWEEN 4 AND 160 OR v_address ~ '[[:cntrl:]]'
 OR v_postcode !~ '^LU[1-7][0-9][A-Z]{2}$'
 OR NOT EXISTS(SELECT 1 FROM public.garage_workspaces w WHERE w.id=p_workspace AND w.country='GB')
 THEN RAISE EXCEPTION 'Enter a public workshop address and a postcode in LU1–LU7' USING ERRCODE='22023';
 END IF;
 INSERT INTO garage_private.booking_directory_locations(workspace_id,address,postcode)
 VALUES(p_workspace,v_address,v_postcode)
 ON CONFLICT(workspace_id) DO UPDATE SET address=excluded.address,postcode=excluded.postcode;
 RETURN true;
END $$;

CREATE FUNCTION public.garage_booking_directory_search(
 p_location text DEFAULT NULL,p_service text DEFAULT NULL,p_workshop uuid DEFAULT NULL
)
RETURNS TABLE(workspace_id uuid,name text,city text,country text,time_zone text,services text[],
 address text,postcode text,distance_miles numeric)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=''
AS $$
 WITH query AS (
  SELECT nullif(btrim(p_location),'') AS place,
   upper(regexp_replace(btrim(p_location),'[[:space:]]','','g')) AS compact
 ), origin AS (
  SELECT q.place,d.easting,d.northing,
   coalesce(q.compact ~ '^[A-Z]{1,2}[0-9][A-Z0-9]?([0-9][A-Z]{2})?$',false) AS postcode_query
  FROM query q
  LEFT JOIN garage_private.booking_postcode_districts d
   ON d.district = CASE WHEN q.compact ~ '^[A-Z]{1,2}[0-9][A-Z0-9]?[0-9][A-Z]{2}$'
    THEN left(q.compact,-3) ELSE q.compact END
 ), results AS (
  SELECT w.id,w.name,p.city,w.country,p.time_zone,p.services,l.address,
   CASE WHEN l.postcode IS NOT NULL THEN left(l.postcode,-3)||' '||right(l.postcode,3) END AS postcode,
   CASE WHEN o.postcode_query AND p_workshop IS NULL THEN
    sqrt(power((d.easting-o.easting)::double precision,2)+
         power((d.northing-o.northing)::double precision,2))/1609.344
   END AS miles
  FROM public.garage_booking_profiles p
  JOIN public.garage_workspaces w ON w.id=p.workspace_id
  LEFT JOIN garage_private.booking_directory_locations l ON l.workspace_id=p.workspace_id
  LEFT JOIN garage_private.booking_postcode_districts d ON d.district=l.district
  CROSS JOIN origin o
  WHERE p.listed AND (
   (p_workshop IS NOT NULL AND w.id=p_workshop)
   OR (p_workshop IS NULL AND (p_service IS NULL OR p_service=ANY(p.services)) AND (
    o.place IS NULL
    OR (NOT o.postcode_query AND length(o.place) BETWEEN 2 AND 80 AND lower(p.city)=lower(o.place))
    OR (o.postcode_query AND o.easting IS NOT NULL AND d.easting IS NOT NULL)
   ))
  )
 )
 SELECT id,name,city,country,time_zone,services,address,postcode,round(miles::numeric,1)
 FROM results WHERE miles IS NULL OR miles<=15
 ORDER BY miles NULLS LAST,city,name,id LIMIT 30;
$$;
REVOKE ALL ON FUNCTION public.garage_booking_directory_profile(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.garage_booking_directory_save(uuid,text,text,text[],integer,boolean,text,text)
 FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.garage_booking_directory_search(text,text,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.garage_booking_directory_profile(uuid),
 public.garage_booking_directory_save(uuid,text,text,text[],integer,boolean,text,text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.garage_booking_directory_search(text,text,uuid) TO anon, authenticated;
COMMIT;
