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

-- What a map has to reclaim when the game starts: trees, rocks and wrecks together. Only the .scmap says which of them
-- stand on it, and Lua can't read that. So the client counts them, once per map.

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local CustomLobbyMapSlopes = import("/lua/ui/lobby/customlobby/client/customlobbymapslopes.lua")
local Link = import("/lua/ui/lobby/customlobby/client/customlobbyclientlink.lua")

--- Without amounts the client doesn't know them, or not yet (`Pending`).
---@class UICustomLobbyMapReclaim
---@field Pending boolean
---@field Mass? number
---@field Energy? number

--- What the client said, by map folder.
---@type LazyVar<table<string, UICustomLobbyMapReclaim>>
local Counted = LazyVarCreate({})

---@param map string
---@param reclaim UICustomLobbyMapReclaim
local function Remember(map, reclaim)
    local counted = table.copy(Counted())
    counted[map] = reclaim
    Counted:Set(counted)
end

--- Asks for the reclaim of a map, once. Without a client that can count it nothing happens.
---@param scenario UILobbyScenarioInfo
function Request(scenario)
    local map = CustomLobbyMapSlopes.FolderOf(scenario.file)
    if map and not scenario.hidePreviewMarkers and not Counted()[map] and Link.Supports('GetMapReclaim') then
        Remember(map, { Pending = true })
        Link.Send('GetMapReclaim', { map = map })
    end
end

--- The mass and energy on a map: counted by the client, or else what the map says of itself. Reads LazyVars.
---@param scenario UILobbyScenarioInfo
---@return number | false mass
---@return number | false energy
---@return boolean known          # false while nobody has said anything about it, or nobody can
function Of(scenario)
    -- a map that is generated to be explored keeps this to itself
    if scenario.hidePreviewMarkers then
        return false, false, false
    end
    local map = CustomLobbyMapSlopes.FolderOf(scenario.file)
    local counted = map and Counted()[map]
    if counted and counted.Mass then
        return counted.Mass, counted.Energy, true
    end
    local own = scenario.reclaim
    if type(own) == "table" and type(own[1]) == "number" and type(own[2]) == "number" and own[1] + own[2] > 0 then
        return own[1], own[2], true
    end
    return false, false, false
end

--- `GetMapReclaim { map }`: asks for a map (a folder). `MapReclaim { map, props, wrecks }`, both `{ mass, energy }`: the
--- answer, without the two for a map that hides them or can't be read.
function Setup()
    -- a new lobby asks anew: the map may have been changed since, or installed
    Counted:Set({})
    Link.On('MapReclaim', function(payload)
        if type(payload.map) ~= 'string' then
            return
        end
        local reclaim = { Pending = false }
        if type(payload.props) == 'table' and type(payload.wrecks) == 'table' then
            reclaim.Mass = (tonumber(payload.props.mass) or 0) + (tonumber(payload.wrecks.mass) or 0)
            reclaim.Energy = (tonumber(payload.props.energy) or 0) + (tonumber(payload.wrecks.energy) or 0)
        end
        Remember(payload.map, reclaim)
    end)
end
