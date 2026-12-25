-- lua/lazyvar.lua: the layout of the whole interface runs on these variables

local luft = require "./tests/packages/luft"
StartEngine("user")
local LazyVar = import("/lua/lazyvar.lua")

luft.describe("Lazy variables", function()
    luft.test("Hold a value", function()
        local variable = LazyVar.Create(5)
        luft.expect(variable()).to.equal(5)
        variable:Set(10)
        luft.expect(variable()).to.equal(10)
    end)

    luft.test("Are zero without a value", function()
        luft.expect(LazyVar.Create()()).to.equal(0)
    end)

    luft.test("Are only computed when something that they use changed", function()
        local width = LazyVar.Create(10)
        local calls = 0
        local double = LazyVar.Create()
        double:Set(function()
            calls = calls + 1
            return width() * 2
        end)
        luft.expect(calls).to.equal(0)
        luft.expect(double()).to.equal(20)
        luft.expect(double()).to.equal(20)
        luft.expect(calls).to.equal(1)
        width:Set(20)
        luft.expect(calls).to.equal(1)
        luft.expect(double()).to.equal(40)
        luft.expect(calls).to.equal(2)
    end)

    luft.test("Forget what an earlier function used", function()
        local first, second = LazyVar.Create(1), LazyVar.Create(2)
        local variable = LazyVar.Create()
        variable:Set(function() return first() end)
        luft.expect(variable()).to.equal(1)
        variable:Set(function() return second() end)
        luft.expect(variable()).to.equal(2)
        local calls = 0
        variable.OnDirty = function() calls = calls + 1 end
        first:Set(3)
        luft.expect(calls).to.equal(0)
        second:Set(4)
        luft.expect(calls).to.equal(1)
        luft.expect(variable()).to.equal(4)
    end)

    luft.test("Tell that a chain of variables changed", function()
        local a, b, c = LazyVar.Create(1), LazyVar.Create(), LazyVar.Create()
        b:Set(function() return a() + 1 end)
        c:Set(function() return b() + 1 end)
        luft.expect(c()).to.equal(3)
        local seen
        c.OnDirty = function(self) seen = self() end
        a:Set(10)
        luft.expect(seen).to.equal(12)
    end)

    luft.test("Report variables that need each other", function()
        local a, b = LazyVar.Create(), LazyVar.Create()
        a:Set(function() return b() end)
        b:Set(function() return a() end)
        local ok, message = pcall(function() return a() end)
        luft.expect(ok).to.equal(false)
        if not string.find(message, "circular dependency", 1, true) then
            error(message)
        end
    end)
end)
