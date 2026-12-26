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

-- The buttons that lie on the map preview, and the one of them that opens the large view of the map: four
-- corners, the usual sign for full screen.
--
-- They are the metal plates of the lobby, but only there while the cursor is over the preview, and
-- see-through until it is on the button itself, so the map stays visible. `CustomLobbyPreviewTools` places
-- them and tells them when to show.

local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

--- The unscaled size of a button on the map.
Width, Height = 30, 22

local SignSize, SignArm, SignLine = 10, 3, 1

-- the opacity while the cursor is on the map but not on the button, and of the icon of an overlay that is off
local IdleAlpha = 0.7
local OffAlpha = 0.35

-------------------------------------------------------------------------------
--#region A button on the map

---@class UICustomLobbyMapButton : Group
---@field Preview UICustomLobbyMapPreview
---@field Button UICustomLobbyPlateButton
---@field Shown boolean
local MapButton = ClassUI(Group) {

    ---@param self UICustomLobbyMapButton
    ---@param parent Control
    ---@param preview UICustomLobbyMapPreview
    ---@param options UICustomLobbyPlateButtonOptions
    __init = function(self, parent, preview, options)
        Group.__init(self, parent, "CustomLobbyMapButton")
        self.Preview = preview
        self.Shown = false

        self.Button = Controls.CreatePlateButton(self, options)
        local hit = self.Button.Hit
        local handleEvent = hit.HandleEvent
        hit.HandleEvent = function(control, event)
            local handled = handleEvent(control, event)
            self.Preview:TrackHover(event)
            self:Paint()
            return handled
        end
    end,

    ---@param self UICustomLobbyMapButton
    __post_init = function(self)
        Layouter(self):Width(Width):Height(Height):Over(self.Preview, 150):End()
        Layouter(self.Button):Fill(self):End()
        self:Paint()
    end,

    ---@param self UICustomLobbyMapButton
    ---@param shown boolean
    SetShown = function(self, shown)
        self.Shown = shown
        self:Paint()
    end,

    --- Lights the button of an overlay that is on.
    ---@param self UICustomLobbyMapButton
    ---@param active boolean
    SetActive = function(self, active)
        self.Button:SetActive(active)
        self:Paint()
    end,

    --- Shows or hides the button through its opacity, since a parent's `Show()` would bring it back.
    ---@param self UICustomLobbyMapButton
    Paint = function(self)
        local button = self.Button
        button:ApplyVisual()
        local alpha = not self.Shown and 0.0 or button.Hovered and 1.0 or IdleAlpha
        local on = button.Options.Toggle and button.Active
        self:SetAlpha(alpha, true)
        if self.Shown and button.Options.Toggle then
            button.Icon:SetAlpha(on and 1.0 or OffAlpha, true)
        end
    end,
}

---@param parent Control
---@param preview UICustomLobbyMapPreview
---@param options UICustomLobbyPlateButtonOptions
---@return UICustomLobbyMapButton
function CreateMapButton(parent, preview, options)
    return MapButton(parent, preview, options)
end

--#endregion

--- The sign for full screen: the four corners of a square.
---@param parent Control
---@return Group
local function CreateSign(parent)
    local sign = Group(parent)
    for _, vertical in { 'AtTopIn', 'AtBottomIn' } do
        for _, horizontal in { 'AtLeftIn', 'AtRightIn' } do
            for _, size in { { SignArm, SignLine }, { SignLine, SignArm } } do
                local line = Bitmap(sign)
                line:SetSolidColor(Style.Color.TextBright)
                line:DisableHitTest()
                LayoutHelpers[vertical](line, sign)
                LayoutHelpers[horizontal](line, sign)
                Layouter(line):Width(size[1]):Height(size[2]):Over(sign, 1):End()
            end
        end
    end
    return sign
end

--- The button that opens the large view of the lobby's map.
---@param parent Control
---@param preview UICustomLobbyMapPreview
---@return UICustomLobbyMapButton
Create = function(parent, preview)
    local button
    button = MapButton(parent, preview, {
        CreateIcon = CreateSign, IconSize = SignSize,
        Title = "Enlarge", Body = "Open a large view of the map to study it closely.",
        OnClick = function()
            -- here, as the large view has buttons of this file too
            local CustomLobbyLargePreview = import("/lua/ui/lobby/customlobby/customlobbylargepreview.lua")
            -- the dialog covers the preview, which then can't tell when the cursor leaves
            button.Button.Hovered = false
            preview.Hovered = false
            preview:OnHoverChanged(false)
            CustomLobbyLargePreview.Open(GetFrame(0), preview.Surface.Shown)
        end,
    })
    return button
end
