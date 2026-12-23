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

-- The option column of the options dialog: the options of the lobby, the picked map and the picked mods in one
-- list, with a heading over each kind when there is more than one. The tabs show all of them or only the
-- changed ones. Under the list are the buttons for the unit restrictions and to reset the options.
--
-- A row is `[marker] label … [value]`; the marker and the colour of the label stand out on an option that is
-- not at its default. The column doesn't own the values: it reads and writes the table the dialog hands it.
--
-- The list is the native `Grid`, which hides the rows outside of it, so the drop-downs are made once and stay.
-- The rows are built anew only when the filter or the options change, never for a changed value: that would
-- destroy the drop-down in use.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Grid = import("/lua/maui/grid.lua").Grid

local OptionUtil = import("/lua/ui/optionutil.lua")
local CustomLobbyPickerColumn = import("/lua/ui/lobby/customlobby/optionselect/customlobbypickercolumn.lua").CustomLobbyPickerColumn
local CustomLobbyRestrictionsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyrestrictionsderivedmodel.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

local RowHeight = 30
local ScrollGap = 18
local MarkerWidth = 14
local ComboShare = 0.46        -- of a row's width

local AllTab, ChangedTab = 1, 2

--- One kind of options, with a heading.
---@class UICustomLobbyOptionSection
---@field Title UnlocalizedString
---@field Options ScenarioOption[]

---@class UICustomLobbyOptionColumn : UICustomLobbyPickerColumn
---@field ContentWidth number                     # unscaled, of a row
---@field Sections UICustomLobbyOptionSection[]
---@field Values table<string, any>
---@field Grid Grid
---@field Scrollbar Scrollbar | false
---@field Empty Text
---@field Ready boolean
---@field RestrictionsObserver LazyVar
local CustomLobbyOptionColumn = ClassUI(CustomLobbyPickerColumn) {

    ---@param self UICustomLobbyOptionColumn
    ---@param parent Control
    ---@param width number                         # unscaled, of the column
    ---@param values table<string, any>            # read and written
    ---@param onUnits fun()                        # opens the unit restrictions
    ---@param onReset fun()
    __init = function(self, parent, width, values, onUnits, onReset)
        CustomLobbyPickerColumn.__init(self, parent, { Title = "<LOC _Options>Options" })
        self.ContentWidth = width - ScrollGap - 6     -- the body stands in its frame by 3
        self.Sections = {}
        self.Values = values
        self.Scrollbar = false
        self.Ready = false

        self:SetTabs({
            { Title = "<LOC customlobby_0024>Any", Body = "Every option of the lobby, the map and the mods." },
            { Title = "<LOC customlobby_0055>Changed", Body = "Only the options that are not at their default." },
        }, function() self:Relist() end)
        self:SetSearch("", "Filter the options by name.", function() self:Relist() end)
        self:SetFooter({
            {
                Label = "<LOC tooltipui0211>Units", Title = "<LOC tooltipui0211>Units", Body = "Restrict units.",
                OnClick = onUnits,
            },
            {
                Label = "<LOC _Reset>Reset", Title = "<LOC _Reset>Reset", Body = "Set every option to its default value.",
                OnClick = onReset,
            },
        })

        self.Grid = Grid(self.Body, self.ContentWidth, RowHeight)
        self.Empty = UIUtil.CreateText(self.Body, "<LOC customlobby_0068>No options found", Style.Size.Body, Style.Font.Body)
        self.Empty:SetColor(Style.Color.TextSecondary)
        self.Empty:DisableHitTest()
        self.Empty:Hide()

        self.RestrictionsObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyRestrictionsDerivedModel.GetRestrictionsVar(), function(restrictionsLazy)
                local count = restrictionsLazy().Count
                self.Footer[1]:SetLabel(LOC("<LOC tooltipui0211>Units") .. (count > 0 and " (" .. count .. ")" or ""))
            end))
    end,

    ---@param self UICustomLobbyOptionColumn
    __post_init = function(self)
        CustomLobbyPickerColumn.__post_init(self)
        Layouter(self.Grid):AtLeftIn(self.Body):AtTopIn(self.Body):AtBottomIn(self.Body):Width(self.ContentWidth):End()
        Layouter(self.Empty):AtHorizontalCenterIn(self.Body):AtTopIn(self.Body, 12):End()
    end,

    --- Builds the scrollbar; the dialog calls this once the column has its size.
    ---@param self UICustomLobbyOptionColumn
    Initialize = function(self)
        self.Ready = true
        self.Scrollbar = UIUtil.CreateLobbyVertScrollbar(self.Grid, 2)
        UIUtil.ForwardWheelToScroll(self.Grid, self.Grid)
        self:Relist()
    end,

    --- Shows other options.
    ---@param self UICustomLobbyOptionColumn
    ---@param sections UICustomLobbyOptionSection[]
    SetSections = function(self, sections)
        self.Sections = sections
        self:Relist()
    end,

    --- Lists the options that pass the tab and the search.
    ---@param self UICustomLobbyOptionColumn
    Relist = function(self)
        if not self.Ready then
            return
        end
        local search = self:SearchText()
        local rows, titled = {}, 0
        for _, section in ipairs(self.Sections) do
            local first = true
            for _, option in ipairs(section.Options) do
                local name = string.lower(LOC(option.label) or option.key)
                if (search == "" or string.find(name, search, 1, true))
                    and not (self.ActiveTab == ChangedTab and OptionUtil.IsDefault(option, self.Values)) then
                    if first then
                        first = false
                        titled = titled + 1
                        table.insert(rows, { Title = section.Title })
                    end
                    table.insert(rows, { Option = option })
                end
            end
        end
        -- a heading only where there is more than one kind to tell apart
        if titled == 1 then
            table.remove(rows, 1)
        end

        self.Grid:DeleteAndDestroyAll(true)
        if table.empty(rows) then
            self.Empty:Show()
        else
            self.Empty:Hide()
            self.Grid:AppendCols(1, true)
            self.Grid:AppendRows(table.getn(rows), true)
            for index, row in ipairs(rows) do
                self.Grid:SetItem(row.Option and self:CreateRow(row.Option) or self:CreateHeading(row.Title), 1, index, true)
            end
            self.Grid:EndBatch()
        end
        if self.Grid:IsScrollable("Vert") then
            self.Scrollbar:Show()
        else
            self.Scrollbar:Hide()
        end
        self:PaintCounts()
    end,

    ---@param self UICustomLobbyOptionColumn
    PaintCounts = function(self)
        local all, changed = 0, 0
        for _, section in ipairs(self.Sections) do
            for _, option in ipairs(section.Options) do
                all = all + 1
                if not OptionUtil.IsDefault(option, self.Values) then
                    changed = changed + 1
                end
            end
        end
        self.Tabs[AllTab]:SetLabel(LOCF("<LOC customlobby_0053>All (%d)", all))
        self.Tabs[ChangedTab]:SetLabel(LOC("<LOC customlobby_0055>Changed") .. " (" .. changed .. ")")
        self.Footer[2]:SetEnabled(changed > 0)
    end,

    ---@param self UICustomLobbyOptionColumn
    ---@param title UnlocalizedString
    ---@return Group
    CreateHeading = function(self, title)
        local row = Group(self.Grid)
        LayoutHelpers.SetDimensions(row, self.ContentWidth, RowHeight)
        local label = Controls.CreateCaption(row, title)
        Layouter(label):AtLeftIn(row, 6):AtVerticalCenterIn(row, 2):End()
        local line = Style.Divider(row)
        Layouter(line):AtLeftIn(row):AtRightIn(row):AtBottomIn(row):Height(1):End()
        return row
    end,

    ---@param self UICustomLobbyOptionColumn
    ---@param option ScenarioOption
    ---@return Group
    CreateRow = function(self, option)
        local row = Group(self.Grid)
        LayoutHelpers.SetDimensions(row, self.ContentWidth, RowHeight)

        local marker = Bitmap(row)
        marker:SetSolidColor(Style.Color.Warning)
        marker:DisableHitTest()
        local label = UIUtil.CreateText(row, LOC(option.label) or option.key, Style.Size.Label, Style.Font.Body)

        local line = Style.Divider(row)

        local combo = Controls.CreateCombo(row, 10)
        combo:AddItems(OptionUtil.ValueLabels(option),
            OptionUtil.FindValueIndex(option, OptionUtil.GetCurrentValueKey(option, self.Values)))
        combo.OnClick = function(_, index)
            self.Values[option.key] = OptionUtil.ValueKeyOf(option.values[index])
            self:PaintRow(marker, label, option)
            self:PaintCounts()
        end

        Layouter(line):AtLeftIn(row):AtRightIn(row):AtBottomIn(row):Height(1):End()
        Layouter(marker):AtLeftIn(row, 4):AtVerticalCenterIn(row):Width(5):Height(5):End()
        Layouter(combo):AtRightIn(row, 2):AtVerticalCenterIn(row):Width(math.floor(self.ContentWidth * ComboShare)):End()
        Layouter(label):AtLeftIn(row, MarkerWidth):AnchorToLeft(combo, 6):AtVerticalCenterIn(row):End()
        label:SetClipToWidth(true)

        Tooltip.AddControlTooltipManual(label, LOC(option.label) or option.key, LOC(option.help) or "")
        self:PaintRow(marker, label, option)
        return row
    end,

    --- Makes a changed option stand out. By alpha: the grid shows whole rows, which would show a hidden
    --- marker again.
    ---@param self UICustomLobbyOptionColumn
    ---@param marker Bitmap
    ---@param label Text
    ---@param option ScenarioOption
    PaintRow = function(self, marker, label, option)
        local default = OptionUtil.IsDefault(option, self.Values)
        marker:SetAlpha(default and 0.0 or 1.0)
        label:SetColor(default and Style.Color.TextBody or Style.Color.Warning)
    end,
}

---@param parent Control
---@param width number
---@param values table<string, any>
---@param onUnits fun()
---@param onReset fun()
---@return UICustomLobbyOptionColumn
Create = function(parent, width, values, onUnits, onReset)
    return CustomLobbyOptionColumn(parent, width, values, onUnits, onReset)
end
