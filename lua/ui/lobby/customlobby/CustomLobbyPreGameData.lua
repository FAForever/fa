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

-- What the blueprint loader needs to know from the lobby, handed over in the preference file: the game
-- loads its blueprints in a state of its own, before any launch option reaches it (`LoadPreGameData` in
-- /lua/system/Blueprints.lua reads it back). Two things:
--   * the map's folder, since a map may bring its own blueprints;
--   * the mods with a `mod_icons.lua`, which replace strategic icons.
--
-- Every peer writes its own right before it launches: the sim mods are the lobby's, the UI mods its own.

local Mods = import("/lua/mods.lua")

--- A mod that replaces strategic icons.
---@class UICustomLobbyIconMod
---@field Name string
---@field Author string
---@field Location FileName
---@field Identifier string   # the mod's folder name
---@field UID string

--- Whether a mod's icon configuration can be read and assigns icons.
---@param path FileName
---@return boolean
local function IsIconConfiguration(path)
    local environment = {}
    local ok, err = pcall(doscript, path, environment)
    if ok and (environment.UnitIconAssignments or environment.ScriptedIconAssignments) then
        return true
    end
    WARN("CustomLobby: '" .. path .. "' assigns no icons" .. (ok and "" or (": " .. tostring(err))))
    return false
end

--- The mods among `uids` that replace strategic icons.
---@param uids table<string, true>
---@return UICustomLobbyIconMod[]
local function FindIconMods(uids)
    local installed = Mods.AllMods()
    local iconMods = {}
    for uid in uids do
        local mod = installed[uid]
        local path = mod and (mod.location .. "/mod_icons.lua")
        if path and DiskGetFileInfo(path) and IsIconConfiguration(path) then
            table.insert(iconMods, {
                Name = mod.name or uid,
                Author = mod.author or "",
                Location = mod.location,
                Identifier = string.lower(Basename(mod.location, false)),
                UID = uid,
            })
        end
    end
    return iconMods
end

--- Writes the pre-game data for a game on `scenarioFile` with the sim mods `gameMods` plus this player's
--- own UI mods. A failure (another instance on this machine may hold the file) only costs the extras,
--- so it never stops a launch.
---@param scenarioFile FileName
---@param gameMods table<string, true>
function Write(scenarioFile, gameMods)
    local ok, err = pcall(function()
        SetPreference('PreGameData', {
            CurrentMapDir = Dirname(scenarioFile),
            IconReplacements = FindIconMods(table.assimilate(Mods.GetSelectedUIMods(), gameMods)),
        })
        SavePreferences()
    end)
    if not ok then
        WARN("CustomLobby: could not write the pre-game data: " .. tostring(err))
    end
end
