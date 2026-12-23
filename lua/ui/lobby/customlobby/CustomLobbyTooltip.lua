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

-- The lobby's tooltips: a small box like its menus, in the look and the theme the lobby has. The game's tooltip module
-- still says when one shows and where (`Tooltip.SetBuilder`), so everything in the lobby that has a tooltip gets these.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local WrapText = import("/lua/maui/text.lua").WrapText
local CustomLobbyBox = import("/lua/ui/lobby/customlobby/customlobbybox.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

local MaxTextWidth = 260
local PadX, PadY = 10, 8
local TitleGap = 4
local Margin = 5            -- between the box and what it is about

---@class UICustomLobbyTooltip : Group
---@field Box UICustomLobbyBox
---@field title? Text        # named as in the game's tooltips, whose module changes it
---@field desc Text[]        # a line each

--- Builds the tooltip of `parent`. The caller places it.
---@param parent Control
---@param title? UnlocalizedString
---@param description? UnlocalizedString
---@param width? number      # unscaled, of the text
---@return UICustomLobbyTooltip | nil
function Create(parent, title, description, width)
    title = title and LOC(title) or ""
    description = description and LOC(description) or ""
    if title == "" and description == "" then
        return nil
    end

    local tooltip = Group(parent, "CustomLobbyTooltip") --[[@as UICustomLobbyTooltip]]
    tooltip.Depth:Set(function() return parent.Depth() + 10000 end)
    tooltip.Box = CustomLobbyBox.Create(tooltip, 'menu')
    Layouter(tooltip.Box):AtLeftIn(tooltip, Margin):AtRightIn(tooltip, Margin):AtTopIn(tooltip, Margin):AtBottomIn(tooltip, Margin):End()

    local limit = LayoutHelpers.ScaleNumber(width or MaxTextWidth)
    local textWidth, textHeight = 0, 0

    --- Adds a line under the ones before.
    ---@param text string
    ---@param size number
    ---@param color Color | LazyVar<Color>
    ---@return Text
    local function addLine(text, size, color)
        local line = UIUtil.CreateText(tooltip, text, size, Style.Font.Body)
        line:SetColor(color)
        local top = LayoutHelpers.ScaleNumber(Margin + PadY) + textHeight
        Layouter(line):AtLeftIn(tooltip, Margin + PadX):Over(tooltip, 5):End()
        line.Top:Set(function() return tooltip.Top() + top end)
        textWidth = math.max(textWidth, line.TextAdvance())
        textHeight = textHeight + line.Height()
        return line
    end

    --- Adds a text in as many lines as it needs.
    ---@param text string
    ---@param size number
    ---@param color Color | LazyVar<Color>
    ---@return Text[]
    local function addText(text, size, color)
        local measure = UIUtil.CreateText(tooltip, "", size, Style.Font.Body)
        local lines = {}
        for _, part in WrapText(text, limit, function(piece) return measure:GetStringAdvance(piece) end) do
            table.insert(lines, addLine(part, size, color))
        end
        measure:Destroy()
        return lines
    end

    if title ~= "" then
        tooltip.title = addText(title, Style.Size.Label, Style.Color.TextBright)[1]
    end
    if title ~= "" and description ~= "" then
        textHeight = textHeight + LayoutHelpers.ScaleNumber(TitleGap)
    end
    tooltip.desc = description ~= "" and addText(description, Style.Size.Small, Style.Color.TextSecondary) or {}

    local fullWidth = math.ceil(textWidth) + 2 * LayoutHelpers.ScaleNumber(Margin + PadX)
    local fullHeight = math.ceil(textHeight) + 2 * LayoutHelpers.ScaleNumber(Margin + PadY)
    tooltip.Width:Set(fullWidth)
    tooltip.Height:Set(fullHeight)
    tooltip:DisableHitTest(true)
    return tooltip
end
