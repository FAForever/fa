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

-- The lobby chat **send pipeline** — the edit box's entry point. It decides command-vs-chat and writes
-- the chat model (CustomLobbyChatModel); it never touches the wire itself. Mirrors the in-game
-- ChatController.Send split (/lua/ui/game/chat/ChatController.lua):
--
--   Send(text)
--     ├─ '/' prefix? → a chat command, dispatched through CustomLobbyChatCommandRegistry — handled
--     │                 locally, NOTHING goes on the wire; an unknown command / bad argument becomes a
--     │                 local system line (the command's error text)
--     └─ plain text → echo an optimistic `Pending` line to the current target (the sticky `Recipient`:
--                      public, or a whisper) via `Emit`, then hand it to the controller's RequestChat
--
-- The optimistic echo is shown immediately; when the host's authoritative `ChatMessage` echo returns
-- (carrying the same id), CustomLobbyChatModel.Receive reconciles it to `Confirmed`. The host's own
-- send reconciles in the same frame (it doesn't loop back, so ProcessRequestChat displays it locally) —
-- same mechanism, see CustomLobbyController. A whisper (`Recipient` set) is delivered to the two
-- endpoints only; `SendTo` sends one line to a player without changing the sticky target.
--
-- The *wire* half (RequestChat / ProcessRequestChat / ProcessChatMessage) lives in CustomLobbyController
-- for consistency with every other Request*/Process* intent and the host-authority rule.

local CustomLobbyChatModel = import("/lua/ui/lobby/customlobby/social/customlobbychatmodel.lua")
local CustomLobbyChatCommandRegistry = import("/lua/ui/lobby/customlobby/social/commands/customlobbychatcommandregistry.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")

--- Appends a local-only system line (command feedback). Local to this peer; nothing is sent.
---@param text string
function AppendLocalSystem(text)
    CustomLobbyChatModel.AppendSystem(CustomLobbyChatModel.GetSingleton(), text)
end

--- Echoes a line optimistically (shown as `Pending`) and asks the host to relay it — the one place the
--- outgoing-line shape is built, shared by the public send and the whisper send. A `recipient` (a peer
--- OwnerID) makes it a whisper (`'all'`/nil = public). Records the line in the up/down recall history.
---@param text string
---@param recipient UILobbyPeerId | 'all' | nil
local function Emit(text, recipient)
    if not string.find(text, "%S") then   -- drop an all-whitespace body
        return
    end
    if recipient == 'all' then
        recipient = nil
    end

    local model = CustomLobbyChatModel.GetSingleton()
    local peerId = CustomLobbyLocalModel.GetSingleton().LocalPeerId()
    local id = CustomLobbyChatModel.NextId(peerId)

    -- shown immediately as Pending; the host's echo reconciles it to Confirmed (see the model's Receive)
    CustomLobbyChatModel.Append(model, {
        Id = id,
        SenderId = peerId,
        SenderName = CustomLobbyController.FindNameForOwner(peerId),
        Text = text,
        Status = 'Pending',
        Kind = recipient and 'whisper' or 'chat',
        Recipient = recipient and CustomLobbyController.FindNameForOwner(recipient) or false,
        Time = GetSystemTimeSeconds(),
    })
    CustomLobbyChatModel.AppendHistory(model, text)
    CustomLobbyController.RequestChat(text, id, recipient)
end

--- The edit box's entry point. A slash line is a chat command (dispatched locally, never broadcast; an
--- unknown command or bad argument surfaces a local system line — USER_STORIES § K); anything else is a
--- chat line sent to the current target (the sticky `Recipient`: public, or a whisper).
---@param text string
function Send(text)
    if not text or text == '' then
        return
    end

    if string.sub(text, 1, 1) == '/' then
        local handled, err = CustomLobbyChatCommandRegistry.Dispatch(text)
        if not handled and err then
            AppendLocalSystem(err)
        end
        return
    end

    Emit(text, CustomLobbyChatModel.GetSingleton().Recipient())
end

--- Sends one line to a specific player without changing the sticky target — backs `/w <name> <message>`.
---@param text string
---@param recipient UILobbyPeerId
function SendTo(text, recipient)
    Emit(text, recipient)
end

--- Sets the sticky send target: a peer OwnerID (whisper), or `'all'` for public. The input bar reflects
--- it; name-click-to-whisper and the `/whisper` / `/all` commands drive it.
---@param recipient UILobbyPeerId | 'all'
function SetRecipient(recipient)
    CustomLobbyChatModel.GetSingleton().Recipient:Set(recipient)
end

-------------------------------------------------------------------------------
--#region Debugging

--- Hot-reload hook: re-imports this module after a couple of frames (no state of its own).
function __moduleinfo.OnDirty()
    ForkThread(
        function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end
    )
end

--#endregion
