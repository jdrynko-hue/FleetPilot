-- Disposable tests; run after the incremental Garage/Booking upgrade.
\ir ../supabase/garage_staging/proposals/booking_directory.sql
BEGIN;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
INSERT INTO public.garage_workspaces(id,owner_user_id,name,country,currency) VALUES
 ('708999aa-0000-4000-8000-000000000001',auth.uid(),'Z Directory Workshop','GB','GBP'),
 ('708999aa-0000-4000-8000-000000000002',auth.uid(),'A Directory Workshop','GB','GBP'),
 ('708999aa-0000-4000-8000-000000000003',auth.uid(),'Hidden Directory Workshop','GB','GBP');
SELECT public.garage_booking_directory_save('708999aa-0000-4000-8000-000000000001',
 'Dunstable','Europe/London',ARRAY['brakes'],60,true,'QA Public Address One','lu5 4zz');
SELECT public.garage_booking_directory_save('708999aa-0000-4000-8000-000000000002',
 'Luton','Europe/London',ARRAY['tyres'],60,true,'QA Public Address Two','LU2 7ZZ');
SELECT public.garage_booking_directory_save('708999aa-0000-4000-8000-000000000003',
 'Dunstable','Europe/London',ARRAY['brakes'],60,false,'QA Hidden Address','LU5 4ZZ');
DO $$ BEGIN
 FOR i IN 1..7 LOOP
  PERFORM public.garage_booking_set_hours(
   '708999aa-0000-4000-8000-000000000001',i::smallint,'08:00','18:00',true);
 END LOOP;
 PERFORM set_config('directory.bay',public.garage_booking_add_resource(
  '708999aa-0000-4000-8000-000000000001','Directory Bay',NULL)::text,true);
 BEGIN
  PERFORM public.garage_booking_directory_save('708999aa-0000-4000-8000-000000000001',
   'Bad Change','Europe/London',ARRAY['tyres'],60,false,'QA Invalid','SW1A 1AA');
  RAISE EXCEPTION 'Invalid address accepted';
 EXCEPTION WHEN invalid_parameter_value THEN NULL;
 END;
 IF (SELECT city FROM public.garage_booking_directory_profile(
   '708999aa-0000-4000-8000-000000000001')) IS DISTINCT FROM 'Dunstable'
 THEN RAISE EXCEPTION 'Bad postcode left a partial profile edit'; END IF;
END $$;

RESET ROLE;
SET LOCAL ROLE anon;
DO $$ BEGIN
 IF (SELECT workspace_id FROM public.garage_booking_directory_search(' lu5 4zz ') LIMIT 1)
    IS DISTINCT FROM '708999aa-0000-4000-8000-000000000001'::uuid
 OR (SELECT count(*) FROM public.garage_booking_directory_search('LU5','tyres')) <> 1
 OR (SELECT count(*) FROM public.garage_booking_directory_search('SW1A 1AA')) <> 0
 OR (SELECT count(*) FROM public.garage_booking_directory_search('dunstable')) <> 1
 OR (SELECT count(*) FROM public.garage_booking_directory_search(
  p_workshop=>'708999aa-0000-4000-8000-000000000003')) <> 0
 OR (SELECT postcode FROM public.garage_booking_directory_search(
  p_workshop=>'708999aa-0000-4000-8000-000000000001')) IS DISTINCT FROM 'LU5 4ZZ'
 OR has_table_privilege(current_user,(SELECT c.oid FROM pg_class c JOIN pg_namespace n
  ON n.oid=c.relnamespace WHERE n.nspname='garage_private'
  AND c.relname='booking_directory_locations'),'select')
 THEN RAISE EXCEPTION 'Public directory matching, visibility or grants failed'; END IF;
END $$;

RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
DO $$
DECLARE starts timestamptz:= (current_date + 8 + time '12:00') AT TIME ZONE 'Europe/London';
 found_workshop uuid;
 booking uuid;
BEGIN
 BEGIN
  PERFORM public.garage_booking_directory_profile('708999aa-0000-4000-8000-000000000001');
  RAISE EXCEPTION 'Unrelated customer read owner settings';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 BEGIN
  PERFORM public.garage_booking_directory_save('708999aa-0000-4000-8000-000000000001',
   'Dunstable','Europe/London',ARRAY['brakes'],60,true,'QA Change','LU5 4ZZ');
  RAISE EXCEPTION 'Unrelated customer changed location';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
 SELECT workspace_id INTO STRICT found_workshop FROM public.garage_booking_directory_search(
  p_workshop=>'708999aa-0000-4000-8000-000000000001');
 SELECT public.garage_booking_request_once('708999aa-0000-4000-8000-000000000004',
  found_workshop,'Directory Customer','Ford','Focus',NULL,'brakes','QA directory journey',starts)
 INTO booking;
 IF (SELECT status FROM public.garage_booking_my_requests() WHERE id=booking)
  IS DISTINCT FROM 'requested'
 THEN RAISE EXCEPTION 'Customer did not receive the requested state'; END IF;
 PERFORM set_config('directory.booking',booking::text,true);
END $$;

SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000001',true);
SELECT public.garage_booking_confirm_slot(current_setting('directory.booking')::uuid,
 current_setting('directory.bay')::uuid);
SELECT set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000081',true);
DO $$ BEGIN
 IF (SELECT status FROM public.garage_booking_my_requests()
   WHERE id=current_setting('directory.booking')::uuid) IS DISTINCT FROM 'confirmed'
 THEN RAISE EXCEPTION 'Confirmed booking missing from customer history'; END IF;
END $$;
ROLLBACK;
SELECT 'Booking directory postcode, privacy, request and confirmation: PASS' AS result;
