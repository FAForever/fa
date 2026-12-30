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

-- Whether a change in the patchnotes makes the unit better or worse: "Health: 500 -> 600" is good for it, and so is
-- "Energy cost: 500 -> 400". It is about the unit, not about whether the patch is good for the game.
--
-- These are the rules of the FAF client's changelog (its balanceVerdict.ts), so both colour the same. A label it doesn't
-- know, and values that are more than one quantity, stay without a verdict rather than being guessed.

---@class UICustomLobbyPatchChange
---@field Label string
---@field Old string
---@field New string

---@alias UICustomLobbyPatchVerdict 'buff' | 'nerf'

-------------------------------------------------------------------------------
--#region Labels
--
-- Written in lower case and without anything but letters and digits, see `NormalizeLabel`.

--- What a label stands for: 1 where more is better for the unit, -1 where less is. `false` is known, but says nothing by
--- itself.
---@type table<string, number | false>
local Directions = {
    maxhealth = 1, health = 1, hp = 1, newhealth = 1, hitpoints = 1, missilehitpoints = 1, additionalhealth = 1,
    addedacuhp = 1, maxhealthmultiplier = 1, airlandfactoryhqhp = 1, navalfactoryhqhp = 1,
    airlandsupportfactoryhp = 1, navalsupportfactoryhp = 1, powergeneratormassextractorhp = 1,
    airlandnavalfactoryhp = 1, powergeneratorhp = 1, hydrocarbonpowerplanthp = 1, massextractorhp = 1,
    wallsegmenthp = 1, regenrate = 1, regen = 1, regeneration = 1, regenerationrate = 1, healthregeneration = 1,
    additionalregenrate = 1, minregen = 1, navalfactoryhqregen = 1, airlandsupportfactoryregen = 1,
    navalfactoryregen = 1, powergeneratormassextractorregen = 1, airlandfactoryhqregen = 1, landfactoryhqregen = 1,
    airfactoryhqregen = 1, navalsupportfactoryregen = 1, shieldhealth = 1, shieldmaxhealth = 1, shieldhp = 1,
    personalshield = 1, personalshieldhealth = 1, personalshieldhp = 1, personalshieldmaxhealth = 1,
    shieldregenrate = 1, shieldradius = 1, masscost = -1, buildcostmass = -1, rebuildmasscost = -1,
    massbuildcost = -1, repairmasscost = -1, masscosts = -1, energycost = -1, buildcostenergy = -1, powercost = -1,
    rebuildenergycost = -1, teleportflatenergycost = -1, chargecost = -1, powerbuildcost = -1, repairenergycost = -1,
    energycosts = -1, energycosttofire = -1, buildtime = -1, missilebuildtime = -1, builttime = -1, buildrate = 1,
    buildpower = 1, massproduction = 1, massgain = 1, energyproduction = 1, energyupkeep = -1, energymaintenance = -1,
    energyconsumption = -1, energymaintenanceconsumption = -1, energymaintenancecost = -1, powerdrain = -1,
    powerupkeepcost = -1, chargedrainrate = -1, energydrain = -1, shieldupkeep = -1, maintenancecost = -1, speed = 1,
    maxspeed = 1, maxspeedreverse = 1, underwaterspeed = 1, speedwhilesubmerged = 1, snipermodespeed = 1,
    snipemodespeed = 1, submergedspeed = 1, speedonwater = 1, waterspeed = 1, maxairspeed = 1, movementspeed = 1,
    visionradius = 1, watervisionradius = 1, radarradius = 1, radarrange = 1, sonarradius = 1, sonarrange = 1,
    omniradius = 1, omnirange = 1, dps = 1, combineddps = 1, overchargedps = 1, harmonicdepthchargedps = 1,
    dpswith4t3pgens = 1, damage = 1, additionaldamage = 1, damagepervolley = 1, flakdamage = 1, bolterdamage = 1,
    mainprojectiledamage = 1, childprojectiledamage = 1, damagepershot = 1, initialdamage = 1, torpedodamage = 1,
    gatlinggundamage = 1, bombdamage = 1, crashdamage = 1, deathweapondamage = 1, overchargedamage = 1,
    phasonbeamgeneratordamage = 1, gatlingplasmacannondamage = 1, heavysinnunthecannondamage = 1,
    oblivioncannondamage = 1, gausscannondamage = 1, damageradius = 1, aoe = 1, aadamageradius = 1,
    aaweapondamageradius = 1, aaweaponsdamageradius = 1, areaofeffect = 1, aaaoe = 1, damageradiusaoe = 1,
    crashaoe = 1, crashdamageradius = 1, crashareaofeffect = 1, deathweaponaoe = 1, deathweapondamageradius = 1,
    deathweaponareaofeffect = 1, range = 1, maxradius = 1, aamaxradius = 1, flakrange = 1, bolterrange = 1,
    boltersrange = 1, maximumfiringrange = 1, harmonicdepthchargemaxradius = 1, maxrange = 1, aarange = 1,
    eyeweaponrange = 1, leftarmrange = 1, rightarmrange = 1, minrange = -1, minimumrange = -1, minimalrange = -1,
    minimumfiringrange = -1, minradius = -1, rateoffire = 1, firerate = 1, rof = 1, antitorpedorateoffire = 1,
    torpedodefenserateoffire = 1, harmonicdepthchargerateoffire = 1, oblivioncannonrateoffire = 1, salvosize = 1,
    muzzlesalvosize = 1, torpedoespervolley = 1, salvodelay = false, dotpulses = false, dottime = false, reload = -1,
    reloadtime = -1, basereload = -1, rechargetime = -1, shieldrechargetime = -1, regenstarttime = -1,
    shieldregenstarttime = -1, teleportdelay = -1, weaponrepacktimeout = -1, muzzlechargedelay = -1,
    muzzlechargetime = -1, stealthwaittime = -1, targetcheckinterval = -1, overchargereloadtime = -1,
    antitorpedodefensereloadtime = -1, antitorpedoweaponreloadtime = -1, reloadtimeforalltorpedobombers = -1,
    buildtimewitht2suite = -1, buildtimewitht3suite = -1, unpackinganimation = -1, unpackinganimationtime = -1,
    unpackinganimationduration = -1, weaponunpacktimeout = -1, firingrandomness = -1,
    firingrandomnesswhilemoving = -1, firingrandomnesswhenmoving = -1, gatlinggunfiringrandomness = -1,
    fixedspreadradius = -1, veteranmassmult = -1, overspillmodifier = -1, overspilldamagemodifier = -1,
    damageoverspill = -1, breakoffdistance = -1, randombreakoffdistancemult = -1, maxsteerforce = 1, maxbrake = 1,
    sizex = -1, sizey = -1, sizez = -1, sizesphere = -1, hitbox = -1, hitboxsize = -1, hitboxradius = -1,
    hitboxwidth = -1, hitboxheight = -1, hitboxdepth = -1, collisionsizex = -1, collisionsizey = -1,
    collisionsizez = -1, collisionradius = -1, radarstealth = 1, sonarstealth = 1, radarstealthradius = 1,
    sonarstealthradius = 1, radarstealthfieldradius = 1, sonarstealthfieldradius = 1,
    radarandsonarstealthfieldradius = 1, fuelusetime = 1, fuelrechargerate = 1, muzzlevelocity = 1,
    gatlinggunmuzzlevelocity = 1, bulletspeed = 1, acceleration = 1, maxacceleration = 1, turnrate = 1, turnspeed = 1,
    combatturnspeed = 1, turretyawspeed = 1, turretpitchspeed = 1, turretturnrate = 1, boltersyawspeed = 1,
    thaucannonyawspeed = 1, aimspeed = 1, stunduration = 1, stuntime = 1, buildrange = 1, maxbuilddistance = 1,
    turretyawrange = 1, turretpitchrange = 1, energystorage = 1, massstorage = 1,
}

--- Times that are often written without their unit.
local SecondsLabels = {
    reload = true, reloadtime = true, basereload = true, rechargetime = true, shieldrechargetime = true,
    regenstarttime = true, shieldregenstarttime = true, teleportdelay = true, weaponrepacktimeout = true,
    muzzlechargedelay = true, muzzlechargetime = true, stealthwaittime = true, targetcheckinterval = true,
    overchargereloadtime = true, antitorpedodefensereloadtime = true, antitorpedoweaponreloadtime = true,
    reloadtimeforalltorpedobombers = true, buildtimewitht2suite = true, buildtimewitht3suite = true,
    unpackinganimation = true, unpackinganimationtime = true, unpackinganimationduration = true,
    weaponunpacktimeout = true, stunduration = true,
}

--- What can have the damage per second in brackets after it.
local DpsLabels = {
    damage = true, additionaldamage = true, damagepervolley = true, flakdamage = true, bolterdamage = true,
    mainprojectiledamage = true, childprojectiledamage = true, damagepershot = true, initialdamage = true,
    torpedodamage = true, gatlinggundamage = true, bombdamage = true, crashdamage = true, deathweapondamage = true,
    overchargedamage = true, phasonbeamgeneratordamage = true, gatlingplasmacannondamage = true,
    heavysinnunthecannondamage = true, oblivioncannondamage = true, gausscannondamage = true, rateoffire = true,
    firerate = true, rof = true, antitorpedorateoffire = true, torpedodefenserateoffire = true,
    harmonicdepthchargerateoffire = true, oblivioncannonrateoffire = true, reload = true, reloadtime = true,
    basereload = true, rechargetime = true, shieldrechargetime = true, regenstarttime = true,
    shieldregenstarttime = true, teleportdelay = true, weaponrepacktimeout = true, muzzlechargedelay = true,
    muzzlechargetime = true, stealthwaittime = true, targetcheckinterval = true, overchargereloadtime = true,
    antitorpedodefensereloadtime = true, antitorpedoweaponreloadtime = true, reloadtimeforalltorpedobombers = true,
    buildtimewitht2suite = true, buildtimewitht3suite = true, unpackinganimation = true,
    unpackinganimationtime = true, unpackinganimationduration = true, weaponunpacktimeout = true,
}

--- What can be a fraction, "10/45".
local FractionLabels = {
    rateoffire = true, firerate = true, rof = true, antitorpedorateoffire = true, torpedodefenserateoffire = true,
    harmonicdepthchargerateoffire = true, oblivioncannonrateoffire = true,
}

--- What can be a product, "5x2".
local SalvoLabels = {
    salvosize = true, muzzlesalvosize = true, torpedoespervolley = true,
}

--- What can have the energy per mass in brackets after it.
local EnergyCostLabels = {
    energycost = true, buildcostenergy = true, powercost = true, rebuildenergycost = true,
    teleportflatenergycost = true, chargecost = true, powerbuildcost = true, repairenergycost = true,
    energycosts = true, energycosttofire = true,
}

--- What can be a range, "2 - 3 s".
local UnpackingLabels = {
    unpackinganimation = true, unpackinganimationtime = true, unpackinganimationduration = true,
    weaponunpacktimeout = true,
}

--#endregion

-------------------------------------------------------------------------------
--#region Quantities

--- Units of values, and what they are counted in.
---@type table<string, { [1]: string, [2]: number }>
local Units = {
    [""] = { "", 1 }, ["k"] = { "", 1000 }, ["%"] = { "%", 1 },
    ["s"] = { "s", 1 }, ["sec"] = { "s", 1 }, ["secs"] = { "s", 1 }, ["second"] = { "s", 1 }, ["seconds"] = { "s", 1 },
    ["ms"] = { "s", 0.001 }, ["min"] = { "s", 60 }, ["mins"] = { "s", 60 }, ["minute"] = { "s", 60 }, ["minutes"] = { "s", 60 },
    ["m"] = { "mass", 1 }, ["mass"] = { "mass", 1 }, ["e"] = { "energy", 1 }, ["energy"] = { "energy", 1 }, ["hp"] = { "hp", 1 },
    ["e/s"] = { "energy/s", 1 }, ["energy/s"] = { "energy/s", 1 }, ["hp/s"] = { "hp/s", 1 },
    ["deg/s"] = { "deg/s", 1 }, ["degrees/s"] = { "deg/s", 1 }, ["°/s"] = { "deg/s", 1 },
}

---@class UICustomLobbyPatchQuantity
---@field Value number
---@field Unit string

---@param text string
---@return string
local function Trim(text)
    local _, _, trimmed = string.find(text, "^%s*(.-)%s*$")
    return trimmed
end

--- The number a text starts with, and the text after it. Thousands can be in groups: "1,000", "1 000" and "1.000.000".
---@param text string
---@return number | nil
---@return string | nil
local function TakeNumber(text)
    local _, signEnd, sign = string.find(text, "^([+-]?)")
    local rest = string.sub(text, signEnd + 1)
    local digits
    local _, stop, first = string.find(rest, "^(%d+)")
    if not stop then
        _, stop, digits = string.find(rest, "^(%.%d+)")
        if not stop then
            return nil
        end
    else
        digits = first
        if string.len(first) <= 3 then
            for _, separator in { "%.", ",", " " } do
                local grouped, place, groups = first, stop, 0
                while true do
                    local _, last, group = string.find(rest, "^" .. separator .. "(%d%d%d)", place + 1)
                    if not last or string.find(rest, "^%d", last + 1) then
                        break
                    end
                    grouped, place, groups = grouped .. group, last, groups + 1
                end
                -- with a single point it is a decimal one
                if groups >= (separator == "%." and 2 or 1) then
                    digits, stop = grouped, place
                    break
                end
            end
        end
        local _, last, fraction = string.find(rest, "^(%.%d+)", stop + 1)
        if last then
            digits, stop = digits .. fraction, last
        end
    end
    local value = tonumber(digits)
    return value and (sign == "-" and -value or value), string.sub(rest, stop + 1)
end

--- A text that is one value with its unit.
---@param text string
---@param allowFraction? boolean
---@return UICustomLobbyPatchQuantity | nil
local function Quantity(text, allowFraction)
    text = string.gsub(text, "\194\160", " ")
    text = string.gsub(text, "\226\128\175", " ")
    text = string.gsub(text, "\226\136\146", "-")
    text = string.gsub(Trim(text), "^~%s*", "")
    text = string.gsub(text, "^\226\137\136%s*", "")
    -- a percentage in brackets explains the value
    text = string.gsub(text, "%s*%([+-]?%d+%.?%d*%%%)$", "")

    local value, rest = TakeNumber(text)
    if not value then
        return nil
    end
    local _, _, below = string.find(rest, "^%s*/%s*([+-]?[%d.].*)$")
    if below then
        local divisor
        divisor, rest = TakeNumber(below)
        if not allowFraction or not divisor or divisor <= 0 then
            return nil
        end
        value = value / divisor
    end
    local unit = Units[string.lower(Trim(rest))]
    value = unit and value * unit[2]
    if not value or value < 0 then
        return nil
    end
    return { Value = value, Unit = unit[1] }
end

---@param text string
---@param label string
---@return UICustomLobbyPatchQuantity | nil
local function StatQuantity(text, label)
    local value = Quantity(text, FractionLabels[label])
    if value or not SalvoLabels[label] then
        return value
    end
    text = string.gsub(Trim(text), "\195\151", "x")
    local _, _, first, second = string.find(text, "^(%d+)%s*[xX*]%s*(%d+)$")
    return first and { Value = tonumber(first) * tonumber(second), Unit = "" } or nil
end

--- Whether two values are counted in the same, or in what is as good as the same for the label.
---@param before UICustomLobbyPatchQuantity
---@param after UICustomLobbyPatchQuantity
---@param label string
---@return boolean
local function Comparable(before, after, label)
    if before.Unit == after.Unit then
        return true
    end
    local function both(units)
        return units[before.Unit] and units[after.Unit]
    end
    if SecondsLabels[label] and both { [""] = true, ["s"] = true } then
        return true
    end
    -- a drain that is new is written "0 E -> 5000 E/s"
    return label == 'chargedrainrate' and (before.Value == 0 or after.Value == 0)
        and both { [""] = true, ["energy"] = true, ["energy/s"] = true } or false
end

--#endregion

-------------------------------------------------------------------------------
--#region Verdicts

---@param direction number | false | nil
---@param before number | nil
---@param after number | nil
---@return UICustomLobbyPatchVerdict | nil
local function Judge(direction, before, after)
    if not direction or not before or not after or before == after then
        return nil
    end
    return (after > before) == (direction == 1) and 'buff' or 'nerf'
end

--- The verdict of all that have one, if they agree.
---@param verdicts table<number, UICustomLobbyPatchVerdict | nil>
---@param count number
---@return UICustomLobbyPatchVerdict | nil
local function Unanimous(verdicts, count)
    local common
    for index = 1, count do
        local verdict = verdicts[index]
        if verdict and common and verdict ~= common then
            return nil
        end
        common = common or verdict
    end
    return common
end

--- Cuts a text at its first arrow, however it is written.
---@param text string
---@return string | nil before
---@return string | nil after
function SplitOnArrow(text)
    for _, arrow in { "-->", "\226\134\146", "->" } do
        local first, last = string.find(text, arrow, 1, true)
        if first then
            return Trim(string.sub(text, 1, first - 1)), Trim(string.sub(text, last + 1))
        end
    end
end

--- "500 E (100 E/s average)": the whole and its drain are two costs.
---@param change UICustomLobbyPatchChange
---@return UICustomLobbyPatchVerdict | nil
local function JudgeChargeCost(change)
    local function read(text)
        text = Trim(text)
        local _, _, whole, average = string.find(text, "^(.-)%s*%(([^()]*)%s+[aA]verage%)$")
        local cost = Quantity(whole or text)
        if not cost or (cost.Unit ~= "energy" and cost.Unit ~= "") then
            return nil
        end
        if not average then
            return cost.Value, cost.Value == 0 and 0 or nil
        end
        local drain = Quantity(average)
        if drain and drain.Unit == "energy/s" then
            return cost.Value, drain.Value
        end
    end
    local beforeCost, beforeDrain = read(change.Old)
    local afterCost, afterDrain = read(change.New)
    if not beforeDrain or not afterDrain then
        return nil
    end
    return Unanimous({ Judge(-1, beforeCost, afterCost), [2] = Judge(-1, beforeDrain, afterDrain) }, 2)
end

--- "3000 (10 -> 12 energy per mass)": the whole and what it costs for the mass.
---@param change UICustomLobbyPatchChange
---@return UICustomLobbyPatchVerdict | nil
local function JudgeEnergyPerMass(change)
    local _, _, cost, ratios = string.find(string.lower(Trim(change.New)), "^(.-)%s*%((.+)%s+energy%s+per%s+mass%)$")
    if not cost then
        return nil
    end
    local oldRatio, newRatio = SplitOnArrow(ratios)
    if not oldRatio then
        return nil
    end
    local before, after, ratioBefore, ratioAfter = Quantity(change.Old), Quantity(cost), Quantity(oldRatio), Quantity(newRatio)
    if not before or not after or before.Unit ~= after.Unit or (before.Unit ~= "" and before.Unit ~= "energy")
        or not ratioBefore or not ratioAfter or ratioBefore.Unit ~= "" or ratioAfter.Unit ~= ""
    then
        return nil
    end
    return Unanimous({ Judge(-1, before.Value, after.Value), [2] = Judge(-1, ratioBefore.Value, ratioAfter.Value) }, 2)
end

--- "0.3s per shot (1.2s per volley) (40% stun uptime)".
---@param change UICustomLobbyPatchChange
---@return UICustomLobbyPatchVerdict | nil
local function JudgeStun(change)
    local function read(text)
        local _, _, shot, volley, uptime = string.find(string.lower(Trim(text)),
            "^(.-)%s+per shot%s*%(([^()]-)%s+per volley%)%s*%(([^()]-)%s+stun uptime%)$")
        if not shot then
            return nil
        end
        local a, b, c = Quantity(shot), Quantity(volley), Quantity(uptime)
        if a and b and c and a.Unit == "s" and b.Unit == "s" and c.Unit == "%" then
            return { a.Value, b.Value, c.Value }
        end
    end
    local before, after = read(change.Old), read(change.New)
    if not before or not after then
        return nil
    end
    return Unanimous({ Judge(1, before[1], after[1]), [2] = Judge(1, before[2], after[2]), [3] = Judge(1, before[3], after[3]) }, 3)
end

--- "2.5 (approximately -30% dmg/area)".
---@param change UICustomLobbyPatchChange
---@return UICustomLobbyPatchVerdict | nil
local function JudgeSpread(change)
    local _, _, radius, density = string.find(string.lower(Trim(change.New)),
        "^(.-)%s*%(approximately%s+([+-]%d+%.?%d*)%%%s+dmg/area%)$")
    local before, after = Quantity(change.Old), radius and Quantity(radius)
    if not before or not after or before.Unit ~= after.Unit then
        return nil
    end
    return Unanimous({ Judge(-1, before.Value, after.Value), [2] = Judge(1, 0, tonumber(density)) }, 2)
end

--- A range of seconds or a single time. Ranges that overlap have no verdict.
---@param change UICustomLobbyPatchChange
---@return UICustomLobbyPatchVerdict | nil
local function JudgeUnpackingTime(change)
    local function read(text)
        local single = Quantity(text)
        if single then
            if single.Unit == "s" or single.Unit == "" then
                return single.Value, single.Value
            end
            return nil
        end
        text = string.gsub(Trim(text), "\226\128\147", "-")
        local _, _, low, high, unit = string.find(text, "^([%d.,]+)%s*%-%s*([%d.,]+)%s*(%a*)$")
        local first, last = low and Quantity(low .. " " .. unit), high and Quantity(high .. " " .. unit)
        if first and last and (first.Unit == "s" or first.Unit == "") and first.Value <= last.Value then
            return first.Value, last.Value
        end
    end
    local beforeLow, beforeHigh = read(change.Old)
    local afterLow, afterHigh = read(change.New)
    if not beforeLow or not afterLow then
        return nil
    end
    return afterLow > beforeHigh and 'nerf' or afterHigh < beforeLow and 'buff' or nil
end

--- "100 (50 DPS)": the value and the damage per second have to agree.
---@param change UICustomLobbyPatchChange
---@param label string
---@param direction number
---@param impliedDps boolean        # the label says that the brackets are the DPS
---@return UICustomLobbyPatchVerdict | nil
local function JudgeDps(change, label, direction, impliedDps)
    local function split(text)
        local _, _, value, brackets = string.find(Trim(text), "^(.-)%s*%(([^()]+)%)$")
        if value and value ~= "" then
            return value, brackets
        end
    end
    local function dps(text)
        text = string.lower(string.gsub(Trim(text), "\195\151", "x"))
        local _, _, explicit, times = string.find(text, "^(.-)%s+dps%s*x?%s*(%d*)$")
        local value = explicit and Quantity(explicit) or not explicit and impliedDps and Quantity(text)
        if value and value.Unit == "" then
            return value.Value * (tonumber(times or "") or 1)
        end
    end
    local oldValue, oldBrackets = split(change.Old)
    local newValue, newBrackets = split(change.New)
    if not newValue then
        return nil
    end
    local before, after = StatQuantity(oldValue or change.Old, label), StatQuantity(newValue, label)
    if not before or not after or not Comparable(before, after, label) then
        return nil
    end
    local beforeDps, afterDps
    if oldValue then
        beforeDps, afterDps = dps(oldBrackets), dps(newBrackets)
    else
        -- both after the new value: "64 -> 57 (DPS 256 -> 228)"
        local _, _, pair = string.find(string.lower(Trim(newBrackets)), "^dps%s*:?%s*(.+)$")
        local first, last = SplitOnArrow(pair or "")
        local firstValue, lastValue = first and Quantity(first), last and Quantity(last)
        beforeDps = firstValue and firstValue.Unit == "" and firstValue.Value
        afterDps = lastValue and lastValue.Unit == "" and lastValue.Value
    end
    if not beforeDps or not afterDps then
        return nil
    end
    return Unanimous({ Judge(direction, before.Value, after.Value), [2] = Judge(1, beforeDps, afterDps) }, 2)
end

---@param label string
---@return string
local function NormalizeLabel(label)
    return (string.gsub(string.lower(label), "[^a-z0-9]", ""))
end

local FactionStats = { hp = 'maxhealth', regen = 'regenrate', hpregeneration = 'regenrate' }

--- Whether a change is good or bad for the unit. Nil if it is neither, or can't be told.
---@param change UICustomLobbyPatchChange
---@param context? string       # the point above it, which can name the stat where the change names a unit
---@return UICustomLobbyPatchVerdict | nil
function GetVerdict(change, context)
    local lowered = string.lower(change.Label)
    local impliedDps = string.find(lowered, "%(%s*dps%s*%)%s*$") and true or false
    lowered = string.gsub(lowered, "%(%s*dps%s*%)%s*$", "")
    lowered = string.gsub(lowered, "%(%s*x%d+%s*%)%s*$", "")
    local label = NormalizeLabel(lowered)
    if string.find(label, "^stundurationagainst.") then
        label = 'stunduration'
    end
    for _, faction in { 'uef', 'cybran', 'aeon', 'seraphim', 'sera' } do
        local _, _, stat = string.find(label, "^" .. faction .. "(.+)$")
        label = stat and FactionStats[stat] or label
    end
    if string.find(label, "^veteranlevel[1-5]regen$") then
        label = 'regenrate'
    elseif string.find(label, "^t[1-4]buildtime$") then
        label = 'buildtime'
    end

    if label == 'turretslavedtobody' or label == 'slavedtobody' then
        -- a turret that turns by itself doesn't need the unit to
        local before, after = string.lower(Trim(change.Old)), string.lower(Trim(change.New))
        if (before == 'true' and after == 'false') or (before == 'false' and after == 'true') then
            return after == 'true' and 'nerf' or 'buff'
        end
        return nil
    end

    if Directions[label] == nil and context then
        label = NormalizeLabel(context)
    end
    local direction = Directions[label]
    if not direction then
        return nil
    end
    local both = change.Old .. change.New
    local bracketed = string.find(both, "[()]")
    if label == 'chargecost' and bracketed then
        return JudgeChargeCost(change)
    elseif label == 'stunduration' and string.find(string.lower(both), "per shot") then
        return JudgeStun(change)
    elseif label == 'fixedspreadradius' and bracketed then
        return JudgeSpread(change)
    end

    local before, after = StatQuantity(change.Old, label), StatQuantity(change.New, label)
    if not before or not after then
        if EnergyCostLabels[label] then
            return JudgeEnergyPerMass(change)
        elseif UnpackingLabels[label] then
            return JudgeUnpackingTime(change)
        end
        return DpsLabels[label] and JudgeDps(change, label, direction, impliedDps) or nil
    end
    return Comparable(before, after, label) and Judge(direction, before.Value, after.Value) or nil
end

--#endregion
