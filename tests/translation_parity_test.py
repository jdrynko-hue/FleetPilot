"""Every app language must define every UI string that English defines.

Missing keys silently fall back to English at runtime (see tr() in
lib/core/localization.dart), so this guard keeps the 12 languages complete.
"""
import re
import unittest
from pathlib import Path

SOURCE = Path(__file__).resolve().parents[1] / 'lib' / 'core' / 'localization.dart'
BLOCK = re.compile(r'^  "([a-z]{2})": <String, String>\{', re.MULTILINE)
KEY = re.compile(r"""^ {4}(['"])([A-Za-z0-9_]+)\1\s*:""", re.MULTILINE)


def load():
    text = SOURCE.read_text(encoding='utf-8')
    heads = list(BLOCK.finditer(text))
    blocks = {}
    for i, match in enumerate(heads):
        end = heads[i + 1].start() if i + 1 < len(heads) else len(text)
        blocks[match.group(1)] = [key for _, key in KEY.findall(text[match.start():end])]
    return blocks


class TranslationParityTests(unittest.TestCase):
    def setUp(self):
        self.blocks = load()

    def test_twelve_languages_present(self):
        self.assertEqual(
            set(self.blocks),
            {'pl', 'en', 'de', 'sk', 'cs', 'hu', 'ro', 'es', 'fr', 'it', 'uk', 'pt'})

    def test_no_missing_or_extra_keys(self):
        reference = set(self.blocks['en'])
        for language, keys in self.blocks.items():
            with self.subTest(language=language):
                self.assertEqual(reference - set(keys), set(), 'missing')
                self.assertEqual(set(keys) - reference, set(), 'extra')

    def test_no_duplicate_keys(self):
        for language, keys in self.blocks.items():
            with self.subTest(language=language):
                self.assertEqual(len(keys), len(set(keys)))


if __name__ == '__main__':
    unittest.main()
