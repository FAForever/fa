# Style foundation — design tokens

[`CustomLobbyStyle.lua`](../CustomLobbyStyle.lua) is the single source of the custom lobby's **visual
tokens**: its colour palette, spacing scale and type scale, plus a couple of trivial control factories.

## Why

Every component used to hard-code its own hex strings and magic pixel gaps, so the *same role* drifted
across files — muted text was `ff9aa0a8` in one place and `ff8a909a` in another; a panel fill `ff141a20`
here and `ff1a2630` there; "4px of padding" written as a bare `4` in dozens of layouts. The UI read as
slightly-off because nothing shared a value. The fix is not a restyle — it is to **name each role once**
and have components reference the token, so the look is consistent and a future visual pass changes one
file instead of a hundred call sites.

The values are those of the FAF lobby: black and grey panels, its text colours and its name colours (host,
ourselves, others, AI). Frames, buttons and drop-downs are its art and follow the skin of our faction.

## What's in it

- **`Color`** — semantic roles (not hues): surfaces (`SurfaceSunken` / `Surface` / `SurfaceRaised` /
  `BackdropDeep` / `Scrim`), borders (`BorderSubtle` / `Border` / `BorderStrong`), text (`TextBright` →
  `TextBody` → `TextSecondary` → `TextMuted` → `TextFaint`, plus `TextInverse`), accents (`Accent` /
  `AccentStrong` / `AccentSoft` / `Gold` / `Warning` / `Positive` / `Negative` / `Whisper`) and overlays
  (`OverlayHover` / `OverlayPress`). Literal `aarrggbb` strings — fixed, while the art around them follows
  the skin.
- **`Space`** — a step scale (`Xs`=2 … `Xxxl`=24), unscaled px (pass through `LayoutHelpers`).
- **`Font`** — the type families via `UIUtil` (`Body` / `Title` / `Label` / `Fixed`), so they follow the skin's fonts.
- **`Size`** — a point-size scale (`Tiny`=11 … `Hero`=22).
- **Factories** — `Surface(parent, variant)` (a filled surface bitmap), `Frame(control)` (the metal frame), `Panel(parent, name)`
  (a main-screen panel: glass and frame), `Divider(parent)` (a 1px subtle
  line), `HoverOverlay(parent)` (a hidden faint hover highlight). Trivial, so a component doesn't re-pick
  the right fill / overlay hex each time.

## Panels and buttons

- Everything on the main screen is in a **panel**, and a panel is built one way: title bar or tabs, content,
  a row of cells at the foot. Its parts reach from edge to edge. Panels share their edges with their
  neighbours; the gap between two is 15.
- **Cells** (`Controls.CreateCell`) are the buttons of a panel: flat, `CellHeight` high, in rows of equal
  columns that fill the width (`Controls.LayoutCells`), 1px apart. A cell belongs to the panel whose content
  it changes. An active one is lighter with a gold line along its bottom.
- **Metal buttons** are for the notches of the lobby's frame art, one in each, and for the buttons that close
  a dialog.

## How to use it

```lua
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

text:SetColor(Style.Color.TextBody)
UIUtil.CreateText(parent, label, Style.Size.Label, Style.Font.Body)
local well = Style.Surface(parent, 'sunken')
```

Reach for a token whenever a role already has one. A genuinely one-off colour (a single component's tint
that is not a shared role — e.g. the chat input's whisper-border tint) may stay a local constant, clearly
commented as a one-off; tokens are for the *shared* roles, not a dumping ground.

## Rollout

[`social/CustomLobbyChatPanel.lua`](../social/CustomLobbyChatPanel.lua) is the first component migrated
(the exemplar): its colour + type constants reference the tokens, and it uses `Style.Surface` /
`Style.HoverOverlay`. The rest of the lobby is migrated incrementally — swap a file's hard-coded hex /
sizes for the matching tokens when you next touch it — and new components use the tokens from the start.
