local CreateUnitHPR = CreateUnitHPR
local CreateEconomyEvent = CreateEconomyEvent
local RemoveEconomyEvent = RemoveEconomyEvent
local KillThread = KillThread
local ResumeThread = ResumeThread
local SuspendCurrentThread = SuspendCurrentThread
local WaitFor = WaitFor

-- The drone's toggle, which the unit carries too while it has a drone
local RebuildToggle = 'RULEUTC_WeaponToggle'

--- Removes the drone from the rebuild queue. If it was first, resumes the rebuild of the next drone
---@param unit ConstructionPodUnit
---@param name string
local function LeavePodRebuildQueue(unit, name)
    local queue = unit.PodRebuildQueue
    if queue then
        for i, queued in queue do
            if queued == name then
                table.remove(queue, i)
                local first = queue[1]
                if i == 1 and first then
                    ResumeThread(unit.PodSlots[first].RebuildThread)
                end
                break
            end
        end
    end
end

--- `Before` of the transfer callback that `AddPod` adds
---@param unit ConstructionPodUnit
---@return table<string, ConstructionPodTransferData>?
local function SavePodsBeforeTransfer(unit)
    return unit:SavePodsForTransfer()
end

--- `After` of the transfer callback that `AddPod` adds
---@param unit ConstructionPodUnit
---@param transferFailed boolean
---@param data? table<string, ConstructionPodTransferData>
local function RestorePodsAfterTransfer(unit, transferFailed, data)
    unit:RestorePodsAfterTransfer(data)
end

--- Intellisense helper class
---@class ConstructionPodUnit : ConstructionPodComponent, Unit

--- A drone that the unit carries. Its key in [PodDefinitions](lua://ConstructionPodComponent.PodDefinitions) is the
--- drone's name: the unit field that holds the drone. The enhancement `<name>Remove` removes it
---@class ConstructionPodDefinition
---@field UnitId UnitId # A `TConstructionPodUnit`
---@field Bone Bone # Where the drone is created
---@field RebuildTime? number # Seconds. Defaults to the drone's build time divided by the unit's build rate
---@field QueueRebuild? boolean # Rebuild one at a time with the unit's other `QueueRebuild` drones, in the order they died

---@class ConstructionPodSlot
---@field Enabled boolean # Set by `AddPod` and cleared by `RemovePod`. Only an enabled drone is rebuilt
---@field AutoRebuild boolean # Mirrors the drone's rebuild toggle. Without it, a dead drone waits for `RebuildPod` with `force`
---@field RebuildThread? thread
---@field RebuildEvent? EconomyEvent

---@class ConstructionPodTransferData
---@field Health number | false # `false` if the drone is dead
---@field AutoRebuild boolean

--- A drone's state in the unit's `Sync.ConstructionPods`, which the orders panel reads. The UI merges each sync into
--- its copy, so no field is ever `nil`
---@class ConstructionPodSyncData
---@field Enabled boolean
---@field Pod EntityId | false # The drone, if it is alive
---@field AutoRebuild boolean
---@field Rebuilding boolean

--- Gives a unit drones (`TConstructionPodUnit`) that assist it, are rebuilt when they die, and are removed with their
--- enhancement. The unit defines [PodDefinitions](lua://ConstructionPodComponent.PodDefinitions) and calls the
--- component's functions. The component doesn't override any unit functions, and carries the drones over a transfer
--- with the transfer callback `ConstructionPods`
---
--- While it has a drone, the unit has the drones' rebuild toggle (script bit 1). Its bit is set when every drone
--- rebuilds itself, and setting or clearing it sets every drone. The unit calls
--- [SetPodsAutoRebuild](lua://ConstructionPodComponent.SetPodsAutoRebuild) from `OnScriptBitSet` and `OnScriptBitClear`
---@class ConstructionPodComponent
---@field PodDefinitions table<string, ConstructionPodDefinition>
---@field PodSlots? table<string, ConstructionPodSlot>
---@field PodToggleLock? boolean # Set while the component changes script bit 1 of the unit or its drones
---@field PodRebuildQueue? string[] # Drones with `QueueRebuild` that wait for or are in their rebuild. The first one is being rebuilt
ConstructionPodComponent = ClassSimple {

    --- Returns the drone's state, and creates the state on first use
    ---@param self ConstructionPodUnit
    ---@param name string
    ---@return ConstructionPodSlot
    GetPodSlot = function(self, name)
        local slots = self.PodSlots
        if not slots then
            slots = {}
            self.PodSlots = slots
        end
        local slot = slots[name]
        if not slot then
            slot = { Enabled = false, AutoRebuild = true }
            slots[name] = slot
        end
        return slot
    end,

    --- Returns the drone with this name if it is alive
    ---@param self ConstructionPodUnit
    ---@param name string
    ---@return TConstructionPodUnit?
    GetPod = function(self, name)
        local pod = self[name]
        if pod and not pod.Dead then
            return pod
        end
    end,

    --- Returns the drones that are alive
    ---@param self ConstructionPodUnit
    ---@return TConstructionPodUnit[]
    GetPods = function(self)
        local pods = {}
        for name in self.PodDefinitions do
            local pod = self:GetPod(name)
            if pod then
                table.insert(pods, pod)
            end
        end
        return pods
    end,

    --- Returns the economy event of the drone's rebuild, if it is being rebuilt
    ---@param self ConstructionPodUnit
    ---@param name string
    ---@return EconomyEvent?
    GetPodRebuildEvent = function(self, name)
        return self.PodSlots[name].RebuildEvent
    end,

    --- Creates the drone at its bone and links it to the unit
    ---@param self ConstructionPodUnit
    ---@param name string
    ---@return TConstructionPodUnit
    CreatePod = function(self, name)
        local definition = self.PodDefinitions[name]
        local location = self:GetPosition(definition.Bone)
        local pod = CreateUnitHPR(definition.UnitId, self.Army, location[1], location[2], location[3], 0, 0, 0) --[[@as TConstructionPodUnit]]
        pod:SetParent(self, name)
        pod:SetCreator(self)
        self.Trash:Add(pod)
        self[name] = pod
        pod:SetScriptBit(RebuildToggle, self:GetPodSlot(name).AutoRebuild)
        return pod
    end,

    --- Enables the drone and creates it, unless it is already enabled. Call it from the drone's enhancement
    ---@see ConstructionPodComponent.RemovePod
    ---@param self ConstructionPodUnit
    ---@param name string
    AddPod = function(self, name)
        local slot = self:GetPodSlot(name)
        if not self.TransferCallbacks.ConstructionPods then
            self:AddTransferCallback('ConstructionPods', true, SavePodsBeforeTransfer, RestorePodsAfterTransfer)
        end
        -- the enhancement is applied again a tick after a transfer that already restored the drone, and `RightPod`
        -- adds `LeftPod` again. A dead drone that waits for its rebuild must stay dead
        if not slot.Enabled then
            slot.Enabled = true
            if not self:GetPod(name) and not slot.RebuildThread then
                self:CreatePod(name)
            end
        end
        self:SyncPods()
    end,

    --- Disables the drone, kills it, and cancels its rebuild. Call it from the enhancement that removes the drone
    ---@see ConstructionPodComponent.AddPod
    ---@param self ConstructionPodUnit
    ---@param name string
    RemovePod = function(self, name)
        local slot = self:GetPodSlot(name)
        slot.Enabled = false

        local thread = slot.RebuildThread
        if thread then
            KillThread(thread)
            slot.RebuildThread = nil
            LeavePodRebuildQueue(self, name)
        end
        local event = slot.RebuildEvent
        if event then
            RemoveEconomyEvent(self, event)
            slot.RebuildEvent = nil
            self:SetWorkProgress(0.0)
        end

        local pod = self:GetPod(name)
        if pod then
            pod:Kill()
        end
        self[name] = nil
        self:SyncPods()
    end,

    --- Starts rebuilding the drone if it is enabled, dead, not already being rebuilt, and rebuilds itself
    ---@param self ConstructionPodUnit
    ---@param name string
    ---@param force? boolean # Rebuild it even if its auto-rebuild is off
    RebuildPod = function(self, name, force)
        local slot = self:GetPodSlot(name)
        if slot.Enabled and (force or slot.AutoRebuild) and not slot.RebuildThread and not self:GetPod(name) then
            if self.PodDefinitions[name].QueueRebuild then
                local queue = self.PodRebuildQueue
                if not queue then
                    queue = {}
                    self.PodRebuildQueue = queue
                end
                table.insert(queue, name)
            end
            slot.RebuildThread = self:ForkThread(self.RebuildPodThread, name)
            self:SyncPods()
            self:RequestRefreshUI()
        end
    end,

    ---@param self ConstructionPodUnit
    ---@param name string
    RebuildPodThread = function(self, name)
        local definition = self.PodDefinitions[name]
        local slot = self:GetPodSlot(name)

        -- rebuild in the order the drones died, one at a time. `LeavePodRebuildQueue` resumes the next one
        if definition.QueueRebuild then
            local queue = self.PodRebuildQueue
            while queue[1] ~= name do
                SuspendCurrentThread()
            end
        end

        local economy = __blueprints[definition.UnitId].Economy
        local time = definition.RebuildTime or economy.BuildTime / self:GetBuildRate()
        local event = CreateEconomyEvent(self, economy.BuildCostEnergy, economy.BuildCostMass, time, self.SetWorkProgress)
        slot.RebuildEvent = event
        self:RequestRefreshUI()
        WaitFor(event)
        self:SetWorkProgress(0.0)
        RemoveEconomyEvent(self, event)
        slot.RebuildEvent = nil
        slot.RebuildThread = nil
        LeavePodRebuildQueue(self, name)

        self:CreatePod(name)
        self:SyncPods()
        self:RequestRefreshUI()
    end,

    --- Called by the drone when it is killed. Rebuilds the drone if its auto-rebuild is on
    ---@see TConstructionPodUnit.OnKilled
    ---@param self ConstructionPodUnit
    ---@param name string
    NotifyOfPodDeath = function(self, name)
        self[name] = nil
        if not self.Dead then
            self:RebuildPod(name)
            self:SyncPods()
            self:RequestRefreshUI()
        end
    end,

    --- Called by the drone when its rebuild toggle changes
    ---@see TConstructionPodUnit.OnScriptBitSet
    ---@param self ConstructionPodUnit
    ---@param name string
    ---@param autoRebuild boolean
    SetPodAutoRebuild = function(self, name, autoRebuild)
        self:GetPodSlot(name).AutoRebuild = autoRebuild
        self:SyncPods()
        -- the unit's toggle shows the drones' state
        self:RequestRefreshUI()
    end,

    --- Sets the auto-rebuild of every drone, and rebuilds the dead ones if it is on. Call it when the unit's script
    --- bit 1 is set or cleared
    ---@param self ConstructionPodUnit
    ---@param autoRebuild boolean
    SetPodsAutoRebuild = function(self, autoRebuild)
        if self.PodToggleLock then
            return
        end
        self.PodToggleLock = true
        for name, slot in self.PodSlots or {} do
            if slot.Enabled then
                slot.AutoRebuild = autoRebuild
                local pod = self:GetPod(name)
                if pod then
                    if pod:GetScriptBit(RebuildToggle) ~= autoRebuild then
                        pod:SetScriptBit(RebuildToggle, autoRebuild)
                        pod:RequestRefreshUI()
                    end
                elseif autoRebuild then
                    self:RebuildPod(name)
                end
            end
        end
        self.PodToggleLock = false
        self:SyncPods()
        self:RequestRefreshUI()
    end,

    --- Gives the unit the rebuild toggle while one of its drones is alive, sets its script bit 1 when every drone
    --- rebuilds itself, and sends the drones' state to the orders panel. While every drone is dead, their rebuild
    --- buttons replace the toggle
    ---@param self ConstructionPodUnit
    SyncPods = function(self)
        if self.PodToggleLock or self.Dead then
            return
        end

        local data = {}
        local enabled = false
        local alive = false
        local autoRebuild = true
        for name, slot in self.PodSlots or {} do
            local pod = self:GetPod(name)
            data[name] = {
                Enabled = slot.Enabled,
                Pod = pod and pod.EntityId or false,
                AutoRebuild = slot.AutoRebuild,
                Rebuilding = slot.RebuildThread ~= nil,
            }
            if slot.Enabled then
                enabled = true
                alive = alive or pod ~= nil
                autoRebuild = autoRebuild and slot.AutoRebuild
            end
        end

        if alive then
            self:AddToggleCap(RebuildToggle)
        else
            self:RemoveToggleCap(RebuildToggle)
        end
        if enabled and self:GetScriptBit(RebuildToggle) ~= autoRebuild then
            self.PodToggleLock = true
            self:SetScriptBit(RebuildToggle, autoRebuild)
            self.PodToggleLock = false
        end

        local sync = self.Sync
        if sync then
            sync.ConstructionPods = data
        end
    end,

    --- Moves the drones that only assist the unit to its current task. Call it when the unit starts or stops building,
    --- repairing, or reclaiming
    ---@param self ConstructionPodUnit
    RefreshPodFocus = function(self)
        for _, pod in self:GetPods() do
            -- AssistCommander
            if pod:GetCommandQueue()[1].commandType == 29 then
                IssueToUnitClearCommands(pod)
            end
        end
    end,

    --- Destroys the drones and returns their state. Called before a transfer by the transfer callback that `AddPod`
    --- adds
    ---@see ConstructionPodComponent.RestorePodsAfterTransfer
    ---@param self ConstructionPodUnit
    ---@return table<string, ConstructionPodTransferData>? # State of each enabled drone, or `nil` if no drone is enabled
    SavePodsForTransfer = function(self)
        -- a drone docked on its parent is cargo, which the engine transfers as an extra drone without a parent
        local slots = self.PodSlots
        if not slots then
            return nil
        end

        local data
        for name, slot in slots do
            if slot.Enabled then
                data = data or {}
                local pod = self:GetPod(name)
                local health = false
                if pod then
                    health = pod:GetHealth()
                    pod:Destroy()
                    self[name] = nil
                end
                data[name] = { Health = health, AutoRebuild = slot.AutoRebuild }
            end
        end
        return data
    end,

    --- Recreates the drones with their health, and rebuilds the dead ones that rebuild themselves. Called after a
    --- transfer by the transfer callback that `AddPod` adds
    ---@see ConstructionPodComponent.SavePodsForTransfer
    ---@param self ConstructionPodUnit
    ---@param data? table<string, ConstructionPodTransferData> # The value returned by `SavePodsForTransfer`
    RestorePodsAfterTransfer = function(self, data)
        if not data then
            return
        end

        for name, state in data do
            local slot = self:GetPodSlot(name)
            slot.Enabled = true
            slot.AutoRebuild = state.AutoRebuild
            local health = state.Health
            if health then
                if not self:GetPod(name) then
                    self:CreatePod(name):SetHealth(self, health)
                end
            else
                -- so that a transfer doesn't create a dead drone for free
                self:RebuildPod(name)
            end
        end
        self:SyncPods()
    end,
}
