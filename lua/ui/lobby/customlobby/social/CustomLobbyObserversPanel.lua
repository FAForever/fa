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

-- The Observers tab of the lobby's bottom-left tabbed panel: one row per observer (name, rating,
-- CPU benchmark; the host also gets a Remove button, Stories 62/63) plus a "Become observer"
-- button. Everyone may drop to observers; the move is host-authoritative — a client's click asks
-- the host through the `RequestMoveToObserver` intent.
--
-- A bottom-left tab content component: created when its tab is selected and destroyed on switch
-- (see ../CustomLobbyTabs.lua).

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbySlotsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyslotsderivedmodel.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor

--- One observer row's height and its columns' widths (unscaled px).
local RowHeight = 20
local RatingWidth = 60
local CpuWidth = 110   -- "3.9k · 120 ms"
local RemoveWidth = 64
local ObserveWidth = 128

--- The local player's slot (the one this peer owns), or nil if they're an observer / unseated.
---@return number | nil
local function FindLocalSlot()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local localId = CustomLobbyLocalModel.GetSingleton().LocalPeerId()
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player and player.OwnerID == localId then
            return slot
        end
    end
    return nil
end

---@class UICustomLobbyObserversPanel : Bitmap
---@field ObserveButton UICustomLobbyTextButton   # only for who has a seat to leave
---@field Empty Text                 # shown while nobody observes
---@field Rows Group[]               # one per observer, rebuilt on every change
---@field Trash TrashBag
---@field RowsData LazyVar           # what the rows show: observers + who may remove them + CPU
---@field RowsObserver LazyVar
local CustomLobbyObserversPanel = ClassUI(Bitmap) {

    ---@param self UICustomLobbyObserversPanel
    ---@param parent Control
    __init = function(self, parent)
        Bitmap.__init(self, parent)
        self:SetSolidColor(Style.Color.Transparent)
        self:DisableHitTest()

        self.Trash = TrashBag()
        self.Rows = {}

        self.Empty = UIUtil.CreateText(self, "No observers", Style.Size.Body, Style.Font.Body)
        self.Empty:SetColor(Style.Color.TextFaint)
        self.Empty:DisableHitTest()

        self.ObserveButton = Controls.CreateTextButton(self, "Become observer", function()
            local slot = FindLocalSlot()
            if slot then
                CustomLobbyController.RequestMoveToObserver(slot)
            end
        end)
        Tooltip.AddControlTooltipManual(self.ObserveButton.Bg, "Become observer", "Leave your slot and watch as an observer.")

        -- reads only model LazyVars, so it re-evaluates when observers, host status or benchmarks change
        local model = CustomLobbyLaunchModel.GetSingleton()
        local localModel = CustomLobbyLocalModel.GetSingleton()
        self.RowsData = self.Trash:Add(LazyVarCreate())
        self.RowsData:Set(function()
            return {
                Observers = model.Observers() or {},
                IsSeated = FindLocalSlot() ~= nil,
                IsHost = localModel.IsHost(),
                LocalId = localModel.LocalPeerId(),
                Benchmarks = localModel.CpuBenchmarks() or {},
                Pings = localModel.Pings() or {},
            }
        end)
        self.RowsObserver = self.Trash:Add(
            LazyVarDerive(self.RowsData, function(dataLazy)
                self:OnRowsChanged(dataLazy())
            end))
    end,

    ---@param self UICustomLobbyObserversPanel
    __post_init = function(self, parent)
        Layouter(self):Fill(parent):End()
        Layouter(self.Empty):AtLeftTopIn(self, Style.Space.Lg, Style.Space.Lg):End()
        self:LayoutRows()
    end,

    --- Rebuilds the rows: name, rating, CPU, and a Remove button for the host (not on its own row).
    ---@param self UICustomLobbyObserversPanel
    ---@param data table
    OnRowsChanged = function(self, data)
        for _, row in self.Rows do
            row:Destroy()
        end
        self.Rows = {}

        local observers = data.Observers
        local count = table.getn(observers)
        if count == 0 then
            self.Empty:Show()
        else
            self.Empty:Hide()
        end
        if data.IsSeated then
            self.ObserveButton:Show()
        else
            self.ObserveButton:Hide()
        end

        for i = 1, count do
            local observer = observers[i]
            local ownerId = observer.OwnerID
            local row = Group(self)
            row.Name = UIUtil.CreateText(row, observer.PlayerName or "?", Style.Size.Small, Style.Font.Body)
            row.Name:SetColor(ownerId == data.LocalId and Style.Color.Accent or Style.Color.TextBody)
            row.Rating = UIUtil.CreateText(row, observer.PL and tostring(observer.PL) or "—", Style.Size.Small, Style.Font.Body)
            row.Rating:SetColor(Style.Color.TextSecondary)
            -- CPU, then our own ping to the observer when the engine knows it (Story L64)
            local cpuText = CustomLobbySlotsDerivedModel.CpuLabel(data.Benchmarks[ownerId])
            local ping = data.Pings[ownerId]
            if ping and ownerId ~= data.LocalId then
                cpuText = cpuText .. " · " .. math.floor(ping) .. " ms"
            end
            row.Cpu = UIUtil.CreateText(row, cpuText, Style.Size.Small, Style.Font.Body)
            row.Cpu:SetColor((ping and ping >= CustomLobbySlotsDerivedModel.PoorPing) and Style.Color.Warning or Style.Color.TextSecondary)
            if data.IsHost and ownerId ~= data.LocalId then
                row.Remove = Controls.CreateTextButton(row, "Remove", function()
                    -- confirm first, with an optional message (Stories L36, L161)
                    import("/lua/ui/lobby/customlobby/customlobbykickprompt.lua").Open(observer.PlayerName, function(message)
                        CustomLobbyController.RequestEjectObserver(ownerId, message)
                    end)
                end)
                Tooltip.AddControlTooltipManual(row.Remove.Bg, "Remove observer",
                    "Remove " .. tostring(observer.PlayerName) .. " from the lobby (host only).")
            end
            self.Rows[i] = row
        end
        self:LayoutRows()
    end,

    --- Stacks the rows from the top and puts the Observe button under the last one. Binds to the
    --- panel's LazyVars, so it may run (from the first render in `__init`) before the panel itself is
    --- laid out.
    ---@param self UICustomLobbyObserversPanel
    LayoutRows = function(self)
        local above = self.Empty
        for index, row in self.Rows do
            local layouter = Layouter(row):AtLeftIn(self, Style.Space.Lg):AtRightIn(self, Style.Space.Lg):Height(RowHeight)
            if index == 1 then
                layouter:AtTopIn(self, Style.Space.Lg)
            else
                layouter:AnchorToBottom(above, Style.Space.Sm)
            end
            layouter:End()
            Layouter(row.Name):AtLeftIn(row):AtVerticalCenterIn(row):End()
            -- the columns end at the same place whether or not the row has a Remove button
            Layouter(row.Cpu):AtRightIn(row, RemoveWidth + Style.Space.Lg):AtVerticalCenterIn(row):Width(CpuWidth):End()
            if row.Remove then
                Layouter(row.Remove):AtRightIn(row):AtVerticalCenterIn(row):Width(RemoveWidth):Height(RowHeight - 2):End()
            end
            Layouter(row.Rating):AnchorToLeft(row.Cpu, Style.Space.Lg):AtVerticalCenterIn(row):Width(RatingWidth):End()
            above = row
        end
        -- left-aligned: the panel is a solid-colour Bitmap whose Width stays 0 (Fill sets only its
        -- edges), so centring on its Width put the button half outside the panel
        Layouter(self.ObserveButton):AtLeftIn(self, Style.Space.Lg):AnchorToBottom(above, Style.Space.Lg):Width(ObserveWidth):Height(RowHeight + 4):End()
    end,

    ---@param self UICustomLobbyObserversPanel
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

---@param parent Control
---@return UICustomLobbyObserversPanel
Create = function(parent)
    return CustomLobbyObserversPanel(parent)
end
