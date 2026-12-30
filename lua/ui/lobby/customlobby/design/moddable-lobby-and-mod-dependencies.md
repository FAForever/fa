# Design note: a moddable lobby UI, and the mod-dependency rework (L184, L190)

Two wishes from Jip's list. **Both are built** (2026-12); the reasoning below is the original plan, kept
for its background. What the code does:

- **L184:** [`CustomLobbyExtensions`](../CustomLobbyExtensions.lua) has `AddSocialTab`, `AddSlotMenuItem`,
  `AddChatCommand` and `AddMessageType` (with `Broadcast` and `Send`, for players who have the same mod);
  its header documents the fields. A mod doesn't import it: UI mods' hooks don't
  apply to the menus, so the lobby runs `lua/ui/lobby/lobbyextensions.lua` of every active UI mod with
  those functions as globals. A tool-strip point is not offered.
- **L190:** [`/lua/system/ModDependencies.lua`](/lua/system/ModDependencies.lua) looks up a missing
  required uid by the name in the mod's `requiresNames`, not by name + author as planned: that name is
  what the mod's author wrote down. A version-independent mod id remains a matter for the vault.

---

## 1. A moddable lobby UI (L184)

> *As a modder, I want a moddable lobby UI, so that the lobby can be extended/customised by mods.*

### What "moddable" should mean here

The legacy lobby was moddable only by accident — mods monkey-patched `lobby.lua` globals, which is
exactly the fragility this rebuild set out to kill. So the goal is **not** "let mods reach into the
internals", it is **defined extension points**: a small, stable surface a UI mod can register against,
so the lobby stays a reactive-MVC whole and a mod can't corrupt the synced state.

The rebuild is already shaped for this, because the hard boundaries exist:

- **The controller is the only writer of the synced models.** A mod must never write them directly;
  it goes through the existing host-authoritative *intents* (`RequestSetGameOptions`, `RequestChat`,
  …). That is the authorisation boundary, already enforced.
- **Views only read models via `Derive`.** A mod-provided view is just another subscriber — it can
  read the derived models and render, with no special access.
- **Several subsystems are already declarative lists**, which is where extension points are cheap:
  the slot context menu (`CustomLobbyMenus.BuildSlotMenu`), the chat command registry
  (`social/commands/`), the tab lists (`CustomLobbyTabs`), the preview tool strip, the slot header
  tool strip.

### Proposed shape: a `CustomLobbyExtensions` registry

A single module mods import at lobby-load to register against named extension points. Each point is a
list the lobby already builds; registration appends to it. Strawman API:

```lua
local Ext = import("/lua/ui/lobby/customlobby/customlobbyextensions.lua")

-- a new bottom-left tab (same {Label, Create, Badge?} contract CustomLobbyTabs already takes)
Ext.AddSocialTab({ Label = "My Mod", Create = function(parent) ... end })

-- a slot context-menu item (same {label, when(ctx), action(ctx)} shape BuildSlotMenu filters)
Ext.AddSlotMenuItem({ label = "Poke", when = function(ctx) return ctx.player end,
                      action = function(ctx) ... end })

-- a chat slash-command (delegates to the existing CustomLobbyChatCommandRegistry)
Ext.AddChatCommand("roll", { Accept = ..., Execute = ... })
```

Internally each `Add*` just pushes onto the list the relevant builder already reads, so there is
**no new rendering path** — the lobby's own components render the merged list. The registry is
per-session reference data (like the catalogs), cleared on `Teardown()`.

### What's in scope to build now vs. later

- **In scope, low-risk, do first (a thin slice):** the chat-command extension point is almost free —
  `CustomLobbyChatCommandRegistry.Register` already exists and is how the builtins install. A public
  `CustomLobbyExtensions.AddChatCommand` that forwards to it, plus a documented load hook, is a
  self-contained first delivery that proves the pattern without touching synced state.
- **Needs Jip's agreement (shape + support commitment):** the tab / menu / tool-strip points. They're
  straightforward technically, but each one is a **public API we'd have to keep stable** for modders —
  that's a maintenance commitment, and which points to expose (and their exact `ctx` shape) is Jip's
  call, not something to freeze unilaterally.
- **Explicitly out of scope:** letting mods replace or re-layout core components, or write the models.
  That reopens the fragility the rebuild removed; mods compose at the defined points, they don't
  rewrite the lobby.

**Recommendation:** land only the chat-command point now (it's genuinely in-scope and reuses an
existing registry), and bring the tab/menu API to Jip as a proposal before building it.

---

## 2. Mod-dependency management off singular version UUIDs (L190)

> *As a developer, I want mod-dependency management reworked in the lobby frontend so it no longer
> keys off singular version UUIDs, so that the dependency system is fixed at the source.*

### The problem

A FAF mod is identified by a **version UUID** — a uid that changes with each released version. Mod
dependencies are declared as `conflicts` / `requires` lists of those version uids
(`/lua/mods.lua`, `/lua/ui/modutilities.lua` `ResolveEnable`/`ResolveDisable`). So "Mod A needs Mod B"
is pinned to *one specific version* of B: install a newer B and the dependency silently stops
resolving, because the uid no longer matches. The dependency graph is keyed on the wrong identity.

### Why this is bigger than the lobby

`ResolveEnable` / `ResolveDisable` live in **`/lua/ui/modutilities.lua`**, shared with the rest of the
client, and the uid-keyed dependency *data* is written by mod authors in their `mod_info.lua` and
consumed across the game + the server's mod vault. The lobby's mod manager is only a *consumer*. So a
true fix ("fixed at the source") is a **cross-cutting change to the mod identity model** — a mod needs
a stable identity (e.g. a name/author key, or a dedicated non-version id) that dependencies key on,
with a version as a separate field. That is not a lobby-frontend change; it reaches mod_info authoring,
`mods.lua`, the vault and the server.

### What the lobby frontend *can* do without the source change

Make the lobby's resolution **tolerant** of version drift, as a stopgap that improves the symptom:

- When resolving a `requires`/`conflicts` uid that isn't installed, **fall back to matching by the
  mod's stable fields** (name + author) across the installed set, so "requires B v1" still finds
  "B v2". `ModUtilities` already has the full mod list to match against.
- Surface an **unresolved dependency** in the mod dialog's detail panel (it already shows the
  dependencies section) with a clear "needs B (not installed / only a different version)" line,
  instead of silently enabling a broken set.

Both are lobby-local, read-only over the mod catalog, and don't change the mod identity model — so
they're safe to build. They do **not** satisfy L190's "fixed at the source"; they make the lobby
degrade gracefully until the identity rework happens upstream.

### Recommendation

- **Build (lobby-scoped, safe):** name+author fallback matching in the lobby's dependency resolution,
  plus an unresolved-dependency marker in the mod detail panel. Scope it as its own slice.
- **Do not build here (needs Jip + a cross-repo plan):** the actual identity rework. Record it as an
  upstream task; the lobby fix above is the frontend's share, and the "at the source" part is a
  `mods.lua` / mod_info / vault / server change to agree with Jip first.

Neither part of L190 is landed by this note; the tolerant-resolution slice is the only part that is
clearly in the lobby's remit, and even that waits on confirming the name+author pair is the right
stable key with Jip (some mods share names across authors).
