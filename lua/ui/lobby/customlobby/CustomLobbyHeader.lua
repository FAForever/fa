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

-- The strip along the top of the lobby, arranged like the FAF lobby's: the game version and the game's
-- title on the left, the faction emblems in the middle, the settings button on the
-- right. (The map's name and the match quality stand over the map: CustomLobbyConfigInterface.)
--
-- The host clicks the title to rename the game and right-clicks it to write the rules, which its tooltip
-- shows. Both are session state, so everyone sees them.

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

--- What the title leaves free on the right, for the emblems.
local TextRight = 626

---@class UICustomLobbyHeader : Group
---@field Trash TrashBag
---@field Version Text
---@field Title Text
---@field Factions UICustomLobbyFactionBar
---@field SettingsButton UICustomLobbyPlateButton
---@field TitleObserver LazyVar
local CustomLobbyHeader = Class(Group) {

    ---@param self UICustomLobbyHeader
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyHeader")
        self.Trash = TrashBag()

        local version, gametype, commit = import("/lua/version.lua").GetVersionData()
        self.Version = UIUtil.CreateText(self, LOC("<LOC lobui_0466>Game version ") .. version, 9, Style.Font.Body, true)
        self.Version:SetColor(Style.Color.TextFaint)
        Tooltip.AddControlTooltipManual(self.Version, "<LOC lobui_0467>Version control", string.format(
            LOC("<LOC lobui_0468>Game version: %s\nGame type: %s\nCommit hash: %s"), version, gametype, string.sub(commit, 1, 8)))

        self:CreateTitle()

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
    end,

    ---@param self UICustomLobbyHeader
    __post_init = function(self)
        Layouter(self.Version):AtTopIn(self, 3):End()
        self.Version.Left:Set(function()
            return math.floor(self.Left() + LayoutHelpers.ScaleNumber(VersionCentre) - self.Version.Width() / 2)
        end)
        Layouter(self.Title):AtLeftIn(self, 8):AtRightIn(self, TextRight):AtTopIn(self, 19):End()
        self.Title:SetClipToWidth(true)
        Layouter(self.Factions):AtLeftIn(self, 400):AtTopIn(self, 11):Width(CustomLobbyFactionBar.Width):Height(CustomLobbyFactionBar.Height):End()
        Layouter(self.SettingsButton):AtRightIn(self, 18):AtTopIn(self, 6):Width(96):Height(Controls.PlateHeight):End()
    end,

    --- The title: it lights up under the host's cursor, and its tooltip has the rules.
    ---@param self UICustomLobbyHeader
    CreateTitle = function(self)
        self.Title = UIUtil.CreateText(self, DefaultTitle, Style.Size.Title, Style.Font.Label, true)
        self.Title:SetColor(Style.Color.TextSecondary)
        self.Title.HandleEvent = function(control, event)
            local isHost = CustomLobbyLocalModel.GetSingleton().IsHost()
            if event.Type == 'MouseEnter' then
                control:SetColor(isHost and Style.Color.White or Style.Color.TextSecondary)
                local rules = CustomLobbySessionModel.GetSingleton().Rules()
                local body = LOC("<LOC lobui_0464>Game Rules") .. ": " .. (rules ~= "" and rules or "-")
                if isHost then
                    body = body .. "\n\nClick to rename the game, right-click to write the rules."
                end
                Tooltip.CreateMouseoverDisplay(control, { text = control:GetText(), body = body }, nil, true)
            elseif event.Type == 'MouseExit' then
                control:SetColor(Style.Color.TextSecondary)
                Tooltip.DestroyMouseoverDisplay()
            elseif event.Type == 'ButtonPress' and isHost then
                Tooltip.DestroyMouseoverDisplay()
                if event.Modifiers.Right then
                    self:OpenRulesDialog()
                else
                    self:OpenRenameDialog()
                end
                return true
            end
            return false
        end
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
