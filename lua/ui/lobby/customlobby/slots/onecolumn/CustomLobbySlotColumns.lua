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

-- Shared column geometry for the one-column slot *table*. The column header row and every slot row read these same
-- positions, so the headers line up over the values exactly.
--
--   S  Flag  R  G  Avatar  Nickname  Color  Faction  Team  CPU  Ping  Ready
--
-- The Nickname column is as wide as the longest name there can be, whatever the window. The other columns are as wide
-- as their content, which stands in their middle, as do their headers. What is left of the row is shared out evenly
-- between the gaps, so the columns stay equally far apart in any window; only the avatar stays with its name. In a row too narrow for all of it the names
-- give way. All sizes are unscaled px, the helpers apply `ScaleNumber`.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local scaled = LayoutHelpers.ScaleNumber

--- The longest name FAF allows, in its widest letter.
local WidestName = string.rep("W", 16)
local MenuWidth = 28              -- after the name, for the arrow of the seat's menu
local Margin = 8                  -- at both ends of a row

---@class UICustomLobbySlotColumn
---@field key string
---@field width number      # what its content needs
---@field gap number        # to the next column, at least; less after a column with air around its content
---@field joined? boolean   # stays that close to the next column

---@type UICustomLobbySlotColumn[]
local Columns = {
    { key = 'number', width = 16, gap = 8 },
    { key = 'flag', width = 20, gap = 10 },
    { key = 'rating', width = 30, gap = 10 },      -- four digits, as the games: equally far from the flag and from them
    { key = 'games', width = 30, gap = 12 },
    { key = 'avatar', width = 40, gap = 8, joined = true },     -- the size of FAF's avatars, 40x20
    { key = 'name', width = 0, gap = 2 },          -- see `NameWidth`
    { key = 'color', width = 68, gap = 0 },        -- the swatch, and room for the arrow on both sides
    { key = 'faction', width = 104, gap = 0 },     -- four small icons, and room for the arrow on both sides
    { key = 'team', width = 48, gap = 4 },
    { key = 'cpu', width = 48, gap = 8 },
    { key = 'ping', width = 40, gap = 8 },
    { key = 'ready', width = 30, gap = 0 },
}

---@type table<string, number>
local IndexOf = {}
--- What all columns but the names take, unscaled.
local FixedWidth = 2 * Margin
--- How many gaps share the spare room: not the one after the last column.
local WideGaps = -1
for index, column in Columns do
    IndexOf[column.key] = index
    FixedWidth = FixedWidth + column.width + column.gap
    WideGaps = WideGaps + (column.joined and 0 or 1)
end

--- The width the names would like, scaled.
local NameWidth = 0

--- Measures the longest name in the table's font. The table calls it before it lays anything out.
---@param parent Control
function MeasureNames(parent)
    local measure = UIUtil.CreateText(parent, "", Style.Size.Label, Style.Font.Label)
    NameWidth = math.ceil(measure:GetStringAdvance(WidestName)) + scaled(MenuWidth)
    measure:Destroy()
end

-- the column headers to draw, with the text and explanation of a tooltip (the flag has none)
Headers = {
    { key = 'number', text = "S", title = "Seat", help = "The number of the start position on the map." },
    { key = 'rating', text = "R", title = "<LOC lobui_0750>Rating", help = "The player's rating in this kind of game." },
    { key = 'games', text = "G", title = "Games", help = "How many rated games the player has played." },
    { key = 'color', text = "<LOC lobui_0214>Color" },
    { key = 'faction', text = "<LOC lobui_0215>Faction" },
    { key = 'team', text = "<LOC lobui_0216>Team" },
    { key = 'cpu', text = "<LOC lobui_0450>CPU", title = "CPU", help = "How long the player's computer takes for a test: the shorter the bar, the faster it is." },
    { key = 'ping', text = "Ping", title = "Ping", help = "<LOC customlobby_0088>Your ping to each player in milliseconds. Green: connected to everyone. Amber: a connection is slow or still being made. Red: two players can't connect; hover to see which." },
    { key = 'ready', text = "<LOC lobui_0218>Ready" },
}

--- The unscaled width of a column's content, as `Layouter(control):Width` takes it.
---@param key string
---@return number
function Width(key)
    return Columns[IndexOf[key]].width
end

--- Where a column begins and ends in a row, scaled.
---@param parent Control
---@param key string
---@return number left
---@return number right
local function Span(parent, key)
    local room = parent.Width() - scaled(FixedWidth)
    local name = math.max(0, math.min(NameWidth, room))
    local share = math.max(0, room - name) / WideGaps
    local left = parent.Left() + scaled(Margin)
    for index = 1, IndexOf[key] do
        local column = Columns[index]
        local width = column.key == 'name' and name or scaled(column.width)
        if column.key == key then
            return math.floor(left), math.floor(left + width)
        end
        left = left + width + scaled(column.gap) + (column.joined and 0 or share)
    end
end

--- A bound function giving a column's left edge against `parent`, for `Layouter(control):Left(...)`.
---@param parent Control
---@param key string
---@param inset? number    # unscaled px further in
---@return fun(): number
function LeftEdge(parent, key, inset)
    inset = scaled(inset or 0)
    return function()
        local left = Span(parent, key)
        return left + inset
    end
end

--- The same for the column's right edge.
---@param parent Control
---@param key string
---@param inset? number    # unscaled px further in
---@return fun(): number
function RightEdge(parent, key, inset)
    inset = scaled(inset or 0)
    return function()
        local _, right = Span(parent, key)
        return right - inset
    end
end

--- A bound function giving the left edge that puts `control` in the middle of a column, on a whole pixel: a text
--- between two pixels (as with `SetCenteredHorizontally`) shows slivers of the neighbouring letters of its font.
---@param parent Control
---@param key string
---@param control Control
---@return fun(): number
function CenteredEdge(parent, key, control)
    return function()
        local left, right = Span(parent, key)
        return math.floor((left + right - control.Width()) / 2)
    end
end

--- Where a name has to end: at the arrow.
---@param parent Control
---@return fun(): number
function NameRightEdge(parent)
    return RightEdge(parent, 'name', MenuWidth)
end
