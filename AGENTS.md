# Forged Alliance Forever: Game Code

This repository is the Lua game code (plus blueprints, effects, textures, localization) for [FAF](https://www.faforever.com/), the community continuation of *Supreme Commander: Forged Alliance*. The C++ engine is closed-source. There is no build step: the game loads these files from archives or straight from disk.

## Where to look

The guides for coding agents are in [agents/](agents/). Before working in a path below, read its guide: nothing loads them automatically. Before editing this file or a guide, read [editing-guides.md](agents/editing-guides.md).

| Path | Contents | Guide |
|---|---|---|
| `lua/sim/` | Simulation: units, weapons, projectiles, buffs, damage, navigation. Sim files outside it too | [sim.md](agents/sim.md) |
| `lua/ui/` | All UI. `lua/maui/` has the primitives it builds on | [ui.md](agents/ui.md). Chat: [chat.md](agents/chat.md), [chat-layout.md](agents/chat-layout.md) |
| `lua/system/` | Runtime: `import`, classes, blueprint loading, `config.lua` | [system.md](agents/system.md): Lua states, entry points, module scope, globals |
| `lua/` (top level) | Faction class libraries, `defaultunits.lua`, effects, scenario framework, AI brain, sync | [sim.md](agents/sim.md) |
| `lua/AI/`, `lua/aibrains/` | AI. `lua/aibrains/components/` holds the components of every army's brain, human ones included | Components: [sim.md](agents/sim.md) |
| `units/<ID>/` | Unit blueprints and scripts | [units.md](agents/units.md). Unit IDs by name, tech and role: [unit-names.md](agents/unit-names.md) |
| `engine/` | Annotation-only stubs of engine globals and `moho.*` classes. Never loaded | [engine.md](agents/engine.md) |
| `projectiles/`, `effects/`, `env/`, `meshes/`, `textures/` | Assets FAF adds or changes | |
| `loc/<LANG>/` | Localization. Use `<LOC key>fallback` in user-facing text | |
| `schook/` | Empty placeholders that blank out base game hooks. Edit the file under `lua/` instead | |
| `changelog/snippets/`, `docs/` | Changelog snippets, dev docs site | |

Applies everywhere: [annotation.md](annotation.md) (annotation and comment style), [performance.md](agents/performance.md) (hot paths in sim and UI), [in-game-testing.md](agents/in-game-testing.md) (test procedures), [CONTRIBUTING.md](CONTRIBUTING.md) (PR process).

## Lua dialect

GPG-modified **LuaPlus 5.0**, not 5.1+. [Details](docs/development-start-here/lua-syntax.md).

- `^` is bitwise XOR; use `math.pow`. `|`, `&`, `<<`, `>>` are bitwise.
- `#` starts a comment, so there is no `#t`. Use `table.getn` / `table.getsize`. Varargs use `arg` (`arg.n`).
- `!=` works as `~=`. Avoid it and `#` comments in new code. `continue` works in loops.
- `{&h &a}` pre-allocates hash and array slots ([performance.md](agents/performance.md#allocations)).
- **Indexing `nil` returns `nil`.** `t.a.b` is `nil` when `t.a` is missing, and the repo relies on this. Don't add `and` guards or treat such chains as bugs. Calling `nil` and `t[nil] = v` still error, and so do `for k, v in nil` and `table.getn(nil)`. `table.getsize(nil)` is `0` and `table.empty(nil)` is `true`.
- `io` and `os` exist only in the init context. No `require` or C modules.
- The init files (`init_*.lua`) can use only the globals in [init_data.md](init_data.md). There is no `ConExecute`, and `import` returns `false`.
- NaN fails every comparison, so a guard like `if x < 0` lets it through. Use `if not (x >= 0)` when a value can be NaN, such as one computed from player input.
- `<` and `>` between different types don't error: `nil < 1` is `true`. Check for `nil` explicitly.
- Closures made in a loop share the loop variable, and after a `for ... in` loop it reads `nil`. Copy it to a `local` inside the loop.
- A thread can't yield inside `pcall` or a metamethod. `WaitSeconds` and the other waits there fail with "attempt to yield across metamethod/C-call boundary". Wait outside the `pcall`.

### Runtime changes to Lua behavior

[lua/system/config.lua](lua/system/config.lua) changes how code fails, in every state except init ([details](agents/system.md#runtime-changes-to-lua-behavior)):

- Reading an undefined global errors. Probe optional globals and context-specific engine functions with `rawget(_G, "Name")`.
- Setting a field on `nil`, a boolean, number, string or thread errors.
- `math.random` is the engine's `Random`, which is sim-safe.
- `EmptyTable` is a shared global: never write to it or `setmetatable` it, and return a fresh `{}` when the caller may modify the result ([details](agents/system.md#emptytable)).

## Modules and imports

- `import("/lua/path/file.lua")` with absolute paths. The filesystem is case-insensitive, but lower-case is preferred.
- Top-level assignments in an imported file are module fields, not globals. Use `import` and module scope in new code. Add a state global only when every file in that state needs it ([details](agents/system.md#module-scope-vs-lua-state-globals)).
- Don't use `lazyimport`: hot reload skips its importers, and it breaks mod hooks ([#4484](https://github.com/FAForever/fa/pull/4484), [#4612](https://github.com/FAForever/fa/pull/4612)).

## Lua contexts

The init, blueprint loading, main menu UI, session UI and sim states are isolated: code in one can't see the others' globals. Engine functions are declared per context in `engine/` (`Core.lua` shared, `Sim.lua`, `User.lua`). Entry points and init files: [system.md](agents/system.md#lua-contexts).

Some functions have another name in each state, such as `GetGameTick()` in the sim and `GameTick()` in the UI. Before calling an engine function, even in a debug `LOG`, check that `Core.lua` or the stub file of the state you're writing for declares it.

### Determinism and desyncs

**The sim runs in lockstep on every client.** Anything in sim code that differs between clients desyncs the game.

- UI → sim: [lua/SimCallbacks.lua](lua/SimCallbacks.lua). Validate every argument: callbacks are player input and can be forged.
- Sim → UI: the `Sync` table ([lua/SimSync.lua](lua/SimSync.lua) → [lua/UserSync.lua](lua/UserSync.lua)).
- `GetFocusArmy()`, `DebugGetSelection()`, `SelectedUnit()` and `GetSystemTimeSecondsOnlyForProfileUse()` differ per client. Use them only to pick what to send to the local UI.
- `pairs`/`next` order over table, function or userdata keys (units) differs between clients. Key entity tables by `entity.EntityId`.

Debugging one: [system.md](agents/system.md#debugging-a-desync).

## Classes

Use the typed constructors from [lua/system/class.lua](lua/system/class.lua) (`ClassUnit`, `ClassWeapon`, `ClassProjectile`, `ClassShield`, `ClassUI`, `ClassSimple`, …), not plain `Class`. Call base methods explicitly (`Base.Method(self, ...)`); there is no `super`. Put per-instance threads, emitters and entities in `self.Trash`. Unit scripts set `TypeClass`. Table literals in a class body are shared by every instance, so create per-instance tables in `__init` or `OnCreate` (`OnPreCreate` for units).

## Blueprints

`*.bp` files are Lua table constructors, post-processed at load by [lua/system/Blueprints.lua](lua/system/Blueprints.lua). Read them through `self.Blueprint` or `__blueprints[id]`, and never mutate one at runtime: every instance shares it.

## Performance

Large games run thousands of units, and UI code often runs every frame. Upvalue globals and methods at file scope, loop arrays with a numeric `for`, and avoid allocations and category expressions in hot paths. Read [performance.md](agents/performance.md) before writing or changing a hot path.

## Code style

- Annotate everything new ([annotation.md](annotation.md)): typed `@param`/`@return`, `---@field` for every class field, and a `---` description unless it would only repeat the name.
- Comments only say what the code doesn't show: engine behavior, non-obvious reasons, easy mistakes, hooks. Don't repeat names or code, list callers, or describe the change. Keep them short and declarative, with no period at the end and no em-dashes. Before finishing, reread your comments and cut them ([details](annotation.md#comment-style)).
- In comments, docs, and commit messages, use the serial (Oxford) comma in lists of three or more: `units, weapons, and projectiles`, not `units, weapons and projectiles`.
- To check a unit for one category, read `unit.Blueprint.CategoriesHash.EXTERNALFACTORYUNIT`, not `EntityCategoryContains(categories.EXTERNALFACTORYUNIT, unit)`. Use `EntityCategoryContains` for category expressions such as `categories.AIR * categories.TECH3`.
- 4-space indentation. Match the surrounding code, and don't reformat code you aren't changing.
- In docs, link the file and name the function or field. Line-number links go stale with any edit.

## Testing and verification

The tests need the FAF Lua interpreter ([FAForever/lua-lang](https://github.com/FAForever/lua-lang)); standard Lua won't parse this code.

```bash
bash ./tests/run-syntax-test.sh      # luac -p over .lua and .bp files
bash ./tests/run-utility-tests.sh    # the tests/utility specs listed in the script: add new ones there
bash ./tests/run-blueprint-tests.sh  # sanity checks on units/*/*.bp
```

Files using `{&h &a}` must be added to the skip list in `run-syntax-test.sh`.

Real verification means running the game ([setup](docs/development/setup.md)): copy `setup/bin/init_local_development.lua` into the FAF client's `bin` folder, set `locationOfRepository`, and launch `ForgedAlliance.exe /init "init_local_development.lua" /EnableDiskWatch /showlog /nomovie`. Check the moho log for Lua errors. When you can't run the game, say so and write a test procedure following [in-game-testing.md](agents/in-game-testing.md).

## Branches, PRs, changelog

- PRs target **`develop`**. Commit subjects: imperative, under 80 characters, no trailing period.
- Keep refactors and each functional change in separate commits or PRs, and propose commits to the user that way.
- Every PR needs `changelog/snippets/<category>.<PR number>.md`, written for players. Categories: `graphics`, `ai`, `performance`, `balance`, `features`, `fix`, `other` ([details](docs/development-changelog.md)). Snippets reference only PR numbers. Link issues in the PR description with a closing keyword (`Fixes #1234`).
- Add the snippet before opening the PR, named with the predicted PR number (one above the newest issue or PR), and check the number after opening. Otherwise the PR preparation workflow ([pr-preparation.yaml](.github/workflows/pr-preparation.yaml)) adds a template and turns the PR into a draft.
- Open PRs with the label that matches the snippet category. The workflow names its template after it: `type: bug` for `fix`, `area: graphics`, `area: AI`, `area: balance idea` for `balance`, and `area: documentation` or `area: tooling` for `other`. `features` and `performance` have no label, so rename the `category.<PR number>.md` it adds. The workflow checks them in the order graphics, AI, balance, documentation/tooling, bug, so don't add a label that would come first by mistake.
- A PR that fixes or changes an earlier PR that is not released yet (its snippet is still in `changelog/snippets/`) adds its number to that snippet, and updates the snippet text if needed, instead of adding its own: `(#7185, #7333)` ([details](docs/development-changelog.md#follow-up-pull-requests)).
- Balance changes need balance team sign-off, and features need discussion first ([CONTRIBUTING.md](CONTRIBUTING.md)).
- Force-pushing shared branches, including the `staging/*` test deploys ([in-game-testing.md](agents/in-game-testing.md#testing-in-live-games)), only when the user asks.

## Gotchas

- Mods and [co-op](https://github.com/FAForever/fa-coop) hook these files. Renaming or removing a public function, field or module path breaks them silently. Prefer adding, and keep `---@deprecated` aliases when renaming.
- **Not every asset is in the repo.** The base game's `units.scd`, `textures.scd` and other archives are still mounted (`allowedAssetsScd` in [init_faf.lua](init_faf.lua)). A path with no file here usually comes from them. Don't "fix" or delete it.
- If an engine function isn't in `engine/`, it doesn't exist. Don't assume a convenient one does. Some globals, such as `WaitSeconds`, are defined in Lua instead ([simInit.lua](lua/simInit.lua), [userInit.lua](lua/userInit.lua)).
- **[faf-re](https://github.com/Draiget/faf-re)** is an incomplete decompilation of the engine. Use it only as a last resort, when the stubs and docs are missing details or contradict observed results. Its code is evidence, not proof. Say so when a conclusion depends on it.

## Personal notes

Notes about one person or machine, such as the path to their FAF client or repository, or their workflow preferences, don't go in the tracked guides. In Claude Code, write them to `CLAUDE.local.md` at the repository root. It is gitignored and loads with `CLAUDE.md`. Each git worktree has its own copy, so notes shared across worktrees go in a file under `~/.claude/`, imported from `CLAUDE.local.md` with `@~/.claude/<file>.md`. In other harnesses, use their personal or global instructions file.
