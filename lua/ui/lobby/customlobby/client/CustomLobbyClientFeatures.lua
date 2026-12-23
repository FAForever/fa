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

-- What the lobby and the FAF client do together, on top of `CustomLobbyClientLink`. Each feature is one entry of
-- `Features`: it registers what it wants to hear and says what it has to tell.
--
-- Only what concerns the player's own client goes over the link: its theme, friends, favourites, presets and what it can
-- show or read. Who plays what on which map is told to the server (`Server sync` in the controller), for everyone.
--
-- TO ADD A FEATURE: write a function that takes the lobby's trash bag and add it to `Features`.

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Link = import("/lua/ui/lobby/customlobby/client/customlobbyclientlink.lua")
local CustomLobbyTheme = import("/lua/ui/lobby/customlobby/customlobbytheme.lua")
local CustomLobbyClientPresets = import("/lua/ui/lobby/customlobby/client/customlobbyclientpresets.lua")
local CustomLobbyMapSlopes = import("/lua/ui/lobby/customlobby/client/customlobbymapslopes.lua")
local CustomLobbyMapFavorites = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapfavorites.lua")
local CustomLobbyChatModel = import("/lua/ui/lobby/customlobby/social/customlobbychatmodel.lua")
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")

local MaxNoticeLength = 300

--- What the player thinks of others, by their name in lower case.
---@type LazyVar<table<string, 'friend' | 'foe'>>
Relations = LazyVarCreate({})

--- What the player thinks of someone. Reads a LazyVar.
---@param name string
---@return 'friend' | 'foe' | nil
function RelationOf(name)
    return Relations()[string.lower(name)]
end

--- `Theme { theme }`: the lobby wears the theme the client is in.
local function Theme()
    Link.On('Theme', function(payload)
        if not CustomLobbyTheme.Set(payload.theme) then
            LOG("CustomLobby: unknown client theme " .. tostring(payload.theme))
        end
    end)
end

--- `Relations { friends, foes }`: names, whole lists each time. Friends and foes get their colour in the table.
local function Friends()
    Link.On('Relations', function(payload)
        local relations = {}
        for relation, names in { friend = payload.friends or {}, foe = payload.foes or {} } do
            for _, name in names do
                if type(name) == 'string' then
                    relations[string.lower(name)] = relation
                end
            end
        end
        Relations:Set(relations)
    end)
end

--- `Notice { text }`: a line in the player's own chat, from the client.
local function Notice()
    Link.On('Notice', function(payload)
        if type(payload.text) == 'string' and payload.text ~= "" then
            CustomLobbyChatModel.AppendSystem(CustomLobbyChatModel.GetSingleton(), string.sub(payload.text, 1, MaxNoticeLength))
        end
    end)
end

--- What tells the client of a favourite. The trash bag alone doesn't keep it alive.
local FavoritesObserver

--- `Favorites { maps }`: the folders of the favourite maps, the whole list each time. `SetFavorite { map, favorite }`
--- changes one, for the client to keep; its list follows.
---@param trash TrashBag
local function Favorites(trash)
    local heard = false
    Link.On('Favorites', function(payload)
        heard = true
        CustomLobbyMapFavorites.TakeOver(type(payload.maps) == 'table' and payload.maps or {})
    end)
    FavoritesObserver = trash:Add(LazyVarDerive(CustomLobbyMapFavorites.GetFavoritesVar(), function(favoritesLazy)
        local unshared = favoritesLazy().Unshared
        if heard then
            for map, favorite in unshared do
                Link.Send('SetFavorite', { map = map, favorite = favorite })
            end
        end
    end))
end

--- `UsePreset { name, setup }`: the preset the player hosted this game with. The map is the one picked in the client.
local function UsePreset()
    Link.On('UsePreset', function(payload)
        local setup = CustomLobbyClientPresets.FromLink(payload.setup)
        if setup then
            -- looked up late: the controller comes after the interface that sets this up
            import("/lua/ui/lobby/customlobby/customlobbycontroller.lua").RequestStartingSetup(setup, tostring(payload.name))
        end
    end)
end

--- What the current map has to reclaim when the game starts, trees, rocks and wrecks together. Without a client that
--- can tell it is false; without amounts the client doesn't know them, or not yet (`Pending`).
---@class UICustomLobbyMapReclaim
---@field Pending boolean
---@field Mass? number
---@field Energy? number

---@type LazyVar<UICustomLobbyMapReclaim | false>
MapReclaim = LazyVarCreate(false)

--- What asks for the reclaim. The trash bag alone doesn't keep them alive.
local ReclaimSource, ReclaimObserver

--- `GetMapReclaim { map }`: asks for what a map (a folder) has to reclaim. Only its .scmap says which props stand on
--- it, and Lua can't read that. `MapReclaim { map, props, wrecks }`, both `{ mass, energy }`: the answer, without the
--- two for a map that hides them or can't be read.
---@param trash TrashBag
local function Reclaim(trash)
    local asked = false
    Link.On('MapReclaim', function(payload)
        if payload.map ~= asked then
            return      -- the map has changed since
        end
        local reclaim = { Pending = false }
        if type(payload.props) == 'table' and type(payload.wrecks) == 'table' then
            reclaim.Mass = (tonumber(payload.props.mass) or 0) + (tonumber(payload.wrecks.mass) or 0)
            reclaim.Energy = (tonumber(payload.props.energy) or 0) + (tonumber(payload.wrecks.energy) or 0)
        end
        MapReclaim:Set(reclaim)
    end)
    local folder = trash:Add(LazyVarCreate(false))
    ReclaimSource = folder
    folder:Set(function()
        local scenario = CustomLobbyScenarioDerivedModel.GetScenarioVar()()
        if not (scenario and Link.Supports('GetMapReclaim')) then
            return false
        end
        local _, _, name = string.find(string.lower(scenario.File), "([^/]+)/[^/]+$")
        return name or false
    end)
    ReclaimObserver = trash:Add(LazyVarDerive(folder, function(folderLazy)
        local map = folderLazy()
        if map == asked then
            return
        end
        asked = map
        MapReclaim:Set(map and { Pending = true })
        if map then
            Link.Send('GetMapReclaim', { map = map })
        end
    end))
end

--- `OpenProfile { id, name }`: the client shows a player's profile. The seats' menu offers it.
---@param player UICustomLobbyPlayer
function OpenProfile(player)
    Link.Send('OpenProfile', { id = tonumber(player.OwnerID), name = player.PlayerName })
end

--- `OpenPatchnotes { version }`: the client shows the notes of a game version. The patchnotes dialog offers it.
---@param version number
function OpenPatchnotes(version)
    Link.Send('OpenPatchnotes', { version = version })
end

---@type (fun(trash: TrashBag))[]
local Features = { Theme, Friends, Notice, Favorites, CustomLobbyClientPresets.Setup, UsePreset, Reclaim, CustomLobbyMapSlopes.Setup }

--- Sets all features up and opens the link. The interface calls it once the models are there.
---@param trash TrashBag
function Setup(trash)
    for _, feature in Features do
        feature(trash)
    end
    Link.Open()
end
