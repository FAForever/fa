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

-- Shared column geometry for the one-column slot *table* — the production-lobby arrangement
-- (lua/ui/lobby/lobby-old.lua `CreateSlotsUI` + the `ColumnLayout` control): a fixed set of columns
-- with a wide, flexible Nickname column in the middle. The column header row and every slot row read
-- these same positions, so the headers line up over the values exactly.
--
--   S  Flag  R  G  Nickname …  Avatar  Color  Faction  Team  CPU  Ping  Ready
--
-- The left group (#, flag, rating, games) is pinned to the left edge; the right group (color, faction,
-- team, cpu, ping, ready) to the right edge; the Nickname fills the gap between them, so the table adapts to
-- the slot area's width while keeping the columns aligned. The avatar sits at the end of the
-- Nickname column, so a player without one leaves no hole in the row. All sizes are UNscaled px — the
-- helpers apply `ScaleNumber`. Start-aligned contents (never right-aligned numbers), as elsewhere.

local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local scaled = LayoutHelpers.ScaleNumber

-- left-anchored columns: key -> { leftX, width }
local LeftCols = {
    number = { 6, 16 },
    flag   = { 26, 20 },
    rating = { 52, 42 },
    games  = { 96, 38 },
}

-- the Nickname column fills from here to the right group
local NameLeftX = 146
local NameRightGap = 360

-- right-anchored columns: key -> { rightGap, width }, where rightGap is the px from the slot area's
-- right edge to this column's RIGHT edge (so the column's left = Right - (rightGap + width))
local RightCols = {
    avatar  = { 388, 32 },     -- FAF avatars are 40x20; shown at the same 2:1 ratio
    color   = { 300, 56 },
    faction = { 206, 90 },     -- four small icons and the arrow
    team    = { 150, 52 },
    cpu     = { 94, 48 },
    ping    = { 46, 40 },
    ready   = { 10, 30 },
}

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

--- The unscaled width of a column, as `Layouter(control):Width` takes it.
---@param key string
---@return number
function Width(key)
    local c = LeftCols[key] or RightCols[key]
    return c[2]
end

--- A bound function giving a column's left edge against `parent` (a left- or right-anchored column),
--- for `Layouter(control):Left(Columns.LeftEdge(parent, key))`.
---@param parent Control
---@param key string
---@param inset? number    # unscaled px further in
---@return fun(): number
function LeftEdge(parent, key, inset)
    inset = scaled(inset or 0)
    local left = LeftCols[key]
    if left then
        return function() return parent.Left() + scaled(left[1]) + inset end
    end
    local right = RightCols[key]
    return function() return parent.Right() - scaled(right[1] + right[2]) + inset end
end

--- The right edge of the Nickname column's strip, past the avatar and the arrow.
---@param parent Control
---@return fun(): number
function NameFieldRightEdge(parent)
    return function() return parent.Right() - scaled(NameRightGap) end
end

--- The Nickname column's left edge against `parent`.
---@param parent Control
---@param inset? number    # unscaled px further in
---@return fun(): number
function NameLeftEdge(parent, inset)
    return function() return parent.Left() + scaled(NameLeftX + (inset or 0)) end
end

--- Where a name has to end, against `parent`: at the avatar.
---@param parent Control
---@return fun(): number
function NameRightEdge(parent)
    return function() return parent.Right() - scaled(RightCols.avatar[1] + RightCols.avatar[2] + 4) end
end
