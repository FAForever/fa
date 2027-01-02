---
layout: page
title: Classic UI style
parent: Development
permalink: development/classic-ui
---

# Classic UI style

What the game's own interface is made of, for anyone (or any agent) who builds a new panel that has to look as if it had always been there. Read [`agents/ui.md`](https://github.com/FAForever/fa/blob/develop/agents/ui.md) for how controls are built and laid out. This page is about how they look.

The replay timeline (`lua/ui/game/replay_timeline_look.lua`) is an example of a panel with many small controls that is built this way, see [Example: the replay timeline](#example-the-replay-timeline).

## Order of preference

1. **Use a factory from `/lua/ui/uiutil.lua`** when one makes the control you need.
2. **Use an existing texture** through `UIUtil.SkinnableFile`. Search all four skins and `common` before you decide that something is missing: an eye, a pin, and a skull are all there, under `orders`, `menu-btns`, and `unit-over`.
3. **Draw a rectangle** with `Bitmap:SetSolidColor` for data: graphs, lanes, lines, and marks in an army's colour.
4. **Make a new texture** only when the first three fail, by the rules under [Making a new texture](#making-a-new-texture).

## How a texture is found

`UIUtil.SkinnableFile('/game/panel/panel_brd_m.dds')` looks in the folder of the current skin and then in the skin's default:

| Skin | Folder | Falls back to |
|---|---|---|
| `uef`, `cybran`, `aeon`, `seraphim` | `/textures/ui/<skin>/` | `/textures/ui/common/` |
| `random` | `/textures/ui/random/` | `/textures/ui/uef/`, then `common` |

- It returns a function, so a `Bitmap` that gets it changes with the skin. `UIUtil.UIFile` returns the name for the current skin only.
- Most textures are not in this repository but in the game's own `gamedata/textures.scd`, a zip archive. Look in both. A file in the repository replaces the one in the archive.
- A texture can be missing from one skin and fall back to `common`, which mostly looks like UEF. The bar channel is an example: Seraphim has none.
- Textures have empty edges. A size below is that of the file, the part you see is smaller.

## Textures

![The textures in the four skins]({{ 'assets/images/development/classic-ui/textures.png' | relative_url }})

### Panels and boxes

All are nine-patches of nine files: `ul`, `horz_um`, `ur`, `vert_l`, `m`, `vert_r`, `ll`, `lm`, `lr`.

| Path | Look | Used for |
|---|---|---|
| `/game/panel/panel_brd_*` | Thin lit frame, dark see-through fill. Corners are 24 pixels (UEF, Cybran) or 28 (Aeon, Seraphim) | A panel with no title: chat options, dialogue |
| `/game/mini-map-glow-brd/mini-map-glow_brd_*` | A line that glows, dark inside, no fill (there is no `m`). Corners are 40 pixels, the line runs 7 to 8 pixels inside them | Minimap without a title bar, and the ReUI mods |
| `/game/chat_brd/chat_brd_*` | The same with a title bar | Chat window |
| `/game/mini-map-brd/mini-map_brd_*` | The same with a title bar, made for `Window` | Minimap, and `UIUtil.CreateWindowStd` |
| `/game/chat_brd/drop-box_brd_*` | One-pixel frame, almost black fill, 16 pixel corners | What lies over a panel: drop-down lists, hints, cards |
| `/game/options-panel/options_brd_*` | Metal corners with lights | In-game menu |
| `/game/score-panel/panel-score_bmp_{t,m,b}` | Three parts of a fixed width, only the height grows | Score panel |
| `/game/filter-ping-panel/filter-ping-panel01_{l,c,r}_bmp` | Three parts of a fixed height, only the width grows | Panels at the screen's edge |
| `/game/bracket-left/`, `/game/bracket-right/` | Metal clamps in the faction's design | Beside a panel docked to the screen's edge |

### Buttons

A button has `_up`, `_over`, `_down`, and `_dis` files. A checkbox has the same with `-d` (not selected) and `-s` (selected).

| Path | Size | Used for |
|---|---|---|
| `/widgets02/small_btn_*` | 148 x 36 | Buttons with a label in in-game dialogs |
| `/scx_menu/small-btn/small_btn_*` | | Buttons with a label in menus |
| `/BUTTON/medium/`, `/BUTTON/large/` | | Buttons with a label in lobby dialogs |
| `/game/construct-sm_horiz_btn/que_btn_*` | 60 x 28 | Flat list button of the construction panel |
| `/game/pause_btn/{play,pause}_btn_*` | 56 x 48 | Play and pause |
| `/game/options_tab/` | 56 x 48 | Round buttons of the tab at the top: menu, diplomacy, objectives |
| `/game/menu-btns/{pin,pinned,config,default,close}_btn_*` | 24 x 24 | Buttons in a window's title bar. `pin` lies on its side, `pinned` stands |
| `/game/tab-{l,t,r}-btn/tab-{open,close}_btn_*` | 28 x 20 for `t` | The arrow that folds a panel away, made by `UIUtil.CreateCollapseArrow` |
| `/game/orders/*_btn_*` | 48 x 48 | Orders. The same in every skin |

### Pictures

| Path | Size | Used for |
|---|---|---|
| `/game/construct-sm_btn/{rewind,back,forward,fforward}_{on,off}` | 24 x 52 | Previous and next. `pause_{on,off}` belongs to them: the flat pause sign |
| `/game/construct-sm_nav_horiz_btn/{up,down}_{on,off}` | 60 x 16 | Small arrows |
| `/game/construct-tech_btn/{t1,t2,t3,t4}_btn_*` | 32 x 32 | Tech levels, `t4` is experimentals |
| `/icons/units/<id>_icon.dds` | 64 x 64 | A unit, by its blueprint id |
| `/game/strategicicons/icon_*_rest.dds` | 12 to 20 | A unit's strategic icon. Grey, `Bitmap:SetColorMask` gives it a colour |
| `/game/unit-over/icon-skull_bmp.dds` | 24 x 24 | Destroyed |

### Bars

| Path | Size | Used for |
|---|---|---|
| `/game/resource-bars/mini-{mass,energy}-bar-back_bmp` | 160 x 16 | The channel a bar runs in |
| `/game/resource-bars/mini-{mass,energy}-bar_bmp` | 160 x 16 | The bar itself, green or orange in every skin |
| `/dialogs/time-units-tabs/energy_bmp` | 12 x 24 (common), 16 x 28 | A small light |
| `/small-vert_scroll/` | | Scrollbar, made by `UIUtil.CreateVertScrollbarFor` |

## Factories in `uiutil.lua`

| Function | Makes |
|---|---|
| `CreateText(parent, label, size, font, dropshadow)` | A text. In-game panels use `UIUtil.bodyFont` with a drop shadow |
| `CreateButtonStd(parent, path, label, size)` | A button with the `_btn_up/_down/_over/_dis` files of a path, and the usual sounds |
| `CreateDialogButtonStd(...)` | The same with the dialog font and colour |
| `CreateCheckboxStd(parent, path)` | A checkbox with the `-d_btn_*` and `-s_btn_*` files of a path |
| `CreateCheckbox(parent, path, label)` | A checkbox with the `d_*` and `s_*` files of a path, with a label |
| `CreateCollapseArrow(parent, 'l' or 't' or 'r')` | The arrow that folds a panel away |
| `CreateWindowStd(parent, title, icon, pin, config)` | A window the player can move and resize, in the minimap's frame |
| `CreateNinePatchStd(parent, path)`, `SurroundWithNinePatch` | A nine-patch from files with long names: `topLeft.dds`, `center.dds` |
| `CreateVertFillGroup`, `CreateHorzFillGroup` | A panel of three parts, `_bmp_t/_m/_b` or `_bmp_l/_m/_r` |
| `CreateVertScrollbarFor(control)` | A scrollbar beside a control |
| `CreateDialogBrackets(parent, ...)` | Metal corners around a menu dialog |
| `QuickDialog`, `ShowInfoDialog`, `CreateInputDialog` | Whole dialogs |

`InitStd` in `/lua/ui/controls/ninepatch.lua` reads files named `_brd_ul` and so on. Tooltips come from `/lua/ui/game/tooltip.lua`.

## Colours and fonts

`UIUtil` has these as LazyVars that follow the skin: `fontColor`, `highlightColor`, `disabledColor`, `factionTextColor`, `factionBackColor`, `tooltipTitleColor`, `tooltipBorderColor`, `bodyFont` (Arial), `titleFont` and `buttonFont` (Zeroes Three). Their values are in `/lua/skins/skins.lua`.

`fontColor` is the same in every skin unless the player turns on faction font colours.

The textures use more colours than that. These are measured from the files:

| | UEF | Cybran | Aeon | Seraphim |
|---|---|---|---|---|
| Panel frame | `bad1d3` | `c61c29` | `6baa4a` | `efe7a5` |
| Panel fill (black, alpha) | `93` | `59` | `66` | `40` |
| Pictures and arrows | `a5d3de` | `ff7931` | `a5fb84` | `ffe700` |
| Window buttons | `7bd3d6` | `f7ba29` | `bdfb5a` | `ffc74a` |
| Tech levels | `84cbce` | `ff7900` | `a5fb84` | `ffb200` |

Cybran has two accents: red for frames, orange for what can be clicked.

## Example: the replay timeline

The replay timeline has many small controls and small texts, more than the panels around it. It uses the classic frame and buttons, and adds only what they lack.

![The replay timeline in the four skins]({{ 'assets/images/development/classic-ui/replay-timeline.png' | relative_url }})

![The hover card, a jump, the time under the mouse, and the closed eye]({{ 'assets/images/development/classic-ui/replay-timeline-states.png' | relative_url }})

**From the game's own textures**

- **Panel:** `/game/panel/panel_brd_*`, so the corners are cut or round as the skin has them, and the frame has the faction's colour on all sides.
- **Card over the panel:** `/game/chat_brd/drop-box_brd_*`.
- **Buttons:** `/game/construct-sm_horiz_btn/que_btn_*`, cut into two ends and a middle. A dark rectangle lies over the middle, as a label is hard to read on the bright face. Under the mouse the rectangle is lighter, and while pressed almost gone.
- **Tab under the panel:** a dark rectangle with lines in the skin's colour on three sides. It touches the panel's lower edge, so it reads as a part that sticks out.
- **Arrow at the screen's edge:** `/game/tab-t-btn/tab-open_btn_*`, upside down through `Bitmap:SetUV`. It stands for the panel while that is hidden.
- **Channel and knob:** `/game/resource-bars/mini-energy-bar-back_bmp` and `/dialogs/time-units-tabs/energy_bmp`.
- **Kinds of moments:** the ring of the experimental button, the tech buttons, the skull, and the waypoints' nuke (`/game/waypoints/nuke_btn_up`, round with a black rim and clear corners), which players know. They keep their colours and are only cropped to one size. A unit's own icon is used where it says which unit.

**Reading over bright terrain**

- The map shows through the panel. The fills in the skins' textures let through very different amounts of it, so `Panel` adds a little black under each, less for UEF and more for Seraphim.
- Rows of small text and the graph have a `Backing`, a darker area only as large as they are.
- Text is Arial (`UIUtil.bodyFont`) of 11 units or more with a drop shadow.
- What is off or minor is still a light tone of the skin. An army colour too dark for a thin line is lightened (`LineColor`).

**Textures of its own**

The signs on the buttons, the faction icons, and the soft lines and areas of the lanes are in `/textures/ui/common/game/replay-timeline/`, drawn by `scripts/generate-replay-timeline-textures.py`. Change the script and run it again, do not edit the files.

- They are white with an alpha channel. `Bitmap:SetColorMask` gives them their colour in the game, so one file serves every skin, army, and state. It changes only red, green, and blue: `Bitmap:SetAlpha` sets how strong it is. Both FAF's engine patches and scfa-re have it.
- They are drawn at twice their size in the interface. The filter averages them at a UI scale of 100%, and they stay sharp up to 200%.
- `SetUV` runs from the middle of the first pixel to that of the last. At the very edge the filter mixes in the opposite edge, which shows as a stray line.
- White stays white where the alpha is 0. A black edge there would show as a dark rim after filtering.
- The four factions' icons are white cut-outs in the army's colour. They come in two sizes: small shapes stay sharp only when a texture's pixel is a pixel on the screen, so there is one of 20 pixels for a UI scale of 100% and one of 40 for the larger ones. A faction from a mod gets its own icon (`UIUtil.GetFactionIcon`) on a square in the army's colour.

**Change**

- Colours change over 0.14 seconds, or at once with the option `scfa_reduce_motion`.
- A panel slides with its contents: they hang from its moving edge, and each part shows once it is clear of what it slides out from. Controls have no clipping.
- `Control:SetAlpha(alpha, true)` gives every child the same alpha and flattens the design. `Fade` in the look file fades each part from its own.

## Making a new texture

Start from the nearest existing texture of each skin and change its picture. Do not colour one picture four times: the skins differ in shape as well.

**Shape**

- UEF and Cybran cut their corners at 45 degrees. Aeon and Seraphim round them.
- UEF and Cybran frames are a hard line, one or two pixels wide, that fades inwards. Aeon and Seraphim frames glow outwards for about six pixels, and their files are four pixels larger per corner to make room.

**A button's face**

- `_up` is a black to grey gloss: `5f6465` at the top to `2b2c2b` above the middle, a hard step to black, then up to about `232223` at the bottom. Only the rim and the picture have the faction's colour.
- `_over` is the same gloss in the faction's colour at medium brightness.
- `_down` is the same again, much brighter, with a white or dark picture.
- `_dis` has no colour, or the picture in a dark grey.

**A picture**

- One flat colour from the table, no outline, with a soft dark shadow of one or two pixels around it so it reads on any map.
- Drawn on the pixel grid for its size. Do not scale one large picture down.
- For a window button: `_up` is the picture alone, `_over` puts a dark tile behind it, `_down` a bright tile with a white rim and a white picture.

**The file**

- DDS with alpha, width and height multiples of four, at least two empty pixels at each edge.
- Name it as its neighbours are named, so that a factory finds it: `<name>_btn_{up,over,down,dis}.dds`, `<name>_brd_{ul,...}.dds`.
- Put it in all four skin folders. With a file in `common` only, every faction gets the UEF look.

## Pitfalls

- **Stretching.** A texture with a rim gets a blurred rim when it is stretched. Cut it into two ends and a middle with `Bitmap:SetUV`, and stretch only the middle.
- **Nine-patch corners lie outside** the rectangle `NinePatch:Surround` gives it. The padding is how far the frame moves in.
- **UI scale.** Test at 100% and at 150% or more, where your panel may also lie over others for the first time. Sizes you set yourself go through `LayoutHelpers.ScaleNumber`.
- **Fill.** A panel's fill lets much of the map through, most of all in the Seraphim skin, and other panels as well when yours lies over them. That works for a few large numbers. Small text or a graph needs a darker area of its own behind it.
- **Showing a control shows every child**, also those that were hidden. Hide them again in the same frame, or they flash.
- **The mouse's position.** On scfa-re `GetMouseScreenPos` returns NaN while the mouse is over a control. Use the controls' `MouseEnter` and `MouseExit` events to see what it is on.
- **Long names.** A text is as wide as its content. Give a player's name a `Right` edge and call `SetClipToWidth(true)`, or it runs into what is beside it.
- **Rotate through all four skins** before you call it done. A colour that reads well in UEF can vanish in Seraphim.
