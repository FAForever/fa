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

-- Launch-time start positions — the pure kernel behind the `TeamSpawn` option. A port of the legacy
-- lobby's `AssignRandomStartSpots` and its `autobalance_*` helpers (the former lobby), so a game spawns
-- the way it always has. Reads no models: the controller passes the open spots (with the team each
-- one belongs to) and the seated players, and applies the result to its launch payload.
--
-- The spawn modes:
--   * fixed / penguin_autobalance — nobody moves here (penguin balances the seating itself first);
--   * random / random_reveal       — players are dealt to the team spots at random;
--   * balanced / balanced_reveal   — the best of three deterministic team splits (round robin, best
--                                    and worst, average) and up to three random ones;
--   * balanced_flex(_reveal)       — as balanced, but a random pick among the splits within 95% of
--                                    the best quality;
--   * balanced_reveal_mirrored     — as balanced, then the players are mirrored so the n-th best of
--                                    every team sits on the same relative spot.
-- The `_reveal` variants differ only in what the sim shows at the start; the lobby treats them alike.
--
-- A spot's team is the group its players are dealt into. The resulting team numbers are fresh: the
-- groups are shuffled and numbered 1..n, and a player's `Team` becomes that number + 1 (team 1 is
-- "no team"), exactly as in the legacy lobby.

local Trueskill = import("/lua/ui/lobby/trueskill.lua")

--- An open spot a player can be dealt to.
---@class UICustomLobbySpawnSpot
---@field Spot number                 # the start spot / seat index
---@field Team number | nil           # the team the spot belongs to (1 = no team); nil = not a spawn spot
---@field Group number                # the sim's random-position group (it shuffles within a group)

--- A seated player to deal.
---@class UICustomLobbySpawnPlayer
---@field Slot number                 # the seat the player sits in now
---@field Mean number
---@field Dev number

--- Where one player ends up.
---@class UICustomLobbySpawnMove
---@field player number               # the seat the player came from
---@field slot number                 # the seat (start spot) the player spawns at
---@field team number                 # the team group index (the player's Team becomes this + 1)
---@field rating number

--- The resolved spawn: the moves, the match quality (0..100) and the sim's position groups.
---@class UICustomLobbySpawnResult
---@field Moves UICustomLobbySpawnMove[]
---@field Quality number
---@field PositionGroups table<number, number[]>

-- the spawn modes that move nobody in the lobby
local StaticModes = {
    fixed = true,
    penguin_autobalance = true,
}

-------------------------------------------------------------------------------
--#region Team splits (ported from the legacy autobalance_* functions)

local function SortBySum(a, b)
    return a.sum < b.sum
end

--- Each team in turn picks the best, then the worst remaining player.
local function SplitBestWorst(players, teamSpots)
    players = table.deepcopy(players)
    local result = {}
    local best = true
    local teams = {}
    for t, spots in teamSpots do
        table.insert(teams, { team = t, spots = table.deepcopy(spots), sum = 0 })
    end

    while not table.empty(players) do
        for i, t in teams do
            local spot = table.remove(t.spots, 1)
            if spot then
                local player
                if best then
                    player = table.remove(players, 1)
                else
                    player = table.remove(players)
                end
                if not player then
                    break
                end
                t.sum = t.sum + player.rating
                table.insert(result, { player = player.pos, rating = player.rating, team = t.team, slot = spot })
            end
        end

        -- every team out of spots while players remain: stop rather than spin
        local anySpot = false
        for _, t in teams do
            if not table.empty(t.spots) then
                anySpot = true
                break
            end
        end
        if not anySpot then
            break
        end

        best = not best
        if best then
            table.sort(teams, SortBySum)
        end
    end
    return result
end

--- Each team picks the best player that keeps it at or under the highest team sum so far.
local function SplitAverage(players, teamSpots)
    players = table.deepcopy(players)
    local result = {}
    local teams = {}
    local maxSum = 0
    for t, spots in teamSpots do
        table.insert(teams, { team = t, spots = table.deepcopy(spots), sum = 0 })
    end

    while not table.empty(players) do
        local firstTeam = true
        local placed = false
        for _, t in teams do
            local spot = table.remove(t.spots, 1)
            if spot then
                local playerKey
                for j, p in players do
                    playerKey = j
                    if firstTeam or t.sum + p.rating <= maxSum then
                        break
                    end
                end
                local player = playerKey and table.remove(players, playerKey)
                if not player then
                    break
                end
                t.sum = t.sum + player.rating
                maxSum = math.max(maxSum, t.sum)
                table.insert(result, { player = player.pos, rating = player.rating, team = t.team, slot = spot })
                firstTeam = false
                placed = true
            end
        end
        if not placed then
            break
        end
        table.sort(teams, SortBySum)
    end
    return result
end

--- Round robin: the team with the fewest picks so far picks next.
local function SplitRoundRobin(players, teamSpots)
    players = table.deepcopy(players)
    teamSpots = table.deepcopy(teamSpots)
    local result = {}
    local picks = {}
    local i = 1
    for team, _ in teamSpots do
        table.insert(picks, { team = team, sum = i })
        i = i + 1
    end

    while not table.empty(players) do
        local placed = false
        for k, pick in picks do
            local spot = table.remove(teamSpots[pick.team], 1)
            if spot then
                local player = table.remove(players, 1)
                if not player then
                    break
                end
                pick.sum = pick.sum + k
                table.insert(result, { player = player.pos, rating = player.rating, team = pick.team, slot = spot })
                placed = true
            end
        end
        if not placed then
            break
        end
        table.sort(picks, function(a, b) return a.sum > b.sum end)
    end
    return result
end

--- Deals the players to the team spots in a random order.
local function SplitRandom(players, teamSpots)
    players = table.shuffle(table.deepcopy(players))
    local result = {}
    local teams = {}
    for t, spots in teamSpots do
        table.insert(teams, { team = t, spots = table.deepcopy(spots) })
    end

    while not table.empty(players) do
        local placed = false
        for _, t in teams do
            local spot = table.remove(t.spots, 1)
            if spot then
                local player = table.remove(players, 1)
                if not player then
                    break
                end
                table.insert(result, { player = player.pos, rating = player.rating, team = t.team, slot = spot })
                placed = true
            end
        end
        if not placed then
            break
        end
    end
    return result
end

--- The trueskill match quality (0..100) of a split, or 0 with fewer than two teams.
---@param moves UICustomLobbySpawnMove[]
---@param ratingsBySlot table<number, { Mean: number, Dev: number }>
---@return number
local function Quality(moves, ratingsBySlot)
    local teams = nil
    for _, move in moves do
        local rating = ratingsBySlot[move.player]
        local player = Trueskill.Player.create(tostring(move.player),
            Trueskill.Rating.create(rating.Mean or 1500, rating.Dev or 500))
        teams = teams or Trueskill.Teams.create()
        teams:addPlayer(move.team, player)
    end
    if teams and table.getn(teams:getTeams()) > 1 then
        return Trueskill.computeQuality(teams)
    end
    return 0
end

--- Mirrors a split: within every team the players are reordered by rating onto the team's spots in
--- spot order, so the n-th best of each team sits on the same relative spot. Skipped (with a warning,
--- as in the legacy lobby) when the teams differ in size.
---@param moves UICustomLobbySpawnMove[]
local function Mirror(moves)
    local byTeam = {}
    for _, move in moves do
        byTeam[move.team] = byTeam[move.team] or {}
        table.insert(byTeam[move.team], move)
    end

    local size
    for _, list in byTeam do
        local n = table.getn(list)
        if size and size ~= n then
            WARN("CustomLobby: mirrored spawn skipped — the teams don't have the same number of players")
            return
        end
        size = n
    end

    -- the master order: within the first team, the spot rank of each rating rank
    local masterTeam
    for team, _ in byTeam do
        if not masterTeam or team < masterTeam then
            masterTeam = team
        end
    end
    if not masterTeam then
        return
    end

    local function bySpot(list)
        local sorted = table.copy(list)
        table.sort(sorted, function(a, b) return a.slot < b.slot end)
        return sorted
    end
    local function byRating(list)
        local sorted = table.copy(list)
        table.sort(sorted, function(a, b) return a.rating > b.rating end)
        return sorted
    end

    local master = byTeam[masterTeam]
    local spotRankOf = {}
    for rank, move in bySpot(master) do
        spotRankOf[move.slot] = rank
    end
    local masterOrder = {}
    for _, move in byRating(master) do
        table.insert(masterOrder, spotRankOf[move.slot])
    end

    -- give the k-th best player of every team the spot the k-th best of the master team holds
    for _, list in byTeam do
        local spots = {}
        for _, move in bySpot(list) do
            table.insert(spots, move.slot)
        end
        for k, move in byRating(list) do
            move.slot = spots[masterOrder[k]]
        end
    end
end

--#endregion

-------------------------------------------------------------------------------
--#region Entry point

--- Whether `teamSpawn` deals the players to other spots at launch (false for fixed and penguin).
---@param teamSpawn string | nil
---@return boolean
function MovesPlayers(teamSpawn)
    return not StaticModes[teamSpawn or 'fixed']
end

--- Resolves the launch-time start positions for `teamSpawn`. Returns nil for the modes that move
--- nobody (fixed, penguin_autobalance), or when there is nothing to deal.
---@param teamSpawn string | nil
---@param spots UICustomLobbySpawnSpot[]     # the open (non-closed) spots in spot order
---@param players UICustomLobbySpawnPlayer[] # the seated players
---@return UICustomLobbySpawnResult | nil
function Resolve(teamSpawn, spots, players)
    teamSpawn = teamSpawn or 'fixed'
    if StaticModes[teamSpawn] then
        return nil
    end
    if table.empty(players) then
        return nil
    end

    -- the spots of every team; "no team" spots each get a team of their own, as in the legacy lobby
    local spotsByTeam = {}
    local positionGroups = {}
    local synthesized = 9
    for _, spot in spots do
        positionGroups[spot.Group] = positionGroups[spot.Group] or {}
        table.insert(positionGroups[spot.Group], spot.Spot)

        local team = spot.Team
        if team ~= nil then
            if team == 1 then
                team = synthesized
                synthesized = synthesized + 1
            end
            spotsByTeam[team] = spotsByTeam[team] or {}
            table.insert(spotsByTeam[team], spot.Spot)
        end
    end

    -- shuffle the spots within each team, then the teams (which renumbers them 1..n)
    local teamSpots = {}
    for _, list in spotsByTeam do
        table.insert(teamSpots, table.shuffle(list))
    end
    teamSpots = table.shuffle(teamSpots)
    if table.empty(teamSpots) then
        return nil
    end

    local ratingsBySlot = {}
    local ratingTable = {}
    for _, player in players do
        ratingsBySlot[player.Slot] = { Mean = player.Mean, Dev = player.Dev }
        table.insert(ratingTable, { pos = player.Slot, rating = (player.Mean or 1500) - 3 * (player.Dev or 500) })
    end

    if teamSpawn == 'random' or teamSpawn == 'random_reveal' then
        local moves = SplitRandom(ratingTable, teamSpots)
        return { Moves = moves, Quality = Quality(moves, ratingsBySlot), PositionGroups = positionGroups }
    end

    -- random order among equal ratings, then best first
    ratingTable = table.shuffle(ratingTable)
    table.sort(ratingTable, function(a, b) return a.rating > b.rating end)

    local setups = {}
    local byQuality = function(a, b) return a.quality > b.quality end
    for _, split in { SplitRoundRobin, SplitBestWorst, SplitAverage } do
        local moves = split(ratingTable, teamSpots)
        if moves and not table.empty(moves) then
            table.binsert(setups, { moves = moves, quality = Quality(moves, ratingsBySlot) }, byQuality)
        end
    end
    if table.empty(setups) then
        return nil
    end

    -- up to three random splits within <frac> of the best quality join the candidates
    local flex = teamSpawn == 'balanced_flex' or teamSpawn == 'balanced_flex_reveal'
    local frac = flex and 0.95 or 1
    local randoms = 0
    for _ = 1, 100 do
        local moves = SplitRandom(ratingTable, teamSpots)
        local quality = Quality(moves, ratingsBySlot)
        if quality > setups[1].quality * frac then
            table.binsert(setups, { moves = moves, quality = quality }, byQuality)
            randoms = randoms + 1
            if randoms > 2 then
                break
            end
        end
    end

    if flex then
        setups = table.shuffle(setups)
    end
    local best = setups[1]

    if string.find(teamSpawn, 'mirrored') then
        Mirror(best.moves)
    end

    return { Moves = best.moves, Quality = best.quality, PositionGroups = positionGroups }
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

function __moduleinfo.OnDirty()
    ForkThread(
        function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end
    )
end

--#endregion
