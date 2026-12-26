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
-- map ships (water / cliffs / buildable) and its slopes as the client paints them — placed at the right spots with aspect-correct maths. It is deliberately chrome-free: no title or border.
-- Owners wrap it and add their own decoration — `CustomLobbyMapPreview` adds the backdrop
-- frame (and the map-select dialog layers a title bar on top of that).
--
-- It exists so the two preview consumers share ONE implementation of the fiddly bits — the
-- texture-leak-safe icon sharing, the aspect-correct positioning, the three-phase init — rather
-- than each maintaining a copy that drifts (and re-learns the same engine gotchas).
--
-- Memory: the engine keeps every texture a `Bitmap` ever loaded, but a `MapPreview` lets go of its own
-- (mapselect/CLAUDE.md has the measurements). So the map and all pictures of a single map that lie over it are
-- `MapPreview`s, which hold a picture only while it shows. The resource/wreck icons load their texture ONCE into
-- hidden template bitmaps and every marker shares it via `ShareTextures`.
--
-- Spawn appearance is the owner's choice via the `CreateSpawnIcon` option: a bound
-- `CustomLobbyMapPreview` passes faction icons, the picker keeps the outline of the ACU (the
-- default). A spawn icon may implement `:Update(data)` / `:Reset()`; the surface calls `Update`
-- with `SetSpawnData()[index]` when present, else `Reset` — so faction icons hide on empty
-- spots while the outlines (no Update/Reset) stay shown.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local MapPreview = import("/lua/ui/controls/mappreview.lua").MapPreview
local CustomLobbyMapSlopes = import("/lua/ui/lobby/customlobby/client/customlobbymapslopes.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

-- the marks on the map, in every even size (scripts/GenerateMapMarkers.py): the engine leaves out pixels when it
-- shrinks an icon, so they are drawn as they are
local MarkerTexture = "/lobby/markers/%s-%d.dds"
local SmallestMarker, LargestMarker = 4, 20      -- in pixels

-- The icons are small dots on the lobby's preview, so that the map stays visible, and grow with the preview.
-- Each has its size on a preview of `SmallPreview` and on one of `LargePreview`.
local SmallPreview, LargePreview = 200, 680
local MassSize = { 4, 10 }
local HydroSize = { 6, 14 }
local WreckSize = { 4, 11 }
local CivilianSize = { 6, 12 }
local SpawnSize = 16         -- as large as its texture
local SpreadSteps = 30       -- at most, to move spawn icons apart

--- What can be shown over the map. The slopes are a picture by the client (`CustomLobbyMapSlopes`), the last three
--- are terrain masks: textures of the map itself.
---@alias UICustomLobbyOverlay 'spawns' | 'resources' | 'wrecks' | 'civilians' | 'slopes' | 'water' | 'cliffs' | 'buildable'

--- Which field of `UICustomLobbyScenarioMasks` holds each mask overlay's texture.
local MaskFields = { water = 'Water', cliffs = 'Cliffs', buildable = 'Buildable' }

--- The overlay each kind of mark belongs to.
---@type table<string, UICustomLobbyOverlay>
local MarkerOverlays = { mass = 'resources', hydro = 'resources', wreck = 'wrecks', civilian = 'civilians' }

--- The ACU as the game's maps show a start position: its outline, over `color` if there is one. The owner sizes it.
---@param parent Control
---@param color? Color | LazyVar<Color>
---@return Group
function CreateACUIcon(parent, color)
    local icon = Group(parent)
    if color then
        local fill = UIUtil.CreateBitmapColor(icon, color)
        Layouter(fill):AtCenterIn(icon):Width(8):Height(10):Over(icon, 1):End()
    end
    local outline = UIUtil.CreateBitmap(icon, '/dialogs/mapselect02/commander_alpha.dds')
    Layouter(outline):Fill(icon):Over(icon, 2):End()
    icon:DisableHitTest(true)
    return icon
end

---@class UICustomLobbyScenarioPreviewOptions
---@field CreateSpawnIcon? fun(surface: Control, index: number): Control   # defaults to the ACU's outline

---@class UICustomLobbyScenarioPreview : Group
---@field Trash TrashBag
---@field MarkerTrash TrashBag                  # resource + wreck icons (rebuilt on SetScenario)
---@field SpawnTrash TrashBag                   # spawn icons (rebuilt on SetScenario / SetSpawnData)
---@field Preview MapPreview
---@field Templates table<FileName, Bitmap>     # hidden, by texture; the markers share it
---@field SizeObserver? LazyVar
---@field Resized boolean                       # drawn anew in the next frame, as the preview got another size
---@field Pictured string | false              # the map whose texture `Preview` has
---@field MaskPictures table<UICustomLobbyOverlay, MapPreview>
---@field MaskFiles table<UICustomLobbyOverlay, FileName | false>    # what each of them has loaded
---@field Slopes MapPreview
---@field SlopesMap LazyVar<string | false>    # the folder of the map whose slopes are shown
---@field SlopesObserver LazyVar
---@field SlopesFile FileName | false
---@field SpawnIcons table<number, Control>
---@field SpawnPlaces { Icon: Control, Position: Vector2 }[]
---@field MarkerSizes string                   # of the marks as they are drawn, see `GatherMarkerSizes`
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
        self.SpawnPlaces = {}
        self.MarkerSizes = ""
        self.ResourceIcons = {}
        self.WreckIcons = {}
        self.CivilianIcons = {}

        self.Shown = {
            spawns = true, resources = true, wrecks = true, civilians = false, slopes = false,
            water = false, cliffs = false, buildable = false,
        }

        self.ScenarioInfo = nil
        self.Markers = nil
        self.Masks = nil
        self.SpawnData = {}
        self.Ready = false

        self.CreateSpawnIcon = options.CreateSpawnIcon or function(surface, index)
            return self:CreateStartSpot()
        end

        self.Preview = MapPreview(self)
        self.Pictured = false

        -- the terrain masks lie over the map texture and under the markers
        self.MaskPictures = {}
        self.MaskFiles = {}
        for kind in MaskFields do
            local mask = MapPreview(self)
            mask:DisableHitTest()
            mask:Hide()
            self.MaskPictures[kind] = mask
            self.MaskFiles[kind] = false
        end

        self.Slopes = MapPreview(self)
        self.Slopes:DisableHitTest()
        self.SlopesFile = false
        -- without a picture it stays hidden, also when the whole preview is shown
        self.Slopes.OnHide = function(_, hidden)
            return not hidden and not self.SlopesFile
        end
        self.Slopes:Hide()
        self.SlopesMap = self.Trash:Add(LazyVarCreate(false))
        local slopesMap = self.SlopesMap
        self.SlopesObserver = self.Trash:Add(LazyVarDerive(
            function() return CustomLobbyMapSlopes.FileOf(slopesMap()) end,
            function(fileLazy) self:ShowSlopes(fileLazy()) end))

        self.Templates = {}
        self.Resized = false
    end,

    ---@param self UICustomLobbyScenarioPreview
    __post_init = function(self)
        Layouter(self.Preview):Fill(self):End()
        for _, mask in self.MaskPictures do
            Layouter(mask):Fill(self.Preview):End()
            mask.Depth:Set(function() return self.Preview.Depth() + 1 end)
        end

        Layouter(self.Slopes):Fill(self.Preview):End()
        self.Slopes.Depth:Set(function() return self.Preview.Depth() + 1 end)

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
                -- the icons are placed for the size the preview has now
                local preview = self.Preview
                local drawn = preview.Width()
                self.SizeObserver = self.Trash:Add(LazyVarDerive(
                    function() return preview.Width() end,
                    function(widthLazy)
                        local width = widthLazy()
                        if width ~= drawn then
                            drawn = width
                            self:RenderResized()
                        end
                    end))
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
        self.MarkerSizes = self:GatherMarkerSizes()

        local info = self.ScenarioInfo
        if not info then
            self.SpawnTrash:Destroy()
            self.SpawnIcons = {}
            self.SpawnPlaces = {}
            self.Preview:ClearTexture()
            self.Pictured = false
            self:ApplyVisibility()
            return
        end

        -- the same map is drawn anew for every new size of the window
        if self.Pictured ~= info.map then
            self.Pictured = info.map
            if not self.Preview:SetTexture(info.preview) then
                self.Preview:SetTextureFromMap(info.map)
            end
        end

        -- a map that is generated to be explored has a placeholder for its picture and keeps the rest to itself
        if self.Markers and info.size and not info.hidePreviewMarkers then
            self.ResourceIcons = self:BuildMarkers(self.Markers.MassPoints, 'mass', MassSize)
            for _, icon in self:BuildMarkers(self.Markers.HydroPoints, 'hydro', HydroSize) do
                table.insert(self.ResourceIcons, icon)
            end
            self.WreckIcons = self:BuildMarkers(self.Markers.Wrecks, 'wreck', WreckSize)
            self.CivilianIcons = self:BuildMarkers(self.Markers.Civilians, 'civilian', CivilianSize, true)
        end
        self:RenderSpawns()
        self:ApplyVisibility()
    end,

    --- Once the preview has its new size the start spots need another distance from each other, and the marks are drawn
    --- anew if they get another size. While a window is dragged or a map zoomed there are many of them.
    ---@param self UICustomLobbyScenarioPreview
    RenderResized = function(self)
        if self.Resized then
            return
        end
        self.Resized = true
        self.Trash:Add(ForkThread(function()
            WaitFrames(1)
            if not IsDestroyed(self) then
                self.Resized = false
                if self:GatherMarkerSizes() ~= self.MarkerSizes then
                    self:Render()
                else
                    self:SpreadSpawns(self.SpawnPlaces)
                end
            end
        end))
    end,

    --- Rebuilds only the spawn icons (resources/wrecks untouched).
    ---@param self UICustomLobbyScenarioPreview
    RenderSpawns = function(self)
        self.SpawnTrash:Destroy()
        self.SpawnIcons = {}
        self.SpawnPlaces = {}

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
            -- each on a level of its own, so that the parts of two of them never mix
            local level = 10 + 5 * index
            icon.Depth:Set(function() return self.Preview.Depth() + level end)
            table.insert(self.SpawnPlaces, { Icon = icon, Position = position })
            icon.Left:Set(0)
            icon.Top:Set(0)

            local data = self.SpawnData[index]
            if data ~= nil and icon.Update then
                icon:Update(data)
            elseif icon.Reset then
                icon:Reset()
            end

            self.SpawnIcons[index] = icon
        end
        self:SpreadSpawns(self.SpawnPlaces)

        if not self.Shown.spawns then
            self:ApplyVisibility()
        end
    end,

    --- Puts the spawn icons on their points, and those that would cover each other beside each other.
    ---@param self UICustomLobbyScenarioPreview
    ---@param spawns { Icon: Control, Position: Vector2 }[]
    SpreadSpawns = function(self, spawns)
        local count = table.getn(spawns)
        if count == 0 then
            return
        end
        local size = self.ScenarioInfo.size
        local width, height = self.Preview.Width(), self.Preview.Height()
        local places = {}      -- the centres, from the preview's corner
        for index, spawn in spawns do
            local x, y = self:PointOnPreview(size[1], size[2], spawn.Position[1], spawn.Position[2])
            places[index] = { Icon = spawn.Icon, Position = spawn.Position, X = x, Y = y, FromX = x, FromY = y }
        end
        for _ = 1, SpreadSteps do
            local moved = false
            for i = 1, count do
                for j = i + 1, count do
                    local a, b = places[i], places[j]
                    local overX = (a.Icon.Width() + b.Icon.Width()) / 2 - math.abs(a.X - b.X)
                    local overY = (a.Icon.Height() + b.Icon.Height()) / 2 - math.abs(a.Y - b.Y)
                    if overX > 0.5 and overY > 0.5 then
                        moved = true
                        -- the shorter way out, half of it for each
                        if overX < overY then
                            local step = (a.X <= b.X and 0.5 or -0.5) * overX
                            a.X, b.X = a.X - step, b.X + step
                        else
                            local step = (a.Y <= b.Y and 0.5 or -0.5) * overY
                            a.Y, b.Y = a.Y - step, b.Y + step
                        end
                    end
                end
            end
            for _, place in places do
                local halfWidth, halfHeight = place.Icon.Width() / 2, place.Icon.Height() / 2
                place.X = math.max(halfWidth, math.min(width - halfWidth, place.X))
                place.Y = math.max(halfHeight, math.min(height - halfHeight, place.Y))
            end
            if not moved then
                break
            end
        end
        for _, place in places do
            self:PlaceMarker(place.Icon, size[1], size[2], place.Position[1], place.Position[2],
                place.X - place.FromX, place.Y - place.FromY)
        end
    end,

    --- Shows the masks that are switched on and that the map has. The others let go of their pictures.
    ---@param self UICustomLobbyScenarioPreview
    UpdateMasks = function(self)
        for kind, mask in self.MaskPictures do
            local file = self.Shown[kind] and self.ScenarioInfo and self.Masks and self.Masks[MaskFields[kind]] or false
            if file ~= self.MaskFiles[kind] then
                self.MaskFiles[kind] = file
                if file then
                    mask:SetTexture(file)
                else
                    mask:ClearTexture()
                end
            end
            if file then
                mask:Show()
            else
                mask:Hide()
            end
        end
    end,

    --- Asks for the slopes of the map once they are wanted. They show when they are there (`SlopesObserver`).
    ---@param self UICustomLobbyScenarioPreview
    UpdateSlopes = function(self)
        local info = self.ScenarioInfo
        local map = self.Shown.slopes and info and CustomLobbyMapSlopes.FolderOf(info.file) or false
        if map then
            CustomLobbyMapSlopes.Request(map)
        end
        if map ~= self.SlopesMap() then
            self.SlopesMap:Set(map)
        end
    end,

    ---@param self UICustomLobbyScenarioPreview
    ---@param file FileName | false
    ShowSlopes = function(self, file)
        self.SlopesFile = file
        if file then
            self.Slopes:SetTexture(file)
            self.Slopes:Show()
        else
            self.Slopes:ClearTexture()
            self.Slopes:Hide()
        end
    end,

    --- How large an icon is on the preview as it is now, in pixels.
    ---@param self UICustomLobbyScenarioPreview
    ---@param sizes { [1]: number, [2]: number }   # on a small and on a large preview
    ---@return number
    MarkerPixels = function(self, sizes)
        local width = self.Preview.Width() / LayoutHelpers.ScaleNumber(1)
        local grown = math.max(0, math.min(1, (width - SmallPreview) / (LargePreview - SmallPreview)))
        local wanted = LayoutHelpers.ScaleNumber(sizes[1] + grown * (sizes[2] - sizes[1]))
        return math.max(SmallestMarker, math.min(LargestMarker, 2 * math.floor(wanted / 2 + 0.5)))
    end,

    --- The sizes of all kinds of marks, to compare. With civilians also about how large the preview is, as more of them
    --- have room on a larger one.
    ---@param self UICustomLobbyScenarioPreview
    ---@return string
    GatherMarkerSizes = function(self)
        local civilians = self.Markers and self.Markers.Civilians
        local room = civilians and civilians[1] and math.floor(self.Preview.Width() / 100) or 0
        return string.format("%d %d %d %d %d", self:MarkerPixels(MassSize), self:MarkerPixels(HydroSize),
            self:MarkerPixels(WreckSize), self:MarkerPixels(CivilianSize), room)
    end,

    --- Places one icon on each of `points`.
    ---@param self UICustomLobbyScenarioPreview
    ---@param points Vector2[]
    ---@param name string                          # of the texture
    ---@param sizes { [1]: number, [2]: number }   # on a small and on a large preview
    ---@param apart? boolean                       # leaves out those that would cover another: of framed squares only the frames would be left
    ---@return Bitmap[]
    BuildMarkers = function(self, points, name, sizes, apart)
        local iconSize = self:MarkerPixels(sizes)
        local template = self:TemplateOf(string.format(MarkerTexture, name, iconSize))
        local size = self.ScenarioInfo.size
        local overlay = MarkerOverlays[name]
        local icons = {}
        local taken = {}

        --- Keeps a mark hidden whose overlay is off, also when the whole preview is shown.
        local function StaysHidden(_, hidden)
            return not hidden and not self.Shown[overlay]
        end

        --- Whether there is room for an icon at `x`, `y`, which it takes then.
        local function TakeRoom(x, y)
            for _, other in taken do
                -- the frames of two neighbours may share a line
                if math.abs(other[1] - x) < iconSize - 1 and math.abs(other[2] - y) < iconSize - 1 then
                    return false
                end
            end
            table.insert(taken, { x, y })
            return true
        end

        for _, point in points do
            if not apart or TakeRoom(self:PointOnPreview(size[1], size[2], point[1], point[2])) then
                local icon = self.MarkerTrash:Add(self:CreateMarkerIcon(template, iconSize))
                icon.OnHide = StaysHidden
                self:PlaceMarker(icon, size[1], size[2], point[1], point[2])
                table.insert(icons, icon)
            end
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
        self:UpdateSlopes()
        setVisible({ self.Slopes }, self.SlopesFile)
        self:UpdateMasks()
    end,

    --#endregion

    ---------------------------------------------------------------------------
    --#region Icon factories (private)

    --- The default spawn icon: the outline of the ACU, which is what an open seat has on the lobby's map.
    ---@param self UICustomLobbyScenarioPreview
    ---@return Control
    CreateStartSpot = function(self)
        local spot = CreateACUIcon(self)
        Layouter(spot):Width(SpawnSize):Height(SpawnSize):End()
        return spot
    end,

    --- The hidden bitmap with a texture, which is loaded on the first use.
    ---@param self UICustomLobbyScenarioPreview
    ---@param texture FileName
    ---@return Bitmap
    TemplateOf = function(self, texture)
        local template = self.Templates[texture]
        if not template then
            template = self:CreateTemplateBitmap(texture)
            self.Templates[texture] = template
        end
        return template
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
    ---@param size number     # in pixels
    ---@return Bitmap
    CreateMarkerIcon = function(self, template, size)
        -- a plain colour, not the theme's: when that changed it would paint over the shared texture
        local icon = UIUtil.CreateBitmapColor(self, 'ffffffff')
        icon:DisableHitTest()
        icon.Width:Set(size)
        icon.Height:Set(size)
        icon:ShareTextures(template)
        icon.Depth:Set(function() return self.Preview.Depth() + 5 end)
        return icon
    end,

    --- Where a map coordinate is on the preview, from its corner (aspect-correct).
    ---@param self UICustomLobbyScenarioPreview
    ---@param mapWidth number
    ---@param mapHeight number
    ---@param px number
    ---@param pz number
    ---@return number x
    ---@return number y
    PointOnPreview = function(self, mapWidth, mapHeight, px, pz)
        local size = self.Preview.Width()
        local xOffset, xFactor, yOffset, yFactor = 0, 1, 0, 1
        if mapWidth > mapHeight then
            local ratio = mapHeight / mapWidth
            yOffset = size * (1 - ratio) / 2
            yFactor = ratio
        else
            local ratio = mapWidth / mapHeight
            xOffset = size * (1 - ratio) / 2
            xFactor = ratio
        end

        return xOffset + (px / mapWidth) * (size - 2) * xFactor,
            yOffset + (pz / mapHeight) * (size - 2) * yFactor
    end,

    --- Centres an overlay control on a map coordinate, on whole pixels: between two of them it would blur. It stays
    --- there while the preview is moved or gets another size.
    ---@param self UICustomLobbyScenarioPreview
    ---@param icon Control
    ---@param mapWidth number
    ---@param mapHeight number
    ---@param px number
    ---@param pz number
    ---@param offsetX? number    # in pixels
    ---@param offsetY? number
    PlaceMarker = function(self, icon, mapWidth, mapHeight, px, pz, offsetX, offsetY)
        offsetX, offsetY = (offsetX or 0) + 0.5, (offsetY or 0) + 0.5
        icon.Left:Set(function()
            local x = self:PointOnPreview(mapWidth, mapHeight, px, pz)
            return math.floor(self.Preview.Left() + x + offsetX - 0.5 * icon.Width())
        end)
        icon.Top:Set(function()
            local _, y = self:PointOnPreview(mapWidth, mapHeight, px, pz)
            return math.floor(self.Preview.Top() + y + offsetY - 0.5 * icon.Height())
        end)
    end,

    --#endregion
}

---@param parent Control
---@param options? UICustomLobbyScenarioPreviewOptions
---@return UICustomLobbyScenarioPreview
Create = function(parent, options)
    return CustomLobbyScenarioPreview(parent, options)
end
