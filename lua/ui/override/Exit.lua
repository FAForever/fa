
-- keep reference of original functions
local GlobalExitGame = _G.ExitGame
local GlobalExitApplication = _G.ExitApplication
local GlobalRestartSession = _G.RestartSession

local OnExitCallbacks = { }

---@alias ExitType
---| 'ExitGame'
---| 'ExitApplication'
---| 'RestartSession'

--- Add a callback to be run when the game exits gracefully
---@param identifier string
---@param callback fun(exitType: ExitType)
function AddOnExitCallback(identifier, callback)
    OnExitCallbacks[identifier] = callback
end

--- Remove a callback to be run when the game exits gracefully
---@param identifier string
function RemoveOnExitCallback(identifier)
    OnExitCallbacks[identifier] = nil
end

--- Run all on exit callbacks
---@param type ExitType
local function RunOnExitCallbacks(type)
    for k, callback in OnExitCallbacks do
        local ok, msg = pcall(callback, type)
        if not ok then
            WARN(msg)
        end
    end
end

--- Exits the game, returning you to the main menu
_G.ExitGame = function()
    -- for tooling that reads the log
    LOG("Session end: menu")
    RunOnExitCallbacks('ExitGame')
    GlobalExitGame()
end

--- Exits the application as a whole
_G.ExitApplication = function()
    RunOnExitCallbacks('ExitApplication')
    GlobalExitApplication()
end

--- Restarts the session
_G.RestartSession = function()
    -- for tooling that reads the log
    LOG("Session end: restart")
    RunOnExitCallbacks('RestartSession')
    GlobalRestartSession()
end