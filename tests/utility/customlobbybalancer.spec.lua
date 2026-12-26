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

math.mod = math.mod or math.fmod
Random = function(low, high) return math.random(low, high) end
table.copy = function(t) local copy = {} for k, v in pairs(t) do copy[k] = v end return copy end
table.find = function(t, value) for k, v in pairs(t) do if v == value then return k end end end
table.empty = function(t) return next(t) == nil end
import = function() return dofile "./lua/ui/lobby/trueskill.lua" or _G end

dofile "./lua/ui/lobby/customlobby/CustomLobbyBalancer.lua"

local Teams = { Mode = 'tvsb', Resolved = true, Labels = { "Top", "Bottom" } }

--- Slots with alternating sides, one per `{ rating, party, locked }`.
local function Slots(entries)
    local slots = {}
    for slot, entry in ipairs(entries) do
        slots[slot] = { Slot = slot, Side = math.mod(slot, 2) == 1 and 1 or 2, Locked = entry[3],
            Player = { OwnerID = tostring(slot), PlayerName = "p" .. slot, PL = entry[1], MEAN = entry[1], DEV = 100, Party = entry[2] } }
    end
    return slots
end

--- The side of every player in a plan.
local function Sides(plan)
    local sides = {}
    for side = 1, 2 do
        for _, player in ipairs(plan.sides[side]) do sides[player.ownerId] = side end
    end
    return sides
end

luft.describe("CustomLobbyBalancer", function()
    luft.test("balances by rating without parties", function()
        local sides = Sides(BuildPlan(Slots { { 2000 }, { 1900 }, { 600 }, { 500 } }, Teams)[1])
        luft.expect(sides["1"] ~= sides["2"]).to.equal(true)
    end)

    luft.test("keeps a party together in every plan", function()
        for _, plan in ipairs(BuildPlan(Slots { { 2000, 7 }, { 1900, 7 }, { 600 }, { 500 }, { 900 }, { 1200 } }, Teams)) do
            local sides = Sides(plan)
            luft.expect(sides["1"]).to.equal(sides["2"])
        end
    end)

    luft.test("brings a party to its locked member", function()
        local sides = Sides(BuildPlan(Slots { { 2000, 7, true }, { 1900, 7 }, { 600 }, { 500 } }, Teams)[1])
        luft.expect(sides["1"]).to.equal(1)
        luft.expect(sides["2"]).to.equal(1)
    end)

    luft.test("splits a party that fits on no side", function()
        local plan = BuildPlan(Slots { { 1000, 7 }, { 1000, 7 }, { 1000, 7 }, { 1000 } }, Teams)[1]
        luft.expect(plan.feasible).to.equal(true)
        luft.expect(table.getn(plan.sides[1])).to.equal(2)
    end)

    luft.test("ignores a party with one member here", function()
        local plan = BuildPlan(Slots { { 1000, 7 }, { 1000, 0 }, { 1000, 0 }, { 1000 } }, Teams)[1]
        luft.expect(plan.sides[1][1].party or plan.sides[2][1].party).to.equal(false)
    end)

    --- Slots of a lobby without auto teams, one per `{ rating, team, locked }`.
    local function TeamSlots(entries)
        local slots = Slots(entries)
        for slot, entry in ipairs(entries) do
            slots[slot].Side = false
            slots[slot].Player.Party = 0
            slots[slot].Player.Team = entry[2]
        end
        return slots
    end
    local None = { Mode = false, Resolved = false, Labels = false }

    luft.test("keeps frozen friends on their seats and team without auto teams", function()
        local slots, teams, seatTeams = ResolveSides(TeamSlots { { 2000, 2, true }, { 1900, 2, true }, { 600, 3 }, { 500, 3 }, { 1500, 2 }, { 1400, 3 } }, None, 'none')
        for _, plan in ipairs(BuildPlan(slots, teams)) do
            luft.expect(plan.arrangement[1]).to.equal("1")
            luft.expect(plan.arrangement[2]).to.equal("2")
            luft.expect(table.getn(plan.sides[1])).to.equal(3)
        end
        luft.expect(seatTeams[1]).to.equal(2)
        luft.expect(seatTeams[2]).to.equal(2)
        luft.expect(Sides(BuildPlan(slots, teams)[1])["4"]).to.equal(1)
    end)

    luft.test("evens out the sides without auto teams but leaves the frozen on theirs", function()
        local slots = ResolveSides(TeamSlots { { 1, 2 }, { 1, 2 }, { 1, 2, true }, { 1, 2, true } }, None, 'none')
        luft.expect(slots[1].Side).to.equal(2)
        luft.expect(slots[2].Side).to.equal(2)
        luft.expect(slots[3].Side).to.equal(1)
        luft.expect(slots[4].Side).to.equal(1)
    end)

    luft.test("gives players without a team one", function()
        local _, _, seatTeams = ResolveSides(TeamSlots { { 1, 1 }, { 1, 3 }, { 1, 1 }, { 1, 1 } }, None, nil)
        local count = { [2] = 0, [3] = 0 }
        for _, team in ipairs(seatTeams) do count[team] = count[team] + 1 end
        luft.expect(count[2]).to.equal(2)
        luft.expect(count[3]).to.equal(2)
    end)

    luft.test("has no sides with three teams or manual auto teams", function()
        luft.expect(ResolveSides(TeamSlots { { 1, 2 }, { 1, 3 }, { 1, 4 } }, None, 'none')).to.equal(nil)
        luft.expect(ResolveSides(TeamSlots { { 1, 2 }, { 1, 3 } }, None, 'manual')).to.equal(nil)
    end)
end)
