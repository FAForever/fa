local ScriptTask = import("/lua/sim/scripttask.lua").ScriptTask
local TASKSTATUS = import("/lua/sim/scripttask.lua").TASKSTATUS
local GiveUnitsToAlly = import("/lua/simutils.lua").GiveUnitsToAlly
local SpawnPing = import("/lua/simping.lua").SpawnPing

local transferList = {}

---@class GiveTask : ScriptTask
---@field CommandData { TaskName: "GiveTask", To: Army } # LuaParams table from the user side. This table is shared by all units ordered the task from one command.
---@field Army Army
---@field first boolean
GiveTask = Class(ScriptTask) {

    --- Called immediately when task is created
    ---@param self GiveTask
    ---@param commandData { TaskName: "GiveTask", To: Army } # LuaParams table from the user side. This table is shared by all units ordered the task from one command.
    OnCreate = function(self, commandData)
        ScriptTask.OnCreate(self, commandData)

        local unit = self:GetUnit()
        local from = unit.Army
        local to = commandData.To

        self.Army = from

        transferList[from] = transferList[from] or {}
        transferList[from][to] = transferList[from][to] or {}
        table.insert(transferList[from][to], unit)

        self.first = true
    end,

    --- Called by the engine at an interval determined by the returned TaskStatus value
    ---@param self GiveTask
    ---@return ScriptTaskStatus
    TaskTick = function(self)
        if self.first then
            -- Wait a tick to let all GiveTask commands execute
            self.first = false
            return TASKSTATUS.Wait
        end

        -- Clear the list first, so that an error does not leave units in it for the next order
        local lists = transferList[self.Army]
        transferList[self.Army] = {}

        for to, array in lists or {} do
            local units = {}
            for _, unit in array do
                if not unit.Dead and unit.Army == self.Army then
                    table.insert(units, unit)
                end
            end

            -- The engine checked who controls the units when it issued the order
            local givenUnits = GiveUnitsToAlly(units, to)
            if givenUnits[1] then
                local data = {
                    Type = 'alert',
                    Location = givenUnits[1]:GetPosition(),
                    Lifetime = 10,
                    Owner = self.Army - 1, -- zero-based
                    To = to,
                    Ring = '/game/marker/ring_yellow02-blur.dds',
                    Sound = 'UEF_Select_Radar',
                    Mesh = 'alert_marker',
                    ArrowColor = 'yellow',
                }
                SpawnPing(data)
            end
        end

        return TASKSTATUS.Done
    end,
}

-- imports kept for backwards compatibility with mods
local AIRESULT = import("/lua/sim/scripttask.lua").AIRESULT
