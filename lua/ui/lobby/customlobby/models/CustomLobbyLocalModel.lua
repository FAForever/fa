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

-- The **local** state: this peer's own state, NOT shared and NOT broadcast. Two kinds:
--   * identity — who this client is in the lobby (`LocalPeerId`, `HostID`, `IsHost`),
--     established by the connection handshake (OnHosting / OnConnectionToHostEstablished).
--     These are per-peer: the host's `IsHost` is true, a client's is false — broadcasting
--     them would corrupt the receiver's sense of itself, so they never go on the wire.
--   * connectivity — high-frequency local data (CPU benchmarks now; ping / connection
--     status later) whose churn must not dirty the synced launch/session snapshots.
--
-- One of three lobby models — see /lua/ui/lobby/customlobby/CLAUDE.md:
--   * LaunchModel   — shared, launched.
--   * SessionModel  — shared, lobby-room only.
--   * LocalModel    (this) — per-peer, never synced.

local Create = import("/lua/lazyvar.lua").Create
local CustomLobbySession = import("/lua/ui/lobby/customlobby/customlobbysession.lua")

-------------------------------------------------------------------------------
--#region Reactive model
--
-- LIFETIME. A `ClassSimple` implementing `Destroyable`, registered in the session trash bag (see
-- CustomLobbySession) on first access, so one `CustomLobbySession.Teardown()` resets it. Per the
-- teardown design's decision #3 the write helpers stay **free functions** (below) and `Destroy` is
-- **thin** — it just nils the module singleton so the next session rebuilds; the LazyVars are freed by
-- GC once the views observing them are torn down (we don't proactively destroy them, since the
-- interface that subscribes to them isn't in the bag yet). See design/session-trashbag-teardown.md.

-- The singleton, forward-declared above the class so `Destroy` captures it as an upvalue. Assigned in
-- `SetupSingleton`, cleared in `Destroy`.
---@type UICustomLobbyLocalModel | nil
local Instance = nil

--- Reactive local-state singleton (per-peer, never synced).
---@class UICustomLobbyLocalModel : Destroyable
---@field LocalPeerId   LazyVar<UILobbyPeerId>                                      # this client's peer id
---@field HostID        LazyVar<UILobbyPeerId>                                      # the host's peer id
---@field IsHost        LazyVar<boolean>                                            # whether this client is the host
---@field SinglePlayer  LazyVar<boolean>                                            # whether this is an offline skirmish, which nobody can join
---@field CpuBenchmarks LazyVar<table<UILobbyPeerId, number>>    # peer id -> CPU rating, 0 (fastest) to 450 (slowest)
---@field CpuTestRunning LazyVar<boolean>                         # our own CPU test is running
---@field PeerConnections LazyVar<table<UILobbyPeerId, UILobbyPeerId[]>>           # connectivity matrix: peer id -> the peers it holds a connection to (engine `EstablishedPeers`)
---@field PeerMods      LazyVar<table<UILobbyPeerId, table<string, true>>>         # host-side: peer id -> the sim mods it has installed (`SetAvailableMods`)
---@field Pings         LazyVar<table<UILobbyPeerId, number>>                      # our own ping (ms) to each connected peer, from the engine's peer list
---@field PeerPings     LazyVar<table<UILobbyPeerId, table<UILobbyPeerId, number>>>   # what the others measure: peer id -> its pings (`SharePings`)
---@field FailedLinks   LazyVar<table<string, true>>                              # the pairs that can't connect, by `CustomLobbyConnections.PairKey`
---@field HoveredSlot   LazyVar<number | false>                                   # the seat whose start spot on the map is under our cursor
---@field Destroyed     boolean
local LocalModel = ClassSimple {

    ---@param self UICustomLobbyLocalModel
    __init = function(self)
        self.LocalPeerId   = Create("-1")
        self.HostID        = Create("-1")
        self.IsHost        = Create(false)
        self.SinglePlayer  = Create(false)
        self.CpuBenchmarks = Create({})
        self.CpuTestRunning = Create(false)
        self.PeerConnections = Create({})
        self.PeerMods      = Create({})
        self.Pings         = Create({})
        self.PeerPings     = Create({})
        self.FailedLinks   = Create({})
        self.HoveredSlot   = Create(false)
        self.Destroyed     = false
    end,

    --- `Destroyable`: thin teardown — drop the module singleton so the next session rebuilds (and
    --- re-registers). The LazyVars GC once the views observing them are gone. Idempotent.
    ---@param self UICustomLobbyLocalModel
    Destroy = function(self)
        if self.Destroyed then
            return
        end
        self.Destroyed = true
        if Instance == self then
            Instance = nil
        end
    end,
}

--- Allocates a fresh local-model singleton and registers it in the session trash.
---@return UICustomLobbyLocalModel
function SetupSingleton()
    Instance = LocalModel()
    CustomLobbySession.GetTrash():Add(Instance)
    return Instance
end

--- Returns the local-model singleton, creating (and registering) it on first access.
---@return UICustomLobbyLocalModel
function GetSingleton()
    if not Instance then
        SetupSingleton()
    end
    return Instance --[[@as UICustomLobbyLocalModel]]
end

--#endregion

-------------------------------------------------------------------------------
--#region Write helpers

--- Records a peer's CPU rating (copy-then-Set).
---@param model UICustomLobbyLocalModel
---@param ownerId UILobbyPeerId
---@param benchmark number
function SetCpuBenchmark(model, ownerId, benchmark)
    local all = table.copy(model.CpuBenchmarks())
    all[ownerId] = benchmark
    model.CpuBenchmarks:Set(all)
end

--- Records the peers `peerId` holds a connection to, as the engine's `EstablishedPeers` reports
--- them (copy-then-Set, so observers fire).
---@param model UICustomLobbyLocalModel
---@param peerId UILobbyPeerId
---@param connectedTo UILobbyPeerId[]
function SetPeerConnections(model, peerId, connectedTo)
    local all = table.copy(model.PeerConnections())
    all[peerId] = table.copy(connectedTo or {})
    model.PeerConnections:Set(all)
end

--- Records the sim mods a peer reports as installed (copy-then-Set). `mods` nil forgets the peer.
---@param model UICustomLobbyLocalModel
---@param peerId UILobbyPeerId
---@param mods table<string, true> | nil
function SetPeerMods(model, peerId, mods)
    local all = table.copy(model.PeerMods())
    all[peerId] = mods and table.copy(mods) or nil
    model.PeerMods:Set(all)
end

--- Records the pings a peer measures to the others (copy-then-Set).
---@param model UICustomLobbyLocalModel
---@param peerId UILobbyPeerId
---@param pings table<UILobbyPeerId, number>
function SetPeerPings(model, peerId, pings)
    local all = table.copy(model.PeerPings())
    all[peerId] = table.copy(pings)
    model.PeerPings:Set(all)
end

--- Drops a peer from the connectivity matrix: its own row and its pings, and its id from every other row.
---@param model UICustomLobbyLocalModel
---@param peerId UILobbyPeerId
function RemovePeerConnections(model, peerId)
    local all = {}
    for id, connectedTo in model.PeerConnections() do
        if id ~= peerId then
            local kept = {}
            for _, other in connectedTo do
                if other ~= peerId then
                    table.insert(kept, other)
                end
            end
            all[id] = kept
        end
    end
    model.PeerConnections:Set(all)

    local pings = table.copy(model.PeerPings())
    pings[peerId] = nil
    model.PeerPings:Set(pings)
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

--- Hot-reload hook: rebuilds the singleton (registering the new one) and copies the values across.
---@param newModule any
function __moduleinfo.OnReload(newModule)
    if Instance then
        local handle = newModule.SetupSingleton()
        handle.LocalPeerId:Set(Instance.LocalPeerId())
        handle.HostID:Set(Instance.HostID())
        handle.IsHost:Set(Instance.IsHost())
        handle.CpuBenchmarks:Set(Instance.CpuBenchmarks())
        handle.PeerConnections:Set(Instance.PeerConnections())
        handle.PeerMods:Set(Instance.PeerMods())
        handle.Pings:Set(Instance.Pings())
        handle.PeerPings:Set(Instance.PeerPings())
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
