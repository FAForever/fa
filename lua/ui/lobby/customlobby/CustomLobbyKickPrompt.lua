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
-- confirms it and may add a message the kicked player sees. The last message is remembered (the
-- legacy lobby's `lastKickMessage` pref) and offered again next time. Cancelling kicks nobody.

local Prefs = import("/lua/user/prefs.lua")

--- The pref holding the last kick message (the legacy lobby's key, so it carries over).
local LastMessageKey = 'lastKickMessage'

--- The open prompt, or false; it hangs off frame 0, so the lobby closes it with the rest (`Close`).
---@type InputDialog | false
local Instance = false

--- Asks the host to confirm removing `name`, with an optional message, then runs `kick(message)`.
--- Enter or OK confirms; Cancel, Esc or a click outside kicks nobody.
---@param name string
---@param kick fun(message: string)
function Open(name, kick)
    Close()
    local UIUtil = import("/lua/ui/uiutil.lua")
    local last = Prefs.GetFromCurrentProfile(LastMessageKey) or ""
    Instance = UIUtil.CreateInputDialog(GetFrame(0), "Remove " .. tostring(name) .. "? Message (optional):",
        function(dialog, message)
            Instance = false
            message = message or ""
            Prefs.SetToCurrentProfile(LastMessageKey, message)
            kick(message)
        end, nil, last)
end

--- Closes the prompt if open, kicking nobody.
function Close()
    if Instance and not IsDestroyed(Instance) then
        Instance:Close()
    end
    Instance = false
end
