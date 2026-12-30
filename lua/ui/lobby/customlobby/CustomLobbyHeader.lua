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

-- The strip along the top of the lobby: the game's title and the game version on the left, the faction emblems in
-- the middle, and on the right the game version, a dot while the client is connected, and the settings
-- button. (The map's name and the match quality stand over the map: CustomLobbyConfigInterface.)
--
-- The host clicks the title to rename the game and right-clicks it to write the rules, which its tooltip
-- shows. Both are session state, so everyone sees them.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local CustomLobbyClientLink = import("/lua/ui/lobby/customlobby/client/customlobbyclientlink.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyQuestion = import("/lua/ui/lobby/customlobby/customlobbyquestion.lua")
local CustomLobbyFactionBar = import("/lua/ui/lobby/customlobby/customlobbyfactionbar.lua")
local CustomLobbyConnectionsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyconnectionsderivedmodel.lua")
local CustomLobbyPingPill = import("/lua/ui/lobby/customlobby/customlobbypingpill.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor

local DefaultTitle = "Custom game"      -- shown until the host renames the game

--- The least room between the title and the emblems.
local TitleGap = 16

local SettingsWidth, ConnectionsWidth = 100, 122

---@class UICustomLobbyHeader : Group
---@field Trash TrashBag
---@field Version Text
---@field Title Text
---@field Factions UICustomLobbyFactionBar
---@field ClientDot Bitmap
---@field ClientHit Bitmap
---@field ClientObserver LazyVar
---@field SettingsButton UICustomLobbyPlateButton
---@field ConnectionsButton UICustomLobbyPlateButton    # not in an offline game
---@field ConnectionsDot Bitmap       # in the colour of the worst connection
---@field ConnectionsObserver LazyVar
---@field SinglePlayerObserver LazyVar
---@field TitleObserver LazyVar
local CustomLobbyHeader = Class(Group) {

    ---@param self UICustomLobbyHeader
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyHeader")
        self.Trash = TrashBag()

        local version, gametype, commit = import("/lua/version.lua").GetVersionData()
        self.Version = UIUtil.CreateText(self, LOC("<LOC lobui_0466>Game version ") .. version, Style.Size.Small, Style.Font.Body)
        self.Version:SetColor(Style.Color.TextMuted)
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

        self:CreateConnections()
        self:CreateClientSign()

        local session = CustomLobbySessionModel.GetSingleton()
        self.TitleObserver = self.Trash:Add(LazyVarDerive(session.Title, function(titleLazy)
            local title = titleLazy()
            self.Title:SetText(title ~= "" and title or DefaultTitle)
        end))
    end,

    ---@param self UICustomLobbyHeader
    __post_init = function(self)
        Layouter(self.Factions):AtHorizontalCenterIn(self):AtVerticalCenterIn(self):Width(CustomLobbyFactionBar.Width):Height(CustomLobbyFactionBar.Height):End()
        Layouter(self.Title):AtLeftIn(self, 16):AtVerticalCenterIn(self):End()
        self.Title:SetClipToWidth(true)
        self.Title.Width:Set(function()
            local room = self.Factions.Left() - self.Title.Left() - LayoutHelpers.ScaleNumber(TitleGap)
            return math.max(1, math.min(self.Title.TextAdvance(), room))
        end)
        Layouter(self.SettingsButton):AtRightIn(self, 12):AtVerticalCenterIn(self):Width(SettingsWidth):Height(Controls.PlateHeight):End()
        Layouter(self.ConnectionsButton):AnchorToLeft(self.SettingsButton, 6):AtVerticalCenterIn(self):Width(ConnectionsWidth):Height(Controls.PlateHeight):End()
        Layouter(self.ConnectionsButton.Label):AtHorizontalCenterIn(self.ConnectionsButton, 7):End()
        Layouter(self.ConnectionsDot):AnchorToLeft(self.ConnectionsButton.Label, 6):AtVerticalCenterIn(self.ConnectionsButton):Width(6):Height(6)
            :Over(self.ConnectionsButton, 3):End()
        local singlePlayer = CustomLobbyLocalModel.GetSingleton().SinglePlayer
        Layouter(self.Version):AtVerticalCenterIn(self):End()
        self.Version.Right:Set(function()
            local button = singlePlayer() and self.SettingsButton or self.ConnectionsButton
            return button.Left() - LayoutHelpers.ScaleNumber(12)
        end)
        self.Version.Left:Set(function() return self.Version.Right() - self.Version.Width() end)
        Layouter(self.ClientDot):AnchorToLeft(self.Version, 7):AtVerticalCenterIn(self):Width(6):Height(6):End()
        Layouter(self.ClientHit):AtCenterIn(self.ClientDot):Width(18):Height(18):Over(self.ClientDot, 1):End()
    end,

    --- The button that shows how everyone is connected. Its dot says at once whether something is wrong.
    ---@param self UICustomLobbyHeader
    CreateConnections = function(self)
        self.ConnectionsButton = Controls.CreatePlateButton(self, {
            Label = "<LOC customlobby_0087>Connections", Title = "<LOC customlobby_0087>Connections",
            Body = "<LOC customlobby_0097>Shows how each player is connected to each other.",
            OnClick = function()
                import("/lua/ui/lobby/customlobby/customlobbyconnectionsdialog.lua").Open(GetFrame(0))
            end,
        })
        self.ConnectionsDot = UIUtil.CreateBitmapColor(self.ConnectionsButton, Style.Color.Positive)
        self.ConnectionsDot:DisableHitTest()
        self.ConnectionsObserver = self.Trash:Add(LazyVarDerive(CustomLobbyConnectionsDerivedModel.GetConnectionsVar(), function(connectionsLazy)
            self.ConnectionsDot:SetSolidColor(CustomLobbyPingPill.Colors[connectionsLazy().State])
        end))
        self.SinglePlayerObserver = self.Trash:Add(LazyVarDerive(CustomLobbyLocalModel.GetSingleton().SinglePlayer, function(singlePlayerLazy)
            self.ConnectionsButton:SetHidden(singlePlayerLazy())
        end))
    end,

    --- Whether the lobby and the client talk to each other. There is nothing to see without a client that can.
    ---@param self UICustomLobbyHeader
    CreateClientSign = function(self)
        self.ClientDot = UIUtil.CreateBitmapColor(self, Style.Color.Positive)
        self.ClientDot:DisableHitTest()
        self.ClientHit = UIUtil.CreateBitmapColor(self, Style.Color.Transparent)
        Tooltip.AddControlTooltipManual(self.ClientHit, "<LOC customlobby_0071>Connected to the client",
            "<LOC customlobby_0072>The lobby and your FAF client exchange the theme, your friends and what happens in here.")
        self.ClientObserver = self.Trash:Add(LazyVarDerive(CustomLobbyClientLink.Peer, function(peerLazy)
            local connected = peerLazy() and true or false
            self.ClientDot:SetAlpha(connected and 1.0 or 0.0)
            if connected then
                self.ClientHit:EnableHitTest()
            else
                self.ClientHit:DisableHitTest()
            end
        end))
    end,

    --- The title: it lights up under the host's cursor, and its tooltip has the rules.
    ---@param self UICustomLobbyHeader
    CreateTitle = function(self)
        self.Title = UIUtil.CreateText(self, DefaultTitle, Style.Size.Title, Style.Font.Title)
        self.Title:SetColor(Style.Color.TextBright)
        self.Title.HandleEvent = function(control, event)
            local isHost = CustomLobbyLocalModel.GetSingleton().IsHost()
            if event.Type == 'MouseEnter' then
                control:SetColor(isHost and Style.Color.TextSecondary or Style.Color.TextBright)
                local rules = CustomLobbySessionModel.GetSingleton().Rules()
                local body = LOC("<LOC lobui_0464>Game Rules") .. ": " .. (rules ~= "" and rules or "-")
                if isHost then
                    body = body .. "\n\nClick to rename the game, right-click to write the rules."
                end
                Tooltip.CreateMouseoverDisplay(control, { text = control:GetText(), body = body }, nil, true)
            elseif event.Type == 'MouseExit' then
                control:SetColor(Style.Color.TextBright)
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
        CustomLobbyQuestion.Prompt("Game title", CustomLobbySessionModel.GetSingleton().Title(), function(title)
            CustomLobbyController.RequestSetTitle(title)
        end)
    end,

    ---@param self UICustomLobbyHeader
    OpenRulesDialog = function(self)
        CustomLobbyQuestion.Prompt("<LOC lobui_0464>Game Rules", CustomLobbySessionModel.GetSingleton().Rules(), function(rules)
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
