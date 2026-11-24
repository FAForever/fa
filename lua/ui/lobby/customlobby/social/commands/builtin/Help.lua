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

local Registry = import("/lua/ui/lobby/customlobby/social/commands/customlobbychatcommandregistry.lua")

--- /help: lists every registered chat command as local system lines.
---@type UICustomLobbyChatCommand
Command = {
    Name = 'help',
    Aliases = { '?' },
    Description = 'List the available chat commands.',
    Execute = function(_, ctx)
        ctx.Controller.AppendLocalSystem("Chat commands:")
        for _, cmd in Registry.GetAll() do
            local params = ''
            if cmd.Params then
                for _, p in cmd.Params do
                    params = params .. string.format(p.Optional and " [%s]" or " <%s>", p.Name)
                end
            end
            local aliases = ''
            if cmd.Aliases and table.getn(cmd.Aliases) > 0 then
                aliases = " (/" .. table.concat(cmd.Aliases, ", /") .. ")"
            end
            ctx.Controller.AppendLocalSystem(string.format("  /%s%s%s — %s", cmd.Name, params, aliases, cmd.Description or ''))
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
