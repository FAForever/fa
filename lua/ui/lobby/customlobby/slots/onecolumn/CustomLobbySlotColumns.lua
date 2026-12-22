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
--   #  Flag  Rating  Games   Nickname …  Avatar  Color  Faction  Team  CPU  Ready
--
-- The left group (#, flag, rating, games) is pinned to the left edge; the right group (color, faction,
-- team, cpu, ready) to the right edge; the Nickname fills the gap between them, so the table adapts to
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
local NameLeftX = 148
local NameRightGap = 320

-- right-anchored columns: key -> { rightGap, width }, where rightGap is the px from the slot area's
-- right edge to this column's RIGHT edge (so the column's left = Right - (rightGap + width))
local RightCols = {
    avatar  = { 284, 32 },     -- FAF avatars are 40x20; shown at the same 2:1 ratio
    color   = { 244, 34 },
    faction = { 178, 62 },
    team    = { 136, 36 },
    cpu     = { 64, 66 },
    ready   = { 8, 50 },
}

-- the column headers to draw (the left #/flag have none, as in the production lobby)
Headers = {
    { key = 'rating', text = "Rating" },
    { key = 'games', text = "Games" },
    { key = 'color', text = "Color" },
    { key = 'faction', text = "Faction" },
    { key = 'team', text = "Team" },
    { key = 'cpu', text = "CPU" },
    { key = 'ready', text = "Ready" },
}

--- The scaled width of a column.
---@param key string
---@return number
function Width(key)
    local c = LeftCols[key] or RightCols[key]
    return scaled(c[2])
end

--- A bound function giving a column's left edge against `parent` (a left- or right-anchored column),
--- for `Layouter(control):Left(Columns.LeftEdge(parent, key))`.
---@param parent Control
---@param key string
---@return fun(): number
function LeftEdge(parent, key)
    local left = LeftCols[key]
    if left then
        return function() return parent.Left() + scaled(left[1]) end
    end
    local right = RightCols[key]
    return function() return parent.Right() - scaled(right[1] + right[2]) end
end

--- The Nickname column's left edge against `parent`.
---@param parent Control
---@return fun(): number
function NameLeftEdge(parent)
    return function() return parent.Left() + scaled(NameLeftX) end
end

--- The Nickname column's right edge against `parent`.
---@param parent Control
---@return fun(): number
function NameRightEdge(parent)
    return function() return parent.Right() - scaled(NameRightGap) end
end
