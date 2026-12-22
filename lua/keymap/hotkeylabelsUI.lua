-- This is a helper file that creates the little UI label for a key binding on a construction or order button
-- It is called from construction.lua and orders.lua respectively

local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local UIUtil = import("/lua/ui/uiutil.lua")
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Prefs = import("/lua/user/prefs.lua")

function addLabel(control, parent, key)
    if not Prefs.GetFromCurrentProfile('options').show_hotkeylabels then
        return
    end

    control.hotbuildKeyBg = Bitmap(parent)
    control.hotbuildKeyBg.Depth:Set(99)
    local width = 30
    if string.len(key.key) <= 2 then
        width = 20
    end
    LayoutHelpers.SetDimensions(control.hotbuildKeyBg, width, 20)

    LayoutHelpers.AtRightBottomIn(control.hotbuildKeyBg, parent)
    control.hotbuildKeyBg:SetTexture('/textures/ui/bg.png')
    control.hotbuildKeyBg:DisableHitTest()

    control.hotbuildKeyText = UIUtil.CreateText(control.hotbuildKeyBg, key.key, key.textsize, UIUtil.bodyFont)
    control.hotbuildKeyText:SetColor(key.colour)
    LayoutHelpers.AtCenterIn(control.hotbuildKeyText, control.hotbuildKeyBg, 1, 0)
    control.hotbuildKeyText:DisableHitTest(true)
end

--- Shows a key as the hotkey label of a control, or no label when there is no key or the option is off. A label that already shows the key is kept
---@see addLabel
---@param control Control               # holds the label
---@param parent Control                # the label is at the bottom right of this
---@param key? { key: string, textsize: number, colour: Color }
function SetLabel(control, parent, key)
    if key and not Prefs.GetFromCurrentProfile('options').show_hotkeylabels then
        key = nil
    end

    local current = control.hotbuildKey
    if (not key and not current) or
        (key and current and key.key == current.key and key.textsize == current.textsize and key.colour == current.colour)
    then
        return
    end

    if control.hotbuildKeyBg then
        control.hotbuildKeyBg:Destroy()
        control.hotbuildKeyBg = nil
        control.hotbuildKeyText = nil
    end

    control.hotbuildKey = key
    if key then
        addLabel(control, parent, key)
    end
end
