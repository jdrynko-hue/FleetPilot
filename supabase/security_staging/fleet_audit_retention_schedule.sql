-- Install after fleet_audit_retention.sql on the intended hosted project.
BEGIN;
CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA pg_catalog;
GRANT USAGE ON SCHEMA cron TO postgres;
GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA cron TO postgres;
SELECT cron.schedule(
  'flotaryx_fleet_audit_retention_daily',
  '35 3 * * *',
  'SELECT fleet_audit_private.prune_expired();'
);
COMMIT;
