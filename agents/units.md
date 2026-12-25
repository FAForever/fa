# Units

Unit blueprints and unit scripts. Read the root [AGENTS.md](../AGENTS.md) first: [Classes](../AGENTS.md#classes), [Blueprints](../AGENTS.md#blueprints) and [Gotchas](../AGENTS.md#gotchas) apply here and are not repeated.

## Folder layout

- `units/<ID>/<ID>_unit.bp`: the unit blueprint. The unit ID is the lowercased file name without `_unit.bp` (`SetShortId` in [Blueprints.lua](../lua/system/Blueprints.lua)).
- `units/<ID>/<ID>_script.lua`: the unit class.
- Meshes, animations and textures are in the unit folder only when FAF adds or changes them. The rest come from the mounted `units.scd` archive (see root [Gotchas](../AGENTS.md#gotchas)).
- Folder names are uppercase, and some file names vary in case (`XRL0302_Script.lua`). The engine's filesystem is case-insensitive.

## Unit IDs

The letters are prefix, faction, then type. Examples: `UEL0001` (UEF land ACU), `XSL0001` (Seraphim ACU), `UEB0101` (UEF T1 land factory). To find the ID of a unit by name, tech or role, search [unit-names.md](unit-names.md), and rerun [scripts/generate-unit-names.py](../scripts/generate-unit-names.py) after adding, removing or renaming a unit.

| Position | Values |
|---|---|
| Prefix | `u` original game, `x` Forged Alliance. Other prefixes (`d`, `z`, `o`) mark later or special-purpose units |
| Faction | `a` Aeon, `e` UEF, `r` Cybran, `s` Seraphim |
| Type | `l` land, `a` air, `s` sea, `b` building, `c` civilian |

The digits loosely group units by role and tech level, with many exceptions (`UEL0201`, the Striker, is `TECH1`). Read `Categories`, not the ID.

## Blueprints

A `.bp` file is a call to `UnitBlueprint { ... }`. Field types and docs are in [engine/Core/Blueprints/UnitBlueprint.lua](../engine/Core/Blueprints/UnitBlueprint.lua). Main sections: `General` (`FactionName`, `CommandCaps`, `UnitName`), `Categories`, `Defense` (`Health`, `MaxHealth`, `ArmorType`, `Shield`), `Economy` (costs, `BuildTime`, `BuildRate`), `Physics` (`MotionType`, speeds), `Intel`, `Weapon` (array of weapons, each with a `Label`), `Display`, `Audio`, `Wreckage`, `Enhancements`.

Display strings use `<LOC key>fallback`. The keys live in [loc/US/strings_db.lua](../loc/US/strings_db.lua) (`url0107_name`, `url0107_desc`), and the longer unit descriptions in [lua/ui/help/unitdescription.lua](../lua/ui/help/unitdescription.lua).

### Values computed at load

[Blueprints.lua](../lua/system/Blueprints.lua) and the `blueprints-*.lua` files overwrite or add these. Don't hand-tune them in a blueprint:

- `BlueprintId`, `CategoriesHash`, `TechCategory`, `LayerCategory`, `FactionCategory`, `SizeVolume`, `VetThresholds`, `VetEnabled`, `Intel.State`.
- `OVERLAY*` and `WEAK*` categories, from weapon range categories and DPS ([blueprints-units.lua](../lua/system/blueprints-units.lua)). The range overlays draw only for units with the matching `OVERLAY*` category ([rangeoverlayparams.lua](../lua/ui/game/rangeoverlayparams.lua)).
- `Defense.*ThreatLevel`, unless `Defense.SkipDynamicThreatCalculations` is set ([blueprints-ai.lua](../lua/system/blueprints-ai.lua)).
- `Display.Mesh.LODs[*].LODCutoff`, from the unit size ([blueprints-lod.lua](../lua/system/blueprints-lod.lua)).
- Defaults when unset: `AI.GuardScanRadius`, `Physics.TransportSpeedReduction`, `Interface.HelpText`, and the weapon fields `TargetCheckInterval`, `TrackingRadius` and `AlwaysRecheckTarget` ([blueprints-weapons.lua](../lua/system/blueprints-weapons.lua)). Setting them in the blueprint overrides the default, except on death weapons, countermeasures, and `ManualFire` weapons. Those weapon fields get fixed values there, apart from the `TargetCheckInterval` of countermeasures.
- `Footprint` of most air units (not experimentals or transports), set by unit type and capped by tech level.

To generate new unit blueprints at load, add them in `PostModBlueprints` in [Blueprints.lua](../lua/system/Blueprints.lua) right after `HandleUnitWithBuildPresets`, so the steps after it process them too. Copy an existing blueprint, or set `BlueprintId`, `Categories`, and `CategoriesHash` yourself, since the hash is already built at that point. `HandleUnitWithBuildPresets` is an example.

### Categories

`Categories` is an array of uppercase strings. Code tests a single category through `bp.CategoriesHash.X`, and a category expression through `EntityCategoryContains`. Build options come from `BUILTBYTIER1FACTORY`-style categories matched against the builder's `Economy.BuildableCategory`.

### Formatting

Keys are in alphabetical order (with `Description` usually first), strings in double quotes, one `Sound { ... }` per line in `Audio`. Match the file you edit rather than reformatting it. Write rates of fire as `RateOfFire = 10/3, --10/integer interval in ticks`. The weapon fires every 3 ticks, and the test below rejects rates above 0.74 that the tick rate can't produce.

## Scripts

```lua
local CWalkingLandUnit = import("/lua/cybranunits.lua").CWalkingLandUnit
local CDFLaserHeavyWeapon = import("/lua/cybranweapons.lua").CDFLaserHeavyWeapon

---@class URL0107 : CWalkingLandUnit
URL0107 = ClassUnit(CWalkingLandUnit) {
    Weapons = {
        LaserArms = ClassWeapon(CDFLaserHeavyWeapon) {},
    },
}
TypeClass = URL0107
```

- Inherit from the faction class libraries: `terranunits.lua`, `aeonunits.lua`, `cybranunits.lua`, `seraphimunits.lua` (or [defaultunits.lua](../lua/defaultunits.lua)), with weapons from the matching `*weapons.lua`.
- The engine creates the unit from the blueprint's `ScriptModule` and `ScriptClass` when they are set, and from `TypeClass` in the script otherwise ([EntityBlueprint.lua](../engine/Core/Blueprints/EntityBlueprint.lua)).
- Keys of `Weapons` are blueprint weapon `Label`s. A blueprint weapon without a matching entry uses the base `Weapon` class (`GetWeaponClass` in [Unit.lua](../lua/sim/Unit.lua)).
- [UAB1103_script.lua](../units/UAB1103/UAB1103_script.lua) shows the current style: cached fields and upvalued engine functions ([performance.md](performance.md)).

## Balance and fix changes

A blueprint or script change can be a balance change, a bug fix, or both. A fix that changes gameplay noticeably (for example, how shields repair) gets a changelog snippet in both the `balance` and `fix` sections, so competitive players see it ([Branches, PRs, changelog](../AGENTS.md#branches-prs-changelog)). Put behavior shared by several units on their lowest common class ([sim.md](sim.md#class-chains)).

## Tests

[tests/blueprint/unit.spec.lua](../tests/blueprint/unit.spec.lua) (run by `run-blueprint-tests.sh`) checks:

- `VisionRadius` is a multiple of 2, and the other intel and stealth radii are multiples of 4 (the intel grid cell size).
- `RadarRadius` differs from `SonarRadius`, `RadarStealthFieldRadius`, `SonarStealthFieldRadius` and `CloakFieldRadius`, so the radar ring doesn't hide the others.
- `RateOfFire` and enhancement `NewRateOfFire` match a value the tick rate can produce. Rates of 0.74 and below aren't checked. Weapons with `DummyWeapon` are skipped.
- That spec keys units by `Description`, so units sharing a description (every "Land Factory") are only tested once.

## Unit data tooling

CI generates the unit wiki ([wiki/](../wiki/), with [BrewWikiGen](https://github.com/The-Balthazar/BrewWikiGen)) and [unitdb.faforever.com](https://unitdb.faforever.com) from these blueprints.
