-- lua/system/import.lua

local luft = require "./tests/packages/luft"
local Engine = StartEngine("user")

luft.describe("Import", function()
    luft.test("Runs a file once, in any case of its path", function()
        Engine.AddFile("/lua/test/counter.lua", "TestRuns = (rawget(_G, 'TestRuns') or 0) + 1 _G.TestRuns = TestRuns Name = 'x'")
        local module = import("/lua/test/counter.lua")
        luft.expect(import("/LUA/Test/Counter.lua") == module).to.equal(true)
        luft.expect(TestRuns).to.equal(1)
        luft.expect(module.Name).to.equal("x")
        luft.expect(rawget(_G, "Name")).to.be_nil()
    end)

    luft.test("Finds a path that is relative to the file", function()
        Engine.AddFile("/lua/test/relative.lua", "Name = import('../test/other.lua').Name")
        Engine.AddFile("/lua/test/other.lua", "Name = 'other'")
        luft.expect(import("/lua/test/relative.lua").Name).to.equal("other")
    end)

    luft.test("Allows files that import each other", function()
        Engine.AddFile("/lua/test/a.lua", "local B = import('/lua/test/b.lua') function Get() return B.Value end Value = 'a'")
        Engine.AddFile("/lua/test/b.lua", "local A = import('/lua/test/a.lua') function Get() return A.Value end Value = 'b'")
        luft.expect(import("/lua/test/a.lua").Get()).to.equal("b")
        luft.expect(import("/lua/test/b.lua").Get()).to.equal("a")
    end)

    luft.test("Waits with a lazy import until it is used", function()
        Engine.AddFile("/lua/test/lazy.lua", "_G.TestLazy = true Name = 'lazy'")
        local module = lazyimport("/lua/test/lazy.lua")
        luft.expect(rawget(_G, "TestLazy")).to.be_nil()
        luft.expect(module.Name).to.equal("lazy")
        luft.expect(TestLazy).to.equal(true)
    end)

    luft.test("Reports a name that the file doesn't define", function()
        Engine.AddFile("/lua/test/empty.lua", "")
        luft.expect((pcall(function() return import("/lua/test/empty.lua").Missing end))).to.equal(false)
    end)

    luft.test("Can be repeated after an error in the file", function()
        Engine.AddFile("/lua/test/broken.lua", "error('broken')")
        luft.expect((pcall(import, "/lua/test/broken.lua"))).to.equal(false)
        Engine.AddFile("/lua/test/broken.lua", "Name = 'fixed'")
        luft.expect(import("/lua/test/broken.lua").Name).to.equal("fixed")
    end)
end)
