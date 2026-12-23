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
-- shared CustomLobbyScenarioPreview surface, plus the faction spawn icon (the local
-- `MapPreviewSpawn`). Both preview consumers use this one component, so they look identical:
--
--   * In the lobby — created with `Bound = true`. It subscribes to the derived scenario model
--     (CustomLobbyScenarioDerivedModel) and renders the resolved scenario automatically (hand info + markers
--     to the surface, show/hide). The model loads + dedups, so a launch-info rebroadcast of the same
--     map doesn't reload; per-slot faction-icon spawns refresh as players take/swap/recolour (no map
--     reload).
--
--   * In the map-select dialog — created unbound (the default). No model wiring, numbered-dot spawns
--     (the surface default); the owner drives the preview itself through `self.Surface`
--     (`SetScenario` / `SetSpawnData` / `SetOverlayVisible` / `Clear`) to show the browse candidate,
--     and anchors its own overlays (name bar, info, …) to `self.Surface`.
--
-- Layout: the backdrop and the surface fill this group; the owner frames it (`Style.Frame`).
--
-- The texture / overlay / positioning work all lives in the surface — see CustomLobbyScenarioPreview.lua.

local UIUtil = import("/lua/ui/uiutil.lua")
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
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

local BackdropColor = Style.Color.Black

--------------------------------------------------------------------------------------------------
--#region Spawn marker

-- A start-position marker on the lobby's map (bound previews only; the map-select dialog keeps the
-- surface's numbered dots). It is a small tag with a black edge, so it reads on any map:
--   * a seated player - their faction on a dark plate, and beside it their team's number on a field in
--     their colour (without a team the field is only a strip of the colour);
--   * an open spot    - the spot's number (click it to sit there);
--   * a closed spot   - the same, dimmed; a spawn-mex spot (adaptive maps) - the mass icon;
--   * under the manual AutoTeams mode, an open spot's team ("T1".."T6") instead of the number;
--   * the spot the host picked to swap from - with a gold edge.
-- Clicks go to the owning map preview (`OnSpawnPressed`), which decides what they mean.

local MarkerHeight = 16         -- with the edge of one pixel
local PlateWidth = 14           -- the faction or the spot's number
local ManualWidth = 18          -- "T1"
local TeamWidth, StripWidth = 10, 3
local FactionSize = 14
local MexSize = 10

local FactionIconPaths = {
    "/textures/ui/common/faction_icon-sm/uef_ico.dds",
    "/textures/ui/common/faction_icon-sm/aeon_ico.dds",
    "/textures/ui/common/faction_icon-sm/cybran_ico.dds",
    "/textures/ui/common/faction_icon-sm/seraphim_ico.dds",
}
-- a player who picked several factions gets one of them at launch
local RandomFactionIconPath = "/textures/ui/common/faction_icon-sm/random_ico.dds"
local SpawnMexIcon = "/game/build-ui/icon-mass_bmp.dds"

--- Black or white, whichever reads better on `color`.
---@param color Color
---@return Color
local function TextOn(color)
    local function channel(from)
        return tonumber(string.sub(color, from, from + 1), 16) or 0
    end
    local brightness = 0.299 * channel(3) + 0.587 * channel(5) + 0.114 * channel(7)
    return brightness > 110 and Style.Color.Black or Style.Color.White
end

--- What a spawn marker shows (built by the map preview's `GatherSpawnData`).
---@class UICustomLobbySpawnMarkerData
---@field Faction? number      # the seated player's faction (nil = nobody sits here)
---@field Color? number        # the seated player's colour, an index into the game's player colours
---@field Closed boolean
---@field SpawnMex boolean
---@field Team? number         # manual AutoTeams: the spot's team (backend numbering), else nil
---@field DisplayTeam? number  # the seated player's effective team, 1-based (Story L192), nil = none
---@field Selected boolean     # the host's pending swap source

---@class UICustomLobbyMapPreviewSpawn : Group
---@field Index number
---@field Owner UICustomLobbyMapPreview
---@field Edge Bitmap
---@field Plate Bitmap
---@field Icon Bitmap
---@field Label Text           # the spot's number, or its team under manual teams
---@field TeamField Bitmap     # in the player's colour
---@field TeamLabel Text
---@field Hit Bitmap           # transparent click area on top (a Group itself gets no mouse events)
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
        self.Hovered = false
        self.Data = false

        self.Edge = Bitmap(self)
        self.Plate = Bitmap(self)
        self.Icon = Bitmap(self)
        self.TeamField = Bitmap(self)
        self.Label = UIUtil.CreateText(self, tostring(index), Style.Size.Tiny, Style.Font.Body)
        self.TeamLabel = UIUtil.CreateText(self, "", Style.Size.Small, Style.Font.Body)
        for _, part in { self.Edge, self.Plate, self.Icon, self.TeamField, self.Label, self.TeamLabel } do
            part:DisableHitTest()
        end

        self.Hit = Bitmap(self)
        self.Hit:SetSolidColor(Style.Color.Transparent)
        self.Hit.HandleEvent = function(control, event)
            return self:OnMarkerEvent(event)
        end
    end,

    ---@param self UICustomLobbyMapPreviewSpawn
    ---@param parent Control
    __post_init = function(self, parent)
        Layouter(self):Width(PlateWidth + 2):Height(MarkerHeight):End()
        Layouter(self.Edge):Fill(self):Over(self, 1):End()
        Layouter(self.TeamField):AtRightIn(self, 1):AtTopIn(self, 1):Width(0):Height(MarkerHeight - 2):Over(self, 2):End()
        Layouter(self.Plate):AtLeftIn(self, 1):AtTopIn(self, 1):Width(PlateWidth):Height(MarkerHeight - 2):Over(self, 2):End()
        Layouter(self.Icon):AtCenterIn(self.Plate):Width(FactionSize):Height(FactionSize):Over(self, 3):End()
        Layouter(self.Label):AtCenterIn(self.Plate, Style.TextDrop):Over(self, 3):End()
        Layouter(self.TeamLabel):AtCenterIn(self.TeamField, Style.TextDrop):Over(self, 3):End()
        Layouter(self.Hit):Fill(self):Over(self, 4):End()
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

        local plateWidth, teamWidth = PlateWidth, 0
        self.Label:SetText("")
        self.TeamLabel:SetText("")
        self.Icon:Hide()
        if data.Faction then
            self.Plate:SetSolidColor(Style.Color.MarkerPlate)
            self:SetIcon(FactionIconPaths[data.Faction] or RandomFactionIconPath, FactionSize)

            local color = GameColors.PlayerColors[data.Color or 1] or Style.Color.TextMuted
            self.TeamField:SetSolidColor(color)
            teamWidth = data.DisplayTeam and TeamWidth or StripWidth
            if data.DisplayTeam then
                self.TeamLabel:SetText(tostring(data.DisplayTeam))
                self.TeamLabel:SetColor(TextOn(color))
            end
        elseif data.SpawnMex then
            self.Plate:SetSolidColor(Style.Color.MarkerPlate)
            self:SetIcon(SpawnMexIcon, MexSize)
        else
            local text = tostring(self.Index)
            if data.Team then
                text = (data.Team > 1) and ("T" .. (data.Team - 1)) or "-"
                plateWidth = ManualWidth
            end
            self.Plate:SetSolidColor(data.Closed and Style.Color.MarkerMuted or Style.Color.Marker)
            self.Label:SetText(text)
            self.Label:SetColor(data.Closed and Style.Color.TextMuted or Style.Color.TextBright)
        end
        LayoutHelpers.SetWidth(self.Plate, plateWidth)
        LayoutHelpers.SetWidth(self.TeamField, teamWidth)
        LayoutHelpers.SetWidth(self, plateWidth + teamWidth + 2)
        self:PaintEdge()
    end,

    ---@param self UICustomLobbyMapPreviewSpawn
    ---@param texture FileName
    ---@param size number
    SetIcon = function(self, texture, size)
        self.Icon:SetTexture(UIUtil.UIFile(texture))
        LayoutHelpers.SetDimensions(self.Icon, size, size)
        self.Icon:Show()
    end,

    --- The edge tells the cursor and the pending swap.
    ---@param self UICustomLobbyMapPreviewSpawn
    PaintEdge = function(self)
        local data = self.Data
        local color = Style.Color.Black
        if data and data.Selected then
            color = Style.Color.Gold
        elseif self.Hovered then
            color = Style.Color.White
        elseif data and data.Closed and not data.SpawnMex then
            color = Style.Color.Transparent
        end
        self.Edge:SetSolidColor(color)
    end,

    --- The surface's overlay toggle (and a parent's Show cascade) must not reveal a marker that has
    --- nothing to show, nor parts the current state hides.
    ---@param self UICustomLobbyMapPreviewSpawn
    Show = function(self)
        self:Paint()
    end,

    ---@param self UICustomLobbyMapPreviewSpawn
    ---@param event KeyEvent
    ---@return boolean
    OnMarkerEvent = function(self, event)
        if self.Owner then
            self.Owner:TrackHover(event)
        end
        if event.Type == 'MouseEnter' or event.Type == 'MouseExit' then
            self.Hovered = event.Type == 'MouseEnter'
            self:PaintEdge()
            return true
        elseif event.Type == 'ButtonPress' then
            if self.Owner and self.Data then
                self.Owner:OnSpawnPressed(self.Index, event.Modifiers.Right and true or false)
            end
            return true
        end
        return false
    end,
}

--#endregion

--------------------------------------------------------------------------------------------------
--#region Map preview

---@class UICustomLobbyMapPreviewOptions
---@field Bound? boolean   # subscribe to the launch model + use faction-icon spawns (default false)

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

        -- the shared surface; faction-icon spawns when bound, numbered dots (the default) otherwise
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
        -- faction changes don't reload the map). The model dedups by file, so a launch-info rebroadcast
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

    --- (Bound only) A slot changed: refresh the surface's spawn data (faction by start spot).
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

        -- the effective team per seated spot, for the marker's team field (Story L192): a binary AutoTeams
        -- side, pvsai by player type, the manual team, else the player's own team pick.
        local mode = CustomLobbyRules.AutoTeamMode(options)
        local resolver, resolved = nil, false
        if mode and not CustomLobbyRules.IsPlayerTypeMode(mode) then
            resolver, resolved = CustomLobbyRules.BuildSideResolver(mode, CustomLobbyScenarioDerivedModel.GetScenario())
        end

        local players = {}
        for slot = 1, CustomLobbyLaunchModel.MaxSlots do
            local player = model.Players[slot]()
            if player then
                local spot = player.StartSpot or slot
                players[spot] = player
            end
        end

        --- The 1-based team to badge at `spot` (nil = no meaningful team to show).
        local function DisplayTeam(spot)
            local player = players[spot]
            if not player then
                return nil
            end
            if mode then
                if CustomLobbyRules.IsPlayerTypeMode(mode) then
                    return player.Human and 1 or 2
                end
                return (resolved and resolver and resolver(spot)) or nil
            elseif manual then
                local team = manualTeams[spot]
                return (team and team > 1) and (team - 1) or nil
            end
            return (player.Team and player.Team > 1) and (player.Team - 1) or nil
        end

        local data = {}
        for spot = 1, session.SlotCount() do
            data[spot] = {
                Faction = players[spot] and players[spot].Faction,
                Color = players[spot] and players[spot].PlayerColor,
                Closed = closed[spot] and true or false,
                SpawnMex = (closed[spot] and spawnMex[spot]) and true or false,
                Team = (manual and not closed[spot]) and (manualTeams[spot] or 1) or nil,
                DisplayTeam = DisplayTeam(spot),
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
