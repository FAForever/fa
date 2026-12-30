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

-- The lobby chat **slash-command registry + parser + dispatcher**. A trimmed sibling of the in-game
-- /lua/ui/game/chat/commands/ChatCommandRegistry.lua, built on the lobby's own peers/slots instead of
-- the sim's armies (see ../chat-design.md § "Roadmap — slice 2"). CustomLobbyChatController.Send routes
-- a '/'-prefixed line here; everything else is sent as chat.
--
--   /whisper Jip hello   ->  Tokenize -> "whisper", {"Jip","hello"}
--                            Lookup("whisper")  (resolves aliases /w /pm /private)
--                            ParseArgs (the Peer resolver turns "Jip" into its OwnerID; Rest joins "hello")
--                            Accept (per-invocation gate — host-gating lives HERE, not at register time,
--                                    because IsHost only flips after the connection handshake)
--                            Execute
--
-- `Accept`/`Execute` are user code, so each runs under pcall — a throw becomes a reported soft failure,
-- never an exception up through the edit-box handler. Dispatch returns `(handled, errorText)`; the chat
-- controller surfaces `errorText` as a local system line (the "unknown command / invalid target"
-- feedback, USER_STORIES § K).

local Types = import("/lua/ui/lobby/customlobby/social/commands/customlobbychatcommandtypes.lua")

--- One declared parameter in a command's signature; `Type` picks the resolver (see the Types module).
---@class UICustomLobbyChatCommandParam
---@field Name     string
---@field Type     UICustomLobbyChatCommandParamType
---@field Optional boolean?

--- Per-invocation context handed to `Accept` / `Execute`: the chat send pipeline + feed model + raw line.
---@class UICustomLobbyChatCommandContext
---@field Controller table          # ../CustomLobbyChatController.lua (SetRecipient / Send / AppendLocalSystem)
---@field Model      UICustomLobbyChatModel
---@field SourceText string

--- A registered slash-command.
---@class UICustomLobbyChatCommand
---@field Name        string
---@field Aliases?    string[]
---@field Description string
---@field Params?     UICustomLobbyChatCommandParam[]
---@field Accept?     fun(args: table, ctx: UICustomLobbyChatCommandContext): boolean, string?
---@field Execute     fun(args: table, ctx: UICustomLobbyChatCommandContext)

--- Registered commands by lower-cased canonical name.
---@type table<string, UICustomLobbyChatCommand>
local Commands = {}

--- Lower-cased alias -> canonical name (so `/w` resolves to `/whisper`).
---@type table<string, string>
local Aliases = {}

--- The builtins are registered once, lazily (on the first dispatch), to avoid a load-order dependency.
local Installed = false

-------------------------------------------------------------------------------
--#region Registration

--- Registers (or replaces) a command and its aliases.
---@param cmd UICustomLobbyChatCommand
function Register(cmd)
    assert(cmd and cmd.Name, "CustomLobby chat command requires a name.")
    assert(cmd.Execute, "CustomLobby chat command requires an Execute function.")

    local key = string.lower(cmd.Name)
    local previous = Commands[key]
    if previous and previous.Aliases then
        for _, alias in previous.Aliases do
            Aliases[string.lower(alias)] = nil
        end
    end

    Commands[key] = cmd
    if cmd.Aliases then
        for _, alias in cmd.Aliases do
            Aliases[string.lower(alias)] = key
        end
    end
end

--- Every registered command (canonical entries only), name-sorted — for `/help`.
---@return UICustomLobbyChatCommand[]
function GetAll()
    local result = {}
    for _, cmd in Commands do
        table.insert(result, cmd)
    end
    table.sort(result, function(a, b) return a.Name < b.Name end)
    return result
end

--- The command matching `name` (canonical or alias), case-insensitive, or nil.
---@param name string
---@return UICustomLobbyChatCommand?
function Lookup(name)
    local key = string.lower(name)
    local cmd = Commands[key]
    if cmd then
        return cmd
    end
    local canonical = Aliases[key]
    return canonical and Commands[canonical] or nil
end

--- Forgets every command, so the next use starts from the builtins.
function Reset()
    Commands = {}
    Aliases = {}
    Installed = false
end

--- Registers the builtin commands once. Imported lazily (not at module load) so the builtins can import
--- this registry back without an import cycle. Idempotent.
function EnsureInstalled()
    if Installed then
        return
    end
    Installed = true
    local builtins = {
        "/lua/ui/lobby/customlobby/social/commands/builtin/whisper.lua",
        "/lua/ui/lobby/customlobby/social/commands/builtin/all.lua",
        "/lua/ui/lobby/customlobby/social/commands/builtin/help.lua",
        "/lua/ui/lobby/customlobby/social/commands/builtin/log.lua",
    }
    for _, path in builtins do
        local ok, module = pcall(import, path)
        if ok and module and type(module.Command) == 'table' then
            local registered, err = pcall(Register, module.Command)
            if not registered then
                WARN("CustomLobby: chat command from " .. path .. " failed to register — " .. tostring(err))
            end
        else
            WARN("CustomLobby: chat command module " .. path .. " did not load a Command table")
        end
    end
end

--#endregion

-------------------------------------------------------------------------------
--#region Parsing

--- "whisper Jip hello" -> "whisper", {"Jip", "hello"}; nil when the body is empty.
---@param body string
---@return string?, string[]
local function Tokenize(body)
    local tokens = {}
    for word in string.gfind(body, "%S+") do
        table.insert(tokens, word)
    end
    if table.getn(tokens) == 0 then
        return nil, {}
    end
    local name = table.remove(tokens, 1)
    return name, tokens
end

--- Resolves `tokens` against `cmd.Params` into a named `args` table, or returns an error string. A
--- `Rest` param swallows every remaining token (joined with spaces); the rest use the Types resolvers.
---@param cmd UICustomLobbyChatCommand
---@param tokens string[]
---@return table?, string?
local function ParseArgs(cmd, tokens)
    local args = {}
    if not cmd.Params then
        return args, nil
    end

    local idx = 1
    for _, param in cmd.Params do
        if param.Type == 'Rest' then
            local remaining = {}
            while tokens[idx] do
                table.insert(remaining, tokens[idx])
                idx = idx + 1
            end
            if table.getn(remaining) == 0 then
                if not param.Optional then
                    return nil, string.format("/%s: missing <%s>.", cmd.Name, param.Name)
                end
            else
                args[param.Name] = table.concat(remaining, ' ')
            end
        else
            local token = tokens[idx]
            if not token then
                if not param.Optional then
                    return nil, string.format("/%s: missing <%s>.", cmd.Name, param.Name)
                end
                idx = idx + 1
            else
                local resolver = Types.Resolvers[param.Type]
                if not resolver then
                    return nil, string.format("/%s: unknown parameter type '%s'.", cmd.Name, tostring(param.Type))
                end
                local ok, value = resolver(token)
                if not ok then
                    return nil, string.format("/%s: %s", cmd.Name, value or ("invalid <" .. param.Name .. ">."))
                end
                args[param.Name] = value
                idx = idx + 1
            end
        end
    end
    return args, nil
end

--#endregion

-------------------------------------------------------------------------------
--#region Dispatch

--- Parses a '/'-prefixed chat line and runs the matching command. Returns:
---   (true,  nil)      the command ran (or was Accept-rejected with its own reported reason);
---   (false, errText)  slash-prefixed but it failed — the caller surfaces errText as a system line;
---   (false, nil)      a lone '/' or whitespace — the caller may treat it as ordinary text.
---@param text string
---@return boolean handled
---@return string? errorText
function Dispatch(text)
    if type(text) ~= 'string' or string.sub(text, 1, 1) ~= '/' then
        return false, nil
    end
    EnsureInstalled()

    local name, tokens = Tokenize(string.sub(text, 2))
    if not name then
        return false, nil
    end

    local cmd = Lookup(name)
    if not cmd then
        return false, string.format("Unknown command /%s. Type /help for the list.", name)
    end

    local args, parseErr = ParseArgs(cmd, tokens)
    if not args then
        return false, parseErr
    end

    local ctx = {
        Controller = import("/lua/ui/lobby/customlobby/social/customlobbychatcontroller.lua"),
        Model = import("/lua/ui/lobby/customlobby/social/customlobbychatmodel.lua").GetSingleton(),
        SourceText = text,
    }

    if cmd.Accept then
        local pcallOk, ok, reason = pcall(cmd.Accept, args, ctx)
        if not pcallOk then
            WARN("CustomLobby: /" .. cmd.Name .. " Accept threw — " .. tostring(ok))
            return false, string.format("/%s: command errored while validating.", cmd.Name)
        end
        if not ok then
            return false, reason or string.format("/%s: command rejected.", cmd.Name)
        end
    end

    local executeOk, err = pcall(cmd.Execute, args, ctx)
    if not executeOk then
        WARN("CustomLobby: /" .. cmd.Name .. " Execute threw — " .. tostring(err))
        return false, string.format("/%s: command errored while running.", cmd.Name)
    end
    return true, nil
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

--- Hot-reload hook: re-imports this module, then re-registers the builtins against the fresh registry.
function __moduleinfo.OnDirty()
    ForkThread(
        function()
            WaitFrames(2)
            local reloaded = import(__moduleinfo.name)
            reloaded.EnsureInstalled()
        end
    )
end

--#endregion
