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

-- The tools between the chat and the options. For the host, in one frame:
--
--   [ AI to seat            v ]  Teams [ - v ]
--   [ Fill with AI      ][ Remove AIs        ]
--   [defaults][auto teams][ balance ][ seats ]     the FAF lobby's own buttons
--   [ Pin seats  ][  Mass seats  ][ observe  ]
--
-- Everyone else gets the observe button only. A tool with a button of the game's shows that, the others
-- have a label. Every button calls a controller intent; the panel holds no state of its own.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Combo = import("/lua/ui/controls/combo.lua").Combo
local CustomLobbyAITypes = import("/lua/ui/lobby/customlobby/customlobbyaitypes.lua")
local CustomLobbyBalancePreview = import("/lua/ui/lobby/customlobby/customlobbybalancepreview.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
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

local ButtonHeight = Controls.PlateHeight
local Gap = 4
local ComboHeight = 26
local RowStep = ButtonHeight + Gap
local WordsTop = ComboHeight + 2
local ArtTop = WordsTop + RowStep
local LastTop = ArtTop + RowStep + 2
local ArtColumns = 4

--- The panel's unscaled height, for the host and for everyone else.
HostHeight = LastTop + ButtonHeight
GuestHeight = ButtonHeight

--- What the team count offers. The index is the number of teams plus one, "-" being none.
local TeamCounts = { "-", "1", "2", "3", "4", "5", "6" }

--- The auto-teams button steps through these modes; `pvsai` is reached through the options only.
local AutoTeamOrder = { 'tvsb', 'lvsr', 'pvsi', 'manual', 'none' }

--- The button of an auto-teams mode. `pvsai` has none and shows the one for off.
---@param mode string
---@return FileName
local function AutoTeamArt(mode)
    return '/BUTTON/autoteam/' .. (table.find(AutoTeamOrder, mode) and mode or 'none') .. '/'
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
---@field HostFrame Border
---@field AICombo Combo
---@field FillButton UICustomLobbyPlateButton
---@field ClearButton UICustomLobbyPlateButton
---@field TeamLabel Text
---@field TeamCount Combo
---@field DefaultsButton UICustomLobbyArtButton
---@field AutoTeamsButton UICustomLobbyArtButton
---@field SpawnMexButton UICustomLobbyPlateButton
---@field SeatsButton UICustomLobbyArtButton
---@field PinButton UICustomLobbyPlateButton
---@field BalanceButton UICustomLobbyArtButton
---@field ObserveButton UICustomLobbyArtButton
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
        self:CreateCombos()
        self:CreateHostButtons()

        self.ObserveButton = Controls.CreateArtButton(self, {
            Art = '/BUTTON/observer/',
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
        self.HostFrame = Style.Frame(self.Host)

        Layouter(self.TeamCount):AtRightIn(self.Host, 6):AtTopIn(self.Host, 2):Width(52):End()
        Layouter(self.TeamLabel):AnchorToLeft(self.TeamCount, 6):AtVerticalCenterIn(self.TeamCount):End()
        Layouter(self.AICombo):AtLeftIn(self.Host, 6):AnchorToLeft(self.TeamLabel, 12):AtTopIn(self.Host, 2):End()
        Controls.LayoutPlateGrid(self.Host, { self.FillButton, self.ClearButton }, 2, WordsTop, ButtonHeight, Gap)

        -- the game's buttons have an empty margin, so each is centred on a cell of the grid
        local cells = {}
        for index = 1, 2 * ArtColumns do
            cells[index] = Group(self.Host, "CustomLobbyToolCell")
            cells[index]:DisableHitTest()
        end
        Controls.LayoutPlateGrid(self.Host, cells, ArtColumns, ArtTop, ButtonHeight, Gap + 2)
        for index, button in ipairs({ self.DefaultsButton, self.AutoTeamsButton, self.BalanceButton, self.SeatsButton }) do
            Layouter(button):AtCenterIn(cells[index]):End()
        end

        -- the observe button is everyone's: the grid's last cell, which is all the others get
        local isHost = CustomLobbyLocalModel.GetSingleton().IsHost
        local observe = cells[2 * ArtColumns]
        Layouter(self.ObserveButton):AtHorizontalCenterIn(observe):End()
        self.ObserveButton.Top:Set(function()
            local top = isHost() and observe.Top() or self.Top()
            return math.floor(top + (LayoutHelpers.ScaleNumber(ButtonHeight) - self.ObserveButton.Height()) / 2)
        end)

        local words = Group(self.Host, "CustomLobbyToolWords")
        words:DisableHitTest()
        Layouter(words):AtLeftIn(self.Host):AnchorToLeft(observe, Gap):AtTopIn(observe):AtBottomIn(observe):End()
        Controls.LayoutPlateGrid(words, { self.PinButton, self.SpawnMexButton }, 2, 0, ButtonHeight, Gap)

        self:Observe()
    end,

    --- The upper two rows: which AI, fill, clear, and into how many teams.
    ---@param self UICustomLobbyTools
    CreateCombos = function(self)
        local aiTypes = CustomLobbyAITypes.GetAITypes()
        local names = {}
        for index, aiType in ipairs(aiTypes) do
            names[index] = aiType.Name
        end
        self.AICombo = Combo(self.Host, Style.Size.Label, 12, false, nil, "UI_Tab_Rollover_01", "UI_Tab_Click_01")
        if not table.empty(names) then
            self.AICombo:AddItems(names, 1)
        end
        Tooltip.AddControlTooltipManual(self.AICombo, "<LOC lobui_0461>Choose AI for autofilling",
            "The AI that Fill Slots seats. To seat a single AI, use the menu of an empty seat.")

        self.FillButton = Controls.CreatePlateButton(self.Host, {
            Label = "<LOC customlobby_0008>Fill with AI",
            Title = "<LOC customlobby_0008>Fill with AI", Body = "Put the chosen AI on every open, empty seat.",
            OnClick = function()
                local aiType = aiTypes[self.AICombo:GetItem()]
                if aiType then
                    CustomLobbyController.RequestFillEmptySlotsWithAI(aiType.Key)
                end
            end,
        })
        self.ClearButton = Controls.CreatePlateButton(self.Host, {
            Label = "<LOC customlobby_0009>Remove AIs",
            Title = "<LOC customlobby_0009>Remove AIs", Body = "Remove every AI.",
            OnClick = function() CustomLobbyController.RequestRemoveAllAIs() end,
        })

        self.TeamLabel = UIUtil.CreateText(self.Host, "<LOC customlobby_0020>Teams", Style.Size.Small, Style.Font.Body)
        self.TeamLabel:SetColor(Style.Color.TextSecondary)
        self.TeamLabel:DisableHitTest()
        self.TeamCount = Combo(self.Host, Style.Size.Label, 8, false, nil, "UI_Tab_Rollover_01", "UI_Tab_Click_01")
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
                CustomLobbyDialog.Ask("<LOC options_0002>Are you sure you want to reset to default values?",
                    "<LOC _Yes>Yes", function() CustomLobbyController.RequestResetGameOptions() end, "<LOC _Cancel>Cancel")
            end,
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
        self.BalanceButton = Controls.CreateArtButton(self.Host, {
            Art = '/BUTTON/autobalance/',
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
        self.SeatsButton = Controls.CreateArtButton(self.Host, {
            Art = '/BUTTON/closeslots/',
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
            local mode = optionsLazy().AutoTeams or 'none'
            self.AutoTeamsButton:SetArt(AutoTeamArt(mode))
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
            self.DefaultsButton:SetEnabled(canEditLazy())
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
