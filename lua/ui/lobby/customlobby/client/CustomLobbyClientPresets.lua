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

-- Keeps the setup presets of the lobby (`CustomLobbyPresets`) and those of the FAF client the same list. The client's
-- counts. What was saved, renamed or deleted here goes to it, also what happened in a lobby without a client before.
--
-- On the link a setup is `{ map, options, mods, restrictions }`: a scenario file, values by option key, uids and keys.

local Link = import("/lua/ui/lobby/customlobby/client/customlobbyclientlink.lua")
local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local CustomLobbyPresets = import("/lua/ui/lobby/customlobby/customlobbypresets.lua")

local Array = { __jsontype = 'array' }
local Object = { __jsontype = 'object' }
local Plain = { string = true, number = true, boolean = true }

--- The strings of a list, without anything else that is in it.
---@param list any
---@return string[]
local function Strings(list)
    local strings = {}
    for _, value in type(list) == 'table' and list or {} do
        if type(value) == 'string' then
            table.insert(strings, value)
        end
    end
    return strings
end

--- The option values a preset can carry.
---@param options any
---@return table<string, string | number | boolean>
local function Values(options)
    local values = {}
    for key, value in type(options) == 'table' and options or {} do
        if type(key) == 'string' and Plain[type(value)] then
            values[key] = value
        end
    end
    return values
end

--- A setup as it crosses the link.
---@param setup UICustomLobbySetupSnapshot
---@return table
function ToLink(setup)
    return {
        map = setup.ScenarioFile or nil,
        options = setmetatable(Values(setup.GameOptions), Object),
        mods = setmetatable(table.keys(setup.GameMods or {}), Array),
        restrictions = setmetatable(Strings(setup.Restrictions), Array),
    }
end

--- A setup that came over the link, or nil if it is none.
---@param setup any
---@return UICustomLobbySetupSnapshot | nil
function FromLink(setup)
    if type(setup) ~= 'table' then
        return nil
    end
    local mods = {}
    for _, uid in Strings(setup.mods) do
        mods[uid] = true
    end
    return {
        ScenarioFile = type(setup.map) == 'string' and setup.map or false,
        GameOptions = Values(setup.options),
        GameMods = mods,
        Restrictions = Strings(setup.restrictions),
    }
end

--- Whether two setups that both crossed the link are the same.
---@param a UICustomLobbySetupSnapshot
---@param b UICustomLobbySetupSnapshot
---@return boolean
local function IsSame(a, b)
    return a.ScenarioFile == b.ScenarioFile and table.equal(a.GameOptions, b.GameOptions)
        and table.equal(a.GameMods, b.GameMods) and table.equal(a.Restrictions, b.Restrictions)
end

--- Which lobby offered a preset. A client may not take one, and then the next lobby offers it again, not this one.
local Offer = tostring({})

--- Whether the client sent its presets already. Before that nobody knows what it lacks.
local Heard = false

--- Tells the client what it doesn't know yet.
local function Share()
    if not (Heard and Link.Supports('SavePreset') and Link.Supports('DeletePreset')) then
        return
    end
    local presets, names = CustomLobbyPresets.GetPresets(), {}
    for _, preset in presets do
        names[string.lower(preset.Name)] = true
        if preset.Name ~= CustomLobbyPresets.LastGamePresetName and preset.Shared ~= true and preset.Shared ~= Offer then
            preset.Shared = Offer
            Link.Send('SavePreset', { name = preset.Name, setup = ToLink(preset.Setup) })
        end
    end
    CustomLobbyPresets.Store(presets, nil, true)
    -- a name that only changed its case is the same one to the client
    for name in CustomLobbyPresets.GetDeleted() do
        if not names[string.lower(name)] then
            Link.Send('DeletePreset', { name = name })
        end
    end
end

--- Takes the client's list over: `Presets { presets = { { name, setup } } }`.
---@param payload table
local function TakeOver(payload)
    local theirs, order = {}, {}
    for _, entry in type(payload.presets) == 'table' and payload.presets or {} do
        local setup = type(entry) == 'table' and FromLink(entry.setup)
        if setup and type(entry.name) == 'string' and entry.name ~= CustomLobbyPresets.LastGamePresetName then
            theirs[entry.name] = setup
            table.insert(order, entry.name)
        end
    end

    -- presets are only deleted here, so a client that starts without any is a new one, not one that lost them
    local isNew = not Heard and table.empty(order)
    local presets, known = {}, {}
    for _, preset in CustomLobbyPresets.GetPresets() do
        local setup = theirs[preset.Name]
        if isNew then
            preset.Shared = nil
        end
        known[preset.Name] = true
        if setup and (preset.Shared == true or IsSame(setup, FromLink(ToLink(preset.Setup)))) then
            preset.Setup = setup
            preset.Shared = true
        end
        if setup or preset.Shared ~= true then
            table.insert(presets, preset)
        end
    end
    local deleted = CustomLobbyPresets.GetDeleted()
    for name in deleted do
        if not theirs[name] then
            deleted[name] = nil
        end
    end
    for _, name in order do
        if not known[name] and not deleted[name] then
            table.insert(presets, { Name = name, Setup = theirs[name], Shared = true })
        end
    end
    Heard = true
    CustomLobbyPresets.Store(presets, deleted)
end

--- What shares a change. The trash bag alone doesn't keep it alive.
local ShareObserver

---@param trash TrashBag
function Setup(trash)
    Heard = false
    Offer = tostring({})
    Link.On('Presets', TakeOver)
    ShareObserver = trash:Add(LazyVarDerive(CustomLobbyPresets.Revision, function(revisionLazy)
        revisionLazy()
        Share()
    end))
end
