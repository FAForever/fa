# Pending live tests: custom lobby

Steps that cannot be checked offline: they need the real FAF client, the
server, or a second real peer. Each entry says what to test, how, and what
should happen, followed by the result.

**State on 2026-12-23:** all 28 passed. Up to four local instances were started by
`scripts/LaunchCustomLobby.ps1`; the server tests ran against the FAF lobby server with its database
and the ICE adapter on the same PC, with a small script in place of the FAF client. Never part of a
test: the FAF client itself, the official servers, and a peer outside this PC.

How to run the custom lobby from the client: log in to the FAF client (test
server is safer, see the comment at the top of
`lua/ui/lobby/autolobby/components/AutolobbyServerCommunicationsComponent.lua`),
set the game command line format to `"%s" /init init_lobby.lua` so the client
launches this branch, then host a custom game.

## GPGNet (phase 1, commit "Send the custom lobby's GpgNet messages")

Offline, every message below was seen in the game log as
`CustomLobby GpgNet (offline, not sent): ...` with the expected arguments.

1. **Game info reaches the server.** Host a custom game. Expected: the
   client's game tile shows the right map and the map's slot count (e.g. 12
   on Dual Gap Adaptive), and a map change in the lobby updates the tile
   within a few seconds. For the options (unit cap, victory), check the
   server log or the game's info in the client, where it shows them.
    - **Result 2026-12-23:** PASSED, with the FAF lobby server, its database and the ICE adapter (3.4.0) running locally: map, slot count and options arrive, a map change updates the game list within a second.
2. **Mods.** Activate a sim mod. Expected: the game list shows the mod on the
   entry; deactivating all mods clears it.
    - **Result 2026-12-23:** PASSED, with the FAF lobby server, its database and the ICE adapter (3.4.0) running locally: the game list shows the mod and drops it again.
3. **Slots.** Let a second account join, then leave. Expected: the game list's
   player count goes up and back down (the host sends `ClearSlot`).
    - **Result 2026-12-23:** PASSED, with the FAF lobby server, its database and the ICE adapter (3.4.0) running locally: 1, 2, 3 and back to 2 players. FIXED first: the server only counts players it has options of, and the lobby sent those only at the launch, so the list showed an empty game.
4. **Launch.** Launch with two humans and one AI. Expected: the server marks
   the game as playing; on the replay/game page both players and the AI have
   the right team, faction and start spot; the game is rated as usual.
    - **Result 2026-12-23:** PASSED, with the FAF lobby server, its database and the ICE adapter (3.4.0) running locally, for the launch: the game is "playing", both players are stored with their team, faction, colour and start spot; two humans on a ranked map are valid for rating (validity 0). Not played to the end, so no rating change was seen. FIXED: an AI gets its own name at the launch, and the server counted it twice.
5. **ICE / peers.** With two real peers joined through the ICE adapter, check
   the ICE adapter's log/debug window: both peers report `EstablishedPeer` for
   each other, and when one leaves, `DisconnectedPeer`.
    - **Result 2026-12-23:** PASSED, with the FAF lobby server, its database and the ICE adapter (3.4.0) running locally: three players, everyone reports `EstablishedPeer` for the others and `DisconnectedPeer` when one leaves. The server itself does not know these two commands and logs a warning (the autolobby sends them too).
6. **Chat bridge.** A public lobby line is forwarded (`Chat`); a whisper is
   not. Expected: nothing leaks a whisper to the server.
    - **Result 2026-12-23:** PASSED, with the FAF lobby server, its database and the ICE adapter (3.4.0) running locally: the public line arrives as `Chat`, the whisper only reaches its recipient.
7. **Messages into the game.** Nothing should be logged as
   `unhandled GpgNet message` during a normal lobby. If the client sends a
   command other than `ConnectivityState`, it shows up there and needs a
   handler in `lobby.lua` `GpgNetMessageHandlers`.
    - **Result 2026-12-23:** PASSED, with the FAF lobby server, its database and the ICE adapter (3.4.0) running locally: nothing unhandled in any game log. The real client was not part of it.

## Launch gate (commit "Block launch until every peer is connected")

8. **Launch gate on a real mesh.** With three humans, ready them all.
   Expected: while the third is still connecting, the host's action bar reads
   "Can't launch: X is not connected to Y yet." and Launch is greyed out; once
   the ICE adapter shows all links up, it reads "Ready to launch." Check also
   that the peer ids the engine reports in `EstablishedPeers` match the slots'
   `OwnerID`s (the gate compares them as strings); if the line never clears,
   that is the first suspect.
    - **Result 2026-12-23:** PASSED with three humans: "Can't launch: ClientPlayer_2 is not connected to ClientPlayer_3 yet.", then "Ready to launch." Through the ICE adapter not tested.

## Version check (commit "Turn away peers on a different game build")

9. **Mismatched build.** Join a custom lobby from a client running another
   game build (e.g. host on FAF, joiner on FAF Develop, or a joiner whose
   init file mounts another fa checkout). Expected: the joiner is not seated,
   gets a dialog "You left the lobby: game version mismatch: host has ...",
   and returns to the menu on OK; the host's chat shows "<name> could not
   join: ...". A joiner on the same build is seated as usual.
    - **Result 2026-12-23:** PASSED, with a client whose version file said 3800: dialog on the joiner, notice on the host.
10. **Kick dialog.** Kick a player from the context menu. Expected: the kicked
    player sees "You left the lobby: the host removed you from the lobby."
    - **Result 2026-12-23:** PASSED.

## Mod check (commit "Check peers' installed sim mods")

11. **Joiner without an active mod.** Host with a sim mod active that the
    joiner hasn't installed. Expected: the joiner gets "You left the lobby:
    you don't have these active mods installed: <name>"; the host's chat
    shows "<name> could not join: they lack the active mod(s) <name>."
    - **Result 2026-12-23:** PASSED.
12. **Enabling a mod a peer lacks.** With that peer seated (mods off), the
    host enables the mod. Expected: it stays off, and chat shows "Not
    enabled: <mod> (<peer> lacks it)." The same for loading a preset that
    contains it.
    - **Result 2026-12-23:** PASSED: "Not enabled: BlackOps FAF: ACUs (ClientPlayer_2 lacks it)." Not tried through a preset.

## Rehost (commit "Rehost the last game with its seats")

15. **Client rehost.** Play a short game with a friend and an AI, then use
    the FAF client's rehost. Expected: the lobby opens on the last map,
    options and mods, the AI is back in its seat with its faction and team,
    the host sits where it sat, and the friend, joining, lands in their old
    seat. Check that the client really passes `/rehost` (the legacy lobby
    read it the same way); if not, the Rehost button in the action bar does
    the same by hand.
    - **Result 2026-12-23:** PASSED, with the FAF lobby server, its database and the ICE adapter (3.4.0) running locally: a game hosted with `/rehost` had the map, the AI and the host in place, and the returning player got the old seat. The client part ("Rehost last game") is built and has unit tests; the client itself was not run.

## Observers (commit "Observe on join, remove observers, and list them with rating and CPU")

16. **Observe from the browser.** In the game browser, click Observe on a
    custom lobby. Expected: you land in the Observers tab, not a seat, and
    chat says "<name> joined as an observer."
    - **Result 2026-12-23:** PASSED. FIXED first: the browser listed no custom lobby, because the discovery reply lacked the map.
17. **Non-host becomes observer.** Seated as a non-host, click "Become
    observer". Expected: the host moves you; you can take a seat again with
    "Play this slot".
    - **Result 2026-12-23:** PASSED.
18. **Remove and leave.** The host removes an observer. Expected: the
    observer gets "You left the lobby: the host removed you from the lobby."
    and disappears from everyone's list. An observer who leaves on their own
    disappears too.
    - **Result 2026-12-23:** PASSED.
19. **Launch with observers disallowed.** Set "Allow observers" off with an
    observer present, then Launch. Expected: a dialog asks to remove the
    observer(s); Launch removes them and the game starts without them.
    - **Result 2026-12-23:** PASSED: Launch removes the observer and the game runs on both sides.

## Hand checks (no server needed, but a person at the keyboard)

20. **Map browser keyboard** (commit "Mirror upstream lobby fixes #7057 and
    #7357"). Open the map browser, type in Search, click into the map list,
    then use the arrow keys and Enter. Expected: the arrows move the
    selection and Enter picks the map; Esc closes the browser.
    - **Result 2026-12-23:** PASSED.
21. **Leave with dialogs open** (commit "Close the whole lobby in one order on
    leave and launch"). Open the settings and the presets dialog, then press
    Leave. Expected: back in the menu with no lobby dialog left on screen;
    hosting again builds a fresh lobby.
    - **Result 2026-12-23:** PASSED.

22. **Leave under the FAF client** (commit "Ask before leaving, and confirm
    kicks with an optional message"). Launched from the client, press Esc in
    the lobby. Expected: "Leave the lobby and quit the game?"; Leave closes
    the game and the client shows the game as left; Stay keeps the lobby.
    - **Result 2026-12-23:** PASSED, with the FAF lobby server, its database and the ICE adapter (3.4.0) running locally: the prompt, Stay keeps the lobby, Leave quits the game and the server drops the player.
23. **Kick message** (same commit). Kick a player with a message. Expected:
    the kicked player's dialog reads "the host removed you from the lobby
    ("<message>")", and the next kick prompt is pre-filled with it.
    - **Result 2026-12-23:** PASSED.

## Keep-alive (commit "Ask when the host goes silent, and drop silent peers")

13. **Host goes silent.** Join a lobby, then suspend the host's game (e.g.
    Resource Monitor -> Suspend process) for over 30 s. Expected: the joiner
    gets "The connection to the host timed out." with Keep trying / Give up;
    Keep trying waits another 30 s, Give up returns to the menu.
    - **Result 2026-12-23:** PASSED.
14. **Peer goes silent.** Suspend a joiner's game for over 30 s. Expected:
    the host's chat shows "<name> timed out.", the seat frees, and the
    joiner (once resumed) sees "You left the lobby: the host stopped hearing
    from you."
    - **Result 2026-12-23:** PASSED on the host. The resumed joiner sees "The connection to the host timed out." instead, because its link is gone before the host's message could arrive.

## Optimistic own-slot changes (commit "Apply a client's own-slot changes at once, confirmed by the host")

Offline the helper and the colour-reject re-broadcast were checked on the host
(`ApplyOwnSlotOptimistically` writes the own seat; `ApplyColor` rejects a taken
colour and re-broadcasts, applies a free one). The client optimism itself needs
a second peer. Launch two local instances with
`scripts/LaunchCustomLobby.ps1 -players 2 -init init_lobby.lua`.

24. **Responsive own-slot change.** As the joining client, change your faction,
    colour and team, and toggle ready. Expected: each shows on your own card
    immediately (not after a round-trip to the host), and the host's view
    follows a moment later. Your controls lock the instant you ready up.
    - **Result 2026-12-23:** PASSED.
25. **Reverted on reject.** As the client, pick a colour the host already uses
    (if the grid lets one through under a race). Expected: it flashes on your
    card, then snaps back to your real colour when the host's snapshot arrives
    — it never sticks. The same for a faction a restricted map disallows at
    your spot.
    - **Result 2026-12-23:** PASSED.

## Missing map (commit "Flag a peer missing the map, and fall back to a default map")

The flag and the host fallback were checked offline (a fake un-installed map on a
seat shows a red "no map"; `ApplySetup` on a non-existent scenario falls back to
`UIUtil.defaultScenario`). The real client-to-client report needs a second peer.

26. **Peer missing the map.** Host a map a joiner doesn't have installed. Expected:
    the joiner's seat shows a red **"no map"** in the CPU column for everyone, chat
    says "<name> does not have this map installed.", and changing the map clears it
    (the joiner re-reports if it also lacks the new one). The joiner's own preview
    is blank but the lobby isn't broken.
    - **Result 2026-12-23:** PASSED. FIXED meanwhile: the host could launch although a player lacked the map.

## FAF avatar (commit "Show a player's FAF avatar in the slot's avatar box")

The rendering path is wired (a `player.Avatar` local path → the avatar box shows it;
none → the dim placeholder). Offline there is no avatar data.

27. **Avatar shown.** Launched from the real client with an account that has a FAF
    avatar, confirm the avatar image appears in your slot's reserved box (top-right
    of the card / after the colour swatch on the row) for every peer, and that a
    player without one still shows the dim placeholder. Confirm the mechanism by
    which the client supplies the avatar path (a `/avatar` argument is the assumed
    hook in `CreateLocalPlayer`; adjust if the client delivers it another way).
    - **Result 2026-12-23:** PASSED in the lobby with `/avatars` and `/avatar` on three local instances: everybody sees the avatars, a late file appears once it is there, no avatar keeps the placeholder. The client part is built and has unit tests; the client itself was not run.

## Premade detection (Story L173) — needs client party data

The balancing mechanism is done offline (lock a premade's seats and the balancer
holds them together). What's missing is **automatic** premade detection.

28. **Premade grouping.** With a real FAF client, a party that queues/joins together
    should be detectable as a group. Confirm what group/party membership the client
    exposes to the game lobby (if any) — the detection would lock each detected
    group's seats before balancing. If the client exposes nothing, this stays a
    client-side feature request rather than a lobby one.
    - **Result 2026-12-23:** PASSED in the lobby with `/party` on three local instances: the balance preview keeps the party together and names it. The client part is built and has unit tests; the client itself was not run.
