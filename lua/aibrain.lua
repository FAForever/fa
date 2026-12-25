---------------------------------------------------------------------------------------------------
-- File     :  /lua/aibrain.lua
-- Author(s):
-- Summary  :
-- Copyright Š 2005 Gas Powered Games, Inc.  All rights reserved.
---------------------------------------------------------------------------------------------------

-- AIBrain Lua Module

local SUtils = import("/lua/ai/sorianutilities.lua")
local SimUtils = import("/lua/simutils.lua")
local KillAbandonedArmy = SimUtils.KillAbandonedArmy
local KillArmy = SimUtils.KillArmy
local KillRecalledArmy = SimUtils.KillRecalledArmy
local DisableAI = SimUtils.DisableAI
local UpdateUnitCap = SimUtils.UpdateUnitCap
local SimPingOnArmyDefeat = import("/lua/simping.lua").OnArmyDefeat
local RecallOnArmyDefeat = import("/lua/sim/recall.lua").OnArmyDefeat
local FakeTeleportUnits = import("/lua/scenarioframework.lua").FakeTeleportUnits

local StorageManagerBrainComponent = import("/lua/aibrains/components/storagemanagerbraincomponent.lua").StorageManagerBrainComponent
local FactoryManagerBrainComponent = import("/lua/aibrains/components/factorymanagerbraincomponent.lua").FactoryManagerBrainComponent
local JammerManagerBrainComponent = import("/lua/aibrains/components/jammermanagerbraincomponent.lua").JammerManagerBrainComponent
local StatManagerBrainComponent = import("/lua/aibrains/components/statmanagerbraincomponent.lua").StatManagerBrainComponent
local EnergyManagerBrainComponent = import("/lua/aibrains/components/energymanagerbraincomponent.lua").EnergyManagerBrainComponent
local AIChatBrainComponent = import("/lua/aibrains/components/ChatBrainComponent.lua").AIChatBrainComponent

---@class TriggerSpec
---@field Callback function
---@field ReconTypes ReconTypes
---@field Blip boolean
---@field Value boolean
---@field Category EntityCategory
---@field OnceOnly boolean
---@field TargetAIBrain AIBrain

---@class ScoutLocation
---@field Position Vector
---@field TaggedBy Unit

---@class AIBrainStatTriggerCallback
---@field Name string
---@field CallbackFunction fun(object: AIBrain | Entity) # Called with `CallingObject`, or the brain without it
---@field CallingObject? Entity

---@alias AIResult "defeat" | "draw" | "victor"
---@alias BrainState "Defeat" | "Draw" | "InProgress" | "Recalled" | "Victory"
---@alias BrainType "AI" | "Human"
---@alias ReconTypes 'Radar' | 'Sonar' | 'Omni' | 'LOSNow'
---@alias PlatoonType 'Air' | 'Land' | 'Sea'
---@alias AllianceStatus 'Ally' | 'Enemy' | 'Neutral'

local BrainGetUnitsAroundPoint = moho.aibrain_methods.GetUnitsAroundPoint
local BrainGetListOfUnits = moho.aibrain_methods.GetListOfUnits
local CategoriesDummyUnit = categories.DUMMYUNIT
--- Cached table for assigning a single unit to a platoon, to avoid creating a new table every time.
---@type { [1]: Unit }
local cachedPlatoonUnit = {}

---@class AIBrain: FactoryManagerBrainComponent, StatManagerBrainComponent, JammerManagerBrainComponent, EnergyManagerBrainComponent, StorageManagerBrainComponent, AIChatBrainComponent, moho.aibrain_methods
---@field AI boolean
---@field Name string           # Army name
---@field Nickname string       # Player / AI / character name
---@field Status BrainState
---@field Human boolean
---@field Civilian boolean
---@field Trash TrashBag
---@field UnitBuiltTriggerList table
---@field TriggerList AIBrainStatTriggerCallback[] # Called by `OnStatsTrigger`
---@field PingCallbackList { CallbackFunction: fun(pingData: any), PingType: string }[]
---@field BrainType 'Human' | 'AI'
---@field CustomUnits { [string]: EntityId[] }
---@field CommanderKilledBy Army        # Which army last killed one of our commanders. Used for transfering to killer in `demoralization` (Assassination) and `decapitation` victory.
---@field CommanderKilledTick number    # When one of our commanders last died. Used for transfering to killer in `decapitation` victory.
---@field LastUnitKilledBy Army         # Which army last killed one of our units. Used for transfering to killer in other victory conditions.
---@field Army integer # Cached `GetArmyIndex` engine call
---@field PendingResourceGifts { Tick: integer, [ResourceType]: number } # Given with `GiveResource` on `Tick`, which reaches storage on the next tick
AIBrain = Class(FactoryManagerBrainComponent, StatManagerBrainComponent, JammerManagerBrainComponent,
    EnergyManagerBrainComponent, StorageManagerBrainComponent, AIChatBrainComponent, moho.aibrain_methods) {

    Status = 'InProgress',

    --- Called after `SetupSession` but before `BeginSession` - no initial units, props or resources exist at this point
    ---@param self AIBrain
    ---@param planName string
    OnCreateHuman = function(self, planName)
        self.BrainType = 'Human'
        self:CreateBrainShared(planName)

        self.EnergyExcessThread = ForkThread(self.ToggleEnergyExcessUnitsThread, self)
    end,

    --- Called after `SetupSession` but before `BeginSession` - no initial units, props or resources exist at this point
    ---@param self AIBrain
    ---@param planName string
    OnCreateAI = function(self, planName)
        self.BrainType = 'AI'
        self:CreateBrainShared(planName)
    end,

    --- Called after `SetupSession` but before `BeginSession` - no initial units, props or resources exist at this point
    ---@param self AIBrain
    ---@param planName string
    CreateBrainShared = function(self, planName)
        self.Army = self:GetArmyIndex()
        self.Trash = TrashBag()
        self.TriggerList = {}

        -- local notInteresting = {
        --     GetArmyStat = true,
        --     GetBlueprintStat = true,
        --     GetEconomyStored = true,
        --     IsDefeated = true,
        --     Status = true,
        --     GetEconomyTrend = true,
        --     GetEconomyRatio = true,
        --     GetEconomyStoredRatio = true,
        -- }
        -- local meta = getmetatable(self)
        -- meta.__index = function(t, key)
        --     if not notInteresting[key] then
        --         LOG("BrainAccess: " .. tostring(key))
        --     end
        --     return meta[key]
        -- end

        -- keep track of radars
        self.Radars = {
            TECH1 = {},
            TECH2 = {},
            TECH3 = {},
            EXPERIMENTAL = {},
        }

        self.PingCallbackList = {}
        self.PendingResourceGifts = { Tick = -1, MASS = 0, ENERGY = 0 }

        EnergyManagerBrainComponent.CreateBrainShared(self)
        FactoryManagerBrainComponent.CreateBrainShared(self)
        StatManagerBrainComponent.CreateBrainShared(self)
        JammerManagerBrainComponent.CreateBrainShared(self)
        StorageManagerBrainComponent.CreateBrainShared(self)
    end,

    --- Gives resources to brain. They appear in its storage and income stats on the next tick
    ---@see AIBrain.GetPendingResourceGift # for the amount given this tick
    ---@param self AIBrain
    ---@param type ResourceType
    ---@param amount number
    GiveResource = function(self, type, amount)
        moho.aibrain_methods.GiveResource(self, type, amount)

        local pending = self.PendingResourceGifts
        local tick = GetGameTick()
        if pending.Tick ~= tick then
            pending.Tick = tick
            pending.MASS = 0
            pending.ENERGY = 0
        end
        -- the engine accepts the type in any case
        type = string.upper(type)
        pending[type] = pending[type] + amount
    end,

    --- Returns how much `GiveResource` gave this tick, which isn't in storage yet
    ---@param self AIBrain
    ---@param type ResourceType
    ---@return number
    GetPendingResourceGift = function(self, type)
        local pending = self.PendingResourceGifts
        if pending.Tick ~= GetGameTick() then
            return 0
        end
        return pending[string.upper(type)]
    end,

    --- Called after `BeginSession`, at this point all props, resources and initial units exist
    ---@param self AIBrain
    OnBeginSession = function(self)
    end,

    ---@param self AIBrain
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,

    ---@param self AIBrain
    OnSpawnPreBuiltUnits = function(self)
        local factionIndex = self:GetFactionIndex()
        local resourceStructures = nil
        local initialUnits = nil
        local posX, posY = self:GetArmyStartPos()

        if factionIndex == 1 then
            resourceStructures = { 'UEB1103', 'UEB1103', 'UEB1103', 'UEB1103' }
            initialUnits = { 'UEB0101', 'UEB1101', 'UEB1101', 'UEB1101', 'UEB1101' }
        elseif factionIndex == 2 then
            resourceStructures = { 'UAB1103', 'UAB1103', 'UAB1103', 'UAB1103' }
            initialUnits = { 'UAB0101', 'UAB1101', 'UAB1101', 'UAB1101', 'UAB1101' }
        elseif factionIndex == 3 then
            resourceStructures = { 'URB1103', 'URB1103', 'URB1103', 'URB1103' }
            initialUnits = { 'URB0101', 'URB1101', 'URB1101', 'URB1101', 'URB1101' }
        elseif factionIndex == 4 then
            resourceStructures = { 'XSB1103', 'XSB1103', 'XSB1103', 'XSB1103' }
            initialUnits = { 'XSB0101', 'XSB1101', 'XSB1101', 'XSB1101', 'XSB1101' }
        end

        if resourceStructures then
            -- Place resource structures down
            for _, v in resourceStructures do
                self:CreateResourceBuildingNearest(v, posX, posY)
            end
        end

        if initialUnits then
            -- Place initial units down
            for _, v in initialUnits do
                self:CreateUnitNearSpot(v, posX, posY)
            end
        end

        self.PreBuilt = true
    end,

    ---@param self AIBrain
    OnUnitCapLimitReached = function(self) end,

    ---@param self AIBrain
    OnFailedUnitTransfer = function(self)
        self:PlayVOSound('OnFailedUnitTransfer')
    end,

    ---@param self AIBrain
    OnPlayNoStagingPlatformsVO = function(self)
        self:PlayVOSound('OnPlayNoStagingPlatformsVO')
    end,

    ---@param self AIBrain
    OnPlayBusyStagingPlatformsVO = function(self)
        self:PlayVOSound('OnPlayBusyStagingPlatformsVO')
    end,

    ---@param self AIBrain
    OnPlayCommanderUnderAttackVO = function(self)
        self:PlayVOSound('OnPlayCommanderUnderAttackVO')
    end,

    ---@param self AIBrain
    ---@param sound SoundHandle
    NuclearLaunchDetected = function(self, sound)
        self:PlayVOSound('NuclearLaunchDetected', sound)
    end,

    ---@param self AIBrain
    ---@param triggerSpec TriggerSpec
    SetupArmyIntelTrigger = function(self, triggerSpec)
        local intelTriggerList = self.IntelTriggerList
        if not intelTriggerList then
            intelTriggerList = {}
            self.IntelTriggerList = intelTriggerList
        end

        table.insert(intelTriggerList, triggerSpec)
    end,

    ---@param self AIBrain
    ---@param blip Blip
    ---@param reconType ReconTypes
    ---@param val boolean
    OnIntelChange = function(self, blip, reconType, val)
        local intelTriggerList = self.IntelTriggerList
        if intelTriggerList then
            for k, v in intelTriggerList do
                if EntityCategoryContains(v.Category, blip:GetBlueprint().BlueprintId)
                    and v.Type == reconType and (not v.Blip or v.Blip == blip:GetSource())
                    and v.Value == val and v.TargetAIBrain == blip:GetAIBrain() then
                    v.CallbackFunction(blip)
                    if v.OnceOnly then
                        intelTriggerList[k] = nil
                    end
                end
            end
        end

        JammerManagerBrainComponent.OnIntelChange(self, blip, reconType, val)
    end,

    -- System for playing VOs to the Player
    VOSounds = {
        NuclearLaunchDetected = { timeout = 1, bank = nil, obs = true },
        OnTransportFull = { timeout = 1, bank = nil },
        OnFailedUnitTransfer = { timeout = 10, bank = 'Computer_Computer_CommandCap_01298' },
        OnPlayNoStagingPlatformsVO = { timeout = 5, bank = 'XGG_Computer_CV01_04756' },
        OnPlayBusyStagingPlatformsVO = { timeout = 5, bank = 'XGG_Computer_CV01_04755' },
        OnPlayCommanderUnderAttackVO = { timeout = 15, bank = 'Computer_Computer_Commanders_01314' },
    },

    ---@param self AIBrain
    ---@param key string
    ---@param sound? SoundHandle
    PlayVOSound = function(self, key, sound)
        if not self.VOSounds[key] then
            WARN("PlayVOSound: " .. key .. " not found")
            return
        end

        local cue, bank
        if sound then
            cue, bank = GetCueBank(sound)
        else
            -- note: what the VO sound table calls a "bank" is actually a "cue"
            cue, bank = self.VOSounds[key]["bank"], "XGG"
        end

        if not (bank and cue) then
            WARN("PlayVOSound: No valid bank/cue for " .. key)
            return
        end

        ForkThread(self.PlayVOSoundThread, self, key, {
            Cue = cue,
            Bank = bank,
        })
    end,

    ---@param self AIBrain
    ---@param key string
    ---@param data SoundBlueprint
    PlayVOSoundThread = function(self, key, data)
        if not self.VOTable then
            self.VOTable = {}
        end
        if self.VOTable[key] then
            return
        end
        local sound = self.VOSounds[key]
        local focusArmy = GetFocusArmy()
        local armyIndex = self:GetArmyIndex()
        if focusArmy ~= armyIndex and not (focusArmy == -1 and armyIndex == 1 and sound.obs) then
            return
        end

        self.VOTable[key] = true

        import("/lua/simsyncutils.lua").SyncVoice(data)
        WaitSeconds(sound.timeout)

        self.VOTable[key] = nil
    end,

    --- Runs the energy manager's triggers, then calls and removes the `TriggerList` callbacks with that name
    ---@see moho.aibrain_methods.OnStatsTrigger # Engine callback
    ---@param self AIBrain
    ---@param triggerName string
    OnStatsTrigger = function(self, triggerName)
        EnergyManagerBrainComponent.OnStatsTrigger(self, triggerName)

        for k, v in self.TriggerList do
            if v.Name == triggerName then
                if v.CallingObject then
                    if not v.CallingObject:BeenDestroyed() then
                        v.CallbackFunction(v.CallingObject)
                    end
                else
                    v.CallbackFunction(self)
                end
                table.remove(self.TriggerList, k)
            end
        end
    end,

    --- Removes the `TriggerList` callbacks with that name, but not the engine trigger
    ---@param self AIBrain
    ---@param triggerName string
    RemoveEconomyTrigger = function(self, triggerName)
        for k, v in self.TriggerList do
            if v.Name == triggerName then
                table.remove(self.TriggerList, k)
            end
        end
    end,

    ---@param self AIBrain
    ---@param callback fun(unit:Unit)
    ---@param category EntityCategory
    ---@param percent number
    AddUnitBuiltPercentageCallback = function(self, callback, category, percent)
        if not callback or not category or not percent then
            error('*ERROR: Attempt to add UnitBuiltPercentageCallback but invalid data given', 2)
        end

        local unitBuiltTriggerList = self.UnitBuiltTriggerList
        if not unitBuiltTriggerList then
            unitBuiltTriggerList = {}
            self.UnitBuiltTriggerList = unitBuiltTriggerList
        end

        table.insert(unitBuiltTriggerList, {
            Callback = callback,
            Category = category,
            Percent = percent
        })
    end,

    ---@param self AIBrain
    ---@param triggerSpec TriggerSpec
    SetupBrainVeterancyTrigger = function(self, triggerSpec)
        if not triggerSpec.CallCount then
            triggerSpec.CallCount = 1
        end

        local veterancyTriggerList = self.VeterancyTriggerList
        if not veterancyTriggerList then
            veterancyTriggerList = {}
            self.VeterancyTriggerList = veterancyTriggerList
        end

        table.insert(veterancyTriggerList, triggerSpec)
    end,

    ---@param self AIBrain
    ---@param unit Unit
    ---@param level number
    OnBrainUnitVeterancyLevel = function(self, unit, level)
        local veterancyTriggerList = self.VeterancyTriggerList
        if veterancyTriggerList then
            for _, v in veterancyTriggerList do
                if v.CallCount > 0 and
                    level == v.Level and
                    EntityCategoryContains(v.Category, unit)
                then
                    v.CallCount = v.CallCount - 1
                    v.CallbackFunction(unit)
                end
            end
        end
    end,

    ---@param self AIBrain
    ---@param fn function
    ---@param ... any
    ---@return thread|nil
    ForkThread = function(self, fn, ...)
        if fn then
            local thread = ForkThread(fn, self, unpack(arg))
            self.Trash:Add(thread)
            return thread
        else
            return nil
        end
    end,

    ---@param self AIBrain
    IsDefeated = function(self)
        local status = self.Status
        return status == "Defeat" or status == "Recalled" or ArmyIsOutOfGame(self.Army)
    end,

    ---@param self AIBrain
    OnTransportFull = function(self)
        if not self.loadingTransport or self.loadingTransport.full then return end

        local cue
        self.loadingTransport.transData.full = true
        if EntityCategoryContains(categories.uaa0310, self.loadingTransport) then
            -- "CZAR FULL"
            cue = 'XGG_Computer_CV01_04753'
        elseif EntityCategoryContains(categories.NAVALCARRIER, self.loadingTransport) then
            -- "Aircraft Carrier Full"
            cue = 'XGG_Computer_CV01_04751'
        else
            cue = 'Computer_TransportIsFull'
        end

        self:PlayVOSound('OnTransportFull', Sound { Bank = 'XGG', Cue = cue })
    end,

    ---@param self AIBrain
    ---@param status string
    SetDefeatStatus = function(self, status)
        self.Status = status

        UpdateUnitCap(self.Army)
        SimPingOnArmyDefeat(self.Army)
        if status ~= "Recalled" then -- the recall logic takes care of itself
            RecallOnArmyDefeat(self.Army)
        end

        if self.BrainType == 'AI' then
            DisableAI(self--[[@as BaseAIBrain]])
        end
    end,

    ---@param self AIBrain
    OnDraw = function(self)
        self.Status = "Draw"
    end,

    ---@param self AIBrain
    OnVictory = function(self)
        self.Status = "Victory"
    end,

    ---@param self AIBrain
    OnDefeat = function(self)
        -- OnDefeat runs after AbandonedByPlayer, so we need to prevent killing the army twice
        if self.Status == 'Defeat' then
            return
        end
        self:SetDefeatStatus("Defeat")

        ForkThread(KillArmy, self, ScenarioInfo.Options.Share)

        if self.Trash then
            self.Trash:Destroy()
        end
    end,

    --- Attempts to share the control of this (abandoned) army with the remaining allied players. 
    ---@param self AIBrain
    ---@return boolean          # A flag indicating whether the control was successfully shared with any allied player.
    ShareControlWithAllies = function(self)
        local SyncAIChat = import('/lua/simsyncutils.lua').SyncAIChat

        -- An option to share control with allied human players when this army is abandoned, instead of
        -- defeating the army straight away. The usual army defeat conditions still apply. This enables
        -- previously defeated players to join back into the game by taking control of the abandoned army.

        -- The source index is the index in the UI function 'GetSessionClients' we mimic this index here 
        -- by skipping all non-human brains in the loop below.
        local sourceIndex = 0
        local armyIndex = self:GetArmyIndex()
        local sharedSuccessfully = false

        for i, brain in ArmyBrains do
            if brain.BrainType ~= 'Human' then continue end
            sourceIndex = sourceIndex + 1

            -- only take into account allied players are also abandoned
            if i == armyIndex then continue end                 -- do not share with ourselves
            if brain.AbandonedAt then continue end              -- do not share with other abandoned army (sources)
            if not IsAlly(i, armyIndex) then continue end       -- do not share with enemies or neutrals

            -- These indices in the function 'SetCommandSource' is 0-based instead of 1-based, hence we manually subtract 1 here
            SetCommandSource(armyIndex  - 1, sourceIndex - 1, true)

            -- inform allied players that this happened.
            SyncAIChat({sender=self.Nickname, group=sourceIndex, text="<LOC _AbandonedByPlayer>I disconnected, you and all other allies can now switch focus army to me via the scoreboard to issue commands."})

            -- inform developers that this happened (we show 1-based index for armies here and a 0-based index for sources)
            SPEW(string.format("Army %d %s control shared with army %d %s (source index %d)", armyIndex, tostring(self.Nickname), i, tostring(brain.Nickname), sourceIndex - 1))

            -- keep track that we successfully applied union control
            sharedSuccessfully = true
        end

        return sharedSuccessfully
    end,

    --- Called by the engine when all remaining players that has command control of this army left the game. Command control can be adjusted with `SetCommandSource` and verified with `OkayToMessWithArmy`.
    ---@param self AIBrain
    AbandonedByPlayer = function(self)
        if IsGameOver() then
            return
        end

        self.AbandonedAt = GetGameTick()
        SPEW(string.format("Army %d %s has been abandoned by all players with command control", self:GetArmyIndex(), tostring(self.Nickname)))

        if  ScenarioInfo.Options.CommonArmy == "UnionWhenDisconnected" and

            -- do not trigger this behavior when this army is already defeated
            (not self:IsDefeated())
        then
            -- attempt to share control of this army with remaining allied players
            local succeeded = self:ShareControlWithAllies()
            if succeeded then
                return
            end
        end

        self:SetDefeatStatus("Defeat")

        local opt = ScenarioInfo.Options
        ForkThread(KillAbandonedArmy, self, opt.DisconnectShare, opt.DisconnectShareCommanders, opt.Victory)

        if self.Trash then
            self.Trash:Destroy()
        end
    end,

    ---@param self AIBrain
    RecallAllCommanders = function(self)
        local commandCat = categories.COMMAND + categories.SUBCOMMANDER
        ForkThread(self.RecallArmyThread, self, self:GetListOfUnits(commandCat, false))
    end,

    ---@param self AIBrain
    ---@param recallingUnits Unit[]
    RecallArmyThread = function(self, recallingUnits)
        if recallingUnits then
            FakeTeleportUnits(recallingUnits, true)
        end
        self:OnRecalled()
    end,

    --- Handles the final state of the AI brain, after all command units have
    --- already done their fake recall sequence. To start that process, see `:OnRecall()`
    ---@param self AIBrain
    OnRecalled = function(self)
        if self.Status == "Recalled" then
            return
        end

        Sync.EnforceRating = true
        WARN("Recall detected. Time requirement for rating games will now be removed.")

        self:SetDefeatStatus("Recalled")

        ForkThread(KillRecalledArmy, self, ScenarioInfo.Options.Share)

        if self.Trash then
            self.Trash:Destroy()
        end
    end,

    --------------------------------------------------------------------------------
    --#region ping functionality

    ---@param self AIBrain
    ---@param callback function
    ---@param pingType string
    AddPingCallback = function(self, callback, pingType)
        if callback and pingType then
            table.insert(self.PingCallbackList, { CallbackFunction = callback, PingType = pingType })
        end
    end,

    ---@param self AIBrain
    ---@param pingData table
    DoPingCallbacks = function(self, pingData)
        for _, v in self.PingCallbackList do
            v.CallbackFunction(self, pingData)
        end
    end,

    ---@param self AIBrain
    ---@param pingData table
    DoAIPing = function(self, pingData)
        if self.Sorian then
            if pingData.Type then
                SUtils.AIHandlePing(self, pingData)
            end
        end
    end,

    --#endregion
    -------------------------------------------------------------------------------

    -------------------------------------------------------------------------------
    --#region overwritten c-functionality

    --- Retrieves all units that fit the criteria around some point. Excludes dummy units.
    ---@param self AIBrain
    ---@param category EntityCategory The categories the units should fit.
    ---@param position Vector The center point to start looking for units.
    ---@param radius number The radius of the circle we look for units in.
    ---@param alliance? AllianceStatus
    ---@return Unit[]
    GetUnitsAroundPoint = function(self, category, position, radius, alliance)
        if alliance then
            -- call where we do care about alliance
            return BrainGetUnitsAroundPoint(self, category - CategoriesDummyUnit, position, radius, alliance)
        else
            -- call where we do not, which is different from providing nil (as there would be a fifth argument then)
            return BrainGetUnitsAroundPoint(self, category - CategoriesDummyUnit, position, radius)
        end
    end,

    --- Returns list of units by category. Excludes dummy units.
    ---@param self AIBrain
    ---@param cats EntityCategory Unit's category, example: categories.TECH2 .
    ---@param needToBeIdle boolean Unit has to be idle. Not functional, due to an engine bug (see `CAiBrain:GetListOfUnits`)
    ---@param requireBuilt? boolean Excludes units that are not finished. Defaults to `false`. Not functional, due to an engine bug (see `CAiBrain:GetListOfUnits`)
    ---@return Unit[]
    GetListOfUnits = function(self, cats, needToBeIdle, requireBuilt)
        -- defaults to false, prevent sending nil
        requireBuilt = requireBuilt or false

        -- retrieve units, excluding insignificant units
        return BrainGetListOfUnits(self, cats - CategoriesDummyUnit, needToBeIdle, requireBuilt)
    end,

    --- Assigns a single unit to a platoon
    ---@param self AIBrain
    ---@param platoon Platoon | string Either a reference to a platoon, or the unique name of the platoon
    ---@param unit Unit
    ---@param squad PlatoonSquadType
    ---@param formation UnitFormations
    ---@return UnitFormations #Returns the name of the formation
    AssignUnitToPlatoon = function(self, platoon, unit, squad, formation)
        cachedPlatoonUnit[1] = unit
        return self:AssignUnitsToPlatoon(platoon, cachedPlatoonUnit, squad, formation)
    end,

    --#endregion
    -------------------------------------------------------------------------------

    ---------------------------------------------------------------------------
    --#region Unit events

    --- Represents a list of unit events that are communicated to the brain. It makes it
    --- easier to respond to conditions that are happening on the battlefield. The following
    --- unit events are not communicated to the brain:
    ---
    --- - OnStorageChange (use OnAddToStorage and OnRemoveFromStorage instead)
    --- - OnAnimCollision
    --- - OnTerrainTypeChange
    --- - OnMotionVertEventChange
    --- - OnMotionHorzEventChange
    --- - OnLayerChange
    --- - OnPrepareArmToBuild
    --- - OnStartBuilderTracking
    --- - OnStopBuilderTracking
    --- - OnStopRepeatQueue
    --- - OnStartRepeatQueue
    --- - OnAssignedFocusEntity
    ---
    --- And events that are purposefully not communicated:
    ---
    --- - OnDamage
    --- - OnDamageBy
    --- - OnMotionHorzEventChange
    --- - OnMotionVertEventChange
    ---
    --- If you're interested for one of these events then you're encouraged to make a pull
    --- request to add the event!


    --- Called by a unit as it starts being built
    ---@param self AIBrain
    ---@param unit Unit
    ---@param builder Unit
    ---@param layer Layer
    OnUnitStartBeingBuilt = function(self, unit, builder, layer)
        -- do nothing
    end,

    --- Called by a unit as it is finished being built
    ---@param self AIBrain
    ---@param unit Unit
    ---@param builder Unit
    ---@param layer Layer
    OnUnitStopBeingBuilt = function(self, unit, builder, layer)
        -- do nothing
    end,

    --- Called by a unit as it is destroyed
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitDestroy = function(self, unit)
        -- do nothing
    end,

    --- Called by a unit when it loses or gains health. It is also called when the unit is being built. It is called at fixed intervals of 25%
    ---@param self AIBrain
    ---@param unit Unit
    ---@param new number # 0.25 / 0.50 / 0.75 / 1.0
    ---@param old number # 0.25 / 0.50 / 0.75 / 1.0
    OnUnitHealthChanged = function(self, unit, new, old)
        -- do nothing
    end,

    --- Called by a unit of this army when it stops reclaiming
    ---@param self AIBrain
    ---@param unit Unit
    ---@param target Unit | Prop | nil      # is nil when the prop or unit is completely reclaimed
    OnUnitStopReclaim = function(self, unit, target)
        -- do nothing
    end,

    --- Called by a unit of this army when it starts reclaiming
    ---@param self AIBrain
    ---@param unit Unit
    ---@param target Unit | Prop
    OnUnitStartReclaim = function(self, unit, target)
        -- do nothing
    end,

    --- Called by a unit of this army when it starts repairing
    ---@param self AIBrain
    ---@param unit Unit
    ---@param target Unit
    OnUnitStartRepair = function(self, unit, target)
        -- do nothing
    end,

    --- Called by a unit of this army when it stops repairing
    ---@param self AIBrain
    ---@param unit Unit
    ---@param target Unit
    OnUnitStopRepair = function(self, unit, target)
        -- do nothing
    end,

    --- Called by a unit of this army when it is killed
    ---@param self AIBrain
    ---@param unit Unit
    ---@param instigator Unit | Projectile | nil
    ---@param damageType DamageType
    ---@param overkillRatio number
    OnUnitKilled = function(self, unit, instigator, damageType, overkillRatio)
        -- do nothing
    end,

    --- Called by a unit of this army when it is reclaimed
    ---@param self AIBrain
    ---@param unit Unit
    ---@param reclaimer Unit
    OnUnitReclaimed = function(self, unit, reclaimer)
        -- do nothing
    end,

    --- Called by a unit of this army when it starts a capture command
    ---@param self AIBrain
    ---@param unit Unit
    ---@param target Unit
    OnUnitStartCapture = function(self, unit, target)
        -- do nothing
    end,

    --- Called by a unit of this army when it stops a capture command
    ---@param self AIBrain
    ---@param unit Unit
    ---@param target Unit
    OnUnitStopCapture = function(self, unit, target)
        -- do nothing
    end,

    --- Called by a unit of this army when it fails a capture command
    ---@param self AIBrain
    ---@param unit Unit
    ---@param target Unit
    OnUnitFailedCapture = function(self, unit, target)
        -- do nothing
    end,

    --- Called by a unit of this army when it starts being captured
    ---@param self AIBrain
    ---@param unit Unit
    ---@param captor Unit
    OnUnitStartBeingCaptured = function(self, unit, captor)
        -- do nothing
    end,

    --- Called by a unit of this army when it stops being captured
    ---@param self AIBrain
    ---@param unit Unit
    ---@param captor Unit
    OnUnitStopBeingCaptured = function(self, unit, captor)
        -- do nothing
    end,

    --- Called by a unit of this army when it failed being captured
    ---@param self AIBrain
    ---@param unit Unit
    ---@param captor Unit
    OnUnitFailedBeingCaptured = function(self, unit, captor)
        -- do nothing
    end,

    --- Called by a unit when it starts building a missile
    ---@param self AIBrain
    ---@param unit Unit
    ---@param weapon Weapon
    OnUnitSiloBuildStart = function(self, unit, weapon)
        -- do nothing
    end,

    --- Called by a unit when it stops building a missile
    ---@param self AIBrain
    ---@param unit Unit
    ---@param weapon Weapon
    OnUnitSiloBuildEnd = function(self, unit, weapon)
        -- do nothing
    end,

    --- Called by a unit when it starts building another unit
    ---@param self AIBrain
    ---@param unit Unit
    ---@param target Unit
    ---@param order string
    OnUnitStartBuild = function(self, unit, target, order)
        -- do nothing
    end,

    --- Called by a unit when it stops building another unit
    ---@param self AIBrain
    ---@param unit Unit
    ---@param target Unit
    ---@param order string
    OnUnitStopBuild = function(self, unit, target, order)
        -- do nothing
    end,

    --- Called by a unit as it is being built
    ---@param self AIBrain
    ---@param unit Unit
    ---@param target Unit
    ---@param old number
    ---@param new number
    OnUnitBuildProgress = function(self, unit, target, old, new)
        -- do nothing
    end,

    --- Called by a unit as it is paused
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitPaused = function(self, unit)
        -- do nothing
    end,

    --- Called by a unit as it is unpaused
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitUnpaused = function(self, unit)
        -- do nothing
    end,

    --- Called by a unit as it is being built. It is called for every builder. it is called in intervals of 25%.
    ---@param self AIBrain
    ---@param unit Unit
    ---@param builder Unit
    ---@param old number
    ---@param new number
    OnUnitBeingBuiltProgress = function(self, unit, builder, old, new)
        -- do nothing
    end,

    --- Called by a unit as it failed to be built
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitFailedToBeBuilt = function(self, unit)
        -- do nothing
    end,

    --- Called by a transport as it attaches a unit
    ---@param self AIBrain
    ---@param unit Unit
    ---@param attachBone Bone
    ---@param attachedUnit Unit
    OnUnitTransportAttach = function(self, unit, attachBone, attachedUnit)
        -- do nothing
    end,

    --- Called by a transport as it deattaches a unit
    ---@param self AIBrain
    ---@param unit Unit
    ---@param attachBone Bone
    ---@param detachedUnit Unit
    OnUnitTransportDetach = function(self, unit, attachBone, detachedUnit)
        -- do nothing
    end,

    --- Called by a transport as it aborts the transport order
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitTransportAborted = function(self, unit)
        -- do nothing
    end,

    --- Called by a transport as it starts the transport order
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitTransportOrdered = function(self, unit)
        -- do nothing
    end,

    --- Called by a transport as units that are attached are killed
    ---@param self AIBrain
    ---@param unit Unit
    ---@param attachedUnit Unit
    OnUnitAttachedKilled = function(self, unit, attachedUnit)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Starts the loading sequence (transports, carriers)
    --- - Deploys its cargo (transports, carriers)
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitStartTransportLoading = function(self, unit)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Starts the loading sequence (transports, carriers)
    --- - Deploys its cargo (transports, carriers)
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitStopTransportLoading = function(self, unit)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Starts beaming up to a transport
    ---@param self AIBrain
    ---@param unit Unit
    ---@param transport Unit
    ---@param bone Bone
    OnUnitStartTransportBeamUp = function(self, unit, transport, bone)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Stops beaming up to a transport regardless whether it succeeded
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitStoptransportBeamUp = function(self, unit)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Attaches to a transport
    ---@param self AIBrain
    ---@param unit Unit
    ---@param transport Unit
    ---@param bone Bone
    OnUnitAttachedToTransport = function(self, unit, transport, bone)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Deattaches to a transport
    ---@param self AIBrain
    ---@param unit Unit
    ---@param transport Unit
    ---@param bone Bone
    OnUnitDetachedFromTransport = function(self, unit, transport, bone)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Enters the storage of a carrier
    ---@param self AIBrain
    ---@param unit Unit
    ---@param carrier Unit
    OnUnitAddToStorage = function(self, unit, carrier)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Leaves the storage of a carrier
    ---@param self AIBrain
    ---@param unit Unit
    ---@param carrier Unit
    OnUnitRemoveFromStorage = function(self, unit, carrier)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Starts a teleport sequence
    ---@param self AIBrain
    ---@param unit Unit
    ---@param teleporter any
    ---@param location Vector
    ---@param orientation Quaternion
    OnUnitTeleportUnit = function(self, unit, teleporter, location, orientation)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Aborts a teleport sequence
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitFailedTeleport = function(self, unit)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Enables its shield
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitShieldEnabled = function(self, unit)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Disables its shield, regardless of the cause
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitShieldDisabled = function(self, unit)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Finishes the construction of a tactical or strategical missile
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitNukeArmed = function(self, unit)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Starts the launch sequence of a strategic missile
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitNukeLaunched = function(self, unit)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Starts an enhancement
    ---@param self AIBrain
    ---@param unit Unit
    ---@param work any
    OnUnitWorkBegin = function(self, unit, work)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Finishes an enhancement
    ---@param self AIBrain
    ---@param unit Unit
    ---@param work any
    OnUnitWorkEnd = function(self, unit, work)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Aborts an enhancement
    ---@param self AIBrain
    ---@param unit Unit
    ---@param work any
    OnUnitWorkFail = function(self, unit, work)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Launches a missile that impacts with a shield
    ---@param self AIBrain
    ---@param target Vector
    ---@param shield Unit
    ---@param position Vector
    OnUnitMissileImpactShield = function(self, unit, target, shield, position)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Launches a missile that impacts with the terrain (unlike a unit or a shield)
    ---@param self AIBrain
    ---@param unit Unit
    ---@param target Vector
    ---@param position Vector
    OnUnitMissileImpactTerrain = function(self, unit, target, position)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Launches a missile that is intercepted by tactical missile defenses
    ---@param self AIBrain
    ---@param unit Unit
    ---@param target Vector
    ---@param defense Unit
    ---@param position Vector
    OnUnitMissileIntercepted = function(self, unit, target, defense, position)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Starts finishes the sacrifice command
    ---@param self AIBrain
    ---@param unit Unit
    ---@param target Unit
    OnUnitStartSacrifice = function(self, unit, target)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Succesfully finishes the sacrifice command
    ---@param self AIBrain
    ---@param unit Unit
    ---@param target Unit
    OnUnitStopSacrifice = function(self, unit, target)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Starts building/repairing another unit (engineers, factories)
    --- - Starts consuming resources for unit properties (fabricators that produce mass, radars that produce intel)
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitConsumptionActive = function(self, unit)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Stops building/repairing another unit (engineers, factories)
    --- - Stops consuming resources for unit properties (fabricators that produce mass, radars that produce intel)
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitConsumptionInActive = function(self, unit)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Starts producing resources (power generators, extractors, ...)
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitProductionActive = function(self, unit)
        -- do nothing
    end,

    --- Event happens when a unit:
    --- - Stops producing resources (power generators, extractors, ...)
    ---
    --- Note: it may not trigger when a unit is killed.
    ---@param self AIBrain
    ---@param unit Unit
    OnUnitProductionInActive = function(self, unit)
        -- do nothing
    end,

    --#endregion
    ---------------------------------------------------------------------------

    -------------------------------------------------------------------------------
    --#region deprecated

    --- All functions in this region exist because they may still be called from
    --- unmaintained mods. They no longer serve any purpose.

    ---@deprecated
    ---@param self AIBrain
    ReportScore = function(self)
    end,

    ---@deprecated
    ---@param self AIBrain
    ---@param result AIResult
    SetResult = function(self, result)
    end,

    --#endregion
    -------------------------------------------------------------------------------

    -------------------------------------------------------------------------------
    --#region legacy functionality

    --- All functions below solely exist because the code is too tightly coupled.
    --- We can't remove them without drastically changing how the code base works.
    --- We can't do that because it would break mod compatibility

    ---@deprecated
    ---@param self AIBrain
    SetConstantEvaluate = function(self)
    end,

    ---@deprecated
    ---@param self AIBrain
    InitializeSkirmishSystems = function(self)
    end,

    ---@deprecated
    ---@param self AIBrain
    ForceManagerSort = function(self)
    end,

    ---@deprecated
    ---@param self AIBrain
    InitializePlatoonBuildManager = function(self)
    end,

    --#endregion
    -------------------------------------------------------------------------------
}

---#region backwards compatibility

local CalculateBrainScore = import("/lua/sim/score.lua").CalculateBrainScore
local TransferUnitsOwnership = SimUtils.TransferUnitsOwnership
local TransferUnfinishedUnitsAfterDeath = SimUtils.TransferUnfinishedUnitsAfterDeath
local KillArmyOnDelayedRecall = SimUtils.KillArmyOnDelayedRecall
local KillArmyOnACUDeath = SimUtils.KillArmyOnACUDeath
local TransferUnitsToBrain = SimUtils.TransferUnitsToBrain
local TransferUnitsToHighestBrain = SimUtils.TransferUnitsToHighestBrain

--#endregion
