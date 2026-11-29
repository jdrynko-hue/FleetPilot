"""Verify that pull-request workflows avoid administrative credentials."""
import re
import unittest
from pathlib import Path

import yaml

WORKFLOWS = Path(__file__).resolve().parents[1] / '.github' / 'workflows'
ADMIN_SECRET = re.compile(
    r"""\bsecrets\s*(?:\.\s*|\[\s*['"])(?:SUPABASE_ACCESS_TOKEN|[A-Z0-9_]*SERVICE_ROLE[A-Z0-9_]*|STRIPE_[A-Z0-9_]*)\b""",
    re.IGNORECASE,
)
ALL_SECRETS = re.compile(r'\btoJSON\(\s*secrets\s*\)|\bsecrets\s*\[\s*[^\s\'"]', re.IGNORECASE)


def events(workflow):
    value = workflow['on']
    if isinstance(value, str):
        return {value}
    return set(value)


class WorkflowSecretsTests(unittest.TestCase):
    def test_pull_requests_have_no_administrative_secrets(self):
        for path in sorted(WORKFLOWS.glob('*.y*ml')):
            with self.subTest(workflow=path.name):
                source = path.read_text()
                workflow = yaml.load(source, Loader=yaml.BaseLoader)
                if not events(workflow) & {'pull_request', 'pull_request_target'}:
                    continue
                self.assertNotRegex(source, ADMIN_SECRET)
                self.assertNotRegex(source, ALL_SECRETS)
                self.assertNotRegex(source, r'(?m)^\s*secrets:\s*inherit\b')

    def test_supabase_management_workflows_are_manual(self):
        for path in sorted(WORKFLOWS.glob('*.y*ml')):
            source = path.read_text()
            if not re.search(r"""\bsecrets\s*(?:\.\s*|\[\s*['"])\s*SUPABASE_ACCESS_TOKEN\b""", source):
                continue
            with self.subTest(workflow=path.name):
                workflow = yaml.load(source, Loader=yaml.BaseLoader)
                self.assertEqual(events(workflow), {'workflow_dispatch'})

    def test_live_stripe_workflows_are_manual_only(self):
        workflows = sorted(WORKFLOWS.glob('*live*.y*ml'))
        self.assertTrue(workflows, 'Expected to validate the existing Live workflows')
        for path in workflows:
            with self.subTest(workflow=path.name):
                workflow = yaml.load(path.read_text(), Loader=yaml.BaseLoader)
                self.assertEqual(events(workflow), {'workflow_dispatch'})


if __name__ == '__main__':
    unittest.main()
