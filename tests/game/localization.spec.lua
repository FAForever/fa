-- lua/system/Localization.lua: how texts are found and filled in

local luft = require "./tests/packages/luft"
local Engine = StartEngine("user")

Engine.AddFile("/loc/us/strings_db.lua", 'test_text="Found" test_values="%d of %s"')
Engine.AddFile("/loc/de/strings_db.lua", 'test_text="Gefunden"')
language("us")

luft.describe("Localization", function()
    luft.test("A key gives its text", function()
        luft.expect(LOC("<LOC test_text>Not this one")).to.equal("Found")
        luft.expect(LOC("<LOC test_text>")).to.equal("Found")
    end)

    luft.test("Without the key the text behind it is used", function()
        luft.expect(LOC("<LOC test_missing>Fallback")).to.equal("Fallback")
        luft.expect(LOC("<LOC test_missing>")).to.equal("test_missing")
    end)

    luft.test("Other texts stay as they are", function()
        luft.expect(LOC("Plain > text")).to.equal("Plain > text")
        luft.expect(LOC("")).to.equal("")
        luft.expect(LOC(nil)).to.be_nil()
    end)

    luft.test("Values are filled in, and localized as well", function()
        luft.expect(LOCF("<LOC test_values>", 2, "<LOC test_text>")).to.equal("2 of Found")
    end)

    luft.test("Another language falls back to English", function()
        language("de")
        luft.expect(LOC("<LOC test_text>")).to.equal("Gefunden")
        -- a text of the real English file, which is read at the start
        luft.expect(LOC("<LOC _Yes>")).to.equal("Yes")
    end)
end)
