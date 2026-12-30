# Sim: Units, Weapons and Projectiles

This guide covers working with simulation code: the class chains for units, weapons and projectiles, their lifecycle callbacks, threads, states, buffs and damage. It extends the root [AGENTS.md](../AGENTS.md). Read its [Determinism and desyncs](../AGENTS.md#determinism-and-desyncs), [Classes](../AGENTS.md#classes) and [Performance](../AGENTS.md#performance) sections first, and [performance.md](performance.md) before changing a hot path.

## Sim code outside `lua/sim/`

`lua/sim/` holds the base classes, but the `/lua` root mixes sim and UI files. A sim change often spans folders:

| Location | Contents |
|---|---|
| [../defaultunits.lua](../lua/defaultunits.lua), [defaultweapons.lua](../lua/sim/defaultweapons.lua), [DefaultProjectiles.lua](../lua/sim/DefaultProjectiles.lua) | Re-export hubs for the classes in `units/`, `weapons/` and `projectiles/`. Kept for backwards compatibility with mods and unit scripts |
| `../aeonunits.lua`, `../cybranweapons.lua`, `../seraphimprojectiles.lua`, … | Faction libraries. Most re-export the classes in `units/<faction>/`, `weapons/<faction>/` and `projectiles/<faction>/` |
| [../aibrain.lua](../lua/aibrain.lua) | `AIBrain`, one per army. Unit events such as `OnUnitKilled` and `OnUnitStopBeingBuilt` are forwarded to it |
| [../aibrains/components/](../lua/aibrains/components/) | Brain components. Most are mixed into every `AIBrain`, human armies included (storage, energy, jammers, factories, stats, chat): see the `AIBrain` class in `aibrain.lua` |
| [../SimCallbacks.lua](../lua/SimCallbacks.lua), [../SimSync.lua](../lua/SimSync.lua) | UI to sim and sim to UI boundaries. `SecureUnits` filters unit lists sent by a player |
| [../SimUtils.lua](../lua/SimUtils.lua) | Unit transfer between armies (`TransferUnitsOwnership`) |
| [../shield.lua](../lua/shield.lua), [../defaultcomponents.lua](../lua/defaultcomponents.lua) | `Shield` classes, and the `IntelComponent` / `VeterancyComponent` mixed into `Unit` |
| [../ScenarioFramework.lua](../lua/ScenarioFramework.lua), [ScenarioUtilities.lua](../lua/sim/ScenarioUtilities.lua) | Map and campaign scripting helpers |
| `/projectiles/<Name>/<Name>_script.lua` | Per-projectile classes. Unit scripts are covered in [units.md](units.md) |

## Class chains

Put a change on the lowest class that covers every unit it should affect. Changes in [Unit.lua](../lua/sim/Unit.lua) reach every unit, including mod units.

- **Units**: [Unit.lua](../lua/sim/Unit.lua) → [units/](../lua/sim/units/) base classes ([MobileUnit](../lua/sim/units/MobileUnit.lua) → [WalkingLandUnit](../lua/sim/units/WalkingLandUnit.lua) → [CommandUnit](../lua/sim/units/CommandUnit.lua) → [ACUUnit](../lua/sim/units/ACUUnit.lua); [StructureUnit](../lua/sim/units/StructureUnit.lua) → [FactoryUnit](../lua/sim/units/FactoryUnit.lua); …) → faction classes in `units/<faction>/` (e.g. [TLandUnit](../lua/sim/units/uef/TLandUnit.lua)) → `<ID>_script.lua`.
- **Weapons**: [weapon.lua](../lua/sim/weapon.lua) → [weapons/](../lua/sim/weapons/) (`DefaultProjectileWeapon`, `DefaultBeamWeapon`, `BareBonesWeapon`, …) → `weapons/<faction>/` → the `Weapons` table of a unit script, keyed by the blueprint weapon `Label`.
- **Projectiles**: [Projectile.lua](../lua/sim/Projectile.lua) → [projectiles/](../lua/sim/projectiles/) (`EmitterProjectile`, `SinglePolyTrailProjectile`, `NukeProjectile`, …) → `../<faction>projectiles.lua` → `<Name>_script.lua`.
- Mixins go in `components/` subfolders ([units/components/](../lua/sim/units/components/), [projectiles/components/](../lua/sim/projectiles/components/)) and are passed as extra bases: `ClassUnit(Unit, TreadComponent)`. When a mixin and another base both define a method, such as `OnLayerChange`, the class must define it too and call both.
- Import a base class from its own file in new code. Keep the faction library exports when moving a class, since unit scripts import from them.

## Lifecycle

- **Unit creation**: `OnPreCreate` creates `self.Trash` and the [cached fields](#cached-fields). Weapons run their `OnCreate` before the unit's `OnCreate`, so anything a weapon reads from the unit must be set in `OnPreCreate`. `OnLayerChange` also runs before `OnCreate`, with `old == 'None'`.
- **Construction**: `OnStartBeingBuilt` → `OnBeingBuiltProgress` → `OnStopBeingBuilt` (or `OnFailedToBeBuilt`). `OnStopBeingBuilt` starts idle effects, intel and preset enhancements.
- **Death**: `DoTakeDamage` calls `Kill` at zero health → `OnKilled` (death weapon, veterancy, brain callback) forks `DeathThread` → `DestroyUnit` creates the wreck and calls `Destroy` → `OnDestroy` destroys `self.Trash` and enters `DeadState`. `Destroy` without `Kill` skips `OnKilled`.
- **Weapons** share the unit's `Trash`, so weapon threads end with the unit. **Projectiles** own a separate `Trash`. Impacts go through `OnImpact` → `DoDamage`.
- **Transfer** between armies replaces each unit with a new one ([TransferUnitsOwnership](../lua/SimUtils.lua)). Carry state over in `OnBeforeTransfer` and `OnAfterTransfer`, or with `AddTransferCallback`.

### Cached fields

Sim objects cache values as fields. Read these instead of calling the engine getter, which is slower:

| Field | Instead of | Set in |
|---|---|---|
| `self.Blueprint` | `self:GetBlueprint()` | `OnPreCreate` (units), `OnCreate` (weapons, projectiles, props) |
| `self.Army` | `self:GetArmy()` | `OnPreCreate` (units), `OnCreate` (weapons, projectiles) |
| `self.Brain` | `self:GetAIBrain()` | `OnPreCreate` (units), `OnCreate` (weapons) |
| `self.EntityId` | `self:GetEntityId()` | `OnPreCreate` (units), `OnCreate` (props) |
| `self.UnitId` | `self:GetUnitId()` | `OnPreCreate` (units) |
| `self.Layer` | `self:GetCurrentLayer()` | `OnLayerChange` (units) |
| `self.Launcher` | `self:GetLauncher()` | `OnCreate` (projectiles) |

## Threads

- `self:ForkThread(fn, ...)` on units, weapons and projectiles adds the thread to `self.Trash`, so it is killed on destroy. A bare `ForkThread` is not cleaned up.
- After `WaitTicks`, `WaitSeconds` or `WaitFor`, the entity may be gone. Check `IsDestroyed(self)` before calling engine methods on it. Examples: `DisabledWhileReloadingThread` in [weapon.lua](../lua/sim/weapon.lua), `RetargetThread` in [Projectile.lua](../lua/sim/Projectile.lua).
- Never keep a cached vector (such as the `cachedPosition` argument of `Projectile.DoDamage`) across a wait or pass it to a thread. It is overwritten by the next call.

### Order within a tick

From `Sim::AdvanceBeat` in the [faf-re](https://github.com/Draiget/faf-re) decompilation:

1. Player commands for the tick, including `SimCallback` handlers and `SimLua`.
2. Each army's tick, in army order: platoon cleanup, economy, then weapon targeting and firing (`OnGotTarget`, `OnLostTarget`, `OnFire`). Weapons fire before unit orders run. Effects between armies follow this order: overflow a later army shares with allies (`SetResourceSharing` in [CAiBrain.lua](../engine/Sim/CAiBrain.lua)) reaches an earlier army on the next tick.
3. Unit command tasks: script task `TaskTick`, build and reclaim callbacks.
4. Lua threads: everything started with `ForkThread`, including state `Main` threads.
5. Entity ticks: motion, projectile collisions and impacts, and the damage and kills they cause (`OnImpact`, `OnDamage`, `OnKilled`, `OnLayerChange`).
6. Intel: one army per tick updates its blips (`OnIntelChange`, and `OnDetectedBy` in [../defaultcomponents.lua](../lua/defaultcomponents.lua) `IntelComponent`).
7. Weapon cleanup for units killed this tick, then `OnDestroy` for every entity `Destroy()`ed this tick.
8. Sync to the UI. The engine deletes destroyed entities here, so `IsDestroyed` is true from the next tick.

A `ForkThread` from steps 1 to 4 runs in the same tick, because new threads go to the end of the thread list. One from step 5 or later first runs next tick. `WaitTicks(n)` with `n >= 2` waits `n - 1` ticks, and `WaitTicks(1)` waits 1. `WaitTicks(0)` continues in the same tick, a negative number raises an error, and without an argument it ends the thread. `WaitSeconds` adds 1 to make up for that. For an example of the order mattering, see the 1-tick gap between salvos at `RackSalvoFireReadyState` in [DefaultProjectileWeapon.lua](../lua/sim/weapons/DefaultProjectileWeapon.lua).

### Destroyed checks

- `unit:BeenDestroyed()` is true as soon as `Destroy()` is called.
- `unit.Dead` is set in the base `Unit.OnKilled`, so an override sees it only after calling the base. A unit destroyed without being killed (reclaimed, cancelled, `Destroy()` from script) gets it in `OnDestroy` at step 7.
- `IsDestroyed(obj)` is true once the engine deletes the C object at step 8, and accepts `nil`.

These aren't interchangeable: Lua running later in the tick of a direct `Destroy()` sees `BeenDestroyed()` true while `.Dead` and `IsDestroyed` are still false. From the next tick on, all three are true.

Engine methods keep working until step 8. After it, most error with "Game object has been destroyed", but `GetPosition` returns a zero vector. `BeenDestroyed()` itself is safe on a deleted entity, but not on `nil`. Use:

- `BeenDestroyed()` to skip work on an entity that is going away, including one destroyed earlier this tick. Effects, threads or orders started on it are lost at the end of the tick.
- `.Dead` to skip a unit that was killed. It is also true after `OnDestroy`, so it doesn't prove a kill: a cancelled or reclaimed unit has it too.
- `IsDestroyed(obj)` before calling methods after a wait, and on values that may be `nil`.

## States

`State { ... }` and `ChangeState(self, self.SomeState)` are defined in [../system/class.lua](../lua/system/class.lua). `ChangeState` calls `OnExitState`, swaps the instance's metatable to the state, calls `OnEnterState`, then forks the state's `Main` and kills the previous `Main` thread. Code after `ChangeState` still runs, even in that killed thread, until the thread waits, so return right after the call. Methods and fields defined in a state override the class's while it is active, e.g. each rack salvo state in [weapons/DefaultProjectileWeapon.lua](../lua/sim/weapons/DefaultProjectileWeapon.lua) sets its own `StateName`. Other examples: `IdleState`, `WorkingState` and `DeadState` in [Unit.lua](../lua/sim/Unit.lua), and the shield states in [../shield.lua](../lua/shield.lua).

## Damage and buffs

- [Buff.lua](../lua/sim/Buff.lua) applies buffs: `ApplyBuff`, `RemoveBuff`, `HasBuff`. Buffs are declared with `BuffBlueprint { ... }` in [BuffDefinitions.lua](../lua/sim/BuffDefinitions.lua), [AdjacencyBuffs.lua](../lua/sim/AdjacencyBuffs.lua), [CheatBuffs.lua](../lua/sim/CheatBuffs.lua) and [OpBuffDefinitions.lua](../lua/sim/OpBuffDefinitions.lua). Weapon blueprint `Buffs` travel with the damage table and apply on hit.
- A weapon builds a damage table from its blueprint and caches it ([weapon.lua](../lua/sim/weapon.lua) `GetDamageTable`). Projectiles use it as the metatable of their `DamageData`. Change damage through `AddDamageMod`, `AddDamageRadiusMod`, `DisableBuff` or `ReEnableBuff`, which invalidate the cache. Fields without such a function are changed by editing the cached table directly.
- [Projectile.lua](../lua/sim/Projectile.lua) `DoDamage` calls the engine's `Damage` / `DamageArea`, which call the target's `OnDamage`. On units, `OnDamage` routes to an active personal shield or to `DoTakeDamage`.
- `DamageArea` lets enemy bubble shields absorb damage through `OnGetDamageAbsorption` in [../shield.lua](../lua/shield.lua).
- Damage over time runs in threads from [DefaultDamage.lua](../lua/sim/DefaultDamage.lua) (`UnitDoTThread`, `AreaDoTThread`).

## Other subfolders

| Folder | Contents |
|---|---|
| [commands/](../lua/sim/commands/) | Multi-unit orders (copy and distribute queue, ringing, self-destruct, load in transport). Called from [../SimCallbacks.lua](../lua/SimCallbacks.lua) |
| [collisionBeams/](../lua/sim/collisionBeams/) | Collision beam classes used by beam weapons |
| [VictoryCondition/](../lua/sim/VictoryCondition/) | Victory condition classes |
| `NavGenerator.lua`, `NavUtils.lua`, `NavDebug/` | Navigation mesh and pathing queries |
| `*Manager.lua`, `Builder.lua` | AI managers. The rest of the AI is in `lua/AI/` and `lua/aibrains/` |

## Script tasks

[tasks/](../lua/sim/tasks/) holds `ScriptTask` subclasses ([ScriptTask.lua](../lua/sim/ScriptTask.lua)): custom orders. A UI command mode with `name = 'RULEUCC_Script'`, or `IssueScript` in sim code, names the task with `TaskName`, and the engine calls its `TaskTick`. The returned `TASKSTATUS` ([ScriptTask.lua](../lua/sim/ScriptTask.lua) documents each value) says how many ticks to wait before the next call, or that the task is done. Unlike a sim callback, the order's target goes through the engine's order system. Script orders are never drawn on the command graph, so they suit instant orders and orders that don't need a command-graph line. Examples: attack move (`OnScriptIssued` in [commandmode.lua](../lua/ui/game/commandmode.lua)) and [EnhanceTask.lua](../lua/sim/tasks/EnhanceTask.lua). There are few examples and mods can't easily add tasks, so treat new script tasks as experimental.
