# Lobby chat — design

The custom lobby's chat. The in-game chat ([`/lua/ui/game/chat/`](/lua/ui/game/chat/)) can't be
reused — it transfers over the engine's `SessionSendChatMessage` across *armies*, and a lobby has
*peers/slots*, not armies. So chat is built on the lobby's own host-authoritative message layer.

## Two principles

1. **The host is authoritative for broadcasting chat.** A client never broadcasts directly; it *asks*
   the host, and the host decides whether to relay. That gives one chokepoint
   ([`CustomLobbyController.ProcessRequestChat`](/lua/ui/lobby/customlobby/CustomLobbyController.lua))
   where filtering — mute, rate-limit, slow-mode, profanity — will live, without touching anything else.
2. **A line you send is shown to you immediately, then its state can change.** The sender echoes the
   line locally as `Pending` the instant they hit Enter; when the host's authoritative copy comes
   back, it reconciles to `Confirmed` (or could be `Rejected`/dropped). This is why a chat entry has a
   mutable `Status` and a stable, client-stamped `Id`.

## Chat is a per-peer feed, not synced state

What is host-authoritative is the *decision to broadcast a message* — a transient wire message — not
stored shared state. Each peer just accumulates the lines it receives. So chat is **not** a fourth
synced model; it is the chat equivalent of [`CustomLobbyLog`](/lua/ui/lobby/customlobby/CustomLobbyLog.lua):
a per-peer reactive `Entries` ring buffer. Unlike the Log it is *written by the controller*, so it is
a `ClassSimple : Destroyable` registered in the session trash (freed on `Teardown()`), like the
[derived models](/lua/ui/lobby/customlobby/models/derived/CLAUDE.md).

## The flow

```
edit box Enter
  └─ CustomLobbyChatController.Send(text)                       [input path: command vs chat]
       ├─ '/' line → CustomLobbyChatCommandRegistry.Dispatch     (handled locally, NOTHING on the wire)
       └─ plain   → ChatModel.Append(Pending) + Controller.RequestChat(text, id)

CustomLobbyController.RequestChat(text, id)                      [the wire half]
  ├─ host:   ProcessRequestChat(self, {SenderID=me, Text, Id})  (short-circuit)
  └─ client: SendData(host, { Type='RequestChat', Text, Id })

CustomLobbyController.ProcessRequestChat(instance, data)         ★ the single chat chokepoint
  ├─ (future) mute / rate-limit / slow-mode — return early to drop
  ├─ SenderName = FindNameForOwner(data.SenderID)               (host resolves it; clients can't spoof)
  ├─ instance:BroadcastData({ Type='ChatMessage', Id, SenderID, SenderName, Text })
  └─ ProcessChatMessage(instance, message)                      (broadcast doesn't loop back → show locally)

CustomLobbyController.ProcessChatMessage(instance, data)         [every peer]
  └─ CustomLobbyChatModel.Receive{ Id, SenderId, SenderName, Text }
       ├─ a held Pending line with this Id → reconcile to Confirmed   (our own echo)
       └─ otherwise → append a new Confirmed line                     (someone else's)
```

Ids are `localPeerId .. ':' .. counter`, unique across peers, so the echo reconciles only the
originator's optimistic line. The host's own line reconciles in the same frame (its broadcast doesn't
loop back, so `ProcessRequestChat` displays it directly); a client's line takes a real round-trip —
the same mechanism either way.

## Files (slice 1)

| File | Role |
|---|---|
| [CustomLobbyChatModel.lua](CustomLobbyChatModel.lua) | per-peer reactive `Entries` ring buffer; `Append` (optimistic / system) + `Receive` (reconcile-or-append) + `NextId`. |
| [CustomLobbyChatController.lua](CustomLobbyChatController.lua) | the send pipeline: `Send` (command-vs-chat), `AppendLocalSystem`, `SetRecipient`. |
| [CustomLobbyChatPanel.lua](CustomLobbyChatPanel.lua) | the Chat tab: a scrollable feed (built to the [Logs-tab](CustomLobbyLogsPanel.lua) shape) over an edit box. |
| [`../CustomLobbyMessages.lua`](/lua/ui/lobby/customlobby/CustomLobbyMessages.lua) | `RequestChat` (Accept: any peer) + `ChatMessage` (Accept: from host) + `SystemNotice` (Accept: from host — join/leave). |
| [`../CustomLobbyController.lua`](/lua/ui/lobby/customlobby/CustomLobbyController.lua) | `RequestChat` / `ProcessRequestChat` (chokepoint) / `ProcessChatMessage` + `FindNameForOwner`; `BroadcastSystemNotice` / `ProcessSystemNotice` (join/leave, hooked in `ProcessAddPlayer` / `OnPeerDisconnected`). |

## Roadmap (later slices)

- **Slice 2 — commands (done).** A `social/commands/` registry
  ([`CustomLobbyChatCommandRegistry`](commands/CustomLobbyChatCommandRegistry.lua), the resolver table
  [`CustomLobbyChatCommandTypes`](commands/CustomLobbyChatCommandTypes.lua), and `builtin/` command
  files) — a trimmed sibling of [`/lua/ui/game/chat/commands/`](/lua/ui/game/chat/commands/) built on the
  lobby's **peers**, not the sim's armies. The `Peer` resolver turns a nickname into an OwnerID via
  `CustomLobbyController.FindOwnerForName` (seated humans + observers, never an AI). `Send`'s `/` branch
  calls `Dispatch`, which returns `(handled, errText)`; an unknown command or bad argument surfaces
  `errText` as a local system line (the "unknown command / invalid target" feedback). `Accept`/`Execute`
  run under pcall, and any future host-gated command puts its `IsHost` check in `Accept` (per-invocation —
  `IsHost` flips only after the handshake), not at register time. Builtins: `/whisper` (aka `/w` `/pm`
  `/private`), `/all`, `/help`.
- **Slice 3 — whisper (done).** `RequestChat` carries an optional `Recipient` (a peer OwnerID); the model
  keeps a **sticky** `Recipient` LazyVar (`'all'` or a peer), set by `/whisper`/`/all`, or by **clicking
  another player's line**. `ProcessRequestChat` — the same chokepoint — delivers a whisper to the sender +
  target only (`SendData` to each endpoint, a local show for the host) instead of `BroadcastData`, and if
  the target has since left it drops the line with a "no longer in the lobby" notice to the sender. A
  whisper entry carries `Kind = 'whisper'` + the target's display name, so the sender's line reads "To X"
  and the receiver's "From Y". `/w X msg` sends one line without disturbing the sticky target; `/w X` makes
  X sticky (the input bar tints + shows it; Esc or `/all` clears it). Observers' public lines render
  greyed (`IsObserverOwner`); the input box walks a per-session send history with Up/Down.
- **Slice 4 — system notices (done).** The host emits a `SystemNotice` (a senderless system line) at
  its authoritative change sites; `BroadcastSystemNotice` broadcasts it **and** shows it on the host too
  (the broadcast doesn't loop back). Chosen over the originally-sketched "each peer diffs the roster
  locally" because (a) the host doesn't run `ProcessSetPlayers` on itself, so a local diff would skip the
  host, and (b) a joining peer would otherwise spam "X joined" for the whole existing roster on its first
  snapshot. Host-broadcast is one symmetric path with no diff and no baseline-flag.
  - Wired: **join** (`ProcessAddPlayer`), **leave** (`OnPeerDisconnected`), **kick** (`RequestEject` adds
    "Host removed X."; a human kick also produces the disconnect's "left" line — two lines is fine),
    **map / mods / options / restrictions** changes — each `RequestSet*` intent compares the incoming
    value against the current launch-model value (the same inputs the derived models dedup on: file /
    mod set / option values / order-independent restriction keys) and announces **only on a real
    change**, so a no-op apply (open the dialog, click OK, nothing changed) is silent. They fire
    once per action — *not* on snapshot rebroadcasts, so no spam), **seat swap / move** (`SwapSlots`,
    covering host-initiated and any client-requested swap), **move-to-observers**
    (`RequestMoveToObserver`), and **auto-balance applied** (`RequestApplyBalance`).
  - Not yet emitted (deliberately, as noise-prone): ready toggles, slot takes, faction/colour picks.
    Per-option diffs ("changed Unit Cap to 1000") would read better than the generic "changed the game
    options" but need an old-vs-new compare in the intent.
- **Refinements.** Multi-line wrapping is **done** — `CustomLobbyChatPanel.BuildLines`/`WrapLine` wrap
  each entry's label to the message-column width (via [`/lua/maui/text.lua`](/lua/maui/text.lua)
  `WrapText`, measured by a hidden font-matched text) and emit one fixed-height grid row per wrapped line.
  Unread badge is **done** — the model keeps a monotonic `TotalCount` (bumped per append, survives the
  ring-buffer trim) and a `SeenTotal` marker; the panel calls `MarkSeen` whenever it renders (it only
  exists while the Chat tab is open), and the tab badge shows `TotalCount - SeenTotal`.
```
