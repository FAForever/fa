--*****************************************************************************
--* FAF notes:
--* This file is the engine-facing entry point for the custom-game lobby. It is a
--* thin wrapper: the lobby itself is under `customlobby/`.
--*
--* The engine and the menus call CreateLobby / HostGame / JoinGame /
--* ConnectToPeer / DisconnectFromPeer on this module, exactly as before, so no
--* caller needs to change. See `customlobby/CLAUDE.md` and
--* `TARGET_ARCHITECTURE.md`.
--*****************************************************************************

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

local MenuCommon = import("/lua/ui/menus/menucommon.lua")
local EscapeHandler = import("/lua/ui/dialogs/eschandler.lua")

local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyInterface = import("/lua/ui/lobby/customlobby/customlobbyinterface.lua")
local CustomLobbyQuestion = import("/lua/ui/lobby/customlobby/customlobbyquestion.lua")
local CustomLobbyExtensions = import("/lua/ui/lobby/customlobby/customlobbyextensions.lua")
local CustomLobbyClientLink = import("/lua/ui/lobby/customlobby/client/customlobbyclientlink.lua")
local CustomLobbySession = import("/lua/ui/lobby/customlobby/customlobbysession.lua")
local CustomLobbyLog = import("/lua/ui/lobby/customlobby/customlobbylog.lua")

local maxConnections = 16

---@type UICustomLobbyInstance | false
local Instance = false

--- Whether a lobby is open, for hooks: an empty table while one is (see "Names for hooks" below).
---@type table | false
GUI = false

--- Whether this process is the FAF sync-replay server rather than a player's game.
local IsSyncReplayServer = HasCommandLineArg("/syncreplay") and HasCommandLineArg("/gpgnet")

--- Messages the FAF client sends into the game over the `localPort == -1` path, by `command_id`.
--- The legacy lobby's table had one entry, a no-op. The engine refuses this path once there is a lobby, so what the
--- client has to say to an open one comes through `ConnectToPeer`.
local GpgNetMessageHandlers = {
    ConnectivityState = function()
    end,
}

--- Handles one message from the FAF client: a JSON object `{ command_id, arguments }`.
---@param jsonBlob string
function HandleGPGNetMessage(jsonBlob)
    local ok, message = pcall(import("/lua/system/dkson.lua").json.decode, jsonBlob)
    if not ok or type(message) ~= 'table' then
        WARN("CustomLobby: unreadable GpgNet message: " .. tostring(jsonBlob))
        return
    end
    local handler = GpgNetMessageHandlers[message.command_id]
    if not handler then
        WARN("CustomLobby: unhandled GpgNet message: " .. tostring(jsonBlob))
        return
    end
    handler(unpack(message.arguments or {}))
end

--- Starts a synchronous replay session for the sync-replay server (legacy lobby, unchanged).
---@param replayID any
function StartSyncReplaySession(replayID)
    local UIUtil = import("/lua/ui/uiutil.lua")
    SetFrontEndData('syncreplayid', replayID)
    local dialog = UIUtil.QuickDialog(GetFrame(0), "Downloading the replay file...")
    LaunchReplaySession('gpgnet://' .. GetCommandLineArg('/gpgnet', 1)[1] .. '/'
        .. import("/lua/user/prefs.lua").GetFromCurrentProfile('Name'))
    dialog:Destroy()
    UIUtil.QuickDialog(GetFrame(0), "You dont have this map.", "Exit", function() ExitApplication() end)
end

--- Called by the engine / menus to create a new (unconnected) lobby.
--- Matches the legacy signature so existing callers (uimain, gameselect,
--- gamecreate, onlineprovider) work unchanged.
---@param protocol UILobbyProtocol
---@param localPort number
---@param desiredPlayerName string
---@param localPlayerUID? UILobbyPeerId
---@param natTraversalProvider? userdata
---@param over Control
---@param exitBehavior fun()
function CreateLobby(protocol, localPort, desiredPlayerName, localPlayerUID, natTraversalProvider, over, exitBehavior)
    -- The FAF client pokes GPGNet messages in through here with localPort == -1: the message is
    -- a JSON string in `desiredPlayerName`. Handled as the legacy lobby did (HandleGPGNetMessage).
    if localPort == -1 then
        HandleGPGNetMessage(desiredPlayerName)
        return
    end

    -- the sync-replay server starts a replay session through this entry point too
    if IsSyncReplayServer then
        StartSyncReplaySession(localPlayerUID)
        return
    end

    -- Hand the front-end's escape handler back so ours can take over.
    MenuCommon.MenuCleanup()

    -- Clean slate: drop any residue from a previous lobby session (e.g. a re-host after leaving)
    -- before we build this one. Frees everything registered in the session trash.
    CustomLobbySession.Teardown()

    -- Models first, then the view (so its components subscribe to a live model),
    -- then the lobby object (whose callbacks write the model).
    -- TODO: derive SlotCount from the chosen map instead of a fixed default.
    CustomLobbyLaunchModel.SetupSingleton()
    CustomLobbySessionModel.SetupSingleton(8)
    CustomLobbyLocalModel.SetupSingleton()
    CustomLobbyExtensions.LoadFromMods()
    CustomLobbyInterface.SetupSingleton()
    GUI = {}

    Instance = InternalCreateLobby(
        import("/lua/ui/lobby/customlobby/customlobbyinstance.lua").CustomLobbyInstance,
        protocol, localPort, maxConnections, desiredPlayerName, localPlayerUID, natTraversalProvider
    )

    -- Esc and the Leave button go through here: they ask first (Story 26 / L26)
    LeaveBehavior = exitBehavior or false
    EscapeHandler.PushEscapeHandler(function()
        Leave(false)
    end)
end

--- What leaving returns to (the menu that opened the lobby); set by CreateLobby.
---@type fun() | false
LeaveBehavior = false

--- The open "leave the lobby?" prompt, so a second Esc doesn't stack another one.
---@type Control | false
local LeavePrompt = false

local function CloseLeavePrompt()
    if LeavePrompt and not IsDestroyed(LeavePrompt) then
        LeavePrompt:Close()
    end
    LeavePrompt = false
end

--- Leaves the lobby. Unless `confirmed`, asks first. Launched by the FAF client (`/gpgnet`), leaving
--- quits the game to the desktop, as the legacy lobby did — there is no menu to return to that the
--- client knows about; otherwise it returns to the menu that opened the lobby. The controller calls
--- this with `confirmed` after an ejection or a given-up host timeout, which were the prompt already.
---@param confirmed boolean
function Leave(confirmed)
    if not confirmed then
        if LeavePrompt and not IsDestroyed(LeavePrompt) then
            return
        end
        local text = HasCommandLineArg("/gpgnet") and "Leave the lobby and quit the game?" or "<LOC lobby_0000>Exit game lobby?"
        LeavePrompt = CustomLobbyQuestion.Ask(text, "<LOC _Yes>Yes", function() Leave(true) end, "<LOC _No>No")
        return
    end
    CloseLeavePrompt()
    EscapeHandler.PopEscapeHandler()
    CloseLobby()
    if HasCommandLineArg("/gpgnet") then
        ExitApplication()
        return
    end
    local behavior = LeaveBehavior
    LeaveBehavior = false
    if behavior then
        behavior()
    end
end

--- Every lobby window that hangs off frame 0 rather than the interface, closed when the lobby ends:
--- left open at launch, a dialog would sit on top of the game (Story 26).
local function CloseLobbyWindows()
    local customlobby = "/lua/ui/lobby/customlobby/"
    for _, path in {
        "modselect/customlobbymodselect.lua",
        "optionselect/customlobbyoptionselect.lua",
        "unitselect/customlobbyunitcompare.lua",
        "unitselect/customlobbyunitselect.lua",
        "presetselect/customlobbypresetselect.lua",
        "settings/customlobbysettingsdialog.lua",
        "customlobbybalancepreview.lua",
        "customlobbylargepreview.lua",
        "customlobbybriefing.lua",
        "customlobbykickprompt.lua",
    } do
        local ok, err = pcall(function() import(customlobby .. path).Close() end)
        if not ok then
            WARN("CustomLobby: closing " .. path .. " failed — " .. tostring(err))
        end
    end
    pcall(function() import(customlobby .. "customlobbycontextmenu.lua").Hide() end)
    pcall(function() import(customlobby .. "slots/customlobbyslotpickers.lua").Hide() end)
    pcall(function() import(customlobby .. "customlobbycontroller.lua").CloseDialogs() end)
    CloseLeavePrompt()
end

--- Closes the lobby: its windows, the interface, the engine lobby object, then everything in the
--- session trash, in that order (design/session-trashbag-teardown.md, open decision #1: the interface
--- and the lobby object stay out of the shared bag so this order is fixed — the views go before the
--- models they observe). Used both when the player leaves and when the game launches. Idempotent.
function CloseLobby()
    CloseLobbyWindows()
    CustomLobbyInterface.DestroySingleton()
    GUI = false
    if Instance then
        local closing = Instance
        Instance = false
        closing:Destroy()
    end
    CustomLobbySession.Teardown()
    CustomLobbyClientLink.Reset()
    -- wipe the network traffic log so the next lobby starts with a clean feed
    CustomLobbyLog.Clear()
end

--- Called once the engine has launched the game (the controller's `OnGameLaunched`): the lobby is
--- over, so free it the way the legacy lobby's `GameLaunched` did. Left alive, the interface, the
--- dialogs and the lobby object would outlive the match in the persistent front-end state, and the
--- next lobby (a skirmish after the game, say) would be built while the previous one still exists.
function OnGameLaunched()
    CloseLobby()
    MenuCommon.MenuCleanup()
end

--- Hosts the lobby created by `CreateLobby`.
---@param desiredGameName string
---@param scenarioFileName FileName
---@param inSinglePlayer boolean
function HostGame(desiredGameName, scenarioFileName, inSinglePlayer)
    if not Instance then
        return
    end
    local scenario = string.gsub(scenarioFileName, ".v%d%d%d%d_scenario.lua", "_scenario.lua") --[[@as FileName]]
    CustomLobbyLaunchModel.SetScenario(CustomLobbyLaunchModel.GetSingleton(), scenario)
    CustomLobbyLocalModel.GetSingleton().SinglePlayer:Set(inSinglePlayer and true or false)
    -- the discovery service reads the name back through GameConfigRequested
    Instance.GameName = Instance:MakeValidGameName(desiredGameName or '')
    Instance:HostGame()
end

--- Joins the lobby created by `CreateLobby`.
---@param address GPGNetAddress
---@param asObserver boolean
---@param playerName? string
---@param uid? UILobbyPeerId
function JoinGame(address, asObserver, playerName, uid)
    if Instance then
        -- the browser's "Observe" button: the controller asks the host for an observer place
        Instance.JoinAsObserver = asObserver and true or false
        Instance:JoinGame(address, playerName, uid)
    end
end

--- Called by the engine (on the GpgNet path, by the FAF client). A loopback address is the ICE
--- adapter's local proxy for that peer: drop any direct link first, as the legacy lobby did. A message of the
--- client's to the lobby comes this way too, with the link's name as address and the message as name.
function ConnectToPeer(addressAndPort, name, uid)
    if addressAndPort == CustomLobbyClientLink.Command then
        CustomLobbyClientLink.Receive(name, uid)
        return
    end
    LOG("CustomLobby: ConnectToPeer " .. tostring(name) .. " (" .. tostring(uid) .. ") at " .. tostring(addressAndPort))
    if not Instance then
        return
    end
    if string.find(tostring(addressAndPort), '127.0.0.1', 1, true) then
        DisconnectFromPeer(uid)
    end
    Instance:ConnectToPeer(addressAndPort, name, uid)
end

--- Called by the engine (on the GpgNet path, by the FAF client).
function DisconnectFromPeer(uid)
    LOG("CustomLobby: DisconnectFromPeer " .. tostring(uid))
    if Instance then
        Instance:SendDisconnectedToServer(uid)
        Instance:DisconnectFromPeer(uid)
    end
end

-------------------------------------------------------------------------------
--#region Names for hooks
--
-- The engine appends the hooks of this file to it, so a hook that reads a name which isn't there keeps the whole lobby
-- from opening. scfa-re, fa-coop and Nomads wrap functions of the former lobby as they load, so these keep their names.
-- What they wrap is never called: such a hook loads, and changes nothing. Nothing in the lobby uses this region, and it
-- can go once those hooks do without it. UI mods extend the lobby through CustomLobbyExtensions instead.
--
-- tests/utility/lobbyhooks.spec.lua checks the names.

--- The state of the former lobby, which is never set.
gameInfo = false
lobbyComm = false
localPlayerID = false
HostUtils = false

MessageHandlers = {}

FactionData = import("/lua/factions.lua")
FACTION_NAMES = {}
for _, faction in FactionData.Factions do
    table.insert(FACTION_NAMES, faction.Key)
end
table.insert(FACTION_NAMES, "random")

function CreateUI() end
function CreateSlotsUI() end
function GetGameSettings() end
function InitLobbyComm() end
function SetGameOptions() end
function SetSlotInfo() end
function ShowLobbyOptionsDialog() end
function TryLaunch() end
function UpdateGame() end
function refreshObserverList() end

--- The seat of a player. scfa-re's engine asks for it.
---@param id UILobbyPeerId
---@return number | nil
function FindSlotForID(id)
    for slot, player in CustomLobbyLaunchModel.GetSingleton().Players do
        if player() and player().OwnerID == id then
            return slot
        end
    end
    return nil
end

--- How many players and AIs have a seat. scfa-re's launcher asks for it.
---@return number
function GetPlayerCount()
    local count = 0
    for _, player in CustomLobbyLaunchModel.GetSingleton().Players do
        if player() then
            count = count + 1
        end
    end
    return count
end

--- Leaves the lobby without asking. scfa-re's engine calls it to get back to its launcher.
function ReturnToMenu()
    Leave(true)
end

--#endregion
