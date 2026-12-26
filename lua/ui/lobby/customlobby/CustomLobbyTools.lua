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

-- The tools over the observers, arranged as in the FAF lobby. For the host:
--
--   ┌──────────────────────────────────────┐
--   │ [ AI to seat                      v ] │
--   │ [ Fill ] [ Clear ]        [ teams v ] │
--   └──────────────────────────────────────┘
--     [defaults] [random map] [auto teams] [pin seats]
--     [ seats ] [ observe ] [ CPU test ] [ balance ]
--
-- Everyone else gets the observe and CPU test buttons only. Every button calls a controller intent; the panel holds no
-- state of its own.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local CustomLobbyAITypes = import("/lua/ui/lobby/customlobby/customlobbyaitypes.lua")
local CustomLobbyBalancePreview = import("/lua/ui/lobby/customlobby/customlobbybalancepreview.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyQuestion = import("/lua/ui/lobby/customlobby/customlobbyquestion.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local CustomLobbyOwnSeat = import("/lua/ui/lobby/customlobby/customlobbyownseat.lua")
local CustomLobbySlotsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyslotsderivedmodel.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor

local AIBoxHeight = 60
local FirstRow, SecondRow = 71, 110     -- the tops of the two rows of buttons, whose art has a margin of 6
local GuestRow = -14
local ButtonStep = 82                   -- from button to button: the four are as wide as the box over them

--- The panel's unscaled height, for the host and for everyone else.
HostHeight = 148
GuestHeight = 24

--- What the team count offers. The index is the number of teams plus one, the first being none.
local TeamCounts = { "-", "1", "2", "3", "4", "5", "6" }

--- The auto-teams button steps through these modes; `pvsai` is reached through the options only.
local AutoTeamOrder = { 'tvsb', 'lvsr', 'pvsi', 'manual', 'none' }

--- The button of an auto-teams mode. `pvsai` has none and shows the one for off.
---@param mode string
---@return FileName
local function AutoTeamArt(mode)
    return '/BUTTON/autoteam/' .. (table.find(AutoTeamOrder, mode) and mode or 'none') .. '/'
end

--- The button of the pinned seats.
---@param pinned boolean
---@return FileName
local function PinArt(pinned)
    return '/BUTTON/lockseats/' .. (pinned and 'closed' or 'open') .. '/'
end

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
---@field TeamCount Combo
---@field DefaultsButton UICustomLobbyArtButton
---@field AutoTeamsButton UICustomLobbyArtButton
---@field RandomMapButton UICustomLobbyArtButton
---@field PinButton UICustomLobbyArtButton       # an open lock, closed while the seats are pinned
---@field PinnedObserver LazyVar
---@field SeatsButton UICustomLobbyArtButton
---@field BalanceButton UICustomLobbyArtButton
---@field ObserveButton UICustomLobbyArtButton
---@field CpuTestButton UICustomLobbyArtButton
---@field CpuTestObserver LazyVar
---@field IsHostObserver LazyVar
---@field AutoTeamsObserver LazyVar
---@field BalanceObserver LazyVar
---@field BalanceSlotsObserver LazyVar
---@field Seated LazyVar                    # has a seat or can take one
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
        self.Host:DisableHitTest()     -- it lies over the buttons that everyone has
        self:CreateAIBox()
        self:CreateHostButtons()

        self.ObserveButton = Controls.CreateArtButton(self, {
            Art = '/BUTTON/observer/',
            Title = "<LOC customlobby_0115>Watch or play",
            Body = "<LOC customlobby_0116>Leave your seat and watch the game, or take the first free seat again. While you watch, a click on a free seat takes that one.",
            OnClick = function()
                local slot = CustomLobbyOwnSeat.Get()
                if slot then
                    CustomLobbyController.RequestMoveToObserver(slot)
                else
                    CustomLobbyController.RequestJoinSeat()
                end
            end,
        })
        self.CpuTestButton = Controls.CreateArtButton(self, {
            Art = '/BUTTON/cputest/',
            Title = "<LOC lobui_0425>Run CPU Benchmark Test", Body = "<LOC lobui_0426>Recalculates your CPU rating.",
            OnClick = function() CustomLobbyController.RequestCpuTest() end,
        })
    end,

    ---@param self UICustomLobbyTools
    __post_init = function(self)
        Layouter(self.Host):Fill(self):End()
        Layouter(self.AIBox):AtLeftIn(self.Host):AtRightIn(self.Host):AtTopIn(self.Host):Height(AIBoxHeight):End()
        self.AIFrame = Style.Frame(self.AIBox)
        Layouter(self.AICombo):AtLeftIn(self.AIBox):AtRightIn(self.AIBox):AtTopIn(self.AIBox):End()
        Layouter(self.FillButton):AtLeftIn(self.AIBox):AtBottomIn(self.AIBox):Width(118):Height(28):End()
        Layouter(self.ClearButton):AnchorToRight(self.FillButton, 6):AtBottomIn(self.AIBox):Width(118):Height(28):End()
        Layouter(self.TeamCount):AtRightIn(self.AIBox):AtBottomIn(self.AIBox, 2):Width(48):End()

        --- Places a button in a row, by its distance from the middle.
        local function place(button, top, offset)
            Layouter(button):AtHorizontalCenterIn(self, offset):AtTopIn(self, top):End()
        end
        place(self.DefaultsButton, FirstRow, -1.5 * ButtonStep)
        place(self.RandomMapButton, FirstRow, -0.5 * ButtonStep)
        place(self.AutoTeamsButton, FirstRow, 0.5 * ButtonStep)
        place(self.PinButton, FirstRow, 1.5 * ButtonStep)
        place(self.SeatsButton, SecondRow, -1.5 * ButtonStep)
        place(self.ObserveButton, SecondRow, -0.5 * ButtonStep)
        place(self.CpuTestButton, SecondRow, 0.5 * ButtonStep)
        place(self.BalanceButton, SecondRow, 1.5 * ButtonStep)
        local isHost = CustomLobbyLocalModel.GetSingleton().IsHost
        for i, control in { self.ObserveButton, self.CpuTestButton } do
            local index, button = i, control
            button.Top:Set(function()
                return self.Top() + LayoutHelpers.ScaleNumber(isHost() and SecondRow or GuestRow)
            end)
            -- without the host's buttons they start the row
            local offset = index == 1 and -0.5 or 0.5
            button.Left:Set(function()
                local step = LayoutHelpers.ScaleNumber((isHost() and offset or offset - 1) * ButtonStep)
                return self.Left() + math.floor((self.Width() - button.Width()) / 2 + step)
            end)
        end

        self:Observe()
    end,

    --- The box over the buttons: which AI, fill, clear, and into how many teams.
    ---@param self UICustomLobbyTools
    CreateAIBox = function(self)
        self.AIBox = Group(self.Host, "CustomLobbyAIBox")

        local aiTypes = CustomLobbyAITypes.GetAITypes()
        local names = {}
        for index, aiType in ipairs(aiTypes) do
            names[index] = aiType.Name
        end
        self.AICombo = Controls.CreateCombo(self.AIBox, 12)
        if not table.empty(names) then
            self.AICombo:AddItems(names, 1)
        end
        Tooltip.AddControlTooltipManual(self.AICombo, "<LOC lobui_0461>Choose AI for autofilling",
            "The AI that Fill Slots seats. To seat a single AI, use the menu of an empty seat.")

        self.FillButton = Controls.CreatePlateButton(self.AIBox, {
            Label = "<LOC customlobby_0008>Fill Slots", Title = "<LOC customlobby_0008>Fill Slots",
            Body = "Put the chosen AI on every open, empty seat.",
            OnClick = function()
                local aiType = aiTypes[self.AICombo:GetItem()]
                if aiType then
                    CustomLobbyController.RequestFillEmptySlotsWithAI(aiType.Key)
                end
            end,
        })
        self.ClearButton = Controls.CreatePlateButton(self.AIBox, {
            Label = "<LOC customlobby_0009>Clear Slots", Title = "<LOC customlobby_0009>Clear Slots", Body = "Remove every AI.",
            OnClick = function() CustomLobbyController.RequestRemoveAllAIs() end,
        })

        self.TeamCount = Controls.CreateCombo(self.AIBox, table.getn(TeamCounts))
        self.TeamCount:AddItems(TeamCounts, 1)
        self.TeamCount.OnClick = function(_, index)
            CustomLobbyController.RequestSplitIntoTeams(index - 1)
        end
        Tooltip.AddControlTooltipManual(self.TeamCount, "<LOC tooltipui0710>Teams Count", "<LOC tooltipui0711>On how many teams share players?")
    end,

    ---@param self UICustomLobbyTools
    CreateHostButtons = function(self)
        self.DefaultsButton = Controls.CreateArtButton(self.Host, {
            Art = '/BUTTON/defaultoption/',
            Title = "<LOC customlobby_0007>Defaults", Body = "Set every game option back to its default. Everyone is set to not ready.",
            OnClick = function()
                CustomLobbyQuestion.Ask("<LOC options_0002>Are you sure you want to reset to default values?",
                    "<LOC _Yes>Yes", function() CustomLobbyController.RequestResetGameOptions() end, "<LOC _Cancel>Cancel")
            end,
        })
        self.RandomMapButton = Controls.CreateArtButton(self.Host, {
            Art = '/BUTTON/randommap/',
            Title = "<LOC lobui_0501>Random Map", Body = "Switch to a random map that has a seat for every player.",
            OnClick = function() CustomLobbyController.RequestRandomMap() end,
        })
        self.AutoTeamsButton = Controls.CreateArtButton(self.Host, {
            Art = AutoTeamArt('none'),
            Title = "<LOC lobui_0609>Auto Teams",
            Body = "How the start positions form teams. Click to step through top against bottom, left against right, odd against even, manual and off.",
            OnClick = function()
                local options = table.copy(CustomLobbyLaunchModel.GetSingleton().GameOptions())
                options.AutoTeams = NextAutoTeam(options.AutoTeams or 'none')
                CustomLobbyController.RequestSetGameOptions(options)
            end,
        })
        self.PinButton = Controls.CreateArtButton(self.Host, {
            Art = PinArt(false),
            Title = "<LOC customlobby_0017>Pin seats",
            Body = "While the seats are pinned, only you can move players between them.",
            OnClick = function()
                CustomLobbyController.RequestSetSlotsPinned(not CustomLobbySessionModel.GetSingleton().SlotsPinned())
            end,
        })
        self.BalanceButton = Controls.CreateArtButton(self.Host, {
            Art = '/BUTTON/autobalance/',
            Title = "<LOC lobui_0444>Autobalance",
            Body = "<LOC customlobby_0078>Preview a balanced split into two teams before you apply it. Players you froze with a right click on their row keep their seat and team.",
            OnClick = function() CustomLobbyBalancePreview.Open() end,
        })
        self.SeatsButton = Controls.CreateArtButton(self.Host, {
            Art = '/BUTTON/closeslots/',
            Title = "Open or close seats",
            Body = "Close every empty seat, or open them again when none is open. Ctrl-click opens all closed seats. On an adaptive map a right click makes the empty seats spawn mass.",
            OnClick = function(modifiers)
                if modifiers.Ctrl then
                    CustomLobbyController.RequestReopenClosedSlots()
                elseif modifiers.Right then
                    CustomLobbyController.RequestSpawnMexOnEmptySlots()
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
            local mode = optionsLazy().AutoTeams or 'none'
            self.AutoTeamsButton:SetArt(AutoTeamArt(mode))
        end))
        self.PinnedObserver = self.Trash:Add(LazyVarDerive(CustomLobbySessionModel.GetSingleton().SlotsPinned, function(pinnedLazy)
            self.PinButton:SetArt(PinArt(pinnedLazy() and true or false))
        end))
        -- a balance needs two sides, from the start positions or from the teams of the players
        self.BalanceObserver = self.Trash:Add(LazyVarDerive(CustomLobbySlotsDerivedModel.GetTeamsVar(), function(teamsLazy)
            teamsLazy()
            self.BalanceButton:SetEnabled(CustomLobbyBalancePreview.CanBalance())
        end))
        self.BalanceSlotsObserver = self.Trash:Add(LazyVarDerive(CustomLobbySlotsDerivedModel.GetSlotsVar(), function(slotsLazy)
            slotsLazy()
            self.BalanceButton:SetEnabled(CustomLobbyBalancePreview.CanBalance())
        end))

        self.Seated = self.Trash:Add(LazyVarCreate(false))
        self.Seated:Set(function() return CustomLobbyOwnSeat.Get() ~= nil or CustomLobbyController.CanJoinSeat() end)
        self.SeatedObserver = self.Trash:Add(LazyVarDerive(self.Seated, function(seatedLazy)
            self.ObserveButton:SetEnabled(seatedLazy())
        end))

        self.CpuTestObserver = self.Trash:Add(LazyVarDerive(localModel.CpuTestRunning, function(runningLazy)
            self.CpuTestButton:SetEnabled(not runningLazy())
        end))

        -- the setup is locked once everyone is ready
        self.CanEdit = self.Trash:Add(LazyVarCreate(true))
        self.CanEdit:Set(function() return not CustomLobbyController.OptionsLocked() end)
        self.CanEditObserver = self.Trash:Add(LazyVarDerive(self.CanEdit, function(canEditLazy)
            self.AutoTeamsButton:SetEnabled(canEditLazy())
            self.DefaultsButton:SetEnabled(canEditLazy())
            self.RandomMapButton:SetEnabled(canEditLazy())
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
