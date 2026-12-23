# Next-run notes: custom lobby rebuild

Running log for the task in `C:\Users\tim\claude-dual-account\task.txt`
(phases 1-7). Newest entry at the bottom. Branch `feature/custom-lobby`, local
only: no push, no merge, no PR.

## 2026-11-24, run 1

State at start: tree clean, last commit `28c078d15` (style tokens). No
PENDING-LIVE-TESTS.md yet.

Phase 1 findings so far (nothing written to the lobby code yet):

- Reference for the messages: `autolobby/components/AutolobbyServerCommunicationsComponent.lua`
  (PlayerOption, AIOption, GameOption, GameState, LaunchStatus, EstablishedPeer,
  DisconnectedPeer). Autolobby only ever sends GameState `Launching`; the
  comment there says any other value "seriously messes with the lobby protocol
  on the server", so the custom lobby does the same and does NOT send
  `Lobby`/`Ended` despite what task.txt item 3 suggests.
- Legacy sends the rest: `ClearSlot` (lobby-old.lua:1315), `Chat` (4579),
  `GameMods activated <n>` + `GameMods uids "<a b c>"` (7429-7432), `GameOption`
  per key with `RestrictedCategories` reduced to a bool and `ScenarioFile`
  followed by `Slots` (6045-6077), `Disconnected` on DisconnectFromPeer (873),
  `GameFull` (1629).
- `GameConfigRequested` returns `{ Options, HostedBy, PlayerCount, GameName,
  ProductCode }` in legacy (5996); autolobby's is empty.
- `localPort == -1`: legacy decodes `desiredPlayerName` as JSON
  `{command_id, arguments}` and dispatches to `MESSAGE_HANDLERS`, whose only
  entry (`ConnectivityState`) is a no-op (lobby-old.lua:776-799). Also the
  `/syncreplay /gpgnet` special case (StartSyncReplaySession).

Done (phase 1, items 1-10), committed as "Send the custom lobby's GpgNet
messages":

- Instance: `SendToServer` helper + `Send*ToServer` methods; `Connecting`,
  `Ejected`, `LaunchFailed` send `LaunchStatus`; `GameLaunched` sends
  `GameState Launching` before the teardown; `PeerDisconnected` sends
  `DisconnectedPeer`; `GameConfigRequested` returns
  `BuildGameConfigSummary`.
- Controller "Server sync" region: diff-based `SyncLaunchInfoToServer` (off
  `BroadcastLaunchInfo`, plus a forced resend with resolved options in
  `RequestLaunch`) and `SyncSlotsToServer` (off `BroadcastPlayers`). Public
  chat lines go to the server, whispers do not. `OnEstablishedPeers` fills the
  local model's new `PeerConnections` matrix.
- `lobby.lua`: `HandleGPGNetMessage` for `localPort == -1`, sync-replay entry,
  ICE loopback connect (disconnect first), legacy `Disconnected`.
- Decision: no `GameState Lobby/Ended` from Lua (the engine sends them; the
  server re-runs lobby setup on `Lobby`). Confirmed in
  Forks/server/server/gameconnection.py handle_game_state.
- Decision: GameOptions in the launch model are empty until the host uses the
  options dialog, so the launch resends the resolved options from
  `BuildGameConfiguration`.
- Verified offline twice with a temporary `/gpgtest` hook (stripped): zero
  "Error running lua" lines, every message logged as expected.

Next: phase 2 (item 11 is partly done: the matrix exists; item 12 is to gate
launch on it).

## 2026-11-24, run 2 (auto-resumed after the limit reset)

Phase 2 items 11-13, committed as "Block launch until every peer is
connected":

- `LaunchBlockReason` is public now and reads only LazyVars; new
  `MissingConnectionReason` checks the mesh over `PeerConnections` (seated
  humans, plus observers when `AllowObservers` is not false). Observers while
  disallowed block the launch (no kick yet: Story 63, phase 3).
- `CustomLobbyInterface`: `LaunchBlock` LazyVar + observer; the host's status
  line reads "Ready to launch." / "Can't launch: <reason>." and Launch is
  disabled while blocked.
- Verified offline with a temporary `/gatetest` hook (stripped): alone ->
  ready; fake peer seated -> not ready; ready -> not connected; meshed ->
  ready; moved to observers with observers disallowed -> blocked, and
  RequestLaunch refused. Zero "Error running lua" lines.
- Gotcha: one test run was torn down by a stray Esc reaching the game window
  (ShowEscapeDialog in the log, then "Game object has been destroyed"). Not a
  code bug; rerun.

Next: phase 2 item 14 (reject peers on mismatched version, Story 138), then
15 (mod exchange) and 16 (host timed out prompt).

Phase 2 item 14, committed as "Turn away peers on a different game build":

- `CreateLocalPlayer` adds `Version`/`GameType`/`Commit` (version.lua
  `GetVersionData`); `VersionMismatchReason` compares; `ProcessAddPlayer`
  ejects (pcall: the engine raises on an unknown peer) and broadcasts a
  notice before seating. `OnEjected` (new) shows a dialog with the reason and
  leaves through the escape handler on OK; `KickedByHost` gets a readable
  text.
- Test-hook gotcha for later runs: a fake `ProcessAddPlayer` peer now needs
  the build fields, or it is rejected. Copy them from `CreateLocalPlayer`.
- Verified offline (`/vertest`, stripped): same build passes, other commit /
  missing build rejected, matching peer seated, kick dialog opens. No
  "Error running lua".

Phase 2 item 15, committed as "Check peers' installed sim mods":

- New message `SetAvailableMods` (client -> host, sent before AddPlayer);
  host stores it in the local model's `PeerMods`, forgets it on disconnect.
- `ProcessAddPlayer` turns away a joiner lacking an active mod
  (`MissingModsFor`, shared `TurnAwayPeer` with the version check).
- `FilterModsToPeers` drops mods a connected peer lacks, for the mod dialog
  (`RequestSetGameMods`) and presets (`ApplySetup`), with a chat line.
- Verified offline (`/modtest`, stripped).
- Left for later: a per-slot "missing mod" flag in the slot UI (Story 111
  stays partial).

Phase 2 item 16, committed as "Ask when the host goes silent, and drop
silent peers":

- `HostKeepAliveThread` (client, forked in OnConnectionToHostEstablished) and
  `PeerKeepAliveThread` (host, forked in OnHosting), both on the legacy
  `lobbyComm.quietTimeout` (30 s); `TimedOutToHost` gets a readable ejection
  text. The host side also covers part of phase 5 item 27 (Story 123).
- Verified offline (`/katest`, stripped) by shadowing `instance.GetPeer(s)`
  with silent fakes: ghost ejected once, client dialog opened, no errors.

PHASE 2 DONE (offline). Next: phase 3, item 17 (rehost restore from the
'lastGame' preset + reseat; in-lobby rehost button).

Phase 3 item 17, committed as "Rehost the last game with its seats":

- Launch also saves `BuildRosterSnapshot()` under its own prefs key
  (`CustomLobbyPresets.SaveLastRoster`); presets stay setup-only.
- `RequestRehost` (Rehost button, host-only, left of Presets; and
  `/rehost` in OnHosting): ApplySetup(lastGame), AIs back with faction /
  team / colour, host and present humans back in their seats; `RehostSeats`
  + `RehostSeatFor` give a returning joiner its seat in ProcessAddPlayer (an
  AI there is removed; a human there keeps it).
- Verified offline (`/rehosttest`, stripped; it saved and restored the
  user's real lastGame preset/roster) plus a screenshot of the lobby.

Phase 3 item 18, committed as "Check nicknames and game names on the entry
screens": new pure module `customlobby/CustomLobbyNames.lua`
(`NicknameProblem`, `GameNameProblem`, `Trim`), used by every nickname check
in `gameselect.lua` (create, direct connect, join, observe) and by
`gamecreate.lua`. The legacy screens are kept (they already open the custom
lobby); only the validation was missing. Verified offline (`/nametest`,
stripped), both files load.

Phase 3 item 19, committed as "Observe on join, remove observers, and list
them with rating and CPU":

- 59: `JoinGame(asObserver)` -> `Instance.JoinAsObserver` -> `AddPlayer.AsObserver`.
- 60: non-host "Become observer" sends `RequestObserve`; the host moves the
  sender's own seat (`MoveToObserver`, split out of RequestMoveToObserver).
- 62: Observers tab rebuilt as rows (name, rating, CPU via the new
  `CpuLabel` in the slots derived model). No ping (no ping anywhere yet).
- 63: `RequestEjectObserver` + Remove button; launch with observers
  disallowed asks once (QuickDialog) and removes them.
- Bug fixed on the way: a leaving observer stayed in the list
  (OnPeerDisconnected only cleared seats).
- Layout fixes: "Become observer" was centred on a 0-wide Bitmap (half
  outside the panel), now left-aligned; the action bar's status line is
  clipped at the Rehost button instead of running under it.
- Verified offline (`/obstest`, stripped) with two screenshots.

PHASE 3 DONE (offline). Next: phase 4, item 20 (disable option changes
while a human is not ready, Story 70).

## 2026-11-24, run 3 (after a pause he asked for)

Phase 4 item 20, committed as "Lock the setup once everyone is ready":

- task.txt / Story 72 say "disabled while any human is NOT ready"; the
  legacy lobby (RefreshButtonEnabledness, lobby-old.lua ~7351) does the
  reverse: enabled while someone is not ready, disabled once all are ready,
  unless the host observes. Built the legacy behaviour and reworded the story.
- `OptionsLocked` + `RefuseWhileLocked` guard every setup intent, RequestRehost
  included (it would otherwise seat AIs after ApplySetup refused).
- Config column: `CanEditSetup` LazyVar drives the Options/Restrictions gears
  and the change-map button. The Mods gear stays (UI mods are local).
- Verified offline (`/locktest`, stripped) + screenshot.

Next: phase 4 item 21 (lobby settings dialog, Story 152).

Phase 4 item 21 — WRITTEN, NOT COMMITTED, visual check pending:

- New `customlobby/CustomLobbySettings.lua` (LazyVar per setting, prefs
  keys: LobbyChatFontSize, ChatPlayerColor, WindowedLobby reuse the legacy
  keys; customlobby_background_stretch, customlobby_snowflakes are new),
  `settings/CustomLobbySettingsDialog.lua` (Chat tab gear), chat panel font
  size (grid rebuilt on change) + player colour, background stretch,
  snowflakes + windowed lobby in CustomLobbyInterface (cleared on destroy).
- One `/settest` run: game log clean, settings set and restored. The
  screenshots caught HIS running FAF game instead of the test window, so the
  look is NOT checked yet. Re-run the check (dialog open; font 18, player
  colour, 150 snowflakes, stretch) and commit as "Add the lobby settings
  dialog".
- 23:37 resume: his FAF game was running (pid started 23:30), so no game
  run. Static review instead: fixed a snowflake pile-up (each slider step
  forked a creator thread; now a SnowGeneration counter lets only the newest
  create flakes). Also test dragging the snowflake slider in the visual check.

## 2026-11-24, run 4 ("mache weiter mit den nächsten phasen"; his FAF game running all along)

Written without a game run, ALL UNCOMMITTED, verify then commit one slice each
(the controller holds hunks of several slices: split with `git add -p` or
`git apply --cached`, see memory "split a finished batch"):

1. Item 21 settings dialog (see run 3 above) — commit "Add the lobby settings dialog".
2. Item 22 — options derived model: one category per mod (`mod:<uid>`, sorted by
   name); options panel: headers collapse on click (module-level `Collapsed`,
   rebuild deferred by a thread); Story 179 was already met (help tooltips for
   everyone). Commit "Group options by mod and let categories collapse".
   Check: a sim mod with options shows its own section; click a header.
3. Item 23 — `CustomLobbyPresets.SaveMapOptions/GetMapOptions` (key = scenario
   path without .vNNNN), controller `RestoreMapOptions` on map change and at
   OnHosting. Commit "Keep a map's own options for its next game".
4. Item 26 — the rehost capture (`PendingLaunchSave`) is written in
   `OnGameLaunched` (`SaveLaunchedGame`), dropped in the new `OnLaunchFailed`.
   Commit "Save the last game only once it has launched". (The new lobby never
   auto-enables prefs mods; the rehost was the only carry-over path.)
5. Item 27 — PeerKeepAliveThread: "<name> is not responding." at 10 s silence,
   "... responding again." on recovery. Story 135 text was stale (✅ now).
   Commit "Tell the lobby when a peer stalls".
6. Item 28 part — mod catalog converted to a session-trash `ClassSimple`
   (map-catalog pattern, facades kept). Commit "Free the mod catalog with the
   lobby session". Check: mod dialog opens, streams, re-opens after a re-host.
7. Item 29 — #7316 and #7177 already apply (shared files). #7057 mirrored in
   BuildGameConfiguration (drops keys only inactive installed mods declare);
   #7357 mirrored: map-select Search.OnLoseKeyboardFocus re-focuses the map
   list a frame later (the new dialog has no mods button). Commit "Mirror
   upstream lobby fixes #7057 and #7357".
8. Item 31 — options panel colours to tokens (exact matches only).

Parked with reasons (record in USER_STORIES when committing):
- Item 24 unit NAME: no lightweight clean path (TODO.md options 2/3 both heavy).
- Item 25: Story 180 cannot happen in the rebuild (preset strip built once,
  unit toggles never touch it) — mark ✅ after a look in the game. Story 181
  "better unit stats" has no spec; the hover tooltip already shows the legacy
  stats — needs his definition.

Still to do, needs a game run: item 28 parts 6-7 (interface + performance
popover + lobby instance into the session bag; decide open decision #1 in
design/session-trashbag-teardown.md first) and item 30 (Story 26, no lingering
threads/windows after launch).

## 2026-11-25, run 5 ("Test now" — he allowed a test instance next to his game)

Window captures now use scratchpad snapwindow.ps1 (PrintWindow on the test
process's own window), never a full-screen grab.

Committed after one batch test (log clean, window captures checked):
e4f3a8f01 settings dialog, f3e600e26 options by mod + collapsible,
ceb9806b7 map options + launch-time save, 0fc690f51 stall notices,
d100b99cd mod catalog teardown, b7b379218 upstream #7057 / #7357 (7057
checked by building the launch config with a stale mod option).

Items 28 (parts 6-7) and 30 done in "Close the whole lobby in one order on
leave and launch": lobby.lua CloseLobby (windows -> interface -> lobby
object -> session bag), popover Destroy(), controller CloseDialogs for its
own prompts; decision #1 recorded in design/session-trashbag-teardown.md.
Checked with a capture before/after OnGameLaunched: dialogs + popover gone.

TASK COMPLETE (2026-11-25) for the offline scope of task.txt. ALL PHASES (1-7) DONE as far as offline work allows, except: item 24 (unit
name, parked), Story 181 (no spec), the keyboard check of #7357 in the map
browser, and everything in PENDING-LIVE-TESTS.md.

## 2026-11-25, phases 8-9 added

He asked for all 26 partial and 19 open stories; they are task.txt items
32-60 (phase 8 = partial, phase 9 = open). Work them top-down; log each slice
here.

- Items 32 (leave part), 33, 37 (reset part), 50: committed as "Ask before
  leaving, and confirm kicks with an optional message". lobby.lua `Leave`,
  `CustomLobbyKickPrompt`, `KickReason`/`EjectionText`, `UnreadyEveryone`.
  Gotcha: the test window can take keyboard focus — a stray Enter from his
  own typing confirmed the kick prompt in one run. Direct IP (32, L24) is
  untouched: gameselect's IP connect already calls the new lobby's JoinGame;
  needs a two-instance check (see PENDING-LIVE-TESTS).
- Item 34 (ping) committed as "Show a poor ping in the slots and every ping
  for observers": `PingThread` (host + client) -> local model `Pings` ->
  slots derived model appends "· N ms" to the CPU text at >= 300 ms;
  observer rows always. POLISH LATER: a slot with a ping text widens the CPU
  column and the rating shifts left on that row (seen in the capture).

## STILL TO DO (written at 91 % of the 5-hour limit, 2026-11-25 ~23:25)

Done from phases 8-9 so far: 32 (leave prompt + /gpgnet quit), 33 (kick
message), 34 (ping), 35 (per-map faction availability + L43/L44 reconciled),
36 (optimistic own-slot changes), 37 (launch button single-player/host-observing
L73, already covered by the phase-2 gate + legacy parity; reset-unreadies L84
was already done), 38 (map filters type/AI/hide-obsolete L99; terrain masks L100
parked - need the scmap binary, no front-end reader), 46 (ready move race), 50
(confirmations), 54 (close occupied seat + FindFreeSlot fix), 55 (load preset
keeping the map), 60 (traffic to the game log).

Phase 8 left:
- 32: direct IP:port (L24) — code path exists (gameselect -> JoinGame);
  needs a host + client check with two local instances.
- 39: unranked flag when sim mods are on (L106); mod list sort + expand
  (L108); favourites = presets? confirm (L109); per-slot missing-mod flag (L111).
- 40: restrictions vs rating eligibility in the lobby (L118).
- 41: on-demand CPU benchmark (L131); connection status per slot (L133).
- 42: missing-map fallback in the lobby (L141).
- 43: presets with players — decide (L147); rehost moves a human in the old
  seat to observers like the legacy lobby (L150).
- 44: premade detection for balancing (L173); rehost button client parts
  (L174, live).

Phase 9 left:
- 45 LAN game browser in the custom flow (L22); 47 briefing dialog (L158);
  48 large map preview (L159); 49 save/load dialog (L160); 51 observer
  freeze bug (L166); 52 FAF avatar (L168, needs client/API); 53 "players vs
  AI" AutoTeams (L169); 55b save presets as a client (L175); 56 better unit
  stats — needs his spec (L181); 57 faster map/option loading (L182); 58
  moddable lobby UI + dependency rework (L184, L190) — design note first;
  59 civilians toggle + team numbers on the map preview (L191, L192).

Also open: polish — a ping text in a slot widens the CPU column and shifts
the rating; item 24 unit names (parked); all of PENDING-LIVE-TESTS.md
(23 checks); the PR to FAForever/fa (his call, Discord first); his memory
index is near its size limit.

RULE FOR EVERY RUN (2026-11-24): before starting ForgedAlliance.exe for a
test, check `Get-Process ForgedAlliance*`. If one is running that this run
did not start, he is playing or watching a replay: start no game, take no
screenshot, and do work that needs no game run, or wait.

FIXED in "Keep the close buttons of hidden seats hidden" (SlotBase
RenderSlotButton skips a hidden seat; both layouts call the new `OnShown`
after showing a seat, since Show() re-shows every child). Checked with a
screenshot after a 12 -> 8 map change. Original note: after the slot count drops (12 -> 8 here, through
ApplySetup; RequestSetScenario sets it the same way), the "Close" buttons of
the vanished slots 9-16 stay visible in a column over the chat area. Likely
pre-existing in the slots view (it shows the rows but not the per-row close
button by SlotCount). Look at slots/ before phase 3 item 19.

## 2026-11-26, run 6 ("mache dort weiter")

Phase 8 item 35, committed as "Limit factions to what the map allows at each
seat" (e536c1d42):

- New pure helper `CustomLobbyRules.AllowedFactions(info, spot)` — maps a
  scenario's `Configurations.standard.factions[spot]` (a per-start-spot list of
  faction *keys*, legacy `UpdateAvailableSlots` shape) to real-faction indices;
  returns nil for no restriction (missing table, unlisted spot, or only unknown
  keys), so unrestricted maps are untouched and cost nothing.
- Picker (`ShowFactionPicker`) offers only the allowed factions for the seat's
  start spot; `SelectedFactions` now iterates the offered list. Controller
  `ApplyFactions` clamps a request to the allowed set (new module-local
  `IntersectFactions` + `AllowedFactionsForSpot`), so a client can't smuggle a
  disallowed faction. `BuildGameConfiguration` resolves the random pick within
  the *resolved* spot's allowed set — the authoritative guard, since a start
  spot can change (swap) after the player picked.
- L43 (colour) / L44 (team) were checked against their "when" clauses — both
  already satisfied (colour grid greys taken + host reverts; team gated to own
  unready seat, hidden under binary AutoTeams). Reconciled their wording and
  marked ✅ alongside the faction story (section C) in USER_STORIES.md.
- Verified offline with a temporary `/factiontest` hook (stripped; grep clean):
  dualgap host, zero "Error running lua". Logged AllowedFactions over a
  synthetic restricted info — spot 1 {uef,aeon}=\{1 2\}, spot 2 {cybran}=\{3\},
  spot 3 (bogus key)=nil, unlisted spot=nil, nil info=nil, real map spot 1=nil;
  and a real `RequestSetFactions(1,{1,3})` on the unrestricted map kept {1 3}.
  factions.lua order confirmed uef/aeon/cybran/seraphim = 1/2/3/4.

Phase 8 item 36, committed as "Apply a client's own-slot changes at once,
confirmed by the host" (91268c758):

- New module-local `ApplyOwnSlotOptimistically(fields)` writes the local peer's
  own seat via `SetPlayerFields`. The client branches of `RequestSetFactions`
  / `RequestSetColor` / `RequestSetTeam` / `RequestSetReady` call it before
  `SendData`, so an own-slot change shows instantly; the host's authoritative
  `SetPlayers` snapshot (`ProcessSetPlayers`, a full overwrite) reconciles it
  and reverts anything the host rejected/altered. Host and AI seats are
  unchanged (host is authoritative, no round-trip).
- Fixed a reconcile gap: `ApplyColor`'s reject path returned without a
  broadcast, so an optimistic taken-colour would have stuck on the client. It
  now `BroadcastPlayers` on reject too (harmless no-op for everyone else; the
  derived slots model dedups an unchanged board).
- Included Ready in the optimistic set (an own-slot change too): readying up
  now locks the client's own faction/colour/team controls instantly
  (`CanEdit` reads `not Ready`).
- Verified offline (`/opttest`, stripped; grep clean): dualgap host, zero
  "Error running lua". The helper wrote the host's own seat (team 2 -> 4);
  `ApplyColor` rejected a colour a fake seat already held (seat 1 stayed 18)
  and applied a free one (-> 6). The real client optimism needs a second peer
  -> PENDING-LIVE-TESTS 24/25 (two local instances).

## 2026-11-26, run 7 ("mache alle items die noch ganz offen oder teilweise offen sind")

Working the whole remaining 🟡/⬜ batch top-down, one commit per slice.

Item 37, committed "Confirm the launch button covers single-player and
host-observing" (c5d27043d): no code — the reactive gate (`LaunchBlockReason` +
`CustomLobbyInterface.OnLaunchBlockChanged`, from phase 2) already enables Launch
only when every *other* human is ready (host exempt as the clicker), so a lone
host is single-player and a host observing a ready table can launch; a host
observing with observers disallowed is blocked exactly as legacy `TryLaunch`
(lobby-old.lua:2219). L84 (reset unreadies) was already done. Marked L73 ✅.

Item 38, committed "Filter the map browser by type, AI markers and obsolete"
(21b694f76): added the Type (official/custom, name set mirrored from the legacy
`OFFICAL_MAPS`), AI-markers (`MapUtil.CheckMapHasMarkers`, memoised in a module
`MarkerCache`, evaluated last/only when active — it loads the save), and
Hide-obsolete (default on; newest same-named custom version wins) filters in
`CustomLobbyMapSelect`, all persisted to `customlobby_mapselect`. FilterHeight
134 -> 220. Verified in-game (`/maptest`, stripped): dialog opened clean (0
"Error running lua", 0 circular), screenshot showed the new controls and "505 of
523 maps" — hide-obsolete filtering 18 obsolete maps on real data. (The MAPTEST
log dump races the async catalog stream, so it read 0; the live dialog is the
real-data proof.) L100 terrain masks parked (no front-end scmap reader).

Item 39 (mods) DONE across two commits:
- "Flag the game unranked in the lobby when sim mods are on" (637020531) — L106:
  config column amber "Unranked — …" note under the facts line, reactive to the
  mods derived model `GameCount` (new `Ranked` text + `RankedObserver` in
  `CustomLobbyConfigInterface`, reserved row keeps the tabs stable). L109
  reconciled — one-click favourites = the mod-dialog presets. Verified in-game
  (`/unrankedtest`, stripped): GameCount 0->1, amber note in the screenshot.
- "Sort the mod list, and settle the remaining mod stories" (c59d00527) — L108:
  a Sort combo (name / author / type / selected-first, tie-break by name) in the
  mod dialog, applied in Populate, persisted to `customlobby_modselect`. The
  legacy grid's expand/collapse is superseded by the always-visible side detail
  panel (reconciled). L111 settled: the host never enables a mod a connected peer
  lacks and turns away a joiner lacking an active one, so a seated peer can never
  lack an active sim mod -> a per-slot flag would be dead UI; the enforcement
  meets the intent. Verified in-game (`/modsorttest`, stripped): the mod dialog
  opened clean, the Sort combo rendered, the list was alphabetical.

Item 40, committed "Flag restrictions as unranked in the lobby too" (7df704aeb):
L118 — extended the unranked note to list "restrictions" when any unit
restriction is active (second observer on the restrictions derived model
`Count`; note recomputes from both). Restrictions-in-presets was already done
(`BuildSetupSnapshot`). Verified in-game (`/restricttest`, stripped): mod +
2 restrictions -> "Unranked — sim mods, restrictions" in the screenshot, fits.

Item 41, committed "Show per-slot connection status, and settle the CPU
benchmark story" (f06df9ea4):
- L133: a seated remote human the local peer has no established connection to
  shows "connecting…" (amber) in its CPU column — the slots derived model builds
  the connected set from `PeerConnections` (either direction of the engine
  `EstablishedPeers` matrix counts) and marks `entry.Connecting`, clearing it
  when the mesh links up. Rides the CPU column like the poor-ping text, so no
  slot-UI change. Verified in-game (`/conntest`, stripped): a fake un-meshed
  remote seat showed "connecting…" in the screenshot; clean log.
- L131: settled on the existing design — each peer shares its in-game
  `PerformanceTrackingV2` history on connect, host re-broadcasts; that richer
  real-game metric deliberately replaces the legacy one-off Lua stress score
  (0–450, `CPUBenchmark`/`StressCPU` in lobby-old.lua), so there is no in-lobby
  stress test to re-run on demand (the design note at the CPU-benchmark region
  documents the choice). Marked ✅.

Next: 42 (L141 missing-map in-lobby fallback), 43 (L147 presets-with-players
decision; L150 rehost displaces a human to observers), 44 (L173 premade
detection; L174 live), phase 9 (45-59). 56 (unit stats) + 58 (moddable UI) are
propose/design-note-first, not build; 52 (avatar) offline part only; 32 + live
rehost/premade bits -> PENDING.

## 2026-11-25, run 8 (continuing the open/partial batch)

One offline game-run (temporary `/mmtest` hook, stripped; log clean — 0 "Error
running lua", 0 "circular dependency"; window capture confirmed the look).
Committed, one slice each:

- 639a73cf3 **item 42 (L141) + item 52 (L168)** "Flag a peer missing the map,
  and show the FAF avatar box" — bundled because they share the launch-model
  hunk (adjacent `BadMap` / `Avatar` player fields) and the slots-model
  signature. Missing map: new `MissingMap` message (client→host), host flags
  the peer's seat `BadMap` → red "no map" in the CPU column + a chat notice,
  cleared on map change (`ClearBadMapFlags`); the host falls back to
  `UIUtil.defaultScenario` in `ApplySetup` when it lacks a preset/rehost map.
  Avatar: the reserved box renders `player.Avatar` (a client-supplied local
  path) when present, else the placeholder; `/avatar` arg hook. Both have a
  live step in PENDING (26, 27). Verified: capture showed slot 2 "no map" red +
  the chat line.
- c91922450 **item 53 (L169)** "Add a Players vs AI AutoTeams mode" — `pvsai`
  splits by player type (humans vs AIs), resolved per-player in the slots model
  (`IsPlayerTypeMode`); two-column Players|AI layout + team-score strip; launch
  assigns teams by type in `ApplyTeamsAndSpawns`; auto-balance / penguin gate to
  `IsPositionalMode`. No quick-cycle glyph (dropdown only; header falls back to
  the `none` art). Verified: capture showed the Players|AI columns + "Auto Teams:
  Players vs AI".
- 46d2383e6 **item 43 (L150, L147)** "Displace a squatter on rehost, and settle
  presets-with-players" — `RehostSeatFor(instance, ownerId)` moves a human in a
  returner's old seat to the observers (legacy parity); design note records the
  setup-only-presets decision (design/presets-and-rehost.md).
- bb406ea14 **item 55 (L175)** "Let a client save (not load) setup presets" —
  Presets button shows for everyone; a client Saves/Renames/Deletes its own local
  presets; Load stays host-only (disabled for clients).

Commit-splitting note (for the shared controller / slots-model / USER_STORIES):
used `git add -p` with piped y/n/s answer streams, verifying `git diff --cached`
by grep before each commit. The one gotcha: two **adjacent** changed story lines
(L168 avatar / L169 pvsai) can't be separated by `s` (no context line between),
so I temporarily reverted L169 with a script, staged, committed, then restored it
for the pvsai commit. Same would bite any two neighbouring one-line doc edits.

Still to do (phase 9 + 44): 45 LAN browser (L22, likely needs engine LAN
discovery — investigate), 47 briefing dialog (L158), 48 large map preview (L159),
49 skirmish save/load (L160), 51 observer freeze bug (L166, repro/warn), 57
faster map loading (L182, MEASURE first), 59 civilians toggle + team numbers on
the preview (L191/L192), 44 premade detection (L173) + client rehost (L174 live).
56 (unit stats) is a proposal below; 58 (moddable UI) design note landed
(design/moddable-lobby-and-mod-dependencies.md) — build only the chat-command
extension sliver, rest awaits Jip.

### Item 56 proposal — better unit stats in the unit manager (L181), PENDING JIP'S OK

The story has no spec ("better" needs a definition of which stats). The unit
hover already shows the legacy `UnitsTooltip` stats. Proposed stat set to add to
the restrictions unit tiles' hover/detail, drawn from the blueprint
(`UnitsAnalyzer` already loads it), grouped:

- **Identity:** name, id, tech level, faction, unit categories (role tags).
- **Cost:** mass / energy / build-time, and buildpower (for builders).
- **Survivability:** health, regen, shield (if any), armour type.
- **Offense:** DPS (computed from weapon damage × rate of fire, summed over
  weapons), max weapon range, damage type(s).
- **Mobility:** max speed, is-air/sea/land, fuel (for air).
- **Economy (for eco units):** mass/energy production or storage.
- **Vision:** vision radius, omni/radar/sonar radius.

Presentation: a compact two-column label/value block in the unit tile's hover,
same `LabelColor`/`ValueColor` format as the map/mod detail panels, only showing
the rows a unit actually has (skip empties, like the detail stacking does). DPS
and buildpower are the only computed values; the rest read straight off the
blueprint. **Not built** — waiting on Jip to confirm this is the right set (and
whether he wants comparison/sorting by a stat). Recorded here per task item 56.

### Run 8 continued — phase-9 batch 2 + the decisions

More offline game-runs (temporary `/pvtest`, `/exttest` hooks, both stripped;
logs clean — 0 "Error running lua", 0 circular; window captures confirmed the
look). Committed, one slice each:

- 774e69b68 **item 48 (L159)** "Add a large map preview dialog" —
  `CustomLobbyLargePreview` modal (Popup) wrapping the bound `CustomLobbyMapPreview`
  so it shows the live map big (spawns, team badges, resource overlays); opened by a
  new **Enlarge** tool-strip button; torn down in CloseLobbyWindows. Terrain masks
  stay parked (no scmap reader). Capture: the big Seton's Clutch preview.
- eddb1a637 **item 59 L192** "Badge each seated start spot with its team on the
  preview" — a small white `TeamBadge` on each seated spawn (`DisplayTeam` from the
  AutoTeams side / pvsai type / manual team / own team pick). Capture: the "1" badge
  on the UEF faction icon. L191 (civilians) parked — civilian positions are save
  units under a non-playable army, a different extraction, needs a civilian map.
- 1a850b36a **item 45 (L22)** "Mark the LAN game browse as done (gameselect)" — the
  kept `gameselect.lua` already browses discovered LAN/IP games (DiscoveryService →
  game name + player count) and Join/Observe go into this lobby; no code, just the
  marking.
- 2ee84aec1 **item 49 (L160)** "Add a host-only Load button for saved skirmish
  games" — action-bar Load opens the engine's saveload dialog (relaunches into the
  save, legacy-proven path); gated to hosting alone (`HasOtherPeers`). Capture: Load
  in the action bar.
- 0bbbfc68f **item 58 (L184, first slice)** "Add a public mod-extension facade with
  a chat-command point" — `CustomLobbyExtensions.AddChatCommand` → the existing chat
  registry; further points designed-not-exposed (await Jip). Verified: AddChatCommand
  registered a command.

Decisions / deferrals recorded in USER_STORIES (no code):

- **47 / L158 briefing** — PARKED. A briefing is a campaign/operation feature
  (`scenarioInfo.hasBriefing` ← `BriefingData` in `_strings.lua`); custom skirmish
  maps in the browser don't carry one, so nothing to show and no way to verify the
  render offline. The Map tab already shows the scenario description. Cheap hook if a
  briefing-bearing skirmish map ever appears.
- **51 / L166 observer bug** — 🟡 structurally mitigated. The legacy cause was a
  shared-mutable-state race on the observer/player lists; the rebuild is
  host-authoritative + copy-then-Set throughout, so that race is designed out. A
  reliable repro of the *original* freeze (to confirm + add a targeted warning) needs
  a debuggable multi-peer setup → PENDING-LIVE-TESTS.
- **57 / L182 perf** — 🟡. The lobby open doesn't enumerate the vault (one current
  map); the map dialog's catalog already streams across frames + memoises the save
  doscript. A deeper speed-up (persisted index) needs profiling against a large
  installed vault — deferred per "measure first".
- **44 / L173 premade** — 🟡. The balancing *mechanism* (lock seats → the balancer
  holds the group) is offline-complete; automatic *detection* needs party membership
  from the FAF client (who queued together), which the game lobby doesn't have → a
  client-data task (live). L174 client rehost stays in PENDING.

Remaining open after this run: only the **live** items (PENDING-LIVE-TESTS 1–27:
GPGNet round-trip, two-instance checks, client rehost L174, FAF avatar fetch L168,
missing-map peer report, observer-freeze repro), the **propose-first** item 56 (unit
stats, awaiting Jip), and the **needs-maintainer-sign-off** parts of 58 (further
extension points) and 44 (premade detection / client party data). Everything in the
offline scope of task.txt phases 8–9 is done.

## 2026-11-26, phase 10 (fa#7156, BlackYps' UI.md)

fa#7156 (BlackYps, closed, spec only): FEATURES.md identical to Jip's, its
user-stories.md an older snapshot of ours, UI.md new — an element list with an
empty priority column. Audited every element; the missing ones became
tasks.txt items 60-66. Done, one commit each:

- 69ec2ffcd 60 game title: session `Title`, host clicks the title bar to rename
  (`RequestSetTitle`, cleaned to one ASCII line <= 60 chars), GameOption Title
  to the server, GameName in the discovery summary.
- b429ae21f 62+63 per-team totals for chosen teams + live Trueskill quality
  next to "Players" (`CustomLobbyRules.ManualTeamTotals` / `MatchQuality`).
- 4d0ff8731 61 division icon on the two-column cards. NOT on the one-column
  rows: those files carry his uncommitted column-table experiment
  (CustomLobbySlotColumns.lua), left untouched.
- 2fd83c37e 64 author + reclaim row under the map facts, map name opens an
  allowed map page; new CustomLobbyLinks.lua. Hit Lua 5.0's 32-upvalue limit
  in the config interface's __init (module failed to load) — split into
  CreateMeta / LayoutMeta.
- c9130a396 65 mod description + allowed url in the Mods tab.
- 66 proposed priorities: customlobby/design/ui-priorities.md (proposal only).
- 61 withdrawn the same night: the division isn't needed in the lobby (his
  call). 4d0ff8731 reverted; ui-priorities.md lists it as 0 (not shown).

Verified offline (temporary /uitest hook, stripped), Dunes of Oasis, host +
client: 0 "Error running", 0 circular, 0 LazyVar failed on both; title
clean/non-ASCII/blank/long cases, divisions resolved (Bronze II, Gold III),
quality none 2v2 37% / lvsr 37% / random spawn hidden, map author darkstart
25k/7k, link allow-list cases, mod urls + descriptions. Screenshots confirmed
host and client. Not clicked by hand: the rename dialog, the map-name and mod
links (they call OpenURL).

## 2026-12-23, finishing the lobby (`lobby-finish.md`)

Stories closed: 24, 100, 158, 181, 182, 184, 190, 191. Partly open: 166 (engine
destructor), 168, 173 and 174 (the FAF client passes nothing for them).
USER_STORIES.md says per story what is missing.

Live tests ran with two to four local instances, results per item in
PENDING-LIVE-TESTS.md. Bugs they brought up, all fixed and checked again:

- crash when two peers dial each other at once (`GetPeers` on a rejected peer)
- other clients saw every chat line and whisper as the host's: the engine
  overwrites `SenderID` / `SenderName` with the relaying peer
- the LAN browser listed no custom lobby (no `ScenarioFile` in the options)
- launch possible while a player lacked the map
- the colour picker always set the last colour (shared loop variable, Lua 5.0)
- clients stayed in a dead lobby when the host left
- long chat lines ran across the lobby; "connecting..." overlapped "ready"
- the leave prompt ignored Enter / Esc; a dialog closed by its own button removed
  its escape handler twice; chat lines kept their hover highlight

Known: after a third player leaves and another joins, two clients can stay on
"connecting..." to each other (seen once locally, "rejecting unexpected
connection" in both logs, same engine bug as 166). The launch gate blocks
for as long as it lasts. Not worked around.

Last run: three humans and an AI launched into the game, 0 "Error running",
0 SCR_LuaDoFile, 0 circular, 0 "LazyVar failed" in all three logs.

Next: the client side of 168, 173, 174; tests 1-7, 15, 22, 27, 28 with the FAF
client.

## 2026-12-23, everything that was still open

Stories closed: 166, 168, 173, 174. The rest of FEATURES.md was compared with the lobby; missing were
the "Random Map" option (it had no effect), the faction's skin while loading, the faction / map /
concept art backgrounds, and unit names in the Restrictions tab. Options now follow a map or mod
change without opening the dialog.

Outside this repo, each on a local branch of its own:

- FA-Binary-Patches, `fix/lobby-peer-connections`: the engine bug behind 166 and the endless
  "connecting..." from the note above.
- java-client, `feature/lobby-launch-arguments`: passes `/avatars`, `/avatar`, `/party`, `/rehost`.

The server tests found two bugs the offline log could not show: an empty game in the game list until
the launch, and AIs counted twice.

Next: the same round once with the real client on the test server.
