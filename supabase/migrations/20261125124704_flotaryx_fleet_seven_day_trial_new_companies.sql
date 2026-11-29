-- Match the Fleet trial policy verified in QA for newly created companies.
-- Hosted production stores the original trigger body with CRLF line endings.
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '45s';
DO $trial_guard$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_trigger t ON t.tgfoid=p.oid
    WHERE p.oid=to_regprocedure('public.create_company_trial_subscription()')
      AND encode(sha256(convert_to(
        replace(p.prosrc, chr(13) || chr(10), chr(10)), 'UTF8'
      )), 'hex') = '1fd997447cd42f44efbbc8750849c2fc87bdb211c0d91704bb88db325397085d'
      AND p.prosecdef AND p.proconfig=ARRAY['search_path=public']
      AND t.tgrelid='public.companies'::regclass
      AND t.tgname='companies_create_trial_subscription' AND t.tgenabled='O'
      AND t.tgtype=5 AND NOT t.tgisinternal
  ) THEN RAISE EXCEPTION 'Fleet trial trigger drift; stop for review'; END IF;
END;
$trial_guard$;

create or replace function public.create_company_trial_subscription()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.company_subscriptions (
    company_id,
    plan_code,
    status,
    trial_started_at,
    trial_ends_at
  )
  values (
    new.id,
    'trial',
    'trialing',
    now(),
    now() + interval '7 days'
  )
  on conflict (company_id) do nothing;

  return new;
end;
$$;
COMMIT;
