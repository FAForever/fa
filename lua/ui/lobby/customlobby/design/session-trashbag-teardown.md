# Session teardown via `Destroyable` singletons + a main trash bag

Status: **done** — every lobby-scoped resource is freed by `lobby.lua` `CloseLobby` (see
"Resolution of open decision #1" below); the catalogs, derived models and models sit in the session
bag. This doc keeps the pattern and the recipe for new resources.

## Problem

The custom lobby runs in the **persistent front-end Lua state**. That state is *not* reset when a
game launches in its own state. So anything we leave reachable after launch (or after leaving the
lobby) — a running `ForkThread`, a cached table, a model singleton — leaks for the **whole match**.
We need exactly one call that frees everything lobby-scoped.

A previous attempt used a strong list of teardown callbacks because `TrashBag` is **weak-valued**
(`__mode = 'v'`, see [`/lua/system/trashbag.lua`](/lua/system/trashbag.lua)) and so cannot hold a
bare `{ Destroy = fn }` disposable (it would be GC'd before teardown). That work was never committed.

## The pattern

Make each lobby-scoped resource a **real object** — a `ClassSimple` that implements `Destroy`
(the `Destroyable` interface) — and register it in **one session-lifetime `TrashBag`**. Then a
single `bag:Destroy()` frees the lot.

The weak-bag objection disappears: a weak bag only fails to hold things that nothing else
references. Each singleton is **pinned by its own module-level `Instance` local**, so the bag can
still reach it at teardown but is never the reason it survives GC. Make resources real objects,
pin them in their module local, drop them in the bag.

### The owner: `CustomLobbySession.lua`

A tiny module owning one session-lifetime bag:

- `GetTrash()` — hands every owner the same bag (lazily created).
- `Teardown()` — `bag:Destroy()` then start a fresh bag; idempotent.

`Teardown()` is called at three lifecycle points (all wired):

- top of `CreateLobby` (clean slate before building a new session),
- the leave path (escape handler in [`/lua/ui/lobby/lobby.lua`](/lua/ui/lobby/lobby.lua)),
- `OnGameLaunched` in [`CustomLobbyController.lua`](../CustomLobbyController.lua).

### The recipe (per resource)

1. Wrap the module state in a `ClassSimple` with an `__init` and a `Destroy`.
2. Forward-declare `local Instance` **above** the class so the class methods capture it as an
   upvalue (not a global — this trips `undefined-global` otherwise).
3. `Destroy`: idempotent (guard with a `Destroyed` flag), release real resources (kill threads,
   destroy the instance's own `Trash`), then `if Instance == self then Instance = nil end` so the
   next session rebuilds fresh.
4. `GetSingleton()` creates on first use and `CustomLobbySession.GetTrash():Add(Instance)`
   (self-registration), so it re-registers in each new session's bag.
5. Keep the public module functions as **thin facades** over the singleton so callers don't change
   (decision below).

### Worked example: the map catalog

[`mapselect/CustomLobbyMapCatalog.lua`](../mapselect/CustomLobbyMapCatalog.lua) is the reference
implementation. `UICustomLobbyMapCatalog : Destroyable`:

- `Destroy()` kills the in-flight load thread, drops the caches, destroys its own `Trash` (which
  frees the `Scenarios` LazyVar), and nils the module singleton.
- The load thread is tracked on `self.Worker` (**not** in the trash) so `Refresh()` can kill it
  while keeping the **same** `Scenarios` LazyVar — replacing the LazyVar would orphan the dialog's
  `Derive` subscribers.
- The module functions (`LoadInfo`, `LoadSave`, `GetScenarios`, …) are thin facades; the five call
  sites are untouched.

## Open decisions (settle before converting the interface)

1. **Teardown ordering — the main risk.** A flat `TrashBag` destroys in arbitrary order
   (`for k, trash in self`). Fine while resources are independent (today). But once the
   **interface** and the **models** are both in the bag, the UI's `Derive` observers point at the
   models' LazyVars. If a model is destroyed before the UI, an observer could fire into freed
   state. *Probably* safe — destroying a control empties its own trash, severing its observers, so
   the dependency edge is cut from whichever side dies first — but the old design used LIFO
   deliberately. **Decide:** either prove edge-severing makes order irrelevant, or keep the
   interface out of the shared bag and have it own its teardown (registering only a "nil my
   singleton" disposable).

2. **Facade: permanent or migration shim?** The catalog now has two surfaces — `Catalog:LoadInfo()`
   (object) and module `LoadInfo()` (delegating). Keeping it stabilises call sites; dropping it
   (`GetSingleton():LoadInfo()`) removes a layer but touches callers. Current lean: **keep** for
   query-style services like the catalog.

3. **✅ Resolved (implemented). Models keep free-function writers; `Destroy` is thin.** The three
   models are now `ClassSimple : Destroyable` instances, but their writers stay **free functions**
   (`SetPlayer(model, …)` — the documented autolobby idiom; *not* converted to methods), and `Destroy`
   is **thin**: nil the module singleton and let the LazyVars GC once the views observing them are torn
   down (no own `Trash` proactively freeing them — see #1, the interface isn't in the bag yet).
   "Service" singletons (catalog / derived models: real methods, own `Trash` that frees its resources)
   and "data" singletons (these models: free-function writers + thin `Destroy`) legitimately differ in
   shape.

### Minor wrinkles (non-blocking)

- Self-registration gives `GetSingleton()` a first-access side effect (mutates the session bag).
  Harmless given `Teardown()` is the clean-slate; a singleton touched before `CreateLobby` just gets
  rebuilt.
- Hot-reload: if the load thread is mid-stream when the file is saved, the old instance lives on
  (the thread is a GC root) streaming into a dead LazyVar until it finishes. Dev-only; the explicit
  `Destroy` gives us a hook if it ever matters.

## Rollout order (proposed)

1. ✅ Map catalog (done — reference implementation).
2. ✅ **All five derived models** ([`models/derived/`](../models/derived/CLAUDE.md)) — done. Each is a
   `ClassSimple : Destroyable` whose own `Trash` owns its published LazyVar(s) + its observer(s),
   registered in the session bag on first access, with an idempotent `Destroy` that severs the
   subscriptions and nils the module singleton; `OnReload` destroys-then-rebuilds. Per-session state
   that used to be module-locals moved onto the instance: scenario `self.LoadedFile`; restrictions
   `self.LoadedSignature`; mods `self.LoadedSignature` (it gained the dedup it lacked, via
   `table.concatkeys`); slots `self.LoadedSignature` + `self.LoadedTeamsSignature` + `self.Observers`;
   options `self.Schema` + `self.SchemaKey` (the cached schema). The set-based dedup uses stock
   `utils.lua` (`table.concatkeys` / `table.sorted` + `table.concat`) — no bespoke helper.
3. ✅ The three authoritative models (Launch / Session / Local) — done. Each is a
   `ClassSimple : Destroyable` registered in the session bag; per open decision #3 the **write helpers
   stay free functions** and `Destroy` is **thin** — it nils the module singleton and lets the LazyVars
   GC once the views observing them are torn down. (We deliberately do *not* give them an own `Trash`
   that proactively destroys the LazyVars: the interface that subscribes to them isn't in the bag yet
   (#5 below), so destroying them on `Teardown` could fire an observer into freed state. The thin
   teardown sidesteps the ordering risk in open decision #1.)
4. ✅ The mod catalog — done, mirrors the map catalog (own `Worker` killed on `Refresh` / `Destroy`,
   facades kept).
5. ~~`CustomLobbyRules` map-dimension cache.~~ — N/A: `CustomLobbyRules` is now a **pure, stateless** kernel (all inputs passed in; the cached map-dimension lookup is gone), so it holds nothing to tear down.
6. ✅ The interface + performance popover — resolved by keeping them **out** of the bag (below); the
   popover gained a `Destroy()`.
7. ✅ The lobby instance — likewise kept out of the bag, destroyed by `CloseLobby` in a fixed order.

## Resolution of open decision #1 (2026-11-25)

The interface and the engine lobby object stay **out** of the shared bag. `lobby.lua` `CloseLobby`,
the one exit used both on leave and on launch, frees everything in a fixed order: every frame-0
window (the dialogs, the balance preview, the context menu, the slot picker, the performance popover,
the controller's own prompts via `CloseDialogs`), then the interface (`DestroySingleton`), then the
lobby object (its `Trash` holds the lobby threads), then `CustomLobbySession.Teardown()` for the bag.
Views go before the models they observe, so no observer can fire into freed state — no need to prove
that edge-severing makes the bag's arbitrary order safe. Before this, the leave path did not destroy
the interface at all, and dialogs open at launch stayed on frame 0 through the match.
