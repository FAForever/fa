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

-- The comparison of the units picked with a right-click in the restriction dialog: their cards next to
-- each other, complete, scrolling together so the same section stays at eye level.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local CustomLobbyUnitCard = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitcard.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor
local Scale = LayoutHelpers.ScaleNumber

local DialogWidth = 960
local DialogHeight = 710
local Pad = Style.Space.Xl
local TitleHeight = 32
local ActionHeight = 44
local ScrollbarGap = 32
local CardGap = Style.Space.Lg
local CardsShown = 2
local CardWidth = math.floor((DialogWidth - 2 * Pad - ScrollbarGap - (CardsShown - 1) * CardGap) / CardsShown)
local ScrollStep = 16

-- UIUtil names no codes for these
local VK_LEFT = 37
local VK_RIGHT = 39

--- A unit in the comparison.
---@class UICustomLobbyComparedUnit
---@field Id string
---@field Icon FileName
---@field Description UICustomLobbyUnitDescription

---@class UICustomLobbyUnitCompare : Group
---@field Units UICustomLobbyComparedUnit[]
---@field First number                       # index of the leftmost unit shown
---@field Offset number                      # scaled scroll position
---@field Cards UICustomLobbyUnitCard[]
---@field Area Group
---@field Title Text
---@field PreviousButton UICustomLobbyTextButton
---@field NextButton UICustomLobbyTextButton
---@field ClearButton Button
---@field CloseButton Button
---@field Scrollbar Scrollbar | false
---@field OnRemove fun(id: string)
---@field OnClose fun()
local CustomLobbyUnitCompare = ClassUI(Group) {

    ---@param self UICustomLobbyUnitCompare
    ---@param parent Control
    ---@param units UICustomLobbyComparedUnit[]
    ---@param onRemove fun(id: string)
    ---@param close fun()
    __init = function(self, parent, units, onRemove, close)
        Group.__init(self, parent, "CustomLobbyUnitCompare")
        self.Units = units
        self.OnRemove = onRemove
        self.OnClose = close
        self.First = 1
        self.Offset = 0
        self.Cards = {}
        self.Scrollbar = false

        self.Title = UIUtil.CreateText(self, "Compare units", Style.Size.Hero, Style.Font.Title)
        self.Title:DisableHitTest()
        self.PreviousButton = Controls.CreateTextButton(self, "<", function() self:ShowFrom(self.First - 1) end)
        self.NextButton = Controls.CreateTextButton(self, ">", function() self:ShowFrom(self.First + 1) end)

        self.Area = Group(self, "Cards")
        self.Area.IsScrollable = function(_, axis) return self:MaxOffset() > 0 end
        self.Area.GetScrollValues = function(_, axis)
            return 0, self:MaxOffset() + self:VisibleHeight(), self.Offset, self.Offset + self:VisibleHeight()
        end
        self.Area.ScrollLines = function(_, axis, delta) self:ScrollTo(self.Offset + delta * Scale(ScrollStep)) end
        self.Area.ScrollPages = function(_, axis, delta) self:ScrollTo(self.Offset + delta * self:VisibleHeight()) end
        self.Area.ScrollSetTop = function(_, axis, top) self:ScrollTo(top) end

        self.ClearButton = Controls.CreateDialogButton(self, "Clear", function()
            while self.Units[1] do
                self.OnRemove(self.Units[1].Id)
            end
            self.OnClose()
        end, "Remove every unit from the comparison.")
        self.CloseButton = Controls.CreateDialogButton(self, "<LOC _Close>Close", close)
    end,

    ---@param self UICustomLobbyUnitCompare
    __post_init = function(self)
        Layouter(self):Width(DialogWidth):Height(DialogHeight):End()
        Layouter(self.Title):AtLeftTopIn(self, Pad, Pad):End()
        Layouter(self.NextButton):AtRightIn(self, Pad + ScrollbarGap):AtTopIn(self, Pad):Width(32):Height(24):End()
        Layouter(self.PreviousButton):AnchorToLeft(self.NextButton, Style.Space.Sm):AtTopIn(self, Pad):Width(32):Height(24):End()
        Layouter(self.ClearButton):AtLeftIn(self, Pad):AtBottomIn(self, Pad):End()
        Layouter(self.CloseButton):AtRightIn(self, Pad):AtBottomIn(self, Pad):End()
        Layouter(self.Area)
            :AtLeftIn(self, Pad):AtRightIn(self, Pad + ScrollbarGap)
            :AtTopIn(self, Pad + TitleHeight):AtBottomIn(self, Pad + ActionHeight)
            :End()
    end,

    ---@param self UICustomLobbyUnitCompare
    Initialize = function(self)
        UIUtil.ForwardWheelToScroll(self, self.Area)
        self:ShowFrom(1)
        self.Scrollbar = UIUtil.CreateVertScrollbarFor(self.Area)
        self:UpdateScrollbar()
    end,

    --- Up and Down scroll, Left and Right move through the units.
    ---@param self UICustomLobbyUnitCompare
    ---@param keyCode number
    OnDialogKey = function(self, keyCode)
        if keyCode == UIUtil.VK_UP then
            self.Area:ScrollLines("Vert", -2)
        elseif keyCode == UIUtil.VK_DOWN then
            self.Area:ScrollLines("Vert", 2)
        elseif keyCode == VK_LEFT then
            self:ShowFrom(self.First - 1)
        elseif keyCode == VK_RIGHT then
            self:ShowFrom(self.First + 1)
        end
    end,

    --- Shows the cards from the `first` unit on.
    ---@param self UICustomLobbyUnitCompare
    ---@param first number
    ShowFrom = function(self, first)
        local count = table.getn(self.Units)
        self.First = math.max(1, math.min(first, count - CardsShown + 1))
        for _, card in self.Cards do
            card:Destroy()
        end
        self.Cards = {}

        for position = 1, math.min(CardsShown, count) do
            local unit = self.Units[self.First + position - 1]
            local card = CustomLobbyUnitCard.Create(self.Area, unit.Description, unit.Icon, { Width = CardWidth, Details = true })
            Layouter(card)
                :AtLeftIn(self.Area, (position - 1) * (CardWidth + CardGap)):AtTopIn(self.Area):AtBottomIn(self.Area)
                :End()
            local id = unit.Id
            local remove = Controls.CreateTextButton(card, "x", function() self:Remove(id) end)
            Layouter(remove):AtRightTopIn(card, Style.Space.Xs, Style.Space.Xs):Width(18):Height(18):Over(card, 20):End()
            self.Cards[position] = card
        end

        local more = count > CardsShown
        for _, button in { self.PreviousButton, self.NextButton } do
            if more then
                button:Show()
            else
                button:Hide()
            end
        end
        self.Title:SetText(more
            and ("Compare units (" .. self.First .. "-" .. (self.First + CardsShown - 1) .. " of " .. count .. ")")
            or "Compare units")
        self:ScrollTo(self.Offset)
        self:UpdateScrollbar()
    end,

    ---@param self UICustomLobbyUnitCompare
    ---@param id string
    Remove = function(self, id)
        self.OnRemove(id)
        if table.empty(self.Units) then
            self.OnClose()
        else
            self:ShowFrom(self.First)
        end
    end,

    --- The height the cards have for their lines.
    ---@param self UICustomLobbyUnitCompare
    ---@return number
    VisibleHeight = function(self)
        return self.Cards[1] and self.Cards[1].Body.Height() or 1
    end,

    ---@param self UICustomLobbyUnitCompare
    ---@return number
    MaxOffset = function(self)
        local tallest = 0
        for _, card in self.Cards do
            tallest = math.max(tallest, card.LinesHeight)
        end
        return math.max(0, tallest - self:VisibleHeight())
    end,

    ---@param self UICustomLobbyUnitCompare
    ---@param offset number
    ScrollTo = function(self, offset)
        self.Offset = math.floor(math.max(0, math.min(offset, self:MaxOffset())))
        for _, card in self.Cards do
            card:SetOffset(self.Offset)
        end
    end,

    ---@param self UICustomLobbyUnitCompare
    UpdateScrollbar = function(self)
        if self.Scrollbar then
            if self:MaxOffset() > 0 then
                self.Scrollbar:Show()
            else
                self.Scrollbar:Hide()
            end
        end
    end,
}

-------------------------------------------------------------------------------
--#region Singleton + open / close

local Handle = CustomLobbyDialog.CreateHandle()

--- Opens the comparison. `units` is the caller's list: `onRemove` has to take the unit out of it.
---@param parent Control
---@param units UICustomLobbyComparedUnit[]
---@param onRemove fun(id: string)
function Open(parent, units, onRemove)
    Handle:Open(parent, function(frame, close)
        return CustomLobbyUnitCompare(frame, units, onRemove, close)
    end)
end

function Close()
    Handle:Close()
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

function __moduleinfo.OnDirty()
    Close()
end

--#endregion
