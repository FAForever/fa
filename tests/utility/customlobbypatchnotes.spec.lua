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

--- Loads a module of the lobby into a table of its own, as the game does.
local function Load(file)
    local module = setmetatable({}, { __index = _G })
    local chunk = assert(loadfile("./lua/ui/lobby/customlobby/patchnotes/" .. file))
    setfenv(chunk, module)
    chunk()
    return module
end

local Verdict = Load("CustomLobbyPatchVerdict.lua")
import = function() return Verdict end
local Parser = Load("CustomLobbyPatchParser.lua")

luft.describe("Verdicts on changes of the patchnotes", function()
    -- the FAF client says the same to all of these
    local cases = {
        { "Health", "500", "600", 'buff' },
        { "Health", "500", "500", nil },
        { "Mass cost", "1,000", "900", 'buff' },
        { "Energy cost", "1 000", "1 200", 'nerf' },
        { "Build time", "880", "1050", 'nerf' },
        { "Rate of fire", "10/45", "10/50", 'nerf' },
        { "Reload time", "5 seconds", "7.5", 'nerf' },
        { "Salvo size", "5x2", "6x2", 'buff' },
        { "Damage", "64", "57 (DPS 256 -> 228)", 'nerf' },
        { "Damage", "100 (50 DPS)", "110 (45 DPS)", nil },
        { "UEF HP", "100", "120", 'buff' },
        { "Turret slaved to body", "true", "false", 'buff' },
        { "Water speed", "2.7", "~3.24", 'buff' },
        { "Damage", "1000", "1000 over 9.5 seconds", nil },
        { "Salvo delay", "1", "2", nil },
        { "Whatever this is", "1", "2", nil },
    }
    for _, case in ipairs(cases) do
        luft.test(case[1] .. ": " .. case[2] .. " -> " .. case[3], function()
            luft.expect(Verdict.GetVerdict({ Label = case[1], Old = case[2], New = case[3] })).to.equal(case[4])
        end)
    end

    luft.test("the point above names the stat of an unknown label", function()
        luft.expect(Verdict.GetVerdict({ Label = "Ascendant", Old = "2.7", New = "3.24" }, "Water speed:")).to.equal('buff')
    end)
end)

luft.describe("Parsing the patchnotes", function()
    luft.test("a unit in the website's tags, its text and its changes", function()
        local blocks = Parser.Parse {
            "{% unit DAA0206 %} Mercy {% endunit %} Allow Mercy to function in combination with aircraft carriers (#7135),",
            "and more.",
            "",
            "- Water speed:",
            "  - Mercy: 2.7 -> 3.24",
            "  - HP: 72 -> 18",
        }
        luft.expect(blocks[1].Kind).to.equal('unit')
        luft.expect(blocks[1].Text).to.equal("Mercy")
        luft.expect(blocks[1].Units).to.equal({ "DAA0206" })
        luft.expect(blocks[2].Text).to.equal("Allow Mercy to function in combination with aircraft carriers (#7135), and more.")
        luft.expect(blocks[5].Indent).to.equal(2)
        luft.expect(blocks[5].Change).to.equal({ Label = "Mercy", Old = "2.7", New = "3.24" })
        luft.expect(blocks[5].Verdict).to.equal('buff')
        luft.expect(blocks[6].Verdict).to.equal('nerf')
    end)

    luft.test("a bold caption with the units' ids, and what is under it starts from the left", function()
        local blocks = Parser.Parse {
            "## Balance",
            "- (#1) A change:",
            "  - **Yathsou: T3 Submarine Hunter (XSS0304, DSLK004):**",
            "    - Health: 4000 --> 3600",
        }
        luft.expect(blocks[3].Text).to.equal("Yathsou: T3 Submarine Hunter")
        luft.expect(blocks[3].Units).to.equal({ "XSS0304", "DSLK004" })
        luft.expect(blocks[4].Indent).to.equal(1)
        luft.expect(blocks[4].Verdict).to.equal('nerf')
    end)

    luft.test("a caption that names a class of units", function()
        local blocks = Parser.Parse { "## Balance", "**All ACUs, as well as Aeon and Seraphim SACUs**", "- Cost: 1 -> 2" }
        luft.expect(blocks[2].Units).to.equal({ "UEL0001", "UAL0001", "URL0001", "XSL0001", "UAL0301", "XSL0301" })
        blocks = Parser.Parse { "## Balance", "**Aeon and Seraphim**", "- Cost: 1 -> 2" }
        luft.expect(blocks[2].Kind).to.equal('text')
    end)

    luft.test("prose with an arrow or a colon stays prose", function()
        local blocks = Parser.Parse { "- Crash damage 25 -> 200", "- See [here](https://example.com): it -> is", "- Note: nothing" }
        for _, block in ipairs(blocks) do
            luft.expect(block.Change).to.equal(false)
        end
    end)
end)
