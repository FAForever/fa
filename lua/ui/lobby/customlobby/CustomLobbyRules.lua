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

-- Game-rule derivations — the pure kernel behind the lobby's display hints and (eventually) the
-- host's launch-time team assignment. These are **pure functions**: every input is passed in (the
-- AutoTeams mode, the resolved scenario), so this module reads no models
-- and holds no state. Callers own reading the state — the slots derived model applies these reactively
-- to publish `Side` / `Teams`, and the controller can apply the same kernel at launch with its own
-- inputs (without depending on a view-facing derived model). The model stays the source of truth.

-- Static reference data (not a model): the ordered real-faction list, used to map a scenario's
-- per-spot faction *keys* to their faction indices.
local Factions = import("/lua/factions.lua").Factions

-------------------------------------------------------------------------------
--#region What a peer may send
--
-- A peer describes itself when it joins, and asks for a colour and a team. Nothing of that can be trusted:
-- a value that doesn't exist would reach everyone's rows, and the game.

--- The backend numbers of the teams: 1 = no team, 2..9 = teams 1..8.
local LastTeam = 9

---@param value any
---@return boolean
local function IsNumber(value)
    return type(value) == 'number' and value == value      -- the second check drops a NaN
end

---@param value any
---@return boolean
function IsWholeNumber(value)
    return IsNumber(value) and math.floor(value) == value
end

---@param team any
---@return boolean
function IsTeam(team)
    return IsWholeNumber(team) and team >= 1 and team <= LastTeam
end

---@param color any
---@param colorCount number    # how many player colours the game has
---@return boolean
function IsColor(color, colorCount)
    return IsWholeNumber(color) and color >= 1 and color <= colorCount
end

--- The fields a joining player always sends, and the ones it may leave out, by type.
local RequiredFields = { PlayerName = 'string', MEAN = 'number', DEV = 'number', NG = 'number', PL = 'number' }
local OptionalFields = {
    Factions = 'table', PlayerClan = 'string', Country = 'string', DIV = 'string', SUBDIV = 'string',
    Avatar = 'string', Party = 'number',
}

--- The most characters of the fields that a player sends as text. Names and clans of the FAF server are shorter; the
--- room is for names of local profiles.
local LongestText = { PlayerName = 40, PlayerClan = 10, Country = 10, DIV = 30, SUBDIV = 30, Avatar = 100 }

--- The first field of a joining player's description that can't be used, or nil when all are fine. A team, colour
--- or faction that doesn't exist is no reason to turn a player away: the host replaces it.
---@param player table
---@return string | nil
function MalformedField(player)
    for field, kind in RequiredFields do
        if type(player[field]) ~= kind or player[field] ~= player[field] then
            return field
        end
    end
    for field, kind in OptionalFields do
        local value = player[field]
        if value ~= nil and (type(value) ~= kind or value ~= value) then
            return field
        end
    end
    for field, longest in LongestText do
        if player[field] and string.len(player[field]) > longest then
            return field
        end
    end
    return nil
end

--#endregion

-------------------------------------------------------------------------------
--#region Seats

--- Where the players go whose seats a smaller map doesn't have: a human to the first free seat, then to the
--- observers; an AI out of the lobby.
---@param players (UICustomLobbyPlayer | false)[]     # by seat, over all seats the lobby can have
---@param closed table<number, boolean>
---@param count number                                # how many seats there are now
---@return { From: number, To: number | false }[]    # in seat order; without a `To` there is no seat left
function VanishedSeatMoves(players, closed, count)
    local free = {}
    for slot = 1, count do
        if not players[slot] and not closed[slot] then
            table.insert(free, slot)
        end
    end
    local moves = {}
    for slot = count + 1, table.getn(players) do
        if players[slot] then
            local target = players[slot].Human and table.remove(free, 1) or false
            table.insert(moves, { From = slot, To = target })
        end
    end
    return moves
end

--- A table by seat without the entries above `count`, or nil when it has none there.
---@generic T
---@param bySeat table<number, T>
---@param count number
---@return table<number, T> | nil
function WithoutSeatsAbove(bySeat, count)
    local kept, dropped = {}, false
    for slot, value in bySeat do
        if slot <= count then
            kept[slot] = value
        else
            dropped = true
        end
    end
    return dropped and kept or nil
end

--#endregion

-------------------------------------------------------------------------------
--#region Scale

--- The unscaled size of a game window that everything fits into with room to spare. Beyond it the lobby is scaled.
local FullWidth, FullHeight = 1920, 1080
local MaxFactor = 2

--- The unscaled size of the smallest game window: the lobby needs all of it.
local LeastWidth, LeastHeight = 1024, 768

--- The scale of the lobby. The dynamic view grows with the window, in halves: the game's font has thick strokes at the
--- sizes just above ours, and thin ones again from half as large on. The player's own scale counts when it is larger,
--- but only as far as the lobby still fits.
---@param width number       # of the game's window
---@param height number
---@param option number      # the "UI Scale" of the game's options
---@param compact boolean
---@return number
function ViewFactor(width, height, option, compact)
    local factor = option
    if not compact then
        local room = math.min(width / FullWidth, height / FullHeight, MaxFactor)
        factor = math.max(option, math.floor(room * 2 + 0.01) / 2)
    end
    -- a minimized window has no size
    return math.min(factor, math.max(1, math.min(width / LeastWidth, height / LeastHeight)))
end

--#endregion

-------------------------------------------------------------------------------
--#region Mods

--- This computer's own description of the mods the host launches with, in the host's order: a folder of the host
--- means nothing here, and mods that load in another order can desync the game.
---@param uids string[]
---@param installed table<string, ModInfo>
---@return ModInfo[] mods
---@return string[] missing     # the uids of those that aren't installed
function ResolveMods(uids, installed)
    local mods, missing = {}, {}
    for _, uid in ipairs(uids) do
        if installed[uid] then
            table.insert(mods, installed[uid])
        else
            table.insert(missing, uid)
        end
    end
    return mods, missing
end

--#endregion

-------------------------------------------------------------------------------
--#region Auto-team sides

-- The AutoTeams modes that resolve to exactly two sides; everything else (none / manual) has no
-- binary split. The labels mirror how the modes actually resolve at launch. `pvsai` (players vs AI)
-- is a two-sided mode too, but split by player *type* (human / AI), not by start position — so it is
-- resolved per-player, not via `BuildSideResolver` (see `IsPlayerTypeMode` / `IsPositionalMode`).
local BinaryModeLabels = {
    tvsb = { "Top", "Bottom" },       -- by start-position Y
    lvsr = { "Left", "Right" },       -- by start-position X
    pvsi = { "Odd", "Even" },         -- by start-spot parity (needs no map)
    pvsai = { "Players", "AI" },      -- by player type: all humans vs all AIs (needs no map)
}

-- The subset of binary modes whose split is decided by start *position* (so they need the map's
-- start spots, and auto-balance / penguin spawn apply). `pvsai` is excluded — it splits by type.
local PositionalModes = { tvsb = true, lvsr = true, pvsi = true }

--- The AutoTeams mode in `gameOptions` when it forms two sides (tvsb / lvsr / pvsi / pvsai), else nil.
---@param gameOptions table | nil
---@return string | nil
function AutoTeamMode(gameOptions)
    local mode = (gameOptions or {}).AutoTeams
    return BinaryModeLabels[mode] and mode or nil
end

--- Whether `mode` splits the two sides by player *type* (human / AI) rather than by position — i.e.
--- `pvsai`. Such a mode is resolved per-player (the slots model / launch read `player.Human`), never
--- through the spot-based `BuildSideResolver`.
---@param mode string | nil
---@return boolean
function IsPlayerTypeMode(mode)
    return mode == 'pvsai'
end

--- Whether `mode` is a binary mode whose split is decided by start *position* (tvsb / lvsr / pvsi) —
--- the modes that need the map's start spots and for which auto-balance / penguin spawn make sense.
---@param mode string | nil
---@return boolean
function IsPositionalMode(mode)
    return mode and PositionalModes[mode] and true or false
end

--- The two side labels for a binary mode (e.g. `{ "Left", "Right" }`), or nil for a non-binary mode.
---@param mode string | nil
---@return string[] | nil
function SideLabels(mode)
    return mode and BinaryModeLabels[mode] or nil
end

--- Builds a side resolver for a binary AutoTeams `mode` over a resolved `scenario`: a function
--- `startSpot -> 1|2|nil` (nil = "unresolved", i.e. a positional mode whose map/start positions
--- aren't loaded yet). Returns `resolver, resolved`:
---   * `resolver` is nil only when there is no binary mode (`mode` is nil);
---   * `resolved` is false when the mode is positional but positions are unavailable — callers that
---     need a definite split (e.g. the team ratings) leave it out until it flips true.
--- The caller passes the resolved scenario bundle (e.g. from the scenario derived model, or the one
--- the controller is launching with), so this does no reading itself.
---@param mode string | nil                            # a binary mode (tvsb/lvsr/pvsi), or nil
---@param scenario UICustomLobbyScenario | false       # the resolved scenario (for the positional modes)
---@return (fun(startSpot: number): number | nil) | nil resolver
---@return boolean resolved
function BuildSideResolver(mode, scenario)
    if not mode then
        return nil, false
    end

    if mode == 'pvsi' then
        return function(spot)
            if not spot then return nil end
            return (math.mod(spot, 2) == 1) and 1 or 2
        end, true
    end

    -- positional: resolve each spot against the map centre, from the passed scenario's start spots
    if not (scenario and scenario.Size) then
        return function(spot) return nil end, false        -- mode set, positions unknown → unresolved
    end

    local positions = scenario.Markers.Spawns
    if not positions or table.empty(positions) then
        return function(spot) return nil end, false
    end
    local centreX, centreZ = scenario.Size[1] / 2, scenario.Size[2] / 2
    return function(spot)
        local pos = spot and positions[spot]
        if not pos then return nil end
        if mode == 'tvsb' then
            return (pos[2] < centreZ) and 1 or 2
        else -- lvsr
            return (pos[1] < centreX) and 1 or 2
        end
    end, true
end

--#endregion

-------------------------------------------------------------------------------
--#region Faction availability

--- The real-faction indices a map allows at a given start spot, or nil when the scenario places no
--- per-spot restriction (every faction allowed). A scenario may declare
--- `Configurations.standard.factions` — a per-start-spot list of faction *keys* (e.g.
--- `{ 'uef', 'aeon' }`); this maps those keys to the real-faction indices in `/lua/factions.lua`.
--- A spot the scenario doesn't restrict, a missing spot, or a list of only unrecognised keys all read
--- as "no restriction" (nil), so the common case (no `factions` table) costs nothing and a player
--- always keeps at least one faction. The Random sentinel is never a real faction, so it never appears.
---@param info UILobbyScenarioInfo | nil              # the scenario's _scenario.lua info
---@param spot number | nil                           # the player's start spot (1-based)
---@return number[] | nil                             # sorted allowed real-faction indices, or nil for "all"
function AllowedFactions(info, spot)
    local perSpot = info and info.Configurations and info.Configurations.standard
        and info.Configurations.standard.factions
    local keys = perSpot and spot and perSpot[spot]
    if type(keys) ~= 'table' then
        return nil
    end
    local seen, allowed = {}, {}
    for _, key in keys do
        for index, data in Factions do
            if data.Key == key and not seen[index] then
                seen[index] = true
                table.insert(allowed, index)
                break
            end
        end
    end
    if table.empty(allowed) then
        return nil
    end
    table.sort(allowed)
    return allowed
end

--#endregion

-------------------------------------------------------------------------------
--#region AI rating

--- An estimate of an AI's rating, so AI-inclusive games still get a meaningful balance and quality
--- estimate. A port of the legacy lobby's `ComputeAIRating`: the AI type's base `rating` (from
--- aitypes.lua or an AI mod), raised by the cheat / build multipliers and omni vision, scaled by the
--- map size, with very low results damped. Returns 0 when the AI declares no rating or the map size
--- is unknown — the legacy lobby did the same.
---@param gameOptions table | nil                     # the lobby's game options (BuildMult / CheatMult / OmniCheat)
---@param properties AILobbyProperties | nil          # the AI type's lobby properties
---@param maxDimension number | nil                   # the map's largest dimension in ogrids (0 / nil = unknown)
---@return number
function ComputeAIRating(gameOptions, properties, maxDimension)
    if not (properties and properties.rating) then
        return 0
    end
    if not maxDimension or maxDimension <= 0 then
        return 0
    end
    gameOptions = gameOptions or {}

    -- the multiplier table is keyed by the power-of-two map sizes; clamp into its range
    local mapSize = math.clamp(maxDimension, 256, 4096)
    local mapMultiplier = (properties.ratingMapMultiplier and properties.ratingMapMultiplier[mapSize]) or 1.0
    local cheatBuildMultiplier = (tonumber(gameOptions.BuildMult) or 1.0) - 1.0
    local cheatResourceMultiplier = (tonumber(gameOptions.CheatMult) or 1.0) - 1.0

    local cheatBuildValue = (properties.ratingBuildMultiplier or 0.0) * cheatBuildMultiplier
    local cheatResourceValue = (properties.ratingCheatMultiplier or 0.0) * cheatResourceMultiplier
    local cheatOmniValue = (gameOptions.OmniCheat == 'on' and properties.ratingOmniBonus) or 0.0
    local rating = mapMultiplier * (properties.rating + cheatBuildValue + cheatResourceValue + cheatOmniValue)

    -- damp very low numbers instead of letting them run far below the threshold
    local threshold = properties.ratingNegativeThreshold
    if threshold and rating < threshold then
        rating = threshold + (rating - threshold) * 0.2
    end

    return math.floor(rating)
end

--#endregion

-------------------------------------------------------------------------------
--#region Team strength + match quality
--
-- The live readouts over the seated players (UI.md "combined team strength" + "game quality"):
-- pure functions, fed by the slots derived model.

--- The team a seat counts for: its auto-team side when the binary split resolved one, else its team
--- (2..9; the seat's `Team` override — the manual marker mode — or the player's chosen team). `false`
--- for a player without a team (Team 1 = "no team", or unset).
---@param seat { Player: UICustomLobbyPlayer, Side?: number | false, Team?: number }
---@return number | false
local function TeamKey(seat)
    if seat.Side then
        return seat.Side
    end
    local team = seat.Team or seat.Player.Team or 1
    return team > 1 and team or false
end

--- The summed rating of each team, in team order: the first two always, any further one while somebody is on it.
--- The two sides of a binary mode are teams 1 and 2; a player without a team counts for none.
---@param seated { Player: UICustomLobbyPlayer, Side: number | false, Team?: number }[]
---@return { Team: number, Total: number }[]
function TeamTotals(seated)
    local totals = { 0, 0 }
    for _, seat in seated do
        local team = seat.Side or (seat.Team or seat.Player.Team or 1) - 1
        if team > 0 then
            totals[team] = (totals[team] or 0) + (seat.Player.PL or 0)
        end
    end
    local list = {}
    for team = 1, 8 do
        if totals[team] then
            table.insert(list, { Team = team, Total = math.floor(totals[team]) })
        end
    end
    return list
end

--- Trueskill match quality (a percentage, 0..100) of the seated players as they would play now: grouped by their
--- resolved side or chosen team, a player without a team on a team of its own (the former lobby's
--- `ShowGameQuality`). `false` when it can't be known: a spawn mode that moves players at launch
--- (only `fixed` keeps the seats), not exactly two teams, or a player without a rating. More teams than
--- two would also take trueskill's determinants minutes: their cost grows with the factorial of the count.
---@param seated { Player: UICustomLobbyPlayer, Side: number | false, Team?: number }[]
---@param teamSpawn? string
---@return number | false
function MatchQuality(seated, teamSpawn)
    if teamSpawn and teamSpawn ~= 'fixed' then
        return false
    end

    local Trueskill = import("/lua/ui/lobby/trueskill.lua")
    local teams = Trueskill.Teams.create()
    -- trueskill wants its teams numbered 1..n without gaps
    local index = {}
    local count = 0
    for _, seat in seated do
        local player = seat.Player
        if not player.MEAN or player.MEAN == 0 then
            return false
        end
        local key = TeamKey(seat)
        local team = key and index[key]
        if not team then
            count = count + 1
            team = count
            if key then
                index[key] = team
            end
        end
        teams:addPlayer(team, Trueskill.Player.create(player.PlayerName or "",
            Trueskill.Rating.create(player.MEAN, player.DEV or 0)))
    end
    if count ~= 2 then
        return false
    end

    local ok, quality = pcall(Trueskill.computeQuality, teams)
    if not ok or not quality or quality ~= quality or quality <= 0 then
        return false
    end
    return quality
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
