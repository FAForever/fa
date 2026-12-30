"""Tests of the blueprint check: a correct unit and projectile, and every mistake planted into them.

    python -m unittest discover -s tests/static
"""

import contextlib
import io
import os
import tempfile
import unittest
import zipfile

import check_blueprints
from check_blueprints import Blueprints
from check_lua import Environment
from fixture import TemporaryRepository
from report import Finding

UNIT = "units/UEB0301/UEB0301_unit.bp"
SCRIPT = "units/UEB0301/UEB0301_script.lua"
PROJECTILE = "projectiles/Shell01/Shell01_proj.bp"
EMITTER = "effects/emitters/smoke_emit.bp"

FILES = {
    UNIT: """UnitBlueprint{
    Categories = { "BUILTBYTIER2ENGINEER", "TECH2", "LAND", "MOBILE" },
    Display = {
        Mesh = { LODs = { { AlbedoName = "UEB0301_Albedo.dds" } } },
        Idle = { Red = "/effects/emitters/smoke_emit.bp" },
    },
    Economy = { BuildableCategory = { "TECH2 LAND", "ueb0201" } },
    Enhancements = {
        Gun = { Slot = "Back" },
        GunRemove = { Slot = "Back", Prerequisite = "Gun", RemoveEnhancements = { "Gun" } },
        Slots = { Back = { name = "Back" } },
    },
    General = { UpgradesFrom = "ueb0201" },
    StrategicIconName = "icon_factory",
    Weapon = {
        { Label = "Main", ProjectileId = "/projectiles/Shell01/Shell01_proj.bp", TargetPriorities = { "TECH2" } },
        { Label = "Extra", EnabledByEnhancement = "Gun" },
        { Label = "Range", DummyWeapon = true },
    },
}
""",
    SCRIPT: """UEB0301 = ClassUnit(Unit) {
    Weapons = { Main = ClassWeapon(Gun) {}, Extra = ClassWeapon(Gun) {} },
    CreateEnhancement = function(self, enh)
        if enh == "Gun" then self:SetWeaponEnabledByLabel("Extra", true) end
        self:HasEnhancement("Gun")
    end,
}
TypeClass = UEB0301
""",
    "units/UEB0201/UEB0201_unit.bp": """UnitBlueprint{
    Categories = { "BUILTBYTIER1ENGINEER", "TECH1" },
    Display = { MeshBlueprint = "/units/ueb0301/ueb0301_mesh.bp" },
    General = { UpgradesTo = "ueb0301" },
}
""",
    "units/UEB0201/UEB0201_script.lua": "TypeClass = 1\n",
    PROJECTILE: 'ProjectileBlueprint{\n    ScriptClass = "Shell",\n    ScriptModule = "/lua/shells.lua",\n}\n',
    "lua/shells.lua": "Shell = 1\n",
    EMITTER: 'EmitterBlueprint{\n    Texture = "/textures/particles/smoke.dds",\n}\n',
    "textures/ui/common/icons/units/ueb0301_icon.dds": "",
    "textures/ui/common/icons/units/UEB0201_icon.dds": "",
    "textures/ui/common/game/strategicicons/icon_factory_rest.dds": "",
    "units/ueb0301/ueb0301_albedo.dds": "",
    "lua/effects.lua": 'Smoke = "/effects/emitters/smoke_emit.bp"\n'
    'Names = { "/textures/ui/common/button-", "/effects/emitters/%s_emit.bp", "smoke_emit.bp", "/effects/emitters/a-.dds" }\n',
}

# The rule, the file, the text to replace, the text with the mistake. The finding has to be at the line of the latter
MISTAKES = [
    ("missing-asset", UNIT, "UEB0301_Albedo.dds", "UEB0301_Typo.dds"),
    ("missing-asset", UNIT, "smoke_emit.bp", "typo_emit.bp"),
    ("missing-asset", UNIT, "Shell01_proj.bp", "Typo_proj.bp"),
    ("missing-asset", "units/UEB0201/UEB0201_unit.bp", "ueb0301_mesh.bp", "ueb0302_mesh.bp"),
    ("missing-asset", EMITTER, "smoke.dds", "typo.dds"),
    ("missing-asset", "lua/effects.lua", "/effects/emitters/smoke_emit.bp", "/effects/emitters/typo_emit.bp"),
    ("blueprint-category", UNIT, 'TargetPriorities = { "TECH2"', 'TargetPriorities = { "TECH4"'),
    ("blueprint-category", UNIT, "TECH2 LAND", "TECH2 (LAND - TYPO)"),
    ("tech-level", UNIT, '"TECH2", "LAND"', '"TECH2", "TECH3", "LAND"'),
    ("tech-level", "units/UEB0201/UEB0201_unit.bp", '"TECH1"', '"LAND"'),
    ("tech-level", "units/UEB0201/UEB0201_unit.bp", '"TECH1"', '"TECH3"'),
    ("enhancement", UNIT, 'Prerequisite = "Gun"', 'Prerequisite = "Typo"'),
    ("enhancement", UNIT, 'RemoveEnhancements = { "Gun" }', 'RemoveEnhancements = { "Typo" }'),
    ("enhancement", UNIT, 'EnabledByEnhancement = "Gun"', 'EnabledByEnhancement = "Typo"'),
    ("enhancement", UNIT, 'Gun = { Slot = "Back" }', 'Gun = { Slot = "Typo" }'),
    ("enhancement", UNIT, 'Gun = { Slot = "Back" }', 'Gun = { Slot = "Back" }, New = { Slot = "Back" }'),
    ("weapon", UNIT, 'Label = "Range"', 'Label = "Main"'),
    ("weapon", SCRIPT, 'Label("Extra"', 'Label("Typo"'),
    ("weapon", UNIT, 'Label = "Range", DummyWeapon = true', 'Label = "Range"'),
    ("enhancement-in-script", SCRIPT, 'enh == "Gun"', 'enh == "Typo"'),
    ("enhancement-in-script", SCRIPT, 'HasEnhancement("Gun")', 'HasEnhancement("Typo")'),
    ("upgrade", "units/UEB0201/UEB0201_unit.bp", 'UpgradesTo = "ueb0301"', 'UpgradesTo = "uel0001"'),
    ("upgrade", "units/UEB0201/UEB0201_unit.bp", 'UpgradesTo = "ueb0301"', 'UpgradesTo = "typo"'),
    ("icon", UNIT, "icon_factory", "icon_typo"),
    ("script", SCRIPT, "TypeClass = UEB0301", "TypeClas = UEB0301"),
    ("script", PROJECTILE, 'ScriptClass = "Shell"', 'ScriptClass = "Typo"'),
    ("script", PROJECTILE, "/lua/shells.lua", "/lua/typo.lua"),
]


def findings(files: dict[str, str]) -> list[Finding]:
    with TemporaryRepository(files) as repository:
        blueprints = Blueprints(Environment(repository))
        blueprints.game_files = {"textures/particles/smoke.dds"}
        return check_blueprints.check(blueprints)


class CheckBlueprints(unittest.TestCase):
    def test_correct(self):
        self.assertEqual(findings(FILES), [])

    def test_mistakes(self):
        self.assertEqual({rule for rule, *_ in MISTAKES}, set(check_blueprints.RULES))
        for rule, path, old, new in MISTAKES:
            with self.subTest(rule=rule, new=new):
                self.assertIn(old, FILES[path])
                text = FILES[path].replace(old, new, 1)
                found = {(finding.rule, finding.file) for finding in findings(FILES | {path: text})}
                self.assertEqual(found, {(rule, path)})

    def test_lines(self):
        text = FILES[UNIT].replace('Label = "Range"', 'Label = "Main"')
        self.assertEqual([finding.line for finding in findings(FILES | {UNIT: text})], [18])

    def test_dummy_weapon_in_front_of_a_weapon(self):
        text = FILES[UNIT].replace('Label = "Main"', 'DummyWeapon = true, Label = "Main"')
        self.assertEqual([(f.rule, f.line, f.subject) for f in findings(FILES | {UNIT: text})], [("weapon", 17, "Extra")])

    def test_weapon_that_never_fires_without_a_class(self):
        for rate, expected in ((0, []), (1, [("weapon", 18, "Range")])):
            with self.subTest(rate=rate):
                text = FILES[UNIT].replace("DummyWeapon = true", f"RateOfFire = {rate}")
                self.assertEqual([(f.rule, f.line, f.subject) for f in findings(FILES | {UNIT: text})], expected)

    def test_script_or_class_alone(self):
        script = PROJECTILE.replace("_proj.bp", "_script.lua")
        both = 'ScriptClass = "Shell",\n    ScriptModule = "/lua/shells.lua",'
        for fields, files, expected in (
            ('ScriptModule = "/lua/shells.lua",', {"lua/shells.lua": "TypeClass = 1\n"}, []),
            ('ScriptModule = "/lua/shells.lua",', {"lua/shells.lua": "Shell = 1\n"}, [(1, "TypeClass")]),
            ('ScriptClass = "Shell",', {script: "Shell = 1\n"}, []),
            ('ScriptClass = "Shell",', {script: "TypeClass = 1\n"}, [(2, "Shell")]),
            ('ScriptClass = "Shell",', {}, [(2, "shell01")]),
            ('ScriptClass = "Shell",', {script: "Shell = \n"}, []),  # the check of the Lua code reports it
        ):
            with self.subTest(fields=fields, files=files):
                found = findings(FILES | files | {PROJECTILE: FILES[PROJECTILE].replace(both, fields)})
                self.assertEqual([(f.rule, f.line, f.subject) for f in found], [("script", *place) for place in expected])

    def test_two_units_in_a_file(self):
        path = "units/UEB0201/UEB0201_unit.bp"
        first = 'UnitBlueprint{ BlueprintId = "UEB0202", Categories = { "TECH1", "TECH2" } }\n'
        found = findings(FILES | {path: first + FILES[path]})
        self.assertEqual([(f.rule, f.line) for f in found], [("tech-level", 1)])

    def test_missing_files(self):
        for path in ("units/UEB0201/UEB0201_script.lua", "textures/ui/common/icons/units/UEB0201_icon.dds"):
            with self.subTest(path=path):
                files = {name: text for name, text in FILES.items() if name != path}
                self.assertEqual([finding.file for finding in findings(files)], ["units/UEB0201/UEB0201_unit.bp"])


class GameFiles(unittest.TestCase):
    def test_write_and_read(self):
        with TemporaryRepository(FILES) as repository, tempfile.TemporaryDirectory() as game:
            os.mkdir(os.path.join(game, "gamedata"))
            with zipfile.ZipFile(os.path.join(game, "gamedata", "textures.scd"), "w") as archive:
                archive.writestr("Textures/Particles/Smoke.dds", "")
                archive.writestr("textures/particles/unused.dds", "")
                archive.writestr("effects/emitters/smoke_emit.bp", "")  # the repository has it as well
            original = check_blueprints.GAME_FILES
            check_blueprints.GAME_FILES = os.path.join(game, "list.txt")
            try:
                with contextlib.redirect_stdout(io.StringIO()):
                    self.assertEqual(check_blueprints.write_game_files(Blueprints(Environment(repository)), game), 0)
                self.assertEqual(
                    check_blueprints.read_game_files(check_blueprints.GAME_FILES), {"textures/particles/smoke.dds"}
                )
            finally:
                check_blueprints.GAME_FILES = original


if __name__ == "__main__":
    unittest.main()
