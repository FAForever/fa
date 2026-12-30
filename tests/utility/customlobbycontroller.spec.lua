local luft = require "./tests/packages/luft"

-- The decisions of the lobby's host and of a client, with the lobby's own models and rules. The engine, the disk and the
-- interface are replaced: `Lobby()` below sets up a lobby whose messages end up in a list.

-- what the file needs of the engine as it loads; it also replaces the `repr` that luft uses
Vector2 = function(x, y) return setmetatable({ x, y }, {}) end
local luftRepr = repr
dofile "./lua/system/utils.lua"
repr = luftRepr

local nothing = function() end

--- `luft.expect` passes whatever is expected of a nil, so it gets a text instead.
local function Expect(value)
    if value == nil then
        value = "nil"
    end
    return luft.expect(value)
end

--- The lobby's files that are used as they are, by the path that `import` gets. The disk may tell cases apart.
local Directory = "/lua/ui/lobby/customlobby/"
local Files = {
    "CustomLobbyController.lua", "CustomLobbyRules.lua", "CustomLobbySession.lua", "CustomLobbyMessages.lua",
    "CustomLobbyInstance.lua", "CustomLobbyExtensions.lua",
    "models/CustomLobbyLaunchModel.lua", "models/CustomLobbySessionModel.lua", "models/CustomLobbyLocalModel.lua",
    "social/CustomLobbyChatModel.lua",
}

--- What the disk has, for the tests to change.
local Installed, Mods, Scenario, Stored

--- A module of which every function does nothing.
local function EmptyModule(content)
    return setmetatable(content or {}, { __index = function() return nothing end })
end

--- The part of `lazyvar.lua` that the models use. The file itself has syntax that only the game's Lua knows.
---@param value any
---@return table
local function CreateLazyVar(value)
    return setmetatable({
        Value = value,
        Set = function(self, new) self.Value = new end,
        Destroy = nothing,
    }, { __call = function(self)
        if type(self.Value) == "function" then
            return self.Value()
        end
        return self.Value
    end })
end

--- A new front end: nothing is left of the lobbies before.
---@return table<string, table>   # `import`, and the globals
local function FrontEnd()
    Installed = { ["/big"] = 8, ["/small"] = 2 }
    Mods = {}
    Scenario = { Name = "Map" }
    Stored = {}

    local paths = {}
    for _, file in Files do
        paths[string.lower(Directory .. file)] = "." .. Directory .. file
    end

    local LaunchModel
    local modules = {
        ["/lua/lazyvar.lua"] = { Create = CreateLazyVar },
        ["/lua/factions.lua"] = { Factions = { { Key = "uef", DefaultSkin = "uef" }, { Key = "aeon", DefaultSkin = "aeon" } } },
        ["/lua/mods.lua"] = EmptyModule({
            AllMods = function() return Mods end,
            GetUiMods = function() return {} end,
            GetGameMods = function(uids)
                local list = {}
                for _, uid in table.keys(uids) do table.insert(list, Mods[uid]) end
                return list
            end,
        }),
        ["/lua/ui/optionutil.lua"] = EmptyModule({
            GetLobbyOptions = function() return {} end,
            GetModOptions = function() return {} end,
            GetModOptionsByMod = function() return {} end,
            SeedDefaults = function(_, values) return table.copy(values) end,
        }),
        ["/lua/ui/maputil.lua"] = { LoadScenario = function(file)
            if not Installed[file] then return nil end
            local armies = {}
            for army = 1, Installed[file] do armies[army] = "ARMY_" .. army end
            return { Configurations = { standard = { teams = { { armies = armies } } } } }
        end },
        ["/lua/gamecolors.lua"] = { GameColors = { PlayerColors = { 1, 2, 3, 4, 5, 6, 7, 8 }, ArmyColors = {} } },
        ["/lua/user/prefs.lua"] = EmptyModule(),
        ["/lua/version.lua"] = { GetVersionData = function() return "1", "FAF", "abcdef" end },
        ["/lua/ui/lobby/lobbycomm.lua"] = { GetDefaultPlayerOptions = function(name) return { PlayerName = name, Team = 1 } end },
        [Directory .. "customlobbypresets.lua"] = EmptyModule({
            LastGamePresetName = "lastGame",
            GetPreset = function() return Stored.Setup end,
            GetLastRoster = function() return Stored.Roster or {} end,
        }),
        [Directory .. "mapselect/customlobbymapcatalog.lua"] = EmptyModule({
            LoadInfo = function(file) return Installed[file] and {} or nil end,
            LoadOptions = function() return {} end,
            IsLoaded = function() return true end,
            GetScenarios = function() return {} end,
        }),
        [Directory .. "models/derived/customlobbyscenarioderivedmodel.lua"] = {
            GetScenario = function() return Installed[LaunchModel.GetSingleton().ScenarioFile()] and Scenario or false end,
            GetScenarioVar = function() return function() return Scenario end end,
        },
    }

    local env = setmetatable({}, { __index = _G })
    env._G = env
    env.moho = { lobby_methods = {} }
    env.Class = function(base) return function(content) return setmetatable(content, { __index = base }) end end
    env.ClassSimple = function(content)
        return setmetatable(content, { __call = function(class)
            local object = setmetatable({}, { __index = class })
            if class.__init then class.__init(object) end
            return object
        end })
    end
    env.TrashBag = function() return { Add = function(_, thing) return thing end, Destroy = nothing } end
    env.IsDestroyed = function(object) return not object or object.Gone or false end
    env.LOC = function(text) return text end
    env.LOCF = string.format
    env.Random = math.random
    env.GetSystemTimeSeconds = function() return 0 end
    for _, name in { "WARN", "LOG", "SPEW", "GpgNetSend", "ForkThread", "KillThread", "SavePreferences", "SetFrontEndData" } do
        env[name] = nothing
    end
    for _, name in { "GpgNetActive", "HasCommandLineArg", "GetCommandLineArg", "DiskGetFileInfo" } do
        env[name] = function() return false end
    end
    env.import = function(path)
        path = string.lower(path)
        if not modules[path] then
            if paths[path] then
                local module = setmetatable({ __moduleinfo = { name = path } }, { __index = env })
                modules[path] = module
                local chunk = assert(loadfile(paths[path]))
                setfenv(chunk, module)
                chunk()
            else
                modules[path] = EmptyModule()
            end
        end
        return modules[path]
    end
    LaunchModel = env.import(Directory .. "models/customlobbylaunchmodel.lua")
    return env
end

local function Human(id, slot, ready)
    return { PlayerName = "Player" .. id, OwnerID = id, Human = true, StartSpot = slot, Ready = ready or false,
        PlayerColor = slot, Factions = { 1 }, Faction = 1, Team = 1, MEAN = 1500, DEV = 100, NG = 5, PL = 1200,
        Version = "1", GameType = "FAF", Commit = "abcdef" }
end

local function Computer(id, slot)
    return { PlayerName = "AI", OwnerID = id, Human = false, StartSpot = slot, Ready = true, PlayerColor = slot, Factions = { 1 }, Faction = 1, Team = 1 }
end

--- A lobby on `/big` with player "1" as the host in the first seat; we are `localId`.
---@param env table
---@param localId? string
---@return table
local function Lobby(env, localId)
    localId = localId or "1"
    local lobby = { Sent = {}, Notices = {} }
    lobby.Launch = env.import(Directory .. "models/customlobbylaunchmodel.lua").SetupSingleton()
    lobby.Session = env.import(Directory .. "models/customlobbysessionmodel.lua").SetupSingleton(8)
    lobby.Local = env.import(Directory .. "models/customlobbylocalmodel.lua").SetupSingleton()
    lobby.Controller = env.import(Directory .. "customlobbycontroller.lua")
    lobby.Extensions = env.import(Directory .. "customlobbyextensions.lua")
    lobby.Launch.ScenarioFile:Set("/big")
    lobby.Launch.Players[1]:Set(Human("1", 1))

    local class = env.import(Directory .. "customlobbyinstance.lua").CustomLobbyInstance
    local instance = setmetatable({}, { __index = class })
    env.moho.lobby_methods.BroadcastData = function(_, data)
        table.insert(lobby.Sent, table.deepcopy(data))
        if data.Type == "SystemNotice" then table.insert(lobby.Notices, data.Text) end
    end
    env.moho.lobby_methods.SendData = function(_, peerId, data) table.insert(lobby.Sent, { To = peerId, Type = data.Type, Data = data }) end
    instance.IsHost = function() return localId == "1" end
    instance.GetLocalPlayerID = function() return localId end
    instance.GetLocalPlayerName = function() return "Player" .. localId end
    instance.LaunchGame = function(_, config) lobby.Launched = config end
    class.__init(instance)
    lobby.Instance = instance

    lobby.Local.LocalPeerId:Set(localId)
    lobby.Local.HostID:Set("1")
    lobby.Local.IsHost:Set(localId == "1")

    --- The messages of a type that were sent.
    lobby.Of = function(type)
        local list = {}
        for _, message in lobby.Sent do
            if message.Type == type then table.insert(list, message) end
        end
        return list
    end
    --- A message of another peer.
    lobby.Receive = function(sender, data)
        data.SenderID = sender
        instance:DataReceived(data)
    end
    --- The id of who has each seat, in one string.
    lobby.Seats = function()
        local seats = ""
        for slot = 1, 8 do
            local player = lobby.Launch.Players[slot]()
            seats = seats .. (player and player.OwnerID or ".")
        end
        return seats
    end
    --- Makes the controller know this instance.
    lobby.Host = function()
        lobby.Controller.OnHosting(instance)
        lobby.Launch.Players[1]:Set(Human("1", 1))
        lobby.Sent = {}
    end
    lobby.Join = function() lobby.Controller.OnConnectionToHostEstablished(instance, localId, "Player" .. localId, "1") end
    return lobby
end

luft.describe("A map with fewer seats", function()
    local function Shrink(prepare)
        local lobby = Lobby(FrontEnd())
        lobby.Host()
        prepare(lobby.Launch, lobby.Session)
        lobby.Controller.RequestSetScenario("/small")
        return lobby
    end

    luft.test("moves a player to a free seat, the next one to the observers", function()
        local lobby = Shrink(function(launch)
            launch.Players[5]:Set(Human("5", 5, true))
            launch.Players[7]:Set(Human("7", 7))
        end)
        Expect(lobby.Session.SlotCount()).to.be(2)
        Expect(lobby.Seats()).to.be("15......")
        Expect(lobby.Launch.Players[2]().StartSpot).to.be(2)
        Expect(lobby.Launch.Players[2]().Ready).to.be(false)
        Expect(lobby.Launch.Observers()[1].OwnerID).to.be("7")
        -- everyone hears of it
        local players = lobby.Of("SetPlayers")
        Expect(players[table.getn(players)].Players[5]).to.be(false)
    end)

    luft.test("removes an AI, and doesn't use a closed seat", function()
        local lobby = Shrink(function(launch, session)
            session.ClosedSlots:Set({ [2] = true, [6] = true })
            session.LockedSlots:Set({ [1] = true, [5] = true })
            launch.SpawnMex:Set({ [6] = true })
            launch.Players[4]:Set(Computer("ai", 4))
            launch.Players[5]:Set(Human("5", 5))
        end)
        Expect(lobby.Seats()).to.be("1.......")
        Expect(table.getn(lobby.Launch.Observers())).to.be(1)
        Expect(lobby.Session.ClosedSlots()[2]).to.be(true)
        Expect(lobby.Session.ClosedSlots()[6]).to.be("nil")
        Expect(lobby.Session.LockedSlots()[1]).to.be(true)
        Expect(lobby.Session.LockedSlots()[5]).to.be("nil")
        Expect(lobby.Launch.SpawnMex()[6]).to.be("nil")
    end)

    luft.test("does the same when it comes with a preset", function()
        local lobby = Lobby(FrontEnd())
        lobby.Host()
        lobby.Launch.Players[8]:Set(Human("8", 8))
        lobby.Controller.ApplySetup({ ScenarioFile = "/small", GameOptions = {} })
        Expect(lobby.Seats()).to.be("18......")
        lobby.Controller.ApplySetup({ ScenarioFile = "/big", GameOptions = {} })
        Expect(lobby.Session.SlotCount()).to.be(8)
        Expect(lobby.Seats()).to.be("18......")
    end)
end)

luft.describe("A joining player", function()
    luft.test("gets one place, however often it asks", function()
        local lobby = Lobby(FrontEnd())
        lobby.Host()
        for _ = 1, 3 do
            lobby.Receive("2", { Type = "AddPlayer", PlayerOptions = Human("x", 1) })
        end
        Expect(lobby.Seats()).to.be("12......")
        lobby.Receive("2", { Type = "AddPlayer", PlayerOptions = Human("x", 1), AsObserver = true })
        Expect(table.getn(lobby.Launch.Observers())).to.be(0)
    end)

    luft.test("is turned away with a name or clan that is too long", function()
        local lobby = Lobby(FrontEnd())
        lobby.Host()
        local player = Human("2", 1)
        player.PlayerName = string.rep("a", 1000)
        lobby.Receive("2", { Type = "AddPlayer", PlayerOptions = player })
        player = Human("3", 1)
        player.PlayerClan = string.rep("a", 1000)
        lobby.Receive("3", { Type = "AddPlayer", PlayerOptions = player })
        Expect(lobby.Seats()).to.be("1.......")
    end)
end)

luft.describe("The launch", function()
    local function TwoPlayers(hostReady, otherReady)
        local env = FrontEnd()
        local lobby = Lobby(env)
        lobby.Host()
        lobby.Launch.Players[1]:Set(Human("1", 1, hostReady))
        lobby.Launch.Players[2]:Set(Human("2", 2, otherReady))
        lobby.Local.PeerConnections:Set({ ["2"] = { "1" } })
        return lobby, env
    end

    luft.test("needs the host to be ready as well", function()
        Expect(TwoPlayers(false, true).Controller.LaunchBlockReason()).to.be("you are not ready")
        Expect(TwoPlayers(true, false).Controller.LaunchBlockReason()).to.be("not everyone is ready")
        Expect(TwoPlayers(true, true).Controller.LaunchBlockReason()).to.be("nil")
    end)

    luft.test("needs nobody to be ready offline", function()
        local lobby = Lobby(FrontEnd())
        lobby.Host()
        Expect(lobby.Controller.LaunchBlockReason()).to.be("you are not ready")
        lobby.Local.SinglePlayer:Set(true)
        Expect(lobby.Controller.LaunchBlockReason()).to.be("nil")
    end)

    luft.test("names the mods without the host's folders", function()
        local lobby = TwoPlayers(true, true)
        Mods = { a = { uid = "a", location = "/mods/host a" }, b = { uid = "b", location = "/mods/host b" } }
        lobby.Launch.GameMods:Set({ b = true, a = true })
        lobby.Controller.RequestLaunch()
        local mods = lobby.Of("LaunchGame")[1].GameConfig.GameMods
        Expect(mods[1]).to.be("a")
        Expect(mods[2]).to.be("b")
        Expect(lobby.Launched.GameMods[2].location).to.be("/mods/host b")
    end)

    luft.test("takes the mods from the player's own folders, in the host's order", function()
        local lobby = Lobby(FrontEnd(), "2")
        Mods = { a = { uid = "a", location = "/mods/mine a" }, b = { uid = "b", location = "/mods/mine b" } }
        lobby.Receive("1", { Type = "LaunchGame", GameConfig = {
            GameMods = { "b", "gone", "a" }, GameOptions = { ScenarioFile = "/big" }, PlayerOptions = { Human("2", 1) }, Observers = {},
        } })
        Expect(table.getn(lobby.Launched.GameMods)).to.be(2)
        Expect(lobby.Launched.GameMods[1].location).to.be("/mods/mine b")
        Expect(lobby.Launched.GameMods[2].location).to.be("/mods/mine a")
    end)

    luft.test("draws a random map in the next lobby after one ended during a draw", function()
        local lobby, env = TwoPlayers(true, true)
        local draws = 0
        env.ForkThread = function() draws = draws + 1 end
        lobby.Launch.GameOptions:Set({ RandomMap = "All" })
        lobby.Controller.RequestLaunch()
        lobby.Controller.RequestLaunch()
        Expect(draws).to.be(1)

        local nextLobby = Lobby(env)
        env.ForkThread = nothing
        nextLobby.Host()
        env.ForkThread = function() draws = draws + 1 end
        nextLobby.Launch.Players[1]:Set(Human("1", 1, true))
        nextLobby.Launch.GameOptions:Set({ RandomMap = "All" })
        nextLobby.Controller.RequestLaunch()
        Expect(draws).to.be(2)
    end)
end)

luft.describe("A rehost", function()
    luft.test("keeps no seats for the lobby after it", function()
        local env = FrontEnd()
        local lobby = Lobby(env)
        lobby.Host()
        Stored = { Setup = { ScenarioFile = "/big", GameOptions = {} }, Roster = { { Slot = 5, OwnerID = "2", Human = true } } }
        lobby.Controller.RequestRehost()
        lobby.Receive("2", { Type = "AddPlayer", PlayerOptions = Human("2", 1) })
        Expect(lobby.Seats()).to.be("1...2...")

        lobby = Lobby(env)
        lobby.Host()
        lobby.Receive("2", { Type = "AddPlayer", PlayerOptions = Human("2", 1) })
        Expect(lobby.Seats()).to.be("12......")
    end)
end)

luft.describe("A missing map", function()
    local function Pick(lobby, file)
        lobby.Receive("1", { Type = "SentLaunchInfo", ScenarioFile = file, GameOptions = {}, GameMods = {} })
    end

    luft.test("is reported each time the host picks it", function()
        local lobby = Lobby(FrontEnd(), "2")
        lobby.Join()
        Pick(lobby, "/missing")
        Pick(lobby, "/missing")
        Expect(table.getn(lobby.Of("MissingMap"))).to.be(1)
        Pick(lobby, "/big")
        Pick(lobby, "/missing")
        Expect(table.getn(lobby.Of("MissingMap"))).to.be(2)
    end)

    luft.test("is reported to the next host too", function()
        local env = FrontEnd()
        local lobby = Lobby(env, "2")
        lobby.Join()
        Pick(lobby, "/missing")
        lobby = Lobby(env, "2")
        lobby.Join()
        Pick(lobby, "/missing")
        Expect(table.getn(lobby.Of("MissingMap"))).to.be(1)
    end)

    luft.test("stays marked when a preset keeps the map", function()
        local lobby = Lobby(FrontEnd())
        lobby.Host()
        lobby.Receive("2", { Type = "AddPlayer", PlayerOptions = Human("2", 1) })
        lobby.Receive("2", { Type = "MissingMap", ScenarioFile = "/big" })
        Expect(lobby.Launch.Players[2]().BadMap).to.be(true)
        lobby.Controller.ApplySetup({ ScenarioFile = "/big", GameOptions = {} })
        Expect(lobby.Launch.Players[2]().BadMap).to.be(true)
        lobby.Controller.ApplySetup({ ScenarioFile = "/small", GameOptions = {} })
        Expect(lobby.Launch.Players[2]().BadMap).to.be("nil")
    end)
end)

luft.describe("The chat", function()
    luft.test("shows a player who came back and counts from the start again", function()
        local Chat = FrontEnd().import(Directory .. "social/customlobbychatmodel.lua")
        local model = Chat.GetSingleton()
        Chat.Receive(model, { Id = "2:1", SenderId = "2", SenderName = "B", Text = "first" })
        Chat.Receive(model, { Id = "2:1", SenderId = "2", SenderName = "B", Text = "back" })
        Expect(table.getn(model.Entries())).to.be(2)
        Expect(model.Entries()[2].Text).to.be("back")
    end)

    luft.test("confirms an own line instead of showing it twice", function()
        local Chat = FrontEnd().import(Directory .. "social/customlobbychatmodel.lua")
        local model = Chat.GetSingleton()
        Chat.Append(model, { Id = "1:1", SenderId = "1", SenderName = "A", Text = "hi", Status = "Pending", Kind = "chat" })
        Chat.Receive(model, { Id = "1:1", SenderId = "1", SenderName = "A", Text = "hi" })
        Expect(table.getn(model.Entries())).to.be(1)
        Expect(model.Entries()[1].Status).to.be("Confirmed")
    end)
end)

luft.describe("A message type of a UI mod", function()
    local function Poke(changes)
        local message = {
            Name = "Poke",
            Validate = function(_, data) return type(data.Text) == "string", "no Text" end,
            Accept = function(_, data) return data.SenderID ~= "3", "not from you" end,
            Handler = function(_, data) Stored.Poke = data.Text end,
        }
        for field, value in changes or {} do message[field] = value end
        return message
    end

    luft.test("arrives when it is valid and accepted", function()
        local lobby = Lobby(FrontEnd())
        Expect(lobby.Extensions.AddMessageType(Poke())).to.be(true)
        lobby.Receive("3", { Type = "Poke", Text = "refused" })
        lobby.Receive("2", { Type = "Poke", Text = 5 })
        Expect(Stored.Poke).to.be("nil")
        lobby.Receive("2", { Type = "Poke", Text = "hello" })
        Expect(Stored.Poke).to.be("hello")
    end)

    luft.test("is sent to one or to all, but no message of the lobby is", function()
        local lobby = Lobby(FrontEnd())
        lobby.Extensions.AddMessageType(Poke())
        Expect(lobby.Extensions.Broadcast({ Type = "Poke", Text = "early" })).to.be(false)
        lobby.Host()
        Expect(lobby.Extensions.Broadcast({ Type = "Poke", Text = "all" })).to.be(true)
        Expect(lobby.Extensions.Send("2", { Type = "Poke", Text = "one" })).to.be(true)
        Expect(lobby.Extensions.Broadcast({ Type = "SystemNotice", Text = "fake" })).to.be(false)
        Expect(table.getn(lobby.Of("Poke"))).to.be(2)
        Expect(lobby.Of("Poke")[2].To).to.be("2")
        Expect(table.getn(lobby.Of("SystemNotice"))).to.be(0)
    end)

    luft.test("can't replace the lobby's own, and needs all of its parts", function()
        local lobby = Lobby(FrontEnd())
        Expect(lobby.Extensions.AddMessageType(Poke({ Name = "LaunchGame" }))).to.be(false)
        Expect(lobby.Extensions.AddMessageType(Poke({ Accept = false }))).to.be(false)
        Expect(lobby.Extensions.GetMessageType("Poke")).to.be("nil")
    end)

    luft.test("does no harm when it fails, and ends with the lobby", function()
        local lobby = Lobby(FrontEnd())
        local fail = function() error("broken") end
        lobby.Extensions.AddMessageType(Poke({ Handler = fail }))
        lobby.Receive("2", { Type = "Poke", Text = "a" })
        lobby.Extensions.AddMessageType(Poke({ Validate = fail }))
        lobby.Receive("2", { Type = "Poke", Text = "b" })
        Expect(Stored.Poke).to.be("nil")
        lobby.Extensions.LoadFromMods()
        Expect(lobby.Extensions.GetMessageType("Poke")).to.be("nil")
    end)
end)
