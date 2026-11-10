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
-- load this module with `doscript` into a table instead, see `/lua/system/blueprints-units.lua`.

-- upvalue for performance
local MATH_IRound = MATH_IRound

local MathMax = math.max
local MathFloor = math.floor

local StringLower = string.lower

local TableGetn = table.getn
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

--- Gets how many projectiles a single projectile turns into once all of its fragments
--- have split, following the `Physics.FragmentId` chain.
---@param projectileId? string
---@param blueprints? table<string, ProjectileBlueprint> # defaults to `__blueprints`; the lobby passes its own cache
---@return number
function GetProjectileFragmentMultiplier(projectileId, blueprints)
    blueprints = blueprints or __blueprints

    local multiplier = 1
    local projectileBp = FindProjectileBlueprint(blueprints, projectileId)
    local physics = projectileBp.Physics
    while physics do
        multiplier = multiplier * (physics.Fragments or 1)
        projectileBp = FindProjectileBlueprint(blueprints, physics.FragmentId or '')
        physics = projectileBp.Physics
    end

    return multiplier
end

--#endregion

---------------------------------------------------------------------------------------------------
--#region Weapons: accurate firing cycle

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

--- Gets the damage of a weapon per single beam or projectile fired, including shield damage,
--- beam collisions, damage over time pulses and projectile fragments.
---@param weaponBp WeaponBlueprint
---@param blueprints? table<string, ProjectileBlueprint> # defaults to `__blueprints`
---@return number
function GetWeaponDamagePerFiring(weaponBp, blueprints)
    local damage = weaponBp.Damage
    if weaponBp.DamageToShields then
        damage = damage + weaponBp.DamageToShields
    end

    if weaponBp.BeamLifetime > 0 then
        -- a beam deals damage once, then again every `BeamCollisionDelay` ticks (plus one) of its lifetime
        damage = damage * (1 + MathFloor(MATH_IRound(weaponBp.BeamLifetime * 10) / (MATH_IRound(weaponBp.BeamCollisionDelay * 10) + 1)))
    else
        damage = damage * (weaponBp.DoTPulses or 1) + (weaponBp.InitialDamage or 0)
        damage = damage * GetProjectileFragmentMultiplier(weaponBp.ProjectileId, blueprints)
    end

    return damage
end

--- Simulates the firing cycle of a weapon to get how many beams or projectiles it fires per
--- cycle and how long the cycle takes, with all delays rounded to ticks like the sim does.
---@param weaponBp WeaponBlueprint
---@return number cycleProjectiles # beams or projectiles fired per cycle
---@return number cycleTime # in seconds
---@return boolean constantRate # true when every shot is fired on its own at the same interval, without a salvo reload
function GetWeaponFiringCycle(weaponBp)
    local cycleProjectiles = 0
    local cycleTime = 0

    -- various delays need to be adapted to the tick format
    local firingCooldown = MathMax(0.1, MATH_IRound(10 / weaponBp.RateOfFire) / 10)
    local chargeTime = RoundDelayToTicks(weaponBp.RackSalvoChargeTime or 0)
    local muzzleDelays = RoundDelayToTicks(weaponBp.MuzzleSalvoDelay or 0)
    local muzzleChargeDelay = weaponBp.MuzzleChargeDelay or 0
    if muzzleChargeDelay > 0 then
        muzzleDelays = muzzleDelays + RoundDelayToTicks(muzzleChargeDelay)
    end
    local reloadTime = RoundDelayToTicks(weaponBp.RackSalvoReloadTime or 0)

    -- keep track of whether the firing cycle has a constant rate
    local singleShot = true

    -- OnFire is called from FireReadyState at this point, so we need to track time
    -- to know how much the fire rate cooldown has progressed during our fire cycle.
    local subCycleTime = 0
    local rackBones = weaponBp.RackBones
    -- teleport damage has no rack bones
    if rackBones then
        local rackFireTogether = weaponBp.RackFireTogether
        -- save the rack count so we can correctly calculate the final rack's fire cooldown
        local rackCount = TableGetsize(rackBones)
        for index, rack in rackBones do
            local muzzleCount = weaponBp.MuzzleSalvoSize
            if weaponBp.MuzzleSalvoDelay == 0 then
                muzzleCount = TableGetsize(rack.MuzzleBones)
            end
            if muzzleCount > 1 or rackFireTogether and rackCount > 1 then
                singleShot = false
            end
            cycleProjectiles = cycleProjectiles + muzzleCount

            subCycleTime = subCycleTime + muzzleCount * muzzleDelays
            if not rackFireTogether and index ~= rackCount then
                if firingCooldown <= subCycleTime + chargeTime then
                    cycleTime = cycleTime + subCycleTime + chargeTime + MathMax(0.1, firingCooldown - subCycleTime - chargeTime)
                else
                    cycleTime = cycleTime + firingCooldown
                end
                subCycleTime = 0
            end
        end
    end

    if firingCooldown <= (subCycleTime + chargeTime + reloadTime) then
        cycleTime = cycleTime + subCycleTime + reloadTime + chargeTime + MathMax(0.1, firingCooldown - subCycleTime - chargeTime - reloadTime)
    else
        cycleTime = cycleTime + firingCooldown
    end

    return cycleProjectiles, cycleTime, singleShot and reloadTime == 0
end

--- Gets the damage per second of a weapon from its simulated firing cycle. The result is not
--- rounded. Does not take manual fire, kamikaze or defense weapons into account.
---@param weaponBp WeaponBlueprint
---@param blueprints? table<string, ProjectileBlueprint> # defaults to `__blueprints`
---@return number
function GetWeaponDPS(weaponBp, blueprints)
    local damage = GetWeaponDamagePerFiring(weaponBp, blueprints)
    local cycleProjectiles, cycleTime = GetWeaponFiringCycle(weaponBp)
    return damage * cycleProjectiles / cycleTime
end

--#endregion

---------------------------------------------------------------------------------------------------
--#region Weapons: estimates for threat and weapon categories

-- These estimates are cheap and do not depend on other blueprints, so they can run during
-- blueprint loading. They do not match the accurate firing cycle above and should not be
-- shown to players. With thanks to Sean 'Balthazar' Wheeldon.

--- Gets the number of projectiles fired per salvo for the estimates.
---@param weaponBp WeaponBlueprint
---@param useSalvoSize boolean # use the larger of the muzzle count and `MuzzleSalvoSize`
---@return number
local function EstimateProjectileCount(weaponBp, useSalvoSize)
    local projectileCount
    if useSalvoSize then
        projectileCount = MathMax(1, TableGetn(weaponBp.RackBones[1].MuzzleBones or { 'nehh' }), weaponBp.MuzzleSalvoSize or 1)
    elseif weaponBp.MuzzleSalvoDelay == 0 then
        projectileCount = MathMax(1, TableGetn(weaponBp.RackBones[1].MuzzleBones or { 'nehh' }))
    else
        projectileCount = weaponBp.MuzzleSalvoSize or 1
    end
    if weaponBp.RackFireTogether then
        projectileCount = projectileCount * MathMax(1, TableGetn(weaponBp.RackBones or { 'nehh' }))
    end
    return projectileCount
end

--- Estimates the damage of a single salvo of a weapon, including nuke inner ring damage and
--- damage over time pulses. Used for threat values.
---@param weaponBp WeaponBlueprint
---@return number
function EstimateWeaponSalvoDamage(weaponBp)
    local projectileCount = EstimateProjectileCount(weaponBp, true)
    return ((weaponBp.Damage or 0) + (weaponBp.NukeInnerRingDamage or 0)) * projectileCount * (weaponBp.DoTPulses or 1)
end

--- Estimates the damage per second of a weapon. Used for threat values and to determine the
--- range category of a weapon.
---@param weaponBp WeaponBlueprint
---@return number
function EstimateWeaponDPS(weaponBp)
    local projectileCount = EstimateProjectileCount(weaponBp, false)

    -- game logic rounds the timings to the nearest tick, `MathMax(0.1, 1 / (weaponBp.RateOfFire or 1))` for unrounded values
    local damageInterval = MathFloor((MathMax(0.1, 1 / (weaponBp.RateOfFire or 1)) * 10) + 0.5) / 10 +
        projectileCount * (MathMax(weaponBp.MuzzleSalvoDelay or 0, weaponBp.MuzzleChargeDelay or 0) * (weaponBp.MuzzleSalvoSize or 1))
    local damage = ((weaponBp.Damage or 0) + (weaponBp.NukeInnerRingDamage or 0)) * projectileCount * (weaponBp.DoTPulses or 1)

    local beamLifetime = weaponBp.BeamLifetime
    if beamLifetime and beamLifetime == 0 then
        -- unending beam, the interval is based on the collision delay only
        damageInterval = 0.1 + (weaponBp.BeamCollisionDelay or 0)
    elseif beamLifetime and beamLifetime > 0 then
        -- pulsed beam, the interval is from the start of one beam to the start of the next
        damageInterval = damageInterval + beamLifetime
        -- damage is calculated as a single glob, beam weapons are typically underappreciated
        damage = damage * (beamLifetime / (0.1 + (weaponBp.BeamCollisionDelay or 0)))
    end

    return (damage / damageInterval) or 0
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
