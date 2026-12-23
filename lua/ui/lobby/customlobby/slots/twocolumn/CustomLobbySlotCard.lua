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

-- The fat slot presentation: a half-width, double-height card used by the two-column team layout.
-- The same data as the thin row, reflowed onto two lines so it reads in a narrow column —
--
--   left column                          right column (blocks in the opposite order, via SetMirrored)
--   ┌──────────────────────────────────┐ ┌──────────────────────────────────┐
--   │ [▣ ▾] [PlayerName          ▾]  ☑ │ │ ☑  [PlayerName          ▾] [▣ ▾] │   line 1: colour · name · ready
--   │  de   [Cybran ▾][1 ▾]  1200 ▢1.4k│ │ ▢1.4k 1200  [1 ▾][Cybran ▾]  de  │   line 2: flag · faction · team · rating · cpu
--   └──────────────────────────────────┘ └──────────────────────────────────┘
--
-- It is pure arrangement over CustomLobbySlotBase: it builds the standard named controls and lays
-- them out; the base paints them and owns all behaviour (subscriptions, CPU math, drag-to-swap,
-- intents).

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local CustomLobbySlotBase = import("/lua/ui/lobby/customlobby/slots/customlobbyslotbase.lua").SlotBase
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

-- the blocks' sizes
local FieldHeight = 19
local ColorWidth = 46
local FactionWidth = 92
local TeamWidth = 48

--- Restores a control's Left/Right to the default circular relationship, clearing whichever edge a
--- previous layout pass pinned. Re-mirroring re-anchors the *opposite* horizontal edge, so without
--- this the old pin survives and the control stays stuck to its old side. Leaves Width/Height alone
--- (unlike Control.ResetLayout), so a Text keeps its intrinsic auto-width.
---@param control Control
local function ResetHorizontalEdges(control)
    control.Left:Set(function() return control.Right() - control.Width() end)
    control.Right:Set(function() return control.Left() + control.Width() end)
end

---@class UICustomLobbySlotCard : UICustomLobbySlotBase
---@field Avatar Bitmap
---@field ColorSwatch Bitmap
---@field Name Text
---@field Flag Bitmap
---@field Ready Bitmap
---@field FactionIcons Group
---@field Team Text
---@field Rating Text
---@field Cpu Text
---@field CpuIndicator Bitmap
---@field CpuHover Bitmap
---@field ColorZone Bitmap
---@field FactionZone Bitmap
---@field TeamZone Bitmap
---@field Mirrored boolean   # right-column cards lay out mirrored so the two teams face each other
local CustomLobbySlotCard = Class(CustomLobbySlotBase) {

    ---@param self UICustomLobbySlotCard
    CreateContents = function(self)
        self.Mirrored = false

        -- the player's FAF avatar (hidden while the player has none)
        self.Avatar = Bitmap(self)
        self.Avatar:SetAlpha(0.0)
        self.Avatar:DisableHitTest()

        self.ColorSwatch = Bitmap(self)
        self.ColorSwatch:SetSolidColor(Style.Color.Transparent)
        self.Name = UIUtil.CreateText(self, "", Style.Size.Label, Style.Font.Label)

        -- the player's country flag (hidden until a country resolves)
        self.Flag = Bitmap(self)
        self.Flag:SetAlpha(0.0)
        self.Flag:DisableHitTest()

        self.Ready = Bitmap(self)
        self.Ready:SetAlpha(0.0)
        self.Ready:DisableHitTest()
        -- the selected factions as a small icon strip (Random icon when the full set is allowed)
        self:CreateFactionIcons()
        self.Team = UIUtil.CreateText(self, "", Style.Size.Small, Style.Font.Body)

        self.Rating = UIUtil.CreateText(self, "", Style.Size.Small, Style.Font.Body)
        self.Rating:SetColor(Style.Color.TextBody)

        self.Cpu = UIUtil.CreateText(self, "", Style.Size.Small, Style.Font.Body)
        self.CpuIndicator = Bitmap(self)
        self.CpuIndicator:SetSolidColor(Style.Color.Positive)
        self.CpuIndicator:SetAlpha(0.0)
        self.CpuIndicator:DisableHitTest()

        -- a hover zone over the CPU score; the base routes enter/exit/press
        self.CpuHover = Bitmap(self)
        self.CpuHover:SetSolidColor(Style.Color.Transparent)
        self.CpuHover.HandleEvent = function(control, event)
            return self:HandleCpuHoverEvent(event)
        end

        -- click zones over the editable elements (colour / faction / team); the base opens the matching
        -- picker when the seat is editable, else falls through to the normal row press
        self.ColorZone = self:CreateEditZone("color")
        self.FactionZone = self:CreateEditZone("faction")
        self.TeamZone = self:CreateEditZone("team")
    end,

    --- Lays the card out in blocks on two lines. The blocks of a right-column card come in the opposite
    --- order, so the colour and the flag are on the outer side of both teams; within a block everything
    --- reads left to right, with the arrow at its right end.
    ---@param self UICustomLobbySlotCard
    LayoutContents = function(self)
        local fields = self.Fields
        for _, control in { fields.color, fields.name, fields.faction, fields.team, self.Ready, self.Flag, self.Rating, self.CpuIndicator, self.Cpu } do
            ResetHorizontalEdges(control)
        end

        for _, field in { fields.color, fields.name } do
            Layouter(field):AtTopIn(self, 1):Height(FieldHeight):End()
        end
        for _, field in { fields.faction, fields.team } do
            Layouter(field):AtBottomIn(self, 2):Height(FieldHeight):End()
        end
        Layouter(fields.color):Width(ColorWidth):End()
        Layouter(fields.faction):Width(FactionWidth):End()
        Layouter(fields.team):Width(TeamWidth):End()
        Layouter(self.Ready):AtVerticalCenterIn(fields.color):Width(28):Height(28):End()
        Layouter(self.Flag):AtVerticalCenterIn(fields.faction):Width(20):Height(12):End()

        if self.Mirrored then
            Layouter(fields.color):AtRightIn(self, 2):End()
            Layouter(self.Ready):AtLeftIn(self):End()
            self:SpanName(self.Ready, fields.color)

            Layouter(self.Flag):AtRightIn(self, 14):End()
            Layouter(fields.faction):AtRightIn(self, ColorWidth + 4):End()
            Layouter(fields.team):AnchorToLeft(fields.faction, 2):End()
            Layouter(self.CpuIndicator):AtLeftIn(self, 6):End()
            Layouter(self.Cpu):AnchorToRight(self.CpuIndicator, 4):End()
            Layouter(self.Rating):AtLeftIn(self, 66):End()
        else
            Layouter(fields.color):AtLeftIn(self, 2):End()
            Layouter(self.Ready):AtRightIn(self):End()
            self:SpanName(fields.color, self.Ready)

            Layouter(self.Flag):AtLeftIn(self, 14):End()
            Layouter(fields.faction):AtLeftIn(self, ColorWidth + 4):End()
            Layouter(fields.team):AnchorToRight(fields.faction, 2):End()
            Layouter(self.CpuIndicator):AtRightIn(self, 48):End()
            Layouter(self.Cpu):AnchorToRight(self.CpuIndicator, 4):End()
            Layouter(self.Rating):AnchorToLeft(self.CpuIndicator, 12):End()
        end
        Layouter(self.CpuIndicator):AtVerticalCenterIn(fields.faction):Width(8):Height(12):End()
        Layouter(self.Cpu):AtVerticalCenterIn(fields.faction):End()
        Layouter(self.Rating):AtVerticalCenterIn(fields.faction):End()

        -- inside the blocks
        Layouter(self.ColorSwatch):AtLeftIn(fields.color, 5):AtVerticalCenterIn(fields.color):Width(16):Height(12):End()
        Layouter(self.Name):AtLeftIn(fields.name, 6):AtRightIn(fields.name, 62):AtVerticalCenterIn(fields.name):End()
        self.Name:SetClipToWidth(true)
        Layouter(self.Avatar):AtRightIn(fields.name, 26):AtVerticalCenterIn(fields.name):Width(32):Height(16):End()
        Layouter(self.FactionIcons):AtLeftIn(fields.faction, 6):AtVerticalCenterIn(fields.faction):End()
        self:LayoutFactionIcons()
        Layouter(self.Team):AtLeftIn(fields.team, 8):AtVerticalCenterIn(fields.team):End()

        Layouter(self.MenuZone):AtRightIn(fields.name):AtTopIn(fields.name):Width(26):Height(FieldHeight):Over(self, 20):End()
        Layouter(self.CpuHover):Fill(self.Cpu):Over(self, 20):End()
        Layouter(self.ColorZone):Fill(fields.color):Over(self, 20):End()
        Layouter(self.FactionZone):Fill(fields.faction):Over(self, 20):End()
        Layouter(self.TeamZone):Fill(fields.team):Over(self, 20):End()
    end,

    --- Stretches the name's strip between two blocks. Its width follows from its edges, and
    --- `ResetHorizontalEdges` works the edges out from the width, so it must not keep one of its own.
    ---@param self UICustomLobbySlotCard
    ---@param left Control
    ---@param right Control
    SpanName = function(self, left, right)
        local name = self.Fields.name
        Layouter(name):AnchorToRight(left, 2):AnchorToLeft(right, 2):End()
        name.Width:Set(function() return name.Right() - name.Left() end)
    end,

    --- Sets the mirror state (the two-column layout calls this per the card's column) and re-lays the
    --- contents if it changed.
    ---@param self UICustomLobbySlotCard
    ---@param mirrored boolean
    SetMirrored = function(self, mirrored)
        mirrored = mirrored or false
        if self.Mirrored == mirrored then
            return
        end
        self.Mirrored = mirrored
        self:LayoutContents()
    end,
}

---@param parent Control
---@param slotIndex number
---@param coordinator UICustomLobbySlotCoordinator
---@return UICustomLobbySlotCard
Create = function(parent, slotIndex, coordinator)
    return CustomLobbySlotCard(parent, slotIndex, coordinator)
end
