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

-- The map catalog: the custom lobby's list of playable skirmish maps.
--
-- This is the custom lobby's OWN scenario layer — it takes only file paths from MapUtil. It
-- neither calls `EnumerateSkirmishScenarios` (which eagerly loads each map's options + strings and
-- blocks while it reads the whole `/maps` tree) nor borrows MapUtil's file loaders: the `doscript`
-- loaders for `_scenario.lua` / `_save.lua` and the start-spot derivation are re-implemented below
-- (they are tiny), so the catalog is the lobby's single source of truth for what a scenario is.
--
-- Two differences from the legacy enumerator:
--   * **lighter** — we load only the scenario *info* (name / map / preview / size /
--     Configurations), not its `_options.lua` / `_strings.lua`. The list, preview and info
--     panel need nothing more; the options schema is loaded separately by the options slice.
--   * **async** — maps stream in across frames rather than blocking the UI on open. The list
--     is a `LazyVar` that re-fires as maps land, so the dialog can show a live "N maps loaded" count
--     and fill in progressively. The work is cut by *time*, not by map count: a slice reads maps for a
--     few milliseconds and yields, so a big vault neither freezes the UI nor idles between slices. The
--     lobby starts it in the background (`Prepare`), so the list is usually ready when a dialog opens.
--
-- This stays *reference data*, never on the wire: the LazyVar gives local reactivity (progress),
-- not host-dictated sync. Only the host's *choice* (`ScenarioFile`, in the launch model) syncs;
-- every peer enumerates its own disk. See CLAUDE.md and the `customlobby-model-choice` skill.
--
-- LIFETIME. The catalog is a `ClassSimple` singleton implementing `Destroyable`, registered in the
-- session trash bag (see CustomLobbySession) the moment it is created. So one `CustomLobbySession
-- .Teardown()` kills its streaming load thread and drops its cached map list / save cache, instead
-- of pinning them in the persistent front-end Lua state for the whole match. The module-level
-- functions below are thin facades over the singleton, so callers are unaffected by the object
-- shape. This is the worked example for the broader singleton rework — the models and the other
-- catalog follow the same pattern.

local Create = import("/lua/lazyvar.lua").Create
local CustomLobbySession = import("/lua/ui/lobby/customlobby/customlobbysession.lua")
local MapUtil = import("/lua/ui/maputil.lua")
local ModUtilities = import("/lua/ui/modutilities.lua")

--- The *interesting* bits extracted from a scenario's save — what the preview overlays and the
--- rules read, so nothing downstream has to know the raw save's shape. Points are 2-element `{x, z}`
--- map coordinates (ogrids). Produced by `LoadMarkers`.
---@class UICustomLobbyScenarioMarkers
---@field Spawns      Vector2[]   # start spots, one {x, z} per army (army order)
---@field MassPoints  Vector2[]   # mass deposit positions
---@field HydroPoints Vector2[]   # hydrocarbon deposit positions
---@field Wrecks      Vector2[]   # prebuilt-wreckage positions (maps that define any)
---@field Civilians   Vector2[]   # where units of a non-playable army stand (maps that define any)

--- The terrain mask textures a map ships next to its preview; false for each one it doesn't have.
---@class UICustomLobbyScenarioMasks
---@field Water     FileName | false
---@field Cliffs    FileName | false
---@field Buildable FileName | false

--- One line of a map's mission briefing.
---@class UICustomLobbyBriefingLine
---@field Speaker string
---@field Text    string

-- how long a slice of the enumeration may take per frame (seconds): in the background of the lobby,
-- and while a dialog waits for the list
local BackgroundBudget = 0.004
local ForegroundBudget = 0.02

-- how often the growing list is published (seconds): every publish sorts and re-filters it
local PublishInterval = 0.25

-- civilian and wreck positions this close together (a fraction of the map's size) become one: a city
-- of 800 buildings is one patch of icons on a preview, not 800 controls
local ClusterFraction = 1 / 64

-- save files memoised before the FIFO bound kicks in — the save `doscript` is expensive and
-- browsing re-loads the same maps
local SaveCacheMax = 24

-- The catalog singleton. Forward-declared here (before the class) so the class methods capture it
-- as an upvalue rather than resolving it as a global. Assigned in `GetSingleton`, cleared in
-- `Destroy`.
---@type UICustomLobbyMapCatalog | nil
local Instance = nil

-------------------------------------------------------------------------------
--#region Scenario file loaders (pure; no instance state)
--
-- Our own `doscript` loaders, so the catalog doesn't depend on MapUtil. A scenario's files are Lua
-- scripts that, when run, populate globals (`ScenarioInfo`, `Scenario`, …); we run them into a fresh
-- sandbox table seeded with `dataInit` rather than into `_G`.

-- the helpers a scenario file may call (`STRING`, `VECTOR3`, `GROUP`, …), read once
local FileEnvironment = false

--- Runs a scenario-family file (`_scenario.lua` / `_save.lua`) into a fresh sandbox table, so its
--- globals land there instead of polluting `_G`. Returns the populated table, or nil if the file is
--- absent. The `doscript`s are the expensive part — callers cache the results.
---@param path FileName
---@return table | nil
local function LoadScenarioFile(path)
    if not DiskGetFileInfo(path) then
        return nil
    end
    if not FileEnvironment then
        FileEnvironment = {}
        doscript('/lua/dataInit.lua', FileEnvironment)
    end
    local data = table.copy(FileEnvironment)
    doscript(path, data)
    return data
end

--- Loads a scenario's info from its `_scenario.lua` (the `ScenarioInfo` table), handling the legacy
--- v1 shape where the info lived at the top level. nil if the file is missing.
---@param path FileName
---@return UIScenarioInfoFile | nil
local function LoadScenarioInfoFile(path)
    local data = LoadScenarioFile(path)
    if not data then
        return nil
    end
    if data.version == 1 then       -- legacy: the info table WAS the top-level data
        return data --[[@as UIScenarioInfoFile]]
    end
    return data.ScenarioInfo
end

--- Loads a scenario's save (the `Scenario` table) from its `_save.lua`. nil if the file is missing.
--- Expensive (`doscript`) — `LoadSave` memoises the result.
---@param path FileName
---@return UIScenarioSaveFile | nil
local function LoadScenarioSaveFile(path)
    local data = LoadScenarioFile(path)
    return data and data.Scenario
end

--- The playable armies of a scenario (`{ 'ARMY_1', 'ARMY_2', … }`), or nil when malformed. Reads the
--- `standard` FFA team config — the same shape `IsPlayableSkirmish` requires for a map to be listed.
---@param scenarioInfo UIScenarioInfoFile
---@return string[] | nil
local function GetArmies(scenarioInfo)
    local standard = scenarioInfo.Configurations and scenarioInfo.Configurations.standard
    local teams = standard and standard.teams
    if not teams then
        return nil
    end
    for _, teamConfig in teams do
        if teamConfig.name == 'FFA' then
            return teamConfig.armies
        end
    end
    return nil
end

--- The start spots of a scenario as `{x, z}` per army (army order), read from the save's master-chain
--- markers (each army has a like-named marker). nil when armies / markers are missing; a `{0, 0}`
--- placeholder keeps the array aligned with the army list for any army that lacks a marker.
---@param scenarioInfo UIScenarioInfoFile
---@param scenarioSave UIScenarioSaveFile
---@return Vector2[] | nil
local function GetStartPositions(scenarioInfo, scenarioSave)
    local armies = GetArmies(scenarioInfo)
    if not armies then
        return nil
    end
    local masterChain = scenarioSave.MasterChain and scenarioSave.MasterChain['_MASTERCHAIN_']
    local markers = masterChain and masterChain.Markers
    if not markers then
        return nil
    end
    local output = {}
    for _, army in armies do
        local marker = markers[army]
        if marker and marker.position then
            table.insert(output, { marker.position[1], marker.position[3] })
        else
            table.insert(output, { 0, 0 })
        end
    end
    return output
end

--- Collects the positions of the units in a save's unit tree into `units`, and of those in a group
--- named like wreckage into `wrecks`.
---@param node table                 # a GROUP, or a unit (which has a `Position`)
---@param name string
---@param units Vector2[]
---@param wrecks Vector2[]
local function CollectUnits(node, name, units, wrecks)
    if type(node) ~= "table" then
        return
    end
    local position = node.Position
    if position then
        table.insert(units, { position[1], position[3] })
        return
    end
    local lowered = string.lower(name)
    local isWreckage = string.find(lowered, "wreck") or string.find(lowered, "reclaim")
    for childName, child in node.Units or {} do
        CollectUnits(child, tostring(childName), isWreckage and wrecks or units, wrecks)
    end
end

--- Merges points that share a cell of `cellSize` into one.
---@param points Vector2[]
---@param cellSize number
---@return Vector2[]
local function Cluster(points, cellSize)
    local taken = {}
    local output = {}
    for _, point in points do
        local key = math.floor(point[1] / cellSize) .. "," .. math.floor(point[2] / cellSize)
        if not taken[key] then
            taken[key] = true
            table.insert(output, point)
        end
    end
    return output
end

--- Adds the prebuilt units of a save to `markers`: the wreckage of every army, and the units of the
--- armies nobody plays (the civilians). A player's own prebuilt units are left out.
---@param markers UICustomLobbyScenarioMarkers
---@param scenarioInfo UIScenarioInfoFile
---@param scenarioSave UIScenarioSaveFile
local function AddPrebuiltUnits(markers, scenarioInfo, scenarioSave)
    local playable = {}
    for _, army in GetArmies(scenarioInfo) or {} do
        playable[army] = true
    end

    for name, army in scenarioSave.Armies or {} do
        local units = playable[name] and {} or markers.Civilians
        if type(army) == "table" then
            CollectUnits(army.Units, name, units, markers.Wrecks)
        end
    end

    local size = scenarioInfo.size
    local cellSize = math.max(1, (size and math.max(size[1], size[2]) or 512) * ClusterFraction)
    markers.Civilians = Cluster(markers.Civilians, cellSize)
    markers.Wrecks = Cluster(markers.Wrecks, cellSize)
end

--- Repairs malformed `default` indices in an options list *in place* (a `default` is a 1-based index
--- into `values`, not a value). The common mistake is storing the wanted value-key as the default; we
--- recover by finding that key's index. Untrusted disk data, so callers pcall this.
---@param options ScenarioOption[]
local function ValidateOptions(options)
    for _, option in options do
        local values = option.values
        if type(values) == "table" then
            local default = option.default
            if type(default) ~= "number" or default <= 0 or default > table.getn(values) then
                local replacement = 1
                for index, value in values do
                    local valueKey = (type(value) == "table") and value.key or value
                    if valueKey == default then
                        replacement = index
                        break
                    end
                end
                option.default = replacement
            end
        end
    end
end

--#endregion

-------------------------------------------------------------------------------
--#region Enumeration helpers (pure; no instance state)

--- A scenario is listable if it's a skirmish map with at least one start spot.
---@param scenario UIScenarioInfoFile
---@return boolean
local function IsPlayableSkirmish(scenario)
    if scenario.type ~= "skirmish" then
        return false
    end
    local standard = scenario.Configurations and scenario.Configurations.standard
    local teams = standard and standard.teams
    local first = teams and teams[1]
    return first ~= nil and first.armies ~= nil
end

-- how the map generator names its maps and their folders
local GeneratedPrefix = "neroxis_map_generator_"

--- The size in ogrids a generated map is played at. The generator puts a map of, say, 896 into the middle of
--- one of the next size the game knows (1024) and declares that one; the real one is only in its description.
--- false for every other map, and whenever the description doesn't fit the declared size.
---@param scenario UIScenarioInfoFile
---@return number | false
local function GeneratedSize(scenario)
    local name, file, description, declared = scenario.name, scenario.map, scenario.description, scenario.size
    if type(name) ~= 'string' or type(file) ~= 'string' or type(description) ~= 'string' or type(declared) ~= 'table'
        or string.find(string.lower(name), GeneratedPrefix, 1, true) ~= 1
        or string.find(string.lower(file), "/maps/" .. GeneratedPrefix, 1, true) ~= 1 then
        return false
    end
    local _, _, digits = string.find(description, "Map Size: (%d+)")
    local size = tonumber(digits or "")
    if not size or declared[1] ~= declared[2] or size > declared[1] or size * 2 <= declared[1] then
        return false
    end
    return size
end

--- A map's width and height in km as text ("20", "20"), or nil when it declares none.
---@param scenario UIScenarioInfoFile
---@return string | nil
---@return string | nil
function SizeInKm(scenario)
    local generated = GeneratedSize(scenario)
    if generated then
        -- 1024 are 20 km; at most two decimals, without zeros at the end
        local text = string.format("%.2f", generated * 20 / 1024)
        text = string.gsub(string.gsub(text, "0+$", ""), "%.$", "")
        return text, text
    end
    local size = scenario.size
    if type(size) ~= 'table' or not size[1] or not size[2] then
        return nil
    end
    return tostring(math.floor(size[1] / 50)), tostring(math.floor(size[2] / 50))
end

-- The stock maps shipped with the game, by name — what the type filter, the
-- hide-obsolete rule (an official map is never obsolete) and the random map option call official. Mirrors the legacy map browser's
-- `OFFICAL_MAPS` (lua/ui/dialogs/mapselect.lua) so the two agree on what counts as official.
local OfficialMaps = {
    ['Burial Mounds'] = true, ['Concord Lake'] = true, ["Drake's Ravine"] = true,
    ['Emerald Crater'] = true, ["Gentleman's Reef"] = true, ["Ian's Cross"] = true,
    ['Open Palms'] = true, ['Seraphim Glaciers'] = true, ["Seton's Clutch"] = true,
    ['Sung Island'] = true, ['The Great Void'] = true, ['Theta Passage'] = true,
    ['Winter Duel'] = true, ['The Bermuda Locket'] = true, ['Fields of Isis'] = true,
    ['Canis River'] = true, ['Syrtis Major'] = true, ['Sentry Point'] = true,
    ["Finn's Revenge"] = true, ['Roanoke Abyss'] = true, ['Alpha 7 Quarantine'] = true,
    ['Arctic Refuge'] = true, ['Varga Pass'] = true, ['Crossfire Canal'] = true,
    ['Saltrock Colony'] = true, ['Vya-3 Protectorate'] = true, ['The Scar'] = true,
    ['Hanna Oasis'] = true, ['Betrayal Ocean'] = true, ['Frostmill Ruins'] = true,
    ['Four-Leaf Clover'] = true, ['The Wilderness'] = true, ['White Fire'] = true,
    ['High Noon'] = true, ['Paradise'] = true, ['Blasted Rock'] = true, ['Sludge'] = true,
    ['Ambush Pass'] = true, ['Four-Corners'] = true, ['The Ditch'] = true,
    ['Crag Dunes'] = true, ["Williamson's Bridge"] = true, ['Snoey Triangle'] = true,
    ['Haven Reef'] = true, ['The Dark Heart'] = true, ["Daroza's Sanctuary"] = true,
    ['Strip Mine'] = true, ['Thawing Glacier'] = true, ['Liberiam Battles'] = true,
    ['Shards'] = true, ['Shuriken Island'] = true, ['Debris'] = true,
    ['Flooded Strip Mine'] = true, ['Eye of the Storm'] = true,
}

--- Every scenario file there is: the installed maps, then the maps that come with a mod.
---@return FileName[]
local function FindScenarioFiles()
    local files = DiskFindFiles('/maps', '*_scenario.lua')
    for _, mod in ModUtilities.GetSelectableMods() do
        for _, file in DiskFindFiles(mod.location .. '/maps', '*_scenario.lua') do
            table.insert(files, file)
        end
    end
    return files
end

--- A copy of the scenarios, sorted by name. The names are upper-cased once, not on each comparison.
---@param scenarios UILobbyScenarioInfo[]
---@return UILobbyScenarioInfo[]
local function SortedByName(scenarios)
    local keys = {}
    for _, scenario in scenarios do
        keys[scenario] = string.upper(scenario.name or "")
    end
    local output = table.copy(scenarios)
    table.sort(output, function(a, b) return keys[a] < keys[b] end)
    return output
end

--#endregion

-------------------------------------------------------------------------------
--#region Catalog class

--- The lobby's map catalog. One per lobby session, owned by the session trash bag.
---@class UICustomLobbyMapCatalog : Destroyable
---@field Trash          TrashBag                        # owns the Scenarios LazyVar (freed on Destroy)
---@field Scenarios      LazyVar<UILobbyScenarioInfo[]>  # growing list; re-fired (new table ref) as batches land
---@field Worker         thread | nil                    # the in-flight enumeration thread, if any
---@field Loading        boolean                         # a load thread is currently running
---@field Budget         number                          # seconds per frame the load thread may use
---@field Loaded         boolean                         # the disk has been fully enumerated
---@field SaveCache      table<string, UIScenarioSaveFile | false>  # memoised saves keyed by lowercased path; false = known-missing
---@field SaveCacheOrder string[]                         # FIFO order of SaveCache keys, bounded by SaveCacheMax
---@field Destroyed      boolean
local Catalog = ClassSimple {

    ---@param self UICustomLobbyMapCatalog
    __init = function(self)
        self.Trash = TrashBag()
        self.Scenarios = self.Trash:Add(Create({}))
        self.Worker = nil
        self.Loading = false
        self.Loaded = false
        self.Budget = BackgroundBudget
        self.SaveCache = {}
        self.SaveCacheOrder = {}
        self.Destroyed = false
    end,

    --- Publishes a fresh (sorted) copy of the accumulator so dependents go dirty.
    ---@param self UICustomLobbyMapCatalog
    ---@param accumulator UILobbyScenarioInfo[]
    Publish = function(self, accumulator)
        self.Scenarios:Set(SortedByName(accumulator))
    end,

    --- Enumerates the maps across frames, loading each map's info and streaming the playable
    --- skirmish maps into the `Scenarios` LazyVar.
    ---@param self UICustomLobbyMapCatalog
    LoadThread = function(self)
        local accumulator = {}
        local sliceStart = GetSystemTimeSeconds()
        local lastPublish = sliceStart
        for _, file in FindScenarioFiles() do
            local scenario = LoadScenarioInfoFile(file)
            if scenario and IsPlayableSkirmish(scenario) then
                scenario.file = file
                table.insert(accumulator, scenario)
            end

            if GetSystemTimeSeconds() - sliceStart > self.Budget then
                if sliceStart - lastPublish > PublishInterval then
                    self:Publish(accumulator)
                    lastPublish = GetSystemTimeSeconds()
                end
                WaitFrames(1)
                sliceStart = GetSystemTimeSeconds()
            end
        end

        self.Loaded = true
        self.Loading = false
        self.Worker = nil
        self:Publish(accumulator)
    end,

    --- Kicks off the async enumeration if it hasn't run yet, or speeds up the one that runs.
    --- Idempotent; once loaded it's a no-op and the cached list stays.
    ---@param self UICustomLobbyMapCatalog
    ---@param budget number   # seconds per frame it may use
    EnsureLoaded = function(self, budget)
        self.Budget = math.max(self.Loading and self.Budget or 0, budget)
        if self.Loading or self.Loaded then
            return
        end
        self.Loading = true
        self.Scenarios:Set({})
        -- tracked on `self` (not the trash) so Refresh can kill it without dropping the LazyVar
        self.Worker = ForkThread(self.LoadThread, self)
    end,

    --- The current (possibly partial) list of maps.
    ---@param self UICustomLobbyMapCatalog
    ---@return UILobbyScenarioInfo[]
    GetScenarios = function(self)
        return self.Scenarios()
    end,

    --- How many maps are currently loaded.
    ---@param self UICustomLobbyMapCatalog
    ---@return number
    GetCount = function(self)
        return table.getn(self.Scenarios())
    end,

    --- Whether the disk has been fully enumerated (vs. still streaming).
    ---@param self UICustomLobbyMapCatalog
    ---@return boolean
    IsLoaded = function(self)
        return self.Loaded
    end,

    --- Finds the loaded map whose file path matches `scenarioFile` (case-insensitive), or nil.
    ---@param self UICustomLobbyMapCatalog
    ---@param scenarioFile FileName | false
    ---@return UILobbyScenarioInfo | nil
    FindByFile = function(self, scenarioFile)
        if not scenarioFile then
            return nil
        end
        local target = string.lower(scenarioFile)
        for _, scenario in self.Scenarios() do
            if string.lower(scenario.file) == target then
                return scenario
            end
        end
        return nil
    end,

    --- Loads a scenario's info for `scenarioFile`. Returns the already-enumerated entry if we have
    --- it (the streamed list is the info cache), else reads it from disk. nil if unreadable.
    ---@param self UICustomLobbyMapCatalog
    ---@param scenarioFile FileName | false
    ---@return UILobbyScenarioInfo | nil
    LoadInfo = function(self, scenarioFile)
        if not scenarioFile then
            return nil
        end
        local cached = self:FindByFile(scenarioFile)
        if cached then
            return cached
        end
        local info = LoadScenarioInfoFile(scenarioFile)
        if not info then
            return nil
        end
        info.file = scenarioFile
        return info --[[@as UILobbyScenarioInfo]]
    end,

    --- Loads (and caches) a scenario's save file — the marker data the preview overlays need.
    --- The save `doscript` is expensive, and both the in-lobby preview and the picker re-load the
    --- same maps repeatedly, so results are memoised by save path with a small FIFO bound. Returns
    --- nil if the save is missing / unreadable (cached as a negative so we don't retry the disk).
    ---@param self UICustomLobbyMapCatalog
    ---@param scenarioInfo UILobbyScenarioInfo
    ---@return UIScenarioSaveFile | nil
    LoadSave = function(self, scenarioInfo)
        if not (scenarioInfo and scenarioInfo.save) then
            return nil
        end

        local key = string.lower(scenarioInfo.save)
        local cached = self.SaveCache[key]
        if cached ~= nil then
            return cached or nil               -- `false` = known-missing
        end

        ---@type UIScenarioSaveFile | false
        local save = LoadScenarioSaveFile(scenarioInfo.save) or false

        self.SaveCache[key] = save
        table.insert(self.SaveCacheOrder, key)
        if table.getn(self.SaveCacheOrder) > SaveCacheMax then
            local oldest = table.remove(self.SaveCacheOrder, 1)
            self.SaveCache[oldest] = nil
        end

        return save or nil
    end,

    --- Extracts the *interesting* bits of a scenario's save — the things the preview overlays and the
    --- rules actually read — so callers never touch the raw save shape. Loads the (memoised) save once
    --- and returns the start spots plus mass / hydrocarbon / wreck / civilian point lists, each normalised to a
    --- 2-element `{x, z}` (the save's resource markers carry a 3D `position`, so we take `[1]` and
    --- `[3]`). Always returns a table — empty lists when the save is missing / unreadable — so callers
    --- can read its fields unguarded.
    ---@param self UICustomLobbyMapCatalog
    ---@param scenarioInfo UILobbyScenarioInfo
    ---@return UICustomLobbyScenarioMarkers
    LoadMarkers = function(self, scenarioInfo)
        ---@type UICustomLobbyScenarioMarkers
        local markers = { Spawns = {}, MassPoints = {}, HydroPoints = {}, Wrecks = {}, Civilians = {} }

        local save = self:LoadSave(scenarioInfo)
        if not save then
            return markers
        end

        -- start spots: one {x, z} per army, in army order
        markers.Spawns = GetStartPositions(scenarioInfo, save) or {}

        -- resource + wreck deposits: walk the master-chain markers once, bucket by type
        local masterChain = save.MasterChain and save.MasterChain['_MASTERCHAIN_']
        local raw = (masterChain and masterChain.Markers) or {}
        for _, marker in raw do
            local position = marker.position
            if position then
                if marker.type == "Mass" then
                    table.insert(markers.MassPoints, { position[1], position[3] })
                elseif marker.type == "Hydrocarbon" then
                    table.insert(markers.HydroPoints, { position[1], position[3] })
                elseif marker.type and string.find(string.lower(marker.type), 'wreck') then
                    table.insert(markers.Wrecks, { position[1], position[3] })
                end
            end
        end

        AddPrebuiltUnits(markers, scenarioInfo, save)
        return markers
    end,

    --- The terrain masks a map ships in its `lobby` folder.
    ---@param self UICustomLobbyMapCatalog
    ---@param scenarioFile FileName
    ---@return UICustomLobbyScenarioMasks
    LoadMasks = function(self, scenarioFile)
        local function existing(path)
            return DiskGetFileInfo(path) and path or false
        end
        return {
            Water = existing(MapUtil.GetPathToWaterMask(scenarioFile)),
            Cliffs = existing(MapUtil.GetPathToCliffMask(scenarioFile)),
            Buildable = existing(MapUtil.GetPathToBuildableMask(scenarioFile)),
        }
    end,

    --- A map's mission briefing from its `_strings.lua` (campaign maps have one), or false.
    ---@param self UICustomLobbyMapCatalog
    ---@param scenarioFile FileName
    ---@return UICustomLobbyBriefingLine[] | false
    LoadBriefing = function(self, scenarioFile)
        local ok, data = pcall(LoadScenarioFile, MapUtil.GetPathToScenarioStrings(scenarioFile))
        local briefing = ok and data and data.BriefingData
        if type(briefing) ~= "table" or type(briefing.text) ~= "table" then
            return false
        end
        local lines = {}
        for _, entry in ipairs(briefing.text) do
            if type(entry.text) == "string" then
                table.insert(lines, {
                    Speaker = type(entry.character) == "string" and LOC(entry.character) or "",
                    Text = LOC(entry.text),
                })
            end
        end
        return lines[1] and lines or false
    end,

    --- Loads (and validates) a scenario's own lobby options from its `_options.lua` — the option
    --- *schema* the map contributes (separate from the synced option values). Most maps declare none →
    --- an empty list. The load + validate are pcall'd (untrusted disk `doscript` / malformed options).
    --- Not cached here — the only caller (the options derived model) caches the gathered schema itself.
    ---@param self UICustomLobbyMapCatalog
    ---@param scenarioFile FileName | false
    ---@return ScenarioOption[]
    LoadOptions = function(self, scenarioFile)
        if not scenarioFile then
            return {}
        end
        local ok, options = pcall(function()
            local data = LoadScenarioFile(MapUtil.GetPathToScenarioOptions(scenarioFile))
            return data and data.options
        end)
        if not ok or type(options) ~= "table" then
            return {}
        end
        pcall(ValidateOptions, options)
        return options
    end,

    --- Drops everything so the next `EnsureLoaded` re-reads from disk (e.g. maps changed on disk).
    --- Kills any in-flight load thread and resets the cached list *in place* (same LazyVar) so
    --- existing subscribers stay valid — this is a reset, not a teardown.
    ---@param self UICustomLobbyMapCatalog
    Refresh = function(self)
        if self.Worker then
            KillThread(self.Worker)
            self.Worker = nil
        end
        self.Loaded = false
        self.Loading = false
        self.Scenarios:Set({})
        self.SaveCache = {}
        self.SaveCacheOrder = {}
    end,

    --- `Destroyable`: kill the load thread and drop the cached list + save cache. Called by the
    --- session trash on `Teardown()`. Idempotent. Clears the module singleton so the next access
    --- rebuilds a fresh catalog (and re-registers it in the next session's trash).
    ---@param self UICustomLobbyMapCatalog
    Destroy = function(self)
        if self.Destroyed then
            return
        end
        self.Destroyed = true
        if self.Worker then
            KillThread(self.Worker)
            self.Worker = nil
        end
        self.Loaded = false
        self.Loading = false
        self.SaveCache = {}
        self.SaveCacheOrder = {}
        self.Trash:Destroy()   -- frees the Scenarios LazyVar
        if Instance == self then
            Instance = nil
        end
    end,
}

--#endregion

-------------------------------------------------------------------------------
--#region Singleton + facade
--
-- The catalog data outlives any single map-select dialog (it's cached across opens) but dies with
-- the lobby session. So the singleton is created on first use and registered in the session trash;
-- `CustomLobbySession.Teardown()` destroys it. The module functions are thin facades so the five
-- call sites keep using `CustomLobbyMapCatalog.LoadInfo(file)` etc. unchanged.

--- Returns the catalog singleton, creating (and registering it in the session trash) on first
--- access — including after a teardown, so the registry is reusable across lobby sessions.
---@return UICustomLobbyMapCatalog
function GetSingleton()
    if not Instance then
        Instance = Catalog()
        CustomLobbySession.GetTrash():Add(Instance)
    end
    return Instance
end

--- Loads the list for someone waiting for it (a dialog). Safe to call on every open.
function EnsureLoaded()
    GetSingleton():EnsureLoaded(ForegroundBudget)
end

--- Starts loading the list in the background, slowly enough not to be noticed.
function Prepare()
    GetSingleton():EnsureLoaded(BackgroundBudget)
end

--- The maps LazyVar — subscribe to it (via `Derive`) to react as the list streams in.
---@return LazyVar<UILobbyScenarioInfo[]>
function GetScenariosVar()
    return GetSingleton().Scenarios
end

--- The current (possibly partial) list of maps.
---@return UILobbyScenarioInfo[]
function GetScenarios()
    return GetSingleton():GetScenarios()
end

--- How many maps are currently loaded.
---@return number
function GetCount()
    return GetSingleton():GetCount()
end

--- Whether the disk has been fully enumerated (vs. still streaming).
---@return boolean
function IsLoaded()
    return GetSingleton():IsLoaded()
end

--- Whether a map is one of those that came with the game.
---@param scenario UILobbyScenarioInfo
---@return boolean
function IsOfficial(scenario)
    return OfficialMaps[scenario.name] == true
end

--- Finds the loaded map whose file path matches `scenarioFile` (case-insensitive), or nil.
---@param scenarioFile FileName | false
---@return UILobbyScenarioInfo | nil
function FindByFile(scenarioFile)
    return GetSingleton():FindByFile(scenarioFile)
end

--- Loads a scenario's info for `scenarioFile`.
---@param scenarioFile FileName | false
---@return UILobbyScenarioInfo | nil
function LoadInfo(scenarioFile)
    return GetSingleton():LoadInfo(scenarioFile)
end

--- Loads (and caches) a scenario's save file — the marker data the preview overlays need.
---@param scenarioInfo UILobbyScenarioInfo
---@return UIScenarioSaveFile | nil
function LoadSave(scenarioInfo)
    return GetSingleton():LoadSave(scenarioInfo)
end

--- Extracts a scenario's interesting save markers (spawns + mass / hydro / wreck / civilian points) so callers
--- read structured points instead of fishing through the raw save. See the method.
---@param scenarioInfo UILobbyScenarioInfo
---@return UICustomLobbyScenarioMarkers
function LoadMarkers(scenarioInfo)
    return GetSingleton():LoadMarkers(scenarioInfo)
end

--- The terrain masks a map ships next to its preview.
---@param scenarioFile FileName
---@return UICustomLobbyScenarioMasks
function LoadMasks(scenarioFile)
    return GetSingleton():LoadMasks(scenarioFile)
end

--- A map's mission briefing, or false when it has none.
---@param scenarioFile FileName
---@return UICustomLobbyBriefingLine[] | false
function LoadBriefing(scenarioFile)
    return GetSingleton():LoadBriefing(scenarioFile)
end

--- Loads (and validates) a scenario's own lobby options from its `_options.lua`. See the method.
---@param scenarioFile FileName | false
---@return ScenarioOption[]
function LoadOptions(scenarioFile)
    return GetSingleton():LoadOptions(scenarioFile)
end

--- Drops everything so the next `EnsureLoaded` re-reads from disk (e.g. maps changed on disk).
function Refresh()
    GetSingleton():Refresh()
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

--- Hot-reload hook: re-imports this module after a couple of frames. The cache is just a
--- perf optimisation, so letting it rebuild on the next access is harmless.
function __moduleinfo.OnDirty()
    ForkThread(
        function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end
    )
end

--#endregion
