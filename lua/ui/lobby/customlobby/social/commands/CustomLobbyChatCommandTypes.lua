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

-- Parameter-type resolvers for the lobby chat commands — the sibling of the in-game
-- /lua/ui/game/chat/commands/ChatCommandTypes.lua, resolving against the lobby's **peers** (seated
-- humans + observers) rather than the sim's armies. Each resolver takes a raw token and returns
-- `(true, value)` or `(false, errorMessage)`; they read the roster but never write it.

--- Tag identifying which `Resolvers` entry parses a parameter token.
---@alias UICustomLobbyChatCommandParamType 'Peer' | 'String' | 'Rest'

--- Param-type to resolver. (`Rest` is handled by the registry's parser, not here — it swallows the
--- remaining tokens — so it has no resolver entry.)
---@type table<string, fun(token: string): boolean, any>
Resolvers = {}

--- Resolves a nickname (optionally `@`-prefixed) into the human peer's OwnerID — a seated player or an
--- observer, never an AI. The "no player named 'X'" error is the invalid-whisper-target feedback
--- (USER_STORIES § K).
---@param token string
---@return boolean ok
---@return UILobbyPeerId | string ownerIdOrError
Resolvers.Peer = function(token)
    if string.sub(token, 1, 1) == '@' then
        token = string.sub(token, 2)
    end
    local owner = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua").FindOwnerForName(token)
    if owner then
        return true, owner
    end
    return false, string.format("no player named '%s'.", token)
end

--- Passthrough: any token is a valid string.
---@param token string
---@return boolean, string
Resolvers.String = function(token)
    return true, token
end
