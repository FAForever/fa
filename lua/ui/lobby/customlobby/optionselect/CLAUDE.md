# Option select

The custom lobby's **options dialog**: everything the host sets up for a game in one place. It is built like the
hosting dialog of the FAF client, with the options on the right and without its choice of game type on the left:
the game's title on top, then the columns **Mods / Map / Selected map / Options**. Opened by the "Options" button
in [`../config/CustomLobbyConfigInterface.lua`](../config/CustomLobbyConfigInterface.lua).

> Read [`../CLAUDE.md`](../CLAUDE.md) first (the lobby's MVC + the layout/init gotchas), then the
> map/mod dialog docs — this mirrors them.

## Files

| File | Role |
|------|------|
| [CustomLobbyOptionSelect.lua](CustomLobbyOptionSelect.lua) | the dialog (transient `Popup`), as large as the window allows up to a limit. Where that leaves less than 280 for the picked map, it has three columns, and the picked map is a low card over the maps (`Narrow`). It has a fixed size; when the game's window changes it is opened anew with all that was picked (`FollowWindow`, `Reopen`). Holds what the columns picked, swaps the map's and the mods' options as they change (a picked map starts with the values of its last game) and, on OK, applies all of it through the host-authoritative intents, the options last. Owns no synced state. Who can't change the game gets it to look at (`Viewing`), laid out the same. A map clicked in the list is then only shown, with a button back to the map of the game. It follows what the host changes (`FollowHost`), and OK applies only the player's own UI mods. |
| [CustomLobbyPickerColumn.lua](CustomLobbyPickerColumn.lua) | the card all four columns extend: title and count, tabs, search with a button, the framed body, buttons. The rows are at the same height in every column. |
| [CustomLobbyOptionColumn.lua](CustomLobbyOptionColumn.lua) | the options: tabs for all and for the changed ones, search, one native **`Grid`** with a heading per source (lobby / map / mods), and the buttons for the **unit restrictions** (with their count) and to reset. Each row is `label … [value dropdown]`; a bar at its start and a tinted ground, as on a mod that is on, flag an option that's **not at its default**. Without `onReset` it is `ReadOnly`: the values are text. |

The other columns are in [`../modselect/`](../modselect/CLAUDE.md) and [`../mapselect/`](../mapselect/CLAUDE.md). The
restrictions have their own dialog ([`../unitselect/`](../unitselect/)), which opens over this one and applies its choice
itself.

The option domain logic lives one level up in [`/lua/ui/optionutil.lua`](/lua/ui/optionutil.lua) —
the `maputil.lua` / `modutilities.lua` sibling (inspired by Penguin5's `optionutil.lua`): it
**gathers** the schema from the three sources, and **interprets** options + values (default value,
current value, is-default, value index, display text, seed-defaults).

## The schema (reference data) vs. the values (synced)

The option **schema** is derived per-peer from the synced `ScenarioFile` + `GameMods` — it is
*reference data*, not a model (like the map/mod catalogs). The three sources:

- **lobby** — the static base options (team ∪ global ∪ AI) from [`../../lobbyOptions.lua`](../../lobbyOptions.lua);
- **scenario** — the selected map's `_options.lua`, via the map catalog's `LoadOptions`
  ([`../mapselect/CustomLobbyMapCatalog.lua`](../mapselect/CustomLobbyMapCatalog.lua) — the lobby's
  one reader of scenario files; the `_options.lua` name mirrors `_scenario.lua` / `mod_info.lua`);
- **mods** — each selected sim mod's `/lua/AI/LobbyOptions/lobbyoptions.lua` (`AIOpts`).

Only the option **values** sync: the host edits them here and they ride in the launch model's
`GameOptions` (broadcast via `BroadcastLaunchInfo`, applied in `ProcessSentLaunchInfo`). Applying them
seeds defaults + drops keys absent from the current schema, so confirming is also the
**reconciliation** the [`../CLAUDE.md`](../CLAUDE.md) options-slice note called for.

## Why a `Grid`, not the pooled list

The map/mod lists are text-only and virtualise by hand. Option rows hold a live **`Combo`** each,
which is painful to repaint on every scroll tick. The native `Grid` hides off-screen rows itself,
so the combos are created once (per filter rebuild) with no clipping tricks and no per-scroll
churn. Rows are rebuilt only when the **filter** (search / tab / other options) changes — never on a
value edit — so editing never disturbs an open dropdown.

## Known gaps (deliberate, for a later pass)

- **Host-only.** Options are all host-dictated + synced, so the dialog is host-only (the button
  hides for clients; the intent is host-gated regardless). No read-only client view yet.
- **No live cross-mod/scenario key-clash handling.** `optionutil` de-dups within a source by key;
  it doesn't resolve a scenario option colliding with a base lobby key (rare).
