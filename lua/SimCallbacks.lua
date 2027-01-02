----
----
---- This module contains the Sim-side lua functions that can be invoked
---- from the user side.  These need to validate all arguments against
---- cheats and exploits.
----
--
---- We store the callbacks in a sub-table (instead of directly in the
---- module) so that we don't include any

---@class SimCallback
---@field Func string
---@field Args table

local SimUtils = import("/lua/simutils.lua")
local ChatUtils = import("/lua/chatutils.lua")
local SimPing = import("/lua/simping.lua")
local SimTriggers = import("/lua/scenariotriggers.lua")
local SUtils = import("/lua/ai/sorianutilities.lua")
local ScenarioFramework = import("/lua/scenarioframework.lua")
local UnitQueueDataToCommand = import("/lua/sim/commands/shared.lua").UnitQueueDataToCommand
local GameIsRestricted = import("/lua/game.lua").IsRestricted
local FilterOutInvalidTargets = import("/lua/shared/commands/distribute-assisters.lua").FilterOutInvalidTargets

-- upvalue table operations for performance
local TableInsert = table.insert
local TableEmpty = table.empty
local TableRemove = table.remove
local TableMerged = table.merged

-- upvalue scope for performance
local type = type
local TableGetn = table.getn
local Vector = Vector
local IsEntity = IsEntity
local GetEntityById = GetEntityById
local GetSurfaceHeight = GetSurfaceHeight
local OkayToMessWithArmy = OkayToMessWithArmy
local EntityCategoryFilterDown = EntityCategoryFilterDown
local GetCurrentCommandSource = GetCurrentCommandSource
local GetSystemTimeSecondsOnlyForProfileUse = GetSystemTimeSecondsOnlyForProfileUse

local IssueClearCommands = IssueClearCommands
local IssueBuildMobile = IssueBuildMobile
local IssueAggressiveMove = IssueAggressiveMove
local IssueGuard = IssueGuard
local IssueUpgrade = IssueUpgrade
local IssueFerry = IssueFerry

local GetCurrentCommandSourceArmy = SimUtils.GetCurrentCommandSourceArmy

-- upvalue categories for performance
local CategoriesTransportation = categories.TRANSPORTATION
local CategoriesMassExtraction = categories.MASSEXTRACTION

--- List of callbacks that is being populated throughout this file
---@type table<string, fun(data: table, units?: Unit[])>
local Callbacks = {}

---@param name string
---@param data table
---@param units? Unit[]
function DoCallback(name, data, units)
    local start = GetSystemTimeSecondsOnlyForProfileUse()
    local fn = Callbacks[name];
    if fn then
        fn(data, units)
    else
        SPEW('No callback named: ' .. tostring(name))
    end

    local timeTaken = GetSystemTimeSecondsOnlyForProfileUse() - start
    if (timeTaken > 0.005) then
        local commandSourceNickname
        local commandSourceArmy = GetCurrentCommandSourceArmy()
        if commandSourceArmy then
            commandSourceNickname = tostring(ArmyBrains[commandSourceArmy].Nickname)
        else
            commandSourceNickname = string.format("Observer (source %d)", GetCurrentCommandSource())
        end
        SPEW(string.format("Time to process \"%s\" from %s: %f"
            , name
            , commandSourceNickname
            , timeTaken
        ))
    end
end

--- Common utility function to retrieve the actual units.
---@param units Unit[]
---@return Unit[]
function SecureUnits(units)
    local secure = {}
    if units and type(units) ~= 'table' then
        units = { units }
    end

    for _, u in units or {} do
        if not IsEntity(u) then
            u = GetEntityById(u)
        end

        if IsEntity(u) and OkayToMessWithArmy(u.Army) then
            TableInsert(secure, u)
        end
    end

    return secure
end

--- Empty callback for ui mods to communicate
Callbacks.EmptyCallback = function(data, units)
end

-- Keep this behavior synchronized with `OnGuardUpgrade` and `UpgradeUnit` in
-- `/lua/ui/game/commandmode.lua`.
--
-- The logic is intentionally duplicated because direct assist orders are handled
-- in the user layer, while mass-storage redirects resolve their adjacent extractor
-- in the simulation layer. Changes to upgrade eligibility, timing, or pause behavior
-- must be applied to both implementations.
---@param extractor Unit
---@param preference string
local function UpgradeAndPauseExtractor(extractor, preference)
    local shouldUpgrade =
        preference == 'Tech1Tech2Extractors'
        or (preference == 'Tech1Extractors' and EntityCategoryContains(categories.TECH1, extractor))

    if not shouldUpgrade
        or not OkayToMessWithArmy(extractor.Army)
        or extractor:IsUnitState('Upgrading')
        or extractor:GetFocusUnit()
    then
        return
    end

    local upgradeTo = extractor.Blueprint.General.UpgradesTo
    if not upgradeTo or upgradeTo == '' or GameIsRestricted(upgradeTo, extractor.Army) then
        return
    end

    if extractor:IsPaused() then
        extractor:SetPaused(false)
    end

    IssueUpgrade({ extractor }, upgradeTo)
    WaitTicks(5)

    if not extractor.Dead then
        extractor:SetPaused(true)
    end
end

--- Redirects a guard order on a completed mass storage to its adjacent extractor.
---@param data { CommandId: number, Target: EntityId, UpgradePreference: string, RingStorages: boolean }
Callbacks.ValidateMassStorageAssist = function(data, units)
    local target = data and GetEntityById(data.Target)
    if IsEntity(target)
        and not target.Dead
        and EntityCategoryContains(categories.MASSSTORAGE, target)
        and target:GetFractionComplete() == 1
    then
        -- print('found assist order on complete mass storage')

        local extractor
        for _, adjacentUnit in target.AdjacentUnits or {} do
            if IsEntity(adjacentUnit)
                and not adjacentUnit.Dead
                and EntityCategoryContains(CategoriesMassExtraction, adjacentUnit)
                and (not extractor or adjacentUnit.EntityId < extractor.EntityId)
            then
                extractor = adjacentUnit
            end
        end

        if extractor then
            -- print('found adjacent t1/t2 mass extractor: ' .. tostring(extractor.EntityId))

            local assistingUnits = SecureUnits(units)
            if type(data.CommandId) ~= 'number' then
                return
            end

            for _, unit in assistingUnits do
                local queue = unit:GetCommandQueue()
                local unitQueueCount = TableGetn(queue)
                local lastCommand = queue[unitQueueCount]

                -- Keep the original order in place until every unit has been validated. The UI
                -- later deletes this exact shared command by ID, so no queue reconstruction is
                -- needed and all preceding group orders retain their original engine identity.
                if not lastCommand
                    or (lastCommand.commandType ~= 9 and lastCommand.commandType ~= 15)
                    or (lastCommand.target ~= target and lastCommand.targetId ~= target.EntityId)
                then
                    return
                end
            end

            if TableEmpty(assistingUnits) then
                return
            end

            IssueGuard(assistingUnits, extractor)

            if data.RingStorages then
                local engineers = EntityCategoryFilterDown(categories.ENGINEER, assistingUnits)
                if not TableEmpty(engineers) then
                    import("/lua/sim/commands/ringing/ring-with-storages.lua").RingExtractor(extractor, engineers)
                end
            end

            Sync.MassStorageAssistRedirects = Sync.MassStorageAssistRedirects or {}
            TableInsert(Sync.MassStorageAssistRedirects, {
                Army = GetCurrentCommandSourceArmy(),
                CommandId = data.CommandId,
            })

            ForkThread(UpgradeAndPauseExtractor, extractor, data.UpgradePreference)
        end
    end
end

--- Callback takes a boolean and toggles a stat on given units between 0 and 1
---@param data table<string, boolean>
Callbacks.SetStatByCallback = function(data, units)
    for stat, value in data do
        if type(value) ~= 'boolean' then
            WARN('SetStatByCallback: received non boolean value ' ..
                tostring(value) .. ' for stat ' .. tostring(stat) .. '!')
            continue
        end
        value = (value and 1) or 0 -- numerize our bool
        for _, u in units or {} do
            if IsEntity(u) and OkayToMessWithArmy(u.Army) then
                if not u.Blueprint.General.StatToggles or not u.Blueprint.General.StatToggles[stat] then
                    WARN('SetStatByCallback: ' .. tostring(stat) .. ' is not a valid stat for this unit!')
                    continue
                end
                u:UpdateStat(stat, value)
            end
        end
    end
end

Callbacks.AutoOvercharge = function(data, units)
    for _, u in units or {} do
        if IsEntity(u) and OkayToMessWithArmy(u.Army) and u.SetAutoOvercharge then
            u:SetAutoOvercharge(data.auto == true)
        end
    end
end

--- Rebuilds a dead drone of a `ConstructionPodComponent` unit, even if the drone's auto-rebuild is off
---@see ConstructionPodComponent.RebuildPod
---@param data { Unit: EntityId, Pod: string }
Callbacks.RebuildConstructionPod = function(data, units)
    local id = data.Unit
    local name = data.Pod
    if type(id) ~= 'string' then
        return
    end
    local unit = SecureUnits(id)[1] --[[@as ConstructionPodUnit?]]
    if unit and not unit.Dead and unit.PodDefinitions[name] then
        unit:RebuildPod(name, true)
    end
end

Callbacks.PersistFerry = function(data, units)
    units = SecureUnits(units)
    local transports = EntityCategoryFilterDown(CategoriesTransportation, units)
    if TableEmpty(transports) then return end
    local start = data.route[1]

    -- function CreateUnit(blueprint, army, tx, ty, tz, qx, qy, qz, qw, [layer])
    local helper = CreateUnit('hel0001', units[1].Army, start[1], start[2], start[3], 1, 1, 1, 1, 'Air')
    TableInsert(units, helper)
    IssueClearCommands(units)
    for _, r in data.route do
        IssueFerry(units, r)
    end
end

Callbacks.ClearCommands = function(data, units)
    local safe = SecureUnits(data.ids or units)
    IssueClearCommands(safe)
end

Callbacks.BreakAlliance = SimUtils.BreakAlliance

Callbacks.GiveUnitsToPlayer = SimUtils.GiveUnitsToPlayer

Callbacks.GiveResourcesToPlayer = SimUtils.GiveResourcesToPlayer

Callbacks.SendChatMessage = ChatUtils.SendChatMessage

Callbacks.SetResourceSharing = SimUtils.SetResourceSharing

Callbacks.RequestAlliedVictory = SimUtils.RequestAlliedVictory

Callbacks.SetOfferDraw = SimUtils.SetOfferDraw

Callbacks.SetRecallVote = import("/lua/sim/recall.lua").SetRecallVote

--- Whether the sender of the callback is an ally of the army that a ping belongs to, or that army itself
---@param data SyncPingData
---@return boolean
local function IsPingOfAlly(data)
    local sourceArmy = GetCurrentCommandSourceArmy()
    return sourceArmy and IsAlly(sourceArmy, data.Owner + 1) or false
end

-- `OkayToMessWithArmy` refuses defeated and merged armies, whose players can still ping
---@param data SyncPingData
Callbacks.SpawnPing = function(data)
    local sourceArmy = GetCurrentCommandSourceArmy()
    if sourceArmy and data.Owner == sourceArmy - 1 then
        SimPing.SpawnPing(data)
    end
end

-- Allies can change the markers of each other. A renewal has no owner, it only updates the interface
---@param data SyncPingData
Callbacks.UpdateMarker = function(data)
    if data.Action == 'renew' or IsPingOfAlly(data) then
        SimPing.UpdateMarker(data)
    end
end

Callbacks.FactionSelection = ScenarioFramework.OnFactionSelect

---@param data ToggleSelfDestructData
---@param units Unit[]
Callbacks.ToggleSelfDestruct = function(data, units)
    -- prevent malformed input
    if (not units) or (table.getn(units) == 0) then
        return
    end

    -- prevent abuse
    if (not data) or (not data.owner) or (not OkayToMessWithArmy(data.owner)) then
        return
    end

    -- moderation rule: if you self destruct with one or more ACUs in the selection when playing full
    -- share, then you only self destruct the ACUs. This does not make it impossible to abuse, but it
    -- does introduce a simple guardrail.
    if ScenarioInfo.Options.Share == "FullShare" then
        local commandUnits = EntityCategoryFilterDown(categories.COMMAND, SecureUnits(units))
        if table.getn(commandUnits) > 0 then
            import("/lua/selfdestruct.lua").ToggleSelfDestruct(data, commandUnits)
            return
        end
    end

    -- otherwise just pass it through as usual
    import("/lua/selfdestruct.lua").ToggleSelfDestruct(data, units)
end


Callbacks.MarkerOnScreen = import("/lua/simcameramarkers.lua").MarkerOnScreen

Callbacks.SimDialogueButtonPress = import("/lua/simdialogue.lua").OnButtonPress

Callbacks.AIChat = SUtils.FinishAIChat

Callbacks.DiplomacyHandler = import("/lua/simdiplomacy.lua").DiplomacyHandler

Callbacks.Rebuild = function(data, units)
    local wreck = GetEntityById(data.entity)
    if not wreck.AssociatedBP then return end
    local units = SecureUnits(units)
    if not units[1] then return end
    if data.Clear then
        IssueClearCommands(units)
    end

    wreck:Rebuild(units)
end

--Callbacks.GetUnitHandle = import("/lua/debugai.lua").GetHandle

function Callbacks.OnMovieFinished(name)
    ScenarioInfo.DialogueFinished[name] = true
end

Callbacks.OnControlGroupAssign = function(units)
    if ScenarioInfo.tutorial then
        local function OnUnitKilled(unit)
            if ScenarioInfo.ControlGroupUnits then
                for i, v in ScenarioInfo.ControlGroupUnits do
                    if unit == v then
                        TableRemove(ScenarioInfo.ControlGroupUnits, i)
                    end
                end
            end
        end

        if not ScenarioInfo.ControlGroupUnits then
            ScenarioInfo.ControlGroupUnits = {}
        end

        -- add units to list
        local entities = {}
        for k, v in units do
            TableInsert(entities, GetEntityById(v))
        end
        ScenarioInfo.ControlGroupUnits = TableMerged(ScenarioInfo.ControlGroupUnits, entities)

        -- remove units on death
        for k, v in entities do
            SimTriggers.CreateUnitDeathTrigger(OnUnitKilled, v)
            SimTriggers.CreateUnitReclaimedTrigger(OnUnitKilled, v) --same as killing for our purposes
        end
    end
end

local SimCamera = import("/lua/simcamera.lua")

Callbacks.OnCameraFinish = SimCamera.OnCameraFinish

local SimPlayerQuery = import("/lua/simplayerquery.lua")

Callbacks.OnPlayerQuery = SimPlayerQuery.OnPlayerQuery

Callbacks.OnPlayerQueryResult = SimPlayerQuery.OnPlayerQueryResult

Callbacks.PingGroupClick = import("/lua/simpinggroup.lua").OnClickCallback

---@param unit Unit
---@param target? Unit
---@return boolean
function IsInvalidAssist(unit, target)
    local visited = {}
    while target do
        -- a cycle further down the chain that doesn't include the unit is invalid too, and would never end
        if target.EntityId == unit.EntityId or visited[target.EntityId] then
            return true
        end
        visited[target.EntityId] = true
        target = target:GetGuardedUnit()
    end
    return false
end

--- Detect and fix a simulation freeze by clearing the command queue of all factories that take part in a cycle
---@param data { target: EntityId}
---@param units any
Callbacks.ValidateAssist = function(data, units)
    units = SecureUnits(units)
    local target = GetEntityById(data.target)
    if units and target then
        for k, u in units do
            if IsEntity(u) and u.Army == target.Army and IsInvalidAssist(u, target) then
                IssueToUnitClearCommands(target)
                return
            end
        end
    end
end

--- Attack move doesn't exist as a command mode, so this callback substitutes that.
---@param data { Clear: boolean }
---@param units Unit[]
Callbacks.AttackMove = function(data, units)
    -- exclude structures as they can't move and there is no sim command to issue attack move rally points for factories
    local allNonStructures = EntityCategoryFilterDown(categories.ALLUNITS - categories.STRUCTURE, SecureUnits(units))
    if TableEmpty(allNonStructures) then
        return
    end

    -- Verify that the user manually clicked to issue the command, and use that position.
    -- assume all units in the selection were given the same order, so we only need to check one unit
    local commandQueue = allNonStructures[1]:GetCommandQueue()
    local lastcommand = commandQueue[TableGetn(commandQueue)]
    -- dummy script task should be used, although we can't check the script task's type
    if UnitQueueDataToCommand[lastcommand.commandType].Type ~= "Script" then return end
    -- script tasks issued without a target have x,y,z = 0
    local x, y, z = lastcommand.x, lastcommand.y, lastcommand.z
    if x == 0 and y == 0 and z == 0 then return end

    if data.Clear then
        IssueClearCommands(allNonStructures)
    end
    IssueAggressiveMove(allNonStructures, { x, y, z })
end

--tells a unit to toggle its pointer
Callbacks.FlagShield = function(data, units)
    units = SecureUnits(units)
    local target = GetEntityById(data.target)
    if units and target then
        for k, u in units do
            if not IsDestroyed(u) and u.PointerEnabled == true then
                ---@cast u UAL0307 | UEL0307 | URL0306 | XSL0307
                u.PointerEnabled = false --turn the pointer flag off
                u:DisablePointer() --turn the pointer off
            end
        end
    end
end

-------------------------------------------------------------------------------
--#region General orders

--- Instant self destruct that only works on the selection.
--- Alternative, simplified implementation that is unused.
---@param data { }
---@param selection? Unit[]
Callbacks.SelfDestruct = function(data, selection)
    -- verify selection
    selection = SecureUnits(selection)
    if (not selection) or TableEmpty(selection) then
        return
    end

    -- suppress self destruct in tutorial missions as they screw up the mission
    if ScenarioInfo.tutorial then
        return
    end

    import("/lua/sim/commands/self-destruct.lua").SelfDestruct(selection, true)
end

--#endregion

-------------------------------------------------------------------------------
--#region Advanced orders

Callbacks.WeaponPriorities = import("/lua/weaponpriorities.lua").SetWeaponPriorities

---@param data { target: EntityId }
---@param selection Unit[]
Callbacks.RingWithStorages = function(data, selection)
    -- verify selection
    selection = SecureUnits(selection)
    if (not selection) or TableEmpty(selection) then
        return
    end

    -- verify we have engineers
    local engineers = EntityCategoryFilterDown(categories.ENGINEER, selection)
    if TableEmpty(engineers) then
        return
    end

    -- verify the extractor
    local extractor = GetUnitById(data.target) --[[@as Unit]]
    if (not extractor) or
        (not extractor.Army) or
        (not OkayToMessWithArmy(extractor.Army)) or
        (not EntityCategoryContains(categories.MASSEXTRACTION, extractor))
    then
        return
    end

    import("/lua/sim/commands/ringing/ring-with-storages.lua").RingExtractor(extractor, engineers)
end

---@param data { target: EntityId, allFabricators: boolean }
---@param selection Unit[]
Callbacks.RingWithFabricators = function(data, selection)
    -- verify selection
    selection = SecureUnits(selection)
    if (not selection) or TableEmpty(selection) then
        return
    end

    -- verify we have engineers
    local engineers = EntityCategoryFilterDown(categories.ENGINEER, selection)
    if TableEmpty(engineers) then
        return
    end

    -- verify the extractor
    local extractor = GetUnitById(data.target) --[[@as Unit]]
    if (not extractor) or
        (not extractor.Army) or
        (not OkayToMessWithArmy(extractor.Army)) or
        (not EntityCategoryContains(categories.MASSEXTRACTION, extractor))
    then
        return
    end

    import("/lua/sim/commands/ringing/ring-with-fabricators.lua").RingExtractor(extractor, engineers, data.allFabricators)
end

---@param data { target: EntityId }
---@param selection Unit[]
Callbacks.RingRadar = function(data, selection)
    -- verify selection
    selection = SecureUnits(selection)
    if (not selection) or TableEmpty(selection) then
        return
    end

    -- verify we have engineers
    local engineers = EntityCategoryFilterDown(categories.ENGINEER, selection)
    if TableEmpty(engineers) then
        return
    end

    -- verify the extractor
    local target = GetUnitById(data.target) --[[@as Unit]]
    if (not target) or
        (not target.Army) or
        (not OkayToMessWithArmy(target.Army)) or
        (not EntityCategoryContains((categories.RADAR + categories.OMNI) * categories.STRUCTURE, target))
    then
        return
    end

    import("/lua/sim/commands/ringing/ring-with-power-tech1.lua").RingWithPower(target, engineers)
end

---@param data { target: EntityId }
---@param selection Unit[]
Callbacks.RingArtilleryTech2 = function(data, selection)
    -- verify selection
    selection = SecureUnits(selection)
    if (not selection) or TableEmpty(selection) then
        return
    end

    -- verify we have engineers
    local engineers = EntityCategoryFilterDown(categories.ENGINEER, selection)
    if TableEmpty(engineers) then
        return
    end

    -- verify the extractor
    local target = GetUnitById(data.target) --[[@as Unit]]
    if (not target) or
        (not target.Army) or
        (not OkayToMessWithArmy(target.Army)) or
        (not EntityCategoryContains(categories.ARTILLERY * categories.TECH2 * categories.STRUCTURE, target))
    then
        return
    end

    import("/lua/sim/commands/ringing/ring-with-power-tech1.lua").RingWithPower(target, engineers)
end

---@param data { target: EntityId }
---@param selection Unit[]
Callbacks.RingArtilleryTech3Exp = function(data, selection)
    -- verify selection
    selection = SecureUnits(selection)
    if (not selection) or TableEmpty(selection) then
        return
    end

    -- verify we have engineers
    local engineers = EntityCategoryFilterDown(categories.ENGINEER, selection)
    if TableEmpty(engineers) then
        return
    end

    -- verify the extractor
    local target = GetUnitById(data.target) --[[@as Unit]]
    if (not target) or
        (not target.Army) or
        (not OkayToMessWithArmy(target.Army)) or
        (
        not
            EntityCategoryContains(categories.ARTILLERY * (categories.TECH3 + categories.EXPERIMENTAL) *
                categories.STRUCTURE, target))
    then
        return
    end

    import("/lua/sim/commands/ringing/ring-with-power-tech3.lua").RingWithPower(target, engineers)
end

---@param data any
---@param selection Unit[]
Callbacks.SelectHighestEngineerAndAssist = function(data, selection)
    if selection then
        -- check for cheats
        local target = GetUnitById(data.TargetId) --[[@as Unit]]
        if not target or not target.Army then return end
        if not OkayToMessWithArmy(target.Army) then return end

        local noACU = EntityCategoryFilterDown(categories.ALLUNITS - categories.COMMAND, SecureUnits(selection))
        IssueClearCommands(noACU)
        IssueGuard(noACU, target)
    end
end

---@param data DistributeAssistersData
Callbacks.DistributeAssisters = function(data)
    local assisters = SecureUnits(data.AssisterIds)
    local targets = SecureUnits(data.TargetIds)

    if not assisters[1] or not targets[1] then
        return
    end
    targets = FilterOutInvalidTargets(targets) --[[@as Unit[] ]]

    local sourceAssister = assisters[1]
    IssueToUnitClearCommands(sourceAssister)
    for i = 1, TableGetn(targets) do
        local target = targets[i]
        local targetCats = target.Blueprint.CategoriesHash
        local parent = target:GetParent()
        if not target.Dead
            and not target:IsUnitState('UnSelectable')
            and not target:IsUnitState('Attached')
            and not (parent and parent:GetBlueprint().CategoriesHash['CARRIER'])
        then
            IssueToUnitGuard(sourceAssister, targets[i])
        end
    end

    import("/lua/sim/commands/distribute-queue.lua").DistributeOrders(assisters, sourceAssister, true, false)
end

do
    -- upvalue for performance
    local EntityCategoryFilterDown = EntityCategoryFilterDown
    local IssueClearCommands = IssueClearCommands
    local IssueUpgrade = IssueUpgrade

    local cxrb0104 = categories.xrb0104
    local cxrb0204 = categories.xrb0204

    --- Forces hives in the selection to upgrade immediately
    ---@param data {UpgradeTo: string} what we want to upgrade to, should be 'xrb0204' or 'xrb0304'
    ---@param units Unit[] selected units
    Callbacks.ImmediateHiveUpgrade = function(data, units)

        -- make sure we have valid units
        units = SecureUnits(units)

        -- find t1 / t2 hives
        local xrb0104 = EntityCategoryFilterDown(cxrb0104, units)
        local xrb0204 = EntityCategoryFilterDown(cxrb0204, units)

        -- upgrade tech 1 hives
        if xrb0104[1] then

            -- oof for performance, but this doesn't get run that often
            local notUpgradingh = 1
            local notUpgrading = {}

            local upgradingh = 1
            local upgrading = {}

            -- split between upgrading / and not upgrading hives for different behavior
            for k, unit in xrb0104 do
                if not unit:IsUnitState('Upgrading') then
                    notUpgrading[notUpgradingh] = unit
                    notUpgradingh = notUpgradingh + 1
                else
                    upgrading[upgradingh] = unit
                    upgradingh = upgradingh + 1
                end
            end

            -- always clear things out
            IssueClearCommands(notUpgrading)

            -- upgrading to t2 from t1
            if data.UpgradeTo == "xrb0204" then
                IssueUpgrade(notUpgrading, "xrb0204")

                -- upgrading to t3 from t1
            elseif data.UpgradeTo == "xrb0304" then
                IssueUpgrade(notUpgrading, "xrb0204")
                IssueUpgrade(xrb0104, "xrb0304")
            end
        end

        -- upgrade tech 2 hives
        if xrb0204[1] then

            -- always clear things out
            if data.ClearCommands then
                IssueClearCommands(xrb0204)
            end

            -- upgrading to t3 form t1
            if data.UpgradeTo == "xrb0304" then
                IssueUpgrade(xrb0204, "xrb0304")
            end
        end
    end
end

do

    --- Processes the orders and re-distributes them over the units
    ---@param data { Target: EntityId, ClearCommands: boolean }
    ---@param selection Unit[]
    Callbacks.DistributeOrders = function(data, selection)
        -- verify selection
        selection = SecureUnits(selection)
        if (not selection) or TableEmpty(selection) then
            return
        end

        -- verify the target
        local target = (data.Target and GetUnitById(data.Target)) --[[@as Unit]]
        if (not target) or
            (not target.Army) or
            (not OkayToMessWithArmy(target.Army))
        then
            return
        end

        import("/lua/sim/commands/distribute-queue.lua").DistributeOrders(selection, target, data.ClearCommands or false
            , true)
    end
end

do
    --- Processes the orders and re-distributes them over the units
    ---@param data { Target: EntityId, ClearCommands: boolean }
    ---@param selection Unit[]
    Callbacks.CopyOrders = function(data, selection)
        -- verify selection
        selection = SecureUnits(selection)
        if (not selection) or TableEmpty(selection) then
            return
        end

        -- verify the target
        local target = GetUnitById(data.Target) --[[@as Unit]]
        if (not target) or
            (not target.Army) or
            (not OkayToMessWithArmy(target.Army))
        then
            return
        end

        import("/lua/sim/commands/copy-queue.lua").CopyOrders(selection, target, data.ClearCommands or false, true)
    end
end

do

    ---@param data { ClearCommands: boolean }
    ---@param selection Unit[]
    Callbacks.LoadIntoTransports = function(data, selection)
        -- verify selection
        selection = SecureUnits(selection)
        if (not selection) or TableEmpty(selection) then
            return
        end

        local transports = EntityCategoryFilterDown(categories.TRANSPORTATION, selection)
        local transportees = EntityCategoryFilterDown(categories.ALLUNITS - (categories.AIR + categories.TRANSPORTATION)
            , selection)
        local transportedUnits, transportsUsed, remUnits, remTransports = import("/lua/sim/commands/load-in-transport.lua")
            .LoadIntoTransports(transportees, transports, data.ClearCommands or false, true)
    end
end

do
    local CommandSourceGuards = {}

    ---@param data { }
    ---@param selection Unit[]
    Callbacks.AbortNavigation = function(data, selection)
        -- verify selection
        selection = SecureUnits(selection)
        if (not selection) or TableEmpty(selection) then
            if (GetFocusArmy() == GetCurrentCommandSourceArmy()) then
                print("Unable to interrupt path finding")
            end

            return
        end

        -- only apply this to engineers
        local engineers = EntityCategoryFilterDown(categories.ENGINEER + categories.COMMAND, selection)
        if table.empty(engineers) then
            if (GetFocusArmy() == GetCurrentCommandSourceArmy()) then
                print("Unable to interrupt path finding")
            end

            return
        end

        -- Patrolling engineers reclaim from as far as their guard scan radius once their path is interrupted
        local candidates = engineers
        local candidateCount = TableGetn(candidates)
        engineers = {}
        local engineerCount = 0
        for k = 1, candidateCount do
            local engineer = candidates[k]
            if not engineer:IsUnitState('Patrolling') then
                engineerCount = engineerCount + 1
                engineers[engineerCount] = engineer
            end
        end

        if engineerCount == 0 then
            if (GetFocusArmy() == GetCurrentCommandSourceArmy()) then
                print("Unable to interrupt path finding of units on patrol or attack move")
            end

            return
        end

        -- prevent automation
        local gameTick = GetGameTick()
        local commandSource = GetCurrentCommandSource()
        local commandSourceGuard = CommandSourceGuards[commandSource]

        if commandSourceGuard and commandSourceGuard + 5 >= gameTick then
            if (GetFocusArmy() == GetCurrentCommandSourceArmy()) then
                print("Unable to interrupt path finding")
            end

            return
        end

        CommandSourceGuards[commandSource] = gameTick

        -- perform the command
        import("/lua/sim/commands/abort-navigation.lua").AbortNavigation(engineers, true)
    end
end

do
    local CommandSourceGuards = {}

    ---@param data { }
    ---@param selection Unit[]
    Callbacks.DischargeShields = function(data, selection)
        -- verify selection
        selection = SecureUnits(selection)
        if (not selection) or TableEmpty(selection) then
            if (GetFocusArmy() == GetCurrentCommandSourceArmy()) then
                print("Unable to discharge")
            end

            return
        end

        -- only apply this to units with shields
        local shead = 1
        local unitsWithShields = {}
        for k = 1, table.getn(selection) do
            local unit = selection[k]
            if unit.MyShield then
                unitsWithShields[shead] = unit
                shead = shead + 1
            end
        end

        if table.empty(unitsWithShields) then
            if (GetFocusArmy() == GetCurrentCommandSourceArmy()) then
                print("Unable to discharge")
            end

            return
        end

        -- prevent automation
        local gameTick = GetGameTick()
        local commandSource = GetCurrentCommandSource()
        local commandSourceGuard = CommandSourceGuards[commandSource]

        if commandSourceGuard and commandSourceGuard + 5 >= gameTick then
            if (GetFocusArmy() == GetCurrentCommandSourceArmy()) then
                print("Unable to discharge")
            end

            return
        end

        CommandSourceGuards[commandSource] = gameTick

        -- perform the command
        import("/lua/sim/commands/discharge-shields.lua").DischargeShields(unitsWithShields, true)
    end
end

do

    local Width = import("/lua/shared/commands/area-reclaim-order.lua").MaximumWidth
    local MaximumDistance = import("/lua/shared/commands/area-reclaim-order.lua").MaximumDistance

    ---@param data { Origin: number, Destination: Vector}
    ---@param selection Unit[]
    Callbacks.ExtendReclaimOrder = function(data, selection)
        do -- feature: area commands
            return
        end

        -- verify selection
        selection = SecureUnits(selection)
        if (not selection) or TableEmpty(selection) then
            return
        end

        -- verify the command queue
        local unit = selection[1]
        local queue = unit:GetCommandQueue()
        local lastCommand = queue[table.getn(queue)]

        if not (lastCommand and lastCommand.commandType == 19 and lastCommand.target) then
            return
        end

        local ps = lastCommand.target:GetPosition()
        local pe = data.Destination
        local dx = pe[1] - ps[1]
        local dz = pe[3] - ps[3]
        local distance = math.sqrt(dx * dx + dz * dz)

        -- limit the maximum distance
        if distance > MaximumDistance then
            pe[1] = (1 / distance) * MaximumDistance * dx + ps[1]
            pe[3] = (1 / distance) * MaximumDistance * dz + ps[3]
        end


        -- radius = math.min(distance, maximumDistance)

        -- local width = 5
        -- local ox = nz
        -- local oz = -nx

        -- DrawCircle(ps, 1, 'ffffff')
        -- DrawCircle(pe, 1, 'ffffff')
        -- local ps1 = { ps[1] + width * ox, ps[2], ps[3] + width * oz }
        -- local ps2 = { ps[1] - width * ox, ps[2], ps[3] - width * oz }

        -- DrawCircle(ps1, 1, 'ffffff')
        -- DrawCircle(ps2, 1, 'ffffff')

        -- local pe1 = { pe[1] + width * ox, pe[2], pe[3] + width * oz }
        -- local pe2 = { pe[1] - width * ox, pe[2], pe[3] - width * oz }

        -- DrawCircle(pe1, 1, 'ffffff')
        -- DrawCircle(pe2, 1, 'ffffff')

        local start = GetSystemTimeSecondsOnlyForProfileUse()
        import("/lua/sim/commands/area-reclaim-order.lua").AreaReclaimProps(selection, ps, pe, Width, true)
        SPEW("Time taken for area reclaim order: ", 1000 * (GetSystemTimeSecondsOnlyForProfileUse() - start),
            "miliseconds")
    end

    ---@param data table
    ---@param selection Unit[]
    Callbacks.ExtendAttackOrder = function(data, selection)
        -- verify selection
        selection = SecureUnits(selection)
        if (not selection) or TableEmpty(selection) then
            return
        end

        -- verify the command queue
        local unit = selection[1]
        local queue = unit:GetCommandQueue()
        local lastCommand = queue[table.getn(queue)]

        if not (lastCommand and lastCommand.commandType == 10) or lastCommand.target then
            return
        end

        local target = lastCommand.target --[[@as Unit | Prop]]

        local start = GetSystemTimeSecondsOnlyForProfileUse()
        import("/lua/sim/commands/area-attack-ground-order.lua").AreaAttackOrder(selection,
            { lastCommand.x, lastCommand.y, lastCommand.z }, data.Radius)
        SPEW("Time taken for area attack order: ", 1000 * (GetSystemTimeSecondsOnlyForProfileUse() - start), "miliseconds")
    end

end

--#endregion


--#region UI related functionality

do
    local OriginalFocusArmy = GetFocusArmy()

    ---@param data UIShareableBrushStrokeCallbackMessage
    local SyncPainting = function(data)
        -- used to determine the color of the painting
        data.ShareablePainting.PeerName = GetArmyBrain(GetCurrentCommandSourceArmy()).Nickname

        Sync.SharePaintingBrushStroke = Sync.SharePaintingBrushStroke or {}
        table.insert(Sync.SharePaintingBrushStroke, data)
    end

    ---@param data UIShareableBrushStrokeCallbackMessage
    Callbacks.SharePaintingBrushStroke = function(data)
        local focusArmy = GetFocusArmy()
        local currentCommandSourceArmy = GetCurrentCommandSourceArmy()

        -- spectators are able to see all paintings. We take into account
        -- the original focus army because spectators can change focus army
        if OriginalFocusArmy == -1 or focusArmy == -1 then
            SyncPainting(data)
            return
        end

        -- allies are able to see each others paintings
        if IsAlly(focusArmy, currentCommandSourceArmy) then
            SyncPainting(data)
            return
        end
    end
end

--#endregion


-------------------------------------------------------------------------------
--#region Development / debug related functionality


--- An anti-cheat check that passes when there is only 1 player or cheats are enabled
---@return boolean
local function PassesAntiCheatCheck()
    return CheatsEnabled()
end

--- An anti-cheat check that also passes when the game has AIs
---@return boolean
local function PassesAIAntiCheatCheck()
    return ScenarioInfo.GameHasAIs or PassesAntiCheatCheck()
end

local SpawnedMeshes = {}

local function SpawnUnitMesh(id, x, y, z, pitch, yaw, roll)
    local bp = __blueprints[id]
    local bpD = bp.Display
    if __blueprints[bpD.MeshBlueprint] then
        SPEW("Spawning mesh of " .. id)
        local entity = import('/lua/sim/entity.lua').Entity()
        if bp.CollisionOffsetY and bp.CollisionOffsetY < 0 then
            y = y - bp.CollisionOffsetY
        end
        entity:SetPosition(Vector(x, y, z), true)
        entity:SetMesh(bpD.MeshBlueprint)
        entity:SetDrawScale(bpD.UniformScale)
        entity:SetVizToAllies 'Intel'
        entity:SetVizToNeutrals 'Intel'
        entity:SetVizToEnemies 'Intel'
        table.insert(SpawnedMeshes, entity)
        return entity
    else
        SPEW("Can\' spawn mesh of " .. id .. " no mesh found")
    end
end

local function SetWorldCameraToUnitIconAngle(location, zoom)
    local sx = 1 / 6
    local th = 1 + (location[2] - GetSurfaceHeight(location[1], location[3]))
    -- Note: The maths for setting zoom is kinda all over the place, and is just 'good enough' for what I used it for.
    --_ALERT(location[2], GetSurfaceHeight(location[1], location[3]), th)
    --_ALERT(zoom, th)
    Sync.CameraRequests = Sync.CameraRequests or {}
    table.insert(Sync.CameraRequests, {
        Name = 'WorldCamera',
        Type = 'CAMERA_UNIT_SPIN',
        Marker = {
            orientation = VECTOR3(math.pi * (1 + sx), math.pi * sx, 0),
            position = location,
            zoom = FLOAT(zoom * th),
        },
        HeadingRate = 0,
        Callback = {
            Func = 'OnCameraFinish',
            Args = 'WorldCamera',
        }
    })
end

local function ShowRaisedPlatforms(self)
    local plats = self:GetBlueprint().Physics.RaisedPlatforms
    if not plats then return end
    local pos = self:GetPosition()
    local entities = {}
    for i = 1, (table.getn(plats) / 12) do
        entities[i] = {}
        for b = 1, 4 do
            entities[i][b] = import('/lua/sim/entity.lua').Entity { Owner = self }
            self.Trash:Add(entities[i][b])
            entities[i][b]:SetPosition(Vector(
                pos[1] + plats[((i - 1) * 12) + (b * 3) - 2],
                pos[2] + plats[((i - 1) * 12) + (b * 3)],
                pos[3] + plats[((i - 1) * 12) + (b * 3) - 1]
            ), true)
        end
        self.Trash:Add(AttachBeamEntityToEntity(entities[i][1], -2, entities[i][2], -2, self:GetArmy(),
            '/effects/emitters/build_beam_01_emit.bp'))
        self.Trash:Add(AttachBeamEntityToEntity(entities[i][1], -2, entities[i][3], -2, self:GetArmy(),
            '/effects/emitters/build_beam_01_emit.bp'))
        self.Trash:Add(AttachBeamEntityToEntity(entities[i][4], -2, entities[i][2], -2, self:GetArmy(),
            '/effects/emitters/build_beam_01_emit.bp'))
        self.Trash:Add(AttachBeamEntityToEntity(entities[i][4], -2, entities[i][3], -2, self:GetArmy(),
            '/effects/emitters/build_beam_01_emit.bp'))
    end
end

Callbacks.ClearSpawnedMeshes = function()
    if not PassesAntiCheatCheck() then
        return
    end

    for i, v in SpawnedMeshes do
        v:Destroy()
    end
    SpawnedMeshes = {}
end

Callbacks.CheatBoxSpawnProp = function(data)
    if not PassesAntiCheatCheck() then
        return
    end

    local offsetX = data.bpId.SizeX or 1
    local offsetZ = data.bpId.SizeZ or 1

    local squareX = math.ceil(math.sqrt(data.count or 1))
    local squareZ = math.ceil((data.count or 1) / squareX)

    local startOffsetX = (squareX - 1) * 0.5 * offsetX
    local startOffsetZ = (squareZ - 1) * 0.5 * offsetZ

    for i = 1, (data.count or 1) do
        local x = data.pos[1] - startOffsetX + math.mod(i, squareX) * offsetX
        local z = data.pos[3] - startOffsetZ + math.mod(math.floor(i / squareX), squareZ) * offsetZ
        if data.rand and data.rand ~= 0 then
            x = (x - data.rand * 0.5) + data.rand * Random()
            z = (z - data.rand * 0.5) + data.rand * Random()
            if math.mod(data.yaw or 0, 360) == 0 then
                data.yaw = 360 * Random()
            end
        end
        CreatePropHPR(data.bpId, x, GetTerrainHeight(x, z), z, data.yaw or 0, 0, 0) --blueprint, x, y, z, heading, pitch, roll
    end
end

Callbacks.CheatSpawnUnit = function(data)
    if not PassesAntiCheatCheck() then
        return
    end

    local pos = data.pos
    if data.MeshOnly then
        SpawnUnitMesh(data.bpId, pos[1], pos[2], pos[3], 0, data.yaw, 0)
    else
        -- allow creating multiple units to make it easier to test specific scenarios
        for i = 1, (data.count or 1) do
            local unit = CreateUnitHPR(data.bpId, data.army, pos[1], pos[2], pos[3], 0, data.yaw, 0)
            local unitbp = __blueprints[data.bpId]
            if data.CreateTarmac and unit.CreateTarmac and unitbp.Display and unitbp.Display.Tarmacs then
                ---@cast unit StructureUnit
                unit:CreateTarmac(true, true, true)
            end
            if data.UnitIconCameraMode then
                local size = math.max(
                    (unitbp.SizeX or 1),
                    (unitbp.SizeY or 1) * 3,
                    (unitbp.SizeZ or 1),
                    (unitbp.Physics.SkirtSizeX or 1),
                    (unitbp.Physics.SkirtSizeZ or 1)
                ) + math.abs(unitbp.CollisionOffsetY or 0)
                local dist = size / math.tan(60 --[[* (9/16)]] * 0.5 * ((math.pi * 2) / 360))
                SetWorldCameraToUnitIconAngle(pos, dist)
            end
            if data.veterancy and data.veterancy ~= 0 and unit.SetVeterancy then
                unit:SetVeterancy(data.veterancy)
            end
            if data.ShowRaisedPlatforms then
                ShowRaisedPlatforms(unit)
            end
        end
    end
end

--- Toggles the profiler on / off
Callbacks.ToggleProfiler = function(data)
    if not PassesAntiCheatCheck() then
        return
    end

    import("/lua/sim/profiler.lua").ToggleProfiler(data.ForceEnable or false)
end

-- Allows searching for benchmarks
Callbacks.FindBenchmarks = function(data)
    if not PassesAntiCheatCheck() then
        return
    end

    import("/lua/sim/profiler.lua").FindBenchmarks()
end
Callbacks.LoadBenchmark = function(data)
    if not PassesAntiCheatCheck() then
        return
    end

    import("/lua/sim/profiler.lua").LoadBenchmark(data.Module, data.Benchmark)
end

-- Allows a benchmark to be run in the sim
Callbacks.RunBenchmark = function(data)
    if not PassesAntiCheatCheck() then
        return
    end

    import("/lua/sim/profiler.lua").RunBenchmark(data.Module, data.Benchmark, data.Parameters)
end
Callbacks.StopBenchmark = function(data)
    if not PassesAntiCheatCheck() then
        return
    end

    import("/lua/sim/profiler.lua").StopBenchmark()
end

Callbacks.ToggleDebugMarkersByType = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/markerutilities.lua").ToggleDebugMarkersByType(data.Type)
end

Callbacks.MapResoureCheck = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/maputilities.lua").MapResourceCheck()
end

Callbacks.iMapSwitchPerspective = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/maputilities.lua").iMapSwitchPerspective(data.Army)
end

Callbacks.iMapToggleRendering = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/maputilities.lua").iMapToggleRendering()
end

Callbacks.iMapToggleThreat = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/maputilities.lua").iMapToggleThreat(data.Identifier)
end

Callbacks.NavEnableDebugging = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug.lua").EnableDebugging()
end

Callbacks.NavDisableDebugging = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug.lua").DisableDebugging()
end

Callbacks.NavToggleScanLayer = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug.lua").ToggleScanLayer(data)
end

Callbacks.NavToggleScanLabels = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug.lua").ToggleScanLabels(data)
end

Callbacks.NavDebugStatisticsToUI = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug.lua").StatisticsToUI()
end

Callbacks.NavDebugCanPathTo = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug.lua").CanPathTo(data)
end

Callbacks.NavDebugPathTo = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug.lua").PathTo(data)
end

Callbacks.NavDebugPathToWithThreatThreshold = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug.lua").PathToWithThreatThreshold(data)
end

Callbacks.NavDebugGetLabel = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug.lua").GetLabel(data)
end

Callbacks.NavDebugEnableDirectionsFrom = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/directionsfrom.lua").Enable()
end

Callbacks.NavDebugDisableDirectionsFrom = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/directionsfrom.lua").Disable()
end

Callbacks.NavDebugUpdateDirectionsFrom = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/directionsfrom.lua").Update(data)
end

Callbacks.NavDebugUpdateRandomDirectionFrom = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/randomdirectionfrom.lua").Update(data)
end

Callbacks.NavDebugEnableRandomDirectionFrom = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/randomdirectionfrom.lua").Enable()
end

Callbacks.NavDebugDisableRandomDirectionFrom = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/randomdirectionfrom.lua").Disable()
end

Callbacks.NavDebugUpdateRetreatDirectionFrom = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/retreatdirectionfrom.lua").Update(data)
end

Callbacks.NavDebugEnableRetreatDirectionFrom = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/retreatdirectionfrom.lua").Enable()
end

Callbacks.NavDebugDisableRetreatDirectionFrom = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/retreatdirectionfrom.lua").Disable()
end

Callbacks.NavDebugUpdateDirectionTo = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/directionto.lua").Update(data)
end

Callbacks.NavDebugEnableDirectionTo = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/directionto.lua").Enable()
end

Callbacks.NavDebugDisableDirectionTo = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/directionto.lua").Disable()
end

Callbacks.NavDebugUpdateGetPositionsInRadius = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/getpositionsinradius.lua").Update(data)
end

Callbacks.NavDebugEnableGetPositionsInRadius = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/getpositionsinradius.lua").Enable()
end

Callbacks.NavDebugDisableGetPositionsInRadius = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug/getpositionsinradius.lua").Disable()
end

Callbacks.NavDebugGetLabelMetadata = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navdebug.lua").GetLabelMeta(data)
end

Callbacks.NavGenerate = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/sim/navgenerator.lua").Generate()
end


Callbacks.GridReclaimDebugEnable = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/ai/gridreclaim.lua").EnableDebugging()
end

Callbacks.GridReclaimDebugDisable = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/ai/gridreclaim.lua").DisableDebugging()
end

Callbacks.GridReconDebugEnable = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/ai/gridrecon.lua").EnableDebugging()
end

Callbacks.GridReconDebugDisable = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/ai/gridrecon.lua").DisableDebugging()
end

Callbacks.GridPresenceDebugEnable = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/ai/gridpresence.lua").EnableDebugging()
end

Callbacks.GridPresenceDebugDisable = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/ai/gridpresence.lua").DisableDebugging()
end


Callbacks.AIBrainEconomyDebugEnable = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/aibrains/components/economy.lua").EnableDebugging()
end

Callbacks.AIBrainEconomyDebugDisable = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/aibrains/components/economy.lua").DisableDebugging()
end


Callbacks.AIPlatoonSimpleRaidBehavior = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/aibrains/platoons/platoon-simple-raid.lua").DebugAssignToUnits(data, units)
end

Callbacks.AIPlatoonSimpleStructureBehavior = function(data, units)
    if not PassesAIAntiCheatCheck() then
        return
    end

    import("/lua/aibrains/platoons/platoon-simple-structure.lua").DebugAssignToUnits(data, units)
end

--#endregion

-------------------------------------------------------------------------------
--#region Moderator related functionality

---@class CallbackModeratorEventData
---@field From number
---@field Message string

---@param data CallbackModeratorEventData
Callbacks.ModeratorEvent = function(data)
    -- show up in the game logs
    local commandSourceNickname
    local commandSourceArmy = GetCurrentCommandSourceArmy()
    if commandSourceArmy then
        commandSourceNickname = tostring(GetArmyBrain(commandSourceArmy).Nickname)
    else
        commandSourceNickname = string.format("Observer (source %d)", GetCurrentCommandSource())
    end
    SPEW(string.format("Moderator event for %s: %s", commandSourceNickname, tostring(data.Message)))
end

--#endregion
