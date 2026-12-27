-- lua/system/dkson.lua: the statistics of a game go to the server with it

local luft = require "./tests/packages/luft"

dofile("./lua/system/dkson.lua")

luft.describe("JSON", function()
    luft.test("Writes numbers", function()
        luft.expect(json.encode({ 5, -3, 0, 2.5, -12.75, 0.125 })).to.equal("[5,-3,0,2.5,-12.75,0.125]")
    end)

    luft.test("Writes something for numbers that JSON doesn't have", function()
        luft.expect(json.encode({ 1 / 0, -1 / 0, 0 / 0 })).to.equal("[0,0,0]")
    end)

    luft.test("Reads what it wrote", function()
        local data = { name = 'a "quoted"\n\\ text', list = { 1, 2.5, "x" }, yes = true, no = false, inner = { deep = { 1 } } }
        local copy = json.decode(json.encode(data))
        luft.expect(copy.name).to.equal(data.name)
        luft.expect(table.concat(copy.list, " ")).to.equal("1 2.5 x")
        luft.expect(copy.yes).to.equal(true)
        luft.expect(copy.no).to.equal(false)
        luft.expect(copy.inner.deep[1]).to.equal(1)
    end)

    luft.test("Reads numbers", function()
        local list = json.decode("[1, -2.5, 1e3, 1.5e-1]")
        luft.expect(list[2]).to.equal(-2.5)
        luft.expect(list[3]).to.equal(1000)
        luft.expect(list[4]).to.be.close.to(0.15)
    end)
end)

luft.finish()
