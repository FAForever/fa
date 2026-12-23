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
-- the middle, and on the right whether the client is connected, and the settings button. (The map's name and the match quality stand over the map: CustomLobbyConfigInterface.)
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
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor

local DefaultTitle = "Custom game"      -- shown until the host renames the game

--- The least room between the title and the emblems.
local TitleGap = 16

---@class UICustomLobbyHeader : Group
---@field Trash TrashBag
---@field Version Text
---@field Title Text
---@field Factions UICustomLobbyFactionBar
---@field ClientDot Bitmap
---@field ClientLabel Text
---@field ClientObserver LazyVar
---@field SettingsButton UICustomLobbyPlateButton
---@field TitleObserver LazyVar
local CustomLobbyHeader = Class(Group) {

    ---@param self UICustomLobbyHeader
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyHeader")
        self.Trash = TrashBag()

        local version, gametype, commit = import("/lua/version.lua").GetVersionData()
        self.Version = UIUtil.CreateText(self, LOC("<LOC lobui_0466>Game version ") .. version, Style.Size.Small, Style.Font.Body)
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
        -- the version stands behind the title, which gives way to it
        self.Title.Width:Set(function()
            local room = self.Factions.Left() - self.Title.Left() - self.Version.Width() - LayoutHelpers.ScaleNumber(2 * TitleGap)
            return math.max(1, math.min(self.Title.TextAdvance(), room))
        end)
        Layouter(self.Version):AnchorToRight(self.Title, 12):AtVerticalCenterIn(self, 2):End()
        Layouter(self.SettingsButton):AtRightIn(self, 12):AtVerticalCenterIn(self):Width(112):Height(Controls.PlateHeight):End()
        Layouter(self.ClientLabel):AnchorToLeft(self.SettingsButton, 14):AtVerticalCenterIn(self):End()
        Layouter(self.ClientDot):AnchorToLeft(self.ClientLabel, 7):AtVerticalCenterIn(self):Width(6):Height(6):End()
    end,

    --- Whether the lobby and the client talk to each other. There is nothing to see without a client that can.
    ---@param self UICustomLobbyHeader
    CreateClientSign = function(self)
        self.ClientDot = UIUtil.CreateBitmapColor(self, Style.Color.Positive)
        self.ClientDot:DisableHitTest()
        self.ClientLabel = UIUtil.CreateText(self, "", Style.Size.Small, Style.Font.Body)
        self.ClientLabel:SetColor(Style.Color.TextMuted)
        Tooltip.AddControlTooltipManual(self.ClientLabel, "<LOC customlobby_0071>Connected to the client",
            "<LOC customlobby_0072>The lobby and your FAF client exchange the theme, your friends and what happens in here.")
        self.ClientObserver = self.Trash:Add(LazyVarDerive(CustomLobbyClientLink.Peer, function(peerLazy)
            local peer = peerLazy()
            self.ClientLabel:SetText(peer and peer.Client or "")
            self.ClientDot:SetAlpha(peer and 1.0 or 0.0)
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
