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

-- The button that opens the large view of the map: four corners, the usual sign for full screen, in the
-- upper right corner of the map preview. It is only there while the cursor is over the preview.

local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local CustomLobbyLargePreview = import("/lua/ui/lobby/customlobby/customlobbylargepreview.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

local ButtonSize = 24
local CornerInset = 5       -- from the button's edge to the corners
local CornerLength = 5
local CornerWidth = 2

---@class UICustomLobbyEnlargeButton : Group
---@field Preview UICustomLobbyMapPreview
---@field Field Bitmap           # the dark field behind the corners, which takes the mouse
---@field Lines Bitmap[]         # two for each corner
---@field Shown boolean
local CustomLobbyEnlargeButton = ClassUI(Group) {

    ---@param self UICustomLobbyEnlargeButton
    ---@param parent Control
    ---@param preview UICustomLobbyMapPreview
    __init = function(self, parent, preview)
        Group.__init(self, parent, "CustomLobbyEnlargeButton")
        self.Preview = preview
        self.Shown = true

        self.Field = Bitmap(self)
        self.Field:SetSolidColor(Style.Color.SurfaceSunken)
        self.Field.HandleEvent = function(_, event)
            if event.Type == 'ButtonPress' then
                PlaySound(Sound({ Cue = "UI_Menu_MouseDown_Sml", Bank = "Interface" }))
                -- the dialog covers the preview, which then can't tell when the cursor leaves
                self.Preview.Hovered = false
                self:SetShown(false)
                CustomLobbyLargePreview.Open(GetFrame(0))
                return true
            elseif event.Type == 'MouseEnter' or event.Type == 'MouseExit' then
                self:Paint(event.Type == 'MouseEnter')
                self.Preview:TrackHover(event)
            end
            return false
        end
        Tooltip.AddControlTooltipManual(self.Field, "Enlarge", "Open a large view of the map to study it closely.")

        self.Lines = {}
        for index = 1, 8 do
            self.Lines[index] = Bitmap(self)
            self.Lines[index]:DisableHitTest()
        end
        self:Paint(false)
    end,

    ---@param self UICustomLobbyEnlargeButton
    __post_init = function(self)
        Layouter(self):AtRightTopIn(self.Preview, 4, 4):Width(ButtonSize):Height(ButtonSize):Over(self.Preview, 150):End()
        Layouter(self.Field):Fill(self):End()

        local index = 0
        for _, side in { 'AtLeftIn', 'AtRightIn' } do
            for _, edge in { 'AtTopIn', 'AtBottomIn' } do
                for _, size in { { CornerLength, CornerWidth }, { CornerWidth, CornerLength } } do
                    index = index + 1
                    local line = Layouter(self.Lines[index]):Width(size[1]):Height(size[2]):Over(self.Field, 1)
                    line[side](line, self, CornerInset)
                    line[edge](line, self, CornerInset)
                    line:End()
                end
            end
        end

        self.Preview.OnHoverChanged = function(_, hovered) self:SetShown(hovered) end
        self:SetShown(false)
    end,

    --- Shows or hides the button through its opacity, since a parent's `Show()` would bring it back.
    ---@param self UICustomLobbyEnlargeButton
    ---@param shown boolean
    SetShown = function(self, shown)
        if self.Shown == shown then
            return
        end
        self.Shown = shown
        self:SetAlpha(shown and 1.0 or 0.0, true)
    end,

    ---@param self UICustomLobbyEnlargeButton
    ---@param hovered boolean
    Paint = function(self, hovered)
        for _, line in self.Lines do
            line:SetSolidColor(hovered and Style.Color.White or Style.Color.TextBody)
        end
    end,
}

---@param parent Control
---@param preview UICustomLobbyMapPreview
---@return UICustomLobbyEnlargeButton
Create = function(parent, preview)
    return CustomLobbyEnlargeButton(parent, preview)
end
