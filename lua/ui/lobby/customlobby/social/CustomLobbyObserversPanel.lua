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

-- The observers, the lower part of the panel with the host's tools (the whole of it for everyone else):
-- the title with their number, the summed rating of the teams (when the players chose their teams
-- themselves; two-sided modes show it over the seats), everyone who observes with rating, CPU and ping, and
-- at the foot the button to join them. The host's rows have an "x" that removes the observer.
--
-- Always on screen, so it scrolls instead of growing.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Grid = import("/lua/maui/grid.lua").Grid
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyOwnSeat = import("/lua/ui/lobby/customlobby/customlobbyownseat.lua")
local CustomLobbySlotsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyslotsderivedmodel.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor

--- One row's height and its columns' widths (unscaled px).
local RowHeight = 17
local ScrollGap = 26
local RatingWidth = 40
local CpuWidth = 92    -- "3.9k · 120 ms"
local RemoveWidth = 16

---@class UICustomLobbyObserversPanel : Group
---@field TitleBar UICustomLobbyTitleBar
---@field ObserveButton UICustomLobbyCell
---@field Seated LazyVar
---@field SeatedObserver LazyVar
---@field Grid Grid
---@field Scrollbar Scrollbar | false
---@field Trash TrashBag
---@field Data LazyVar           # what the rows show: teams, observers, who may remove them, CPU, ping
---@field DataObserver LazyVar
local CustomLobbyObserversPanel = ClassUI(Group) {

    ---@param self UICustomLobbyObserversPanel
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyObserversPanel")
        self.Trash = TrashBag()
        self.Scrollbar = false
        self.TitleBar = Controls.CreateTitleBar(self, "<LOC lobui_0275>Observers")
        self.ObserveButton = Controls.CreateCell(self, {
            Label = "<LOC lobui_0288>Become observer",
            Title = "<LOC lobui_0288>Become observer", Body = "Leave your seat and watch the game.",
            OnClick = function()
                local slot = CustomLobbyOwnSeat.Get()
                if slot then
                    CustomLobbyController.RequestMoveToObserver(slot)
                end
            end,
        })
        self.Seated = self.Trash:Add(LazyVarCreate(false))
        self.Seated:Set(function() return CustomLobbyOwnSeat.Get() ~= nil end)
        self.SeatedObserver = self.Trash:Add(LazyVarDerive(self.Seated, function(seatedLazy)
            self.ObserveButton:SetEnabled(seatedLazy())
        end))

        -- one column whose rows follow the grid's width
        self.Grid = Grid(self, 1, RowHeight)

        -- reads only model LazyVars, so it re-evaluates when observers, host status or benchmarks change
        local model = CustomLobbyLaunchModel.GetSingleton()
        local localModel = CustomLobbyLocalModel.GetSingleton()
        self.Data = self.Trash:Add(LazyVarCreate())
        self.Data:Set(function()
            return {
                Teams = CustomLobbySlotsDerivedModel.GetTeamsVar()().TeamTotals or {},
                Observers = model.Observers() or {},
                IsHost = localModel.IsHost(),
                LocalId = localModel.LocalPeerId(),
                Benchmarks = localModel.CpuBenchmarks() or {},
                Pings = localModel.Pings() or {},
            }
        end)
    end,

    ---@param self UICustomLobbyObserversPanel
    __post_init = function(self)
        Layouter(self.TitleBar):AtLeftIn(self):AtRightIn(self):AtTopIn(self):Height(Controls.TitleHeight):End()
        Layouter(self.ObserveButton):AtLeftIn(self):AtRightIn(self):AtBottomIn(self):Height(Controls.CellHeight):End()
        Layouter(self.Grid)
            :AtLeftIn(self, 6):AtRightIn(self, ScrollGap)
            :AnchorToBottom(self.TitleBar, 3):AnchorToTop(self.ObserveButton, 3)
            :End()
    end,

    --- Builds the scrollbar and the first rows. The owner calls it once the panel has its size.
    ---@param self UICustomLobbyObserversPanel
    Initialize = function(self)
        self.Scrollbar = UIUtil.CreateVertScrollbarFor(self.Grid)
        UIUtil.ForwardWheelToScroll(self.Grid, self.Grid)
        self.DataObserver = self.Trash:Add(LazyVarDerive(self.Data, function(dataLazy)
            self:Render(dataLazy())
        end))
    end,

    --- Rebuilds the rows, staying where the list was scrolled to.
    ---@param self UICustomLobbyObserversPanel
    ---@param data table
    Render = function(self, data)
        local rows = {}
        if not table.empty(data.Teams) then
            table.insert(rows, self:CreateTextRow("<LOC lobui_0702>Team Ratings:", Style.Color.TextSecondary))
            for _, team in data.Teams do
                table.insert(rows, self:CreateTextRow(team.Label .. ": " .. tostring(team.Total), Style.Color.TextBody))
            end
        end
        local count = table.getn(data.Observers)
        self.TitleBar.Label:SetText(LOC("<LOC lobui_0275>Observers") .. (count > 0 and " (" .. count .. ")" or ""))
        for _, observer in data.Observers do
            table.insert(rows, self:CreateObserverRow(observer, data))
        end
        if table.empty(rows) then
            table.insert(rows, self:CreateTextRow("<LOC customlobby_0044>No observers", Style.Color.TextFaint))
        end

        local _, _, top = self.Grid:GetScrollValues("Vert")
        self.Grid:DeleteAndDestroyAll(true)
        self.Grid:AppendCols(1, true)
        self.Grid:AppendRows(table.getn(rows), true)
        for index, row in ipairs(rows) do
            self.Grid:SetItem(row, 1, index, true)
        end
        self.Grid:EndBatch()
        if self.Grid:IsScrollable("Vert") then
            self.Scrollbar:Show()
            self.Grid:ScrollSetTop("Vert", top)
        else
            self.Scrollbar:Hide()
        end
    end,

    ---@param self UICustomLobbyObserversPanel
    ---@return Group
    CreateRow = function(self)
        local row = Group(self.Grid)
        LayoutHelpers.SetHeight(row, RowHeight)
        row.Width:Set(function() return self.Grid.Right() - self.Grid.Left() end)
        return row
    end,

    ---@param self UICustomLobbyObserversPanel
    ---@param text UnlocalizedString
    ---@param color Color
    ---@return Group
    CreateTextRow = function(self, text, color)
        local row = self:CreateRow()
        local label = UIUtil.CreateText(row, text, Style.Size.Body, Style.Font.Body)
        label:SetColor(color)
        label:DisableHitTest()
        Layouter(label):AtLeftIn(row):AtVerticalCenterIn(row):End()
        return row
    end,

    --- One observer: name, rating, CPU and ping, and for the host an "x" that removes them.
    ---@param self UICustomLobbyObserversPanel
    ---@param observer UICustomLobbyPlayer
    ---@param data table
    ---@return Group
    CreateObserverRow = function(self, observer, data)
        local ownerId = observer.OwnerID
        local row = self:CreateRow()
        local name = UIUtil.CreateText(row, observer.PlayerName or "?", Style.Size.Body, Style.Font.Label)
        name:SetColor(ownerId == data.LocalId and Style.Color.NameOwn or Style.Color.NamePlayer)
        name:DisableHitTest()

        -- CPU, then our own ping to the observer when the engine knows it (Story L64)
        local cpuText = CustomLobbySlotsDerivedModel.CpuLabel(data.Benchmarks[ownerId])
        local ping = data.Pings[ownerId]
        if ping and ownerId ~= data.LocalId then
            cpuText = cpuText .. " · " .. math.floor(ping) .. " ms"
        end
        local cpu = UIUtil.CreateText(row, cpuText, Style.Size.Small, Style.Font.Body)
        cpu:SetColor((ping and ping >= CustomLobbySlotsDerivedModel.PoorPing) and Style.Color.Warning or Style.Color.TextSecondary)
        cpu:DisableHitTest()
        local rating = UIUtil.CreateText(row, observer.PL and tostring(observer.PL) or "", Style.Size.Small, Style.Font.Body)
        rating:SetColor(Style.Color.White)
        rating:DisableHitTest()

        -- the columns end at the same place whether or not the row can be removed
        Layouter(cpu):AtRightIn(row, RemoveWidth + Style.Space.Sm):AtVerticalCenterIn(row):Width(CpuWidth):End()
        Layouter(rating):AnchorToLeft(cpu, Style.Space.Sm):AtVerticalCenterIn(row):Width(RatingWidth):End()
        Layouter(name):AtLeftIn(row):AnchorToLeft(rating, Style.Space.Sm):AtVerticalCenterIn(row):End()
        name:SetClipToWidth(true)

        if data.IsHost and ownerId ~= data.LocalId then
            local remove = Controls.CreateTextButton(row, "x", function()
                -- confirm first, with an optional message (Stories L36, L161)
                import("/lua/ui/lobby/customlobby/customlobbykickprompt.lua").Open(observer.PlayerName, function(message)
                    CustomLobbyController.RequestEjectObserver(ownerId, message)
                end)
            end)
            Layouter(remove):AtRightIn(row):AtVerticalCenterIn(row):Width(RemoveWidth):Height(RowHeight - 2):End()
            Tooltip.AddControlTooltipManual(remove.Bg, "Remove observer",
                "Remove " .. tostring(observer.PlayerName) .. " from the lobby (host only).")
        end
        return row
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
