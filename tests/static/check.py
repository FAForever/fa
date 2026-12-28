"""Finds mistakes in the Lua code, the blueprints, and the texts without running the game.

    python tests/static/check.py                     checks everything
    python tests/static/check.py blueprints          only runs one of: lua, blueprints, localization
    python tests/static/check.py --root <folder>     checks another checkout of the repository
    python tests/static/check.py --update            also changes the lines of exceptions.txt that aren't right any more
    python tests/static/check.py --game <folder>     updates game-files.txt from an installation of the game

It needs Python 3.10 or later and git, and nothing else. A rule belongs here when what it reports is practically always
a mistake: anything else teaches people to ignore the check. The findings that are known and not fixed are in
`exceptions.txt`. The page docs/development/tests.md explains how to add a rule.
"""

import argparse
import gc
import os
import sys

import check_blueprints
import check_localization
import check_lua
from report import Exceptions, report
from repository import Repository

CHECKS = ("lua", "blueprints", "localization")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("checks", nargs="*", metavar="check", help="lua, blueprints, or localization, default: all")
    parser.add_argument("--root", default=os.path.join(os.path.dirname(__file__), "..", ".."))
    parser.add_argument("--update", action="store_true", help="update exceptions.txt")
    parser.add_argument("--game", help="folder of Supreme Commander Forged Alliance")
    arguments = parser.parse_args()
    for name in arguments.checks:
        if name not in CHECKS:
            parser.error(f"unknown check '{name}'")

    sys.setrecursionlimit(10000)  # long expressions are deep trees
    gc.disable()  # the trees stay until the end, looking for garbage in them takes half of the time
    repository = Repository(os.path.abspath(arguments.root))
    environment = check_lua.Environment(repository)
    blueprints = check_blueprints.Blueprints(environment)
    if arguments.game:
        return check_blueprints.write_game_files(blueprints, arguments.game)

    findings, rules = [], {"syntax": "The file isn't valid Lua."}
    checks = arguments.checks or CHECKS
    if "lua" in checks:
        findings += check_lua.check(environment)
        rules |= {name: explanation for name, (explanation, _) in check_lua.RULES.items()}
    if "blueprints" in checks:
        findings += check_blueprints.check(blueprints)
        rules |= {name: explanation for name, (explanation, _) in check_blueprints.RULES.items()}
    if "localization" in checks:
        findings += check_localization.check(repository)
        rules |= check_localization.RULES
    summary = f"Checked {len(repository.sources)} files ({', '.join(checks)})"

    broken = [finding for finding in findings if finding.rule == "syntax"]
    if broken:
        # What such a file defines is unknown, so the other checks would report the files that use it
        findings, rules = broken, {"syntax": rules["syntax"]}
        summary += ", only for syntax errors because of these"
    return report(findings, rules, Exceptions(), summary, repository.find, arguments.update)


if __name__ == "__main__":
    sys.exit(main())
