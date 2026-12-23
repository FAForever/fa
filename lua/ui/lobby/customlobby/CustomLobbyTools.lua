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

-- The host's tools for the seats, the upper part of the panel between the chat and the options: three rows
-- of three cells, one for the AIs, one for the teams and one for the empty seats.
--
-- What belongs to the map or the options stands with them, in the right column.
--
-- Every button calls a controller intent; the panel holds no state of its own.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Combo = import("/lua/ui/controls/combo.lua").Combo
local CustomLobbyAITypes = import("/lua/ui/lobby/customlobby/customlobbyaitypes.lua")
local CustomLobbyBalancePreview = import("/lua/ui/lobby/customlobby/customlobbybalancepreview.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyRules = import("/lua/ui/lobby/customlobby/customlobbyrules.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local CustomLobbySlotsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyslotsderivedmodel.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor

local Columns = 3

--- The unscaled height: the title and three rows.
Height = Controls.TitleHeight + 3 * (Controls.CellHeight + Controls.CellGap)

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
---@field TitleBar UICustomLobbyTitleBar
---@field AICell Bitmap
---@field AICombo Combo
---@field FillButton UICustomLobbyCell
---@field ClearButton UICustomLobbyCell
---@field TeamCell Bitmap
---@field TeamLabel Text
---@field TeamCount Combo
---@field AutoTeamsButton UICustomLobbyCell
---@field SpawnMexButton UICustomLobbyCell
---@field SeatsButton UICustomLobbyCell
---@field PinButton UICustomLobbyCell
---@field BalanceButton UICustomLobbyCell
---@field AutoTeamsObserver LazyVar
---@field PinnedObserver LazyVar
---@field BalanceObserver LazyVar
---@field CanEdit LazyVar
---@field CanEditObserver LazyVar
local CustomLobbyTools = Class(Group) {

    ---@param self UICustomLobbyTools
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyTools")
        self.Trash = TrashBag()
        self.TitleBar = Controls.CreateTitleBar(self, "<LOC customlobby_0043>Seats")
        self:CreatePickers()
        self:CreateButtons()
    end,

    ---@param self UICustomLobbyTools
    __post_init = function(self)
        Layouter(self.TitleBar):AtLeftIn(self):AtRightIn(self):AtTopIn(self):Height(Controls.TitleHeight):End()
        Controls.LayoutCells(self, {
            self.AICell, self.FillButton, self.ClearButton,
            self.TeamCell, self.AutoTeamsButton, self.BalanceButton,
            self.PinButton, self.SeatsButton, self.SpawnMexButton,
        }, Columns, Controls.TitleHeight + Controls.CellGap)

        Layouter(self.AICombo):AtLeftIn(self.AICell, 1):AtRightIn(self.AICell, 1):AtVerticalCenterIn(self.AICell):End()
        Layouter(self.TeamLabel):AtLeftIn(self.TeamCell, 8):AtVerticalCenterIn(self.TeamCell):End()
        Layouter(self.TeamCount):AtRightIn(self.TeamCell, 1):AtVerticalCenterIn(self.TeamCell):Width(40):End()

        self:Observe()
    end,

    --- The first cells of the rows for AIs and teams: which AI, and how many teams. With the two buttons
    --- for the AIs, which need the choice.
    ---@param self UICustomLobbyTools
    CreatePickers = function(self)
        self.AICell = Bitmap(self)
        self.TeamCell = Bitmap(self)
        for _, cell in { self.AICell, self.TeamCell } do
            cell:SetSolidColor(Style.Color.SurfaceSunken)
            cell:DisableHitTest()
        end

        local aiTypes = CustomLobbyAITypes.GetAITypes()
        local names = {}
        for index, aiType in ipairs(aiTypes) do
            names[index] = aiType.Name
        end
        self.AICombo = Combo(self, Style.Size.Small, 12, false, nil, "UI_Tab_Rollover_01", "UI_Tab_Click_01")
        if not table.empty(names) then
            self.AICombo:AddItems(names, 1)
        end
        Tooltip.AddControlTooltipManual(self.AICombo, "<LOC lobui_0461>Choose AI for autofilling",
            "The AI that Fill Slots seats. To seat a single AI, use the menu of an empty seat.")

        self.FillButton = Controls.CreateCell(self, {
            Label = "<LOC customlobby_0008>Fill with AI",
            Title = "<LOC customlobby_0008>Fill with AI", Body = "Put the chosen AI on every open, empty seat.",
            OnClick = function()
                local aiType = aiTypes[self.AICombo:GetItem()]
                if aiType then
                    CustomLobbyController.RequestFillEmptySlotsWithAI(aiType.Key)
                end
            end,
        })
        self.ClearButton = Controls.CreateCell(self, {
            Label = "<LOC customlobby_0009>Remove AIs",
            Title = "<LOC customlobby_0009>Remove AIs", Body = "Remove every AI.",
            OnClick = function() CustomLobbyController.RequestRemoveAllAIs() end,
        })

        self.TeamLabel = UIUtil.CreateText(self, "<LOC customlobby_0020>Teams", Style.Size.Small, Style.Font.Body)
        self.TeamLabel:SetColor(Style.Color.TextSecondary)
        self.TeamLabel:DisableHitTest()
        self.TeamCount = Combo(self, Style.Size.Small, 8, false, nil, "UI_Tab_Rollover_01", "UI_Tab_Click_01")
        self.TeamCount:AddItems(TeamCounts, 1)
        self.TeamCount.OnClick = function(_, index)
            CustomLobbyController.RequestSplitIntoTeams(index - 1)
        end
        Tooltip.AddControlTooltipManual(self.TeamCount, "<LOC tooltipui0710>Teams Count", "<LOC tooltipui0711>On how many teams share players?")
    end,

    ---@param self UICustomLobbyTools
    CreateButtons = function(self)
        self.AutoTeamsButton = Controls.CreateCell(self, {
            Label = AutoTeamLabels.none,
            Title = "<LOC lobui_0609>Auto Teams",
            Body = "How the start positions form teams. Click to step through top against bottom, left against right, odd against even, manual and off.",
            OnClick = function()
                local options = table.copy(CustomLobbyLaunchModel.GetSingleton().GameOptions())
                options.AutoTeams = NextAutoTeam(options.AutoTeams or 'none')
                CustomLobbyController.RequestSetGameOptions(options)
            end,
        })
        self.BalanceButton = Controls.CreateCell(self, {
            Label = "<LOC customlobby_0016>Balance",
            Title = "<LOC lobui_0444>Autobalance",
            Body = "Preview a balanced split into two teams before you apply it; locked players stay put. Needs auto teams by position.",
            OnClick = function() CustomLobbyBalancePreview.Open() end,
        })
        self.SpawnMexButton = Controls.CreateCell(self, {
            Label = "<LOC customlobby_0021>Mass seats",
            Title = "<LOC customlobby_0021>Mass seats",
            Body = "Close the empty seats and let them spawn mass, on an adaptive map.",
            OnClick = function() CustomLobbyController.RequestSpawnMexOnEmptySlots() end,
        })
        self.PinButton = Controls.CreateCell(self, {
            Label = "<LOC customlobby_0017>Pin seats",
            Title = "<LOC customlobby_0017>Pin seats", Body = "While the seats are pinned, only you can move players between them.",
            Toggle = true,
            OnClick = function(_, pinned) CustomLobbyController.RequestSetSlotsPinned(pinned) end,
        })
        self.SeatsButton = Controls.CreateCell(self, {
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

        self.AutoTeamsObserver = self.Trash:Add(LazyVarDerive(launch.GameOptions, function(optionsLazy)
            local mode = optionsLazy().AutoTeams or 'none'
            self.AutoTeamsButton:SetLabel(AutoTeamLabels[mode] or AutoTeamLabels.none)
            self.AutoTeamsButton:SetActive(mode ~= 'none')
        end))
        self.PinnedObserver = self.Trash:Add(LazyVarDerive(CustomLobbySessionModel.GetSingleton().SlotsPinned, function(pinnedLazy)
            self.PinButton:SetActive(pinnedLazy())
        end))
        -- a balance needs two sides that the start positions decide
        self.BalanceObserver = self.Trash:Add(LazyVarDerive(CustomLobbySlotsDerivedModel.GetTeamsVar(), function(teamsLazy)
            local teams = teamsLazy()
            self.BalanceButton:SetEnabled(teams.Mode and teams.Resolved and CustomLobbyRules.IsPositionalMode(teams.Mode))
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
