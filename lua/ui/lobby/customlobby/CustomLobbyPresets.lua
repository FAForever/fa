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

-- Named setup presets for the custom lobby — the customlobby-native rebuild of the legacy
-- `/lua/ui/lobby/presets.lua` (which keyed `LobbyPresets`). Pure persistence: this module only
-- reads and writes the prefs; it never touches the lobby models or the network. Capturing the
-- current setup into a snapshot and applying a snapshot back are host-authoritative and live in
-- the controller (`CustomLobbyController.BuildSetupSnapshot` / `ApplySetup`).
--
-- A preset is `{ Name = string, Setup = UICustomLobbySetupSnapshot }`, stored as an ordered array
-- under one prefs key so the user's creation order is preserved — mirroring the mod presets in
-- `/lua/ui/modutilities.lua`. A reserved `LastGamePresetName` entry is auto-saved at launch so a
-- rehost can restore the last game (see USER_STORIES.md § O).

-- With a FAF client that knows them the presets are the client's own as well (`client/CustomLobbyClientPresets.lua`).
-- `Shared` on a preset and the names of `GetDeleted` say what the client hasn't heard yet; the last game stays here.

local Prefs = import("/lua/user/prefs.lua")
local LazyVarCreate = import("/lua/lazyvar.lua").Create

--- The prefs key holding the ordered array of setup presets (the host's machine only).
local PrefsKey = "customlobby_setup_presets"

--- The reserved preset name auto-saved at launch (the rehost source). Shown to the user as a
--- pinned "Last game" entry rather than a normal named preset.
LastGamePresetName = "lastGame"

--- The prefs key holding the names of presets the client still has although they were deleted here.
local DeletedKey = "customlobby_setup_presets_deleted"

--- Goes up with every change of the presets, to derive from.
---@type LazyVar<number>
Revision = LazyVarCreate(0)

--- A serializable snapshot of the launch setup (written to disk). **Setup-only** — players,
--- observers and auto-teams / spawn-mex are deliberately not stored (a preset reconfigures a lobby,
--- it doesn't restore a roster).
---@class UICustomLobbySetupSnapshot
---@field ScenarioFile FileName | false
---@field GameOptions  table                 # the host's option values, minus per-player Ratings/ClanTags
---@field GameMods      table<string, true>   # sim-mod uid set
---@field Restrictions  string[]              # unit-restriction preset keys

---@class UICustomLobbyPreset
---@field Name string
---@field Setup UICustomLobbySetupSnapshot
---@field Shared? true | string     # true: the client has it like this; a text: it was offered to the client of that lobby

--- Stores the presets and tells whoever derives from `Revision`.
---@param presets UICustomLobbyPreset[]
---@param deleted? table<string, true>
---@param quiet? boolean     # nothing changed that anybody shows
function Store(presets, deleted, quiet)
    Prefs.SetToCurrentProfile(PrefsKey, presets)
    if deleted then
        Prefs.SetToCurrentProfile(DeletedKey, deleted)
    end
    SavePreferences()
    if not quiet then
        Revision:Set(Revision() + 1)
    end
end

--- The names of deleted presets the client hasn't heard of yet.
---@return table<string, true>
function GetDeleted()
    return table.copy(Prefs.GetFromCurrentProfile(DeletedKey) or {})
end

--- All saved presets, in creation order (the `lastGame` entry included).
---@return UICustomLobbyPreset[]
function GetPresets()
    return Prefs.GetFromCurrentProfile(PrefsKey) or {}
end

--- Finds a preset's setup snapshot by name, or nil.
---@param name string
---@return UICustomLobbySetupSnapshot | nil
function GetPreset(name)
    for _, preset in GetPresets() do
        if preset.Name == name then
            return preset.Setup
        end
    end
    return nil
end

--- Saves `setup` under `name`, overwriting an existing preset with the same name. The caller owns
--- the snapshot (it is stored by reference — pass a fresh `BuildSetupSnapshot()` result).
---@param name string
---@param setup UICustomLobbySetupSnapshot
function SavePreset(name, setup)
    local presets, deleted = GetPresets(), GetDeleted()
    deleted[name] = nil
    for _, preset in presets do
        if preset.Name == name then
            preset.Setup = setup
            preset.Shared = nil
            Store(presets, deleted)
            return
        end
    end
    table.insert(presets, { Name = name, Setup = setup })
    Store(presets, deleted)
end

--- Removes the preset with the given name (no-op if absent).
---@param name string
function DeletePreset(name)
    local kept, deleted = {}, GetDeleted()
    for _, preset in GetPresets() do
        if preset.Name ~= name then
            table.insert(kept, preset)
        elseif preset.Shared then
            deleted[name] = true
        end
    end
    Store(kept, deleted)
end

--- The prefs key holding the last launched game's seating (the rehost roster). Kept apart from the
--- presets on purpose: a preset is setup-only, a roster is who sat where in one particular game.
local LastRosterKey = "customlobby_last_roster"

--- One seat of the last launched game.
---@class UICustomLobbyRosterSeat
---@field Slot          number
---@field OwnerID       UILobbyPeerId     # a human's peer id (stable on FAF: the player id); an AI's is synthetic
---@field PlayerName    string
---@field Human         boolean
---@field AIPersonality? string
---@field Factions?     number[]
---@field Team?         number
---@field PlayerColor?  number

--- Saves the last launched game's seating (overwrites the previous one).
---@param roster UICustomLobbyRosterSeat[]
function SaveLastRoster(roster)
    Prefs.SetToCurrentProfile(LastRosterKey, roster)
    SavePreferences()
end

--- The last launched game's seating, or an empty list.
---@return UICustomLobbyRosterSeat[]
function GetLastRoster()
    return Prefs.GetFromCurrentProfile(LastRosterKey) or {}
end

--- The prefs key holding the closed seats of the last launched game.
local LastClosedSeatsKey = "customlobby_last_closed_seats"

--- The closed seats of the last launched game.
---@class UICustomLobbyClosedSeats
---@field ScenarioFile FileName | false       # the map they belong to
---@field Seats { Slot: number, SpawnMex: boolean }[]   # SpawnMex = closed, with extra mass on an adaptive map

--- Saves the last launched game's closed seats (overwrites the previous ones).
---@param closed UICustomLobbyClosedSeats
function SaveLastClosedSeats(closed)
    Prefs.SetToCurrentProfile(LastClosedSeatsKey, closed)
    SavePreferences()
end

--- The last launched game's closed seats, or nil when none were saved.
---@return UICustomLobbyClosedSeats | nil
function GetLastClosedSeats()
    return Prefs.GetFromCurrentProfile(LastClosedSeatsKey)
end

--- The prefs key holding each map's own option values from its last launch (Story 186), keyed by
--- the map without its version, so a newer version of the same map gets them too.
local MapOptionsKey = "customlobby_map_options"

--- The key a scenario's options are kept under: its path without the `.vNNNN` version.
---@param scenarioFile FileName
---@return string
local function MapKey(scenarioFile)
    return string.lower((string.gsub(scenarioFile, "%.v%d+", "")))
end

--- Saves a map's own option values (the keys its `_options.lua` declares) from a launch.
---@param scenarioFile FileName
---@param values table<string, any>
function SaveMapOptions(scenarioFile, values)
    if not scenarioFile or table.empty(values or {}) then
        return
    end
    local all = Prefs.GetFromCurrentProfile(MapOptionsKey) or {}
    all[MapKey(scenarioFile)] = values
    Prefs.SetToCurrentProfile(MapOptionsKey, all)
    SavePreferences()
end

--- A map's option values from its last launch, or nil.
---@param scenarioFile FileName | false
---@return table<string, any> | nil
function GetMapOptions(scenarioFile)
    if not scenarioFile then
        return nil
    end
    return (Prefs.GetFromCurrentProfile(MapOptionsKey) or {})[MapKey(scenarioFile)]
end

--- Renames a preset, preserving its position. Rejects a blank name or a collision with another
--- existing preset (returns false); returns true on success.
---@param oldName string
---@param newName string
---@return boolean
function RenamePreset(oldName, newName)
    if not newName or newName == "" or newName == oldName then
        return false
    end
    local presets = GetPresets()
    local target
    for _, preset in presets do
        if preset.Name == newName then
            return false                     -- collision with a different preset
        end
        if preset.Name == oldName then
            target = preset
        end
    end
    if not target then
        return false
    end
    local deleted = GetDeleted()
    deleted[newName] = nil
    if target.Shared then
        deleted[oldName] = true
    end
    target.Name = newName
    target.Shared = nil
    Store(presets, deleted)
    return true
end
