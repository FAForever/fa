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
-- The look is the FAF client's: flat surfaces a step apart, hairlines, round corners, its font sizes and its
-- colours, in whichever of its themes the player uses (`CustomLobbyTheme`).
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
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local LazyVarCreate = import("/lua/lazyvar.lua").Create
local Themes = import("/lua/ui/lobby/customlobby/customlobbythemes.lua")

-------------------------------------------------------------------------------
--#region Colour tokens (aarrggbb)

--- The colour roles, by what they mean: surfaces, borders, text, accents, player names, overlays. Each is a
--- LazyVar over the theme's colour, which a control takes like any other colour and follows when the theme
--- changes. The values are the FAF client's (`CustomLobbyThemes`).
---@type table<string, LazyVar<Color>>
Color = {}
for role, color in Themes.Themes[Themes.Default] do
    Color[role] = LazyVarCreate(color)
end

--- Takes the colours of a theme.
---@param colors table<string, Color>
function SetColors(colors)
    for role, color in colors do
        Color[role]:Set(color)
    end
end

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

--- The type families: the client's font for everything, which the lobby's skin brings.
Font = {
    Body  = UIUtil.bodyFont,
    Label = UIUtil.bodyFont,
    Title = UIUtil.bodyFont,
    Button = UIUtil.bodyFont,
    Fixed = UIUtil.fixedFont,
    --- For what has to stand out. The game's own font has no bolder cut.
    Strong = LazyVarCreate(),
}
Font.Strong:Set(function()
    local font = UIUtil.bodyFont()
    return font == Themes.Font and Themes.StrongFont or font
end)

--- `text` in capitals, also those outside of ASCII, which `string.upper` leaves alone or breaks (UTF-8).
---@param text string
---@return string
function Capitals(text)
    text = string.gsub(text, "[a-z]+", string.upper)
    -- Latin: 'à' to 'þ' lie 32 over their capitals, but for the division sign
    text = string.gsub(text, "\195([\160-\182\184-\190])", function(byte)
        return "\195" .. string.char(string.byte(byte) - 32)
    end)
    -- Cyrillic: two rows, the second of which has its capitals in the row before
    text = string.gsub(text, "\208([\176-\191])", function(byte)
        return "\208" .. string.char(string.byte(byte) - 32)
    end)
    return (string.gsub(text, "\209([\128-\143])", function(byte)
        return "\208" .. string.char(string.byte(byte) + 32)
    end))
end

--- How the looks of `CustomLobbyBox` are drawn where the theme brings no textures for them, by look.
---@type table<string, UICustomLobbyBoxShape>
Shapes = {}

--- How far a text centred beside something has to go down to look centred.
TextDrop = 0

--- The type-size scale (what is passed to `UIUtil.CreateText`), as the client has it.
Size = {
    Tiny     = 12,   -- timestamps, tiny meta
    Small    = 12,   -- dense secondary text
    Body     = 13,   -- normal body text
    Label    = 13,   -- control labels, list rows
    Subtitle = 13,   -- section / tab headers
    Title    = 18,   -- the lobby's name, panel titles
    Hero     = 18,   -- dialog titles
}

local ClientSizes = table.copy(Size)

--- Takes the sizes of text, the shapes of boxes and the drop of a look, or the client's without arguments. What is
--- built already keeps its own.
---@param sizes? table<string, number>
---@param shapes? table<string, UICustomLobbyBoxShape>
---@param textDrop? number
function SetForm(sizes, shapes, textDrop)
    for step, size in sizes or ClientSizes do
        Size[step] = size
    end
    Shapes = shapes or {}
    TextDrop = textDrop or 0
end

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

--- The ground of a heading in a list, lighter than the rows, so the heading doesn't pass for one of them.
---@param row Control
---@return Bitmap
function HeadingGround(row)
    local bitmap = Bitmap(row)
    bitmap:SetSolidColor(Color.Border)
    bitmap:DisableHitTest()
    -- a gap below, or two headings in a row would run together
    LayoutHelpers.FillParent(bitmap, row)
    bitmap.Bottom:Set(function() return row.Bottom() - LayoutHelpers.ScaleNumber(1) end)
    return bitmap
end

--- The surface under an area: a card of the lobby, or another look of `CustomLobbyBox`. It stands out by 8 on
--- every side and takes no clicks.
---@param control Control
---@param look? string
---@param side? number      # how far it stands out to the left and right, if not 8
---@param above? number     # the same at the top and bottom
---@return UICustomLobbyBox
function Frame(control, look, side, above)
    return import("/lua/ui/lobby/customlobby/customlobbybox.lua").Surround(control, look, side, above)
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
