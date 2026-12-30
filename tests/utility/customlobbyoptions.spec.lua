local luft = require "./tests/packages/luft"

-- The list of options that the lobby shows, from the lobby's own options, the map's and the mods'.

-- what the file needs of the engine as it loads; it also replaces the `repr` that luft uses
Vector2 = function(x, y) return setmetatable({ x, y }, {}) end
local luftRepr = repr
dofile "./lua/system/utils.lua"
repr = luftRepr

local nothing = function() end

--- A variable that computes its value each time, instead of `lazyvar.lua`.
local function CreateLazyVar(value)
    return setmetatable({ Value = value, Set = function(self, new) self.Value = new end, Destroy = nothing },
        { __call = function(self) return self.Value end })
end

local function Option(key, valueCount)
    local values = {}
    for index = 1, valueCount do
        values[index] = { key = index, text = "Value " .. index }
    end
    return { key = key, label = key, default = 1, values = values }
end

--- The keys that the lobby shows, by category.
---@param sources { Lobby: ScenarioOption[], Map: ScenarioOption[], Mods: table<string, ScenarioOption[]> }
---@return table<string, string>
local function Shown(sources)
    local module
    local gameMods = {}
    for uid in sources.Mods do
        gameMods[uid] = true
    end
    local env = setmetatable({
        LOC = function(text) return text end,
        ClassSimple = function(content)
            return setmetatable(content, { __call = function(class)
                local object = setmetatable({}, { __index = class })
                class.__init(object)
                return object
            end })
        end,
        TrashBag = function() return { Add = function(_, thing) return thing end, Destroy = nothing } end,
        pcall = pcall,
        DiskGetFileInfo = function() return true end,
    }, { __index = _G })
    local optionUtil
    local function Load(path)
        local loaded = setmetatable({ __moduleinfo = {} }, { __index = env })
        local chunk = assert(loadfile(path))
        setfenv(chunk, loaded)
        chunk()
        return loaded
    end
    local mods = {}
    for uid in sources.Mods do
        mods[uid] = { uid = uid, name = uid, location = "/mods/" .. uid }
    end
    env.import = function(path)
        path = string.lower(path)
        if path == "/lua/lazyvar.lua" then
            return { Create = CreateLazyVar, Derive = function(source, callback) callback(source) return source end }
        elseif path == "/lua/ui/optionutil.lua" then
            optionUtil = optionUtil or Load("./lua/ui/optionutil.lua")
            return optionUtil
        elseif path == "/lua/ui/lobby/lobbyoptions.lua" then
            return { teamOptions = sources.Lobby, globalOpts = {}, AIOpts = {} }
        elseif path == "/lua/mods.lua" then
            return { AllMods = function() return mods end }
        elseif string.find(path, "customlobbymapcatalog", 1, true) then
            return { LoadOptions = function() return sources.Map end }
        elseif string.find(path, "customlobbyscenarioderivedmodel", 1, true) then
            local scenario = CreateLazyVar({ File = "/map", Name = "Map" })
            return { GetScenarioVar = function() return scenario end, GetScenario = scenario }
        elseif string.find(path, "customlobbylaunchmodel", 1, true) then
            return { GetSingleton = function() return { GameOptions = CreateLazyVar({}), GameMods = CreateLazyVar(gameMods) } end }
        elseif string.find(path, "customlobbysession", 1, true) then
            return { GetTrash = env.TrashBag }
        end
        for uid, options in sources.Mods do
            if string.find(path, "/mods/" .. string.lower(uid), 1, true) then
                return { AIOpts = options }
            end
        end
        return setmetatable({}, { __index = function() return nothing end })
    end
    module = Load("./lua/ui/lobby/customlobby/models/derived/CustomLobbyOptionsDerivedModel.lua")

    local shown = {}
    for _, category in module.GetSingleton().Options().Categories do
        local keys = {}
        for _, option in category.Options do
            table.insert(keys, option.Key)
        end
        shown[category.Key] = table.concat(keys, " ")
    end
    return shown
end

luft.describe("The options of the lobby", function()
    luft.test("leave out those with a single value, wherever they come from", function()
        local shown = Shown({
            Lobby = { Option("Share", 2), Option("Hidden", 1), Option("Victory", 3) },
            Map = { Option("MapHidden", 1), Option("MapOption", 2) },
            Mods = { one = { Option("ModHidden", 1) }, two = { Option("ModOption", 2), Option("ModHidden2", 1) } },
        })
        luft.expect(shown.lobby or "nil").to.be("Share Victory")
        luft.expect(shown.scenario or "nil").to.be("MapOption")
        luft.expect(shown["mod:two"] or "nil").to.be("ModOption")
        luft.expect(shown["mod:one"] or "nil").to.be("nil")
    end)
end)
