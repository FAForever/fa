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

local luft = require "./tests/packages/luft"

local Connections = setmetatable({}, { __index = _G })
local chunk = assert(loadfile("./lua/ui/lobby/customlobby/CustomLobbyConnections.lua"))
setfenv(chunk, Connections)
chunk()

--- We are "1", the host; all others reached everyone.
local Peers = { "1", "2", "3" }
local function Mesh()
    return { ["2"] = { "1", "3" }, ["3"] = { "1", "2" } }
end
local function Judge(connections, pings, failed)
    return Connections.Judge(Peers, connections, pings or {}, failed or {}, "1")
end

luft.describe("Connections between the players", function()
    luft.test("a full mesh is good without a report of our own", function()
        local result = Judge(Mesh())
        luft.expect(result.State).to.equal("good")
        luft.expect(table.getn(result.Peers["2"].Problems)).to.equal(0)
    end)

    luft.test("alone there is nothing to wait for", function()
        luft.expect(Connections.Judge({ "1" }, {}, {}, {}, "1").State).to.equal("good")
    end)

    luft.test("a pair of others that isn't connected marks both of them and nobody else", function()
        local result = Judge({ ["2"] = { "1" }, ["3"] = { "1" } }, nil, { ["2 3"] = true })
        luft.expect(result.State).to.equal("failed")
        luft.expect(result.Peers["1"].State).to.equal("good")
        luft.expect(result.Peers["2"].State).to.equal("failed")
        luft.expect(result.Peers["3"].State).to.equal("failed")
        local problem = result.Peers["3"].Problems[1]
        luft.expect(problem.A .. problem.B).to.equal("23")
    end)

    luft.test("one side alone doesn't make a connection", function()
        luft.expect(Judge({ ["2"] = { "1", "3" }, ["3"] = { "1" } }).State).to.equal("connecting")
    end)

    luft.test("ids may be numbers in the reports", function()
        luft.expect(Judge({ ["2"] = { 1, 3 }, ["3"] = { 1, 2 } }).State).to.equal("good")
    end)

    luft.test("the larger ping of a pair counts, and our own is the peer's", function()
        local result = Judge(Mesh(), { ["1"] = { ["2"] = 40 }, ["2"] = { ["3"] = 90 }, ["3"] = { ["2"] = 350 } })
        luft.expect(result.Peers["2"].Ping).to.equal(40)
        luft.expect(result.Links["2 3"].Ping).to.equal(350)
        luft.expect(result.Links["2 3"].State).to.equal("slow")
        luft.expect(result.Links["1 2"].State).to.equal("good")
    end)

    luft.test("a pair fails once it has been waiting for too long", function()
        local missing = { ["2"] = { "1" }, ["3"] = { "1" } }
        local since = Connections.TrackWaiting({}, Peers, missing, "1", 100)
        since = Connections.TrackWaiting(since, Peers, missing, "1", 100 + Connections.ConnectTime)
        luft.expect(Connections.FailedPairs(since, 101)["2 3"]).to.equal(nil)
        luft.expect(Connections.FailedPairs(since, 100 + Connections.ConnectTime)["2 3"]).to.equal(true)
        -- connected in between: it starts over
        since = Connections.TrackWaiting(since, Peers, Mesh(), "1", 130)
        luft.expect(since["2 3"]).to.equal(nil)
    end)
end)
