--******************************************************************************************************
--** Copyright (c) 2026 FAForever
--**
--** Permission is hereby granted, free of charge, to any person obtaining a copy
--** of this software and associated documentation files (the "Software"), to deal
--** in the Software without restriction, including without limitation the rights
--** to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
--** copies of the Software, and to permit persons to whom the Software is
--** furnished to do so, subject to the following conditions:
--**
--** The above copyright notice and this permission notice shall be included in all
--** copies or substantial portions of the Software.
--**
--** THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
--** IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
--** FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
--** AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
--** LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
--** OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
--** SOFTWARE.
--******************************************************************************************************

-- The pictures of a unit: its icon, in colour and without, and its strategic sign. They lie in /textures/ui/common/lobby/units.

local CustomLobbyUnitSigns = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitsigns.lua")

Folder = '/textures/ui/common/lobby/units/'

-- the game's strategic icons as they are, for one that isn't in our textures (a mod's)
local StrategicIcon = '/textures/ui/common/game/strategicicons/%s_rest.dds'

--- The factions with a texture of signs; one of a mod gets the last's.
local SignSheets = { UEF = 'uef', CYBRAN = 'cybran', AEON = 'aeon', SERAPHIM = 'seraphim', NOMADS = 'nomads' }

-- the copies made by scripts/GenerateUnitIcons.py, under the path of the original
local IconFolder = '/textures/ui/common/'

---@class UICustomLobbyUnitSign
---@field Texture FileName
---@field Grey FileName         # the same without the faction's colour
---@field UV number[]           # the part of the textures: left, top, right, bottom
---@field Width number
---@field Height number

--- The strategic sign of a unit in the colour of its faction. Nil if it has none.
---@param icon string | nil    # the blueprint's StrategicIconName
---@param faction string
---@return UICustomLobbyUnitSign | nil
function GetSign(icon, faction)
    if not icon then
        return nil
    end
    -- a mod with icons of its own puts their path there
    local _, _, name = string.find(string.lower(icon), "([^/]+)$")
    local place = name and CustomLobbyUnitSigns.Places[name]
    if place then
        local sheet = CustomLobbyUnitSigns.Sheet
        return {
            Texture = Folder .. 'signs-' .. (SignSheets[faction] or SignSheets.NOMADS) .. '.png',
            Grey = Folder .. 'signs-off.png',
            UV = { place[1] / sheet[1], place[2] / sheet[2], (place[1] + place[3]) / sheet[1], (place[2] + place[4]) / sheet[2] },
            Width = place[3], Height = place[4],
        }
    end
    local texture = string.format(StrategicIcon, icon)
    if not DiskGetFileInfo(texture) then
        return nil
    end
    local width, height = GetTextureDimensions(texture)
    return { Texture = texture, Grey = texture, UV = { 0, 0, 1, 1 }, Width = width, Height = height }
end

--- Our copy of an icon.
---@param icon FileName
---@param folder string
---@return FileName | nil
local function GetCopy(icon, folder)
    icon = string.lower(icon)
    if string.sub(icon, 1, string.len(IconFolder)) ~= IconFolder then
        return nil
    end
    local copy = Folder .. folder .. string.gsub(string.sub(icon, string.len(IconFolder)), "%.dds$", ".png")
    return DiskGetFileInfo(copy) and copy or nil
end

--- The icon without the glow around the unit, or as it is where there is no copy, as for the units of a mod.
---@param icon FileName
---@return FileName
function GetIcon(icon)
    return GetCopy(icon, 'color') or icon
end

--- The icon in black and white, or nil where there is no copy.
---@param icon FileName
---@return FileName | nil
function GetGreyIcon(icon)
    return GetCopy(icon, 'grey')
end
