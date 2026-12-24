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

-- The unit catalog: the custom lobby's per-faction unit blueprints for the restriction dialog —
-- the unit-side counterpart to CustomLobbyModCatalog. *Reference data*, NOT a model: it is built
-- from the player's own game files + the lobby's sim mods and never goes on the wire (only the
-- host's restriction *choice* — the launch model's `Restrictions` — syncs).
--
-- It wraps the heavy `UnitsAnalyzer` blueprint pipeline (the same one the legacy UnitsManager uses)
-- behind a small reactive surface: `EnsureLoaded(activeMods)` kicks off the async fetch (the interface does so
-- ahead, a little per frame, once the lobby stands), `Progress` streams the load progress, and `Factions` fires once with the grouped result —
-- a list of `{ Name, Order, Blueprints, Units }` per faction, where `Units` is the type grouping
-- (ACU / SCU / AIR / LAND / NAVAL / CONSTRUCT / ECONOMIC / SUPPORT / CIVILIAN / DEFENSES) from
-- `UnitsAnalyzer.GetUnitsGroups`. The dialog renders one faction tab per entry.

local Create = import("/lua/lazyvar.lua").Create
local UnitsAnalyzer = import("/lua/ui/lobby/unitsanalyzer.lua")

-- left-to-right tab order; an unknown faction is appended after these
local FactionOrder = { SERAPHIM = 1, UEF = 2, CYBRAN = 3, AEON = 4, NOMADS = 5 }

---@class UICustomLobbyFaction
---@field Name string
---@field Order number
---@field Blueprints table[]                 # the faction's blueprints (list)
---@field Units table<string, table>         # type group -> { [unitId] = blueprint }

--- The grouped factions, fired once when the load completes (empty until then).
---@type LazyVar<UICustomLobbyFaction[]>
local Factions = Create({})

--- How many blueprint files have been read, and of how many, streamed while loading.
---@type LazyVar<{ Done: number, Total: number }>
local Progress = Create({ Done = 0, Total = 0 })

local Loading = false
local Loaded = false

--- How long the load may hold up a frame, in seconds: while somebody waits for it, and ahead of that.
local WaitedFor, Ahead = 0.03, 0.004

--- The load that is running.
---@type TaskNotifier | nil
local Notifier = nil

--- The sim mods the blueprints were loaded with, as one string.
local LoadedMods = ""

-------------------------------------------------------------------------------
--#region Build

--- Groups the analyzer's flat blueprint list into per-faction entries (each with its type groups),
--- sorted by `FactionOrder`, and publishes them on the `Factions` LazyVar.
local function PublishFactions()
    local blueprints = UnitsAnalyzer.GetBlueprintsList()
    local byName = {}
    for _, bp in blueprints.All do
        if bp.Faction then
            local faction = byName[bp.Faction]
            if not faction then
                faction = { Name = bp.Faction, Blueprints = {}, Units = {} }
                byName[bp.Faction] = faction
            end
            table.insert(faction.Blueprints, bp)
        end
    end

    local list = {}
    for name, faction in byName do
        UnitsAnalyzer.GetUnitsGroups(faction.Blueprints, faction)
        faction.Order = FactionOrder[name] or (table.getsize(FactionOrder) + table.getn(list) + 1)
        table.insert(list, faction)
    end
    table.sort(list, function(a, b) return a.Order < b.Order end)

    Factions:Set(list)
end

--#endregion

-------------------------------------------------------------------------------
--#region Public API

--- The mods as one string that is the same whenever the set is.
---@param activeMods ModInfo[]
---@return string
local function ModsSignature(activeMods)
    local uids = {}
    for _, mod in activeMods do
        table.insert(uids, mod.uid)
    end
    table.sort(uids)
    return table.concat(uids, ",")
end

--- Kicks off the async blueprint fetch for the given sim mods. Safe to call on every open: it does
--- nothing while the blueprints for these mods are loaded or on their way.
---@param activeMods ModInfo[]      # resolved sim-mod list (e.g. `Mods.GetGameMods(launch.GameMods())`)
---@param ahead? boolean             # nobody waits for it yet: it takes longer, and the lobby stays smooth
function EnsureLoaded(activeMods, ahead)
    local signature = ModsSignature(activeMods)
    if (Loading or Loaded) and signature == LoadedMods then
        if Loading and Notifier and not ahead then
            Notifier.Interval = WaitedFor
        end
        return
    end
    LoadedMods = signature
    Loading = true
    Loaded = false
    Progress:Set({ Done = 0, Total = 0 })
    Factions:Set({})

    local notifier = import("/lua/ui/lobby/tasknotifier.lua").Create()
    notifier:Reset()
    notifier.Interval = ahead and Ahead or WaitedFor
    Notifier = notifier
    notifier.OnProgressCallback = function()
        Progress:Set({ Done = notifier.currentUpdate or 0, Total = notifier.totalUpdates or 0 })
    end
    notifier.OnCompleteCallback = function()
        Loaded = true
        Loading = false
        Notifier = nil
        PublishFactions()
    end

    UnitsAnalyzer.FetchBlueprints(activeMods, false, notifier)
end

--- The factions LazyVar — subscribe (via `Derive`) to react when the load completes.
---@return LazyVar<UICustomLobbyFaction[]>
function GetFactionsVar()
    return Factions
end

--- The current (possibly empty, until loaded) list of factions.
---@return UICustomLobbyFaction[]
function GetFactions()
    return Factions()
end

--- The projectile blueprints that go with the units, by lower-case path.
---@return table<string, ProjectileBlueprint>
function GetProjectiles()
    return UnitsAnalyzer.GetProjectilesList()
end

--- The files read so far, and how many there are (0 until they are counted).
---@return LazyVar<{ Done: number, Total: number }>
function GetProgressVar()
    return Progress
end

--- Whether the blueprints have finished loading.
---@return boolean
function IsLoaded()
    return Loaded
end

--- Drops the cache so the next `EnsureLoaded` re-fetches (e.g. the sim mods changed).
function Refresh()
    UnitsAnalyzer.StopBlueprints()
    Loaded = false
    Loading = false
    Factions:Set({})
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

--- Hot-reload hook: re-imports this module after a couple of frames. The factions rebuild on the
--- next access, so dropping the cache is harmless.
function __moduleinfo.OnDirty()
    ForkThread(
        function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end
    )
end

--#endregion
