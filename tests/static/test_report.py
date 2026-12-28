"""Tests of the list of exceptions and of the output of the checks.

    python -m unittest discover -s tests/static
"""

import os
import subprocess
import sys
import tempfile
import unittest

from fixture import TemporaryRepository
from report import Exceptions, Finding


class ExceptionList(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = os.path.join(folder.name, "exceptions.txt")

    def read(self, text: str) -> Exceptions:
        with open(self.path, "w", encoding="utf-8", newline="") as handle:
            handle.write(text)
        return Exceptions(self.path)

    def unknown(self, exceptions: Exceptions, *findings, files=("lua/x.lua",)) -> list[tuple[str, int, str]]:
        """The findings `(file, line, subject)` of the rule `a` that the list doesn't have, with what is added to them."""
        findings = [Finding("a", file, line, subject, "") for file, line, subject in findings]
        return [(f.file, f.line, f.message) for f in exceptions.unknown(findings, {"a"}, lambda file: file in files)]

    def updated(self, exceptions: Exceptions) -> str:
        exceptions.update()
        with open(self.path, encoding="utf-8", newline="") as handle:
            return handle.read()

    def test_matches(self):
        exceptions = self.read("# comment\n\na | lua/x.lua | name  # why\na | units/X*/* | *[1].dds\n")
        known = [("lua/x.lua", 5, "name"), ("units/XA/XA.bp", 5, "/z[1].dds"), ("units/XA/XA.bp", 6, "/z[1].dds")]
        self.assertEqual(self.unknown(exceptions, *known), [])
        for other in (("lua/x.lua", 5, "name2"), ("lua/xylua", 5, "name"), ("units/XA/XA.bp", 5, "/z1.dds")):
            self.assertEqual(self.unknown(exceptions, other), [(other[0], 5, "")])
        self.assertEqual(len(exceptions.unknown([Finding("b", "lua/x.lua", 5, "name", "")], {"b"}, bool)), 1)

    def test_more_than_known(self):
        exceptions = self.read("a | lua/x.lua | one\na | lua/x.lua | two x2  # why\n")
        found = [("lua/x.lua", 1, "one"), ("lua/x.lua", 2, "two"), ("lua/x.lua", 3, "two")]
        self.assertEqual(self.unknown(exceptions, *found), [])
        self.assertEqual(
            self.unknown(exceptions, *found, ("lua/x.lua", 4, "two")),
            [("lua/x.lua", line, " 2 known, 3 found: one of these lines is new.") for line in (2, 3, 4)],
        )
        self.assertEqual(
            self.unknown(exceptions, *found, ("lua/x.lua", 5, "one")),
            [("lua/x.lua", line, " 1 known, 2 found: one of these lines is new.") for line in (1, 5)],
        )

    def test_less_than_known(self):
        exceptions = self.read("a | lua/x.lua | gone  # why\r\n# comment\r\na | lua/x.lua | three x3  # why\r\nb | c | d\r\n")
        self.assertEqual(self.unknown(exceptions, ("lua/x.lua", 1, "three")), [])
        self.assertEqual({n: str(line) for n, line in exceptions.changes.items()}, {1: "None", 3: "a | lua/x.lua | three"})
        self.assertEqual(self.updated(exceptions), "# comment\r\na | lua/x.lua | three  # why\r\nb | c | d\r\n")

    def test_moved_file(self):
        text = "a | lua/old.lua | name x2  # why\na | lua/old.lua | other\n"
        moved = [("lua/new.lua", 1, "name"), ("lua/new.lua", 2, "name")]
        exceptions = self.read(text)
        self.assertEqual(self.unknown(exceptions, *moved, files=("lua/new.lua",)), [])
        self.assertEqual(self.updated(exceptions), "a | lua/new.lua | name x2  # why\n")
        # The file is still there, or there is one more than before
        self.assertEqual(len(self.unknown(self.read(text), *moved, files=("lua/new.lua", "lua/old.lua"))), 2)
        self.assertEqual(len(self.unknown(self.read(text), *moved, ("lua/new.lua", 3, "name"), files=("lua/new.lua",))), 3)

    def test_moved_file_with_any_subject(self):
        text = "a | units/A/A_mesh.bp | *  # why\n"
        moved, other = ("units/B/A_mesh.bp", 1, "/x.dds"), ("units/B/B_mesh.bp", 1, "/x.dds")
        exceptions = self.read(text)
        self.assertEqual(self.unknown(exceptions, moved, other), [(*other[:2], "")])
        self.assertEqual(self.updated(exceptions), "a | units/B/A_mesh.bp | *  # why\n")
        exceptions = self.read(text)
        self.assertEqual(self.unknown(exceptions, other), [(*other[:2], "")])
        self.assertEqual(self.updated(exceptions), "")

    def test_moved_into_a_file_with_the_same_mistake(self):
        exceptions = self.read("a | lua/new.lua | name\na | lua/old.lua | name x2\n")
        found = [("lua/new.lua", 1, "name"), ("lua/new.lua", 2, "name")]
        for _ in range(2):  # the second time with the list that the first one wrote
            self.assertEqual(len(self.unknown(exceptions, *found, files=("lua/new.lua",))), 2)
            self.assertEqual(self.updated(exceptions), "a | lua/new.lua | name\n")
            exceptions = Exceptions(self.path)

    def test_mistake(self):
        with self.assertRaises(ValueError):
            self.read("a | b\n")


class Output(unittest.TestCase):
    def run_check(self, code: str, files: dict[str, str] | None = None, **environment: str):
        script = os.path.join(os.path.dirname(os.path.abspath(__file__)), "check.py")
        with TemporaryRepository({"lua/sim/a.lua": code} | (files or {})) as repository:
            command = [sys.executable, script, "--root", repository.root]
            variables = {**os.environ, "GITHUB_ACTIONS": "", **environment}
            return subprocess.run(command, capture_output=True, encoding="utf-8", env=variables)

    def test_passes(self):
        result = self.run_check("LOG(1)\n")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(result.stdout.rstrip().endswith("OK."), result.stdout)

    def test_fails_with_an_annotation(self):
        result = self.run_check("LOG(1)\nLOG(typo)\n", GITHUB_ACTIONS="true")
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("lua/sim/a.lua:2: [undefined-global] 'typo' is not defined.", result.stdout)
        self.assertIn("::error file=lua/sim/a.lua,line=2,title=undefined-global::'typo' is not defined.", result.stdout)
        self.assertIn("  undefined-global | lua/sim/a.lua | typo", result.stdout)

    def test_syntax_error_hides_what_follows_from_it(self):
        use = "import('/lua/module.lua').Exported()\n"
        self.assertEqual(self.run_check(use).returncode, 0)
        result = self.run_check(use, {"lua/module.lua": "function Exported(\n"})
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn("lua/module.lua:2: [syntax]", result.stdout)
        self.assertNotIn("lua/sim/a.lua", result.stdout)
        self.assertIn("1 mistake found.", result.stdout)

    def test_no_annotations_outside_of_github(self):
        self.assertNotIn("::error", self.run_check("LOG(typo)\n").stdout)


if __name__ == "__main__":
    unittest.main()
