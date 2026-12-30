local luft = require "./tests/packages/luft"

-- Hooks of `lobby.lua` are appended to it, and read names of the lobby while it loads. One that is missing is an error in
-- the game, which then has no lobby at all. This loads the file the way the game does, with stand-ins for those hooks.

local nothing = function() end

--- `luft.expect` passes whatever is expected of a nil, so it gets a text instead.
local function Expect(value)
    if value == nil then
        value = "nil"
    end
    return luft.expect(value)
end

--- A module without content: everything in it is a function that does nothing.
local function EmptyModule()
    return setmetatable({}, { __index = function() return nothing end })
end

--- Loads `lobby.lua` with `hook` appended. Reading a global that doesn't exist raises an error, as in the game.
---@param hook string
---@return table
local function LoadWithHook(hook)
    local file = assert(io.open("./lua/ui/lobby/lobby.lua", "r"))
    local source = file:read("*a")
    file:close()

    local players = { function() return { OwnerID = "7" } end, function() return false end, function() return { OwnerID = "9" } end }
    local lobby = setmetatable({
        HasCommandLineArg = function() return false end,
        import = function(path)
            if path == "/lua/factions.lua" then
                return { Factions = { { Key = "uef" }, { Key = "aeon" }, { Key = "cybran" }, { Key = "seraphim" } } }
            elseif string.find(path, "customlobbylaunchmodel", 1, true) then
                return { GetSingleton = function() return { Players = players } end }
            end
            return EmptyModule()
        end,
    }, { __index = function(_, name)
        local value = rawget(_G, name)
        if value == nil then
            error("access to nonexistent global variable \"" .. tostring(name) .. "\"", 2)
        end
        return value
    end })
    local chunk = assert(loadstring(source .. "\n" .. hook, "lobby.lua"))
    setfenv(chunk, lobby)
    chunk()
    return lobby
end

--- A hook that wraps functions the way hooks do.
---@param names string[]
---@return string
local function Wrapping(names)
    local hook = ""
    for _, name in ipairs(names) do
        hook = hook .. string.format("do local original = %s; assert(type(original) == 'function', '%s'); %s = function(...) return original(unpack(arg)) end end\n", name, name, name)
    end
    return hook
end

luft.describe("Hooks of the lobby", function()
    luft.test("scfa-re finds what it wraps, and what its engine calls", function()
        local lobby = LoadWithHook(Wrapping({
            "CreateLobby", "HostGame", "CreateUI", "CreateSlotsUI", "GetGameSettings", "InitLobbyComm", "ReturnToMenu",
            "ShowLobbyOptionsDialog", "TryLaunch", "UpdateGame", "refreshObserverList",
        }) .. "assert(type(MessageHandlers) == 'table'); assert(not (GUI or lobbyComm or gameInfo or HostUtils or localPlayerID))")
        Expect(lobby.FindSlotForID("9")).to.be(3)
        Expect(lobby.FindSlotForID("8")).to.be("nil")
        Expect(lobby.GetPlayerCount()).to.be(2)
        Expect(type(lobby.SetSlotInfo)).to.be("function")
    end)

    luft.test("fa-coop finds what it wraps", function()
        LoadWithHook(Wrapping({ "UpdateGame", "CreateUI", "SetGameOptions" }))
    end)

    luft.test("Nomads can add its faction", function()
        local lobby = LoadWithHook([[
            for k, v in FactionData.Factions do
                if not table.getn(FACTION_NAMES) then error() end
            end
            table.insert(FACTION_NAMES, table.getn(FACTION_NAMES), "nomads")
        ]])
        Expect(lobby.FACTION_NAMES[4]).to.be("seraphim")
        Expect(lobby.FACTION_NAMES[5]).to.be("nomads")
        Expect(lobby.FACTION_NAMES[6]).to.be("random")
    end)

    luft.test("a missing name is an error here as well", function()
        local ok = pcall(LoadWithHook, "local original = SomethingRemoved")
        Expect(ok).to.be(false)
    end)
end)
