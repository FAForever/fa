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

-- The moho.lobby_methods object the engine instantiates (via InternalCreateLobby in
-- /lua/ui/lobby/lobby.lua). Thin shell: it validates/dispatches network traffic and
-- forwards behavioural callbacks to CustomLobbyController. Engine-ABI methods we
-- don't override (HostGame, JoinGame, GetLocalPlayerID, IsHost, ConnectToPeer, …)
-- are inherited from moho.lobby_methods.
--
-- Like AutolobbyInstance, this object does NOT hot-reload — keep behaviour in the
-- controller. See /lua/ui/lobby/customlobby/CLAUDE.md.

local MohoLobbyMethods = moho.lobby_methods

local CustomLobbyMessages = import("/lua/ui/lobby/customlobby/customlobbymessages.lua").CustomLobbyMessages
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyExtensions = import("/lua/ui/lobby/customlobby/customlobbyextensions.lua")
local CustomLobbyLog = import("/lua/ui/lobby/customlobby/customlobbylog.lua")

--- How to handle a type of message: the lobby's own, else one that a UI mod added.
---@param type any
---@return UICustomLobbyMessageHandler | nil
local function FindMessage(type)
    return CustomLobbyMessages[type] or CustomLobbyExtensions.GetMessageType(type)
end

--- Sends one GpgNet message to the FAF client (and through it the server / ICE adapter). Off the
--- GpgNet path (a local launch without the FAF client) it only logs what would have gone out, so
--- an offline run can still check the traffic. Wire reference: FAForever/server
--- `server/gameconnection.py`, and AutolobbyServerCommunicationsComponent for the matchmaker side.
---@param command string
---@param ... any
local function SendToServer(command, ...)
    if GpgNetActive() then
        GpgNetSend(command, unpack(arg))
        return
    end
    local parts = { command }
    for i = 1, arg.n do
        table.insert(parts, tostring(arg[i]))
    end
    LOG("CustomLobby GpgNet (offline, not sent): " .. table.concat(parts, " | "))
end

---@class UICustomLobbyInstance : moho.lobby_methods
---@field Trash TrashBag
---@field IsOver? boolean      # the player was told why this lobby is over; only leaving is left
---@field RehostSeats table<UILobbyPeerId, number>       # host: the seats of the game being rehosted, by human; empty outside a rehost
---@field RandomMapAnswers? table<UILobbyPeerId, table<FileName, true>>     # host: while a random map is drawn, the maps each peer has
CustomLobbyInstance = Class(MohoLobbyMethods) {

    ---@param self UICustomLobbyInstance
    __init = function(self)
        self.Trash = TrashBag()
        self.RehostSeats = {}
    end,

    ---------------------------------------------------------------------------
    --#region Engine interface (validated wrappers)

    --- Broadcasts data to all connected peers, after validating it.
    ---@param self UICustomLobbyInstance
    ---@param data table
    BroadcastData = function(self, data)
        local message = FindMessage(data.Type)
        if not message then
            WARN("CustomLobby: blocked broadcast of unknown message type " .. tostring(data.Type))
            CustomLobbyLog.Broadcast(data, "unknown message type")
            return
        end
        local ok, reason = message.Validate(self, data)
        if not ok then
            reason = reason or "malformed message"
            WARN("CustomLobby: blocked broadcast of message " .. tostring(data.Type) .. " — " .. reason)
            CustomLobbyLog.Broadcast(data, reason)
            return
        end
        CustomLobbyLog.Broadcast(data)
        return MohoLobbyMethods.BroadcastData(self, data)
    end,

    --- Sends data to a single peer, after validating it.
    ---@param self UICustomLobbyInstance
    ---@param peerId UILobbyPeerId
    ---@param data table
    SendData = function(self, peerId, data)
        local message = FindMessage(data.Type)
        if not message then
            WARN("CustomLobby: blocked send of unknown message type " .. tostring(data.Type))
            CustomLobbyLog.Send(peerId, data, "unknown message type")
            return
        end
        local ok, reason = message.Validate(self, data)
        if not ok then
            reason = reason or "malformed message"
            WARN("CustomLobby: blocked send of message " .. tostring(data.Type) .. " — " .. reason)
            CustomLobbyLog.Send(peerId, data, reason)
            return
        end
        CustomLobbyLog.Send(peerId, data)
        return MohoLobbyMethods.SendData(self, peerId, data)
    end,

    --- Tells the server a seated player's setting (host-only). No-op unless we're
    --- on the GPGNet path (the FAF client); a local test launch just skips it.
    ---@param self UICustomLobbyInstance
    ---@param peerId UILobbyPeerId
    ---@param key 'Team' | 'Army' | 'StartSpot' | 'Faction' | 'Color'
    ---@param value any
    SendPlayerOptionToServer = function(self, peerId, key, value)
        if self:IsHost() then
            SendToServer('PlayerOption', peerId, key, value)
        end
    end,

    --- Tells the server a seated AI's setting (host-only). The server knows an AI by
    --- its name, not a peer id — mirrors the legacy lobby's `AIOption`. No-op off the GPGNet path.
    ---@param self UICustomLobbyInstance
    ---@param aiName string
    ---@param key 'Team' | 'Army' | 'StartSpot' | 'Faction' | 'Color'
    ---@param value any
    SendAIOptionToServer = function(self, aiName, key, value)
        if self:IsHost() then
            SendToServer('AIOption', aiName, key, value)
        end
    end,

    --- Tells the server one game option (host-only; the server drops it from anyone else).
    ---@param self UICustomLobbyInstance
    ---@param key string
    ---@param value any
    SendGameOptionToServer = function(self, key, value)
        if self:IsHost() then
            SendToServer('GameOption', key, value)
        end
    end,

    --- Tells the server the active sim mods (host-only), the legacy way: the count, then the uids
    --- as one space-separated string. The server resets its mod list on a count of 0 and only reads
    --- names on `uids`, so the uids follow only when there are any.
    ---@param self UICustomLobbyInstance
    ---@param uids string[]
    SendGameModsToServer = function(self, uids)
        if not self:IsHost() then
            return
        end
        local count = table.getn(uids)
        SendToServer('GameMods', 'activated', count)
        if count > 0 then
            SendToServer('GameMods', 'uids', table.concat(uids, ' '))
        end
    end,

    --- Tells the server a slot was vacated (host-only).
    ---@param self UICustomLobbyInstance
    ---@param slot number
    SendClearSlotToServer = function(self, slot)
        if self:IsHost() then
            SendToServer('ClearSlot', slot)
        end
    end,

    --- Tells the server the lobby state. Only `Launching` is sent from Lua: the engine itself sends
    --- `Idle`/`Lobby`/`Ended`, and a Lua-sent `Lobby` would re-run the server's lobby setup.
    --- Mirrors AutolobbyServerCommunicationsComponent.
    ---@param self UICustomLobbyInstance
    ---@param value UILobbyState
    SendGameStateToServer = function(self, value)
        if value ~= 'Launching' then
            return
        end
        SendToServer('GameState', value)
    end,

    --- Tells the server the local peer's launch status.
    ---@param self UICustomLobbyInstance
    ---@param value UIPeerLaunchStatus
    SendLaunchStatusToServer = function(self, value)
        SendToServer('LaunchStatus', value)
    end,

    --- Tells the server (and the ICE adapter behind the client) that we hold a connection to a
    --- peer. Idempotent on the receiving side, so repeating it is harmless.
    ---@param self UICustomLobbyInstance
    ---@param peerId UILobbyPeerId
    SendEstablishedPeer = function(self, peerId)
        SendToServer('EstablishedPeer', peerId)
    end,

    --- Tells the server we lost the connection to a peer (it may be rejoining).
    ---@param self UICustomLobbyInstance
    ---@param peerId UILobbyPeerId
    SendDisconnectedPeer = function(self, peerId)
        SendToServer('DisconnectedPeer', peerId)
    end,

    --- The legacy `Disconnected` notice the old lobby sent on `DisconnectFromPeer`; the server only
    --- logs it, but the client may read it, so it is kept for parity.
    ---@param self UICustomLobbyInstance
    ---@param peerId UILobbyPeerId
    SendDisconnectedToServer = function(self, peerId)
        SendToServer('Disconnected', string.format("%d", tonumber(peerId) or 0))
    end,

    --- Forwards a public lobby chat line to the server (the Discord bridge reads it there).
    ---@param self UICustomLobbyInstance
    ---@param text string
    SendChatToServer = function(self, text)
        SendToServer('Chat', text)
    end,

    --- Tells the server every slot is taken (host-only), as the legacy lobby did.
    ---@param self UICustomLobbyInstance
    SendGameFullToServer = function(self)
        if self:IsHost() then
            SendToServer('GameFull')
        end
    end,

    --#endregion

    ---------------------------------------------------------------------------
    --#region Engine callbacks (forwarded to the controller)

    ---@param self UICustomLobbyInstance
    Hosting = function(self)
        CustomLobbyController.OnHosting(self)
    end,

    --- Called by the engine as we start joining a lobby.
    ---@param self UICustomLobbyInstance
    Connecting = function(self)
        self:SendLaunchStatusToServer('Connecting')
    end,

    ---@param self UICustomLobbyInstance
    ---@param localId UILobbyPeerId
    ---@param localName string
    ---@param hostId UILobbyPeerId
    ConnectionToHostEstablished = function(self, localId, localName, hostId)
        CustomLobbyController.OnConnectionToHostEstablished(self, localId, localName, hostId)
    end,

    ---@param self UICustomLobbyInstance
    ---@param reason string
    ConnectionFailed = function(self, reason)
        CustomLobbyController.OnConnectionFailed(self, reason)
    end,

    ---@param self UICustomLobbyInstance
    ---@param peerId UILobbyPeerId
    ---@param peerConnectedTo UILobbyPeerId[]
    EstablishedPeers = function(self, peerId, peerConnectedTo)
        CustomLobbyController.OnEstablishedPeers(self, peerId, peerConnectedTo)
    end,

    ---@param self UICustomLobbyInstance
    ---@param peerName string
    ---@param uid UILobbyPeerId
    PeerDisconnected = function(self, peerName, uid)
        self:SendDisconnectedPeer(uid)
        CustomLobbyController.OnPeerDisconnected(self, peerName, uid)
    end,

    ---@param self UICustomLobbyInstance
    GameLaunched = function(self)
        -- tell the server before the teardown frees this object
        self:SendGameStateToServer('Launching')
        CustomLobbyController.OnGameLaunched(self)
    end,

    ---@param self UICustomLobbyInstance
    ---@param reason string
    Ejected = function(self, reason)
        self:SendLaunchStatusToServer('Ejected')
        CustomLobbyController.OnEjected(self, reason)
    end,

    ---@param self UICustomLobbyInstance
    ---@param text string
    SystemMessage = function(self, text)
        LOG("CustomLobby system: " .. tostring(text))
    end,

    --- Called by the engine when the discovery service asks what this lobby is. Returns the
    --- legacy shape (`Options`, `HostedBy`, `PlayerCount`, `GameName`, `ProductCode`).
    ---@param self UICustomLobbyInstance
    ---@return table
    GameConfigRequested = function(self)
        return CustomLobbyController.BuildGameConfigSummary(self)
    end,

    ---@param self UICustomLobbyInstance
    ---@param reasonKey string
    LaunchFailed = function(self, reasonKey)
        self:SendLaunchStatusToServer('Failed')
        CustomLobbyController.OnLaunchFailed(self, reasonKey)
    end,

    --- Validates, authorises and routes an incoming message.
    ---@param self UICustomLobbyInstance
    ---@param data table
    DataReceived = function(self, data)
        local message = FindMessage(data.Type)
        if not message then
            WARN("CustomLobby: ignoring unknown message type " .. tostring(data.Type) .. " from " .. tostring(data.SenderID))
            CustomLobbyLog.Received(data, "unknown message type")
            return
        end
        local valid, validReason = message.Validate(self, data)
        if not valid then
            validReason = validReason or "malformed message"
            WARN("CustomLobby: ignoring message " .. tostring(data.Type) .. " from " .. tostring(data.SenderID) .. " — " .. validReason)
            CustomLobbyLog.Received(data, validReason)
            return
        end
        local accepted, acceptReason = message.Accept(self, data)
        if not accepted then
            acceptReason = acceptReason or "rejected"
            WARN("CustomLobby: rejected message " .. tostring(data.Type) .. " from " .. tostring(data.SenderID) .. " — " .. acceptReason)
            CustomLobbyLog.Received(data, acceptReason)
            return
        end
        CustomLobbyLog.Received(data)
        message.Handler(self, data)
    end,

    --- Destroys the C-object and the trash bag.
    ---@param self UICustomLobbyInstance
    Destroy = function(self)
        self.Trash:Destroy()
        return MohoLobbyMethods.Destroy(self)
    end,

    --#endregion
}
