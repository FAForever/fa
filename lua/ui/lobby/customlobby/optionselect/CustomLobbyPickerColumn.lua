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

-- The frame that every column of the options dialog is built on, after the hosting dialog of the FAF client:
--
--   Title                 count
--   [ tab ][ tab ]
--   search            [ tool ]
--   ┌ Body ─────────────────┐
--   └───────────────────────┘
--   [ button ][ button ]
--
-- Every column is a card, as in the client's hosting dialog. All of them have the same rows at the same heights, so
-- their lists and buttons line up. A column extends this class: it calls `SetTabs`, `SetSearch` and `SetFooter` in
-- its `__init` for the rows it has, and puts its content into `Body`.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local CustomLobbyBox = import("/lua/ui/lobby/customlobby/customlobbybox.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

-- unscaled, from the column's top
local TabTop, TabHeight = 20, 30
local ToolTop, ToolHeight = 60, 24
local BodyTop = 95
local FrameGap = 3           -- between the body and its frame, whose corners are round
local TallBodyTop = 26       -- of a column without tabs and search
local FooterHeight = 30
local BodyBottom = FooterHeight + 11
local ButtonGap = 4

---@class UICustomLobbyPickerColumnOptions
---@field Title UnlocalizedString
---@field Tall? boolean            # the body takes the whole column, without a frame of its own: no tabs, search or buttons

---@class UICustomLobbyPickerColumn : Group
---@field Trash TrashBag
---@field Tall boolean
---@field Header Text
---@field Count Text
---@field Body Group
---@field BodyFrame? UICustomLobbyBox
---@field TabLine Bitmap
---@field Tabs UICustomLobbyListTab[]
---@field ActiveTab number
---@field Search? Edit
---@field SearchHint Text
---@field SearchRow Group
---@field Tool? UICustomLobbyPlateButton
---@field TabRow Group
---@field FooterRow Group
---@field Footer UICustomLobbyPlateButton[]
CustomLobbyPickerColumn = ClassUI(Group) {

    ---@param self UICustomLobbyPickerColumn
    ---@param parent Control
    ---@param options UICustomLobbyPickerColumnOptions
    __init = function(self, parent, options)
        Group.__init(self, parent, "CustomLobbyPickerColumn")
        self.Trash = TrashBag()
        self.Tall = options.Tall or false
        self.Tabs = {}
        self.ActiveTab = 1
        self.Footer = {}

        Style.Frame(self)
        self.Header = Controls.CreateCaption(self, options.Title)
        self.Count = UIUtil.CreateText(self, "", Style.Size.Tiny, Style.Font.Body)
        self.Count:SetColor(Style.Color.TextSecondary)
        self.Count:DisableHitTest()

        self.TabRow = Group(self, "TabRow")
        self.TabLine = Style.Divider(self.TabRow)
        self.SearchRow = Group(self, "SearchRow")
        self.Body = Group(self, "Body")
        self.FooterRow = Group(self, "FooterRow")
        if not self.Tall then
            self.BodyFrame = CustomLobbyBox.Create(self, 'well')
        end
    end,

    ---@param self UICustomLobbyPickerColumn
    __post_init = function(self)
        Layouter(self.Header):AtLeftIn(self):AtTopIn(self, 2):End()
        Layouter(self.Count):AtRightIn(self):AtVerticalCenterIn(self.Header):End()
        Layouter(self.TabRow):AtLeftIn(self):AtRightIn(self):AtTopIn(self, TabTop):Height(TabHeight):End()
        Layouter(self.SearchRow):AtLeftIn(self):AtRightIn(self):AtTopIn(self, ToolTop):Height(ToolHeight):End()
        Layouter(self.FooterRow):AtLeftIn(self):AtRightIn(self):AtBottomIn(self):Height(FooterHeight):End()
        local inset = self.Tall and 0 or FrameGap
        Layouter(self.Body)
            :AtLeftIn(self, inset):AtRightIn(self, inset)
            :AtTopIn(self, self.Tall and TallBodyTop or BodyTop):AtBottomIn(self, self.Tall and 0 or BodyBottom)
            :End()
        if self.BodyFrame then
            Layouter(self.BodyFrame)
                :AtLeftIn(self):AtRightIn(self):AtTopIn(self.Body, -FrameGap):AtBottomIn(self.Body, -FrameGap)
                :Under(self.Body):End()
        end

        Layouter(self.TabLine):AtLeftIn(self.TabRow):AtRightIn(self.TabRow):AtBottomIn(self.TabRow):Height(1):End()
        if table.empty(self.Tabs) then
            self.TabLine:SetAlpha(0.0)
        end
        Controls.LayoutPlateGrid(self.TabRow, self.Tabs, math.max(1, table.getn(self.Tabs)), 0, TabHeight, ButtonGap)
        Controls.LayoutPlateGrid(self.FooterRow, self.Footer, math.max(1, table.getn(self.Footer)), 0, FooterHeight, ButtonGap)
        if self.Search then
            Layouter(self.Search):AtLeftIn(self.SearchRow, 8):AtVerticalCenterIn(self.SearchRow):Height(Controls.SearchHeight):End()
            if self.Tool then
                Layouter(self.Tool):AtRightIn(self.SearchRow):AtTopIn(self.SearchRow):AtBottomIn(self.SearchRow):Width(78):End()
                Layouter(self.Search):AnchorToLeft(self.Tool, 6):End()
            else
                Layouter(self.Search):AtRightIn(self.SearchRow):End()
            end
            self.Search.Width:Set(function() return self.Search.Right() - self.Search.Left() end)
            Layouter(self.SearchHint):AtLeftIn(self.Search):AtVerticalCenterIn(self.Search):Over(self.Search, 2):End()
        end
    end,

    --- Adds the tabs; `onSelect` runs when the player picks another one.
    ---@param self UICustomLobbyPickerColumn
    ---@param tabs { Title: UnlocalizedString, Body: UnlocalizedString }[]
    ---@param onSelect fun(index: number)
    SetTabs = function(self, tabs, onSelect)
        for index, tab in ipairs(tabs) do
            local place = index
            self.Tabs[index] = Controls.CreateListTab(self.TabRow, {
                Label = tab.Title, Title = tab.Title, Body = tab.Body,
                OnClick = function()
                    if place ~= self.ActiveTab then
                        self:SelectTab(place)
                        onSelect(place)
                    end
                end,
            })
        end
        self:SelectTab(1)
    end,

    --- Lights a tab, without running the callback.
    ---@param self UICustomLobbyPickerColumn
    ---@param index number
    SelectTab = function(self, index)
        self.ActiveTab = index
        for place, tab in ipairs(self.Tabs) do
            tab:SetActive(place == index)
        end
    end,

    --- Adds the search box, and beside it a button if `tool` is given.
    ---@param self UICustomLobbyPickerColumn
    ---@param text string
    ---@param body string         # tooltip text
    ---@param onChange fun()
    ---@param tool? UICustomLobbyPlateButtonOptions
    SetSearch = function(self, text, body, onChange, tool)
        local function update()
            self.SearchHint:SetAlpha(self.Search:GetText() == "" and 1.0 or 0.0)
        end
        self.Search = Controls.CreateSearchBox(self.SearchRow, text, body, function()
            update()
            onChange()
        end)
        self.SearchHint = UIUtil.CreateText(self.SearchRow, "<LOC customlobby_0033>Search", Style.Size.Label, Style.Font.Body)
        self.SearchHint:SetColor(Style.Color.TextFaint)
        self.SearchHint:DisableHitTest()
        update()
        if tool then
            tool.Primary = true
            self.Tool = Controls.CreatePlateButton(self.SearchRow, tool)
        end
    end,

    --- What the player searches for, in lower case.
    ---@param self UICustomLobbyPickerColumn
    ---@return string
    SearchText = function(self)
        return string.lower(self.Search:GetText() or "")
    end,

    --- Adds the buttons under the body.
    ---@param self UICustomLobbyPickerColumn
    ---@param buttons UICustomLobbyPlateButtonOptions[]
    SetFooter = function(self, buttons)
        for index, options in ipairs(buttons) do
            self.Footer[index] = Controls.CreatePlateButton(self.FooterRow, options)
        end
    end,

    ---@param self UICustomLobbyPickerColumn
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}
