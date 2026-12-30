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

    luft.test("a text that is too long is named", function()
        luft.expect(Rules.MalformedField(Player({ PlayerName = string.rep("a", 40), PlayerClan = "ABC" }))).to.be(nil)
        luft.expect(Rules.MalformedField(Player({ PlayerName = string.rep("a", 41) })) or "none").to.be("PlayerName")
        luft.expect(Rules.MalformedField(Player({ PlayerClan = string.rep("a", 11) })) or "none").to.be("PlayerClan")
        luft.expect(Rules.MalformedField(Player({ Country = string.rep("a", 11) })) or "none").to.be("Country")
    end)
end)

luft.describe("The scale of the lobby", function()
    luft.test("is the player's own where that fits", function()
        luft.expect(Rules.ViewFactor(1024, 768, 1, true)).to.be(1)
        luft.expect(Rules.ViewFactor(1920, 1080, 1.25, true)).to.be(1.25)
        luft.expect(Rules.ViewFactor(1920, 1080, 1.25, false)).to.be(1.25)
        luft.expect(Rules.ViewFactor(1024, 768, 0.8, true)).to.be(0.8)
    end)

    luft.test("grows with the window in the dynamic view", function()
        luft.expect(Rules.ViewFactor(2880, 1620, 1, false)).to.be(1.5)
        luft.expect(Rules.ViewFactor(3840, 2160, 1, false)).to.be(2)
        luft.expect(Rules.ViewFactor(3840, 2160, 1, true)).to.be(1)
    end)

    luft.test("leaves at least 1024 x 768 in both views", function()
        for _, size in { { 1024, 768 }, { 1366, 768 }, { 1920, 1080 }, { 2560, 1440 }, { 3440, 1440 } } do
            for _, option in { 1, 1.25, 1.5, 1.75, 2 } do
                for _, compact in { true, false } do
                    local factor = Rules.ViewFactor(size[1], size[2], option, compact)
                    luft.expect(size[1] / factor >= 1023.99 and size[2] / factor >= 767.99).to.be(true)
                end
            end
        end
        luft.expect(Rules.ViewFactor(1366, 768, 2, false)).to.be(1)
    end)

    luft.test("is never nothing, even for a minimized window", function()
        luft.expect(Rules.ViewFactor(0, 0, 1.5, false)).to.be(1)
    end)
end)
