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

FIXED in "Keep the close buttons of hidden seats hidden" (SlotBase
RenderSlotButton skips a hidden seat; both layouts call the new `OnShown`
after showing a seat, since Show() re-shows every child). Checked with a
screenshot after a 12 -> 8 map change. Original note: after the slot count drops (12 -> 8 here, through
ApplySetup; RequestSetScenario sets it the same way), the "Close" buttons of
the vanished slots 9-16 stay visible in a column over the chat area. Likely
pre-existing in the slots view (it shows the rows but not the per-row close
button by SlotCount). Look at slots/ before phase 3 item 19.
