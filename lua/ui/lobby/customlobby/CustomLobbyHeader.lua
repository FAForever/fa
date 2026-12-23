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

-- The strip along the top of the lobby, arranged like the FAF lobby's: the game version, the game's
-- title and the host's rules on the left, the faction emblems in the middle, the settings button on the
-- right. (The map's name and the match quality stand over the map: CustomLobbyConfigInterface.)
--
-- The host clicks the title to rename the game and the rules line to set the rules; both are session
-- state, so everyone sees them.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local CustomLobbyFactionBar = import("/lua/ui/lobby/customlobby/customlobbyfactionbar.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor

local DefaultTitle = "Custom game"      -- shown until the host renames the game

--- The middle of the frame's notch for the version.
local VersionCentre = 110

--- What the title and the rules leave free on the right, for the emblems.
local TextRight = 626

---@class UICustomLobbyHeader : Group
---@field Trash TrashBag
---@field Version Text
---@field Title Text
---@field Rules Text
---@field RulesColor Color
---@field Factions UICustomLobbyFactionBar
---@field SettingsButton UICustomLobbyPlateButton
---@field TitleObserver LazyVar
---@field RulesObserver LazyVar
---@field IsHostObserver LazyVar
local CustomLobbyHeader = Class(Group) {

    ---@param self UICustomLobbyHeader
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyHeader")
        self.Trash = TrashBag()
        self.RulesColor = Style.Color.TextSecondary

        local version, gametype, commit = import("/lua/version.lua").GetVersionData()
        self.Version = UIUtil.CreateText(self, LOC("<LOC lobui_0466>Game version ") .. version, 9, Style.Font.Body, true)
        self.Version:SetColor(Style.Color.TextFaint)
        Tooltip.AddControlTooltipManual(self.Version, "<LOC lobui_0467>Version control", string.format(
            LOC("<LOC lobui_0468>Game version: %s\nGame type: %s\nCommit hash: %s"), version, gametype, string.sub(commit, 1, 8)))

        self.Title = self:CreateHostLine(DefaultTitle, Style.Size.Title, function() self:OpenRenameDialog() end)
        Tooltip.AddControlTooltipManual(self.Title, "Game title",
            "The game's name, as the FAF game list shows it. The host can click it to rename the game.")

        self.Rules = self:CreateHostLine("", Style.Size.Tiny, function() self:OpenRulesDialog() end)
        Tooltip.AddControlTooltipManual(self.Rules, "<LOC lobui_0464>Game Rules",
            "What the host expects of the players. The host can click it to write the rules.")

        self.Factions = CustomLobbyFactionBar.Create(self)

        self.SettingsButton = Controls.CreatePlateButton(self, {
            Label = "<LOC tooltipui0705>Settings", Title = "<LOC tooltipui0705>Settings", Body = "Your own lobby settings.",
            OnClick = function()
                import("/lua/ui/lobby/customlobby/settings/customlobbysettingsdialog.lua").Open(GetFrame(0))
            end,
        })

        local session = CustomLobbySessionModel.GetSingleton()
        self.TitleObserver = self.Trash:Add(LazyVarDerive(session.Title, function(titleLazy)
            local title = titleLazy()
            self.Title:SetText(title ~= "" and title or DefaultTitle)
        end))
        self.RulesObserver = self.Trash:Add(LazyVarDerive(session.Rules, function(rulesLazy)
            self:RenderRules(rulesLazy())
        end))
        self.IsHostObserver = self.Trash:Add(LazyVarDerive(CustomLobbyLocalModel.GetSingleton().IsHost, function(isHostLazy)
            isHostLazy()
            self.Title:SetColor(Style.Color.TextSecondary)
            self:RenderRules(session.Rules())
        end))
    end,

    ---@param self UICustomLobbyHeader
    __post_init = function(self)
        Layouter(self.Version):AtTopIn(self, 3):End()
        self.Version.Left:Set(function()
            return math.floor(self.Left() + LayoutHelpers.ScaleNumber(VersionCentre) - self.Version.Width() / 2)
        end)
        Layouter(self.Title):AtLeftIn(self, 8):AtRightIn(self, TextRight):AtTopIn(self, 19):End()
        self.Title:SetClipToWidth(true)
        Layouter(self.Rules):AtLeftIn(self, 8):AtRightIn(self, TextRight):AtTopIn(self, 45):End()
        self.Rules:SetClipToWidth(true)
        Layouter(self.Factions):AtLeftIn(self, 400):AtTopIn(self, 16):Width(CustomLobbyFactionBar.Width):Height(CustomLobbyFactionBar.Height):End()
        Layouter(self.SettingsButton):AtRightIn(self, 18):AtTopIn(self, 6):Width(96):Height(Controls.PlateHeight):End()
    end,

    --- A line of text the host can click; it lights up under the host's cursor.
    ---@param self UICustomLobbyHeader
    ---@param text string
    ---@param size number
    ---@param onClick fun()
    ---@return Text
    CreateHostLine = function(self, text, size, onClick)
        local line = UIUtil.CreateText(self, text, size, Style.Font.Label, true)
        line:SetColor(Style.Color.TextSecondary)
        line.HandleEvent = function(control, event)
            if not CustomLobbyLocalModel.GetSingleton().IsHost() then
                return false
            end
            if event.Type == 'MouseEnter' then
                control:SetColor(Style.Color.White)
            elseif event.Type == 'MouseExit' then
                control:SetColor(control == self.Rules and self.RulesColor or Style.Color.TextSecondary)
            elseif event.Type == 'ButtonPress' and event.Modifiers.Left then
                onClick()
                return true
            end
            return false
        end
        return line
    end,

    --- Shows the rules, or that there are none (in yellow for the host, who may add some).
    ---@param self UICustomLobbyHeader
    ---@param rules string
    RenderRules = function(self, rules)
        local isHost = CustomLobbyLocalModel.GetSingleton().IsHost()
        self.RulesColor = Style.Color.TextSecondary
        if rules == "" then
            rules = isHost and LOC("<LOC lobui_0420>No rules: Click to add rules") or LOC("<LOC lobui_0421>No rules")
            self.RulesColor = isHost and Style.Color.NameHost or Style.Color.TextMuted
        end
        self.Rules:SetText(rules)
        self.Rules:SetColor(self.RulesColor)
    end,

    ---@param self UICustomLobbyHeader
    OpenRenameDialog = function(self)
        CustomLobbyDialog.Prompt("Game title", CustomLobbySessionModel.GetSingleton().Title(), function(title)
            CustomLobbyController.RequestSetTitle(title)
        end)
    end,

    ---@param self UICustomLobbyHeader
    OpenRulesDialog = function(self)
        CustomLobbyDialog.Prompt("<LOC lobui_0464>Game Rules", CustomLobbySessionModel.GetSingleton().Rules(), function(rules)
            CustomLobbyController.RequestSetRules(rules)
        end)
    end,

    ---@param self UICustomLobbyHeader
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

---@param parent Control
---@return UICustomLobbyHeader
Create = function(parent)
    return CustomLobbyHeader(parent)
end
