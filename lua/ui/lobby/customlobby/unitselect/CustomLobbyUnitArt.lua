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

-- The pictures that go with a unit besides its icon: its strategic sign, the ground behind it, and its icon without
-- colour. They lie in /textures/ui/common/lobby/units.

Folder = '/textures/ui/common/lobby/units/'

-- the game's strategic icons, twice as bright: it draws them so on the map, and a colour mask can only darken. One that
-- isn't there (a mod's) is taken as it is
local BrightIcon = Folder .. 'signs/%s.png'
local StrategicIcon = '/textures/ui/common/game/strategicicons/%s_rest.dds'

--- What the signs are coloured in, by faction; one of a mod gets the last.
local SignColors = { UEF = 'ff51aeff', CYBRAN = 'ffff4b4b', AEON = 'ff16ff16', SERAPHIM = 'ffffc424', NOMADS = 'ffff8f3a' }

-- the copies made by scripts/GenerateGreyUnitIcons.py, under the path of the original
local IconFolder = '/textures/ui/common/'
local GreyFolder = Folder .. 'grey/'

--- The strategic sign of a unit, which is white, and the colour for it. Nil if it has none.
---@param icon string | nil    # the blueprint's StrategicIconName
---@param faction string
---@return FileName | nil
---@return Color | nil
function GetSign(icon, faction)
    if not icon then
        return nil
    end
    -- a mod with icons of its own puts their path there
    local _, _, name = string.find(string.lower(icon), "([^/]+)$")
    local sign = string.format(BrightIcon, name or '')
    sign = DiskGetFileInfo(sign) and sign or string.format(StrategicIcon, icon)
    if not DiskGetFileInfo(sign) then
        return nil
    end
    return sign, SignColors[faction] or SignColors.NOMADS
end

--- The black and white copy of an icon, or nil where there is none, as for the units of a mod.
---@param icon FileName
---@return FileName | nil
function GetGreyIcon(icon)
    icon = string.lower(icon)
    if string.sub(icon, 1, string.len(IconFolder)) ~= IconFolder then
        return nil
    end
    local grey = GreyFolder .. string.gsub(string.sub(icon, string.len(IconFolder) + 1), "%.dds$", ".png")
    return DiskGetFileInfo(grey) and grey or nil
end
