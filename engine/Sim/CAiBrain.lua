---@meta

---@class moho.aibrain_methods
local CAiBrain = {}

---@alias BrainArcType 'high' | 'low' | 'none'
---@alias BrainThreatType 'Overall' | 'OverallNotAssigned' | 'StructuresNotMex' | 'Surface' | 'Structures' | 'Naval' | 'Air' | 'Land' | 'Experimental' | 'Commander' | 'Artillery' | 'AntiAir' | 'AntiSurface' | 'AntiSub' | 'Economy' | 'Unknown'

---@class BrainPositionThreat
---@field [1] number x
---@field [2] number z
---@field [3] number threat value

---@class BuildingTemplate
---@field [1] string[] # builder types
---@field [2] Vector2
-- @field [...] Vector2

---@alias TemplateBuilderTypeResources "Resource" | "T1Resource" | "T2Resource" | "T3Resource" | "T1HydroCarbon"

--- Assigns a threat value to a given position, which is applied to the iMAP threat grid
---@param position Vector
---@param threat number
---@param decay number
---@param threatType? BrainThreatType
function CAiBrain:AssignThreatAtPosition(position, threat, decay, threatType)
end

--- Assigns units to a platoon
---@see moho.platoon_methods.OnUnitsAddedToPlatoon # Called when units are added
---@param platoon moho.platoon_methods | string Either a reference to a platoon, or the unique name of the platoon
---@param units Unit[]
---@param squad PlatoonSquadType
---@param formation UnitFormations
---@return UnitFormations #Returns the name of the formation
function CAiBrain:AssignUnitsToPlatoon(platoon, units, squad, formation)
end

--- Orders factories to build a platoon.
---@param template table # Format: {name, plan, {bpID, min, max, squad, formation}, {...}, ...} .
---@param factories Unit[] # Table of units-factories to build the platoon.
---@param count number # How many times to built it.
function CAiBrain:BuildPlatoon(template, factories, count)
end

--- Order a unit to build a structure
---@param builder Unit
---@param blueprintID UnitId
---@param buildLocation Vector
---@param buildRelative? boolean if true, the location is used as an offset to the builders current location
function CAiBrain:BuildStructure(builder, blueprintID, buildLocation, buildRelative)
end

--- Order a factory to build a unit
---@param builder Unit
---@param unitToBuild UnitId BlueprintId, as an example: `uel0303`
---@param count number
function CAiBrain:BuildUnit(builder, unitToBuild, count)
end

--- Filters factories that can build the platoon and returns them.
-- Usually passed table with only one factory as AI picks the highest tech factory as a primary and others are assisting.
---@param template PlatoonTemplate # Platoon's template.
---@param factories FactoryUnit[] # containing units-factories.
---@return FactoryUnit[]? tblUnits # containing units-factories.
function CAiBrain:CanBuildPlatoon(template, factories)
end

--- Returns true if the structure can be built at the given location. May return false positives
---@param blueprintID string As an example: `ueb0101`
---@param location Vector
---@return boolean
function CAiBrain:CanBuildStructureAt(blueprintID, location)
end

--- Returns true if the terrain is blocking weapon fire with the given arc from the attack position to the target position
---@param attackPosition Vector
---@param targetPosition Vector
---@param arcType BrainArcType
function CAiBrain:CheckBlockingTerrain(attackPosition, targetPosition, arcType)
end

--- Spawns a resource building near the given position, used for spawning the prebuild base
---@see moho.aibrain_methods.OnUnitCapLimitReached # Called when the army is at its unit cap
---@param blueprintID string
---@param posX number
---@param posY number
---@return Unit?
function CAiBrain:CreateResourceBuildingNearest(blueprintID, posX, posY)
end

--- Spawns a structure near the given position, used for spawning the prebuild base
---@see moho.aibrain_methods.OnUnitCapLimitReached # Called when the army is at its unit cap
---@param blueprintID string
---@param posX number
---@param posY number
---@return Unit?
function CAiBrain:CreateUnitNearSpot(blueprintID, posX, posY)
end

--- Returns UnitID for buildingType
---@param builder Unit # engineer to build with.
---@param buildingType string # Type of building (T1LandFactory, T4AirExperimental1, T1HydroCarbon etc)
---@param buildingTemplate table # table for each faction to get the UnitID for a buildingType
function CAiBrain:DecideWhatToBuild(builder, buildingType, buildingTemplate)
end

---Destroys the platoon **without** destroying its units.
---
---@see moho.platoon_methods.Destroy # for destroying the platoon with its units.
---@param platoon Platoon
function CAiBrain:DisbandPlatoon(platoon)
end

--- Disbands the platoon via the unique name that a platoon can be accompanied by
---@param name string
function CAiBrain:DisbandPlatoonUniquelyNamed(name)
end

---@unknown
function CAiBrain:FindClosestArmyWithBase()
end

--- Takes a builder and returns the closest point that the structure can be
--- built at in the list of building templates with matching builder types.
---
--- Let `startLocation` be the army start position, or the offset override if
--- present.
--- Let `targetLocation` be the builder's location (or the army start if somehow
--- nil), or the offset overide if present.
--- For each template:
---    Let each points' location be `templateLocation`, added with
---    `startLocation` if `relative` is true.
---    It is considered if `structureName` can be built at this location and,
---    If `optIgnoreThreatOver` is above 0.0, the anti-surface threat influence
---    (calculated using ring=0) is less than `optIgnoreThreatOver`.
--- The point with the small distance between `templateLocation` and
--- `targetLocation` is returned.
---
--- If the builder type is one of `TemplateBuilderTypeResources` (and the
--- "/nomass" commandline switch is absent), distance is calculated between
--- `startingLocation` and all nearby deposits (mass points, unless the
--- structure blueprint has the `"HYDROCARBON"` category) are queried and no
--- points in the template are used.
---
---@param type string
---@param structureName FileName # blueprint file
---@param buildingTypes BuildingTemplate[]
---@param relative boolean
---@param builder Unit
---@param optIgnoreAlliance? AllianceType # defaults to `nil`
---@param optOverridePosX? number # defaults to 0.0; ignored if `optOverridePosZ` is absent
---@param optOverridePosZ? number # defaults to 0.0
---@param optIgnoreThreatOver? integer # defaults to 0 (accept all)
---@return Vector2 location # a new table of `{x, z, 0}` for resource builder types, the actual point otherwise
function CAiBrain:FindPlaceToBuild(type, structureName, buildingTypes, relative, builder, optIgnoreAlliance, optOverridePosX, optOverridePosZ, optIgnoreThreatOver)
end

--- Returns a unit that matches the categories, if available
---@param category EntityCategory
---@param needToBeIdle boolean
---@return Unit?
function CAiBrain:FindUnit(category, needToBeIdle)
end

--- Return a unit and it's upgrade blueprint.
--- TODO untested.
---@param upgradeList UnitUpgradeTemplates # Table, see '/lua/upgradetemplates.lua'.
---@return any # TODO.
function CAiBrain:FindUnitToUpgrade(upgradeList)
end

--- Return an upgrade blueprint for the unit passed in.
---@param unitName UnitId # ID of the unit to upgrade, example 'ueb0101'.
---@param upgradeList table # Table, see '/lua/upgradetemplates.lua'.
---@return UnitId # example 'ueb0201'
function CAiBrain:FindUpgradeBP(unitName, upgradeList)
end

--- Returns the ArmyIndex of the army represented by this brain.
---@return number

--- Returns the army index
---@return integer
function CAiBrain:GetArmyIndex()
end

--- Retrun army start position.
-- return x, z

--- Returns the army start position
---
---@see SetArmyStart
---@return number Xcoordinate
---@return number Zcoordinate
function CAiBrain:GetArmyStartPos()
end

---@alias AIBrainBlueprintStatEconomy
--- | 'Economy_TotalProduced_Energy'
--- | 'Economy_TotalConsumed_Energy'
--- | 'Economy_Income_Energy'
--- | 'Economy_Output_Energy'
--- | 'Economy_Stored_Energy'
--- | 'Economy_Reclaimed_Energy'
--- | 'Economy_Ratio_Energy'
--- | 'Economy_MaxStorage_Energy'
--- | 'Economy_Trend_Energy'
--- | 'Economy_PeakStorage_Energy'
--- | 'Economy_TotalProduced_Mass'
--- | 'Economy_TotalConsumed_Mass'
--- | 'Economy_Income_Mass'
--- | 'Economy_Output_Mass'
--- | 'Economy_Stored_Mass'
--- | 'Economy_Reclaimed_Mass'
--- | 'Economy_Ratio_Mass'
--- | 'Economy_MaxStorage_Mass'
--- | 'Economy_Trend_Mass'
--- | 'Economy_PeakStorage_Mass'

---@class AIBrainEconomyStat
---@field Name string
---@field Type "float"
---@field Value number

---@class AIBrainArmyStat
---@field Name string
---@field Type "integer"
---@field Value integer
---@field Blueprints? table<BlueprintId, integer> # `nil` when Value is 0

--- Returns the statistic of the army, if it doesn't exist it creates it and returns the default value
---@see moho.aibrain_methods.GetBlueprintStat # for army related statistics
---@see moho.aibrain_methods.SetArmyStat # to update the stat
---@param statName AIBrainBlueprintStatEconomy
---@param defaultValue number
---@return AIBrainArmyStat | AIBrainEconomyStat
function CAiBrain:GetArmyStat(statName, defaultValue)
end

---@return PointVector[]
function CAiBrain:GetAttackVectors()
end

--- Returns a list of all available factories
---@return FactoryUnit[]
function CAiBrain:GetAvailableFactories()
end

--- Returns a list of available factories, filtered by distance from `position`.
---@param position Vector
---@param radius number
---@return FactoryUnit[]
function CAiBrain:GetAvailableFactories(position, radius)
end

---@alias AIBrainBlueprintStatUnits
--- | 'Units_History'
--- | 'Units_Killed'
--- | 'Units_BeingBuilt'
--- | 'Units_Active'
--- | 'Units_TotalDamageDealt'
--- | 'Units_TotalDamageReceive'

---@alias AIBrainBlueprintStatEnemies
--- | 'Enemies_Killed'
--- | 'Enemies_MassValue_Destroyed'
--- | 'Enemies_EnergyValue_Destroyed'
--- | 'Enemies_Commanders_Destroyed'

---@alias AIBrainBlueprintStatDamage
--- | 'DamageStats_TotalDamageReceived'
--- | 'DamageStats_TotalDamageDealt'

--- Return a blueprint stat filtered by category.
---@see moho.aibrain_methods.GetArmyStat # For army related statistics
---@param statName AIBrainBlueprintStatUnits | AIBrainBlueprintStatEnemies | AIBrainBlueprintStatEconomy | AIBrainBlueprintStatDamage
---@param category EntityCategory 's category, example: categories.TECH2 .
---@return number
function CAiBrain:GetBlueprintStat(statName, category)
end

--- Return this brain's current enemy
---
---@see AIBrain.SetCurrentEnemy # to set the enemy
---@return AIBrain? -- target army brain
function CAiBrain:GetCurrentEnemy()
end

--- Returns the number of units of the given categories
---@param category EntityCategory
---@return number
function CAiBrain:GetCurrentUnits(category)
end

--- Returns the last tick's per-tick income of the resource, including what `GiveResource` added and overflow received from allies
---@see moho.aibrain_methods.GiveResource
---@see moho.aibrain_methods.SetResourceSharing
---@param resource 'ENERGY'|'MASS'
---@return number
function CAiBrain:GetEconomyIncome(resource)
end

--- Returns how much of the resource the brain wants to use per tick.
--- This is used for calculating Paragon's production.
---@param resource 'ENERGY'|'MASS'
---@return number
function CAiBrain:GetEconomyRequested(resource)
end

--- Returns the amount of the resource in storage. It is 0 on the first ticks of a game, until storage fills on ticks 2 and 3
---
--- Max storage is `GetArmyStat('Economy_MaxStorage_Mass', 0).Value` (`_Energy` for energy)
---@see moho.aibrain_methods.GetArmyStat
---@param resource 'ENERGY'|'MASS'
---@return number
function CAiBrain:GetEconomyStored(resource)
end

--- Returns the ratio between resource in storage to maximum storage amout.
---@param resource ResourceType
---@return number
function CAiBrain:GetEconomyStoredRatio(resource)
end

--- Returns the last tick's per-tick income minus usage of the resource
---@param resource 'ENERGY'|'MASS'
---@return number  (0.1 = 1)
function CAiBrain:GetEconomyTrend(resource)
end

--- Returns the last tick's per-tick usage of the resource. When stalling, it is the same as the income
---@param resource ResourceType
---@return number
function CAiBrain:GetEconomyUsage(resource)
end

--- Returns the faction of the army represented by this brain.
---
---@see SetArmyFactionIndex # to set an army's faction index
---@return FactionIdxOffset
function CAiBrain:GetFactionIndex()
end

--- Returns a position with highest threat and the threat value.
--- Always reports a threatvalue of zero for Allies or self.
--- threatType and armyIndex are not required.
----@param ring number 1 or 2
--- 1 = Single, 2 = With surrounding IMPA blocks
--- ..........   ..........
--- ..........   ....xxx...
--- .....X....   ....xXx...
--- ..........   ....xxx...
--- ..........   ..........
---@param restriction boolean
---@param threatType? BrainThreatType
---@param armyIndex? number defaults to use all enemy armies.
---@return Vector
---@return number
function CAiBrain:GetHighestThreatPosition(ring, restriction, threatType, armyIndex)
end

--[[
The engine checks each unit, but adds the ones that pass back into the set it reads from, which
already holds them, so the checks have no effect

local units = army:GetUnits(category)
for _, unit in units do
    if not (unit:IsDead() or unit:DestroyQueued())
        and not (requireBuilt and unit:IsBeingBuilt())
        and not (needToBeIdle and not unit:IsIdleState())
    then
        units:Add(unit)
    end
end
return units
]]

--- Returns every unit of the army that matches the categories. Units that are killed, destroyed this
--- tick, being built or busy are included until the engine deletes them at the end of the tick they
--- are destroyed in.
---
--- This function does **not** take into account intel.
---@param category EntityCategory
---@param needToBeIdle boolean # Not functional, due to the engine bug above
---@param requireBuilt? boolean # Defaults to `true`. Not functional, due to the engine bug above
---@return Unit[]
function CAiBrain:GetListOfUnits(category, needToBeIdle, requireBuilt)
end

--- Returns a ratio between water and land.
---@return number # 0.0 - 1.0
function CAiBrain:GetMapWaterRatio()
end

--- TODO. Number of no rush ticks left
---@return number
function CAiBrain:GetNoRushTicks()
end

--- Returns a number of active platoons with `name`
---@see moho.aibrain_methods.MakePlatoon
---@param name string
---@return integer
function CAiBrain:GetNumPlatoonsTemplateNamed(name)
end

--- TODO: The name is most likely the AI Plan passed when making the platoon
---
---@see moho.aibrain_methods.MakePlatoon
---@param name string
---@return integer
function CAiBrain:GetNumPlatoonsWithAI(name)
end

--- Returns the number of units in `radius` from `position` that match the `category` and `alliance`.
---
--- Based on intel.
---@param category EntityCategory
---@param position Vector
---@param radius number
---@param alliance AllianceStatus
---@return integer
function CAiBrain:GetNumUnitsAroundPoint(category, position, radius, alliance)
end

--- Return the personality for this brain to use.
---@return AIPersonality
function CAiBrain:GetPersonality()
end

--- Returns platoon by unique name.
---
---@see moho.platoon_methods.UniquelyNamePlatoon # To set the name.
---@param name string
---@return Platoon?
function CAiBrain:GetPlatoonUniquelyNamed(name)
end

--- `ArmyPool` is created by engine and contains all units for the army
---@param name 'ArmyPool'
---@return Platoon
function CAiBrain:GetPlatoonUniquelyNamed(name)
end

--- Returns brain's platoons
---@return Platoon[]
function CAiBrain:GetPlatoonsList()
end

--- Returns threat at given position
---@param position Vector
---@param radius number in game units
---@param restriction boolean
---@param threatType? BrainThreatType
---@param armyIndex? number defaults to this brain's index
---@return number
function CAiBrain:GetThreatAtPosition(position, radius, restriction, threatType, armyIndex)
end

--- Returns threat between two positions
---@param position Vector
---@param position2 Vector
---@param restriction boolean
---@param threatType BrainThreatType
---@param armyIndex? number defaults to this brain's index
---@return number
function CAiBrain:GetThreatBetweenPositions(position, position2, restriction, threatType, armyIndex)
end

--- Returns threats around position
---@param position Vector
---@param radius number in game units
---@param restriction boolean
---@param threatType BrainThreatType
---@param armyIndex number?
---@return BrainPositionThreat[]
function CAiBrain:GetThreatsAroundPosition(position, radius, restriction, threatType, armyIndex)
end

--- Returns unit blueprint if given blueprint name
---@param bpName string Example 'ual0201'.
---@return UnitBlueprint
function CAiBrain:GetUnitBlueprint(bpName)
end

--- Returns the units around a position that match the categories.
---
--- This function takes into account intel.
---@param category EntityCategory
---@param position Vector
---@param radius number
---@param alliance? AllianceType
---@return Unit[]
function CAiBrain:GetUnitsAroundPoint(category, position, radius, alliance)
end

--- Adds the amount to this tick's income of the resource, not to storage, so `GetEconomyStored` and `GetEconomyIncome` show it on the next tick. Several gives in one tick can't read storage to see what was already given
---
--- Storage is capped after income is added and usage subtracted, so a negative trend leaves room for more than max minus stored. Anything above max storage is lost, or shared with allies
---@see moho.aibrain_methods.GetEconomyStored
---@see moho.aibrain_methods.GetEconomyIncome
---@see moho.aibrain_methods.SetResourceSharing
---@param type ResourceType
---@param amount number
function CAiBrain:GiveResource(type, amount)
end

--- Gives storage to brain.
---@param type ResourceType
---@param amount number
function CAiBrain:GiveStorage(type, amount)
end

--- Returns true when any engineer is building something of the given category
---@param category EntityCategory
---@return boolean
function CAiBrain:IsAnyEngineerBuilding(category)
end

---@deprecated not used in faf
--- Returns true if opponent AI should be running.
---@return boolean
function CAiBrain:IsOpponentAIRunning()
end

--- Creates a new platoon.
---
---@see moho.aibrain_methods.GetNumPlatoonsTemplateNamed # To get number of platoons with `name`.
---@see moho.aibrain_methods.GetPlatoonsList # To get all platoons
---@see moho.aibrain_methods.GetPlatoonUniquelyNamed # To get platoon by a unique name.
---@see moho.platoon_methods.UniquelyNamePlatoon # To set platoon's unique name.
---@see moho.platoon_methods.OnCreate # Called on the new platoon
---@param name string # Name of the platoon. Can be shared by more platoons.
---@param aiPlan string # plan to follow for this platoon or `''`, the function for the plan is in '/lua/platoon.lua'.
---@return Platoon
function CAiBrain:MakePlatoon(name, aiPlan)
end

--- Returns number of units of a given category building units of another given category
---@param entityCategoryOfBuildee EntityCategory # Category of unit that is being built
---@param entityCategoryOfBuilder EntityCategory # Category of unit that is building
---@return number
function CAiBrain:NumCurrentlyBuilding(entityCategoryOfBuildee, entityCategoryOfBuilder)
end

--- TODO.
---@param platoon Platoon
---@param squad PlatoonSquadType
---@param alliance AllianceType
---@param compareType 'LeastDefended'|'Closest'|'Furthest'|'HighestValue'
---@param category EntityCategory
---@return Vector?
function CAiBrain:PickBestAttackVector(platoon, squad, alliance, compareType, category)
end

--- TODO.
---@param platoon Platoon
---@param squad PlatoonSquadType
---@param alliance AllianceType
---@param compareType 'LeastDefended'|'Closest'|'Furthest'|'HighestValue'
---@param category EntityCategory
---@param file FileName
---@param callbackName string # `fun(n1, n2, n3, n4): boolean`
---@return Vector?
function CAiBrain:PickBestAttackVector(platoon, squad, alliance, compareType, category, file, callbackName)
end

--- Returns true if platoon exists.
---@param platoon Platoon
---@return boolean
function CAiBrain:PlatoonExists(platoon)
end

--- Remove an army stats trigger.
---@param statName AIBrainBlueprintStatUnits | AIBrainBlueprintStatEnemies | AIBrainBlueprintStatEconomy | AIBrainBlueprintStatDamage
---@param triggerName string # unique name of the trigger.
function CAiBrain:RemoveArmyStatsTrigger(statName, triggerName)
end

--- Sets army's stat to value.
---@param statName AIBrainBlueprintStatUnits | AIBrainBlueprintStatEnemies | AIBrainBlueprintStatEconomy | AIBrainBlueprintStatDamage # army's stat, example: "Economy_Ratio_Mass".
---@param value number
function CAiBrain:SetArmyStat(statName, value)
end

---@alias ComparatorString
---| "LessThan"
---| "LessThanOrEqual"
---| "GreaterThan"
---| "GreaterThanOrEqual"
---| "Equal"

--- Creates a new stat trigger.
---@see moho.aibrain_methods.OnStatsTrigger # Called when all conditions of the trigger are met
---@param statName AIBrainBlueprintStatUnits | AIBrainBlueprintStatEnemies | AIBrainBlueprintStatEconomy | AIBrainBlueprintStatDamage # army's stat
---@param triggerName string # unique name of the trigger. See `RemoveArmyStatsTrigger` to remove occupied names.
---@param compareType ComparatorString # available types: `LessThan`, `LessThanOrEqual`, `GreaterThan`, `GreaterThanOrEqual`, `Equal`
---@param value number #
---@param category EntityCategory? #
function CAiBrain:SetArmyStatsTrigger(statName, triggerName, compareType, value, category)
end

--- Set the current enemy for this brain to attack
---
---@see AIBrain.GetCurrentEnemy # to get the current enemy
---@param aiBrain AIBrain
function CAiBrain:SetCurrentEnemy(aiBrain)
end

--- Set the current plan for this brain to run.
-- TODO.
function CAiBrain:SetCurrentPlan()
end

--- TODO.
function CAiBrain:SetGreaterOf(statname, val)
end

--- Sets whether the brain shares its overflow with allies instead of losing it
---
--- Each economy tick adds income and subtracts usage, then caps storage at max storage. What is above the cap is split equally among allies with free storage. When an ally has no room for its full share, the rest is split equally among the allies after it in army order
---
--- An army's overflow adds up in its `Economy_Shared_Mass` / `Economy_Shared_Energy` stats, and allies see what they receive in their income. Armies tick in army order, so overflow from a later army reaches an earlier one on the next tick
---@see moho.aibrain_methods.GetEconomyIncome
---@param bool boolean
function CAiBrain:SetResourceSharing(bool)
end

--- TODO.
---@see AIBrain.SetCurrentEnemy # To set the the target army
---@param category? EntityCategory # Unit types to set up attack vectors for. Defaults to `STRUCTURE - MOBILE`
function CAiBrain:SetUpAttackVectorsToArmy(category)
end

--- Takes the amount from storage right away, never more than is stored. Several takes in one tick each take from what the previous one left
---@param type ResourceType
---@param amount number # how much to take.
---@return number # actual amount taken
function CAiBrain:TakeResource(type, amount)
end

--- Called by the engine when a command source leaves the game and the army has no command sources left.
--- The army stays in play while it has a command source, including one added with `SetCommandSource`.
--- Removing the last command source with `SetCommandSource` doesn't call this
---@see SetCommandSource # Adds or removes command sources of an army
---@type nil | fun(self: AIBrain)
CAiBrain.AbandonedByPlayer = nil

--- Called by the engine after an AI army's brain is created, with the army's plan or `"None"`
---@type nil | fun(self: AIBrain, planName: string)
CAiBrain.OnCreateAI = nil

--- Called by the engine after a human army's brain is created, with the army's plan or `"None"`
---@type nil | fun(self: AIBrain, planName: string)
CAiBrain.OnCreateHuman = nil

--- Called by the engine when a unit fails unit transfer due to issues other than unit cap
---@see ChangeUnitArmy # Transfers a unit
---@type nil | fun(self: AIBrain)
CAiBrain.OnFailedUnitTransfer = nil

--- Called by the engine when the army gains or loses a kind of intel on a blip
---@type nil | fun(self: AIBrain, blip: Blip, reconType: ReconTypes, val: boolean)
CAiBrain.OnIntelChange = nil

--- Called by the engine when the user state sends the `PlayBusyStagingPlatformsVO` info pair for a unit of the army,
--- to play the voice-over that all air staging platforms are busy.
--- `IssueDockCommand` sends it when the army has air staging platforms but none has a free slot
---@see IssueDockCommand # Sends the info pair
---@see UserUnit.ProcessInfo # Sends any info pair
---@type nil | fun(self: AIBrain)
CAiBrain.OnPlayBusyStagingPlatformsVO = nil

--- Called by the engine when the user state sends the `PlayNoStagingPlatformsVO` info pair for a unit of the army,
--- to play the voice-over that the army has no air staging platform.
--- `IssueDockCommand` sends it when the army has no air staging platform
---@see IssueDockCommand # Sends the info pair
---@see UserUnit.ProcessInfo # Sends any info pair
---@type nil | fun(self: AIBrain)
CAiBrain.OnPlayNoStagingPlatformsVO = nil

--- Called by the engine function `ArmyInitializePrebuiltUnits`.
--- After `BeginSession`, when the `PrebuiltUnits` game option is `"On"`, the engine calls the Lua function
--- `InitializePrebuiltUnits` in simInit.lua for each non-civilian army, which calls `ArmyInitializePrebuiltUnits`
---@see ArmyInitializePrebuiltUnits # Calls it
---@see InitializePrebuiltUnits # Lua entry point the engine calls
---@type nil | fun(self: AIBrain)
CAiBrain.OnSpawnPreBuiltUnits = nil

--- Called by the engine when all conditions of a stat trigger of the army are met.
--- Each `SetArmyStatsTrigger` call adds a condition to the trigger with that name.
--- The engine removes the trigger when it fires.
--- It checks the triggers in each army's tick, after the economy update. That is before the beat's Lua threads and
--- entity ticks, so a thread forked from this callback runs until its first wait before units and projectiles move
--- in the same beat
---@see moho.aibrain_methods.SetArmyStatsTrigger # Adds a condition to a trigger
---@see moho.aibrain_methods.RemoveArmyStatsTrigger # Removes a trigger
---@type nil | fun(self: AIBrain, triggerName: string)
CAiBrain.OnStatsTrigger = nil

--- Called by the engine when a unit can't be loaded because the transport, carrier, or air staging platform is full:
--- - On the transport's army when a load order assigns the transport more units than it has slots.
---   Load orders on teleporters and air staging platforms don't call it, nor do transports that are assist-moving, ferrying, or guarding
--- - On the aircraft's army when the aircraft can't land on a full carrier or air staging platform
---
--- `Unit.OnStartTransportBeamUp` also calls it when the unit's attach slot is taken
---@see IssueTransportLoad # Load order
---@type nil | fun(self: AIBrain)
CAiBrain.OnTransportFull = nil

--- Called by the engine when a unit fails to create due to unit cap, including units created by factories, engineers, unit transfer, and Lua
---@see CreateUnit # Creates a unit
---@see CreateUnit2 # Creates a unit
---@see CreateUnitHPR # Creates a unit
---@see ChangeUnitArmy # Transfers a unit
---@see moho.aibrain_methods.CreateUnitNearSpot # Creates a unit
---@see moho.aibrain_methods.CreateResourceBuildingNearest # Creates a unit
---@type nil | fun(self: AIBrain)
CAiBrain.OnUnitCapLimitReached = nil

return CAiBrain
