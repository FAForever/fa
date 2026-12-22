-- Loads every module of the interface. It finds what fails as soon as a file is imported: an import that doesn't
-- exist, a class that derives from nil, a function that is called with the wrong values

local luft = require "./tests/packages/luft"
local Engine = StartEngine("user")

-- modules that don't load, and why
local Exceptions = {
    -- derives from the module instead of the class in it: `import("/lua/maui/window.lua").Window`
    ["/lua/ui/game/performancetrackingwindow.lua"] = true,
}

local folders = { "/lua/keymap/", "/lua/maui/", "/lua/options/", "/lua/ui/", "/lua/user/" }

luft.describe("Modules of the interface", function()
    for _, folder in folders do
        for _, path in DiskFindFiles(folder, "*.lua") do
            if not Exceptions[path] then
                luft.test(path, function()
                    local warnings = table.getn(Engine.Warnings)
                    if not pcall(import, path) then
                        error(Engine.Warnings[warnings + 1])
                    end
                end)
            end
        end
    end
end)
