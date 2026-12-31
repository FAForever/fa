-- Launches a single-player session from a Lua config file given by `/autorun <configPath>`
local Prefs = import("/lua/user/prefs.lua")
local MapUtils = import("/lua/ui/maputil.lua")
local ModUtils = import("/lua/mods.lua")
local SinglePlayerLaunch = import("/lua/SinglePlayerLaunch.lua")
local Factions = import("/lua/factions.lua").Factions

-- The engine doesn't log errors when the command line launch errors, so we fix that here
local function error(message)
    WARN(string.format('Error launching session: %s\n%s', message, debug.traceback()))
    _G.error(message)
end

-- Command line flag for diverting into a fully lua configured game run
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
    -- `rawget`, since reading a missing field of a module raises an error
    local config = ok and rawget(module, "config")
    return config and config.exitOnEnd == true or false
end

--- The `config` table of an `/autorun <configPath>` file. A path without a leading `/` is read from `/config/`.
--- The file runs in the main menu Lua state. `data` and `options` are serialized for the sim, so they can't hold functions or userdata
---@class AutorunConfig
---@field mapName? string map folder name or scenario file path. Defaults to the `/map` argument
---@field options? GameOptions game options to change. The rest use the lobby's defaults, with cheats enabled and no timeout limit
---@field armies AutorunArmyConfig[] armies to create, at most one without `aiKey`
---@field script? FileName sim module with `AutorunScript` functions (see `/lua/sim/autorun.lua`)
---@field data? any session-wide data, read in the sim with `import("/lua/sim/autorun.lua").GetGlobalData()`
---@field session? AutorunSessionConfig
---@field mods? AutorunModsConfig
---@field exitOnEnd? boolean close the game when the session ends. Without it, the ended session stays open until the player leaves it

---@class AutorunArmyConfig
---@field spawn integer index into the map's army list (`ARMY_<spawn>` on most maps)
---@field aiKey? string AI personality key from `/lua/ui/lobby/aitypes.lua`, such as `"rush"`. An army without one is the human player
---@field faction? integer index into `Factions` of `/lua/factions.lua` (1 UEF, 2 Aeon, 3 Cybran, 4 Seraphim). Defaults to random
---@field team? integer lobby team number. Armies with the same team are allied. Defaults to no team
---@field name? string defaults to the profile name for the human, and a random name for an AI
---@field colourIndex? integer player and army color. Defaults to one per spawn
---@field data? any data for this army, read in the sim with `import("/lua/sim/autorun.lua").GetAIBrainData(brain)`

---@class AutorunSessionConfig
---@field targetSpeed? number game speed to set once the session starts
---@field maxGameSeconds? number game time after which the session ends. No limit by default
---@field maxRealSeconds? number real time after which the session ends. Counts from the launch, so it includes loading the map. No limit by default
---@field createReplay? boolean defaults to false. Playing the replay runs the config's `script` again, so it must be at the same path then, such as in a mod folder
---@field RandomSeed? integer defaults to a random seed

--- The mods are saved as the mod manager selection in the preferences
---@class AutorunModsConfig
---@field ui? string[] UI mod UIDs. Defaults to the selected UI mods
---@field sim? string[] sim mod UIDs. Defaults to the selected sim mods

--- Warns for each AI army whose key the lobby wouldn't offer. Reads the selected mods, so call it
--- after they're set
---@param armyConfigs AutorunArmyConfig[]
local function WarnUnknownAIKeys(armyConfigs)
    local known = {}
    -- not the `aitypes` table, which was built from the mods selected before this launch
    for _, aiType in import("/lua/ui/lobby/aitypes.lua").GetAItypes() do
        known[aiType.key] = true
    end
    for index, armyConfig in armyConfigs do
        -- an empty key asks for an idle army
        local key = armyConfig.aiKey
        if key and key ~= "" and not known[key] then
            WARN(string.format("config.armies[%d].aiKey is %s, which is not a known AI, so the army may sit idle",
                index, tostring(key)))
        end
    end
end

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

--- The game options the lobby starts from. A `/map` session has fewer of them, and the AI and sim
--- fall back to other values for a missing option, such as no omni for AIx
---@return GameOptions
local function GetDefaultGameOptions()
    local options = SinglePlayerLaunch.GetDefaultGameOptions()
    local lobbyOptions = import("/lua/ui/lobby/lobbyoptions.lua")
    for _, list in { lobbyOptions.teamOptions, lobbyOptions.globalOpts, lobbyOptions.AIOpts } do
        for _, option in list do
            local value = option.values[option.default]
            if type(value) == "table" then
                value = value.key
            end
            options[option.key] = value
        end
    end
    -- where a scripted single-player session differs from a lobby game
    options.CheatsEnabled = 'true'
    options.Timeouts = -1
    return options
end

--- End the session for `reason`
---@param reason "maxGameTime" | "maxRealTime"
local function EndSessionWithReason(reason)
    LOG("Session end: " .. reason)
    SessionEndGame()
end

--- Waits for the session to actually start, then applies an optional game speed and ends the
--- session once a configured game-time or real-time limit is reached
---@param targetSpeed? number
---@param maxGameSeconds? number
---@param maxRealSeconds? number
local function ApplySessionLimits(targetSpeed, maxGameSeconds, maxRealSeconds)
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
    if not (maxGameSeconds or maxRealSeconds) then
        return
    end
    -- a game that ended some other way was already logged by `gameresult.lua`. An autorun game
    -- always has a focus army, the first army when none is human, so its result reaches that file
    while SessionIsActive() and not SessionIsGameOver() do
        if maxGameSeconds and GetGameTimeSeconds() >= maxGameSeconds then
            EndSessionWithReason("maxGameTime")
            return
        end
        if maxRealSeconds and (GetSystemTimeSeconds() - start) >= maxRealSeconds then
            EndSessionWithReason("maxRealTime")
            return
        end
        coroutine.yield(N)
    end
end

-- The main menu Lua state outlives sessions, so this stops a relaunch when the player leaves the session for the main menu
local launched = false
-- stays false when the launch failed, so that `exitOnEnd` doesn't close the game from the menu
local sessionStarted = false

--- Launch a full session configuration (map, scenario/session options, mods,
--- armies, script, time limits) from the Lua file given by `/autorun <configPath>`.
--- Lets a scripted/headless caller launch a fully specified single-player
--- session without going through the lobby UI.
---@param mapName? FileName from `/map`, used when the config has no `mapName`
local function LaunchConfiguredSession(mapName)
    local configLocation = GetConfigLocation()
    if not configLocation then
        error("No config location specified, check your "..configuredSessionCommandTrigger.." argument")
    end
    _ALERT("Loading game configuration from:", configLocation)
    ---@type AutorunConfig
    local config = rawget(import(configLocation), "config")
    if not config then
        error("Config not found, please check the mounted "..configLocation.." file")
    end

    if config.mapName then
        local configMapName = SinglePlayerLaunch.FixupMapName(config.mapName)
        -- If the mapName appears to be valid on the command line then warn if
        -- it gets overridden by a config value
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

    -- The lobby's defaults, with values overridden where specified from the autorun config.
    -- Additional options can exist in the config, which are also set here
    scenario.Options = GetDefaultGameOptions()
    for k, v in (config.options or {}) do
        scenario.Options[k] = v
    end

    -- everything the sim needs, read by `/lua/sim/autorun.lua`. Its presence also tells the sim to load that module
    ---@type AutorunScenarioInfo
    scenario.autorun = {
        script = config.script,
        globalData = config.data,
        -- each army's `data`, filled in below
        brainData = {},
    }

    local sessionInfo = {}
    sessionInfo.scenarioInfo = scenario
    sessionInfo.playerName = Prefs.GetFromCurrentProfile('Name') or 'Player'
    local sessionConfig = config.session or {}
    sessionInfo.createReplay = false
    if sessionConfig.createReplay ~= nil then
        sessionInfo.createReplay = sessionConfig.createReplay
    end
    -- the engine reads the seed as an integer, and picks one from its timer when it's nil
    sessionInfo.RandomSeed = sessionConfig.RandomSeed

    local modsConfig = config.mods or {}
    local mods = BuildModList(modsConfig.ui, modsConfig.sim)
    sessionInfo.scenarioMods = ModUtils.GetGameMods(mods)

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
    -- without gaps. A gap would shift the army indices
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
        local faction = armyConfig.faction
        if faction and not Factions[faction] then
            WARN(string.format("config.armies[%d].faction is %s, expected an integer from 1 to %d. Picking a random one",
                configIndices[1], tostring(faction), table.getn(Factions)))
            faction = nil
        end
        playerOptions.Faction = faction or SinglePlayerLaunch.GetRandomFaction()
        playerOptions.PlayerColor = armyConfig.colourIndex or math.mod(spawn, numColors)
        playerOptions.ArmyColor = armyConfig.colourIndex or math.mod(spawn, numColors)
        if armyConfig.team then
            -- `Team` 1 means no team, the lobby's team 1 is `Team` 2
            playerOptions.Team = armyConfig.team + 1
        end
        if not armyConfig.aiKey then
            playerOptions.Human = true
            sessionInfo.playerName = armyConfig.name or sessionInfo.playerName
            playerOptions.PlayerName = sessionInfo.playerName
            if humanFound then
                error("Only a single human can play per game")
            end
            humanFound = true
        else
            playerOptions.AIPersonality = armyConfig.aiKey
            playerOptions.Human = false
            playerOptions.PlayerName = armyConfig.name
                or SinglePlayerLaunch.GetRandomName(playerOptions.Faction, playerOptions.AIPersonality)
        end
        table.insert(sessionInfo.teamInfo, playerOptions)
        scenario.autorun.brainData[armyName] = armyConfig.data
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

    if sessionConfig.targetSpeed or sessionConfig.maxGameSeconds or sessionConfig.maxRealSeconds then
        ForkThread(function()
            ApplySessionLimits(sessionConfig.targetSpeed, sessionConfig.maxGameSeconds, sessionConfig.maxRealSeconds)
        end)
    end

    -- saved last, so that a config rejected above leaves the player's preferences alone
    local installedMods = ModUtils.AllMods()
    for uid in mods do
        if not installedMods[uid] then
            WARN("config.mods has "..tostring(uid)..", which is not an installed mod, so the session starts without it")
        end
    end
    ModUtils.SetSelectedMods(mods)
    WarnUnknownAIKeys(config.armies)
    -- blueprint loading reads the map's own blueprints from this folder, which the lobby records.
    -- Writing can fail when several instances share the preferences file
    local ok, message = pcall(function()
        SetPreference('PreGameData.CurrentMapDir', Dirname(mapName))
        SavePreferences()
    end)
    if not ok then
        WARN("Unable to record the map folder, its blueprints may not load: " .. tostring(message))
    end
    LaunchSinglePlayerSession(sessionInfo)
    sessionStarted = true
end

--- Launches the `/autorun` session, and logs a failure for tooling before passing the error on.
--- The engine calls this through `/map`, and `StartFromFrontEnd` calls it without
---@param mapName? FileName from `/map`, used when the config has no `mapName`
function StartConfiguredSession(mapName)
    launched = true
    local ok, err = pcall(LaunchConfiguredSession, mapName)
    if not ok then
        LOG("Session end: launchFailed")
        _G.error(err)
    end
end

--- Launches the `/autorun` session instead of opening the main menu, once per process.
--- Once that session is over, exits the game if the config set `exitOnEnd`
---@return boolean # true if the session launched or the game is exiting
function StartFromFrontEnd()
    if sessionStarted and ExitOnEnd() then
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
