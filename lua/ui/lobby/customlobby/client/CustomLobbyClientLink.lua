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

-- The direct line between the lobby and the FAF client that started the game. Both sides send each other small
-- typed messages, `{ type = <name>, payload = <table> }`, as JSON over the GPGNet connection the game has to the
-- client anyway. Nobody else sees them: the client takes them off that line, so the server never gets one.
--
--   lobby -> client   `GpgNetSend('LobbyLink', <json>)`
--   client -> lobby   the GPGNet command `ConnectToPeer 'LobbyLink' <json> <left>`, the only one with a text that the
--                     engine hands to Lua while a lobby is open (`ConnectToPeer` in /lua/ui/lobby/lobby.lua). The
--                     engine reads into a buffer of 4096 bytes and drops the connection over what doesn't fit, so
--                     a long text comes in small parts, each with the number of those left
--
-- A client that knows the link starts the game with `/lobbylink`. Only then does the lobby open it with `Hello`, since
-- any other client would pass the message on to the server; and the client only answers a `Hello`, since any other
-- lobby would take the answer for a player. Both say in it which messages they understand.
--
-- TO ADD A FEATURE (see `CustomLobbyClientFeatures`, where the lobby's own ones are):
--   * something the client tells the lobby:  `On('<Type>', function(payload) ... end)`
--   * something the lobby tells the client:  `Send('<Type>', payload)`
--   * a control that needs the client:       show it while `Supports('<Type>')`, which follows the connection
-- A mod does the same through an extension of the lobby. What each type carries is written down in readme.md.

local json = import("/lua/system/dkson.lua").json
local LazyVarCreate = import("/lua/lazyvar.lua").Create

--- The version of the messages. It only goes up when an old side couldn't make sense of a new one; new types don't
--- need that, they are announced as features.
Version = 1

Command = 'LobbyLink'

---@class UICustomLobbyClientPeer
---@field Client string                     # its name and version, as shown to the player
---@field Version number
---@field Features table<string, boolean>   # the types it understands

--- The client on the other end, or false without one.
---@type LazyVar<UICustomLobbyClientPeer | false>
Peer = LazyVarCreate(false)

--- The handlers by message type.
---@type table<string, fun(payload: table)>
local Handlers = {}

---@param type string
---@param payload? table
local function Transmit(type, payload)
    -- an empty Lua table could be either, and a payload is always an object
    payload = setmetatable(payload or {}, { __jsontype = 'object' })
    local ok, message = pcall(json.encode, { type = type, payload = payload })
    if not ok then
        WARN("CustomLobby: can't send " .. type .. " to the client: " .. tostring(message))
    elseif GpgNetActive() then
        -- raises when the client is gone but the engine hasn't noticed
        local sent, err = pcall(GpgNetSend, Command, message)
        if not sent then
            WARN("CustomLobby: can't send " .. type .. " to the client: " .. tostring(err))
        end
    end
end

--- Handles a type of message from the client. A type has one handler; a new one replaces it.
---@param type string
---@param handler fun(payload: table)
function On(type, handler)
    Handlers[type] = handler
end

--- Whether a client is there that understands this type. Reads a LazyVar, so what derives from it stays current.
---@param type string
---@return boolean
function Supports(type)
    local peer = Peer()
    return peer and peer.Features[type] or false
end

--- Sends the client a message, if it understands it.
---@param type string
---@param payload? table
---@return boolean sent
function Send(type, payload)
    if not Supports(type) then
        return false
    end
    Transmit(type, payload)
    return true
end

--- Opens the link, if the client that started the game has one. The lobby calls it once its handlers are there.
function Open()
    if not HasCommandLineArg('/lobbylink') then
        return
    end
    local own = {}
    for name in Handlers do
        table.insert(own, name)
    end
    table.sort(own)
    Transmit('Hello', { version = Version, features = own })
end

--- The client answers.
---@param payload table
local function OnHello(payload)
    if type(payload.version) ~= 'number' or payload.version < 1 then
        WARN("CustomLobby: the client's Hello has no version")
        return
    end
    local features = {}
    for _, feature in type(payload.features) == 'table' and payload.features or {} do
        if type(feature) == 'string' then
            features[feature] = true
        end
    end
    Peer:Set({
        Client = type(payload.client) == 'string' and string.sub(payload.client, 1, 40) or "FAF client",
        Version = payload.version,
        Features = features,
    })
end

--- The parts of a long message that came so far.
---@type string[]
local Parts = {}

--- Takes a message from the client, or a part of one. Whatever is wrong with it only costs a line in the log.
---@param text string
---@param left? number | string     # how many parts are still to come
function Receive(text, left)
    table.insert(Parts, text)
    if (tonumber(left) or 0) > 0 then
        return
    end
    text = table.concat(Parts)
    Parts = {}
    local decoded, message = pcall(json.decode, text)
    if not decoded or type(message) ~= 'table' or type(message.type) ~= 'string' then
        WARN("CustomLobby: unreadable message from the client")
        return
    end
    local payload = type(message.payload) == 'table' and message.payload or {}
    if message.type == 'Hello' then
        OnHello(payload)
        return
    end
    local handler = Handlers[message.type]
    if not handler then
        -- a newer client may know more than we do
        LOG("CustomLobby: the client sent " .. message.type .. ", which this version doesn't know")
        return
    end
    local ok, err = pcall(handler, payload)
    if not ok then
        WARN("CustomLobby: handling " .. message.type .. " from the client failed: " .. tostring(err))
    end
end

--- Tells the client that there is no lobby any more to talk to, and forgets it and the handlers. The lobby calls it
--- when it is over, which a launch is too: in the game nobody takes the client's messages.
function Reset()
    if Peer() then
        Transmit('Goodbye')
    end
    Handlers = {}
    Parts = {}
    Peer:Set(false)
end
