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

-- The custom lobby's **public mod-extension surface** (Story L184 — a moddable lobby UI).
--
-- A UI mod extends the lobby by calling the named `Add*` points here, *not* by reaching into the
-- lobby's internals or monkey-patching globals (the fragility the rebuild set out to kill). Each point
-- appends to a declarative list the lobby already builds, so there is no new rendering path and a mod
-- can never corrupt the synced state — it composes at a defined seam, nothing more. It is the single
-- import a mod needs; the internals can move without breaking mods.
--
-- **How a mod uses it.** A UI mod that is switched on and holds a file `lua/ui/lobby/lobbyextensions.lua`
-- gets that file run each time a lobby opens, with the functions of the region "For mods" below as globals. (A
-- hook of a lobby file would do nothing: the engine applies UI mods' hooks to the game, not to the menus.)
--
--     AddSlotMenuItem({
--         Name = "mymod-poke",
--         Label = "Poke",
--         When = function(ctx) return ctx.player and not ctx.isYou end,
--         Action = function(ctx) LOG("poked " .. ctx.player.PlayerName) end,
--     })
--
-- Players who have the same mod can exchange messages of its own types. Everyone else ignores them:
--
--     AddMessageType({
--         Name = "MyModPoke",
--         Validate = function(lobby, data) return type(data.Text) == "string", "no Text" end,
--         Accept = function(lobby, data) return true end,
--         Handler = function(lobby, data) LOG(data.SenderID .. " pokes: " .. data.Text) end,
--     })
--     Broadcast({ Type = "MyModPoke", Text = "Hello" })     -- once the lobby is up, from a menu item for example
--
-- Every lobby starts without additions, so switching a mod off removes its own with the next lobby.
-- Of two additions with the same `Name`, the later one counts.
--
-- **What a mod may do.** Read the models, and change the lobby through the `Request*` intents of
-- `CustomLobbyController`, which the host authorises. A mod's function that raises an error is logged
-- and skipped; it never takes the lobby down.

local Mods = import("/lua/mods.lua")
local CustomLobbyChatCommandRegistry = import("/lua/ui/lobby/customlobby/social/commands/customlobbychatcommandregistry.lua")

--- A tab next to Chat and Observers.
---@class UICustomLobbySocialTabExtension
---@field Name string                                # identifies the addition
---@field Label string                               # keep it short, the tabs share one strip
---@field Create fun(parent: Control): Control       # builds the tab's content each time it is selected; the lobby sizes it, then calls its `Initialize()` if it has one
---@field Badge? LazyVar                             # a count shown after the label ("" hides it)

--- An entry of the menu a right-click on a slot opens.
---@class UICustomLobbySlotMenuExtension
---@field Name string                                # identifies the addition
---@field Label string
---@field When? fun(ctx: UICustomLobbySlotMenuContext): any   # whether to offer it for this slot (default always)
---@field Action fun(ctx: UICustomLobbySlotMenuContext)

--- A type of message between the players who have the mod, with the same three steps as the lobby's own messages.
---@class UICustomLobbyMessageExtension
---@field Name string                                # the `Type` of its messages
---@field Validate fun(lobby: UICustomLobbyInstance, data: UILobbyReceivedMessage): boolean, string?   # whether the content is usable, else why not; also run before sending
---@field Accept fun(lobby: UICustomLobbyInstance, data: UILobbyReceivedMessage): boolean, string?     # whether `data.SenderID` may send it, else why not
---@field Handler fun(lobby: UICustomLobbyInstance, data: UILobbyReceivedMessage)

---@type UICustomLobbySocialTabExtension[]
local SocialTabs = {}

---@type table<string, UICustomLobbyMessageHandler>
local MessageTypes = {}

---@type UICustomLobbySlotMenuExtension[]
local SlotMenuItems = {}

--- Adds `extension` to `list`, in place of the one with the same name if there is one.
---@param list table[]
---@param extension table
---@param required table<string, string>   # field -> expected type
---@return boolean added
local function Register(list, extension, required)
    for field, expected in required do
        if type(extension) ~= "table" or type(extension[field]) ~= expected then
            WARN("CustomLobby: ignored an extension without a valid '" .. field .. "' (" .. expected .. " expected)")
            return false
        end
    end
    for index, other in list do
        if other.Name == extension.Name then
            list[index] = extension
            return true
        end
    end
    table.insert(list, extension)
    return true
end

--- Runs a mod's function. An error is logged, and the call returns nil.
---@param name string
---@param callback function
---@return any
function Run(name, callback, ...)
    local ok, result = pcall(callback, unpack(arg))
    if not ok then
        WARN("CustomLobby: the lobby extension '" .. name .. "' failed: " .. tostring(result))
        return nil
    end
    return result
end

-------------------------------------------------------------------------------
--#region For mods

--- Adds a tab next to Chat and Observers. Tabs are built with the lobby, so one added while a lobby is
--- open appears in the next.
---@param tab UICustomLobbySocialTabExtension
---@return boolean added
function AddSocialTab(tab)
    return Register(SocialTabs, tab, { Name = "string", Label = "string", Create = "function" })
end

--- Adds an entry to the slot menu, after the lobby's own. `When` and `Action` get a copy of the slot's
--- state, so they can't change the lobby through it.
---@param item UICustomLobbySlotMenuExtension
---@return boolean added
function AddSlotMenuItem(item)
    return Register(SlotMenuItems, item, { Name = "string", Label = "string", Action = "function" })
end

--- Adds a chat slash-command. `command` has a `Name` (no leading slash), optional `Aliases`, an optional
--- `Accept(context)` gate, and an `Execute` that runs it locally — it is never broadcast. Replacing an
--- existing name is allowed (last wins), so a mod can override a builtin if it means to.
---@param command UICustomLobbyChatCommand
function AddChatCommand(command)
    CustomLobbyChatCommandRegistry.EnsureInstalled()
    CustomLobbyChatCommandRegistry.Register(command)
end

--- A check of a mod as the lobby calls it: one that fails refuses the message.
---@param name string
---@param check fun(lobby: UICustomLobbyInstance, data: UILobbyReceivedMessage): boolean, string?
---@return fun(lobby: UICustomLobbyInstance, data: UILobbyReceivedMessage): boolean, string?
local function GuardedCheck(name, check)
    return function(lobby, data)
        local ok, passed, reason = pcall(check, lobby, data)
        if not ok then
            return false, "the lobby extension '" .. name .. "' failed: " .. tostring(passed)
        end
        return passed and true or false, reason and tostring(reason) or nil
    end
end

--- Adds a type of message that players with this mod send each other. The lobby's own types can't be replaced.
---@param message UICustomLobbyMessageExtension
---@return boolean added
function AddMessageType(message)
    local checked = {}
    if not Register(checked, message, { Name = "string", Validate = "function", Accept = "function", Handler = "function" }) then
        return false
    end
    local name, handler = message.Name, message.Handler
    -- from in here: the messages know the controller, which knows the lobby
    if import("/lua/ui/lobby/customlobby/customlobbymessages.lua").CustomLobbyMessages[name] then
        WARN("CustomLobby: ignored the message type '" .. name .. "' of an extension: the lobby has one of that name")
        return false
    end
    MessageTypes[name] = {
        Validate = GuardedCheck(name, message.Validate),
        Accept = GuardedCheck(name, message.Accept),
        Handler = function(lobby, data) Run(name, handler, lobby, data) end,
    }
    return true
end

--- Sends a message of a type that a mod added.
---@param data table
---@param peerId? UILobbyPeerId
---@return boolean sent
local function SendOwn(data, peerId)
    if type(data) ~= "table" or not GetMessageType(data.Type) then
        WARN("CustomLobby: an extension can only send types that it added with AddMessageType")
        return false
    end
    return import("/lua/ui/lobby/customlobby/customlobbycontroller.lua").SendExtensionMessage(data, peerId)
end

--- Sends `data`, whose `Type` was added with `AddMessageType`, to everyone else in the lobby.
---@param data table
---@return boolean sent       # false while there is no connection yet, or for another type
function Broadcast(data)
    return SendOwn(data)
end

--- Sends `data`, whose `Type` was added with `AddMessageType`, to one player.
---@param peerId UILobbyPeerId
---@param data table
---@return boolean sent
function Send(peerId, data)
    if not peerId then
        WARN("CustomLobby: an extension's message has no receiver")
        return false
    end
    return SendOwn(data, peerId)
end

--#endregion

-------------------------------------------------------------------------------
--#region For the lobby

--- Where a mod keeps its additions, from the mod's own folder.
local ExtensionsFile = "/lua/ui/lobby/lobbyextensions.lua"

--- Drops the additions of the previous lobby and collects those of the UI mods that are switched on.
--- Runs before the interface is built.
function LoadFromMods()
    SocialTabs = {}
    SlotMenuItems = {}
    MessageTypes = {}
    CustomLobbyChatCommandRegistry.Reset()

    for _, mod in Mods.GetUiMods() do
        local file = mod.location .. ExtensionsFile
        if DiskGetFileInfo(file) then
            local environment = setmetatable({
                AddSocialTab = AddSocialTab,
                AddSlotMenuItem = AddSlotMenuItem,
                AddChatCommand = AddChatCommand,
                AddMessageType = AddMessageType,
                Broadcast = Broadcast,
                Send = Send,
            }, { __index = _G })
            Run(mod.name, doscript, file, environment)
        end
    end
end

---@return UICustomLobbySocialTabExtension[]
function GetSocialTabs()
    return SocialTabs
end

---@return UICustomLobbySlotMenuExtension[]
function GetSlotMenuItems()
    return SlotMenuItems
end

--- How to handle a type of message that a mod added.
---@param type any
---@return UICustomLobbyMessageHandler | nil
function GetMessageType(type)
    return type and MessageTypes[type] or nil
end

--#endregion
