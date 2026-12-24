# Map select

The two **map columns** of the options dialog ([`../optionselect/`](../optionselect/CLAUDE.md)), the list of the
maps and the picked map, and the lobby's map data.

> Read [`../CLAUDE.md`](../CLAUDE.md) first (the lobby's MVC + the layout/init gotchas). This doc
> is map-select-specific.

## Files

| File | Role |
|------|------|
| [CustomLobbyMapSelect.lua](CustomLobbyMapSelect.lua) | the map column: tabs for all maps and the **favourites** (`CustomLobbyMapFavorites`), search by name or author, the filter button and a random pick. `OnPicked` tells the dialog what was clicked; it sets nothing itself, and no filter ever changes the picked map. For who can't change the game (`Viewing`) a click only shows the map, and the button leads back to the map of the game. |
| [CustomLobbyMapFilter.lua](CustomLobbyMapFilter.lua) | the filter (size and player count with a comparison, official or custom, AI markers, old versions) and the **popover** it is set in, which lies over the list. A new filter is one entry in `Rows`. |
| [CustomLobbyMapDetails.lua](CustomLobbyMapDetails.lua) | the column of the picked map: preview with its overlay buttons, the name (opens the map's page if it has an allowed one), the strip of facts (`../config/CustomLobbyMapFacts`), author and version, the description. `compact` is the low card for narrow windows, where the description is the tooltip of the name. `Problem` says which file is missing; the dialog can't be confirmed then. |
| [CustomLobbyMapCatalog.lua](CustomLobbyMapCatalog.lua) | the lobby's **own** scenario data layer (also `IsOfficial(scenario)`, for the filter and the "Random Map" option) — and its single source of truth for what a scenario is, with **no MapUtil dependency** (the `_scenario.lua` / `_save.lua` `doscript` loaders + start-spot derivation are re-implemented here as small pure locals). Async enumeration of playable skirmish maps (streams into a `Scenarios` `LazyVar` across frames via `EnsureLoaded`; *not* `MapUtil.EnumerateSkirmishScenarios`), plus on-demand `LoadInfo` / `LoadSave` / `LoadMarkers` / `LoadOptions` (the save is memoised by path with a FIFO bound — the save `doscript` is expensive and browsing re-loads the same maps; `LoadMarkers` extracts the preview's start-spot / mass / hydro / wreck points so callers never touch the raw save; `LoadOptions` reads + validates the map's `_options.lua` schema, so the catalog is the one reader of every scenario file — `_scenario.lua` / `_save.lua` / `_options.lua`). **Reference data, never synced** — local only; the host syncs just its `ScenarioFile` choice. |
| [CustomLobbyMapFavorites.lua](CustomLobbyMapFavorites.lua) | the favourite maps, by folder, in a LazyVar and the preferences. Shared with the FAF client over the link; `Unshared` holds what it hasn't heard yet |
| [CustomLobbyMapList.lua](CustomLobbyMapList.lua) | the scrollable, **virtualised** list: a fixed pool of **text-only** rows (name, players and size in columns, the favourite's star) reused while scrolling, standard scrollbar contract, mouse-driven (no keyboard focus — a custom Group list can't take it; the dialog passes the arrow keys on). |

## Textures: a `MapPreview` frees them, a `Bitmap` doesn't

Measured in the running lobby, by the memory of the process:

| | loaded | held | after `ClearTexture` / `Destroy` | second time |
|---|---|---|---|---|
| 150 maps in as many `MapPreview`s (`SetTextureFromMap`) | 270 MB | 331 MB | 277 MB | 332, then 276 MB |
| 16 large pictures in `MapPreview`s (`SetTexture`) | - | 660 MB | 335 MB | 661, then 335 MB |
| the same 16 pictures in `Bitmap`s | 231 MB | 372 MB | 372 to 376 MB | no more than that |

- A **`MapPreview`** owns its texture. The next one, `ClearTexture` and `Destroy` let go of it. Going through 60 maps
  three times in one preview didn't grow the process.
- A **`Bitmap`** loads through a cache by name that is never emptied. A picture costs its memory once, for good.

So:

- A picture of a single map (the map, its slopes, its masks) goes into a `MapPreview`, and is cleared while hidden.
  `CustomLobbyScenarioPreview` does both.
- Pictures that all maps share (mass, hydrocarbon, wrecks) are `Bitmap`s. They are loaded once into hidden templates,
  and every marker shares them with `ShareTextures`. The templates' `OnHide` returns `true`, so that a parent's `Show()`
  can't reveal them.
- The list stays **text-only**. A preview per row is freed again, but a map's own picture can take over 20 MB while it
  shows, and loading a page of them holds up scrolling.
