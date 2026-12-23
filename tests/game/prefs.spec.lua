-- lua/user/prefs.lua: what the profile of the player keeps

local luft = require "./tests/packages/luft"
local Engine = StartEngine("user")
local Prefs = import("/lua/user/prefs.lua")

luft.describe("Preferences", function()
    luft.test("A profile keeps every value, also false", function()
        for _, value in { "text", 2, true, false } do
            Prefs.SetToCurrentProfile("test", value)
            luft.expect(Prefs.GetFromCurrentProfile("test")).to.equal(value)
        end
    end)

    luft.test("The options are those of the current profile", function()
        Engine.Preferences.profile = {
            current = 2,
            profiles = { { Name = "A", options = { test = 1 } }, { Name = "B", options = { test = false } } },
        }
        luft.expect(Prefs.GetOption("test")).to.equal(false)
        luft.expect(Prefs.GetFromCurrentProfile("options.test")).to.equal(false)
    end)
end)
