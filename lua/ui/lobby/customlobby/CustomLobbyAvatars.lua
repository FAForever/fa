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

-- The FAF avatars of the people in the lobby. A player picks theirs in the FAF API, the server tells every client,
-- and only the client can fetch the image. There are two ways to it:
--
--   * a client with the link (client/CustomLobbyClientLink.lua) is asked for the avatar of each player who sits down;
--   * one without it hands its cache folder over with `/avatars <folder>`. A player option then carries the file name
--     (`/avatar`), as everyone's folder is a different one. That client fetches the image of somebody who just joined
--     while the lobby already shows them, so a missing file is looked for again for a while.

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Link = import("/lua/ui/lobby/customlobby/client/customlobbyclientlink.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")

--- What the client answered, by player name: the file, or false while it is fetched and for a player without one.
---@type LazyVar<table<string, FileName | false>>
local Answers = LazyVarCreate({})

--- What asks for the avatars. The trash bag alone doesn't keep them alive.
---@type LazyVar[]
local SeatObservers = {}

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
local function Resolve(name)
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

---@param name string
---@param file FileName | false
local function Remember(name, file)
    local answers = table.copy(Answers())
    answers[name] = file
    Answers:Set(answers)
end

--- The image of a player's avatar, or false while there is none. Reactive when read inside a LazyVar.
---@param player UICustomLobbyPlayer
---@return FileName | false
function Of(player)
    return player.PlayerName and Answers()[player.PlayerName] or Resolve(player.Avatar)
end

--- `GetAvatar { name }`: asks for the avatar of a player. `Avatar { name, file }`: the answer, without a file for a
--- player who wears none.
---@param trash TrashBag
function Setup(trash)
    -- a new lobby asks anew: a player may have changed theirs
    Answers:Set({})
    local asked = {}
    Link.On('Avatar', function(payload)
        if type(payload.name) == 'string' and type(payload.file) == 'string' then
            Remember(payload.name, payload.file)
        end
    end)
    SeatObservers = {}
    for slot, playerVar in CustomLobbyLaunchModel.GetSingleton().Players do
        SeatObservers[slot] = trash:Add(LazyVarDerive(playerVar, function(playerLazy)
            local player = playerLazy()
            local name = player and player.Human and player.PlayerName
            -- `Supports` first: it says when the client is there
            if Link.Supports('GetAvatar') and name and not asked[name] then
                asked[name] = true
                Link.Send('GetAvatar', { name = name })
            end
        end))
    end
end
