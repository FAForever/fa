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

-- How the units are sorted into boxes: the sections, tech levels and order of FAF's unit database
-- (https://unitdb.faforever.com, "View A"). The tables are the database's own, from
-- https://github.com/FAForever/etfreeman-db, src/stores/utils (MIT licence), so both show the same picture. Take
-- them over again when the database changes them.
--
-- Pure logic: it reads blueprints and builds tables, `CustomLobbyUnitBoard` draws them.

-------------------------------------------------------------------------------
--#region The database's tables

--- The units whose type is not simply their tech and description.
---@type table<string, string[]>
local TypeUnits = {
    ["T3 Land Factory"] = { "zeb9601" },
    ["Direct Fire Experimental"] = { "xnl0401", "uel0401", "ual0401", "xsl0401", "url0402", "xnl0402", "xrl0403" },
    ["Air Experimental"] = { "ura0401", "xrl0401", "uaa0310", "xsa0402", "xna0401" },
    ["Naval Experimental"] = { "ues0401", "uas0401" },
    ["Indirect Fire Experimental"] = { "ueb2401", "xnl0403", "url0401", "xsb2401", "xab2307" },
    ["Other Experimental"] = { "xab1401", "xea0002", "xeb2402", "xnb2302", "xno2302" },
    ["T1 Light Air Transport"] = { "xna0107" },
    ["T2 Gunship"] = { "xna0203" },
    ["T3 Engineering Drone"] = { "uea0003" },
    ["T1 Bot/Tank"] = { "uel0201", "url0107", "ual0201", "xsl0201", "xnl0201" },
    ["T1 Land Scout"] = { "xsl0101" },
    ["T1 Light Assault Bot"] = { "xnl0106" },
    ["T1 Mobile Light Artillery"] = { "xnl0103" },
    ["T2 Heavy Tank/Assault Bot"] = { "uel0202", "url0202", "ual0202", "xsl0202", "xnl0202" },
    ["T2 Bot"] = { "drl0204", "del0204" },
    ["T2 Hover/Amphibious Tank"] = { "uel0203", "xal0203", "xsl0203", "xnl0203", "url0203" },
    ["T3 Heavy Assault Bot/Tank"] = { "xel0305", "xrl0305", "ual0303", "xsl0303", "xnl0305" },
    ["T3 Assault Bot"] = { "uel0303", "url0303", "xnl0303" },
    ["T1 Mobile Anti-Air"] = { "uel0104", "url0104", "ual0104", "xsl0104" },
    ["T1 Anti-Air Turret"] = { "xsb2104" },
    ["T2 Anti-Air Flak Artillery"] = { "xnb2202" },
    ["T2 Mobile Anti-Air"] = { "url0205", "ual0205", "uel0205", "xsl0205", "xnl0205" },
    ["T3 Mobile Anti-Air"] = { "delk002", "dslk004", "drlk001", "dalk003", "xnl0302" },
    ["T1 Anti-Air Boat"] = { "uas0102", "xns0102" },
    ["T2 Submarine"] = { "xrs0204", "xas0204" },
    ["T1 Air Staging Facility"] = { "xsb5202" },
    ["T2 Torpedo Launcher"] = { "xnb2207" },
    ["T3 Anti-Air SAM Launcher"] = { "xsb2304" },
    ["T3 Omni Sensor Array"] = { "xsb3104" },
    ["T2 Shield Generator"] = { "xnb4202" },
    ["T3 Heavy Shield Generator"] = { "urb4207" },
    ["T3 Heavy/Anti-Air Gunship"] = { "uea0305", "xra0305", "xaa0305", "xna0305" },
}

--- The types of each section, without their tech.
---@type { [1]: string, [2]: string[] }[]
local SectionTypes = {
    { "Construction - Buildpower", {
        "Engineer", "Field Engineer", "Support Armored Command Unit", "Armored Command Unit",
        "ACU Engineering Drone", "Engineering Drone", "Engineering Station", "T3 Crab Egg (Engineer)",
    } },
    { "Land", {
        "Bot/Tank", "Light Assault Bot", "Mobile Light Artillery", "Tank Destroyer", "Mobile Anti-Air",
        "Land Scout", "Heavy Tank/Assault Bot", "Hover/Amphibious Tank", "EMP Tank", "Bot",
        "Mobile Missile Launcher", "Mobile Shield Generator", "Mobile Stealth Field System", "Mobile Bomb",
        "Heavy Assault Bot/Tank", "Assault Bot", "Sniper Bot", "Mobile Heavy Artillery", "Mobile Missile Platform",
        "Mobile Anti-Air", "Shield Disruptor", "Crab Egg",
    } },
    { "Air", {
        "Interceptor", "Attack Bomber", "Light Gunship", "Air Scout", "Light Air Transport", "Combat Fighter",
        "Fighter/Bomber", "Gunship", "Torpedo Bomber", "Guided Missile", "Air Transport",
        "Air Superiority Fighter", "Strategic Bomber", "Heavy/Anti-Air Gunship", "Spy Plane",
        "Heavy Air Transport",
    } },
    { "Naval", {
        "Attack Submarine", "Frigate", "Anti-Air Boat", "Submarine", "Destroyer", "Cruiser", "Torpedo Boat",
        "Anti-Submersible Boat", "Shield Boat", "Counter-Intelligence Boat", "Submarine Hunter", "Battleship",
        "Strategic Missile Submarine", "Tactical Submarine", "Aircraft Carrier", "Battlecruiser", "Missile Ship",
    } },
    { "Experimental", {
        "Direct Fire Experimental", "Air Experimental", "Naval Experimental", "Indirect Fire Experimental",
        "Other Experimental",
    } },
    { "Structures - Weapons", {
        "Point Defense", "Anti-Air Turret", "Torpedo Launcher", "Anti-Air Flak Artillery",
        "Artillery Installation", "Tactical Missile Launcher", "Tactical Missile Defense", "Heavy Point Defense",
        "Anti-Air SAM Launcher", "Torpedo Ambushing System", "Heavy Artillery Installation",
        "Rocket Artillery Installation", "Rapid-Fire Artillery Installation", "Strategic Missile Launcher",
        "Strategic Missile Defense",
    } },
    { "Structures - Support", {
        "Wall Section", "Air Staging Facility", "Shield Generator", "Stealth Shield Generator",
        "Heavy Shield Generator", "Heavy Stealth Shield Generator",
    } },
    { "Structures - Intelligence", {
        "Radar System", "Sonar System", "Stealth Field Generator", "Omni Sensor Array", "Sonar Platform",
        "Perimeter Monitoring System", "Quantum Optics Facility",
    } },
    { "Structures - Economy", {
        "Mass Extractor", "Power Generator", "Hydrocarbon Power Plant", "Energy Storage", "Mass Storage",
        "Mass Fabricator",
    } },
    { "Structures - Factories", {
        "Land Factory", "Air Factory", "Naval Factory", "Quantum Gateway",
    } },
}

--- Moves the units of a type back (or forth) in their row, which is otherwise in the order of the units' numbers.
---@type table<string, number>
local TypeOrder = {
    ["T2 Mobile Bomb"] = 1000,
    ["T1 Light Assault Bot"] = 100,
    ["T2 Bot"] = 1000,
    ["T3 Assault Bot"] = 2,
    ["T3 Heavy Assault Bot/Tank"] = -10,
    ["T3 Strategic Missile Defense"] = -1996,
    ["T1 Light Gunship"] = 10,
    ["T1 Anti-Air Boat"] = 500,
    ["T2 Torpedo Boat"] = 100,
    ["T3 Aircraft Carrier"] = 2,
    ["T3 Quantum Gateway"] = 10000,
    ["T1 Engineering Drone"] = 1000,
    ["T2 Engineer"] = -1000,
    ["T2 Field Engineer"] = -1000,
    ["T3 Engineering Station"] = 1000,
    ["T3 Engineering Drone"] = 1000,
    ["T3 Omni Sensor Array"] = -100000,
    ["Direct Fire Experimental"] = -1000,
    ["T3 Mobile Anti-Air"] = -1000,
    ["T2 Tactical Missile Launcher"] = -100,
    ["T3 Heavy Artillery Installation"] = -1000,
    ["T3 Anti-Air SAM Launcher"] = -10000,
}

--- The sections in the order they are looked at; `CustomLobbyUnitBoard` lines them up to fit.
local SectionOrder = {
    "Land", "Air", "Naval", "Construction - Buildpower", "Structures - Weapons", "Structures - Support",
    "Structures - Intelligence", "Structures - Economy", "Structures - Factories", "Experimental",
}

--- The section of whatever fits no other, which only units of mods do.
local Rest = "Other"

--- What the database leaves out: the units of the campaign and of the maps, and a few that nobody can build.
local HiddenCategories = {
    'OPERATION', 'CIVILIAN', 'CIVILLIAN', 'INSIGNIFICANTUNIT', 'UNTARGETABLE', 'UNSELECTABLE', 'TELEPORTBEACON',
}
local HiddenUnits = {
    srl0310 = true, xrb2309 = true, urb3103 = true, ueb5204 = true, urb5204 = true, uab5204 = true, uxl0021 = true,
    ueb5208 = true, zxa0002 = true,
}
--- Shown in spite of their categories: the satellites.
local ShownUnits = { xea0002 = true, xno2302 = true }

--- The factions from the top row down; one of a mod comes after them.
local FactionOrder = { UEF = 1, CYBRAN = 2, AEON = 3, SERAPHIM = 4, NOMADS = 5 }

local Techs = { TECH1 = 'T1', TECH2 = 'T2', TECH3 = 'T3', EXPERIMENTAL = 'EXP' }
TechOrder = { 'T1', 'T2', 'T3', 'EXP' }
KindOrder = { 'Base', 'Land', 'Air', 'Naval' }

--#endregion

local TypeOfUnit = {}
for type, units in TypeUnits do
    for _, id in units do
        TypeOfUnit[id] = type
    end
end

local SectionOfType = {}
for _, entry in SectionTypes do
    for _, type in entry[2] do
        SectionOfType[type] = entry[1]
    end
end

---@param bp table
---@param category string
---@return boolean
local function Has(bp, category)
    return bp.CategoriesHash[category] and true or false
end

--- The unit's English description, which the tables know it by.
---@param bp table
---@return string
local function DescriptionOf(bp)
    return (string.gsub(bp.Description or "", "^<LOC [^>]*>", ""))
end

---@param bp table
---@return 'T1' | 'T2' | 'T3' | 'EXP'
function TechOf(bp)
    -- the first one named counts; the Paragon has two
    for _, category in bp.Categories or {} do
        if Techs[category] then
            return Techs[category]
        end
    end
    return 'T1'
end

---@param bp table
---@return 'Base' | 'Land' | 'Air' | 'Naval' | false
function KindOf(bp)
    if Has(bp, 'MOBILE') then
        return Has(bp, 'AIR') and 'Air' or Has(bp, 'NAVAL') and 'Naval' or 'Land'
    end
    return Has(bp, 'STRUCTURE') and 'Base' or false
end

--- Whether the factory is one of those that unlock the next tech for the others.
---@param bp table
---@return boolean
function IsHeadquarters(bp)
    return string.find(DescriptionOf(bp), "HQ$") ~= nil
end

---@param bp table
---@return string
function TypeOf(bp)
    local description = DescriptionOf(bp)
    local tech = TechOf(bp)
    return TypeOfUnit[string.lower(bp.ID)]
        or (tech == 'EXP' and 'T4' or tech) .. " " .. (description == "" and "Unknown" or description)
end

---@param type string
---@return string
local function SectionOf(type)
    if SectionOfType[type] then
        return SectionOfType[type]
    end
    local plain = string.gsub(type, "^T[1234] ", "")
    plain = string.gsub(plain, "%(.*%)", "")
    plain = string.gsub(plain, "%sHQ$", "")
    plain = string.gsub(plain, "^%s*(.-)%s*$", "%1")
    return SectionOfType[plain] or Rest
end

--- Where the unit stands in its row.
---@param bp table
---@param type string
---@return number
local function OrderOf(bp, type)
    local _, _, number = string.find(string.sub(bp.ID, -4), "(%d+)$")
    return (tonumber(number) or 0)
        + (Has(bp, 'CRABEGG') and 10000 or 0)
        + (string.lower(bp.ID) == 'ueb2401' and 10000 or 0)
        + (TypeOrder[type] or 0)
end

--- Whether the unit is one a player could meet in a game.
---@param bp table
---@return boolean
function IsShown(bp)
    local id = string.lower(bp.ID)
    if ShownUnits[id] then
        return true
    end
    for _, category in HiddenCategories do
        if Has(bp, category) then
            return false
        end
    end
    return not HiddenUnits[id]
end

---@param name string
---@return number
function OrderOfFaction(name)
    return FactionOrder[name] or 100
end

---@class UICustomLobbyUnitTier
---@field Tech string
---@field Label? UnlocalizedString        # stands over its tiles
---@field Rows table<string, table[]>      # the blueprints by faction, in order

---@class UICustomLobbyUnitSection
---@field Name string
---@field Tiers UICustomLobbyUnitTier[]

--- Sorts units into the sections, each with its tech levels and in those a row per faction. Only what has units is
--- there.
---@param units table[]
---@return UICustomLobbyUnitSection[]
function BuildSections(units)
    local found = {}
    for index, bp in units do
        local type = TypeOf(bp)
        local section, tech = SectionOf(type), TechOf(bp)
        local tiers = found[section] or {}
        local rows = tiers[tech] or {}
        local row = rows[bp.Faction] or {}
        found[section], tiers[tech], rows[bp.Faction] = tiers, rows, row
        table.insert(row, { Unit = bp, Order = OrderOf(bp, type), Index = index })
    end

    local sections = {}
    local function add(name)
        local section = { Name = name, Tiers = {} }
        for _, tech in TechOrder do
            local rows = found[name][tech]
            if rows then
                for faction, row in rows do
                    table.sort(row, function(a, b)
                        if a.Order == b.Order then
                            return a.Index < b.Index
                        end
                        return a.Order < b.Order
                    end)
                    local sorted = {}
                    for position, entry in row do
                        sorted[position] = entry.Unit
                    end
                    rows[faction] = sorted
                end
                table.insert(section.Tiers, { Tech = tech, Rows = rows })
            end
        end
        table.insert(sections, section)
    end
    for _, name in SectionOrder do
        if found[name] then
            add(name)
        end
    end
    if found[Rest] then
        add(Rest)
    end
    return sections
end
