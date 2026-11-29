#!/usr/bin/env python3
"""Static review of the SQL in supabase/ for common Supabase/Postgres security gaps.

Read-only heuristics: it never touches a database. A finding is a prompt to look,
not proof of a vulnerability. Usage:  python3 tools/sql_security_audit.py [--json]
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SQL_DIRS = ('migrations', 'qa_hardening', 'garage_release', 'garage_staging')
FLAGS = re.IGNORECASE | re.DOTALL
POLICY = re.compile(r'create\s+policy\s+"?([^"\s]+)"?\s+on\s+([\w.]+)(.*?);', FLAGS)
CLIENT_ROLES = re.compile(r'\b(?:anon|public)\b', re.I)
PII_TABLES = r'(?:auth\.users|(?:public\.)?(?:drivers|company_invites|garage_invites|garage_booking_profiles|garage_booking_requests))'
PII_READ = re.compile(r'\b(?:from|join)\s+' + PII_TABLES + r'\b', re.I)

# Reviewed, intentional exceptions: (finding code, text that must appear in the message) -> reason.
ACCEPTED = {
    ('grant-to-anon-public', 'garage_booking_discover'):
        'Public workshop search: returns only opted-in (listed) workshops, 30 rows max, search_path locked.',
    ('grant-to-anon-public', 'saas_plans'):
        'Public plan catalogue shown on the pricing page.',
    ('policy-for-anon', 'saas_plans_select'):
        'Same public plan catalogue (read-only policy).',
    ('grant-to-anon-public', 'TABLE public.flotaryx_billing_prices'):
        'Read-only pricing catalogue; RLS limits API roles to current entries.',
    ('policy-for-anon', 'read_current_billing_prices'):
        'Read-only access to current prices; contains product metadata only.',
}


# RLS without a policy is intentional for tables that expose only reviewed RPCs.
RPC_ONLY_TABLES = {
    'company_invites': 'Fleet membership invitation routines',
    'flotaryx_stripe_processed_events': 'Service-role webhook ledger',
    'flotaryx_test_checkout_reservations': 'Scoped atomic Checkout routines',
    'garage_invites': 'Garage staff invitation routines',
    'garage_fleet_requests': 'Tenant-scoped RepairBridge routines',
    'garage_fleet_approvals': 'Tenant-scoped RepairBridge routines',
    'garage_fleet_connections': 'Tenant-scoped RepairBridge routines',
    'garage_fleet_events': 'Tenant-scoped RepairBridge audit routines',
    'garage_booking_requests': 'Booking routines enforce customer and workshop scope',
    'garage_booking_profiles': 'Booking routines expose only scoped profile data',
    'garage_booking_events': 'Booking routines expose only scoped history',
    'garage_booking_resources': 'Workshop resource calendar routines',
    'garage_booking_notifications': 'Workshop notification routines',
    'garage_booking_open_hours': 'Workshop opening-hours routines',
    'garage_booking_resource_audit': 'Workshop resource audit routines',
}


def is_accepted(finding):
    _, code, msg, _ = finding
    return any(code == c and needle in msg for (c, needle) in ACCEPTED)


def read_all():
    files = {}
    for d in SQL_DIRS:
        for p in sorted((ROOT / 'supabase' / d).rglob('*.sql')):
            files[str(p.relative_to(ROOT))] = re.sub(r'--[^\n]*', '', p.read_text(encoding='utf-8'))
    return files


def line_of(text, pos):
    return text.count('\n', 0, pos) + 1


def audit(files):
    findings = []
    everything = '\n'.join(files.values())
    acl_text = '\n'.join(t for t in files.values() if re.search(r'\brevoke\b', t, re.I))

    fn = re.compile(r'create\s+(?:or\s+replace\s+)?function\s+(?:public\.)?(\w+)\s*\((.*?)\)(.*?)\bas\s+\$(\w*)\$', FLAGS)
    policies = list(POLICY.finditer(everything))
    for path, text in files.items():
        for m in fn.finditer(text):
            name, header = m.group(1), m.group(3)
            where = f'{path}:{line_of(text, m.start())}'
            if not re.search(r'security\s+definer', header, re.I):
                end = text.find(f'${m.group(4)}$', m.end())
                if end != -1 and PII_READ.search(text[m.end():end]):
                    revokes = re.findall(
                        rf'\brevoke [^;]+ on function (?:public\.)?{re.escape(name)}\s*\([^;]+? from ([^;]+);',
                        everything, FLAGS,
                    )
                    grants = re.findall(
                        rf'\bgrant [^;]+ on function (?:public\.)?{re.escape(name)}\s*\([^;]+? to ([^;]+);',
                        everything, FLAGS,
                    )
                    if not any(re.search(r'\bpublic\b', roles, re.I) for roles in revokes) or any(
                        CLIENT_ROLES.search(roles) for roles in grants
                    ):
                        findings.append(('medium', 'invoker-anon-pii', f'{name}() can run as anon and reads personal-data tables', where))
                continue
            if not re.search(r'set\s+search_path', header, re.I):
                findings.append(('high', 'definer-no-search-path', f'{name}() is SECURITY DEFINER without SET search_path', where))
            if not re.search(r'\b' + re.escape(name) + r'\b', acl_text):
                findings.append(('medium', 'definer-no-revoke', f'{name}() is SECURITY DEFINER and no REVOKE/ACL statement mentions it (PUBLIC can execute by default)', where))

    # Only tables the API can reach: unqualified or public.*  (other schemas such as
    # garage_private are not exposed by PostgREST and are skipped).
    tbl = re.compile(r'create\s+table\s+(?:if\s+not\s+exists\s+)?(?:(\w+)\.)?(\w+)', FLAGS)
    for path, text in files.items():
        for m in tbl.finditer(text):
            schema, name = m.group(1), m.group(2)
            if schema not in (None, 'public'):
                continue
            rls = re.search(r'alter\s+table\s+(?:if\s+exists\s+)?(?:only\s+)?(?:public\.)?' + re.escape(name) + r'\s+enable\s+row\s+level\s+security', everything, re.I)
            where = f'{path}:{line_of(text, m.start())}'
            if not rls:
                findings.append(('high', 'table-no-rls', f'table {name} has no ENABLE ROW LEVEL SECURITY in any SQL file', where))
            elif not any(p.group(2).lower() in (name.lower(), f'public.{name.lower()}') for p in policies):
                denied_roles = re.compile(
                    rf'\brevoke\s+all\s+on\s+(?:table\s+)?[^;]*\b{re.escape(name)}\b[^;]*?\bfrom\s+([^;]+);',
                    FLAGS,
                )
                has_direct_revoke = any(
                    {'public', 'anon', 'authenticated'} <= set(re.findall(r'\w+', roles.lower()))
                    for roles in denied_roles.findall(everything)
                )
                if name not in RPC_ONLY_TABLES or not has_direct_revoke:
                    findings.append(('medium', 'rls-no-policy', f'table {name} has RLS and no client policy', where))

    for path, text in files.items():
        for m in POLICY.finditer(text):
            body = m.group(3)
            where = f'{path}:{line_of(text, m.start())}'
            if re.search(r'(using|with\s+check)\s*\(\s*true\s*\)', body, re.I):
                findings.append(('high', 'policy-always-true', f'policy {m.group(1)} on {m.group(2)} allows everything (true)', where))
            if re.search(r'\bto\s+(?:[\w,\s]*\b)?(anon|public)\b', body, re.I):
                findings.append(('medium', 'policy-for-anon', f'policy {m.group(1)} on {m.group(2)} applies to anon/public', where))
            if m.group(2).lower() == 'storage.objects':
                role = re.search(r'\bto\s+([\w, ]+)', body, re.I)
                role_names = set(re.findall(r'\w+', role.group(1).lower())) if role else set()
                restricted = bool(role_names) and role_names <= {'authenticated', 'service_role'}
                bucket = re.search(r"\bbucket_id\s*=\s*'([^']+)'", body, re.I)
                private_bucket = bucket and re.search(
                    r"insert\s+into\s+storage\.buckets\s*\(\s*id\s*,\s*name\s*,\s*public\b[^)]*\)\s*values\s*\(\s*'"
                    + re.escape(bucket.group(1)) + r"'\s*,\s*'[^']+'\s*,\s*false\b",
                    everything, FLAGS,
                )
                if not restricted or not private_bucket:
                    findings.append(('high', 'storage-policy-scope', f'policy {m.group(1)} must name a private bucket and authenticated roles', where))
        for m in re.finditer(r'grant\s+([^;]*?)\s+to\s+([^;]*);', text, FLAGS):
            roles = m.group(2).lower()
            if re.search(r'\b(anon|public)\b', roles):
                findings.append(('medium', 'grant-to-anon-public', f'GRANT {" ".join(m.group(1).split())[:60]} TO {" ".join(roles.split())[:40]}', f'{path}:{line_of(text, m.start())}'))
        for m in re.finditer(r'create\s+(?:or\s+replace\s+)?view\s+([\w.]+)(.*?)\bas\b', text, FLAGS):
            if not re.search(r'security_invoker\s*=\s*(true|on)', m.group(2), re.I):
                findings.append(('medium', 'view-not-invoker', f'view {m.group(1)} lacks security_invoker=true (runs with owner rights)', f'{path}:{line_of(text, m.start())}'))
    order = {'high': 0, 'medium': 1}
    return sorted(findings, key=lambda f: (order[f[0]], f[1], f[3]))


if __name__ == '__main__':
    result = audit(read_all())
    open_items = [f for f in result if not is_accepted(f)]
    if '--json' in sys.argv:
        print(json.dumps(open_items, ensure_ascii=False, indent=1))
    else:
        for sev, code, msg, where in open_items:
            print(f'[{sev}] {code}: {msg}  ({where})')
        print(f'\n{len(open_items)} open finding(s), {len(result) - len(open_items)} accepted, {len(read_all())} SQL files')
    sys.exit(1 if open_items else 0)
