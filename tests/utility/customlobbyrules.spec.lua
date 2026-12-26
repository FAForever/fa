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

local Rules = setmetatable({
    import = function() return { Factions = { {}, {}, {}, {} } } end,
}, { __index = _G })
local chunk = assert(loadfile("./lua/ui/lobby/customlobby/CustomLobbyRules.lua"))
setfenv(chunk, Rules)
Rules.__moduleinfo = {}
chunk()

--- What a player sends when it joins, with `changes`; `false` leaves a field out.
local function Player(changes)
    local player = { PlayerName = "Bob", MEAN = 1500, DEV = 500, NG = 0, PL = 0, Factions = { 1 }, Country = "de" }
    for field, value in changes or {} do
        player[field] = value or nil
    end
    return player
end

luft.describe("What a peer may send", function()
    luft.test("teams are 1 to 9", function()
        for team = 1, 9 do
            luft.expect(Rules.IsTeam(team)).to.be(true)
        end
        for _, team in { 0, -1, 10, 2.5, 0/0, "2", {}, true } do
            luft.expect(Rules.IsTeam(team)).to.be(false)
        end
        luft.expect(Rules.IsTeam(nil)).to.be(false)
    end)

    luft.test("colours are those of the game", function()
        luft.expect(Rules.IsColor(1, 19)).to.be(true)
        luft.expect(Rules.IsColor(19, 19)).to.be(true)
        for _, color in { 0, 20, 99, 1.5, 0/0, "1" } do
            luft.expect(Rules.IsColor(color, 19)).to.be(false)
        end
    end)

    luft.test("a complete player is fine", function()
        luft.expect(Rules.MalformedField(Player())).to.be(nil)
        luft.expect(Rules.MalformedField(Player({ Country = false }))).to.be(nil)
    end)

    luft.test("a team or colour that doesn't exist doesn't turn a player away", function()
        luft.expect(Rules.MalformedField(Player({ Team = 99, PlayerColor = 99 }))).to.be(nil)
    end)

    luft.test("a field that is missing or of the wrong type is named", function()
        luft.expect(Rules.MalformedField(Player({ MEAN = false }))).to.be("MEAN")
        luft.expect(Rules.MalformedField(Player({ PL = "0" }))).to.be("PL")
        luft.expect(Rules.MalformedField(Player({ DEV = 0/0 }))).to.be("DEV")
        luft.expect(Rules.MalformedField(Player({ PlayerName = {} }))).to.be("PlayerName")
        luft.expect(Rules.MalformedField(Player({ Country = {} }))).to.be("Country")
        luft.expect(Rules.MalformedField(Player({ Factions = 1 }))).to.be("Factions")
    end)
end)
