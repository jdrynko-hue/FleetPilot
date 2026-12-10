-- Garage Billing: past_due grace period (migration 20261203140000).
-- Run on an isolated Postgres AFTER both Garage Billing migrations, with the
-- auth helpers and workshop tables from garage_billing_reminders_fixture.sql.
-- Everything runs in one transaction and ends in ROLLBACK.
begin;
do $test$
declare
  ws uuid := gen_random_uuid();
  member uuid := gen_random_uuid();
  stranger uuid := gen_random_uuid();
  n integer := 0;
  r jsonb;
  since timestamptz;
  res text;
begin
  perform set_config('request.jwt.claim.role', 'service_role', true);
  update garage_private.billing_settings set billing_mode = 'test' where id = 1;
  insert into public.garage_workspaces (id, owner_user_id, name, country, currency) values (ws, member, 'Grace test', 'PL', 'PLN');
  insert into public.garage_members (workspace_id, user_id, role) values (ws, member, 'owner');
  insert into garage_private.billing_prices (stripe_price_id, plan_code, currency, billing_interval, stripe_mode)
    values ('price_grace1', 'starter', 'pln', 'month', 'test');
  insert into garage_private.billing_customers (workspace_id, stripe_mode, stripe_customer_id)
    values (ws, 'test', 'cus_grace1');

  -- 0. No subscription: not entitled, no grace.
  perform set_config('request.jwt.claim.sub', member::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  r := public.garage_workspace_entitlement(ws);
  assert r->>'entitled' = 'false' and r->>'in_grace' = 'false', 'no subscription: ' || r;
  perform set_config('request.jwt.claim.role', 'service_role', true);

  -- 1. active, paid period, period end 47 h ago (webhook delay tolerance) -> still entitled.
  res := public.garage_billing_apply_subscription_event('evt_g01', 'customer.subscription.updated', 'test', ws,
    'cus_grace1', 'sub_grace1', 'price_grace1', 'active', null, now() - interval '47 hours', false, now() - interval '100 hours');
  assert res = 'applied', res;
  assert (public.garage_workspace_entitlement(ws)->>'entitled')::boolean, 'active within 2 days';
  res := public.garage_billing_apply_subscription_event('evt_g02', 'customer.subscription.updated', 'test', ws,
    'cus_grace1', 'sub_grace1', 'price_grace1', 'active', null, now() - interval '49 hours', false, now() - interval '99 hours');
  assert not (public.garage_workspace_entitlement(ws)->>'entitled')::boolean, 'active, stale period end > 2 days';
  assert (select past_due_since from garage_private.billing_subscriptions where workspace_id = ws) is null;

  -- 2. First failed renewal 0 h ago: Stripe has already rolled the period end a month ahead.
  res := public.garage_billing_apply_subscription_event('evt_g03', 'customer.subscription.updated', 'test', ws,
    'cus_grace1', 'sub_grace1', 'price_grace1', 'past_due', null, now() + interval '30 days', false, now());
  assert res = 'applied', res;
  r := public.garage_workspace_entitlement(ws);
  assert (r->>'entitled')::boolean and (r->>'in_grace')::boolean and (r->>'payment_issue')::boolean, 'grace at 0h: ' || r;
  assert r->>'grace_ends_at' is not null, 'grace end is reported';

  -- 3. Boundaries, by moving the stored clock instead of sleeping.
  update garage_private.billing_subscriptions set past_due_since = now() - interval '71 hours 59 minutes' where workspace_id = ws;
  assert (public.garage_workspace_entitlement(ws)->>'entitled')::boolean, 'still in grace at 71h59m';
  update garage_private.billing_subscriptions set past_due_since = now() - interval '72 hours' where workspace_id = ws;
  r := public.garage_workspace_entitlement(ws);
  assert r @> '{"entitled": false, "in_grace": false, "payment_issue": true}'::jsonb,
    'no grace at exactly 72h: ' || r;
  update garage_private.billing_subscriptions set past_due_since = now() - interval '72 hours 1 minute' where workspace_id = ws;
  r := public.garage_workspace_entitlement(ws);
  assert not (r->>'entitled')::boolean and not (r->>'in_grace')::boolean and (r->>'payment_issue')::boolean,
    'grace over at 72h01m: ' || r;

  -- 4. A repeated past_due event must not restart the clock.
  update garage_private.billing_subscriptions set past_due_since = now() - interval '60 hours' where workspace_id = ws;
  since := (select past_due_since from garage_private.billing_subscriptions where workspace_id = ws);
  res := public.garage_billing_apply_subscription_event('evt_g04', 'invoice.payment_failed', 'test', ws,
    'cus_grace1', 'sub_grace1', 'price_grace1', 'past_due', null, now() + interval '30 days', false, now() + interval '1 second');
  assert res = 'applied', res;
  assert (select past_due_since from garage_private.billing_subscriptions where workspace_id = ws) = since,
    'repeated past_due keeps the original start';
  assert (public.garage_workspace_entitlement(ws)->>'entitled')::boolean, 'still in grace at 60h';

  -- 5. Duplicate and stale events do not touch the clock.
  assert public.garage_billing_apply_subscription_event('evt_g04', 'invoice.payment_failed', 'test', ws,
    'cus_grace1', 'sub_grace1', 'price_grace1', 'past_due', null, now(), false, now()) = 'duplicate';
  assert public.garage_billing_apply_subscription_event('evt_g05', 'customer.subscription.updated', 'test', ws,
    'cus_grace1', 'sub_grace1', 'price_grace1', 'active', null, now(), false, now() - interval '5 days') = 'stale';
  assert (select past_due_since from garage_private.billing_subscriptions where workspace_id = ws) = since;

  -- 6. Recovery clears the clock; a later failure starts a fresh one.
  res := public.garage_billing_apply_subscription_event('evt_g06', 'customer.subscription.updated', 'test', ws,
    'cus_grace1', 'sub_grace1', 'price_grace1', 'active', null, now() + interval '30 days', false, now() + interval '2 seconds');
  assert (select past_due_since from garage_private.billing_subscriptions where workspace_id = ws) is null, 'cleared on active';
  assert (public.garage_workspace_entitlement(ws)->>'entitled')::boolean;
  res := public.garage_billing_apply_subscription_event('evt_g07', 'customer.subscription.updated', 'test', ws,
    'cus_grace1', 'sub_grace1', 'price_grace1', 'past_due', null, now() + interval '60 days', false, now() + interval '3 seconds');
  assert (select past_due_since from garage_private.billing_subscriptions where workspace_id = ws) = now() + interval '3 seconds',
    'fresh clock after recovery starts at the new failure, not the old one';
  assert (public.garage_workspace_entitlement(ws)->>'in_grace')::boolean, 'new grace window is open';

  res := public.garage_billing_apply_subscription_event('evt_g08', 'customer.subscription.updated', 'test', ws,
    'cus_grace1', 'sub_grace1', 'price_grace1', 'trialing', null, now() + interval '60 days', false, now() + interval '4 seconds');
  assert res = 'applied', res;
  assert (select past_due_since from garage_private.billing_subscriptions where workspace_id = ws) is null, 'cleared on trialing';
  assert (public.garage_workspace_entitlement(ws)->>'entitled')::boolean, 'trialing access restored';

  -- A row carried over from the previous migration has no known start date.
  update garage_private.billing_subscriptions set status = 'past_due' where workspace_id = ws;
  res := public.garage_billing_apply_subscription_event('evt_g09', 'customer.subscription.updated', 'test', ws,
    'cus_grace1', 'sub_grace1', 'price_grace1', 'past_due', null, now() + interval '60 days', false, now() + interval '5 seconds');
  assert res = 'applied', res;
  assert (select past_due_since from garage_private.billing_subscriptions where workspace_id = ws) is null, 'legacy past_due retry does not grant new grace';
  r := public.garage_workspace_entitlement(ws);
  assert r @> '{"entitled": false, "in_grace": false, "payment_issue": true}'::jsonb,
    'legacy past_due stays restricted: ' || r;

  -- 7. unpaid, paused and canceled never get grace, even right after past_due.
  foreach res in array array['unpaid', 'paused', 'canceled'] loop
    perform public.garage_billing_apply_subscription_event('evt_g1' || n::text, 'customer.subscription.updated', 'test', ws,
      'cus_grace1', 'sub_grace1', 'price_grace1', res, null, now() + interval '30 days', false, now() + (10 + n) * interval '1 second');
    r := public.garage_workspace_entitlement(ws);
    assert not (r->>'entitled')::boolean and not (r->>'in_grace')::boolean, res || ' has no grace: ' || r;
    assert (select past_due_since from garage_private.billing_subscriptions where workspace_id = ws) is null, res || ' clears clock';
    n := n + 1;
  end loop;

  -- 8. Access control is unchanged.
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', stranger::text, true);
  begin
    perform public.garage_workspace_entitlement(ws);
    assert false, 'stranger must be refused';
  exception when insufficient_privilege then null; end;
  assert not has_function_privilege('authenticated',
    'public.garage_billing_apply_subscription_event(text,text,text,uuid,text,text,text,text,timestamptz,timestamptz,boolean,timestamptz)', 'execute');
  assert not has_function_privilege('anon', 'public.garage_workspace_entitlement(uuid)', 'execute');
  assert has_function_privilege('authenticated', 'public.garage_workspace_entitlement(uuid)', 'execute');
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  begin
    perform public.garage_billing_apply_subscription_event('evt_gx', 'x', 'test', ws, 'cus_grace1', 'sub_grace1',
      'price_grace1', 'past_due', null, now(), false, now());
    assert false, 'non-service caller must be refused';
  exception when insufficient_privilege then null; end;
end
$test$;
rollback;
select 'garage billing grace: OK' as result;
