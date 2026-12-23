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

-- One unit's data drawn as a card: a header in the faction's colour, health bars, then the sections of
-- `CustomLobbyUnitStats` in the order and arrangement of the community's unit database.
--
-- The card is a stack of lines with fixed heights below the header. MAUI can't clip a control to its
-- parent, so scrolling moves the lines and hides those that aren't entirely inside the card.
-- Used by the hover card (CustomLobbyUnitHover) and the comparison (CustomLobbyUnitCompare).

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")
local WrapText = import("/lua/maui/text.lua").WrapText

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local CustomLobbyUnitStats = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitstats.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor
local Scale = LayoutHelpers.ScaleNumber

local Pad = Style.Space.Lg
local HeaderHeight = 68
local IconSize = 52
local LineHeight = 16
local TitleHeight = 27
local BarHeight = 18
local CostIconSize = 14

-- the unit database's colours: the faction as a tint over the card, and the bars
local FactionTints = {
    UEF = '3a2d78b2',
    CYBRAN = '33df2d0e',
    AEON = '3a19b340',
    SERAPHIM = '33fcb419',
    NOMADS = '33e17d23',
}
local HealthColor = 'ff1f7a1f'
local ShieldColor = 'ff007a7a'

local IconPath = '/textures/ui/common/game/unit-build-over-panel/'
local CostIcons = {
    { Key = "Mass", Texture = IconPath .. 'mass.dds' },
    { Key = "Energy", Texture = IconPath .. 'energy.dds' },
    { Key = "Time", Texture = IconPath .. 'build-time.dds' },
}

-- the weapon columns to give up first when a unit has more than fit
local DispensableColumns = { "moving", "RNG", "DoT", "HP", "/mass" }

---@class UICustomLobbyUnitCardLine
---@field Control Group
---@field Y number         # scaled, from the top of the lines
---@field Height number    # scaled

---@class UICustomLobbyUnitCardOptions
---@field Width number                  # unscaled
---@field MaxHeight? number             # scaled; leaves out the last sections if they don't fit
---@field Hint? string                  # a last line

---@class UICustomLobbyUnitCard : Group
---@field CardWidth number
---@field Lines UICustomLobbyUnitCardLine[]
---@field LinesHeight number            # scaled, of all lines
---@field Offset number                 # scaled, how far the lines are scrolled
---@field Background Bitmap
---@field Tint Bitmap
---@field Header Group
---@field Body Group
---@field Icon Bitmap
---@field Name Text
---@field Title Text
---@field Emblem Bitmap | false
local CustomLobbyUnitCard = ClassUI(Group) {

    ---@param self UICustomLobbyUnitCard
    ---@param parent Control
    ---@param description UICustomLobbyUnitDescription
    ---@param icon FileName
    ---@param options UICustomLobbyUnitCardOptions
    __init = function(self, parent, description, icon, options)
        Group.__init(self, parent, "CustomLobbyUnitCard")
        self.CardWidth = options.Width
        self.Lines = {}
        self.LinesHeight = 0
        self.Offset = 0
        self.Width:Set(Scale(options.Width))

        self.Background = Bitmap(self)
        self.Background:SetSolidColor(Style.Color.BackdropDeep)
        self.Tint = Bitmap(self.Background)
        self.Tint:SetSolidColor(FactionTints[description.Faction] or Style.Color.Transparent)
        self.Tint:DisableHitTest()

        self.Header = Group(self, "Header")
        self.Body = Group(self, "Body")
        self:CreateHeader(description, icon)

        for _, bar in { { description.Health, HealthColor }, { description.Shield, ShieldColor } } do
            if bar[1] then
                self:AddBar(bar[1], bar[2])
            end
        end
        self:AddSections(description.Sections, options)
        if options.Hint then
            self:AddText(options.Hint, Style.Color.TextSecondary)
        end
    end,

    ---@param self UICustomLobbyUnitCard
    __post_init = function(self)
        Layouter(self.Background):Fill(self):End()
        Layouter(self.Tint):Fill(self):Over(self.Background, 1):End()
        Layouter(self.Header):AtLeftIn(self):AtRightIn(self):AtTopIn(self):Height(HeaderHeight):Over(self, 5):End()
        Layouter(self.Body):AtLeftIn(self, Pad):AtRightIn(self, Pad):AnchorToBottom(self.Header):AtBottomIn(self, Pad):Over(self, 5):End()

        Layouter(self.Icon):AtLeftTopIn(self.Header, Pad, Pad):Width(IconSize):Height(IconSize):End()
        if self.Emblem then
            Layouter(self.Emblem):AtRightTopIn(self.Header, Pad, Pad):Width(IconSize):Height(IconSize):End()
        end
        Layouter(self.Name):AtLeftIn(self.Header, 2 * Pad + IconSize):AtTopIn(self.Header, Style.Space.Md):End()
        Layouter(self.Title):AtLeftIn(self.Header, 2 * Pad + IconSize):AtTopIn(self.Header, 27):End()
    end,

    --- The height the card needs to show everything, scaled.
    ---@param self UICustomLobbyUnitCard
    ---@return number
    FullHeight = function(self)
        return Scale(HeaderHeight) + self.LinesHeight + Scale(Pad)
    end,

    --- Scrolls the lines by `offset` from their start and hides those outside the card. Needs the card's
    --- height, so call it once the card is laid out.
    ---@param self UICustomLobbyUnitCard
    ---@param offset number   # scaled
    SetOffset = function(self, offset)
        self.Offset = offset
        local visible = self.Body.Height()
        for _, line in self.Lines do
            local top = line.Y - offset
            line.Control.Top:Set(self.Body.Top() + top)
            if top >= 0 and top + line.Height <= visible + 1 then
                line.Control:Show()
            else
                line.Control:Hide()
            end
        end
    end,

    ---------------------------------------------------------------------------
    --#region Building blocks

    ---@param self UICustomLobbyUnitCard
    ---@param description UICustomLobbyUnitDescription
    ---@param icon FileName
    CreateHeader = function(self, description, icon)
        local header = self.Header
        self.Icon = Bitmap(header, icon)

        self.Emblem = false
        local emblem = '/textures/ui/common/faction_icon-lg/' .. string.lower(description.Faction) .. '_med.dds'
        if description.Faction ~= "" and DiskGetFileInfo(emblem) then
            self.Emblem = Bitmap(header, emblem)
            self.Emblem:SetAlpha(0.35)
        end

        -- a unit without a name of its own is headed by what it is
        local name, title = description.Name, description.Title
        if name == "" then
            name, title = title, ""
        end
        local width = self.CardWidth - IconSize - 3 * Pad - 16   -- clear of the corner, where the comparison has a button
        self.Name = self:CreateText(header, name, Style.Size.Title, Style.Color.White, width, Style.Font.Title)
        self.Title = self:CreateText(header, title, Style.Size.Body, Style.Color.TextBody, width)
        self:CreateCosts(header, description.Cost, function(costs)
            Layouter(costs):AtLeftIn(header, 2 * Pad + IconSize):AtTopIn(header, 46):End()
        end)
        header:DisableHitTest()
    end,

    --- A text that ends at `width` instead of running on.
    ---@param self UICustomLobbyUnitCard
    ---@param parent Control
    ---@param text string
    ---@param size number
    ---@param color Color
    ---@param width? number    # unscaled
    ---@param font? string
    ---@return Text
    CreateText = function(self, parent, text, size, color, width, font)
        local control = UIUtil.CreateText(parent, text, size, font or Style.Font.Body)
        control:SetColor(color)
        control:DisableHitTest()
        if width and control.Width() > Scale(width) then
            control:SetClipToWidth(true)
            control.Width:Set(Scale(width))
        end
        return control
    end,

    --- Mass, energy and build time behind their icons. `place` puts the group; its width follows.
    ---@param self UICustomLobbyUnitCard
    ---@param parent Control
    ---@param cost UICustomLobbyUnitCost
    ---@param place fun(costs: Group)
    CreateCosts = function(self, parent, cost, place)
        local costs = Group(parent, "Costs")
        local x = 0
        for _, kind in CostIcons do
            local value = cost[kind.Key]
            if value > 0 then
                local icon = Bitmap(costs, kind.Texture)
                Layouter(icon):AtLeftIn(costs, x):AtVerticalCenterIn(costs):Width(CostIconSize):Height(CostIconSize):End()
                local text = self:CreateText(costs, CustomLobbyUnitStats.FormatNumber(value), Style.Size.Body, Style.Color.White)
                Layouter(text):AtLeftIn(costs, x + CostIconSize + 3):AtVerticalCenterIn(costs):End()
                x = x + CostIconSize + 3 + text.Width() / Scale(1) + Style.Space.Lg
            end
        end
        Layouter(costs):Width(math.max(1, x)):Height(LineHeight):End()
        place(costs)
    end,

    --- Adds an empty line of the given height.
    ---@param self UICustomLobbyUnitCard
    ---@param height number   # unscaled
    ---@return Group
    AddLine = function(self, height)
        local control = Group(self.Body, "Line")
        Layouter(control):AtLeftIn(self.Body):AtRightIn(self.Body):Height(height):End()
        table.insert(self.Lines, { Control = control, Y = self.LinesHeight, Height = Scale(height) })
        self.LinesHeight = self.LinesHeight + Scale(height)
        return control
    end,

    ---@param self UICustomLobbyUnitCard
    ---@param bar UICustomLobbyUnitBar
    ---@param color Color
    AddBar = function(self, bar, color)
        local line = self:AddLine(BarHeight + 2)
        local fill = Bitmap(line)
        fill:SetSolidColor(color)
        Layouter(fill):AtLeftIn(line):AtTopIn(line):Width(self.CardWidth - 2 * Pad - 110):Height(BarHeight):End()
        local text = self:CreateText(line, bar.Text, Style.Size.Body, Style.Color.White)
        Layouter(text):AtCenterIn(fill):Over(fill, 1):End()
        local perMass = self:CreateText(line, bar.PerMass, Style.Size.Body, Style.Color.TextBody)
        Layouter(perMass):AtRightIn(line):AtVerticalCenterIn(fill):End()
    end,

    ---@param self UICustomLobbyUnitCard
    ---@param title string
    AddTitle = function(self, title)
        local line = self:AddLine(TitleHeight)
        local text = self:CreateText(line, title, Style.Size.Label, Style.Color.TextBright, nil, Style.Font.Title)
        Layouter(text):AtLeftIn(line):AtBottomIn(line, 3):End()
        local rule = Style.Divider(line)
        Layouter(rule):AtLeftIn(line):AtRightIn(line):AtBottomIn(line, 1):Height(1):End()
    end,

    --- Adds text over as many lines as it needs.
    ---@param self UICustomLobbyUnitCard
    ---@param text string
    ---@param color Color
    AddText = function(self, text, color)
        local measure = self:CreateText(self.Body, "", Style.Size.Small, color)
        Layouter(measure):AtLeftTopIn(self.Body):End()
        local width = Scale(self.CardWidth - 2 * Pad)
        local wrapped = WrapText(text, width, function(part) return measure:GetStringAdvance(part) end)
        measure:Destroy()
        for _, part in wrapped do
            local line = self:AddLine(LineHeight)
            local control = self:CreateText(line, part, Style.Size.Small, color)
            Layouter(control):AtLeftIn(line):AtVerticalCenterIn(line):End()
        end
    end,

    --- Adds label/value pairs, two to a line where both fit in half of it.
    ---@param self UICustomLobbyUnitCard
    ---@param stats UICustomLobbyUnitStat[]
    ---@param indent number
    AddStats = function(self, stats, indent)
        local full = self.CardWidth - 2 * Pad - indent
        local half = full / 2
        local line
        for _, stat in stats do
            local pair = Group(self.Body, "Stat")
            local label = self:CreateText(pair, stat.Label .. ":", Style.Size.Small, Style.Color.TextSecondary)
            local labelWidth = label.Width() / Scale(1) + Style.Space.Sm
            local value = self:CreateText(pair, stat.Value, Style.Size.Body, Style.Color.White, full - labelWidth)
            Layouter(label):AtLeftIn(pair):AtVerticalCenterIn(pair):End()
            Layouter(value):AtLeftIn(pair, labelWidth):AtVerticalCenterIn(pair):End()

            local wide = labelWidth + value.Width() / Scale(1) > half - Style.Space.Lg
            local right = line and not wide
            if not right then
                line = self:AddLine(LineHeight)
            end
            pair:SetParent(line)
            Layouter(pair):AtLeftIn(line, indent + (right and half or 0)):AtTopIn(line):Width(half):Height(LineHeight):End()
            if right or wide then
                line = nil
            end
        end
    end,

    ---@param self UICustomLobbyUnitCard
    ---@param list string[]
    AddList = function(self, list)
        local half = (self.CardWidth - 2 * Pad) / 2
        local line
        for index, entry in list do
            local right = math.mod(index, 2) == 0
            if not right then
                line = self:AddLine(LineHeight)
            end
            local text = self:CreateText(line, entry, Style.Size.Small, Style.Color.TextBody, half - Style.Space.Lg)
            Layouter(text):AtLeftIn(line, right and half or 0):AtVerticalCenterIn(line):End()
        end
    end,

    --- Adds something with its cost on the right.
    ---@param self UICustomLobbyUnitCard
    ---@param cost UICustomLobbyUnitCost
    AddCost = function(self, cost)
        local line = self:AddLine(LineHeight + 2)
        local costsWidth = 0
        self:CreateCosts(line, cost, function(costs)
            costsWidth = costs.Width() / Scale(1)
            Layouter(costs):AtRightIn(line):AtVerticalCenterIn(line):End()
        end)
        local name = self:CreateText(line, cost.Name, Style.Size.Body, Style.Color.Gold,
            self.CardWidth - 2 * Pad - costsWidth - Style.Space.Lg)
        Layouter(name):AtLeftIn(line):AtVerticalCenterIn(line):End()
    end,

    --- Adds the weapon table. Columns are as wide as their widest text, and the names get the rest.
    ---@param self UICustomLobbyUnitCard
    ---@param section UICustomLobbyUnitSection
    AddWeapons = function(self, section)
        local gap = Style.Space.Lg
        local columnCount = table.getn(section.Columns)

        -- the header is a row like the others
        local rows = { { Cells = section.Columns, Header = true, Detail = "" } }
        for _, row in section.Rows do
            table.insert(rows, row)
        end

        local lines, cells, widths = {}, {}, {}
        for r, row in rows do
            lines[r] = self:AddLine(LineHeight)
            cells[r] = {}
            for column = 2, columnCount do
                local color = (row.Header and Style.Color.TextSecondary) or (row.Child and Style.Color.TextBody) or Style.Color.White
                local text = self:CreateText(lines[r], row.Cells[column], Style.Size.Small, color)
                cells[r][column] = text
                widths[column] = math.max(widths[column] or 0, text.Width() / Scale(1))
            end
        end

        local room = self.CardWidth - 2 * Pad - 90
        local used = 0
        for column = 2, columnCount do
            used = used + widths[column] + gap
        end
        for _, title in DispensableColumns do
            for column = 2, columnCount do
                if used > room and widths[column] and section.Columns[column] == title then
                    used = used - widths[column] - gap
                    widths[column] = nil
                end
            end
        end

        for r, row in rows do
            local line = lines[r]
            local right = 0
            for column = columnCount, 2, -1 do
                local text = cells[r][column]
                if widths[column] then
                    Layouter(text):AtRightIn(line, right):AtVerticalCenterIn(line):End()
                    right = right + widths[column] + gap
                else
                    text:Destroy()
                end
            end
            if not row.Header then
                local indent = row.Child and Style.Space.Lg or 0
                local name = self:CreateText(line, row.Cells[1], Style.Size.Small,
                    row.Child and Style.Color.TextBody or Style.Color.Gold, self.CardWidth - 2 * Pad - right - indent)
                Layouter(name):AtLeftIn(line, indent):AtVerticalCenterIn(line):End()
            end
            if row.Detail ~= "" then
                Tooltip.AddControlTooltipManual(line, row.Cells[1], row.Detail)
            end
        end

        for _, note in section.Notes do
            self:AddText(note, Style.Color.TextSecondary)
        end
    end,

    ---@param self UICustomLobbyUnitCard
    ---@param section UICustomLobbyUnitSection
    AddSection = function(self, section)
        self:AddTitle(section.Title)
        if section.Stats then
            self:AddStats(section.Stats, 0)
        end
        for _, cost in section.Costs or {} do
            self:AddCost(cost)
        end
        if section.Rows then
            self:AddWeapons(section)
        end
        if section.List then
            self:AddList(section.List)
        end
        for _, upgrade in section.Upgrades or {} do
            self:AddCost(upgrade.Cost)
            self:AddStats(upgrade.Stats, Style.Space.Lg)
        end
    end,

    --- Adds the sections, as many as fit in the height the card may have.
    ---@param self UICustomLobbyUnitCard
    ---@param sections UICustomLobbyUnitSection[]
    ---@param options UICustomLobbyUnitCardOptions
    AddSections = function(self, sections, options)
        local room = options.MaxHeight and options.MaxHeight - Scale(LineHeight)
        for _, section in sections do
            local count, height = table.getn(self.Lines), self.LinesHeight
            self:AddSection(section)
            if room and self:FullHeight() > room then
                for index = table.getn(self.Lines), count + 1, -1 do
                    self.Lines[index].Control:Destroy()
                    table.remove(self.Lines, index)
                end
                self.LinesHeight = height
                return
            end
        end
    end,

    --#endregion
}

---@param parent Control
---@param description UICustomLobbyUnitDescription
---@param icon FileName
---@param options UICustomLobbyUnitCardOptions
---@return UICustomLobbyUnitCard
Create = function(parent, description, icon, options)
    return CustomLobbyUnitCard(parent, description, icon, options)
end

-------------------------------------------------------------------------------
--#region Debugging

function __moduleinfo.OnDirty()
    ForkThread(
        function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end
    )
end

--#endregion
