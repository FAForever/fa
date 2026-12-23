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

-- The tools between the chat and the options. For the host: the box that fills the empty seats with AIs
-- and splits everyone into teams, and under it a grid of buttons for the seats (auto teams, balance, mass on
-- empty seats, pin, open/close, observe). Everyone else gets the observe button only. All buttons are metal
-- plates of one height in equal columns.
--
-- What belongs to the map or the options stands with them, in the right column.
--
-- Every button calls a controller intent; the panel holds no state of its own.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Combo = import("/lua/ui/controls/combo.lua").Combo
local CustomLobbyAITypes = import("/lua/ui/lobby/customlobby/customlobbyaitypes.lua")
local CustomLobbyBalancePreview = import("/lua/ui/lobby/customlobby/customlobbybalancepreview.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyOwnSeat = import("/lua/ui/lobby/customlobby/customlobbyownseat.lua")
local CustomLobbyRules = import("/lua/ui/lobby/customlobby/customlobbyrules.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local CustomLobbySlotsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyslotsderivedmodel.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor

local AIBoxHeight = 56
local ButtonHeight = 26
local Gap = 4
local Columns = 3
local GridTop = AIBoxHeight + 12

--- The panel's unscaled height, for the host and for everyone else.
HostHeight = GridTop + 2 * ButtonHeight + Gap
GuestHeight = ButtonHeight

--- What the team count offers. The index is the number of teams plus one, "-" being none.
local TeamCounts = { "-", "1", "2", "3", "4", "5", "6" }

--- The auto-teams button steps through these modes; `pvsai` is reached through the options only.
local AutoTeamOrder = { 'tvsb', 'lvsr', 'pvsi', 'manual', 'none' }

--- What the auto-teams button says in each mode.
local AutoTeamLabels = {
    none = "<LOC customlobby_0010>Auto teams",
    tvsb = "<LOC customlobby_0011>Top/bottom",
    lvsr = "<LOC customlobby_0012>Left/right",
    pvsi = "<LOC customlobby_0013>Odd/even",
    manual = "<LOC customlobby_0014>Manual",
    pvsai = "<LOC customlobby_0015>Players/AI",
}

--- The mode after `current`.
---@param current string
---@return string
local function NextAutoTeam(current)
    local index = table.find(AutoTeamOrder, current) or table.getn(AutoTeamOrder)
    return AutoTeamOrder[math.mod(index, table.getn(AutoTeamOrder)) + 1]
end

---@class UICustomLobbyTools : Group
---@field Trash TrashBag
---@field Host Group                       # everything only the host gets
---@field AIBox Group
---@field AIFrame Border
---@field AICombo Combo
---@field FillButton UICustomLobbyPlateButton
---@field ClearButton UICustomLobbyPlateButton
---@field TeamLabel Text
---@field TeamCount Combo
---@field AutoTeamsButton UICustomLobbyPlateButton
---@field SpawnMexButton UICustomLobbyPlateButton
---@field SeatsButton UICustomLobbyPlateButton
---@field PinButton UICustomLobbyPlateButton
---@field BalanceButton UICustomLobbyPlateButton
---@field ObserveButton UICustomLobbyPlateButton
---@field IsHostObserver LazyVar
---@field AutoTeamsObserver LazyVar
---@field PinnedObserver LazyVar
---@field BalanceObserver LazyVar
---@field Seated LazyVar
---@field SeatedObserver LazyVar
---@field CanEdit LazyVar
---@field CanEditObserver LazyVar
local CustomLobbyTools = Class(Group) {

    ---@param self UICustomLobbyTools
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyTools")
        self.Trash = TrashBag()
        self.Host = Group(self, "CustomLobbyHostTools")
        self:CreateAIBox()
        self:CreateHostButtons()

        self.ObserveButton = Controls.CreatePlateButton(self, {
            Label = "<LOC customlobby_0019>Observe",
            Title = "<LOC lobui_0288>Become observer", Body = "Leave your seat and watch the game.",
            OnClick = function()
                local slot = CustomLobbyOwnSeat.Get()
                if slot then
                    CustomLobbyController.RequestMoveToObserver(slot)
                end
            end,
        })
    end,

    ---@param self UICustomLobbyTools
    __post_init = function(self)
        Layouter(self.Host):Fill(self):End()
        Layouter(self.AIBox):AtLeftIn(self.Host):AtRightIn(self.Host):AtTopIn(self.Host):Height(AIBoxHeight):End()
        Layouter(self.TeamCount):AtRightIn(self.AIBox, 6):AtTopIn(self.AIBox, 4):Width(52):End()
        Layouter(self.TeamLabel):AnchorToLeft(self.TeamCount, 6):AtVerticalCenterIn(self.TeamCount):End()
        Layouter(self.AICombo):AtLeftIn(self.AIBox, 6):AnchorToLeft(self.TeamLabel, 12):AtTopIn(self.AIBox, 4):End()
        Controls.LayoutPlateGrid(self.AIBox, { self.FillButton, self.ClearButton }, 2, AIBoxHeight - ButtonHeight, ButtonHeight, Gap)

        -- the observe button is everyone's: the last cell of the host's grid, or a row of its own
        local cell = Group(self, "CustomLobbyObserveCell")
        cell:DisableHitTest()
        Controls.LayoutPlateGrid(self, { self.AutoTeamsButton, self.BalanceButton, self.SpawnMexButton,
            self.PinButton, self.SeatsButton, cell }, Columns, GridTop, ButtonHeight, Gap)
        local isHost = CustomLobbyLocalModel.GetSingleton().IsHost
        Layouter(self.ObserveButton):AtRightIn(self):Height(ButtonHeight):End()
        self.ObserveButton.Left:Set(function() return isHost() and cell.Left() or self.Left() end)
        self.ObserveButton.Top:Set(function() return isHost() and cell.Top() or self.Top() end)

        self:Observe()
    end,

    --- The box over the tool buttons: which AI, fill, clear, and into how many teams.
    ---@param self UICustomLobbyTools
    CreateAIBox = function(self)
        self.AIBox = Group(self.Host, "CustomLobbyAIBox")
        self.AIFrame = Style.Frame(self.AIBox)

        local aiTypes = CustomLobbyAITypes.GetAITypes()
        local names = {}
        for index, aiType in ipairs(aiTypes) do
            names[index] = aiType.Name
        end
        self.AICombo = Combo(self.AIBox, Style.Size.Label, 12, false, nil, "UI_Tab_Rollover_01", "UI_Tab_Click_01")
        if not table.empty(names) then
            self.AICombo:AddItems(names, 1)
        end
        Tooltip.AddControlTooltipManual(self.AICombo, "<LOC lobui_0461>Choose AI for autofilling",
            "The AI that Fill Slots seats. To seat a single AI, use the menu of an empty seat.")

        self.FillButton = Controls.CreatePlateButton(self.AIBox, {
            Label = "<LOC customlobby_0008>Fill with AI",
            Title = "<LOC customlobby_0008>Fill with AI", Body = "Put the chosen AI on every open, empty seat.",
            OnClick = function()
                local aiType = aiTypes[self.AICombo:GetItem()]
                if aiType then
                    CustomLobbyController.RequestFillEmptySlotsWithAI(aiType.Key)
                end
            end,
        })
        self.ClearButton = Controls.CreatePlateButton(self.AIBox, {
            Label = "<LOC customlobby_0009>Remove AIs",
            Title = "<LOC customlobby_0009>Remove AIs", Body = "Remove every AI.",
            OnClick = function() CustomLobbyController.RequestRemoveAllAIs() end,
        })

        self.TeamLabel = UIUtil.CreateText(self.AIBox, "<LOC customlobby_0020>Teams", Style.Size.Small, Style.Font.Body)
        self.TeamLabel:SetColor(Style.Color.TextSecondary)
        self.TeamLabel:DisableHitTest()
        self.TeamCount = Combo(self.AIBox, Style.Size.Label, 8, false, nil, "UI_Tab_Rollover_01", "UI_Tab_Click_01")
        self.TeamCount:AddItems(TeamCounts, 1)
        self.TeamCount.OnClick = function(_, index)
            CustomLobbyController.RequestSplitIntoTeams(index - 1)
        end
        Tooltip.AddControlTooltipManual(self.TeamCount, "<LOC tooltipui0710>Teams Count", "<LOC tooltipui0711>On how many teams share players?")
    end,

    ---@param self UICustomLobbyTools
    CreateHostButtons = function(self)
        self.AutoTeamsButton = Controls.CreatePlateButton(self.Host, {
            Label = AutoTeamLabels.none,
            Title = "<LOC lobui_0609>Auto Teams",
            Body = "How the start positions form teams. Click to step through top against bottom, left against right, odd against even, manual and off.",
            OnClick = function()
                local options = table.copy(CustomLobbyLaunchModel.GetSingleton().GameOptions())
                options.AutoTeams = NextAutoTeam(options.AutoTeams or 'none')
                CustomLobbyController.RequestSetGameOptions(options)
            end,
        })
        self.BalanceButton = Controls.CreatePlateButton(self.Host, {
            Label = "<LOC customlobby_0016>Balance",
            Title = "<LOC lobui_0444>Autobalance",
            Body = "Preview a balanced split into two teams before you apply it; locked players stay put. Needs auto teams by position.",
            OnClick = function() CustomLobbyBalancePreview.Open() end,
        })
        self.SpawnMexButton = Controls.CreatePlateButton(self.Host, {
            Label = "<LOC customlobby_0021>Mass seats",
            Title = "<LOC customlobby_0021>Mass seats",
            Body = "Close the empty seats and let them spawn mass, on an adaptive map.",
            OnClick = function() CustomLobbyController.RequestSpawnMexOnEmptySlots() end,
        })
        self.PinButton = Controls.CreatePlateButton(self.Host, {
            Label = "<LOC customlobby_0017>Pin seats",
            Title = "<LOC customlobby_0017>Pin seats", Body = "While the seats are pinned, only you can move players between them.",
            Toggle = true,
            OnClick = function(_, pinned) CustomLobbyController.RequestSetSlotsPinned(pinned) end,
        })
        self.SeatsButton = Controls.CreatePlateButton(self.Host, {
            Label = "<LOC customlobby_0018>Close seats",
            Title = "Open or close seats",
            Body = "Close every empty seat, or open them again when none is open. Ctrl-click opens all closed seats.",
            OnClick = function(modifiers)
                if modifiers.Ctrl then
                    CustomLobbyController.RequestReopenClosedSlots()
                else
                    CustomLobbyController.RequestToggleEmptySlots()
                end
            end,
        })
    end,

    --- Follows the models. Runs once the panel is laid out.
    ---@param self UICustomLobbyTools
    Observe = function(self)
        local launch = CustomLobbyLaunchModel.GetSingleton()
        local localModel = CustomLobbyLocalModel.GetSingleton()

        self.IsHostObserver = self.Trash:Add(LazyVarDerive(localModel.IsHost, function(isHostLazy)
            if isHostLazy() then
                self.Host:Show()
            else
                self.Host:Hide()
            end
        end))
        self.AutoTeamsObserver = self.Trash:Add(LazyVarDerive(launch.GameOptions, function(optionsLazy)
            self.AutoTeamsButton:SetLabel(AutoTeamLabels[optionsLazy().AutoTeams or 'none'] or AutoTeamLabels.none)
        end))
        self.PinnedObserver = self.Trash:Add(LazyVarDerive(CustomLobbySessionModel.GetSingleton().SlotsPinned, function(pinnedLazy)
            self.PinButton:SetActive(pinnedLazy())
        end))
        -- a balance needs two sides that the start positions decide
        self.BalanceObserver = self.Trash:Add(LazyVarDerive(CustomLobbySlotsDerivedModel.GetTeamsVar(), function(teamsLazy)
            local teams = teamsLazy()
            self.BalanceButton:SetEnabled(teams.Mode and teams.Resolved and CustomLobbyRules.IsPositionalMode(teams.Mode))
        end))

        self.Seated = self.Trash:Add(LazyVarCreate(false))
        self.Seated:Set(function() return CustomLobbyOwnSeat.Get() ~= nil end)
        self.SeatedObserver = self.Trash:Add(LazyVarDerive(self.Seated, function(seatedLazy)
            self.ObserveButton:SetEnabled(seatedLazy())
        end))

        -- the setup is locked once everyone is ready
        self.CanEdit = self.Trash:Add(LazyVarCreate(true))
        self.CanEdit:Set(function() return not CustomLobbyController.OptionsLocked() end)
        self.CanEditObserver = self.Trash:Add(LazyVarDerive(self.CanEdit, function(canEditLazy)
            self.AutoTeamsButton:SetEnabled(canEditLazy())
        end))
    end,

    ---@param self UICustomLobbyTools
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

---@param parent Control
---@return UICustomLobbyTools
Create = function(parent)
    return CustomLobbyTools(parent)
end
