BEGIN;

CREATE FUNCTION pg_temp.check_that(result boolean, label text) RETURNS void
LANGUAGE plpgsql AS $$ BEGIN
  IF result IS DISTINCT FROM true THEN RAISE EXCEPTION 'Assertion failed: %', label; END IF;
END $$;

SELECT pg_temp.check_that(count(*) = 8 AND bool_and(c.relrowsecurity AND
  NOT has_table_privilege('authenticated', c.oid, 'SELECT, INSERT, UPDATE, DELETE') AND
  NOT has_table_privilege('anon', c.oid, 'SELECT, INSERT, UPDATE, DELETE')), 'billing table grants and RLS')
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'garage_private' AND c.relkind = 'r' AND c.relname LIKE 'billing_%';

SELECT pg_temp.check_that(count(*) = 5 AND bool_and(
  NOT has_function_privilege('authenticated', p.oid, 'EXECUTE')
  AND NOT has_function_privilege('anon', p.oid, 'EXECUTE')
  AND has_function_privilege('service_role', p.oid, 'EXECUTE')), 'billing RPC grants')
FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname LIKE 'garage_billing_%';

UPDATE garage_private.billing_settings SET billing_mode = 'test';
INSERT INTO public.garage_workspaces VALUES
 ('00000000-0000-4000-8000-000000000101','00000000-0000-4000-8000-000000000201','Synthetic GB','GB','PLN'),
 ('00000000-0000-4000-8000-000000000102','00000000-0000-4000-8000-000000000201','Synthetic DE','DE','PLN'),
 ('00000000-0000-4000-8000-000000000103','00000000-0000-4000-8000-000000000201','Synthetic PL','PL','GBP');
INSERT INTO public.garage_members VALUES
 ('00000000-0000-4000-8000-000000000101','00000000-0000-4000-8000-000000000202','mechanic');
INSERT INTO garage_private.billing_prices(stripe_price_id,plan_code,currency,billing_interval,stripe_mode)
SELECT 'price_'||plan_code||currency||billing_interval,plan_code,currency,billing_interval,'test'
FROM garage_private.billing_plan_amounts;

DO $test$
DECLARE
 owner_id constant uuid := '00000000-0000-4000-8000-000000000201';
 mechanic constant uuid := '00000000-0000-4000-8000-000000000202';
 gb constant uuid := '00000000-0000-4000-8000-000000000101';
 de constant uuid := '00000000-0000-4000-8000-000000000102';
 pl constant uuid := '00000000-0000-4000-8000-000000000103';
 attempt jsonb;
 entitlement jsonb;
BEGIN
 PERFORM set_config('request.jwt.claim.role','service_role',true);
 BEGIN
   PERFORM public.garage_billing_reserve_checkout(mechanic,gb,'starter','month','test');
   RAISE EXCEPTION 'Mechanic could reserve';
 EXCEPTION WHEN insufficient_privilege THEN
   IF SQLERRM <> 'Workshop owner required' THEN RAISE; END IF;
 END;
 attempt := public.garage_billing_reserve_checkout(owner_id,gb,'starter','month','test');
 PERFORM pg_temp.check_that(attempt->>'currency' = 'gbp' AND attempt->>'trial_days' = '7'
   AND attempt->>'amount_minor' = '3900', 'GB derives price and first trial from country');
 PERFORM pg_temp.check_that(public.garage_billing_reserve_checkout(owner_id,de,'starter','month','test')->>'currency' = 'eur', 'DE selects EUR');
 PERFORM pg_temp.check_that(public.garage_billing_reserve_checkout(owner_id,pl,'starter','month','test')->>'currency' = 'pln', 'PL selects PLN');
 PERFORM pg_temp.check_that(public.garage_billing_reserve_checkout(owner_id,gb,'starter','month','test')->>'attempt_id'
   = attempt->>'attempt_id', 'same plan reuses attempt');
 BEGIN
   PERFORM public.garage_billing_reserve_checkout(owner_id,gb,'team','month','test');
   RAISE EXCEPTION 'Different plan accepted';
 EXCEPTION WHEN raise_exception THEN
   IF SQLERRM <> 'garage_checkout_pending' THEN RAISE; END IF;
 END;
 PERFORM public.garage_billing_save_customer(gb,'test','cus_fixture');
 PERFORM pg_temp.check_that(public.garage_billing_apply_subscription_event('evt_first','created','test',gb,
   'cus_fixture','sub_fixture','price_startergbpmonth','trialing',now()+interval '7 days',now()+interval '7 days',false,now()) = 'applied','apply trial');
 PERFORM pg_temp.check_that(public.garage_billing_apply_subscription_event('evt_first','created','test',gb,
   'cus_fixture','sub_fixture','price_startergbpmonth','trialing',now()+interval '7 days',now()+interval '7 days',false,now()) = 'duplicate','duplicate event');
 PERFORM pg_temp.check_that(public.garage_billing_apply_subscription_event('evt_old','updated','test',gb,
   'cus_fixture','sub_fixture','price_startergbpmonth','past_due',null,now(),false,now()-interval '1 hour') = 'stale','stale snapshot');
 BEGIN
   PERFORM public.garage_billing_apply_subscription_event('evt_conflict','updated','test',gb,
     'cus_fixture','sub_second','price_startergbpmonth','active',null,now(),false,now());
   RAISE EXCEPTION 'Concurrent subscription accepted';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'garage_subscription_conflict' THEN RAISE; END IF;
 END;
 BEGIN
   PERFORM public.garage_billing_apply_subscription_event('evt_mismatch','updated','test',gb,
     'cus_other','sub_fixture','price_startergbpmonth','active',null,now(),false,now());
   RAISE EXCEPTION 'Wrong customer accepted';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'garage_customer_mismatch' THEN RAISE; END IF;
 END;
 PERFORM pg_temp.check_that(NOT EXISTS(SELECT FROM garage_private.billing_events WHERE event_id IN ('evt_conflict','evt_mismatch')), 'invalid events roll back');
 PERFORM set_config('request.jwt.claim.role','authenticated',true);
 PERFORM set_config('request.jwt.claim.sub',mechanic::text,true);
 entitlement := public.garage_workspace_entitlement(gb);
 PERFORM pg_temp.check_that(entitlement->>'entitled'='true' AND entitlement->>'status'='trialing','member sees trial entitlement');
 PERFORM set_config('request.jwt.claim.sub','00000000-0000-4000-8000-000000000203',true);
 BEGIN
   PERFORM public.garage_workspace_entitlement(gb);
   RAISE EXCEPTION 'Outsider could see entitlement';
 EXCEPTION WHEN insufficient_privilege THEN
   IF SQLERRM <> 'Workshop member required' THEN RAISE; END IF;
 END;
 PERFORM set_config('request.jwt.claim.role','service_role',true);
 UPDATE garage_private.billing_subscriptions SET status='active',current_period_end=now()-interval '47 hours' WHERE workspace_id=gb;
 PERFORM pg_temp.check_that(public.garage_workspace_entitlement(gb)->>'entitled'='true','two-day grace applies');
 UPDATE garage_private.billing_subscriptions SET current_period_end=now()-interval '48 hours' WHERE workspace_id=gb;
 PERFORM pg_temp.check_that(public.garage_workspace_entitlement(gb)->>'entitled'='false','grace expires at two days');
 UPDATE garage_private.billing_subscriptions SET current_period_end=now()-interval '49 hours' WHERE workspace_id=gb;
 PERFORM pg_temp.check_that(public.garage_workspace_entitlement(gb)->>'entitled'='false','active after two days has no entitlement');
 UPDATE garage_private.billing_subscriptions SET status='past_due',current_period_end=now()+interval '30 days' WHERE workspace_id=gb;
 entitlement := public.garage_workspace_entitlement(gb);
 PERFORM pg_temp.check_that(entitlement->>'entitled'='false' AND entitlement->>'payment_issue'='true','past due has no entitlement');
 UPDATE garage_private.billing_subscriptions SET status='canceled' WHERE workspace_id=gb;
 PERFORM pg_temp.check_that(public.garage_billing_reserve_checkout(owner_id,gb,'starter','month','test')->>'trial_days'='0','repeat purchase has no trial');
END $test$;

INSERT INTO public.saas_plans VALUES ('eligible','{"reminders":true}'),('ineligible','{"reminders":false}');
INSERT INTO public.company_subscriptions VALUES
 ('00000000-0000-4000-8000-000000000301','active','eligible',null),
 ('00000000-0000-4000-8000-000000000302','active','ineligible',null);
INSERT INTO auth.users
SELECT uuid, 'fixture-'||i||'@example.invalid',
 CASE WHEN i<>107 THEN now() ELSE null END,
 CASE WHEN i=108 THEN now()+interval '1 day' ELSE null END
FROM generate_series(1,109) i
CROSS JOIN LATERAL (SELECT ('10000000-0000-4000-8000-'||lpad(i::text,12,'0'))::uuid) a(uuid);
INSERT INTO public.company_members
SELECT CASE WHEN right(id::text,3)='109' THEN '00000000-0000-4000-8000-000000000302'::uuid ELSE '00000000-0000-4000-8000-000000000301'::uuid END,
 id, CASE right(id::text,3) WHEN '106' THEN 'driver' WHEN '001' THEN 'owner' WHEN '002' THEN 'admin' ELSE 'manager' END
FROM auth.users;
INSERT INTO public.fleet_notification_preferences
SELECT company_id,user_id,right(user_id::text,3)<>'105' FROM public.company_members;
INSERT INTO public.fleet_notifications(company_id,recipient_user_id)
SELECT company_id,user_id FROM public.company_members;
INSERT INTO public.user_profiles SELECT id,'pl' FROM auth.users WHERE right(id::text,3)='001';

SET LOCAL ROLE authenticated;
DO $$ BEGIN
  PERFORM public.fleetpilot_claim_email_alerts(1);
  RAISE EXCEPTION 'Authenticated could claim reminders';
EXCEPTION WHEN insufficient_privilege THEN NULL;
END $$;
RESET ROLE;
SELECT set_config('request.jwt.claim.role','service_role',true);
SELECT pg_temp.check_that(count(*)=100 AND bool_and(substring(recipient_email from '[0-9]+')::int<=104), 'reminder batch capped at 100 and all recipients eligible')
FROM public.fleetpilot_claim_email_alerts(250);
SELECT pg_temp.check_that(count(*)=4 AND bool_and(substring(recipient_email from '[0-9]+')::int<=104), 'remaining four and no repeat claims')
FROM public.fleetpilot_claim_email_alerts(250);
SELECT pg_temp.check_that(count(*)=104 AND max(email_attempts)=1,'claim state and attempts')
FROM public.fleet_notifications WHERE email_status='sending';
SELECT 'PASS: Garage Billing and Fleet reminders in disposable PostgreSQL' AS result;
ROLLBACK;
