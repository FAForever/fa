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

-- A reusable map-preview *surface*: the scenario's map texture plus its overlays — start
-- spots, resource deposits (mass / hydrocarbon), prebuilt wrecks, civilians, and the terrain masks a
-- map ships (water / cliffs / buildable) — placed at the right spots with aspect-correct maths. It is deliberately chrome-free: no title or border.
-- Owners wrap it and add their own decoration — `CustomLobbyMapPreview` adds the backdrop
-- frame (and the map-select dialog layers a title bar on top of that).
--
-- It exists so the two preview consumers share ONE implementation of the fiddly bits — the
-- texture-leak-safe icon sharing, the aspect-correct positioning, the three-phase init — rather
-- than each maintaining a copy that drifts (and re-learns the same engine gotchas).
--
-- Memory: the resource/wreck icons load their texture ONCE into hidden template bitmaps and
-- every marker shares it via `ShareTextures` (the engine never frees per-bitmap textures — see
-- mapselect/CLAUDE.md). The map texture itself is one `MapPreview`; don't instantiate this
-- control per list row.
--
-- Spawn appearance is the owner's choice via the `CreateSpawnIcon` option: a bound
-- `CustomLobbyMapPreview` passes faction icons, the picker passes numbered dots (the
-- default). A spawn icon may implement `:Update(data)` / `:Reset()`; the surface calls `Update`
-- with `SetSpawnData()[index]` when present, else `Reset` — so faction icons hide on empty
-- spots while numbered dots (no Update/Reset) stay shown.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local MapPreview = import("/lua/ui/controls/mappreview.lua").MapPreview
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

local MassIcon = "/game/build-ui/icon-mass_bmp.dds"
local EnergyIcon = "/game/build-ui/icon-energy_bmp.dds"
local WreckIcon = "/scx_menu/lan-game-lobby/mappreview/wreckage.dds"

local CivilianColor = import("/lua/gamecolors.lua").GameColors.CivilianArmyColor

local ResourceIconSize = 10
local WreckIconSize = 11
local CivilianIconSize = 9
local SpawnDotSize = 18

--- What can be shown over the map. The last three are terrain masks: textures of the map itself.
---@alias UICustomLobbyOverlay 'spawns' | 'resources' | 'wrecks' | 'civilians' | 'water' | 'cliffs' | 'buildable'

--- Which field of `UICustomLobbyScenarioMasks` holds each mask overlay's texture.
local MaskFields = { water = 'Water', cliffs = 'Cliffs', buildable = 'Buildable' }

--- The sign for civilians, as a building of theirs looks on the game's zoomed out map: a square in the
--- colour of the civilian army with a black edge.
---@param parent Control
---@param size number     # unscaled
---@return Bitmap
function CreateCivilianIcon(parent, size)
    local icon = UIUtil.CreateBitmapColor(parent, Style.Color.Black)
    icon:DisableHitTest()
    Layouter(icon):Width(size):Height(size):End()
    local fill = UIUtil.CreateBitmapColor(icon, CivilianColor)
    fill:DisableHitTest()
    Layouter(fill):FillFixedBorder(icon, 1):Over(icon, 1):End()
    return icon
end

---@class UICustomLobbyScenarioPreviewOptions
---@field CreateSpawnIcon? fun(surface: Control, index: number): Control   # defaults to a numbered dot

---@class UICustomLobbyScenarioPreview : Group
---@field Trash TrashBag
---@field MarkerTrash TrashBag                  # resource + wreck icons (rebuilt on SetScenario)
---@field SpawnTrash TrashBag                   # spawn icons (rebuilt on SetScenario / SetSpawnData)
---@field Preview MapPreview
---@field MassTemplate Bitmap                   # hidden; resource markers share its texture
---@field EnergyTemplate Bitmap
---@field WreckTemplate Bitmap
---@field MaskBitmaps table<UICustomLobbyOverlay, Bitmap>
---@field SpawnIcons table<number, Control>
---@field ResourceIcons Control[]
---@field WreckIcons Control[]
---@field CivilianIcons Control[]
---@field Shown table<UICustomLobbyOverlay, boolean>
---@field ScenarioInfo? UILobbyScenarioInfo
---@field Markers? UICustomLobbyScenarioMarkers  # extracted save bits (spawns + mass/hydro/wreck/civilian points)
---@field Masks? UICustomLobbyScenarioMasks
---@field SpawnData table<number, any>          # per-start-spot data handed to spawn icons' :Update
---@field CreateSpawnIcon fun(surface: Control, index: number): Control
---@field Ready boolean                         # true once laid out by the parent; gates geometry reads
local CustomLobbyScenarioPreview = ClassUI(Group) {

    ---@param self UICustomLobbyScenarioPreview
    ---@param parent Control
    ---@param options? UICustomLobbyScenarioPreviewOptions
    __init = function(self, parent, options)
        Group.__init(self, parent, "CustomLobbyScenarioPreview")

        options = options or {}

        self.Trash = TrashBag()
        self.MarkerTrash = self.Trash:Add(TrashBag())
        self.SpawnTrash = self.Trash:Add(TrashBag())

        self.SpawnIcons = {}
        self.ResourceIcons = {}
        self.WreckIcons = {}
        self.CivilianIcons = {}

        self.Shown = {
            spawns = true, resources = true, wrecks = true, civilians = true,
            water = false, cliffs = false, buildable = false,
        }

        self.ScenarioInfo = nil
        self.Markers = nil
        self.Masks = nil
        self.SpawnData = {}
        self.Ready = false

        self.CreateSpawnIcon = options.CreateSpawnIcon or function(surface, index)
            return self:CreateNumberedDot(index)
        end

        self.Preview = MapPreview(self)

        -- the terrain masks lie over the map texture and under the markers
        self.MaskBitmaps = {}
        for kind in MaskFields do
            local mask = Bitmap(self)
            mask:DisableHitTest()
            mask:Hide()
            self.MaskBitmaps[kind] = mask
        end

        self.MassTemplate = self:CreateTemplateBitmap(MassIcon)
        self.EnergyTemplate = self:CreateTemplateBitmap(EnergyIcon)
        self.WreckTemplate = self:CreateTemplateBitmap(WreckIcon)
    end,

    ---@param self UICustomLobbyScenarioPreview
    __post_init = function(self)
        Layouter(self.Preview):Fill(self):End()
        for _, mask in self.MaskBitmaps do
            Layouter(mask):Fill(self.Preview):End()
            mask.Depth:Set(function() return self.Preview.Depth() + 1 end)
        end

        -- our PARENT sizes us after this returns, so self.Preview.Width() isn't concrete yet;
        -- defer the first render a frame, then let SetScenario/SetSpawnData drive updates
        self.Trash:Add(ForkThread(
            function()
                WaitFrames(1)
                if IsDestroyed(self) then
                    return
                end
                self.Ready = true
                self:Render()
            end
        ))
    end,

    ---@param self UICustomLobbyScenarioPreview
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,

    ---------------------------------------------------------------------------
    --#region Public API

    --- Renders a scenario: map texture + resource/wreck/spawn overlays. Pass the already-loaded info
    --- and the extracted markers (the owner gets them from the catalog / scenario model — the surface
    --- never touches the raw save). A nil info clears the surface.
    ---@param self UICustomLobbyScenarioPreview
    ---@param scenarioInfo? UILobbyScenarioInfo
    ---@param markers? UICustomLobbyScenarioMarkers
    ---@param masks? UICustomLobbyScenarioMasks
    SetScenario = function(self, scenarioInfo, markers, masks)
        self.ScenarioInfo = scenarioInfo
        self.Markers = markers
        self.Masks = masks
        if self.Ready then
            self:Render()
        end
    end,

    --- Updates the per-start-spot spawn data (e.g. seated players' factions) and refreshes just
    --- the spawn icons against the already-loaded scenario — no map reload.
    ---@param self UICustomLobbyScenarioPreview
    ---@param spawnData table<number, any>
    SetSpawnData = function(self, spawnData)
        self.SpawnData = spawnData or {}
        if self.Ready and self.ScenarioInfo and self.Markers then
            self:RenderSpawns()
        end
    end,

    --- Shows/hides an overlay.
    ---@param self UICustomLobbyScenarioPreview
    ---@param kind UICustomLobbyOverlay
    ---@param visible boolean
    SetOverlayVisible = function(self, kind, visible)
        self.Shown[kind] = visible
        self:ApplyVisibility()
    end,

    --- Clears the texture + all overlays (no scenario shown).
    ---@param self UICustomLobbyScenarioPreview
    Clear = function(self)
        self:SetScenario(nil)
    end,

    --#endregion

    ---------------------------------------------------------------------------
    --#region Rendering (private)

    ---@param self UICustomLobbyScenarioPreview
    Render = function(self)
        self.MarkerTrash:Destroy()
        self.ResourceIcons = {}
        self.WreckIcons = {}
        self.CivilianIcons = {}
        self:LoadMasks()

        local info = self.ScenarioInfo
        if not info then
            self.SpawnTrash:Destroy()
            self.SpawnIcons = {}
            self.Preview:ClearTexture()
            self:ApplyVisibility()
            return
        end

        if not self.Preview:SetTexture(info.preview) then
            self.Preview:SetTextureFromMap(info.map)
        end

        if self.Markers and info.size then
            self.ResourceIcons = self:BuildMarkers(self.Markers.MassPoints, self.MassTemplate, ResourceIconSize)
            for _, icon in self:BuildMarkers(self.Markers.HydroPoints, self.EnergyTemplate, ResourceIconSize) do
                table.insert(self.ResourceIcons, icon)
            end
            self.WreckIcons = self:BuildMarkers(self.Markers.Wrecks, self.WreckTemplate, WreckIconSize)
            for index, point in self.Markers.Civilians do
                local icon = self.MarkerTrash:Add(CreateCivilianIcon(self, CivilianIconSize))
                icon.Depth:Set(function() return self.Preview.Depth() + 5 end)
                self:PlaceMarker(icon, info.size[1], info.size[2], point[1], point[2])
                self.CivilianIcons[index] = icon
            end
        end
        self:RenderSpawns()
        self:ApplyVisibility()
    end,

    --- Rebuilds only the spawn icons (resources/wrecks untouched).
    ---@param self UICustomLobbyScenarioPreview
    RenderSpawns = function(self)
        self.SpawnTrash:Destroy()
        self.SpawnIcons = {}

        local info = self.ScenarioInfo
        if not (info and self.Markers and info.size) then
            return
        end

        local positions = self.Markers.Spawns
        if not positions then
            return
        end

        for index, position in positions do
            local icon = self.SpawnTrash:Add(self.CreateSpawnIcon(self, index))
            icon.Depth:Set(function() return self.Preview.Depth() + 10 end)
            self:PlaceMarker(icon, info.size[1], info.size[2], position[1], position[2])

            local data = self.SpawnData[index]
            if data ~= nil and icon.Update then
                icon:Update(data)
            elseif icon.Reset then
                icon:Reset()
            end

            self.SpawnIcons[index] = icon
        end

        if not self.Shown.spawns then
            self:ApplyVisibility()
        end
    end,

    --- Loads the scenario's mask textures (`ApplyVisibility` hides the masks a map doesn't have).
    ---@param self UICustomLobbyScenarioPreview
    LoadMasks = function(self)
        for kind, mask in self.MaskBitmaps do
            local texture = self.Masks and self.Masks[MaskFields[kind]]
            if texture then
                mask:SetTexture(texture)
            end
        end
    end,

    --- Places one icon on each of `points`.
    ---@param self UICustomLobbyScenarioPreview
    ---@param points Vector2[]
    ---@param template Bitmap
    ---@param iconSize number
    ---@return Bitmap[]
    BuildMarkers = function(self, points, template, iconSize)
        local size = self.ScenarioInfo.size
        local icons = {}
        for _, point in points do
            local icon = self.MarkerTrash:Add(self:CreateMarkerIcon(template, iconSize))
            self:PlaceMarker(icon, size[1], size[2], point[1], point[2])
            table.insert(icons, icon)
        end
        return icons
    end,

    --- Shows/hides each overlay group per its flag. Spawn icons that override Show (e.g. the
    --- faction icon hides itself with no faction) keep their own logic.
    ---@param self UICustomLobbyScenarioPreview
    ApplyVisibility = function(self)
        local function setVisible(icons, visible)
            for _, icon in icons do
                if visible then
                    icon:Show()
                else
                    icon:Hide()
                end
            end
        end
        setVisible(self.SpawnIcons, self.Shown.spawns)
        setVisible(self.ResourceIcons, self.Shown.resources)
        setVisible(self.WreckIcons, self.Shown.wrecks)
        setVisible(self.CivilianIcons, self.Shown.civilians)
        for kind, mask in self.MaskBitmaps do
            setVisible({ mask }, self.Shown[kind] and self.Masks and self.Masks[MaskFields[kind]])
        end
    end,

    --#endregion

    ---------------------------------------------------------------------------
    --#region Icon factories (private)

    --- The default spawn icon: a small numbered dot.
    ---@param self UICustomLobbyScenarioPreview
    ---@param index number
    ---@return Group
    CreateNumberedDot = function(self, index)
        local dot = Group(self)
        dot:DisableHitTest()

        local bg = Bitmap(dot)
        bg:SetSolidColor(Style.Color.Marker)
        bg:DisableHitTest()

        local label = UIUtil.CreateText(dot, tostring(index), Style.Size.Small, Style.Font.Body)
        label:DisableHitTest()

        Layouter(dot):Width(SpawnDotSize):Height(SpawnDotSize):End()
        Layouter(bg):Fill(dot):End()
        Layouter(label):AtCenterIn(dot):End()
        return dot
    end,

    --- Loads an overlay texture once into a hidden template bitmap that markers share from.
    --- Given a dummy position (unanchored Left/Right are circular) and locked hidden so a parent
    --- Show() can't reveal it.
    ---@param self UICustomLobbyScenarioPreview
    ---@param texture FileName
    ---@return Bitmap
    CreateTemplateBitmap = function(self, texture)
        local template = UIUtil.CreateBitmap(self, texture)
        template:DisableHitTest()
        Layouter(template):Left(0):Top(0):Width(8):Height(8):End()
        template:Hide()
        template.OnHide = function(control, hidden)
            return true
        end
        return template
    end,

    --- A small marker sharing its texture with a template (loaded once).
    ---@param self UICustomLobbyScenarioPreview
    ---@param template Bitmap
    ---@param size number
    ---@return Bitmap
    CreateMarkerIcon = function(self, template, size)
        local icon = UIUtil.CreateBitmapColor(self, Style.Color.White)
        icon:DisableHitTest()
        Layouter(icon):Width(size):Height(size):End()
        icon:ShareTextures(template)
        icon.Depth:Set(function() return self.Preview.Depth() + 5 end)
        return icon
    end,

    --- Positions an overlay control over the preview at a map coordinate (aspect-correct).
    ---@param self UICustomLobbyScenarioPreview
    ---@param icon Control
    ---@param mapWidth number
    ---@param mapHeight number
    ---@param px number
    ---@param pz number
    PlaceMarker = function(self, icon, mapWidth, mapHeight, px, pz)
        local size = self.Preview.Width()
        local xOffset, xFactor, yOffset, yFactor = 0, 1, 0, 1
        if mapWidth > mapHeight then
            local ratio = mapHeight / mapWidth
            yOffset = ((size / ratio) - size) / 4
            yFactor = ratio
        else
            local ratio = mapWidth / mapHeight
            xOffset = ((size / ratio) - size) / 4
            xFactor = ratio
        end

        local x = xOffset + (px / mapWidth) * (size - 2) * xFactor
        local z = yOffset + (pz / mapHeight) * (size - 2) * yFactor

        icon.Left:Set(function() return self.Preview.Left() + x - 0.5 * icon.Width() end)
        icon.Top:Set(function() return self.Preview.Top() + z - 0.5 * icon.Height() end)
    end,

    --#endregion
}

---@param parent Control
---@param options? UICustomLobbyScenarioPreviewOptions
---@return UICustomLobbyScenarioPreview
Create = function(parent, options)
    return CustomLobbyScenarioPreview(parent, options)
end
