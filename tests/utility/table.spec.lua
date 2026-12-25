-- Test framework
local luft = require "./tests/packages/luft"

-- `utils.lua` reads the metatable of an engine vector when it loads
Vector2 = function(x, y) return setmetatable({ x, y }, {}) end

-- These functions are imported to the global scope in globalInit
require "./lua/system/utils.lua"

-- `repr.lua` replaces the `repr` that luft uses for its messages
local luftRepr = repr
-- The real sizes differ between interpreters
debug.allocatedsize = function() return 0 end
require "./lua/system/repr.lua"
repr = luftRepr

luft.describe("Utils", function()
    luft.describe("table.diff", function()
        luft.test("Equal tables", function()
            luft.expect(table.diff({}, {})).to.equal({})
            luft.expect(table.diff({ 1, a = { b = false } }, { 1, a = { b = false } })).to.equal({})
        end)

        luft.test("Same table", function()
            local t = { 1, 2 }
            luft.expect(table.diff(t, t)).to.equal({})
        end)

        luft.test("Changed value", function()
            luft.expect(table.diff({ a = 1 }, { a = 2 }))
                .to.equal({ { path = { "a" }, left = 1, right = 2 } })
        end)

        luft.test("Added and removed keys", function()
            luft.expect(table.diff({}, { a = 1 }))
                .to.equal({ { path = { "a" }, right = 1 } })
            luft.expect(table.diff({ a = 1 }, {}))
                .to.equal({ { path = { "a" }, left = 1 } })
        end)

        luft.test("False is not nil", function()
            luft.expect(table.diff({ a = false }, {}))
                .to.equal({ { path = { "a" }, left = false } })
            luft.expect(table.diff({ a = false }, { a = true }))
                .to.equal({ { path = { "a" }, left = false, right = true } })
        end)

        luft.test("Strings are not numbers", function()
            luft.expect(table.diff({ "1" }, { 1 }))
                .to.equal({ { path = { 1 }, left = "1", right = 1 } })
        end)

        luft.test("Nested tables", function()
            luft.expect(table.diff({ a = { b = { c = 1 } } }, { a = { b = { c = 2 } } }))
                .to.equal({ { path = { "a", "b", "c" }, left = 1, right = 2 } })
        end)

        luft.test("Table against non-table", function()
            local sub = { 1 }
            luft.expect(table.diff({ a = sub }, { a = 1 }))
                .to.equal({ { path = { "a" }, left = sub, right = 1 } })
        end)

        luft.test("Non-table roots", function()
            luft.expect(table.diff(1, 1)).to.equal({})
            luft.expect(table.diff(1, 2)).to.equal({ { path = {}, left = 1, right = 2 } })
            luft.expect(table.diff(nil, {})).to.equal({ { path = {}, right = {} } })
        end)

        luft.test("Non-string keys", function()
            luft.expect(table.diff({ [true] = 1 }, { [true] = 2 }))
                .to.equal({ { path = { true }, left = 1, right = 2 } })
        end)

        luft.test("Cycles", function()
            local a = { n = 1 }
            a.self = a
            local b = { n = 2 }
            b.self = b
            luft.expect(table.diff(a, b)).to.equal({ { path = { "n" }, left = 1, right = 2 } })

            local c = {}
            c.self = c
            luft.expect(table.diff(c, { self = c })).to.equal({})
        end)

        luft.test("Shared tables are compared once", function()
            local function Chain(value)
                local t = { value = value }
                for _ = 1, 40 do t = { a = t, b = t } end
                return t
            end
            local diff = table.diff(Chain(1), Chain(2))
            luft.expect(table.getn(diff)).to.equal(1)
            luft.expect(table.getn(diff[1].path)).to.equal(41)

            local shared, changed = { x = 1 }, { x = 2 }
            luft.expect(table.diff({ a = { b = shared }, c = shared }, { a = { b = changed }, c = changed }))
                .to.equal({ { path = { "c", "x" }, left = 1, right = 2 } })
        end)

        luft.test("Deep nesting", function()
            local a, b = { value = 1 }, { value = 2 }
            for _ = 1, 20000 do a, b = { a }, { b } end
            luft.expect(table.getn(table.diff(a, b)[1].path)).to.equal(20001)
        end)

        luft.test("Ignores metatables", function()
            local proxy = setmetatable({}, { __index = { a = 1 } })
            luft.expect(table.diff(proxy, { a = 1 }))
                .to.equal({ { path = { "a" }, right = 1 } })
        end)
    end)

    luft.describe("reprdiff", function()
        luft.test("Equal tables", function()
            luft.expect(reprdiff({ a = 1 }, { a = 1 })).to.equal("")
        end)

        luft.test("Sorted like repr", function()
            luft.expect(reprdiff(
                { a = 1, b = { c = "x" }, [2] = true, z = 'say "hi"' },
                { a = 1, b = { c = "y" }, [1] = false, ["key with spaces"] = 0, z = 'say "hi!"' }
            )).to.equal(
                '+ [1] = false\n' ..
                '- [2] = true\n' ..
                '- b.c = "x"\n' ..
                '+ b.c = "y"\n' ..
                '+ ["key with spaces"] = 0\n' ..
                "- z = 'say \"hi\"'\n" ..
                "+ z = 'say \"hi!\"'"
            )
        end)

        luft.test("Keyword keys are quoted", function()
            luft.expect(reprdiff({ ["end"] = 1, ["continue"] = 1 }, {}))
                .to.equal('- ["continue"] = 1\n- ["end"] = 1')
        end)

        luft.test("Multi-line values keep the marker", function()
            local t = { 1 }
            luft.expect(reprdiff({}, { a = t }))
                .to.equal("+ a = { -- " .. tostring(t) .. " (0 bytes)\n+   1 }")
        end)

        luft.test("Multi-line keys keep the marker", function()
            local t = { 1 }
            luft.expect(reprdiff({ [t] = 1 }, {}))
                .to.equal("- [{ -- " .. tostring(t) .. " (0 bytes)\n-   1 }] = 1")
        end)

        luft.test("Line breaks in strings keep the marker", function()
            luft.expect(reprdiff({ a = "one\ntwo" }, { ["b\nc"] = 1 }))
                .to.equal('- a = "one\n- two"\n+ ["b\n+ c"] = 1')
        end)

        luft.test("Respects depth", function()
            local t = { { 1 } }
            luft.expect(reprdiff({}, { a = t }, { depth = 1 }))
                .to.equal("+ a = { -- " .. tostring(t) .. " (0 bytes)\n+   {...} -- " .. tostring(t[1]) .. " (0 bytes) }")
        end)

        luft.test("Non-table roots", function()
            luft.expect(reprdiff(1, "1")).to.equal('- 1\n+ "1"')
        end)
    end)
end)
