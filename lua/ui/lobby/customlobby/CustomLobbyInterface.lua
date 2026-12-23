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
-- The arrangement is the FAF lobby's, on its 1024x768 frame art (`CustomLobbyFrame`), with a notch in
-- its line for every button that stands there:
--
--   ┌ Header ─ version · title · rules ── factions ───────────── settings ─┐
--   ├──────────────────────────────────────────────────┬───────────────────┤
--   │ SlotsArea (up to 16 rows, or two columns of       │ RightArea          │
--   │   cards for a two-sided team mode)                │   map name, quality│
--   │                                                   │   preview + tools  │
--   ├───────────────────────────┬──────────────────────┤   facts            │
--   │ ChatArea (chat, logs,      │ Tools (host) and     │   options / mods / │
--   │   tabs of mods)            │ observers            │   units            │
--   ├───────────────────────────┴──────────────────────┴───────────────────┤
--   │ status line                                                           │
--   │ exit  rehost  load     Launch / Ready              presets  patchnotes │
--   └──────────────────────────────────────────────────────────────────────┘
--
-- Every area is a component of its own; this one only places them and owns the bottom row.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")
local EscapeHandler = import("/lua/ui/dialogs/eschandler.lua")

local Group = import("/lua/maui/group.lua").Group
local CustomLobbyHeader = import("/lua/ui/lobby/customlobby/customlobbyheader.lua")
local CustomLobbyOwnSeat = import("/lua/ui/lobby/customlobby/customlobbyownseat.lua")
local CustomLobbyTools = import("/lua/ui/lobby/customlobby/customlobbytools.lua")
local CustomLobbyBackground = import("/lua/ui/lobby/customlobby/customlobbybackground.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local CustomLobbyFrame = import("/lua/ui/lobby/customlobby/customlobbyframe.lua")
local CustomLobbyExtensions = import("/lua/ui/lobby/customlobby/customlobbyextensions.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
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

local Skins = import("/lua/skins/skins.lua").skins
local Layouter = LayoutHelpers.ReusedLayoutFor

-- the icon for the compact Logs tab (the game's "log" button glyph)
local LogsIcon = '/BUTTON/log/_btn_up.dds'

-- the lobby is designed for the 1024x768 floor: the root fills the window, the content is centred and
-- keeps this size
local LobbyWidth = 1024
local LobbyHeight = 768

-- where the areas lie on the 1024x768 frame art (left, top, width, height)
local HeaderHeight = 70
local SlotsRect = { 6, 70, 754, 374 }
local ChatRect = { 11, 459, 423, 230 }
local SideRect = { 457, 459, 298, 230 }
local RightRect = { 771, 44, 240, 660 }
local StatusTop = 703
local LaunchTop = 700
local SideGap = 14               -- between the tools and the observers under them

-- the bottom row: the centres of its buttons, each in a notch of the frame. TO ADD A BUTTON: give it
-- a centre here and a notch in `BottomNotches`.
local BottomButtonTop = 727
local BottomButtonWidth = 84
local LeaveX, RehostX, LoadX, PresetsX, PatchnotesX = 60, 178, 296, 846, 964

local TopNotches = {
    { Centre = 112, Width = 96 },     -- the game's version
    { Centre = 512, Width = 262 },    -- the factions
    { Centre = 958, Width = 96 },     -- the settings
}
local BottomNotches = {
    { Centre = LeaveX, Width = BottomButtonWidth },
    { Centre = RehostX, Width = BottomButtonWidth },
    { Centre = LoadX, Width = BottomButtonWidth },
    { Centre = 512, Width = 262 },
    { Centre = PresetsX, Width = BottomButtonWidth },
    { Centre = PatchnotesX, Width = BottomButtonWidth },
}

---@class UICustomLobbyInterface : Group
---@field Trash TrashBag
---@field Background UICustomLobbyBackground
---@field Content Group
---@field Frame UICustomLobbyFrame
---@field Header UICustomLobbyHeader
---@field SlotsArea Group
---@field Slots UICustomLobbySlotsInterface
---@field ChatArea Group
---@field ChatFrame Border
---@field ChatTabs UICustomLobbyTabs
---@field ChatBadge LazyVar        # unread chat lines, for the Chat tab's pill
---@field Tools UICustomLobbyTools
---@field Observers UICustomLobbyObserversPanel
---@field ObserversFrame Border
---@field RightArea Group
---@field Config UICustomLobbyConfigInterface
---@field SkinKey LazyVar
---@field SkinObserver LazyVar      # the skin follows our faction
---@field StatusLabel Text
---@field LaunchButton Button
---@field ReadyButton Button     # in the launch button's place for everyone but the host
---@field OwnReady LazyVar<'ready' | 'unready' | 'unseated'>
---@field OwnReadyObserver LazyVar
---@field LeaveButton UICustomLobbyPlateButton
---@field RehostButton UICustomLobbyPlateButton       # the host restores the last launched game, a client copies this lobby
---@field LoadButton UICustomLobbyPlateButton         # host only: load a skirmish save
---@field PresetsButton UICustomLobbyPlateButton      # the setup presets (host loads and saves; a client saves only)
---@field PatchnotesButton UICustomLobbyPlateButton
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

        -- the frame art under everything
        self.Frame = CustomLobbyFrame.Create(self.Content, self, TopNotches, BottomNotches)

        self.Header = CustomLobbyHeader.Create(self.Content)
        self.SlotsArea = Group(self.Content, "SlotsArea")
        self.ChatArea = Group(self.Content, "ChatArea")
        self.RightArea = Group(self.Content, "RightArea")

        -- the skin of the frames and buttons follows our faction, as the background does
        self.SkinKey = self.Trash:Add(LazyVarCreate('random'))
        self.SkinKey:Set(function() return CustomLobbyOwnSeat.FactionKey() end)
        self.SkinObserver = self.Trash:Add(LazyVarDerive(self.SkinKey, function(keyLazy)
            local key = keyLazy()
            if UIUtil.GetCurrentSkinName() ~= key and Skins[key] then
                UIUtil.SetCurrentSkin(key)
            end
        end))

        -- leaving disconnects and returns to the menu via the escape handler lobby.lua registered (one
        -- teardown, shared with the Esc key)
        self.LeaveButton = Controls.CreatePlateButton(self.Content, {
            Label = "<LOC tooltipui0285>Exit", Title = "<LOC tooltipui0285>Exit", Body = "Leave the lobby.",
            OnClick = function() EscapeHandler.HandleEsc(false) end,
        })

        self.Slots = CustomLobbySlotsInterface.Create(self.SlotsArea)

        --#region chat, tools and observers
        -- unread chat count (lines since the Chat tab was last viewed; the panel marks the feed seen
        -- while it's open). Empty when nothing is unread or while the Chat tab is active.
        self.ChatBadge = self.Trash:Add(LazyVarCreate())
        self.ChatBadge:Set(function()
            local model = CustomLobbyChatModel.GetSingleton()
            local unread = model.TotalCount() - model.SeenTotal()
            return unread > 0 and tostring(unread) or ""
        end)
        self.ChatTabs = CustomLobbyTabs.Create(self.ChatArea, { Tabs = self:SocialTabs() })
        self.ChatFrame = Style.Frame(self.ChatArea)

        self.Tools = CustomLobbyTools.Create(self.Content)
        self.Observers = CustomLobbyObserversPanel.Create(self.Content)
        self.ObserversFrame = Style.Frame(self.Observers)
        --#endregion

        --#region right column: the map preview + facts line + read-only options summary
        self.Config = CustomLobbyConfigInterface.Create(self.RightArea)
        --#endregion

        --#region bottom row: status + launch
        self.StatusLabel = UIUtil.CreateText(self.Content, "", Style.Size.Small, Style.Font.Label, true)
        self.StatusLabel:SetColor(Style.Color.TextSecondary)
        self.StatusLabel:DisableHitTest()

        self.LaunchButton = UIUtil.CreateButtonWithDropshadow(self.Content, '/BUTTON/large/', "<LOC tooltipui0173>Launch Game")
        self.LaunchButton.OnClick = function(button, modifiers)
            CustomLobbyController.RequestLaunch()
        end

        -- everyone else gets ready where the host launches
        self.ReadyButton = UIUtil.CreateButtonWithDropshadow(self.Content, '/BUTTON/large/', "<LOC lobui_0218>Ready")
        self.ReadyButton.OnClick = function()
            CustomLobbyController.RequestSetReady(self.OwnReady() ~= 'ready')
        end
        Tooltip.AddControlTooltipManual(self.ReadyButton, "<LOC lobui_0218>Ready",
            "Tell the host that you are ready to start. Your seat is locked until you take it back.")
        Tooltip.AddControlTooltipManual(self.LaunchButton, "Launch", "Start the game with the current setup (host only). Everyone else must be ready and connected to everyone; the line above the button says what is still missing.")
        self:CreateBottomButtons()
        --#endregion

        local localModel = CustomLobbyLocalModel.GetSingleton()
        self.OwnReady = self.Trash:Add(LazyVarCreate('unseated'))
        self.OwnReady:Set(function()
            local slot, player = CustomLobbyOwnSeat.Get()
            if not (slot and player) then
                return 'unseated'
            end
            return player.Ready and 'ready' or 'unready'
        end)
        self.OwnReadyObserver = self.Trash:Add(LazyVarDerive(self.OwnReady, function(readyLazy)
            local ready = readyLazy()
            self.ReadyButton.label:SetText(ready == 'ready' and LOC("<LOC customlobby_0045>Not ready") or LOC("<LOC lobui_0218>Ready"))
            if ready == 'unseated' then
                self.ReadyButton:Disable()
            else
                self.ReadyButton:Enable()
            end
        end))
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

    --- The buttons of the bottom row, but for the exit.
    ---@param self UICustomLobbyInterface
    CreateBottomButtons = function(self)
        -- the host restores the last launched game (setup, AIs and seats); a client keeps this lobby as
        -- its last game, to host a copy of it
        self.RehostButton = Controls.CreatePlateButton(self.Content, {
            Label = "<LOC tooltipui0696>Rehost", Title = "<LOC tooltipui0696>Rehost",
            Body = "Restore the last launched game: its map, options, mods, AIs and seats. Returning players get their seats back as they join. A client keeps this lobby with it, to host the same game after leaving.",
            OnClick = function()
                if CustomLobbyLocalModel.GetSingleton().IsHost() then
                    CustomLobbyController.RequestRehost()
                else
                    CustomLobbyController.CopyLobby()
                end
            end,
        })
        -- loading a save relaunches into it, which would drop any connected peer
        self.LoadButton = Controls.CreatePlateButton(self.Content, {
            Label = "<LOC lobui_0176>Load", Title = "<LOC lobui_0176>Load",
            Body = "Load a saved skirmish game (host only, when alone). The game relaunches into the save.",
            OnClick = function()
                if self:HasOtherPeers() then
                    CustomLobbyDialog.Ask("Loading a saved game is only available when you are hosting alone.", "OK")
                    return
                end
                import("/lua/ui/dialogs/saveload.lua").CreateLoadDialog(GetFrame(0))
            end,
        })
        -- a client can save the host's setup for when it hosts itself; the dialog keeps loading to the host
        self.PresetsButton = Controls.CreatePlateButton(self.Content, {
            Label = "<LOC customlobby_0040>Presets", Title = "<LOC lobui_0424>Presets",
            Body = "Save the current setup as a named preset. The host can also load, rename and delete presets; a client can save and manage its own.",
            OnClick = function() CustomLobbyPresetSelect.Open(GetFrame(0)) end,
        })
        self.PatchnotesButton = Controls.CreatePlateButton(self.Content, {
            Label = "<LOC tooltipui2000>Patchnotes", Title = "<LOC tooltipui2000>Patchnotes", Body = "What the last game versions changed.",
            OnClick = function() import("/lua/ui/lobby/changelog/changelogdialog.lua").CreateChangelogDialog(GetFrame(0)) end,
        })
    end,

    --- The tabs of the chat panel: the lobby's own, then those mods added.
    ---@param self UICustomLobbyInterface
    ---@return UICustomLobbyTab[]
    SocialTabs = function(self)
        local tabs = {
            -- a compact, icon-only tab: a live feed of this peer's network traffic (host and
            -- clients each see their own broadcasts / sends / receives)
            { Label = "Logs", Create = CustomLobbyLogsPanel.Create, Icon = LogsIcon, Compact = true },
            { Label = "Chat", Create = CustomLobbyChatPanel.Create, Badge = self.ChatBadge },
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

        Layouter(self.Frame):AtCenterIn(self):End()

        --- Places a control on the frame art.
        local function place(control, rect)
            Layouter(control)
                :AtLeftIn(self.Content, rect[1]):AtTopIn(self.Content, rect[2]):Width(rect[3]):Height(rect[4])
                :End()
        end
        Layouter(self.Header):AtLeftIn(self.Content):AtRightIn(self.Content):AtTopIn(self.Content):Height(HeaderHeight):End()
        place(self.SlotsArea, SlotsRect)
        place(self.ChatArea, ChatRect)
        place(self.RightArea, RightRect)
        Layouter(self.Slots):Fill(self.SlotsArea):End()
        Layouter(self.ChatTabs):Fill(self.ChatArea):End()
        Layouter(self.Config):Fill(self.RightArea):End()

        -- the host has the tools over the observers; the others have the observers only, with the one tool
        -- they get in the corner of that panel
        local isHost = CustomLobbyLocalModel.GetSingleton().IsHost
        place(self.Tools, SideRect)
        self.Tools.Height:Set(function()
            return LayoutHelpers.ScaleNumber(isHost() and CustomLobbyTools.HostHeight or CustomLobbyTools.GuestHeight)
        end)
        self.Tools.Top:Set(function()
            local top = self.Content.Top() + LayoutHelpers.ScaleNumber(SideRect[2])
            return isHost() and top or top + LayoutHelpers.ScaleNumber(SideRect[4]) - self.Tools.Height()
        end)
        place(self.Observers, SideRect)
        self.Observers.Top:Set(function()
            return isHost() and self.Tools.Bottom() + LayoutHelpers.ScaleNumber(SideGap) or self.Tools.Bottom() - LayoutHelpers.ScaleNumber(SideRect[4])
        end)
        LayoutHelpers.DepthOverParent(self.Tools, self.Content, 30)
        self.Observers.Height:Set(function()
            return self.Content.Top() + LayoutHelpers.ScaleNumber(SideRect[2] + SideRect[4]) - self.Observers.Top()
        end)

        Layouter(self.StatusLabel):AtHorizontalCenterIn(self.Content):AtTopIn(self.Content, StatusTop):End()
        for x, button in {
            [LeaveX] = self.LeaveButton, [RehostX] = self.RehostButton, [LoadX] = self.LoadButton,
            [PresetsX] = self.PresetsButton, [PatchnotesX] = self.PatchnotesButton,
        } do
            place(button, { x - BottomButtonWidth / 2, BottomButtonTop, BottomButtonWidth, Controls.PlateHeight })
        end
        for _, button in { self.LaunchButton, self.ReadyButton } do
            Layouter(button):AtHorizontalCenterIn(self.Content):AtTopIn(self.Content, LaunchTop):End()
        end

        -- size-dependent children build their scrollbars / first render now that they're sized
        -- (three-phase init)
        -- the lobby holds the keyboard whenever neither a dialog nor the chat box does
        CustomLobbyDialog.AddHome(self, CustomLobbyDialog.CatchKeys(self))

        self.ChatTabs:Initialize()
        self.Observers:Initialize()
        self.Config:Initialize()
    end,

    --- Says who is in charge, or that we are still connecting to them.
    ---@param self UICustomLobbyInterface
    ---@param hostId UILobbyPeerId
    OnHostChanged = function(self, hostId)
        if CustomLobbyLocalModel.GetSingleton().IsHost() then
            self.StatusLabel:SetText(LOC("<LOC customlobby_0047>You are the host."))
        elseif hostId == "-1" then
            self.StatusLabel:SetText("Connecting to the host...")
        else
            self.StatusLabel:SetText(LOC("<LOC customlobby_0048>The host controls the game."))
        end
    end,

    --- Tracks host status: updates the status line and shows the host-only Launch button only to the
    --- host. (Options editing lives on the right-column config gears, host-gated there; the
    --- right-column options summary stays read-only-visible to everyone.)
    ---@param self UICustomLobbyInterface
    ---@param isHost boolean
    OnIsHostChanged = function(self, isHost)
        self:OnHostChanged(CustomLobbyLocalModel.GetSingleton().HostID())
        self.LoadButton:SetEnabled(isHost)
        if isHost then
            self.LaunchButton:Show()
            self.ReadyButton:Hide()
            -- the launch-block line replaces the plain host line once it exists (observer order
            -- between the two isn't guaranteed)
            if self.LaunchBlock then
                self:OnLaunchBlockChanged(self.LaunchBlock())
            end
        else
            self.LaunchButton:Hide()
            self.ReadyButton:Show()
        end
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
            self.StatusLabel:SetText(LOC("<LOC customlobby_0049>Ready to launch."))
            self.LaunchButton:Enable()
        else
            self.StatusLabel:SetText(LOC("<LOC customlobby_0050>Can't launch: ") .. reason .. ".")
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
