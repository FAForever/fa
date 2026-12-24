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

-- The one-column slot layout: every slot stacked in a single full-width column of thin
-- CustomLobbySlotRow rows, whatever the teams.
--
-- It is the body of CustomLobbySlotsInterface, which is the rows' drag coordinator (it alone needs to hit-test across rows), so this body just builds
-- the rows, stacks them, reveals the active ones (1..SlotCount), and exposes `Rows` for the
-- coordinator. That interface passes itself as the `coordinator` each row is wired to.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local CustomLobbySlotRow = import("/lua/ui/lobby/customlobby/slots/onecolumn/customlobbyslotrow.lua")
local Columns = import("/lua/ui/lobby/customlobby/slots/onecolumn/customlobbyslotcolumns.lua")

local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

-- a row gets as much height as the table has for it, within reason
local MinRowHeight, MaxRowHeight = 20, 30
local ColumnHeaderHeight = 24     -- the column labels over the rows

--- The height of a row, scaled.
---@param height number      # of the table, scaled
---@param seats number
---@return number
local function RowHeightIn(height, seats)
    local room = height - LayoutHelpers.ScaleNumber(ColumnHeaderHeight)
    return math.max(LayoutHelpers.ScaleNumber(MinRowHeight),
        math.min(LayoutHelpers.ScaleNumber(MaxRowHeight), math.floor(room / math.max(1, seats))))
end

--- How much of a height the table has a use for, scaled: what as many seats as there can be fill.
---@param height number
---@return number
function UsedHeight(height)
    local seats = CustomLobbyLaunchModel.MaxSlots
    return LayoutHelpers.ScaleNumber(ColumnHeaderHeight) + seats * RowHeightIn(height, seats)
end

---@class UICustomLobbyOneColumnSlots : Group
---@field Trash TrashBag
---@field Coordinator UICustomLobbySlotCoordinator
---@field Header Group                   # the column-label row, on the same columns as the slot rows
---@field NameHeader Text
---@field HeaderLabels table<string, Text>
---@field Lines Bitmap[]                # a hairline under each row
---@field RowHeight LazyVar<number>      # scaled
---@field Rows UICustomLobbySlotBase[]
---@field SlotCountObserver LazyVar
local CustomLobbyOneColumnSlots = Class(Group) {

    ---@param self UICustomLobbyOneColumnSlots
    ---@param parent Control
    ---@param coordinator UICustomLobbySlotCoordinator
    __init = function(self, parent, coordinator)
        Group.__init(self, parent, "CustomLobbyOneColumnSlots")

        self.Trash = TrashBag()
        self.Coordinator = coordinator
        Columns.MeasureNames(self)

        -- the production-style column header row, aligned with the row columns (CustomLobbySlotColumns)
        self.Header = Group(self, "CustomLobbySlotColumnHeader")
        self.HeaderLabels = {}
        local function makeHeader(text)
            local label = UIUtil.CreateText(self.Header, text, Style.Size.Small, Style.Font.Label)
            label:SetColor(Style.Color.TextMuted)
            return label
        end
        self.NameHeader = makeHeader("<LOC NICKNAME>Nickname")
        self.NameHeader:DisableHitTest()
        for _, col in Columns.Headers do
            local label = makeHeader(col.text)
            if col.help then
                Tooltip.AddControlTooltipManual(label, col.title, col.help)
            else
                label:DisableHitTest()
            end
            self.HeaderLabels[col.key] = label
        end

        self.Lines = {}
        for slot = 1, CustomLobbyLaunchModel.MaxSlots do
            self.Lines[slot] = Style.Divider(self)
        end

        local slotCount = CustomLobbySessionModel.GetSingleton().SlotCount
        self.RowHeight = self.Trash:Add(LazyVarCreate(1))
        self.RowHeight:Set(function() return RowHeightIn(self.Height(), slotCount()) end)

        self.Rows = {}
        for slot = 1, CustomLobbyLaunchModel.MaxSlots do
            self.Rows[slot] = CustomLobbySlotRow.Create(self, slot, coordinator)
        end

        self.SlotCountObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbySessionModel.GetSingleton().SlotCount, function(slotCountLazy)
                self:OnSlotCountChanged(slotCountLazy())
            end))
    end,

    ---@param self UICustomLobbyOneColumnSlots
    __post_init = function(self)
        -- the column header row at the very top, its labels on the shared columns (they line up over
        -- the row values because both read CustomLobbySlotColumns against the same full width)
        Layouter(self.Header):AtLeftIn(self):AtRightIn(self):AtTopIn(self):Height(ColumnHeaderHeight):End()
        Layouter(self.NameHeader):Left(Columns.LeftEdge(self.Header, 'name')):AtVerticalCenterIn(self.Header):End()
        for _, col in Columns.Headers do
            -- in the middle like the values; a word may be wider than its column
            local label = self.HeaderLabels[col.key]
            Layouter(label)
                :Left(Columns.CenteredEdge(self.Header, col.key, label))
                :AtVerticalCenterIn(self.Header)
                :End()
        end

        -- stack the rows top-to-bottom under the header (slot i sits under slot i-1)
        for slot = 1, CustomLobbyLaunchModel.MaxSlots do
            local row = self.Rows[slot]
            local builder = Layouter(row):AtLeftIn(self):AtRightIn(self):Height(function() return self.RowHeight() end)
            if slot == 1 then
                builder:AnchorToBottom(self.Header, 0)
            else
                builder:AnchorToBottom(self.Rows[slot - 1], 0)
            end
            builder:End()
            Layouter(self.Lines[slot]):AtLeftIn(self):AtRightIn(self):AtBottomIn(row):Height(1):End()
        end
    end,

    --- Shows the active slots (1..count) and hides the rest.
    ---@param self UICustomLobbyOneColumnSlots
    ---@param count number
    OnSlotCountChanged = function(self, count)
        for slot = 1, CustomLobbyLaunchModel.MaxSlots do
            self.Lines[slot]:SetAlpha(slot < count and 1.0 or 0.0)
            if slot <= count then
                self.Rows[slot]:Show()
            else
                self.Rows[slot]:Hide()
            end
        end
    end,

    ---@param self UICustomLobbyOneColumnSlots
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

---@param parent Control
---@param coordinator UICustomLobbySlotCoordinator
---@return UICustomLobbyOneColumnSlots
Create = function(parent, coordinator)
    return CustomLobbyOneColumnSlots(parent, coordinator)
end
