-- Loads the script of every unit, projectile, and effect, and everything else that the simulation imports. It finds
-- what fails as soon as a file is imported: an import that doesn't exist, a class that derives from nil

local luft = require "./tests/packages/luft"
local Engine = StartEngine("sim")

-- modules that don't load, and why
local Exceptions = {
    -- a blueprint in a file that isn't a blueprint, the game doesn't read it
    ["/units/url0301/url0301_phaseshield_mesh.lua"] = true,
    -- derives from a class that is gone, nothing uses the projectile
    ["/projectiles/cifemp01/cifemp01_script.lua"] = true,
    -- import files that don't exist, nothing imports them
    ["/lua/ai/opai/basemanagerengineerbuilders.lua"] = true,
    ["/lua/ai/skirmishstrategylist.lua"] = true,
}

-- The units come first like in the game: the files of a faction import each other
local folders = { "/units/", "/projectiles/", "/effects/", "/lua/sim/", "/lua/aibrains/", "/lua/ai/" }

luft.describe("Modules of the simulation", function()
    for _, folder in folders do
        for _, path in DiskFindFiles(folder, "*.lua") do
            -- the groups of the campaign are data that only loads together with a map
            if not Exceptions[path] and not string.find(path, "_save.lua", 1, true) then
                luft.test(path, function()
                    local warnings = table.getn(Engine.Warnings)
                    local ok, module = pcall(import, path)
                    if not ok then
                        error(Engine.Warnings[warnings + 1])
                    end
                    if string.sub(path, 1, 7) == "/units/" and type(rawget(module, "TypeClass")) ~= "table" then
                        error("TypeClass isn't a class")
                    end
                end)
            end
        end
    end
end)
