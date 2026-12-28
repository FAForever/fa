"""Finds mistakes in the blueprints, and paths of missing files in blueprints and in Lua code.

Most of what a blueprint names is only looked up when the unit is built, fires, or is upgraded, and a missing effect or
texture often goes unnoticed. The names of the files that the repository uses from the game itself are in
`game-files.txt`.
"""

import functools
import glob
import os
import posixpath
import re
import zipfile

from check_lua import Environment
from luaparser import (
    Binary, Call, Constant, Expression, Field, MethodCall, Name, Number, Parenthesis, String, Table, Unary,
)  # fmt: skip
from report import Finding
from repository import OUTSIDE, constant

GAME_FILES = os.path.join(os.path.dirname(os.path.abspath(__file__)), "game-files.txt")

# region Blueprints as values


class Data(dict):
    """A table of a blueprint. The values without a key have the keys 1, 2, ... `lines` has the line by key."""

    def __init__(self, line: int = 0):
        super().__init__()
        self.line, self.lines = line, {}

    def table(self, key) -> "Data":
        """The table at the key, an empty one when there is none."""
        value = self.get(key)
        return value if isinstance(value, Data) else Data(self.line)

    def tables(self) -> dict:
        """The entries that are tables, by key."""
        return {key: value for key, value in self.items() if isinstance(value, Data)}


def evaluate(node):
    """The value of an expression. None when it isn't a literal, such as a calculation."""
    if isinstance(node, String):
        return node.value
    if isinstance(node, Number):
        return node.value
    if isinstance(node, Constant):
        return {"true": True, "false": False}.get(node.name)
    if isinstance(node, Unary) and node.operator == "-":
        value = evaluate(node.operand)
        return -value if isinstance(value, (int, float)) else None
    if isinstance(node, Parenthesis):
        return evaluate(node.expression)
    if isinstance(node, Call) and node.arguments:  # Sound { ... }
        return evaluate(node.arguments[0])
    if isinstance(node, Table):
        data, position = Data(node.line), 0
        for field in node.fields:
            if field.key is None:
                key = position = position + 1
            else:
                key = evaluate(field.key)
            data[key] = evaluate(field.value)
            data.lines[key] = field.line
        return data
    return None


class Blueprint:
    """A blueprint of a file. `kind` is the function that it calls, such as UnitBlueprint."""

    def __init__(self, source, call):
        self.source, self.path, self.line = source, source.path, call.line
        self.kind = call.function.name
        self.data = evaluate(call.arguments[0]) if call.arguments else None
        if not isinstance(self.data, Data):
            self.data = Data(call.line)
        # "/units/uel0001/uel0001_unit.bp" has the id "uel0001", unless the blueprint sets another one
        self.id = str(self.data.get("BlueprintId") or posixpath.basename(self.path).split("_")[0]).lower()
        self.categories = {name for name in self.data.table("Categories").values() if isinstance(name, str)}
        self.enhancements = {
            name: enhancement
            for name, enhancement in self.data.table("Enhancements").tables().items()
            if name != "Slots"
        }
        self.weapons = [weapon for weapon in self.data.table("Weapon").tables().values()]
        self.labels = {weapon["Label"] for weapon in self.weapons if weapon.get("Label")}


class Blueprints:
    def __init__(self, environment: Environment):
        self.environment = environment
        self.repository = repository = environment.repository
        self.sources = [source for source in repository.blueprint_files if source.tree]
        self.all = [
            Blueprint(source, statement.call)
            for source in self.sources
            for statement in source.tree.body
            if isinstance(statement, Expression)
            and isinstance(statement.call, Call)
            and isinstance(statement.call.function, Name)
        ]
        self.units = {blueprint.id: blueprint for blueprint in self.all if blueprint.kind == "UnitBlueprint"}

    @functools.cached_property
    def categories(self) -> set[str]:
        """The names that an expression of categories can use, in lower case."""
        return {str(name).lower() for name in self.environment.categories}

    @functools.cached_property
    def generated_meshes(self) -> set[str]:
        """The meshes that the game makes of `Display.Mesh`, see `ExtractMeshBlueprint` in lua/system/Blueprints.lua."""
        return {
            re.sub(r"_[a-z]+\.bp$", "_mesh.bp", blueprint.path.lower())
            for blueprint in self.all
            if blueprint.data.table("Display").table("Mesh")
        }

    @functools.cached_property
    def game_files(self) -> set[str]:
        return read_game_files()

    def script(self, blueprint: Blueprint):
        """The Lua file of a unit or a projectile, None when it uses a module of another place."""
        if blueprint.data.get("ScriptModule"):
            return None
        return self.repository.source(re.sub(r"_[a-z]+\.bp$", "_script.lua", blueprint.path.lower()))


# endregion
# region Files

# What isn't written down as a path can't be checked: names that Lua code puts together, and the textures of the
# interface, whose folder depends on the skin
ASSET = re.compile(r"\A[^%*]*[^-%*]\.(bp|dds|scm|sca)\Z", re.IGNORECASE)
FOLDERS = ("/effects/", "/env/", "/meshes/", "/projectiles/", "/props/", "/textures/", "/units/")


def asset_references(source):
    """The paths of the assets in a file, in lower case and from the root, and their line."""
    for node in source.nodes[String]:
        name = node.value.lower()
        if not ASSET.match(name):
            continue
        if name.startswith("/"):
            if source.path.endswith(".bp") or name.startswith(FOLDERS):
                yield name.lstrip("/"), node.line
        elif source.path.endswith(".bp"):
            yield posixpath.normpath(posixpath.join(posixpath.dirname(source.path.lower()), name)), node.line


def read_game_files(path: str = GAME_FILES) -> set[str]:
    """The files in `game-files.txt`: a line with a folder, then a line with two spaces and the name for each file."""
    files, folder = set(), ""
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            line = line.rstrip("\n")
            if line.startswith("  "):
                files.add(folder + line.strip())
            elif line and not line.startswith("#"):
                folder = line
    return files


def write_game_files(blueprints: Blueprints, game: str) -> int:
    """Update `game-files.txt` with the files that the repository uses and that are only in the game's archives."""
    archives = glob.glob(os.path.join(glob.escape(game), "gamedata", "*.scd"))
    if not archives:
        print(f"There is no gamedata/*.scd in {game}.")
        return 1
    installed = set()
    for archive in archives:
        with zipfile.ZipFile(archive) as handle:
            installed.update(name.lower().replace("\\", "/").lstrip("/") for name in handle.namelist())
    repository = blueprints.repository
    used = {path for source in asset_sources(blueprints) for path, _ in asset_references(source)}
    used = sorted((used & installed) - repository.paths.keys(), key=posixpath.split)
    with open(GAME_FILES, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(
            "# The names of the files of the game that the repository uses and doesn't have itself.\n"
            "# Written by: python tests/static/check.py --game <folder of the game>\n"
        )
        folder = None
        for path in used:
            if posixpath.dirname(path) != folder:
                folder = posixpath.dirname(path)
                handle.write(folder + "/\n")
            handle.write(f"  {posixpath.basename(path)}\n")
    print(f"Wrote {len(used)} names to {GAME_FILES}.")
    return 0


def asset_sources(blueprints: Blueprints):
    yield from blueprints.sources
    for source in blueprints.environment.sources:
        if not source.path.startswith(OUTSIDE):
            yield source


# endregion
# region Rules

RULES = {}


def rule(name: str, explanation: str):
    """Registers a function that yields the file, the line, the subject, and the message of each mistake."""

    def register(function):
        RULES[name] = (explanation, function)
        return function

    return register


@rule(
    "missing-asset",
    "Neither the repository nor tests/static/game-files.txt has the file. If it is a file of the game, add it to the"
    " list, see the comment at its top.",
)
def missing_asset(blueprints):
    paths = blueprints.repository.paths
    for source in asset_sources(blueprints):
        for path, line in asset_references(source):
            if path not in paths and path not in blueprints.game_files and path not in blueprints.generated_meshes:
                message = f"Neither the repository nor the list of the game's files (tests/static/game-files.txt) has '/{path}'."
                yield source.path, line, "/" + path, message


@rule("blueprint-category", "No blueprint has the category, so the expression doesn't match what it should.")
def unknown_category(blueprints):
    keys = {
        "AdjacentCategory", "BuildableCategory", "BuildableCategoryAdds", "EntityCategory", "TargetPriorities",
        "TargetRestrictDisallow", "TargetRestrictOnlyAllow",
    }  # fmt: skip
    for source in blueprints.sources:
        for field in source.nodes[Field]:
            if constant(field.key) not in keys:
                continue
            values = [entry.value for entry in field.value.fields] if isinstance(field.value, Table) else [field.value]
            for value in values:
                for name in re.findall(r"\w+", constant(value) or ""):
                    if name.lower() not in blueprints.categories:
                        yield source.path, value.line, name, f"No blueprint has the category '{name}'."


@rule("tech-level", "The build menus, the filters, and the AI rely on these categories.")
def tech_level(blueprints):
    for unit in blueprints.units.values():
        levels = sorted(unit.categories & {"TECH1", "TECH2", "TECH3", "EXPERIMENTAL"})
        builders = [int(match[1]) for name in unit.categories if (match := re.match(r"BUILTBYTIER(\d)", name))]
        line = unit.data.lines.get("Categories", unit.line)
        if len(levels) > 1:
            yield unit.path, line, unit.id, f"The unit has the categories {' and '.join(levels)}, it can only have one."
        elif builders and not levels:
            yield unit.path, line, unit.id, "The unit can be built, but has no category TECH1, TECH2, TECH3, or EXPERIMENTAL."
        elif builders and levels[0] != "EXPERIMENTAL" and int(levels[0][-1]) > min(builders):
            # A factory is built by the factory that it upgrades from
            if not unit.data.table("General").get("UpgradesFrom"):
                message = f"The unit is {levels[0]}, but its categories let builders of tier {min(builders)} build it."
                yield unit.path, line, unit.id, message


@rule("enhancement", "The unit has no enhancement with that name, so the game never finds it.")
def enhancement_names(blueprints):
    for unit in blueprints.units.values():
        slots = unit.data.table("Enhancements").table("Slots")
        for name, enhancement in unit.enhancements.items():
            lines, names = enhancement.lines, unit.enhancements
            required = enhancement.get("Prerequisite")
            if required and required not in names:
                yield unit.path, lines["Prerequisite"], required, f"'{name}' requires '{required}', which doesn't exist."
            removed = enhancement.table("RemoveEnhancements")
            for key, other in removed.items():
                if other not in names:
                    yield unit.path, removed.lines[key], str(other), f"'{name}' removes '{other}', which doesn't exist."
            if enhancement.get("Slot") not in slots:
                message = f"The slot '{enhancement.get('Slot')}' of '{name}' isn't in `Slots`."
                yield unit.path, lines.get("Slot", enhancement.line), name, message
            if not name.endswith("Remove") and name + "Remove" not in names:
                yield unit.path, enhancement.line, name, f"'{name}' can't be removed, there is no '{name}Remove'."
        for weapon in unit.weapons:
            needed = weapon.get("EnabledByEnhancement")
            if needed and needed not in unit.enhancements:
                yield (
                    unit.path,
                    weapon.lines["EnabledByEnhancement"],
                    needed,
                    f"The weapon '{weapon.get('Label')}' needs the enhancement '{needed}', which doesn't exist.",
                )


@rule("weapon", "The script of a unit finds its weapons by their label.")
def weapon_labels(blueprints):
    for unit in blueprints.units.values():
        seen, dummy = {}, None
        for weapon in unit.weapons:
            label = weapon.get("Label")
            if label and label in seen:
                message = f"The weapon at line {seen[label]} has the label '{label}' too."
                yield unit.path, weapon.lines["Label"], label, message
            seen[label] = weapon.line
            if weapon.get("DummyWeapon"):
                dummy = weapon
            elif dummy:
                message = f"The dummy weapon at line {dummy.line} has to come after all other weapons."
                yield unit.path, weapon.line, label or "", message
        script = blueprints.script(unit)
        if not script or not script.tree:
            continue
        for field in script.nodes[Field]:
            if constant(field.key) == "Weapons" and isinstance(field.value, Table):
                classes = {constant(entry.key) for entry in field.value.fields}
                for weapon in unit.weapons:
                    label = weapon.get("Label")
                    # A weapon that never fires can do without: it only aims, or sets the distance of attacks
                    never_fires = weapon.get("DummyWeapon") or weapon.get("RateOfFire") == 0
                    if label and label not in classes and not never_fires:
                        message = f"`Weapons` in {script.path} has no class for the weapon '{label}'."
                        yield unit.path, weapon.lines["Label"], label, message
        for call in script.nodes[MethodCall]:
            if call.name in ("GetWeaponByLabel", "GetWeaponManipulatorByLabel", "SetWeaponEnabledByLabel"):
                label = constant(call.arguments[0]) if call.arguments else None
                if label and getattr(call.object, "name", None) == "self" and label not in unit.labels:
                    yield script.path, call.line, label, f"{unit.path} has no weapon with the label '{label}'."


@rule("enhancement-in-script", "The blueprint of the unit has no enhancement with that name.")
def enhancements_in_scripts(blueprints):
    for unit in blueprints.units.values():
        script = blueprints.script(unit)
        if not script or not script.tree:
            continue
        names = [
            (node.right, constant(node.right))
            for node in script.nodes[Binary]
            if node.operator == "==" and getattr(node.left, "name", None) in ("enh", "enhancement")
        ]
        names += [
            (call, constant(call.arguments[0]))
            for call in script.nodes[MethodCall]
            if call.name in ("HasEnhancement", "CreateEnhancement") and call.arguments
        ]
        for node, name in names:
            if name and name not in unit.enhancements:
                yield script.path, node.line, name, f"{unit.path} has no enhancement '{name}'."


@rule("upgrade", "Both units have to name each other, the interface and the AI use either.")
def upgrades(blueprints):
    for unit in blueprints.units.values():
        general = unit.data.table("General")
        for key in ("UpgradesTo", "UpgradesFrom", "UpgradesFromBase"):
            name = general.get(key)
            if name and name != "none" and name.lower() not in blueprints.units:
                yield unit.path, general.lines[key], name, f"There is no unit '{name}'."
        target = blueprints.units.get((general.get("UpgradesTo") or "").lower())
        if target:
            origin = target.data.table("General").get("UpgradesFrom")
            if (origin or "").lower() != unit.id:
                message = f"The unit upgrades to '{target.id}', whose `UpgradesFrom` is '{origin}'."
                yield unit.path, general.lines["UpgradesTo"], target.id, message


@rule("icon", "Without the file the unit has no icon.")
def icons(blueprints):
    find = blueprints.repository.find
    for unit in blueprints.units.values():
        if any(name.startswith("BUILTBY") for name in unit.categories):
            path = f"textures/ui/common/icons/units/{unit.id}_icon.dds"
            if not find(path):
                yield unit.path, unit.line, path, f"The unit can be built, but the icon '{path}' for the menus is missing."
        name = unit.data.get("StrategicIconName")
        path = f"textures/ui/common/game/strategicicons/{name}_rest.dds"
        if name and not find(path):
            yield unit.path, unit.data.lines["StrategicIconName"], path, f"The strategic icon '{path}' is missing."


@rule("script", "The game creates `ScriptClass` of `ScriptModule`, or else `TypeClass` of the script next to the blueprint.")
def scripts(blueprints):
    for blueprint in blueprints.all:
        data = blueprint.data
        module, name = data.get("ScriptModule"), data.get("ScriptClass")
        if not (module or name or blueprint.kind in ("UnitBlueprint", "ProjectileBlueprint")):
            continue
        line = data.lines.get("ScriptClass", blueprint.line)
        script = blueprints.repository.source(module) if module else blueprints.script(blueprint)
        if not script:
            missing = f"There is no file '{module}'." if module else "There is no Lua file '..._script.lua' next to it."
            yield blueprint.path, line, module or blueprint.id, missing
        elif not script.tree:
            continue  # it has a syntax error
        elif module or name:
            name = name or "TypeClass"
            if name not in blueprints.environment.defined_in(script.path):
                yield blueprint.path, line, name, f"'{script.path}' doesn't define '{name}'."
        elif "TypeClass" not in script.assigned_globals:
            yield script.path, 1, "TypeClass", "The script has to set the global `TypeClass`."


# endregion


def check(blueprints: Blueprints) -> list[Finding]:
    """The mistakes in all blueprints, and the paths of missing files in the Lua code."""
    return [Finding(name, *found) for name, (_, function) in RULES.items() for found in function(blueprints)]
