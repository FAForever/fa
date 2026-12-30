"""Runs Lua tests on the game's own modules, outside of the game.

    python tests/game/run.py                    runs every *.spec.lua in this folder
    python tests/game/run.py prefs lazyvar      runs prefs.spec.lua and lazyvar.spec.lua

It needs the interpreter of https://github.com/FAForever/lua-lang as `lua`: in the PATH, or its path in the variable LUA.
A test runs in its own process, on the stand-in for the engine in engine.lua. The files of the game itself aren't
needed: blueprints and textures that the repository doesn't have don't exist for the tests.
"""

import argparse
import concurrent.futures
import glob
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(os.path.dirname(HERE))
sys.path[:0] = [HERE, os.path.join(ROOT, "tests", "static")]

from luaparser import Assign, Function, Name  # noqa: E402
from report import annotate  # noqa: E402
from repository import Repository  # noqa: E402
from translate import translate  # noqa: E402

# An annotated class: its name, what it derives from, and the variable that has the methods
CLASS = re.compile(r"^---@class (?:moho\.)?(\w+)(?: *: *([^\n]*))?\n(?:---[^\n]*\n)*local (\w+) = \{", re.MULTILINE)
FOLDERS = ("effects/", "etc/", "lua/", "loc/", "projectiles/", "schook/", "units/")


def quote(text: str) -> str:
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def write_files(repository: Repository, folder: str) -> dict[str, str]:
    """Writes the translated Lua files to the folder. Returns where each is, by its path in lower case."""
    files = {}
    for number, path in enumerate(repository.select(".lua", *FOLDERS)):
        with open(os.path.join(ROOT, path), encoding="utf-8-sig", errors="surrogateescape", newline="") as handle:
            text = handle.read()
        target = f"{folder}/{number}.lua"
        with open(target, "w", encoding="utf-8", errors="surrogateescape", newline="") as handle:
            handle.write(translate(text))
        files["/" + path.lower()] = target
    return files


def read_engine(repository: Repository) -> tuple[dict[str, list[str]], dict[str, tuple[str, list[str]]]]:
    """The functions of the engine by context, and the base and the methods of its classes, from the annotations."""
    functions = {
        context: sorted(
            target.name
            for node in repository.source(f"engine/{context}.lua").nodes[Assign]
            for target in node.targets
            if isinstance(target, Name) and isinstance(node.values[0], Function)
        )
        for context in ("Core", "Sim", "User")
    }
    classes = {}
    for path in repository.select(".lua", "engine/"):
        text = repository.source(path).text
        for match in CLASS.finditer(text):
            base = re.search(r"moho\.(\w+)", match[2] or "")
            methods = re.findall(rf"^function {match[3]}[:.](\w+)\(", text, re.MULTILINE)
            classes[match[1]] = (base[1] if base else "", methods)
    return functions, classes


def write_index(path: str, repository: Repository, files: dict[str, str]) -> None:
    """Writes what engine.lua has to know and can't find out in Lua."""
    functions, classes = read_engine(repository)
    with open(path, "w", encoding="utf-8") as handle:
        handle.write("Files, Assets, EngineFunctions, EngineClasses = {}, {}, {}, {}\n")
        for name, file in files.items():
            handle.write(f"Files[{quote(name)}] = {quote(file)}\n")
        for name in repository.paths:  # in lower case
            if not name.endswith(".lua"):
                handle.write(f"Assets[{quote('/' + name)}] = true\n")
        for context, names in functions.items():
            handle.write(f"EngineFunctions.{context} = {{ {', '.join(map(quote, names))} }}\n")
        for name, (base, methods) in classes.items():
            handle.write(f"EngineClasses.{name} = {{ base = {quote(base)}, {', '.join(map(quote, methods))} }}\n")


def find_errors(output: str, repository: Repository) -> list[tuple[str, int, str]]:
    """The files, the lines, and the messages of the failed tests."""
    errors = []
    lines = re.sub(r"\x1b\[\d+m", "", output).splitlines()
    for number, line in enumerate(lines[:-1]):
        if line.strip().startswith("FAIL "):
            # An error that a test passes on has the line of the test in front of the line that is wrong
            places = re.findall(r"(\S+\.lua):(\d+): ", lines[number + 1])
            path = places and repository.find(places[-1][0])
            if path:
                message = lines[number + 1].split(f":{places[-1][1]}: ")[-1]
                errors.append((path, int(places[-1][1]), message))
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("specs", nargs="*", metavar="test", help="name of a test, default: all")
    arguments = parser.parse_args()
    names = arguments.specs or [
        os.path.basename(path)[: -len(".spec.lua")] for path in sorted(glob.glob(os.path.join(HERE, "*.spec.lua")))
    ]
    lua = shutil.which(os.environ.get("LUA") or "lua")
    if not lua:
        print("The interpreter `lua` is not in the PATH, and the variable LUA doesn't name it.")
        print("docs/development/tests.md explains where to get it.")
        return 2
    # A Lua that is installed on the computer can have set where its packages are, and what it runs first
    environment = {name: value for name, value in os.environ.items() if name not in ("LUA_PATH", "LUA_CPATH", "LUA_INIT")}
    failed = []
    with tempfile.TemporaryDirectory() as folder:
        folder = folder.replace("\\", "/")
        repository = Repository(ROOT)
        index = folder + "/index.lua"
        write_index(index, repository, write_files(repository, folder))

        def run(name):
            command = [lua, "tests/game/engine.lua", index, f"tests/game/{name}.spec.lua"]
            try:
                result = subprocess.run(
                    command, cwd=ROOT, env=environment, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120
                )
            except subprocess.TimeoutExpired as error:
                return False, (error.stdout or b"").decode("utf-8", "replace") + "\nstopped after 120 seconds"
            output = result.stdout.decode("utf-8", "replace").rstrip()
            # The last line is written by engine.lua, without it the interpreter died
            return result.returncode == 0 and output.endswith("tests passed"), output or "no output"

        with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
            for name, (passed, output) in zip(names, pool.map(run, names)):
                print(f"{name}: {output.splitlines()[-1] if passed else 'FAILED'}")
                if not passed:
                    failed.append(name)
                    print("\n".join("    " + line for line in output.splitlines() if "PASS" not in line))
                    if os.environ.get("GITHUB_ACTIONS") == "true":
                        for file, line, message in find_errors(output, repository) or [
                            (f"tests/game/{name}.spec.lua", 1, "The test fails, see the log.")
                        ]:
                            annotate("error", file, line, f"python tests/game/run.py {name}", message)
    print(f"{len(names)} files: " + (f"{', '.join(failed)} failed." if failed else "OK."))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
