-- Minimal schema for a disposable PostgreSQL instance. No hosted credentials.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE service_role NOLOGIN;
CREATE SCHEMA auth;
GRANT USAGE ON SCHEMA auth TO authenticated, service_role;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE
AS $$ SELECT current_setting('request.jwt.claim.role',true) $$;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE
AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
CREATE TABLE auth.users(id uuid PRIMARY KEY, email text, email_confirmed_at timestamptz, banned_until timestamptz);
CREATE TABLE public.garage_workspaces(id uuid PRIMARY KEY, owner_user_id uuid, name text, country text, currency text);
CREATE TABLE public.garage_members(workspace_id uuid, user_id uuid, role text);
CREATE TABLE public.company_members(company_id uuid, user_id uuid, role text);
CREATE TABLE public.company_subscriptions(company_id uuid, status text, plan_code text, trial_ends_at timestamptz);
CREATE TABLE public.saas_plans(code text PRIMARY KEY, features jsonb);
CREATE TABLE public.user_profiles(user_id uuid PRIMARY KEY, locale text);
CREATE TABLE public.fleet_notification_preferences(company_id uuid, user_id uuid, email_enabled boolean);
CREATE TABLE public.fleet_notifications(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), company_id uuid, recipient_user_id uuid,
  email_status text DEFAULT 'pending', email_claimed_at timestamptz, email_attempts int DEFAULT 0,
  email_last_error text, created_at timestamptz DEFAULT now(), kind text DEFAULT 'mot',
  registration text DEFAULT 'SYNTHETIC', due_date date, due_mileage bigint, stage int DEFAULT 1
);
