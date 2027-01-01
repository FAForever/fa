local luft = require "./tests/packages/luft"
local expect = luft.expect

local t = {}
local cyclic = {}
cyclic.self = cyclic
local function works() end
local function fails() error("on purpose") end

-- Each form with values that meet it and with values that don't. A form that accepts both tests nothing
local forms = {
    { "to.equal", function() expect(4).to.equal(4) end, function() expect(4).to.equal(5) end },
    { "to.equal, nil first", function() expect(nil).to.equal(nil) end, function() expect(nil).to.equal(12) end },
    { "to.equal, nil second", function() expect(nil).to.equal(nil) end, function() expect(12).to.equal(nil) end },
    { "to.equal, tables", function() expect({ 1, { 2 } }).to.equal({ 1, { 2 } }) end, function() expect({ 1, { 2 } }).to.equal({ 1, { 3 } }) end },
    { "to.equal, one more key", function() expect({ a = 1 }).to.equal({ a = 1 }) end, function() expect({ a = 1 }).to.equal({ a = 1, b = false }) end },
    { "to.equal, one key less", function() expect({ a = 1 }).to.equal({ a = 1 }) end, function() expect({ a = 1, b = false }).to.equal({ a = 1 }) end },
    { "to.equal, a table in itself", function() expect(cyclic).to.equal(cyclic) end, function() expect(cyclic).to.equal({}) end },
    { "to.equal, several values", function() expect(1, 2, 3).to.equal(1, 2, 3) end, function() expect(1, 2, 3).to.equal(1, 2, 4) end },
    { "to.equal, nil in between", function() expect(1, nil, 3).to.equal(1, nil, 3) end, function() expect(1, nil, 3).to.equal(1, 2, 3) end },
    { "to_not.equal", function() expect(4).to_not.equal(5) end, function() expect(4).to_not.equal(4) end },
    { "to.not_equal", function() expect(4).to.not_equal(5) end, function() expect(4).to.not_equal(4) end },
    { "not_to.equal", function() expect(4).not_to.equal(5) end, function() expect(4).not_to.equal(4) end },
    { "to.be.equal", function() expect(4).to.be.equal(4) end, function() expect(4).to.be.equal(5) end },
    { "to.be.equal.to", function() expect(4).to.be.equal.to(4) end, function() expect(4).to.be.equal.to(5) end },
    { "to.be.unequal", function() expect(4).to.be.unequal(5) end, function() expect(4).to.be.unequal(4) end },
    { "to.be.unequal.to", function() expect(4).to.be.unequal.to(5) end, function() expect(4).to.be.unequal.to(4) end },
    { "to.not_be.equal", function() expect(4).to.not_be.equal(5) end, function() expect(4).to.not_be.equal(4) end },
    { "to.be", function() expect(t).to.be(t) end, function() expect({}).to.be({}) end },
    { "to.not_be", function() expect({}).to.not_be({}) end, function() expect(t).to.not_be(t) end },
    { "to_not.be", function() expect({}).to_not.be({}) end, function() expect(t).to_not.be(t) end },
    { "to.be_nil", function() expect(nil).to.be_nil() end, function() expect(1).to.be_nil() end },
    { "to.not_be_nil", function() expect(1).to.not_be_nil() end, function() expect(nil).to.not_be_nil() end },
    { "to_not.be_nil", function() expect(1).to_not.be_nil() end, function() expect(nil).to_not.be_nil() end },
    { "to.exist", function() expect(1).to.exist() end, function() expect(nil).to.exist() end },
    { "to_not.exist", function() expect(nil).to_not.exist() end, function() expect(1).to_not.exist() end },
    { "to.have", function() expect({ 1, 2 }).to.have(2) end, function() expect({ 1, 2 }).to.have(3) end },
    { "to_not.have", function() expect({ 1, 2 }).to_not.have(3) end, function() expect({ 1, 2 }).to_not.have(2) end },
    { "to.be.greater.than", function() expect(4).to.be.greater.than(3) end, function() expect(4).to.be.greater.than(5) end },
    { "to.be.greater.than, equal values", function() expect(4).to_not.be.greater.than(4) end, function() expect(4).to.be.greater.than(4) end },
    { "to_not.be.greater.than", function() expect(4).to_not.be.greater.than(5) end, function() expect(4).to_not.be.greater.than(3) end },
    { "to.be.less.than", function() expect(4).to.be.less.than(5) end, function() expect(4).to.be.less.than(3) end },
    { "to.be.less.than, equal values", function() expect(4).to_not.be.less.than(4) end, function() expect(4).to.be.less.than(4) end },
    { "to.be.positive", function() expect(4).to.be.positive() end, function() expect(-4).to.be.positive() end },
    { "to.be.nonpositive", function() expect(-4).to.be.nonpositive() end, function() expect(4).to.be.nonpositive() end },
    { "to.be.negative", function() expect(-4).to.be.negative() end, function() expect(4).to.be.negative() end },
    { "to.be.nonnegative", function() expect(4).to.be.nonnegative() end, function() expect(-4).to.be.nonnegative() end },
    { "to.be.falsy", function() expect(nil).to.be.falsy() end, function() expect(1).to.be.falsy() end },
    { "to.be.truthy", function() expect(1).to.be.truthy() end, function() expect(false).to.be.truthy() end },
    { "to.be.close", function() expect(1).to.be.close(1) end, function() expect(1).to.be.close(2) end },
    { "to.be.close.to", function() expect(1).to.be.close.to(1) end, function() expect(1).to.be.close.to(2) end },
    { "to.be.close, the margin", function() expect(1).to.be.close(1.000001) end, function() expect(1).to.be.close(1.0001) end },
    { "to.be.close.to, the margin", function() expect(1).to.be.close.to(1.000001) end, function() expect(1).to.be.close.to(1.0001) end },
    { "to.be.within.of", function() expect(1).to.be.within(0.5).of(1.2) end, function() expect(1).to.be.within(0.1).of(2) end },
    { "to.be.a", function() expect("x").to.be.a("string") end, function() expect(1).to.be.a("string") end },
    { "to.be.an", function() expect(t).to.be.an("table") end, function() expect(nil).to.be.an("table") end },
    { "to.be.boolean", function() expect(false).to.be.boolean() end, function() expect(nil).to.be.boolean() end },
    { "to.be.number", function() expect(1).to.be.number() end, function() expect("1").to.be.number() end },
    { "to.be.a.number", function() expect(1).to.be.a.number() end, function() expect("1").to.be.a.number() end },
    { "to.be.integer", function() expect(3).to.be.integer() end, function() expect(3.5).to.be.integer() end },
    { "to.be.float", function() expect(3.5).to.be.float() end, function() expect(3).to.be.float() end },
    { "to.be.a.string", function() expect("").to.be.a.string() end, function() expect(1).to.be.a.string() end },
    { "to.be_function", function() expect(works).to.be_function() end, function() expect(1).to.be_function() end },
    { "to.succeed", function() expect(works).to.succeed() end, function() expect(fails).to.succeed() end },
    { "to.pass", function() expect(works).to.pass() end, function() expect(fails).to.pass() end },
    { "to.fail", function() expect(fails).to.fail() end, function() expect(works).to.fail() end },
    { "to.error", function() expect(fails).to.error() end, function() expect(works).to.error() end },
    { "to_not.fail", function() expect(works).to_not.fail() end, function() expect(fails).to_not.fail() end },
}

-- Unfinished or misspelled forms have to say so
local mistakes = {
    { "to", function() expect(4).to() end },
    { "to.be.greater without than", function() expect(4).to.be.greater(3) end },
    { "a misspelled word", function() expect(4).to.eqal(4) end },
}

luft.describe("Expectations", function()
    for _, form in ipairs(forms) do
        local name, meets, misses = unpack(form)
        luft.test(name, function()
            local ok, err = pcall(meets)
            if not ok then
                error("fails with values that meet it: " .. tostring(err))
            end
            if pcall(misses) then
                error("passes with values that don't meet it")
            end
        end)
    end

    for _, mistake in ipairs(mistakes) do
        local name, run = unpack(mistake)
        luft.test(name, function()
            if pcall(run) then
                error("passes although it tests nothing")
            end
        end)
    end
end)

luft.finish()
