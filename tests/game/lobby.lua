-- Opens the real lobby as its host, on a map with eight slots. The network is replaced: the tests play the other
-- players, and look at the state of the lobby. `dofile` returns the table `Lobby`

local Engine = StartEngine("user")

--#region A map, and the network

local Slots = 8
do
    local armies, markers = {}, {}
    for k = 1, Slots do
        armies[k] = string.format("'ARMY_%d'", k)
        markers[k] = string.format("['ARMY_%d'] = { type = 'Blank Marker', position = { %d, 10, 100 } }", k, k * 50)
    end
    local list = table.concat(armies, ", ")
    Engine.AddFile("/maps/test/test_scenario.lua", string.format([[
        version = 3
        ScenarioInfo = {
            name = 'Test', description = '', type = 'skirmish', starts = true, preview = '', size = { 512, 512 },
            map = '/maps/test/test.scmap', save = '/maps/test/test_save.lua', script = '/maps/test/test_script.lua',
            Configurations = { standard = { teams = { { name = 'FFA', armies = { %s } } }, customprops = {} } },
        }
    ]], list))
    Engine.AddFile("/maps/test/test_save.lua", string.format(
        "Scenario = { MasterChain = { _MASTERCHAIN_ = { Markers = { %s } } }, Armies = {} }",
        table.concat(markers, ", ")
    ))
    Engine.AddFile("/maps/test/test_script.lua", "")
    Engine.AddFile("/maps/test/test.scmap", "")
    Engine.Preferences.profile.profiles[1].LastScenario = "/maps/test/test_scenario.lua"
end

local comm = {
    IsHost = function() return true end,
    GetLocalPlayerID = function() return "1" end,
    GetLocalPlayerName = function() return "Host" end,
    GetPeers = function() return {} end,
    GetPeer = function() return { quiet = 0, ping = 50, status = "Established", establishedPeers = {} } end,
    BroadcastData = function() end,
    SendData = function() end,
    EjectPeer = function(self, id) self:PeerDisconnected("?", id) end,
    HostGame = function() end,
    Destroy = function() end,
    MakeValidGameName = function(self, name) return name end,
    MakeValidPlayerName = function(self, id, name) return name end,
}
function InternalCreateLobby()
    return comm
end

local lobby = import("/lua/ui/lobby/lobby.lua")
lobby.ReallyCreateLobby("UDP", 0, "Host", 1, nil, GetFrame(0), function() end, true)
comm:Hosting()

--#endregion

local Lobby = {
    -- the state of the lobby that all players see
    GameInfo = Engine.GetUpvalue(comm.Hosting, "gameInfo"),
}

--- Lets the host receive a message of a player
---@param id string
---@param name string
---@param data table
function Lobby.Receive(id, name, data)
    data.SenderID, data.SenderName = id, name
    comm:DataReceived(data)
end

--- Lets a player join
---@param id string
---@param name string
---@param options? table<string, any> # replace what a normal player sends, defaults to none
function Lobby.Join(id, name, options)
    local version, gameType, commit = import("/lua/version.lua").GetVersionData()
    local player = {
        PlayerName = name, OwnerID = id, Human = true, PlayerColor = 3, ArmyColor = 3, Faction = 1, Team = 1,
        PL = 1000, NG = 10, MEAN = 1500, DEV = 100, PlayerClan = "", Country = "de", StartSpot = 1, Ready = false,
        Civilian = false, AIPersonality = "", BadMap = false, ObserverListIndex = -1,
        Version = version, GameType = gameType, Commit = commit,
    }
    for key, value in options or {} do
        player[key] = value
    end
    Lobby.Receive(id, name, { Type = "AddPlayer", PlayerOptions = player })
end

--- Ends the connection to a player
---@param id string
---@param name string
function Lobby.Leave(id, name)
    comm:PeerDisconnected(name, id)
end

--- Returns the slots with a player, such as "1:Host 3:Anna"
---@return string
function Lobby.GetPlayers()
    local names = {}
    for slot = 1, Slots do
        local player = Lobby.GameInfo.PlayerOptions[slot]
        if player then
            table.insert(names, slot .. ":" .. player.PlayerName)
        end
    end
    return table.concat(names, " ")
end

return Lobby
