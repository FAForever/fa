--******************************************************************************************************
--** Copyright (c) 2026 FAForever
--**
--** Permission is hereby granted, free of charge, to any person obtaining a copy
--** of this software and associated documentation files (the "Software"), to deal
--** in the Software without restriction, including without limitation the rights
--** to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
--** copies of the Software, and to permit persons to whom the Software is
--** furnished to do so, subject to the following conditions:
--**
--** The above copyright notice and this permission notice shall be included in all
--** copies or substantial portions of the Software.
--**
--** THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
--** IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
--** FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
--** AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
--** LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
--** OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
--** SOFTWARE.
--******************************************************************************************************

-- The custom lobby's **visual design tokens** — the single source of its palette, spacing scale and
-- type scale. Before this, every component hard-coded its own hex strings and magic pixel gaps, so the
-- same role drifted across files (muted text was `ff9aa0a8` in one place, `ff8a909a` in another; a panel
-- fill `ff141a20` here, `ff1a2630` there). This collapses each role to **one** named token.
--
-- Not a model and not on the wire — pure reference data (plus a couple of trivial control factories).
-- The lobby keeps its own dark palette on purpose (independent of the FAF skin's `UIUtil` colours), so
-- the colours live here as literal `aarrggbb` strings; the type *families* reference `UIUtil`'s fonts.
--
-- Usage:
--     local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
--     text:SetColor(Style.Color.TextBody)
--     UIUtil.CreateText(parent, label, Style.Size.Label, Style.Font.Body)
--     LayoutHelpers.SetDimensions(box, w, Style.Space.Xl)
--
-- A genuinely one-off colour (a single component's accent that is not a shared role) may stay a local
-- constant in that file — tokens are for the *shared* roles, not a dumping ground. When you reach for a
-- colour that a token already covers, use the token.

local UIUtil = import("/lua/ui/uiutil.lua")
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap

-------------------------------------------------------------------------------
--#region Colour tokens (aarrggbb)

--- Semantic colour roles. One canonical value each — pick the token by what it *means*, not its hue.
Color = {
    -- Surfaces — the dark blue-grey ramp, darkest (input wells) to lightest (raised/hover).
    SurfaceSunken  = 'ff10151b',   -- input fields, wells (text sits in them)
    BackdropDeep   = 'ff0e131a',   -- the deepest backdrop behind panels
    Surface        = 'ff141a20',   -- a panel / card fill
    SurfaceRaised  = 'ff1f262e',   -- a raised or hovered surface, a selected row
    Panel          = 'd0101820',   -- the backdrop of a main-screen panel; lets the lobby image glimmer
    Row            = 'ff1a232c',   -- a slot row / card
    RowHover       = 'ff222d38',
    RowOwn         = 'ff1f3a4c',   -- the local player's own seat
    Popup          = 'f0101418',   -- the fill of a menu / popover / picker
    Selected       = 'ff2c4a5e',   -- a selected row, the active tab, a toggle that is on
    Button         = 'ff2a333c',   -- a small text button
    ButtonHover    = 'ff37424d',
    Badge          = 'ff454c56',   -- a count pill
    Scrim          = 'cc101418',   -- the translucent backdrop behind a modal / popover
    Transparent    = '00000000',

    -- Borders.
    BorderSubtle   = 'ff2b333d',   -- a faint divider / input border
    Border         = 'ff2c3e48',   -- the default control border
    BorderStrong   = 'ff415055',   -- an emphasised / focused border

    -- Text — bright to faint.
    White          = 'ffffffff',   -- player names, a tint that keeps a texture's own colour
    Black          = 'ff000000',   -- text on a bright marker, the letterbox behind a map
    TextBright     = 'ffd0d4d8',   -- headings, the on-dark emphasis
    TextBody       = 'ffc8ccd0',   -- normal body text
    TextSecondary  = 'ff9aa0a8',   -- labels, secondary text (the most-used role)
    TextMuted      = 'ff6a707a',   -- timestamps, hints, a pending line
    TextFaint      = 'ff5a606a',   -- placeholder, disabled text
    TextInverse    = 'ff0e131a',   -- text ON a bright accent fill

    -- Accents.
    Accent         = 'ff7fb3ff',   -- the primary highlight (light blue) — selection, focus, links
    AccentStrong   = 'ff4060cc',   -- an active / pressed accent
    AccentSoft     = 'ffaecbff',   -- a soft accent tint
    Gold           = 'ffd9c97a',   -- a warm highlight — flags, "moved", a notable value
    Warning        = 'ffd0a24c',   -- a caution amber
    Positive       = 'ff7ad97a',   -- ready / success green
    Negative       = 'ffcc4040',   -- danger / error red
    NegativeSoft   = 'ffff6b6b',   -- error text on a dark surface
    NegativeFill   = 'ff7a2d2d',   -- the fill of something forbidden (a restricted unit)
    Rejected       = 'ff8a5a52',   -- a chat line the host dropped
    WhisperBorder  = 'ff6a5680',   -- the chat field's border while whispering
    Whisper        = 'ffc9a6e0',   -- private chat (a soft violet, distinct from the blue accent)

    -- Overlays — translucent white, laid over a surface.
    OverlayHover   = '22ffffff',   -- a faint hover highlight
    OverlayPress   = '33ffffff',   -- a stronger pressed highlight

    -- Markers — the numbered start spots on a map preview.
    Marker         = 'cc1c2228',
    MarkerMuted    = '661c2228',   -- a closed spot
}

--#endregion

-------------------------------------------------------------------------------
--#region Spacing + type scales

--- The spacing scale (unscaled px — pass through `LayoutHelpers`, which applies the pixel scale). Use a
--- step instead of a bare number so gaps line up across components.
Space = {
    None = 0,
    Xs   = 2,
    Sm   = 4,
    Md   = 6,
    Lg   = 8,
    Xl   = 12,
    Xxl  = 16,
    Xxxl = 24,
}

--- The type families (the lobby's fonts, via `UIUtil` so they follow the active skin's font files).
Font = {
    Body  = UIUtil.bodyFont,
    Title = UIUtil.titleFont,
    Fixed = UIUtil.fixedFont,
}

--- The type-size scale (point sizes passed to `UIUtil.CreateText`).
Size = {
    Tiny     = 11,   -- timestamps, tiny meta
    Small    = 12,   -- dense secondary text
    Body     = 13,   -- normal body text
    Label    = 14,   -- control labels, list rows
    Subtitle = 16,   -- section / tab headers
    Title    = 18,   -- panel titles
    Hero     = 22,   -- the lobby title
}

--#endregion

-------------------------------------------------------------------------------
--#region Control factories (trivial, shared)

--- Which colour each `Surface` variant fills with.
local SurfaceColors = {
    surface = Color.Surface,
    sunken  = Color.SurfaceSunken,
    raised  = Color.SurfaceRaised,
    panel   = Color.Panel,
    backdrop = Color.BackdropDeep,
    scrim   = Color.Scrim,
}

--- A plain filled surface `Bitmap` in the given variant (default `'surface'`). The caller lays it out.
--- Saves every component re-picking the right fill hex for a panel / card / well.
---@param parent Control
---@param variant? 'surface' | 'sunken' | 'raised' | 'panel' | 'backdrop' | 'scrim'
---@return Bitmap
function Surface(parent, variant)
    local bitmap = Bitmap(parent)
    bitmap:SetSolidColor(SurfaceColors[variant or 'surface'] or Color.Surface)
    return bitmap
end

--- A 1px divider `Bitmap` in the subtle border colour (hit-test disabled). The caller sizes it to a
--- 1px line and positions it (horizontal or vertical).
---@param parent Control
---@return Bitmap
function Divider(parent)
    local bitmap = Bitmap(parent)
    bitmap:SetSolidColor(Color.BorderSubtle)
    bitmap:DisableHitTest()
    return bitmap
end

---@class UICustomLobbyHoverOverlay : Bitmap
---@field SetHovered fun(self: UICustomLobbyHoverOverlay, hovered: boolean)

--- A faint hover-highlight overlay, off at first. The caller fills it over a row/button and switches it
--- with `SetHovered` on MouseEnter/MouseExit. It changes colour rather than visibility, because a grid
--- shows everything in its rows when it lays them out.
---@param parent Control
---@return UICustomLobbyHoverOverlay
function HoverOverlay(parent)
    local bitmap = Bitmap(parent) --[[@as UICustomLobbyHoverOverlay]]
    bitmap.SetHovered = function(self, hovered)
        self:SetSolidColor(hovered and Color.OverlayHover or Color.Transparent)
    end
    bitmap:SetHovered(false)
    bitmap:DisableHitTest()
    return bitmap
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

--- Hot-reload hook: re-imports this module after a couple of frames. Components re-read the tokens on
--- their next build; live controls keep the colour they were set until rebuilt.
function __moduleinfo.OnDirty()
    ForkThread(
        function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end
    )
end

--#endregion
