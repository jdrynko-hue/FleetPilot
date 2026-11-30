"""Keeps the public trial length, the legal texts and the database in step.

Runs without a database: it reads the SQL migrations and the legal pages.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TRIAL_DAYS = 7
LANGUAGES = {'cs', 'de', 'en', 'es', 'fr', 'hu', 'it', 'pl', 'pt', 'ro', 'sk', 'uk'}
FUNCTION = re.compile(
    r'create\s+or\s+replace\s+function\s+public\.create_company_trial_subscription\(\)'
    r'.*?as\s+\$\$(?P<body>.*?)\$\$',
    re.IGNORECASE | re.DOTALL,
)


class TrialPolicyTests(unittest.TestCase):
    def test_every_legal_language_is_covered(self):
        found = {p.name for p in (ROOT / 'web' / 'legal').iterdir() if p.is_dir()}
        self.assertEqual(found, LANGUAGES)

    def test_terms_state_the_current_trial_length(self):
        for language in sorted(LANGUAGES):
            path = ROOT / 'web' / 'legal' / language / 'terms' / 'index.html'
            with self.subTest(language=language):
                match = re.search(r'<section><h2>4\..*?</section>', path.read_text(encoding='utf-8'), re.DOTALL)
                self.assertIsNotNone(match, 'section 4 (trial) not found')
                numbers = {int(n) for n in re.findall(r'\b\d+\b', match.group(0)) if n != '4'}
                self.assertIn(TRIAL_DAYS, numbers)
                self.assertNotIn(30, numbers)

    def test_latest_trial_trigger_uses_the_same_length(self):
        latest = None
        for path in sorted((ROOT / 'supabase' / 'migrations').glob('*.sql')):
            for match in FUNCTION.finditer(path.read_text(encoding='utf-8')):
                latest = (path.name, match.group('body'))
        self.assertIsNotNone(latest, 'no migration defines the trial trigger function')
        name, body = latest
        self.assertIn(f"interval '{TRIAL_DAYS} days'", body, name)
        self.assertNotIn("interval '30 days'", body, name)


if __name__ == '__main__':
    unittest.main()
