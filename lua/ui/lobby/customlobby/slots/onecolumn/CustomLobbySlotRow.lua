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
--   1  de  1200  340  PlayerName      ▾   ▣ ▾  Cybran ▾  1 ▾  ▬▬──  (40)  ☑
--
-- It is pure arrangement over CustomLobbySlotBase: it builds the widgets, lays them out in a row,
-- and assigns the base's normalised player / CPU views to them. All behaviour (subscriptions, CPU
-- rating, drag-to-swap, intents) lives in the base.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local StatusBar = import("/lua/maui/statusbar.lua").StatusBar
local CustomLobbyCpuTest = import("/lua/ui/lobby/customlobby/customlobbycputest.lua")
local CustomLobbySlotBase = import("/lua/ui/lobby/customlobby/slots/customlobbyslotbase.lua").SlotBase
local CustomLobbyPingPill = import("/lua/ui/lobby/customlobby/customlobbypingpill.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Columns = import("/lua/ui/lobby/customlobby/slots/onecolumn/customlobbyslotcolumns.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

--- The unscaled height of the boxes around the values that can be changed.
local FieldHeight = 20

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
---@field CpuBar StatusBar
---@field Ping UICustomLobbyPingPill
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

        -- the selected factions as a small icon strip
        self:CreateFactionIcons()

        self.Cpu = UIUtil.CreateText(self, "", Style.Size.Label, Style.Font.Body)
        -- the CPU rating: the shorter the bar, the faster the computer
        self.CpuBar = StatusBar(self, 0, CustomLobbyCpuTest.MaxRating, false, false,
            UIUtil.UIFile('/game/unit_bmp/bar_black_bmp.dds'), UIUtil.UIFile('/game/unit_bmp/bar_purple_bmp.dds'), true)
        self.CpuBar:DisableHitTest(true)
        self.Ping = CustomLobbyPingPill.Create(self)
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
        -- shared columns (the header row lines up over these), all but the name centred; see CustomLobbySlotColumns.
        Layouter(self.SlotNumber):Left(Columns.CenteredEdge(self, 'number', self.SlotNumber)):AtVerticalCenterIn(self, Style.TextDrop):End()
        Layouter(self.Flag):Left(Columns.LeftEdge(self, 'flag')):Width(Columns.Width('flag')):Height(12):AtVerticalCenterIn(self):End()
        Layouter(self.Rating):Left(Columns.CenteredEdge(self, 'rating', self.Rating)):AtVerticalCenterIn(self, Style.TextDrop):End()
        Layouter(self.Games):Left(Columns.CenteredEdge(self, 'games', self.Games)):AtVerticalCenterIn(self, Style.TextDrop):End()
        -- a little smaller in the lowest rows, or those of two rows would touch
        local function avatarHeight()
            return math.min(LayoutHelpers.ScaleNumber(20), self.Height() - LayoutHelpers.ScaleNumber(2))
        end
        Layouter(self.Avatar):Right(Columns.RightEdge(self, 'avatar')):AtVerticalCenterIn(self)
            :Height(avatarHeight):Width(function() return 2 * avatarHeight() end):End()
        self.Avatar.Left:Set(function() return self.Avatar.Right() - self.Avatar.Width() end)
        Layouter(self.Name):Left(Columns.LeftEdge(self, 'name')):Right(Columns.NameRightEdge(self)):AtVerticalCenterIn(self, Style.TextDrop):End()
        Controls.CutOff(self.Name)

        Layouter(self.ColorSwatch):Left(Columns.CenteredEdge(self, 'color', self.ColorSwatch)):AtVerticalCenterIn(self):Width(30):Height(11):End()
        Layouter(self.FactionIcons):Left(Columns.CenteredEdge(self, 'faction', self.FactionIcons)):AtVerticalCenterIn(self):End()
        self:LayoutFactionIcons()
        Layouter(self.Team):Left(Columns.CenteredEdge(self, 'team', self.Team)):AtVerticalCenterIn(self, Style.TextDrop):End()
        Layouter(self.CpuBar):Left(Columns.LeftEdge(self, 'cpu')):Width(Columns.Width('cpu')):AtVerticalCenterIn(self):End()
        Layouter(self.Cpu):Left(Columns.CenteredEdge(self, 'cpu', self.Cpu)):AtVerticalCenterIn(self, Style.TextDrop):End()
        Layouter(self.Ping):Left(Columns.LeftEdge(self, 'ping')):Width(Columns.Width('ping')):AtVerticalCenterIn(self):Height(CustomLobbyPingPill.Height):Over(self, 20):End()
        Layouter(self.Ready):Left(Columns.CenteredEdge(self, 'ready', self.Ready)):AtVerticalCenterIn(self):Width(28):Height(28):End()

        Layouter(self.Fields.name)
            :Left(Columns.LeftEdge(self, 'name', -6)):Right(Columns.RightEdge(self, 'name')):AtVerticalCenterIn(self):Height(FieldHeight)
            :End()
        for _, kind in { 'color', 'faction', 'team' } do
            Layouter(self.Fields[kind]):Left(Columns.LeftEdge(self, kind)):Right(Columns.RightEdge(self, kind)):AtVerticalCenterIn(self):Height(FieldHeight):End()
        end
        Layouter(self.MenuZone):AtRightIn(self.Fields.name):AtTopIn(self.Fields.name):Width(26):Height(FieldHeight):Over(self, 20):End()

        Layouter(self.CpuHover):Left(Columns.LeftEdge(self, 'cpu')):Width(Columns.Width('cpu')):AtTopIn(self):AtBottomIn(self):Over(self, 20):End()
        Layouter(self.ColorZone):Fill(self.Fields.color):Over(self, 20):End()
        Layouter(self.FactionZone):Fill(self.Fields.faction):Over(self, 20):End()
        Layouter(self.TeamZone):Fill(self.Fields.team):Over(self, 20):End()
    end,
}

---@param parent Control
---@param slotIndex number
---@param coordinator UICustomLobbySlotCoordinator
---@return UICustomLobbySlotRow
Create = function(parent, slotIndex, coordinator)
    return CustomLobbySlotRow(parent, slotIndex, coordinator)
end
