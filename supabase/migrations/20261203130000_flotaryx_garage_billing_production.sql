-- Flotaryx Garage Billing: production foundation (slice 1).
--
-- Contains: approved price list, Stripe price catalog, customers, one-time
-- trial claims, checkout attempts, subscriptions, webhook event ledger,
-- service-role RPCs for the Garage Edge Functions, and a read-only
-- garage_workspace_entitlement() for the app.
--
-- Deliberately NOT contained: enforcement. No trigger or RLS policy on any
-- existing Garage table is changed, so current workshops keep working.
-- Enforcement is a separate step controlled by billing_settings.
--
-- Prices: owner-approved list of 2026-11-01, excl. VAT, one workshop location,
-- yearly = 10 x monthly. VAT is calculated by Stripe Tax.
-- The same migration serves QA (billing_mode 'test') and production ('live').

create schema if not exists garage_private;

create table garage_private.billing_plan_amounts (
  plan_code text not null check (plan_code in ('starter', 'team', 'pro')),
  currency text not null check (currency in ('gbp', 'eur', 'pln')),
  billing_interval text not null check (billing_interval in ('month', 'year')),
  amount_minor bigint not null check (amount_minor > 0),
  primary key (plan_code, currency, billing_interval)
);

insert into garage_private.billing_plan_amounts (plan_code, currency, billing_interval, amount_minor) values
  ('starter', 'gbp', 'month', 3900),  ('starter', 'gbp', 'year', 39000),
  ('starter', 'eur', 'month', 4500),  ('starter', 'eur', 'year', 45000),
  ('starter', 'pln', 'month', 9900),  ('starter', 'pln', 'year', 99000),
  ('team',    'gbp', 'month', 7900),  ('team',    'gbp', 'year', 79000),
  ('team',    'eur', 'month', 8900),  ('team',    'eur', 'year', 89000),
  ('team',    'pln', 'month', 21900), ('team',    'pln', 'year', 219000),
  ('pro',     'gbp', 'month', 13900), ('pro',     'gbp', 'year', 139000),
  ('pro',     'eur', 'month', 15900), ('pro',     'eur', 'year', 159000),
  ('pro',     'pln', 'month', 39900), ('pro',     'pln', 'year', 399000);

-- Stripe price ids are inserted by the operator once the prices exist in the
-- matching Stripe mode. The amount is NOT copied here: it always comes from
-- billing_plan_amounts and is compared with Stripe's unit_amount at runtime.
create table garage_private.billing_prices (
  stripe_price_id text primary key check (stripe_price_id ~ '^price_[A-Za-z0-9]+$'),
  plan_code text not null,
  currency text not null,
  billing_interval text not null,
  stripe_mode text not null check (stripe_mode in ('test', 'live')),
  is_current boolean not null default true,
  created_at timestamptz not null default now(),
  foreign key (plan_code, currency, billing_interval)
    references garage_private.billing_plan_amounts (plan_code, currency, billing_interval)
);
create unique index billing_one_current_price
  on garage_private.billing_prices (plan_code, currency, billing_interval, stripe_mode)
  where is_current;

create table garage_private.billing_settings (
  id smallint primary key check (id = 1),
  -- 'live' on production, 'test' on QA. Entitlement counts only this mode.
  billing_mode text not null default 'live' check (billing_mode in ('test', 'live')),
  -- Reserved for slice 2. Nothing reads this to block writes yet.
  enforcement_enabled boolean not null default false
);
insert into garage_private.billing_settings (id) values (1);

create table garage_private.billing_customers (
  workspace_id uuid not null references public.garage_workspaces (id) on delete restrict,
  stripe_mode text not null check (stripe_mode in ('test', 'live')),
  stripe_customer_id text not null unique check (stripe_customer_id ~ '^cus_[A-Za-z0-9]+$'),
  created_at timestamptz not null default now(),
  primary key (workspace_id, stripe_mode)
);

-- One trial per workshop, ever.
create table garage_private.billing_trial_claims (
  workspace_id uuid primary key references public.garage_workspaces (id) on delete restrict,
  claimed_at timestamptz not null default now()
);

create table garage_private.billing_checkout_attempts (
  id uuid primary key default gen_random_uuid(),
  workspace_id uuid not null references public.garage_workspaces (id) on delete restrict,
  actor_user_id uuid not null,
  stripe_mode text not null check (stripe_mode in ('test', 'live')),
  stripe_price_id text not null references garage_private.billing_prices (stripe_price_id),
  plan_code text not null,
  currency text not null,
  billing_interval text not null,
  trial_days integer not null check (trial_days in (0, 7)),
  state text not null check (state in ('reserved', 'ready', 'completed', 'expired')),
  session_id text,
  checkout_url text,
  expires_at timestamptz not null,
  created_at timestamptz not null default now()
);
create unique index billing_one_open_attempt
  on garage_private.billing_checkout_attempts (workspace_id, stripe_mode)
  where state in ('reserved', 'ready');

create table garage_private.billing_subscriptions (
  workspace_id uuid not null references public.garage_workspaces (id) on delete restrict,
  stripe_mode text not null check (stripe_mode in ('test', 'live')),
  stripe_customer_id text not null,
  stripe_subscription_id text not null unique check (stripe_subscription_id ~ '^sub_[A-Za-z0-9]+$'),
  stripe_price_id text not null references garage_private.billing_prices (stripe_price_id),
  plan_code text not null,
  currency text not null,
  billing_interval text not null,
  status text not null check (status in ('trialing', 'active', 'past_due', 'canceled', 'unpaid',
    'incomplete', 'incomplete_expired', 'paused')),
  trial_end timestamptz,
  current_period_end timestamptz,
  cancel_at_period_end boolean not null default false,
  last_observed_at timestamptz not null,
  updated_at timestamptz not null default now(),
  primary key (workspace_id, stripe_mode)
);

create table garage_private.billing_events (
  event_id text primary key check (event_id ~ '^evt_[A-Za-z0-9]+$'),
  event_type text not null,
  stripe_mode text not null check (stripe_mode in ('test', 'live')),
  received_at timestamptz not null default now()
);

-- Internal tables: RLS on, no policies, no client privileges. Only the
-- SECURITY DEFINER functions below touch them.
do $$
declare t text;
begin
  foreach t in array array['billing_plan_amounts', 'billing_prices', 'billing_settings',
    'billing_customers', 'billing_trial_claims', 'billing_checkout_attempts',
    'billing_subscriptions', 'billing_events'] loop
    execute format('alter table garage_private.%I enable row level security', t);
    execute format('revoke all on garage_private.%I from public, anon, authenticated', t);
  end loop;
end $$;

-- Billing currency follows the workshop's COUNTRY (same rule as Fleet), never the
-- free-text garage_workspaces.currency: an authenticated user may insert any
-- currency, and PLN prices are lower than GBP ones.
create or replace function garage_private.billing_currency(p_country text)
returns text
language sql
immutable
set search_path to ''
as $$
  select case upper(coalesce(p_country, ''))
    when 'GB' then 'gbp'
    when 'PL' then 'pln'
    when 'AT' then 'eur' when 'BE' then 'eur' when 'BG' then 'eur' when 'HR' then 'eur'
    when 'CY' then 'eur' when 'EE' then 'eur' when 'FI' then 'eur' when 'FR' then 'eur'
    when 'DE' then 'eur' when 'GR' then 'eur' when 'IE' then 'eur' when 'IT' then 'eur'
    when 'LV' then 'eur' when 'LT' then 'eur' when 'LU' then 'eur' when 'MT' then 'eur'
    when 'NL' then 'eur' when 'PT' then 'eur' when 'SK' then 'eur' when 'SI' then 'eur'
    when 'ES' then 'eur'
    else null end;
$$;
revoke all on function garage_private.billing_currency(text) from public, anon, authenticated;

create or replace function garage_private.billing_is_owner(p_actor uuid, p_workspace uuid)
returns boolean
language sql
stable
security definer
set search_path to ''
as $$
  select p_actor is not null and (
    exists (select 1 from public.garage_workspaces w
            where w.id = p_workspace and w.owner_user_id = p_actor)
    or exists (select 1 from public.garage_members m
               where m.workspace_id = p_workspace and m.user_id = p_actor and m.role = 'owner'));
$$;
revoke all on function garage_private.billing_is_owner(uuid, uuid) from public, anon, authenticated;

create or replace function garage_private.billing_mode()
returns text
language sql
stable
security definer
set search_path to ''
as $$ select billing_mode from garage_private.billing_settings where id = 1; $$;
revoke all on function garage_private.billing_mode() from public, anon, authenticated;

-- Owner-only context for Checkout and Customer Portal.
create or replace function public.garage_billing_context(p_actor uuid, p_workspace uuid, p_mode text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  w public.garage_workspaces%rowtype;
  cust text;
  sub garage_private.billing_subscriptions%rowtype;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'service role required' using errcode = '42501';
  end if;
  if p_mode not in ('test', 'live') then
    raise exception 'invalid mode' using errcode = '22023';
  end if;
  select * into w from public.garage_workspaces where id = p_workspace;
  if not found then raise exception 'Workshop not found' using errcode = 'P0002'; end if;
  if not garage_private.billing_is_owner(p_actor, p_workspace) then
    raise exception 'Workshop owner required' using errcode = '42501';
  end if;
  if garage_private.billing_currency(w.country) is null then
    raise exception 'garage_currency_unavailable' using errcode = 'P0001';
  end if;
  select stripe_customer_id into cust from garage_private.billing_customers
    where workspace_id = p_workspace and stripe_mode = p_mode;
  select * into sub from garage_private.billing_subscriptions
    where workspace_id = p_workspace and stripe_mode = p_mode;
  return jsonb_build_object(
    'workspace_id', w.id, 'workspace_name', w.name, 'country', w.country,
    'currency', garage_private.billing_currency(w.country), 'customer_id', cust,
    'subscription_status', sub.status,
    'trial_used', exists (select 1 from garage_private.billing_trial_claims c where c.workspace_id = p_workspace));
end;
$function$;

-- Atomically reserves (or re-uses) the single open Checkout attempt.
create or replace function public.garage_billing_reserve_checkout(
  p_actor uuid, p_workspace uuid, p_plan text, p_interval text, p_mode text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  w public.garage_workspaces%rowtype;
  cur text;
  price garage_private.billing_prices%rowtype;
  amount bigint;
  att garage_private.billing_checkout_attempts%rowtype;
  trial integer;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'service role required' using errcode = '42501';
  end if;
  if p_mode not in ('test', 'live') or p_plan not in ('starter', 'team', 'pro')
     or p_interval not in ('month', 'year') then
    raise exception 'invalid input' using errcode = '22023';
  end if;
  -- Serialise concurrent purchases for this workshop.
  select * into w from public.garage_workspaces where id = p_workspace for update;
  if not found then raise exception 'Workshop not found' using errcode = 'P0002'; end if;
  if not garage_private.billing_is_owner(p_actor, p_workspace) then
    raise exception 'Workshop owner required' using errcode = '42501';
  end if;
  cur := garage_private.billing_currency(w.country);
  if cur is null then
    raise exception 'garage_currency_unavailable' using errcode = 'P0001';
  end if;
  if exists (select 1 from garage_private.billing_subscriptions s
             where s.workspace_id = p_workspace and s.stripe_mode = p_mode
               and s.status in ('trialing', 'active', 'past_due', 'unpaid', 'incomplete', 'paused')) then
    raise exception 'garage_subscription_exists' using errcode = 'P0001';
  end if;

  select * into price from garage_private.billing_prices
    where plan_code = p_plan and currency = cur and billing_interval = p_interval
      and stripe_mode = p_mode and is_current;
  if not found then raise exception 'garage_price_unavailable' using errcode = 'P0001'; end if;
  select amount_minor into amount from garage_private.billing_plan_amounts
    where plan_code = p_plan and currency = cur and billing_interval = p_interval;

  select * into att from garage_private.billing_checkout_attempts
    where workspace_id = p_workspace and stripe_mode = p_mode and state in ('reserved', 'ready');
  if found then
    if att.expires_at <= now() then
      update garage_private.billing_checkout_attempts set state = 'expired' where id = att.id;
    elsif att.stripe_price_id = price.stripe_price_id and (
        att.state = 'ready' or att.expires_at > now() + interval '35 minutes') then
      -- Same plan: hand back the existing attempt (and session, if created).
      return jsonb_build_object('attempt_id', att.id, 'state', att.state,
        'session_id', att.session_id, 'checkout_url', att.checkout_url,
        'expires_at', extract(epoch from att.expires_at)::bigint,
        'price_id', att.stripe_price_id, 'currency', cur, 'amount_minor', amount,
        'trial_days', att.trial_days);
    else
      -- A different plan, or an unfinished attempt too close to expiry. A
      -- second open session could end in two subscriptions, so wait.
      raise exception 'garage_checkout_pending' using errcode = 'P0001';
    end if;
  end if;

  trial := case when exists (select 1 from garage_private.billing_trial_claims c
                             where c.workspace_id = p_workspace) then 0 else 7 end;
  insert into garage_private.billing_checkout_attempts (workspace_id, actor_user_id, stripe_mode,
      stripe_price_id, plan_code, currency, billing_interval, trial_days, state, expires_at)
    values (p_workspace, p_actor, p_mode, price.stripe_price_id, p_plan, cur, p_interval, trial,
      'reserved', now() + interval '90 minutes')
    returning * into att;
  return jsonb_build_object('attempt_id', att.id, 'state', att.state, 'session_id', null,
    'checkout_url', null, 'expires_at', extract(epoch from att.expires_at)::bigint,
    'price_id', att.stripe_price_id, 'currency', cur, 'amount_minor', amount,
    'trial_days', att.trial_days);
end;
$function$;

create or replace function public.garage_billing_save_customer(p_workspace uuid, p_mode text, p_customer text)
returns text
language plpgsql
security definer
set search_path to ''
as $function$
declare stored text;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'service role required' using errcode = '42501';
  end if;
  insert into garage_private.billing_customers (workspace_id, stripe_mode, stripe_customer_id)
    values (p_workspace, p_mode, p_customer)
    on conflict (workspace_id, stripe_mode) do nothing;
  select stripe_customer_id into stored from garage_private.billing_customers
    where workspace_id = p_workspace and stripe_mode = p_mode;
  return stored;
end;
$function$;

create or replace function public.garage_billing_save_checkout(p_attempt uuid, p_session text, p_url text)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
declare changed integer;
begin
  if auth.role() is distinct from 'service_role' then
    raise exception 'service role required' using errcode = '42501';
  end if;
  update garage_private.billing_checkout_attempts
     set state = 'ready', session_id = p_session, checkout_url = p_url
   where id = p_attempt and state in ('reserved', 'ready')
     and (session_id is null or session_id = p_session);
  get diagnostics changed = row_count;
  return changed = 1;
end;
$function$;

-- Applies one verified Stripe subscription snapshot. Idempotent per event id.
-- p_observed_at is when the Edge Function read the subscription from Stripe;
-- an older snapshot never overwrites a newer one.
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

  insert into garage_private.billing_subscriptions (workspace_id, stripe_mode, stripe_customer_id,
      stripe_subscription_id, stripe_price_id, plan_code, currency, billing_interval, status,
      trial_end, current_period_end, cancel_at_period_end, last_observed_at)
    values (p_workspace, p_mode, p_customer, p_subscription, p_price, price.plan_code,
      price.currency, price.billing_interval, p_status, p_trial_end, p_period_end,
      coalesce(p_cancel_at_period_end, false), p_observed_at);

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

-- Read-only answer for the app (any member) and for Edge Functions.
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
  return jsonb_build_object('entitled', coalesce(ok, false), 'enforced', coalesce(enforced, false),
    'status', sub.status, 'plan_code', sub.plan_code, 'billing_interval', sub.billing_interval,
    'currency', sub.currency, 'trial_end', sub.trial_end,
    'current_period_end', sub.current_period_end, 'cancel_at_period_end', sub.cancel_at_period_end,
    'payment_issue', coalesce(sub.status in ('past_due', 'unpaid'), false));
end;
$function$;

revoke all on function public.garage_billing_context(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.garage_billing_reserve_checkout(uuid, uuid, text, text, text) from public, anon, authenticated;
revoke all on function public.garage_billing_save_customer(uuid, text, text) from public, anon, authenticated;
revoke all on function public.garage_billing_save_checkout(uuid, text, text) from public, anon, authenticated;
revoke all on function public.garage_billing_apply_subscription_event(text, text, text, uuid, text, text, text, text,
  timestamptz, timestamptz, boolean, timestamptz) from public, anon, authenticated;
revoke all on function public.garage_workspace_entitlement(uuid) from public, anon;

grant execute on function public.garage_billing_context(uuid, uuid, text) to service_role;
grant execute on function public.garage_billing_reserve_checkout(uuid, uuid, text, text, text) to service_role;
grant execute on function public.garage_billing_save_customer(uuid, text, text) to service_role;
grant execute on function public.garage_billing_save_checkout(uuid, text, text) to service_role;
grant execute on function public.garage_billing_apply_subscription_event(text, text, text, uuid, text, text, text, text,
  timestamptz, timestamptz, boolean, timestamptz) to service_role;
grant execute on function public.garage_workspace_entitlement(uuid) to authenticated, service_role;
