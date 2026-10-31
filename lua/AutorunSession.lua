-- Launches a single-player session from a Lua config file given by `/autorun <configPath>`
local Prefs = import("/lua/user/prefs.lua")
local MapUtils = import("/lua/ui/maputil.lua")
local ModUtils = import("/lua/mods.lua")
local SinglePlayerLaunch = import("/lua/SinglePlayerLaunch.lua")

-- The engine doesn't log errors when the command line launch errors, so we fix that here
local function error(string)
    WARN(string.format('Error launching session: %s\n%s', string, debug.traceback()))
    _G.error(string)
end

-- Command line flag for diverting into a fully lua configured game run.
local configuredSessionCommandTrigger = '/autorun'

--- The mounted path of the `/autorun` config file, or nil without the argument
---@return FileName?
local function GetConfigLocation()
    local configArg = GetCommandLineArg(configuredSessionCommandTrigger, 1)
    local configLocation = configArg and configArg[1]
    if configLocation and string.sub(configLocation, 1, 1) ~= "/" then
        configLocation = "/config/"..configLocation
    end
    return configLocation
end

--- Whether the `/autorun` config asks to close the game when its session ends. Reads the config
--- itself, so it also works in the session's UI state, which doesn't share this module with the
--- front end that launched the session
---@return boolean
function ExitOnEnd()
    local configLocation = GetConfigLocation()
    if not configLocation then
        return false
    end
    local ok, module = pcall(import, configLocation)
    return ok and module.config and module.config.exitOnEnd == true or false
end

--- The `config` table of an `/autorun <configPath>` file. A path without a leading `/` is read from `/config/`.
--- The file runs in the main menu Lua state. `data` and `scenario` are serialized for the sim, so they can't hold functions or userdata
---@class AutorunConfig
---@field mapName? string map folder name or scenario file path. Defaults to the `/map` argument
---@field scenario? GameOptions game options to change. The rest use the `/map` defaults from `SinglePlayerLaunch.GetDefaultGameOptions`
---@field armies AutorunArmyConfig[] armies to create, at most one without `aikey`
---@field sim? AutorunSimConfig
---@field script? FileName sim module with `AutorunScript` functions
---@field data? any session-wide data, read in the sim with `AutorunGetGlobalData()`
---@field session? AutorunSessionConfig
---@field mods? AutorunModsConfig
---@field exitOnEnd? boolean close the game when the session ends, instead of opening the main menu

---@class AutorunArmyConfig
---@field spawn integer index into the map's army list (`ARMY_<spawn>` on most maps)
---@field aikey? string AI personality key from `/lua/ui/lobby/aitypes.lua`, such as `"rush"`. An army without one is the human player
---@field faction? integer index into `Factions` of `/lua/factions.lua` (1 UEF, 2 Aeon, 3 Cybran, 4 Seraphim). Defaults to random
---@field team? integer lobby team number. Armies with the same team are allied. Defaults to no team
---@field name? string defaults to the profile name for the human, and a random name for an AI
---@field colourIndex? integer player and army color. Defaults to one per spawn
---@field data? any data for this army, read in the sim with `AutorunGetAIBrainData(brain)`

--- Unset fields add no limit
---@class AutorunSimConfig
---@field targetSpeed? number game speed to set once the session starts
---@field maxGameSeconds? number game time after which the session ends
---@field maxRealSeconds? number real time after which the session ends. Counts from the launch, so it includes loading the map

---@class AutorunSessionConfig
---@field createReplay? boolean defaults to false
---@field RandomSeed? integer defaults to a random seed

--- The mods are saved as the mod manager selection in the preferences
---@class AutorunModsConfig
---@field ui? string[] UI mod UIDs. Defaults to the selected UI mods
---@field sim? string[] sim mod UIDs. Defaults to the selected sim mods

--- Functions a `script` module can define. Both run in the sim
---@class AutorunScript
---@field OnBeginSession? fun(scenarioInfo: table) runs at the end of `BeginSession`, after the initial units and alliances exist
---@field OnFirstGameTick? fun(scenarioInfo: table) runs in a thread one tick after `BeginSession`

---@param uiMods? string[]
---@param simMods? string[]
---@return table<string, boolean>
local function BuildModList(uiMods, simMods)
    local mods = {}
    if uiMods ~= nil then
        for _, uid in uiMods do
            mods[uid] = true
        end
    else
        local selectedUIMods = ModUtils.GetUiMods()
        for _, mod in selectedUIMods do
            mods[mod.uid] = true
        end
    end
    if simMods ~= nil then
        for _, uid in simMods do
            mods[uid] = true
        end
    else
        local selectedGameMods = ModUtils.GetGameMods()
        for _, mod in selectedGameMods do
            mods[mod.uid] = true
        end
    end
    return mods
end

--- Functions to call, in registration order, whenever an autorun session ends
--- because a configured game-time or real-time limit was reached.
--- table.insert into this directly to add a listener. Listeners run in a `pcall`, so they can't wait
---@type fun(reason: "maxGameTime" | "maxRealTime", gameTime: number, realTime: number)[]
AutorunOnSessionEndListeners = {}

--- End the session for `reason` (one of "maxGameTime" / "maxRealTime"), after
--- giving every AutorunOnSessionEndListeners entry a chance to observe it.
---@param reason string
---@param start number
local function EndSessionWithReason(reason, start)
    local gameTime = GetGameTimeSeconds()
    local realTime = GetSystemTimeSeconds() - start
    LOG("Session end: ", reason)
    for _, listener in AutorunOnSessionEndListeners do
        local ok, err = pcall(listener, reason, gameTime, realTime)
        if not ok then
            WARN("AutorunOnSessionEndListeners: listener error: " .. tostring(err))
        end
    end
    SessionEndGame()
    if ExitOnEnd() then
        WaitSeconds(0.1)
        LOG("Autorun session over, exiting")
        ExitApplication()
    end
end

--- Waits for the session to actually start, then applies an optional game
--- speed and ends the session once a configured game-time and/or real-time
--- limit is reached. No-op if none of the three are set.
---@param targetSpeed? number
---@param maxGameSeconds? number
---@param maxRealSeconds? number
local function ApplySimOptions(targetSpeed, maxGameSeconds, maxRealSeconds)
    local N = 100
    local start = GetSystemTimeSeconds()
    while not WorldIsPlaying() do
        coroutine.yield(N)
    end
    coroutine.yield(N)
    if targetSpeed then
        LOG("Setting game speed to: ", targetSpeed)
        SetGameSpeed(targetSpeed)
    end
    if maxGameSeconds and maxRealSeconds then
        -- Limit on both game time and real time
        while (
            ((GetSystemTimeSeconds() - start) < maxRealSeconds) and
            (GetGameTimeSeconds() < maxGameSeconds)
        ) do
            coroutine.yield(N)
        end
        EndSessionWithReason(
            (GetGameTimeSeconds() >= maxGameSeconds) and "maxGameTime" or "maxRealTime",
            start
        )
    elseif (not maxGameSeconds) and maxRealSeconds then
        -- Only limit on real time
        while (GetSystemTimeSeconds() - start) < maxRealSeconds do
            coroutine.yield(N)
        end
        EndSessionWithReason("maxRealTime", start)
    elseif maxGameSeconds and (not maxRealSeconds) then
        -- Only limit on game time
        while GetGameTimeSeconds() < maxGameSeconds do
            coroutine.yield(N)
        end
        EndSessionWithReason("maxGameTime", start)
    end
    -- else: no time limits configured, nothing to do
end

-- The main menu Lua state outlives sessions, so this stops a relaunch when a session ends and the main menu opens
local launched = false

--- Launch a full session configuration (map, scenario/session options, mods,
--- armies, script, time limits) from the Lua file given by `/autorun <configPath>`.
--- Lets a scripted/headless caller launch a fully specified single-player
--- session without going through the lobby UI.
---@param mapName? FileName from `/map`, used when the config has no `mapName`
function StartConfiguredSession(mapName)
    launched = true
    local configLocation = GetConfigLocation()
    if not configLocation then
        error("No config location specified, check your "..configuredSessionCommandTrigger.." argument")
    end
    _ALERT("Loading game configuration from:", configLocation)
    ---@type AutorunConfig
    local config = import(configLocation).config
    if not config then
        error("Config not found, please check the mounted "..configLocation.." file")
    end

    if config.mapName then
        local configMapName = SinglePlayerLaunch.FixupMapName(config.mapName)
        -- If the mapName appears to be valid on the command line then warn if
        -- it gets overridden by a config value.
        local cliMapName = mapName and SinglePlayerLaunch.FixupMapName(mapName, true)
        if cliMapName and cliMapName ~= configMapName then
            WARN("Command line provided map name (\""..mapName.."\") overridden by value from config (\""..configMapName.."\")")
        end
        mapName = configMapName
    elseif mapName then
        mapName = SinglePlayerLaunch.FixupMapName(mapName)
    else
        error("No map specified, set mapName in "..configLocation)
    end
    local scenario = MapUtils.LoadScenario(mapName)
    if not scenario then
        error("Unable to load map " .. mapName)
    end
    SinglePlayerLaunch.VerifyScenarioConfiguration(scenario)

    -- Same GameOptions defaults as a `/map`-launched session, with values overridden where specified from the autorun config.
    -- Additional options can exist in the config, which are also set here.
    scenario.Options = SinglePlayerLaunch.GetDefaultGameOptions()
    for k, v in (config.scenario or {}) do
        scenario.Options[k] = v
    end

    if config.script then
        scenario.autorunScript = config.script
    end
    -- Arbitrary session-wide data (not tied to any one army), fetch in-game
    -- with AutorunGetGlobalData(). Per-army data (armyConfig.data, below) is
    -- the equivalent for one AI brain, keyed by army name.
    scenario.autorunGlobalData = config.data
    scenario.autorunBrainData = {}

    local sessionInfo = {}
    sessionInfo.scenarioInfo = scenario
    sessionInfo.playerName = Prefs.GetFromCurrentProfile('Name') or 'Player'
    local sessionConfig = config.session or {}
    sessionInfo.createReplay = false
    if sessionConfig.createReplay ~= nil then
        sessionInfo.createReplay = sessionConfig.createReplay
    end
    sessionInfo.RandomSeed = sessionConfig.RandomSeed or Random()

    local modsConfig = config.mods or {}
    local mods = BuildModList(modsConfig.ui, modsConfig.sim)
    sessionInfo.scenarioMods = ModUtils.GetGameMods(mods)
    ModUtils.SetSelectedMods(mods)

    sessionInfo.teamInfo = {}
    local armies = scenario.Configurations.standard.teams[1].armies
    local armyCount = table.getn(armies)
    local configArmyCount = table.getn(config.armies or {})
    if configArmyCount == 0 then
        error("config.armies has no armies, expected a list of 1 to "..armyCount.." army tables")
    end
    ---@type table<integer, integer[]>
    local configIndicesBySpawn = {}
    for configIndex = 1, configArmyCount do
        local spawn = config.armies[configIndex].spawn
        if type(spawn) ~= "number" or spawn < 1 or spawn > armyCount or math.floor(spawn) ~= spawn then
            error(string.format("config.armies[%d].spawn is %s, expected an integer from 1 to %d (the army count of %s)",
                configIndex, tostring(spawn), armyCount, mapName))
        end
        local configIndices = configIndicesBySpawn[spawn]
        if configIndices then
            table.insert(configIndices, configIndex)
        else
            configIndicesBySpawn[spawn] = { configIndex }
        end
    end
    local duplicates = {}
    for spawn = 1, armyCount do
        local configIndices = configIndicesBySpawn[spawn]
        if configIndices and configIndices[2] then
            table.insert(duplicates, string.format("spawn %d in config.armies[%s]", spawn, table.concat(configIndices, "], [")))
        end
    end
    if duplicates[1] then
        error("Each army needs its own spawn, found duplicates: "..table.concat(duplicates, "; "))
    end

    local GetDefaultPlayerOptions = import("/lua/ui/lobby/lobbycomm.lua").GetDefaultPlayerOptions
    local numColors = table.getn(import("/lua/gamecolors.lua").GameColors.PlayerColors)
    local humanFound = false
    -- The sim numbers armies by their order in `teamInfo`, so armies are added in spawn order
    -- without gaps. A gap would shift the army indices.
    for spawn = 1, armyCount do
        local configIndices = configIndicesBySpawn[spawn]
        if not configIndices then
            continue
        end
        local armyConfig = config.armies[configIndices[1]]
        local armyName = armies[spawn]
        -- the sim reads fields such as `Team` from every army
        local playerOptions = GetDefaultPlayerOptions(sessionInfo.playerName)
        playerOptions.ArmyName = armyName
        playerOptions.Faction = armyConfig.faction or SinglePlayerLaunch.GetRandomFaction()
        playerOptions.PlayerColor = armyConfig.colourIndex or math.mod(spawn, numColors)
        playerOptions.ArmyColor = armyConfig.colourIndex or math.mod(spawn, numColors)
        if armyConfig.team then
            -- `Team` 1 means no team, the lobby's team 1 is `Team` 2
            playerOptions.Team = armyConfig.team + 1
        end
        if not armyConfig.aikey then
            playerOptions.Human = true
            sessionInfo.playerName = armyConfig.name or sessionInfo.playerName
            playerOptions.PlayerName = sessionInfo.playerName
            if humanFound then
                error("Only a single human can play per game")
            end
            humanFound = true
        else
            playerOptions.AIPersonality = armyConfig.aikey
            playerOptions.Human = false
            playerOptions.PlayerName = armyConfig.name
                or SinglePlayerLaunch.GetRandomName(playerOptions.Faction, playerOptions.AIPersonality)
        end
        table.insert(sessionInfo.teamInfo, playerOptions)
        scenario.autorunBrainData[armyName] = armyConfig.data
    end

    local extras = MapUtils.GetExtraArmies(scenario)
    if extras then
        for _, armyName in extras do
            local index = table.getn(sessionInfo.teamInfo) + 1
            sessionInfo.teamInfo[index] = GetDefaultPlayerOptions("civilian")
            sessionInfo.teamInfo[index].PlayerName = 'civilian'
            sessionInfo.teamInfo[index].Civilian = true
            sessionInfo.teamInfo[index].ArmyName = armyName
            sessionInfo.teamInfo[index].Human = false
        end
    end

    local sim = config.sim or {}
    if sim.targetSpeed or sim.maxGameSeconds or sim.maxRealSeconds then
        ForkThread(function()
            ApplySimOptions(sim.targetSpeed, sim.maxGameSeconds, sim.maxRealSeconds)
        end)
    end

    LaunchSinglePlayerSession(sessionInfo)
end

--- Launches the `/autorun` session instead of opening the main menu, once per process.
--- Once that session is over, exits the game if the config set `exitOnEnd`
---@return boolean # true if the session launched or the game is exiting
function StartFromFrontEnd()
    if launched and ExitOnEnd() then
        LOG("Autorun session over, exiting")
        ExitApplication()
        return true
    end
    if launched or not HasCommandLineArg(configuredSessionCommandTrigger) then
        return false
    end
    local ok, err = pcall(StartConfiguredSession)
    if not ok then
        WARN("Unable to launch the autorun session, opening the main menu: " .. tostring(err))
    end
    return ok
end
