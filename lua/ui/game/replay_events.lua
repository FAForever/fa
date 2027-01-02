-- The replay's key moments, for the timeline's marks and its events view, and how much was destroyed when (the wave on
-- the bar). Two sources:
--
-- * The faf-re engine's hidden process that prepares the replay's keyframes ahead of the viewer writes what it saw
--   into a file, which the engine hands over as lines (GetReplayMomentLines). It plays the whole
--   replay, so moments still to come are known too. Once its first line is in, it is the only source, up to where it
--   stopped if it stopped before the end (turned off, or failed): the score takes over past that.
-- * Without it (Options: Replay background preparation off), the score every army sends to a replay's viewer (FAF's
--   /lua/sim/score.lua: Sync.Score, about every 2 s) as the replay shows it: only what was played is known.
--
-- The kinds:
--
--   c  commander lost (units.cdr.lost), with the army whose commander kills rose within a few seconds of it (FAF's
--      score thread updates one army at a time, so the two counts change in different scores)
--   x  experimental finished (from the score, or with its unit from the hidden process). The score also counts one that
--      an army was given or captured
--   k  experimental lost (units.experimental.lost)
--   g  game ender: an experimental structure finished (hidden process only)
--   n  nuclear launch (hidden process only)
--   t  an army's first factory of Tech 2 or Tech 3 (hidden process only; `lv` is the level)
--
-- Each army's value (mass built less mass lost, see `Value`) is kept every few seconds of game time for the army graph, and the
-- mass all armies lost in each stretch of game time for the wave.
--
-- A jump of the replay (a keyframe loaded, back or forward) leaves a gap the counts can't place in time, so the
-- counts after a gap are only taken as the new start. What was seen stays when the replay goes back, and showing the
-- same stretch again adds no second copy: a moment from the score remembers which of its army's counts it took

---@class UIReplayMoment
---@field t number                      # tick
---@field p number                      # army
---@field k 'c' | 'x' | 'k' | 'g' | 'n' | 't'
---@field n number                      # how many units it stands for
---@field by? number                    # the army that destroyed the commander
---@field u? UnitId
---@field lv? 2 | 3                     # tech level of the factory
---@field took? table<number, true>     # the army's counts a moment from the score stands for
---@field x? number                     # where the nuke was launched
---@field z? number

---@class UIReplayArmyCounts
---@field cdrLost number
---@field cdrKills number
---@field expBuilt number
---@field expLost number
---@field value number                  # mass built less mass lost, see `Value`
---@field lost number                   # mass lost

local kGapTicks = 60          -- scores further apart than this (game ticks, 10 a second) don't make moments
local kValueEvery = 50        -- ticks between mass value samples
local kKillerTicks = 60       -- a commander kill this close to a commander loss is taken as the one that caused it
local kHeatEvery = 100        -- ticks in one stretch of the wave
local kPollSeconds = 0.5      -- how often the hidden process's new lines are taken
local kCommanderMass = 2000   -- what the score takes off for a lost commander
local kAliveGap = 30          -- ticks: an army last seen alive longer ago than this was defeated at an unknown time

---@type UIReplayMoment[]
local moments = {}            -- in time order
local values = {}             -- values[army][bucket] = { { t = tick seen, v = mass value }, ... } in time order
local heat = {}               -- heat[stretch][tick] = mass lost by every army from the counts before to that tick
local last = false            -- { t = tick, counts = { [army] = {...} } }
local furthest = 0            -- the furthest tick known
local version = 0             -- bumped on every change, for the timeline to redraw
local kills = {}              -- recent commander kills not yet given to a loss: { t = tick, army = army }
local expCredit = {}          -- [army] = experimentals the hidden process gave that the score has not counted yet
local prepared = false        -- the hidden process's lines are the source
local nextLine = 1            -- the first of its lines not taken yet
local pending = false         -- its score lines of one tick, gathered: { t = tick, score = { [army] = counts } }
local polledAt = false
local stoppedAt = false       -- when the hidden process was first seen stopped with no lines since (clock seconds)
local kStoppedSeconds = 2.5   -- its last lines reach the engine up to a second after it ends: wait that out
local ended = false           -- its last line, the replay's end, is in
local liveFrom = false        -- the tick from which the score took over after the hidden process stopped
local aliveAt = {}            -- [army] = the last tick it was seen in the game
local defeatedAt = {}         -- [army] = the tick it was defeated

---@param score table
---@param category string
---@param field string
---@return number
local function Count(score, category, field)
    local units = score and score.units
    local entry = units and units[category]
    return entry and tonumber(entry[field]) or 0
end

--- Returns an army's value. The units it started with never count as built, so a lost commander would take off mass that was
--- never added
---@param built number mass
---@param lost number mass
---@param commandersLost number
---@return number
local function Value(built, lost, commandersLost)
    return built - lost + kCommanderMass * commandersLost
end

---@param score table one army's entry in `Sync.Score`
---@return UIReplayArmyCounts
local function Counts(score)
    local general = score.general or {}
    local built = general.built or {}
    local lost = general.lost or {}
    local cdrLost = Count(score, 'cdr', 'lost')
    return {
        cdrLost = cdrLost,
        cdrKills = Count(score, 'cdr', 'kills'),
        expBuilt = Count(score, 'experimental', 'built'),
        expLost = Count(score, 'experimental', 'lost'),
        value = Value(tonumber(built.mass) or 0, tonumber(lost.mass) or 0, cdrLost),
        lost = tonumber(lost.mass) or 0,
    }
end

---@param moment UIReplayMoment
local function Keep(moment)
    table.insert(moments, moment)
    table.sort(moments, function(a, b) return a.t < b.t end)
    version = version + 1
end

--- A count of an army's score that rose from `was` to `now`: a moment for the counts no moment of that kind took yet.
--- The same counts seen again (the replay went back) add nothing; two experimentals finished close together are two
---@param kind 'c' | 'x' | 'k'
---@param army number
---@param tick number
---@param was number
---@param now number
local function KeepCounted(kind, army, tick, was, now)
    local taken = {}
    for _, m in moments do
        if m.k == kind and m.p == army and m.took then
            for count in m.took do
                taken[count] = true
            end
        end
    end
    local took, n = {}, 0
    for count = was + 1, now do
        if not taken[count] then
            took[count] = true
            n = n + 1
        end
    end
    if n > 0 then
        Keep({ t = tick, p = army, k = kind, n = n, took = took })
    end
end

-- Gives commander losses without a killer the nearest commander kill of another army, close enough in time
local function MatchKillers()
    for _, m in moments do
        if m.k == 'c' and not m.by then
            local best, bestGap = nil, kKillerTicks + 1
            for _, kill in kills do
                local gap = math.abs(kill.t - m.t)
                if not kill.used and kill.army ~= m.p and gap < bestGap then
                    best, bestGap = kill, gap
                end
            end
            if best then
                best.used = true
                m.by = best.army
                version = version + 1
            end
        end
    end
end

--- Every army's counts at one tick: values, the wave, and the moments their changes since the last counts make.
--- `experimentals` false: the experimentals finished come from elsewhere
---@param counts table<number, UIReplayArmyCounts>
---@param tick number
---@param experimentals boolean
local function Apply(counts, tick, experimentals)
    for army, c in counts do
        values[army] = values[army] or {}
        local bucket = math.floor(tick / kValueEvery)
        local samples = values[army][bucket] or {}
        values[army][bucket] = samples
        local seen = false
        for _, s in samples do
            if s.t == tick then
                seen = true
            end
        end
        if not seen then
            table.insert(samples, { t = tick, v = c.value })
            table.sort(samples, function(a, b) return a.t < b.t end)
            version = version + 1
        end
    end
    furthest = math.max(furthest, tick)
    local before = last
    last = { t = tick, counts = counts }
    if not before or tick < before.t or tick - before.t > kGapTicks then
        -- a new start: its counts already hold what the hidden process gave
        expCredit = {}
        return
    end
    -- the mass lost since the last counts, into the stretch it was lost in (seen again after a jump back: not twice)
    local stretch = math.floor(tick / kHeatEvery)
    local lostNow = 0
    for army, c in counts do
        local was = before.counts[army]
        if was and c.lost > was.lost then
            lostNow = lostNow + c.lost - was.lost
        end
    end
    if lostNow > 0 then
        heat[stretch] = heat[stretch] or {}
        if not heat[stretch][tick] then
            heat[stretch][tick] = lostNow
            version = version + 1
        end
    end
    -- commander kills seen now, for who took a commander (kept a while: the loss may show in another score)
    for army, c in counts do
        local was = before.counts[army]
        if was and c.cdrKills > was.cdrKills then
            for _ = 1, c.cdrKills - was.cdrKills do
                table.insert(kills, { t = tick, army = army })
            end
        end
    end
    for i = table.getn(kills), 1, -1 do
        if kills[i].used or tick - kills[i].t > 2 * kKillerTicks then
            table.remove(kills, i)
        end
    end
    for army, c in counts do
        local was = before.counts[army]
        if was then
            if c.cdrLost > was.cdrLost then
                KeepCounted('c', army, tick, was.cdrLost, c.cdrLost)
            end
            if experimentals and c.expBuilt > was.expBuilt then
                -- those the hidden process gave after its last score are in these counts too: not twice
                local given = math.min(c.expBuilt - was.expBuilt, expCredit[army] or 0)
                expCredit[army] = (expCredit[army] or 0) - given
                KeepCounted('x', army, tick, was.expBuilt + given, c.expBuilt)
            end
            if c.expLost > was.expLost then
                KeepCounted('k', army, tick, was.expLost, c.expLost)
            end
        end
    end
    MatchKillers()
end

local function Clear()
    moments = {}
    values = {}
    heat = {}
    last = false
    kills = {}
    expCredit = {}
    furthest = 0
    pending = false
    version = version + 1
end

--- A score arrived (UserSync.lua's hook, in a replay). `tick` is the game tick it belongs to
---@param score table<number, table> `Sync.Score`
---@param tick number
function OnScore(score, tick)
    if type(score) ~= 'table' then
        return
    end
    if prepared then
        if not stoppedAt or GetSystemTimeSeconds() - stoppedAt < kStoppedSeconds or ended or tick <= furthest then
            return
        end
        if not liveFrom then
            liveFrom = tick
            -- the experimentals and game enders it gave that its last score didn't count yet (the score copies its
            -- counts only every few seconds): the score counts them as built
            local given = {}
            for _, m in moments do
                if m.k == 'x' or m.k == 'g' then
                    given[m.p] = (given[m.p] or 0) + 1
                end
            end
            for army, n in given do
                local counted = last and last.counts[army] and last.counts[army].expBuilt or 0
                expCredit[army] = math.max(0, n - counted)
            end
        end
    end
    local counts = {}
    for army, s in score do
        if type(s) == 'table' and s.general and s.units then
            counts[army] = Counts(s)
        end
    end
    Apply(counts, tick, true)
end

---@param line string
---@return string[]
local function Words(line)
    local out = {}
    for word in string.gfind(line, "%S+") do
        table.insert(out, word)
    end
    return out
end

local function FlushPending()
    if pending then
        Apply(pending.score, pending.t, false)
        pending = false
    end
end

--- One line of the hidden process's file: S (an army's score), U (a unit finished), N (a nuclear launch), P (played
--- this far), E (the replay's end), each with its game tick first
---@param line string
local function TakeLine(line)
    local w = Words(line)
    local kind, tick = w[1], tonumber(w[2])
    -- past where the score took over, it already counted
    if not tick or (liveFrom and tick >= liveFrom) then
        return
    end
    if kind == 'E' then
        ended = true
    end
    if kind == 'S' then
        local army = tonumber(w[3])
        if pending and pending.t ~= tick then
            FlushPending()
        end
        pending = pending or { t = tick, score = {} }
        if army then
            pending.score[army] = {
                cdrLost = tonumber(w[4]) or 0, cdrKills = tonumber(w[5]) or 0,
                expBuilt = tonumber(w[6]) or 0, expLost = tonumber(w[7]) or 0,
                value = Value(tonumber(w[8]) or 0, tonumber(w[9]) or 0, tonumber(w[4]) or 0), lost = tonumber(w[9]) or 0,
            }
        end
        return
    end
    FlushPending()
    local army = tonumber(w[3])
    if kind == 'U' and army then
        local what = w[4]
        local unit = w[5] ~= '-' and w[5] or nil
        if what == 't2' or what == 't3' then
            Keep({ t = tick, p = army, k = 't', n = 1, lv = what == 't3' and 3 or 2, u = unit })
        elseif what == 'g' or what == 'x' then
            Keep({ t = tick, p = army, k = what, n = 1, u = unit })
        end
    elseif kind == 'N' and army then
        Keep({ t = tick, p = army, k = 'n', n = 1, x = tonumber(w[4]), z = tonumber(w[5]) })
    end
    if tick > furthest then
        furthest = tick
        version = version + 1
    end
end

--- Takes the hidden process's new lines, at most every half second. Called each frame by the timeline.
function Poll()
    local now = GetSystemTimeSeconds()
    if polledAt and now - polledAt < kPollSeconds then
        return
    end
    polledAt = now
    local GetLines = rawget(_G, 'GetReplayMomentLines')
    if not GetLines then
        return
    end
    local lines, more = GetLines(nextLine)
    local count = table.getn(lines)
    if more or count > 0 then
        stoppedAt = false
    elseif not stoppedAt then
        stoppedAt = now
    end
    if count > 0 then
        if not prepared then
            -- what the score showed so far gives way to the whole replay's
            Clear()
            prepared = true
        end
        nextLine = nextLine + count
        for _, line in lines do
            TakeLine(line)
        end
    end
    -- one tick's score lines can come in two polls (the file is written out whenever its buffer fills): they are all
    -- in once a later line came (TakeLine applies them then) or the hidden process stopped
    if not more then
        FlushPending()
    end
end

--- Whether the hidden process is still reading the replay ahead
---@return boolean
function Reading()
    return prepared and not ended and not stoppedAt
end

--- Takes which armies are still in the game at a tick. The game tells only that an army is defeated, not since when: after a
--- jump over its defeat, the last commander it lost in between is the best guess
---@param armies ArmyInfo[]
---@param tick number
function NoteArmies(armies, tick)
    for army, info in armies do
        local known = defeatedAt[army]
        if not info.outOfGame then
            aliveAt[army] = tick
            if known and known <= tick then
                defeatedAt[army] = nil
            end
        elseif not known or known > tick then
            local alive = aliveAt[army] or 0
            local at = tick
            if alive < tick - kAliveGap then
                for _, m in moments do
                    if m.k == 'c' and m.p == army and m.t >= alive and m.t <= tick then
                        at = m.t
                    end
                end
            end
            defeatedAt[army] = at
        end
    end
end

--- The tick an army was defeated, as far as it was watched, or nil
---@param army number
---@return number?
function DefeatedAt(army)
    return defeatedAt[army]
end

--- Whether the moments come from the hidden process, which knows those still to come
---@return boolean
function Prepared()
    return prepared
end

--- The moments kept so far, in time order (do not change the table)
---@return UIReplayMoment[]
function Moments()
    return moments
end

--- Each army's value samples, the latest of each few seconds: { [army] = { {t = tick seen, v = value}, ... } } in time
--- order. `upTo`: the latest at or before that tick (the eye closed: not what is still to come)
---@param upTo? number defaults to every sample
---@return table<number, { t: number, v: number }[]>
function Values(upTo)
    local out = {}
    for army, buckets in values do
        local list = {}
        for _, samples in buckets do
            local pick = false
            for _, s in samples do
                if not upTo or s.t <= upTo then
                    pick = s
                end
            end
            if pick then
                table.insert(list, { t = pick.t, v = pick.v })
            end
        end
        table.sort(list, function(a, b) return a.t < b.t end)
        out[army] = list
    end
    return out
end

--- The mass lost by every army in each stretch of game time: { {t = first tick, v = mass}, ... } in time order, and
--- the stretch's length in ticks. `upTo`: only the mass lost up to that tick (the eye closed: not what is still to come)
---@param upTo? number defaults to all of it
---@return { t: number, v: number }[]
---@return number ticks
function Heat(upTo)
    local list = {}
    for stretch, byTick in heat do
        local sum = 0
        for tick, v in byTick do
            if not upTo or tick <= upTo then
                sum = sum + v
            end
        end
        if sum > 0 then
            table.insert(list, { t = stretch * kHeatEvery, v = sum })
        end
    end
    table.sort(list, function(a, b) return a.t < b.t end)
    return list, kHeatEvery
end

--- The furthest game tick known
---@return number
function Furthest()
    return furthest
end

--- Changes on every new moment or value, so a view redraws only then
---@return number
function Version()
    return version
end

--- A new replay starts with nothing kept.
function Reset()
    Clear()
    prepared = false
    nextLine = 1
    polledAt = false
    stoppedAt = false
    ended = false
    liveFrom = false
    aliveAt = {}
    defeatedAt = {}
end
