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

-- The button that opens the large view of the map: four corners, the usual sign for full screen, on
-- the same metal plate as the buttons under the map, in the upper right corner of the
-- map preview. It is only there while the cursor is over the preview, and
-- see-through until the cursor is on the button itself.

local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local CustomLobbyLargePreview = import("/lua/ui/lobby/customlobby/customlobbylargepreview.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

-- unscaled
local Width, Height = 30, 22
local Inset = 3
local SignSize, SignArm, SignLine = 10, 3, 1

local IdleAlpha = 0.5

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

---@class UICustomLobbyEnlargeButton : Group
---@field Preview UICustomLobbyMapPreview
---@field Button UICustomLobbyPlateButton
---@field Shown boolean
local CustomLobbyEnlargeButton = ClassUI(Group) {

    ---@param self UICustomLobbyEnlargeButton
    ---@param parent Control
    ---@param preview UICustomLobbyMapPreview
    __init = function(self, parent, preview)
        Group.__init(self, parent, "CustomLobbyEnlargeButton")
        self.Preview = preview
        self.Shown = false

        self.Button = Controls.CreatePlateButton(self, {
            CreateIcon = CreateSign, IconSize = SignSize,
            Title = "Enlarge", Body = "Open a large view of the map to study it closely.",
            OnClick = function()
                -- the dialog covers the preview, which then can't tell when the cursor leaves
                self.Preview.Hovered = false
                self.Button.Hovered = false
                self:SetShown(false)
                CustomLobbyLargePreview.Open(GetFrame(0))
            end,
        })
        local hit = self.Button.Hit
        local handleEvent = hit.HandleEvent
        hit.HandleEvent = function(control, event)
            local handled = handleEvent(control, event)
            self.Preview:TrackHover(event)
            self:Paint()
            return handled
        end
    end,

    ---@param self UICustomLobbyEnlargeButton
    __post_init = function(self)
        Layouter(self):AtRightTopIn(self.Preview, Inset, Inset):Width(Width):Height(Height):Over(self.Preview, 150):End()
        Layouter(self.Button):Fill(self):End()
        self.Preview.OnHoverChanged = function(_, hovered) self:SetShown(hovered) end
        self:Paint()
    end,

    ---@param self UICustomLobbyEnlargeButton
    ---@param shown boolean
    SetShown = function(self, shown)
        self.Shown = shown
        self:Paint()
    end,

    --- Shows or hides the button through its opacity, since a parent's `Show()` would bring it back.
    ---@param self UICustomLobbyEnlargeButton
    Paint = function(self)
        self.Button:ApplyVisual()
        self:SetAlpha(not self.Shown and 0.0 or self.Button.Hovered and 1.0 or IdleAlpha, true)
        self.Button.Lamp:SetAlpha(0.0)
    end,
}

---@param parent Control
---@param preview UICustomLobbyMapPreview
---@return UICustomLobbyEnlargeButton
Create = function(parent, preview)
    return CustomLobbyEnlargeButton(parent, preview)
end
