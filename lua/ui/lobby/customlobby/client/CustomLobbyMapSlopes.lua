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

-- Where units can go on a map: a picture of its slopes in the colours of the FAF map editor, to lie over the map's
-- preview. Only the .scmap says how high the ground is, and Lua can't read that. So the client paints the picture,
-- keeps it in its cache and says where. It is only asked when the player wants to see one: the engine never frees a
-- texture.

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local Link = import("/lua/ui/lobby/customlobby/client/customlobbyclientlink.lua")

--- The pictures by map folder: the file, or false while the client works on it and for a map without one.
---@type LazyVar<table<string, FileName | false>>
local Files = LazyVarCreate({})

---@param map string
---@param file FileName | false
local function Remember(map, file)
    local files = table.copy(Files())
    files[map] = file
    Files:Set(files)
end

--- Whether there is a client that can paint them. Reads a LazyVar.
---@return boolean
function IsAvailable()
    return Link.Supports('GetMapSlopes')
end

--- The folder of a scenario file, by which the client knows the map.
---@param scenarioFile? FileName
---@return string | false
function FolderOf(scenarioFile)
    if not scenarioFile then
        return false
    end
    local _, _, name = string.find(string.lower(scenarioFile), "([^/]+)/[^/]+$")
    return name or false
end

--- Asks for the picture of a map, once.
---@param map string
function Request(map)
    if Files()[map] == nil and IsAvailable() then
        Remember(map, false)
        Link.Send('GetMapSlopes', { map = map })
    end
end

--- The picture of a map, once it is there. Reads a LazyVar.
---@param map string | false
---@return FileName | false
function FileOf(map)
    return map and Files()[map] or false
end

--- `GetMapSlopes { map }`: asks for the picture of a map (a folder). `MapSlopes { map, file }`: the answer, without
--- a file for a map that hides its layout or can't be read.
function Setup()
    -- a new lobby asks anew: the map may have been changed since, or installed
    Files:Set({})
    Link.On('MapSlopes', function(payload)
        if type(payload.map) == 'string' and type(payload.file) == 'string' then
            Remember(payload.map, payload.file)
        end
    end)
end
