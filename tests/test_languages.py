import ast
import string
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from test_launcher import module as u, source


class Languages(unittest.TestCase):
    def setUp(self):
        self.addCleanup(setattr, u, 'LANG', u.LANG)

    def test_windows_variants_and_fallback_order(self):
        for tags, expected in [(['fr-BE'], 'fr'), (['en-GB'], 'en'), (['es-MX'], 'es'),
                               (['de-AT'], 'de'), (['it-IT','fr-CA'], 'fr'), (['ja-JP'], 'en'), ([], 'en')]:
            with self.subTest(tags=tags):
                self.assertEqual(u.select_language(tags), expected)

    def test_auto_and_explicit_precedence(self):
        with patch.object(u, 'windows_languages', return_value=['de-DE']), patch.dict(u.os.environ, {'WOW_FOREVER_LANG':'es'}):
            for args, expected in [([], 'es'), (['--lang=fr'], 'fr'), (['--lang','auto'], 'de')]:
                u.configure_language(args)
                self.assertEqual(u.LANG, expected)

    def test_catalogue_fields_and_referenced_messages(self):
        tree = ast.parse(source)
        keys = {call.args[0].value for call in ast.walk(tree) if isinstance(call, ast.Call)
                and isinstance(call.func, ast.Name) and call.func.id=='tr' and call.args
                and isinstance(call.args[0], ast.Constant)}
        self.assertFalse(keys - u.MESSAGES.keys())
        for key,texts in u.MESSAGES.items():
            with self.subTest(key=key):
                self.assertEqual(len(texts), len(u.LANGS))
                fmt=string.Formatter()
                shapes=[sorted(name for _,name,_,_ in fmt.parse(t) if name is not None) for t in texts]
                self.assertTrue(all(t.strip() for t in texts))
                self.assertTrue(all(fields==shapes[0] for fields in shapes))

    def test_translated_validation_errors(self):
        for code in u.LANGS:
            u.LANG=code
            with self.assertRaises(ValueError) as caught: u.valid_source('other','demo')
            self.assertEqual(str(caught.exception), u.tr('bad_source'))

    def test_large_unrelated_headers_are_ignored_without_losing_metadata(self):
        manifest=('## X-Quest-1: '+'x'*200000+'\n## Author: Test\n## X-Source: https://github.com/Test/Managed\n'
                  '## Version: 2.1\n## Interface-Forever: 16001\n## RequiredDeps: Other\n')
        v,compatible,fields=u.read_manifest(manifest,16001)
        self.assertTrue(compatible)
        self.assertEqual(v,'2.1')
        self.assertEqual(u.prop(fields,'RequiredDeps'),['Other'])
        self.assertEqual(u.declared(fields),[('github','test/managed')])
        self.assertLess(len(fields),200)
