# Custom-Game Lobby — User Stories

Companion to [`FEATURES.md`](FEATURES.md). Same A–Q structure, so each story
traces back to a catalogued feature. Format: **As a `<role>`, I want `<goal>`, so
that `<reason>`** — with *when/given* conditions where they matter.

Roles: **Host**, **Player** (human in a slot), **Observer**, **Joining client**
(connecting peer), **System** (automatic / engine-driven).

> **Progress** (updated as the [`customlobby/`](customlobby/CLAUDE.md) rebuild lands slices):
> ✅ done · 🟡 partial / works with gaps · ⬜ not started. Markers reflect the reactive-MVC
> rebuild, not the legacy `lobby.lua`. Offline launch now builds the full engine config
> (`BuildGameConfiguration` + `RequestLaunch`), so launch-time resolution counts as done. The
> GPGNet messages to the FAF client/server are implemented (`SyncLaunchInfoToServer`,
> `SyncSlotsToServer`, the instance's `Send*ToServer`, `HandleGPGNetMessage`) and checked offline;
> the live round-trip through the client is in `PENDING-LIVE-TESTS.md`.

---

## A. Lifecycle & entry

- ⬜ As a **player**, I want to browse discovered games (map, name, player count), so that I can pick one to join.
- ✅ As a **host**, I want to create a game with a name and a starting map, so that others can find and join it. *(Given a valid nickname, 2–32 non-space chars.)* — *The entry screens (`gameselect.lua` → `gamecreate.lua`) lead into the custom lobby; `customlobby/CustomLobbyNames.lua` holds the rules (nickname 2–32 characters, no spaces; game name 1–32, not only spaces; counted in characters, surrounding spaces trimmed) and both screens show its reason. The screens themselves keep the legacy look.*
- 🟡 As a **player**, I want to join by direct IP:port, so that I can connect when discovery doesn't list the game. *(Engine join path works in testing; no direct-IP entry UI yet.)*
- ✅ As a **joining client**, I want to receive the full lobby state on connect, so that I immediately see the current map, slots, options and mods. *(`BroadcastPlayers` + `BroadcastLaunchInfo` + `BroadcastSessionState` on join.)*
- ✅ As a **player**, I want to leave the lobby with a confirmation prompt, so that I don't exit by accident; *and when launched via `/gpgnet`*, leaving quits to desktop instead of the menu. *(`lobby.lua` `Leave`: Esc and the Leave button ask "Leave the lobby?" (one prompt, however often Esc is pressed); under `/gpgnet` it asks "…and quit the game?" and calls `ExitApplication`. An ejection's OK and a given-up host timeout leave without asking again.)*
- ✅ As a **host**, I want to rehost my last game, so that the previous map/options/mods and player slots are restored automatically. *(`RequestRehost`, from the action bar's **Rehost** button or the `/rehost` argument: applies the `lastGame` preset, puts back the AIs (personality, faction, team, colour) and the host's seat; returning players get their seats as they join (`RehostSeatFor`).)*
- ✅ As a **player**, I want my lobby UI to tear down cleanly when the game launches, so that no stale threads or windows linger. *(`lobby.lua` `CloseLobby`, used on launch and on leave: closes every frame-0 window (map / mod / option / unit / preset / settings dialogs, balance preview, context menu, slot picker, performance popover, the controller's own prompts), then the interface, then the lobby object (its trash holds the lobby threads), then the session bag.)*

## B. Slots & players

- ✅ As a **host**, I want to open or close an empty slot, so that I control how many players can join. *(Per-seat **Close**/**Open** button on each empty/closed slot + a header **Close empty slots** button → `RequestSetSlotClosed` / `RequestCloseEmptySlots`; closing is rejected on an occupied seat.)*
- ✅ As a **host on an adaptive map**, I want to close a slot as "spawn-mex", so that the position yields mass instead of an ACU. *(Empty-seat menu **Close (spawn mex)** / right-click the map marker → `RequestSetSlotSpawnMex`; the seat closes with a mex marker and `BuildGameConfiguration` embeds the flags into `GameOptions.SpawnMex` on an adaptive map.)*
- ✅ As a **player**, I want to occupy an empty open slot, so that I can join the game; *when* I'm not already marked ready.
- ✅ As a **host**, I want to move a player to another slot or swap two players, so that I can arrange start positions and teams. *(Drag a row onto another → `RequestSwapSlots`.)*
- ✅ As a **host**, I want to kick a player with an optional message, so that I can remove someone; *and* the message is remembered for next time. *(Eject (slot menu) and Remove (observer row) open `CustomLobbyKickPrompt`: confirm with an optional message, pre-filled from the legacy `lastKickMessage` pref; the kicked player's dialog shows it (`KickReason` / `EjectionText`).)*
- ✅ As a **player**, I want each slot row to show name, rating, country, faction, colour, team, ping, CPU and ready state, so that I can assess the lobby at a glance. *(Name, colour, faction, team, rating, games, country flag, CPU/headroom, ready + a reserved avatar box; a poor ping (≥ 300 ms, our own link to that player) joins the CPU column in the warning colour — `PingThread` → local `Pings` → slots derived model.)*
- ✅ As a **player**, I want a slot's controls to reflect who owns it (me / another player / host / AI) via colour and an appropriate right-click menu, so that I only see actions I'm allowed to take.

## C. Per-player settings

- ✅ As a **player**, I want to choose my faction (including Random), so that I play what I want; *given* the map allows it and I'm not ready. *(Click the faction → a **multi-toggle** picker: tick a subset of factions, more than one = random among them, resolved to one at launch. Gated to your own seat while not ready, or any AI seat for the host. Per-map faction availability is enforced: a scenario's `Configurations.standard.factions[spot]` limits the picker to the factions that spot allows (`CustomLobbyRules.AllowedFactions`), the host clamps a client's request to that set (`ApplyFactions`), and launch resolves the random pick only within the resolved spot's allowed set (`BuildGameConfiguration`) — unrestricted maps offer every faction as before.)*
- ✅ As a **player**, I want to pick a colour, so that I'm visually distinct; *when* the colour is free — taken colours are greyed out and the host reverts conflicts. *(Click the swatch → a colour grid; colours taken by another seated player are greyed and inert, the current colour framed; and the host rejects a taken colour if a race slips through, leaving the seat's colour unchanged → `RequestSetColor`.)*
- ✅ As a **player**, I want to set my team, so that I'm allied correctly; *when* AutoTeams is off and I'm not ready. *(Click the team tag → a team picker (No team / Team 1..8); the edit is gated to your own seat while not ready — or any AI seat for the host — and hidden under a binary AutoTeams mode, where the start position decides the team → `RequestSetTeam`.)*
- ✅ As a **player**, I want to toggle Ready, so that I signal I'm set; *and when* ready, my own controls lock until I unready.
- ✅ As a **host**, I want to force a player not-ready, so that I can change settings that affect them. *(The host's slot menu **Force not ready** → `RequestSetPlayerNotReady`; the host applies and re-broadcasts the players with a system notice.)*
- ✅ As a **player**, I want to pick my start position on the map preview, so that I control where I spawn; *when* spawn is fixed (host gets swap/assign tools otherwise). *(Left-click a marker → `OnSpawnPressed`: an open spot seats me (an observer joins there); the host picks a seated spot then another to swap the two.)*
- ✅ As a **player**, I want my last faction/colour remembered, so that I don't re-pick every lobby. *(`LastFactions` / `LastColor` seed the local player from this machine's prefs — `CustomLobbyLastFactions` / `LastColorFAF`, falling back to the legacy `LastFaction` / `LastColorFAF` keys.)*

## D. AI management (host)

- ✅ As a **host**, I want to add an AI of a chosen personality to a slot, so that I can fill the game; *and* the AI is auto-ready. *(Right-click an empty seat → **Add <AI>** → `RequestAddAI`; the AI is seated ready, random faction, the seat's colour or the first free one, no team.)*
- ✅ As a **host**, I want the AI personality list to include built-in and mod-provided AIs, so that all installed AIs are selectable. *(`CustomLobbyAITypes` reads `aitypes.lua`, which adds the AIs mods declare in `/lua/AI/CustomAIs_v2`.)*
- ✅ As a **host**, I want to remove an AI from a slot, so that I can free it. *(Right-click → **Remove AI**; a seated AI can also be switched to another personality with **Change to <AI>**.)*
- ✅ As a **host**, I want AIs to get a computed rating from cheat/build/map multipliers, so that game quality estimates stay meaningful. *(`CustomLobbyRules.ComputeAIRating`, the legacy formula; the host re-rates on every option / map change and again at launch.)*
- ✅ As a **host**, I want to set an AI's faction/colour/team and move/swap it like a player, so that I can arrange AI-inclusive setups. *(The seat pickers and drag-to-swap work on AI seats; an AI stays ready when moved, and can't be sent to the observers.)*
- ✅ As a **host**, I want a quick "fill slots" action, so that I can populate remaining slots with AIs at once. *(The slots header's AI button → **Fill empty slots with <AI>** / **Remove all AIs**.)*

## E. Observers

- ✅ As a **joining client**, I want to enter as an observer when no slot is free or when I request it, so that I can still watch. *(A peer joining a full lobby enters as an observer; the game browser's **Observe** button (`lobby.lua` `JoinGame(..., asObserver)`) sends `AddPlayer.AsObserver`, and the host seats it as an observer.)*
- ✅ As a **player**, I want to become an observer (or request it from the host), so that I can step out of the game without leaving. *(Host moves a player via the context menu; the **"Become observer"** button moves the host directly and, for a non-host, sends `RequestObserve`, on which the host moves the sender's own seat (`ProcessRequestObserve` → `MoveToObserver`).)*
- ✅ As an **observer**, I want to become a player / request a specific slot, so that I can join in; *given* a slot is available (host may evict an AI). *(Right-click → "Play this slot".)*
- ✅ As a **player**, I want to see the observer list with rating, ping and CPU, so that I know who's spectating. *(The Observers tab shows one row per observer: name (yours in the accent colour), rating, the CPU benchmark (`CustomLobbySlotsDerivedModel.CpuLabel`) and our ping to them, in the warning colour when poor.)*
- ✅ As a **host**, I want to kick an observer, so that I can manage spectators; *and* observers are auto-kicked at launch if observers are disallowed. *(A **Remove** button per observer row (`RequestEjectObserver`); a leaving observer now also leaves the list (`OnPeerDisconnected`). With observers disallowed, Launch asks once and removes them, as the legacy lobby did; only the host watching still blocks.)*
- ✅ As an **observer**, I want to use public and private chat (shown greyed), so that I can still communicate. *(Observers are peers, so they send public chat and whispers through the same pipeline; their public lines render greyed in the feed (`IsObserverOwner`).)*

## F. Host authority & validation

- ✅ As a **host**, I want to be the single source of truth, so that all clients converge on one authoritative state. *(Host-authoritative: request → validate → broadcast snapshot.)*
- ✅ As a **player**, I want my own-slot changes applied optimistically and then confirmed by the host, so that the UI feels responsive but stays consistent. *(A client applies its own faction / colour / team / ready change to its seat at once (`ApplyOwnSlotOptimistically`) before it sends the request to the host; the host's authoritative `SetPlayers` snapshot reconciles it and reverts when the host rejects or alters it — a taken colour now re-broadcasts on reject so the optimistic value can't stick. The host edits its own and AI seats authoritatively, no round-trip. The two-instance responsiveness/revert check is in `PENDING-LIVE-TESTS.md`.)*
- ✅ As a **host**, I want option-changing buttons disabled once every human is ready, so that settings can't shift after people commit. *(Reworded: the story said "while any human is not ready", the reverse of the legacy `RefreshButtonEnabledness` it describes. `OptionsLocked`: every seated human ready and the host not observing. The Options / Restrictions gears and the change-map button hide while locked (`CanEditSetup` in the config column); the setup intents (map, mods, restrictions, options, reset, presets, rehost, auto-balance) refuse with a local chat line (`RefuseWhileLocked`).)*
- ✅ As a **host**, I want the launch button enabled only when everyone is ready (or single-player / I'm observing), so that I can't start prematurely. *(The action bar reacts to `LaunchBlockReason`: the status line reads "Ready to launch." / "Can't launch: <reason>." and the Launch button enables/disables live as seats, readiness, observers, options and connections change (`CustomLobbyInterface.OnLaunchBlockChanged`). Launchable when every *other* human is ready — the host, whose click is the commit, is exempt, so a lone host is single-player and a host observing a ready table can launch; a host observing while observers are disallowed is blocked ("the host must take a slot"), exactly as the legacy `TryLaunch` did. `RequestLaunch` re-checks the same reason as a backstop.)*
- ✅ As a **system**, I want to ignore a move request if the player became ready in the meantime, so that races don't corrupt slot state. *(`TakeSlot` drops a move for a human who is ready by the time the host handles it.)*

## G. Game options (host)

- ✅ As a **host**, I want to set the victory condition (assassination / decapitation / supremacy / annihilation / sandbox), so that the win rule fits the game. *(Options dialog.)*
- ✅ As a **host**, I want to configure share conditions (full / until-death / partial / transfer-to-killer / defectors / civilian-deserter) and share-unit-cap, so that resource/unit transfer on death matches our preference.
- ✅ As a **host**, I want to set unit cap, fog of war, game speed, no-rush timer, prebuilt units, civilians, score and cheats, so that the match rules are tuned.
- ✅ As a **host**, I want to mark the game unranked, so that it doesn't affect ratings.
- ✅ As a **host (multiplayer)**, I want to set timeouts and disconnection delay, so that disconnect handling fits the context (tournament/quick/regular).
- ✅ As a **host**, I want to set AI multipliers (cheat/build), omni, TML randomization and expansion limits, so that AIx difficulty is tuned. *(AI column of the options dialog.)*
- ✅ As a **host**, I want a "reset to defaults" action, so that I can clear all options at once (which also unreadies everyone). *(The options dialog's Reset, confirmed with OK, sets every seated human but the host not ready with a chat line (`UnreadyEveryone`).)*
- ✅ As a **host**, I want map-specific and mod-provided options surfaced alongside the standard ones, so that nothing is hidden. *(Scenario + Mods columns.)*
- ✅ As a **player**, I want to see the active (and optionally only the changed) options, so that I understand the ruleset. *(The config panel's **Options tab** shows the current values read-only to everyone, grouped Lobby / Scenario / Mods, with a hide-defaults toggle and origin markers; the host edits them via the Options dialog.)*

## H. Auto-teams & spawn

- ✅ As a **host**, I want AutoTeams modes (top/bottom, left/right, odd/even, manual), so that teams are assigned by position without manual fiddling. *(Selectable as a lobby option; the **binary positional modes** (top/bottom, left/right, odd/even) resolve team-from-position at launch in `BuildGameConfiguration` and drive the two-column display + auto-balance, and the **manual** mode reads the host's per-spot team from the map markers.)*
- ✅ As a **host**, I want manual AutoTeams by clicking map markers, so that I can hand-place teams on random spawn. *(Under the `manual` AutoTeams mode a left-click on a marker steps that spot's team (no team → 1 → … → 8 → no team) via `RequestCycleManualTeam`; `ApplyTeamsAndSpawns` reads the stored teams at launch.)*
- ✅ As a **host**, I want spawn variants (fixed, random, balanced/flex/reveal, penguin-autobalance), so that start placement matches the desired fairness/secrecy. *(Resolved at launch in `CustomLobbySpawns` — a port of the legacy `AssignRandomStartSpots`/`autobalance_*`: fixed & penguin leave the seating, random/balanced/flex/reveal/mirrored deal the players to the team spots and write the match quality + random position groups into `GameOptions`.)*
- ✅ As a **host on an adaptive map**, I want per-slot spawn-mex, so that closed positions still contribute economy. *(`RequestSetSlotSpawnMex` closes the seat with a spawn-mex flag; `BuildGameConfiguration` embeds `GameOptions.SpawnMex` on an adaptive map.)*
- ✅ As a **system**, I want random factions/start spots/AI names and the ratings/clan tables resolved at launch, so that the final config is complete and fair. *(At launch `BuildGameConfiguration` resolves random factions to a concrete one, deals the start spots per the TeamSpawn mode (`CustomLobbySpawns`), names the AIs from their faction pools, assigns army numbers in slot order, and stamps the ratings/clan-tag tables.)*

## I. Map selection (host)

- ✅ As a **host**, I want to browse maps with a preview, so that I can choose a map informedly.
- ✅ As a **host**, I want to filter maps by player count, size, type (official/custom), AI markers and hide-obsolete, and search by name, so that I find the right map quickly; *and* my filters persist. *(All filters in the map-select dialog: size + player count (with comparison operators), a **Type** combo (official/custom, by the shipped-map name set mirrored from the legacy browser), an **AI markers** combo (reads the map's save via `MapUtil.CheckMapHasMarkers`, memoised, evaluated last and only when active), a **Hide obsolete** checkbox (default on — hides an older same-named custom map when a newer version is installed), and the name/author search — all persisted to `customlobby_mapselect` and restored on open.)*
- 🟡 As a **host**, I want a resource-aware preview (mass/hydro, water/cliff/buildable masks, start spots), so that I understand the map layout. *(Preview shows start spots, mass/hydro, wrecks; the lobby's Map tab also shows reclaim totals + description / author / url / version. **Terrain masks (water/cliff/buildable) are parked**: they need the scmap heightmap/texturemap, a binary the front-end has no reader for — the markers come from the text save, the terrain does not. The preview keeps a dummy translucent `WaterMask` placeholder for when a real source exists.)*
- ✅ As a **host**, I want to pick a random map, so that I can play something fresh.
- ✅ As a **player**, I want clear warnings when a map's files are missing, so that I'm not stuck on an unplayable map. *(File-health check disables Select.)*

## J. Mods manager

- ✅ As a **host**, I want to enable/disable sim mods, so that gameplay-affecting mods apply to everyone; *and* doing so disables ranking. *(Enable/disable + sync via `RequestSetGameMods`; the config column shows an amber "Unranked — sim mods on" note under the facts line whenever an active sim mod is present — reactive to the mods derived model's `GameCount`, seen by host and clients alike, mirroring the server's rule that sim mods make a game unranked.)*
- ✅ As a **player**, I want to enable UI mods locally, so that my client UI changes without affecting others.
- 🟡 As a **player**, I want to browse, sort, search, expand/collapse and favorite mods, so that I can manage a large mod list; *and* my preferences persist. *(Browse, search, type filters, persistence done; sort + expand/collapse not; favorites replaced by presets — see next.)*
- ✅ As a **player**, I want "activate favorites" in one click, so that I quickly enable my usual set (host: sim+UI, client: UI only). *(Delivered as named **presets** in the mod dialog — save a selection, then load it in one click; the host/client sim-vs-UI split is honoured (sim mods host-only, UI mods local). Supersedes the legacy per-mod "favorites" flag.)*
- ✅ As a **player**, I want mod dependencies and conflicts handled automatically, so that I don't end up with a broken set. *(`ResolveEnable`/`ResolveDisable`.)*
- 🟡 As a **host**, I want to see which peers lack a sim mod, so that missing-mod peers are flagged/auto-disabled or kicked rather than causing desyncs. *(Peers report their installed sim mods (`SetAvailableMods` → `PeerMods`); a mod a connected peer lacks is not enabled (`FilterModsToPeers`, mod dialog and presets) with a chat line naming the mod and the peer; a joiner lacking an active mod is turned away. No per-slot flag in the UI yet.)*

## K. Unit restrictions (host)

- ✅ As a **host**, I want to apply unit-restriction presets (tech levels, types, spam/snipe/anti-air/etc.), so that I can shape allowed units fast. *(The Restrictions config gear opens `CustomLobbyUnitSelect`: a presets strip (the `/lua/ui/lobby/unitsrestrictions.lua` table) toggled into the key set → host-authoritative `RequestSetRestrictions`, synced via the launch model's `Restrictions`.)*
- ✅ As a **host**, I want to toggle individual units per faction, so that I can fine-tune beyond presets. *(`CustomLobbyUnitSelect` loads the per-faction unit blueprints (`CustomLobbyUnitCatalog` over `UnitsAnalyzer`), a tab per faction with per-unit tiles and a "disable entire faction" toggle; the picked unit ids join the restriction key set.)*
- ✅ As a **player**, I want a read-only view of the restrictions, so that I know what's banned. *(The config column's **Restrictions** tab (`CustomLobbyUnitsPanel`) lists each active restriction's icon + name from the [restrictions derived model](customlobby/models/derived/CustomLobbyRestrictionsDerivedModel.lua) — presets fully resolved, a specific-unit id shown with its build icon + id. Read-only for everyone; the editor is host-only behind the gear.)*
- 🟡 As a **host**, I want restrictions saved with presets and reflected in rating eligibility, so that custom rulesets are reusable and correctly rated. *(Restrictions are part of the setup snapshot (`BuildSetupSnapshot`), so they save/load with a named preset; rating eligibility is the server's call at launch, not the lobby's.)*

## L. Chat

- ✅ As a **player/observer**, I want to send public chat, so that everyone in the lobby sees it. *(The Chat tab's edit box → `CustomLobbyChatController.Send`: the line is echoed optimistically (`Pending`) and relayed by the host — the single chokepoint `ProcessRequestChat` — to everyone, reconciled to `Confirmed` by the echoed id.)*
- ✅ As a **player/observer**, I want to whisper via `/whisper` `/pm` `/w` `/private`, so that I can message one person privately. *(The `social/commands/` registry resolves the target against the roster; `ProcessRequestChat` delivers the line to the sender + target only. `/w X msg` sends one line; `/w X` makes X a sticky target (the input bar shows it; Esc or `/all` clears it); a name-click sets it too.)*
- ✅ As a **player**, I want clear feedback on an unknown command or an invalid whisper target, so that I know it didn't send. *(`Dispatch` returns an error for an unknown command ("Unknown command /x…") or an unresolved target ("no player named 'X'"), shown as a local system line; nothing is sent.)*
- ✅ As a **player**, I want join/leave/connection notices in chat, so that I'm aware of lobby changes. *(The host emits a `SystemNotice` at its authoritative change sites — join (`ProcessAddPlayer`), leave (`OnPeerDisconnected`), kick, map/mods/options/restrictions, seat swap/move, auto-balance — shown as a senderless system line for everyone.)*
- ✅ As a **player**, I want to click a name in chat to prefill a whisper, so that replying is quick. *(Clicking another player's line → `SetRecipient` makes them the sticky whisper target and focuses the edit box; the row highlights on hover.)*
- ✅ As a **player**, I want command history (up/down) and auto-scroll with a "new message" indicator, so that chatting is comfortable. *(Up/Down in the edit box walk the per-session send history; the feed sticks to the newest line unless you've scrolled up, where a "↓ New messages" pill appears and jumps to the bottom on click.)*

## M. Connectivity & health

- 🟡 As a **player**, I want my CPU benchmarked (auto on connect, and on demand), so that others can see my performance; *and* the result is cached and re-broadcast by the host. *(Stored benchmark is shared + re-broadcast; no live/on-demand stress test.)*
- ✅ As a **player**, I want CPU and ping bars per slot (ping shown when poor), so that I can spot weak links. *(CPU column with cap-headroom; a ping of 300 ms or more is appended in the warning colour.)*
- 🟡 As a **system**, I want to track per-peer connection status, so that the UI reflects who is fully connected. *(`EstablishedPeers` fills the local model's `PeerConnections` matrix and `OnPeerDisconnected` drops the leaver from it; both are reported to the server (`EstablishedPeer` / `DisconnectedPeer`). Surfaced only as the host's launch-block line, not per slot yet.)*
- ✅ As a **host**, I want launch blocked until every important peer is connected to every other, so that the game doesn't start with broken links. *(`LaunchBlockReason` → `MissingConnectionReason` over `PeerConnections`: seated humans, plus observers when allowed, as the legacy `EveryoneHasEstablishedConnections`. The real multi-peer mesh is a pending live test.)*
- ✅ As a **player**, I want a peer's disconnect to clear its slot and notify chat, so that the lobby stays accurate. *(Disconnect frees the slot (or the observer place) for everyone and posts "<name> left." (`OnPeerDisconnected`); a peer silent for 10 s is announced as "not responding", and as "responding again" when it recovers, before the 30 s timeout ejects it (`PeerKeepAliveThread`).)*
- ✅ As a **client**, I want a "host timed out — keep trying / give up" prompt, so that I can decide what to do on a stalled connection. *(`HostKeepAliveThread`: past the legacy 30 s `quietTimeout` a dialog offers Keep trying (another 30 s) or Give up (leaves). The host's `PeerKeepAliveThread` ejects a silent peer with `TimedOutToHost` and posts "<name> timed out.")*

## N. Compatibility & launch validation

- ✅ As a **host**, I want to reject peers on a different game version/type/commit, so that desyncs are prevented (with a clear ejection reason). *(`CreateLocalPlayer` sends `Version`/`GameType`/`Commit`; `ProcessAddPlayer` → `VersionMismatchReason` ejects a mismatched peer before seating it, with the versions as the reason, and tells the lobby; the ejected peer sees the reason in a dialog (`OnEjected`) and leaves on OK.)*
- 🟡 As a **player**, I want missing-map situations flagged (and a fallback used), so that the lobby communicates the problem instead of silently breaking. *(The map dialog flags missing files; in-lobby fallback not.)*
- ✅ As a **host**, I want peers' available mods exchanged and validated, so that everyone has the required sim mods before launch. *(See Story 111: `SetAvailableMods` before `AddPlayer`, `MissingModsFor` at the door, `FilterModsToPeers` on every mod change.)*
- ✅ As a **host**, I want launch blocked with a clear reason (no players, host-as-observer when disallowed, observers present, missing connections), so that I know exactly what to fix. *(The action bar's status line shows "Can't launch: …" and Launch is disabled, live from `LaunchBlockReason` via a LazyVar in `CustomLobbyInterface`. With observers disallowed, other observers no longer block: Launch asks to remove them (Story 63).)*

## O. Presets & rehost

- 🟡 As a **host**, I want to save the current setup (map, options, mods, restrictions, players) as a named preset, so that I can reuse it. *(Save/load of map, options, mods and restrictions works via the action-bar **Presets** dialog; presets are **setup-only by design** — players/observers are not stored.)*
- ✅ As a **host**, I want to load/delete/rename presets, so that I can manage reusable configurations. *(The Presets dialog loads/deletes/renames; loading applies the setup host-authoritatively and reconciles options to the current map+mods.)*
- ✅ As a **system**, I want the last game auto-saved as a preset at launch, so that rehost can restore it. *(Launch auto-saves the reserved `lastGame` setup and, separately, the seating (`BuildRosterSnapshot` → `CustomLobbyPresets.SaveLastRoster`); presets stay setup-only.)*
- 🟡 As a **host**, I want rehost to reseat returning players to their prior slots (displacing AIs/others as needed), so that a replay setup reconstitutes quickly. *(A returning player's old seat is freed of an AI and given back on join; a **human** sitting there keeps it (the legacy lobby moved them to observers) and the returner takes a free seat.)*

## P. Lobby preferences (per user)

- ✅ As a **player**, I want to choose the lobby background mode, chat font size, snowflake count, windowed mode, background stretch and chat colours, so that the lobby looks how I like; *and* changes apply immediately and persist. *(The Chat tab's gear opens **Lobby settings** (`settings/CustomLobbySettingsDialog.lua`): chat font size, player colour in chat, stretch background, snowflakes, windowed lobby. Each is a LazyVar in `CustomLobbySettings` (prefs-backed, the legacy keys where the meaning is the same), so the views follow at once. The background image is the title bar's picker.)*

## Q. Other dialogs

- ⬜ As a **host**, I want a briefing dialog for scenarios that have one, so that players see the operation context.
- ⬜ As a **player**, I want a large map preview (with terrain/resource masks), so that I can study the map closely.
- ⬜ As a **host (skirmish)**, I want a save/load dialog, so that I can resume saved games.
- ✅ As a **host**, I want confirmation prompts for destructive actions (kick, reset options), so that I don't trigger them by mistake. *(A kick goes through `CustomLobbyKickPrompt` (confirm + optional message); a reset only changes the options dialog's working values until OK, which is its confirmation.)*

## R. New requests

- ✅ As a **host**, I want the ability to lock players in-place when autobalance is applied so that players that want to play together stay in the same team. *(Slot context menu "Lock in slot"; a locked seat is pinned (synced session state) and the balancer rearranges only the unlocked players around it — see `CustomLobbyBalancer`.)*
- ⬜ As a **player**, I want the observer bug that can freeze/crash the lobby fixed — or at least a warning when it's hit — so that observing doesn't break the lobby. *(Reliable repro needs a debuggable lobby setup.)*
- ✅ As a **player**, I want to randomise among a chosen subset of factions (multi-choice), so that I get variety without pure random. *(The faction picker is a multi-toggle; the allowed set is stored as `player.Factions` and `BuildGameConfiguration` resolves it to one concrete faction at launch.)*
- ⬜ As a **player**, I want my FAF avatar shown in the lobby, so that players are recognisable.
- ⬜ As a **host**, I want a "players vs AI" AutoTeams option, so that all humans are teamed against the AIs automatically.
- ✅ As a **host**, I want closing a slot to auto-move its player to a free slot (in opti), so that rearranging doesn't drop anyone. *(Slot menu "Close (move player out)": the player moves to the first free open seat (not ready any more), else a human to the observers and an AI out, with a chat line. `FindFreeSlot` now skips closed seats — a joiner could be seated in one before.)*
- ✅ As a **host**, I want an opti team preview, so that I can see the balanced teams before committing. *(The auto-balance button opens a preview modal — `CustomLobbyBalancePreview` — showing the proposed two sides + match quality, with Apply / Cancel; nothing is re-seated until Apply.)*
- ✅ As a **host**, I want flexible mirror balancing, so that mirror match-ups can be balanced with some give. *(The `balanced_flex(_reveal)` spawn mode picks at random among the splits within 95% of the best quality, and `balanced_reveal_mirrored` mirrors the chosen split so the n-th best of each team shares a relative spot — both in `CustomLobbySpawns.Resolve`.)*
- 🟡 As a **host**, I want a system for balancing premades, so that pre-made groups are distributed fairly across teams. *(The mechanism exists — lock the premade's seats and the balancer holds them together while balancing the rest — but there is no automatic premade detection / grouping yet.)*
- 🟡 As a **player**, I want easier rehosting — a dedicated in-game/lobby rehost button that works with the client, including rehosting someone else's lobby (when they're AFK, or just to duplicate it), so that rehosting is quick. *(Extends the "rehost my last game" stories in A/O.)* *(The lobby has a host-only **Rehost** button restoring the host's own last game. Rehosting someone else's lobby, and an in-game button, need the FAF client and are not done.)*
- ⬜ As a **non-host player**, I want to save presets as a client, so that I keep my setups even when I'm not hosting.
- ✅ As a **host**, I want to load presets without switching maps, so that applying a preset doesn't force a map change. *(Shift-click **Load** in the presets dialog: `ApplySetup(setup, keepMap)` keeps the lobby's map and seat count and applies the options (against the current map's schema), mods and restrictions.)*
- ✅ As a **player**, I want lobby options categorised by mod, so that mod-provided options are grouped clearly. *(The options derived model gives each active mod with options its own category (`mod:<uid>`, titled with the mod's name, sorted); the Options tab shows one section per mod.)*
- ✅ As a **player**, I want to collapse lobby-option categories, so that I can focus on the ones I care about. *(A click on a section header in the Options tab collapses / expands it; a collapsed one shows its option count. Remembered while the lobby runs.)*
- ✅ As a **non-host player**, I want to read each option's description, so that I understand what every setting does. *(The read-only Options tab shows every option's help as a tooltip on its label, and the chosen value's help on the value, for every player.)*
- ✅ As a **host**, I want the unit-manager bug fixed where presets stop appearing after you disable units manually, so that presets keep working. *(Doesn't occur in the rebuild: `CustomLobbyUnitSelect` builds the preset strip once, and toggling a unit only changes the selection and that tile.)*
- ⬜ As a **host**, I want better unit stats in the unit manager, so that I can judge units when restricting them. *(Parked: the unit hover already shows the legacy `UnitsTooltip` stats; "better" needs a definition of which stats.)*
- ⬜ As a **host**, I want faster map/option loading when many maps are installed, so that the lobby isn't slow to open.
- ✅ As a **player**, I want faster mod-manager loading, so that opening it isn't slow. *(`CustomLobbyModCatalog` classifies mods **per frame-slice before yielding**, so the dialog opens responsive and streams its list instead of blocking while the whole vault is scanned.)*
- ⬜ As a **modder**, I want a moddable lobby UI, so that the lobby can be extended/customised by mods.
- ✅ As a **player**, I want mod presets kept separate from lobby-option presets, so that the two don't get entangled. *(The mod dialog has its **own** named presets (Save / Delete in `CustomLobbyModSelect` over `ModUtilities`), distinct from the setup presets (map/options/mods/restrictions) behind the action-bar Presets button.)*
- ✅ As a **host**, I want map-specific lobby options to persist between sessions when I rehost the same map, so that I don't reconfigure them each time. *(A launched game saves the map's own option values (`CustomLobbyPresets.SaveMapOptions`, keyed by the map without its version); picking that map again, or hosting on it, restores them (`RestoreMapOptions`).)*
- ✅ As a **host**, I want last game's mods NOT auto-enabled when the game didn't launch (but kept when it did, for rehosting), so that a failed launch doesn't silently carry mods forward. *(The lobby never enables the prefs' mods; the rehost capture (setup with its mods, seating, map options) is written in `OnGameLaunched` and dropped by `OnLaunchFailed`.)*
- ✅ As a **player**, I want "disable all sim / UI / all mods" buttons, so that I can clear mods in one click. *(`CustomLobbyModSelect`'s **Clear** deselects everything the viewer may change in one click — all mods for the host, only the local UI mods for a non-host (their sim mods are the host's choice and stay).)*
- ✅ As a **player**, I want the mod manager's dependency-related UI updates fixed, so that enabling/disabling reflects dependencies correctly. *(Toggling a mod runs `ModUtilities.ResolveEnable` / `ResolveDisable` (pulling in dependencies, dropping dependents) and re-checks the whole list, so the shown state always reflects the resolved set.)*
- ⬜ As a **developer**, I want mod-dependency management reworked in the lobby frontend so it no longer keys off singular version UUIDs, so that the dependency system is fixed at the source.
- ⬜ As a **player**, I want a button to show where civilians are on map preview.
- ⬜ As a **player**, I want a small team number (and slot?) on the map preview. to show where civilians are on map. 
- ✅ As a **player**, I want the logs of the custom lobby traffic to go to disk. *(Every entry of the Logs tab also goes to the game's log file on disk as `CustomLobby traffic: <kind> <type> [peer] [BLOCKED: reason]` — the one file front-end Lua may write; not capped like the in-memory panel.)*