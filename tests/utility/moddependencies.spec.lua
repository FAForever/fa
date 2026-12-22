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

dofile "./lua/system/ModDependencies.lua"

--- Builds the mod table from `{ uid = { fields } }`.
local function Mods(definitions)
    for uid, mod in definitions do
        mod.uid = uid
        mod.name = mod.name or uid
    end
    return definitions
end

luft.describe("Mod dependencies", function()
    luft.test("an unknown mod has none", function()
        luft.expect(next(Resolve("x", Mods { }))).to.be(nil)
    end)

    luft.test("a required mod is found by its uid, and through another mod", function()
        local result = Resolve("a", Mods { a = { requires = { "b" } }, b = { requires = { "c" } }, c = {}, d = {} })
        luft.expect(result.requires).to.equal { b = true, c = true }
        luft.expect(result.missing).to.be(nil)
        luft.expect(result.conflicts).to.be(nil)
    end)

    luft.test("the newest installed version stands in for a missing one", function()
        local result = Resolve("a", Mods {
            a = { requires = { "b1" }, requiresNames = { b1 = "Mod B" } },
            b2 = { name = "mod b", version = 2 }, b3 = { name = "Mod B", version = 3 },
        })
        luft.expect(result.requires).to.equal { b3 = true }
        luft.expect(result.substitutes).to.equal { b1 = "b3" }
        luft.expect(result.missing).to.be(nil)
        luft.expect(result.conflicts).to.equal { b2 = true }
    end)

    luft.test("a mod nothing can stand in for is missing, by name if it has one", function()
        local result = Resolve("a", Mods { a = { requires = { "b1", "c1" }, requiresNames = { b1 = "Mod B" } } })
        luft.expect(result.missing).to.equal { b1 = "Mod B", c1 = "c1" }
    end)

    luft.test("mods that require each other don't loop or require themselves", function()
        local mods = Mods { a = { requires = { "b" } }, b = { requires = { "a" } } }
        luft.expect(Resolve("a", mods).requires).to.equal { b = true }
        luft.expect(Resolve("b", mods).requires).to.equal { a = true }
    end)

    luft.test("a conflict counts from either side, and from a required mod", function()
        local mods = Mods { a = { requires = { "b" } }, b = { conflicts = { "c" } }, c = {}, d = { conflicts = { "a" } } }
        luft.expect(Resolve("a", mods).conflicts).to.equal { c = true, d = true }
        luft.expect(Resolve("c", mods).conflicts).to.equal { b = true }
    end)

    luft.test("an exclusive mod keeps what it requires", function()
        local result = Resolve("a", Mods { a = { exclusive = true, requires = { "b" } }, b = {}, c = {} })
        luft.expect(result.conflicts).to.equal { c = true }
    end)
end)
