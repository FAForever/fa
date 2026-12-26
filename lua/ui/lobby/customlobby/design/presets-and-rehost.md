# Presets, rehost, and the roster

Two linked questions that the rebuild had left open (USER_STORIES L147, L150), and the
decisions taken.

## 1. Do named setup presets include the players? — No, setup-only by design (L147)

A named setup preset ([`CustomLobbyPresets`](../CustomLobbyPresets.lua), the right column's
**Presets** dialog) stores **map / options / mods / restrictions** — the reusable *rule
configuration* — and **not** the roster (players / observers / their teams / colours).

Why setup-only:

- **A roster is session state, not configuration.** A seated player is a live peer: its
  `OwnerID` is this session's lobby connection id, its rating/colour/country come from the
  connected account. None of that is meaningful the next time you load the preset, with a
  different set of peers connected — the stored ids would never match, so a "players" field
  would be stale noise 99% of the time.
- **Rehost already restores the roster, by a separate path.** The one case where putting
  people back *does* make sense — replaying the game you just finished — is served by the
  **`lastGame`** capture: launch auto-saves both the setup (as the reserved `lastGame`
  preset) and the seating (`BuildRosterSnapshot` → `CustomLobbyPresets.SaveLastRoster`),
  and `RequestRehost` reseats from that roster (AIs with faction/team/colour, humans as
  they rejoin). Keeping that roster snapshot *out* of the named-preset shape keeps the two
  concerns from entangling (the user's Story L185 wish, applied here to setup vs. roster).
- **AIs are the one grey area** — an AI has no peer id, so an AI-only setup *could* travel
  in a preset. But a half-roster (AIs yes, humans no) is more confusing than useful, and
  the rehost path already carries AIs. So presets carry no players at all; the line is
  simple and predictable.

Net: **presets = setup; rehost = setup + roster.** L147 is resolved by this decision (the
"players" clause is intentionally not implemented); the Presets dialog and
`BuildSetupSnapshot` stay setup-only.

## 2. Rehost and a human squatting in a returning player's seat (L150)

The legacy lobby, when it reseated the previous game's players on rehost, **displaced
whoever was sitting in a returning player's old seat to the observers** so the returner
got their spot back. The rebuild originally kept the squatter and gave the returner a free
seat instead.

Decision: **match the legacy behaviour.** `RehostSeatFor(instance, ownerId)` now frees the
returning player's old seat — an AI there is removed, and a *different human* there is moved
to the observers (`MoveToObserver`) — so the returner reclaims their exact seat. This runs
both when a returner joins (`ProcessAddPlayer`) and when the host rehosts with players still
present (`RequestRehost`). L150 is resolved.

The edge case (the squatter is itself a returning player in the wrong seat) resolves the same
way it did in the legacy lobby: they are moved to observers and reseated when their own seat
is processed. We deliberately don't build a global seat-assignment solver for this — the
rehost roster is best-effort, and a simple, predictable "the old seat wins" rule matches what
players expect from the legacy lobby.
