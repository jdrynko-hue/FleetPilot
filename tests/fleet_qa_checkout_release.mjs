import { readFile } from 'node:fs/promises';
import { PGlite } from '@electric-sql/pglite';
const db = new PGlite();
const migration = new URL('../supabase/qa_hardening/20261129210442_fleet_qa_release_expired_checkout.sql', import.meta.url);
const test = new URL('./fleet_qa_checkout_release.sql', import.meta.url);
try {
  await db.exec(`
    CREATE ROLE anon;
    CREATE ROLE authenticated;
    CREATE ROLE service_role;
    CREATE SCHEMA auth;
    CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS
      $$ SELECT current_setting('request.jwt.claim.role', true) $$;
    CREATE TABLE public.companies (id uuid PRIMARY KEY);
    CREATE TABLE public.company_members (company_id uuid, user_id uuid, role text);
    CREATE TABLE public.company_subscriptions (company_id uuid, status text, stripe_subscription_id text);
    CREATE TABLE public.flotaryx_test_checkout_reservations
      (company_id uuid PRIMARY KEY, attempt_id uuid, stripe_session_id text, checkout_url text);
  `);
  await db.exec(await readFile(migration, 'utf8'));
  await db.exec(await readFile(test, 'utf8'));
  console.log('PASS: RPC grants, terminal reservation CAS, active subscription protection and stale attempt rejection');
} finally {
  await db.close();
}
