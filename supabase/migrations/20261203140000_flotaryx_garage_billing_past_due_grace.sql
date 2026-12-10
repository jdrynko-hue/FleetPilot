-- Garage Billing: 3-day grace period for past_due subscriptions (owner decision B,
-- 2026-12-03). Builds on 20261203130000 and changes nothing outside garage_private
-- and the two functions below. Enforcement stays controlled by billing_settings.
--
-- Why: after a failed renewal Stripe moves current_period_end a month forward and
-- sets past_due, so the 2-day period-end tolerance can never cover it. Grace is
-- therefore measured from the first past_due observation (past_due_since).
-- unpaid / canceled / paused never get grace. Active or trialing clears it.

alter table garage_private.billing_subscriptions
  add column if not exists past_due_since timestamptz;

create or replace function public.garage_billing_apply_subscription_event(
  p_event_id text, p_event_type text, p_mode text, p_workspace uuid, p_customer text,
  p_subscription text, p_price text, p_status text, p_trial_end timestamptz,
  p_period_end timestamptz, p_cancel_at_period_end boolean, p_observed_at timestamptz)
returns text
language plpgsql
security definer
set search_path to ''
as $function$
declare
  w public.garage_workspaces%rowtype;
  price garage_private.billing_prices%rowtype;
  existing garage_private.billing_subscriptions%rowtype;
  stored_customer text;
  inserted integer;
  since timestamptz;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'service role required' using errcode = '42501';
  end if;
  if p_mode not in ('test', 'live') then raise exception 'invalid mode' using errcode = '22023'; end if;

  insert into garage_private.billing_events (event_id, event_type, stripe_mode)
    values (p_event_id, p_event_type, p_mode) on conflict (event_id) do nothing;
  get diagnostics inserted = row_count;
  if inserted = 0 then return 'duplicate'; end if;

  select * into w from public.garage_workspaces where id = p_workspace for update;
  if not found then raise exception 'garage_workspace_unknown' using errcode = 'P0002'; end if;
  select * into price from garage_private.billing_prices
    where stripe_price_id = p_price and stripe_mode = p_mode;
  if not found or price.currency <> garage_private.billing_currency(w.country) then
    raise exception 'garage_price_mismatch' using errcode = 'P0001';
  end if;
  select stripe_customer_id into stored_customer from garage_private.billing_customers
    where workspace_id = p_workspace and stripe_mode = p_mode;
  if stored_customer is distinct from p_customer then
    raise exception 'garage_customer_mismatch' using errcode = 'P0001';
  end if;

  select * into existing from garage_private.billing_subscriptions
    where workspace_id = p_workspace and stripe_mode = p_mode for update;
  if found then
    if existing.stripe_subscription_id <> p_subscription then
      if existing.status in ('trialing', 'active', 'past_due', 'unpaid', 'incomplete', 'paused') then
        -- Two live subscriptions for one workshop needs a human. Roll back so
        -- Stripe retries and the error stays visible in the function logs.
        raise exception 'garage_subscription_conflict' using errcode = 'P0001';
      end if;
    elsif existing.last_observed_at > p_observed_at then
      return 'stale';
    end if;
    delete from garage_private.billing_subscriptions
      where workspace_id = p_workspace and stripe_mode = p_mode;
  end if;
  if p_status = 'past_due' then
    if existing.stripe_subscription_id = p_subscription and existing.status = 'past_due' then
      -- Preserve null for rows already past due when the migration ran.
      -- A later retry cannot establish when the old grace period started.
      since := existing.past_due_since;
    else
      since := p_observed_at;
    end if;
  end if;

  insert into garage_private.billing_subscriptions (workspace_id, stripe_mode, stripe_customer_id,
      stripe_subscription_id, stripe_price_id, plan_code, currency, billing_interval, status,
      trial_end, current_period_end, cancel_at_period_end, last_observed_at, past_due_since)
    values (p_workspace, p_mode, p_customer, p_subscription, p_price, price.plan_code,
      price.currency, price.billing_interval, p_status, p_trial_end, p_period_end,
      coalesce(p_cancel_at_period_end, false), p_observed_at, since);

  if p_trial_end is not null then
    insert into garage_private.billing_trial_claims (workspace_id) values (p_workspace)
      on conflict (workspace_id) do nothing;
  end if;
  if p_status in ('trialing', 'active') then
    update garage_private.billing_checkout_attempts set state = 'completed'
      where workspace_id = p_workspace and stripe_mode = p_mode and state in ('reserved', 'ready');
  end if;
  return 'applied';
end;
$function$;

create or replace function public.garage_workspace_entitlement(p_workspace uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare
  mode text := garage_private.billing_mode();
  enforced boolean;
  sub garage_private.billing_subscriptions%rowtype;
  ok boolean;
  grace boolean;
begin
  if auth.role() is distinct from 'service_role' then
    if auth.uid() is null or not (
      exists (select 1 from public.garage_workspaces w where w.id = p_workspace and w.owner_user_id = auth.uid())
      or exists (select 1 from public.garage_members m where m.workspace_id = p_workspace and m.user_id = auth.uid())) then
      raise exception 'Workshop member required' using errcode = '42501';
    end if;
  end if;
  select enforcement_enabled into enforced from garage_private.billing_settings where id = 1;
  select * into sub from garage_private.billing_subscriptions
    where workspace_id = p_workspace and stripe_mode = mode;
  -- A 2-day tolerance covers a delayed renewal webhook without granting
  -- access indefinitely if webhooks stop arriving.
  ok := found and sub.status in ('trialing', 'active')
        and sub.current_period_end is not null
        and sub.current_period_end > now() - interval '2 days';
  -- A failed renewal makes Stripe roll current_period_end forward, so the
  -- period end says nothing about how long the debt has existed. Access during
  -- past_due is limited to 3 days from the first failed payment we observed.
  grace := found and sub.status = 'past_due'
        and sub.past_due_since is not null
        and now() < sub.past_due_since + interval '72 hours';
  return jsonb_build_object('entitled', coalesce(ok, false) or coalesce(grace, false),
    'enforced', coalesce(enforced, false),
    'status', sub.status, 'plan_code', sub.plan_code, 'billing_interval', sub.billing_interval,
    'currency', sub.currency, 'trial_end', sub.trial_end,
    'current_period_end', sub.current_period_end, 'cancel_at_period_end', sub.cancel_at_period_end,
    'payment_issue', coalesce(sub.status in ('past_due', 'unpaid'), false),
    'in_grace', coalesce(grace, false),
    'grace_ends_at', case when coalesce(grace, false) then sub.past_due_since + interval '72 hours' end);
end;
$function$;

revoke all on function public.garage_billing_apply_subscription_event(text, text, text, uuid, text, text, text, text,
  timestamptz, timestamptz, boolean, timestamptz) from public, anon, authenticated;
grant execute on function public.garage_billing_apply_subscription_event(text, text, text, uuid, text, text, text, text,
  timestamptz, timestamptz, boolean, timestamptz) to service_role;
revoke all on function public.garage_workspace_entitlement(uuid) from public, anon;
grant execute on function public.garage_workspace_entitlement(uuid) to authenticated, service_role;
