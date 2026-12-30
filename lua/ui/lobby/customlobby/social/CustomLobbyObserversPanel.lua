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

-- The box under the tools, as in the FAF lobby: the summed rating of each team
-- (`Team 1: 2236`) and below it everyone who observes, with rating, CPU and ping. The host's rows have an "x" that removes the observer.
--
-- Always on screen, so it scrolls instead of growing.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Grid = import("/lua/maui/grid.lua").Grid
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyConnectionsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyconnectionsderivedmodel.lua")
local CustomLobbyPingPill = import("/lua/ui/lobby/customlobby/customlobbypingpill.lua")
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
local CpuWidth = 40    -- "C:180"
local PingWidth = 40
local RemoveWidth = 16

---@class UICustomLobbyObserversPanel : Group
---@field Grid Grid
---@field Scrollbar Scrollbar | false
---@field Trash TrashBag
---@field Data LazyVar           # what the rows show: teams, observers, who may remove them, CPU, connections
---@field DataObserver LazyVar
---@field Listed string         # what the rows show but the pings, which change all the time
---@field Pings table<UILobbyPeerId, UICustomLobbyPingPill>
local CustomLobbyObserversPanel = ClassUI(Group) {

    ---@param self UICustomLobbyObserversPanel
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyObserversPanel")
        self.Trash = TrashBag()
        self.Scrollbar = false
        self.Listed = ""
        self.Pings = {}
        -- one column whose rows follow the grid's width
        self.Grid = Grid(self, 1, RowHeight)

        -- reads only model LazyVars, so it re-evaluates when observers, host status or benchmarks change
        local model = CustomLobbyLaunchModel.GetSingleton()
        local localModel = CustomLobbyLocalModel.GetSingleton()
        self.Data = self.Trash:Add(LazyVarCreate())
        self.Data:Set(function()
            return {
                Teams = CustomLobbySlotsDerivedModel.GetTeamsVar()().TeamTotals,
                Observers = model.Observers() or {},
                IsHost = localModel.IsHost(),
                LocalId = localModel.LocalPeerId(),
                Benchmarks = localModel.CpuBenchmarks() or {},
                Connections = CustomLobbyConnectionsDerivedModel.GetConnectionsVar()(),
            }
        end)
    end,

    ---@param self UICustomLobbyObserversPanel
    __post_init = function(self)
        Layouter(self.Grid):AtLeftIn(self, 4):AtRightIn(self, ScrollGap):AtTopIn(self, 2):AtBottomIn(self, 2):End()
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

    --- Shows the data. The rows are only built anew for more than another ping, or the one under the cursor would go
    --- away with its tooltip.
    ---@param self UICustomLobbyObserversPanel
    ---@param data table
    Render = function(self, data)
        local listed = tostring(data.IsHost) .. tostring(data.LocalId)
        for _, team in data.Teams do
            listed = listed .. "|" .. team.Team .. ":" .. team.Total
        end
        for _, observer in data.Observers do
            listed = listed .. "|" .. tostring(observer.OwnerID) .. " " .. tostring(observer.PlayerName) .. " "
                .. tostring(observer.PL) .. " " .. tostring(data.Benchmarks[observer.OwnerID])
        end
        if listed ~= self.Listed then
            self.Listed = listed
            self:BuildRows(data)
        end
        for ownerId, ping in self.Pings do
            local peer = data.Connections.Peers[ownerId]
            if peer and (ownerId ~= data.LocalId or peer.State ~= 'good') then
                ping:Render(peer.State, peer.Ping)
            else
                ping:Clear()
            end
        end
    end,

    --- Rebuilds the rows, staying where the list was scrolled to.
    ---@param self UICustomLobbyObserversPanel
    ---@param data table
    BuildRows = function(self, data)
        self.Pings = {}
        local rows = {}
        for _, team in data.Teams do
            table.insert(rows, self:CreateTextRow("Team " .. team.Team .. ": " .. team.Total, Style.Color.TextBody))
        end
        local count = table.getn(data.Observers)
        if count > 0 then
            table.insert(rows, self:CreateTextRow(LOC("<LOC lobui_0275>Observers") .. " (" .. count .. ")", Style.Color.TextSecondary))
            for _, observer in data.Observers do
                table.insert(rows, self:CreateObserverRow(observer, data))
            end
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

    --- One observer: name, rating, CPU and ping, and for the host a cross that removes them.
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

        local cpu = UIUtil.CreateText(row, CustomLobbySlotsDerivedModel.CpuLabel(data.Benchmarks[ownerId]), Style.Size.Small, Style.Font.Body)
        cpu:SetColor(Style.Color.TextSecondary)
        cpu:DisableHitTest()
        local rating = UIUtil.CreateText(row, observer.PL and tostring(observer.PL) or "", Style.Size.Small, Style.Font.Body)
        rating:SetColor(Style.Color.White)
        rating:DisableHitTest()

        -- the columns end at the same place whether or not the row can be removed
        local ping = CustomLobbyPingPill.Create(row)
        ping.Describe = function()
            return CustomLobbyConnectionsDerivedModel.DescribePeer(CustomLobbyConnectionsDerivedModel.GetConnectionsVar()(), ownerId)
        end
        self.Pings[ownerId] = ping
        Layouter(ping):AtRightIn(row, RemoveWidth + Style.Space.Sm):AtVerticalCenterIn(row):Width(PingWidth):Height(CustomLobbyPingPill.Height):End()
        Layouter(cpu):AnchorToLeft(ping, Style.Space.Md):AtVerticalCenterIn(row):Width(CpuWidth):End()
        Layouter(rating):AnchorToLeft(cpu, Style.Space.Sm):AtVerticalCenterIn(row):Width(RatingWidth):End()
        Layouter(name):AtLeftIn(row):AnchorToLeft(rating, Style.Space.Sm):AtVerticalCenterIn(row):End()
        name:SetClipToWidth(true)

        if data.IsHost and ownerId ~= data.LocalId then
            local remove = Controls.CreateRemoveButton(row, LOC("<LOC customlobby_0118>Remove observer"),
                LOCF("<LOC customlobby_0119>Remove %s from the lobby.", tostring(observer.PlayerName)), function()
                -- confirm first, with an optional message (Stories L36, L161)
                import("/lua/ui/lobby/customlobby/customlobbykickprompt.lua").Open(observer.PlayerName, function(message)
                    CustomLobbyController.RequestEjectPeer(ownerId, message)
                end)
            end)
            Layouter(remove):AtRightIn(row):AtVerticalCenterIn(row):End()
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
