"""Runs all tests, on Windows and on Linux:

    python tests/run.py

It needs git and Python 3.10 or later. The tests that run Lua code also need the interpreter, see
docs/development/tests.md. Without it they are left out, and the last lines say so.
"""

import os
import shutil
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def find_bash() -> str | None:
    """The bash of git on Windows: the one in the PATH can be the one of WSL, which has other paths."""
    if os.name != "nt":
        return shutil.which("bash")
    folder = subprocess.run(["git", "--exec-path"], capture_output=True, text=True, check=True).stdout.strip()
    while folder != os.path.dirname(folder):
        path = os.path.join(folder, "bin", "bash.exe")
        if os.path.exists(path):
            return path
        folder = os.path.dirname(folder)
    return None


def main() -> int:
    sys.stdout.reconfigure(encoding="utf-8")
    python = sys.executable
    tests = [
        ("Static checks", [python, "tests/static/check.py"]),
        ("Tests of the static checks", [python, "-m", "unittest", "discover", "-s", "tests/static"]),
    ]
    left_out = []
    # A Lua that is installed on the computer can have set where its packages are, and what it runs first
    environment = {name: value for name, value in os.environ.items() if name not in ("LUA_PATH", "LUA_CPATH", "LUA_INIT")}
    lua, bash = shutil.which(os.environ.get("LUA") or "lua"), find_bash()
    if lua:
        environment["LUA"] = os.path.abspath(lua)
        tests.append(("Tests of the game's modules", [python, "tests/game/run.py"]))
        if bash:
            tests.append(("Utility tests", [bash, "tests/run-utility-tests.sh"]))
            tests.append(("Blueprint tests", [bash, "tests/run-blueprint-tests.sh"]))
        else:
            left_out.append("the utility tests and the blueprint tests, bash is missing")
    else:
        left_out.append("everything that runs Lua code, the interpreter is missing (docs/development/tests.md)")

    failed = []
    for name, command in tests:
        print(f"{name} ({' '.join(command[1:])}): ", end="", flush=True)
        result = subprocess.run(command, cwd=ROOT, env=environment, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        output = result.stdout.decode("utf-8", "replace").replace("\r\n", "\n")
        if result.returncode != 0:
            failed.append(name)
            print("FAILED\n" + output)
        elif "please remove it" in output:
            print("passed\n" + output)  # exceptions that aren't needed any more
        else:
            print("passed")

    for text in left_out:
        print(f"Left out: {text}.")
    print("Failed: " + ", ".join(failed) if failed else "All tests that ran passed.")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
