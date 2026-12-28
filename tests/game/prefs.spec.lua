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

    luft.test("An option that is switched off isn't replaced by its default", function()
        local key
        for _, section in import("/lua/options/optionslogic.lua").GetOptionsData() do
            for _, item in section.items do
                key = key or item.default == true and item.key
            end
        end
        luft.expect(key).to.be.a("string")
        Engine.Preferences.profile = { current = 1, profiles = { { Name = "A", options = { [key] = false } } } }
        luft.expect(Prefs.GetOption(key)).to.equal(false)
        Engine.Preferences.profile = { current = 1, profiles = { { Name = "A", options = {} } } }
        luft.expect(Prefs.GetOption(key)).to.equal(true)
    end)
end)
