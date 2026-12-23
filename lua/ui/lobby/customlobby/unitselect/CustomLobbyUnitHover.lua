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

-- The card that shows a unit's data while the mouse rests on its tile in the restriction dialog.

local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local CustomLobbyUnitCard = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitcard.lua")

local CardWidth = 440
local Gap = 6

-- long enough that sweeping over the tiles builds nothing
local Delay = 0.12

---@type UICustomLobbyUnitCard | false
local Card = false
---@type thread | false
local Pending = false

--- Puts the card beside `anchor`, on the side with room, entirely on the screen.
---@param card UICustomLobbyUnitCard
---@param anchor Control
local function Place(card, anchor)
    local frame = GetFrame(0)
    local gap = LayoutHelpers.ScaleNumber(Gap)
    local width, height = card.Width(), card:FullHeight()

    local left = anchor.Right() + gap
    if left + width > frame.Right() then
        left = math.max(frame.Left(), anchor.Left() - gap - width)
    end
    card.Left:Set(left)
    card.Top:Set(math.max(frame.Top(), math.min(anchor.Top(), frame.Bottom() - height)))
    card.Height:Set(height)
end

--- Closes the card, or keeps a pending one from opening.
function Hide()
    if Pending then
        KillThread(Pending)
        Pending = false
    end
    if Card then
        Card:Destroy()
        Card = false
    end
end

--- Shows the card next to `anchor` after a moment. `describe` is only called if it does open.
---@param anchor Control
---@param icon FileName
---@param describe fun(): UICustomLobbyUnitDescription
function Show(anchor, icon, describe)
    Hide()
    Pending = ForkThread(function()
        WaitSeconds(Delay)
        Pending = false
        if IsDestroyed(anchor) then
            return
        end
        local frame = GetFrame(0)
        local depth = frame:GetTopmostDepth() + 10
        Card = CustomLobbyUnitCard.Create(frame, describe(), icon, {
            Width = CardWidth, MaxHeight = frame.Height(), Hint = "Right-click to compare",
        })
        Card.Depth:Set(depth)
        Place(Card, anchor)
        Card:SetOffset(0)
        Card:DisableHitTest(true)
    end)
end

-------------------------------------------------------------------------------
--#region Debugging

function __moduleinfo.OnDirty()
    Hide()
end

--#endregion
