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
-- The arrangement is the FAF lobby's, in the FAF client's style: a window of its own with a bar at the top and the
-- bottom, and between them the areas as cards that share whatever room the window has:
--
--   ┌ Header ─ title · version ────── factions ───────── client · settings ─┐
--   │ ┌ SlotsArea (up to 16 rows) ──────────────────┐ ┌ RightArea ─────────┐ │
--   │ │                                             │ │ map name, quality  │ │
--   │ │                                             │ │ preview, facts     │ │
--   │ └─────────────────────────────────────────────┘ └────────────────────┘ │
--   │ ┌ ChatArea ───────────────┐ Tools (host)        ┌ options ───────────┐ │
--   │ │ chat, tabs of mods      │ ┌ observers ──────┐ │                    │ │
--   │ └─────────────────────────┘ └─────────────────┘ └────────────────────┘ │
--   │                                                 [Options] [Presets]    │
--   ├────────────────────────────────────────────────────────────────────────┤
--   │                              status line                               │
--   │ exit  rehost or load       Launch / Ready                   patchnotes │
--   └────────────────────────────────────────────────────────────────────────┘
--
-- Every area is a component of its own; this one only places them and owns the bottom row.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local EscapeHandler = import("/lua/ui/dialogs/eschandler.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local CustomLobbyHeader = import("/lua/ui/lobby/customlobby/customlobbyheader.lua")
local CustomLobbyOwnSeat = import("/lua/ui/lobby/customlobby/customlobbyownseat.lua")
local CustomLobbyTools = import("/lua/ui/lobby/customlobby/customlobbytools.lua")
local CustomLobbyBackground = import("/lua/ui/lobby/customlobby/customlobbybackground.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local CustomLobbyBox = import("/lua/ui/lobby/customlobby/customlobbybox.lua")
local CustomLobbyView = import("/lua/ui/lobby/customlobby/customlobbyview.lua")
local CustomLobbyTheme = import("/lua/ui/lobby/customlobby/customlobbytheme.lua")
local CustomLobbyClientFeatures = import("/lua/ui/lobby/customlobby/client/customlobbyclientfeatures.lua")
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

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor


-- the lobby's window fills the screen up to a size, and is centred on a larger one, by the view
local CompactWidth, CompactHeight = 1024, 768
local FilledWidth, FilledHeight = 1440, 900        -- dynamic: up to here it fills the screen,
local LobbyWidth, LobbyHeight = 1760, 1160         -- from there on it leaves a margin, up to this
local ScreenShare = 0.96

-- unscaled. An area lies 8 inside the card that `Style.Frame` puts behind it, so between two areas are 16 more
-- than between their cards.
local HeaderHeight, FooterHeight = 52, 84
local Margin = 20                -- from the window's edge to an area
local Gap = 26                   -- between two areas
local SideWidth = 298            -- the tools and the observers
local SideGap = 24               -- between the tools and the observers under them

-- the shares of the areas that grow with the window, and the least they need
local RightShare, RightMin, RightMax = 0.24, 256, 460
local LowerShare, LowerMin = 0.36, 250
local LowerLeast = 200           -- of the lower row, where all seats don't fit over it otherwise

local StatusTop, LaunchTop = 7, 27     -- in the bottom bar
local LaunchWidth, LaunchHeight = 260, 48
local ButtonWidth = 116

local LoadAheadDelay = 3         -- in seconds, until the lobby stands and has heard which mods are on

--- Whether the interface is only going to make room for a new one.
local Rebuilding = false

---@class UICustomLobbyInterface : Group
---@field Trash TrashBag
---@field Background UICustomLobbyBackground
---@field Content Group
---@field Window UICustomLobbyBox      # what everything lies on
---@field Bars Bitmap[]               # the lines under the header and over the bottom row
---@field Header UICustomLobbyHeader
---@field SlotsArea Group
---@field Slots UICustomLobbySlotsInterface
---@field ChatArea Group
---@field SlotsFrame UICustomLobbyBox
---@field ChatFrame UICustomLobbyBox
---@field ChatTabs UICustomLobbyTabs
---@field ChatBadge LazyVar        # unread chat lines, for the Chat tab's pill
---@field Tools UICustomLobbyTools
---@field Observers UICustomLobbyObserversPanel
---@field ObserversFrame UICustomLobbyBox
---@field TransparencyObserver LazyVar
---@field RightArea Group
---@field Config UICustomLobbyConfigInterface
---@field StatusLabel Text
---@field LaunchButton UICustomLobbyPlateButton
---@field ReadyButton UICustomLobbyPlateButton     # in the launch button's place for everyone but a host who is ready
---@field OwnReady LazyVar<'ready' | 'unready' | 'watching' | 'unseated'>    # 'watching': and could take a seat
---@field OwnReadyObserver LazyVar
---@field LeaveButton UICustomLobbyPlateButton
---@field RehostButton UICustomLobbyPlateButton       # online only: the host restores the last launched game, a client copies this lobby
---@field LoadButton UICustomLobbyPlateButton         # offline only, in the rehost button's place: load a skirmish save
---@field SinglePlayerObserver LazyVar
---@field PatchnotesButton UICustomLobbyPlateButton
---@field IsHostObserver LazyVar
---@field HostIDObserver LazyVar
---@field LaunchBlock LazyVar           # the host's launch-block reason, "" when it can launch
---@field LaunchBlockObserver LazyVar
---@field SnowflakesObserver LazyVar  # lobby setting: snowflakes over the window
---@field SnowGeneration number       # bumped per snowflake-count change; only the newest creates flakes
---@field ScaleObserver LazyVar
---@field WindowedObserver LazyVar    # lobby setting: windowed lobby
local CustomLobbyInterface = Class(Group) {

    --- Reads the units while the player looks at the lobby, so that their dialog opens at once.
    ---@param self UICustomLobbyInterface
    LoadAhead = function(self)
        self.Trash:Add(ForkThread(function()
            WaitSeconds(LoadAheadDelay)
            local mods = import("/lua/mods.lua").GetGameMods(CustomLobbyLaunchModel.GetSingleton().GameMods())
            import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitcatalog.lua").EnsureLoaded(mods, true)
        end))
    end,

    ---@param self UICustomLobbyInterface
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyInterface")
        -- above whatever screen it opens over: the main menu stays alive behind the lobby, and a group of
        -- it covers the whole window, taking every click if it is on top. Set before any child exists,
        -- since children work out their own depth from it.
        self.Depth:Set(GetFrame(0):GetTopmostDepth() + 1)

        self.Trash = TrashBag()

        -- before anything is built, so all of it starts in the right look
        CustomLobbyView.Enter()
        CustomLobbyTheme.Enter()
        CustomLobbyClientFeatures.Setup(self.Trash)
        self:LoadAhead()

        -- full-window background image behind the window (cover-fit, keeps aspect ratio); subscribes to the per-peer
        -- selection itself. A solid backdrop shows through when no image is chosen.
        self.Background = CustomLobbyBackground.Create(self)

        -- everything below lives in a centered, size-capped content group (see __post_init)
        self.Content = Group(self, "CustomLobbyContent")

        self.Window = CustomLobbyBox.Create(self.Content, 'window')
        self.Bars = { Style.Divider(self.Content), Style.Divider(self.Content) }

        self.Header = CustomLobbyHeader.Create(self.Content)
        self.SlotsArea = Group(self.Content, "SlotsArea")
        self.ChatArea = Group(self.Content, "ChatArea")
        self.RightArea = Group(self.Content, "RightArea")

        -- leaving disconnects and returns to the menu via the escape handler lobby.lua registered (one
        -- teardown, shared with the Esc key)
        self.LeaveButton = Controls.CreatePlateButton(self.Content, {
            Sign = 'logout', Label = "<LOC tooltipui0285>Exit", Title = "<LOC tooltipui0285>Exit", Body = "Leave the lobby.",
            OnClick = function() EscapeHandler.HandleEsc(false) end,
        })

        self.Slots = CustomLobbySlotsInterface.Create(self.SlotsArea)
        self.SlotsFrame = Style.Frame(self.SlotsArea)

        --#region chat, tools and observers
        -- unread chat count (lines since the Chat tab was last viewed; the panel marks the feed seen
        -- while it's open). Empty when nothing is unread or while the Chat tab is active.
        self.ChatBadge = self.Trash:Add(LazyVarCreate())
        self.ChatBadge:Set(function()
            local model = CustomLobbyChatModel.GetSingleton()
            local unread = model.TotalCount() - model.SeenTotal()
            return unread > 0 and tostring(unread) or ""
        end)
        -- the chat alone needs no title; with tabs of UI mods beside it there is something to choose
        local socialTabs = self:SocialTabs()
        self.ChatTabs = CustomLobbyTabs.Create(self.ChatArea, { Tabs = socialTabs, NoStrip = table.getn(socialTabs) == 1 })
        self.ChatFrame = Style.Frame(self.ChatArea)

        self.Tools = CustomLobbyTools.Create(self.Content)
        self.Observers = CustomLobbyObserversPanel.Create(self.Content)
        self.ObserversFrame = Style.Frame(self.Observers)
        --#endregion

        --#region right column: the map, the read-only options and the buttons for the setup
        self.Config = CustomLobbyConfigInterface.Create(self.RightArea)
        --#endregion

        --#region bottom row: status + launch
        self.StatusLabel = UIUtil.CreateText(self.Content, "", Style.Size.Small, Style.Font.Label)
        self.StatusLabel:SetColor(Style.Color.TextSecondary)
        self.StatusLabel:DisableHitTest()

        self.LaunchButton = Controls.CreatePlateButton(self.Content, {
            Primary = true, Large = true, Sign = 'play', Label = "<LOC tooltipui0173>Launch Game", Title = "Launch",
            Body = "Start the game with the current setup (host only). Everyone must be ready and connected to everyone; the line above the button says what is still missing.",
            OnClick = function() CustomLobbyController.RequestLaunch() end,
        })
        -- everyone gets ready here, and then the host launches
        self.ReadyButton = Controls.CreatePlateButton(self.Content, {
            Primary = true, Large = true, Label = "<LOC lobui_0218>Ready", Title = "<LOC lobui_0218>Ready",
            Body = "Tell the host that you are ready to start. Your seat is locked until you take it back.",
            OnClick = function()
                if self.OwnReady() == 'watching' then
                    CustomLobbyController.RequestJoinSeat()
                else
                    CustomLobbyController.RequestSetReady(self.OwnReady() ~= 'ready')
                end
            end,
        })
        self:CreateBottomButtons()
        --#endregion

        local localModel = CustomLobbyLocalModel.GetSingleton()
        self.OwnReady = self.Trash:Add(LazyVarCreate('unseated'))
        self.OwnReady:Set(function()
            local slot, player = CustomLobbyOwnSeat.Get()
            if not (slot and player) then
                return CustomLobbyController.CanJoinSeat() and 'watching' or 'unseated'
            end
            return player.Ready and 'ready' or 'unready'
        end)
        self.OwnReadyObserver = self.Trash:Add(LazyVarDerive(self.OwnReady, function(readyLazy)
            local ready = readyLazy()
            self.ReadyButton:SetLabel(ready == 'ready' and "<LOC customlobby_0045>Not ready"
                or ready == 'watching' and "<LOC customlobby_0117>Take a seat" or "<LOC lobui_0218>Ready")
            self.ReadyButton:SetLook(ready == 'ready' and 'ghost' or 'primary')      -- taking it back is no way forward
            self.ReadyButton:SetEnabled(ready ~= 'unseated')
            self:PlaceMainButton()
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

        self.SinglePlayerObserver = self.Trash:Add(
            LazyVarDerive(localModel.SinglePlayer, function(singlePlayerLazy)
                self:OnSinglePlayerChanged(singlePlayerLazy())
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
        -- how much of the background shows through the window and the cards on it
        self.TransparencyObserver = self.Trash:Add(
            LazyVarDerive(import("/lua/ui/lobby/customlobby/customlobbysettings.lua").Get('Transparency'), function(transparencyLazy)
                local alpha = 1 - transparencyLazy() / 100
                for _, box in { self.Window, self.SlotsFrame, self.ChatFrame, self.ObserversFrame,
                    self.Tools.AIFrame, self.Config.MapFrame, self.Config.OptionsFrame } do
                    box:SetGroundAlpha(alpha)
                end
            end))
        -- another size of the game's window may ask for another scale
        local factor = CustomLobbyView.GetFactor()
        self.ScaleObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyView.GetFactorVar(), function(factorLazy)
                if factorLazy() ~= factor then
                    factor = factorLazy()
                    ForkThread(function()
                        WaitFrames(2)
                        if not IsDestroyed(self) then
                            Rebuild()
                        end
                    end)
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
            Sign = 'refresh', Label = "<LOC tooltipui0696>Rehost", Title = "<LOC tooltipui0696>Rehost",
            Body = "Restore the last launched game: its map, options, mods, AIs and seats. Returning players get their seats back as they join. A client keeps this lobby with it, to host the same game after leaving.",
            OnClick = function()
                if CustomLobbyLocalModel.GetSingleton().IsHost() then
                    CustomLobbyController.RequestRehost()
                else
                    CustomLobbyController.CopyLobby()
                end
            end,
        })
        -- loading a save relaunches into it, which only an offline game can do
        self.LoadButton = Controls.CreatePlateButton(self.Content, {
            Sign = 'folder', Label = "<LOC lobui_0176>Load", Title = "<LOC lobui_0176>Load",
            Body = "Load a saved skirmish game. The game relaunches into the save.",
            OnClick = function() import("/lua/ui/dialogs/saveload.lua").CreateLoadDialog(GetFrame(0)) end,
        })
        self.PatchnotesButton = Controls.CreatePlateButton(self.Content, {
            Sign = 'changelog', Label = "<LOC tooltipui2000>Patchnotes", Title = "<LOC tooltipui2000>Patchnotes", Body = "What the last game versions changed.",
            OnClick = function() import("/lua/ui/lobby/customlobby/customlobbypatchnotes.lua").Open(GetFrame(0)) end,
        })
    end,

    --- The tabs of the chat panel: the lobby's own, then those mods added.
    ---@param self UICustomLobbyInterface
    ---@return UICustomLobbyTab[]
    SocialTabs = function(self)
        local tabs = {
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

        local scaled = LayoutHelpers.ScaleNumber
        --- The part of the screen's width or height that the window takes.
        local function room(size, compact, filled, most)
            if CustomLobbyView.IsCompact() then
                return math.min(size, scaled(compact))
            end
            return math.min(size, scaled(most), math.max(scaled(filled), math.floor(size * ScreenShare)))
        end
        self.Content.Width:Set(function() return room(self.Width(), CompactWidth, FilledWidth, LobbyWidth) end)
        self.Content.Height:Set(function() return room(self.Height(), CompactHeight, FilledHeight, LobbyHeight) end)
        Layouter(self.Content):AtCenterIn(self):End()
        Layouter(self.Window):Fill(self.Content):End()
        -- under the cards, which lie between their area and the content
        self.Window.Depth:Set(function() return self.Content.Depth() end)
        Layouter(self.Bars[1]):AtLeftIn(self.Content):AtRightIn(self.Content):AtTopIn(self.Content, HeaderHeight):Height(1):End()
        Layouter(self.Bars[2]):AtLeftIn(self.Content):AtRightIn(self.Content):AtBottomIn(self.Content, FooterHeight):Height(1):End()

        self:LayoutAreas()
        self:LayoutBottomRow()

        -- size-dependent children build their scrollbars / first render now that they're sized
        -- (three-phase init)
        -- the lobby holds the keyboard whenever neither a dialog nor the chat box does
        CustomLobbyDialog.AddHome(self, CustomLobbyDialog.CatchKeys(self))

        self.ChatTabs:Initialize()
        self.Observers:Initialize()
        self.Config:Initialize()
    end,

    --- The areas between the two bars. The right column and the lower row get a share of the window, the players'
    --- table the rest, but no more than all its seats need: what is over goes to the lower row.
    ---@param self UICustomLobbyInterface
    LayoutAreas = function(self)
        local scaled = LayoutHelpers.ScaleNumber
        local content = self.Content
        Layouter(self.Header):AtLeftIn(content):AtRightIn(content):AtTopIn(content):Height(HeaderHeight):End()

        Layouter(self.RightArea):AtRightIn(content, Margin):AtTopIn(content, HeaderHeight + Margin):AtBottomIn(content, FooterHeight + Margin - 8):End()
        self.RightArea.Left:Set(function()
            local width = math.max(scaled(RightMin), math.min(scaled(RightMax), math.floor(content.Width() * RightShare)))
            return self.RightArea.Right() - width
        end)
        Layouter(self.Config):Fill(self.RightArea):End()

        -- the row of the chat, whose height follows from the window's
        Layouter(self.ChatArea):AtLeftIn(content, Margin):AtBottomIn(content, FooterHeight + Margin):End()
        self.ChatArea.Height:Set(function()
            local room = content.Height() - scaled(HeaderHeight + FooterHeight + 2 * Margin + Gap)
            local lower = math.max(scaled(LowerMin), math.floor(room * LowerShare))
            -- in a low window the seats come first, or they would run into the chat
            return math.max(scaled(LowerLeast), room - CustomLobbySlotsInterface.UsedHeight(room - lower))
        end)
        self.ChatArea.Top:Set(function() return self.ChatArea.Bottom() - self.ChatArea.Height() end)
        self.ChatArea.Right:Set(function() return self.Tools.Left() - scaled(Gap) end)
        Layouter(self.ChatTabs):Fill(self.ChatArea):End()

        Layouter(self.SlotsArea):AtLeftIn(content, Margin):AtTopIn(content, HeaderHeight + Margin)
            :AnchorToTop(self.ChatArea, Gap):AnchorToLeft(self.RightArea, Gap):End()
        Layouter(self.Slots):Fill(self.SlotsArea):End()

        -- the tools stand over the observers, and the host has more of them
        local isHost = CustomLobbyLocalModel.GetSingleton().IsHost
        Layouter(self.Tools):AnchorToLeft(self.RightArea, Gap):Width(SideWidth):End()
        self.Tools.Top:Set(function() return self.ChatArea.Top() end)
        self.Tools.Height:Set(function()
            return scaled(isHost() and CustomLobbyTools.HostHeight or CustomLobbyTools.GuestHeight)
        end)
        Layouter(self.Observers):AnchorToLeft(self.RightArea, Gap):Width(SideWidth):AnchorToBottom(self.Tools, SideGap):End()
        self.Observers.Bottom:Set(function() return self.ChatArea.Bottom() end)
    end,

    ---@param self UICustomLobbyInterface
    LayoutBottomRow = function(self)
        --- Centres a button in the height of the big one.
        local function inRow(button)
            return Layouter(button):AtBottomIn(self.Content, FooterHeight - LaunchTop - (LaunchHeight + Controls.PlateHeight) / 2)
                :Width(ButtonWidth):Height(Controls.PlateHeight)
        end
        inRow(self.LeaveButton):AtLeftIn(self.Content, Margin - 8):End()
        inRow(self.RehostButton):AnchorToRight(self.LeaveButton, 8):End()
        inRow(self.PatchnotesButton):AtRightIn(self.Content, Margin - 8):End()
        Layouter(self.LoadButton):Fill(self.RehostButton):End()

        Layouter(self.StatusLabel):AtHorizontalCenterIn(self.Content):AtBottomIn(self.Content, FooterHeight - StatusTop - 16):End()
        for _, button in { self.LaunchButton, self.ReadyButton } do
            Layouter(button):AtHorizontalCenterIn(self.Content):AtBottomIn(self.Content, FooterHeight - LaunchTop - LaunchHeight)
                :Width(LaunchWidth):Height(LaunchHeight):End()
        end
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
        self:PlaceMainButton()
        if isHost then
            -- the launch-block line replaces the plain host line once it exists (observer order
            -- between the two isn't guaranteed)
            if self.LaunchBlock then
                self:OnLaunchBlockChanged(self.LaunchBlock())
            end
        end
    end,

    --- Shows either the launch or the ready button: the host gets ready like everyone else, and launches after that.
    --- An offline game needs nobody to be ready.
    ---@param self UICustomLobbyInterface
    PlaceMainButton = function(self)
        local localModel = CustomLobbyLocalModel.GetSingleton()
        if localModel.IsHost() and (localModel.SinglePlayer() or self.OwnReady() ~= 'unready') then
            self.LaunchButton:Show()
            self.ReadyButton:Hide()
        else
            self.LaunchButton:Hide()
            self.ReadyButton:Show()
        end
    end,

    --- An offline game can load a save, an online one can be rehosted.
    ---@param self UICustomLobbyInterface
    ---@param singlePlayer boolean
    OnSinglePlayerChanged = function(self, singlePlayer)
        self:PlaceMainButton()
        if singlePlayer then
            self.RehostButton:Hide()
            self.LoadButton:Show()
        else
            self.LoadButton:Hide()
            self.RehostButton:Show()
        end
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
            self.LaunchButton:SetEnabled(true)
        else
            self.StatusLabel:SetText(LOC("<LOC customlobby_0050>Can't launch: ") .. reason .. ".")
            self.LaunchButton:SetEnabled(false)
        end
    end,

    ---@param self UICustomLobbyInterface
    OnDestroy = function(self)
        self.Trash:Destroy()
        if Rebuilding then
            return
        end
        CustomLobbyTheme.Leave()
        CustomLobbyView.Leave()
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

--- Builds the interface anew over the same lobby, after its look has changed.
function Rebuild()
    if Instance then
        Rebuilding = true
        SetupSingleton()
        Rebuilding = false
    end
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
