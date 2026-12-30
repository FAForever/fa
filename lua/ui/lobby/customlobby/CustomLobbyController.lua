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

-- Lobby logic for the custom lobby, as free functions (the autolobby pattern). The
-- engine instantiates the thin CustomLobbyInstance and forwards its callbacks here,
-- passing itself as `instance`. The host is authoritative; state goes to the three
-- models via their write helpers:
--   * CustomLobbyLaunchModel   — shared, launched (players, scenario, options, mods).
--   * CustomLobbySessionModel  — shared, lobby-room only (slot count, closed slots).
--   * CustomLobbyLocalModel    — per-peer, never synced (identity, CPU benchmarks).
--
-- Barebones host-authority flow:
--   host    : OnHosting -> seats itself in slot 1
--   client  : OnConnectionToHostEstablished -> SendData(host, AddPlayer)
--   host    : ProcessAddPlayer -> seats the peer -> broadcasts players + launch + session
--   everyone: Process* -> applies the snapshot -> components react
--   ready   : RequestSetReady (intent) -> host applies + broadcasts SetPlayers
--
-- See /lua/ui/lobby/TARGET_ARCHITECTURE.md § 5.

local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyCpuTest = import("/lua/ui/lobby/customlobby/customlobbycputest.lua")
local CustomLobbySession = import("/lua/ui/lobby/customlobby/customlobbysession.lua")
local CustomLobbyQuestion = import("/lua/ui/lobby/customlobby/customlobbyquestion.lua")
local CustomLobbyPresets = import("/lua/ui/lobby/customlobby/customlobbypresets.lua")
local CustomLobbyRules = import("/lua/ui/lobby/customlobby/customlobbyrules.lua")
local CustomLobbyChatModel = import("/lua/ui/lobby/customlobby/social/customlobbychatmodel.lua")

--- The live lobby object, set by the first engine callback. UI-triggered intents
--- (RequestSetReady, …) reach the network through it without threading it everywhere.
---@type UICustomLobbyInstance | false
local LobbyInstance = false

--- The map this peer last told the host it was missing (lowercased), so that it reports a map only once. Reset when it
--- has the current map and when it joins a lobby.
---@type string | false
local ReportedMissingMapFile = false

-- delay between the close-assert and the open broadcast in RequestReopenClosedSlots
local ReopenClosedSlotsDelay = 0.5

-------------------------------------------------------------------------------
--#region Helpers

--- First empty, open player slot within the active slot count, or nil. A closed seat is skipped (as
--- the legacy lobby's FindEmptySlot did) — a joiner was seated in one before.
---@return number | nil
local function FindFreeSlot()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local session = CustomLobbySessionModel.GetSingleton()
    local closed = session.ClosedSlots() or {}
    for slot = 1, session.SlotCount() do
        if not launch.Players[slot]() and not closed[slot] then
            return slot
        end
    end
    return nil
end

--- The slot a peer occupies, or nil.
---@param ownerId UILobbyPeerId
---@return number | nil
local function FindSlotForOwner(ownerId)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player and player.OwnerID == ownerId then
            return slot
        end
    end
    return nil
end

--- The player occupying `slot` within the player array, or nil. Tolerant of the
--- arbitrary slot values a chat command might pass.
---@param slot any
---@return UICustomLobbyPlayer | nil
local function PlayerInSlot(slot)
    if type(slot) ~= 'number' or slot < 1 or slot > CustomLobbyLaunchModel.MaxSlots then
        return nil
    end
    return CustomLobbyLaunchModel.GetSingleton().Players[slot]() or nil
end

--- The display name of the peer that owns `ownerId` — its seated player's `PlayerName`, else its
--- observer entry's, else the raw peer id. The host uses this to stamp chat lines authoritatively
--- (clients don't get to spoof a name); the chat send pipeline uses it for the optimistic echo.
---@param ownerId UILobbyPeerId
---@return string
function FindNameForOwner(ownerId)
    local slot = FindSlotForOwner(ownerId)
    local player = slot and PlayerInSlot(slot)
    if player then
        return player.PlayerName
    end
    for _, observer in CustomLobbyLaunchModel.GetSingleton().Observers() do
        if observer.OwnerID == ownerId then
            return observer.PlayerName
        end
    end
    return tostring(ownerId)
end

--- Whether a peer has a seat or watches.
---@param ownerId UILobbyPeerId
---@return boolean
local function IsInLobby(ownerId)
    if FindSlotForOwner(ownerId) then
        return true
    end
    for _, observer in CustomLobbyLaunchModel.GetSingleton().Observers() do
        if observer.OwnerID == ownerId then
            return true
        end
    end
    return false
end

--- The OwnerID of the human peer named `name` (case-insensitive) — a seated human or an observer, never
--- an AI (an AI has no peer to receive a whisper). The inverse of `FindNameForOwner`, used to resolve a
--- whisper target from a nickname. Returns nil when no such player is in the lobby.
---@param name string
---@return UILobbyPeerId | nil
function FindOwnerForName(name)
    if type(name) ~= 'string' or name == '' then
        return nil
    end
    local wanted = string.lower(name)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player and player.Human and player.PlayerName and string.lower(player.PlayerName) == wanted then
            return player.OwnerID
        end
    end
    for _, observer in launch.Observers() do
        if observer.PlayerName and string.lower(observer.PlayerName) == wanted then
            return observer.OwnerID
        end
    end
    return nil
end

--- Whether `ownerId` belongs to an observer (used to grey observer chat lines). An observer is a peer in
--- the observer list, not seated.
---@param ownerId UILobbyPeerId
---@return boolean
function IsObserverOwner(ownerId)
    for _, observer in CustomLobbyLaunchModel.GetSingleton().Observers() do
        if observer.OwnerID == ownerId then
            return true
        end
    end
    return false
end

--- A set (`key -> true`) from a list of keys, so an order-independent `table.equal` can compare two
--- key lists (the restrictions list is order-independent, like the mods/options keyed tables already are).
---@param keys string[]
---@return table<string, boolean>
local function KeySet(keys)
    local set = {}
    for _, key in keys do
        set[key] = true
    end
    return set
end
---@return table
local function GatherPlayers()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local players = {}
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        players[slot] = launch.Players[slot]() or false
    end
    return players
end

--- Host broadcasts the player + observer snapshot (part of the launch state) to everyone.
---@param instance UICustomLobbyInstance
local function BroadcastPlayers(instance)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    instance:BroadcastData({
        Type = 'SetPlayers',
        Players = GatherPlayers(),
        Observers = launch.Observers(),
    })
    -- every player change passes through here, so the server hears about vacated slots here too
    SyncSlotsToServer(instance)
end

--- Host clears every "missing map" flag (Story L141), so a peer can re-report against a new map.
--- Does not broadcast — the caller's `BroadcastPlayers` carries the cleared flags. Returns whether
--- anything changed.
---@return boolean
local function ClearBadMapFlags()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local changed = false
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player and player.BadMap then
            CustomLobbyLaunchModel.SetPlayerField(launch, slot, 'BadMap', nil)
            changed = true
        end
    end
    local observers = launch.Observers()
    local copy, obsChanged = table.copy(observers), false
    for i = 1, table.getn(copy) do
        if copy[i].BadMap then
            copy[i] = table.copy(copy[i])
            copy[i].BadMap = nil
            obsChanged = true
        end
    end
    if obsChanged then
        launch.Observers:Set(copy)
        changed = true
    end
    return changed
end

--- Whether `slot` is a real, currently-open seat (in range, empty, not closed).
---@param slot any
---@return boolean
local function IsOpenSlot(slot)
    local session = CustomLobbySessionModel.GetSingleton()
    if not CustomLobbyRules.IsWholeNumber(slot) or slot < 1 or slot > session.SlotCount() then
        return false
    end
    return not CustomLobbyLaunchModel.GetSingleton().Players[slot]() and not session.ClosedSlots()[slot]
end

--- Host-side: drops any auto-balance lock pinning `slot`. A lock belongs to the player seated there,
--- so it must not outlive them and pin whoever takes the seat next (see CustomLobbyBalancer). Does
--- NOT broadcast — returns whether a lock was actually cleared so the caller can fold a session-state
--- snapshot into its existing broadcast only when something changed.
---@param slot number
---@return boolean # true if a lock was cleared
local function ClearSlotLock(slot)
    local session = CustomLobbySessionModel.GetSingleton()
    if not session.LockedSlots()[slot] then
        return false
    end
    CustomLobbySessionModel.SetLocked(session, slot, false)
    return true
end

--- Host-side: moves the player owned by `ownerId` into an open `slot` (or seats it from
--- the observer list), forcing it unready and keeping StartSpot mirrored to the seat.
--- Broadcasts the new snapshot. A no-op if the move isn't valid — the host is the gate.
---@param instance UICustomLobbyInstance
---@param ownerId UILobbyPeerId
---@param slot number
local function TakeSlot(instance, ownerId, slot)
    if not IsOpenSlot(slot) then
        return
    end

    local launch = CustomLobbyLaunchModel.GetSingleton()
    local from = FindSlotForOwner(ownerId)
    local player
    if from then
        if from == slot then
            return
        end
        -- a ready player may move too and has to ready up again: a click on the own row readies, so a
        -- refusal here looks as if seats can't be changed at all
        player = table.copy(launch.Players[from]())
        CustomLobbyLaunchModel.ClearPlayer(launch, from)
        -- the player relocated; the seat it left must not stay locked (the lock was theirs)
        if ClearSlotLock(from) then
            BroadcastSessionState(instance)
        end
    else
        -- not in a slot: an observer joining a slot (the reverse of Move to observers)
        local observer = CustomLobbyLaunchModel.RemoveObserver(launch, ownerId)
        if not observer then
            return
        end
        player = table.copy(observer)
    end

    player.StartSpot = slot
    player.Ready = false                       -- (re)seating resets readiness
    CustomLobbyLaunchModel.SetPlayer(launch, slot, player)
    BroadcastPlayers(instance)
end

--- Host-side: swaps the contents of two slots (players and/or empties), forcing any
--- moved player unready and keeping StartSpot mirrored to the seat. Broadcasts.
---@param instance UICustomLobbyInstance
---@param slotA number
---@param slotB number
local function SwapSlots(instance, slotA, slotB)
    local count = CustomLobbySessionModel.GetSingleton().SlotCount()
    if type(slotA) ~= 'number' or type(slotB) ~= 'number' then
        return
    end
    if slotA == slotB or slotA < 1 or slotA > count or slotB < 1 or slotB > count then
        return
    end

    local launch = CustomLobbyLaunchModel.GetSingleton()
    local a = launch.Players[slotA]()
    local b = launch.Players[slotB]()
    if a then
        a = table.copy(a)
        a.StartSpot = slotB
        a.Ready = not a.Human                -- a moved human must ready up again; an AI stays ready
    end
    if b then
        b = table.copy(b)
        b.StartSpot = slotA
        b.Ready = not b.Human
    end

    -- a seat that ends up empty must shed its lock (the lock belonged to the player who left it),
    -- so a later occupant isn't silently pinned
    local lockChanged = false
    if b then
        CustomLobbyLaunchModel.SetPlayer(launch, slotA, b)
    else
        CustomLobbyLaunchModel.ClearPlayer(launch, slotA)
        lockChanged = ClearSlotLock(slotA) or lockChanged
    end
    if a then
        CustomLobbyLaunchModel.SetPlayer(launch, slotB, a)
    else
        CustomLobbyLaunchModel.ClearPlayer(launch, slotB)
        lockChanged = ClearSlotLock(slotB) or lockChanged
    end
    BroadcastPlayers(instance)
    if lockChanged then
        BroadcastSessionState(instance)
    end

    -- announce the swap/move (the host performs every swap, whether it started the drag or a client did)
    local aName = a and a.PlayerName
    local bName = b and b.PlayerName
    if aName and bName then
        BroadcastSystemNotice(instance, aName .. " and " .. bName .. " swapped seats.")
    elseif aName then
        BroadcastSystemNotice(instance, aName .. " moved to seat " .. slotB .. ".")
    elseif bName then
        BroadcastSystemNotice(instance, bName .. " moved to seat " .. slotA .. ".")
    end
end

--- Whether `color` is one of the game's player colours.
---@param color any
---@return boolean
local function IsPlayerColor(color)
    return CustomLobbyRules.IsColor(color, table.getn(import("/lua/gamecolors.lua").GameColors.PlayerColors))
end

--- Whether `color` (a PlayerColor index) is already used by a seated player other than `exceptSlot`.
--- Colours are scarce — two players can't share one — so a colour change is rejected if taken.
---@param color number
---@param exceptSlot number
---@return boolean
local function IsColorTaken(color, exceptSlot)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        if slot ~= exceptSlot then
            local player = launch.Players[slot]()
            if player and player.PlayerColor == color then
                return true
            end
        end
    end
    return false
end

--- Keeps only the faction indices in `requested` that the map also allows (`allowed`, both lists of
--- real-faction indices). An empty result falls back to the whole allowed set, so a seat is never
--- left faction-less — matching the "empty = random among the allowed set" convention.
---@param requested number[] | nil
---@param allowed number[]
---@return number[]
local function IntersectFactions(requested, allowed)
    local allow = {}
    for _, index in allowed do
        allow[index] = true
    end
    local out = {}
    if requested then
        for _, index in requested do
            if allow[index] then
                table.insert(out, index)
            end
        end
    end
    if table.empty(out) then
        return allowed
    end
    return out
end

--- The real-faction indices the current map allows at a seat's start spot, or nil for no restriction.
--- Reads the (cached) derived scenario, so the common unrestricted map costs nothing.
---@param spot number | nil
---@return number[] | nil
local function AllowedFactionsForSpot(spot)
    local scenario = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua").GetScenario()
    return CustomLobbyRules.AllowedFactions(scenario and scenario.Info, spot)
end

--- Host-side: applies a faction multi-select to the player in `slot` (normalised) and re-broadcasts.
--- `Factions` is the source of truth; `Faction` is kept as its representative. A no-op on an empty
--- slot. The request is clamped to what the map allows at that seat's start spot (per-map faction
--- availability, Story C-faction) — a client can't smuggle a disallowed faction past the host.
---@param instance UICustomLobbyInstance
---@param slot number | nil
---@param factions number[]
local function ApplyFactions(instance, slot, factions)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local current = slot and launch.Players[slot]()
    if not current then
        return
    end
    local allowed = AllowedFactionsForSpot(current.StartSpot or slot)
    local requested = allowed and IntersectFactions(factions, allowed) or factions
    local normalized = CustomLobbyLaunchModel.NormalizeFactions(requested)
    CustomLobbyLaunchModel.SetPlayerFields(launch, slot, {
        Factions = normalized,
        Faction = CustomLobbyLaunchModel.RepresentativeFaction(normalized),
    })
    BroadcastPlayers(instance)
end

--- Host-side: applies a colour to the player in `slot` (both PlayerColor + ArmyColor) and re-broadcasts.
--- Rejected (logged) if the colour doesn't exist or another seated player has it, or the slot is empty.
---@param instance UICustomLobbyInstance
---@param slot number | nil
---@param color number
local function ApplyColor(instance, slot, color)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    if not (slot and launch.Players[slot]()) then
        return
    end
    if not IsPlayerColor(color) or IsColorTaken(color, slot) then
        WARN("CustomLobby: colour " .. tostring(color) .. " is already taken or doesn't exist; ignoring")
        -- re-broadcast the authoritative players so a client that applied this colour optimistically
        -- reverts to its real one — the rejection otherwise sends nothing back to reconcile it
        BroadcastPlayers(instance)
        return
    end
    CustomLobbyLaunchModel.SetPlayerFields(launch, slot, { PlayerColor = color, ArmyColor = color })
    BroadcastPlayers(instance)
end

--- Host-side: applies a team to the player in `slot` (backend numbering: 1 = no team, 2..9 = teams
--- 1..8) and re-broadcasts. A no-op on an empty slot. (Binary AutoTeams modes still override the team
--- from the start position at launch — see `BuildGameConfiguration`.)
---@param instance UICustomLobbyInstance
---@param slot number | nil
---@param team number
local function ApplyTeam(instance, slot, team)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    if not (slot and launch.Players[slot]()) then
        return
    end
    if not CustomLobbyRules.IsTeam(team) then
        WARN("CustomLobby: team " .. tostring(team) .. " doesn't exist; ignoring")
        BroadcastPlayers(instance)      -- reverts what the client applied optimistically
        return
    end
    CustomLobbyLaunchModel.SetPlayerField(launch, slot, 'Team', team)
    BroadcastPlayers(instance)
end

--- Client-side optimistic apply: write the local peer's own seat right away so an own-slot change
--- (faction / colour / team / ready) shows at once, before the host confirms — Story F (responsive
--- but consistent). The host's authoritative `SetPlayers` snapshot reconciles it afterwards, reverting
--- when the host rejected or altered the request (e.g. a taken colour, a map-disallowed faction). A
--- no-op when the local peer isn't seated. The host never uses this — it is authoritative already.
---@param fields table
local function ApplyOwnSlotOptimistically(fields)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local slot = FindSlotForOwner(CustomLobbyLocalModel.GetSingleton().LocalPeerId())
    if slot then
        CustomLobbyLaunchModel.SetPlayerFields(launch, slot, fields)
    end
end

--- Reads a numeric command-line argument (e.g. `/mean 1500`), falling back to the default
--- when it is absent or unparseable.
---@param key string
---@param default number
---@return number
local function GetCommandLineNumber(key, default)
    local arg = GetCommandLineArg(key, 1)
    if arg and arg[1] then
        return tonumber(arg[1]) or default
    end
    return default
end

--- Reads a string command-line argument (e.g. `/clan Yps`), falling back to the default when
--- it is absent.
---@param key string
---@param default string
---@return string
local function GetCommandLineString(key, default)
    local arg = GetCommandLineArg(key, 1)
    if arg and arg[1] then
        return tostring(arg[1])
    end
    return default
end

--- Reads the faction from the flag args (`/uef` `/aeon` `/cybran` `/seraphim`), falling back to
--- the default when none is present. Mirrors the autolobby's CreateLocalPlayer.
---@param default number
---@return number
local function GetCommandLineFaction(default)
    for index, faction in import("/lua/factions.lua").Factions do
        if HasCommandLineArg("/" .. faction.Key) then
            return index
        end
    end
    return default
end

--- The faction choice the local player made last time (the multi-select list), or nil. Falls back
--- to the legacy lobby's single `LastFaction` (the Random sentinel reads as "all factions").
---@return number[] | nil
function LastFactions()
    local Prefs = import("/lua/user/prefs.lua")
    local factions = Prefs.GetFromCurrentProfile('CustomLobbyLastFactions')
    if type(factions) == 'table' and not table.empty(factions) then
        return factions
    end
    local legacy = Prefs.GetFromCurrentProfile('LastFaction')
    if type(legacy) == 'number' and legacy >= 1 and legacy <= CustomLobbyLaunchModel.RealFactionCount then
        return { legacy }
    end
    return nil
end

--- The colour the local player used last time, or nil (the legacy lobby's `LastColorFAF`, sanitised
--- against the palette in case a patch shrank it).
---@return number | nil
function LastColor()
    local color = import("/lua/user/prefs.lua").GetFromCurrentProfile('LastColorFAF')
    local count = table.getn(import("/lua/gamecolors.lua").GameColors.PlayerColors)
    if type(color) == 'number' and color >= 1 and color <= count then
        return color
    end
    return nil
end

--- Remembers the local player's faction choice for the next lobby (also as the legacy single
--- `LastFaction`, which the loading screen and other screens read).
---@param factions number[]
local function RememberFactions(factions)
    local Prefs = import("/lua/user/prefs.lua")
    local normalized = CustomLobbyLaunchModel.NormalizeFactions(factions)
    Prefs.SetToCurrentProfile('CustomLobbyLastFactions', normalized)
    Prefs.SetToCurrentProfile('LastFaction', CustomLobbyLaunchModel.RepresentativeFaction(normalized))
end

--- Remembers the local player's colour for the next lobby.
---@param color number
local function RememberColor(color)
    if type(color) == 'number' then
        import("/lua/user/prefs.lua").SetToCurrentProfile('LastColorFAF', color)
    end
end

--- Builds the local player's options from the profile / engine name.
---@param instance UICustomLobbyInstance
---@return UICustomLobbyPlayer
function CreateLocalPlayer(instance)
    local name = instance:GetLocalPlayerName() or import("/lua/user/prefs.lua").GetFromCurrentProfile('Name') or "Player"
    local player = import("/lua/ui/lobby/lobbycomm.lua").GetDefaultPlayerOptions(name)

    -- player info from the command line: the FAF client passes the player's real values, and the
    -- dev launch script (scripts/LaunchCustomLobby.ps1) seeds random ones. Mirrors the autolobby's
    -- CreateLocalPlayer and the legacy lobby's GetLocalPlayerData. The host preserves all of these
    -- when it seats a joining peer (it only reassigns StartSpot / colors) — see ProcessAddPlayer.

    -- rating + game count
    player.MEAN = GetCommandLineNumber("/mean", 1500)
    player.DEV = GetCommandLineNumber("/deviation", 500)
    player.NG = GetCommandLineNumber("/numgames", 0)
    player.PL = math.floor(player.MEAN - 3 * player.DEV)

    -- faction + team. The faction multi-select (`Factions`) is the source of truth: seed it from the
    -- single command-line / default faction — a concrete faction is a one-element set, the Random
    -- sentinel becomes "all factions" — and keep `Faction` as its representative.
    -- A faction on the command line wins; otherwise the player's last choice (see RememberFactions).
    local commandLineFaction = GetCommandLineFaction(nil)
    if commandLineFaction then
        player.Factions = { commandLineFaction }
    else
        player.Factions = CustomLobbyLaunchModel.NormalizeFactions(LastFactions())
    end
    player.Faction = CustomLobbyLaunchModel.RepresentativeFaction(player.Factions)

    -- the colour the player asks for (the host seats them in it when it is free)
    player.PlayerColor = LastColor()
    player.ArmyColor = player.PlayerColor
    player.Team = GetCommandLineNumber("/team", player.Team)

    -- identity + league standing
    player.PlayerClan = GetCommandLineString("/clan", player.PlayerClan or "")
    player.Country = GetCommandLineString("/country", player.Country or "")
    player.DIV = GetCommandLineString("/division", player.DIV or "")
    player.SUBDIV = GetCommandLineString("/subdivision", player.SUBDIV or "")

    -- the file name of the FAF avatar; everyone looks it up in their own cache (CustomLobbyAvatars)
    local avatar = GetCommandLineString("/avatar", "")
    if avatar ~= "" then
        player.Avatar = avatar
    end

    -- the party in the FAF client, the same number for all of its members; the balancer keeps them together
    player.Party = GetCommandLineNumber("/party", 0)

    -- the game build, so the host can turn away a peer whose build would desync (Story 138)
    player.Version, player.GameType, player.Commit = import("/lua/version.lua").GetVersionData()

    return player
end

--- The display names of mod uids, comma-separated; a uid we don't have installed shows as itself.
---@param uids string[]
---@return string
local function ModNames(uids)
    local all = import("/lua/mods.lua").AllMods()
    local names = {}
    for _, uid in uids do
        table.insert(names, (all[uid] and all[uid].name) or uid)
    end
    return table.concat(names, ", ")
end

--- The active sim mods a peer reported it lacks, sorted; nil when the peer never reported its mods
--- (it can't be judged, so it isn't turned away).
---@param peerId UILobbyPeerId
---@param gameMods? table<string, true>     # defaults to the launch model's active set
---@return string[] | nil
function MissingModsFor(peerId, gameMods)
    local installed = CustomLobbyLocalModel.GetSingleton().PeerMods()[peerId]
    if not installed then
        return nil
    end
    local missing = {}
    for uid, _ in gameMods or CustomLobbyLaunchModel.GetSingleton().GameMods() or {} do
        if not installed[uid] then
            table.insert(missing, uid)
        end
    end
    table.sort(missing)
    return missing
end

--- Host-side: the given sim-mod set without the mods some connected peer hasn't installed (the
--- legacy lobby dropped them the same way), telling the lobby which and who lacks them. Every path
--- that sets the active mods (the mod dialog, a preset) goes through this.
---@param instance UICustomLobbyInstance
---@param gameMods table<string, true> | nil
---@return table<string, true>
function FilterModsToPeers(instance, gameMods)
    local kept = table.copy(gameMods or {})
    local dropped = {}
    for peerId, _ in CustomLobbyLocalModel.GetSingleton().PeerMods() do
        local missing = MissingModsFor(peerId, kept) or {}
        if table.getn(missing) > 0 then
            for _, uid in missing do
                kept[uid] = nil
            end
            table.insert(dropped, ModNames(missing) .. " (" .. FindNameForOwner(peerId) .. " lacks it)")
        end
    end
    if table.getn(dropped) > 0 then
        BroadcastSystemNotice(instance, "Not enabled: " .. table.concat(dropped, "; ") .. ".")
    end
    return kept
end

--- Ejects a peer the host turns away at the door (before it is seated) and tells the lobby why.
--- The peer may already be gone again; the engine raises on an unknown peer, so that is caught.
---@param instance UICustomLobbyInstance
---@param peerId UILobbyPeerId
---@param name string
---@param reason string     # sent as the ejection reason (the peer's dialog shows it)
---@param notice string     # the lobby's chat line
local function TurnAwayPeer(instance, peerId, name, reason, notice)
    WARN("CustomLobby: rejecting " .. tostring(name) .. " — " .. reason)
    local ejected, ejectError = pcall(instance.EjectPeer, instance, peerId, reason)
    if not ejected then
        WARN("CustomLobby: could not eject " .. tostring(peerId) .. " — " .. tostring(ejectError))
    end
    BroadcastSystemNotice(instance, notice)
end

--- Why a joining peer's game build differs from ours, or nil when it matches. Compares release,
--- game type and commit, as the legacy lobby's AddPlayer accept did; a peer that sends none (an old
--- lobby) counts as a mismatch, since its build is unknown.
---@param player table     # the joining peer's PlayerOptions
---@return string | nil
function VersionMismatchReason(player)
    local version, gameType, commit = import("/lua/version.lua").GetVersionData()
    local theirVersion, theirType, theirCommit =
        tostring(player.Version), tostring(player.GameType), tostring(player.Commit)
    if version == theirVersion and gameType == theirType and commit == theirCommit then
        return nil
    end
    return string.format("game version mismatch: host has %s %s (@%s), %s has %s %s (@%s)",
        version, gameType, string.sub(commit, 1, 8),
        tostring(player.PlayerName), theirVersion, theirType, string.sub(theirCommit, 1, 8))
end

--- The first player colour no seated player uses, preferring `preferred` when it is free. Falls back
--- to `preferred` (or 1) when every colour is taken — more seats than colours can't happen with the
--- stock palette, but a mod could shrink it.
---@param preferred number | nil
---@param exceptSlot number          # the seat being (re)coloured; its own colour doesn't count as taken
---@return number
local function FindFreeColor(preferred, exceptSlot)
    if preferred and not IsColorTaken(preferred, exceptSlot) then
        return preferred
    end
    local count = table.getn(import("/lua/gamecolors.lua").GameColors.PlayerColors)
    for color = 1, count do
        if not IsColorTaken(color, exceptSlot) then
            return color
        end
    end
    return preferred or 1
end

--#endregion

-------------------------------------------------------------------------------
--#region AI players
--
-- A seated AI is a `UICustomLobbyPlayer` with `Human = false` and its personality key in
-- `AIPersonality`. Inside the lobby every AI gets its own synthetic `OwnerID` ("AI_1", "AI_2", …):
-- several lookups key players by owner (the slot of a peer, "is this my seat", the auto-balance
-- arrangement and locks, the CPU benchmarks), and the legacy convention of giving every AI the host's
-- peer id would make all of them collide with the host there. The engine wants the host's id on an AI,
-- so `BuildGameConfiguration` swaps it in at launch. Only the host creates AIs, so a host-local counter
-- is enough to keep the ids unique.

--- the next AI owner id suffix (host-local; ids only need to be unique within this lobby)
local NextAIOwnerNumber = 1

--- A fresh synthetic owner id for an AI, unique among the seated players and observers.
---@return UILobbyPeerId
local function NewAIOwnerId()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local used = {}
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player then
            used[player.OwnerID] = true
        end
    end
    for _, observer in launch.Observers() do
        used[observer.OwnerID] = true
    end

    local id
    repeat
        id = "AI_" .. NextAIOwnerNumber
        NextAIOwnerNumber = NextAIOwnerNumber + 1
    until not used[id]
    return id
end

--- The largest dimension of the selected map in ogrids, or 0 when no map is resolved yet.
---@return number
local function SelectedMapMaxDimension()
    local scenario = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua").GetScenario()
    return (scenario and scenario.MaxDimension) or 0
end

--- The rating fields of an AI with personality `key` under the game options and the selected map. An
--- AI has no uncertainty, so its deviation is 0 and its displayed rating equals its mean.
---
--- `gameOptions` defaults to the lobby's current values with the lobby defaults seeded under them: the
--- launch model only holds what the host has set, and an unset AI option (omni vision is on by
--- default) must rate the same in the lobby as it will at launch.
---@param key string
---@param gameOptions? table
---@return { PL: number, MEAN: number, DEV: number }
local function AIRatingFields(key, gameOptions)
    local CustomLobbyAITypes = import("/lua/ui/lobby/customlobby/customlobbyaitypes.lua")
    if not gameOptions then
        local OptionUtil = import("/lua/ui/optionutil.lua")
        gameOptions = OptionUtil.SeedDefaults(OptionUtil.GetLobbyOptions(), CustomLobbyLaunchModel.GetSingleton().GameOptions())
    end
    local aiType = CustomLobbyAITypes.FindAIType(key)
    local rating = CustomLobbyRules.ComputeAIRating(gameOptions, aiType and aiType.Properties, SelectedMapMaxDimension())
    return { PL = rating, MEAN = rating, DEV = 0 }
end

--- Builds the player record for an AI of `aiType` seated at `slot`: random faction, the seat's own
--- colour when free (else the first free one), no team, ready (an AI never holds up a launch).
---@param aiType UICustomLobbyAIType
---@param slot number
---@return UICustomLobbyPlayer
local function BuildAIPlayer(aiType, slot)
    local factions = CustomLobbyLaunchModel.NormalizeFactions(nil)   -- all factions = random
    local color = FindFreeColor(slot, slot)
    local rating = AIRatingFields(aiType.Key)

    -- start from the engine's default player options (as a human's record does), then make it an AI
    local player = import("/lua/ui/lobby/lobbycomm.lua").GetDefaultPlayerOptions(aiType.Name)
    player.OwnerID = NewAIOwnerId()
    player.Human = false
    player.AIPersonality = aiType.Key
    player.Factions = factions
    player.Faction = CustomLobbyLaunchModel.RepresentativeFaction(factions)
    player.PlayerColor = color
    player.ArmyColor = color
    player.Team = 1
    player.StartSpot = slot
    player.Ready = true
    player.PL = rating.PL
    player.MEAN = rating.MEAN
    player.DEV = rating.DEV
    player.NG = 0
    return player
end

--- Host-side: recomputes every seated AI's rating from the current game options and map (the cheat /
--- build multipliers, omni vision and map size all move it). Writes only the seats whose rating
--- changed and does NOT broadcast — returns whether anything changed, so the caller can fold it into
--- its own player broadcast. The legacy lobby did the same on every game-settings update.
---@return boolean
local function RefreshAIRatings()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local changed = false
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player and not player.Human then
            local rating = AIRatingFields(player.AIPersonality)
            if rating.PL ~= player.PL or rating.MEAN ~= player.MEAN or rating.DEV ~= player.DEV then
                CustomLobbyLaunchModel.SetPlayerFields(launch, slot, rating)
                changed = true
            end
        end
    end
    return changed
end

--- Host-side: recomputes the AI ratings and broadcasts the players when one changed. Call after a
--- change to the game options or the map.
---@param instance UICustomLobbyInstance
local function RefreshAIRatingsAndBroadcast(instance)
    if RefreshAIRatings() then
        BroadcastPlayers(instance)
    end
end

--- Gives every AI in `playerOptions` (the launch payload, keyed by slot) a name from its faction's
--- name pool, keeping the personality in brackets — "Thel-Uuthow (AI: Adaptive)" — the way the legacy
--- lobby's `AssignAINames` did. Names are unique within a faction; when a pool runs dry (or a custom
--- faction has none) the AI keeps its personality name. Run after the factions are resolved.
---@param playerOptions table<number, UICustomLobbyPlayer>
local function AssignAINames(playerOptions)
    local aiNames = import("/lua/ui/lobby/ainames.lua").ainames
    local factions = import("/lua/factions.lua").Factions
    local taken = {}

    -- in slot order, so the same seating names the same way
    local slots = {}
    for slot, _ in playerOptions do
        table.insert(slots, slot)
    end
    table.sort(slots)

    for _, slot in slots do
        local player = playerOptions[slot]
        if not player.Human then
            local faction = factions[player.Faction]
            local pool = faction and aiNames[faction.Key]
            if pool then
                taken[faction.Key] = taken[faction.Key] or {}
                local free = {}
                for index, name in pool do
                    if not taken[faction.Key][index] then
                        table.insert(free, index)
                    end
                end
                if not table.empty(free) then
                    local index = free[Random(1, table.getn(free))]
                    taken[faction.Key][index] = true
                    player.PlayerName = pool[index] .. " (" .. player.PlayerName .. ")"
                end
            end
        end
    end
end

--#endregion

-------------------------------------------------------------------------------
--#region Connection events

--- The setup the FAF client wants this game to start with, until we host it.
---@type { Setup: UICustomLobbySetupSnapshot, Name: string } | false
StartingSetup = false

--- The name the engine hosts every game under that the FAF client starts; the real one it doesn't know.
local EngineGameName = 'GPGNetGame'

--- Called when we become the host.
---@param instance UICustomLobbyInstance
function OnHosting(instance)
    LOG("OnHosting")
    LobbyInstance = instance
    ResetServerSync()

    local localModel = CustomLobbyLocalModel.GetSingleton()
    local id = instance:GetLocalPlayerID()
    localModel.LocalPeerId:Set(id)
    localModel.HostID:Set(id)
    localModel.IsHost:Set(true)

    local launch = CustomLobbyLaunchModel.GetSingleton()
    local player = CreateLocalPlayer(instance)
    player.OwnerID = id
    player.StartSpot = 1
    player.PlayerColor = player.PlayerColor or 1
    player.ArmyColor = player.PlayerColor
    CustomLobbyLaunchModel.SetPlayer(launch, 1, player)

    -- the name the game was hosted with, shown to everyone until the host renames it. The server already
    -- has it, so it is not sent back (see SyncTitleToServer). Under the FAF client the engine makes one up.
    local hostedTitle = instance.GameName ~= EngineGameName and CleanTitle(instance.GameName)
    if hostedTitle then
        instance.HostedTitle = hostedTitle
        CustomLobbySessionModel.SetTitle(CustomLobbySessionModel.GetSingleton(), hostedTitle)
    end

    -- the lobby room has as many seats as the map has start spots (the map came with HostGame)
    SizeSlotsToScenario(instance)

    -- the starting map's own options as they were at its last launch (Story 186)
    RestoreMapOptions(CustomLobbyLaunchModel.GetSingleton().ScenarioFile())

    -- every option has a value from here on, so the server hears of all of them: it keeps a game's options
    -- to host the same game again
    ReconcileOptions()

    instance:SendLaunchStatusToServer('Hosting')
    -- tell the server the map, options and mods the lobby starts with
    SyncLaunchInfoToServer(instance)
    SyncSlotsToServer(instance)

    instance.Trash:Add(ForkThread(ShareCpuBenchmarkThread, instance))
    instance.Trash:Add(ForkThread(PeerKeepAliveThread, instance))
    instance.Trash:Add(ForkThread(PingThread, instance))
    instance.Trash:Add(ForkThread(ConnectionThread, instance))

    -- the host picks the map, so have the list ready by the time they open it
    import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua").Prepare()

    -- the FAF client passes /rehost when the player rehosts their last game (legacy argv.isRehost)
    if HasCommandLineArg("/rehost") then
        RequestRehost()
    end

    -- the preset picked in the client may have come before we were the host
    if StartingSetup then
        local starting = StartingSetup
        StartingSetup = false
        RequestStartingSetup(starting.Setup, starting.Name)
    end
end

--- Called when our connection to the host succeeds.
---@param instance UICustomLobbyInstance
---@param localId UILobbyPeerId
---@param localName string
---@param hostId UILobbyPeerId
function OnConnectionToHostEstablished(instance, localId, localName, hostId)
    LobbyInstance = instance
    ReportedMissingMapFile = false      -- this host has heard nothing from us yet

    local localModel = CustomLobbyLocalModel.GetSingleton()
    localModel.LocalPeerId:Set(localId)
    localModel.HostID:Set(hostId)
    localModel.IsHost:Set(false)

    local player = CreateLocalPlayer(instance)
    player.OwnerID = localId
    player.PlayerName = localName or player.PlayerName

    -- the installed sim mods first, so the host can check them when it seats us (legacy order)
    instance:SendData(hostId, { Type = 'SetAvailableMods', Mods = import("/lua/mods.lua").GetLocallyAvailableMods() })
    -- AsObserver: the player picked "Observe" rather than "Join" in the game browser (lobby.lua JoinGame)
    instance:SendData(hostId, { Type = 'AddPlayer', PlayerOptions = player, AsObserver = instance.JoinAsObserver and true or nil })

    instance.Trash:Add(ForkThread(ShareCpuBenchmarkThread, instance))
    instance.Trash:Add(ForkThread(HostKeepAliveThread, instance, hostId))
    instance.Trash:Add(ForkThread(PingThread, instance))
    instance.Trash:Add(ForkThread(ConnectionThread, instance))
end

--- Readable texts for the engine's / our ejection reason keys; anything else is shown as sent.
local EjectionReasons = {
    KickedByHost = "<LOC customlobby_0129>The host removed you from the lobby.",
    TimedOutToHost = "<LOC customlobby_0131>The host stopped hearing from you.",
}

--- The prefix of a kick reason that carries the host's message (`KickedByHost|<message>`).
local KickPrefix = "KickedByHost|"

--- The ejection reason for a kick: plain `KickedByHost`, or with the host's message after a `|`.
---@param message? string
---@return string
function KickReason(message)
    local trimmed = message and string.gsub(message, "^%s*(.-)%s*$", "%1") or ""
    if trimmed == "" then
        return "KickedByHost"
    end
    return KickPrefix .. trimmed
end

--- The readable text of an ejection reason, and the message of a kick that has one.
---@param reason string
---@return UnlocalizedString text
---@return string? message
local function EjectionText(reason)
    reason = tostring(reason)
    if string.sub(reason, 1, string.len(KickPrefix)) == KickPrefix then
        return "<LOC customlobby_0130>The host removed you from the lobby:", string.sub(reason, string.len(KickPrefix) + 1)
    end
    return EjectionReasons[reason] or reason
end

--- Dialogs the controller opened itself (the ejection notice, the host-timeout and the
--- observers-at-launch prompts). They hang off frame 0, so `CloseDialogs` closes them with the lobby
--- (Story 26).
---@type Control[]
local OpenDialogs = {}

--- Remembers a dialog the controller opened, and returns it.
---@param dialog Control
---@return Control
local function TrackDialog(dialog)
    table.insert(OpenDialogs, dialog)
    return dialog
end

--- Destroys every dialog the controller opened that is still up. Called by lobby.lua's CloseLobby.
function CloseDialogs()
    for _, dialog in OpenDialogs do
        if not IsDestroyed(dialog) then
            dialog:Close()
        end
    end
    OpenDialogs = {}
end

--- Tells the player why the lobby is over, and leaves it on OK without asking again. Only the first
--- reason counts: after an ejection the link to the host closes too.
---@param instance UICustomLobbyInstance
---@param title UnlocalizedString
---@param text UnlocalizedString
---@param detail? string
local function LeaveWithNotice(instance, title, text, detail)
    if instance.IsOver then
        return
    end
    instance.IsOver = true
    CloseDialogs()      -- a question about the silent host has its answer now
    TrackDialog(CustomLobbyQuestion.Tell(title, text, detail, function()
        import("/lua/ui/lobby/lobby.lua").Leave(true)
    end))
end

--- Called when the connection to the host can't be made, or ends: the host left, for one.
---@param instance UICustomLobbyInstance
---@param reason string
function OnConnectionFailed(instance, reason)
    LOG("CustomLobby: connection failed: " .. tostring(reason))
    local strings = import("/lua/ui/lobby/lobbycomm.lua").Strings
    LeaveWithNotice(instance, "<LOC customlobby_0132>No connection", LOCF(strings.ConnectionFailed, LOC(strings[reason] or tostring(reason))))
end

--- Called when the host ejects us (a kick, or a rejected game version). Shows why, and leaves the
--- lobby on OK through the same escape handler as the Leave button, as the legacy lobby did.
---@param instance UICustomLobbyInstance
---@param reason string
function OnEjected(instance, reason)
    LOG("CustomLobby: ejected: " .. tostring(reason))
    LeaveWithNotice(instance, "<LOC customlobby_0128>You left the lobby", EjectionText(reason))
end

--- Called when the engine reports a peer's established connections. Tells the server (the ICE
--- adapter behind the FAF client reads it) and records the peer's row of the connectivity matrix.
--- Mirrors AutolobbyController.OnEstablishedPeers.
---@param instance UICustomLobbyInstance
---@param peerId UILobbyPeerId
---@param peerConnectedTo UILobbyPeerId[]
function OnEstablishedPeers(instance, peerId, peerConnectedTo)
    instance:SendEstablishedPeer(peerId)
    CustomLobbyLocalModel.SetPeerConnections(CustomLobbyLocalModel.GetSingleton(), peerId, peerConnectedTo)
end

--- Called when a peer disconnects. Only the host acts: it clears the peer's slot,
--- tells everyone still connected to drop their own link to that peer, and sends the
--- new authoritative player snapshot. (A non-host ignores it — the host's broadcasts
--- drive its state and mesh cleanup.)
---@param instance UICustomLobbyInstance
---@param peerName string
---@param uid UILobbyPeerId
function OnPeerDisconnected(instance, peerName, uid)
    -- every peer drops the leaver from its own connectivity matrix
    CustomLobbyLocalModel.RemovePeerConnections(CustomLobbyLocalModel.GetSingleton(), uid)
    -- and its installed mods no longer limit what the host may enable
    CustomLobbyLocalModel.SetPeerMods(CustomLobbyLocalModel.GetSingleton(), uid, nil)

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        return
    end

    -- tell the remaining peers to tear down their direct connection to the leaver
    instance:BroadcastData({ Type = 'DisconnectPeer', PeerID = uid })

    -- resolve the leaver's name before its slot is cleared (engine peerName as the fallback)
    local name = FindNameForOwner(uid)
    if name == tostring(uid) and peerName and peerName ~= '' then
        name = peerName
    end

    local slot = FindSlotForOwner(uid)
    local lockChanged = false
    if slot then
        CustomLobbyLaunchModel.ClearPlayer(CustomLobbyLaunchModel.GetSingleton(), slot)
        lockChanged = ClearSlotLock(slot)
    else
        -- a leaving observer must leave the observer list too (it stayed listed before)
        CustomLobbyLaunchModel.RemoveObserver(CustomLobbyLaunchModel.GetSingleton(), uid)
    end
    BroadcastPlayers(instance)
    if lockChanged then
        BroadcastSessionState(instance)
    end

    -- announce the leave in chat (the leaver is gone; the remaining peers + host see it). A host kick
    -- also produces a separate "Host removed X." line from RequestEject — two lines for a kick is fine.
    BroadcastSystemNotice(instance, name .. " left.")
end

--- What `LaunchWith` captured for the rehost, waiting for the engine to confirm the launch; false
--- when nothing is pending.
---@type { Setup: UICustomLobbySetupSnapshot, Roster: UICustomLobbyRosterSeat[], ClosedSeats: UICustomLobbyClosedSeats, ScenarioFile: FileName | false, MapOptions: table | false } | false
PendingLaunchSave = false

--- Writes the pending rehost capture now that the game has launched (Stories 148, 186, 187).
--- Failing to persist must not disturb the launch.
function SaveLaunchedGame()
    local pending = PendingLaunchSave
    PendingLaunchSave = false
    if not pending then
        return
    end
    local ok, err = pcall(function()
        CustomLobbyPresets.SavePreset(CustomLobbyPresets.LastGamePresetName, pending.Setup)
        CustomLobbyPresets.SaveLastRoster(pending.Roster)
        CustomLobbyPresets.SaveLastClosedSeats(pending.ClosedSeats)
        if pending.MapOptions then
            CustomLobbyPresets.SaveMapOptions(pending.ScenarioFile, pending.MapOptions)
        end
    end)
    if not ok then
        WARN("CustomLobby: failed to save the last game for a rehost — " .. tostring(err))
    end
end

--- The engine could not launch the game: what `LaunchWith` captured is dropped, so the last
--- *launched* game stays the rehost source (Story 187).
---@param instance UICustomLobbyInstance
---@param reasonKey string
function OnLaunchFailed(instance, reasonKey)
    WARN("CustomLobby: launch failed: " .. tostring(reasonKey))
    PendingLaunchSave = false
    local strings = import("/lua/ui/lobby/lobbycomm.lua").Strings
    CustomLobbyChatModel.AppendSystem(CustomLobbyChatModel.GetSingleton(),
        LOCF(strings.LaunchFailed, LOC(strings[reasonKey] or tostring(reasonKey))))
end

--- Called when the game launches. The engine has taken over in its own Lua state, so the lobby's
--- front-end state can be released: free everything registered in the session trash (the map
--- catalog today; the models, interface and instance follow as they are converted to the pattern).
---@param instance UICustomLobbyInstance
function OnGameLaunched(instance)
    LOG("CustomLobby: GameLaunched — tearing down the lobby session")
    SaveLaunchedGame()
    -- the engine entry owns the windows, the interface, the lobby object and the session bag; it
    -- closes them in one fixed order (lobby.lua CloseLobby)
    import("/lua/ui/lobby/lobby.lua").OnGameLaunched()
end

--#endregion

-------------------------------------------------------------------------------
--#region Message handlers (run after Validate + Accept)

--- Host seats a connecting peer and brings it up to date (players + launch + session).
---@param instance UICustomLobbyInstance
---@param data table
function ProcessAddPlayer(instance, data)
    local launch = CustomLobbyLaunchModel.GetSingleton()

    ---@type UICustomLobbyPlayer
    local player = data.PlayerOptions
    player.OwnerID = data.SenderID

    -- one place per player: who asks again only gets the state of the lobby again
    if IsInLobby(data.SenderID) then
        WARN("CustomLobby: " .. FindNameForOwner(data.SenderID) .. " is in the lobby already; not added again")
        BroadcastPlayers(instance)
        BroadcastLaunchInfo(instance)
        BroadcastSessionState(instance)
        return
    end

    -- a different game build desyncs the match: turn the peer away before it is seated, and say
    -- why to it (the ejection reason) and to the lobby (Story 138)
    local name = tostring(player.PlayerName or "A player")
    local mismatch = VersionMismatchReason(player)
    if mismatch then
        TurnAwayPeer(instance, data.SenderID, name, mismatch,
            name .. " could not join: " .. mismatch .. ". If a new game version was just released, rehost.")
        return
    end

    -- a description that can't be used would raise errors in everyone's rows, and in the launched game
    local malformed = CustomLobbyRules.MalformedField(player)
    if malformed then
        TurnAwayPeer(instance, data.SenderID, name, "your player info is invalid (" .. malformed .. ")",
            name .. " could not join: their player info is invalid (" .. malformed .. ").")
        return
    end
    player.Human = true
    player.Team = CustomLobbyRules.IsTeam(player.Team) and player.Team or 1
    player.Factions = CustomLobbyLaunchModel.NormalizeFactions(player.Factions)
    player.Faction = CustomLobbyLaunchModel.RepresentativeFaction(player.Factions)
    if not IsPlayerColor(player.PlayerColor) then
        player.PlayerColor = nil        -- the seat's own, or the first free one
        player.ArmyColor = nil
    end

    -- an active sim mod the peer hasn't installed desyncs the match too (Stories 109, 140); the
    -- legacy lobby ejected such a joiner the same way
    local missing = MissingModsFor(data.SenderID)
    if missing and table.getn(missing) > 0 then
        local names = ModNames(missing)
        TurnAwayPeer(instance, data.SenderID, name,
            "you don't have these active mods installed: " .. names,
            name .. " could not join: they lack the active mod(s) " .. names .. ".")
        return
    end

    -- a player returning to a rehosted game gets its old seat back (an AI there makes room)
    -- a peer that chose "Observe" in the game browser comes in as an observer (Story 59)
    local slot = nil
    if not data.AsObserver then
        slot = RehostSeatFor(instance, player.OwnerID) or FindFreeSlot()
    end
    if slot then
        player.StartSpot = slot
        -- the colour the peer asks for (its last one), else the seat's own, else the first free one
        local asked = player.PlayerColor
        local color = (asked and not IsColorTaken(asked, slot)) and asked or FindFreeColor(slot, slot)
        player.PlayerColor = color
        player.ArmyColor = color
        CustomLobbyLaunchModel.SetPlayer(launch, slot, player)
    else
        -- every seat is taken (e.g. filled with AIs): let the peer in as an observer rather than
        -- leaving it connected but nowhere, as the legacy lobby did
        player.Ready = false
        CustomLobbyLaunchModel.AddObserver(launch, player)
    end

    BroadcastPlayers(instance)
    -- a fresh peer also needs the current launch config (scenario / options / mods) and
    -- the session state (slot count / closed slots), not just the player list — without
    -- them the map preview / slot grid have nothing to render
    BroadcastLaunchInfo(instance)
    BroadcastSessionState(instance)

    -- announce the join in chat (reaches everyone, including the peer that just joined)
    local name = player.PlayerName or "A player"
    if slot then
        BroadcastSystemNotice(instance, name .. " joined.")
    elseif data.AsObserver then
        BroadcastSystemNotice(instance, name .. " joined as an observer.")
    else
        BroadcastSystemNotice(instance, name .. " joined as an observer: every slot is taken.")
    end
end

--- Host records the sim mods a connecting peer has installed. Arrives just before its AddPlayer,
--- which checks the active mods against it.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbySetAvailableModsMessage
function ProcessSetAvailableMods(instance, data)
    CustomLobbyLocalModel.SetPeerMods(CustomLobbyLocalModel.GetSingleton(), data.SenderID, data.Mods)
end

--- Host records that a peer lacks the current map (Story L141): flags its seat (or observer entry) so
--- every peer sees a "no map" marker in the CPU column, and warns the lobby once. A report naming an
--- old map (the host has since changed it) is ignored. Cleared on the next map change.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbyMissingMapMessage
function ProcessMissingMap(instance, data)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local current = launch.ScenarioFile()
    -- ignore a stale report for a map the host no longer has selected
    if current and data.ScenarioFile
        and string.lower(tostring(data.ScenarioFile)) ~= string.lower(tostring(current)) then
        return
    end

    local name = FindNameForOwner(data.SenderID)
    local slot = FindSlotForOwner(data.SenderID)
    if slot then
        local player = launch.Players[slot]()
        if player and not player.BadMap then
            CustomLobbyLaunchModel.SetPlayerField(launch, slot, 'BadMap', true)
            BroadcastPlayers(instance)
            BroadcastSystemNotice(instance, name .. " does not have this map installed.")
        end
        return
    end

    -- an observer can be missing the map too — flag it on the observer entry
    local copy, changed = table.copy(launch.Observers()), false
    for i = 1, table.getn(copy) do
        if copy[i].OwnerID == data.SenderID and not copy[i].BadMap then
            copy[i] = table.copy(copy[i])
            copy[i].BadMap = true
            changed = true
        end
    end
    if changed then
        launch.Observers:Set(copy)
        BroadcastPlayers(instance)
        BroadcastSystemNotice(instance, name .. " does not have this map installed.")
    end
end

--- Non-host: if the currently selected map can't be resolved locally (not installed), tell the host
--- once so it flags our seat (Story L141). The host's own maps always resolve (ApplySetup falls back
--- to the default map), so this never fires on the host.
---@param instance UICustomLobbyInstance
local function ReportMissingMapIfNeeded(instance)
    if CustomLobbyLocalModel.GetSingleton().IsHost() then
        return
    end
    local file = CustomLobbyLaunchModel.GetSingleton().ScenarioFile()
    if not file then
        ReportedMissingMapFile = false
        return
    end
    local key = string.lower(tostring(file))
    -- the scenario derived model resolved this file synchronously when ScenarioFile was Set above
    local scenario = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua").GetScenario()
    if scenario then
        ReportedMissingMapFile = false
        return
    end
    if ReportedMissingMapFile == key then
        return
    end
    ReportedMissingMapFile = key
    instance:SendData(CustomLobbyLocalModel.GetSingleton().HostID(), { Type = 'MissingMap', ScenarioFile = file })
end

--- Everyone applies the host's player + observer snapshot (launch state).
---@param instance UICustomLobbyInstance
---@param data table
function ProcessSetPlayers(instance, data)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        launch.Players[slot]:Set(data.Players[slot] or false)
    end
    if data.Observers then
        launch.Observers:Set(data.Observers)
    end
end

--- Everyone applies the host's launch config (scenario / options / mods / teams / spawn
--- mex) — the part of the launch state that isn't the player list.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbySentLaunchInfoMessage
function ProcessSentLaunchInfo(instance, data)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    launch.ScenarioFile:Set(data.ScenarioFile or false)
    launch.GameOptions:Set(data.GameOptions or {})
    launch.GameMods:Set(data.GameMods or {})
    launch.AutoTeams:Set(data.AutoTeams or {})
    launch.SpawnMex:Set(data.SpawnMex or {})
    launch.Restrictions:Set(data.Restrictions or {})

    -- tell the host if we don't have this map installed, so it can flag our seat (Story L141)
    ReportMissingMapIfNeeded(instance)
end

--- Everyone applies the host's session state (slot count / closed slots) — lobby-room
--- management, not part of the launch.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbySetSessionStateMessage
function ProcessSetSessionState(instance, data)
    local session = CustomLobbySessionModel.GetSingleton()
    session.SlotCount:Set(data.SlotCount or session.SlotCount())
    session.ClosedSlots:Set(data.ClosedSlots or {})
    session.LockedSlots:Set(data.LockedSlots or {})
    session.SlotsPinned:Set(data.SlotsPinned and true or false)
    session.Title:Set(data.Title or "")
    session.Rules:Set(data.Rules or "")
end

--- Host flips a peer's ready flag and re-broadcasts.
---@param instance UICustomLobbyInstance
---@param data table
function ProcessSetReady(instance, data)
    local slot = FindSlotForOwner(data.SenderID)
    if slot then
        CustomLobbyLaunchModel.SetPlayerField(CustomLobbyLaunchModel.GetSingleton(), slot, 'Ready', data.Ready and true or false)
        BroadcastPlayers(instance)
    end
end

--- Host applies a client's faction multi-select to that client's own slot and re-broadcasts.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbySetFactionsMessage
function ProcessSetFactions(instance, data)
    ApplyFactions(instance, FindSlotForOwner(data.SenderID), data.Factions)
end

--- Host applies a client's colour choice to that client's own slot (scarcity-checked) and re-broadcasts.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbySetColorMessage
function ProcessSetColor(instance, data)
    ApplyColor(instance, FindSlotForOwner(data.SenderID), data.Color)
end

--- Host applies a client's team choice to that client's own slot and re-broadcasts.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbySetTeamMessage
function ProcessSetTeam(instance, data)
    ApplyTeam(instance, FindSlotForOwner(data.SenderID), data.Team)
end

--- Host moves a requesting client into the open slot it asked for. Ignored while seating
--- is pinned — only the host may change slots then (the host's own take goes through
--- RequestTakeSlot, which is exempt).
---@param instance UICustomLobbyInstance
---@param data UICustomLobbyTakeSlotMessage
function ProcessTakeSlot(instance, data)
    if CustomLobbySessionModel.GetSingleton().SlotsPinned() then
        return
    end
    TakeSlot(instance, data.SenderID, data.Slot)
end

--- A client drops its direct connection to a peer the host says has left. The slot
--- itself is cleared by the SetPlayers snapshot the host sends alongside this.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbyDisconnectPeerMessage
function ProcessDisconnectPeer(instance, data)
    instance:DisconnectFromPeer(data.PeerID)
end

--- Host records a peer's CPU rating and re-broadcasts.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbyReportCpuBenchmarkMessage
function ProcessReportCpuBenchmark(instance, data)
    CustomLobbyLocalModel.SetCpuBenchmark(CustomLobbyLocalModel.GetSingleton(), data.SenderID, data.CpuBenchmark)
    BroadcastCpuBenchmarks(instance)
end

--- Everyone applies the host's snapshot of the CPU ratings.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbySetCpuBenchmarksMessage
function ProcessSetCpuBenchmarks(instance, data)
    CustomLobbyLocalModel.GetSingleton().CpuBenchmarks:Set(data.CpuBenchmarks)
end

--- Launches the game on this peer (the engine takes over from here), after writing down what the
--- blueprint loader needs.
---@param instance UICustomLobbyInstance
---@param gameConfiguration table
local function LaunchWith(instance, gameConfiguration)
    -- the host names the mods, and every computer launches them from its own folders
    local missing
    gameConfiguration.GameMods, missing = CustomLobbyRules.ResolveMods(gameConfiguration.GameMods, import("/lua/mods.lua").AllMods())
    if table.getn(missing) > 0 then
        WARN("CustomLobby: launching without mods that aren't installed: " .. table.concat(missing, ", "))
    end

    -- the loading screen takes the skin of the faction we play, an observer's that of the UEF
    local localId = CustomLobbyLocalModel.GetSingleton().LocalPeerId()
    local skin = 'uef'
    for _, player in gameConfiguration.PlayerOptions do
        if player.Human and player.OwnerID == localId then
            skin = import("/lua/factions.lua").Factions[player.Faction].DefaultSkin
            -- on the disk before the game starts: who rejoins after a crash gets the same skin
            import("/lua/user/prefs.lua").SetToCurrentProfile('LoadingFaction', player.Faction)
            SavePreferences()
        end
    end
    import("/lua/ui/uiutil.lua").SetCurrentSkin(skin)

    -- capture what a rehost restores: the setup ("last game" preset), who sat where, and, for the host,
    -- the map's own options. Everyone keeps the game, so anyone can host it again. Written only once the
    -- engine reports the launch (`OnGameLaunched`), so a launch that fails carries none of it — mods
    -- included — into the next lobby (Story 187).
    PendingLaunchSave = {
        Setup = BuildSetupSnapshot(),
        Roster = BuildRosterSnapshot(),
        ClosedSeats = BuildClosedSeatsSnapshot(),
        ScenarioFile = CustomLobbyLaunchModel.GetSingleton().ScenarioFile(),
        MapOptions = CustomLobbyLocalModel.GetSingleton().IsHost() and CurrentMapOptions() or false,
    }

    import("/lua/ui/lobby/customlobby/customlobbypregamedata.lua").Write(
        gameConfiguration.GameOptions.ScenarioFile, CustomLobbyLaunchModel.GetSingleton().GameMods())
    instance:LaunchGame(gameConfiguration)
end

--- Everyone launches the game with the host's configuration.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbyLaunchGameMessage
function ProcessLaunchGame(instance, data)
    LaunchWith(instance, data.GameConfig)
end

--- Everyone applies the host's authoritative chat line: appends it, or reconciles the sender's own
--- optimistic Pending line by the echoed Id (see CustomLobbyChatModel.Receive).
---@param instance UICustomLobbyInstance
---@param data UICustomLobbyChatMessageMessage
function ProcessChatMessage(instance, data)
    CustomLobbyChatModel.Receive(CustomLobbyChatModel.GetSingleton(), {
        Id = data.Id,
        SenderId = data.AuthorID,
        SenderName = data.AuthorName,
        Text = data.Text,
        Kind = data.Recipient and 'whisper' or 'chat',
        Recipient = data.RecipientName or false,
    })
end

--- Everyone shows the host's lobby notice as a system line in chat (a peer joined / left, …).
---@param instance UICustomLobbyInstance
---@param data UICustomLobbySystemNoticeMessage
function ProcessSystemNotice(instance, data)
    CustomLobbyChatModel.AppendSystem(CustomLobbyChatModel.GetSingleton(), data.Text)
end

--- Host relays an accepted chat line — **the single chat chokepoint**. Resolves the sender's name
--- authoritatively (clients don't get to spoof it) and delivers the line: a public line is broadcast to
--- everyone; a whisper (`data.Recipient` set) reaches only the sender and the target. The host shows its
--- own copy directly (a send/broadcast doesn't loop back). Future mute / rate-limit / slow-mode filtering
--- lives right here: inspect `data` and return early to drop it.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbyRequestChatMessage
function ProcessRequestChat(instance, data)
    local myId = CustomLobbyLocalModel.GetSingleton().LocalPeerId()
    local recipient = data.Recipient
    if recipient == 'all' then
        recipient = nil
    end

    -- a whisper to a target that has since left: tell the sender, deliver nothing
    if recipient and not (FindSlotForOwner(recipient) or IsObserverOwner(recipient)) then
        local notice = { Type = 'SystemNotice', Text = "That player is no longer in the lobby." }
        if data.SenderID == myId then
            ProcessSystemNotice(instance, notice)
        else
            instance:SendData(data.SenderID, notice)
        end
        return
    end

    local message = {
        Type = 'ChatMessage',
        Id = data.Id,
        AuthorID = data.SenderID,
        AuthorName = FindNameForOwner(data.SenderID),
        Text = data.Text,
        Recipient = recipient,
        RecipientName = recipient and FindNameForOwner(recipient) or nil,
    }

    if recipient then
        -- a whisper reaches only the two endpoints (deduped, so a stray self-whisper sends once); the host
        -- shows its own copy directly since a SendData never loops back to the sender
        local delivered = {}
        for _, peer in { data.SenderID, recipient } do
            if not delivered[peer] then
                delivered[peer] = true
                if peer == myId then
                    ProcessChatMessage(instance, message)
                else
                    instance:SendData(peer, message)
                end
            end
        end
    else
        instance:BroadcastData(message)
        -- the broadcast doesn't echo back to us, so display it in the host's own feed directly
        ProcessChatMessage(instance, message)
    end
end

--- Host emits a lobby notice (a senderless system line) to everyone and shows it locally too (the
--- broadcast doesn't loop back). Host-only; call it from the join/leave hooks.
---@param instance UICustomLobbyInstance
---@param text string
function BroadcastSystemNotice(instance, text)
    local message = { Type = 'SystemNotice', Text = text }
    instance:BroadcastData(message)
    ProcessSystemNotice(instance, message)
end

--#endregion

-------------------------------------------------------------------------------
--#region Shared-state broadcasts
--
-- The host owns the shared models and pushes whole snapshots: rather than syncing each
-- field with its own message, it broadcasts the relevant snapshot whenever any of it
-- changes (and to each peer as it joins). Call these after a host-side change.

--- Host broadcasts the launch config snapshot (scenario / options / mods / teams / spawn).
---@param instance UICustomLobbyInstance
function BroadcastLaunchInfo(instance)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    instance:BroadcastData({
        Type = 'SentLaunchInfo',
        ScenarioFile = launch.ScenarioFile(),
        GameOptions = launch.GameOptions(),
        GameMods = launch.GameMods(),
        AutoTeams = launch.AutoTeams(),
        SpawnMex = launch.SpawnMex(),
        Restrictions = launch.Restrictions(),
    })
    -- every launch-config change passes through here, so the server is kept current from here
    SyncLaunchInfoToServer(instance)
end

--- Host broadcasts the session state snapshot (slot count / closed slots).
---@param instance UICustomLobbyInstance
function BroadcastSessionState(instance)
    local session = CustomLobbySessionModel.GetSingleton()
    instance:BroadcastData({
        Type = 'SetSessionState',
        SlotCount = session.SlotCount(),
        ClosedSlots = session.ClosedSlots(),
        LockedSlots = session.LockedSlots(),
        SlotsPinned = session.SlotsPinned(),
        Title = session.Title(),
        Rules = session.Rules(),
    })
end

--#endregion

-------------------------------------------------------------------------------
--#region CPU benchmark
--
-- Each peer rates its own computer (see CustomLobbyCpuTest). The host owns the table of ratings and
-- broadcasts it; a client sends its own to the host.

--- Host broadcasts the authoritative benchmark snapshot to everyone.
---@param instance UICustomLobbyInstance
function BroadcastCpuBenchmarks(instance)
    instance:BroadcastData({
        Type = 'SetCpuBenchmarks',
        CpuBenchmarks = CustomLobbyLocalModel.GetSingleton().CpuBenchmarks(),
    })
end

--- How long a peer may stay silent before it counts as timed out (the engine's peer `quiet`, in
--- milliseconds). The legacy lobby's value, from lobbyComm.lua.
local QuietTimeout = import("/lua/ui/lobby/lobbycomm.lua").quietTimeout

--- How long (ms) a peer may stay silent before the lobby is told it stalls — well before the
--- timeout ejects it.
local StallNotice = 10000

--- The engine's records of the peers we hold a connection to. Use this instead of the engine's
--- `GetPeers`, which can crash the game: when two peers dial each other at the same moment the engine
--- drops one connection while the peer's record still points at it, and reading the record's ping then
--- reads freed memory. A peer that reported its connections (`EstablishedPeers`) is past that.
---@param instance UICustomLobbyInstance
---@return Peer[]
local function GetConnectedPeers(instance)
    local peers = {}
    for id in CustomLobbyLocalModel.GetSingleton().PeerConnections() do
        -- the engine raises on a peer that is gone
        local ok, peer = pcall(instance.GetPeer, instance, id)
        if ok and peer then
            table.insert(peers, peer)
        end
    end
    return peers
end

--- How often a peer tells the others its pings at most, in seconds.
local SharePingsDelay = 6

--- Every peer: reads its own ping to each connected peer from the engine every two
--- seconds into the local model (`Pings`), which the slots and the observer list show (Stories L37,
--- L64, L132), and now and then shares them with the others (`SharePings`). Rounded to 10 ms
--- and only written on a change, so a steady ping doesn't re-render the slots.
---@param instance UICustomLobbyInstance
function PingThread(instance)
    local model = CustomLobbyLocalModel.GetSingleton()
    local shared, sharedAt = {}, 0
    while not IsDestroyed(instance) do
        local pings = {}
        for _, peer in GetConnectedPeers(instance) do
            if peer.id and peer.ping then
                pings[peer.id] = math.floor(peer.ping / 10 + 0.5) * 10
            end
        end
        if not table.equal(pings, model.Pings()) then
            model.Pings:Set(pings)
        end
        local now = GetSystemTimeSeconds()
        if now - sharedAt >= SharePingsDelay and not table.equal(pings, shared) then
            shared, sharedAt = pings, now
            instance:BroadcastData({ Type = 'SharePings', Pings = pings })
        end
        WaitSeconds(2)
    end
end

--- Another peer's pings.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbySharePingsMessage
function ProcessSharePings(instance, data)
    CustomLobbyLocalModel.SetPeerPings(CustomLobbyLocalModel.GetSingleton(), data.SenderID, data.Pings)
end

--- Everyone in the lobby but the AIs: those on a seat in its order, then the observers. Reads model LazyVars only.
---@return UICustomLobbyPlayer[]
function GetPeople()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local people = {}
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player and player.Human then
            table.insert(people, player)
        end
    end
    for _, observer in launch.Observers() or {} do
        table.insert(people, observer)
    end
    return people
end

--- Every peer: keeps the pairs that can't connect (`FailedLinks`), and tells the server when we are connected to
--- everyone and when not, in the words of the autolobby.
---@param instance UICustomLobbyInstance
function ConnectionThread(instance)
    local CustomLobbyConnections = import("/lua/ui/lobby/customlobby/customlobbyconnections.lua")
    local model = CustomLobbyLocalModel.GetSingleton()
    local since, status = {}, false
    while not IsDestroyed(instance) do
        local localId, connections = model.LocalPeerId(), model.PeerConnections()
        local ids, reached = {}, true
        for _, player in GetPeople() do
            table.insert(ids, player.OwnerID)
            reached = reached and (player.OwnerID == localId
                or CustomLobbyConnections.AreConnected(connections, localId, localId, player.OwnerID))
        end
        local now = GetSystemTimeSeconds()
        since = CustomLobbyConnections.TrackWaiting(since, ids, connections, localId, now)
        local failed = CustomLobbyConnections.FailedPairs(since, now)
        if not table.equal(failed, model.FailedLinks()) then
            model.FailedLinks:Set(failed)
        end

        local latest = reached and 'Ready' or 'Missing local peers'
        if table.getn(ids) > 1 and latest ~= status then
            status = latest
            instance:SendLaunchStatusToServer(latest)
        end
        WaitSeconds(1)
    end
end

--- Client-side: watches the link to the host and, once the host has been silent past the timeout,
--- asks "keep trying / give up" (Story 134). Keep trying waits another timeout from now; give up
--- leaves the lobby through the Leave button's escape handler. Mirrors the legacy lobby's
--- KeepAliveThreadFunc.
---@param instance UICustomLobbyInstance
---@param hostId UILobbyPeerId
function HostKeepAliveThread(instance, hostId)
    local threshold = QuietTimeout
    local waiting = false   -- the dialog is open
    local previous = 0
    while not (IsDestroyed(instance) or instance.IsOver) do
        local host = instance:GetPeer(hostId)
        local quiet = (host and host.quiet) or 0
        if not waiting and quiet > threshold then
            waiting = true
            LOG("CustomLobby: the host has been silent for " .. math.floor(quiet / 1000) .. " s")
            TrackDialog(CustomLobbyQuestion.Ask("The connection to the host timed out.",
                "Keep trying", function()
                    local now = instance:GetPeer(hostId)
                    threshold = ((now and now.quiet) or 0) + QuietTimeout
                    waiting = false
                end,
                "Give up", function()
                    import("/lua/ui/lobby/lobby.lua").Leave(true)
                end))
        elseif quiet < previous then
            -- the host spoke again: back to the normal timeout
            threshold = QuietTimeout
        end
        previous = quiet
        WaitSeconds(1)
    end
end

--- Host-side: ejects a peer that has been silent past the timeout and tells the lobby, as the
--- legacy lobby's keep-alive thread did; the disconnect then frees its seat (`OnPeerDisconnected`).
---@param instance UICustomLobbyInstance
function PeerKeepAliveThread(instance)
    -- a peer stays connected until its disconnect lands; eject + announce it once
    local ejectedIds = {}
    -- peers announced as stalling (silent past StallNotice), so the lobby hears once when one stalls
    -- and once when it recovers (Story 123)
    local stalledIds = {}
    while not IsDestroyed(instance) do
        for _, peer in GetConnectedPeers(instance) do
            if peer.quiet and peer.quiet > StallNotice and peer.quiet <= QuietTimeout and not stalledIds[peer.id] then
                stalledIds[peer.id] = true
                BroadcastSystemNotice(instance, tostring(peer.name) .. " is not responding.")
            elseif peer.quiet and peer.quiet < StallNotice and stalledIds[peer.id] and not ejectedIds[peer.id] then
                stalledIds[peer.id] = nil
                BroadcastSystemNotice(instance, tostring(peer.name) .. " is responding again.")
            end
            if peer.quiet and peer.quiet > QuietTimeout and not ejectedIds[peer.id] then
                ejectedIds[peer.id] = true
                LOG("CustomLobby: ejecting " .. tostring(peer.name) .. " — silent for " .. math.floor(peer.quiet / 1000) .. " s")
                if pcall(instance.EjectPeer, instance, peer.id, 'TimedOutToHost') then
                    BroadcastSystemNotice(instance, tostring(peer.name) .. " timed out.")
                end
            end
        end
        WaitSeconds(1)
    end
end

--- Rates the local machine and shares it: the host records + broadcasts it; a client sends it to the
--- host. A thread, as a test takes a few seconds.
---@param instance UICustomLobbyInstance
---@param again? boolean    # test even when there is a rating from before
function ShareCpuBenchmarkThread(instance, again)
    local localModel = CustomLobbyLocalModel.GetSingleton()
    local benchmark = not again and CustomLobbyCpuTest.GetSaved()
    -- let the connections and seats settle; a test on top of them would slow both down
    if not again then
        WaitSeconds(benchmark and 2 or 10)
    end
    if IsDestroyed(instance) or (not benchmark and localModel.CpuTestRunning()) then
        return
    end

    if not benchmark then
        localModel.CpuTestRunning:Set(true)
        benchmark = CustomLobbyCpuTest.Run(function() return IsDestroyed(instance) end)
        if not benchmark then
            return
        end
        localModel.CpuTestRunning:Set(false)
    end

    -- show our own at once; the host's snapshots reconcile everyone
    CustomLobbyLocalModel.SetCpuBenchmark(localModel, localModel.LocalPeerId(), benchmark)
    if localModel.IsHost() then
        BroadcastCpuBenchmarks(instance)
    else
        instance:SendData(localModel.HostID(), { Type = 'ReportCpuBenchmark', CpuBenchmark = benchmark })
    end
end

--- Tests the local machine again, for everyone to see.
function RequestCpuTest()
    local instance = LobbyInstance
    if instance then
        instance.Trash:Add(ForkThread(ShareCpuBenchmarkThread, instance, true))
    end
end

--#endregion

-------------------------------------------------------------------------------
--#region Intents (called by the UI or a chat command, e.g. `/take 2`, `/swap 2 3`)

--- The local player takes an open slot. Host applies + broadcasts; a client asks the
--- host. Backs both a click on an open slot and a `/take <slot>` chat command.
---@param slot number
function RequestTakeSlot(slot)
    local instance = LobbyInstance
    if not instance then
        return
    end

    local localModel = CustomLobbyLocalModel.GetSingleton()
    if localModel.IsHost() then
        TakeSlot(instance, localModel.LocalPeerId(), slot)
    else
        -- pinned seating is host-only: don't bother the host with a request it will reject
        if CustomLobbySessionModel.GetSingleton().SlotsPinned() then
            return
        end
        instance:SendData(localModel.HostID(), { Type = 'TakeSlot', Slot = slot })
    end
end

--- Whether the local player watches and could play instead: a seat is free, and the host lets players move. Reads
--- LazyVars.
---@return boolean
function CanJoinSeat()
    local localModel = CustomLobbyLocalModel.GetSingleton()
    return IsObserverOwner(localModel.LocalPeerId())
        and (localModel.IsHost() or not CustomLobbySessionModel.GetSingleton().SlotsPinned())
        and FindFreeSlot() ~= nil
end

--- The local player, who watches, takes the first free seat.
function RequestJoinSeat()
    local slot = FindFreeSlot()
    if slot and CanJoinSeat() then
        RequestTakeSlot(slot)
    end
end

--- The number of start spots (max players) a scenario declares, or 0 when it can't be read.
---@param scenarioFile FileName | false
---@return number
local function ScenarioSlotCount(scenarioFile)
    if not scenarioFile then
        return 0
    end
    local info = import("/lua/ui/maputil.lua").LoadScenario(scenarioFile)
    local armies = info
        and info.Configurations
        and info.Configurations.standard
        and info.Configurations.standard.teams
        and info.Configurations.standard.teams[1]
        and info.Configurations.standard.teams[1].armies
    return armies and table.getsize(armies) or 0
end

--- Host-side: moves everyone out of the seats that the lobby doesn't have any more, and forgets what the host set
--- for those seats. Does not broadcast the models, only says who was moved.
---@param instance UICustomLobbyInstance
local function ClearVanishedSeats(instance)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local session = CustomLobbySessionModel.GetSingleton()
    local count = session.SlotCount()
    for _, move in CustomLobbyRules.VanishedSeatMoves(GatherPlayers(), session.ClosedSlots(), count) do
        local player = table.copy(launch.Players[move.From]())
        local name = tostring(player.PlayerName)
        CustomLobbyLaunchModel.ClearPlayer(launch, move.From)
        if move.To then
            player.StartSpot = move.To
            player.Ready = false
            CustomLobbyLaunchModel.SetPlayer(launch, move.To, player)
            BroadcastSystemNotice(instance, name .. " moved to seat " .. move.To .. ": the map has only " .. count .. " seats.")
        elseif player.Human then
            player.Ready = false
            CustomLobbyLaunchModel.AddObserver(launch, player)
            BroadcastSystemNotice(instance, name .. " moved to observers: the map has only " .. count .. " seats.")
        else
            BroadcastSystemNotice(instance, name .. " removed: the map has only " .. count .. " seats.")
        end
    end
    for _, bySeat in { session.ClosedSlots, session.LockedSlots, launch.SpawnMex, launch.AutoTeams } do
        local kept = CustomLobbyRules.WithoutSeatsAbove(bySeat(), count)
        if kept then
            bySeat:Set(kept)
        end
    end
end

--- Host-side: sizes the lobby room to the selected map's start spots (capped at MaxSlots). Does not
--- broadcast the models; returns whether the count changed, and with it perhaps who sits where. A map without
--- readable start spots keeps the count.
---@param instance UICustomLobbyInstance
---@return boolean
function SizeSlotsToScenario(instance)
    local count = ScenarioSlotCount(CustomLobbyLaunchModel.GetSingleton().ScenarioFile())
    if count <= 0 then
        return false
    end
    local session = CustomLobbySessionModel.GetSingleton()
    local wanted = math.min(count, CustomLobbyLaunchModel.MaxSlots)
    if session.SlotCount() == wanted then
        return false
    end
    session.SlotCount:Set(wanted)
    ClearVanishedSeats(instance)
    return true
end

-------------------------------------------------------------------------------
--#region Server sync (GpgNet)
--
-- The host keeps the FAF server's view of the lobby current, as the legacy lobby did: every game
-- option, the map and its slot count, the sim mods, and who sits where. The launch model is the
-- source; these functions diff it against what was last sent, so one call after any host-side
-- change (they hang off BroadcastLaunchInfo / BroadcastPlayers) sends only what moved. Off the
-- GpgNet path the instance just logs the messages. Wire reference: FAForever/server
-- `server/gameconnection.py` (handle_game_option, handle_game_mods, handle_player_option,
-- handle_ai_option, handle_clear_slot), and its successor FAForever/faf-game-service,
-- `GameSettings` and `GPGMessage`. Whatever others should know of a lobby goes this way, not over the
-- link to the player's own client.

--- What the server was last told; reset by `ResetServerSync` when a lobby is hosted.
local ServerSync = { Options = {}, Mods = false, Seats = {}, Observers = {}, Full = false }

--- Forgets what the server was told, so the next sync sends everything.
function ResetServerSync()
    ServerSync = { Options = {}, Mods = false, Seats = {}, Observers = {}, Full = false }
end

--- Sends one game option if its value changed since the last send (or always, when `force`).
---@param instance UICustomLobbyInstance
---@param key string
---@param value any
---@param force? boolean
local function SyncServerOption(instance, key, value, force)
    if not force and ServerSync.Options[key] == value then
        return
    end
    ServerSync.Options[key] = value
    instance:SendGameOptionToServer(key, value)
end

--- The server knows nobody on a seat above its slot count, and forgets those there when the count sinks.
--- So they are to be told anew.
---@param count number
function ForgetSeatsAbove(count)
    for slot, seat in ServerSync.Seats do
        if slot > count then
            ServerSync.Seats[slot] = { Owner = seat.Owner, Human = seat.Human }
        end
    end
end

--- Host-side: tells the server the scenario, its slot count, every scalar game option, whether
--- units are restricted, and the sim mods — each only when it changed, unless `force` (the launch
--- resends the whole set, as the legacy lobby's launch did).
---
--- The model only holds the options the host set; `options` lets the launch pass the resolved set
--- (defaults filled in by `BuildGameConfiguration`) instead.
---@param instance UICustomLobbyInstance
---@param force? boolean
---@param options? table
function SyncLaunchInfoToServer(instance, force, options)
    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        return
    end
    local launch = CustomLobbyLaunchModel.GetSingleton()

    local scenarioFile = launch.ScenarioFile()
    if scenarioFile and scenarioFile ~= '' then
        local scenarioChanged = force or ServerSync.Options.ScenarioFile ~= scenarioFile
        SyncServerOption(instance, 'ScenarioFile', scenarioFile, force)
        if scenarioChanged then
            local count = ScenarioSlotCount(scenarioFile)
            if count > 0 then
                local known = ServerSync.Options.Slots
                SyncServerOption(instance, 'Slots', count, true)
                ForgetSeatsAbove(math.min(known or count, count))
            end
        end
    end

    -- options in a stable order, so the traffic (and the offline log) reads the same every run
    options = options or launch.GameOptions() or {}
    local keys = {}
    for key, _ in options do
        table.insert(keys, key)
    end
    table.sort(keys)
    for _, key in keys do
        local value = options[key]
        local kind = type(value)
        -- the server keeps scalars; a table (ratings, clan tags) is launch-only data
        if kind == 'string' or kind == 'number' or kind == 'boolean' then
            SyncServerOption(instance, key, value, force)
        end
    end

    -- the title lives in the session model (lobby-room state), but the server keeps it as an option
    SyncTitleToServer(instance, force)

    -- the legacy lobby never sent the restricted categories themselves, only whether there are any
    local restrictions = launch.Restrictions() or {}
    SyncServerOption(instance, 'RestrictedCategories', table.getn(restrictions) > 0, force)

    local uids = {}
    for uid, _ in launch.GameMods() or {} do
        table.insert(uids, uid)
    end
    table.sort(uids)
    local modsKey = table.concat(uids, ' ')
    if force or ServerSync.Mods ~= modsKey then
        ServerSync.Mods = modsKey
        instance:SendGameModsToServer(uids)
    end
end

--- Host-side: tells the server the game's title (`GameOption Title`, which renames the game in the
--- client's game list — server `game.py` `on_title_changed`). Only a title the host actually set is
--- sent: the server keeps the one the client hosted with until then.
---@param instance UICustomLobbyInstance
---@param force? boolean
function SyncTitleToServer(instance, force)
    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        return
    end
    local title = CustomLobbySessionModel.GetSingleton().Title()
    if title ~= "" and title ~= instance.HostedTitle then
        SyncServerOption(instance, 'Title', title, force)
    end
end

--- The settings of a seat the server is told about. `StartSpot` comes first: the server's
--- `clear_slot` expects every AI it knows to have one.
local ServerSeatKeys = { 'StartSpot', 'Team', 'Faction', 'Color' }

--- Host-side: tells the server who sits where: a slot that lost its player (`ClearSlot`), the
--- settings of everyone seated (`PlayerOption` / `AIOption`), who only watches, and `GameFull` once every open seat is
--- taken. The server only counts players it has options of, so without them the game list shows an
--- empty game.
---@param instance UICustomLobbyInstance
function SyncSlotsToServer(instance)
    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        return
    end
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local seats = {}
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player then
            seats[slot] = {
                Owner = player.OwnerID,
                Human = player.Human,
                StartSpot = slot,
                Team = player.Team,
                Faction = player.Faction,
                Color = player.PlayerColor,
            }
        end
        -- all slots are cleared before anyone is seated: clearing also wipes what the server knows of
        -- the player it had there, who may have moved to another slot
        local known = ServerSync.Seats[slot]
        if known and not (player and player.OwnerID == known.Owner) then
            instance:SendClearSlotToServer(slot)
            ServerSync.Seats[slot] = nil
        end
    end
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local seat = seats[slot]
        if seat then
            local player = launch.Players[slot]()
            local known = ServerSync.Seats[slot] or {}
            for _, key in ServerSeatKeys do
                if seat[key] ~= nil and seat[key] ~= known[key] then
                    if player.Human then
                        instance:SendPlayerOptionToServer(player.OwnerID, key, seat[key])
                    else
                        instance:SendAIOptionToServer(player.PlayerName, key, seat[key])
                    end
                end
            end
        end
    end
    ServerSync.Seats = seats

    -- an observer has no team, no army and a start spot below zero, as in the legacy lobby
    local observers = {}
    for index, observer in launch.Observers() or {} do
        observers[observer.OwnerID] = true
        if not ServerSync.Observers[observer.OwnerID] then
            instance:SendPlayerOptionToServer(observer.OwnerID, 'Team', -1)
            instance:SendPlayerOptionToServer(observer.OwnerID, 'Army', -1)
            instance:SendPlayerOptionToServer(observer.OwnerID, 'StartSpot', -index)
        end
    end
    ServerSync.Observers = observers

    local full = FindFreeSlot() == nil
    if full and not ServerSync.Full then
        instance:SendGameFullToServer()
    end
    ServerSync.Full = full
end

--- Host-side: makes the server forget the seated AIs. They get their own names at the launch, and the
--- server, which knows an AI by its name, would count each of them twice.
---@param instance UICustomLobbyInstance
local function ClearServerAIs(instance)
    for slot, seat in table.copy(ServerSync.Seats) do
        if not seat.Human then
            instance:SendClearSlotToServer(slot)
            ServerSync.Seats[slot] = nil
        end
    end
end

--- What the engine hands the discovery service on `GameConfigRequested`, in the legacy lobby's
--- shape (the former lobby's `GameConfigRequested`).
---@param instance UICustomLobbyInstance
---@return table
function BuildGameConfigSummary(instance)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local hostedBy = ''
    local count = 0
    local hostId = CustomLobbyLocalModel.GetSingleton().HostID()
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player then
            if player.Human then
                count = count + 1
            end
            if player.OwnerID == hostId and player.Human then
                hostedBy = player.PlayerName
            end
        end
    end
    -- the browser reads the map and the observers rule out of the options, where the legacy lobby kept
    -- them; without a map it raises an error and shows no games at all
    local options = table.copy(launch.GameOptions() or {})
    options.ScenarioFile = launch.ScenarioFile() or ''
    options.AllowObservers = ObserversAllowed()
    return {
        Options = options,
        HostedBy = hostedBy,
        PlayerCount = count,
        GameName = (CustomLobbySessionModel.GetSingleton().Title() ~= "" and CustomLobbySessionModel.GetSingleton().Title())
            or (instance and instance.GameName) or hostedBy,
        ProductCode = import("/lua/productcode.lua").productCode,
    }
end

--#endregion

--- Whether the setup (map, options, mods, restrictions, presets, auto-balance) is locked: every
--- seated human is ready, so nothing may shift under them (Story 72). The host watching from the
--- observers keeps it open, and so does a lobby without seated humans — the legacy lobby's
--- `RefreshButtonEnabledness`. Reads only model LazyVars, so a LazyVar calling it stays current.
---@return boolean
function OptionsLocked()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local humans = 0
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player and player.Human then
            humans = humans + 1
            if not player.Ready then
                return false
            end
        end
    end
    if humans == 0 then
        return false
    end
    local localId = CustomLobbyLocalModel.GetSingleton().LocalPeerId()
    for _, observer in launch.Observers() or {} do
        if observer.OwnerID == localId then
            return false
        end
    end
    return true
end

--- Host-side guard for the setup intents: while `OptionsLocked`, tells the host why (a local line,
--- not broadcast) and returns true, so the intent stops.
---@param instance UICustomLobbyInstance
---@return boolean
function RefuseWhileLocked(instance)
    if not OptionsLocked() then
        return false
    end
    ProcessSystemNotice(instance, { Text = "Everyone is ready, so the setup is locked. Force a player not ready, or unready yourself, to change it." })
    return true
end

--- The option keys a map declares in its own `_options.lua`.
---@param scenarioFile FileName | false
---@return table<string, true>
local function MapOptionKeys(scenarioFile)
    local keys = {}
    if scenarioFile then
        local catalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
        for _, option in catalog.LoadOptions(scenarioFile) or {} do
            if option.key then
                keys[option.key] = true
            end
        end
    end
    return keys
end

--- Host-side: sets the map's own options to the values they had the last time this map was
--- launched (Story 186). Writes the launch model only; the caller broadcasts. Returns whether
--- anything changed.
---@param scenarioFile FileName | false
---@return boolean
function RestoreMapOptions(scenarioFile)
    local saved = CustomLobbyPresets.GetMapOptions(scenarioFile)
    if not saved then
        return false
    end
    local keys = MapOptionKeys(scenarioFile)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local options = table.copy(launch.GameOptions() or {})
    local changed = false
    for key, value in saved do
        if keys[key] and options[key] ~= value then
            options[key] = value
            changed = true
        end
    end
    if changed then
        CustomLobbyLaunchModel.SetGameOptions(launch, options)
    end
    return changed
end

--- The current values of the map's own options, to save at launch.
---@return table<string, any>
function CurrentMapOptions()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local values = {}
    local options = launch.GameOptions() or {}
    for key in MapOptionKeys(launch.ScenarioFile()) do
        if options[key] ~= nil then
            values[key] = options[key]
        end
    end
    return values
end

--- Every option the lobby has with this map and these mods: its own, the map's and the mods'.
---@param scenarioFile FileName | false
---@param gameMods table<string, true>
---@return ScenarioOption[]
local function OptionSchema(scenarioFile, gameMods)
    local OptionUtil = import("/lua/ui/optionutil.lua")
    local schema = {}
    for _, option in OptionUtil.GetLobbyOptions() do table.insert(schema, option) end
    for _, option in import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua").LoadOptions(scenarioFile) do
        table.insert(schema, option)
    end
    for _, option in OptionUtil.GetModOptions(gameMods) do table.insert(schema, option) end
    return schema
end

--- Host-side: fits the game options to the current map and mods. Options of the previous map or of a
--- mod that was switched off go, new ones start at their default. Writes the launch model only; the
--- caller broadcasts.
function ReconcileOptions()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local schema = OptionSchema(launch.ScenarioFile(), launch.GameMods())
    local current = launch.GameOptions() or {}
    local options = {}
    for _, option in schema do
        options[option.key] = current[option.key]
    end
    options = import("/lua/ui/optionutil.lua").SeedDefaults(schema, options)
    if not table.equal(options, current) then
        CustomLobbyLaunchModel.SetGameOptions(launch, options)
    end
end

--- Host-side: makes `scenarioFile` the lobby's map and tells everyone.
---@param instance UICustomLobbyInstance
---@param scenarioFile FileName
local function SetMap(instance, scenarioFile)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local changed = scenarioFile ~= launch.ScenarioFile()
    CustomLobbyLaunchModel.SetScenario(launch, scenarioFile)
    if changed then
        -- this map's own options as they were at its last launch (BroadcastLaunchInfo below sends them)
        RestoreMapOptions(scenarioFile)
        ReconcileOptions()
        -- the old map's "missing map" flags no longer apply; peers re-report for the new map (L141)
        if ClearBadMapFlags() then
            BroadcastPlayers(instance)
        end
    end

    -- size the lobby room to the map's start spots, so all of its slots show (capped at MaxSlots)
    if SizeSlotsToScenario(instance) then
        BroadcastSessionState(instance)
        BroadcastPlayers(instance)
    end

    BroadcastLaunchInfo(instance)

    -- an AI's rating depends on the map size
    RefreshAIRatingsAndBroadcast(instance)

    -- announce only a real map change (re-selecting the same map is a no-op for the derived state)
    if changed then
        -- the scenario derived model resolved the new map synchronously (its observer fired on the Set)
        local scenario = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua").GetScenario()
        BroadcastSystemNotice(instance, "Host changed the map to " .. ((scenario and scenario.Name) or "a new map") .. ".")
    end
end

--- The host picks the scenario (map). Host-only — backs the map-select dialog and a
--- `/map <name>` chat command. Sets the scenario in the launch model, sizes the lobby room to the
--- map's start spots, and broadcasts both; the map preview / unit-cap react to the new `ScenarioFile`.
---@param scenarioFile FileName
function RequestSetScenario(scenarioFile)
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can change the map")
        return
    end
    if RefuseWhileLocked(instance) then
        return
    end

    SetMap(instance, scenarioFile)
end

--- The host sets the active sim mods. Host-only — backs the mod-select dialog. Sets `GameMods`
--- in the launch model and broadcasts the launch config so every peer sees the same sim mods.
--- UI mods are per-peer and handled locally by the dialog, never here.
---@param gameMods table<string, true>
function RequestSetGameMods(gameMods)
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can change the game mods")
        return
    end
    if RefuseWhileLocked(instance) then
        return
    end

    gameMods = FilterModsToPeers(instance, gameMods)

    local launch = CustomLobbyLaunchModel.GetSingleton()
    -- a set (uuid -> true): table.equal is order-independent, matching the mods derived model's dedup
    local changed = not table.equal(gameMods, launch.GameMods())
    CustomLobbyLaunchModel.SetGameMods(launch, gameMods)
    if changed then
        ReconcileOptions()
    end
    BroadcastLaunchInfo(instance)
    if changed then
        BroadcastSystemNotice(instance, "Host changed the game mods (" .. table.getsize(gameMods) .. " active).")
    end
end

--- The host sets the unit restrictions. Host-only — backs the unit-select dialog and a
--- `/restrict <key>` chat command. Stores the preset-key list in the launch model and broadcasts,
--- so every peer sees the same restrictions. The keys are folded into the launch config's
--- `GameOptions.RestrictedCategories` at launch (`BuildGameConfiguration`); the sim expands them.
---@param keys string[]
function RequestSetRestrictions(keys)
    local instance = LobbyInstance
    if not instance then
        WARN("CustomLobby: RequestSetRestrictions ignored — no lobby instance (UI-only, or the "
            .. "controller was hot-reloaded; re-host to restore it)")
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can change the unit restrictions")
        return
    end
    if RefuseWhileLocked(instance) then
        return
    end

    local launch = CustomLobbyLaunchModel.GetSingleton()
    -- key the lists into sets so table.equal is order-independent (restrictions is a list, unlike the
    -- mods/options keyed tables) — a mere reorder of the same keys is not a change
    local changed = not table.equal(KeySet(keys), KeySet(launch.Restrictions()))
    CustomLobbyLaunchModel.SetRestrictions(launch, keys)
    LOG("CustomLobby: restrictions set (" .. table.getn(keys) .. ")")
    BroadcastLaunchInfo(instance)
    if changed then
        BroadcastSystemNotice(instance, "Host changed the unit restrictions (" .. table.getn(keys) .. ").")
    end
end

--- The host sets the game options. Host-only — backs the options dialog. Replaces the whole
--- `GameOptions` value table in the launch model and broadcasts so every peer sees the same
--- options. The dialog already seeds defaults + drops stale keys, so this is the reconciled set.
---@param options table
---@param wasReset? boolean   # the dialog's Reset was used: everyone is set not ready (Story L84)
function RequestSetGameOptions(options, wasReset)
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can change the game options")
        return
    end
    if RefuseWhileLocked(instance) then
        return
    end

    local launch = CustomLobbyLaunchModel.GetSingleton()
    -- compare the value tables (matching the options derived model's publish dedup); a no-op apply
    -- (the host opened the dialog and clicked OK without changing anything) announces nothing
    local changed = not table.equal(options, launch.GameOptions())
    CustomLobbyLaunchModel.SetGameOptions(launch, options)
    BroadcastLaunchInfo(instance)
    -- the AI cheat / build multipliers and omni vision move an AI's rating
    RefreshAIRatingsAndBroadcast(instance)
    if changed then
        BroadcastSystemNotice(instance, "Host changed the game options.")
    end
    if wasReset then
        UnreadyEveryone(instance, "Host reset the game options: everyone is set to not ready.")
    end
end

--- The host changes one game option, straight from the lobby's list. Host-only, like the dialog's whole table.
---@param key string
---@param value any
function RequestSetGameOption(key, value)
    local options = table.copy(CustomLobbyLaunchModel.GetSingleton().GameOptions())
    options[key] = value
    RequestSetGameOptions(options)
end

--- The host resets every game option to its default. Host-only — backs the lobby's "Reset
--- options" button. Derives the current option schema (lobby + scenario + mods) and seeds the
--- defaults, then broadcasts, so it reconciles to exactly the options the current map/mods define.
function RequestResetGameOptions()
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can reset the game options")
        return
    end
    if RefuseWhileLocked(instance) then
        return
    end

    local OptionUtil = import("/lua/ui/optionutil.lua")
    local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
    local launch = CustomLobbyLaunchModel.GetSingleton()

    local options = {}
    for _, option in OptionUtil.GetLobbyOptions() do
        table.insert(options, option)
    end
    for _, option in CustomLobbyMapCatalog.LoadOptions(launch.ScenarioFile()) do
        table.insert(options, option)
    end
    for _, option in OptionUtil.GetModOptions(launch.GameMods()) do
        table.insert(options, option)
    end

    CustomLobbyLaunchModel.SetGameOptions(launch, OptionUtil.SeedDefaults(options, {}))
    BroadcastLaunchInfo(instance)
    RefreshAIRatingsAndBroadcast(instance)
    UnreadyEveryone(instance, "Host reset the game options: everyone is set to not ready.")
end

--- Host-side: sets every seated human but the host not ready and tells the lobby why. A reset of the
--- options changes the game under everyone, so their earlier "ready" no longer holds (Story L84).
---@param instance UICustomLobbyInstance
---@param notice string
function UnreadyEveryone(instance, notice)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local hostId = CustomLobbyLocalModel.GetSingleton().LocalPeerId()
    local changed = false
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player and player.Human and player.Ready and player.OwnerID ~= hostId then
            local copy = table.copy(player)
            copy.Ready = false
            CustomLobbyLaunchModel.SetPlayer(launch, slot, copy)
            changed = true
        end
    end
    if changed then
        BroadcastPlayers(instance)
        BroadcastSystemNotice(instance, notice)
    end
end

-------------------------------------------------------------------------------
--#region Launch

--- Whether the game options allow observers. An unset value (the options dialog was never opened)
--- counts as the option's default, which is what the game launches with.
---@return boolean
function ObserversAllowed()
    local OptionUtil = import("/lua/ui/optionutil.lua")
    local values = CustomLobbyLaunchModel.GetSingleton().GameOptions() or {}
    for _, option in OptionUtil.GetLobbyOptions() do
        if option.key == 'AllowObservers' then
            local allowed = OptionUtil.GetCurrentValueKey(option, values)
            return allowed ~= false and allowed ~= 'false'
        end
    end
    return true
end

--- The first pair of important peers without a connection, as a reason, or nil when they are fully
--- meshed (Story 132). Important are the seated humans, plus the observers when observers are
--- allowed, as in the legacy lobby's `EveryoneHasEstablishedConnections`. Every peer other than us
--- must report (engine `EstablishedPeers`, the local model's `PeerConnections`) a connection to every
--- other important peer, us included.
---@param important UILobbyPeerId[]
---@param localId UILobbyPeerId
---@return string | nil
local function MissingConnectionReason(important, localId)
    local connections = CustomLobbyLocalModel.GetSingleton().PeerConnections()
    for _, id in important do
        if id ~= localId then
            local row = connections[id] or {}
            local reached = {}
            for _, other in row do
                reached[tostring(other)] = true
            end
            for _, other in important do
                if other ~= id and not reached[tostring(other)] then
                    return FindNameForOwner(id) .. " is not connected to " .. FindNameForOwner(other) .. " yet"
                end
            end
        end
    end
    return nil
end

--- Why the game can't launch right now, or nil when it can. Requires at least one seated player,
--- a selected map, every human to be ready (the host as well, which shows the others that it is there; only an
--- offline game goes without), the observer rule, and a full mesh between the important peers.
---
--- Reads only model LazyVars, so a LazyVar whose function calls this re-evaluates on its own when
--- readiness, seats, observers, options or connections change; the action bar shows it that way.
---@return string | nil
function LaunchBlockReason()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local localModel = CustomLobbyLocalModel.GetSingleton()
    local localId = localModel.LocalPeerId()
    local singlePlayer = localModel.SinglePlayer()
    local othersReady = true
    local seated = 0
    local important = {}
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player then
            seated = seated + 1
            if player.Human then
                if not player.Ready and not singlePlayer then
                    if player.OwnerID == localId then
                        return "you are not ready"
                    end
                    othersReady = false
                end
                table.insert(important, player.OwnerID)
            end
        end
    end
    if seated == 0 then
        return "no players are seated"
    end
    if not othersReady then
        return "not everyone is ready"
    end
    if not launch.ScenarioFile() then
        return "no map is selected"
    end
    if not import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua").GetScenarioVar()() then
        return "the map is not installed"
    end
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player and player.BadMap then
            return player.PlayerName .. " does not have the map"
        end
    end

    -- with observers disallowed only the host watching blocks: the others are removed at launch,
    -- after the host confirms (RequestLaunch), as in the legacy lobby (Story 63)
    local observersAllowed = ObserversAllowed()
    for _, observer in launch.Observers() or {} do
        if not observersAllowed then
            if observer.OwnerID == localId then
                return "the host must take a slot while observers are not allowed"
            end
        elseif observer.BadMap then
            return observer.PlayerName .. " does not have the map"
        elseif not table.find(important, observer.OwnerID) then
            table.insert(important, observer.OwnerID)
        end
    end

    return MissingConnectionReason(important, localId)
end

--- Penguin auto-balance at launch (`TeamSpawn = penguin_autobalance`): re-seats the players by the
--- best balance the auto-balance preview would offer (the legacy lobby clicked its auto-balance
--- button here). Needs a two-sided AutoTeams mode with resolved sides; otherwise the players spawn as
--- seated. Locked seats stay put, as in the preview. Returns the re-keyed payload.
---@param playerOptions table<number, UICustomLobbyPlayer>
---@return table<number, UICustomLobbyPlayer>
local function ApplyPenguinBalance(playerOptions)
    local CustomLobbySlotsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyslotsderivedmodel.lua")
    local CustomLobbyBalancer = import("/lua/ui/lobby/customlobby/customlobbybalancer.lua")

    local teams = CustomLobbySlotsDerivedModel.GetTeams()
    if not (teams and teams.Mode and teams.Resolved and CustomLobbyRules.IsPositionalMode(teams.Mode)) then
        WARN("CustomLobby: penguin auto-balance needs a positional AutoTeams mode (top/bottom, left/right, odd/even); spawning as seated")
        return playerOptions
    end
    local plan = CustomLobbyBalancer.BuildPlan(CustomLobbySlotsDerivedModel.GetSlots(), teams, nil, 1)[1]
    if not plan then
        return playerOptions
    end

    local byOwner = {}
    for _, options in playerOptions do
        byOwner[options.OwnerID] = options
    end
    local balanced = {}
    for slot, ownerId in CustomLobbyBalancer.ToArrangement(plan) do
        local options = byOwner[ownerId]
        if not options then
            WARN("CustomLobby: penguin auto-balance doesn't match the seated players; spawning as seated")
            return playerOptions
        end
        options.StartSpot = slot
        balanced[slot] = options
    end
    if table.getsize(balanced) ~= table.getsize(playerOptions) then
        WARN("CustomLobby: penguin auto-balance doesn't match the seated players; spawning as seated")
        return playerOptions
    end
    return balanced
end

--- Applies the AutoTeams mode and the TeamSpawn mode to the launch payload, the legacy lobby's
--- `AssignAutoTeams` + `AssignRandomStartSpots`:
---   * AutoTeams decides the team of a spot — by its position for top/bottom, left/right and
---     odd/even, by the host's map-marker choice for manual (unset = no team); with none, each player
---     keeps the team they picked;
---   * TeamSpawn then deals the players to the open spots (see CustomLobbySpawns): random or
---     balanced, the teams renumbered from the spot groups. Fixed and penguin leave the seating.
--- Writes the match quality and the sim's random position groups into `gameOptions`. Returns the
--- payload re-keyed by the seat each player spawns at.
---@param playerOptions table<number, UICustomLobbyPlayer>
---@param gameOptions table
---@return table<number, UICustomLobbyPlayer>
local function ApplyTeamsAndSpawns(playerOptions, gameOptions)
    local CustomLobbySpawns = import("/lua/ui/lobby/customlobby/customlobbyspawns.lua")
    local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local session = CustomLobbySessionModel.GetSingleton()

    local autoTeams = gameOptions.AutoTeams or 'none'

    -- players vs AI: split by player type, not position — all humans on team 1, all AIs on team 2
    -- (backend numbering: team 1 -> 2, team 2 -> 3). Spots are kept (no positional dealing).
    if autoTeams == 'pvsai' then
        for _, options in playerOptions do
            options.Team = options.Human and 2 or 3
        end
        return playerOptions
    end

    local binaryMode = CustomLobbyRules.AutoTeamMode(gameOptions)
    local resolver, resolved = nil, false
    if binaryMode then
        resolver, resolved = CustomLobbyRules.BuildSideResolver(binaryMode, CustomLobbyScenarioDerivedModel.GetScenario())
    end
    local manualTeams = launch.AutoTeams()
    local spotsDecideTeams = binaryMode or autoTeams == 'manual'

    --- The team a spot plays for under the AutoTeams mode, or nil when the mode doesn't decide it.
    local function TeamOfSpot(spot)
        if binaryMode then
            local side = resolved and resolver(spot)
            if side == 1 or side == 2 then
                return side + 1     -- backend numbering: side 1 -> team 2, side 2 -> team 3
            end
            return nil
        elseif autoTeams == 'manual' then
            return manualTeams[spot] or 1
        end
        return nil
    end

    -- the teams for a fixed spawn
    for _, options in playerOptions do
        local team = TeamOfSpot(options.StartSpot)
        if team then
            options.Team = team
        end
    end

    local teamSpawn = gameOptions.TeamSpawn or 'fixed'
    if not CustomLobbySpawns.MovesPlayers(teamSpawn) then
        return playerOptions
    end

    -- the open spots and the team each belongs to: decided by the spot, or with AutoTeams off by its
    -- occupant's pick (an empty spot then deals nobody)
    local closed = session.ClosedSlots()
    local spots = {}
    for spot = 1, session.SlotCount() do
        if not closed[spot] then
            local team
            if spotsDecideTeams then
                team = TeamOfSpot(spot)
            else
                team = playerOptions[spot] and playerOptions[spot].Team
            end
            if team ~= nil then
                table.insert(spots, { Spot = spot, Team = team, Group = spotsDecideTeams and team or 1 })
            end
        end
    end

    -- every seated player has to sit on a dealable spot (a positional mode needs the map's start
    -- positions); otherwise keep the seating rather than drop someone
    local dealable = {}
    for _, spot in spots do
        dealable[spot.Spot] = true
    end
    local players = {}
    for slot, options in playerOptions do
        if not dealable[slot] then
            WARN("CustomLobby: cannot resolve the " .. teamSpawn .. " spawn (seat " .. slot .. " has no team); spawning as seated")
            return playerOptions
        end
        table.insert(players, { Slot = slot, Mean = options.MEAN or 1500, Dev = options.DEV or 500 })
    end

    local result = CustomLobbySpawns.Resolve(teamSpawn, spots, players)
    if not result then
        return playerOptions
    end

    local dealt = {}
    for _, move in result.Moves do
        local options = playerOptions[move.player]
        options.StartSpot = move.slot
        options.Team = move.team + 1
        dealt[move.slot] = options
    end
    if table.getsize(dealt) ~= table.getsize(playerOptions) then
        WARN("CustomLobby: the " .. teamSpawn .. " spawn left a player without a spot; spawning as seated")
        return playerOptions
    end

    gameOptions.Quality = result.Quality
    gameOptions.RandomPositionGroups = result.PositionGroups
    return dealt
end

--- The number of sides in a launch payload: each distinct team, and every "no team" player on its own.
---@param playerOptions table<number, UICustomLobbyPlayer>
---@return number
local function CountSides(playerOptions)
    local teams, sides = {}, 0
    for _, options in playerOptions do
        if options.Team == 1 or not options.Team then
            sides = sides + 1
        elseif not teams[options.Team] then
            teams[options.Team] = true
            sides = sides + 1
        end
    end
    return sides
end

--- Builds the engine launch configuration from the launch model — mirrors the autolobby's
--- `LaunchThread` and the legacy lobby's `LaunchGame`:
---   * `GameOptions`: the host's values with lobby/scenario/mod defaults seeded over them, plus the
---     scenario file and the ratings / clan-tag tables (sim + UI read those there);
---   * `PlayerOptions`: the seated players (fresh copies; a random faction resolved to a concrete
---     one), keyed by slot, with army numbers assigned in slot order and pushed to the server;
---   * `GameMods` + `Observers` straight off the model.
---@param instance UICustomLobbyInstance
---@return UILobbyLaunchConfiguration
local function BuildGameConfiguration(instance)
    local OptionUtil = import("/lua/ui/optionutil.lua")
    local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
    local Factions = import("/lua/factions.lua").Factions
    local factionCount = table.getn(Factions)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    -- the scenario's per-spot faction availability (nil info → no restriction anywhere)
    local launchScenario = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua").GetScenario()
    local scenarioInfo = launchScenario and launchScenario.Info or false

    -- the full option set: the host's chosen values, with defaults seeded for anything unset
    local schema = OptionSchema(launch.ScenarioFile(), launch.GameMods())
    local gameOptions = OptionUtil.SeedDefaults(schema, launch.GameOptions())
    gameOptions.ScenarioFile = launch.ScenarioFile()
    -- the unit restrictions live in their own launch-model field (so the options dialog can't wipe
    -- them); fold them in here as the preset-key array the sim expands (see simInit.lua)
    gameOptions.RestrictedCategories = launch.Restrictions() or {}

    -- a value left behind by a mod that is no longer active must not reach the game (FAForever/fa
    -- #7057 for the legacy lobby): drop every key that only an inactive installed mod declares. The
    -- lobby's own options and the map's are always kept.
    local keep = {}
    for _, option in schema do
        keep[option.key] = true
    end
    local allUids = {}
    for uid in import("/lua/mods.lua").AllMods() do
        allUids[uid] = true
    end
    for _, group in OptionUtil.GetModOptionsByMod(allUids) do
        for _, option in group.options do
            if option.key and not keep[option.key] and gameOptions[option.key] ~= nil then
                SPEW("CustomLobby: dropping option " .. option.key .. " of inactive mod " .. tostring(group.name))
                gameOptions[option.key] = nil
            end
        end
    end

    -- seated players (fresh copies; random faction resolved to a concrete one)
    local playerOptions = {}
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player then
            local options = table.copy(player)
            options.StartSpot = options.StartSpot or slot
            -- resolve the faction multi-select to one concrete faction: pick uniformly from the
            -- player's chosen set, first restricted to what the map allows at this start spot (per-map
            -- faction availability — the spot may have changed since the player picked, so this is the
            -- authoritative guard). A one-element set is that faction, a multi-element set is the
            -- random pick. Fall back to the legacy single-Faction-or-random when no set is present.
            local chosen = options.Factions
            local mapAllowed = CustomLobbyRules.AllowedFactions(scenarioInfo, options.StartSpot)
            if mapAllowed then
                chosen = IntersectFactions(chosen, mapAllowed)
            end
            if chosen and table.getn(chosen) > 0 then
                options.Faction = chosen[Random(1, table.getn(chosen))]
            elseif mapAllowed then
                options.Faction = mapAllowed[Random(1, table.getn(mapAllowed))]
            elseif (options.Faction or factionCount + 1) > factionCount then
                options.Faction = Random(1, factionCount)
            end
            options.Factions = nil   -- launch payload carries the resolved single faction only
            playerOptions[slot] = options
        end
    end

    -- where everyone spawns and with whom: penguin auto-balance re-seats first, then the AutoTeams
    -- mode decides each spot's team, then the TeamSpawn mode may deal the players to other spots
    if gameOptions.TeamSpawn == 'penguin_autobalance' then
        playerOptions = ApplyPenguinBalance(playerOptions)
    end
    playerOptions = ApplyTeamsAndSpawns(playerOptions, gameOptions)

    -- a game needs two sides to fight, unless it is a sandbox: a lone player (a skirmish against
    -- nobody, or everyone on one team) plays it as a sandbox, as the legacy lobby did. The lobby
    -- option itself is untouched.
    if gameOptions.Victory ~= 'sandbox' and CountSides(playerOptions) < 2 then
        SPEW("CustomLobby: Victory changed from " .. tostring(gameOptions.Victory) .. " to sandbox for this launch (fewer than two sides)")
        gameOptions.Victory = 'sandbox'
    end

    -- an adaptive map spawns extra mass at the seats the host closed as "spawn mex"
    local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
    local scenario = CustomLobbyScenarioDerivedModel.GetScenario()
    if scenario and scenario.Info and scenario.Info.AdaptiveMap then
        gameOptions.SpawnMex = table.copy(launch.SpawnMex())
    end

    -- the engine wants the host's peer id on an AI (the lobby gives each AI its own, see the AI region)
    local hostId = CustomLobbyLocalModel.GetSingleton().HostID()
    for _, options in playerOptions do
        if not options.Human then
            options.OwnerID = hostId
            -- re-rate against the options being launched with, as the legacy lobby did
            local rating = AIRatingFields(options.AIPersonality, gameOptions)
            options.PL, options.MEAN, options.DEV = rating.PL, rating.MEAN, rating.DEV
        end
    end

    -- AIs take a name from their (now resolved) faction's pool; the rating and clan tables below are
    -- keyed by player name, so this comes first
    AssignAINames(playerOptions)

    local ratings, clanTags = {}, {}
    for _, options in playerOptions do
        if options.PL then ratings[options.PlayerName] = options.PL end
        if options.PlayerClan then clanTags[options.PlayerName] = options.PlayerClan end
    end
    gameOptions.Ratings = ratings
    gameOptions.ClanTags = clanTags

    local gameMods = {}
    for _, mod in import("/lua/mods.lua").GetGameMods(launch.GameMods()) do
        table.insert(gameMods, mod.uid)
    end

    -- army numbers are assigned in slot order; tell the server each seated player's army settings
    ClearServerAIs(instance)
    local slots = {}
    for slot, _ in playerOptions do
        table.insert(slots, slot)
    end
    table.sort(slots)
    for armyIndex, slot in ipairs(slots) do
        local player = playerOptions[slot]
        if player.Human then
            instance:SendPlayerOptionToServer(player.OwnerID, 'Team', player.Team)
            instance:SendPlayerOptionToServer(player.OwnerID, 'Army', armyIndex)
            instance:SendPlayerOptionToServer(player.OwnerID, 'StartSpot', player.StartSpot)
            instance:SendPlayerOptionToServer(player.OwnerID, 'Faction', player.Faction)
        else
            -- the server knows an AI by name; an AI's owner id is the host's, so a PlayerOption would
            -- overwrite the host's own army
            instance:SendAIOptionToServer(player.PlayerName, 'Team', player.Team)
            instance:SendAIOptionToServer(player.PlayerName, 'Army', armyIndex)
            instance:SendAIOptionToServer(player.PlayerName, 'StartSpot', player.StartSpot)
            instance:SendAIOptionToServer(player.PlayerName, 'Faction', player.Faction)
        end
    end

    return {
        -- only the uids, in the order the mods load: every peer looks up its own copy (see LaunchWith)
        GameMods = gameMods,
        GameOptions = gameOptions,
        PlayerOptions = playerOptions,
        Observers = launch.Observers(),
    }
end

-- The "Random Map" option: the map is drawn when the host launches. Everyone must have it, and the
-- lobby doesn't know what the others have installed, so the host sends a shuffled selection and takes
-- the first map that nobody lacks.

--- How many maps the host asks the others about.
local RandomMapCandidates = 60

--- How long the host waits for their answers, in seconds.
local RandomMapTimeout = 5

-- The answers to the running draw are the instance's `RandomMapAnswers`: peer id -> set of map files that peer has. They
-- end with the lobby, as the draw does: left over, they would keep the next lobby from launching.

--- The maps a draw may choose from, in random order: another map than the current one, with every
--- taken seat.
---@param official boolean   # only the maps that came with the game
---@return FileName[]
local function RandomMapPool(official)
    local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local lastSeat = 0
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        if launch.Players[slot]() then
            lastSeat = slot
        end
    end
    local current = string.lower(launch.ScenarioFile() or "")
    local pool = {}
    for _, scenario in CustomLobbyMapCatalog.GetScenarios() do
        if table.getsize(scenario.Configurations.standard.teams[1].armies) >= lastSeat
            and string.lower(scenario.file) ~= current
            and (not official or CustomLobbyMapCatalog.IsOfficial(scenario)) then
            table.insert(pool, Random(1, table.getn(pool) + 1), scenario.file)
        end
    end
    return pool
end

--- The host switches to a random installed map that has a seat for every player. Host-only — backs the
--- "random map" tool. Unlike the "Random Map" option it picks right away, so everyone sees the map.
function RequestRandomMap()
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can change the map")
        return
    end
    if RefuseWhileLocked(instance) then
        return
    end

    instance.Trash:Add(ForkThread(function()
        local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
        CustomLobbyMapCatalog.EnsureLoaded()
        while not CustomLobbyMapCatalog.IsLoaded() do
            WaitSeconds(0.1)
        end
        local file = RandomMapPool(false)[1]
        if file then
            RequestSetScenario(file)
        end
    end))
end

--- Everyone in the lobby but us.
---@return UILobbyPeerId[]
local function OtherPeople()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local localId = CustomLobbyLocalModel.GetSingleton().LocalPeerId()
    local people = {}
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player and player.Human and player.OwnerID ~= localId then
            table.insert(people, player.OwnerID)
        end
    end
    for _, observer in launch.Observers() or {} do
        if observer.OwnerID ~= localId then
            table.insert(people, observer.OwnerID)
        end
    end
    return people
end

--- The first map of `pool` that all of `people` have, or nil while an answer is missing or when there
--- is no such map.
---@param pool FileName[]
---@param people UILobbyPeerId[]
---@param answers table<UILobbyPeerId, table<FileName, true>>
---@return FileName | nil
local function CommonMap(pool, people, answers)
    for _, person in people do
        if not answers[person] then
            return nil
        end
    end
    for _, file in pool do
        local common = true
        for _, person in people do
            common = common and answers[person][file]
        end
        if common then
            return file
        end
    end
    return nil
end

--- Draws a map and launches it.
---@param instance UICustomLobbyInstance
---@param official boolean
local function RandomMapThread(instance, official)
    local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
    CustomLobbyMapCatalog.EnsureLoaded()
    while not CustomLobbyMapCatalog.IsLoaded() do
        WaitSeconds(0.1)
    end

    local people = OtherPeople()
    local pool = RandomMapPool(official)
    while table.getn(pool) > RandomMapCandidates do
        table.remove(pool)
    end
    if table.getn(people) > 0 then
        instance:BroadcastData({ Type = 'RequestInstalledMaps', Maps = pool })
    end

    local answers = instance.RandomMapAnswers
    local deadline = GetSystemTimeSeconds() + RandomMapTimeout
    local file = CommonMap(pool, people, answers)
    while not file and GetSystemTimeSeconds() < deadline and table.getsize(answers) < table.getn(people) do
        WaitSeconds(0.1)
        file = CommonMap(pool, people, answers)
    end
    instance.RandomMapAnswers = nil

    if not file then
        BroadcastSystemNotice(instance, "No random map found that everyone has.")
        return
    end
    -- somebody may have left or cancelled ready meanwhile
    local reason = LaunchBlockReason()
    if reason then
        ProcessSystemNotice(instance, { Text = "Not launched: " .. reason .. "." })
        return
    end
    SetMap(instance, file)
    RequestLaunch(true, true)
end

--- Host-side: draws the map of the "Random Map" option, then launches. Does nothing while a draw runs.
---@param instance UICustomLobbyInstance
---@param official boolean
function StartRandomMapPick(instance, official)
    if not instance.RandomMapAnswers then
        instance.RandomMapAnswers = {}
        instance.Trash:Add(ForkThread(RandomMapThread, instance, official))
    end
end

--- A client tells the host which of its candidates it has.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbyRequestInstalledMapsMessage
function ProcessRequestInstalledMaps(instance, data)
    local installed = {}
    for _, file in data.Maps do
        if DiskGetFileInfo(file) then
            installed[file] = true
        end
    end
    instance:SendData(data.SenderID, { Type = 'ReportInstalledMaps', Maps = installed })
end

--- The host notes a client's answer.
---@param instance UICustomLobbyInstance
---@param data UICustomLobbyReportInstalledMapsMessage
function ProcessReportInstalledMaps(instance, data)
    if instance.RandomMapAnswers then
        instance.RandomMapAnswers[data.SenderID] = data.Maps
    end
end

--- The host launches the game. Host-only — backs the Launch button. Validates readiness, builds
--- the launch configuration, broadcasts it so every peer launches with the same config, then
--- launches locally. The engine takes over from here (see `OnGameLaunched`).
---
--- The action bar disables the button and shows `LaunchBlockReason` reactively; the check here
--- stays as the backstop for a chat command or a stale click.
--- (The binary AutoTeams modes now resolve team-from-position in `BuildGameConfiguration`; the
--- remaining AutoTeams work — the `manual` marker mode and the spawn-variant resolution — is the
--- broader USER_STORIES § H slice.)
---@param observersConfirmed? boolean    # the host agreed to remove the observers (see below)
---@param mapPicked? boolean             # the "Random Map" option has already chosen the map
function RequestLaunch(observersConfirmed, mapPicked)
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can launch the game")
        return
    end

    local reason = LaunchBlockReason()
    if reason then
        WARN("CustomLobby: cannot launch — " .. reason)
        return
    end

    -- observers while they are not allowed: ask once, then remove them and launch (Story 63; the
    -- legacy lobby's "Launching will kick observers" prompt)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local observers = launch.Observers() or {}
    if not ObserversAllowed() and table.getn(observers) > 0 then
        if not observersConfirmed then
            TrackDialog(CustomLobbyQuestion.Ask(
                "Observers are not allowed in this game. Launching removes the " .. table.getn(observers)
                    .. " observer(s) from the lobby. Continue?",
                "<LOC tooltipui0173>Launch Game", function() RequestLaunch(true) end,
                "<LOC _Cancel>Cancel"))
            return
        end
        for _, observer in table.copy(observers) do
            pcall(instance.EjectPeer, instance, observer.OwnerID, "KickedByHost")
            CustomLobbyLaunchModel.RemoveObserver(launch, observer.OwnerID)
        end
        BroadcastPlayers(instance)
    end

    if not mapPicked then
        local choice = (launch.GameOptions() or {}).RandomMap or 'Off'
        if choice ~= 'Off' then
            StartRandomMapPick(instance, choice == 'Official')
            return
        end
    end

    local gameConfiguration = BuildGameConfiguration(instance)

    -- resend the whole setup, with the resolved options, so the server records exactly what
    -- launches, as the legacy lobby did
    SyncLaunchInfoToServer(instance, true, gameConfiguration.GameOptions)

    instance:BroadcastData({ Type = 'LaunchGame', GameConfig = gameConfiguration })
    LaunchWith(instance, gameConfiguration)
end

--#endregion

-------------------------------------------------------------------------------
--#region Setup presets (save / load named setup snapshots; § O)
--
-- Persistence is in CustomLobbyPresets (pure prefs). Capturing the live launch state into a
-- snapshot and applying one back touch the synced model + network, so they live here (the host
-- is the only writer). A preset is **setup-only** — scenario / game options / sim mods /
-- restrictions. Players, observers and the (not-yet-applied) auto-teams / spawn-mex are
-- intentionally left out: a preset reconfigures a lobby, it doesn't restore a roster. The rehost
-- reseat (§ O.4) has its own capture, `BuildRosterSnapshot`, saved apart from these presets.

--- Reads the current launch state into a plain serializable setup snapshot. Used both by the
--- save-preset intent and the launch auto-save. Pure read — never mutates the model.
---@return UICustomLobbySetupSnapshot
function BuildSetupSnapshot()
    local launch = CustomLobbyLaunchModel.GetSingleton()

    -- per-player Ratings / ClanTags are stamped fresh at launch; drop them from the saved options
    local options = table.deepcopy(launch.GameOptions())
    options.Ratings = nil
    options.ClanTags = nil

    return {
        ScenarioFile = launch.ScenarioFile(),
        GameOptions = options,
        GameMods = table.deepcopy(launch.GameMods()),
        Restrictions = table.deepcopy(launch.Restrictions()),
    }
end

--- The mods of a preset that are still installed here, telling the lobby which are not.
---@param instance UICustomLobbyInstance
---@param gameMods table<string, true> | nil
---@return table<string, true>
local function InstalledModsOf(instance, gameMods)
    local all = import("/lua/mods.lua").AllMods()
    local kept, missing = {}, {}
    for uid in gameMods or {} do
        if all[uid] then
            kept[uid] = true
        else
            table.insert(missing, uid)
        end
    end
    if table.getn(missing) > 0 then
        BroadcastSystemNotice(instance, "Not enabled, the host lacks it: " .. table.concat(missing, ", ") .. ".")
    end
    return kept
end

--- Host-side: applies a setup snapshot to the launch model and broadcasts it. Sets the scenario
--- (re-sizing the lobby room), sim mods and restrictions, then reconciles the game options against
--- the now-current scenario+mods (drop stale keys, seed defaults) — the same reconcile the options
--- dialog / reset use — and broadcasts once. Players, observers and auto-teams / spawn-mex are left
--- untouched (a preset is setup-only — see the region note). Mirrors the legacy `ApplyGameSettings`
--- → single `UpdateGame`.
---@param setup UICustomLobbySetupSnapshot
---@param keepMap? boolean   # keep the lobby's current map; apply only options / mods / restrictions (Story L176)
function ApplySetup(setup, keepMap)
    local instance = LobbyInstance
    if not instance then
        WARN("CustomLobby: ApplySetup ignored — no lobby instance (UI-only, or the controller was "
            .. "hot-reloaded; re-host to restore it)")
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can load a setup preset")
        return
    end
    if RefuseWhileLocked(instance) then
        return
    end

    if not setup then
        WARN("CustomLobby: ApplySetup ignored — empty setup")
        return
    end

    local launch = CustomLobbyLaunchModel.GetSingleton()
    local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")

    -- scenario first: it sizes the lobby room and drives the option schema below. With `keepMap` the
    -- lobby's map stays, and the option schema below is the current map's
    local scenario = setup.ScenarioFile or false
    if keepMap then
        scenario = launch.ScenarioFile()
    end
    -- the host might not have the preset's / rehost's map installed; fall back to the default map so the
    -- lobby isn't stuck on an unloadable scenario, as the legacy lobby did (Story L141)
    if scenario and type(CustomLobbyMapCatalog.LoadInfo(scenario)) ~= "table" then
        BroadcastSystemNotice(instance, "The saved map isn't installed; using the default map instead.")
        scenario = import("/lua/ui/uiutil.lua").defaultScenario
    end
    -- on the same map the flags stay: a peer reports a map it lacks only once
    local mapChanged = scenario ~= launch.ScenarioFile()
    CustomLobbyLaunchModel.SetScenario(launch, scenario)
    if mapChanged and ClearBadMapFlags() then
        BroadcastPlayers(instance)
    end
    if not keepMap and SizeSlotsToScenario(instance) then
        BroadcastSessionState(instance)
        BroadcastPlayers(instance)
    end

    -- a preset's mods meet the same rule as the mod dialog's: none a connected peer lacks
    CustomLobbyLaunchModel.SetGameMods(launch, FilterModsToPeers(instance, InstalledModsOf(instance, setup.GameMods)))
    CustomLobbyLaunchModel.SetRestrictions(launch, setup.Restrictions or {})

    -- reconcile the saved option values against the current scenario+mods schema
    local OptionUtil = import("/lua/ui/optionutil.lua")
    local schema = OptionSchema(scenario, launch.GameMods())
    CustomLobbyLaunchModel.SetGameOptions(launch, OptionUtil.SeedDefaults(schema, setup.GameOptions or {}))

    BroadcastLaunchInfo(instance)
    RefreshAIRatingsAndBroadcast(instance)
end

--- Reads who sits where into a serializable roster (the rehost reseat source). Pure read.
---@return UICustomLobbyRosterSeat[]
function BuildRosterSnapshot()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local roster = {}
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player then
            table.insert(roster, {
                Slot = slot,
                OwnerID = player.OwnerID,
                PlayerName = player.PlayerName,
                Human = player.Human and true or false,
                AIPersonality = player.AIPersonality,
                Factions = table.deepcopy(player.Factions),
                Team = player.Team,
                PlayerColor = player.PlayerColor,
            })
        end
    end
    return roster
end

--- Reads which seats are closed into a serializable table (what a rehost closes again). Pure read.
---@return UICustomLobbyClosedSeats
function BuildClosedSeatsSnapshot()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local session = CustomLobbySessionModel.GetSingleton()
    local spawnMex = launch.SpawnMex()
    local seats = {}
    for slot, closed in session.ClosedSlots() do
        if closed and slot <= session.SlotCount() then
            table.insert(seats, { Slot = slot, SpawnMex = spawnMex[slot] and true or false })
        end
    end
    return { ScenarioFile = launch.ScenarioFile(), Seats = seats }
end

--- Host-side: closes the seats that were closed in the last game, unless somebody sits there now. Does
--- nothing on another map (the last one may not be installed any more), where the numbers mean other spots.
---@param instance UICustomLobbyInstance
---@param last UICustomLobbyClosedSeats | nil
local function RestoreClosedSeats(instance, last)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    if not last or last.ScenarioFile ~= launch.ScenarioFile() then
        return
    end
    local session = CustomLobbySessionModel.GetSingleton()
    local closed, spawnMex = {}, {}
    for _, seat in last.Seats do
        if seat.Slot <= session.SlotCount() and not launch.Players[seat.Slot]() then
            closed[seat.Slot] = true
            spawnMex[seat.Slot] = seat.SpawnMex or nil
        end
    end
    session.ClosedSlots:Set(closed)
    launch.SpawnMex:Set(spawnMex)
    BroadcastSessionState(instance)
    BroadcastLaunchInfo(instance)
end

--- The seat a returning player had in the rehosted game, made free for it: an AI sitting there is
--- removed, and a *different human* squatting there is moved to the observers — exactly as the legacy
--- lobby did (Story L150). Nil when the player wasn't in it, or the seat can't be freed. Broadcasts
--- only the displacement (via `MoveToObserver`); the caller seats the returner and broadcasts that.
---@param instance UICustomLobbyInstance
---@param ownerId UILobbyPeerId
---@return number | nil
function RehostSeatFor(instance, ownerId)
    local slot = instance.RehostSeats[ownerId]
    if not slot then
        return nil
    end
    local occupant = PlayerInSlot(slot)
    if occupant and occupant.OwnerID ~= ownerId then
        if occupant.Human then
            -- the legacy lobby displaced a human in a returning player's old seat to the observers
            MoveToObserver(instance, slot)
        else
            CustomLobbyLaunchModel.ClearPlayer(CustomLobbyLaunchModel.GetSingleton(), slot)
        end
        occupant = PlayerInSlot(slot)
    end
    if occupant or not IsOpenSlot(slot) then
        return nil
    end
    return slot
end

--- The host restores the last launched game: its map, options, mods and restrictions (the reserved
--- `lastGame` preset), its AIs in their seats with their faction / team / colour, its closed seats, and
--- the host's own seat; players who return are put back in their seats as they join (Stories 25, 148, 172). Backs
--- the action bar's Rehost button and the `/rehost` command-line argument the FAF client passes.
function RequestRehost()
    local instance = LobbyInstance
    if not instance then
        WARN("CustomLobby: RequestRehost ignored — no lobby instance")
        return
    end
    local localModel = CustomLobbyLocalModel.GetSingleton()
    if not localModel.IsHost() then
        WARN("CustomLobby: only the host can rehost")
        return
    end
    if RefuseWhileLocked(instance) then
        return
    end

    local setup = CustomLobbyPresets.GetPreset(CustomLobbyPresets.LastGamePresetName)
    if not setup then
        BroadcastSystemNotice(instance, "There is no last game to restore yet.")
        return
    end
    ApplySetup(setup)

    local launch = CustomLobbyLaunchModel.GetSingleton()
    local localId = localModel.LocalPeerId()
    local AITypes = import("/lua/ui/lobby/customlobby/customlobbyaitypes.lua")

    -- a seat closed since then may be somebody's old one; those of the last game are closed at the end
    local lastClosedSeats = CustomLobbyPresets.GetLastClosedSeats()
    if lastClosedSeats and lastClosedSeats.ScenarioFile == launch.ScenarioFile() then
        CustomLobbySessionModel.GetSingleton().ClosedSlots:Set({})
    end

    -- who has a seat now: moving one player back can put another among the observers for a moment
    local roster = CustomLobbyPresets.GetLastRoster()
    local seated = {}
    instance.RehostSeats = {}
    for _, seat in roster do
        if seat.Human then
            instance.RehostSeats[seat.OwnerID] = seat.Slot
            seated[seat.OwnerID] = FindSlotForOwner(seat.OwnerID) and true or nil
        end
    end

    -- the people first: the host starts in the first seat, which may have been an AI's
    for _, seat in roster do
        -- the host, and anyone already here (an in-lobby rehost), moves back now
        if seat.Human and seated[seat.OwnerID] and FindSlotForOwner(seat.OwnerID) ~= seat.Slot then
            local slot = RehostSeatFor(instance, seat.OwnerID)
            if slot then
                TakeSlot(instance, seat.OwnerID, slot)
            end
        end
    end
    for _, seat in roster do
        if not seat.Human then
            local aiType = AITypes.FindAIType(seat.AIPersonality)
            if aiType and IsOpenSlot(seat.Slot) then
                local ai = BuildAIPlayer(aiType, seat.Slot)
                if seat.Factions then
                    ai.Factions = CustomLobbyLaunchModel.NormalizeFactions(seat.Factions)
                    ai.Faction = CustomLobbyLaunchModel.RepresentativeFaction(ai.Factions)
                end
                ai.Team = seat.Team or ai.Team
                if seat.PlayerColor and not IsColorTaken(seat.PlayerColor, seat.Slot) then
                    ai.PlayerColor = seat.PlayerColor
                    ai.ArmyColor = seat.PlayerColor
                end
                CustomLobbyLaunchModel.SetPlayer(launch, seat.Slot, ai)
            end
        end
    end
    BroadcastPlayers(instance)
    RestoreClosedSeats(instance, lastClosedSeats)
    LOG("CustomLobby: rehosted the last game (host " .. tostring(localId) .. ")")
    BroadcastSystemNotice(instance, "Host restored the last game: map, options, mods and seats.")
end

--- Keeps somebody else's lobby as our own last game: map, options, mods, restrictions and seats. We can
--- then host a copy of it, with the FAF client's "Rehost last game" or the Rehost button of a new lobby.
function CopyLobby()
    if not CustomLobbyLaunchModel.GetSingleton().ScenarioFile() then
        return      -- still connecting: there is nothing to copy, and the last game must survive that
    end
    local ok, err = pcall(function()
        CustomLobbyPresets.SavePreset(CustomLobbyPresets.LastGamePresetName, BuildSetupSnapshot())
        CustomLobbyPresets.SaveLastRoster(BuildRosterSnapshot())
        CustomLobbyPresets.SaveLastClosedSeats(BuildClosedSeatsSnapshot())
    end)
    if not ok then
        WARN("CustomLobby: failed to copy the lobby — " .. tostring(err))
    end
    ProcessSystemNotice(LobbyInstance, {
        Text = ok and "Copied this lobby. To host it yourself, leave and choose 'Rehost last game' in the FAF client."
            or "This lobby could not be copied.",
    })
end

--- Saves the current setup under `name` (host-local prefs). Reads the live model, so a client may
--- also capture the host-dictated setup to reuse later; the save itself never mutates the lobby.
---@param name string
function RequestSaveSetupPreset(name)
    if not name or name == "" then
        WARN("CustomLobby: RequestSaveSetupPreset ignored — empty name")
        return
    end
    CustomLobbyPresets.SavePreset(name, BuildSetupSnapshot())
    LOG("CustomLobby: setup preset saved (" .. name .. ")")
end

--- Starts the lobby with the preset picked in the FAF client when hosting: its options, mods and restrictions, on the
--- map picked there. Waits for the lobby to be hosted.
---@param setup UICustomLobbySetupSnapshot
---@param name string
function RequestStartingSetup(setup, name)
    if not (LobbyInstance and CustomLobbyLocalModel.GetSingleton().IsHost()) then
        StartingSetup = { Setup = setup, Name = name }
        return
    end
    ApplySetup(setup, true)
    ProcessSystemNotice(LobbyInstance, { Text = LOCF("<LOC customlobby_0080>The lobby starts with the preset \"%s\".", name) })
end

--- Loads the named setup preset and applies it. Host-only (enforced in `ApplySetup`).
---@param name string
---@param keepMap? boolean   # keep the lobby's current map (Story L176)
function RequestLoadSetupPreset(name, keepMap)
    local setup = CustomLobbyPresets.GetPreset(name)
    if not setup then
        WARN("CustomLobby: no setup preset named " .. tostring(name))
        return
    end
    ApplySetup(setup, keepMap)
    LOG("CustomLobby: setup preset loaded (" .. tostring(name) .. ")")
end

--#endregion

--- The host swaps the contents of two slots. Host-only (a client request isn't
--- offered) — backs a host-side drag/menu and a `/swap <a> <b>` chat command.
---@param slotA number
---@param slotB number
function RequestSwapSlots(slotA, slotB)
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can swap slots")
        return
    end
    SwapSlots(instance, slotA, slotB)
end

--- The host pins or unpins seating. Host-only — backs the slots header's pin button. While
--- pinned, the host rejects client slot-takes (ProcessTakeSlot), so only the host can change
--- who sits where; the host itself is unaffected. Synced via the session-state snapshot.
---@param pinned boolean
function RequestSetSlotsPinned(pinned)
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can pin the slots")
        return
    end

    CustomLobbySessionModel.SetSlotsPinned(CustomLobbySessionModel.GetSingleton(), pinned)
    BroadcastSessionState(instance)
end

--- The longest game title the lobby accepts (the title bar fits about this many characters).
MaxTitleLength = 60

--- Cleans a requested game title the way the FAF server will judge it: one line, single-spaced,
--- trimmed, at most `MaxTitleLength` characters. Returns the clean title, or false and the reason it can't be used —
--- the server silently ignores a non-ASCII or empty title (`game.py` `name` setter), which would
--- leave the lobby showing a name the game list doesn't have.
---@param title string
---@return string | false
---@return string? reason
function CleanTitle(title)
    -- one line, single spaces (a tab or a pasted line break would show as a gap in the game list)
    title = string.gsub(tostring(title or ""), "%s+", " ")
    title = string.gsub(title, "^%s+", "")
    title = string.gsub(title, "%s+$", "")
    if title == "" then
        return false, "A game title can't be empty."
    end
    if string.find(title, "[\128-\255]") then
        return false, "A game title can only use plain (ASCII) letters, digits and punctuation."
    end
    if string.len(title) > MaxTitleLength then
        title = string.sub(title, 1, MaxTitleLength)
    end
    return title
end

--- The host renames the game. Host-only — backs a click on the title bar. The title is lobby-room
--- state (session model): every peer shows it, and the server gets it as `GameOption Title` so the
--- client's game list shows the new name too, as the legacy lobby did (the former lobby's `ShowTitleDialog`).
---@param title string
function RequestSetTitle(title)
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can rename the game")
        return
    end

    local clean, reason = CleanTitle(title)
    if not clean then
        CustomLobbyChatModel.AppendSystem(CustomLobbyChatModel.GetSingleton(), reason)
        return
    end

    local session = CustomLobbySessionModel.GetSingleton()
    if session.Title() == clean then
        return
    end
    instance.HostedTitle = nil      -- from now on the host's own choice, also when it's the old name again
    CustomLobbySessionModel.SetTitle(session, clean)
    BroadcastSessionState(instance)
    SyncTitleToServer(instance)
    BroadcastSystemNotice(instance, "Host renamed the game to \"" .. clean .. "\".")
end

--- The longest rules text.
MaxRulesLength = 100

--- The host sets the game's rules: one line of text that everyone sees in the title's tooltip ("" for none).
--- Host-only — backs a right click on the title (the former lobby's `ShowRuleDialog`).
---@param rules string
function RequestSetRules(rules)
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can set the rules")
        return
    end

    rules = string.gsub(tostring(rules or ""), "%s+", " ")
    rules = string.gsub(rules, "^ ", "")
    rules = string.gsub(rules, " $", "")
    if STR_Utf8Len(rules) > MaxRulesLength then
        rules = STR_Utf8SubString(rules, 1, MaxRulesLength)
    end

    local session = CustomLobbySessionModel.GetSingleton()
    if session.Rules() == rules then
        return
    end
    session.Rules:Set(rules)
    BroadcastSessionState(instance)
    BroadcastSystemNotice(instance, rules ~= "" and ("Rules: " .. rules) or "Host removed the rules.")
end

--- The host locks or unlocks a single seat. Host-only — backs the slot context menu's "Lock in
--- slot" toggle. A locked seat's player is held in place by auto-balance (only the unlocked players
--- are rearranged); see CustomLobbyBalancer. Synced via the session-state snapshot.
---@param slot number
---@param locked boolean
function RequestSetSlotLocked(slot, locked)
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can lock slots")
        return
    end

    CustomLobbySessionModel.SetLocked(CustomLobbySessionModel.GetSingleton(), slot, locked and true or false)
    BroadcastSessionState(instance)
end

--- The host applies a balanced re-seating, after confirming it in the preview. Host-only — backs
--- the auto-balance preview's Apply button. `arrangement` (slot -> ownerId) comes from
--- CustomLobbyBalancer; it only says *where* each player sits, never *what* they are. With auto teams the
--- position decides the team; without them `seatTeams` gives every player the team of their new seat. The
--- whole board is rewritten from one snapshot — read by owner, moved to the target seat — then
--- broadcast once (re-seating via the model directly, not N pairwise swaps).
---@param arrangement table<number, UILobbyPeerId>
---@param locks? table<UILobbyPeerId, boolean>     # the players who are frozen from now on; nil leaves the locks alone
---@param seatTeams? table<number, number>         # slot -> Team
function RequestApplyBalance(arrangement, locks, seatTeams)
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can auto-balance")
        return
    end
    if RefuseWhileLocked(instance) then
        return
    end
    if type(arrangement) ~= 'table' then
        return
    end

    local launch = CustomLobbyLaunchModel.GetSingleton()

    -- snapshot the seated players by owner: lets us move players between seats safely, and validate
    -- the arrangement against who is actually seated *now* (a player may have left since the preview)
    local byOwner = {}
    local seatedCount = 0
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player then
            byOwner[player.OwnerID] = player
            seatedCount = seatedCount + 1
        end
    end

    -- build the target board; bail if the arrangement references someone no longer seated or doesn't
    -- account for exactly the seated players (a stale preview)
    local newPlayers = {}
    local placedCount = 0
    for slot, ownerId in arrangement do
        local source = byOwner[ownerId]
        if not source then
            WARN("CustomLobby: balance arrangement references an unseated player; ignoring")
            return
        end
        local player = table.copy(source)
        player.StartSpot = slot
        player.Ready = not player.Human          -- (re)seating resets a human's readiness, as a manual move does; an AI stays ready
        player.Team = seatTeams and seatTeams[slot] or player.Team
        newPlayers[slot] = player
        placedCount = placedCount + 1
    end
    if placedCount ~= seatedCount then
        WARN("CustomLobby: balance arrangement doesn't match the seated players; ignoring")
        return
    end

    -- write the new occupants and clear any seat that emptied, then broadcast once
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        if newPlayers[slot] then
            CustomLobbyLaunchModel.SetPlayer(launch, slot, newPlayers[slot])
        elseif launch.Players[slot]() then
            CustomLobbyLaunchModel.ClearPlayer(launch, slot)
        end
    end
    BroadcastPlayers(instance)
    if locks then
        -- a lock belongs to the player, so it goes where they went
        local lockedSlots = {}
        for slot, ownerId in arrangement do
            lockedSlots[slot] = locks[ownerId] or nil
        end
        CustomLobbySessionModel.GetSingleton().LockedSlots:Set(lockedSlots)
        BroadcastSessionState(instance)
    end
    BroadcastSystemNotice(instance, "Host balanced the teams.")
end

--- Re-broadcasts the closed slots, then after a short delay opens every one of them. The
--- close→open pulse pushes two fresh session snapshots so a client that drifted out of sync
--- re-renders its closed slots correctly. Host-only — backs the slots header's reopen button.
function RequestReopenClosedSlots()
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can reopen the closed slots")
        return
    end

    local session = CustomLobbySessionModel.GetSingleton()
    local closed = {}
    for slot, isClosed in session.ClosedSlots() do
        if isClosed then
            table.insert(closed, slot)
        end
    end
    if table.empty(closed) then
        return
    end

    instance.Trash:Add(ForkThread(function()
        -- re-assert the closed state to everyone
        BroadcastSessionState(instance)
        WaitSeconds(ReopenClosedSlotsDelay)
        if IsDestroyed(instance) then
            return
        end
        -- then open the slots that were closed
        local opened = table.copy(session.ClosedSlots())
        local spawnMexChanged = false
        for _, slot in closed do
            opened[slot] = nil
            spawnMexChanged = CustomLobbyLaunchModel.SetSpawnMex(CustomLobbyLaunchModel.GetSingleton(), slot, false) or spawnMexChanged
        end
        session.ClosedSlots:Set(opened)
        BroadcastSessionState(instance)
        if spawnMexChanged then
            BroadcastLaunchInfo(instance)
        end
    end))
end

--- The host opens or closes a single slot. Host-only — backs the per-slot close/open button and its
--- context-menu entries. A closed slot has no army at launch (session state, not launched). Closing is
--- only allowed on an empty seat (we don't evict a player by closing under them); opening always works.
---@param slot number
---@param closed boolean
function RequestSetSlotClosed(slot, closed)
    local instance = LobbyInstance
    if not instance then
        return
    end

    local session = CustomLobbySessionModel.GetSingleton()
    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can open or close slots")
        return
    end
    if type(slot) ~= 'number' or slot < 1 or slot > session.SlotCount() then
        return
    end
    -- closing an occupied seat moves its player out first (Story L170): to the first free seat, or,
    -- with none, a human to the observers and an AI out of the lobby — nobody is dropped silently
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local occupant = closed and launch.Players[slot]()
    if occupant then
        CustomLobbySessionModel.SetClosed(session, slot, true)   -- so FindFreeSlot skips this seat
        local target = FindFreeSlot()
        if target then
            local moved = table.copy(occupant)
            moved.StartSpot = target
            if occupant.Human then
                moved.Ready = false   -- a reseat resets readiness, as in TakeSlot; an AI stays ready
            end
            CustomLobbyLaunchModel.ClearPlayer(launch, slot)
            CustomLobbyLaunchModel.SetPlayer(launch, target, moved)
            BroadcastSystemNotice(instance, tostring(occupant.PlayerName) .. " moved to seat " .. target .. ": seat " .. slot .. " was closed.")
        elseif occupant.Human then
            CustomLobbyLaunchModel.ClearPlayer(launch, slot)
            CustomLobbyLaunchModel.AddObserver(launch, occupant)
            BroadcastSystemNotice(instance, tostring(occupant.PlayerName) .. " moved to observers: seat " .. slot .. " was closed.")
        else
            CustomLobbyLaunchModel.ClearPlayer(launch, slot)
            BroadcastSystemNotice(instance, tostring(occupant.PlayerName) .. " removed: seat " .. slot .. " was closed.")
        end
        ClearSlotLock(slot)
        BroadcastPlayers(instance)
    end

    CustomLobbySessionModel.SetClosed(session, slot, closed and true or false)
    BroadcastSessionState(instance)
    -- a plain open / close is never a spawn-mex seat (RequestSetSlotSpawnMex makes one)
    if CustomLobbyLaunchModel.SetSpawnMex(CustomLobbyLaunchModel.GetSingleton(), slot, false) then
        BroadcastLaunchInfo(instance)
    end
end

--- Whether the selected map is an adaptive map (one that can spawn extra mass at a closed seat).
---@return boolean
function IsAdaptiveMap()
    local scenario = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua").GetScenario()
    return (scenario and scenario.Info and scenario.Info.AdaptiveMap) and true or false
end

--- The host closes an empty seat as "spawn mex": on an adaptive map nobody plays there and the map
--- spawns extra mass at it instead. Host-only — backs the slot menu and a right-click on the map
--- marker. Closing is session state, the spawn-mex flag is launched (`GameOptions.SpawnMex`).
---@param slot number
function RequestSetSlotSpawnMex(slot)
    local instance = LobbyInstance
    if not instance then
        WARN("CustomLobby: RequestSetSlotSpawnMex ignored — no lobby instance")
        return
    end

    local session = CustomLobbySessionModel.GetSingleton()
    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can close slots")
        return
    end
    if type(slot) ~= 'number' or slot < 1 or slot > session.SlotCount() then
        return
    end
    if CustomLobbyLaunchModel.GetSingleton().Players[slot]() then
        WARN("CustomLobby: cannot close an occupied slot " .. tostring(slot))
        return
    end
    if not IsAdaptiveMap() then
        WARN("CustomLobby: spawn mex needs an adaptive map")
        return
    end

    CustomLobbySessionModel.SetClosed(session, slot, true)
    CustomLobbyLaunchModel.SetSpawnMex(CustomLobbyLaunchModel.GetSingleton(), slot, true)
    BroadcastSessionState(instance)
    BroadcastLaunchInfo(instance)
end

--- The host steps the team of a spot under the `manual` AutoTeams mode: no team → team 1 → … →
--- team 6 → team 1, as the legacy lobby's marker click did. The seated player (if any) shows the team
--- at once; at launch every spot's team comes from this table. Host-only — backs a click on a map
--- marker while AutoTeams is manual.
---@param slot number
function RequestCycleManualTeam(slot)
    local instance = LobbyInstance
    if not instance then
        WARN("CustomLobby: RequestCycleManualTeam ignored — no lobby instance")
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        return
    end
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local session = CustomLobbySessionModel.GetSingleton()
    if (launch.GameOptions().AutoTeams or 'none') ~= 'manual' then
        return
    end
    if type(slot) ~= 'number' or slot < 1 or slot > session.SlotCount() or session.ClosedSlots()[slot] then
        return
    end

    -- backend numbering: 1 = no team, 2..7 = teams 1..6; the legacy cycle wraps 7 back to 2
    local current = launch.AutoTeams()[slot] or 1
    local team = (current >= 7) and 2 or (current + 1)
    CustomLobbyLaunchModel.SetAutoTeam(launch, slot, team)
    BroadcastLaunchInfo(instance)
    if launch.Players[slot]() then
        CustomLobbyLaunchModel.SetPlayerField(launch, slot, 'Team', team)
        BroadcastPlayers(instance)
    end
end

--- The host marks a ready player as not ready again (e.g. before changing a setting that affects
--- them). Host-only — backs the slot menu. An AI is always ready and is left alone.
---@param slot number
function RequestSetPlayerNotReady(slot)
    local instance = LobbyInstance
    if not instance then
        WARN("CustomLobby: RequestSetPlayerNotReady ignored — no lobby instance")
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can unready players")
        return
    end
    local player = PlayerInSlot(slot)
    if not (player and player.Human and player.Ready) then
        return
    end
    CustomLobbyLaunchModel.SetPlayerField(CustomLobbyLaunchModel.GetSingleton(), slot, 'Ready', false)
    BroadcastPlayers(instance)
    BroadcastSystemNotice(instance, "Host marked " .. (player.PlayerName or "a player") .. " as not ready.")
end

--- The host closes every currently-open empty slot in one go (the "open/close" tool).
--- Occupied and already-closed slots are left as-is; one broadcast for the batch.
function RequestCloseEmptySlots()
    local instance = LobbyInstance
    if not instance then
        return
    end

    local session = CustomLobbySessionModel.GetSingleton()
    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can close slots")
        return
    end

    local launch = CustomLobbyLaunchModel.GetSingleton()
    local closedSlots = table.copy(session.ClosedSlots())
    local changed = false
    for slot = 1, session.SlotCount() do
        if not launch.Players[slot]() and not closedSlots[slot] then
            closedSlots[slot] = true
            changed = true
        end
    end
    if not changed then
        return
    end
    session.ClosedSlots:Set(closedSlots)
    BroadcastSessionState(instance)
end

--- The host closes the empty seats, or opens the closed ones when no seat is open any more. Host-only —
--- the legacy lobby's "open/close" tool.
function RequestToggleEmptySlots()
    for slot = 1, CustomLobbySessionModel.GetSingleton().SlotCount() do
        if IsOpenSlot(slot) then
            RequestCloseEmptySlots()
            return
        end
    end
    RequestReopenClosedSlots()
end

--- The host turns every open seat of an adaptive map into extra mass. Host-only — a right click on the
--- "open/close" tool, as in the legacy lobby.
function RequestSpawnMexOnEmptySlots()
    if not IsAdaptiveMap() then
        return
    end
    for slot = 1, CustomLobbySessionModel.GetSingleton().SlotCount() do
        if IsOpenSlot(slot) then
            RequestSetSlotSpawnMex(slot)
        end
    end
end

--- The host splits the seated players into `count` teams of the same size, in seat order; whoever is
--- left over gets no team, as does everyone for a count of 0. Host-only — the legacy lobby's team count.
---@param count number
function RequestSplitIntoTeams(count)
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can set the teams")
        return
    end

    local launch = CustomLobbyLaunchModel.GetSingleton()
    local seats = {}
    for slot = 1, CustomLobbySessionModel.GetSingleton().SlotCount() do
        if launch.Players[slot]() then
            table.insert(seats, slot)
        end
    end
    local size = count > 0 and math.max(1, math.floor(table.getn(seats) / count)) or 0
    for index, slot in ipairs(seats) do
        local team = size > 0 and math.floor((index - 1) / size) + 1 or 0
        -- backend numbering: 1 = no team, 2 = team 1, ...
        CustomLobbyLaunchModel.SetPlayerField(launch, slot, 'Team', team <= count and team + 1 or 1)
    end
    BroadcastPlayers(instance)
end

--- Ejects the player in `slot`: a human is dropped from the network (the resulting
--- PeerDisconnected clears the slot + re-broadcasts), an AI is just cleared. Host-only.
--- Slot-keyed so a chat command (`/eject <slot>`) can call it too; whether the caller
--- is permitted to is gated separately.
---@param slot number
---@param message? string    # the host's optional kick message, shown to the kicked player (Story L36)
function RequestEject(slot, message)
    local instance = LobbyInstance
    if not instance then
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can eject players")
        return
    end

    local player = PlayerInSlot(slot)
    if not player then
        return
    end
    BroadcastSystemNotice(instance, "Host removed " .. (player.PlayerName or "a player") .. ".")
    if player.Human then
        -- the resulting PeerDisconnected clears the slot (and its lock), re-broadcasts, and adds its own
        -- "X left." line — two lines for a kick is fine
        instance:EjectPeer(player.OwnerID, KickReason(message))
    else
        CustomLobbyLaunchModel.ClearPlayer(CustomLobbyLaunchModel.GetSingleton(), slot)
        BroadcastPlayers(instance)
        if ClearSlotLock(slot) then
            BroadcastSessionState(instance)
        end
    end
end

--- The host seats an AI of personality `key` in the open `slot`. Host-only — backs the slot context
--- menu on an empty seat and a chat command. The AI gets a random faction, the seat's colour (or the
--- first free one), no team, and is ready; its rating follows the game options and map.
---@param slot number
---@param key string
function RequestAddAI(slot, key)
    local instance = LobbyInstance
    if not instance then
        WARN("CustomLobby: RequestAddAI ignored — no lobby instance")
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can add AIs")
        return
    end
    if not IsOpenSlot(slot) then
        WARN("CustomLobby: cannot add an AI to slot " .. tostring(slot) .. " — it is taken or closed")
        return
    end
    local aiType = import("/lua/ui/lobby/customlobby/customlobbyaitypes.lua").FindAIType(key)
    if not aiType then
        WARN("CustomLobby: unknown AI personality " .. tostring(key))
        return
    end

    CustomLobbyLaunchModel.SetPlayer(CustomLobbyLaunchModel.GetSingleton(), slot, BuildAIPlayer(aiType, slot))
    BroadcastPlayers(instance)
    LOG("CustomLobby: added AI " .. aiType.Key .. " to slot " .. slot)
    BroadcastSystemNotice(instance, "Host added " .. aiType.Name .. " to seat " .. slot .. ".")
end

--- The host switches the AI in `slot` to personality `key`, keeping its seat, faction, colour and
--- team. Host-only — backs the context menu on an AI seat. The name follows the new personality.
---@param slot number
---@param key string
function RequestSetAIPersonality(slot, key)
    local instance = LobbyInstance
    if not instance then
        WARN("CustomLobby: RequestSetAIPersonality ignored — no lobby instance")
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can change an AI")
        return
    end
    local player = PlayerInSlot(slot)
    if not player or player.Human then
        return
    end
    local aiType = import("/lua/ui/lobby/customlobby/customlobbyaitypes.lua").FindAIType(key)
    if not aiType then
        WARN("CustomLobby: unknown AI personality " .. tostring(key))
        return
    end
    if aiType.Key == player.AIPersonality then
        return
    end

    local fields = AIRatingFields(aiType.Key)
    fields.AIPersonality = aiType.Key
    fields.PlayerName = aiType.Name
    CustomLobbyLaunchModel.SetPlayerFields(CustomLobbyLaunchModel.GetSingleton(), slot, fields)
    BroadcastPlayers(instance)
    LOG("CustomLobby: changed the AI in slot " .. slot .. " to " .. aiType.Key)
    BroadcastSystemNotice(instance, "Host changed the AI in seat " .. slot .. " to " .. aiType.Name .. ".")
end

--- The host fills every open, empty seat with an AI of personality `key` — the legacy lobby's "Fill
--- Slots". Host-only — backs the tools' AI box. Closed seats stay closed; one broadcast.
---@param key string
function RequestFillEmptySlotsWithAI(key)
    local instance = LobbyInstance
    if not instance then
        WARN("CustomLobby: RequestFillEmptySlotsWithAI ignored — no lobby instance")
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can add AIs")
        return
    end
    local aiType = import("/lua/ui/lobby/customlobby/customlobbyaitypes.lua").FindAIType(key)
    if not aiType then
        WARN("CustomLobby: unknown AI personality " .. tostring(key))
        return
    end

    local launch = CustomLobbyLaunchModel.GetSingleton()
    local session = CustomLobbySessionModel.GetSingleton()
    local filled = 0
    for slot = 1, session.SlotCount() do
        if IsOpenSlot(slot) then
            -- seat one at a time so each AI's colour accounts for the ones seated before it
            CustomLobbyLaunchModel.SetPlayer(launch, slot, BuildAIPlayer(aiType, slot))
            filled = filled + 1
        end
    end
    if filled == 0 then
        return
    end
    LOG("CustomLobby: filled " .. filled .. " slots with AI " .. aiType.Key)
    BroadcastPlayers(instance)
    BroadcastSystemNotice(instance, "Host filled " .. filled .. " empty seat" .. (filled == 1 and "" or "s")
        .. " with " .. aiType.Name .. ".")
end

--- The host removes every seated AI at once (the legacy lobby's "Clear Slots"). Host-only — backs the
--- tools' AI box. The seats are left open and their auto-balance locks dropped.
function RequestRemoveAllAIs()
    local instance = LobbyInstance
    if not instance then
        WARN("CustomLobby: RequestRemoveAllAIs ignored — no lobby instance")
        return
    end

    if not CustomLobbyLocalModel.GetSingleton().IsHost() then
        WARN("CustomLobby: only the host can remove AIs")
        return
    end

    local launch = CustomLobbyLaunchModel.GetSingleton()
    local removed = 0
    local lockChanged = false
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player and not player.Human then
            CustomLobbyLaunchModel.ClearPlayer(launch, slot)
            lockChanged = ClearSlotLock(slot) or lockChanged
            removed = removed + 1
        end
    end
    if removed == 0 then
        return
    end
    LOG("CustomLobby: removed " .. removed .. " AIs")
    BroadcastPlayers(instance)
    if lockChanged then
        BroadcastSessionState(instance)
    end
    BroadcastSystemNotice(instance, "Host removed " .. removed .. " AI" .. (removed == 1 and "" or "s") .. ".")
end

--- Moves the player in `slot` into the observer list, then re-broadcasts. Host-side. Slot-keyed for
--- chat (`/observe <slot>`). A non-host asks the host to move **itself** instead (`RequestObserve`
--- message, Story 60): the host then moves the sender's own seat, never another player's. The
--- reverse (observer → slot) is `RequestTakeSlot` ("Play this slot").
---@param slot number
function RequestMoveToObserver(slot)
    local instance = LobbyInstance
    if not instance then
        return
    end

    local localModel = CustomLobbyLocalModel.GetSingleton()
    if not localModel.IsHost() then
        instance:SendData(localModel.HostID(), { Type = 'RequestObserve' })
        return
    end
    MoveToObserver(instance, slot)
end

--- Host handles a peer's request to watch instead of play: moves the sender's own seat.
---@param instance UICustomLobbyInstance
---@param data UILobbyReceivedMessage
function ProcessRequestObserve(instance, data)
    local slot = FindSlotForOwner(data.SenderID)
    if slot then
        MoveToObserver(instance, slot)
    end
end

--- Host removes a person from the lobby, whether they have a seat or watch (Story 63). By their id, as they can
--- change seats while the host is asked for a message. The resulting disconnect drops them from the lists.
---@param ownerId UILobbyPeerId
---@param message? string    # the host's optional kick message
function RequestEjectPeer(ownerId, message)
    local instance = LobbyInstance
    if not instance then
        return
    end
    local localModel = CustomLobbyLocalModel.GetSingleton()
    if not localModel.IsHost() then
        WARN("CustomLobby: only the host can remove people")
        return
    end
    if ownerId == localModel.LocalPeerId() then
        return
    end
    -- they may have left while the host was asked
    if not IsInLobby(ownerId) then
        return
    end
    BroadcastSystemNotice(instance, "Host removed " .. FindNameForOwner(ownerId) .. ".")
    local ok, err = pcall(instance.EjectPeer, instance, ownerId, KickReason(message))
    if not ok then
        WARN("CustomLobby: could not eject " .. tostring(ownerId) .. " — " .. tostring(err))
    end
end

--- Host-side: moves the human in `slot` into the observer list and re-broadcasts.
---@param instance UICustomLobbyInstance
---@param slot number
function MoveToObserver(instance, slot)
    local player = PlayerInSlot(slot)
    if not player then
        return
    end
    if not player.Human then
        WARN("CustomLobby: an AI cannot observe; remove it instead")
        return
    end
    local launch = CustomLobbyLaunchModel.GetSingleton()
    CustomLobbyLaunchModel.AddObserver(launch, player)
    CustomLobbyLaunchModel.ClearPlayer(launch, slot)
    BroadcastPlayers(instance)
    -- the seat is now empty; drop any lock so the next occupant isn't pinned
    if ClearSlotLock(slot) then
        BroadcastSessionState(instance)
    end
    BroadcastSystemNotice(instance, (player.PlayerName or "A player") .. " moved to observers.")
end

--- The local player toggles their ready flag. Host applies + broadcasts; a client
--- asks the host to.
---@param ready boolean
function RequestSetReady(ready)
    local instance = LobbyInstance
    if not instance then
        return
    end

    local localModel = CustomLobbyLocalModel.GetSingleton()
    if localModel.IsHost() then
        local slot = FindSlotForOwner(localModel.LocalPeerId())
        if slot then
            CustomLobbyLaunchModel.SetPlayerField(CustomLobbyLaunchModel.GetSingleton(), slot, 'Ready', ready and true or false)
            BroadcastPlayers(instance)
        end
    else
        ApplyOwnSlotOptimistically({ Ready = ready and true or false })
        instance:SendData(localModel.HostID(), { Type = 'SetReady', Ready = ready and true or false })
    end
end

--- Sets the faction multi-select for a seat. The host applies directly to `slot` (it may edit any seat
--- — its own or an AI); a client can only change its own seat, so it asks the host (which applies to the
--- sender's slot, ignoring `slot`). `Factions` is a list of allowed real-faction indices — more than one
--- means random among them. Mirrors RequestSetReady's host/client split.
---@param slot number
---@param factions number[]
function RequestSetFactions(slot, factions)
    local instance = LobbyInstance
    if not instance then
        return
    end

    local localModel = CustomLobbyLocalModel.GetSingleton()
    if localModel.IsHost() then
        if slot == FindSlotForOwner(localModel.LocalPeerId()) then
            RememberFactions(factions)
        end
        ApplyFactions(instance, slot, factions)
    else
        RememberFactions(factions)
        local normalized = CustomLobbyLaunchModel.NormalizeFactions(factions)
        ApplyOwnSlotOptimistically({
            Factions = normalized,
            Faction = CustomLobbyLaunchModel.RepresentativeFaction(normalized),
        })
        instance:SendData(localModel.HostID(), { Type = 'SetFactions', Factions = factions })
    end
end

--- Sets the colour for a seat (host applies to `slot`; a client asks the host for its own seat). The
--- host rejects a colour already taken by another seated player — colours are scarce.
---@param slot number
---@param color number
function RequestSetColor(slot, color)
    local instance = LobbyInstance
    if not instance then
        return
    end

    local localModel = CustomLobbyLocalModel.GetSingleton()
    if localModel.IsHost() then
        if slot == FindSlotForOwner(localModel.LocalPeerId()) then
            RememberColor(color)
        end
        ApplyColor(instance, slot, color)
    else
        RememberColor(color)
        ApplyOwnSlotOptimistically({ PlayerColor = color, ArmyColor = color })
        instance:SendData(localModel.HostID(), { Type = 'SetColor', Color = color })
    end
end

--- Sets the team for a seat (backend numbering: 1 = no team, 2..9 = teams 1..8). Host applies to
--- `slot`; a client asks the host for its own seat. (Binary AutoTeams modes still decide the team from
--- the start position at launch.)
---@param slot number
---@param team number
function RequestSetTeam(slot, team)
    local instance = LobbyInstance
    if not instance then
        return
    end

    local localModel = CustomLobbyLocalModel.GetSingleton()
    if localModel.IsHost() then
        ApplyTeam(instance, slot, team)
    else
        ApplyOwnSlotOptimistically({ Team = team })
        instance:SendData(localModel.HostID(), { Type = 'SetTeam', Team = team })
    end
end

--- Sends a message of a UI mod's own type (see CustomLobbyExtensions, which checks the type).
---@param data table
---@param peerId? UILobbyPeerId     # everyone else without it
---@return boolean sent
function SendExtensionMessage(data, peerId)
    local instance = LobbyInstance
    if not instance or IsDestroyed(instance) then
        return false
    end
    if peerId then
        instance:SendData(peerId, data)
    else
        instance:BroadcastData(data)
    end
    return true
end

--- The local player sends a chat line. The host short-circuits straight to its relay chokepoint; a
--- client asks the host. `id` is the sender's client-stamped id (CustomLobbyChatModel.NextId), echoed
--- back in the broadcast so the sender's optimistic Pending line can reconcile. See
--- CustomLobbyChatController for the send pipeline that calls this.
---@param text string
---@param id string
---@param recipient? UILobbyPeerId    # a peer OwnerID for a whisper; nil or 'all' for a public line
function RequestChat(text, id, recipient)
    local instance = LobbyInstance
    if not instance then
        return
    end
    if recipient == 'all' then
        recipient = nil
    end

    -- public lines go to the server too (its Discord bridge reads them); a whisper stays private
    if not recipient then
        instance:SendChatToServer(text)
    end

    local localModel = CustomLobbyLocalModel.GetSingleton()
    if localModel.IsHost() then
        ProcessRequestChat(instance, { SenderID = localModel.LocalPeerId(), Text = text, Id = id, Recipient = recipient })
    else
        instance:SendData(localModel.HostID(), { Type = 'RequestChat', Text = text, Id = id, Recipient = recipient })
    end
end

--#endregion

-------------------------------------------------------------------------------
--#region UI inspection (debug)
--
-- A local, per-peer developer aid — never synced, no host authority. Toggles the engine's
-- "show control under mouse" overlay and, while it's on, binds a key to the one-shot "dump
-- controls under cursor" debug action so hovering + that key dumps the control beneath the
-- cursor (a button can't drive that command on its own — clicking one parks the cursor on the
-- button). Lives here so any lobby view (or a chat command) can drive the same toggle. Bound
-- straight into the engine key map (not the user's prefs), so it's transient and clears off.

--- the key bound to the dump action while the overlay is on, and the debug key action it fires
local InspectDumpKey = 'q'
local InspectDumpAction = 'debug_dump_focus_ui_control'

--- whether the inspect overlay is on (controller-owned so every caller reflects the same state)
local UiInspectOverlayEnabled = false

--- The transient `{ key → action }` map bound while the overlay is on, resolved from
--- `debugKeyActions` so the console command isn't duplicated here.
---@return table
local function InspectDumpKeyMap()
    local debugKeyActions = import("/lua/keymap/debugkeyactions.lua").debugKeyActions
    return { [InspectDumpKey] = debugKeyActions[InspectDumpAction] }
end

--- Turns the "show control under mouse" overlay on or off, binding/unbinding the dump key
--- alongside it. Idempotent — a no-op when already in the requested state.
---@param enabled boolean
function SetUiInspectOverlay(enabled)
    enabled = enabled and true or false
    if enabled == UiInspectOverlayEnabled then
        return
    end
    UiInspectOverlayEnabled = enabled
    ConExecute('UI_ShowControlUnderMouse ' .. (enabled and 'true' or 'false'))
    if enabled then
        IN_AddKeyMapTable(InspectDumpKeyMap())
    else
        IN_RemoveKeyMapTable(InspectDumpKeyMap())
    end
end

--- Flips the inspect overlay and returns the new state (so a toggle button can reflect it).
---@return boolean
function ToggleUiInspectOverlay()
    SetUiInspectOverlay(not UiInspectOverlayEnabled)
    return UiInspectOverlayEnabled
end

--- Whether the inspect overlay is currently on (lets a view sync its toggle button on creation).
---@return boolean
function IsUiInspectOverlayEnabled()
    return UiInspectOverlayEnabled
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

--- Hot-reload hook: re-imports this module so the instance's forwarders resolve to
--- the fresh functions. (Note: the stored `LobbyInstance` resets to false on reload
--- and is re-set on the next engine callback.)
function __moduleinfo.OnDirty()
    ForkThread(
        function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end
    )
end

--#endregion
