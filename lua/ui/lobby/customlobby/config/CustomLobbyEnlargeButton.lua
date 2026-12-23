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

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local CustomLobbyLargePreview = import("/lua/ui/lobby/customlobby/customlobbylargepreview.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

local Art = '/BUTTON/enlarge/'
local Size = 32

---@class UICustomLobbyEnlargeButton : Group
---@field Preview UICustomLobbyMapPreview
---@field Button Button
---@field Shown boolean
local CustomLobbyEnlargeButton = ClassUI(Group) {

    ---@param self UICustomLobbyEnlargeButton
    ---@param parent Control
    ---@param preview UICustomLobbyMapPreview
    __init = function(self, parent, preview)
        Group.__init(self, parent, "CustomLobbyEnlargeButton")
        self.Preview = preview
        self.Shown = true

        self.Button = UIUtil.CreateButtonStd(self, Art)
        self.Button.OnClick = function()
            -- the dialog covers the preview, which then can't tell when the cursor leaves
            self.Preview.Hovered = false
            self:SetShown(false)
            CustomLobbyLargePreview.Open(GetFrame(0))
        end
        local handleEvent = self.Button.HandleEvent
        self.Button.HandleEvent = function(button, event)
            self.Preview:TrackHover(event)
            return handleEvent(button, event)
        end
        Tooltip.AddControlTooltipManual(self.Button, "Enlarge", "Open a large view of the map to study it closely.")
    end,

    ---@param self UICustomLobbyEnlargeButton
    __post_init = function(self)
        -- right in the corner, whose cut its art has
        Layouter(self):AtRightTopIn(self.Preview):Width(Size):Height(Size):Over(self.Preview, 150):End()
        Layouter(self.Button):Fill(self):End()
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
}

---@param parent Control
---@param preview UICustomLobbyMapPreview
---@return UICustomLobbyEnlargeButton
Create = function(parent, preview)
    return CustomLobbyEnlargeButton(parent, preview)
end
