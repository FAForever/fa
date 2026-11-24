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

local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")

--- /whisper <player> [message]: private-message one player.
---   * `/w Jip hi there`  — sends "hi there" to Jip once, leaving your current target unchanged;
---   * `/w Jip`           — makes Jip your sticky whisper target (the input bar shows it; /all clears it).
--- The target resolves against the lobby roster (seated humans + observers), so an unknown name is
--- reported as the invalid-target feedback before anything is sent.
---@type UICustomLobbyChatCommand
Command = {
    Name = 'whisper',
    Aliases = { 'w', 'pm', 'private' },
    Description = 'Whisper a player privately (by nickname). Add a message to send it once, or omit it to keep whispering them.',
    Params = {
        { Name = 'target', Type = 'Peer' },
        { Name = 'message', Type = 'Rest', Optional = true },
    },
    Accept = function(args)
        if args.target == CustomLobbyLocalModel.GetSingleton().LocalPeerId() then
            return false, "/whisper: you can't whisper yourself."
        end
        return true
    end,
    Execute = function(args, ctx)
        if args.message then
            -- one-shot: send to the named player without disturbing the sticky target
            ctx.Controller.SendTo(args.message, args.target)
        else
            -- make them the sticky whisper target
            ctx.Controller.SetRecipient(args.target)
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
