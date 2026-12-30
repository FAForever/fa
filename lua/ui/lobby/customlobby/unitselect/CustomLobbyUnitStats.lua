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

-- What there is to know about a unit, worked out from its blueprint: the same figures, sections and
-- names as the community's unit database (https://github.com/FAForever/etfreeman-db), whose formulas for
-- damage per second this follows. Those in turn follow the game's own unit view.
--
-- Pure: a blueprint goes in, text and numbers ready to show come out. It draws nothing and changes no
-- blueprint. CustomLobbyUnitCard draws the result. Tested by /tests/utility/customlobbyunitstats.spec.lua.
--
-- Left out are the few values the database reads out of script files rather than blueprints: how many
-- children a projectile splits into, and how many missiles a flare deflects.

local MathFloor = math.floor
local MathMax = math.max
local MathMin = math.min
local TableInsert = table.insert
local TableGetn = table.getn

-- The defaults the simulation applies where a blueprint is silent: /lua/shield.lua, /lua/sim/Unit.lua
-- (CreateWreckageProp), /lua/defaultcomponents.lua and /lua/system/blueprints-units.lua.
local ShieldRechargeTime = 5
local ShieldOverspill = 0.15
local WreckMassByTech = { TECH1 = 0.9, TECH2 = 0.8, TECH3 = 0.7, EXPERIMENTAL = 0.6 }
local WreckMassInWater = 0.6
local VisionRadius = 10
local VeteranHealthPerLevel = 0.1
local VeteranMassByTech = { TECH1 = 2, TECH2 = 1.5, TECH3 = 1.25, SUBCOMMANDER = 2, EXPERIMENTAL = 2, COMMAND = 2 }
local VeteranRegen = { 1, 3, 6, 9, 25 }

local Grounds = { land = true, sea = true, air = true, amph = true }

---@class UICustomLobbyUnitStat
---@field Label string
---@field Value string

---@class UICustomLobbyUnitCost
---@field Name string
---@field Mass number
---@field Energy number
---@field Time number

---@class UICustomLobbyUnitWeaponRow
---@field Cells string[]      # one text per column
---@field Child boolean       # a weapon listed under its group
---@field Detail string       # how the firing cycle works, "" when there is nothing to add

---@class UICustomLobbyUnitUpgrade
---@field Cost UICustomLobbyUnitCost
---@field Stats UICustomLobbyUnitStat[]

--- One section of a unit's data. Which fields are set depends on the section.
---@class UICustomLobbyUnitSection
---@field Title string
---@field UnderBars? boolean                    # belongs to the health bars and needs no title
---@field Stats? UICustomLobbyUnitStat[]
---@field Costs? UICustomLobbyUnitCost[]
---@field Columns? string[]                     # the weapon table's header
---@field Rows? UICustomLobbyUnitWeaponRow[]
---@field List? string[]
---@field Notes? string[]
---@field Upgrades? UICustomLobbyUnitUpgrade[]
---@field Strong? boolean                       # its title stands out from those of the other sections

---@class UICustomLobbyUnitBar
---@field Text string
---@field PerMass string

---@class UICustomLobbyUnitDescription
---@field Name string
---@field Title string
---@field Strong? boolean                       # the title stands out
---@field Faction string                        # "UEF", "CYBRAN", ...
---@field Cost UICustomLobbyUnitCost
---@field Health? UICustomLobbyUnitBar
---@field Shield? UICustomLobbyUnitBar
---@field Ground string | false                # what the unit stands on: "land", "sea", "air" or "amph"
---@field Sign string | false                  # its strategic icon
---@field Sections UICustomLobbyUnitSection[]

-------------------------------------------------------------------------------
--#region Numbers as text

---@param value number
---@param decimals number
---@return number
local function Round(value, decimals)
    local factor = math.pow(10, decimals)
    return MathFloor(value * factor + 0.5) / factor
end

--- A number as text with at most `decimals` decimals. Not through tostring: the game's numbers are single
--- precision, and tostring spells out their rounding error.
---@param value number
---@param decimals number
---@return string
local function Plain(value, decimals)
    local text = string.format("%." .. decimals .. "f", Round(value, decimals))
    if string.find(text, ".", 1, true) then
        text = string.gsub(text, "0+$", "")
        text = string.gsub(text, "%.$", "")
    end
    return text
end

--- A number with spaces between the thousands and at most two decimals. Text stays as it is.
---@param value number | string
---@return string
function FormatNumber(value)
    if type(value) ~= "number" then
        return value
    end
    local text = Plain(math.abs(value), 2)
    local point = string.find(text, ".", 1, true)
    local whole = point and string.sub(text, 1, point - 1) or text
    local grouped = ""
    while string.len(whole) > 3 do
        grouped = " " .. string.sub(whole, -3) .. grouped
        whole = string.sub(whole, 1, -4)
    end
    return (value < 0 and "-" or "") .. whole .. grouped .. (point and string.sub(text, point) or "")
end

--- Fewer decimals the larger the value: none from 1000, one from 100, else two.
---@param value number
---@return string
local function FormatSmart(value)
    return Plain(value, (value >= 1000 and 0) or (value >= 100 and 1) or 2)
end

--- 12000 as "12K" where that is shorter than the full number.
---@param value number
---@return string
function FormatShort(value)
    local full = Plain(value, 2)
    local short
    if value > 999999 then
        short = Plain(value / 1000000, 6) .. "M"
    elseif value > 999 then
        short = Plain(value / 1000, 3) .. "K"
    end
    return short and string.len(short) < string.len(full) and short or full
end

---@param seconds number
---@param decimals? number
---@return string
local function FormatSeconds(seconds, decimals)
    return Plain(seconds, decimals or 1) .. "s"
end

--- Minutes and seconds.
---@param seconds number
---@return string
local function FormatTime(seconds)
    local minutes = MathFloor(seconds / 60)
    local rest = FormatSeconds(seconds - minutes * 60)
    return minutes > 0 and (minutes .. "m " .. rest) or rest
end

--#endregion

-------------------------------------------------------------------------------
--#region Firing cycle

---@param value number | nil
---@return number
local function Or0(value)
    return value or 0
end

--- `value * 10` rounded half to even, over 10: what the game's MATH_IRound makes of a time in seconds.
---@param value number
---@return number
local function RoundEven(value)
    local scaled = value * 10
    local floor = MathFloor(scaled)
    local rest = scaled - floor
    if rest > 0.5 or (rest == 0.5 and math.mod(floor, 2) == 1) then
        floor = floor + 1
    end
    return floor / 10
end

--- A weapon's delay in whole ticks, at least one if there is any.
---@param seconds number | nil
---@return number
local function Delay(seconds)
    seconds = Or0(seconds)
    return seconds > 0 and MathMax(0.1, MathFloor(10 * seconds + 0.000001) / 10) or 0
end

--- How often a beam deals its damage.
---@param weapon WeaponBlueprint
---@return number
local function BeamTicks(weapon)
    local beam = MathFloor(RoundEven(weapon.BeamLifetime * 10))
    local collision = MathFloor(RoundEven(Or0(weapon.BeamCollisionDelay) * 10))
    return 1 + MathFloor(beam / (collision + 1))
end

--- How many fragments a projectile ends up as, through every stage it splits in.
---@param projectile ProjectileBlueprint | nil
---@param projectiles table<string, ProjectileBlueprint>
---@return number
local function FragmentCount(projectile, projectiles)
    local count = 1
    local stages = 0
    while projectile and projectile.Physics and projectile.Physics.Fragments and stages < 5 do
        count = count * MathMax(1, projectile.Physics.Fragments)
        projectile = projectiles[string.lower(projectile.Physics.FragmentId or "")]
        stages = stages + 1
    end
    return count
end

--- The damage of one projectile, over its whole life.
---@param weapon WeaponBlueprint
---@param fragments number
---@param toShields boolean
---@return number
local function ProjectileDamage(weapon, fragments, toShields)
    local damage = weapon.TractorDamage or Or0(weapon.Damage)
    if Or0(weapon.NukeInnerRingDamage) > 0 then
        return damage + weapon.NukeInnerRingDamage + Or0(weapon.NukeOuterRingDamage)
    end
    if toShields then
        damage = damage + Or0(weapon.DamageToShields)
    end
    if Or0(weapon.BeamLifetime) > 0 then
        return damage * BeamTicks(weapon)
    end
    return (damage * (weapon.DoTPulses or 1) + Or0(weapon.InitialDamage)) * fragments
end

--- Whether the racks take turns, one muzzle at a time, without a pause of their own: then every shot is
--- a cycle of its own.
---@param weapon WeaponBlueprint
---@param racksToFire number
---@return boolean
local function FiresRackByRack(weapon, racksToFire)
    if racksToFire <= 1 or weapon.RackFireTogether
        or Or0(weapon.MuzzleSalvoDelay) > 0 or Or0(weapon.RackSalvoReloadTime) > 0
    then
        return false
    end
    for _, rack in weapon.RackBones do
        if rack.MuzzleBones and TableGetn(rack.MuzzleBones) ~= 1 then
            return false
        end
    end
    return true
end

--- How many projectiles a firing cycle sends out, and how long it takes. The time is nil for a weapon
--- without a rhythm: one that is fired by hand or has no rate of fire.
---@param weapon WeaponBlueprint
---@return number projectiles
---@return number | nil seconds
function FiringCycle(weapon)
    local racks = weapon.RackBones or {}
    local rackCount = TableGetn(racks)
    local muzzleSalvoDelay = Or0(weapon.MuzzleSalvoDelay)
    local cooldown = 0
    if weapon.TractorDamageInterval then
        cooldown = MathMax(0.1, weapon.TractorDamageInterval / 10)
    elseif Or0(weapon.RateOfFire) > 0 then
        cooldown = MathMax(0.1, RoundEven(10 / weapon.RateOfFire) / 10)
    end
    local charge = Delay(weapon.RackSalvoChargeTime)
    local muzzleCharge = Delay(weapon.MuzzleChargeDelay)
    local perMuzzle = Delay(weapon.MuzzleSalvoDelay) + muzzleCharge
    local reload = Delay(weapon.RackSalvoReloadTime)

    local racksToFire = rackCount
    if not weapon.RackFireTogether and muzzleSalvoDelay > 0 then
        racksToFire = MathMin(weapon.RackSalvoSize or rackCount, rackCount)
    end

    local projectiles, time, salvo = 0, 0, 0
    for index = 1, racksToFire do
        local muzzles = weapon.MuzzleSalvoSize or 1
        if muzzleSalvoDelay == 0 then
            muzzles = racks[index].MuzzleBones and TableGetn(racks[index].MuzzleBones) or 1
        end
        projectiles = projectiles + muzzles
        salvo = salvo + muzzles * perMuzzle
        if not weapon.RackFireTogether and index < racksToFire then
            time = time + (cooldown <= salvo + charge and salvo + charge + 0.1 or cooldown)
            salvo = 0
        end
    end
    if racksToFire == 0 then
        projectiles = weapon.MuzzleSalvoSize or 1
    end

    local rackByRack = FiresRackByRack(weapon, racksToFire)
    -- racks that take turns and have to charge pass through an idle state once per round
    local idles = rackByRack and charge > 0 and cooldown > charge + muzzleCharge

    local busy = salvo + charge + reload
    if cooldown <= busy then
        time = time + busy + 0.1
    else
        time = time + cooldown
        if idles then
            time = time + MathMax(cooldown, charge)
        end
    end
    if rackByRack and not idles then
        time = time / projectiles
        projectiles = 1
    end

    if cooldown == 0 or (weapon.WeaponUnpackAnimation and (Or0(weapon.NukeInnerRingDamage) > 0 or weapon.ManualFire)) then
        return projectiles, nil
    end
    return projectiles, time
end

--- Damage per second, or nil for a weapon that doesn't fire steadily.
---@param weapon WeaponBlueprint
---@param fragments number
---@param toShields boolean
---@return number | nil
function DamagePerSecond(weapon, fragments, toShields)
    if Or0(weapon.RateOfFire) == 0 or weapon.ForceSingleFire or weapon.FireOnDeath
        or weapon.WeaponCategory == "Teleport" or weapon.WeaponCategory == "Kamikaze"
        or weapon.WeaponCategory == "Death"
    then
        return nil
    end
    local projectiles, time = FiringCycle(weapon)
    if not time then
        return nil
    end
    return ProjectileDamage(weapon, fragments, toShields) * projectiles / time
end

--- How damage over time is dealt: at impact, then in how many ticks. Nil without any.
---@param weapon WeaponBlueprint
---@return { Instant: number, Total: number, Ticks: number, Interval: number } | nil
function DamageOverTime(weapon)
    if weapon.BeamLifetime then
        return nil
    end
    local atImpact = weapon.DoTDelayFirstPulse and 0 or 1
    local ticks = (weapon.DoTPulses or 1) - atImpact
    if ticks <= 0 then
        return nil
    end
    local damage = Or0(weapon.Damage)
    return {
        Instant = atImpact * damage + Or0(weapon.InitialDamage),
        Total = damage * ticks,
        Ticks = ticks,
        Interval = Or0(weapon.DoTTime) / ticks,
    }
end

--#endregion

--- A cost as text: round thousands and millions are shortened, "15k", "3.6k", "1.764M".
---@param value number
---@return string
function FormatCost(value)
    if value >= 1000000 and math.mod(value, 1000) == 0 then
        return Plain(value / 1000000, 3) .. "M"
    elseif value >= 1000 and math.mod(value, 100) == 0 then
        return Plain(value / 1000, 1) .. "k"
    end
    return FormatNumber(value)
end

-------------------------------------------------------------------------------
--#region Weapons

---@param list table | nil
---@param value any
---@return boolean
local function Contains(list, value)
    for _, other in list or {} do
        if other == value then
            return true
        end
    end
    return false
end

---@param weapon WeaponBlueprint
---@param what string
---@return boolean
local function Intercepts(weapon, what)
    return weapon.WeaponCategory == "Defense"
        and string.find(string.lower(weapon.TargetRestrictOnlyAllow or ""), what) ~= nil
end

local CategoryNames = {
    ["Direct Fire"] = "Direct",
    ["Direct Fire Naval"] = "Direct",
    ["Direct Fire Experimental"] = "Direct",
    ["Anti Air"] = "Anti-Air",
}

--- The group a weapon is listed under.
---@param weapon WeaponBlueprint
---@param name string
---@param projectile ProjectileBlueprint | nil
---@return string
local function WeaponGroup(weapon, name, projectile)
    if weapon.FireOnDeath then
        return "Death"
    elseif weapon.DamageType == "Overcharge" then
        return weapon.Label == "AutoOverCharge" and "Auto OC" or "Overcharge"
    elseif weapon.WeaponCategory == "Missile" and weapon.NukeInnerRingRadius then
        return "Nuke"
    elseif string.find(weapon.Label or "", "Snip") then
        return "Sniper mode"
    elseif weapon.WeaponCategory == "Anti Navy" then
        return projectile and Contains(projectile.Categories, "TORPEDO") and "Torpedo" or "Depth charge"
    elseif Intercepts(weapon, "missile") then
        return "Anti-Missile"
    elseif Intercepts(weapon, "torpedo") then
        return "Anti-Torpedo"
    end
    return CategoryNames[weapon.WeaponCategory] or weapon.WeaponCategory or name
end

--- The weapon's stun, as text, or nil.
---@param weapon WeaponBlueprint
---@return string | nil
local function StunNote(weapon)
    for _, buff in weapon.Buffs or {} do
        if buff.BuffType == "STUN" then
            local text = "Stuns " .. string.lower(string.gsub(buff.TargetAllow or "targets", ",%s*", ", "))
                .. " for " .. FormatSeconds(Or0(buff.Duration))
            if Or0(buff.Radius) > 0 then
                text = text .. " within " .. Plain(buff.Radius, 1)
            end
            if buff.TargetDisallow then
                text = text .. ", except " .. string.lower(string.gsub(buff.TargetDisallow, ",%s*", ", "))
            end
            return text
        end
    end
    return nil
end

--- The energy a weapon needs, as text, or nil.
---@param weapon WeaponBlueprint
---@return string | nil
local function EnergyNote(weapon)
    local overcharge = weapon.Overcharge
    if overcharge then
        return "Deals up to " .. FormatShort(Or0(overcharge.maxDamage)) .. " damage to units, "
            .. FormatShort(Or0(overcharge.commandDamage)) .. " to commanders and "
            .. FormatShort(Or0(overcharge.structureDamage)) .. " to structures; needs "
            .. FormatShort(Or0(weapon.EnergyRequired)) .. " energy in store"
    elseif Or0(weapon.EnergyRequired) > 0 then
        local text = "Needs " .. FormatShort(weapon.EnergyRequired) .. " energy per cycle"
        if Or0(weapon.EnergyDrainPerSecond) > 0 then
            text = text .. ", drawing " .. FormatShort(weapon.EnergyDrainPerSecond) .. " per second"
        end
        return text
    end
    return nil
end

--- Spells out a firing cycle: what makes up the damage and the time.
---@param weapon WeaponBlueprint
---@param damage number      # of one projectile
---@param projectiles number
---@param time number | nil
---@param fragments number
---@return string
local function CycleDetail(weapon, damage, projectiles, time, fragments)
    local lines = {}
    if Or0(weapon.NukeInnerRingDamage) > 0 then
        TableInsert(lines, FormatNumber(weapon.NukeInnerRingDamage + Or0(weapon.NukeOuterRingDamage)) .. " damage within "
            .. FormatNumber(Or0(weapon.NukeInnerRingRadius)) .. ", " .. FormatNumber(Or0(weapon.NukeOuterRingDamage)) .. " within "
            .. FormatNumber(Or0(weapon.NukeOuterRingRadius)))
    elseif Or0(weapon.BeamLifetime) > 0 then
        local ticks = BeamTicks(weapon)
        TableInsert(lines, "Beam: " .. ticks .. " times " .. FormatNumber(Or0(weapon.Damage) * projectiles) .. " damage")
        if time and time - ticks * 0.1 > 0.1 then
            TableInsert(lines, FormatSeconds(time - ticks * 0.1) .. " until the next")
        end
    elseif projectiles > 1 then
        local apart = Delay(weapon.MuzzleSalvoDelay) + Delay(weapon.MuzzleChargeDelay)
        local text = projectiles .. " projectiles of " .. FormatNumber(damage) .. " damage"
        if apart > 0 and time then
            local salvo = (projectiles - 1) * apart
            text = text .. " in " .. FormatSeconds(salvo) .. ", then " .. FormatSeconds(MathMax(0, time - salvo)) .. " until the next salvo"
        end
        TableInsert(lines, text)
    end
    if fragments > 1 then
        TableInsert(lines, "Each splits into " .. fragments .. " fragments of " .. FormatNumber(damage / fragments) .. " damage")
    end
    local overTime = DamageOverTime(weapon)
    if overTime then
        TableInsert(lines, FormatNumber(overTime.Instant) .. " damage at impact, then " .. overTime.Ticks .. " times "
            .. FormatNumber(Or0(weapon.Damage)) .. " every " .. FormatSeconds(overTime.Interval))
    end
    return table.concat(lines, "\n")
end

--- A weapon, worked out.
---@class UICustomLobbyUnitWeapon
---@field Name string
---@field Group string
---@field Count number
---@field Dps number | false
---@field DpsShields number | false
---@field Damage number              # of a whole cycle
---@field DamageShields number | false
---@field Time number | false
---@field Texts table<string, string>
---@field Detail string
---@field Note string

---@param weapon WeaponBlueprint
---@param projectiles table<string, ProjectileBlueprint>
---@return UICustomLobbyUnitWeapon | nil   # nil for a dummy that does nothing
local function DescribeWeapon(weapon, projectiles)
    local projectile = projectiles[string.lower(weapon.ProjectileId or "")]
    local fragments = FragmentCount(projectile, projectiles)
    local damage = ProjectileDamage(weapon, fragments, false)
    local stun = StunNote(weapon)
    if damage == 0 and not stun and weapon.DamageType ~= "EMP" then
        return nil
    end

    local name = LOC(weapon.DisplayName or weapon.Label or "Weapon")
    local group = WeaponGroup(weapon, name, projectile)
    local count, time = FiringCycle(weapon)
    if weapon.FireOnDeath or group == "Death" or group == "Kamikaze" or group == "Teleport" then
        time = nil
    end
    local toShields = Or0(weapon.DamageToShields) > 0

    local texts = {}
    if weapon.MaxRadius then
        texts.Range = (Or0(weapon.MinRadius) > 0 and (Plain(weapon.MinRadius, 1) .. "-") or "") .. FormatShort(weapon.MaxRadius)
    end
    if Or0(weapon.DamageRadius) > 0 then
        texts.Area = Plain(weapon.DamageRadius, 2)
    elseif weapon.NukeInnerRingRadius then
        texts.Area = FormatNumber(weapon.NukeInnerRingRadius) .. "-" .. FormatNumber(Or0(weapon.NukeOuterRingRadius))
    end
    if Or0(weapon.DoTTime) > 0 then
        texts.OverTime = FormatSeconds(weapon.DoTTime)
    end
    if weapon.BeamLifetime then
        texts.Velocity = "∞"
    elseif weapon.MuzzleVelocity then
        texts.Velocity = Plain(weapon.MuzzleVelocity, 2)
    end
    if Or0(weapon.FiringRandomness) > 0 then
        texts.Spread = Plain(weapon.FiringRandomness, 2)
    end
    if Or0(weapon.FiringRandomnessWhileMoving) > 0 then
        texts.SpreadMoving = Plain(weapon.FiringRandomnessWhileMoving, 2)
    end
    local health = projectile and projectile.Defense and Or0(projectile.Defense.Health) or 0
    if health > 0 and weapon.WeaponCategory ~= "Defense" and weapon.WeaponCategory ~= "Anti Navy" then
        texts.Health = FormatShort(health)
    end

    local notes = {}
    for _, note in { stun or "", EnergyNote(weapon) or "" } do
        if note ~= "" then
            TableInsert(notes, note)
        end
    end

    return {
        Name = name,
        Group = group,
        Count = 1,
        Dps = DamagePerSecond(weapon, fragments, false) or false,
        DpsShields = toShields and DamagePerSecond(weapon, fragments, true) or false,
        Damage = damage * count,
        DamageShields = toShields and ProjectileDamage(weapon, fragments, true) * count or false,
        Time = time or false,
        Texts = texts,
        Detail = CycleDetail(weapon, damage, count, time, fragments),
        Note = table.concat(notes, ". "),
    }
end

---@param damage number
---@param time number | false
---@return string
local function CycleText(damage, time)
    local text = FormatShort(damage) .. " dmg"
    return time and (text .. "\nevery " .. FormatSeconds(time)) or text
end

---@class UICustomLobbyWeaponColumn
---@field Title string
---@field Text fun(weapon: UICustomLobbyUnitWeapon, mass: number): string | nil
---@field Sum? fun(weapons: UICustomLobbyUnitWeapon[], mass: number): string | nil   # for a group (default: the distinct texts)

--- Adds up `field` over `weapons`; nil if none has it.
---@param weapons UICustomLobbyUnitWeapon[]
---@param field string
---@return number | nil
local function Total(weapons, field)
    local total
    for _, weapon in weapons do
        if weapon[field] then
            total = Or0(total) + weapon[field] * weapon.Count
        end
    end
    return total
end

---@param title string
---@param key string
---@return UICustomLobbyWeaponColumn
local function PlainColumn(title, key)
    return { Title = title, Text = function(weapon) return weapon.Texts[key] end }
end

--- A column of a number that adds up over a group.
---@param title string
---@param field string
---@param perMass boolean
---@return UICustomLobbyWeaponColumn
local function SumColumn(title, field, perMass)
    local function text(value, mass)
        if not value or (perMass and mass <= 0) then
            return nil
        end
        return FormatSmart(perMass and value / mass or value)
    end
    return {
        Title = title,
        Text = function(weapon, mass) return text(weapon[field], mass) end,
        Sum = function(weapons, mass) return text(Total(weapons, field), mass) end,
    }
end

--- The column with the damage of a cycle and how long it takes.
---@param title string
---@param field string
---@return UICustomLobbyWeaponColumn
local function CycleColumn(title, field)
    return {
        Title = title,
        Text = function(weapon) return weapon[field] and CycleText(weapon[field], weapon.Time) end,
        Sum = function(weapons)
            local time
            for _, weapon in weapons do
                if weapon[field] then
                    if time ~= nil and time ~= weapon.Time then
                        return "different"
                    end
                    time = weapon.Time
                end
            end
            return time ~= nil and CycleText(Total(weapons, field), time) or nil
        end,
    }
end

--- As in the database, with its short names: DPS to shields, muzzle velocity and firing randomness.
---@type UICustomLobbyWeaponColumn[]
local WeaponColumns = {
    SumColumn("DPS", "Dps", false),
    SumColumn("DPS\nmass", "Dps", true),
    PlainColumn("HP", "Health"),
    SumColumn("DPStS", "DpsShields", false),
    PlainColumn("range", "Range"),
    PlainColumn("AoE", "Area"),
    PlainColumn("DoT", "OverTime"),
    PlainColumn("MV", "Velocity"),
    PlainColumn("RNG", "Spread"),
    PlainColumn("RNG\nmoving", "SpreadMoving"),
    CycleColumn("cycle", "Damage"),
    CycleColumn("cycle\nto shields", "DamageShields"),
}

--- What a group shows in a column: its sum, or the distinct values of its weapons.
---@param column UICustomLobbyWeaponColumn
---@param weapons UICustomLobbyUnitWeapon[]
---@param mass number
---@return string | nil
local function GroupText(column, weapons, mass)
    if column.Sum then
        return column.Sum(weapons, mass)
    end
    local texts, seen = {}, {}
    for _, weapon in weapons do
        local text = column.Text(weapon, mass)
        if text and not seen[text] then
            seen[text] = true
            TableInsert(texts, text)
        end
    end
    return TableGetn(texts) > 0 and table.concat(texts, ", ") or nil
end

--- Merges the weapons that are alike in every column, and sorts the rest by damage per second.
---@param weapons UICustomLobbyUnitWeapon[]
---@param mass number
---@return UICustomLobbyUnitWeapon[]
local function MergeEqual(weapons, mass)
    local merged, bySignature = {}, {}
    for _, weapon in weapons do
        local signature = weapon.Name
        for _, column in WeaponColumns do
            signature = signature .. "|" .. (column.Text(weapon, mass) or "")
        end
        local same = bySignature[signature]
        if same then
            same.Count = same.Count + 1
        else
            bySignature[signature] = weapon
            TableInsert(merged, weapon)
        end
    end
    table.sort(merged, function(a, b)
        if Or0(a.Dps or 0) ~= Or0(b.Dps or 0) then
            return Or0(a.Dps or 0) > Or0(b.Dps or 0)
        end
        return a.Name < b.Name
    end)
    return merged
end

--- The weapon table: a row per group, and under a group of several, a row per kind of weapon.
---@param bp UnitBlueprint
---@param projectiles table<string, ProjectileBlueprint>
---@param mass number
---@return UICustomLobbyUnitSection
local function Offense(bp, projectiles, mass)
    local groups, byName = {}, {}
    for _, weapon in bp.Weapon or {} do
        local entry = DescribeWeapon(weapon, projectiles)
        if entry then
            if not byName[entry.Group] then
                byName[entry.Group] = { Name = entry.Group, Weapons = {} }
                TableInsert(groups, byName[entry.Group])
            end
            TableInsert(byName[entry.Group].Weapons, entry)
        end
    end
    for _, group in groups do
        group.Weapons = MergeEqual(group.Weapons, mass)
        group.Dps = Total(group.Weapons, "Dps") or 0
    end
    table.sort(groups, function(a, b)
        if a.Dps ~= b.Dps then
            return a.Dps > b.Dps
        end
        return a.Name < b.Name
    end)

    -- only the columns that any weapon has a value for
    local columns, titles = {}, { "type" }
    for _, column in WeaponColumns do
        for _, group in groups do
            if GroupText(column, group.Weapons, mass) then
                TableInsert(columns, column)
                TableInsert(titles, column.Title)
                break
            end
        end
    end

    local rows, notes = {}, {}
    local function addRow(name, child, detail, textOf)
        local cells = { name }
        for _, column in columns do
            TableInsert(cells, textOf(column) or "-")
        end
        TableInsert(rows, { Cells = cells, Child = child, Detail = detail })
    end
    for _, group in groups do
        local weapons = group.Weapons
        local single = TableGetn(weapons) == 1 and weapons[1].Count == 1
        addRow(group.Name, false, single and weapons[1].Detail or "", function(column)
            return GroupText(column, weapons, mass)
        end)
        for _, entry in weapons do
            local weapon = entry
            if not single then
                addRow((weapon.Count > 1 and (weapon.Count .. "x ") or "") .. weapon.Name, true, weapon.Detail,
                    function(column) return column.Text(weapon, mass) end)
            end
            if weapon.Note ~= "" then
                TableInsert(notes, weapon.Name .. ": " .. weapon.Note)
            end
        end
    end
    return { Title = "Offense", Columns = titles, Rows = rows, Notes = notes }
end

--#endregion

-------------------------------------------------------------------------------
--#region The other sections

--- Collects label/value pairs, skipping what the unit doesn't have.
---@return UICustomLobbyUnitStat[] stats
---@return fun(label: string, value: number | string | nil) add
local function StatList()
    local stats = {}
    return stats, function(label, value)
        if value and value ~= 0 and value ~= "" then
            TableInsert(stats, { Label = label, Value = type(value) == "number" and FormatNumber(value) or value })
        end
    end
end

---@param bp UnitBlueprint
---@return UICustomLobbyUnitSection
local function ShieldStats(bp)
    local stats, add = StatList()
    local shield = bp.Defense and bp.Defense.Shield
    if shield and Or0(shield.ShieldMaxHealth) > 0 then
        local recharge = shield.ShieldRechargeTime or ShieldRechargeTime
        local kind = (shield.PersonalShield and "Personal") or (shield.PersonalBubble and "Personal bubble") or "Bubble"
        add("Shield regen delay", shield.ShieldRegenStartTime and FormatSeconds(shield.ShieldRegenStartTime))
        add("Shield type", kind)
        if kind == "Bubble" then
            add("Shield diameter", shield.ShieldSize)
            add("Shield overspill", shield.ShieldSpillOverDamageMod or ShieldOverspill)
        end
        add("Recharge time", FormatSeconds(recharge)
            .. (recharge > 0 and (", so recharges " .. FormatNumber(shield.ShieldMaxHealth / recharge) .. " hp/s") or ""))
    end
    return { Title = "Shield", UnderBars = true, Stats = stats }
end

---@param bp UnitBlueprint
---@param projectiles table<string, ProjectileBlueprint>
---@return UICustomLobbyUnitSection
local function Economy(bp, projectiles)
    local economy = bp.Economy or {}
    local stats, add = StatList()
    add("Build rate", economy.BuildRate)
    add("Mass yield", economy.ProductionPerSecondMass)
    add("Energy yield", economy.ProductionPerSecondEnergy)
    add("Energy drain", economy.MaintenanceConsumptionPerSecondEnergy)
    add("Mass storage", economy.StorageMass)
    add("Energy storage", economy.StorageEnergy)

    local costs = {}
    for _, weapon in bp.Weapon or {} do
        local projectile = projectiles[string.lower(weapon.ProjectileId or "")]
        local cost = projectile and projectile.Economy
        if cost and (Or0(cost.BuildCostMass) > 0 or Or0(cost.BuildCostEnergy) > 0) then
            TableInsert(costs, {
                Name = LOC(projectile.Description or weapon.DisplayName or "Projectile"),
                Mass = Or0(cost.BuildCostMass), Energy = Or0(cost.BuildCostEnergy), Time = Or0(cost.BuildTime),
            })
        end
    end
    return { Title = "Economy", Stats = stats, Costs = costs }
end

--- A speed under a multiplier; the engine applies one below 1 twice.
---@param speed number | nil
---@param multiplier number | nil
---@return number | nil
local function Speed(speed, multiplier)
    if not speed or not multiplier or multiplier == 1 then
        return nil
    end
    return speed * (multiplier < 1 and multiplier * multiplier or multiplier)
end

---@param bp UnitBlueprint
---@param categories table<string, any>
---@return UICustomLobbyUnitSection
local function Physics(bp, categories)
    local physics = bp.Physics or {}
    local air = bp.Air or {}
    local stats, add = StatList()

    if Or0(air.MaxAirspeed) > 0 then
        local slowest = Or0(air.MinAirspeed)
        add("Speed", (slowest > 0 and slowest ~= air.MaxAirspeed and (FormatNumber(slowest) .. "-") or "")
            .. FormatNumber(air.MaxAirspeed))
    else
        add("Speed", physics.MaxSpeed)
    end
    add("Speed on land", Speed(physics.MaxSpeed, physics.LandSpeedMultiplier))
    add("Speed submerged", Speed(physics.MaxSpeed, physics.SubSpeedMultiplier))
    add("Speed in water", Speed(physics.MaxSpeed, physics.WaterSpeedMultiplier))
    add("Sniper mode speed", Speed(physics.MaxSpeed, physics.SniperModeSpeedMultiplier))
    add("Turn rate", physics.TurnRate)
    add("Turn speed", air.TurnSpeed)
    add("Combat turn speed", air.CombatTurnSpeed)
    add("Start turn distance", air.StartTurnDistance)

    local backup = physics.BackUpDistance
    if not backup or backup < 0 then
        backup = 3 * Or0(bp.SizeZ)
    end
    if backup > 0 and Or0(physics.MaxSpeedReverse) > 0 then
        add("Backup Distance", backup)
        if physics.MaxSpeedReverse ~= physics.MaxSpeed then
            add("Backup Speed", physics.MaxSpeedReverse)
        end
    end
    if not categories.STRUCTURE then
        add("Slows transport by", physics.TransportSpeedReduction)
    end
    if categories.AIR then
        add("Elevation", physics.Elevation)
    elseif categories.SUBMERSIBLE and Or0(physics.Elevation) < 0 then
        add("Hitbox depth", MathMax(0, -(physics.Elevation + Or0(bp.SizeY) + Or0(bp.CollisionOffsetY))))
    end
    if Or0(physics.FuelUseTime) > 0 then
        add("Fuel", FormatTime(physics.FuelUseTime))
        if Or0(physics.FuelRechargeRate) > 0 then
            add("Refuel time", FormatTime(10 * physics.FuelUseTime / physics.FuelRechargeRate))
        end
    end
    return { Title = "Physics", Stats = stats }
end

---@param bp UnitBlueprint
---@param categories table<string, any>
---@return UICustomLobbyUnitSection
local function Abilities(bp, categories)
    local list = {}
    if bp.Transport and bp.Transport.CanFireFromTransport then
        TableInsert(list, "Fires from transport")
    end
    if categories.SNIPEMODE then
        TableInsert(list, "Snipe mode")
    end
    for _, ability in bp.Display and bp.Display.Abilities or {} do
        TableInsert(list, LOC(ability))
    end
    return { Title = "Abilities", List = list }
end

---@param bp UnitBlueprint
---@param categories table<string, any>
---@return UICustomLobbyUnitSection
local function Intel(bp, categories)
    local intel = bp.Intel or {}
    local stats, add = StatList()
    add("Omni radius", intel.OmniRadius)
    if intel.MaxVisionRadius then
        add("Vision radius", FormatNumber(Or0(intel.MinVisionRadius)) .. "-" .. FormatNumber(intel.MaxVisionRadius))
    else
        add("Vision radius", intel.VisionRadius or VisionRadius)
    end
    if categories.NAVAL or categories.AMPHIBIOUS or categories.SUBMERSIBLE then
        add("Water vision radius", intel.WaterVisionRadius or VisionRadius)
    end
    add("Radar radius", intel.RadarRadius)
    add("Sonar radius", intel.SonarRadius)
    add("Radar stealth", intel.RadarStealthFieldRadius)
    add("Sonar stealth", intel.SonarStealthFieldRadius)
    add("Reactivate Time", intel.ReactivateTime and FormatSeconds(intel.ReactivateTime))
    add("Remote view", intel.RemoteViewingRadius)
    return { Title = "Intel", Stats = stats }
end

---@param bp UnitBlueprint
---@return UICustomLobbyUnitSection
local function Transport(bp)
    local transport = bp.Transport or {}
    local stats, add = StatList()
    if transport.AirClass then
        add("Small slots", transport.SlotsSmall)
        add("Medium slots", transport.SlotsMedium)
        add("Large slots", transport.SlotsLarge)
        add("Class 1 capacity", transport.Class1Capacity)
        add("Class 2 size", transport.Class2AttachSize)
        add("Class 3 size", transport.Class3AttachSize)
    end
    return { Title = "Transport", Stats = stats }
end

--- "TECH1", ..., "EXPERIMENTAL", or for a commander what it is.
---@param categories table<string, any>
---@return string
local function TechCategory(categories)
    for _, category in { "COMMAND", "SUBCOMMANDER", "EXPERIMENTAL", "TECH3", "TECH2", "TECH1" } do
        if categories[category] then
            return category
        end
    end
    return "TECH1"
end

---@param values number[]
---@param factor number
---@return string
local function Levels(values, factor)
    local texts = {}
    for _, value in values do
        TableInsert(texts, FormatNumber(value * factor))
    end
    return table.concat(texts, " / ")
end

---@param bp UnitBlueprint
---@param categories table<string, any>
---@param mass number
---@return UICustomLobbyUnitSection
local function Veterancy(bp, categories, mass)
    local stats, add = StatList()
    local fights = false
    for _, weapon in bp.Weapon or {} do
        if not weapon.FireOnDeath and weapon.Label ~= "DeathWeapon"
            and weapon.WeaponCategory ~= "Kamikaze" and weapon.WeaponCategory ~= "Death"
            and (Or0(weapon.Damage) > 0 or Or0(weapon.NukeInnerRingDamage) > 0)
        then
            fights = true
        end
    end
    if fights and bp.Defense then
        local tech = TechCategory(categories)
        local regen = ({ TECH1 = 1, TECH2 = 2, TECH3 = 3, COMMAND = 3, SUBCOMMANDER = 4, EXPERIMENTAL = 5 })[tech]
        if categories.NAVAL and (tech == "TECH1" or tech == "TECH2" or tech == "TECH3") then
            regen = regen + 1
        end
        add("HP / lvl", Or0(bp.Defense.Health) * VeteranHealthPerLevel)
        add("Regen / lvl", "+" .. VeteranRegen[regen] .. "/s")
        if bp.VeteranMass then
            add("Mass to kill / lvl", Levels(bp.VeteranMass, 1))
        else
            add("Mass to kill / lvl", (bp.VeteranMassMult or VeteranMassByTech[tech]) * mass)
        end
        if bp.VeteranHealingMult then
            add("HP heal / lvl", Levels(bp.VeteranHealingMult, Or0(bp.Defense.Health)))
        end
    end
    return { Title = "Veterancy", Stats = stats }
end

---@param bp UnitBlueprint
---@param categories table<string, any>
---@param mass number
---@return UICustomLobbyUnitSection
local function Wreckage(bp, categories, mass)
    local stats, add = StatList()
    local wreckage = bp.Wreckage
    if wreckage and Or0(wreckage.HealthMult) > 0 then
        local share = 0.9
        for category, techShare in WreckMassByTech do
            if categories[category] then
                share = techShare
            end
        end
        local value = mass * Or0(wreckage.MassMult) * share
        local icon = bp.General and bp.General.Icon
        if icon ~= "sea" then
            add("Mass", MathFloor(value + 0.5))
        end
        if not (icon == "land" and categories.STRUCTURE) then
            add("Mass (in water)", MathFloor(value * WreckMassInWater + 0.5))
        end
        add("Health", MathFloor(Or0(bp.Defense and bp.Defense.Health) * wreckage.HealthMult + 0.5))
    end
    return { Title = "Wreckage", Stats = stats }
end

--- What an upgrade changes: which field, what to call it, and how to show it.
---@type { Key: string, Label: string, Format?: fun(value: number): string }[]
local UpgradeStats = {
    { Key = "NewMaxRadius", Label = "Range" },
    { Key = "NewRateOfFire", Label = "Rate of fire" },
    { Key = "AdditionalDamage", Label = "Added damage" },
    { Key = "NewDamageRadius", Label = "Damage radius" },
    { Key = "NewDamageRadiusMod", Label = "Damage radius" },
    { Key = "NewBuildRate", Label = "Build rate" },
    { Key = "ProductionPerSecondMass", Label = "Mass yield" },
    { Key = "ProductionPerSecondEnergy", Label = "Energy yield" },
    { Key = "MaintenanceConsumptionPerSecondEnergy", Label = "Energy drain" },
    { Key = "NewHealth", Label = "Added health" },
    { Key = "NewRegenRate", Label = "Regen", Format = function(value) return "+" .. FormatNumber(value) .. "/s" end },
    { Key = "NewOmniRadius", Label = "Omni" },
    { Key = "ShieldMaxHealth", Label = "Shield" },
    { Key = "ShieldRegenRate", Label = "Shield regen", Format = function(value) return "+" .. FormatNumber(value) .. "/s" end },
    { Key = "ShieldRegenStartTime", Label = "Regen delay", Format = FormatSeconds },
    { Key = "ShieldRechargeTime", Label = "Recharge time", Format = FormatSeconds },
    { Key = "RegenPerSecond", Label = "Regen of units", Format = function(value) return "+" .. Plain(value * 100, 2) .. "%/s" end },
    { Key = "Radius", Label = "Radius" },
    { Key = "MaxHealthFactor", Label = "Max health factor" },
    { Key = "RegenFloor", Label = "Least regen" },
    { Key = "RegenCeilingT1", Label = "Most regen T1" },
    { Key = "RegenCeilingT2", Label = "Most regen T2" },
    { Key = "RegenCeilingT3", Label = "Most regen T3" },
    { Key = "RegenCeilingT4", Label = "Most regen T4" },
    { Key = "RegenCeilingSCU", Label = "Most regen SCU" },
}

---@param upgrade UnitBlueprintEnhancement
---@return UICustomLobbyUnitStat[]
local function DescribeUpgrade(upgrade)
    local stats, add = StatList()
    for _, stat in UpgradeStats do
        local value = upgrade[stat.Key]
        if type(value) == "number" and value ~= 0 then
            add(stat.Label, stat.Format and stat.Format(value) or value)
        end
    end
    if Or0(upgrade.ShieldSize) > 0 and not upgrade.PersonalShield then
        add("Shield diameter", upgrade.ShieldSize)
        add("Overspill", upgrade.ShieldSpillOverDamageMod or ShieldOverspill)
    end
    return stats
end

--- What something costs, from the table that holds the BuildCost fields.
---@param name string
---@param economy table
---@return UICustomLobbyUnitCost
local function Cost(name, economy)
    return {
        Name = name,
        Mass = Or0(economy.BuildCostMass), Energy = Or0(economy.BuildCostEnergy), Time = Or0(economy.BuildTime),
    }
end

-- the slots as blueprints name them, and as the unit loader renames them
local UpgradeSlots = {
    { Title = "Right arm upgrades", Keys = { RCH = true, RIGHT = true } },
    { Title = "Back upgrades", Keys = { BACK = true } },
    { Title = "Left arm upgrades", Keys = { LCH = true, LEFT = true } },
}

--- What a single upgrade is, by its slot.
local UpgradeTitles = { right = "Right arm upgrade", back = "Back upgrade", left = "Left arm upgrade" }

--- The upgrades of a slot, each after the one it needs.
---@param bp UnitBlueprint
---@param slot { Title: string, Keys: table<string, true> }
---@return UICustomLobbyUnitSection
local function Upgrades(bp, slot)
    local names = {}
    for name, upgrade in bp.Enhancements or {} do
        if type(upgrade) == "table" and upgrade.Slot and slot.Keys[string.upper(upgrade.Slot)]
            and upgrade.Name and not upgrade.RemoveEnhancements and not string.find(name, "Remove")
        then
            TableInsert(names, name)
        end
    end
    table.sort(names)

    local list, done = {}, {}
    local function visit(name)
        if done[name] then
            return
        end
        done[name] = true
        local upgrade = bp.Enhancements[name]
        if upgrade.Prerequisite and Contains(names, upgrade.Prerequisite) then
            visit(upgrade.Prerequisite)
        end
        TableInsert(list, { Cost = Cost(LOC(upgrade.Name), upgrade), Stats = DescribeUpgrade(upgrade) })
        for _, other in names do
            if bp.Enhancements[other].Prerequisite == name then
                visit(other)
            end
        end
    end
    for _, name in names do
        visit(name)
    end
    return { Title = slot.Title, Strong = true, Upgrades = list }
end

--#endregion

-------------------------------------------------------------------------------
--#region Public API

---@param section UICustomLobbyUnitSection
---@return boolean
local function HasContent(section)
    for _, field in { "Stats", "Costs", "Rows", "List", "Upgrades" } do
        if section[field] and TableGetn(section[field]) > 0 then
            return true
        end
    end
    return false
end

---@param health number
---@param regen number
---@param mass number
---@return UICustomLobbyUnitBar
local function Bar(health, regen, mass)
    return {
        Text = FormatNumber(health) .. " HP" .. (regen > 0 and (" + " .. FormatNumber(regen) .. "/s") or ""),
        PerMass = mass > 0 and (FormatNumber(health / mass) .. " / mass") or "",
    }
end

--- Works out everything shown about a unit. Also takes one of the unit loader's upgrades (`Type` is
--- "UPGRADE"), which has a cost and the values it changes.
---@param bp UnitBlueprint
---@param projectiles table<string, ProjectileBlueprint>   # by lower-case path
---@return UICustomLobbyUnitDescription
function Describe(bp, projectiles)
    if bp.Type == "UPGRADE" then
        local slot = bp.Tech and string.lower(bp.Tech) or ""
        return {
            Name = LOC(bp.Name or ""), Title = UpgradeTitles[slot] or "Upgrade", Strong = true,
            Faction = bp.Faction or "", Ground = false, Sign = false,
            Cost = Cost("", bp),
            Sections = { { Title = "Changes", Stats = DescribeUpgrade(bp) } },
        }
    end

    local categories = bp.CategoriesHash or {}
    local economy = bp.Economy or {}
    local defense = bp.Defense or {}
    local mass = Or0(economy.BuildCostMass)
    local general = bp.General or {}

    local sections = {}
    for _, section in {
        ShieldStats(bp), Economy(bp, projectiles), Offense(bp, projectiles, mass),
        Physics(bp, categories), Abilities(bp, categories), Intel(bp, categories), Transport(bp),
        Veterancy(bp, categories, mass), Wreckage(bp, categories, mass),
        Upgrades(bp, UpgradeSlots[1]), Upgrades(bp, UpgradeSlots[2]), Upgrades(bp, UpgradeSlots[3]),
    } do
        if HasContent(section) then
            TableInsert(sections, section)
        end
    end

    local shield = defense.Shield
    local description = LOC(bp.Description or bp.Name or "")
    return {
        Name = LOC(general.UnitName or ""),
        Title = (bp.Tech and bp.Tech ~= "" and bp.Tech ~= "T4" and (bp.Tech .. " ") or "") .. description,
        Faction = bp.Faction or "",
        Ground = Grounds[general.Icon] and general.Icon or false,
        Sign = bp.StrategicIconName or false,
        Cost = Cost("", economy),
        Health = Or0(defense.Health) > 0 and Bar(defense.Health, Or0(defense.RegenRate), mass) or nil,
        Shield = shield and Or0(shield.ShieldMaxHealth) > 0
            and Bar(shield.ShieldMaxHealth, Or0(shield.ShieldRegenRate), mass) or nil,
        Sections = sections,
    }
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

function __moduleinfo.OnDirty()
    ForkThread(
        function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end
    )
end

--#endregion
