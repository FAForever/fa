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

local CustomLobbyLog = import("/lua/ui/lobby/customlobby/customlobbylog.lua")

--- How many of the latest messages it shows. The game's own log file has all of them.
local MaxLines = 20

local KindText = { broadcast = "to all", send = "to", recv = "from" }

--- One message of the log as text: `01:23 SetPlayers to all`.
---@param entry UICustomLobbyLogEntry
---@return string
local function Describe(entry)
    local seconds = math.floor(entry.Time)
    local line = string.format("  %02d:%02d  %s  %s", math.floor(seconds / 60), math.mod(seconds, 60),
        entry.Type, KindText[entry.Kind] or "?")
    if entry.Peer then
        line = line .. " " .. import("/lua/ui/lobby/customlobby/customlobbycontroller.lua").FindNameForOwner(entry.Peer)
    end
    if entry.Error then
        line = line .. "  [" .. entry.Error .. "]"
    end
    return line
end

--- /log: writes the latest network messages of this lobby into the chat, for this player only.
---@type UICustomLobbyChatCommand
Command = {
    Name = 'log',
    Description = "Show the lobby's latest network messages.",
    Execute = function(_, ctx)
        local entries = CustomLobbyLog.GetSingleton().Entries()
        local total = table.getn(entries)
        local first = math.max(1, total - MaxLines + 1)
        ctx.Controller.AppendLocalSystem(string.format("Log (%d of %d messages):", total - first + 1, total))
        for index = first, total do
            ctx.Controller.AppendLocalSystem(Describe(entries[index]))
        end
    end,
}

-------------------------------------------------------------------------------
--#region Debugging

--- Hot-reload hook: re-registers this command against the (freshly imported) registry.
---@param newModule any
function __moduleinfo.OnReload(newModule)
    import("/lua/ui/lobby/customlobby/social/commands/customlobbychatcommandregistry.lua").Register(newModule.Command)
end

--- Hot-reload hook: schedules the re-import so `OnReload` fires with the freshly-loaded module.
function __moduleinfo.OnDirty()
    ForkThread(function()
        WaitFrames(1)
        import(__moduleinfo.name)
    end)
end

--#endregion
