"""Finds mistakes in the Lua code that the game only reports when the line runs, or not at all."""

import functools
import os
import re

from luaparser import (
    Assign, Binary, Call, Constant, Field, For, Function, If, Index, Jump, MethodCall, Name, Number, Return, String,
    Table, Unary, Vararg, children, walk,
)  # fmt: skip
from report import Finding
from repository import OUTSIDE, Repository, constant, is_global

# region What the engine provides

# The functions of Lua 5.0 and LuaPlus that the game has, printed by the game's engine
STANDARD = set(
    "_G _VERSION assert collectgarbage coroutine debug dofile error gcinfo getfenv getmetatable ipairs loadfile math "
    "newproxy next pairs pcall print rawequal rawget rawset require setfenv setmetatable string table tonumber "
    "tostring type unpack".split()
)
LIBRARIES = {
    "string": "byte char dump find format gfind gmatch gsub join len lower lualex match rep reverse sub upper",
    "table": "clear clone concat empty foreach foreachi getn getsize insert remove setn sort unpack",
    "math": "abs acos asin atan atan2 ceil cos deg exp floor frexp ldexp log log10 max min mod pi pow rad random "
    "randomseed sin sqrt tan",
    "coroutine": "create resume status wrap yield",
}
# Globals that the engine sets and that the annotations in `engine/` don't have
ENGINE = {"__active_mods", "__blueprints", "__moduleinfo", "ScenarioInfo", "arg", "categories"}
# Functions of the faf-re engine, for lua/ui/game/replay_timeline.lua, which other engines don't show
ENGINE |= {
    "GetReplayKeyframeTicks", "GetReplayTotalTicks", "ReplayCancelSeek", "ReplaySeek", "ReplaySeekKind",
    "ReplaySeekProgress",
}  # fmt: skip
# Annotated for one side in `engine/`, but the engine registers them for both
ENGINE_BOTH = {"GetMouseWorldPos"}

# Code that only runs in the simulation, or only in the user interface
SIDES = {
    "sim": (
        "effects/", "env/", "lua/AI/", "lua/aibrains/", "lua/defaultcomponents.lua", "lua/defaultunits.lua",
        "lua/platoon.lua", "lua/ScenarioFramework.lua", "lua/sim/", "lua/SimCallbacks.lua", "lua/SimUtils.lua",
        "projectiles/", "units/",
    ),
    "user": ("lua/keymap/", "lua/maui/", "lua/options/", "lua/ui/", "lua/user/"),
}  # fmt: skip
# The files that the engine runs to set up the environment of each side
START = {
    "sim": ("lua/simInit.lua",),
    "user": ("lua/userInit.lua", "lua/SessionInit.lua"),
    # and the viewer and the editor of Gas Powered Games, which nobody uses any more
    "blueprints": ("lua/RuleInit.lua", "lua/EditorInit.lua", "lua/viewerInit.lua"),
}


class Environment:
    """What is known about the globals and the names of the whole repository."""

    def __init__(self, repository: Repository):
        self.repository = repository
        self.sources = [source for source in repository.lua_files if source.tree]
        self.engine = {
            name: set(repository.source(f"engine/{name}.lua").assigned_globals)
            for name in ("Core", "Library", "Sim", "User", "moho")
        }
        self.common = STANDARD | ENGINE | ENGINE_BOTH
        self.common |= self.engine["Core"] | self.engine["Library"] | self.engine["moho"]
        self.sides = {"sim": self.engine["Sim"], "user": self.engine["User"], "blueprints": set()}
        started = set()
        for side, files in START.items():
            for file in files:
                self.sides[side] = self.sides[side] | repository.environment(file, seen := set())
                started |= seen
        for source in self.sources:
            self.common |= source.shared_globals
            if source.path not in started:
                for script in source.scripts:
                    self.common |= repository.environment(script)
        self.all = self.common.union(*self.sides.values())

    @functools.cache
    def defined_in(self, path: str) -> set[str]:
        """The names that an import of this file provides, apart from the globals."""
        names = self.repository.environment(path)
        return names | {"import", "lazyimport", "__moduleinfo"} | self.added_to_modules.get(path, set())

    @functools.cached_property
    def added_to_modules(self) -> dict[str, set[str]]:
        """What other files add to a module: `import("/lua/a.lua").name = value`."""
        added = {}
        for source in self.sources:
            modules = self.imported_modules(source)
            for node in source.nodes[Assign]:
                for target in node.targets:
                    if isinstance(target, Index) and constant(target.key):
                        path = self.module_of(target.object, modules)
                        if path:
                            added.setdefault(path, set()).add(constant(target.key))
        return added

    def import_path(self, node, source) -> str | None:
        """The path in `import("/lua/a.lua")`, None when the node is anything else."""
        if (
            isinstance(node, Call)
            and isinstance(node.function, Name)
            and node.function.name in ("import", "lazyimport")
            and node.arguments
        ):
            path = constant(node.arguments[0])
            if path and not path.startswith("/"):
                path = os.path.normpath(os.path.join(os.path.dirname(source.path), path)).replace("\\", "/")
            return path
        return None

    def imported_modules(self, source) -> dict:
        """The file by variable, for the variables that hold a module and nothing else: Decl or name of a global."""
        modules = {}
        for call in source.nodes[Call]:
            path = self.import_path(call, source)
            if path:
                modules[id(call)] = self.repository.find(path)
        by_variable = {}
        for name in source.nodes[Name]:
            if name.decl and not name.decl.assigned and id(name.decl.value) in modules:
                by_variable[name.decl] = modules[id(name.decl.value)]
        assigned = {id(target): value for node in source.nodes[Assign] for target, value in zip(node.targets, node.values)}
        for name, targets in source.assigned_globals.items():
            if len(targets) == 1 and id(assigned.get(id(targets[0]))) in modules:
                by_variable[name] = modules[id(assigned[id(targets[0])])]
        return by_variable | modules

    def module_of(self, node, modules: dict) -> str | None:
        """The file whose module the expression is, given the result of `imported_modules`."""
        if isinstance(node, Name):
            return modules.get(node.decl or node.name)
        return modules.get(id(node))

    @functools.cached_property
    def names(self) -> set[str]:
        """Everything that is the name of a field or of a function somewhere: what `object:name()` can call."""
        names = set()
        for source in (*self.sources, *self.engine_sources):
            names.update(source.assigned_globals)
            for node in source.nodes[Assign]:
                names.update(constant(target.key) for target in node.targets if isinstance(target, Index))
            # Fields are also accessed by a name in a string, such as in `self[name]`. Reading a field defines nothing
            read = {id(node.key) for node in source.nodes[Index]}
            names.update(node.value for node in source.nodes[String] if id(node) not in read)
            names.update(re.findall(r"---@field (?:public |private |protected )?(\w+)", source.text))
        return names | set(LIBRARIES["string"].split())  # strings have methods

    @functools.cached_property
    def libraries(self) -> dict[str, set[str]]:
        """The functions of the libraries of Lua, including the ones that Lua code adds."""
        libraries = {library: set(names.split()) for library, names in LIBRARIES.items()}
        for source in self.sources:
            for node in source.nodes[Assign]:
                for target in node.targets:
                    if isinstance(target, Index) and getattr(target.object, "name", None) in libraries:
                        libraries[target.object.name].add(constant(target.key))
        return libraries

    @functools.cached_property
    def engine_sources(self):
        return [self.repository.source(path) for path in self.repository.select(".lua", "engine/")]

    @functools.cached_property
    def format_texts(self) -> dict[str, str]:
        """The English texts by key."""
        source = self.repository.source("loc/US/strings_db.lua")
        texts = {}
        for node in source.nodes[Assign]:
            for target, value in zip(node.targets, node.values):
                if isinstance(target, Name) and constant(value) is not None:
                    texts[target.name] = constant(value)
        return texts

    @functools.cached_property
    def categories(self) -> set[str]:
        """The categories of the blueprints, including the ones that Lua code adds and the id of each unit."""
        names = {"ALLUNITS", "ALLPROJECTILES"}
        for source in self.repository.blueprint_files:
            file = os.path.basename(source.path)
            if "_" in file:
                names.add(file.split("_")[0].lower())
            for field in source.nodes[Field]:
                if constant(field.key) == "Categories" and isinstance(field.value, Table):
                    names.update(constant(entry.value) for entry in field.value.fields)
        for path in self.repository.select(".lua", "lua/system/blueprints", "lua/system/Blueprints"):
            names.update(node.value for node in self.repository.source(path).nodes[String])
        for source in self.sources:
            for node in source.nodes[Assign]:
                for target in node.targets:
                    if isinstance(target, Index) and constant(target.key):
                        if is_global(target.object, "categories") or getattr(target.object, "name", "") == "CategoriesHash":
                            names.add(constant(target.key))
        return names

    @functools.cached_property
    def callbacks(self) -> set[str]:
        """The names of the functions in lua/SimCallbacks.lua that the user interface can call."""
        return {
            constant(target.key)
            for node in self.repository.source("lua/SimCallbacks.lua").nodes[Assign]
            for target in node.targets
            if isinstance(target, Index) and getattr(target.object, "name", "") == "Callbacks"
        }


# endregion
# region Rules

RULES = {}


def rule(name: str, explanation: str):
    """Registers a function that yields the line, the subject, and the message of each mistake in a file."""

    def register(function):
        RULES[name] = (explanation, function)
        return function

    return register


@rule(
    "undefined-global",
    "Reading a global that doesn't exist is an error in the game. Usually a typo, a missing import, or a local that is"
    " declared in another block or further down. A function of the engine has to be in the annotations in `engine/`.",
)
def undefined_global(source, environment):
    side = next((side for side, folders in SIDES.items() if source.path.startswith(folders)), None)
    known = environment.common | environment.sides[side] if side else environment.all
    own = environment.repository.environment(source.path)
    for name in source.read_globals:
        if name.name in known or name.name in own:
            continue
        message = f"'{name.name}' is not defined."
        if name.name in environment.all:
            other = {"sim": "the simulation", "user": "the user interface"}
            message = f"'{name.name}' doesn't exist in {other[side]}, which is where this file runs."
        yield name.line, name.name, message


@rule("undefined-library-function", "Lua 5.0 doesn't have the function, later versions do.")
def undefined_library_function(source, environment):
    for node in source.nodes[Index]:
        if isinstance(node.object, Name) and not node.object.decl and node.object.name in LIBRARIES:
            library, name = node.object.name, constant(node.key)
            if name and name not in environment.libraries[library]:
                yield node.line, f"{library}.{name}", f"The game's Lua has no '{library}.{name}'."


@rule(
    "missing-file",
    "The import fails with an error. Paths start with a slash at the root of the repository.",
)
def missing_file(source, environment):
    paths, tested = [], set()
    for call in source.nodes[Call]:
        name = getattr(call.function, "name", None)
        path = environment.import_path(call, source)
        if path is None and name == "doscript" and call.arguments:
            path = constant(call.arguments[0])
        if path:
            paths.append((call.line, path))
        elif name in ("DiskGetFileInfo", "exists") and call.arguments:
            tested.add(constant(call.arguments[0]))
    for line, path in paths:
        # Maps and mods aren't part of the repository
        if not path.lower().startswith(("/maps/", "/mods/")) and path not in tested:
            if not environment.repository.find(path):
                yield line, path, f"There is no file '{path}'."


@rule(
    "undefined-import",
    "The imported file has no global with that name. Reading it is an error in the game.",
)
def undefined_import(source, environment):
    modules = environment.imported_modules(source)
    for node in source.nodes[Index]:
        path = environment.module_of(node.object, modules)
        name = constant(node.key)
        # An import falls back to the globals
        if path and name and name not in environment.all and name not in environment.defined_in(path):
            yield node.line, name, f"'{path}' doesn't define '{name}'."


COMPARISONS = {"==", "~=", "<", ">", "<=", ">="}


@rule(
    "not-before-comparison",
    "`not` binds stronger than the comparison: `not a == b` compares `not a`, which is true or false, with `b`."
    " Write `a ~= b`, or `not (a == b)`. If it is meant like that, write `(not a) == b`.",
)
def not_before_comparison(source, environment):
    for node in source.nodes[Binary]:
        if node.operator in COMPARISONS and isinstance(node.left, Unary) and node.left.operator == "not":
            # Comparing two truth values is fine
            if isinstance(node.right, Unary) and node.right.operator == "not":
                continue
            if isinstance(node.right, Constant) and node.right.name != "nil":
                continue
            left = describe(node.left.operand)
            yield (
                node.line,
                f"not {left} {node.operator}",
                f"`not {left} {node.operator} ...` compares `not {left}` with the other side.",
            )


PLACEHOLDER = re.compile(r"%(?:%|[-+ #0]*\d*(?:\.\d*)?(.?))", re.DOTALL)
LOCALIZED = re.compile(r"\A<LOC ([^>]*)>")


def placeholders(text: str) -> list[str]:
    """The letters of the placeholders of a format string, `%%` is none."""
    return [match[1] for match in PLACEHOLDER.finditer(text) if match[1] is not None]


@rule(
    "format-values",
    "The number of placeholders such as %d and %s differs from the number of values. With too few values the game"
    " raises an error, with too many it doesn't show them.",
)
def format_values(source, environment):
    for text, values, line in format_calls(source):
        key = LOCALIZED.match(text)
        if key:
            text = environment.format_texts.get(key[1], text[key.end() :])
            if not text:
                continue  # the check of the localization reports a key without a text
        letters = placeholders(text)
        shown = " ".join(text.split())[:60].strip()
        for letter in letters:
            if letter not in tuple("cdEefgGiouXxqs"):
                yield line, shown, f"'%{letter}' in the format string '{shown}' is not valid. Write %% for a percent sign."
                break
        else:
            last = values[-1] if values else None
            # A call at the end can return any number of values
            more = isinstance(last, (Call, MethodCall, Vararg))
            count = len(values)
            if len(letters) > count and not more or len(letters) < count:
                yield line, shown, f"'{shown}' has {len(letters)} placeholders, but gets {count} values."


def is_string_format(function) -> bool:
    return (
        isinstance(function, Index) and is_global(function.object, "string") and constant(function.key) == "format"
    )


def format_calls(source):
    """The format string, the values, and the line of the calls that format a string literal."""
    for call in source.nodes[Call]:
        is_format = is_global(call.function, "LOCF") or is_string_format(call.function)
        if is_format and call.arguments and constant(call.arguments[0]) is not None:
            yield constant(call.arguments[0]), call.arguments[1:], call.line
    for call in source.nodes[MethodCall]:
        text = getattr(call.object, "expression", None)
        if call.name == "format" and constant(text) is not None:
            yield constant(text), call.arguments, call.line


@rule(
    "undefined-method",
    "No class, table, or engine object has a function with that name. A function of the engine has to be in the"
    " annotations in `engine/`.",
)
def undefined_method(source, environment):
    # Only another engine has the function when the code looks for it first: `if object.name then object:name() end`
    tested = {(describe(node.object), constant(node.key)) for node in source.nodes[Index]}
    for call in source.nodes[MethodCall]:
        if call.name not in environment.names and (describe(call.object), call.name) not in tested:
            yield call.line, call.name, f"Nothing defines '{call.name}', which `{describe(call)}` calls."


@rule("duplicate-key", "The last value with the key counts, the others are lost.")
def duplicate_key(source, environment):
    for table in source.nodes[Table]:
        seen = {}
        for field in table.fields:
            if isinstance(field.key, String):
                key = field.key.value
            elif isinstance(field.key, Number):
                key = field.key.value
            else:
                continue
            if key in seen:
                shown = f"{key:g}" if isinstance(key, float) else key
                yield field.line, str(shown), f"The table has '{shown}' already at line {seen[key]}, that value is lost."
            seen[key] = field.line


@rule("duplicate-function", "The last function with the name counts, the others are never called.")
def duplicate_function(source, environment):
    seen = {}
    for statement in source.tree.body:
        if isinstance(statement, Assign) and isinstance(statement.values[0], Function):
            target = statement.targets[0]
            name = describe(target)
            while isinstance(target, Index):
                target = target.object
            key = (name, id(getattr(target, "decl", None)))  # another local can have the same name
            # A function that extends the one before it reads it
            if key in seen and not is_read_between(source, name, seen[key], statement.values[0]):
                yield statement.line, name, f"'{name}' is defined at line {seen[key]} already, that one is lost."
            seen[key] = statement.line


def is_read_between(source, name: str, first: int, function) -> bool:
    last_name = name.split(".")[-1]
    for kind in (Name, Index, MethodCall):
        for node in source.nodes[kind]:
            if first < node.line < function.line:
                found = node.name if kind is not Index else constant(node.key)
                if found == last_name:
                    return True
    return False


@rule(
    "undefined-callback",
    "`SimCallback` calls the function in the table `Callbacks` of lua/SimCallbacks.lua. Without one nothing happens.",
)
def undefined_callback(source, environment):
    for call in source.nodes[Call]:
        if is_global(call.function, "SimCallback") and call.arguments and isinstance(call.arguments[0], Table):
            for field in call.arguments[0].fields:
                name = constant(field.value)
                if constant(field.key) == "Func" and name and name not in environment.callbacks:
                    yield field.line, name, f"lua/SimCallbacks.lua has no callback '{name}'."


@rule(
    "unknown-category",
    "No blueprint has the category, so `categories` has no such field and calculating with it is an error.",
)
def unknown_category(source, environment):
    unknown = [
        (constant(node.key), node)
        for node in source.nodes[Index]
        if is_global(node.object, "categories") and constant(node.key) and constant(node.key) not in environment.categories
    ]
    if unknown:
        # `categories.name and ...` is how to support a mod that has the category
        tested = {id(node.left) for node in source.nodes[Binary] if node.operator == "and"}
        tested = {name for name, node in unknown if id(node) in tested}
        for name, node in unknown:
            if name not in tested:
                yield node.line, name, f"No blueprint has the category '{name}'."


@rule(
    "loop-variable-in-function",
    "The variables of a loop are shared by all its rounds. A function that runs after the loop sees nil, or the last"
    " number. Copy the variable to a local inside of the loop, and use that in the function.",
)
def loop_variable_in_function(source, environment):
    for loop in source.nodes[For]:
        names = set(loop.names)
        for function in functions_after_loop(loop.body):
            used = {node.decl: node for node in walk(function) if isinstance(node, Name) and node.decl in names}
            for decl, node in used.items():
                yield (
                    node.line,
                    decl.name,
                    f"The function at line {function.line} runs after the loop at line {loop.line} moved on,"
                    f" '{decl.name}' has another value then.",
                )


# Calls that keep the function for later. Others, such as table.sort, are done with it when they return
KEEPS_FUNCTION = re.compile(r"\A(ForkThread|Set|SetFunction|\w*Callback)\Z")


def functions_after_loop(block):
    """The functions in a block of a loop that run later: event handlers, callbacks, and threads."""
    # The variables keep their value when the loop ends in this round
    if block and (isinstance(block[-1], Return) or isinstance(block[-1], Jump) and block[-1].name == "break"):
        return
    for statement in block:
        if isinstance(statement, If):
            for _, body in statement.branches:
                yield from functions_after_loop(body)
        else:
            yield from stored_functions(statement)


def stored_functions(node):
    if isinstance(node, Assign):
        for target, value in zip(node.targets, node.values):
            if isinstance(target, Index) and isinstance(value, Function):
                yield value
    elif isinstance(node, Field) and isinstance(node.value, Function):
        yield node.value
    elif isinstance(node, (Call, MethodCall)):
        name = node.name if isinstance(node, MethodCall) else describe(node.function).split(".")[-1]
        if KEEPS_FUNCTION.match(name):
            yield from (value for value in node.arguments if isinstance(value, Function))
    for child in children(node):
        yield from stored_functions(child)


def describe(node) -> str:
    """The code of an expression, shortened."""
    if isinstance(node, Name):
        return node.name
    if isinstance(node, Index):
        key = constant(node.key)
        return f"{describe(node.object)}.{key}" if key else f"{describe(node.object)}[...]"
    if isinstance(node, Call):
        return f"{describe(node.function)}(...)" if node.arguments else f"{describe(node.function)}()"
    if isinstance(node, MethodCall):
        return f"{describe(node.object)}:{node.name}(...)"
    if isinstance(node, String):
        return f'"{node.raw[:30]}"'
    return "..."


# endregion


def check(environment: Environment) -> list[Finding]:
    """The mistakes in all Lua files of the repository."""
    repository = environment.repository
    findings = []
    for source in repository.lua_files:
        if source.error:
            findings.append(Finding("syntax", source.path, source.error.line, "", str(source.error)))
            continue
        for name, (_, function) in RULES.items():
            if source.path.startswith(OUTSIDE) and name != "duplicate-key":
                continue
            findings += (Finding(name, source.path, *found) for found in function(source, environment))
    for source in repository.blueprint_files:
        if source.error:
            findings.append(Finding("syntax", source.path, source.error.line, "", str(source.error)))
        else:
            findings += (Finding("duplicate-key", source.path, *found) for found in duplicate_key(source, environment))
    return findings
