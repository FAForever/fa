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
-- The arrangement is the FAF lobby's, on its 1024x768 frame art (`Frame`, continued to the window's
-- edges by `FrameLeft` / `FrameRight`):
--
--   ┌──── version ──────────── factions ──────────────── Settings ─┐
--   │ title, rules                                                  │
--   │ ┌ slots ────────────────────────────────┐ ┌ map ───────────┐ │
--   │ │ up to 16 rows, or two columns of cards │ │ preview, tools │ │
--   │ └────────────────────────────────────────┘ └────────────────┘ │
--   │ ┌ chat ───────────────┐ ┌ seats, observers ┐ ┌ options ────┐ │
--   │ └─────────────────────┘ └──────────────────┘ └─────────────┘ │
--   └──── Exit ─────────────── Launch / Ready ───────── Patchnotes ─┘
--
-- Two rules hold it together:
--   * The metal buttons sit in the notches of the frame art, one in each, and there are no others: Settings
--     at the top; Exit, Launch and Patchnotes at the bottom.
--   * Everything else is in one of the five panels, on two shared rows. A panel is built the same way each
--     time: title or tabs, content, cells at the foot (`Controls.CreateTitleBar`, `CreateCell`). A button
--     belongs into the panel whose content it changes.
--
-- Every area is a component of its own; this one only places them and owns the bottom row.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")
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
local CustomLobbyExtensions = import("/lua/ui/lobby/customlobby/customlobbyextensions.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbySlotsInterface = import("/lua/ui/lobby/customlobby/slots/customlobbyslotsinterface.lua")
local CustomLobbyConfigInterface = import("/lua/ui/lobby/customlobby/config/customlobbyconfiginterface.lua")
local CustomLobbyTabs = import("/lua/ui/lobby/customlobby/customlobbytabs.lua")
local CustomLobbyChatPanel = import("/lua/ui/lobby/customlobby/social/customlobbychatpanel.lua")
local CustomLobbyChatModel = import("/lua/ui/lobby/customlobby/social/customlobbychatmodel.lua")
local CustomLobbyObserversPanel = import("/lua/ui/lobby/customlobby/social/customlobbyobserverspanel.lua")
local CustomLobbyLogsPanel = import("/lua/ui/lobby/customlobby/social/customlobbylogspanel.lua")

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
local TopRow, TopRowHeight = 70, CustomLobbyConfigInterface.MapHeight
local BottomRow = TopRow + TopRowHeight + CustomLobbyConfigInterface.PanelGap
local BottomRowHeight = 237
local SlotsRect = { 11, TopRow, 715, TopRowHeight }
local ChatRect = { 11, BottomRow, 423, BottomRowHeight }
local SideRect = { 449, BottomRow, 277, BottomRowHeight }
local RightRect = { 742, TopRow, CustomLobbyConfigInterface.Width, BottomRow + BottomRowHeight - TopRow }

-- the bottom row: the buttons in the notches of the frame art, by their centres
local LeaveX, PatchnotesX = 110, 914
local ButtonsTop = 724
local LaunchTop = 700
local StatusTop = 703

---@class UICustomLobbyInterface : Group
---@field Trash TrashBag
---@field Background UICustomLobbyBackground
---@field Content Group
---@field Frame Bitmap                         # the metal frame art, centred
---@field FrameLeft Bitmap                     # its continuation on a wide window
---@field FrameRight Bitmap
---@field Header UICustomLobbyHeader
---@field SlotsArea Group
---@field Slots UICustomLobbySlotsInterface
---@field ChatArea Group
---@field ChatTabs UICustomLobbyTabs
---@field ChatBadge LazyVar        # unread chat lines, for the Chat tab's pill
---@field Tools UICustomLobbyTools
---@field Observers UICustomLobbyObserversPanel
---@field SideArea Group
---@field SlotsHeading UICustomLobbyTitleBar
---@field RightArea Group
---@field Config UICustomLobbyConfigInterface
---@field SkinKey LazyVar
---@field SkinObserver LazyVar      # the skin follows our faction
---@field StatusLabel Text
---@field LaunchButton Button
---@field ReadyButton Button     # in the launch button's place for everyone but the host
---@field OwnReady LazyVar<'ready' | 'unready' | 'unseated'>
---@field OwnReadyObserver LazyVar
---@field PatchnotesButton Button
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
        self.Frame = Bitmap(self.Content, UIUtil.SkinnableFile('/scx_menu/lan-game-lobby/lobby.dds'))
        self.FrameLeft = Bitmap(self.Content, UIUtil.SkinnableFile('/scx_menu/lan-game-lobby/wide.dds'))
        self.FrameRight = Bitmap(self.Content, UIUtil.SkinnableFile('/scx_menu/lan-game-lobby/wide.dds'))
        for _, art in { self.Frame, self.FrameLeft, self.FrameRight } do
            art:DisableHitTest()
        end

        self.Header = CustomLobbyHeader.Create(self.Content)
        self.SlotsArea = Style.Panel(self.Content, "SlotsArea")
        -- behind the headings, like the title of the other panels
        self.SlotsHeading = Controls.CreateTitleBar(self.SlotsArea, "")
        self.ChatArea = Style.Panel(self.Content, "ChatArea")
        self.SideArea = Style.Panel(self.Content, "SideArea")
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
        self.LeaveButton = Controls.CreateDialogButton(self.Content, "<LOC tooltipui0285>Exit",
            function() EscapeHandler.HandleEsc(false) end, "Leave the lobby.")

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

        self.Tools = CustomLobbyTools.Create(self.SideArea)
        self.Observers = CustomLobbyObserversPanel.Create(self.SideArea)
        --#endregion

        --#region right column: the map and the setup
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

        self.PatchnotesButton = Controls.CreateDialogButton(self.Content, "<LOC tooltipui2000>Patchnotes",
            function() import("/lua/ui/lobby/changelog/changelogdialog.lua").CreateChangelogDialog(GetFrame(0)) end,
            "What the last game versions changed.")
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

        LayoutHelpers.SetDimensions(self.Frame, LobbyWidth, LobbyHeight)
        Layouter(self.Frame):AtCenterIn(self):End()
        for _, side in { self.FrameLeft, self.FrameRight } do
            Layouter(side):AtTopIn(self.Frame):AtBottomIn(self.Frame):End()
        end
        Layouter(self.FrameLeft):AtLeftIn(self):AnchorToLeft(self.Frame):End()
        Layouter(self.FrameRight):AtRightIn(self):AnchorToRight(self.Frame):End()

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

        Layouter(self.SlotsHeading):AtLeftIn(self.SlotsArea):AtRightIn(self.SlotsArea):AtTopIn(self.SlotsArea):Height(Controls.TitleHeight):End()

        -- the host has the tools over the observers, the others only those
        local isHost = CustomLobbyLocalModel.GetSingleton().IsHost
        place(self.SideArea, SideRect)
        Layouter(self.Tools):AtLeftIn(self.SideArea):AtRightIn(self.SideArea):AtTopIn(self.SideArea):Height(CustomLobbyTools.Height):End()
        Layouter(self.Observers):AtLeftIn(self.SideArea):AtRightIn(self.SideArea):AtBottomIn(self.SideArea):End()
        self.Observers.Top:Set(function() return isHost() and self.Tools.Bottom() or self.SideArea.Top() end)

        for x, button in { [LeaveX] = self.LeaveButton, [PatchnotesX] = self.PatchnotesButton } do
            -- Lua 5.0 shares the loop's variables between its rounds
            local centre, control = x, button
            Layouter(button):AtTopIn(self.Content, ButtonsTop):End()
            control.Left:Set(function() return self.Content.Left() + LayoutHelpers.ScaleNumber(centre) - control.Width() / 2 end)
        end
        for _, button in { self.LaunchButton, self.ReadyButton } do
            Layouter(button):AtHorizontalCenterIn(self.Content):AtTopIn(self.Content, LaunchTop):End()
        end
        Layouter(self.StatusLabel):AtHorizontalCenterIn(self.Content):AtTopIn(self.Content, StatusTop):Over(self.Content, 20):End()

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
        if isHost then
            self.LaunchButton:Show()
            self.ReadyButton:Hide()
            self.Tools:Show()
            -- the launch-block line replaces the plain host line once it exists (observer order
            -- between the two isn't guaranteed)
            if self.LaunchBlock then
                self:OnLaunchBlockChanged(self.LaunchBlock())
            end
        else
            self.LaunchButton:Hide()
            self.ReadyButton:Show()
            self.Tools:Hide()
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
