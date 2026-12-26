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

-- The host's kick prompt (Stories L36 and L161): before a player or observer is removed, the host
-- confirms it and may add a message the kicked player sees. The last message is offered again as long as
-- the lobby lasts, but not in the next one, whose players it has nothing to do with. Cancelling kicks nobody.

local CustomLobbyQuestion = import("/lua/ui/lobby/customlobby/customlobbyquestion.lua")

--- The last kick message of this lobby.
local LastMessage = ""

--- The open prompt, or false; it hangs off frame 0, so the lobby closes it with the rest (`Close`).
---@type Popup | false
local Instance = false

--- Closes the prompt if open, kicking nobody.
local function ClosePrompt()
    if Instance and not IsDestroyed(Instance) then
        Instance:Close()
    end
    Instance = false
end

--- Asks the host to confirm removing `name`, with an optional message, then runs `kick(message)`.
--- Enter or OK confirms; Cancel, Esc or a click outside kicks nobody.
---@param name string
---@param kick fun(message: string)
function Open(name, kick)
    ClosePrompt()
    Instance = CustomLobbyQuestion.Prompt("Remove " .. tostring(name) .. "? Message (optional):", LastMessage,
        function(message)
            Instance = false
            LastMessage = message
            kick(message)
        end)
end

--- The lobby ends: closes the prompt if open, and forgets the last message.
function Close()
    ClosePrompt()
    LastMessage = ""
end
