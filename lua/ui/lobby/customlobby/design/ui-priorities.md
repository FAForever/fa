# UI element priorities — a proposal

BlackYps collected the elements the lobby has to show in `docs/lobby/UI.md` on
[FAForever/fa#7156](https://github.com/FAForever/fa/pull/7156) (a spec-collection PR, never meant to
merge) and left the priority column empty. This note fills it in **as a proposal**: it is his document,
and nothing here is decided until he and Jip agree.

The scale is his:

- **1** must be immediately visible
- **2** may need a click or a hover, but is nice to have visible when there is room
- **3** should need a click, so the main screen stays uncluttered
- **4** even lower
- **0** not shown at all

The "Where it is now" column is the state of `feature/custom-lobby`, so a disagreement with a priority
is also a pointer to the code that would move.

## General

| Priority | Element    | Where it is now |
|----------|------------|-----------------|
| 1        | lobby name | Title bar. The host renames the game by clicking it; peers and the FAF game list follow (`GameOption Title`). |

## Map

| Priority | Element            | Where it is now |
|----------|--------------------|-----------------|
| 1        | Main map preview   | Right column, pinned above the tabs. Enlarge button for the large preview. |
| 1        | Map name           | The title of the map panel. Click opens the map's web page when it has an allowed one. |
| 2        | Map author         | "by …" on the strip at the bottom of the preview. |
| 1        | starting positions | On the preview (army icons, toggle). Click a spot to sit / swap. |
| 2        | Reclaim            | Mass and energy totals on the strip at the bottom of the preview; wrecks on the preview (resource toggle). |
| 3        | Water areas        | Visible in the preview image itself; a toggle under the preview for maps that ship a mask. |

## Game settings

| Priority | Element                   | Where it is now |
|----------|---------------------------|-----------------|
| 2        | Non-default-option        | Options tab, count on the tab; "hide default options" toggle. |
| 3        | default options           | Options tab. |
| 2        | Mod names                 | Mods tab; "game / UI" counts on the tab; amber "Unranked" note under the map when sim mods are on. |
| 3        | Mod description           | Hover on a mod in the Mods tab. |
| 3        | Mod url                   | Click a mod with an allowed web page (its name lights up on hover). |
| 2        | Mod icon                  | Mods tab, next to the name. |
| 2        | unit restriction count    | Count on the Restrictions tab; "Unranked" note under the map. |
| 3        | specific restricted units | Restrictions tab (preset icon + name; unit icon for a single unit). |

## Players

| Priority | Element           | Where it is now |
|----------|-------------------|-----------------|
| 1        | rating            | Slot. |
| 0        | division          | Not shown: decided 2026-11-26 that the lobby doesn't need it (the rating says enough). The client still passes `/division`, which the lobby reads and ignores. |
| 2        | game count        | Slot. |
| 2        | avatar            | Slot (reserved box; the image arrives from the client, live only). |
| 1        | selected color    | Slot swatch. |
| 2        | color selector    | Click the swatch (own seat while not ready; host for AIs). |
| 1        | selected factions | Slot icon strip (several icons = random among them). |
| 2        | faction selector  | Emblems in the header; click the factions of a seat. |
| 2        | country flag      | Slot. |
| 1        | ready             | Slot. |

## Slot state

| Priority | Element               | Where it is now |
|----------|-----------------------|-----------------|
| 1        | closed                | Slot; the host closes / opens it from the seat's menu, or all empty ones with the tool. |
| 1        | free                  | Slot. |
| 2        | number                | One-column rows. |
| 1        | team                  | Slot tag, or the column under a binary AutoTeams mode. |
| 2        | player pinned to slot | Lock stripe on the seat; "Locked" in the heading row when all seating is pinned. |

## Chat

| Priority | Element       | Where it is now |
|----------|---------------|-----------------|
| 1        | chat messages | Bottom-left Chat tab. |
| 1        | message box   | Bottom-left Chat tab. |

## Management

| Priority | Element                | Where it is now |
|----------|------------------------|-----------------|
| 2        | AI slot filling        | AI box of the host's tools; per-seat context menu. |
| 2        | autobalance            | Host's tools; opens the preview with Apply / Cancel. |
| 1        | combined team strength | Binary modes: the two side totals over the columns. Chosen teams: per-team totals over the observers. |
| 1        | game launch button     | Action bar, host only; the line beside it says what still blocks the launch. |
| 1        | game quality           | Under the map's name, for everyone (Trueskill, two teams only; hidden for spawn modes that move players at launch). |
