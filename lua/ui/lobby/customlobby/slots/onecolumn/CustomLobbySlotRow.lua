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

-- The thin slot presentation: one full-width, single-line row used by the one-column layout —
--
--   1  de  1200  340  PlayerName      ▾   ▣ ▾  Cybran ▾  1 ▾  ▢ 1.4k  ☑
--
-- It is pure arrangement over CustomLobbySlotBase: it builds the widgets, lays them out in a row,
-- and assigns the base's normalised player / CPU views to them. All behaviour (subscriptions, CPU
-- math, drag-to-swap, intents) lives in the base.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local CustomLobbySlotBase = import("/lua/ui/lobby/customlobby/slots/customlobbyslotbase.lua").SlotBase
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Columns = import("/lua/ui/lobby/customlobby/slots/onecolumn/customlobbyslotcolumns.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

---@class UICustomLobbySlotRow : UICustomLobbySlotBase
---@field SlotNumber Text
---@field Avatar Bitmap
---@field Flag Bitmap
---@field ColorSwatch Bitmap
---@field Name Text
---@field Rating Text
---@field Games Text
---@field FactionIcons Group
---@field Cpu Text
---@field CpuIndicator Bitmap
---@field Team Text
---@field Ready Bitmap
---@field CpuHover Bitmap
---@field ColorZone Bitmap
---@field FactionZone Bitmap
---@field TeamZone Bitmap
local CustomLobbySlotRow = Class(CustomLobbySlotBase) {

    ---@param self UICustomLobbySlotRow
    CreateContents = function(self)
        self.SlotNumber = UIUtil.CreateText(self, tostring(self.SlotIndex), Style.Size.Label, Style.Font.Body)
        self.SlotNumber:SetColor(Style.Color.TextSecondary)

        -- the player's FAF avatar (hidden while the player has none)
        self.Avatar = Bitmap(self)
        self.Avatar:SetAlpha(0.0)
        self.Avatar:DisableHitTest()

        -- the player's country flag (hidden until a country resolves)
        self.Flag = Bitmap(self)
        self.Flag:SetAlpha(0.0)
        self.Flag:DisableHitTest()

        self.ColorSwatch = Bitmap(self)
        self.ColorSwatch:SetSolidColor(Style.Color.Transparent)
        self.Name = UIUtil.CreateText(self, "", Style.Size.Label, Style.Font.Label)

        -- rating (PL) + games played, dim, in the right cluster
        self.Rating = UIUtil.CreateText(self, "", Style.Size.Label, Style.Font.Body)
        self.Rating:SetColor(Style.Color.White)
        self.Games = UIUtil.CreateText(self, "", Style.Size.Label, Style.Font.Body)
        self.Games:SetColor(Style.Color.TextSecondary)

        -- the selected factions as a small icon strip (Random icon when the full set is allowed)
        self:CreateFactionIcons()

        self.Cpu = UIUtil.CreateText(self, "", Style.Size.Label, Style.Font.Body)
        -- a small square left of the CPU label: green when the machine sustains the
        -- recommended unit cap at full speed, fading to red the more the sim must slow
        self.CpuIndicator = Bitmap(self)
        self.CpuIndicator:SetSolidColor(Style.Color.Positive)
        self.CpuIndicator:SetAlpha(0.0)
        self.CpuIndicator:DisableHitTest()
        self.Team = UIUtil.CreateText(self, "", Style.Size.Label, Style.Font.Body)
        self.Ready = Bitmap(self)
        self.Ready:SetAlpha(0.0)
        self.Ready:DisableHitTest()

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

    ---@param self UICustomLobbySlotRow
    LayoutContents = function(self)
        -- fixed production columns (the header row lines up over these); see CustomLobbySlotColumns.
        -- left group: # · flag · rating · games · Nickname(flex)
        Layouter(self.SlotNumber):Left(Columns.LeftEdge(self, 'number')):Width(Columns.Width('number')):AtVerticalCenterIn(self):End()
        Layouter(self.Flag):Left(Columns.LeftEdge(self, 'flag')):Width(Columns.Width('flag')):Height(12):AtVerticalCenterIn(self):End()
        Layouter(self.Rating):Left(Columns.LeftEdge(self, 'rating')):Width(Columns.Width('rating')):AtVerticalCenterIn(self):End()
        Layouter(self.Games):Left(Columns.LeftEdge(self, 'games')):Width(Columns.Width('games')):AtVerticalCenterIn(self):End()
        Layouter(self.Name):Left(Columns.NameLeftEdge(self)):Right(Columns.NameRightEdge(self)):AtVerticalCenterIn(self):End()
        self.Name:SetClipToWidth(true)

        -- right group: avatar · color · faction · team · cpu(+indicator) · ready
        Layouter(self.Avatar):Left(Columns.LeftEdge(self, 'avatar')):Width(Columns.Width('avatar')):Height(16):AtVerticalCenterIn(self):End()
        Layouter(self.ColorSwatch):Left(Columns.LeftEdge(self, 'color', 6)):AtVerticalCenterIn(self):Width(30):Height(12):End()
        Layouter(self.FactionIcons):Left(Columns.LeftEdge(self, 'faction', 6)):AtVerticalCenterIn(self):End()
        self:LayoutFactionIcons()
        Layouter(self.Team):Left(Columns.LeftEdge(self, 'team', 8)):AtVerticalCenterIn(self):End()
        Layouter(self.CpuIndicator):Left(Columns.LeftEdge(self, 'cpu')):AtVerticalCenterIn(self):Width(8):Height(12):End()
        Layouter(self.Cpu):AnchorToRight(self.CpuIndicator, 4):AtVerticalCenterIn(self):End()
        Layouter(self.Ready):Left(Columns.LeftEdge(self, 'ready')):AtVerticalCenterIn(self):Width(28):Height(28):End()

        Layouter(self.Fields.name)
            :Left(Columns.NameLeftEdge(self, -6)):Right(Columns.NameFieldRightEdge(self)):AtVerticalCenterIn(self):Height(20)
            :End()
        for _, kind in { 'color', 'faction', 'team' } do
            Layouter(self.Fields[kind]):Left(Columns.LeftEdge(self, kind)):Width(Columns.Width(kind)):AtVerticalCenterIn(self):Height(20):End()
        end
        Layouter(self.MenuZone):AtRightIn(self.Fields.name):AtTopIn(self.Fields.name):Width(26):Height(20):Over(self, 20):End()

        Layouter(self.CpuHover):Fill(self.Cpu):Over(self, 20):End()
        Layouter(self.ColorZone):Fill(self.Fields.color):Over(self, 20):End()
        Layouter(self.FactionZone):Fill(self.Fields.faction):Over(self, 20):End()
        Layouter(self.TeamZone):Fill(self.Fields.team):Over(self, 20):End()
    end,

    --- A status ("connecting…", "no map") has no bar and is wider than a score, so it takes the bar's place.
    ---@param self UICustomLobbySlotRow
    ---@param view UICustomLobbySlotCpuView | nil
    RenderCpu = function(self, view)
        CustomLobbySlotBase.RenderCpu(self, view)
        local indent = (view and view.showIndicator) and LayoutHelpers.ScaleNumber(12) or 0
        local columnLeft = Columns.LeftEdge(self, 'cpu')
        self.Cpu.Left:Set(function() return columnLeft() + indent end)
    end,
}

---@param parent Control
---@param slotIndex number
---@param coordinator UICustomLobbySlotCoordinator
---@return UICustomLobbySlotRow
Create = function(parent, slotIndex, coordinator)
    return CustomLobbySlotRow(parent, slotIndex, coordinator)
end
