"""The files of the repository, as the checks see them.

The list of files comes from git, so that it is complete when the workflow checks out only the text files.
"""

import functools
import os
import subprocess
from collections import defaultdict

import luaparser
from luaparser import Assign, Call, Index, Name, String

# Folders with Lua files that the game doesn't run
NOT_GAME = (".", "engine/", "lua-ls-addon/", "setup/", "testmaps/", "tests/", "wiki/")
# Files of the initialisation context (see docs/development-start-here/lua-contexts.md) and tools outside of the game
OUTSIDE = ("init", "SupComDataPath.lua", "lua/tests/", "lua/web/", "lua/benchmarks/")


def constant(node):
    """The value of a string literal, None for anything else."""
    return node.value if isinstance(node, String) else None

# The variables that select the repository, git sets them for a hook
GIT_LOCATION = ("GIT_DIR", "GIT_COMMON_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE")


class SourceFile:
    """A Lua or blueprint file. `error` is the LuaSyntaxError when it can't be parsed, `tree` is None then."""

    def __init__(self, root: str, path: str):
        self.path = path
        with open(os.path.join(root, path), encoding="utf-8", errors="replace") as handle:
            self.text = handle.read()
        self.tree = self.error = None
        self.nodes = defaultdict(list)  # by class
        try:
            self.tree = luaparser.parse(self.text)
        except luaparser.LuaSyntaxError as error:
            self.error = error
            return
        for node in luaparser.walk(self.tree):
            self.nodes[type(node)].append(node)

    @functools.cached_property
    def assigned_globals(self) -> dict[str, list[Name]]:
        """The globals that the file assigns, anywhere: its functions may define more when they run."""
        names = defaultdict(list)
        for node in self.nodes[Assign]:
            for target in node.targets:
                if isinstance(target, Name) and not target.decl:
                    names[target.name].append(target)
        return names

    @functools.cached_property
    def read_globals(self) -> list[Name]:
        targets = {id(name) for names in self.assigned_globals.values() for name in names}
        return [name for name in self.nodes[Name] if not name.decl and id(name) not in targets]

    @functools.cached_property
    def shared_globals(self) -> set[str]:
        """The names that the file sets for all files: `_G.name = value` and `rawset(_G, "name", value)`."""
        names = set()
        for node in self.nodes[Assign]:
            for target in node.targets:
                if isinstance(target, Index) and is_global(target.object, "_G"):
                    names.add(constant(target.key))
        for call in self.nodes[Call]:
            if is_global(call.function, "rawset") and len(call.arguments) > 1 and is_global(call.arguments[0], "_G"):
                names.add(constant(call.arguments[1]))
        return names - {None}

    @functools.cached_property
    def scripts(self) -> list[str]:
        """The files that this file runs with `doscript` and without an environment: they set globals for all files."""
        return [
            constant(call.arguments[0])
            for call in self.nodes[Call]
            if isinstance(call.function, Name)
            and call.function.name == "doscript"
            and len(call.arguments) == 1
            and constant(call.arguments[0])
        ]


def is_global(node, name: str) -> bool:
    return isinstance(node, Name) and node.name == name and not node.decl


def git(root: str, *arguments: str) -> str:
    """The output of git in the folder, also when a hook of git runs the tests for another one."""
    environment = {name: value for name, value in os.environ.items() if name not in GIT_LOCATION}
    command = ["git", "-C", root, *arguments]
    return subprocess.run(command, capture_output=True, encoding="utf-8", check=True, env=environment).stdout


class Repository:
    def __init__(self, root: str):
        self.root = root
        listing = git(root, "ls-files", "-z", "--cached", "--others", "--exclude-standard").split("\0")
        # Files that are deleted but not committed yet. A file that is left out by a sparse checkout isn't one of them
        deleted = set(git(root, "ls-files", "-z", "--deleted").split("\0"))
        self.paths = {path.lower(): path for path in listing if path and path not in deleted}
        self.sources = {}

    def source(self, path: str) -> SourceFile | None:
        """The file at `path`, in any case and with or without the slash in front, None when there is none."""
        path = self.find(path)
        if path is None:
            return None
        if path not in self.sources:
            self.sources[path] = SourceFile(self.root, path)
        return self.sources[path]

    def find(self, path: str) -> str | None:
        return self.paths.get(path.lower().lstrip("/"))

    def select(self, suffix: str, *folders: str) -> list[str]:
        """The files with that suffix below the folders. Skips files that are deleted but not committed yet."""
        return sorted(
            path
            for path in self.paths.values()
            if path.lower().endswith(suffix)
            and (not folders or path.startswith(folders))
            and os.path.exists(os.path.join(self.root, path))
        )

    @functools.cached_property
    def lua_files(self) -> list[SourceFile]:
        """The Lua files that the game runs, and the ones that run next to it."""
        return [self.source(path) for path in self.select(".lua") if not path.startswith((*NOT_GAME, "loc/"))]

    @functools.cached_property
    def blueprint_files(self) -> list[SourceFile]:
        return [self.source(path) for path in self.select(".bp") if not path.startswith(NOT_GAME)]

    def environment(self, path: str, seen: set[str] | None = None) -> set[str]:
        """The globals that a file sets, with those of its hook and of the files that it runs.

        `seen` collects the paths of these files.
        """
        seen = set() if seen is None else seen
        source = self.source(path)
        if source is None or source.path in seen:
            return set()
        seen.add(source.path)
        names = set(source.assigned_globals)
        for script in (*source.scripts, "schook/" + source.path):
            names |= self.environment(script, seen)
        return names
