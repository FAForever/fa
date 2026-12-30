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

-- What decides whether a map suits the game, in one strip under its preview: how large it is, for how many players, how
-- many mass points and hydrocarbons it has, and what there is to reclaim on it.
--
--    Size  | Players |  Mex / Hydro  |    Reclaim
--    20 km |    8    |  120 m   8 h  | 49k m   334k e
--
-- Each is centred. Where there is no room for four side by side, they stand in two rows (`folded`), from the left.
--
-- The lobby's right column and the options dialog both have it. The owner sets the width; the strip has its height. It
-- follows what the client counts (`CustomLobbyMapReclaim`), which it asks for the map it shows.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
local CustomLobbyMapReclaim = import("/lua/ui/lobby/customlobby/client/customlobbymapreclaim.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

--- The strip's height, unscaled.
Height = 38

--- And in two rows.
FoldedHeight = 82

local ValueTop = 17
local IconSize, IconGap = 14, 3
local ValueGap = 6           -- between the two values of a cell
local TightIcon, TightIconGap, TightValueGap = 11, 2, 4      -- where the strip is too narrow for all of it
local LeastGap = 8           -- between two cells
local Unknown = "?"

local MassIcon = "/game/build-ui/icon-mass_bmp.dds"
local EnergyIcon = "/game/build-ui/icon-energy_bmp.dds"
local MassPointIcon = "/lobby/markers/mass-14.dds"
local HydroIcon = "/lobby/markers/hydro-14.dds"

--- The cells from left to right, each with its values.
---@type { Key: string, Label: UnlocalizedString, Values: { Key: string, Icon?: FileName }[] }[]
local Cells = {
    { Key = 'Size', Label = "<LOC lobui_0342>Size", Values = { { Key = 'Size' } } },
    { Key = 'Players', Label = "<LOC _Players>Players", Values = { { Key = 'Players' } } },
    { Key = 'Deposits', Label = "<LOC customlobby_0110>Mex / Hydro", Values = { { Key = 'MassPoints', Icon = MassPointIcon }, { Key = 'Hydros', Icon = HydroIcon } } },
    { Key = 'Reclaim', Label = "<LOC customlobby_0063>Reclaim", Values = { { Key = 'Mass', Icon = MassIcon }, { Key = 'Energy', Icon = EnergyIcon } } },
}

--- Formats a resource amount compactly: 1016424 -> "1.0M", 119858 -> "120k", 950 -> "950".
---@param amount number
---@return string
function FormatAmount(amount)
    if amount >= 1000000 then
        return string.format("%.1fM", amount / 1000000)
    elseif amount >= 1000 then
        return string.format("%.0fk", amount / 1000)
    end
    return string.format("%d", math.floor(amount))
end

---@class UICustomLobbyMapFactsCell
---@field Group Group
---@field Label Text
---@field Line Bitmap | false                                  # between it and the cell before
---@field Values { Text: Text, Icon: Bitmap | false }[]
---@field Tip { Title: string, Body: string }

---@class UICustomLobbyMapFacts : Group
---@field Trash TrashBag
---@field Folded boolean
---@field Cells table<string, UICustomLobbyMapFactsCell>
---@field Texts table<string, Text>                            # by the value's key
---@field Shown LazyVar<UILobbyScenarioInfo | false>
---@field Used LazyVar<number>                                 # what the cells take up together
---@field Tight LazyVar<boolean>                                # smaller, as the strip is too narrow
---@field ReclaimObserver LazyVar
---@field WidthObserver? LazyVar
local CustomLobbyMapFacts = ClassUI(Group) {

    ---@param self UICustomLobbyMapFacts
    ---@param parent Control
    ---@param folded? boolean
    __init = function(self, parent, folded)
        Group.__init(self, parent, "CustomLobbyMapFacts")
        self.Trash = TrashBag()
        self.Folded = folded or false
        self.Cells = {}
        self.Texts = {}
        self.Tight = self.Trash:Add(LazyVarCreate(false))
        for index, entry in ipairs(Cells) do
            self.Cells[entry.Key] = self:CreateCell(entry, index > 1 and not self.Folded)
        end

        self.Shown = self.Trash:Add(LazyVarCreate(false))
        local shown = self.Shown
        self.ReclaimObserver = self.Trash:Add(LazyVarDerive(
            function()
                local scenario = shown()
                if not scenario then
                    return false
                end
                local mass, energy = CustomLobbyMapReclaim.Of(scenario)
                return { Mass = mass, Energy = energy }
            end,
            function(reclaimLazy) self:ShowReclaim(reclaimLazy()) end))
    end,

    ---@param self UICustomLobbyMapFacts
    ---@param entry table
    ---@param divided boolean
    ---@return UICustomLobbyMapFactsCell
    CreateCell = function(self, entry, divided)
        local group = Group(self, "CustomLobbyMapFactsCell")
        ---@type UICustomLobbyMapFactsCell
        local cell = { Group = group, Values = {}, Tip = { Title = LOC(entry.Label), Body = "" }, Line = divided and Style.Divider(self) or false }
        cell.Label = UIUtil.CreateText(group, entry.Label, Style.Size.Small, Style.Font.Body)
        cell.Label:SetColor(Style.Color.TextMuted)
        cell.Label:DisableHitTest()
        for index, value in ipairs(entry.Values) do
            local text = UIUtil.CreateText(group, "", Style.Size.Label, Style.Font.Strong)
            text:SetColor(Style.Color.TextBright)
            text:DisableHitTest()
            local icon = value.Icon and Bitmap(group, UIUtil.UIFile(value.Icon)) or false
            if icon then
                icon:DisableHitTest()
            end
            cell.Values[index] = { Text = text, Icon = icon }
            self.Texts[value.Key] = text
        end
        group.HandleEvent = function(control, event)
            if event.Type == 'MouseEnter' and cell.Tip.Body ~= "" then
                Tooltip.CreateMouseoverDisplay(control, { text = cell.Tip.Title, body = cell.Tip.Body }, nil, true)
            elseif event.Type == 'MouseExit' then
                Tooltip.DestroyMouseoverDisplay()
            end
            return false
        end
        return cell
    end,

    ---@param self UICustomLobbyMapFacts
    __post_init = function(self)
        LayoutHelpers.SetHeight(self, self.Folded and FoldedHeight or Height)
        local scale = LayoutHelpers.ScaleNumber
        local tight = self.Tight
        local function iconSize() return scale(tight() and TightIcon or IconSize) end
        local function iconGap() return scale(tight() and TightIconGap or IconGap) end
        local function valueGap() return scale(tight() and TightValueGap or ValueGap) end
        local cells = {}
        for index, entry in ipairs(Cells) do
            local cell = self.Cells[entry.Key]
            cells[index] = cell
            local row = self.Folded and index > 2 and 1 or 0
            Layouter(cell.Group):AtTopIn(self, row * (FoldedHeight - Height)):Height(Height):End()
            Layouter(cell.Label):AtTopIn(cell.Group):End()
            if self.Folded then
                LayoutHelpers.AtLeftIn(cell.Label, cell.Group)
            else
                LayoutHelpers.AtHorizontalCenterIn(cell.Label, cell.Group)
            end

            local values, previous = cell.Values, false
            -- not from where they are: that depends on how wide all cells are
            local function valuesWidth()
                local wide = 0
                for place, value in ipairs(values) do
                    wide = wide + (place > 1 and valueGap() or 0) + value.Text.TextAdvance()
                        + (value.Icon and iconSize() + iconGap() or 0)
                end
                return wide
            end
            for _, entryValue in ipairs(values) do
                local text, icon, before = entryValue.Text, entryValue.Icon, previous
                Layouter(text):AtTopIn(cell.Group, ValueTop):End()
                text.Left:Set(function()
                    local left = before and before.Text.Left() + before.Text.TextAdvance() + valueGap() + (before.Icon and iconSize() + iconGap() or 0)
                        or cell.Group.Left() + (self.Folded and 0 or (cell.Group.Width() - valuesWidth()) / 2)
                    return math.floor(left)
                end)
                if icon then
                    Layouter(icon):AtVerticalCenterIn(text):Width(iconSize):Height(iconSize):End()
                    icon.Left:Set(function() return math.floor(text.Left() + text.TextAdvance() + iconGap()) end)
                end
                previous = entryValue
            end
            cell.Group.Width:Set(function() return math.ceil(math.max(cell.Label.TextAdvance(), valuesWidth())) end)
        end

        if self.Folded then
            for index, cell in ipairs(cells) do
                local second = math.mod(index, 2) == 0
                cell.Group.Left:Set(function() return math.floor(self.Left() + (second and self.Width() / 2 or 0)) end)
            end
            return
        end

        -- the room that is left goes around the cells, with a line in the middle between two
        self.Used = self.Trash:Add(LazyVarCreate(0))
        self.Used:Set(function()
            local used = 0
            for _, cell in cells do
                used = used + cell.Group.Width()
            end
            return used
        end)
        local count = table.getn(cells)
        local function gap() return math.max(scale(4), (self.Width() - self.Used()) / count) end
        for index, cell in ipairs(cells) do
            local own, before = cell, cells[index - 1]
            if before then
                own.Group.Left:Set(function() return math.floor(before.Group.Right() + gap()) end)
                Layouter(own.Line):AtTopIn(self, 3):AtBottomIn(self, 3):Width(1):End()
                own.Line.Left:Set(function() return math.floor(own.Group.Left() - gap() / 2) end)
            else
                own.Group.Left:Set(function() return math.floor(self.Left() + math.max(0, self.Width() - self.Used() - (count - 1) * gap()) / 2) end)
            end
        end
        -- the owner sets the width later
        self.Trash:Add(ForkThread(function()
            WaitFrames(1)
            self.WidthObserver = self.Trash:Add(LazyVarDerive(self.Width, function(widthLazy)
                widthLazy()
                self:Fit(true)
            end))
        end))
    end,

    --- Makes the texts and icons smaller where the cells don't fit beside each other.
    ---@param self UICustomLobbyMapFacts
    ---@param first? boolean       # the width is known by now
    Fit = function(self, first)
        if not (first or self.WidthObserver) then
            return
        end
        self:SetTight(false)
        local least = (table.getn(Cells) - 1) * LayoutHelpers.ScaleNumber(LeastGap)
        if self.Used() + least > self.Width() then
            self:SetTight(true)
        end
    end,

    ---@param self UICustomLobbyMapFacts
    ---@param tight boolean
    SetTight = function(self, tight)
        if self.Tight() == tight then
            return
        end
        self.Tight:Set(tight)
        for _, cell in self.Cells do
            cell.Label:SetFont(Style.Font.Body, Style.Size.Small - (tight and 2 or 0))
            for _, value in cell.Values do
                value.Text:SetFont(Style.Font.Strong, Style.Size.Label - (tight and 2 or 0))
            end
        end
    end,

    --- Shows the facts of a map.
    ---@param self UICustomLobbyMapFacts
    ---@param scenario UILobbyScenarioInfo | false
    ---@param armies number
    ---@param markers UICustomLobbyScenarioMarkers | nil | false
    SetScenario = function(self, scenario, armies, markers)
        if not scenario then
            self.Shown:Set(false)
            return
        end
        local width, height = CustomLobbyMapCatalog.SizeInKm(scenario)
        -- a square map with one number, as in the list of maps: next to the reclaim there is no room for both
        self.Texts.Size:SetText(width and width == height and width .. " km"
            or (width or Unknown) .. " x " .. (height or Unknown) .. " km")
        self.Texts.Players:SetText(tostring(armies))

        local tip = self.Cells.Deposits.Tip
        if markers and not scenario.hidePreviewMarkers then
            local mass, hydros = table.getsize(markers.MassPoints or {}), table.getsize(markers.HydroPoints or {})
            self.Texts.MassPoints:SetText(tostring(mass))
            self.Texts.Hydros:SetText(tostring(hydros))
            local each = armies > 0 and mass / armies or 0
            tip.Body = LOCF("<LOC customlobby_0111>Mass points: %s, for each player %s. Hydrocarbons: %s.", mass,
                each == math.floor(each) and tostring(each) or string.format("%.1f", each), hydros)
        else
            self.Texts.MassPoints:SetText(Unknown)
            self.Texts.Hydros:SetText(Unknown)
            tip.Body = LOC("<LOC customlobby_0112>The map keeps this to itself.")
        end
        self:Fit()
        self.Shown:Set(scenario)
        CustomLobbyMapReclaim.Request(scenario)
    end,

    ---@param self UICustomLobbyMapFacts
    ---@param reclaim { Mass: number | false, Energy: number | false } | false
    ShowReclaim = function(self, reclaim)
        local mass, energy = reclaim and reclaim.Mass, reclaim and reclaim.Energy
        self.Texts.Mass:SetText(mass and FormatAmount(mass) or Unknown)
        self.Texts.Energy:SetText(energy and FormatAmount(energy) or Unknown)
        self:Fit()
        self.Cells.Reclaim.Tip.Body = mass
            and LOCF("<LOC customlobby_0113>What trees, rocks and wrecks hold when the game starts: %s mass and %s energy.",
                math.floor(mass), math.floor(energy))
            or LOC("<LOC customlobby_0114>Nobody has counted what this map has to reclaim. The FAF client can.")
    end,

    ---@param self UICustomLobbyMapFacts
    OnDestroy = function(self)
        Tooltip.DestroyMouseoverDisplay()
        self.Trash:Destroy()
    end,
}

---@param parent Control
---@param folded? boolean      # in two rows
---@return UICustomLobbyMapFacts
Create = function(parent, folded)
    return CustomLobbyMapFacts(parent, folded)
end
