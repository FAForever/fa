"""Finds mistakes in the Lua code without running the game.

    python tests/static/check.py                     checks everything
    python tests/static/check.py --root <folder>     checks another checkout of the repository

It needs Python 3.10 or later and git, and nothing else. A rule belongs here when what it reports is practically always
a mistake: anything else teaches people to ignore the check. The findings that are known and not fixed are in
`exceptions.txt`. The page docs/development/tests.md explains how to add a rule.
"""

import argparse
import gc
import os
import sys

import check_lua
from report import Exceptions, report
from repository import Repository


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", default=os.path.join(os.path.dirname(__file__), "..", ".."))
    arguments = parser.parse_args()

    sys.setrecursionlimit(10000)  # long expressions are deep trees
    gc.disable()  # the trees stay until the end, looking for garbage in them takes half of the time
    repository = Repository(os.path.abspath(arguments.root))
    environment = check_lua.Environment(repository)
    rules = {"syntax": "The file isn't valid Lua."}
    rules |= {name: explanation for name, (explanation, _) in check_lua.RULES.items()}
    summary = f"Checked {len(repository.sources)} files"
    return report(check_lua.check(environment), rules, Exceptions(), summary)


if __name__ == "__main__":
    sys.exit(main())
