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

-- ============================================================================================
-- DERIVED MODEL — read-only. See /lua/ui/lobby/customlobby/models/derived/CLAUDE.md.
--
-- A derived model is a pure function of the authoritative models: it resolves compact synced fields
-- into a rich, ready-to-read bundle and exposes it reactively. Views read it; the **controller never
-- writes it** (there are no write helpers) — to change what it holds, change the source it derives
-- from. That keeps the launch / session / local models the single source of truth and this a projection.
-- ============================================================================================
--
-- The **derived slots**: a single lookup table, one entry per slot, that merges *every* model that has
-- something to say about a seat into one place so a slot view reads one field instead of joining four
-- models itself. Each entry combines —
--   * the seated **player** (launch model, synced) — name / colour / faction / team / ready;
--   * the scenario **placement** (the derived scenario model) — the start spot's map position, i.e.
--     *where* on the map this seat sits, plus the per-player unit cap the map size implies;
--   * the **closed** flag (session model, synced lobby-room state, not launched);
--   * the **CPU benchmark** (local model, per-peer, never synced and *not part of the game*) — the
--     sim-performance projection the slot shows as a unit count + green→red headroom indicator;
--   * the **binary auto-team side** (1/2/false) the seat resolves to, applied once from the rule in
--     `CustomLobbyRules` so the two-column layout reads `entry.Side` instead of re-resolving it.
-- The slot/faction/CPU formatting that used to live in each slot control now lives here, once, so the
-- presentations (the thin row + the fat card) are pure arrangement over a resolved view.
--
-- **Two read faces.** Per-seat `Slots` (the rows/cards) and the board's binary auto-team aggregate
-- `Teams` (the team-score strip — side labels + per-side rating totals). Each is deduped by its own
-- signature, so a player's *rating* change re-fires only `Teams` (a total moved) without re-rendering
-- the rows, and a mode/map change that moves the split re-fires both. The side rule itself stays in
-- `CustomLobbyRules` (the controller will reuse it at launch); this model only *applies* it once.
--
-- **Why one table, not a var per slot.** The CPU indicator's colour depends on the recommended unit
-- cap, which depends on the *total seated count* — so a seat filling anywhere restyles every other
-- seat's CPU bar. A per-slot var would leave those stale (only the changed slot's var fires); a single
-- table rebuilt whole keeps the whole board consistent. The user-facing model is literally "the slots,
-- looked up by index".
--
-- **De-duplication.** `LazyVar:Set` always re-fires, and the host rebroadcasts the whole launch info
-- (re-setting every `Players[slot]` to an equal value) on any option tweak. So the rebuild compares a
-- signature of the rendered fields and only re-publishes `Slots` when something visible actually
-- changed — a rebroadcast of an unchanged board is a no-op, not 16 needless re-renders per seat.
--
-- LIFETIME. It is a `ClassSimple` implementing `Destroyable`, registered in the session trash bag (see
-- CustomLobbySession) on first access. So one `CustomLobbySession.Teardown()` frees its `Slots` +
-- `Teams` LazyVars and severs *all* its subscriptions (every slot's player, closed slots, CPU
-- benchmarks, the scenario, game options) — instead of leaking ~20 observers for the whole match. The
-- module functions are thin facades. See the scenario / mods / restrictions models for the pattern.

local Create = import("/lua/lazyvar.lua").Create
local Derive = import("/lua/lazyvar.lua").Derive
local GameColors = import("/lua/gamecolors.lua").GameColors
local Color = import("/lua/shared/color.lua")
local Factions = import("/lua/factions.lua").Factions

local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
local CustomLobbyRules = import("/lua/ui/lobby/customlobby/customlobbyrules.lua")
local CustomLobbySession = import("/lua/ui/lobby/customlobby/customlobbysession.lua")

local MaxSlots = CustomLobbyLaunchModel.MaxSlots

-------------------------------------------------------------------------------
--#region Shape

--- The seated player's resolved presentation (false on an empty seat — the view paints "- open -").
---@class UICustomLobbySlotPlayerView
---@field colorHex   string
---@field name       string
---@field nameColor  string
---@field faction    string
---@field team       string
---@field ready      string
---@field readyColor string
---@field rating       string              # the player's displayed rating (PL), "" when unrated
---@field games        string              # number of games played, "" when none / unknown
---@field flag         FileName | false    # country flag texture, false when no country
---@field avatar       FileName | false    # the player's FAF avatar image (a local path from the client), false when none (Story L168)
---@field division     FileName | false    # league division icon (/textures/divisions), false when none / unlisted
---@field divisionName string              # "Gold III", "" when none
---@field factionIcons FileName[]          # the selected factions as icons (single icon = Random when the full set is allowed)

--- The CPU column's resolved presentation (false when there is no player / no benchmark to show).
---@class UICustomLobbySlotCpuView
---@field text           string
---@field textColor      string
---@field indicatorColor Color | nil
---@field showIndicator  boolean

--- One fully-resolved slot: the merge of player (launch) + placement (scenario) + closed (session) +
--- CPU benchmark (local). Carries both the ready-to-paint views and the raw refs interaction needs.
---@class UICustomLobbySlot
---@field IsLocalPeer boolean                        # true when the seated player is the local peer
---@field Slot       number                            # slot index 1..MaxSlots
---@field Player     UICustomLobbyPlayer | false       # the seated player (raw), false when empty — for intents/drag
---@field Closed     boolean                           # session: seat closed (no army at launch)
---@field SpawnMex   boolean                           # launch: a closed seat that spawns extra mass (adaptive maps)
---@field Locked     boolean                           # session: seat pinned in place for auto-balance
---@field StartSpot  number | false                    # the player's chosen start spot
---@field Position   table | false                     # {x, z} of that start spot on the map, or false
---@field Side       1 | 2 | false                     # binary auto-team side (keyed on start spot, else slot), false when none/unresolved
---@field Connecting boolean                            # a seated remote human we don't yet hold a connection to (Story L133)
---@field BadMap     boolean                            # the seated peer lacks the current map installed (Story L141)
---@field PlayerView UICustomLobbySlotPlayerView | false
---@field CpuView    UICustomLobbySlotCpuView | false
---@field Benchmark  UIPerformanceMetrics | false      # raw metrics for the owner (the hover popover reads this)
---@field UnitCap    number | false                    # recommended cap used for the indicator (popover reads this)

--- The board's binary auto-team aggregate (the team-score strip reads this). Derived once from
--- `CustomLobbyRules` (the rule's home) over the resolved per-seat `Side`. `Labels` is false unless the
--- mode forms two well-defined sides; `Resolved` is false for a positional mode whose map isn't loaded.
---@class UICustomLobbyTeams
---@field Mode     string | false             # the binary AutoTeams mode (tvsb/lvsr/pvsi), or false
---@field Labels   table | false              # the two side labels {a, b}, or false for a non-binary mode
---@field Resolved boolean                     # whether the split is determined (false: positional mode, no map yet)
---@field Totals   table                       # accumulated rating per side {a, b}
---@field TeamTotals { Label: string, Total: number }[] | false  # per chosen team, for the non-binary modes (2+ teams), else false
---@field Quality  number | false              # live trueskill match quality in % (CustomLobbyRules.MatchQuality), or false

--#endregion

-------------------------------------------------------------------------------
--#region Formatting (single-sourced here; the slot presentations are pure arrangement)

--- Short faction label for a faction index (5 = Random has no factions.lua entry).
---@param faction number
---@return string
local function FactionLabel(faction)
    local data = Factions[faction]
    if data then
        return data.DisplayName or data.Key or tostring(faction)
    end
    return "Random"
end

--- The small "any faction" icon, shown when the whole faction set is allowed (pure random).
local RandomFactionIcon = '/faction_icon-sm/random_ico.dds'

--- The selected factions as a list of small icons: the full set (or none) reads as pure random and
--- shows a single Random icon; a subset shows that subset's icons; one shows one. So a partial random
--- (e.g. UEF + Cybran) is legible as exactly those two icons.
---@param player UICustomLobbyPlayer
---@return FileName[]
local function FactionIcons(player)
    local factions = player.Factions
    local count = factions and table.getn(factions) or 0
    if count == 0 or count >= CustomLobbyLaunchModel.RealFactionCount then
        return { RandomFactionIcon }
    end
    local icons = {}
    for _, index in factions do
        local data = Factions[index]
        if data and data.SmallIcon then
            table.insert(icons, data.SmallIcon)
        end
    end
    if table.empty(icons) then
        return { RandomFactionIcon }
    end
    return icons
end

--- The sim-rate categories tracked in PerformanceTrackingV2, ordered for the "most-played" pick.
local PerformanceCategories = { 'Skirmish', 'SkirmishWithAI', 'Campaign' }

--- The bucket index for a sim rate (index k holds rate k - 11, so +0 -> 11, -4 -> 7).
---@param rate number
---@return number
local function BucketForRate(rate)
    return rate + 11
end

--- The most-played category in a benchmark, by sample count, or nil if none.
---@param metrics UIPerformanceMetrics | nil
---@return table | nil
local function PickCategory(metrics)
    if not metrics then
        return nil
    end
    local best, bestSamples = nil, -1
    for _, key in PerformanceCategories do
        local c = metrics[key]
        if c and (c.Samples or 0) > bestSamples then
            bestSamples = c.Samples or 0
            best = c
        end
    end
    if not best or bestSamples <= 0 then
        return nil
    end
    return best
end

--- Compact unit count for the slot label (e.g. 1421 -> "1.4k").
---@param value number
---@return string
local function FormatUnits(value)
    if value >= 1000 then
        return string.format("%.1fk", value / 1000)
    end
    return tostring(math.floor(value + 0.5))
end

--- Indicator colour for how far the sim has to slow down to sustain the cap: green when +0 already
--- suffices (step 0), fading to red at -4 or worse (step 4).
---@param step number   # sim-rate steps below +0 needed to reach the cap (0..4)
---@return Color
local function StepColor(step)
    local t = math.clamp(step / 4, 0.0, 1.0)
    local hue = (1.0 - t) * 0.333   -- 0.333 turns = green, 0 = red
    return Color.ColorHSV(hue, 1.0, 0.85, 1.0)
end

--- Division icon paths already looked up on disk, by "<division> <subdivision>" (false = no icon).
---@type table<string, FileName | false>
local DivisionIcons = {}

--- The league division a player carries (`DIV` / `SUBDIV`, from the client's /division and
--- /subdivision) as an icon + a readable name. The icons are `/textures/divisions/<div> <sub>.png`
--- (no space and no subdivision for grandmaster), the same set the matchmaker lobby uses; the
--- `_medium` variant is preferred for the small slot. "unlisted" or no division shows nothing.
---@param player UICustomLobbyPlayer
---@return FileName | false icon
---@return string name
local function DivisionView(player)
    local division = type(player.DIV) == 'string' and string.lower(player.DIV) or ""
    if division == "" or division == "unlisted" then
        return false, ""
    end
    local sub = type(player.SUBDIV) == 'string' and player.SUBDIV or ""
    local key = sub ~= "" and (division .. " " .. sub) or division

    local icon = DivisionIcons[key]
    if icon == nil then
        icon = false
        for _, path in { '/textures/divisions/' .. key .. '_medium.png', '/textures/divisions/' .. key .. '.png' } do
            if DiskGetFileInfo(path) then
                icon = path
                break
            end
        end
        DivisionIcons[key] = icon
    end
    if not icon then
        return false, ""
    end
    local name = string.upper(string.sub(division, 1, 1)) .. string.sub(division, 2)
    return icon, sub ~= "" and (name .. " " .. sub) or name
end

--- The player presentation for a seated player.
---@param player UICustomLobbyPlayer
---@return UICustomLobbySlotPlayerView
local function BuildPlayerView(player)
    -- rating: the displayed (conservative) rating PL; blank for unrated / AI with no rating
    local rating = ""
    if player.PL and player.PL > 0 then
        rating = tostring(math.floor(player.PL + 0.5))
    end
    -- games played; blank when none / unknown (e.g. AI)
    local games = ""
    if player.NG and player.NG > 0 then
        games = tostring(player.NG)
    end
    local division, divisionName = DivisionView(player)

    return {
        colorHex = GameColors.PlayerColors[player.PlayerColor] or 'ffffffff',
        name = player.PlayerName or "?",
        nameColor = player.Human and 'ffffffff' or 'ffd9c97a',
        faction = FactionLabel(player.Faction),
        team = (player.Team and player.Team > 1) and ("T" .. (player.Team - 1)) or "-",
        -- an AI is always ready, so its ready column says what it is instead
        ready = (not player.Human and "AI") or (player.Ready and "ready") or "",
        readyColor = (not player.Human and 'ffd9c97a') or (player.Ready and 'ff7ad97a') or 'ff888888',
        rating = rating,
        games = games,
        flag = (player.Country and player.Country ~= "") and ('/countries/' .. player.Country .. '.dds') or false,
        -- a FAF avatar is a local image path the client supplies (live only); false offline → the box stays a dim placeholder
        avatar = (type(player.Avatar) == 'string' and player.Avatar ~= "") and player.Avatar or false,
        division = division,
        divisionName = divisionName,
        factionIcons = FactionIcons(player),
    }
end

--- The CPU presentation for a seated player from its shared sim-performance benchmark: the label is the
--- max units the machine handled at full speed (+0), and the indicator is green if that already covers
--- the recommended cap, fading to red the further the sim must slow (down to -4). Returns false when
--- there is no benchmark to show.
---@param metrics UIPerformanceMetrics | nil
---@param cap number | nil
---@return UICustomLobbySlotCpuView | false
local function BuildCpuView(metrics, cap)
    local category = PickCategory(metrics)
    local atZero = category and category[BucketForRate(0)]
    if not (atZero and atZero.UnitCount) then
        return { text = "—", textColor = 'ff9aa0a8', showIndicator = false }
    end

    local maxAtZero = atZero.UnitCount.Max or 0
    local view = { text = FormatUnits(maxAtZero), textColor = 'ff9aa0a8', showIndicator = false }

    if cap and cap > 0 then
        -- how many sim-rate steps below +0 are needed before the machine sustains the cap (0 = fine at
        -- +0); worst case (red) if even -4 falls short
        local step = 0
        if maxAtZero < cap then
            step = 4
            for s = 1, 4 do
                local bucket = category[BucketForRate(-s)]
                if bucket and bucket.UnitCount and (bucket.UnitCount.Max or 0) >= cap then
                    step = s
                    break
                end
            end
        end
        view.indicatorColor = StepColor(step)
        view.showIndicator = true
    end

    return view
end

--- A ping (ms, our own link to that player) from which the slot shows it, as the legacy lobby showed
--- a poor ping only; and the colour it is shown in.
PoorPing = 300
PoorPingColor = 'ffd0a24c'   -- Style.Color.Warning

--- The colour the CPU column uses while we don't yet hold a connection to a seated remote peer.
ConnectingColor = 'ffd0a24c'   -- Style.Color.Warning

--- The colour the CPU column uses for a peer that lacks the current map installed (Story L141).
BadMapColor = 'ffcc4040'   -- Style.Color.Negative

--- The set of peer ids the local peer currently holds a connection to (either direction of the
--- engine's `EstablishedPeers` matrix counts), keyed as strings so number/string ids compare. Used
--- to flag a seated remote peer we're still connecting to (Story L133).
---@param connections table<UILobbyPeerId, UILobbyPeerId[]>
---@param localId UILobbyPeerId
---@return table<string, boolean>
local function BuildConnectedSet(connections, localId)
    local set = {}
    local key = tostring(localId)
    for _, other in (connections[localId] or {}) do
        set[tostring(other)] = true     -- peers we report a link to
    end
    for id, row in connections do
        for _, other in row do
            if tostring(other) == key then
                set[tostring(id)] = true  -- peers that report a link to us
            end
        end
    end
    return set
end

--- The CPU label for a benchmark (the max units at full speed, "—" without one), with no cap
--- indicator. The observer list shows it beside each name; the slots use `BuildCpuView`.
---@param metrics UIPerformanceMetrics | nil
---@return string
function CpuLabel(metrics)
    local view = BuildCpuView(metrics, nil)
    return (view and view.text) or "—"
end

--#endregion

-------------------------------------------------------------------------------
--#region Derived model

-- The singleton, forward-declared above the class so the class methods (`Destroy`) capture it as an
-- upvalue. Assigned in `SetupSingleton`, cleared in `Destroy`.
---@type UICustomLobbySlotsDerivedModel | nil
local Instance = nil

--- Builds one slot entry by joining every model for that seat.
---@param slot number
---@param player UICustomLobbyPlayer | false
---@param closed boolean
---@param locked boolean
---@param benchmarks table<UILobbyPeerId, UIPerformanceMetrics>
---@param spawns table | nil       # scenario start-spot -> {x, z}
---@param cap number | nil         # recommended unit cap (seated-count × per-player tier)
---@param side 1 | 2 | false       # resolved binary auto-team side for this seat
---@return UICustomLobbySlot
local function BuildSlot(slot, player, closed, locked, benchmarks, spawns, cap, side, IsLocalPeer)
    if not player then
        return {
            Slot = slot, Player = false, Closed = closed, Locked = locked,
            StartSpot = false, Position = false, Side = side,
            PlayerView = false, CpuView = false, Benchmark = false, UnitCap = false,
            IsLocalPeer = false,
        }
    end

    local startSpot = player.StartSpot or false
    local benchmark = benchmarks[player.OwnerID] or false
    return {
        Slot = slot,
        Player = player,
        Closed = closed,
        Locked = locked,
        StartSpot = startSpot,
        Position = (spawns and startSpot and spawns[startSpot]) or false,
        Side = side,
        PlayerView = BuildPlayerView(player),
        CpuView = BuildCpuView(benchmark or nil, cap),
        Benchmark = benchmark,
        UnitCap = cap or false,
        IsLocalPeer = IsLocalPeer
    }
end

--- A compact signature of the table's rendered fields (everything that affects what a slot paints), so
--- the rebuild can skip re-publishing when nothing visible changed.
---@param slots UICustomLobbySlot[]
---@return string
local function Signature(slots)
    local parts = {}
    for slot = 1, MaxSlots do
        local entry = slots[slot]
        local pv = entry.PlayerView
        local cv = entry.CpuView
        local pos = entry.Position
        -- built with `..` (not table.concat) so numbers coerce to strings — Lua 5.0's table.concat
        -- rejects non-string elements
        parts[slot] = tostring(slot)
            .. "|" .. (entry.Closed and "C" or "_")
            .. (entry.SpawnMex and "M" or "_")
            .. (entry.Locked and "L" or "_")
            .. "|" .. (pv and (pv.colorHex .. pv.name .. pv.nameColor .. pv.faction .. pv.team .. pv.ready .. pv.readyColor .. pv.rating .. pv.games .. tostring(pv.flag) .. tostring(pv.avatar) .. tostring(pv.division) .. table.concat(pv.factionIcons, ",")) or "-")
            .. "|" .. (cv and (cv.text .. cv.textColor .. (cv.showIndicator and tostring(cv.indicatorColor) or "0")) or "-")
            .. (entry.Connecting and "~" or "")
            .. (entry.BadMap and "!" or "")
            .. "|" .. tostring(entry.StartSpot)
            .. "|" .. (pos and (tostring(pos[1]) .. ":" .. tostring(pos[2])) or "-")
            .. "|" .. tostring(entry.Side)
    end
    return table.concat(parts, "/")
end

--- The per-team totals as a string, for the `Teams` signature.
---@param list { Label: string, Total: number }[] | false
---@return string
local function TeamTotalsSignature(list)
    if not list then
        return "-"
    end
    local parts = {}
    for _, entry in list do
        table.insert(parts, entry.Label .. "=" .. tostring(entry.Total))
    end
    return table.concat(parts, ",")
end

--- A compact signature of the `Teams` aggregate (mode + labels + resolved + the two totals), so the
--- rebuild only re-publishes `Teams` when the split or a side total actually moved.
---@param teams UICustomLobbyTeams
---@return string
local function TeamsSignature(teams)
    return tostring(teams.Mode)
        .. "|" .. (teams.Labels and (teams.Labels[1] .. "/" .. teams.Labels[2]) or "-")
        .. "|" .. tostring(teams.Resolved)
        .. "|" .. tostring(teams.Totals[1]) .. "/" .. tostring(teams.Totals[2])
        .. "|" .. tostring(teams.Quality)
        .. "|" .. TeamTotalsSignature(teams.TeamTotals)
end

--- Reactive derived-slots singleton — a `ClassSimple` implementing `Destroyable`, registered in the
--- session trash so one `CustomLobbySession.Teardown()` frees it. **Read-only** — no write helpers; the
--- controller never touches it. Two read faces over the same board: per-seat `Slots` (the row/card
--- paint these) and the binary auto-team aggregate `Teams` (the team-score strip), each deduped
--- independently so a rating-only change re-fires `Teams` but not `Slots`.
---@class UICustomLobbySlotsDerivedModel : Destroyable
---@field Trash                TrashBag                       # owns the Slots/Teams vars + every observer (freed on Destroy)
---@field Slots                LazyVar<UICustomLobbySlot[]>   # the lookup table, indexed 1..MaxSlots
---@field Teams                LazyVar<UICustomLobbyTeams>    # the binary auto-team aggregate (side labels + per-side rating totals)
---@field Observers            LazyVar[]                       # internal: the source subscriptions (strong refs; also in Trash)
---@field LoadedSignature      string | false                  # de-dup key for the Slots face
---@field LoadedTeamsSignature string | false                  # de-dup key for the Teams face
---@field Destroyed            boolean
local SlotsModel = ClassSimple {

    ---@param self UICustomLobbySlotsDerivedModel
    __init = function(self)
        self.Trash = TrashBag()
        self.Slots = self.Trash:Add(Create({}))
        self.Teams = self.Trash:Add(Create({ Mode = false, Labels = false, Resolved = false, Totals = { 0, 0 },
            TeamTotals = false, Quality = false }))
        self.Observers = {}
        self.LoadedSignature = false
        self.LoadedTeamsSignature = false
        self.Destroyed = false

        -- subscribe to every source that feeds a seat. Each observer is kept strongly on self.Observers
        -- (the trash is weak-valued, so the trash alone wouldn't keep it alive) AND added to the trash,
        -- so Destroy severs them all. `Derive` fires synchronously on creation → the table resolves now.
        local function subscribe(source)
            table.insert(self.Observers, self.Trash:Add(Derive(source, function(lazy)
                lazy()
                self:Recompute()
            end)))
        end

        local launch = CustomLobbyLaunchModel.GetSingleton()
        for slot = 1, MaxSlots do
            subscribe(launch.Players[slot])
        end
        subscribe(CustomLobbySessionModel.GetSingleton().ClosedSlots)
        subscribe(CustomLobbySessionModel.GetSingleton().LockedSlots)
        subscribe(launch.SpawnMex)
        subscribe(CustomLobbyLocalModel.GetSingleton().CpuBenchmarks)
        subscribe(CustomLobbyLocalModel.GetSingleton().Pings)
        subscribe(CustomLobbyLocalModel.GetSingleton().PeerConnections)
        subscribe(CustomLobbyScenarioDerivedModel.GetScenarioVar())
        -- GameOptions feeds the AutoTeams mode (the side split); the per-face dedup keeps an unrelated
        -- option tweak from re-firing either var
        subscribe(launch.GameOptions)
        -- the manual marker mode's per-spot teams (the strength + quality readouts follow them)
        subscribe(launch.AutoTeams)
    end,

    --- Rebuilds the whole lookup table + team aggregate from the current launch / session / local /
    --- scenario state and publishes each — but only when its own signature changed (the de-dup).
    ---@param self UICustomLobbySlotsDerivedModel
    Recompute = function(self)
        local launch = CustomLobbyLaunchModel.GetSingleton()
        local session = CustomLobbySessionModel.GetSingleton()
        local closedSlots = session.ClosedSlots()
        local lockedSlots = session.LockedSlots()
        local spawnMex = launch.SpawnMex()
        local peerModel = CustomLobbyLocalModel.GetSingleton()
        local benchmarks = peerModel.CpuBenchmarks()
        local pings = peerModel.Pings()
        local peerId = peerModel.LocalPeerId()
        local connectedSet = BuildConnectedSet(peerModel.PeerConnections(), peerId)

        local scenario = CustomLobbyScenarioDerivedModel.GetScenario()
        local spawns = scenario and scenario.Markers and scenario.Markers.Spawns or nil
        local maxDimension = scenario and scenario.MaxDimension or 0

        -- the recommended cap scales by seated count (same for every seat), so count once up front; we
        -- feed the inputs to the pure rule (CustomLobbyRules reads no models itself)
        local seatedCount = 0
        for slot = 1, MaxSlots do
            if launch.Players[slot]() then
                seatedCount = seatedCount + 1
            end
        end
        local cap = CustomLobbyRules.RecommendedUnitCap(seatedCount, maxDimension)

        -- the binary auto-team split, applied once here (the rule lives in CustomLobbyRules). A seat's
        -- side is keyed on its start spot, falling back to the slot index when empty so empty cards still
        -- place; `resolved` is false for a positional mode whose map/start spots aren't loaded yet.
        local mode = CustomLobbyRules.AutoTeamMode(launch.GameOptions())
        local labels = CustomLobbyRules.SideLabels(mode)
        -- `pvsai` splits by player type (human vs AI), resolved per-player below rather than by spot
        local playerTypeMode = CustomLobbyRules.IsPlayerTypeMode(mode)
        local resolver, resolved
        if playerTypeMode then
            resolver, resolved = nil, true
        else
            resolver, resolved = CustomLobbyRules.BuildSideResolver(mode, scenario)
        end

        local slots = {}
        local totalA, totalB = 0, 0
        -- the seated players with their resolved side / team, for the strength + quality readouts
        local seated = {}
        local manualMode = (launch.GameOptions() or {}).AutoTeams == 'manual'
        local manualTeams = launch.AutoTeams() or {}
        for slot = 1, MaxSlots do
            local player = launch.Players[slot]()
            local spot = (player and player.StartSpot) or slot
            local side
            if playerTypeMode then
                -- humans on side 1 (Players), AIs on side 2 (AI); empty seats stay unsided
                side = player and (player.Human and 1 or 2) or false
            else
                side = (resolved and resolver and resolver(spot)) or false
            end
            local isLocalPeer = player and player.OwnerID == peerId or false
            slots[slot] = BuildSlot(slot, player, closedSlots[slot] and true or false,
                lockedSlots[slot] and true or false, benchmarks, spawns, cap, side, isLocalPeer)
            -- a poor ping to this player (our own link to them; Stories L37 / L132) rides the CPU column
            local ping = player and not isLocalPeer and pings[player.OwnerID]
            if ping and ping >= PoorPing and slots[slot].CpuView then
                slots[slot].CpuView.text = slots[slot].CpuView.text .. " · " .. math.floor(ping) .. " ms"
                slots[slot].CpuView.textColor = PoorPingColor
            end
            -- a seated remote human we don't yet hold a connection to shows "connecting…" in the CPU
            -- column (Story L133) — transient, clears once the mesh links up. AIs and our own seat never.
            if player and player.Human and not isLocalPeer and not connectedSet[tostring(player.OwnerID)] then
                slots[slot].Connecting = true
                if slots[slot].CpuView then
                    slots[slot].CpuView.text = "connecting…"
                    slots[slot].CpuView.textColor = ConnectingColor
                    slots[slot].CpuView.showIndicator = false
                end
            else
                slots[slot].Connecting = false
            end
            -- a peer missing the current map (host-flagged, Story L141) shows "no map" — most important,
            -- so it overrides the ping / connecting text on that seat
            if player and player.BadMap then
                slots[slot].BadMap = true
                if slots[slot].CpuView then
                    slots[slot].CpuView.text = "no map"
                    slots[slot].CpuView.textColor = BadMapColor
                    slots[slot].CpuView.showIndicator = false
                end
            else
                slots[slot].BadMap = false
            end
            slots[slot].SpawnMex = (closedSlots[slot] and spawnMex[slot]) and true or false
            if player then
                -- a binary split names the side; otherwise the player's chosen team decides
                -- (the manual marker mode: the start spot's marked team, as the launch resolves it)
                local team = player.Team
                if manualMode then
                    team = manualTeams[spot] or 1
                end
                table.insert(seated, { Player = player, Side = (labels and side) or false, Team = team })
                if side == 1 then
                    totalA = totalA + (player.PL or 0)
                elseif side == 2 then
                    totalB = totalB + (player.PL or 0)
                end
            end
        end

        -- per-seat face (rows/cards): re-publish only when a rendered field or a seat's side changed
        local signature = Signature(slots)
        if signature ~= self.LoadedSignature then
            self.LoadedSignature = signature
            self.Slots:Set(slots)
        end

        -- aggregate face (team-score strip): re-publish only when the split or a total moved
        local teams = {
            Mode = mode or false,
            Labels = labels or false,
            Resolved = resolved,
            Totals = { math.floor(totalA), math.floor(totalB) },
            -- the binary modes show their two side totals; the others sum each chosen team
            TeamTotals = (not labels) and CustomLobbyRules.ManualTeamTotals(seated) or false,
            Quality = ((not labels) or resolved)
                and CustomLobbyRules.MatchQuality(seated, (launch.GameOptions() or {}).TeamSpawn) or false,
        }
        local teamsSignature = TeamsSignature(teams)
        if teamsSignature ~= self.LoadedTeamsSignature then
            self.LoadedTeamsSignature = teamsSignature
            self.Teams:Set(teams)
        end
    end,

    --- `Destroyable`: frees the Slots/Teams vars + every source subscription (so they stop firing) and
    --- clears the module singleton, so the next access rebuilds and re-registers in the next session's
    --- trash. Idempotent.
    ---@param self UICustomLobbySlotsDerivedModel
    Destroy = function(self)
        if self.Destroyed then
            return
        end
        self.Destroyed = true
        self.Trash:Destroy()       -- frees the Slots/Teams LazyVars + all observer subscriptions
        if Instance == self then
            Instance = nil
        end
    end,
}

--- Allocates a fresh slots-model singleton and registers it in the session trash. (Because `Derive`
--- fires synchronously on creation, the table resolves immediately.)
---@return UICustomLobbySlotsDerivedModel
function SetupSingleton()
    Instance = SlotsModel()
    CustomLobbySession.GetTrash():Add(Instance)
    return Instance
end

--- Returns the slots-model singleton, creating (and registering) it on first access — including after
--- a teardown, so it is reusable across lobby sessions.
---@return UICustomLobbySlotsDerivedModel
function GetSingleton()
    if not Instance then
        SetupSingleton()
    end
    return Instance --[[@as UICustomLobbySlotsDerivedModel]]
end

--#endregion

-------------------------------------------------------------------------------
--#region Accessors

--- The reactive slots var — subscribe to it (via `Derive`) to react when any seat changes.
---@return LazyVar<UICustomLobbySlot[]>
function GetSlotsVar()
    return GetSingleton().Slots
end

--- The current lookup table (indexed 1..MaxSlots).
---@return UICustomLobbySlot[]
function GetSlots()
    return GetSingleton().Slots()
end

--- The resolved entry for a single slot (always present, 1..MaxSlots).
---@param slot number
---@return UICustomLobbySlot
function GetSlot(slot)
    return GetSingleton().Slots()[slot]
end

--- The reactive team aggregate var — subscribe to it (via `Derive`) to react when the side split or a
--- side's rating total changes (the team-score strip's single source).
---@return LazyVar<UICustomLobbyTeams>
function GetTeamsVar()
    return GetSingleton().Teams
end

--- The current binary auto-team aggregate (mode / labels / resolved / per-side totals).
---@return UICustomLobbyTeams
function GetTeams()
    return GetSingleton().Teams()
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

--- Hot-reload hook: destroy the old singleton (severing all its subscriptions) and rebuild via the new
--- module. The table is fully derived from the source models, so there is no state to copy across.
---@param newModule any
function __moduleinfo.OnReload(newModule)
    if Instance then
        Instance:Destroy()
        newModule.SetupSingleton()
    end
end

--- Hot-reload hook: re-imports this module after a couple of frames.
function __moduleinfo.OnDirty()
    ForkThread(
        function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end
    )
end

--#endregion
