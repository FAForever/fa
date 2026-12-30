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

-- Who is connected to whom, and how well: the rules behind the ping column and the connections dialog. Pure functions
-- on plain tables, tested in tests/utility/customlobbyconnections.spec.lua.
--
-- The game launches only when everyone holds a connection to everyone else. Each peer reports whom it has reached (the
-- engine's `EstablishedPeers`), so a pair counts as connected once both sides say so. We have no report of our own; the
-- other side's is enough for a pair that we are in.
--
-- A pair that isn't connected is still `connecting` for a while, as the FAF client's ICE adapter tries several ways. Then
-- it has `failed`.

---@alias UICustomLobbyLinkState 'good' | 'slow' | 'connecting' | 'failed'

--- A ping, in milliseconds, from which a connection is slow.
SlowPing = 300

--- How long two players may take to connect, in seconds.
ConnectTime = 20

--- From the best to the worst.
local Rank = { good = 1, slow = 2, connecting = 3, failed = 4 }

--- The key of a pair, the same in both orders.
---@param a UILobbyPeerId
---@param b UILobbyPeerId
---@return string
function PairKey(a, b)
    a, b = tostring(a), tostring(b)
    if b < a then
        a, b = b, a
    end
    return a .. " " .. b
end

--- The worse one of two states.
---@param a UICustomLobbyLinkState
---@param b UICustomLobbyLinkState
---@return UICustomLobbyLinkState
function Worse(a, b)
    return Rank[a] >= Rank[b] and a or b
end

--- Whether `from` reports that it has reached `to`.
---@param connections table<UILobbyPeerId, UILobbyPeerId[]>
---@param from UILobbyPeerId
---@param to UILobbyPeerId
---@return boolean
local function Reports(connections, from, to)
    for _, other in connections[from] or {} do
        if tostring(other) == tostring(to) then
            return true
        end
    end
    return false
end

--- Whether two peers hold a connection to each other.
---@param connections table<UILobbyPeerId, UILobbyPeerId[]>
---@param localId UILobbyPeerId
---@param a UILobbyPeerId
---@param b UILobbyPeerId
---@return boolean
function AreConnected(connections, localId, a, b)
    return (a == localId or Reports(connections, a, b)) and (b == localId or Reports(connections, b, a))
end

--- Runs `visit` for each pair among the peers.
---@param peers UILobbyPeerId[]
---@param visit fun(a: UILobbyPeerId, b: UILobbyPeerId)
local function EachPair(peers, visit)
    local count = table.getn(peers)
    for i = 1, count do
        for j = i + 1, count do
            visit(peers[i], peers[j])
        end
    end
end

--- Since when each pair without a connection has been waiting for one.
---@param since table<string, number>      # the last result
---@param peers UILobbyPeerId[]
---@param connections table<UILobbyPeerId, UILobbyPeerId[]>
---@param localId UILobbyPeerId
---@param now number                       # in seconds
---@return table<string, number>
function TrackWaiting(since, peers, connections, localId, now)
    local waiting = {}
    EachPair(peers, function(a, b)
        if not AreConnected(connections, localId, a, b) then
            local key = PairKey(a, b)
            waiting[key] = since[key] or now
        end
    end)
    return waiting
end

--- The pairs that have been waiting for too long.
---@param since table<string, number>
---@param now number
---@return table<string, true>
function FailedPairs(since, now)
    local failed = {}
    for key, start in since do
        if now - start >= ConnectTime then
            failed[key] = true
        end
    end
    return failed
end

---@class UICustomLobbyLink
---@field A UILobbyPeerId
---@field B UILobbyPeerId
---@field State UICustomLobbyLinkState
---@field Ping number | false            # the larger one of what the two measure

---@class UICustomLobbyPeerLinks
---@field State UICustomLobbyLinkState   # of its worst link
---@field Ping number | false            # ours to it
---@field Problems UICustomLobbyLink[]   # its links that aren't good

---@class UICustomLobbyConnections
---@field State UICustomLobbyLinkState   # of the worst link of all
---@field Links table<string, UICustomLobbyLink>          # by `PairKey`
---@field Peers table<UILobbyPeerId, UICustomLobbyPeerLinks>

--- Judges every pair among the peers.
---@param peers UILobbyPeerId[]
---@param connections table<UILobbyPeerId, UILobbyPeerId[]>
---@param pings table<UILobbyPeerId, table<UILobbyPeerId, number>>    # by who measured it, then to whom
---@param failed table<string, true>
---@param localId UILobbyPeerId
---@return UICustomLobbyConnections
function Judge(peers, connections, pings, failed, localId)
    local result = { State = 'good', Links = {}, Peers = {} }
    for _, id in peers do
        result.Peers[id] = { State = 'good', Ping = (pings[localId] or {})[id] or false, Problems = {} }
    end
    EachPair(peers, function(a, b)
        local key = PairKey(a, b)
        local there, back = (pings[a] or {})[b], (pings[b] or {})[a]
        local ping = there and back and math.max(there, back) or there or back or false
        local state = 'good'
        if not AreConnected(connections, localId, a, b) then
            state = failed[key] and 'failed' or 'connecting'
            ping = false
        elseif ping and ping >= SlowPing then
            state = 'slow'
        end
        local link = { A = a, B = b, State = state, Ping = ping }
        result.Links[key] = link
        result.State = Worse(result.State, state)
        for _, id in { a, b } do
            local peer = result.Peers[id]
            peer.State = Worse(peer.State, state)
            if state ~= 'good' then
                table.insert(peer.Problems, link)
            end
        end
    end)
    return result
end
