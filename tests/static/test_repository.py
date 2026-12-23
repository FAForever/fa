"""Tests of the access to the files of the repository.

    python -m unittest discover -s tests/static
"""

import os
import tempfile
import unittest
from unittest import mock

from fixture import TemporaryRepository
from repository import Repository, git


class Files(unittest.TestCase):
    def test_deleted_file(self):
        with TemporaryRepository({"lua/a.lua": "", "lua/b.lua": ""}) as repository:
            git(repository.root, "add", ".")
            os.remove(os.path.join(repository.root, "lua/b.lua"))
            repository = Repository(repository.root)
            self.assertEqual(repository.find("/lua/A.lua"), "lua/a.lua")
            self.assertIsNone(repository.find("/lua/b.lua"))

    def test_variables_of_a_hook(self):
        with tempfile.TemporaryDirectory() as other:
            git(other, "init", "-q")
            with open(os.path.join(other, ".git", "info", "exclude"), "w", encoding="utf-8") as handle:
                handle.write("*.lua\n")
            for variables in (
                {"GIT_DIR": other, "GIT_WORK_TREE": other},
                {"GIT_COMMON_DIR": os.path.join(other, ".git")},
            ):
                with self.subTest(variables=list(variables)), mock.patch.dict(os.environ, variables):
                    with TemporaryRepository({"lua/a.lua": ""}) as repository:
                        self.assertIn("lua/a.lua", repository.paths)

    def test_shared_globals(self):
        with TemporaryRepository({"lua/a.lua": 'rawset(_G, "A", 1)\n_G.B = 1\nrawset(_G)\n'}) as repository:
            self.assertEqual(repository.source("lua/a.lua").shared_globals, {"A", "B"})


if __name__ == "__main__":
    unittest.main()
