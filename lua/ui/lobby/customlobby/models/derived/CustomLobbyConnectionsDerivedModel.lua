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

-- DERIVED MODEL — read-only. See /lua/ui/lobby/customlobby/models/derived/CLAUDE.md.
--
-- The **connections among everyone in the lobby**: the rules of `CustomLobbyConnections` applied to the people (launch
-- model), whom each has reached and what they measure (local model). The ping column, the observers, the button in the
-- header and the connections dialog read it.
--
-- What there is to say about them in words is here too, so all of these say the same.

local LazyVarCreate = import("/lua/lazyvar.lua").Create

local CustomLobbyConnections = import("/lua/ui/lobby/customlobby/customlobbyconnections.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbySession = import("/lua/ui/lobby/customlobby/customlobbysession.lua")

--- Someone in the lobby who isn't an AI.
---@class UICustomLobbyPerson
---@field Id UILobbyPeerId
---@field Name string
---@field Seat number | false      # false for an observer

---@class UICustomLobbyConnectionsBundle : UICustomLobbyConnections
---@field People UICustomLobbyPerson[]     # by their seats, then the observers

---@type UICustomLobbyConnectionsDerivedModel | nil
local Instance = nil

--- Everyone but the AIs. Reads LazyVars.
---@return UICustomLobbyPerson[]
local function BuildPeople()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local people = {}
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player and player.Human then
            table.insert(people, { Id = player.OwnerID, Name = player.PlayerName or "?", Seat = slot })
        end
    end
    for _, observer in launch.Observers() or {} do
        table.insert(people, { Id = observer.OwnerID, Name = observer.PlayerName or "?", Seat = false })
    end
    return people
end

---@return UICustomLobbyConnectionsBundle
local function Build()
    local model = CustomLobbyLocalModel.GetSingleton()
    local localId = model.LocalPeerId()
    local people = BuildPeople()
    local ids = {}
    for index, person in ipairs(people) do
        ids[index] = person.Id
    end
    local pings = table.copy(model.PeerPings())
    pings[localId] = model.Pings()
    local bundle = CustomLobbyConnections.Judge(ids, model.PeerConnections(), pings, model.FailedLinks(), localId)
    bundle.People = people
    return bundle
end

---@class UICustomLobbyConnectionsDerivedModel : Destroyable
---@field Connections LazyVar<UICustomLobbyConnectionsBundle>
---@field Destroyed boolean
local ConnectionsModel = ClassSimple {

    ---@param self UICustomLobbyConnectionsDerivedModel
    __init = function(self)
        self.Destroyed = false
        self.Connections = LazyVarCreate()
        self.Connections:Set(Build)
    end,

    ---@param self UICustomLobbyConnectionsDerivedModel
    Destroy = function(self)
        if self.Destroyed then
            return
        end
        self.Destroyed = true
        self.Connections:Destroy()
        if Instance == self then
            Instance = nil
        end
    end,
}

---@return UICustomLobbyConnectionsDerivedModel
function SetupSingleton()
    Instance = ConnectionsModel()
    CustomLobbySession.GetTrash():Add(Instance)
    return Instance
end

---@return UICustomLobbyConnectionsDerivedModel
function GetSingleton()
    if not Instance then
        SetupSingleton()
    end
    return Instance --[[@as UICustomLobbyConnectionsDerivedModel]]
end

---@return LazyVar<UICustomLobbyConnectionsBundle>
function GetConnectionsVar()
    return GetSingleton().Connections
end

-------------------------------------------------------------------------------
--#region In words

--- What each state is called.
---@type table<UICustomLobbyLinkState, UnlocalizedString>
StateNames = {
    good = "<LOC customlobby_0089>Connected",
    slow = "<LOC customlobby_0090>Slow connection",
    connecting = "<LOC customlobby_0091>Connecting",
    failed = "<LOC customlobby_0092>No connection",
}

---@param connections UICustomLobbyConnectionsBundle
---@param id UILobbyPeerId
---@return string
local function NameOf(connections, id)
    for _, person in connections.People do
        if person.Id == id then
            return person.Name
        end
    end
    return "?"
end

--- The two names of a link.
---@param connections UICustomLobbyConnectionsBundle
---@param link UICustomLobbyLink
---@return string
function DescribePair(connections, link)
    return NameOf(connections, link.A) .. " - " .. NameOf(connections, link.B)
end

--- A link's state, and its ping if there is one.
---@param link UICustomLobbyLink
---@return string
function DescribeState(link)
    return LOC(StateNames[link.State]) .. (link.Ping and ", " .. link.Ping .. " ms" or "")
end

--- What is to be said about someone's connections: a headline, our ping to them, and each link that isn't good.
---@param connections UICustomLobbyConnectionsBundle
---@param id UILobbyPeerId
---@return string title
---@return string body
function DescribePeer(connections, id)
    local peer = connections.Peers[id]
    local lines = {}
    if peer.Ping then
        table.insert(lines, LOCF("<LOC customlobby_0093>Ping to you: %d ms", peer.Ping))
    end
    for _, link in peer.Problems do
        table.insert(lines, DescribePair(connections, link) .. ": " .. DescribeState(link))
    end
    local title = table.empty(peer.Problems) and "<LOC customlobby_0094>Connected to everyone" or StateNames[peer.State]
    return LOC(title), table.concat(lines, "\n")
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

---@param newModule any
function __moduleinfo.OnReload(newModule)
    if Instance then
        Instance:Destroy()
        newModule.SetupSingleton()
    end
end

function __moduleinfo.OnDirty()
    ForkThread(
        function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end
    )
end

--#endregion
