-- Synthetic GoTrue owner and verified factor created by the market-security CI flow.
WITH owner_factor AS (
  SELECT account.id AS owner_id, fleet.id AS fleet_id, audit.id AS event_id,
         factor.id AS factor_id
  FROM public.companies AS fleet
  JOIN public.company_members AS member ON member.company_id = fleet.id
    AND member.role = 'owner'
  JOIN auth.users AS account ON account.id = member.user_id
  JOIN auth.mfa_factors AS factor ON factor.user_id = account.id
    AND factor.factor_type = 'totp' AND factor.status = 'verified'
  JOIN public.fleet_issue_audit AS audit ON audit.company_id = fleet.id
    AND audit.actor_user_id = account.id
    AND audit.previous_status = 'open' AND audit.current_status = 'closed'
  JOIN public.issues AS issue ON issue.id = audit.issue_id
    AND issue.company_id = fleet.id
  WHERE fleet.name = 'Disposable Fleet MFA'
    AND issue.title = 'Disposable Fleet audit status change'
    AND issue.status = 'closed'
    AND nullif(account.encrypted_password, '') IS NOT NULL
)
SELECT jsonb_build_array(owner_id, fleet_id, event_id, factor_id)
FROM owner_factor
WHERE (SELECT count(*) FROM owner_factor) = 1;
