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

-- The **large map preview** (Story L159): the lobby's current map as large as the window allows, to study it closely, in
-- a card with its name. It is the same bound `CustomLobbyMapPreview` as in the config column, so it renders the live
-- state and stays in sync, and a click on a start spot takes or swaps it as there. The mouse wheel zooms on the cursor
-- and dragging moves the map. Closed with Esc, the cross or a click beside the card.
--
-- The engine can't cut a control off at the edge of another one. So the ground around the map lies over it, in four
-- pieces, and hides what sticks out of the card when it is zoomed.
--
-- A transient singleton (like the other lobby dialogs): one instance, re-opening closes the prior.
-- The map's texture is freed when it closes (see mapselect/CLAUDE.md).

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Dragger = import("/lua/maui/dragger.lua").Dragger
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local CustomLobbyBox = import("/lua/ui/lobby/customlobby/customlobbybox.lua")
local CustomLobbyMapPreview = import("/lua/ui/lobby/customlobby/customlobbymappreview.lua")
local CustomLobbyPreviewTools = import("/lua/ui/lobby/customlobby/config/customlobbypreviewtools.lua")
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local Layouter = LayoutHelpers.ReusedLayoutFor
local scaled = LayoutHelpers.ScaleNumber

local TitleHeight = 26
local Ring = 12                             -- of the card around the map: a corner of its box, which has nothing inside
local Margin = 10                           -- around the card
local LargestZoom, ZoomStep = 8, 1.25       -- per notch of the wheel
-- over the map, its marks and its buttons, which reach up to 150
local GroundDepth = 160

---@class UICustomLobbyLargePreview : Group
---@field Trash TrashBag
---@field Preview UICustomLobbyMapPreview
---@field Area Group                    # where the whole map is, and all that shows of a zoomed one
---@field Tools UICustomLobbyPreviewTools
---@field Ground table<string, Bitmap>  # around the area, by side
---@field Card Group
---@field Box UICustomLobbyBox
---@field Title Text
---@field CloseButton Group
---@field Zoom LazyVar<number>          # 1 = the whole map
---@field PanX LazyVar<number>          # how far the map's middle is from the middle, in sizes of the whole map
---@field PanY LazyVar<number>
local CustomLobbyLargePreview = ClassUI(Group) {

    ---@param self UICustomLobbyLargePreview
    ---@param parent Control
    ---@param shown table<UICustomLobbyOverlay, boolean>
    ---@param onClose fun()
    __init = function(self, parent, shown, onClose)
        Group.__init(self, parent, "CustomLobbyLargePreview")

        self.Trash = TrashBag()
        self.Zoom = self.Trash:Add(LazyVarCreate(1))
        self.PanX = self.Trash:Add(LazyVarCreate(0))
        self.PanY = self.Trash:Add(LazyVarCreate(0))

        self.Area = Group(self)
        self.Area:DisableHitTest()

        local preview = CustomLobbyMapPreview.Create(self, { Bound = true })
        self.Preview = preview
        -- the wheel works on the start spots and the buttons too, which all report their events here
        local trackHover = preview.TrackHover
        preview.TrackHover = function(control, event)
            trackHover(control, event)
            self:HandleWheel(event)
        end
        preview.Surface.Preview.HandleEvent = function(_, event)
            preview:TrackHover(event)
            return self:HandlePress(event)
        end
        self.Tools = CustomLobbyPreviewTools.Create(self, preview, true, { Area = self.Area, Shown = shown })

        self.Ground = {}
        for _, side in { 'Left', 'Right', 'Top', 'Bottom' } do
            local ground = Bitmap(self)
            ground:SetSolidColor(Style.Color.Black)
            ground.HandleEvent = function(_, event)
                if event.Type == 'ButtonPress' then
                    onClose()
                    return true
                end
                return false
            end
            self.Ground[side] = ground
        end

        self.Card = Group(self)
        self.Card:DisableHitTest()
        self.Box = CustomLobbyBox.Create(self, 'card')
        if self.Box.Fill then
            self.Box.Fill:SetAlpha(0.0)     -- the game's metal frame, on the black ground
        end

        local scenario = CustomLobbyScenarioDerivedModel.GetScenario()
        self.Title = UIUtil.CreateText(self, (scenario and scenario.Name) or "Map preview", Style.Size.Title, Style.Font.Title)
        self.Title:DisableHitTest()
        self.CloseButton = Controls.CreateCloseButton(self, onClose)
    end,

    ---@param self UICustomLobbyLargePreview
    __post_init = function(self)
        local frame = GetFrame(0)
        Layouter(self):Width(function() return frame.Width() end):Height(function() return frame.Height() end):End()

        local function whole() return self:WholeSize() end
        Layouter(self.Area)
            :Left(function() return math.floor(self.Left() + (self.Width() - whole()) / 2) end)
            :Top(function() return math.floor(self.Top() + (self.Height() + scaled(TitleHeight) - whole()) / 2) end)
            :Width(whole):Height(whole)
            :End()

        local ground = self.Ground
        Layouter(ground.Left):AtLeftIn(self):AtTopIn(self):AtBottomIn(self):AnchorToLeft(self.Area):Over(self, GroundDepth):End()
        Layouter(ground.Right):AtRightIn(self):AtTopIn(self):AtBottomIn(self):AnchorToRight(self.Area):Over(self, GroundDepth):End()
        Layouter(ground.Top):AtLeftIn(self.Area):AtRightIn(self.Area):AtTopIn(self):AnchorToTop(self.Area):Over(self, GroundDepth):End()
        Layouter(ground.Bottom):AtLeftIn(self.Area):AtRightIn(self.Area):AtBottomIn(self):AnchorToBottom(self.Area):Over(self, GroundDepth):End()

        Layouter(self.Card):AtLeftIn(self.Area, -Ring):AtRightIn(self.Area, -Ring)
            :AtTopIn(self.Area, -Ring - TitleHeight):AtBottomIn(self.Area, -Ring):End()
        Layouter(self.Box):Fill(self.Card):Over(self, GroundDepth + 1):End()
        -- the map is inside the box, so its middle is only behind the name
        Layouter(self.Box.Pieces[2][2]):AtLeftIn(self.Area):AtRightIn(self.Area):AtTopIn(self.Card, Ring):AnchorToTop(self.Area)
            :ResetWidth():ResetHeight():End()
        Layouter(self.Title):AtHorizontalCenterIn(self.Card):AtTopIn(self.Card, 7):Over(self, GroundDepth + 3):End()
        Layouter(self.CloseButton):AtRightIn(self.Card, 6):AtTopIn(self.Card, 5):Over(self, GroundDepth + 3):End()

        local function size()
            return math.floor(self:WholeSize() * self.Zoom())
        end
        Layouter(self.Preview)
            :Left(function()
                local middle = self:Middle()
                return math.floor(middle + self.PanX() * self:WholeSize() - size() / 2)
            end)
            :Top(function()
                local _, middle = self:Middle()
                return math.floor(middle + self.PanY() * self:WholeSize() - size() / 2)
            end)
            :Width(size):Height(size):Over(self, 2)
            :End()
    end,

    --- The side of the whole map as it fits into the window with its card.
    ---@param self UICustomLobbyLargePreview
    ---@return number
    WholeSize = function(self)
        local around = 2 * scaled(Margin + Ring)
        return math.floor(math.max(1, math.min(self.Width() - around, self.Height() - around - scaled(TitleHeight))))
    end,

    ---@param self UICustomLobbyLargePreview
    ---@return number x
    ---@return number y
    Middle = function(self)
        local half = self.Area.Width() / 2
        return self.Area.Left() + half, self.Area.Top() + half
    end,

    --- Moves the map, but no further than its edge, so it always fills the card.
    ---@param self UICustomLobbyLargePreview
    ---@param x number
    ---@param y number
    SetPan = function(self, x, y)
        local most = (self.Zoom() - 1) / 2
        self.PanX:Set(math.max(-most, math.min(most, x)))
        self.PanY:Set(math.max(-most, math.min(most, y)))
    end,

    --- The wheel zooms, and what is under the cursor stays there.
    ---@param self UICustomLobbyLargePreview
    ---@param event KeyEvent
    HandleWheel = function(self, event)
        if event.Type ~= 'WheelRotation' or event.WheelRotation == 0 then
            return
        end
        local old = self.Zoom()
        local zoom = math.max(1, math.min(LargestZoom, event.WheelRotation > 0 and old * ZoomStep or old / ZoomStep))
        if zoom == old then
            return
        end
        local middleX, middleY = self:Middle()
        local whole = self:WholeSize()
        local x, y = (event.MouseX - middleX) / whole, (event.MouseY - middleY) / whole
        local panX, panY = self.PanX(), self.PanY()
        self.Zoom:Set(zoom)
        self:SetPan(x - (x - panX) * zoom / old, y - (y - panY) * zoom / old)
    end,

    --- A press on the map drags it.
    ---@param self UICustomLobbyLargePreview
    ---@param event KeyEvent
    ---@return boolean
    HandlePress = function(self, event)
        if event.Type ~= 'ButtonPress' then
            return false
        end
        local startX, startY = event.MouseX, event.MouseY
        local panX, panY = self.PanX(), self.PanY()
        local drag = Dragger()
        drag.OnMove = function(_, x, y)
            if not IsDestroyed(self) then
                local whole = self:WholeSize()
                self:SetPan(panX + (x - startX) / whole, panY + (y - startY) / whole)
            end
        end
        drag.OnRelease = function()
            drag:Destroy()
        end
        drag.OnCancel = function()
            drag:Destroy()
        end
        PostDragger(self:GetRootFrame(), event.KeyCode, drag)
        return true
    end,

    ---@param self UICustomLobbyLargePreview
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

local Handle = CustomLobbyDialog.CreateHandle()

--- Opens the large preview over `parent`; re-opening closes the prior.
---@param parent? Control
---@param shown table<UICustomLobbyOverlay, boolean>     # the overlays of the preview it is opened from
function Open(parent, shown)
    local content
    local popup = Handle:Open(parent, function(owner, close)
        content = CustomLobbyLargePreview(owner, table.copy(shown), close)
        return content
    end)
    -- a popup keeps the size its content had at first, this one follows the window
    popup.Width:Set(function() return content.Width() end)
    popup.Height:Set(function() return content.Height() end)
end

--- Closes the dialog if open.
function Close()
    Handle:Close()
end
