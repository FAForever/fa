--******************************************************************************************************
--** Copyright (c) 2026 FAForever
--**
--** Permission is hereby granted, free of charge, to any person obtaining a copy
--** of this software and associated documentation files (the "Software"), to deal
--** in the Software without restriction, including without limitation the rights
--** to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
--** copies of the Software, and to permit persons to whom the Software is
--** furnished to do so, subject to the following conditions:
--**
--** The above copyright notice and this permission notice shall be included in all
--** copies or substantial portions of the Software.
--**
--** THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
--** IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
--** FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
--** AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
--** LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
--** OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
--** SOFTWARE.
--******************************************************************************************************

-- Calculations on blueprint values that are shared between the sim, the UI and blueprint loading.
--
-- All functions in this file (inside /lua/shared) should be:
-- - pure: they only use the arguments provided and do not touch any global state.
-- - sim / ui proof: they work in the sim state, the UI state (including the lobby) and the
--   blueprint loading state.
--
-- The blueprint loading state (`/lua/RuleInit.lua`) has no `import`. Files that run there
-- load this module with `doscript` into a table instead, see `/lua/system/blueprints-units.lua`

-- upvalue for performance
local MATH_IRound = MATH_IRound

local MathAbs = math.abs
local MathAsin = math.asin
local MathCeil = math.ceil
local MathCos = math.cos
local MathDeg = math.deg
local MathFloor = math.floor
local MathMax = math.max
local MathMin = math.min
local MathPi = math.pi
local MathRad = math.rad
local MathSin = math.sin
local MathSqrt = math.sqrt

local StringLower = string.lower

local TableGetsize = table.getsize

---------------------------------------------------------------------------------------------------
--#region Projectiles

--- Looks up a projectile blueprint by id. Ids are tried as written first, then in lowercase.
---@param blueprints table<string, ProjectileBlueprint>
---@param id? string
---@return ProjectileBlueprint?
local function FindProjectileBlueprint(blueprints, id)
    if not id then
        return nil
    end
    return blueprints[id] or blueprints[StringLower(id)]
end

--- Projectile ids whose fragment loop has been reported, so that it's reported once
---@type table<string, boolean>
local WarnedFragmentLoops = {}

--- Gets how many projectiles a single projectile turns into once all of its fragments
--- have split, following the `Physics.FragmentId` chain.
---@param projectileId? string
---@param blueprints? table<string, ProjectileBlueprint> # defaults to `__blueprints`; the lobby passes its own cache
---@return number
function GetProjectileFragmentMultiplier(projectileId, blueprints)
    blueprints = blueprints or __blueprints

    local multiplier = 1
    local projectileBp = FindProjectileBlueprint(blueprints, projectileId)
    -- a projectile that fragments into itself, directly or through others, would never end the chain
    local seen = {}
    while projectileBp and projectileBp.Physics and not seen[projectileBp] do
        seen[projectileBp] = true
        local physics = projectileBp.Physics
        multiplier = multiplier * (physics.Fragments or 1)
        projectileBp = FindProjectileBlueprint(blueprints, physics.FragmentId)
    end
    if projectileBp and seen[projectileBp] and not WarnedFragmentLoops[projectileId] then
        WarnedFragmentLoops[projectileId] = true
        WARN("The fragments of projectile " .. tostring(projectileId) .. " loop back to " .. tostring(projectileBp.BlueprintId) .. "; each projectile in the loop is counted once")
    end

    return multiplier
end

--#endregion

---------------------------------------------------------------------------------------------------
--#region Weapons

-- The firing cycle below follows `DefaultProjectileWeapon` and was checked in game against the
-- tick of every shot of 235 weapons (2026-11). It matches all of them except:
-- - busy is one flag per unit, so a weapon that keeps the unit busy delays the other weapons of the
--   unit, and a weapon that clears it can make another weapon lose a cycle (Mongoose grenades, UEF
--   destroyer and battlecruiser turrets, see FAForever/fa#7352 and #7355). This depends on the
--   targets of the other weapons, so it is not part of a single weapon's cycle.
-- - pack and unpack animations, and reload animations, only count when the blueprint sets their
--   duration (`WeaponUnpackAnimationDuration`, `WeaponPackAnimationDuration`, and
--   `AnimationReloadDuration`). With only a rate, their length is not in the blueprint.
-- - weapons that only fire at what comes at them (anti torpedo, anti missile) fire when it arrives.
-- Fields that are missing during blueprint loading fall back to the engine defaults, so these
-- functions also work before the engine fills in the defaults

--- Rounds a delay in seconds to whole ticks, with a minimum of one tick when the delay is
--- positive. Zero and negative delays are returned unchanged.
---@param seconds number
---@return number
local function RoundDelayToTicks(seconds)
    if seconds > 0 then
        return MathMax(0.1, MATH_IRound(10 * seconds) / 10)
    end
    return seconds
end

--- Gets how many ticks an animation takes when the blueprint sets its duration. Durations round to
--- whole ticks, with a minimum of one (`GetRateForDuration` in `DefaultProjectileWeapon`).
---@param duration number # in seconds
---@return number
local function GetAnimationTicks(duration)
    return MathMax(1, MATH_IRound(10 * duration))
end

--- Gets how long the weapon packs up and unpacks between two missiles, or 0 when it doesn't. Counted
--- projectile weapons with `WeaponUnpacks` go to the packing state after each missile. With
--- `ForceSingleFire` (all tactical and strategic missile launchers that unpack), a call to `OnFire`
--- doesn't stop them packing: they wait `WeaponRepackTimeout`, pack up, and unpack again for the
--- next missile. Without it, the next `OnFire` unpacks them right away, which this doesn't count.
---@param weaponBp WeaponBlueprint
---@return number # in seconds
local function GetWeaponPackTime(weaponBp)
    if not (weaponBp.CountedProjectile and weaponBp.WeaponUnpacks and weaponBp.ForceSingleFire) then
        return 0
    end
    local ticks = MATH_IRound(10 * (weaponBp.WeaponRepackTimeout or 0))
    local unpackDuration = weaponBp.WeaponUnpackAnimationDuration
    if weaponBp.WeaponUnpackAnimation and unpackDuration then
        local packDuration = weaponBp.WeaponPackAnimationDuration or unpackDuration
        ticks = ticks + GetAnimationTicks(unpackDuration) + GetAnimationTicks(packDuration)
    end
    return ticks / 10
end

--- Gets the time from a missile of a weapon that packs up after each missile to the next one. Once
--- the weapon is packed and idle, it fires on the next tick. Launch orders of manual fire weapons
--- only try every other tick, and not in the tick the weapon becomes idle, so they wait 1 or 2
--- ticks. Checked in game: the tactical and strategic missile launchers that unpack fire every
--- 6.6 to 23 seconds, all within a tick of this.
---@param weaponBp WeaponBlueprint
---@param busyTime number # seconds the weapon is busy firing, without packing
---@param packTime number # seconds from `GetWeaponPackTime`
---@return number
local function GetPackingSegment(weaponBp, busyTime, packTime)
    local ticks = MATH_IRound(10 * (busyTime + packTime))
    if weaponBp.ManualFire and ticks - 2 * MathFloor(ticks / 2) == 0 then
        ticks = ticks + 2
    else
        ticks = ticks + 1
    end
    return ticks / 10
end

--- Returns whether the weapon is a beam that stays on while the weapon has a target.
---@param weaponBp WeaponBlueprint
---@return boolean
function IsContinuousBeam(weaponBp)
    return weaponBp.ContinuousBeam == true and (weaponBp.BeamLifetime or 0) == 0
end

--- Gets the number of ticks between two collisions of a beam with its target.
---@param weaponBp WeaponBlueprint
---@return number
local function GetBeamCollisionTicks(weaponBp)
    return MATH_IRound((weaponBp.BeamCollisionDelay or 0) * 10) + 1
end

--- Returns whether the weapon deals the damage of both nuke rings. Weapons that fire projectiles
--- also need the ticks and total times of both rings (`Weapon.CreateProjectileForWeapon`), or their
--- projectiles deal their normal damage. Death weapons, such as the death nukes of experimentals
--- (`DeathNukeWeapon`), only need the damage and radius of both rings.
---@param weaponBp WeaponBlueprint
---@return boolean
function IsNukeWeapon(weaponBp)
    if not (type(weaponBp.NukeInnerRingDamage) == 'number' and type(weaponBp.NukeInnerRingRadius) == 'number'
        and type(weaponBp.NukeOuterRingDamage) == 'number' and type(weaponBp.NukeOuterRingRadius) == 'number')
    then
        return false
    end
    if weaponBp.FireOnDeath or weaponBp.WeaponCategory == 'Death' then
        return true
    end
    return type(weaponBp.NukeInnerRingTicks) == 'number' and type(weaponBp.NukeInnerRingTotalTime) == 'number'
        and type(weaponBp.NukeOuterRingTicks) == 'number' and type(weaponBp.NukeOuterRingTotalTime) == 'number'
end

--- Gets the damage of a weapon per single beam or projectile fired, including shield damage,
--- beam collisions, damage over time pulses and projectile fragments. For a continuous beam this
--- is the damage per collision, and for a nuke the damage at the center of the blast.
---@param weaponBp WeaponBlueprint
---@param blueprints? table<string, ProjectileBlueprint> # defaults to `__blueprints`; blueprint loading passes its own table
---@return number
function GetWeaponDamagePerFiring(weaponBp, blueprints)
    -- the center of a nuke is inside both rings
    if IsNukeWeapon(weaponBp) then
        return weaponBp.NukeInnerRingDamage + weaponBp.NukeOuterRingDamage
    end

    -- the script of a tractor claw deals exactly this damage, and `Damage` is only a placeholder
    if weaponBp.TractorDamage then
        return weaponBp.TractorDamage
    end

    local damage = weaponBp.Damage or 0
    local beamLifetime = weaponBp.BeamLifetime or 0
    if beamLifetime > 0 then
        -- a beam deals damage once, then again every `BeamCollisionDelay` ticks (plus one) of its
        -- lifetime. Checked in game: 11 hits for a lifetime of 1 second without a delay
        damage = damage * (1 + MathFloor(MATH_IRound(beamLifetime * 10) / GetBeamCollisionTicks(weaponBp)))
    elseif not IsContinuousBeam(weaponBp) then
        -- projectiles deal their shield damage once, on impact, and only the normal damage pulses
        damage = damage * (weaponBp.DoTPulses or 1) + (weaponBp.InitialDamage or 0) + (weaponBp.DamageToShields or 0)
        damage = damage * GetProjectileFragmentMultiplier(weaponBp.ProjectileId, blueprints)
    end

    return damage
end

--- Gets how many ticks the energy charge of a weapon takes, assuming the army has enough energy.
--- The charge starts when a salvo has been fired, and the weapon can't fire until it's done.
---@param weaponBp WeaponBlueprint
---@return number
function GetWeaponEnergyChargeTicks(weaponBp)
    local required = weaponBp.EnergyRequired or 0
    local drain = weaponBp.EnergyDrainPerSecond or 0
    if required <= 0 or drain <= 0 then
        return 0
    end
    -- the economy event cuts its duration off to whole ticks (`CEconomyEvent` in faf-re), and only
    -- gets its first energy the tick after it's created. Checked in game with a trace of the event
    return MathFloor(10 * MathMax(0.1, required / drain)) + 1
end

--- Delays the next salvo until the energy charge is done. The engine calls `OnFire` each time the
--- fire rate countdown reaches 0 and restarts the countdown, even when `RackSalvoFireReadyState`
--- ignores the call while the weapon is still charging (`CFireWeaponTask::Execute` in faf-re),
--- so the next salvo comes at the first call after the charge. When both happen in the same
--- tick, the attempt comes first. Checked in game with charges of 0.1 to 3 seconds.
---@param segment number # seconds from the start of the salvo to the next one without the charge
---@param ready number # seconds from the start of the salvo until the charge is done
---@param firingCooldown number
---@return number
local function DelayForEnergyCharge(segment, ready, firingCooldown)
    local segmentTicks = MATH_IRound(10 * segment)
    local readyTicks = MATH_IRound(10 * ready)
    if readyTicks < segmentTicks then
        return segment
    end
    local cooldownTicks = MATH_IRound(10 * firingCooldown)
    return (segmentTicks + cooldownTicks * (MathFloor((readyTicks - segmentTicks) / cooldownTicks) + 1)) / 10
end

--- Simulates the firing cycle of a weapon to get how many beams or projectiles it fires per
--- cycle and how long the cycle takes, with all delays rounded to ticks like the sim does.
--- Assumes the army has enough energy for weapons that charge with energy.
---@param weaponBp WeaponBlueprint
---@return number cycleProjectiles # beams or projectiles fired per cycle, 0 for weapons without racks
---@return number cycleTime # in seconds
---@return boolean constantRate # true when every shot is fired on its own at the same interval, without a salvo reload
function GetWeaponFiringCycle(weaponBp)
    -- a tractor claw damages the unit it holds at its own interval. `RateOfFire` only sets how often it
    -- tries to grab a target
    if weaponBp.TractorDamage then
        return 1, MathMax(1, weaponBp.TractorDamageInterval or 10) / 10, true
    end

    -- a continuous beam damages its target once per collision
    if IsContinuousBeam(weaponBp) then
        return 1, GetBeamCollisionTicks(weaponBp) / 10, true
    end

    local cycleProjectiles = 0
    local cycleTime = 0

    -- various delays need to be adapted to the tick format
    local firingCooldown = MathMax(0.1, MATH_IRound(10 / (weaponBp.RateOfFire or 1)) / 10)
    local chargeTime = RoundDelayToTicks(weaponBp.RackSalvoChargeTime or 0)
    local muzzleSalvoDelay = weaponBp.MuzzleSalvoDelay or 0
    local muzzleDelays = RoundDelayToTicks(muzzleSalvoDelay)
    local muzzleChargeDelay = weaponBp.MuzzleChargeDelay or 0
    if muzzleChargeDelay > 0 then
        muzzleDelays = muzzleDelays + RoundDelayToTicks(muzzleChargeDelay)
    end
    local reloadTime = RoundDelayToTicks(weaponBp.RackSalvoReloadTime or 0)
    -- the reload state also waits for the reload animation to end
    local reloadAnimationDuration = weaponBp.AnimationReload and weaponBp.AnimationReloadDuration
    if reloadTime > 0 and reloadAnimationDuration then
        reloadTime = MathMax(reloadTime, GetAnimationTicks(reloadAnimationDuration) / 10)
    end
    local packTime = GetWeaponPackTime(weaponBp)
    local energyCharge = GetWeaponEnergyChargeTicks(weaponBp) / 10

    -- keep track of whether the firing cycle has a constant rate
    local singleShot = true
    local firstSegment

    -- OnFire is called from FireReadyState at this point, so we need to track time
    -- to know how much the fire rate cooldown has progressed during our fire cycle
    local subCycleTime = 0
    local countedProjectile = weaponBp.CountedProjectile
    local rackBones = weaponBp.RackBones
    -- teleport damage has no rack bones
    if rackBones then
        local rackFireTogether = weaponBp.RackFireTogether
        -- save the rack count so we can correctly calculate the final rack's fire cooldown
        local rackCount = TableGetsize(rackBones)
        for index, rack in rackBones do
            local muzzleCount = weaponBp.MuzzleSalvoSize or 1
            if muzzleSalvoDelay == 0 then
                muzzleCount = TableGetsize(rack.MuzzleBones or {})
            end
            if muzzleCount > 1 or rackFireTogether and rackCount > 1 then
                singleShot = false
            end
            cycleProjectiles = cycleProjectiles + muzzleCount

            subCycleTime = subCycleTime + muzzleCount * muzzleDelays
            if not rackFireTogether and index ~= rackCount then
                -- counted projectiles go back to the idle state after each rack and charge again on
                -- the next `OnFire` call, a tick after the rack fired. Checked in game: the Cybran
                -- tactical missile launcher fires its 4 missiles 3.2 seconds apart. Other weapons go
                -- straight back to the fire ready state, so they only charge before the first rack
                local rackChargeTime = countedProjectile and chargeTime or 0
                local busyTime = subCycleTime + rackChargeTime
                local segment
                if packTime > 0 then
                    segment = MathMax(firingCooldown, GetPackingSegment(weaponBp, busyTime, packTime))
                else
                    if countedProjectile then
                        busyTime = busyTime + 0.1
                    end
                    if firingCooldown <= busyTime then
                        segment = busyTime + MathMax(0.1, firingCooldown - busyTime)
                    else
                        segment = firingCooldown
                    end
                end
                if energyCharge > 0 then
                    segment = DelayForEnergyCharge(segment, rackChargeTime + subCycleTime + energyCharge, firingCooldown)
                end
                cycleTime = cycleTime + segment
                subCycleTime = 0
                firstSegment = firstSegment or segment
                if MATH_IRound(10 * segment) ~= MATH_IRound(10 * firstSegment) then
                    singleShot = false
                end
            end
        end
    end

    -- without a salvo reload, a counted projectile weapon that charges goes back to the idle state
    -- after the last rack too, so it waits the same tick for `OnFire`. Checked in game: the UEF
    -- strategic missile submarine fires its 2 missiles 4.2 seconds apart.
    -- Other weapons that charge also go back to the idle state then, and only charge at the next
    -- `OnFire`, after the cooldown. With `RackSalvoFiresAfterCharge` they fire right after charging,
    -- so the charge overlaps the next cooldown. Without it they wait for another `OnFire`, which
    -- adds a cooldown. Checked in game: the missile racks of the Continental fire 6 missiles 0.3
    -- seconds apart, and the next 6 after 0.6 seconds.
    -- Counted projectile weapons only pack up after the last rack without a salvo reload or charge
    local busyTime = subCycleTime + chargeTime + reloadTime
    local energyReadyTime = subCycleTime + chargeTime + energyCharge
    local segment
    if packTime > 0 and reloadTime == 0 and chargeTime == 0 then
        segment = MathMax(firingCooldown, GetPackingSegment(weaponBp, busyTime, packTime))
    elseif reloadTime == 0 and chargeTime > 0 and not countedProjectile
        and not weaponBp.RackSalvoFiresAfterCharge
    then
        segment = MathMax(firingCooldown, subCycleTime + 0.1) + MathMax(firingCooldown, chargeTime + 0.1)
        -- the energy charge starts when the last rack has fired, before this charge
        energyReadyTime = subCycleTime + energyCharge
    else
        if countedProjectile and reloadTime == 0 and chargeTime > 0 then
            busyTime = busyTime + 0.1
        end
        if firingCooldown <= busyTime then
            segment = busyTime + MathMax(0.1, firingCooldown - busyTime)
        else
            segment = firingCooldown
        end
    end
    if energyCharge > 0 then
        segment = DelayForEnergyCharge(segment, energyReadyTime, firingCooldown)
    end
    cycleTime = cycleTime + segment
    if firstSegment and MATH_IRound(10 * segment) ~= MATH_IRound(10 * firstSegment) then
        singleShot = false
    end

    return cycleProjectiles, cycleTime, singleShot and reloadTime == 0
end

--- Gets the firing cycle of a weapon like `GetWeaponFiringCycle`, but counts weapons without racks,
--- such as most death weapons and teleport damage, as dealing their damage once per cycle.
---@param weaponBp WeaponBlueprint
---@return number cycleProjectiles
---@return number cycleTime # in seconds
function GetWeaponDamageEvents(weaponBp)
    local cycleProjectiles, cycleTime = GetWeaponFiringCycle(weaponBp)
    if cycleProjectiles == 0 then
        cycleProjectiles = 1
    end
    return cycleProjectiles, cycleTime
end

--- Gets the damage of one firing cycle of a weapon: a full salvo, or the payload of one bombing run.
---@param weaponBp WeaponBlueprint
---@param blueprints? table<string, ProjectileBlueprint> # defaults to `__blueprints`
---@return number
function GetWeaponCycleDamage(weaponBp, blueprints)
    local cycleProjectiles = GetWeaponDamageEvents(weaponBp)
    return GetWeaponDamagePerFiring(weaponBp, blueprints) * cycleProjectiles
end

--- Gets how long a unit takes to build one missile of a weapon with counted projectiles (tactical
--- and strategic missiles), without assistance. Returns nil for other weapons.
---@param weaponBp WeaponBlueprint
---@param unitBp UnitBlueprint
---@param blueprints? table<string, ProjectileBlueprint> # defaults to `__blueprints`
---@return number? # in seconds
function GetWeaponSiloBuildTime(weaponBp, unitBp, blueprints)
    if not weaponBp.CountedProjectile then
        return nil
    end
    local projectileBp = FindProjectileBlueprint(blueprints or __blueprints, weaponBp.ProjectileId)
    local buildTime = projectileBp.Economy.BuildTime
    local buildRate = unitBp.Economy.BuildRate
    if not (buildTime and buildRate and buildRate > 0) then
        return nil
    end
    return buildTime / buildRate
end

--- Gets the damage per second of a weapon from its simulated firing cycle. The result is not
--- rounded. Does not take manual fire, kamikaze or defense weapons into account. With the unit
--- blueprint, weapons with counted projectiles fire no faster than the unit builds the missiles.
---@param weaponBp WeaponBlueprint
---@param blueprints? table<string, ProjectileBlueprint> # defaults to `__blueprints`
---@param unitBp? UnitBlueprint
---@return number
function GetWeaponDPS(weaponBp, blueprints, unitBp)
    local damage = GetWeaponDamagePerFiring(weaponBp, blueprints)
    local cycleProjectiles, cycleTime = GetWeaponDamageEvents(weaponBp)
    if unitBp then
        local siloBuildTime = GetWeaponSiloBuildTime(weaponBp, unitBp, blueprints)
        if siloBuildTime then
            cycleTime = MathMax(cycleTime, cycleProjectiles * siloBuildTime)
        end
    end
    return damage * cycleProjectiles / cycleTime
end

--#endregion

---------------------------------------------------------------------------------------------------
--#region Firing randomness

-- The engine turns the launch direction of a projectile by a gaussian pitch and a gaussian heading
-- error, each with a standard deviation of `FiringRandomness` degrees, around the projectile's own
-- axes. For a ballistic shell on flat ground:
--  * the heading error moves the shell sideways by `sigma * v * T` (flight time T)
--  * the pitch error changes the range by `dRange/dAngle = 2 v^2 cos(2 theta) / g`
-- so the landing points form a 2D gaussian, elongated along the firing direction for low arc
-- weapons. Measured in game for static and mobile artillery (2026-10-31)

-- vertical acceleration of projectiles that use gravity, see `Projectile:SetBallisticAcceleration`
ProjectileGravity = 4.9

--- Gets the firing randomness of a weapon in degrees when it fires at `distance`.
---@param weaponBp WeaponBlueprint
---@param distance number
---@return number
function GetWeaponFiringRandomness(weaponBp, distance)
    if weaponBp.FixedSpreadRadius then
        -- formula used in `DefaultProjectileWeapon`
        return 12 * weaponBp.FixedSpreadRadius / distance
    end
    return weaponBp.FiringRandomness or 0
end

--- Gets the standard deviation of where the projectiles of a weapon land, along the firing
--- direction and sideways, when it fires at the ground `distance` away, and the angle at which
--- they come down (radians, 0 for projectiles without gravity). Returns nothing for weapons
--- whose projectiles track their target.
---@param weaponBp WeaponBlueprint
---@param distance number
---@param blueprints? table<string, ProjectileBlueprint> # defaults to `__blueprints`
---@return number? sigmaRange
---@return number? sigmaSideways
---@return number? descentAngle
function GetWeaponDispersion(weaponBp, distance, blueprints)
    local minRadius = weaponBp.MinRadius
    local maxRadius = weaponBp.MaxRadius
    if minRadius and distance < minRadius then
        distance = minRadius
    elseif maxRadius and maxRadius > 0 and distance > maxRadius then
        distance = maxRadius
    end

    local sigma = MathRad(GetWeaponFiringRandomness(weaponBp, distance))
    local projectile = FindProjectileBlueprint(blueprints or __blueprints, weaponBp.ProjectileId)
    local physics = projectile.Physics or {}
    if physics.TrackTarget then
        return
    end

    local v = weaponBp.MuzzleVelocity or 0
    local vRandom = weaponBp.MuzzleVelocityRandom or 0

    -- short range shots are slower, which keeps the launch angle the same
    local reduceDistance = weaponBp.MuzzleVelocityReduceDistance
    if reduceDistance and reduceDistance > distance then
        local factor = MathSqrt(distance / reduceDistance)
        v = v * factor
        vRandom = vRandom * factor
    end

    -- projectiles without gravity fly straight: only the sideways spread is modelled
    if v <= 0 or physics.UseGravity == false then
        return sigma * distance, sigma * distance, 0
    end

    -- twice the launch angle; beyond the maximum range the engine fires at 45 degrees
    local s = distance * ProjectileGravity / (v * v)
    if s > 1 then
        s = 1
    end
    local twoTheta = MathAsin(s)
    if weaponBp.BallisticArc == 'RULEUBA_HighArc' then
        twoTheta = MathPi - twoTheta
    end

    local flightTime = 2 * v * MathSin(0.5 * twoTheta) / ProjectileGravity
    local sideways = sigma * v * flightTime

    -- the range error to second order in the pitch error, so that it doesn't vanish at 45
    -- degrees; plus the muzzle velocity error (range ~ v^2)
    local lever = 2 * v * v / ProjectileGravity
    local cos2 = MathCos(twoTheta)
    local sin2 = MathSin(twoTheta)
    local sigmaSq = sigma * sigma
    local rangeVelocity = 2 * distance * vRandom / v
    local range = MathSqrt(lever * lever * sigmaSq * (cos2 * cos2 + 2 * sigmaSq * sin2 * sin2) + rangeVelocity * rangeVelocity)

    return range, sideways, 0.5 * twoTheta
end

--- Gets the radius of a unit's shield bubble, the height of its center above the unit, and
--- whether it replaces the unit's collision box. Returns nothing when the unit has no bubble;
--- personal shields follow the collision box instead.
---@param unitBp UnitBlueprint
---@return number? radius
---@return number? verticalOffset
---@return boolean? replacesBox
function GetShieldBubble(unitBp)
    local shield = unitBp.Defense.Shield
    if not ((shield.ShieldSize or 0) > 0) or shield.PersonalShield then
        return
    end
    if shield.PersonalBubble then
        -- the unit's own collision shape becomes the bubble, see `PersonalBubble` in shield.lua
        return 0.5 * shield.ShieldSize, 0.5 * (unitBp.SizeY or 1), true
    end
    return 0.5 * shield.ShieldSize, shield.ShieldVerticalOffset or -1, false
end

--#endregion

---------------------------------------------------------------------------------------------------
--#region Bombers

-- engine default of `WeaponBlueprint.BombDropThreshold`
DefaultBombDropThreshold = 1.5

---@class BombDropParameters
---@field Threshold number      # smallest `BombDropThreshold` of the weapons that compute bomb drops
---@field MinSpeed number       # speed (ogrids/second) below which the weapons do not fire
---@field PredictAhead number   # ticks the engine predicts a mobile target ahead, see `Air.PredictAheadForBombDrop`

--- Gets how a bomber releases its bombs, or `false` if the unit is not a winged aircraft with a
--- weapon that computes bomb drops.
---@param unitBp UnitBlueprint
---@return BombDropParameters | false
function GetBombDropParameters(unitBp)
    if not (unitBp.Air.Winged and unitBp.Weapon) then
        return false
    end

    local threshold, autoInitiate
    for _, weaponBp in unitBp.Weapon do
        if weaponBp.NeedToComputeBombDrop then
            local weaponThreshold = weaponBp.BombDropThreshold or DefaultBombDropThreshold
            if not threshold or weaponThreshold < threshold then
                threshold = weaponThreshold
            end
            autoInitiate = autoInitiate or weaponBp.AutoInitiateAttackCommand
        end
    end
    if not threshold then
        return false
    end

    local minSpeed = 0
    if autoInitiate then
        -- the engine does not fire weapons that initiate attack runs below 25% of the max airspeed
        minSpeed = 0.25 * (unitBp.Air.MaxAirspeed or unitBp.Physics.MaxSpeed or 0)
    end
    return {
        Threshold = threshold,
        MinSpeed = minSpeed,
        PredictAhead = 10 * (unitBp.Air.PredictAheadForBombDrop or 0),
    }
end

--- Gets how long a bomb takes to fall `height`, the same way the engine computes it for bomb drops.
---@param height number
---@param verticalSpeed number # of the bomber, in ogrids/second
---@return number? # in seconds, nil when the bomb can't reach that height
function GetBombFallTime(height, verticalSpeed)
    -- the engine uses the magnitude of the vertical speed, regardless of its direction
    local speed = MathAbs(verticalSpeed)
    local discriminant = speed * speed + 2 * ProjectileGravity * height
    if discriminant < 0 then
        return nil
    end

    local root = MathSqrt(discriminant)
    local fallTime = (speed - root) / ProjectileGravity
    if fallTime < 0 then
        fallTime = (speed + root) / ProjectileGravity
    end
    return fallTime
end

--#endregion

---------------------------------------------------------------------------------------------------
--#region Movement

--- Converts a turning circle into a turn rate: a unit that moves at `speed` along a circle of
--- `radius` turns at the returned rate.
---@param speed number # ogrids/second
---@param radius number # ogrids
---@return number # degrees/second, infinite for a radius of 0
function GetTurnRateFromRadius(speed, radius)
    if radius <= 0 then
        -- `math.huge` doesn't exist in this Lua version
        return 1 / 0
    end
    return MathDeg(speed / radius)
end

--- Converts a turn rate into a turning circle: a unit that moves at `speed` and turns at
--- `turnRate` follows a circle of the returned radius.
---@param speed number # ogrids/second
---@param turnRate number # degrees/second
---@return number # ogrids, infinite for a turn rate of 0
function GetTurnRadiusFromRate(speed, turnRate)
    if turnRate <= 0 then
        -- `math.huge` doesn't exist in this Lua version
        return 1 / 0
    end
    return speed / MathRad(turnRate)
end

--#endregion

---------------------------------------------------------------------------------------------------
--#region Footprints and skirts

-- From the faf-re decompilation: `REntityBlueprint::OnInitBlueprint`,
-- `RUnitBlueprintPhysics::ComputeDerivedQuantities` and `RUnitBlueprint::GetSkirtRect`

--- Rounds to the nearest integer, halves to even, like `lrintf` in the engine.
---@param value number
---@return number
local function RoundHalfEven(value)
    local floor = MathFloor(value)
    local fraction = value - floor
    if fraction > 0.5 or (fraction == 0.5 and math.mod(floor, 2) ~= 0) then
        return floor + 1
    end
    return floor
end

--- Gets the size of the footprint of a unit or prop in cells. Without a `Footprint` the engine
--- rounds the size of the entity up to whole cells.
---@param bp UnitBlueprint | PropBlueprint
---@return number sizeX
---@return number sizeZ
function GetFootprintSize(bp)
    local footprint = bp.Footprint
    local sizeX = footprint.SizeX or 0
    local sizeZ = footprint.SizeZ or 0
    if sizeX <= 0 then
        sizeX = MathCeil(bp.SizeX or 1)
    end
    if sizeZ <= 0 then
        sizeZ = MathCeil(bp.SizeZ or 1)
    end
    return sizeX, sizeZ
end

--- Gets the larger side of the footprint of a unit or prop in cells.
---@param bp UnitBlueprint | PropBlueprint
---@return number
function GetMaxFootprintSize(bp)
    local sizeX, sizeZ = GetFootprintSize(bp)
    return MathMax(sizeX, sizeZ)
end

--- Gets the size of the skirt of a unit, the area that its construction blocks. The engine makes
--- the skirt at least as large as the footprint.
---@param unitBp UnitBlueprint
---@return number sizeX
---@return number sizeZ
function GetSkirtSize(unitBp)
    local footprintX, footprintZ = GetFootprintSize(unitBp)
    local physics = unitBp.Physics
    return MathMax(physics.SkirtSizeX or 0, footprintX), MathMax(physics.SkirtSizeZ or 0, footprintZ)
end

--- Gets the larger side of the skirt of a unit.
---@param unitBp UnitBlueprint
---@return number
function GetMaxSkirtSize(unitBp)
    local sizeX, sizeZ = GetSkirtSize(unitBp)
    return MathMax(sizeX, sizeZ)
end

--- Gets the footprint rectangle of a unit or prop at the world position `x`, `z`.
---@param bp UnitBlueprint | PropBlueprint
---@param x number
---@param z number
---@return number x0
---@return number z0
---@return number x1
---@return number z1
function GetFootprintRect(bp, x, z)
    local sizeX, sizeZ = GetFootprintSize(bp)
    local x0 = RoundHalfEven(x - 0.5 * sizeX)
    local z0 = RoundHalfEven(z - 0.5 * sizeZ)
    return x0, z0, x0 + sizeX, z0 + sizeZ
end

--- Gets the skirt rectangle of a unit at the world position `x`, `z`, as the engine uses it for
--- adjacency and to block construction. Positive skirt offsets are ignored, like in the engine.
---@param unitBp UnitBlueprint
---@param x number
---@param z number
---@return number x0
---@return number z0
---@return number x1
---@return number z1
function GetSkirtRect(unitBp, x, z)
    local footprintX, footprintZ = GetFootprintSize(unitBp)
    local skirtX, skirtZ = GetSkirtSize(unitBp)
    local physics = unitBp.Physics
    local x0 = RoundHalfEven(x - 0.5 * footprintX) + MathMin(physics.SkirtOffsetX or 0, 0)
    local z0 = RoundHalfEven(z - 0.5 * footprintZ) + MathMin(physics.SkirtOffsetZ or 0, 0)
    return x0, z0, x0 + skirtX, z0 + skirtZ
end

--#endregion

---------------------------------------------------------------------------------------------------
--#region Build, reclaim and capture ranges

-- The engine measures these orders from the centers of the two units, minus the larger side of the
-- builder's footprint and minus the larger side of the target's skirt or footprint. From the
-- faf-re decompilation: `CUnitMobileBuildTask`, `CUnitRepairTask`, `CUnitReclaimTask` and
-- `CUnitCaptureTask`. A target blueprint of nil counts as a 1 x 1 target

-- engine default of `UnitBlueprintEconomy.MaxBuildDistance`
DefaultMaxBuildDistance = 5

-- a unit that captures moves until it is this close, measured like the build range
CaptureStartDistance = 5

-- a capture stops when the unit is further away than this, measured like the build range
CaptureMaxDistance = 10

--- Gets the largest distance between the centers of a builder and a structure or unit that it
--- builds, repairs or assists.
---@param builderBp UnitBlueprint
---@param targetBp? UnitBlueprint
---@return number
function GetBuildRange(builderBp, targetBp)
    local targetSize = targetBp and GetMaxSkirtSize(targetBp) or 1
    return (builderBp.Economy.MaxBuildDistance or DefaultMaxBuildDistance) + GetMaxFootprintSize(builderBp) + targetSize
end

--- Gets the largest distance between the centers of a builder and a unit or prop that it reclaims.
--- A patrolling unit also reclaims within its `AI.GuardScanRadius`.
---@param builderBp UnitBlueprint
---@param targetBp? UnitBlueprint | PropBlueprint
---@param patrolling? boolean
---@return number
function GetReclaimRange(builderBp, targetBp, patrolling)
    local distance = builderBp.Economy.MaxBuildDistance or DefaultMaxBuildDistance
    if patrolling then
        distance = MathMax(distance, builderBp.AI.GuardScanRadius or 0)
    end
    local targetSize = targetBp and GetMaxFootprintSize(targetBp) or 1
    return distance + GetMaxFootprintSize(builderBp) + targetSize
end

--- Gets the distances between the centers of a unit and a unit that it captures. A unit that can
--- move gets closer than `start` before it starts. A structure can't, so it captures up to `max`.
---@param builderBp UnitBlueprint
---@param targetBp? UnitBlueprint
---@return number start # the unit moves until it is this close
---@return number max # the capture stops beyond this distance
function GetCaptureRange(builderBp, targetBp)
    local sizes = GetMaxFootprintSize(builderBp) + (targetBp and GetMaxFootprintSize(targetBp) or 1)
    if builderBp.Physics.MotionType == 'RULEUMT_None' then
        return CaptureMaxDistance + sizes, CaptureMaxDistance + sizes
    end
    return CaptureStartDistance + sizes, CaptureMaxDistance + sizes
end

--#endregion

---------------------------------------------------------------------------------------------------
--#region Wreckage

--- Fraction of the mass value that a wreck keeps, based on the tech category of the unit. This is
--- applied on top of `Wreckage.MassMult`, which defaults to 0.9: a tech 1 wreck keeps 81% of the mass.
---@type table<string, number>
WreckageMassTechMultipliers = {
    TECH1 = 0.9,
    TECH2 = 0.8,
    TECH3 = 0.7,
    EXPERIMENTAL = 0.6,
}

--- Gets the fraction of the mass value that a wreck keeps based on the tech category of the unit.
---@param unitBp UnitBlueprint
---@return number
function GetWreckageMassTechMultiplier(unitBp)
    return WreckageMassTechMultipliers[unitBp.TechCategory] or 0.9
end

--- Gets the mass and energy value of the wreck of a unit, before any reduction for being
--- underwater or for overkill damage.
---@param unitBp UnitBlueprint
---@param mass number # total mass cost of the unit, including enhancements
---@param energy number # total energy cost of the unit, including enhancements
---@return number mass
---@return number energy
function GetWreckageValue(unitBp, mass, energy)
    local wreckage = unitBp.Wreckage
    mass = mass * (wreckage.MassMult or 0) * GetWreckageMassTechMultiplier(unitBp)
    energy = energy * (wreckage.EnergyMult or 0)
    return mass, energy
end

--#endregion
