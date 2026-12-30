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

-- The player's favourite maps, by their folder. With a FAF client that knows them they are the client's own: it sends
-- its list, and a change made here goes to it (`CustomLobbyClientFeatures`). What changes without one is kept as
-- `Unshared` until the next time there is one, so neither side loses anything.

local Prefs = import("/lua/user/prefs.lua")
local LazyVarCreate = import("/lua/lazyvar.lua").Create

local PrefsKey = "customlobby_favorites"
--- Where they were before, by scenario file.
local FormerPrefsKey = "customlobby_favoritemaps"

--- The folder of a map, in lower case.
---@param scenarioFile FileName
---@return string | nil
function FolderOf(scenarioFile)
    local _, _, folder = string.find(string.lower(scenarioFile), "^/maps/([^/]+)/")
    return folder
end

---@class UICustomLobbyMapFavorites
---@field Maps table<string, true>
---@field Unshared table<string, boolean>     # what the client doesn't know yet: a favourite now, or no longer

---@return UICustomLobbyMapFavorites
local function Load()
    local saved = Prefs.GetFromCurrentProfile(PrefsKey)
    if saved then
        return { Maps = table.copy(saved.Maps or {}), Unshared = table.copy(saved.Unshared or {}) }
    end
    local favorites = { Maps = {}, Unshared = {} }
    for file in Prefs.GetFromCurrentProfile(FormerPrefsKey) or {} do
        local folder = FolderOf(file)
        if folder then
            favorites.Maps[folder] = true
            favorites.Unshared[folder] = true
        end
    end
    return favorites
end

---@type LazyVar<UICustomLobbyMapFavorites>
local Favorites = LazyVarCreate(Load())

---@return LazyVar<UICustomLobbyMapFavorites>
function GetFavoritesVar()
    return Favorites
end

---@param favorites UICustomLobbyMapFavorites
local function Store(favorites)
    Prefs.SetToCurrentProfile(PrefsKey, favorites)
    Favorites:Set(favorites)
end

---@param scenarioFile FileName
---@return boolean
function IsFavorite(scenarioFile)
    return Favorites().Maps[FolderOf(scenarioFile) or ""] or false
end

---@param scenarioFile FileName
function Toggle(scenarioFile)
    local folder = FolderOf(scenarioFile)
    if not folder then
        return
    end
    local current = Favorites()
    local maps, unshared = table.copy(current.Maps), table.copy(current.Unshared)
    maps[folder] = not maps[folder] and true or nil
    unshared[folder] = maps[folder] or false
    Store({ Maps = maps, Unshared = unshared })
end

--- Takes the client's list over. What it doesn't know yet stays as it is here.
---@param folders string[]
function TakeOver(folders)
    local maps = {}
    for _, folder in folders do
        if type(folder) == 'string' then
            maps[string.lower(folder)] = true
        end
    end
    local unshared = {}
    for folder, favorite in Favorites().Unshared do
        if favorite ~= (maps[folder] or false) then
            unshared[folder] = favorite
        end
        maps[folder] = favorite and true or nil
    end
    Store({ Maps = maps, Unshared = unshared })
end
