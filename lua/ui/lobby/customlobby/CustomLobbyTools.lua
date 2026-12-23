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

-- The tools between the chat and the options, arranged like the FAF lobby's. For the host: the box that
-- fills the empty seats with AIs and splits everyone into teams, and the buttons for default options,
-- random map, auto teams, open/close seats, observing, pinned seats and balance. Everyone else gets the
-- observe button only.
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

local AIBoxHeight = 58
local RowHeight = 40       -- one row of tool buttons
local ToolStep = 75        -- from one tool button to the next
local ToolMargin = -16     -- the art's empty margin, so the visible button starts at the panel's edge

--- The panel's unscaled height, for the host and for everyone else.
HostHeight = AIBoxHeight + 10 + 2 * RowHeight
GuestHeight = RowHeight

local PinIcon = '/game/menu-btns/pin_btn_up.dds'
local PinnedIcon = '/game/menu-btns/pinned_btn_up.dds'

--- What the team count offers. The index is the number of teams plus one, "-" being none.
local TeamCounts = { "-", "1", "2", "3", "4", "5", "6" }

--- The auto-teams button steps through these modes. `pvsai` has no art of its own and is reached through
--- the options; the button shows `none` for it.
local AutoTeamOrder = { 'tvsb', 'lvsr', 'pvsi', 'manual', 'none' }

--- The button art of an auto-teams mode.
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
---@field AIBox Group
---@field AIFrame Border
---@field AICombo Combo
---@field FillButton Button
---@field ClearButton Button
---@field TeamCount Combo
---@field DefaultsButton UICustomLobbyArtButton
---@field RandomMapButton UICustomLobbyArtButton
---@field AutoTeamsButton UICustomLobbyArtButton
---@field SeatsButton UICustomLobbyArtButton
---@field PinButton UICustomLobbyArtButton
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
        self:CreateAIBox()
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
        Layouter(self.AIBox):AtLeftIn(self.Host):AtRightIn(self.Host):AtTopIn(self.Host):Height(AIBoxHeight):End()
        Layouter(self.AICombo):AtLeftIn(self.AIBox, 7):AtRightIn(self.AIBox, 7):AtTopIn(self.AIBox, 5):End()
        Layouter(self.FillButton):AtLeftIn(self.AIBox, -4):AtTopIn(self.AIBox, 26):Width(129):Height(30):End()
        Layouter(self.ClearButton):AtLeftIn(self.AIBox, 106):AtTopIn(self.AIBox, 26):Width(129):Height(30):End()
        Layouter(self.TeamCount):AtRightIn(self.AIBox, 7):AtTopIn(self.AIBox, 31):Width(50):End()

        local function place(button, row, column)
            Layouter(button)
                :AtLeftIn(self.Host, ToolMargin + column * ToolStep)
                :AtTopIn(self.Host, AIBoxHeight + 8 + row * RowHeight)
                :End()
        end
        -- three over four, as in the FAF lobby
        place(self.DefaultsButton, 0, 0.5)
        place(self.RandomMapButton, 0, 1.5)
        place(self.AutoTeamsButton, 0, 2.5)
        place(self.SeatsButton, 1, 0)
        place(self.PinButton, 1, 2)
        place(self.BalanceButton, 1, 3)

        local isHost = CustomLobbyLocalModel.GetSingleton().IsHost
        Layouter(self.ObserveButton):AtLeftIn(self, ToolMargin + ToolStep):End()
        self.ObserveButton.Top:Set(function()
            return self.Top() + LayoutHelpers.ScaleNumber(isHost() and AIBoxHeight + 8 + RowHeight or -2)
        end)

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

        self.FillButton = UIUtil.CreateButtonStd(self.AIBox, '/BUTTON/medium/', "<LOC lobui_0462>Fill Slots", 12)
        self.FillButton.OnClick = function()
            local aiType = aiTypes[self.AICombo:GetItem()]
            if aiType then
                CustomLobbyController.RequestFillEmptySlotsWithAI(aiType.Key)
            end
        end
        Tooltip.AddControlTooltipManual(self.FillButton, "<LOC lobui_0462>Fill Slots", "Put the chosen AI on every open, empty seat.")

        self.ClearButton = UIUtil.CreateButtonStd(self.AIBox, '/BUTTON/medium/', "<LOC lobui_0463>Clear Slots", 12)
        self.ClearButton.OnClick = function() CustomLobbyController.RequestRemoveAllAIs() end
        Tooltip.AddControlTooltipManual(self.ClearButton, "<LOC lobui_0463>Clear Slots", "Remove every AI.")

        self.TeamCount = Combo(self.AIBox, Style.Size.Label, 8, false, nil, "UI_Tab_Rollover_01", "UI_Tab_Click_01")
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
            Title = "Default options", Body = "Set every game option back to its default. Everyone is set to not ready.",
            OnClick = function()
                CustomLobbyDialog.Ask("<LOC options_0002>Are you sure you want to reset to default values?",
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
        self.PinButton = Controls.CreateArtButton(self.Host, {
            Art = '/BUTTON/medium/', Icon = PinIcon,
            Title = "Pin seats", Body = "While the seats are pinned, only you can move players between them.",
            OnClick = function()
                CustomLobbyController.RequestSetSlotsPinned(not CustomLobbySessionModel.GetSingleton().SlotsPinned())
            end,
        })
        self.BalanceButton = Controls.CreateArtButton(self.Host, {
            Art = '/BUTTON/autobalance/',
            Title = "<LOC lobui_0444>Autobalance",
            Body = "Preview a balanced split into two teams before you apply it; locked players stay put. Needs auto teams by position.",
            OnClick = function() CustomLobbyBalancePreview.Open() end,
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
            self.AutoTeamsButton:SetArt(AutoTeamArt(optionsLazy().AutoTeams or 'none'))
        end))
        self.PinnedObserver = self.Trash:Add(LazyVarDerive(CustomLobbySessionModel.GetSingleton().SlotsPinned, function(pinnedLazy)
            self.PinButton.Glyph:SetTexture(UIUtil.UIFile(pinnedLazy() and PinnedIcon or PinIcon))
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
            for _, button in { self.DefaultsButton, self.RandomMapButton, self.AutoTeamsButton } do
                button:SetEnabled(canEditLazy())
            end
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
