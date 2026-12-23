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
-- All columns have the same rows at the same heights, so their lists and buttons line up. The frame goes
-- around the body only. A column extends this class: it calls `SetTabs`, `SetSearch` and `SetFooter` in
-- its `__init` for the rows it has, and puts its content into `Body`.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

-- unscaled, from the column's top
local TabTop, TabHeight = 24, 26
local ToolTop, ToolHeight = 60, 24
local BodyTop = 98
local TallBodyTop = 30       -- of a column without tabs and search
local FooterHeight = 30
local BodyBottom = FooterHeight + 14
local ButtonGap = 4

---@class UICustomLobbyPickerColumnOptions
---@field Title UnlocalizedString
---@field Tall? boolean            # the body takes the whole column, without a frame: no tabs, search or buttons

---@class UICustomLobbyPickerColumn : Group
---@field Trash TrashBag
---@field Tall boolean
---@field Header Text
---@field Count Text
---@field Body Group
---@field BodyFrame? UICustomLobbyBox
---@field Tabs UICustomLobbyPlateButton[]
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

        self.Header = UIUtil.CreateText(self, options.Title, Style.Size.Subtitle, Style.Font.Title)
        self.Header:SetColor(Style.Color.TextBright)
        self.Header:DisableHitTest()
        self.Count = UIUtil.CreateText(self, "", Style.Size.Tiny, Style.Font.Body)
        self.Count:SetColor(Style.Color.TextSecondary)
        self.Count:DisableHitTest()

        self.TabRow = Group(self, "TabRow")
        self.SearchRow = Group(self, "SearchRow")
        self.Body = Group(self, "Body")
        self.FooterRow = Group(self, "FooterRow")
        if not self.Tall then
            -- as wide as the rows over and under it
            self.BodyFrame = Style.Frame(self.Body, 'well', 0)
        end
    end,

    ---@param self UICustomLobbyPickerColumn
    __post_init = function(self)
        Layouter(self.Header):AtLeftIn(self):AtTopIn(self, 2):End()
        Layouter(self.Count):AtRightIn(self):AtVerticalCenterIn(self.Header):End()
        Layouter(self.TabRow):AtLeftIn(self):AtRightIn(self):AtTopIn(self, TabTop):Height(TabHeight):End()
        Layouter(self.SearchRow):AtLeftIn(self):AtRightIn(self):AtTopIn(self, ToolTop):Height(ToolHeight):End()
        Layouter(self.FooterRow):AtLeftIn(self):AtRightIn(self):AtBottomIn(self):Height(FooterHeight):End()
        Layouter(self.Body)
            :AtLeftIn(self):AtRightIn(self)
            :AtTopIn(self, self.Tall and TallBodyTop or BodyTop):AtBottomIn(self, self.Tall and 0 or BodyBottom)
            :End()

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
            self.Tabs[index] = Controls.CreatePlateButton(self.TabRow, {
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
