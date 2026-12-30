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

-- The valid peer-to-peer messages for the custom lobby. Mirrors the autolobby's
-- AutolobbyMessages registry: each entry has Validate (drop nonsense), Accept (drop
-- unauthorised) and Handler (route to the controller). The instance's DataReceived /
-- BroadcastData / SendData run these before anything happens.
--
-- **Validate / Accept return `true` when the message is fine, or `false, reason` when it is not** —
-- a human-readable reason string explaining why (never a bare `false` — always say *why*). The
-- instance logs that reason against the message (see CustomLobbyLog / the `/log` command) and the UI
-- surfaces it as a tooltip, so a bad or unauthorised message is explained rather than silently dropped.
--
-- Each message's payload is typed via a `---@class … : UILobbyReceivedMessage` so the
-- handlers (and any future tooling) know its exact shape.

local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")

--- Authorisation check: passes only for the host.
---@param lobby UICustomLobbyInstance
---@return boolean ok
---@return string? reason
local function RequireHost(lobby)
    if lobby:IsHost() then
        return true
    end
    return false, "only the host may act on this message"
end

--- Authorisation check: passes only when the message came from the host.
---@param lobby UICustomLobbyInstance
---@param data UILobbyReceivedMessage
---@return boolean ok
---@return string? reason
local function RequireFromHost(lobby, data)
    if data.SenderID == CustomLobbyLocalModel.GetSingleton().HostID() then
        return true
    end
    return false, "message did not come from the host"
end

---@class UICustomLobbyMessageHandler
---@field Validate fun(lobby: UICustomLobbyInstance, data: UILobbyReceivedMessage): boolean, string?
---@field Accept fun(lobby: UICustomLobbyInstance, data: UILobbyReceivedMessage): boolean, string?
---@field Handler fun(lobby: UICustomLobbyInstance, data: UILobbyReceivedMessage)

---@type table<string, UICustomLobbyMessageHandler>
CustomLobbyMessages = {

    -- A connecting client announces itself to the host.
    AddPlayer = {
        ---@class UICustomLobbyAddPlayerMessage : UILobbyReceivedMessage
        ---@field PlayerOptions UICustomLobbyPlayer

        ---@param data UICustomLobbyAddPlayerMessage
        Validate = function(lobby, data)
            if type(data.PlayerOptions) ~= 'table' then
                return false, "AddPlayer is missing its PlayerOptions"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireHost(lobby)
        end,
        ---@param data UICustomLobbyAddPlayerMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessAddPlayer(lobby, data)
        end,
    },

    -- A connecting client tells the host which sim mods it has installed (legacy `SetAvailableMods`),
    -- so the host can turn it away when an active mod is missing, and not enable one it lacks.
    SetAvailableMods = {
        ---@class UICustomLobbySetAvailableModsMessage : UILobbyReceivedMessage
        ---@field Mods table<string, true>

        ---@param data UICustomLobbySetAvailableModsMessage
        Validate = function(lobby, data)
            if type(data.Mods) ~= 'table' then
                return false, "SetAvailableMods has no Mods set"
            end
            for uid, value in data.Mods do
                if type(uid) ~= 'string' or value ~= true then
                    return false, "SetAvailableMods entries must be uid = true"
                end
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireHost(lobby)
        end,
        ---@param data UICustomLobbySetAvailableModsMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessSetAvailableMods(lobby, data)
        end,
    },

    -- A client tells the host it does not have the currently selected map installed (Story L141), so
    -- the host can flag the peer's seat ("no map") and warn the lobby. The host clears the flag on the
    -- next map change; the client re-reports if it still lacks the new one.
    MissingMap = {
        ---@class UICustomLobbyMissingMapMessage : UILobbyReceivedMessage
        ---@field ScenarioFile FileName   # the map the sender is missing (for the notice)

        Validate = function(lobby, data)
            return true
        end,
        Accept = function(lobby, data)
            return RequireHost(lobby)
        end,
        ---@param data UICustomLobbyMissingMapMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessMissingMap(lobby, data)
        end,
    },

    -- The host asks which of these maps a client has, to draw one that everyone has ("Random Map").
    RequestInstalledMaps = {
        ---@class UICustomLobbyRequestInstalledMapsMessage : UILobbyReceivedMessage
        ---@field Maps FileName[]

        ---@param data UICustomLobbyRequestInstalledMapsMessage
        Validate = function(lobby, data)
            if type(data.Maps) ~= 'table' then
                return false, "RequestInstalledMaps has no Maps"
            end
            for _, file in data.Maps do
                if type(file) ~= 'string' then
                    return false, "RequestInstalledMaps entries must be file names"
                end
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireFromHost(lobby, data)
        end,
        ---@param data UICustomLobbyRequestInstalledMapsMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessRequestInstalledMaps(lobby, data)
        end,
    },

    -- A client's answer to it: the set of those maps it has.
    ReportInstalledMaps = {
        ---@class UICustomLobbyReportInstalledMapsMessage : UILobbyReceivedMessage
        ---@field Maps table<FileName, true>

        ---@param data UICustomLobbyReportInstalledMapsMessage
        Validate = function(lobby, data)
            if type(data.Maps) ~= 'table' then
                return false, "ReportInstalledMaps has no Maps"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireHost(lobby)
        end,
        ---@param data UICustomLobbyReportInstalledMapsMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessReportInstalledMaps(lobby, data)
        end,
    },

    -- A seated client asks the host to move it to the observers (Story 60). The host only ever moves
    -- the sender's own seat, so the message carries nothing.
    RequestObserve = {
        Validate = function(lobby, data)
            return true
        end,
        Accept = function(lobby, data)
            return RequireHost(lobby)
        end,
        Handler = function(lobby, data)
            CustomLobbyController.ProcessRequestObserve(lobby, data)
        end,
    },

    -- The host's authoritative snapshot of all slots, broadcast on any change.
    SetPlayers = {
        ---@class UICustomLobbySetPlayersMessage : UILobbyReceivedMessage
        ---@field Players (UICustomLobbyPlayer | false)[]
        ---@field Observers? UICustomLobbyPlayer[]

        ---@param data UICustomLobbySetPlayersMessage
        Validate = function(lobby, data)
            if type(data.Players) ~= 'table' then
                return false, "SetPlayers has no Players array"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireFromHost(lobby, data)
        end,
        ---@param data UICustomLobbySetPlayersMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessSetPlayers(lobby, data)
        end,
    },

    -- The host's launch configuration — the launch-state fields that aren't the player
    -- list (scenario, options, mods, teams, spawn mex, unit restrictions). Broadcast on any
    -- change and to each peer as it joins; the whole snapshot is sent rather than per-field deltas.
    SentLaunchInfo = {
        ---@class UICustomLobbySentLaunchInfoMessage : UILobbyReceivedMessage
        ---@field ScenarioFile FileName | false
        ---@field GameOptions table
        ---@field GameMods table
        ---@field AutoTeams table<number, number>
        ---@field SpawnMex table<number, boolean>
        ---@field Restrictions string[]

        ---@param data UICustomLobbySentLaunchInfoMessage
        Validate = function(lobby, data)
            if type(data.GameOptions) ~= 'table' or type(data.GameMods) ~= 'table' then
                return false, "SentLaunchInfo is missing its GameOptions / GameMods"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireFromHost(lobby, data)
        end,
        ---@param data UICustomLobbySentLaunchInfoMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessSentLaunchInfo(lobby, data)
        end,
    },

    -- The host's session state — lobby-room management that is NOT launched (slot count,
    -- closed slots, locked slots). A separate snapshot from the launch config so each stays focused.
    SetSessionState = {
        ---@class UICustomLobbySetSessionStateMessage : UILobbyReceivedMessage
        ---@field SlotCount number
        ---@field ClosedSlots table<number, boolean>
        ---@field LockedSlots table<number, boolean>
        ---@field SlotsPinned boolean
        ---@field Title string
        ---@field Rules string

        ---@param data UICustomLobbySetSessionStateMessage
        Validate = function(lobby, data)
            if type(data.SlotCount) ~= 'number' then
                return false, "SetSessionState has no SlotCount"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireFromHost(lobby, data)
        end,
        ---@param data UICustomLobbySetSessionStateMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessSetSessionState(lobby, data)
        end,
    },

    -- A client asks the host to flip its ready flag.
    SetReady = {
        ---@class UICustomLobbySetReadyMessage : UILobbyReceivedMessage
        ---@field Ready boolean

        ---@param data UICustomLobbySetReadyMessage
        Validate = function(lobby, data)
            if type(data.Ready) ~= 'boolean' then
                return false, "SetReady has no Ready flag"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireHost(lobby)
        end,
        ---@param data UICustomLobbySetReadyMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessSetReady(lobby, data)
        end,
    },

    -- A client asks the host to set its own faction multi-select (the allowed real-faction indices;
    -- more than one = random among them). The host applies it to the sender's slot.
    SetFactions = {
        ---@class UICustomLobbySetFactionsMessage : UILobbyReceivedMessage
        ---@field Factions number[]

        ---@param data UICustomLobbySetFactionsMessage
        Validate = function(lobby, data)
            if type(data.Factions) ~= 'table' then
                return false, "SetFactions has no Factions list"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireHost(lobby)
        end,
        ---@param data UICustomLobbySetFactionsMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessSetFactions(lobby, data)
        end,
    },

    -- A client asks the host to set its own colour (a PlayerColor index). The host applies it to the
    -- sender's slot, rejecting a colour already taken by another seated player.
    SetColor = {
        ---@class UICustomLobbySetColorMessage : UILobbyReceivedMessage
        ---@field Color number

        ---@param data UICustomLobbySetColorMessage
        Validate = function(lobby, data)
            if type(data.Color) ~= 'number' then
                return false, "SetColor has no Color index"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireHost(lobby)
        end,
        ---@param data UICustomLobbySetColorMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessSetColor(lobby, data)
        end,
    },

    -- A client asks the host to set its own team (backend numbering: 1 = no team, 2..9 = teams 1..8).
    -- The host applies it to the sender's slot.
    SetTeam = {
        ---@class UICustomLobbySetTeamMessage : UILobbyReceivedMessage
        ---@field Team number

        ---@param data UICustomLobbySetTeamMessage
        Validate = function(lobby, data)
            if type(data.Team) ~= 'number' then
                return false, "SetTeam has no Team number"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireHost(lobby)
        end,
        ---@param data UICustomLobbySetTeamMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessSetTeam(lobby, data)
        end,
    },

    -- A client asks the host to move it into an open slot (also reachable via a
    -- `/take <slot>` chat command). The host validates the seat and re-broadcasts.
    TakeSlot = {
        ---@class UICustomLobbyTakeSlotMessage : UILobbyReceivedMessage
        ---@field Slot number

        ---@param data UICustomLobbyTakeSlotMessage
        Validate = function(lobby, data)
            if type(data.Slot) ~= 'number' then
                return false, "TakeSlot has no Slot number"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireHost(lobby)
        end,
        ---@param data UICustomLobbyTakeSlotMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessTakeSlot(lobby, data)
        end,
    },

    -- A client asks the host to broadcast a chat line. Any connected peer may ask; the host is the
    -- single chokepoint that decides whether to relay it (future filtering/muting/rate-limiting lives
    -- in ProcessRequestChat). The host's own lines short-circuit straight to that handler.
    RequestChat = {
        ---@class UICustomLobbyRequestChatMessage : UILobbyReceivedMessage
        ---@field Text string
        ---@field Id string                      # the sender's client-stamped id, echoed back so the sender can reconcile
        ---@field Recipient? UILobbyPeerId        # absent/`'all'` = public; a peer OwnerID = a whisper the host relays to sender+target only

        ---@param data UICustomLobbyRequestChatMessage
        Validate = function(lobby, data)
            if type(data.Text) ~= 'string' or data.Text == '' then
                return false, "RequestChat has no Text"
            end
            if type(data.Id) ~= 'string' then
                return false, "RequestChat has no Id"
            end
            if data.Recipient ~= nil and type(data.Recipient) ~= 'string' then
                return false, "RequestChat has a malformed Recipient"
            end
            return true
        end,
        Accept = function(lobby, data)
            -- any connected peer may request a chat line — the host filters in ProcessRequestChat
            return true
        end,
        ---@param data UICustomLobbyRequestChatMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessRequestChat(lobby, data)
        end,
    },

    -- The host's authoritative chat line (with the sender's name resolved host-side). A public line is
    -- broadcast to everyone; a whisper (`Recipient` set) is sent only to the sender and the target. Every
    -- recipient appends it; the originating peer reconciles its optimistic Pending line by the echoed Id.
    ChatMessage = {
        ---@class UICustomLobbyChatMessageMessage : UILobbyReceivedMessage
        ---@field Id string
        ---@field AuthorID UILobbyPeerId          # who wrote it: the engine sets `SenderID` / `SenderName` to the host, which relays
        ---@field AuthorName string
        ---@field Text string
        ---@field Recipient? UILobbyPeerId        # set = whisper (the target's OwnerID); absent = public
        ---@field RecipientName? string           # the target's display name, so an outgoing whisper reads "To X"

        ---@param data UICustomLobbyChatMessageMessage
        Validate = function(lobby, data)
            if type(data.Text) ~= 'string' or data.Text == '' then
                return false, "ChatMessage has no Text"
            end
            if type(data.Id) ~= 'string' then
                return false, "ChatMessage has no Id"
            end
            if type(data.AuthorName) ~= 'string' then
                return false, "ChatMessage has no AuthorName"
            end
            if data.Recipient ~= nil and type(data.Recipient) ~= 'string' then
                return false, "ChatMessage has a malformed Recipient"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireFromHost(lobby, data)
        end,
        ---@param data UICustomLobbyChatMessageMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessChatMessage(lobby, data)
        end,
    },

    -- The host's authoritative lobby notice — a senderless system line shown in chat (a peer joined /
    -- left, etc.). The host is the single source so every peer shows the same notice with no per-peer
    -- roster diffing; the leaver simply isn't there to receive its own "left" line.
    SystemNotice = {
        ---@class UICustomLobbySystemNoticeMessage : UILobbyReceivedMessage
        ---@field Text string

        ---@param data UICustomLobbySystemNoticeMessage
        Validate = function(lobby, data)
            if type(data.Text) ~= 'string' or data.Text == '' then
                return false, "SystemNotice has no Text"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireFromHost(lobby, data)
        end,
        ---@param data UICustomLobbySystemNoticeMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessSystemNotice(lobby, data)
        end,
    },

    -- The host tells everyone still connected to drop their direct link to a peer
    -- that left, so the mesh is cleaned up (the player state follows via SetPlayers).
    DisconnectPeer = {
        ---@class UICustomLobbyDisconnectPeerMessage : UILobbyReceivedMessage
        ---@field PeerID UILobbyPeerId

        ---@param data UICustomLobbyDisconnectPeerMessage
        Validate = function(lobby, data)
            if data.PeerID == nil then
                return false, "DisconnectPeer is missing its PeerID"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireFromHost(lobby, data)
        end,
        ---@param data UICustomLobbyDisconnectPeerMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessDisconnectPeer(lobby, data)
        end,
    },

    -- The host tells everyone to launch with the final game configuration (players, options,
    -- mods, scenario). On receipt each peer hands it straight to the engine.
    LaunchGame = {
        ---@class UICustomLobbyLaunchGameMessage : UILobbyReceivedMessage
        ---@field GameConfig UILobbyLaunchConfiguration     # with the uids of the mods in place of their descriptions

        ---@param data UICustomLobbyLaunchGameMessage
        Validate = function(lobby, data)
            if type(data.GameConfig) ~= 'table' then
                return false, "LaunchGame has no GameConfig"
            end
            if type(data.GameConfig.GameMods) ~= 'table' then
                return false, "LaunchGame has no list of mods"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireFromHost(lobby, data)
        end,
        ---@param data UICustomLobbyLaunchGameMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessLaunchGame(lobby, data)
        end,
    },

    -- A client reports its CPU rating.
    ReportCpuBenchmark = {
        ---@class UICustomLobbyReportCpuBenchmarkMessage : UILobbyReceivedMessage
        ---@field CpuBenchmark number

        ---@param data UICustomLobbyReportCpuBenchmarkMessage
        Validate = function(lobby, data)
            if type(data.CpuBenchmark) ~= 'number' then
                return false, "ReportCpuBenchmark has no CpuBenchmark"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireHost(lobby)
        end,
        ---@param data UICustomLobbyReportCpuBenchmarkMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessReportCpuBenchmark(lobby, data)
        end,
    },

    -- Every peer tells everyone the pings it measures, for the connections dialog.
    SharePings = {
        ---@class UICustomLobbySharePingsMessage : UILobbyReceivedMessage
        ---@field Pings table<UILobbyPeerId, number>

        ---@param data UICustomLobbySharePingsMessage
        Validate = function(lobby, data)
            if type(data.Pings) ~= 'table' then
                return false, "SharePings has no Pings table"
            end
            for _, ping in data.Pings do
                if type(ping) ~= 'number' then
                    return false, "SharePings entries must be numbers"
                end
            end
            return true
        end,
        Accept = function(lobby, data)
            return true
        end,
        ---@param data UICustomLobbySharePingsMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessSharePings(lobby, data)
        end,
    },

    -- The host's authoritative snapshot of everyone's benchmarks.
    SetCpuBenchmarks = {
        ---@class UICustomLobbySetCpuBenchmarksMessage : UILobbyReceivedMessage
        ---@field CpuBenchmarks table<UILobbyPeerId, number>

        ---@param data UICustomLobbySetCpuBenchmarksMessage
        Validate = function(lobby, data)
            if type(data.CpuBenchmarks) ~= 'table' then
                return false, "SetCpuBenchmarks has no CpuBenchmarks table"
            end
            return true
        end,
        Accept = function(lobby, data)
            return RequireFromHost(lobby, data)
        end,
        ---@param data UICustomLobbySetCpuBenchmarksMessage
        Handler = function(lobby, data)
            CustomLobbyController.ProcessSetCpuBenchmarks(lobby, data)
        end,
    },
}
