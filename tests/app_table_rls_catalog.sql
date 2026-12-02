-- Read-only catalog check for the application schemas after migration replay.
-- Empty result means every application table has row-level security enabled.
SELECT format('%I.%I', schema.nspname, relation.relname) AS table_without_rls
FROM pg_catalog.pg_class AS relation
JOIN pg_catalog.pg_namespace AS schema ON schema.oid = relation.relnamespace
WHERE schema.nspname IN ('public', 'fleet_audit_private', 'garage_private', 'market_private', 'qa_review_private')
  AND relation.relkind IN ('r', 'p')
  AND NOT relation.relrowsecurity
ORDER BY schema.nspname, relation.relname;
