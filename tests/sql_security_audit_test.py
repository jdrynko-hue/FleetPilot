import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import sql_security_audit as audit


class SqlSecurityAuditTests(unittest.TestCase):
    def test_repository_has_no_unreviewed_findings(self):
        open_items = [f for f in audit.audit(audit.read_all()) if not audit.is_accepted(f)]
        self.assertEqual(open_items, [], 'new SQL security finding: fix it or add a reviewed entry to ACCEPTED')

    def test_detects_definer_without_search_path_or_revoke(self):
        sql = "create function public.leak() returns int language sql security definer as $$ select 1 $$;"
        codes = {f[1] for f in audit.audit({'x.sql': sql})}
        self.assertEqual(codes, {'definer-no-search-path', 'definer-no-revoke'})

    def test_detects_table_without_rls_but_skips_private_schema(self):
        findings = audit.audit({'x.sql': 'create table public.notes(id int); create table garage_private.keys(id int);'})
        self.assertEqual([f[2] for f in findings], ['table notes has no ENABLE ROW LEVEL SECURITY in any SQL file'])

    def test_detects_open_policy_and_anon_grant(self):
        sql = ('alter table public.t enable row level security;'
               'create policy p on public.t for select using (true);'
               'grant select on public.t to anon;')
        codes = {f[1] for f in audit.audit({'x.sql': sql})}
        self.assertEqual(codes, {'policy-always-true', 'grant-to-anon-public'})

    def test_clean_definer_function_passes(self):
        sql = ("create function public.ok() returns int language sql security definer set search_path='' as $$ select 1 $$;"
               "revoke all on function public.ok() from public;")
        self.assertEqual(audit.audit({'x.sql': sql}), [])


if __name__ == '__main__':
    unittest.main()
