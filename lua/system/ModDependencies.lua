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

-- Which installed mods a mod needs, and which it can't run beside.
--
-- A mod's uid changes with every version, yet `requires` and `conflicts` in a `mod_info.lua` list uids:
-- taken literally, "needs mod B" stops being true the day B is updated. What stays the same across
-- versions is the mod's **name** (the mod_info documentation in /lua/mods.lua asks for that, and the
-- FAF client updates mods by it). So a required uid that isn't installed is looked up by the name its
-- author gave in `requiresNames`, and another installed version of that mod takes its place.
--
-- Pure: it reads the mod table it is given and nothing else. Tested by /tests/utility/moddependencies.spec.lua.

---@class ModDependencies
---@field requires?    uidSet                  # installed uids the mod needs, directly or through another mod
---@field missing?     table<string, string>   # needed uids nothing installed can stand in for -> the mod's name, or the uid when its name is unknown
---@field conflicts?   uidSet                  # installed uids that can't be active beside it
---@field substitutes? table<string, string>   # needed uids that aren't installed -> the uid of the version used instead

---@param name string
---@return string
local function NameKey(name)
    return string.lower(name)
end

--- The version to prefer when several of a mod are installed: the highest, then the highest uid, so the
--- choice is the same on every machine that has them.
---@param a ModInfo
---@param b ModInfo
---@return boolean
local function IsNewer(a, b)
    local versionA, versionB = tonumber(a.version) or 0, tonumber(b.version) or 0
    if versionA ~= versionB then
        return versionA > versionB
    end
    return a.uid > b.uid
end

--- The newest installed mod called `name`, or nil.
---@param name string
---@param allMods table<string, ModInfo>
---@return ModInfo | nil
local function FindByName(name, allMods)
    local key = NameKey(name)
    local newest
    for _, mod in allMods do
        if mod.name and NameKey(mod.name) == key and (not newest or IsNewer(mod, newest)) then
            newest = mod
        end
    end
    return newest
end

--- Whether `mod` declares a conflict with `uid`.
---@param mod ModInfo
---@param uid string
---@return boolean
local function DeclaresConflict(mod, uid)
    for _, conflict in mod.conflicts or {} do
        if conflict == uid then
            return true
        end
    end
    return false
end

--- Whether two installed mods can't be active together: either says so, either is exclusive, or they are
--- two versions of one mod.
---@param a ModInfo
---@param b ModInfo
---@return boolean
local function InConflict(a, b)
    return a.exclusive or b.exclusive
        or DeclaresConflict(a, b.uid) or DeclaresConflict(b, a.uid)
        or (a.name ~= nil and b.name ~= nil and NameKey(a.name) == NameKey(b.name) and a.author == b.author)
end

--- Resolves the dependencies of the mod `uid`. Mods that require each other are fine.
---@param uid string
---@param allMods table<string, ModInfo>   # every installed mod, by uid
---@return ModDependencies
function Resolve(uid, allMods)
    local root = allMods[uid]
    local requires, missing, conflicts, substitutes = {}, {}, {}, {}
    if not root then
        return {}
    end

    local visited = {}
    local function visit(mod)
        visited[mod.uid] = true
        local names = mod.requiresNames or {}
        for _, required in mod.requires or {} do
            local name = names[required]
            local found = allMods[required]
            if not found and name then
                found = FindByName(name, allMods)
                if found then
                    substitutes[required] = found.uid
                end
            end
            if not found then
                missing[required] = name or required
            elseif not visited[found.uid] then
                requires[found.uid] = true
                visit(found)
            end
        end
    end
    visit(root)

    -- a required mod that clashes with a third one rules that one out just as well
    for otherUid, other in allMods do
        if not visited[otherUid] then
            for member in visited do
                if InConflict(allMods[member], other) then
                    conflicts[otherUid] = true
                    break
                end
            end
        end
    end

    local function orNil(set)
        return next(set) and set or nil
    end
    return {
        requires = orNil(requires),
        missing = orNil(missing),
        conflicts = orNil(conflicts),
        substitutes = orNil(substitutes),
    }
end
