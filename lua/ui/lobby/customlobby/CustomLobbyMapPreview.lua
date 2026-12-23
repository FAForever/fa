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
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

local BackdropColor = Style.Color.Black
local SpawnIconSize = 32
local SpawnDotSize = 18

--------------------------------------------------------------------------------------------------
--#region Spawn marker

-- A start-position marker on the lobby's map (bound previews only; the map-select dialog keeps the
-- surface's numbered dots). It shows what the spot is:
--   * a seated player - their faction icon;
--   * an open spot    - a small square with the spot number (click it to sit there);
--   * a closed spot   - a dimmed square; a spawn-mex spot (adaptive maps) - the mass icon;
--   * under the manual AutoTeams mode, the spot's team ("T1".."T6") instead of the number;
--   * the spot the host picked to swap from - highlighted gold.
-- Clicks go to the owning map preview (`OnSpawnPressed`), which decides what they mean.

local MarkerOpenColor = Style.Color.Marker
local MarkerClosedColor = Style.Color.MarkerMuted
local MarkerSelectedColor = Style.Color.Gold
local MarkerTextColor = Style.Color.TextBright
local MarkerClosedTextColor = Style.Color.TextMuted

local FactionIconPaths = {
    "/textures/ui/common/faction_icon-lg/uef_med.dds",
    "/textures/ui/common/faction_icon-lg/aeon_med.dds",
    "/textures/ui/common/faction_icon-lg/cybran_med.dds",
    "/textures/ui/common/faction_icon-lg/seraphim_med.dds",
}
-- a player who picked several factions gets one of them at launch
local RandomFactionIconPath = "/textures/ui/common/faction_icon-sm/random_ico.dds"
local SpawnMexIcon = "/game/build-ui/icon-mass_bmp.dds"

--- What a spawn marker shows (built by the map preview's `GatherSpawnData`).
---@class UICustomLobbySpawnMarkerData
---@field Faction? number      # the seated player's faction (nil = nobody sits here)
---@field Closed boolean
---@field SpawnMex boolean
---@field Team? number         # manual AutoTeams: the spot's team (backend numbering), else nil
---@field DisplayTeam? number  # the seated player's effective team (1-based) for the corner badge (Story L192), nil = none
---@field Selected boolean     # the host's pending swap source

---@class UICustomLobbyMapPreviewSpawn : Group
---@field Index number
---@field Owner UICustomLobbyMapPreview
---@field Dot Bitmap
---@field Icon Bitmap
---@field Label Text
---@field TeamBadge Text       # small team-number badge in the corner of a seated spot (Story L192)
---@field Hit Bitmap           # transparent click area on top (a Group itself gets no mouse events)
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

        self.Dot = Bitmap(self)
        self.Dot:SetSolidColor(MarkerOpenColor)
        self.Dot:DisableHitTest()

        self.Icon = Bitmap(self)
        self.Icon:DisableHitTest()

        self.Label = UIUtil.CreateText(self, tostring(index), Style.Size.Tiny, Style.Font.Body)
        self.Label:SetColor(MarkerTextColor)
        self.Label:DisableHitTest()

        -- a small team-number badge pinned to the corner of a seated spot (Story L192). White with a
        -- drop shadow so it reads over any faction icon.
        self.TeamBadge = UIUtil.CreateText(self, "", Style.Size.Tiny, Style.Font.Body)
        self.TeamBadge:SetColor(Style.Color.White)
        self.TeamBadge:SetDropShadow(true)
        self.TeamBadge:DisableHitTest()
        self.TeamBadge:Hide()

        self.Hit = Bitmap(self)
        self.Hit:SetSolidColor(Style.Color.Transparent)
        self.Hit.HandleEvent = function(control, event)
            return self:OnMarkerEvent(event)
        end
    end,

    ---@param self UICustomLobbyMapPreviewSpawn
    ---@param parent Control
    __post_init = function(self, parent)
        Layouter(self):Width(SpawnIconSize):Height(SpawnIconSize):End()
        Layouter(self.Icon):Fill(self):End()
        Layouter(self.Dot):AtCenterIn(self):Width(SpawnDotSize):Height(SpawnDotSize):End()
        Layouter(self.Label):AtCenterIn(self.Dot):End()
        Layouter(self.TeamBadge):AtLeftTopIn(self, 1, 0):End()
        self.TeamBadge.Depth:Set(function() return self.Icon.Depth() + 2 end)
        Layouter(self.Hit):Fill(self):End()
        self.Hit.Depth:Set(function() return self.Label.Depth() + 1 end)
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

        -- the team-number badge rides a seated spot (Story L192); hidden on empty / closed spots
        if data.Faction and data.DisplayTeam then
            self.TeamBadge:SetText(tostring(data.DisplayTeam))
            self.TeamBadge:Show()
        else
            self.TeamBadge:Hide()
        end

        local factionIcon = data.Faction and (FactionIconPaths[data.Faction] or RandomFactionIconPath)
        if factionIcon then
            self.Icon:SetTexture(UIUtil.UIFile(factionIcon))
            self.Icon:Show()
            self.Icon:SetAlpha(data.Selected and 0.5 or 1.0)
        elseif data.SpawnMex then
            self.Icon:SetTexture(UIUtil.UIFile(SpawnMexIcon))
            self.Icon:Show()
            self.Icon:SetAlpha(1.0)
        else
            self.Icon:Hide()
        end

        -- the square: always for an empty spot, and for a seated one only to carry the manual team
        -- or the swap highlight
        local text = tostring(self.Index)
        if data.Team then
            text = (data.Team > 1) and ("T" .. (data.Team - 1)) or "-"
        end
        local showDot = (not data.Faction) or data.Team or data.Selected
        if data.SpawnMex then
            showDot = false
        end
        if showDot then
            self.Dot:Show()
            self.Label:Show()
            self.Label:SetText(text)
            if data.Selected then
                self.Dot:SetSolidColor(MarkerSelectedColor)
                self.Label:SetColor(Style.Color.Black)
            elseif data.Closed then
                self.Dot:SetSolidColor(MarkerClosedColor)
                self.Label:SetColor(MarkerClosedTextColor)
            else
                self.Dot:SetSolidColor(MarkerOpenColor)
                self.Label:SetColor(MarkerTextColor)
            end
        else
            self.Dot:Hide()
            self.Label:Hide()
        end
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
        if event.Type == 'MouseEnter' then
            self.Icon:SetAlpha(0.6)
            return true
        elseif event.Type == 'MouseExit' then
            self.Icon:SetAlpha((self.Data and self.Data.Selected and self.Data.Faction) and 0.5 or 1.0)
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

        -- the effective team per seated spot, for the corner badge (Story L192): a binary AutoTeams
        -- side, pvsai by player type, the manual team, else the player's own team pick.
        local mode = CustomLobbyRules.AutoTeamMode(options)
        local resolver, resolved = nil, false
        if mode and not CustomLobbyRules.IsPlayerTypeMode(mode) then
            resolver, resolved = CustomLobbyRules.BuildSideResolver(mode, CustomLobbyScenarioDerivedModel.GetScenario())
        end

        local players = {}
        local factions = {}
        for slot = 1, CustomLobbyLaunchModel.MaxSlots do
            local player = model.Players[slot]()
            if player then
                local spot = player.StartSpot or slot
                factions[spot] = player.Faction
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
                Faction = factions[spot],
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
