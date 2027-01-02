-- upvalue for performance
local TableFind = table.find

local MathMax = math.max
local MathFloor = math.floor
local MATH_IRound = MATH_IRound

local StringFind = string.find

local BlueprintNameToIntel = {
    Cloak = 'Cloak',
    CloakField = 'CloakField',
    CloakFieldRadius = 'CloakField',
    JammerBlips = 'Jammer',
    OmniRadius = 'Omni',

    RadarRadius = 'Radar',
    RadarStealth = 'RadarStealth',
    RadarStealthField = 'RadarStealthField',
    RadarStealthFieldRadius = 'RadarStealthField',

    Sonar = 'Sonar',
    SonarRadius = 'Sonar',
    SonarStealth = 'SonarStealth',
    SonarStealthFieldRadius = 'SonarStealthField',
}

local BlueprintIntelNameToOgrids = {
    CloakFieldRadius = 4,
    OmniRadius = 4,
    RadarRadius = 4,
    RadarStealthFieldRadius = 4,
    SonarRadius = 4,
    SonarStealthFieldRadius = 4,
    WaterVisionRadius = 4,
    VisionRadius = 2,
}

local LabelToVeterancyUse = {
    ['DeathWeapon'] = true,
    ['DeathImpact'] = true,
}

local TechToVetMultipliers = {
    TECH1 = 2,
    TECH2 = 1.5,
    TECH3 = 1.25,
    SUBCOMMANDER = 2,
    EXPERIMENTAL = 2,
    COMMAND = 2,
}

-- the blueprint loading state has no `import`, so load the shared module into a table instead
local BlueprintUtils = setmetatable({}, { __index = _G })
doscript("/lua/shared/BlueprintUtils.lua", BlueprintUtils)
local GetWeaponDPS = BlueprintUtils.GetWeaponDPS

--- Determines the expected weapon category
---@param weapon WeaponBlueprint
---@return WeaponRangeCategory?
local function DetermineWeaponCategory(weapon)
    --- With thanks to Sean 'Balthazar' Wheeldon

    if weapon.RangeCategory == 'UWRC_AntiAir' or weapon.TargetRestrictOnlyAllow == 'AIR' or
        StringFind(weapon.WeaponCategory or 'nope', 'Anti Air') then
        return 'ANTIAIR'
    end

    if weapon.RangeCategory == 'UWRC_AntiNavy' or StringFind(weapon.WeaponCategory or 'nope', 'Anti Navy') then
        return 'ANTINAVY'
    end

    if weapon.RangeCategory == 'UWRC_DirectFire' or StringFind(weapon.WeaponCategory or 'nope', 'Direct Fire') then
        return 'DIRECTFIRE'
    end

    if weapon.RangeCategory == 'UWRC_IndirectFire' or StringFind(weapon.WeaponCategory or 'nope', 'Artillery') then
        return 'INDIRECTFIRE'
    end

    if weapon.RangeCategory == 'UWRC_Countermeasure' or StringFind(weapon.WeaponCategory or 'nope', 'Defense') then
        return 'COUNTERMEASURE'
    end

    return nil
end

--- Post process a unit
---@param unit UnitBlueprint
---@param projectiles table<string, ProjectileBlueprint> # to count projectile fragments
local function PostProcessUnit(unit, projectiles)
    if table.find(unit.Categories, "SUBCOMMANDER") then
        table.insert(unit.Categories, "SACU_BEHAVIOR")
    end

    -- create hash tables for quick lookup
    unit.CategoriesCount = 0
    unit.CategoriesHash = {}
    if unit.Categories then
        unit.CategoriesCount = table.getn(unit.Categories)
        for k, category in pairs(unit.Categories) do
            unit.CategoriesHash[category] = true
        end
    end

    unit.CategoriesHash[unit.BlueprintId or 'nope'] = true

    -- sanitize guard scan radius

    -- The guard scan radius is used when:
    -- - A unit attack moves, it determines how far the unit remains from its target
    -- - A unit patrols, it determines when the unit decides to engage

    -- All of the decisions below are made based on when a unit attack moves, as that is
    -- the default meta to use in competitive play. This is by all means not perfect,
    -- but it is the best we can do when we need to consider the performance of it all

    local isEngineer = unit.CategoriesHash['ENGINEER']
    local isStructure = unit.CategoriesHash['STRUCTURE']
    local isDummy = unit.CategoriesHash['DUMMYUNIT']
    local isLand = unit.CategoriesHash['LAND']
    local isAir = unit.CategoriesHash['AIR']
    local isNaval = unit.CategoriesHash['NAVAL']
    local isBomber = unit.CategoriesHash['BOMBER']
    local isGunship = unit.CategoriesHash['GROUNDATTACK'] and isAir and (not isBomber)
    local isTransport = unit.CategoriesHash['TRANSPORTATION']
    local isPod = unit.CategoriesHash['POD']

    local isTech1 = unit.CategoriesHash['TECH1']
    local isTech2 = unit.CategoriesHash['TECH2']
    local isTech3 = unit.CategoriesHash['TECH3']
    local isExperimental = unit.CategoriesHash['EXPERIMENTAL']
    local isACU = unit.CategoriesHash['COMMAND']
    local isSACU = unit.CategoriesHash['SUBCOMMANDER']

    -- do not touch guard scan radius values of engineer-like units, as it is the reason we have
    -- the factory-reclaim-bug that we're keen in keeping that at this point
    if not isEngineer then
        -- guarantee that the table exists
        unit.AI = unit.AI or {}

        -- if it is set then we use that - allows us to make adjustments as we see fit
        if unit.AI.GuardScanRadius == nil then
            -- structures don't need this value set
            if isStructure or isDummy then
                unit.AI.GuardScanRadius = 0
            elseif isEngineer then -- engineers need their factory reclaim bug
                unit.AI.GuardScanRadius = 26 -- allows for factory reclaim bug
            else -- mobile units do need this value set
                -- check if we have a primary weapon that is actually a weapon
                local primaryWeapon = unit.Weapon[1]
                if primaryWeapon and not (
                    primaryWeapon.DummyWeapon or
                        primaryWeapon.WeaponCategory == 'Death' or
                        primaryWeapon.Label == 'DeathImpact' or
                        primaryWeapon.DisplayName == 'Air Crash'
                    ) then
                    local isAntiAir = primaryWeapon.RangeCategory == 'UWRC_AntiAir'
                    local maxRadius = primaryWeapon.MaxRadius or 0

                    -- land to air units shouldn't get triggered too fast
                    if isLand and isAntiAir then
                        unit.AI.GuardScanRadius = 0.80 * maxRadius
                    else -- all other units will have the default value of 10% on top of their maximum attack radius
                        unit.AI.GuardScanRadius = 1.10 * maxRadius
                    end
                else -- units with no weaponry don't need this value set
                    unit.AI.GuardScanRadius = 0
                end

                -- Cap it, since some units would have extreme values due to their large attack radii
                if isTech1 and not isNaval and unit.AI.GuardScanRadius > 40 then
                    unit.AI.GuardScanRadius = 40

                elseif (isTech1 and isNaval or isTech2 and not isNaval) and unit.AI.GuardScanRadius > 80 then
                    unit.AI.GuardScanRadius = 80

                elseif (isTech2 and isNaval or isTech3 and not isNaval) and unit.AI.GuardScanRadius > 120 then
                    unit.AI.GuardScanRadius = 120

                elseif (isTech3 and isNaval or isExperimental) and unit.AI.GuardScanRadius > 160 then
                    unit.AI.GuardScanRadius = 160
                end

                -- Sanitize it
                unit.AI.GuardScanRadius = math.floor(unit.AI.GuardScanRadius)
            end
        end
    end

    -- Build range overlay
    -- only for engineers, excluding insignificant units such as Cybran build drones or air staging that has its own radius set
    if (isEngineer or unit.BlueprintId == 'xrl0403') and not (unit.CategoriesHash['INSIGNIFICANTUNIT'] or unit.CategoriesHash['AIRSTAGINGPLATFORM']) then
        -- guarantee that the table exists
        if not unit.AI then unit.AI = {} end

        -- Engine adds builder footprint max size and target skirt max size when allowing building
        -- so add the builder footprint and a minimal 1 skirt size to the overlay radius.
        local footprintSize
        local footprint = unit.Footprint
        if footprint and footprint.SizeX and footprint.SizeZ then
            footprintSize = MathMax(MathFloor(footprint.SizeX), MathFloor(footprint.SizeZ))
        else
            footprintSize = MATH_IRound(MathMax(unit.SizeX or 0, unit.SizeZ or 0))
            -- Cap at 6 because that is the largest amphibious unit footprint (see footprints.lua)
            if footprintSize > 6 then footprintSize = 6 end
        end
        local overlayRadius = (unit.Economy.MaxBuildDistance or 5) + footprintSize + 1

        -- Display auto-assist range for engineer stations instead of max build distance if it is smaller and exists
        if unit.CategoriesHash['ENGINEERSTATION'] then
            local guardScanRadius = unit.AI.GuardScanRadius
            if guardScanRadius and guardScanRadius < overlayRadius then
                overlayRadius = guardScanRadius
            end
        end

        unit.AI.StagingPlatformScanRadius = overlayRadius
        table.insert(unit.Categories, 'OVERLAYMISC')
        unit.CategoriesHash.OVERLAYMISC = true
    end

    -- sanitize air unit footprints

    -- value used by formations to determine the distance between other air units. Note
    -- that the value must be of type unsigned integer!
    if isAir and not (
        isExperimental or
            isStructure or
            isPod or
            (isTransport and not isGunship)-- uef tech 2 gunship is also a transport :)
        ) then
        unit.Footprint = unit.Footprint or {}

        -- determine footprint size based on type
        if isBomber then
            unit.Footprint.SizeX = 4
            unit.Footprint.SizeZ = 4
        elseif isGunship then
            unit.Footprint.SizeX = 3
            unit.Footprint.SizeZ = 3
        else
            unit.Footprint.SizeX = 2
            unit.Footprint.SizeZ = 2
        end

        -- limit their footprint size based on tech
        if isTech1 then
            unit.Footprint.SizeX = math.min(unit.Footprint.SizeX, 2)
            unit.Footprint.SizeZ = math.min(unit.Footprint.SizeZ, 2)
        elseif isTech2 then
            unit.Footprint.SizeX = math.min(unit.Footprint.SizeX, 3)
            unit.Footprint.SizeZ = math.min(unit.Footprint.SizeZ, 3)
        elseif isTech3 then
            unit.Footprint.SizeX = math.min(unit.Footprint.SizeX, 4)
            unit.Footprint.SizeZ = math.min(unit.Footprint.SizeZ, 4)
        end
    end

    -- Allow naval factories to correct their roll off points, as they are critical for ships not being stuck
    if unit.CategoriesHash['FACTORY'] and unit.CategoriesHash['NAVAL'] then
        unit.Physics.CorrectNavalRollOffPoints = true
    end

    -- Check size of collision boxes
    if not isDummy then
        -- find maximum speed
        local speed = unit.Physics.MaxSpeed
        if unit.Air and unit.Air.MaxAirspeed then
            speed = unit.Air.MaxAirspeed
        end

        -- determine if collision box is fine
        if speed then
            if unit.SizeSphere then
                if unit.SizeSphere < 0.1 * speed then
                    WARN(string.format("Overriding the size of the collision sphere of unit ( %s ), it should be atleast 10 percent ( %s ) of the maximum speed ( %s ) to guarantee proper functioning beam weapons"
                        , tostring(unit.BlueprintId), tostring(0.1 * speed), tostring(speed)))
                    unit.SizeSphere = 0.1 * speed
                end
            else
                if unit.SizeX < 0.1 * speed then
                    WARN(string.format("Overriding the x axis of collision box of unit ( %s ), it should be atleast 10 percent ( %s ) of the maximum speed ( %s ) to guarantee proper functioning beam weapons"
                        , tostring(unit.BlueprintId), tostring(0.1 * speed), tostring(speed)))
                    unit.SizeX = 0.1 * speed
                end

                if unit.SizeZ < 0.1 * speed then
                    WARN(string.format("Overriding the z axis of collision box of unit ( %s ), it should be atleast 10 percent ( %s ) of the maximum speed ( %s ) to guarantee proper functioning beam weapons"
                        , tostring(unit.BlueprintId), tostring(0.1 * speed), tostring(speed)))
                    unit.SizeZ = 0.1 * speed
                end

                if unit.SizeY < 0.5 then
                    WARN(string.format("Overriding the y axis of collision box of unit ( %s ), it should be atleast 0.5 to guarantee proper functioning gunships"
                        , tostring(unit.BlueprintId)))
                    unit.SizeY = 0.5
                end
            end
        end
    end

    -- Fix being able to check for command caps
    local unitGeneral = unit.General
    if unitGeneral then
        local commandCaps = unitGeneral.CommandCaps
        if commandCaps then
            unitGeneral.CommandCapsHash = table.copy(commandCaps)
        else
            unitGeneral.CommandCapsHash = {}
        end
    else
        unit.General = { CommandCapsHash = {} }
    end

    -- Pre-compute various elements
    unit.SizeVolume = (unit.SizeX or 1) * (unit.SizeY or 1) * (unit.SizeZ or 1)
    unit.SizeDamageEffects = 1
    unit.SizeDamageEffectsScale = 1
    if unit.SizeVolume > 10 then
        unit.SizeDamageEffects = 2
        unit.SizeDamageEffectsScale = 1.5
        if unit.SizeVolume > 20 then
            unit.SizeDamageEffects = 3
            unit.SizeDamageEffectsScale = 2.0
        end
    end

    unit.Footprint = unit.Footprint or {}
    unit.Footprint.SizeMax = math.max(unit.Footprint.SizeX or 1, unit.Footprint.SizeZ or 1)

    -- Pre-compute intel state

    -- gather data
    local economyBlueprint = unit.Economy
    local intelBlueprint = unit.Intel
    local enhancementBlueprints = unit.Enhancements
    if intelBlueprint or enhancementBlueprints then

        ---@type UnitIntelStatus
        local status = {}

        -- all of the unit's intel is free due to a bp flag or 0 maintenance cost
        local allIntelIsFree = false
        if intelBlueprint.FreeIntel
            or (
            not enhancementBlueprints
                and (
                not economyBlueprint
                    or not economyBlueprint.MaintenanceConsumptionPerSecondEnergy
                    or economyBlueprint.MaintenanceConsumptionPerSecondEnergy == 0
                )
            )
        then
            allIntelIsFree = true
            status.AllIntelMaintenanceFree = {}
        end

        -- special case: unit has specific intel types that are considered free
        local activeIntel = intelBlueprint.ActiveIntel
        if activeIntel then
            status.AllIntelMaintenanceFree = {}
            for intel, _ in pairs(activeIntel) do
                status.AllIntelMaintenanceFree[intel] = true
            end
        end

        -- usual case: find all remaining intel
        status.AllIntel = {}
        if intelBlueprint then
            for name, value in pairs(intelBlueprint) do

                -- may contain tables, such as `JamRadius`
                if type(value) ~= 'table' then
                    if value == true or value > 0 then
                        local intel = BlueprintNameToIntel[name]
                        if intel and not activeIntel[intel] then
                            if allIntelIsFree then
                                status.AllIntelMaintenanceFree[intel] = true
                            else
                                status.AllIntel[intel] = true
                            end
                        end
                    end
                end
            end
        end

        -- check if we have any intel
        if not (table.empty(status.AllIntel) and table.empty(status.AllIntelMaintenanceFree)) then
            -- cache it
            status.AllIntelDisabledByEvent = {}
            status.AllIntelRecharging = {}
            unit.Intel = unit.Intel or {}
            unit.Intel.State = status
        end
    end

    -- Pre-compute use of veterancy

    if (not unit.Weapon[1]) or unit.General.ExcludeFromVeterancy then
        unit.VetEnabled = false
    else
        for index, wep in pairs(unit.Weapon) do
            if not LabelToVeterancyUse[wep.Label] then
                unit.VetEnabled = true
            end
        end
    end

    unit.VetThresholds = {
        0, 0, 0, 0, 0
    }

    if unit.VeteranMass then
        unit.VetThresholds[1] = unit.VeteranMass[1]
        unit.VetThresholds[2] = unit.VeteranMass[2] + unit.VetThresholds[1]
        unit.VetThresholds[3] = unit.VeteranMass[3] + unit.VetThresholds[2]
        unit.VetThresholds[4] = unit.VeteranMass[4] + unit.VetThresholds[3]
        unit.VetThresholds[5] = unit.VeteranMass[5] + unit.VetThresholds[4]
    else
        local multiplier = unit.VeteranMassMult or TechToVetMultipliers[unit.TechCategory] or 2
        unit.VetThresholds[1] = 1 * multiplier * (unit.Economy.BuildCostMass or 1)
        unit.VetThresholds[2] = 2 * multiplier * (unit.Economy.BuildCostMass or 1)
        unit.VetThresholds[3] = 3 * multiplier * (unit.Economy.BuildCostMass or 1)
        unit.VetThresholds[4] = 4 * multiplier * (unit.Economy.BuildCostMass or 1)
        unit.VetThresholds[5] = 5 * multiplier * (unit.Economy.BuildCostMass or 1)
    end

    -- Pre-compute weak secondary weapons and weapon overlays

    local weapons = unit.Weapon
    if weapons then

        -- determine total dps per category
        local damagePerRangeCategory = {
            DIRECTFIRE = 0,
            INDIRECTFIRE = 0,
            ANTIAIR = 0,
            ANTINAVY = 0,
            COUNTERMEASURE = 0,
        }

        for k, weapon in pairs(weapons) do
            local dps = GetWeaponDPS(weapon, projectiles, unit)
            local category = DetermineWeaponCategory(weapon)
            if category then
                damagePerRangeCategory[category] = damagePerRangeCategory[category] + dps
            else
                if weapon.WeaponCategory ~= 'Death' then
                    -- WARN("Invalid weapon on " .. unit.BlueprintId)
                end
            end
        end

        local array = {
            {
                RangeCategory = "DIRECTFIRE",
                Damage = damagePerRangeCategory["DIRECTFIRE"]
            },
            {
                RangeCategory = "INDIRECTFIRE",
                Damage = damagePerRangeCategory["INDIRECTFIRE"]
            },
            {
                RangeCategory = "ANTIAIR",
                Damage = damagePerRangeCategory["ANTIAIR"]
            },
            {
                RangeCategory = "ANTINAVY",
                Damage = damagePerRangeCategory["ANTINAVY"]
            },
            {
                RangeCategory = "COUNTERMEASURE",
                Damage = damagePerRangeCategory["COUNTERMEASURE"]
            }
        }

        table.sort(array, function(e1, e2) return e1.Damage > e2.Damage end)
        local factor = array[1].Damage

        if not unit.Categories then
            unit.Categories = {}
        end

        for category, damage in pairs(damagePerRangeCategory) do
            if damage > 0 then
                local cat = "OVERLAY" .. category
                if not unit.CategoriesHash[cat] then
                    table.insert(unit.Categories, cat)
                    unit.CategoriesHash[cat] = true
                    unit.CategoriesCount = unit.CategoriesCount + 1
                end

                local cat = "WEAK" .. category
                if not (
                    category == 'COUNTERMEASURE' or
                        unit.CategoriesHash['COMMAND'] or
                        unit.CategoriesHash['STRATEGIC'] or
                        unit.CategoriesHash[cat]
                    ) and damage < 0.2 * factor
                then
                    table.insert(unit.Categories, cat)
                    unit.CategoriesHash[cat] = true
                    unit.CategoriesCount = unit.CategoriesCount + 1
                end
            end
        end
    end

    -- add the defense overlay to shields
    if unit.Defense.Shield and unit.Defense.Shield.ShieldSize > 0 then
        local cat = "OVERLAYDEFENSE"
        if not unit.CategoriesHash[cat] then
            table.insert(unit.Categories, cat)
            unit.CategoriesHash[cat] = true
            unit.CategoriesCount = unit.CategoriesCount + 1
        end
    end

    -- Populate help text field when applicable
    if not (unit.Interface and unit.Interface.HelpText) then
        unit.Interface = unit.Interface or {}
        unit.Interface.HelpText = unit.Description or "" --[[@as string]]
    end

    -- Define a specific TransportSpeedReduction for all units.
    -- Experimentals and structures have a TransportSpeedReduction of 1 due to transports gaining 1 speed
    -- and some survival maps loading experimentals or structures into transports.
    -- Naval units also gain a TransportSpeedReduction of 1 to ensure mod compatibility.
    -- UnitDatabaseData: {"transportSpeedReduction": {"LAND+TECH1": 0.15, "LAND+TECH2": 0.3, "SUBCOMMANDER": 1, "LAND+TECH3": 0.6, "LAND+EXPERIMENTAL": 1, "COMMAND": 1, "NAVAL": 1, "STRUCTURE": 1}, "transportSpeedReductionCap": 0.7}
    if unit.Physics and not unit.Physics.TransportSpeedReduction then
        if isLand and isTech1 then
            unit.Physics.TransportSpeedReduction = 0.15
        elseif isLand and isTech2 then
            unit.Physics.TransportSpeedReduction = 0.3
        elseif isSACU then
            unit.Physics.TransportSpeedReduction = 1
        elseif isLand and isTech3 then
            unit.Physics.TransportSpeedReduction = 0.6
        elseif isLand and isExperimental then
            unit.Physics.TransportSpeedReduction = 1
        elseif isACU then
            unit.Physics.TransportSpeedReduction = 1
        elseif isNaval or isStructure then
            unit.Physics.TransportSpeedReduction = 1
        end
    end

    ---------------------------------------------------------------------------
    --#region (Re) apply the ability to land on water

    -- there was a bug with Rover drones (from the kennel) when they interact
    -- with naval factories. They would first move towards a 'free build
    -- location' when assisting a naval factory. As they can't land on water,
    -- that build location could be far away at the shore.

    -- this doesn't fix the problem itself, but it does alleviate it. At least
    -- the drones do not need to go to the shore anymore, they now look for
    -- a 'free build location' near the naval factory on water

    if isAir and (isTransport or isGunship or isPod) and (not isExperimental) then
        table.insert(unit.Categories, "CANLANDONWATER")
        unit.CategoriesHash["CANLANDONWATER"] = true
    end

    --#endregion

    -- Override the default 1 build rate given to units
    -- so that rollover unit view can work with Mantis.
    if unit.Economy and not unit.Economy.BuildRate then
        unit.Economy.BuildRate = 0
    end

    -- Verify existence of death animations as units will get stuck in the default `DeathThread` otherwise
    local deathAnimationTables = unit.Display.AnimationDeath
    if deathAnimationTables then
        for i, animationTable in deathAnimationTables do
            local animationPath = animationTable.Animation
            if animationPath and not DiskGetFileInfo(animationPath) then
                WARN(string.format('Unit "%s": Could not find death animation at path: "%s" \nRemoving the animation so that the unit does not get stuck dying!', tostring(unit.BlueprintId), tostring(animationPath)))

                unit.Display.AnimationDeath[i] = nil
            end
        end
        if table.empty(deathAnimationTables) then
            unit.Display.AnimationDeath = nil
        end
    end

    --#region Adjust shield assist effectiveness
    -- Engine only implements assist for SHIELD category units
    if unit.CategoriesHash["SHIELD"] then
        local shieldBp = unit.Defense.Shield
        ---@cast shieldBp -nil
        local regenPerBuildRate = shieldBp.RegenPerBuildRate
        local regenRate = shieldBp.ShieldRegenRate
        if not regenPerBuildRate then
            local enhancements = unit.Enhancements
            if enhancements then
                for _, enh in enhancements do
                    local enhRegen = enh.RegenPerBuildRate
                    if enhRegen then
                        regenPerBuildRate = enhRegen
                        break
                    end
                end
            end
        end
        if regenPerBuildRate then
            -- RegenAssistMult is used by the engine to determine how much buildpower is needed to
            -- provide 1x the shield's regen rate as HP restored.
            -- Exception: RegenRate is read from the Shield's lua table during run time, so
            -- the actual HP restored/second may vary from blueprint spec.

            -- HP Restored/second = RegenRate * Buildpower / RegenAssistMult
            --   We want to be able to assign it simply using HP Restored/s per buildpower.
            -- HPR = RR * BP / RAM
            -- HPR * RAM = RR * BP
            -- RAM = RR * BP / HPR
            -- RAM = RR * 1 / (HPR/BP)
            -- RAM = RR / (HPR/BP)

            shieldBp.RegenAssistMult = regenRate / regenPerBuildRate
        end

    end
    --#endregion

    if isAir then
        local airBp = unit.Air
        if airBp then
            if airBp.EnableVisionWhileFalling == nil
                and unit.CategoriesHash["SCOUT"]
            then
                airBp.EnableVisionWhileFalling = true
            end

            local min, maxRise = airBp.RandomElevationMin, airBp.RandomElevationMaxRise
            if (not min) ~= (not maxRise) then
                WARN(string.format("Unit ( %s ) defines only one of Air.RandomElevationMin and Air.RandomElevationMaxRise, its elevation is not randomized"
                    , tostring(unit.BlueprintId)))
            elseif not min then
                local elevation = unit.Physics.Elevation
                if elevation then
                    local mult = airBp.RandomElevationDeltaMaxRelative
                    local diff = airBp.RandomElevationDeltaMaxAbsolute
                    if not (mult or diff) then
                        if isTransport and not unit.CategoriesHash['GROUNDATTACK'] then
                            diff = 0
                        else
                            mult = 0.05
                            diff = 2.5
                        end
                    end

                    local delta
                    if mult then
                        delta = math.abs(elevation) * mult
                    end
                    if diff and (not delta or diff < delta) then
                        delta = diff
                    end

                    if delta > 0 then
                        airBp.RandomElevationMin = elevation - delta
                        airBp.RandomElevationMaxRise = delta * 2
                    else
                        ---@diagnostic disable: assign-type-mismatch
                        airBp.RandomElevationMin = false
                        airBp.RandomElevationMaxRise = false
                        ---@diagnostic enable: assign-type-mismatch
                    end
                    airBp.RandomElevationDeltaMaxRelative = nil
                    airBp.RandomElevationDeltaMaxAbsolute = nil
                end
            end
        end
    end
end

--- Feature: re-apply the ability to land on water
---
--- There was a bug with Rover drones (from the kennel) when they interact
--- with naval factories. They would first move towards a 'free build
--- location' when assisting a naval factory. As they can't land on water,
--- that build location could be far away at the shore.
---
--- This doesn't fix the problem itself, but it does alleviate it. At least
--- the drones do not need to go to the shore anymore, they now look for
--- a 'free build location' near the naval factory on water
--- See also:
--- 
--- - https://github.com/FAForever/fa/pull/5372
--- - https://github.com/FAForever/FA-Binary-Patches/pull/20
---@param unit UnitBlueprint
local function ProcessCanLandOnWater(unit)
    local isAir = table.find(unit.Categories, "AIR")
    local isTransport = table.find(unit.Categories, "TRANSPORT")
    local isGunship = table.find(unit.Categories, "GUNSHIP")
    local isPod = table.find(unit.Categories, "POD")
    local isExperimental = table.find(unit.Categories, "EXPERIMENTAL")
    local hasCanLandOnWater = table.find(unit.Categories, "CANLANDONWATER")

    if (isAir and (isTransport or isGunship or isPod) and (not isExperimental)) and not hasCanLandOnWater then
        table.insert(unit.Categories, "CANLANDONWATER")
    end
end

---@param allBlueprints BlueprintsTable
---@param unit UnitBlueprint
function PostProcessUnitWithExternalFactory(allBlueprints, unit)
    -- create a new unit that represents the external factory
    ---@type UnitBlueprint
    local efBlueprint = table.deepcopy(allBlueprints.Unit["zxa0002"])

    -- not available when reloading using program argument 'EnableDiskWatch'
    if efBlueprint then
        local efBlueprintId = string.lower(unit.BlueprintId .. "ef")
        allBlueprints.Unit[efBlueprintId] = efBlueprint

        -- replace properties of external factory
        efBlueprint.Economy = { BuildRate = unit.Economy.BuildRate, BuildableCategory = unit.Economy.BuildableCategory }
        efBlueprint.General.Icon = unit.General.Icon
        efBlueprint.General.FactionName = unit.General.FactionName
        efBlueprint.General.UnitName = unit.General.UnitName
        efBlueprint.FactionCategory = unit.FactionCategory
        efBlueprint.LayerCategory = unit.LayerCategory
        efBlueprint.BlueprintId = efBlueprintId
        efBlueprint.BaseBlueprintId = unit.BlueprintId
        efBlueprint.ScriptClass = 'ExternalFactoryUnit'
        efBlueprint.ScriptModule = '/lua/defaultunits.lua'
        efBlueprint.CategoriesHash[unit.FactionCategory] = true
        efBlueprint.CategoriesHash[unit.LayerCategory] = true
        efBlueprint.Categories = table.unhash(efBlueprint.CategoriesHash)
        efBlueprint.SelectionSizeX = unit.ExternalFactory.SelectionSizeX or (0.95 * unit.SelectionSizeX)
        efBlueprint.SelectionSizeZ = unit.ExternalFactory.SelectionSizeZ or (0.25 * unit.SelectionSizeZ)
        efBlueprint.SelectionCenterOffsetX = unit.ExternalFactory.SelectionCenterOffsetX or 0
        efBlueprint.SelectionCenterOffsetY = unit.ExternalFactory.SelectionCenterOffsetY or 0
        efBlueprint.SelectionCenterOffsetZ = unit.ExternalFactory.SelectionCenterOffsetZ or (0.35 * unit.SelectionSizeZ)
        efBlueprint.SelectionMeshScaleX = unit.ExternalFactory.SelectionMeshScaleX or 1
        efBlueprint.SelectionMeshScaleY = unit.ExternalFactory.SelectionMeshScaleY or 3
        efBlueprint.SelectionMeshScaleZ = unit.ExternalFactory.SelectionMeshScaleZ or 1
        efBlueprint.Display.UniformScale = unit.ExternalFactory.UniformScale or 1.6
        efBlueprint.Audio = { UISelection = unit.ExternalFactory.UISelection or unit.Audio.UISelection }

        -- add our select button override
        if not efBlueprint.General.OrderOverrides then
            efBlueprint.General.OrderOverrides = {}
        end
        efBlueprint.General.OrderOverrides.ExFac = {
            bitmapId = 'exfacunit',
            helpText = 'external_factory_unit',
        }

        -- add order overrides to carriers
        if unit.CategoriesHash['CARRIER'] then

            -- override our transport function to display what we want
            -- and exhibit new behavior
            if not unit.General.OrderOverrides then
                unit.General.OrderOverrides = {}
            end

            unit.General.OrderOverrides.RULEUCC_Transport = {
                bitmapId = 'deploy',
                helpText = 'auto_deploy',
                behavior = 'AutoDeployBehavior',
                initialStateFunc = 'AutoDeployInit',
                statToggle = 'AutoDeploy',
            }

            -- add the toggle so it can be flipped to begin with
            -- but add an order override to remove it from our orders table
            if not unit.General.StatToggles then
                unit.General.StatToggles = {}
            end
            unit.General.StatToggles.AutoDeploy = true
        end

        -- remove properties of the seed unit
        unit.Categories = table.unhash(unit.CategoriesHash)
    end
end

---@param unit UnitBlueprint
function VerifyIntelValues(unit)

    ---------------------------------------------------------------------------
    --#region Sanity check for intel values

    -- Intel is visualised as a circle but it works in squares/blocks. You can
    -- view the intel that a unit produces via a console command 'dbg Radar'.
    --
    -- It appears the engine divides the radius by the grid size and floors the
    -- result. Therefore not all intel values and/or changes are actually
    -- meaningful. With this code we check all intel values and point out those
    -- that are not accurate.

    if unit.Intel then
        for nameIntel, radius in pairs(unit.Intel) do
            local ogrids = BlueprintIntelNameToOgrids[nameIntel]
            if ogrids then
                local radiusOnGrid = math.floor(radius / ogrids) * ogrids
                if radiusOnGrid ~= radius then
                    WARN(
                        string.format(
                            "Intel radius of %s (= %d) for %s does not match intel grid (%d ogrids), should be either %d or %d"
                            ,
                            tostring(unit.BlueprintId), radius, nameIntel, ogrids, radiusOnGrid, radiusOnGrid + ogrids
                        )
                    )
                end
            end
        end
    end
end

--- Warns and deletes invalid configurations for the blinking lights feature.
---@param unit UnitBlueprint
function VerifyBlinkingLights(unit)

    local unitDisplay = unit.Display
    local blinkingLights = unitDisplay.BlinkingLights
    local blinkingLightsFx = unitDisplay.BlinkingLightsFx

    if blinkingLights and not blinkingLightsFx then
        WARN("Unit " .. unit.BlueprintId .. " has a field 'BlinkingLights' but no 'BlinkingLightsFx'")
        unitDisplay.BlinkingLights = nil
        unitDisplay.BlinkingLightsFx = nil
        return
    end

    if not blinkingLights and blinkingLightsFx then
        WARN("Unit " .. unit.BlueprintId .. " has 'BlinkingLightsFx' but no 'BlinkingLights'")
        unitDisplay.BlinkingLights = nil
        unitDisplay.BlinkingLightsFx = nil
        return
    end

    if blinkingLights and blinkingLightsFx then
        if not (blinkingLightsFx.Green) then
            WARN("Unit " .. unit.BlueprintId .. " has 'BlinkingLightsFx' but no 'BlinkingLightsFx.Green'")
            unitDisplay.BlinkingLights = nil
            unitDisplay.BlinkingLightsFx = nil
            return
        end

        if not (blinkingLightsFx.Red) then
            WARN("Unit " .. unit.BlueprintId .. " has 'BlinkingLightsFx' but no 'BlinkingLightsFx.Red'")
            unitDisplay.BlinkingLights = nil
            unitDisplay.BlinkingLightsFx = nil
            return
        end

        for _, blinkingLight in ipairs(blinkingLights) do
            if not (blinkingLight.BLBone) then
                WARN("Unit " .. unit.BlueprintId .. " has 'BlinkingLights' but no 'BlinkingLights.BLBone'")
                unitDisplay.BlinkingLights = nil
                unitDisplay.BlinkingLightsFx = nil
                return
            end

            -- default values
            blinkingLight.BLOffsetY = blinkingLight.BLOffsetY or 0
            blinkingLight.BlOffsetX = blinkingLight.BlOffsetX or 0
            blinkingLight.BLOffsetZ = blinkingLight.BLOffsetZ or 0
            blinkingLight.BLScale = blinkingLight.BLScale or 1
        end
    end
end

--- Picks a value by tech level
---@param hash table<string, boolean>
---@param tech3 number
---@param tech2 number
---@param other number
---@return number
local function ByTech(hash, tech3, tech2, other)
    if hash.TECH3 then
        return tech3
    elseif hash.TECH2 then
        return tech2
    end
    return other
end

--- Returns the strategic icon sort priority of a unit that has none, from the bands that the base
--- game's units use
---@param unit UnitBlueprint
---@return number
function GetDefaultStrategicIconSortPriority(unit)
    local hash = unit.CategoriesHash
    if hash.COMMAND then
        return 0
    elseif hash.SUBCOMMANDER then
        return 1
    end

    if hash.STRUCTURE then
        if hash.EXPERIMENTAL then
            return 175
        elseif hash.WALL then
            return 207
        elseif hash.MASSEXTRACTION or ((hash.RADAR or hash.OMNI) and not hash.SONAR) then
            return 64
        elseif hash.AIRSTAGINGPLATFORM or hash.GATE then
            return 175
        elseif hash.FACTORY then
            return ByTech(hash, 210, 215, 220)
        elseif hash.ARTILLERY or hash.STRATEGIC then
            return ByTech(hash, 175, 180, 180)
        elseif hash.SHIELD or hash.DEFENSE then
            return ByTech(hash, 195, 200, 205)
        elseif hash.ENGINEER then
            return 225
        elseif hash.INTELLIGENCE or hash.COUNTERINTELLIGENCE then
            return ByTech(hash, 230, 230, 235)
        elseif hash.ECONOMIC then
            return ByTech(hash, 240, 245, 250)
        end
        return 207
    end

    if hash.AIR then
        if hash.EXPERIMENTAL then
            return 55
        elseif hash.TRANSPORTATION then
            return 65
        end
        return ByTech(hash, 55, 65, 75)
    elseif hash.EXPERIMENTAL then
        return 45
    elseif hash.ENGINEER then
        return ByTech(hash, 85, 95, 105)
    elseif hash.NAVAL then
        return ByTech(hash, 145, 155, 165)
    end
    return ByTech(hash, 115, 125, 135)
end

--- Feature: default and sanitized strategic icon sort priority
---@param unit UnitBlueprint
function ProcessStrategicIconSortPriority(unit)
    -- The engine stores the value in one byte. Outside 0-255 it wraps around, a fraction fails to
    -- parse, and a missing value becomes 0, which draws over all other icons
    local priority = unit.StrategicIconSortPriority
    if type(priority) ~= 'number' then
        if priority then
            WARN(string.format("StrategicIconSortPriority of %s (= %s) must be a number, using the default", tostring(unit.BlueprintId), tostring(priority)))
        end
        unit.StrategicIconSortPriority = GetDefaultStrategicIconSortPriority(unit)
        return
    end

    local sanitized = math.max(0, math.min(255, math.floor(priority + 0.5)))
    if sanitized ~= priority then
        WARN(string.format("StrategicIconSortPriority of %s (= %s) must be an integer from 0 to 255, using %d", tostring(unit.BlueprintId), tostring(priority), sanitized))
        unit.StrategicIconSortPriority = sanitized
    end
end

--- Feature: Unit weight based on the maximum health of a unit
---
--- Affects the behavior of units when they bump into each other. Units 
--- with more weight push units with less weight. As a result units with
--- more health will receive less to no pushback from units with less health.
---@param unit UnitBlueprint
local function ProcessUnitDensity(unit)
    local averageDensity = 10
    if unit.Defense and unit.Defense.MaxHealth then
        averageDensity = unit.Defense.MaxHealth

        if unit.Physics and unit.Physics.MotionType == "RULEUMT_Hover" then
            averageDensity = 0.50 * averageDensity
        end
    end

    if averageDensity ~= unit.AverageDensity then
        WARN(string.format("Overwriting the average density of %s from %s to %s", tostring(unit.BlueprintId), unit.AverageDensity, averageDensity))
    end

    unit.AverageDensity = averageDensity
end

--- Post-processes all units
---@param allBlueprints BlueprintsTable
---@param units UnitBlueprint[]
---@param projectiles? table<string, ProjectileBlueprint> # to count projectile fragments, defaults to `allBlueprints.Projectile`
function PostProcessUnits(allBlueprints, units, projectiles)
    projectiles = projectiles or allBlueprints.Projectile
    for _, unit in pairs(units) do
        PostProcessUnit(unit, projectiles)
    end

    for _, unit in pairs(units) do
        ProcessCanLandOnWater(unit)
        VerifyIntelValues(unit)
        VerifyBlinkingLights(unit)
        ProcessStrategicIconSortPriority(unit)
    end

    for _, unit in pairs(units) do
        if unit.CategoriesHash['EXTERNALFACTORY'] then
            PostProcessUnitWithExternalFactory(allBlueprints, unit)
        end
    end
end

--- Batch process all units
---@param blueprints BlueprintsTable
function BatchProcessUnits(blueprints)
    LOG("Batch processing units")
    if blueprints.Unit then
        for _, unit in pairs(blueprints.Unit) do
            ProcessCanLandOnWater(unit)
            ProcessUnitDensity(unit)
        end
    end
end
