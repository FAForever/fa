"""Tests of the localization check.

    python -m unittest discover -s tests/static
"""

import unittest

import check_localization
from check_localization import fits, placeholders
from fixture import TemporaryRepository

ENGLISH = 'name="Name"\nnumbers="%d of %d"\ntext="%s"\ngood="50% done, 50%!"\npercent="%d%% of %s"\nfloat="%.2f"\n'

# Lines of a translation: the rule that has to report the line, None when it is right
TRANSLATION = [
    ('name="Name"', None),
    ('numbers="%d von %d"', None),
    ('text="%s!"', None),
    ('good="Zu 50 % fertig, 50%!"', None),  # the English text isn't filled in
    ('percent="%d%% von %s"', None),
    ('float="%s"', None),  # a number can be shown as text
    ('only_here="%s %s"', None),
    ('numbers="%d"', "placeholders"),
    ('text="% ist da"', "placeholders"),
    ('text="%d"', "placeholders"),
    ('text="keiner"', "placeholders"),
    ('percent="%d% von %s"', "placeholders"),
    ('percent="%s von %d%%"', "placeholders"),
]

# Code: the rule that has to report it, None when it is right
CODE = [
    ('"<LOC name>"', None),
    ('"<LOC new>A text"', None),
    ('"<LOC new>" .. "A text"', None),
    ('"<LOC " .. key .. ">"', None),
    ('text == "<LOC "', None),
    ('"new"', None),
    ('"<LOC new>"', "text-without-key"),
    ('"<LOC new"', "malformed-key"),
    ('"<LOC >"', "malformed-key"),
]


class CheckLocalization(unittest.TestCase):
    def find(self, files):
        with TemporaryRepository({"loc/US/strings_db.lua": ENGLISH} | files) as repository:
            return [(f.rule, f.file, f.line) for f in check_localization.check(repository)]

    def test_translation(self):
        for line, rule in TRANSLATION:
            with self.subTest(line=line):
                found = self.find({"loc/DE/strings_db.lua": "\n" + line + "\n"})
                self.assertEqual(found, [(rule, "loc/DE/strings_db.lua", 2)] if rule else [])

    def test_translation_of_a_text_that_is_filled_in(self):
        filled_in = ['LOCF("<LOC name>")', 'string.format(LOC("<LOC name>"))', 'LOC("<LOC name>"):format()']
        others = ['LOC("<LOC name>")', 'LOC(string.format("<LOC name>"))', 'LOC(("<LOC name>"):format())']
        for text, rules in (("100", []), ("100%", ["placeholders"]), ("%d", ["placeholders"])):
            for code, expected in [(code, rules) for code in filled_in] + [(code, []) for code in others]:
                with self.subTest(text=text, code=code):
                    found = self.find({"loc/DE/strings_db.lua": f'name="{text}"\n', "lua/a.lua": f"LOG({code})"})
                    self.assertEqual([rule for rule, _, _ in found], expected)

    def test_translation_of_a_text_that_only_the_code_has(self):
        for text, rules in (("%d", []), ("none", ["placeholders"])):
            with self.subTest(text=text):
                code = 'LOG(LOCF("<LOC other>Cost: %d", 1))'
                found = self.find({"loc/DE/strings_db.lua": f'other="{text}"\n', "lua/a.lua": code})
                self.assertEqual([rule for rule, _, _ in found], rules)

    def test_translation_of_a_text_that_includes_another_one(self):
        english = ENGLISH + 'outer="{i part}"\npart="%d"\n'
        for text, rules in (("%d", []), ("{i part}", []), ("{i other} %d", []), ("none", ["placeholders"])):
            with self.subTest(text=text):
                files = {"loc/US/strings_db.lua": english, "loc/DE/strings_db.lua": f'outer="{text}"\n'}
                self.assertEqual([rule for rule, _, _ in self.find(files)], rules)

    def test_duplicates(self):
        found = self.find({"loc/DE/strings_db.lua": 'a="1"\nb="2"\na="1"\nb="3"\n'})
        self.assertEqual(found, [("duplicate-text", "loc/DE/strings_db.lua", 4)])

    def test_syntax_error(self):
        self.assertEqual(self.find({"loc/DE/strings_db.lua": 'a="1"\nb="2\n'}), [("syntax", "loc/DE/strings_db.lua", 2)])

    def test_code(self):
        for code, rule in CODE:
            with self.subTest(code=code):
                found = self.find({"lua/a.lua": f"local key, text\nlocal x = {code}\n"})
                self.assertEqual(found, [(rule, "lua/a.lua", 2)] if rule else [])

    def test_blueprint(self):
        found = self.find({"units/A/A_unit.bp": 'UnitBlueprint{\n    Description = "<LOC a_desc>",\n}\n'})
        self.assertEqual(found, [("text-without-key", "units/A/A_unit.bp", 2)])

    def test_placeholders(self):
        self.assertEqual(placeholders("%s %5.2f %-10s %% %d%%"), ["text", "number", "text", "number"])
        self.assertTrue(fits(["text"], ["number"]))
        self.assertFalse(fits(["number"], ["text"]))


if __name__ == "__main__":
    unittest.main()
