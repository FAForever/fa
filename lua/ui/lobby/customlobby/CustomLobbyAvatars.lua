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

-- The FAF avatars of the people in the lobby. The FAF client keeps the images in a cache folder and hands
-- that folder over with `/avatars <folder>`. A player option carries only the file name (`/avatar`), as
-- everyone's folder is a different one. The client fetches the image of somebody who just joined while
-- the lobby already shows them, so a missing file is looked for again for a while.

local LazyVarCreate = import("/lua/lazyvar.lua").Create

--- How often a missing image is looked for, and for how long, in seconds.
local RetryInterval = 2
local RetryTimeout = 60

local argument = GetCommandLineArg("/avatars", 1)

--- The client's avatar folder, false when the game wasn't started by it.
---@type FileName | false
local Directory = argument and argument[1] or false

--- The files found so far, by name.
---@type table<string, FileName>
local Paths = {}

--- The files that aren't there yet, by name, with the time to give up on them.
---@type table<string, number>
local Missing = {}

--- Grows when a missing file turned up, so that whoever asked for it asks again.
---@type LazyVar<number>
local Revision = LazyVarCreate(0)

local RetryThread = false

--- How often we looked for a file.
local Attempts = 0

--- Looks for a file and remembers it.
---@param name string
---@return boolean
local function Find(name)
    -- the engine remembers a path it could not load, so each attempt spells it differently
    Attempts = Attempts + 1
    local path = Directory .. string.rep("/.", Attempts) .. "/" .. name
    -- the folder isn't mounted, so `DiskGetFileInfo` knows nothing about it, but textures load from there
    if GetTextureDimensions(path) then
        Paths[name] = path
        Missing[name] = nil
    end
    return Paths[name] ~= nil
end

local function RetryMissing()
    while not table.empty(Missing) do
        WaitSeconds(RetryInterval)
        local found = false
        for name, deadline in table.copy(Missing) do
            if Find(name) then
                found = true
            elseif GetSystemTimeSeconds() > deadline then
                Missing[name] = nil
            end
        end
        if found then
            Revision:Set(Revision() + 1)
        end
    end
    RetryThread = false
end

--- The image file of an avatar, or false while there is none. Reactive when read inside a LazyVar.
---@param name? string     # the `Avatar` of a player, sent by that player
---@return FileName | false
function Resolve(name)
    -- a plain file name only: it comes from another machine
    if not Directory or type(name) ~= 'string' or not string.find(name, "^[%w%%_%-%.]+%.%a+$") then
        return false
    end
    Revision()
    if not Paths[name] and not Find(name) and not Missing[name] then
        Missing[name] = GetSystemTimeSeconds() + RetryTimeout
        RetryThread = RetryThread or ForkThread(RetryMissing)
    end
    return Paths[name] or false
end
