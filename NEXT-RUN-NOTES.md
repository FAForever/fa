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
