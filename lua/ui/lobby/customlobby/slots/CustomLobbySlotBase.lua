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

-- The behaviour of a single slot, apart from its presentation (the thin CustomLobbySlotRow). It owns *everything except the visible widgets and their layout*:
--
--   * one subscription to the derived slots model (the lookup table that already merged this seat's
--     player / placement / closed flag / CPU rating into a ready-to-paint entry),
--   * the click / right-click / drag-to-swap gesture handling and the controller intents,
--   * the layout-agnostic overlays (background, drop highlight, the full-row click catcher).
--
-- A presentation subclasses this (`Class(import(...).SlotBase) { ... }`) and implements two hooks:
--
--   CreateContents(self)        build the visible widgets (+ the CPU hover zone, wired to
--                               `self:HandleCpuHoverEvent`); called from this base's `__init`.
--   LayoutContents(self)        lay them out; called from this base's `__post_init`.
--
-- A presentation just has to provide the standard named controls — `ColorSwatch`, `Name`, `Faction`,
-- `Team`, `Ready`, `Cpu` (Texts) and `CpuBar` (StatusBar) — arranged however it likes; the base's
-- `RenderPlayer` / `RenderCpu` paint those from the entry's resolved player / CPU views. The formatting
-- (faction label, `T1`, ready/CPU colours, the CPU rating) lives in the
-- derived model now — see derived/CustomLobbySlotsDerivedModel.lua — so it is single-sourced. A presentation that needs a
-- different mapping (e.g. a faction *icon*) can override `RenderPlayer` / `RenderCpu`.
--
-- This keeps the drag/intent logic single-sourced; the presentations are pure arrangement.

local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local UIUtil = import("/lua/ui/uiutil.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Dragger = import("/lua/maui/dragger.lua").Dragger
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyRules = import("/lua/ui/lobby/customlobby/customlobbyrules.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")
local CustomLobbyContextMenu = import("/lua/ui/lobby/customlobby/customlobbycontextmenu.lua")
local CustomLobbyMenus = import("/lua/ui/lobby/customlobby/customlobbymenus.lua")
local CustomLobbySlotPickers = import("/lua/ui/lobby/customlobby/slots/customlobbyslotpickers.lua")
local CustomLobbyConnectionsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyconnectionsderivedmodel.lua")
local CustomLobbySlotsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyslotsderivedmodel.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor
local scaled = LayoutHelpers.ScaleNumber

-- the box in the ready column
local ReadyTexture = '/CHECKBOX/s_up.dds'
local NotReadyTexture = '/CHECKBOX/d_up.dds'

-- cursor travel (screen px) before a press becomes a drag instead of a click
local DragThreshold = 5

-- the faction display is a small left-to-right strip of the selected factions' icons
local FactionIconSize = 14
local FactionIconGap = 2

--- The container that owns the slot rows and coordinates drag-to-swap. The row only
--- starts the gesture; the coordinator hit-tests across all rows (it's the only thing
--- that knows their rects) and resolves a drop to a controller intent.
---@class UICustomLobbySlotCoordinator
---@field CanDrag fun(self: UICustomLobbySlotCoordinator, slot: number): boolean
---@field SlotIndexAt fun(self: UICustomLobbySlotCoordinator, x: number, y: number): number | nil
---@field OnSlotDragMove fun(self: UICustomLobbySlotCoordinator, source: number, x: number, y: number)
---@field OnSlotDrop fun(self: UICustomLobbySlotCoordinator, source: number, x: number, y: number)
---@field OnSlotDragEnd fun(self: UICustomLobbySlotCoordinator)

--- A presentation-supplied view of a seated player (nil = the empty state).
---@class UICustomLobbySlotPlayerView
---@field colorHex string
---@field name string
---@field nameColor string
---@field team string
---@field ready boolean
---@field human boolean
---@field rating string
---@field games string
---@field flag FileName | false

--- A presentation-supplied view of the CPU column (nil = no data, clear it).
---@class UICustomLobbySlotCpuView
---@field rating number | false
---@field text string
---@field textColor Color

---@class UICustomLobbySlotBase : Group
---@field Trash TrashBag
---@field SlotIndex number
---@field Coordinator UICustomLobbySlotCoordinator
---@field Background Bitmap
---@field Hovered boolean                          # the cursor is over the row
---@field MapHovered boolean                       # the cursor is over the seat's start spot on the map
---@field MapHoverObserver LazyVar
---@field DropHighlight Bitmap
---@field LockStripe Bitmap                          # left-edge accent shown while this seat is locked
---@field ClickArea Bitmap
---@field SlotObserver LazyVar
---@field CurrentEntry UICustomLobbySlot | nil      # the seat's last resolved entry (interaction reads it)
---@field CurrentPlayer UICustomLobbyPlayer | false
-- the standard named controls a presentation must provide (the base's Render* paint these):
---@field ColorSwatch Bitmap
---@field Name Text
---@field Team Text
---@field Ready Bitmap                             # the ready box
---@field Cpu Text
---@field CpuBar StatusBar
-- optional controls a presentation may provide (the base paints these when present):
---@field FactionIcons? Group            # the selected factions as a strip of small icons
---@field FactionIconBitmaps? Bitmap[]   # the icon slots inside FactionIcons
---@field Rating? Text
---@field Games? Text
---@field Flag? Bitmap
---@field Avatar? Bitmap
---@field Ping? UICustomLobbyPingPill
---@field ConnectionsObserver LazyVar
---@field Fields table<string, UICustomLobbyField>   # the drop-down strips: name, color, faction, team
---@field MenuZone Bitmap                           # over the name strip's arrow
---@field HoverOverlay UICustomLobbyHoverOverlay
local CustomLobbySlotBase = Class(Group) {

    ---@param self UICustomLobbySlotBase
    ---@param parent Control
    ---@param slotIndex number
    ---@param coordinator UICustomLobbySlotCoordinator
    __init = function(self, parent, slotIndex, coordinator)
        Group.__init(self, parent, "CustomLobbySlot" .. tostring(slotIndex))

        self.Trash = TrashBag()
        self.SlotIndex = slotIndex
        self.Coordinator = coordinator
        self.CurrentPlayer = false
        self.Hovered = false
        self.MapHovered = false

        self.Background = Bitmap(self)
        self.Background:SetSolidColor(Style.Color.Row)
        self.Background:DisableHitTest()

        self.HoverOverlay = Style.HoverOverlay(self)

        -- drop-target highlight during a drag (sits above the background, below text)
        self.DropHighlight = Bitmap(self)
        self.DropHighlight:SetSolidColor(Style.Color.White)
        self.DropHighlight:SetAlpha(0.0)
        self.DropHighlight:DisableHitTest()

        -- left-edge accent shown while this seat is locked for auto-balance (same gold as the header's
        -- "Locked" notice); hidden otherwise. Layout-agnostic, so it never overlaps a presentation's
        -- content.
        self.LockStripe = Bitmap(self)
        self.LockStripe:SetSolidColor(Style.Color.Gold)
        self.LockStripe:SetAlpha(0.0)
        self.LockStripe:DisableHitTest()

        -- transparent overlay that catches clicks on the whole row (take / ready / context / drag)
        self.ClickArea = Bitmap(self)
        self.ClickArea:SetSolidColor(Style.Color.Transparent)
        self.ClickArea.HandleEvent = function(control, event)
            if event.Type == 'ButtonPress' then
                if event.Modifiers.Right then
                    self:OnRowContext(event)
                else
                    self:OnRowPress(event)
                end
                return true
            elseif event.Type == 'MouseEnter' or event.Type == 'MouseExit' then
                self.Hovered = event.Type == 'MouseEnter'
                self:RenderBackground()
                return true
            end
            return false
        end

        -- the presentation builds its visible widgets (+ the CPU hover zone)
        self:CreateFields()
        self:CreateContents()

        -- one subscription to the derived slots table: it already merged this seat's player,
        -- placement, closed flag and CPU rating into a resolved entry. The table is rebuilt whole, so
        -- this fires for every seat, not only when *this* seat's player changes.
        self.SlotObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbySlotsDerivedModel.GetSlotsVar(), function(slotsLazy)
                self:OnSlotChanged(slotsLazy()[slotIndex])
            end))

        if self.Ping then
            self.Ping.Describe = function()
                return CustomLobbyConnectionsDerivedModel.DescribePeer(
                    CustomLobbyConnectionsDerivedModel.GetConnectionsVar()(), self.CurrentPlayer.OwnerID)
            end
            self.Ping.OnPress = function(event) self:HandleCpuHoverEvent(event) end
        end
        self.ConnectionsObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyConnectionsDerivedModel.GetConnectionsVar(), function(connectionsLazy)
                connectionsLazy()
                self:RenderPing()
            end))

        -- the seat's start spot on the map lights the row as the cursor on the row does
        self.MapHoverObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyLocalModel.GetSingleton().HoveredSlot, function(slotLazy)
                self.MapHovered = slotLazy() == slotIndex
                self:RenderBackground()
            end))
    end,

    ---@param self UICustomLobbySlotBase
    ---@param parent Control
    __post_init = function(self, parent)
        -- a hairline between stacked seats
        Layouter(self.Background):AtLeftIn(self):AtRightIn(self):AtTopIn(self):AtBottomIn(self, 1):End()
        Layouter(self.HoverOverlay):Fill(self.Background):End()
        Layouter(self.DropHighlight):Fill(self):End()
        Layouter(self.LockStripe):AtLeftIn(self):AtTopIn(self):AtBottomIn(self):Width(3):Over(self, 15):End()
        Layouter(self.ClickArea):Fill(self):Over(self, 10):End()

        -- the presentation lays out its widgets (its CPU hover zone sits above ClickArea, Over 20)
        self:LayoutContents()

        -- the values stand on their strips
        for _, control in { self.Name, self.Avatar, self.ColorSwatch, self.FactionIcons, self.Team } do
            LayoutHelpers.DepthOverParent(control, self, 5)
        end
    end,

    ---------------------------------------------------------------------------
    --#region Presentation hooks (implemented by the subclass)

    --- Builds the visible widgets + the CPU hover zone (wired to `self:HandleCpuHoverEvent`).
    ---@param self UICustomLobbySlotBase
    CreateContents = function(self)
    end,

    --- Lays out the widgets built in CreateContents.
    ---@param self UICustomLobbySlotBase
    LayoutContents = function(self)
    end,

    --- Paints a player (or the empty state when `view` is nil) onto the standard named controls.
    --- Overridable for a presentation that maps the fields differently.
    ---@param self UICustomLobbySlotBase
    ---@param view UICustomLobbySlotPlayerView | nil
    RenderPlayer = function(self, view)
        if not view then
            self.ColorSwatch:SetSolidColor(Style.Color.Transparent)
            self.Name:SetText(LOC("<LOC lobui_0219>Open"))
            self.Name:SetColor(Style.Color.TextSecondary)
            self.Team:SetText("")
            self.Ready:SetAlpha(0.0)
            self:RenderExtras(nil)
            return
        end

        self.ColorSwatch:SetSolidColor(view.colorHex)
        self.Name:SetText(view.name)
        self.Name:SetColor(view.nameColor)
        self.Team:SetText(view.team)
        -- an AI is always ready and has no box
        self.Ready:SetTexture(UIUtil.SkinnableFile(view.ready and ReadyTexture or NotReadyTexture))
        self.Ready:SetAlpha(view.human and 1.0 or 0.0)
        self:RenderExtras(view)
    end,

    --- Paints the optional controls a presentation may provide (rating / games / country flag /
    --- avatar) — guarded so a presentation that omits one is unaffected. `view` is nil on an empty
    --- seat (everything clears / hides).
    ---@param self UICustomLobbySlotBase
    ---@param view UICustomLobbySlotPlayerView | nil
    RenderExtras = function(self, view)
        if self.Rating then
            self.Rating:SetText((view and view.rating) or "")
        end
        if self.Games then
            local games = (view and view.games) or ""
            self.Games:SetText(games)
        end
        if self.Flag then
            local flag = view and view.flag
            if flag then
                self.Flag:SetTexture(UIUtil.UIFile(flag))
                self.Flag:SetAlpha(1.0)
            else
                self.Flag:SetAlpha(0.0)
            end
        end
        -- a FAF avatar when the player carries one (a file in the client's cache, Story L168); hidden otherwise
        if self.Avatar then
            local avatar = view and view.avatar
            if avatar then
                -- a direct local/vfs path from the client, not a skin asset, so no UIFile resolution
                self.Avatar:SetTexture(avatar)
                self.Avatar:SetAlpha(1.0)
            else
                self.Avatar:SetAlpha(0.0)
            end
        end
        self:RenderFactionIcons(view)
    end,

    --- Paints the faction icon strip from `view.factionIcons` (one icon per picked faction).
    --- Sizes the strip to the shown count so neighbours
    --- reflow, and hides it entirely on an empty seat.
    ---@param self UICustomLobbySlotBase
    ---@param view UICustomLobbySlotPlayerView | nil
    RenderFactionIcons = function(self, view)
        local bitmaps = self.FactionIconBitmaps
        if not (self.FactionIcons and bitmaps) then
            return
        end
        local icons = (view and view.factionIcons) or {}
        local count = table.getn(icons)
        local slots = table.getn(bitmaps)
        local shown = math.min(count, slots)
        for k = 1, slots do
            if k <= shown then
                bitmaps[k]:SetTexture(UIUtil.UIFile(icons[k]))
                bitmaps[k]:SetAlpha(1.0)
            else
                bitmaps[k]:SetAlpha(0.0)
            end
        end
        local width = (shown > 0) and (shown * FactionIconSize + (shown - 1) * FactionIconGap) or 0
        self.FactionIcons.Width:Set(scaled(width))
    end,

    --- Paints the CPU column (or clears it when `view` is nil) onto the standard named controls.
    ---@param self UICustomLobbySlotBase
    ---@param view UICustomLobbySlotCpuView | nil
    RenderCpu = function(self, view)
        local status = view and view.text or ""
        self.Cpu:SetText(status)
        if view then
            self.Cpu:SetColor(view.textColor)
        end
        local rating = view and status == "" and view.rating
        if rating then
            self.CpuBar:SetValue(rating)
        end
        self.CpuBar:SetAlpha(rating and 1.0 or 0.0, true)
    end,

    --- Paints how the player is connected. Of ourselves there is only something to see when a connection is missing.
    ---@param self UICustomLobbySlotBase
    RenderPing = function(self)
        if not self.Ping then
            return
        end
        local player = self.CurrentPlayer
        local peer = player and player.Human and CustomLobbyConnectionsDerivedModel.GetConnectionsVar()().Peers[player.OwnerID]
        if not peer or player.OwnerID == CustomLobbyLocalModel.GetSingleton().LocalPeerId() and peer.State == 'good' then
            self.Ping:Clear()
        else
            self.Ping:Render(peer.State, peer.Ping)
        end
    end,

    --#endregion

    ---------------------------------------------------------------------------
    --#region Rendering (paints the resolved entry; the derived model did the formatting)

    --- The seat's resolved entry changed: keep the raw refs interaction needs (the player for
    --- click/drag, the whole entry for the CPU tooltip) and paint the pre-resolved player + CPU views.
    ---@param self UICustomLobbySlotBase
    ---@param entry UICustomLobbySlot
    OnSlotChanged = function(self, entry)
        self.CurrentEntry = entry
        self.CurrentPlayer = entry.Player
        self:RenderPlayer(entry.PlayerView or nil)
        self:RenderCpu(entry.CpuView or nil)
        self:RenderPing()

        -- feature: highlight the seat of the local peer
        self:RenderBackground()

        if entry.Closed and not entry.Player then
            self.Name:SetText(entry.SpawnMex and LOC("<LOC lobui_0432>Closed - spawn mex") or LOC("<LOC lobui_0221>Closed"))
            self.Name:SetColor(entry.SpawnMex and Style.Color.SeatSpawnMex or Style.Color.SeatClosed)
        end
        -- a locked seat (only meaningful when occupied) shows the gold left-edge accent
        self.LockStripe:SetAlpha((entry.Locked and entry.Player) and 1.0 or 0.0)
        self:RenderFields(entry)
    end,

    --- The row's art: a seated player's row is brighter than an empty one and our own the brightest; any
    --- row lights up under the cursor.
    ---@param self UICustomLobbySlotBase
    RenderBackground = function(self)
        local entry = self.CurrentEntry
        local own = entry and entry.Player and entry.IsLocalPeer
        self.Background:SetSolidColor(own and Style.Color.RowOwn or Style.Color.Row)
        self.HoverOverlay:SetHovered(self.Hovered or self.MapHovered)
    end,

    --#endregion

    ---------------------------------------------------------------------------
    --#region Interaction

    --- Routes the CPU hover zone's events: enter shows the rating, exit hides it, a press is a
    --- click / context like the rest of the row. The presentation attaches this to its hover bitmap.
    ---@param self UICustomLobbySlotBase
    ---@param event KeyEvent
    ---@return boolean
    HandleCpuHoverEvent = function(self, event)
        if event.Type == 'MouseEnter' then
            self:OnCpuHoverEnter()
            return true
        elseif event.Type == 'MouseExit' then
            Tooltip.DestroyMouseoverDisplay()
            return true
        elseif event.Type == 'ButtonPress' then
            if event.Modifiers.Right then
                self:OnRowContext(event)
            else
                self:OnRowPress(event)
            end
            return true
        end
        return false
    end,

    --- Mouse entered the CPU column: say what this player's rating is.
    ---@param self UICustomLobbySlotBase
    OnCpuHoverEnter = function(self)
        local view = self.CurrentEntry and self.CurrentEntry.CpuView
        if view then
            Tooltip.CreateMouseoverDisplay(self.CpuBar, {
                text = LOC("<LOC lobui_0459>CPU Rating: ") .. (view.rating or LOC("<LOC lobui_0458>UnKnown")),
                body = "<LOC lobui_0322>0=Fastest, 450=Slowest",
            }, 0, true)
        end
    end,

    --- A press on the row: if the coordinator allows dragging this slot (host, holding
    --- a player) start a drag-to-swap; otherwise it's a plain click.
    ---@param self UICustomLobbySlotBase
    ---@param event KeyEvent
    OnRowPress = function(self, event)
        if self.Coordinator and self.Coordinator:CanDrag(self.SlotIndex) then
            self:BeginDrag(event)
        else
            self:OnClicked()
        end
    end,

    --- Right-click: open this slot's context menu (entries depend on lobby state —
    --- see CustomLobbyMenus). Empty menus simply don't show.
    ---@param self UICustomLobbySlotBase
    ---@param event KeyEvent
    ---@param anchor? Control     # what has the menu as its drop-down
    OnRowContext = function(self, event, anchor)
        Tooltip.DestroyMouseoverDisplay()
        CustomLobbyContextMenu.Show(CustomLobbyMenus.BuildSlotMenu(self.SlotIndex), event.MouseX, event.MouseY, anchor)
    end,

    --- Starts a drag from this row. The press only becomes a drag once the cursor
    --- travels past DragThreshold — under it, the release is treated as a click, so
    --- take/ready still work. Movement + drop are routed to the coordinator (it owns
    --- the hit-test across rows); a drop resolves to RequestSwapSlots.
    ---@param self UICustomLobbySlotBase
    ---@param event KeyEvent
    BeginDrag = function(self, event)
        -- the press may have started on the CPU hover zone; the captured mouse won't
        -- fire MouseExit, so dismiss the tooltip up front
        Tooltip.DestroyMouseoverDisplay()

        local startX, startY = event.MouseX, event.MouseY
        local moved = false
        local source = self.SlotIndex
        local coordinator = self.Coordinator

        local drag = Dragger()
        drag.OnMove = function(dragSelf, x, y)
            if not moved and (math.abs(x - startX) > DragThreshold or math.abs(y - startY) > DragThreshold) then
                moved = true
            end
            if moved then
                coordinator:OnSlotDragMove(source, x, y)
            end
        end
        drag.OnRelease = function(dragSelf, x, y)
            if moved then
                coordinator:OnSlotDrop(source, x, y)
                coordinator:OnSlotDragEnd()
            else
                self:OnClicked()
            end
            drag:Destroy()
        end
        drag.OnCancel = function(dragSelf)
            coordinator:OnSlotDragEnd()
            drag:Destroy()
        end
        PostDragger(self:GetRootFrame(), event.KeyCode, drag)
    end,

    --- Toggles the drop-target highlight (called by the coordinator during a drag).
    ---@param self UICustomLobbySlotBase
    ---@param on boolean
    SetDropHighlight = function(self, on)
        self.DropHighlight:SetAlpha(on and 0.15 or 0.0)
    end,

    --- Click on the row (a controller intent — the host applies and broadcasts it):
    --- an open slot is taken by the local player; your own slot toggles ready.
    ---@param self UICustomLobbySlotBase
    OnClicked = function(self)
        local player = self.CurrentPlayer
        if not player then
            CustomLobbyController.RequestTakeSlot(self.SlotIndex)
            return
        end
        if player.OwnerID == CustomLobbyLocalModel.GetSingleton().LocalPeerId() then
            CustomLobbyController.RequestSetReady(not player.Ready)
        end
    end,

    --- Whether the local peer may edit this seat's per-player settings (faction / colour / team): your
    --- own seat while you're not ready, or any AI seat if you're the host. (Another human's seat is not
    --- editable.) A per-`kind` gate refines this — a player's own factions are picked in the header, so the
    --- seat only shows them, and the team picker is hidden under a binary AutoTeams
    --- mode (the team is decided by start position there).
    ---@param self UICustomLobbySlotBase
    ---@param kind "color" | "faction" | "team"
    ---@return boolean
    CanEdit = function(self, kind)
        local player = self.CurrentPlayer
        if not player then
            return false
        end
        local localModel = CustomLobbyLocalModel.GetSingleton()
        local mine = player.Human and player.OwnerID == localModel.LocalPeerId() and not player.Ready
        local hostAi = localModel.IsHost() and not player.Human
        if not (mine or hostAi) then
            return false
        end
        if kind == "faction" and player.Human then
            return false   -- picked with the emblems in the header
        end
        if kind == "team" and CustomLobbyRules.AutoTeamMode(CustomLobbyLaunchModel.GetSingleton().GameOptions()) then
            return false   -- binary AutoTeams decides the team from the start position
        end
        return true
    end,

    --- Opens the picker for an editable element, under its field.
    ---@param self UICustomLobbySlotBase
    ---@param kind "color" | "faction" | "team"
    OpenPicker = function(self, kind)
        local player = self.CurrentPlayer
        if not player then
            return
        end
        local field = self.Fields[kind]
        if kind == "color" then
            CustomLobbySlotPickers.ShowColorPicker(self.SlotIndex, player, field)
        elseif kind == "faction" then
            CustomLobbySlotPickers.ShowFactionPicker(self.SlotIndex, player, field)
        elseif kind == "team" then
            CustomLobbySlotPickers.ShowTeamPicker(self.SlotIndex, player, field)
        end
    end,

    --- Routes an edit-zone press: a left press on an editable element opens its picker; otherwise it
    --- behaves like a normal row press (take / ready / host-drag), and a right press opens the context
    --- menu — so the zone never swallows the row's default interactions when it isn't editable.
    ---@param self UICustomLobbySlotBase
    ---@param kind "color" | "faction" | "team"
    ---@param event KeyEvent
    ---@return boolean
    HandleEditZoneEvent = function(self, kind, event)
        if event.Type == 'MouseEnter' or event.Type == 'MouseExit' then
            self:HoverField(kind, event.Type == 'MouseEnter')
        end
        -- two quick clicks after the list was closed open it again
        if event.Type ~= 'ButtonPress' and not (event.Type == 'ButtonDClick' and self:CanEdit(kind)) then
            return false
        end
        if event.Modifiers.Right then
            self:OnRowContext(event)
        elseif self:CanEdit(kind) then
            self:OpenPicker(kind)
        else
            self:OnRowPress(event)
        end
        return true
    end,

    --- Builds a transparent hit zone over an editable element (the presentation lays it out above the
    --- ClickArea, like the CPU hover zone). Routes presses through `HandleEditZoneEvent`.
    ---@param self UICustomLobbySlotBase
    ---@param kind "color" | "faction" | "team"
    ---@return Bitmap
    CreateEditZone = function(self, kind)
        local zone = Bitmap(self)
        zone:SetSolidColor(Style.Color.Transparent)
        zone.HandleEvent = function(control, event)
            return self:HandleEditZoneEvent(kind, event)
        end
        return zone
    end,

    --- Builds the faction icon strip: a Group with one icon slot per real faction (hidden until
    --- `RenderFactionIcons` fills them). The presentation positions the outer group and calls
    --- `LayoutFactionIcons` to lay the slots inside it; the edit zone overlays the group.
    ---@param self UICustomLobbySlotBase
    ---@return Group
    CreateFactionIcons = function(self)
        local group = Group(self)
        local bitmaps = {}
        for k = 1, CustomLobbyLaunchModel.RealFactionCount do
            local icon = Bitmap(group)
            icon:DisableHitTest()
            icon:SetAlpha(0.0)
            bitmaps[k] = icon
        end
        self.FactionIcons = group
        self.FactionIconBitmaps = bitmaps
        return group
    end,

    --- Lays the icon slots left-to-right inside the faction-icon group (called from the presentation's
    --- LayoutContents after it has positioned the outer group). The slots track the group's left edge,
    --- so the strip follows the group regardless of column orientation.
    ---@param self UICustomLobbySlotBase
    LayoutFactionIcons = function(self)
        if not self.FactionIconBitmaps then
            return
        end
        self.FactionIcons.Height:Set(scaled(FactionIconSize))
        for k, icon in self.FactionIconBitmaps do
            local offset = (k - 1) * (FactionIconSize + FactionIconGap)
            Layouter(icon):Width(FactionIconSize):Height(FactionIconSize):AtVerticalCenterIn(self.FactionIcons)
                :Left(function() return self.FactionIcons.Left() + scaled(offset) end):End()
        end
    end,

    --- Creates the drop-down strips behind the name, the colour, the factions and the team, and the hit
    --- zone over the name's arrow, which opens the seat's menu on a left click too. The presentation
    --- places them.
    ---@param self UICustomLobbySlotBase
    CreateFields = function(self)
        self.Fields = {
            name = Controls.CreateField(self),
            -- the arrow in the middle of what is free beside the value
            color = Controls.CreateField(self, 2),
            faction = Controls.CreateField(self, 2),
            team = Controls.CreateField(self, 2),
        }
        self.MenuZone = Bitmap(self)
        self.MenuZone:SetSolidColor(Style.Color.Transparent)
        self.MenuZone.HandleEvent = function(_, event)
            if event.Type == 'ButtonPress' or event.Type == 'ButtonDClick' then
                self:OnRowContext(event, not event.Modifiers.Right and self.MenuZone or nil)
                return true
            elseif (event.Type == 'MouseEnter' or event.Type == 'MouseExit') and self.Fields.name.State ~= 'dis' then
                self.Fields.name:SetState(event.Type == 'MouseEnter' and 'over' or 'up')
            end
            return false
        end
    end,

    --- Shows the strips a seat has a value for, with an arrow where we may change it.
    ---@param self UICustomLobbySlotBase
    ---@param entry UICustomLobbySlot
    RenderFields = function(self, entry)
        local isHost = CustomLobbyLocalModel.GetSingleton().IsHost()
        local hasMenu = isHost or entry.IsLocalPeer or not (entry.Player or entry.Closed)
        self.Fields.name:SetState(hasMenu and 'up' or 'dis')
        for _, kind in { 'color', 'faction', 'team' } do
            local field = self.Fields[kind]
            field:SetState(self:CanEdit(kind) and 'up' or 'dis')
            field:SetShown(entry.Player and true or false)
        end
    end,

    --- Lights a strip while the cursor is over it.
    ---@param self UICustomLobbySlotBase
    ---@param kind "color" | "faction" | "team"
    ---@param hovered boolean
    HoverField = function(self, kind, hovered)
        self.Fields[kind]:SetState(self:CanEdit(kind) and (hovered and 'over' or 'up') or 'dis')
    end,

    --#endregion

    ---@param self UICustomLobbySlotBase
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

-- exported for the presentations to subclass (`Class(import(...).SlotBase) { ... }`)
SlotBase = CustomLobbySlotBase
