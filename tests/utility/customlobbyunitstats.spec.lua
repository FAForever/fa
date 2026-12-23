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

local luft = require "./tests/packages/luft"

LOC = function(text) return (string.gsub(text, "^<LOC [^>]*>", "")) end
__moduleinfo = {}

dofile "./lua/ui/lobby/customlobby/unitselect/CustomLobbyUnitStats.lua"

--- Weapons and the damage per second the unit database's own tests expect of them:
--- https://github.com/FAForever/etfreeman-db, src/__tests__/utils/dpsCalculator.spec.js
local Reference = {
    { "mantis (URL0107)", 26.67, 1,
        { Damage = 8, RateOfFire = 3.3333333333333335, RackBones = { { MuzzleBones = {"Turret_Muzzle_01"} }, { MuzzleBones = {"Turret_Muzzle_02"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 1 } },
    { "Exodus Class (UAS0201) - Oblivion Cannon", 212, 1,
        { Damage = 1060, DamageRadius = 1.4, RateOfFire = 0.2, RackBones = { { MuzzleBones = {"Turret_Front_Muzzle"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 1, MuzzleChargeDelay = 0.1 } },
    { "Uashavoh (XSS0201) - Front Ultrachromatic Beam Generator", 123.75, 1,
        { Damage = 45, DamageRadius = 1, BeamLifetime = 1, RateOfFire = 0.25, RackBones = { { MuzzleBones = {"Turret_Front_Muzzle"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 1 } },
    { "Uashavoh (XSS0201) - Rear Ultrachromatic Beam Generator", 71.5, 1,
        { Damage = 26, DamageRadius = 1, BeamLifetime = 1, RateOfFire = 0.25, RackBones = { { MuzzleBones = {"Turret_Rear_Muzzle"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 1 } },
    { "Valiant Class (UES0201) - Gauss Cannon", 152.5, 1,
        { Damage = 305, DamageRadius = 1, RateOfFire = 0.25, RackBones = { { MuzzleBones = {"Front_Turret01_Muzzle01"} }, { MuzzleBones = {"Front_Turret01_Muzzle02"} } }, RackFireTogether = true, RackSalvoSize = 1, MuzzleSalvoSize = 1 } },
    { "Cooper (XES0102) - Angler Torpedo", 100, 1,
        { Damage = 80, RateOfFire = 0.3125, RackBones = { { MuzzleBones = {"Projectile01"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 4, MuzzleSalvoDelay = 0.4 } },
    { "Vesper (XAS0204) - Chrono Torpedo", 90, 1,
        { Damage = 90, RateOfFire = 0.25, RackBones = { { MuzzleBones = {"Projectile_Front_Right", "Projectile_Front_Left"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 4, MuzzleSalvoDelay = 0.4 } },
    { "Lobo (UEL0103) - Fragmentation Artillery", 60.24, 5,
        { Damage = 100, DamageRadius = 1, RateOfFire = 0.12048192771084337, RackBones = { { MuzzleBones = {"Turret_Muzzle"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 1 } },
    { "Zthuee (XSL0103) - Thuntho Artillery Cannon", 77.59, 5,
        { Damage = 45, DamageRadius = 1.5, RateOfFire = 0.3448275862068966, RackBones = { { MuzzleBones = {"Turret_Muzzle"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 1 } },
    { "Wailer (XRA0305) - Disintegrator Pulse Laser", 233.33, 1,
        { Damage = 140, RateOfFire = 1.6666666666666667, RackBones = { { MuzzleBones = {"Turret_Down_Muzzle_01"} }, { MuzzleBones = {"Turret_Down_Muzzle_02"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 1 } },
    { "Zeus (URA0103) - Neutron Cluster Bomb", 60, 1,
        { Damage = 50, DamageRadius = 3, RateOfFire = 0.2, RackBones = { { MuzzleBones = {"Muzzle_L03", "Muzzle_R03", "Muzzle_L02", "Muzzle_R02", "Muzzle_L01", "Muzzle_R01"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 6, MuzzleSalvoDelay = 0.2 } },
    { "Shimmer (UAA0103) - Graviton Bomb", 40, 1,
        { Damage = 200, DamageRadius = 4, RateOfFire = 0.2, RackBones = { { MuzzleBones = {"UAA0103"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 1 } },
    { "Sinnve (XSA0103) - Othe Tactical Bomb", 50, 1,
        { Damage = 250, DamageRadius = 4, RateOfFire = 0.2, RackBones = { { MuzzleBones = {"Center_Projectile"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 1 } },
    { "Bouncer (DRLK001) - Nanodart Launcher", 235.29, 1,
        { Damage = 100, DamageRadius = 1.5, RateOfFire = 1.6666666666666667, RackBones = { { MuzzleBones = {"Turret_Muzzle_01", "Turret_Muzzle_04"} }, { MuzzleBones = {"Turret_Muzzle_02", "Turret_Muzzle_05"} }, { MuzzleBones = {"Turret_Muzzle_03", "Turret_Muzzle_06"} }, { MuzzleBones = {"Turret_Muzzle_01", "Turret_Muzzle_04"} }, { MuzzleBones = {"Turret_Muzzle_02", "Turret_Muzzle_05"} }, { MuzzleBones = {"Turret_Muzzle_03", "Turret_Muzzle_06"} } }, RackSalvoSize = 1, RackSalvoReloadTime = 2, MuzzleSalvoSize = 2 } },
    { "Uyanah (DSLK004) - Lightning Projector", 274.51, 1,
        { Damage = 200, DamageRadius = 1, BeamLifetime = 0.6, RateOfFire = 1, RackBones = { { MuzzleBones = {"muzzle01"} } }, RackSalvoSize = 1, RackSalvoReloadTime = 5, MuzzleSalvoSize = 1 } },
    { "Uosthu (XSB2205) - Heavy Cavitation Torpedo Cluster", 181.5, 1,
        { Damage = 242, RateOfFire = 0.25, RackBones = { { MuzzleBones = {"Muzzle01", "Muzzle02", "Muzzle03"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 3, MuzzleSalvoDelay = 0.3 } },
    { "Solace (XAA0306) - Torpedo Cluster", 500, 1,
        { Damage = 1000, RateOfFire = 0.1, RackBones = { { MuzzleBones = {"Torpedo_Muzzle"} } }, RackSalvoSize = 2, MuzzleSalvoSize = 5, MuzzleSalvoDelay = 0.2 } },
    { "Serenity (UAL0304) - Sonance Artillery", 71.25, 1,
        { Damage = 95, DamageRadius = 3, DoTTime = 4.2, DoTPulses = 15, RateOfFire = 0.05, RackBones = { { MuzzleBones = {"Turret_Muzzle"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 1 } },
    { "Janus (DEA0202) - Napalm Carpet Bomb", 160, 1,
        { Damage = 6, DamageRadius = 3, InitialDamage = 20, DoTTime = 5.4, DoTPulses = 10, RateOfFire = 0.1, RackBones = { { MuzzleBones = {"Rear_Bomb", "Left_Wing_Bomb", "Right_Wing_Bomb"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 20, MuzzleSalvoDelay = 0.1 } },
    { "Scorcher (UEA0103) - Napalm Carpet Bomb", 70, 1,
        { Damage = 4.5, DamageRadius = 3, InitialDamage = 42.5, DoTTime = 3.6, DoTPulses = 10, RateOfFire = 0.2, RackBones = { { MuzzleBones = {"Projectile"} } }, RackSalvoSize = 1, MuzzleSalvoSize = 4, MuzzleSalvoDelay = 0.2 } },
    { "Continental (XEA0306) - Flayer SAM rack-cycle wrap", 57.14, 1,
        { Damage = 20, RateOfFire = 3.3333333333333335, RackBones = {{ MuzzleBones = {"M1"} }, { MuzzleBones = {"M2"} }, { MuzzleBones = {"M3"} }, { MuzzleBones = {"M4"} }, { MuzzleBones = {"M5"} }, { MuzzleBones = {"M6"} }}, RackSalvoSize = 1, RackSalvoChargeTime = 0.2, MuzzleSalvoSize = 1 } },
}

local function Near(a, b)
    return math.abs(a - b) < 0.05
end

local function Section(description, title)
    for _, section in description.Sections do
        if section.Title == title then
            return section
        end
    end
end

local function Stat(section, label)
    for _, stat in section and section.Stats or {} do
        if stat.Label == label then
            return stat.Value
        end
    end
end

luft.describe("Unit stats", function()
    luft.describe("Damage per second matches the unit database", function()
        for _, entry in Reference do
            local case = entry
            luft.test(case[1], function()
                luft.expect(Near(DamagePerSecond(case[4], case[3], false), case[2])).to.be(true)
            end)
        end
    end)

    luft.test("damage over time", function()
        local first = DamageOverTime { Damage = 9900, InitialDamage = 1100, DoTPulses = 1, DoTTime = 2.6, DoTDelayFirstPulse = true }
        luft.expect(first).to.equal { Instant = 1100, Total = 9900, Ticks = 1, Interval = 2.6 }
        luft.expect(DamageOverTime { Damage = 575, DoTPulses = 5, DoTTime = 0.8 }).to.equal { Instant = 575, Total = 2300, Ticks = 4, Interval = 0.2 }
        luft.expect(DamageOverTime { Damage = 100, DoTPulses = 1, DoTTime = 2 }).to.be(nil)
    end)

    luft.test("numbers", function()
        luft.expect(FormatNumber(12345.25)).to.be("12 345.25")
        luft.expect(FormatNumber(0.15)).to.be("0.15")
        luft.expect(FormatNumber(-1000)).to.be("-1 000")
        luft.expect(FormatNumber(999.999)).to.be("1 000")
        luft.expect(FormatShort(12000)).to.be("12K")
        luft.expect(FormatShort(12345)).to.be("12345")
        luft.expect(FormatCost(56)).to.be("56")
        luft.expect(FormatCost(1950)).to.be("1 950")
        luft.expect(FormatCost(3600)).to.be("3.6k")
        luft.expect(FormatCost(46875)).to.be("46 875")
        luft.expect(FormatCost(1764000)).to.be("1.764M")
    end)

    luft.test("a unit", function()
        local bp = {
            Tech = "T1", Faction = "CYBRAN", Description = "<LOC x>Assault Bot",
            CategoriesHash = { TECH1 = true, LAND = true },
            General = { UnitName = "<LOC y>Mantis", Icon = "land" },
            Economy = { BuildCostMass = 54, BuildCostEnergy = 280, BuildTime = 270, BuildRate = 5 },
            Defense = { Health = 270 }, Physics = { MaxSpeed = 3.6, WaterSpeedMultiplier = 0.5 },
            Wreckage = { MassMult = 0.9, HealthMult = 0.9 },
            Weapon = {
                { DisplayName = "Pulse", WeaponCategory = "Direct Fire", Damage = 10, RateOfFire = 1, MaxRadius = 18,
                    RackBones = { { MuzzleBones = { "a" } } } },
                { DisplayName = "Pulse", WeaponCategory = "Direct Fire", Damage = 10, RateOfFire = 1, MaxRadius = 18,
                    RackBones = { { MuzzleBones = { "b" } } } },
                { DisplayName = "Dummy", WeaponCategory = "Direct Fire", Damage = 0, RateOfFire = 1 },
            },
        }
        local result = Describe(bp, {})
        luft.expect(result.Name).to.be("Mantis")
        luft.expect(result.Title).to.be("T1 Assault Bot")
        luft.expect(result.Health.Text).to.be("270 HP")
        luft.expect(result.Health.PerMass).to.be("5 / mass")
        luft.expect(result.Shield).to.be(nil)

        local offense = Section(result, "Offense")
        luft.expect(offense.Columns).to.equal { "type", "DPS", "DPS\nmass", "range", "cycle" }
        luft.expect(offense.Rows[1].Cells).to.equal { "Direct", "20", "0.37", "18", "20 dmg\nevery 1s" }
        luft.expect(offense.Rows[2].Cells[1]).to.be("2x Pulse")
        luft.expect(table.getn(offense.Rows)).to.be(2)

        luft.expect(Stat(Section(result, "Economy"), "Build rate")).to.be("5")
        luft.expect(Stat(Section(result, "Physics"), "Speed in water")).to.be("0.9")
        luft.expect(Stat(Section(result, "Veterancy"), "Mass to kill / lvl")).to.be("108")
        luft.expect(Stat(Section(result, "Wreckage"), "Mass")).to.be("44")
        luft.expect(Section(result, "Transport")).to.be(nil)
    end)

    luft.test("upgrades come after the one they need", function()
        local result = Describe({ Enhancements = {
            Slots = {},
            A = { Name = "Second", Slot = "Back", Prerequisite = "B", NewHealth = 100 },
            B = { Name = "First", Slot = "Back" },
            BRemove = { Name = "Remove", Slot = "Back", RemoveEnhancements = { "B" } },
        } }, {})
        local upgrades = Section(result, "Back upgrades").Upgrades
        luft.expect(table.getn(upgrades)).to.be(2)
        luft.expect(upgrades[1].Cost.Name).to.be("First")
        luft.expect(upgrades[2].Stats).to.equal { { Label = "Added health", Value = "100" } }
    end)
end)
