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

__moduleinfo = {}

dofile "./lua/ui/lobby/customlobby/unitselect/CustomLobbyUnitCategories.lua"

--- A blueprint as the sorting reads it.
local function Unit(id, faction, description, categories)
    local hash = {}
    for _, category in categories do
        hash[category] = true
    end
    return { ID = id, Faction = faction, Description = description, General = { UnitName = "" }, Categories = categories, CategoriesHash = hash }
end

--- The ids a section shows, tier by tier and row by row.
local function IdsOf(section)
    local ids = {}
    for _, tier in section.Tiers do
        for _, faction in { "UEF", "CYBRAN", "AEON", "SERAPHIM", "NOMADS" } do
            for _, bp in tier.Rows[faction] or {} do
                table.insert(ids, tier.Tech .. ":" .. bp.ID)
            end
        end
    end
    return table.concat(ids, " ")
end

luft.describe("Custom lobby unit categories", function()
    local units = {
        Unit("URL0107", "CYBRAN", "<LOC url0107_desc>Assault Bot", { "LAND", "MOBILE", "TECH1" }),
        Unit("UEL0201", "UEF", "<LOC uel0201_desc>Medium Tank", { "LAND", "MOBILE", "TECH1" }),
        Unit("UEL0307", "UEF", "<LOC uel0307_desc>Mobile Shield Generator", { "LAND", "MOBILE", "SHIELD", "TECH2" }),
        Unit("UEB0301", "UEF", "<LOC ueb0301_desc>Land Factory HQ", { "FACTORY", "LAND", "STRUCTURE", "TECH3" }),
        Unit("XSB2302", "SERAPHIM", "<LOC xsb2302_desc>Heavy Artillery Installation", { "ARTILLERY", "STRUCTURE", "TECH3" }),
        Unit("UAL0401", "AEON", "<LOC ual0401_desc>Experimental Assault Bot", { "EXPERIMENTAL", "LAND", "MOBILE" }),
        Unit("ZZZ0001", "UEF", "Thing Of A Mod", { "MOBILE", "LAND", "TECH1" }),
    }

    luft.test("Units stand in the database's sections, by tech and faction", function()
        local ids = {}
        for _, section in BuildSections(units) do
            ids[section.Name] = IdsOf(section)
        end
        luft.expect(ids["Land"]).to.equal("T1:UEL0201 T1:URL0107 T2:UEL0307")
        luft.expect(ids["Experimental"]).to.equal("EXP:UAL0401")
        luft.expect(ids["Structures - Factories"]).to.equal("T3:UEB0301")
        luft.expect(ids["Structures - Weapons"]).to.equal("T3:XSB2302")
    end)

    luft.test("What the database doesn't know comes last, and nothing is lost", function()
        local sections = BuildSections(units)
        local count = 0
        for _, section in sections do
            for _, tier in section.Tiers do
                for _, row in tier.Rows do
                    count = count + table.getn(row)
                end
            end
        end
        luft.expect(count).to.equal(table.getn(units))
        luft.expect(IdsOf(sections[table.getn(sections)])).to.equal("T1:ZZZ0001")
    end)

    luft.test("A unit's kind, tech and headquarters", function()
        luft.expect(KindOf(units[1])).to.equal("Land")
        luft.expect(KindOf(units[4])).to.equal("Base")
        luft.expect(TechOf(units[6])).to.equal("EXP")
        luft.expect(IsHeadquarters(units[4])).to.equal(true)
        luft.expect(IsHeadquarters(units[1])).to.equal(false)
    end)

    luft.test("Units of the campaign aren't shown", function()
        luft.expect(IsShown(units[1])).to.equal(true)
        luft.expect(IsShown(Unit("OPC1001", "UEF", "", { "OPERATION", "STRUCTURE" }))).to.equal(false)
    end)
end)
