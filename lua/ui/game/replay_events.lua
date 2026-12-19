-- The replay's key moments, for the timeline's marks and its events view: what the replay has shown so far, from the
-- score every army sends to a replay's viewer (FAF's /lua/sim/score.lua: Sync.Score, about once a second). A change in
-- an army's counts between two scores close in time is a moment at the later one:
--
--   c  commander lost (units.cdr.lost), with the army whose commander kills rose within a few seconds of it (FAF's
--      score thread updates one army at a time, so the two counts change in different scores)
--   x  experimental finished (units.experimental.built)
--   k  experimental lost (units.experimental.lost)
--
-- and each army's value (mass built less mass lost) is kept every few seconds of game time, for the army graph.
--
-- A jump of the replay (a keyframe loaded, back or forward) leaves a gap the counts can't place in time, so the
-- counts after a gap are only taken as the new start. What was seen stays when the replay goes back, and showing the
-- same stretch again adds no second copy.

local kGapTicks = 60          -- scores further apart than this (game ticks, 10 a second) don't make moments
local kSameTicks = 40         -- a moment of the same kind and army this close to one already kept is that one
local kValueEvery = 50        -- ticks between army value samples
local kKillerTicks = 60       -- a commander kill this close to a commander loss is taken as the one that caused it

local moments = {}            -- { t = tick, p = army, k = kind, by = army or nil, n = count }
local values = {}             -- values[army][bucket] = mass value
local last = false            -- { t = tick, counts = { [army] = {...} } }
local furthest = 0            -- the furthest tick a score was seen at
local version = 0             -- bumped on every change, for the timeline to redraw
local kills = {}              -- recent commander kills not yet given to a loss: { t = tick, army = army }

local function Count(score, category, field)
    local units = score and score.units
    local entry = units and units[category]
    return entry and tonumber(entry[field]) or 0
end

local function Counts(score)
    local general = score.general or {}
    local built = general.built or {}
    local lost = general.lost or {}
    return {
        cdrLost = Count(score, 'cdr', 'lost'),
        cdrKills = Count(score, 'cdr', 'kills'),
        expBuilt = Count(score, 'experimental', 'built'),
        expLost = Count(score, 'experimental', 'lost'),
        value = (tonumber(built.mass) or 0) - (tonumber(lost.mass) or 0),
    }
end

local function Keep(moment)
    for _, m in moments do
        if m.k == moment.k and m.p == moment.p and math.abs(m.t - moment.t) <= kSameTicks then
            return m
        end
    end
    table.insert(moments, moment)
    table.sort(moments, function(a, b) return a.t < b.t end)
    version = version + 1
    return moment
end

-- Gives commander losses without a killer the nearest commander kill of another army, close enough in time.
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

--- A score arrived (UserSync.lua's hook, in a replay). `tick` is the game tick it belongs to.
function OnScore(score, tick)
    if type(score) ~= 'table' then
        return
    end
    local counts = {}
    for army, s in score do
        if type(s) == 'table' and s.general and s.units then
            counts[army] = Counts(s)
        end
    end
    for army, c in counts do
        values[army] = values[army] or {}
        local bucket = math.floor(tick / kValueEvery)
        if values[army][bucket] ~= c.value then
            values[army][bucket] = c.value
            version = version + 1
        end
    end
    furthest = math.max(furthest, tick)
    local before = last
    last = { t = tick, counts = counts }
    if not before or tick < before.t or tick - before.t > kGapTicks then
        return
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
                Keep({ t = tick, p = army, k = 'c', n = 1 })
            end
            if c.expBuilt > was.expBuilt then
                Keep({ t = tick, p = army, k = 'x', n = c.expBuilt - was.expBuilt })
            end
            if c.expLost > was.expLost then
                Keep({ t = tick, p = army, k = 'k', n = c.expLost - was.expLost })
            end
        end
    end
    MatchKillers()
end

--- The moments kept so far, in time order (do not change the table).
function Moments()
    return moments
end

--- Each army's value samples: { [army] = { {t = tick, v = value}, ... } } in time order.
function Values()
    local out = {}
    for army, buckets in values do
        local list = {}
        for bucket, v in buckets do
            table.insert(list, { t = bucket * kValueEvery, v = v })
        end
        table.sort(list, function(a, b) return a.t < b.t end)
        out[army] = list
    end
    return out
end

--- The furthest game tick the replay has shown.
function Furthest()
    return furthest
end

--- Changes on every new moment or value, so a view redraws only then.
function Version()
    return version
end

--- A new replay starts with nothing kept.
function Reset()
    moments = {}
    values = {}
    last = false
    kills = {}
    furthest = 0
    version = version + 1
end
