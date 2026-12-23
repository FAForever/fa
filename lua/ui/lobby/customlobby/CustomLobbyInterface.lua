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

-- Composition root for the custom-games lobby. It builds the area children and lays them out; each
-- child component subscribes to the model itself (see /lua/ui/lobby/TARGET_ARCHITECTURE.md). The
-- only model it reads directly is IsHost (for the action-bar buttons) and SlotCount (to size the
-- slot area); the slot rows + their drag coordination live in CustomLobbySlotsInterface.
--
-- Layout is organised into named *areas* (Group containers), like the dialogs; each panel area carries
-- one `panel` surface. Targeted at the 1024x768 minimum resolution:
--
--   ┌ TitleArea ─ title · settings ──────────────────────────────────────────────┐
--   ├──────────────────────────────────────┬─────────────────────────────────────┤
--   │ SlotsArea (slots — one or two team    │ RightArea (the map preview + facts  │
--   │   columns, top-left, up to 16)        │   line + read-only options summary) │
--   ├──────────────────────────────────────┤                                     │
--   │ BottomLeftArea (Chat / Observers      │                                     │
--   │   — tabs)                             │                                     │
--   ├──────────────────────────────────────┴─────────────────────────────────────┤
--   │ ActionArea (status line; Leave · … · Launch below it) ─ full width          │
--   └────────────────────────────────────────────────────────────────────────────┘
--
-- The LEFT column splits vertically: the slots on top (CustomLobbySlotsInterface — one column, or
-- two team columns for the binary auto-team modes, with the team-rating indicator atop the cards),
-- the chat/observers tabs (CustomLobbyTabs) below. The RIGHT column is the map + options
-- (CustomLobbyConfigInterface — a bound map preview, a name/size/players/version facts line, and the
-- read-only options summary). A full-width action bar at the bottom holds the status line and, under it,
-- the global actions: Leave on the left, the host-only Launch on the right. The title bar holds the
-- game's title and the player's own lobby settings.
--
-- Options/mods are edited from the per-tab config gears in the right column; the action bar's old
-- generic Settings button (and the per-domain change-map / mod-select buttons) are gone.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")
local EscapeHandler = import("/lua/ui/dialogs/eschandler.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local CustomLobbyBackground = import("/lua/ui/lobby/customlobby/customlobbybackground.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local CustomLobbyExtensions = import("/lua/ui/lobby/customlobby/customlobbyextensions.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbySlotsInterface = import("/lua/ui/lobby/customlobby/slots/customlobbyslotsinterface.lua")
local CustomLobbyConfigInterface = import("/lua/ui/lobby/customlobby/config/customlobbyconfiginterface.lua")
local CustomLobbyTabs = import("/lua/ui/lobby/customlobby/customlobbytabs.lua")
local CustomLobbyChatPanel = import("/lua/ui/lobby/customlobby/social/customlobbychatpanel.lua")
local CustomLobbyChatModel = import("/lua/ui/lobby/customlobby/social/customlobbychatmodel.lua")
local CustomLobbyObserversPanel = import("/lua/ui/lobby/customlobby/social/customlobbyobserverspanel.lua")
local CustomLobbyLogsPanel = import("/lua/ui/lobby/customlobby/social/customlobbylogspanel.lua")
local CustomLobbyPresetSelect = import("/lua/ui/lobby/customlobby/presetselect/customlobbypresetselect.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor

-- the icon for the compact Logs tab (the game's "log" button glyph)
local LogsIcon = '/BUTTON/log/_btn_up.dds'

-- the lobby content is designed for the 1024x768 floor; the root fills the frame (full-screen
-- backdrop) but the content is centered and capped to this size, so it never stretches on a
-- larger screen
local LobbyWidth = 1024
local LobbyHeight = 768

local Pad = 8
local PanelInset = Style.Space.Md      -- between a panel's surface and its content
local TitleHeight = 36
local SettingsSize = 28
local SettingsIcon = '/dialogs/config_btn/config_btn_up.dds'
local DefaultTitle = "Custom game"      -- shown until the host renames the game
local TitleColor = Style.Color.TextBright
local TitleHoverColor = Style.Color.Accent
local RightWidth = 360           -- the right column (map preview + options summary); the left fills the rest
local ActionHeight = 68          -- the full-width action bar at the very bottom (status line over the buttons)

---@class UICustomLobbyInterface : Group
---@field Trash TrashBag
---@field Background UICustomLobbyBackground
---@field Content Group
---@field TitleArea Group
---@field Title Text
---@field TitleObserver LazyVar
---@field SettingsButton UICustomLobbyToolButton   # the player's own lobby settings (look, background, chat)
---@field Panels Bitmap[]        # one surface behind each panel area
---@field LeaveButton Button
---@field SlotsArea Group
---@field Slots UICustomLobbySlotsInterface
---@field BottomLeftArea Group
---@field BottomLeftTabs UICustomLobbyTabs
---@field ChatBadge LazyVar        # unread chat lines, for the Chat tab's pill
---@field ObserversBadge LazyVar   # observer count pill for the Observers tab
---@field RightArea Group
---@field Config UICustomLobbyConfigInterface
---@field ActionArea Group
---@field StatusLabel Text
---@field LaunchButton Button
---@field PresetsButton Button   # opens the setup-presets dialog (host loads/saves; a client may save only)
---@field LoadButton Button      # host-only: open the engine's save/load dialog to load a skirmish save
---@field RehostButton Button    # the host restores the last launched game, a client copies this lobby
---@field IsHostObserver LazyVar
---@field HostIDObserver LazyVar
---@field LaunchBlock LazyVar           # the host's launch-block reason, "" when it can launch
---@field LaunchBlockObserver LazyVar
---@field SnowflakesObserver LazyVar  # lobby setting: snowflakes over the window
---@field SnowGeneration number       # bumped per snowflake-count change; only the newest creates flakes
---@field WindowedObserver LazyVar    # lobby setting: windowed lobby
local CustomLobbyInterface = Class(Group) {

    ---@param self UICustomLobbyInterface
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyInterface")
        -- above whatever screen it opens over: the main menu stays alive behind the lobby, and a group of
        -- it covers the whole window, taking every click if it is on top. Set before any child exists,
        -- since children work out their own depth from it.
        self.Depth:Set(GetFrame(0):GetTopmostDepth() + 1)

        self.Trash = TrashBag()

        -- full-window background image (cover-fit, keeps aspect ratio); subscribes to the per-peer
        -- selection itself. A solid backdrop shows through when no image is chosen.
        self.Background = CustomLobbyBackground.Create(self)

        -- everything below lives in a centered, size-capped content group (see __post_init)
        self.Content = Group(self, "CustomLobbyContent")

        --#region areas
        self.TitleArea = Group(self.Content, "TitleArea")
        self.SlotsArea = Group(self.Content, "SlotsArea")
        self.BottomLeftArea = Group(self.Content, "BottomLeftArea")
        self.RightArea = Group(self.Content, "RightArea")
        self.ActionArea = Group(self.Content, "ActionArea")

        -- created before the panels' content, so the content draws on top
        self.Panels = {}
        for index, area in { self.SlotsArea, self.BottomLeftArea, self.RightArea } do
            local surface = Style.Surface(area, 'panel')
            surface:DisableHitTest()
            self.Panels[index] = surface
        end
        --#endregion

        --#region title bar (title + lobby settings)
        -- the game's title (session model; "Custom game" until the host renames it). The host renames
        -- the game by clicking it — legacy lobby-old.lua `ShowTitleDialog`.
        self.Title = UIUtil.CreateText(self.TitleArea, DefaultTitle, Style.Size.Hero, Style.Font.Title)
        self.Title:SetColor(TitleColor)
        self.Title.HandleEvent = function(control, event)
            if not CustomLobbyLocalModel.GetSingleton().IsHost() then
                return false
            end
            if event.Type == 'MouseEnter' then
                control:SetColor(TitleHoverColor)
            elseif event.Type == 'MouseExit' then
                control:SetColor(TitleColor)
            elseif event.Type == 'ButtonPress' and event.Modifiers.Left then
                self:OpenRenameDialog()
                return true
            end
            return false
        end
        Tooltip.AddControlTooltipManual(self.Title, "Game title",
            "The game's name, as the FAF game list shows it. The host can click it to rename the game.")

        self.SettingsButton = Controls.CreateToolButton(self.TitleArea, {
            Texture = SettingsIcon, IconSize = 24,
            Title = "Lobby settings",
            Body = "Background, chat font size and colours, snowflakes and the windowed lobby — your own look, applied at once.",
        })
        self.SettingsButton.OnPress = function()
            import("/lua/ui/lobby/customlobby/settings/customlobbysettingsdialog.lua").Open(GetFrame(0))
        end
        --#endregion

        -- Leave lives in the action bar (bottom-left, beside the status text); created here so it's
        -- always available regardless of host status
        self.LeaveButton = UIUtil.CreateButtonWithDropshadow(self.ActionArea, '/BUTTON/medium/', "Leave")
        self.LeaveButton.OnClick = function(button, modifiers)
            -- leaving disconnects + returns to the menu via the escape handler lobby.lua
            -- registered (one teardown, shared with the Esc key)
            EscapeHandler.HandleEsc(false)
        end

        --#region slots (top-left region — a single column of rows, owns its own drag coordination)
        self.Slots = CustomLobbySlotsInterface.Create(self.SlotsArea)
        --#endregion

        --#region bottom-left: chat / observers tabs
        -- unread chat count (lines since the Chat tab was last viewed; the panel marks the feed seen
        -- while it's open). Empty when nothing is unread or while the Chat tab is active.
        self.ChatBadge = self.Trash:Add(LazyVarCreate())
        self.ChatBadge:Set(function()
            local model = CustomLobbyChatModel.GetSingleton()
            local unread = model.TotalCount() - model.SeenTotal()
            return unread > 0 and tostring(unread) or ""
        end)
        self.ObserversBadge = self.Trash:Add(LazyVarCreate())
        self.ObserversBadge:Set(function()
            return tostring(table.getn(CustomLobbyLaunchModel.GetSingleton().Observers()))
        end)

        self.BottomLeftTabs = CustomLobbyTabs.Create(self.BottomLeftArea, { Tabs = self:SocialTabs() })
        --#endregion

        --#region right column: the map preview + facts line + read-only options summary
        self.Config = CustomLobbyConfigInterface.Create(self.RightArea)
        --#endregion

        --#region action bar (full-width, bottom): status + launch
        self.StatusLabel = UIUtil.CreateText(self.ActionArea, "", Style.Size.Body, Style.Font.Body)
        self.StatusLabel:SetColor(Style.Color.TextSecondary)
        self.StatusLabel:DisableHitTest()

        self.LaunchButton = UIUtil.CreateButtonWithDropshadow(self.ActionArea, '/BUTTON/large/', "Launch")
        self.LaunchButton.OnClick = function(button, modifiers)
            CustomLobbyController.RequestLaunch()
        end

        -- host-only: save / load named setup presets (map, options, mods, restrictions)
        self.PresetsButton = UIUtil.CreateButtonWithDropshadow(self.ActionArea, '/BUTTON/medium/', "Presets")
        self.PresetsButton.OnClick = function(button, modifiers)
            CustomLobbyPresetSelect.Open(GetFrame(0))
        end
        Tooltip.AddControlTooltipManual(self.PresetsButton, "Presets",
            "Save the current setup as a named preset. The host can also load, rename and delete presets; a client can save and manage its own.")

        -- the host restores the last launched game (setup, AIs and seats); a client keeps this lobby as
        -- its last game, to host a copy of it
        self.RehostButton = UIUtil.CreateButtonWithDropshadow(self.ActionArea, '/BUTTON/medium/', "Rehost")
        self.RehostButton.OnClick = function(button, modifiers)
            if CustomLobbyLocalModel.GetSingleton().IsHost() then
                CustomLobbyController.RequestRehost()
            else
                CustomLobbyController.CopyLobby()
            end
        end
        Tooltip.AddControlTooltipManual(self.RehostButton, "Rehost",
            "Restore the last launched game: its map, options, mods, AIs and seats. Returning players get their seats back as they join. A client keeps this lobby with it, to host the same game after leaving.")
        Tooltip.AddControlTooltipManual(self.LaunchButton, "Launch", "Start the game with the current setup (host only). Everyone else must be ready and connected to everyone; the line above the buttons says what is still missing.")

        -- host-only: load a saved skirmish game (the engine's save/load dialog relaunches into it,
        -- as the legacy lobby's single-player Load button did — Story L160)
        self.LoadButton = UIUtil.CreateButtonWithDropshadow(self.ActionArea, '/BUTTON/medium/', "Load")
        self.LoadButton.OnClick = function(button, modifiers)
            -- loading a save relaunches into it, which would drop any connected peer — so, like the
            -- legacy lobby's single-player-only Load button, only offer it when hosting alone
            if self:HasOtherPeers() then
                CustomLobbyDialog.Ask("Loading a saved game is only available when you are hosting alone.", "OK")
                return
            end
            import("/lua/ui/dialogs/saveload.lua").CreateLoadDialog(GetFrame(0))
        end
        Tooltip.AddControlTooltipManual(self.LoadButton, "Load game",
            "Load a saved skirmish game (host only, when alone). The game relaunches into the save.")
        --#endregion

        self.TitleObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbySessionModel.GetSingleton().Title, function(titleLazy)
                local title = titleLazy()
                self.Title:SetText(title ~= "" and title or DefaultTitle)
            end))

        local localModel = CustomLobbyLocalModel.GetSingleton()
        self.HostIDObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyLocalModel.GetSingleton().HostID, function(hostLazy)
                self:OnHostChanged(hostLazy())
            end)
        )
        self.IsHostObserver = self.Trash:Add(
            LazyVarDerive(localModel.IsHost, function(isHostLazy)
                self:OnIsHostChanged(isHostLazy())
            end))

        -- why the host can't launch yet ("" when it can). The function reads only model LazyVars
        -- (seats, readiness, observers, options, connections), so it re-evaluates on its own.
        self.LaunchBlock = self.Trash:Add(LazyVarCreate())
        self.LaunchBlock:Set(function()
            if not localModel.IsHost() then
                return ""
            end
            return CustomLobbyController.LaunchBlockReason() or ""
        end)
        self.LaunchBlockObserver = self.Trash:Add(
            LazyVarDerive(self.LaunchBlock, function(blockLazy)
                self:OnLaunchBlockChanged(blockLazy())
            end))

        -- the player's lobby settings that act on the whole window (Story 152): snowflakes over
        -- the lobby, and the windowed lobby. Both follow the settings dialog live.
        local Settings = import("/lua/ui/lobby/customlobby/customlobbysettings.lua")
        self.SnowflakesObserver = self.Trash:Add(
            LazyVarDerive(Settings.Get('Snowflakes'), function(countLazy)
                local snow = import("/lua/ui/events/snowflake.lua")
                snow.Clear()
                local count = countLazy()
                -- dragging the slider changes the count every step; only the newest change may create
                -- flakes, or each pending step would add its own batch on top
                self.SnowGeneration = (self.SnowGeneration or 0) + 1
                local generation = self.SnowGeneration
                if count > 0 then
                    -- the flakes are scattered over the window's size, so wait until it has one (the
                    -- first run is from __init, before the layout)
                    self.Trash:Add(ForkThread(function()
                        WaitFrames(1)
                        while not IsDestroyed(self) and (self.Right() - self.Left() < 1 or self.Bottom() - self.Top() < 1) do
                            WaitFrames(1)
                        end
                        if not IsDestroyed(self) and generation == self.SnowGeneration then
                            snow.Clear()
                            snow.CreateSnowFlakes(self, count)
                        end
                    end))
                end
            end))
        self.WindowedObserver = self.Trash:Add(
            LazyVarDerive(Settings.Get('WindowedLobby'), function(windowedLazy)
                Settings.ApplyWindowed(windowedLazy())
            end))
    end,

    --- The tabs under the slots: the lobby's own, then those mods added.
    ---@param self UICustomLobbyInterface
    ---@return UICustomLobbyTab[]
    SocialTabs = function(self)
        local tabs = {
            -- a compact, icon-only tab: a live feed of this peer's network traffic (host and
            -- clients each see their own broadcasts / sends / receives)
            { Label = "Logs", Create = CustomLobbyLogsPanel.Create, Icon = LogsIcon, Compact = true },
            { Label = "Chat", Create = CustomLobbyChatPanel.Create, Badge = self.ChatBadge },
            { Label = "Observers", Create = CustomLobbyObserversPanel.Create, Badge = self.ObserversBadge },
        }
        for _, extension in CustomLobbyExtensions.GetSocialTabs() do
            local tab = extension
            table.insert(tabs, {
                Label = tab.Label, Badge = tab.Badge,
                Create = function(parent)
                    return CustomLobbyExtensions.Run(tab.Name, tab.Create, parent)
                        or Group(parent, "CustomLobbyFailedExtensionTab")
                end,
            })
        end
        return tabs
    end,

    ---@param self UICustomLobbyInterface
    ---@param parent Control
    __post_init = function(self, parent)
        Layouter(self):Fill(parent):End()
        -- self.Background lays itself out cover-fit against this root (see CustomLobbyBackground)

        -- centred content, capped at the 1024x768 design size (fills the frame at the minimum
        -- resolution; centred with a backdrop border on anything larger)
        self.Content.Width:Set(function() return math.min(self.Width(), LayoutHelpers.ScaleNumber(LobbyWidth)) end)
        self.Content.Height:Set(function() return math.min(self.Height(), LayoutHelpers.ScaleNumber(LobbyHeight)) end)
        Layouter(self.Content):AtCenterIn(self):End()

        --#region areas
        -- the title and the action bar span the full width, top and bottom
        Layouter(self.TitleArea):AtLeftIn(self.Content, Pad):AtRightIn(self.Content, Pad):AtTopIn(self.Content, Pad):Height(TitleHeight):End()
        Layouter(self.ActionArea)
            :AtLeftIn(self.Content, Pad):AtRightIn(self.Content, Pad):AtBottomIn(self.Content, Pad)
            :Height(ActionHeight)
            :End()

        -- the right column (map + options) is a fixed width filling the height between them
        Layouter(self.RightArea)
            :AtRightIn(self.Content, Pad):Width(RightWidth)
            :AnchorToBottom(self.TitleArea, Pad):AnchorToTop(self.ActionArea, Pad)
            :End()

        -- the left column splits vertically: slots on top, chat/observers below. The slots region
        -- is sized to its visible rows (one column) so chat/observers grows for smaller games; both
        -- stop at the left edge of the right column
        Layouter(self.SlotsArea):AtLeftIn(self.Content, Pad):AnchorToBottom(self.TitleArea, Pad):End()
        self.SlotsArea.Right:Set(function() return self.RightArea.Left() - LayoutHelpers.ScaleNumber(Pad) end)
        self.SlotsArea.Height:Set(function()
            return self.Slots:PreferredHeight() + 2 * LayoutHelpers.ScaleNumber(PanelInset)
        end)

        Layouter(self.BottomLeftArea)
            :AtLeftIn(self.Content, Pad):AnchorToBottom(self.SlotsArea, Pad):AnchorToTop(self.ActionArea, Pad)
            :End()
        self.BottomLeftArea.Right:Set(function() return self.RightArea.Left() - LayoutHelpers.ScaleNumber(Pad) end)
        --#endregion

        --#region title bar (title + lobby settings)
        Layouter(self.Title):AtLeftIn(self.TitleArea, 8):AtVerticalCenterIn(self.TitleArea):End()
        Layouter(self.SettingsButton)
            :AtRightIn(self.TitleArea):AtVerticalCenterIn(self.TitleArea):Width(SettingsSize):Height(SettingsSize)
            :End()
        --#endregion

        for _, surface in self.Panels do
            Layouter(surface):Fill(surface:GetParent()):End()
        end

        --#region slots fill their area (the component stacks the rows + coordinates dragging)
        Layouter(self.Slots)
            :AtLeftIn(self.SlotsArea, PanelInset):AtRightIn(self.SlotsArea, PanelInset)
            :AtTopIn(self.SlotsArea, PanelInset):AtBottomIn(self.SlotsArea, PanelInset)
            :End()
        --#endregion

        --#region bottom-left tabs (chat / observers)
        Layouter(self.BottomLeftTabs):Fill(self.BottomLeftArea):End()
        --#endregion

        --#region right column: map preview + options summary fill the panel
        Layouter(self.Config):Fill(self.RightArea):End()
        --#endregion

        --#region action bar: the status line on top; Leave on the left and launch on the right below it
        Layouter(self.StatusLabel):AtLeftIn(self.ActionArea, Style.Space.Md):AtRightIn(self.ActionArea, Style.Space.Md):AtTopIn(self.ActionArea):End()
        Layouter(self.LeaveButton):AtLeftIn(self.ActionArea):AtBottomIn(self.ActionArea):End()
        self.StatusLabel:SetClipToWidth(true)
        Layouter(self.LaunchButton):AtRightIn(self.ActionArea):AtVerticalCenterIn(self.LeaveButton):End()
        Layouter(self.PresetsButton):AtVerticalCenterIn(self.LaunchButton):End()
        -- a client has no Launch button, so its Presets button takes the right end
        self.PresetsButton.Right:Set(function()
            if CustomLobbyLocalModel.GetSingleton().IsHost() then
                return self.LaunchButton.Left() - LayoutHelpers.ScaleNumber(8)
            end
            return self.ActionArea.Right()
        end)
        Layouter(self.RehostButton):AnchorToLeft(self.PresetsButton, 8):AtVerticalCenterIn(self.LaunchButton):End()
        Layouter(self.LoadButton):AnchorToLeft(self.RehostButton, 8):AtVerticalCenterIn(self.LaunchButton):End()
        --#endregion

        -- size-dependent children build their scrollbars / first render now that they're sized
        -- (three-phase init)
        -- the lobby holds the keyboard whenever neither a dialog nor the chat box does
        CustomLobbyDialog.AddHome(self, CustomLobbyDialog.CatchKeys(self))

        self.BottomLeftTabs:Initialize()
        self.Config:Initialize()
    end,

    --- Says who is in charge, or that we are still connecting to them.
    ---@param self UICustomLobbyInterface
    ---@param hostId UILobbyPeerId
    OnHostChanged = function(self, hostId)
        if CustomLobbyLocalModel.GetSingleton().IsHost() then
            self.StatusLabel:SetText("You are the host.")
        elseif hostId == "-1" then
            self.StatusLabel:SetText("Connecting to the host...")
        else
            self.StatusLabel:SetText("The host controls the game.")
        end
    end,

    --- Tracks host status: updates the status line and shows the host-only Launch button only to the
    --- host. (Options editing lives on the right-column config gears, host-gated there; the
    --- right-column options summary stays read-only-visible to everyone.)
    ---@param self UICustomLobbyInterface
    ---@param isHost boolean
    OnIsHostChanged = function(self, isHost)
        self:OnHostChanged(CustomLobbyLocalModel.GetSingleton().HostID())
        if not isHost then
            self.Title:SetColor(TitleColor)
        end
        -- Presets shows for everyone: a client can Save the host's current setup as a local preset for
        -- when it hosts later (Story L175). Loading a preset is still host-only (gated in the dialog).
        self.PresetsButton:Show()
        self.RehostButton:Show()
        if isHost then
            self.LaunchButton:Show()
            self.LoadButton:Show()
            -- the launch-block line replaces the plain host line once it exists (observer order
            -- between the two isn't guaranteed)
            if self.LaunchBlock then
                self:OnLaunchBlockChanged(self.LaunchBlock())
            end
        else
            self.LaunchButton:Hide()
            self.LoadButton:Hide()
        end
    end,

    --- Opens the host's rename dialog, prefilled with the current title.
    ---@param self UICustomLobbyInterface
    OpenRenameDialog = function(self)
        local current = CustomLobbySessionModel.GetSingleton().Title()
        CustomLobbyDialog.Prompt("Game title", current, function(title)
            CustomLobbyController.RequestSetTitle(title)
        end)
    end,

    --- Whether anyone other than the local (host) peer is in the lobby — a seated human elsewhere or
    --- any observer. Used to keep the single-player-only Load button from dropping connected peers.
    ---@param self UICustomLobbyInterface
    ---@return boolean
    HasOtherPeers = function(self)
        local launch = CustomLobbyLaunchModel.GetSingleton()
        local localId = CustomLobbyLocalModel.GetSingleton().LocalPeerId()
        for slot = 1, CustomLobbyLaunchModel.MaxSlots do
            local player = launch.Players[slot]()
            if player and player.Human and player.OwnerID ~= localId then
                return true
            end
        end
        return table.getn(launch.Observers()) > 0
    end,

    --- Shows the host why the game can't launch yet, in the status line, and disables Launch until
    --- nothing blocks it (Stories 141, 60). A non-host's reason is always empty.
    ---@param self UICustomLobbyInterface
    ---@param reason string     # "" when the game can launch
    OnLaunchBlockChanged = function(self, reason)
        if not CustomLobbyLocalModel.GetSingleton().IsHost() then
            return
        end
        if reason == "" then
            self.StatusLabel:SetText("Ready to launch.")
            self.LaunchButton:Enable()
        else
            self.StatusLabel:SetText("Can't launch: " .. reason .. ".")
            self.LaunchButton:Disable()
        end
    end,

    ---@param self UICustomLobbyInterface
    OnDestroy = function(self)
        self.Trash:Destroy()
        -- the lobby is over (launch or leave): no snow on the next screen, and the window goes back
        -- to the player's display setting
        import("/lua/ui/events/snowflake.lua").Clear()
        import("/lua/ui/lobby/customlobby/customlobbysettings.lua").ApplyWindowed(false)
    end,
}

-------------------------------------------------------------------------------
--#region Singleton

--- A trashbag destroyed on reload.
local ModuleTrash = TrashBag()

---@type UICustomLobbyInterface | false
local Instance = false

--- Returns the interface singleton, creating it on first access.
---@return UICustomLobbyInterface
function GetSingleton()
    if Instance then
        return Instance
    end
    Instance = CustomLobbyInterface(GetFrame(0))
    ModuleTrash:Add(Instance)
    return Instance
end

--- Allocates a fresh interface singleton, replacing any existing one.
---@return UICustomLobbyInterface
function SetupSingleton()
    if Instance then
        Instance:Destroy()
    end
    Instance = CustomLobbyInterface(GetFrame(0))
    ModuleTrash:Add(Instance)
    return Instance
end

--- Destroys the interface singleton, if there is one (the lobby is over: the game launched).
function DestroySingleton()
    if Instance then
        Instance:Destroy()
        Instance = false
    end
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

--- Called by the module manager when this module is reloaded. The rebuild is driven by
--- OnDirty's deferred thread (below), so there's nothing to do here.
---@param newModule any
function __moduleinfo.OnReload(newModule)
end

--- Called by the module manager when this module becomes dirty.
---
--- Two things matter here:
---  * the re-import is DEFERRED a couple of frames — a synchronous `import` re-enters the
---    module manager mid-reload (e.g. when an edit to a `mapselect/` file cascades up to this
---    importer), the reload never finishes, and the torn-down lobby is left as a black frame;
---  * the rebuild is done HERE (in the deferred thread, against the freshly imported module),
---    not in OnReload — OnReload isn't reliably called for a module reloaded *transitively*,
---    which is exactly the cascade case. We only rebuild if a lobby was actually mounted, so
---    editing a lobby file while in the menu doesn't spawn a phantom lobby.
function __moduleinfo.OnDirty()
    local wasMounted = Instance ~= false
    ModuleTrash:Destroy()
    Instance = false
    ForkThread(
        function()
            WaitFrames(2)
            local newModule = import(__moduleinfo.name)
            if wasMounted then
                newModule.SetupSingleton()
            end
        end
    )
end

--#endregion
