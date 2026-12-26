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

-- The filter of the map list: what it lets through, and the popover that the "Filter" button of the map
-- column opens over the dialog. It lies over the list instead of taking room from it, as in the hosting
-- dialog of the FAF client; the list follows every change at once.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")
local EscapeHandler = import("/lua/ui/dialogs/eschandler.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

local Width = 270
local Pad = 12
local RowHeight = 30
local LabelWidth = 66
local OperatorWidth = 50

--- The comparisons of the size and the player count.
local Operators = { "=", ">=", "<=" }

local PlayerValues = { { label = "<LOC customlobby_0024>Any", value = false } }
for n = 2, 16 do
    table.insert(PlayerValues, { label = tostring(n), value = n })
end

--- Number of start spots a scenario declares, or 0.
---@param scenario UILobbyScenarioInfo
---@return number
function ArmyCount(scenario)
    local armies = scenario.Configurations
        and scenario.Configurations.standard
        and scenario.Configurations.standard.teams
        and scenario.Configurations.standard.teams[1]
        and scenario.Configurations.standard.teams[1].armies
    return armies and table.getsize(armies) or 0
end

--- scenario.save (lowercased) -> has AI markers. The check loads the whole save, so it runs once per map.
---@type table<string, boolean>
local MarkerCache = {}

---@param scenario UILobbyScenarioInfo
---@return boolean
local function HasAIMarkers(scenario)
    local key = scenario.save and string.lower(scenario.save)
    if not key then
        return false
    end
    if MarkerCache[key] == nil then
        MarkerCache[key] = import("/lua/ui/maputil.lua").CheckMapHasMarkers(scenario) and true or false
    end
    return MarkerCache[key]
end

---@class UICustomLobbyMapFilterRow
---@field Key string                                   # of the chosen value's index, in the filter and in the preferences
---@field OperatorKey? string                          # the same for the comparison, if the row has one
---@field Label UnlocalizedString
---@field Values { label: UnlocalizedString, value: any }[]     # the first one lets everything through
---@field Title string                                 # tooltip
---@field Body string
---@field Of fun(scenario: UILobbyScenarioInfo): any   # what the value is compared with

--- The rows of the popover. The AI markers come last, as they load a map's save.
---@type UICustomLobbyMapFilterRow[]
local Rows = {
    {
        Key = 'sizeIndex', OperatorKey = 'sizeOpIndex', Label = "<LOC lobui_0342>Size",
        Title = "Map size", Body = "Filter by map dimensions, with a comparison operator.",
        Values = {
            { label = "<LOC customlobby_0024>Any", value = false },
            { label = "5 km",  value = 256 },
            { label = "10 km", value = 512 },
            { label = "20 km", value = 1024 },
            { label = "40 km", value = 2048 },
            { label = "81 km", value = 4096 },
        },
        Of = function(scenario) return scenario.size and scenario.size[1] or 0 end,
    },
    {
        Key = 'playersIndex', OperatorKey = 'playersOpIndex', Label = "<LOC _Players>Players",
        Title = "Player count", Body = "Filter by number of start positions, with a comparison operator.",
        Values = PlayerValues,
        Of = ArmyCount,
    },
    {
        Key = 'typeIndex', Label = "<LOC customlobby_0030>Type",
        Title = "Map type", Body = "Show only official (stock) maps or only custom maps.",
        Values = {
            { label = "<LOC customlobby_0025>Any type", value = 'any' },
            { label = "<LOC customlobby_0026>Official", value = 'official' },
            { label = "<LOC customlobby_0027>Custom", value = 'custom' },
        },
        Of = function(scenario) return CustomLobbyMapCatalog.IsOfficial(scenario) and 'official' or 'custom' end,
    },
    {
        Key = 'aiIndex', Label = "<LOC customlobby_0031>AI",
        Title = "AI markers", Body = "Filter by whether the map carries AI pathing markers (reads the map file).",
        Values = {
            { label = "<LOC customlobby_0024>Any", value = 'any' },
            { label = "<LOC customlobby_0028>AI markers", value = 'yes' },
            { label = "<LOC customlobby_0029>No AI markers", value = 'no' },
        },
        Of = function(scenario) return HasAIMarkers(scenario) and 'yes' or 'no' end,
    },
}

---@param value any
---@param operator string
---@param target any
---@return boolean
local function Compare(value, operator, target)
    if operator == ">=" then
        return value >= target
    elseif operator == "<=" then
        return value <= target
    end
    return value == target
end

-------------------------------------------------------------------------------
--#region State

--- The chosen values.
---@class UICustomLobbyMapFilter
---@field Chosen table<string, number>     # index by row key
---@field HideObsolete boolean
local MapFilter = ClassSimple {

    ---@param self UICustomLobbyMapFilter
    ---@param saved table     # from the preferences
    __init = function(self, saved)
        self.Chosen = {}
        for _, row in ipairs(Rows) do
            self:Choose(row.Key, saved[row.Key], row.Values)
            if row.OperatorKey then
                self:Choose(row.OperatorKey, saved[row.OperatorKey], Operators)
            end
        end
        self.HideObsolete = saved.hideObsolete ~= false     -- on at first, as in the FAF lobby's map browser
    end,

    --- Chooses an entry of `values`; the first one if there is no such entry.
    ---@param self UICustomLobbyMapFilter
    ---@param key string
    ---@param index any
    ---@param values table[]
    Choose = function(self, key, index, values)
        self.Chosen[key] = type(index) == 'number' and values[index] and index or 1
    end,

    --- Lets everything through again, but for the old versions.
    ---@param self UICustomLobbyMapFilter
    Reset = function(self)
        for key in self.Chosen do
            self.Chosen[key] = 1
        end
    end,

    --- How many rows narrow the list.
    ---@param self UICustomLobbyMapFilter
    ---@return number
    Count = function(self)
        local count = 0
        for _, row in ipairs(Rows) do
            if self.Chosen[row.Key] > 1 then
                count = count + 1
            end
        end
        return count
    end,

    ---@param self UICustomLobbyMapFilter
    ---@param scenario UILobbyScenarioInfo
    ---@param latest table<string, number>     # the newest installed version by lowercased map name
    ---@return boolean
    Passes = function(self, scenario, latest)
        -- a newer copy hides the older one; official maps have no versions
        if self.HideObsolete and not CustomLobbyMapCatalog.IsOfficial(scenario) then
            local newest = latest[string.lower(scenario.name or "")]
            if newest and (scenario.map_version or 0) < newest then
                return false
            end
        end
        for _, row in ipairs(Rows) do
            local index = self.Chosen[row.Key]
            if index > 1 then
                local operator = row.OperatorKey and Operators[self.Chosen[row.OperatorKey]] or "="
                if not Compare(row.Of(scenario), operator, row.Values[index].value) then
                    return false
                end
            end
        end
        return true
    end,

    --- Adds the choices to what goes into the preferences.
    ---@param self UICustomLobbyMapFilter
    ---@param prefs table
    Save = function(self, prefs)
        for key, index in self.Chosen do
            prefs[key] = index
        end
        prefs.hideObsolete = self.HideObsolete
    end,
}

---@param saved table
---@return UICustomLobbyMapFilter
function CreateFilter(saved)
    return MapFilter(saved)
end

--#endregion

-------------------------------------------------------------------------------
--#region Popover

---@class UICustomLobbyMapFilterPopover : Group
---@field Filter UICustomLobbyMapFilter
---@field OnChange fun()
---@field Combos { Row: UICustomLobbyMapFilterRow, Label: Text, Value: Combo, Operator: Combo | false }[]
---@field Obsolete Checkbox
---@field ResetButton UICustomLobbyPlateButton
local Popover = ClassUI(Group) {

    ---@param self UICustomLobbyMapFilterPopover
    ---@param parent Control
    ---@param filter UICustomLobbyMapFilter
    ---@param onChange fun()
    __init = function(self, parent, filter, onChange)
        Group.__init(self, parent, "CustomLobbyMapFilterPopover")
        self.Filter = filter
        self.OnChange = onChange

        self.Fill = Bitmap(self)
        self.Fill:SetSolidColor(Style.Color.Transparent)     -- keeps the clicks from the cover
        self.Frame = Style.Frame(self, 'menu')     -- it hides the list under it

        self.Combos = {}
        for index, row in ipairs(Rows) do
            local label = UIUtil.CreateText(self, row.Label, Style.Size.Body, Style.Font.Body)
            label:SetColor(Style.Color.TextSecondary)
            label:DisableHitTest()
            self.Combos[index] = {
                Row = row, Label = label,
                Value = self:CreateChoice(row.Key, row.Values, row.Title, row.Body),
                Operator = row.OperatorKey
                    and self:CreateChoice(row.OperatorKey, Operators, row.Title, "Comparison operator (=, at least, at most)."),
            }
        end

        self.Obsolete = Controls.CreateCheckbox(self, "<LOC customlobby_0032>Hide old versions", true, 11)
        self.Obsolete:SetCheck(filter.HideObsolete, true)
        self.Obsolete.OnCheck = function(_, checked)
            filter.HideObsolete = checked
            onChange()
        end
        Tooltip.AddControlTooltipManual(self.Obsolete, "<LOC customlobby_0032>Hide old versions",
            "Hide an older version of a custom map when a newer one is installed.")

        self.ResetButton = Controls.CreatePlateButton(self, {
            Label = "<LOC _Reset>Reset", Title = "<LOC _Reset>Reset", Body = "Show maps of any size, player count and kind again.",
            OnClick = function()
                filter:Reset()
                for _, combo in self.Combos do
                    combo.Value:SetItem(1)
                    if combo.Operator then
                        combo.Operator:SetItem(1)
                    end
                end
                onChange()
            end,
        })
    end,

    --- A drop-down for one of the filter's choices.
    ---@param self UICustomLobbyMapFilterPopover
    ---@param key string
    ---@param values (string | { label: UnlocalizedString })[]
    ---@param title string
    ---@param body string
    ---@return Combo
    CreateChoice = function(self, key, values, title, body)
        local labels = {}
        for index, value in ipairs(values) do
            labels[index] = type(value) == 'table' and LOC(value.label) or value
        end
        local combo = Controls.CreateCombo(self, math.min(8, table.getn(labels)))
        combo:AddItems(labels, self.Filter.Chosen[key])
        combo.OnClick = function(_, index)
            self.Filter:Choose(key, index, values)
            self.OnChange()
        end
        Tooltip.AddControlTooltipManual(combo, title, body)
        return combo
    end,

    ---@param self UICustomLobbyMapFilterPopover
    __post_init = function(self)
        local rows = table.getn(Rows)
        Layouter(self):Width(Width):Height(2 * Pad + (rows + 2) * RowHeight):End()
        Layouter(self.Fill):Fill(self):End()
        LayoutHelpers.DepthUnderParent(self.Fill, self, -1)
        for index, combo in ipairs(self.Combos) do
            local top = Pad + (index - 1) * RowHeight
            Layouter(combo.Value):AtLeftIn(self, Pad + LabelWidth + (combo.Operator and OperatorWidth + 4 or 0)):AtRightIn(self, Pad)
                :AtTopIn(self, top):Over(self, 10):End()
            local value = combo.Value
            value.Width:Set(function() return value.Right() - value.Left() end)
            if combo.Operator then
                Layouter(combo.Operator):AtLeftIn(self, Pad + LabelWidth):AtTopIn(self, top):Width(OperatorWidth):Over(self, 10):End()
            end
            Layouter(combo.Label):AtLeftIn(self, Pad):AtVerticalCenterIn(combo.Value):Over(self, 5):End()
        end
        Layouter(self.ResetButton):AtRightIn(self, Pad):AtBottomIn(self, Pad):Width(110):Height(26):Over(self, 5):End()
        Layouter(self.Obsolete):AtLeftIn(self, Pad):AtTopIn(self, Pad + rows * RowHeight + 2):Over(self, 5):End()
    end,
}

---@type { Cover: Bitmap, Popover: UICustomLobbyMapFilterPopover } | false
local Shown = false

--- Opens the popover under `anchor`, right-aligned with it. A click beside it or Esc closes it.
---@param anchor Control
---@param filter UICustomLobbyMapFilter
---@param onChange fun()
function Open(anchor, filter, onChange)
    Close()
    -- the cover keeps the button from noticing that the cursor leaves it
    Tooltip.DestroyMouseoverDisplay()
    local frame = GetFrame(0)
    local depth = frame:GetTopmostDepth()

    local cover = Bitmap(frame)
    cover:SetSolidColor(Style.Color.Transparent)
    cover.HandleEvent = function(_, event)
        if event.Type == 'ButtonPress' then
            Close()
        end
        return true
    end
    LayoutHelpers.FillParent(cover, frame)
    cover.Depth:Set(depth + 10)

    local popover = Popover(frame, filter, onChange)
    popover.Depth:Set(depth + 20)
    popover.Left:Set(function() return math.max(frame.Left(), anchor.Right() - popover.Width()) end)
    popover.Top:Set(function() return anchor.Bottom() + LayoutHelpers.ScaleNumber(8) end)
    Shown = { Cover = cover, Popover = popover }
    EscapeHandler.PushEscapeHandler(Close)
end

--- Closes the popover if it is open.
function Close()
    if not Shown then
        return
    end
    local shown = Shown
    Shown = false
    EscapeHandler.PopEscapeHandler()
    shown.Popover:Destroy()
    shown.Cover:Destroy()
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

function __moduleinfo.OnDirty()
    Close()
end

--#endregion
