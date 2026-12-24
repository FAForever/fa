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
    def read(self, text: str) -> Exceptions:
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "exceptions.txt")
            with open(path, "w", encoding="utf-8") as handle:
                handle.write(text)
            return Exceptions(path)

    def test_matches(self):
        exceptions = self.read("# comment\n\na | lua/x.lua | name  # why\na | units/X*/* | *[1].dds\nb | c | d\n")
        self.assertIn(Finding("a", "lua/x.lua", 5, "name", ""), exceptions)
        self.assertIn(Finding("a", "units/XA/XA.bp", 5, "/z[1].dds", ""), exceptions)
        for other in (("b", "lua/x.lua", "name"), ("a", "lua/x.lua", "name2"), ("a", "lua/xylua", "name"),
                      ("a", "units/XA/XA.bp", "/z1.dds")):  # fmt: skip
            self.assertNotIn(Finding(other[0], other[1], 5, other[2], ""), exceptions)
        self.assertEqual(exceptions.unused({"a", "b"}), {5: "b | c | d"})
        self.assertEqual(exceptions.unused({"a"}), {})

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
