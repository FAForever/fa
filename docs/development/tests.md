---
layout: page
nav_order: 2
title: 02. Tests
parent: Development
permalink: development/tests
---

# Tests

Every pull request is tested on GitHub. A failing test shows its message at the line of the file in the pull request, and in the log. All of them run on your own computer too, on Windows and on Linux, without the game:

```bash
python tests/run.py
```

You need [Git](https://git-scm.com/) and [Python](https://www.python.org/) 3.10 or later. The tests that run Lua code also need the interpreter of the game's Lua version, see [below](#the-lua-interpreter). Without it, they are left out.

## What is tested

| Command | What it does |
| ------- | ------------ |
| `python tests/static/check.py` | Reads all Lua files, blueprints, and texts, and finds mistakes without running anything |
| `python tests/game/run.py` | Loads the modules of the game on a stand-in for the engine, and tests some of them, such as the lobby |
| `bash tests/run-utility-tests.sh` | Tests functions for colors, statistics, and text |
| `bash tests/run-blueprint-tests.sh` | Tests that values of units, such as the rate of fire, are values that the game can use |
| `bash tests/run-syntax-test.sh` | Checks the syntax of all files with the compiler of Lua. This is slow on Windows, the first command finds the same mistakes |

They can't tell whether a unit or a window works as it should. For that you still have to start the game.

## When the static check fails

The check prints what is wrong and how to fix it:

```
lua/ui/game/example.lua:12: [undefined-global] 'GetGameTick' doesn't exist in the user interface, which is where this file runs.
```

Some messages need more than a fix of the line:

- `undefined-global` and `undefined-method`: when the name is a function of the engine, add it to the annotations in the folder `engine`. A method that only another engine has needs a test before the call: `if object.Method then object:Method() end`.
- `missing-asset`: when the file is part of the game itself, add its name to `tests/static/game-files.txt`. If you have the game, this command does it for you:

  ```bash
  python tests/static/check.py --game "C:/Program Files (x86)/Steam/steamapps/common/Supreme Commander Forged Alliance"
  ```

If the code is right and the check is wrong, add a line to `tests/static/exceptions.txt`. The check prints the line that you need. The file also has the mistakes that were there before the check. A line stands for one finding, or for as many as the number after it says, such as `x3`. So the same mistake once more in the same file is reported, together with the ones that are known.

When you fix one of those mistakes, or move its file, this changes the list for you:

```bash
python tests/static/check.py --update
```

## When loading a module fails

`python tests/game/run.py` runs the code of a file that isn't in a function, as the game does when it loads the file. It can fail for correct code that calculates with something the stand-in for the engine doesn't have: a value of a blueprint, such as `__blueprints.ual0106.Weapon[1].MaxRadius * 2`, or the result of a function of the engine, such as `GetGameSpeed() + 1`. Move the calculation into the function that needs it, or teach `tests/game/engine.lua` the value.

## Adding tests

- A rule of the static check is a function in one of the files `tests/static/check_*.py`. Only add a rule when what it reports is practically always a mistake. Add an example of the mistake, and correct code that looks similar, to the `test_check_*.py` next to it.
- A test of a module is a file `tests/game/<name>.spec.lua`. It starts with `local Engine = StartEngine("user")` for the interface, or `"sim"` for the simulation, and then imports what it tests. `python tests/game/run.py <name>` runs only this file. The comments in `tests/game/engine.lua` describe what `Engine` can do, such as letting time pass and clicking on a control. Functions of the engine that the stand-in doesn't know do nothing. Assign your own function to the name when the test needs one.

The repository is public, so the tests can't use files of the game itself. Don't add any.

## The Lua interpreter

The game uses its own version of Lua 5.0, other versions of Lua don't work. Its source is in the repository [FAForever/lua-lang](https://github.com/FAForever/lua-lang). Build it with `make`, and make sure that `lua` is in your `PATH`, or set the variable `LUA` to the path of the program.

With [Docker](https://www.docker.com/) you don't have to build it. This command runs all tests in the container that GitHub uses. Run it in the folder of the repository:

```bash
docker run --rm -v "${PWD}:/fa" -w /fa faforever/lua:v5.0-3 sh -c "apk add bash git python3 && git config --global --add safe.directory /fa && python3 tests/run.py"
```
