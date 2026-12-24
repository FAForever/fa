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

-- The map preview, as one whole: a dark backdrop behind the
-- shared CustomLobbyScenarioPreview surface, plus the spawn marker (the local
-- `MapPreviewSpawn`). Both preview consumers use this one component, so they look identical:
--
--   * In the lobby — created with `Bound = true`. It subscribes to the derived scenario model
--     (CustomLobbyScenarioDerivedModel) and renders the resolved scenario automatically (hand info + markers
--     to the surface, show/hide). The model loads + dedups, so a launch-info rebroadcast of the same
--     map doesn't reload; the spawn markers refresh as players take/swap/recolour (no map
--     reload).
--
--   * In the map-select dialog — created unbound (the default). No model wiring, the ACU's outline as spawns
--     (the surface default); the owner drives the preview itself through `self.Surface`
--     (`SetScenario` / `SetSpawnData` / `SetOverlayVisible` / `Clear`) to show the browse candidate,
--     and anchors its own overlays (name bar, info, …) to `self.Surface`.
--
-- Layout: the backdrop and the surface fill this group; the owner frames it (`Style.Frame`).
--
-- The texture / overlay / positioning work all lives in the surface — see CustomLobbyScenarioPreview.lua.

local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local CustomLobbyScenarioPreview = import("/lua/ui/lobby/customlobby/customlobbyscenariopreview.lua")
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local GameColors = import("/lua/gamecolors.lua").GameColors
local ACUButton = import("/lua/ui/controls/acubutton.lua").ACUButton
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

local BackdropColor = Style.Color.Black

--------------------------------------------------------------------------------------------------
--#region Spawn marker

-- A start-position marker on the lobby's map (bound previews only; the map-select dialog keeps the
-- surface's plain outlines). It is the ACU of the FAF lobby's map, which shows what the spot is:
--   * a seated player - in their colour, with the number of their team beside it;
--   * an open spot    - only the outline (click it to sit there);
--   * a closed spot   - a red cross instead; one that spawns its mass points all the same (adaptive maps) - the icon of a
--                       deposit with a small cross;
--   * the spot the host picked to swap from - on a gold square.
-- While the game deals the start spots at launch nobody's spot is known, so it shows the teams' sides only.
-- Under the cursor it lights the seat's row in the player list (`HoveredSlot` of the local model).
-- Clicks go to the owning map preview (`OnSpawnPressed`), which decides what they mean.

local MarkerWidth, MarkerHeight = 14, 14     -- what the ACU takes up
local TeamWidth = 8                          -- and the number beside it
local FillWidth = 8                          -- the inside of its outline
local ClosedSize, ClosedMexSize = 16, 20     -- the signs of a closed spot

--- The sign of a closed spot, in the size that comes closest to `size` (see scripts/GenerateMapMarkers.py): the engine
--- would leave out pixels if it had to shrink one.
---@param name 'closed' | 'closed-mex'
---@param size number        # unscaled
---@return FileName
---@return number            # its width and height, in pixels
local function ClosedSign(name, size)
    local pixels = math.max(16, math.min(40, math.floor(LayoutHelpers.ScaleNumber(size) / 4) * 4))
    return string.format('/textures/ui/common/lobby/markers/%s-%d.dds', name, pixels), pixels
end

--- What a spawn marker shows (built by the map preview's `GatherSpawnData`).
---@class UICustomLobbySpawnMarkerData
---@field Color Color | false          # the seated player's colour, false = nobody (to show) here
---@field Closed boolean
---@field SpawnMex boolean
---@field Team number                 # backend numbering: 1 = no team
---@field Selected boolean            # the host's pending swap source

---@class UICustomLobbyMapPreviewSpawn : Group
---@field Index number
---@field Owner UICustomLobbyMapPreview
---@field Selection Bitmap
---@field Button ACUButton
---@field Closed Bitmap
---@field Hovered boolean
---@field Data UICustomLobbySpawnMarkerData | false
local MapPreviewSpawn = ClassUI(Group) {

    ---@param self UICustomLobbyMapPreviewSpawn
    ---@param parent Control
    ---@param index number
    ---@param owner UICustomLobbyMapPreview
    __init = function(self, parent, index, owner)
        Group.__init(self, parent, "CustomLobbyMapPreviewSpawn")
        self.Index = index
        self.Owner = owner
        self.Data = false
        self.Hovered = false

        self.Selection = Bitmap(self)
        self.Selection:SetSolidColor(Style.Color.Transparent)
        self.Selection:DisableHitTest()

        self.Closed = Bitmap(self)
        self.Closed:DisableHitTest()
        self.Button = ACUButton(self, true)
        -- no ring around the ACU under the cursor: the seat's row lights up instead
        self.Button.indicator.Play = function() end
        self.Button.OnClick = function() owner:OnSpawnPressed(index, false) end
        self.Button.OnRollover = function(_, state)
            self:SetHovered(state == 'enter')
        end
        self.Button.OnRightClick = function() owner:OnSpawnPressed(index, true) end
        local overlay = self.Button.markerOverlay
        local handleEvent = overlay.HandleEvent
        overlay.HandleEvent = function(control, event)
            owner:TrackHover(event)
            -- a button waits for the release of the left mouse button only, so a right click acts on the press
            -- (the second of two quick ones comes as a double click)
            if (event.Type == 'ButtonPress' or event.Type == 'ButtonDClick') and event.Modifiers.Right then
                self.Button:OnRightClick()
                return true
            end
            return handleEvent(control, event)
        end
    end,

    ---@param self UICustomLobbyMapPreviewSpawn
    __post_init = function(self)
        Layouter(self):Width(MarkerWidth):Height(MarkerHeight):End()
        Layouter(self.Button):AtLeftIn(self, (MarkerWidth - FillWidth) / 2):AtVerticalCenterIn(self):Over(self, 2):End()
        Layouter(self.Selection):AtLeftIn(self, -1):AtVerticalCenterIn(self):Width(MarkerWidth + 2):Height(MarkerHeight + 2):Over(self, 1):End()
        LayoutHelpers.AtTopIn(self.Button.teamIndicator, self.Button.marker, -1)
        LayoutHelpers.DepthOverParent(self.Button.markerOverlay, self.Button.marker, 2)
        LayoutHelpers.DepthOverParent(self.Button.teamIndicator, self.Button.marker, 3)
        LayoutHelpers.DepthOverParent(self.Button.textOverlay, self.Button.marker, 3)
        self.Button.textOverlay:DisableHitTest()
        self:LayoutClosed(1)
        Layouter(self.Closed):Over(self, 8):End()
    end,

    --- Puts the sign of a closed spot in the middle of the marker.
    ---@param self UICustomLobbyMapPreviewSpawn
    ---@param pixels number
    LayoutClosed = function(self, pixels)
        local closed = self.Closed
        closed.Width:Set(pixels)
        closed.Height:Set(pixels)
        closed.Left:Set(function() return math.floor((self.Left() + self.Right() - pixels) / 2) end)
        closed.Top:Set(function() return math.floor((self.Top() + self.Bottom() - pixels) / 2) end)
    end,

    --- Nothing to show at this spot (out of the lobby's slot range).
    ---@param self UICustomLobbyMapPreviewSpawn
    Reset = function(self)
        self.Data = false
        self:Hide()
    end,

    --- Paints the marker for `data`.
    ---@param self UICustomLobbyMapPreviewSpawn
    ---@param data UICustomLobbySpawnMarkerData
    Update = function(self, data)
        self.Data = data
        self:Paint()
    end,

    ---@param self UICustomLobbyMapPreviewSpawn
    Paint = function(self)
        local data = self.Data
        if not data then
            self:Hide()
            return
        end
        Group.Show(self)

        local button = self.Button
        -- the cascade reveals the button's ring
        button.indicator:Stop()
        -- a closed spot has its sign in place of the ACU, which still takes the clicks
        button.markerOverlay:SetAlpha(data.Closed and 0.0 or 1.0)
        self.Closed:SetAlpha(data.Closed and 1.0 or 0.0)
        if data.Closed then
            local file, pixels = ClosedSign(data.SpawnMex and 'closed-mex' or 'closed', data.SpawnMex and ClosedMexSize or ClosedSize)
            self.Closed:SetTexture(file, 0)
            self:LayoutClosed(pixels)
        end
        local team = data.Closed and 1 or data.Team
        button:SetTeam(team)
        LayoutHelpers.SetWidth(self, MarkerWidth + (team > 1 and TeamWidth or 0))
        self.Selection:SetSolidColor(data.Selected and Style.Color.Gold or Style.Color.Transparent)
        button:SetColor(not data.Closed and data.Color or Style.Color.Transparent)
    end,

    --- Lights the row of this spot's seat while the cursor is on the marker.
    ---@param self UICustomLobbyMapPreviewSpawn
    ---@param hovered boolean
    SetHovered = function(self, hovered)
        if self.Hovered == hovered then
            return
        end
        self.Hovered = hovered
        local hoveredSlot = CustomLobbyLocalModel.GetSingleton().HoveredSlot
        if hovered then
            hoveredSlot:Set(self.Index)
        elseif hoveredSlot() == self.Index then
            hoveredSlot:Set(false)
        end
    end,

    --- A marker that goes away under the cursor gets no exit event.
    ---@param self UICustomLobbyMapPreviewSpawn
    OnDestroy = function(self)
        self:SetHovered(false)
    end,

    --- The surface's overlay toggle (and a parent's Show cascade) must not reveal a marker that has
    --- nothing to show, nor parts the current state hides.
    ---@param self UICustomLobbyMapPreviewSpawn
    Show = function(self)
        self:Paint()
    end,
}

--#endregion

--------------------------------------------------------------------------------------------------
--#region Map preview

---@class UICustomLobbyMapPreviewOptions
---@field Bound? boolean   # subscribe to the launch model + use ACU spawn markers (default false)

---@class UICustomLobbyMapPreview : Group
---@field Trash TrashBag
---@field Bound boolean
---@field Backdrop Bitmap
---@field Surface UICustomLobbyScenarioPreview
---@field ScenarioObserver? LazyVar
---@field PlayerObservers? LazyVar[]
---@field StateObservers? LazyVar[]
---@field Hovered boolean                                # the cursor is over the map or anything on it
---@field OnHoverChanged? fun(self: UICustomLobbyMapPreview, hovered: boolean)   # set by the owner
---@field SwapFrom? number | false     # (bound, host) the spot picked as a swap source
local CustomLobbyMapPreview = ClassUI(Group) {

    ---@param self UICustomLobbyMapPreview
    ---@param parent Control
    ---@param options? UICustomLobbyMapPreviewOptions
    __init = function(self, parent, options)
        Group.__init(self, parent, "CustomLobbyMapPreview")

        options = options or {}
        self.Trash = TrashBag()
        self.Bound = options.Bound or false

        -- a dark backdrop behind the map (shows through letterboxing / before the texture loads)
        self.Backdrop = Bitmap(self)
        self.Backdrop:SetSolidColor(BackdropColor)
        self.Backdrop:DisableHitTest()

        -- the shared surface; live ACU markers when bound, plain ones (the default) otherwise
        self.Surface = CustomLobbyScenarioPreview.Create(self, {
            CreateSpawnIcon = self.Bound and function(surface, index)
                return MapPreviewSpawn(surface, index, self)
            end or nil,
        })

        self.Hovered = false
        self.Surface.Preview.HandleEvent = function(_, event)
            self:TrackHover(event)
            return false
        end

        -- bound: the derived scenario model drives the preview. The resolved scenario renders the whole
        -- map; each slot drives only the spawn icons (against the already-loaded scenario, so take/swap/
        -- colour changes don't reload the map). The model dedups by file, so a launch-info rebroadcast
        -- of the same map doesn't re-fire here either. Unbound: the owner drives self.Surface directly.
        if self.Bound then
            self.ScenarioObserver = self.Trash:Add(
                LazyVarDerive(CustomLobbyScenarioDerivedModel.GetScenarioVar(), function(scenarioLazy)
                    self:OnScenarioChanged(scenarioLazy())
                end))

            local model = CustomLobbyLaunchModel.GetSingleton()
            self.PlayerObservers = {}
            for slot = 1, CustomLobbyLaunchModel.MaxSlots do
                self.PlayerObservers[slot] = self.Trash:Add(
                    LazyVarDerive(model.Players[slot], function(playerLazy)
                        playerLazy()
                        self:OnPlayersChanged()
                    end))
            end

            -- the rest of what a marker shows: open / closed / spawn mex, the manual teams, the slot
            -- count and the host role (only the host sees the swap highlight)
            local session = CustomLobbySessionModel.GetSingleton()
            local localModel = CustomLobbyLocalModel.GetSingleton()
            self.SwapFrom = false
            self.StateObservers = {}
            for _, source in { session.ClosedSlots, session.SlotCount, model.SpawnMex, model.AutoTeams, model.GameOptions, localModel.IsHost } do
                table.insert(self.StateObservers, self.Trash:Add(
                    LazyVarDerive(source, function(lazy)
                        lazy()
                        self:OnPlayersChanged()
                    end)))
            end
        end
    end,

    ---@param self UICustomLobbyMapPreview
    __post_init = function(self)
        Layouter(self.Backdrop):Fill(self):End()
        Layouter(self.Surface):Fill(self):End()
    end,

    --- Follows whether the cursor is over the preview. Everything on it that takes the mouse passes its events
    --- here, since the map gets a 'MouseExit' as well when the cursor moves onto a marker.
    ---@param self UICustomLobbyMapPreview
    ---@param event KeyEvent
    TrackHover = function(self, event)
        if event.Type ~= 'MouseEnter' and event.Type ~= 'MouseExit' then
            return
        end
        local x, y = event.MouseX, event.MouseY
        local hovered = event.Type == 'MouseEnter'
            or self.Hovered and (x > self.Left() and x < self.Right() - 1 and y > self.Top() and y < self.Bottom() - 1)
        if hovered ~= self.Hovered then
            self.Hovered = hovered
            if self.OnHoverChanged then
                self:OnHoverChanged(hovered)
            end
        end
    end,

    ---@param self UICustomLobbyMapPreview
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,

    --- (Bound only) Hands the already-resolved scenario to the surface; hides the preview when there
    --- is none. The derived model did the loading + dedup, so this just renders what it's given.
    ---@param self UICustomLobbyMapPreview
    ---@param scenario UICustomLobbyScenario | false
    OnScenarioChanged = function(self, scenario)
        if not scenario then
            self.Surface:Clear()
            self:Hide()
            return
        end

        self.Surface:SetScenario(scenario.Info, scenario.Markers, scenario.Masks)
        self.Surface:SetSpawnData(self:GatherSpawnData())
        self:Show()
    end,

    --- (Bound only) A slot changed: refresh the surface's spawn data.
    ---@param self UICustomLobbyMapPreview
    OnPlayersChanged = function(self)
        self.Surface:SetSpawnData(self:GatherSpawnData())
    end,

    --- What every start spot shows, keyed by spot (the spawn id the surface positions by). Spots past
    --- the lobby's slot count get nothing (their marker hides).
    ---@param self UICustomLobbyMapPreview
    ---@return table<number, UICustomLobbySpawnMarkerData>
    GatherSpawnData = function(self)
        local CustomLobbyRules = import("/lua/ui/lobby/customlobby/customlobbyrules.lua")
        local model = CustomLobbyLaunchModel.GetSingleton()
        local session = CustomLobbySessionModel.GetSingleton()
        local options = model.GameOptions()
        local closed = session.ClosedSlots()
        local spawnMex = model.SpawnMex()
        local manual = (options.AutoTeams or 'none') == 'manual'
        local manualTeams = model.AutoTeams()
        local isHost = CustomLobbyLocalModel.GetSingleton().IsHost()

        -- the teams' sides of the automatic modes, and each player's own team otherwise
        local mode = CustomLobbyRules.AutoTeamMode(options)
        local resolver, resolved = nil, false
        if mode and not CustomLobbyRules.IsPlayerTypeMode(mode) then
            resolver, resolved = CustomLobbyRules.BuildSideResolver(mode, CustomLobbyScenarioDerivedModel.GetScenario())
        end
        -- other modes deal the players to the spots at launch, so who sits where means nothing yet
        local fixed = (options.TeamSpawn or 'fixed') == 'fixed'

        local players = {}
        for slot = 1, CustomLobbyLaunchModel.MaxSlots do
            local player = model.Players[slot]()
            if player and fixed then
                players[player.StartSpot or slot] = player
            end
        end

        --- The team to show at `spot`, 1 = none.
        local function TeamAt(spot)
            local player = players[spot]
            if manual then
                return manualTeams[spot] or 1
            elseif not player and fixed then
                return 1
            elseif mode then
                if CustomLobbyRules.IsPlayerTypeMode(mode) then
                    return player and (player.Human and 2 or 3) or 1
                end
                local side = resolved and resolver and resolver(spot)
                return side and side + 1 or 1
            end
            return player and player.Team or 1
        end

        local data = {}
        for spot = 1, session.SlotCount() do
            local player = players[spot]
            data[spot] = {
                Color = player and GameColors.PlayerColors[player.PlayerColor] or false,
                Closed = closed[spot] and true or false,
                SpawnMex = (closed[spot] and spawnMex[spot]) and true or false,
                Team = TeamAt(spot),
                Selected = (isHost and self.SwapFrom == spot) and true or false,
            }
        end
        return data
    end,

    --- (Bound only) A marker was clicked. Left click:
    ---   * the host under the manual AutoTeams mode steps the spot's team;
    ---   * an open spot: the host with a pending swap moves that player there, anyone else sits there
    ---     (an observer joins the game at that spot);
    ---   * the host on a seated spot: the first click picks it, a click on another spot swaps the two
    ---     (a second click on the same spot drops the pick).
    --- Right click (host only): closes an open spot, turns a closed spot into a spawn-mex spot on an
    --- adaptive map (else opens it), and opens a spawn-mex spot - the legacy lobby's marker menu.
    ---@param self UICustomLobbyMapPreview
    ---@param spot number
    ---@param right boolean
    OnSpawnPressed = function(self, spot, right)
        local model = CustomLobbyLaunchModel.GetSingleton()
        local session = CustomLobbySessionModel.GetSingleton()
        local isHost = CustomLobbyLocalModel.GetSingleton().IsHost()
        local closed = session.ClosedSlots()[spot]
        local occupant = model.Players[spot]()

        if right then
            if not isHost or occupant then
                return
            end
            if model.SpawnMex()[spot] then
                CustomLobbyController.RequestSetSlotClosed(spot, false)
            elseif closed then
                if CustomLobbyController.IsAdaptiveMap() then
                    CustomLobbyController.RequestSetSlotSpawnMex(spot)
                else
                    CustomLobbyController.RequestSetSlotClosed(spot, false)
                end
            else
                CustomLobbyController.RequestSetSlotClosed(spot, true)
            end
            return
        end

        if isHost and (model.GameOptions().AutoTeams or 'none') == 'manual' then
            CustomLobbyController.RequestCycleManualTeam(spot)
            return
        end

        if closed then
            return
        end

        if not occupant then
            if isHost and self.SwapFrom then
                local from = self.SwapFrom
                self:SetSwapFrom(false)
                CustomLobbyController.RequestSwapSlots(from, spot)
            else
                CustomLobbyController.RequestTakeSlot(spot)
            end
            return
        end

        if isHost then
            if not self.SwapFrom then
                self:SetSwapFrom(spot)
            elseif self.SwapFrom == spot then
                self:SetSwapFrom(false)
            else
                local from = self.SwapFrom
                self:SetSwapFrom(false)
                CustomLobbyController.RequestSwapSlots(from, spot)
            end
        end
    end,

    --- Sets (or clears) the host's pending swap source and repaints the markers.
    ---@param self UICustomLobbyMapPreview
    ---@param spot number | false
    SetSwapFrom = function(self, spot)
        self.SwapFrom = spot
        self:OnPlayersChanged()
    end,
}

--#endregion

---@param parent Control
---@param options? UICustomLobbyMapPreviewOptions
---@return UICustomLobbyMapPreview
Create = function(parent, options)
    return CustomLobbyMapPreview(parent, options)
end
