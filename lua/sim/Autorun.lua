-- Sim side of a session started with `/autorun <configPath>` (see `/lua/AutorunSession.lua`).
-- `simInit.lua` imports this module only when `ScenarioInfo.autorun` is set, so other games don't load it.
-- A config's `script` module imports it to read the config's data.

--- Functions a config's `script` module can define. They run in the sim
---@class AutorunScript
---@field OnBeginSession? fun(scenarioInfo: table) runs at the end of `BeginSession`, after the initial units and alliances exist. It can't wait: call `ForkThread` from it for code that needs to

--- `ScenarioInfo.autorun`, set by `AutorunSession.StartConfiguredSession`. It comes from the scenario, so a replay of the session has it too
---@class AutorunScenarioInfo
---@field script? FileName the config's `script` module
---@field globalData? any the config's `data`
---@field brainData table<string, any> each army's `data`, by army name

--- Runs the config's `script` module, if it has one. Called at the end of `BeginSession`
---@param scenarioInfo table
function RunScript(scenarioInfo)
    ---@type AutorunScenarioInfo
    local autorun = scenarioInfo.autorun
    if not autorun.script then
        return
    end
    ---@type AutorunScript
    local scriptFile = import(autorun.script)
    -- the function is optional, and reading a missing one from a module is an error
    local OnBeginSession = rawget(scriptFile, 'OnBeginSession')
    if OnBeginSession then
        OnBeginSession(scenarioInfo)
    end
end

--- The `data` of the army's entry in the config's `armies`
---@param aiBrain AIBrain
---@return any
function GetAIBrainData(aiBrain)
    local autorun = ScenarioInfo.autorun
    return autorun and autorun.brainData[aiBrain.Name]
end

--- The config's session-wide `data`
---@return any
function GetGlobalData()
    local autorun = ScenarioInfo.autorun
    return autorun and autorun.globalData
end
