-- Flotaryx: production e-mail reminders.
-- Adds a claim RPC that serves real, opted-in recipients. The existing
-- fleetpilot_claim_test_email_alerts stays untouched and remains the default
-- path until REMINDERS_MODE=live is set on the Edge Function.
--
-- Eligibility mirrors the test claim (opt-in, staff role, active/trialing plan
-- with the "reminders" feature, <3 attempts) and additionally requires a
-- confirmed e-mail address and a non-banned account.

create or replace function public.fleetpilot_claim_email_alerts(_batch_size integer default 50)
returns table(
  notification_id uuid,
  recipient_email text,
  recipient_locale text,
  notification_kind text,
  vehicle_registration text,
  deadline_date date,
  deadline_mileage bigint,
  reminder_stage integer
)
language plpgsql
security definer
set search_path to 'public', 'auth', 'pg_temp'
as $function$
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'service role required' using errcode = '42501';
  end if;

  return query
  with selected as (
    select n.id, u.email::text as recipient_email,
           coalesce(up.locale, 'en') as recipient_locale
    from public.fleet_notifications n
    join auth.users u on u.id = n.recipient_user_id
    join public.company_members m
      on m.company_id = n.company_id and m.user_id = n.recipient_user_id
    join public.fleet_notification_preferences p
      on p.company_id = n.company_id and p.user_id = n.recipient_user_id
    join public.company_subscriptions s on s.company_id = n.company_id
    join public.saas_plans sp on sp.code = s.plan_code
    left join public.user_profiles up on up.user_id = n.recipient_user_id
    where (n.email_status in ('pending', 'failed')
           or (n.email_status = 'sending' and n.email_claimed_at < now() - interval '2 hours'))
      and n.email_attempts < 3
      and p.email_enabled
      and m.role in ('owner', 'admin', 'manager')
      and ((s.status = 'active') or (s.status = 'trialing' and s.trial_ends_at > now()))
      and coalesce((sp.features ->> 'reminders')::boolean, false)
      and u.email is not null
      and u.email_confirmed_at is not null
      and (u.banned_until is null or u.banned_until < now())
    order by n.created_at, n.id
    for update of n skip locked
    limit least(greatest(_batch_size, 1), 100)
  ), claimed as (
    update public.fleet_notifications n
    set email_status = 'sending',
        email_attempts = n.email_attempts + 1,
        email_claimed_at = now(),
        email_last_error = null
    from selected s
    where n.id = s.id
    returning n.id, n.kind, n.registration, n.due_date, n.due_mileage, n.stage
  )
  select c.id, s.recipient_email, s.recipient_locale, c.kind, c.registration,
         c.due_date, c.due_mileage, c.stage
  from claimed c join selected s on s.id = c.id;
end;
$function$;

revoke all on function public.fleetpilot_claim_email_alerts(integer) from public, anon, authenticated;
grant execute on function public.fleetpilot_claim_email_alerts(integer) to service_role;
