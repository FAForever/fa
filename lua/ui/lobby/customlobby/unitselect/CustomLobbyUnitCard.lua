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

-- One unit's data drawn as the comparison of FAF's unit database draws it (https://unitdb.faforever.com): a card in
-- the faction's colours with the unit and its costs on top, the health bars, then the sections of
-- `CustomLobbyUnitStats`, each under a band with its title. Two short sections share a band.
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
local CustomLobbyUnitArt = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitart.lua")
local CustomLobbyUnitStats = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitstats.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor
local Scale = LayoutHelpers.ScaleNumber

-- the database's measures
local Pad = 10
local HeaderHeight = 80
local IconSize = 64
local SignSize = 16
local BarHeight, BarShare = 16, 0.66
local LineHeight = 20
local TitleHeight = 29              -- of the band
local TitleGap = 5                  -- below it
local StrongSize = 16               -- of the title of a section that stands out
local FootHeight = 5
local CostIconSize = 18
local DotSize = 8
local MostInHalf = 3                -- so many entries a section may have to share its band with another

--- The database's colours: the sections' band, the line over it, and the dots in front of the abilities.
local Looks = {
    UEF = { Texture = 'uef', Band = 'ff0a202f', Line = 'ff0f344e', Dot = 'ff2d78b2' },
    CYBRAN = { Texture = 'cybran', Band = 'ff350c07', Line = 'ff581105', Dot = 'ffdf2d0e' },
    AEON = { Texture = 'aeon', Band = 'ff07320f', Line = 'ff074f18', Dot = 'ff19b340' },
    SERAPHIM = { Texture = 'seraphim', Band = 'ff3a2906', Line = 'ff634507', Dot = 'fffcb419' },
    NOMADS = { Texture = 'nomads', Band = 'ff3a1e0a', Line = 'ff5f320c', Dot = 'ffe17d23' },
}
local CardCorner, CardSize = 16, 48     -- of the card's texture

local White = 'ffffffff'
local TableLine, GroupLine = '1affffff', '80ffffff'

local IconPath = '/textures/ui/common/game/unit-build-over-panel/'
local CostIcons = {
    { Key = "Mass", Texture = IconPath .. 'mass.dds' },
    { Key = "Energy", Texture = IconPath .. 'energy.dds' },
    { Key = "Time", Texture = IconPath .. 'build-time.dds' },
}

-- how the weapon table gets narrower until it fits: the size of its text and the room beside it. After that it gives up
-- these columns
local TableSteps = { { 12, 7 }, { 12, 5 }, { 12, 4 }, { 11, 4 }, { 11, 3 }, { 10, 3 }, { 10, 2 } }
local DispensableColumns = { "RNG\nmoving", "RNG", "DoT", "HP", "MV", "DPS\nmass" }
local TableLineHeight = 13

---@param text string
---@return string[]
local function LinesOf(text)
    local lines = {}
    for line in string.gfind(text, "[^\n]+") do
        table.insert(lines, line)
    end
    return lines
end

---@class UICustomLobbyUnitCardLine
---@field Control Group
---@field Y number         # scaled, from the top of the lines
---@field Height number    # scaled

---@class UICustomLobbyUnitCardOptions
---@field Width number                  # unscaled
---@field MaxHeight? number             # scaled; leaves out the last sections if they don't fit
---@field Details? boolean              # lists the single weapons of a group, and what is special about them
---@field Hint? string                  # a last line

--- Puts an entry of a section on a line.
---@alias UICustomLobbyUnitCardFill fun(line: Group, left: number)

---@class UICustomLobbyUnitCard : Group
---@field CardWidth number
---@field Look table
---@field Details boolean
---@field Lines UICustomLobbyUnitCardLine[]
---@field LinesHeight number            # scaled, of all lines
---@field Offset number                 # scaled, how far the lines are scrolled
---@field Pieces Bitmap[][]             # the card itself, by row and column
---@field Header Group
---@field Body Group
---@field Ground Bitmap | false
---@field Icon Bitmap
---@field Sign Bitmap | false
---@field Name Text
---@field Title Text
---@field Costs Group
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
        self.Look = Looks[description.Faction] or Looks.NOMADS
        self.Details = options.Details or false
        self.Lines = {}
        self.LinesHeight = 0
        self.Offset = 0
        self.Width:Set(Scale(options.Width))

        self.Pieces = {}
        for row = 1, 3 do
            self.Pieces[row] = {}
            for column = 1, 3 do
                local piece = Bitmap(self)
                piece:SetTexture(CustomLobbyUnitArt.Folder .. 'card-' .. self.Look.Texture .. '.png', 0)
                piece:DisableHitTest()
                self.Pieces[row][column] = piece
            end
        end

        self.Header = Group(self, "Header")
        self.Body = Group(self, "Body")
        self:CreateHeader(description, icon)

        self:AddBar(description.Health, 'bar-health.png')
        self:AddBar(description.Shield, 'bar-shield.png')
        self:AddSections(description.Sections, options)
        if options.Hint then
            self:AddLine(3)
            self:AddText(options.Hint, Style.Size.Small, 'b3ffffff')
        end
    end,

    ---@param self UICustomLobbyUnitCard
    __post_init = function(self)
        local edge = { 0, CardCorner / CardSize, 1 - CardCorner / CardSize, 1 }
        for row = 1, 3 do
            for column = 1, 3 do
                local piece, r, c = self.Pieces[row][column], row, column
                local corner = Scale(CardCorner)
                piece.Left:Set(function() return c == 3 and self.Right() - corner or self.Left() + (c == 2 and corner or 0) end)
                piece.Top:Set(function() return r == 3 and self.Bottom() - corner or self.Top() + (r == 2 and corner or 0) end)
                piece.Width:Set(function() return c == 2 and self.Width() - 2 * corner or corner end)
                piece.Height:Set(function() return r == 2 and self.Height() - 2 * corner or corner end)
                piece.Depth:Set(function() return self.Depth() + 1 end)
                piece:SetUV(edge[c], edge[r], edge[c + 1], edge[r + 1])
            end
        end
        Layouter(self.Header):AtLeftIn(self):AtRightIn(self):AtTopIn(self):Height(HeaderHeight):Over(self, 5):End()
        Layouter(self.Body):AtLeftIn(self):AtRightIn(self):AnchorToBottom(self.Header):AtBottomIn(self, FootHeight):Over(self, 5):End()

        Layouter(self.Icon):AtLeftTopIn(self.Header, Pad + 1, Pad + 1):Width(IconSize):Height(IconSize):Over(self.Header, 3):End()
        if self.Ground then
            Layouter(self.Ground):Fill(self.Icon):Over(self.Header, 2):End()
        end
        if self.Sign then
            Layouter(self.Sign):AtLeftTopIn(self.Icon, 2, 2):Over(self.Header, 4):End()
        end
        if self.Emblem then
            Layouter(self.Emblem):AtRightTopIn(self.Header, Pad, Pad):Width(IconSize):Height(IconSize):Over(self.Header, 1):End()
        end
        local left = Pad + IconSize + 10
        if self.Title:GetText() == "" then
            Layouter(self.Name):AtLeftIn(self.Header, left):AtTopIn(self.Header, Pad + 7):Over(self.Header, 3):End()
        else
            Layouter(self.Name):AtLeftIn(self.Header, left):AtTopIn(self.Header, Pad - 3):Over(self.Header, 3):End()
        end
        Layouter(self.Title):AtLeftIn(self.Header, left):AtTopIn(self.Header, Pad + 24):Over(self.Header, 3):End()
        Layouter(self.Costs):AtLeftIn(self.Header, left):AtTopIn(self.Header, Pad + 45):Over(self.Header, 3):End()
    end,

    --- The height the card needs to show everything, scaled.
    ---@param self UICustomLobbyUnitCard
    ---@return number
    FullHeight = function(self)
        return Scale(HeaderHeight) + self.LinesHeight + Scale(FootHeight)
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
        self.Icon = Bitmap(header)
        self.Icon:SetTexture(CustomLobbyUnitArt.GetIcon(icon), 0)
        self.Ground = description.Ground and Bitmap(header, UIUtil.UIFile('/icons/units/' .. description.Ground .. '_up.dds')) or false

        self.Sign = false
        local sign = CustomLobbyUnitArt.GetSign(description.Sign or nil, description.Faction)
        if sign then
            self.Sign = Bitmap(header)
            self.Sign:SetTexture(sign.Texture, 0)
            self.Sign:SetUV(sign.UV[1], sign.UV[2], sign.UV[3], sign.UV[4])
            local shrink = math.min(1, SignSize / math.max(sign.Width, sign.Height))
            Layouter(self.Sign):Width(sign.Width * shrink):Height(sign.Height * shrink)
        end

        self.Emblem = false
        local emblem = '/textures/ui/common/faction_icon-lg/' .. string.lower(description.Faction) .. '_med.dds'
        if description.Faction ~= "" and DiskGetFileInfo(emblem) then
            self.Emblem = Bitmap(header, emblem)
            self.Emblem:SetAlpha(0.3)
        end

        -- a unit without a name of its own is headed by what it is
        local name, title = description.Name, description.Title
        if name == "" then
            name, title = title, ""
        end
        local width = self.CardWidth - IconSize - 3 * Pad
        self.Name = self:CreateText(header, name, Style.Size.Title, White, width, Style.Font.Title)
        self.Title = self:CreateText(header, title, description.Strong and Style.Size.Body or Style.Size.Small,
            description.Strong and self.Look.Dot or White, width, description.Strong and Style.Font.Strong or nil)
        self.Costs = self:CreateCosts(header, description.Cost, Style.Size.Body + 2, CostIconSize)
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

    --- Mass, energy and build time behind their icons. The owner places the group.
    ---@param self UICustomLobbyUnitCard
    ---@param parent Control
    ---@param cost UICustomLobbyUnitCost
    ---@param size number          # of the text
    ---@param iconSize number
    ---@return Group
    CreateCosts = function(self, parent, cost, size, iconSize)
        local costs = Group(parent, "Costs")
        local x = 0
        for _, kind in CostIcons do
            local value = cost[kind.Key]
            if value > 0 then
                local icon = Bitmap(costs, kind.Texture)
                Layouter(icon):AtLeftIn(costs, x):AtVerticalCenterIn(costs):Width(iconSize):Height(iconSize):End()
                local text = self:CreateText(costs, CustomLobbyUnitStats.FormatCost(value), size, White)
                Layouter(text):AtLeftIn(costs, x + iconSize + 3):AtVerticalCenterIn(costs):End()
                x = x + iconSize + 3 + text.Width() / Scale(1) + 8
            end
        end
        Layouter(costs):Width(math.max(1, x - 8)):Height(iconSize):End()
        return costs
    end,

    --- Adds an empty line of the given height, as wide as the card.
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
    ---@param bar UICustomLobbyUnitBar | nil
    ---@param texture string
    AddBar = function(self, bar, texture)
        if not bar then
            return
        end
        local line = self:AddLine(BarHeight + 7)
        local width = (self.CardWidth - 2 * Pad) * BarShare
        local fill = Bitmap(line)
        fill:SetTexture(CustomLobbyUnitArt.Folder .. texture, 0)
        Layouter(fill):AtLeftIn(line, Pad):AtTopIn(line, 1):Width(width):Height(BarHeight):Over(line, 1):End()
        local text = self:CreateText(line, bar.Text, Style.Size.Body, White)
        text:SetDropShadow(true)
        Layouter(text):AtCenterIn(fill):Over(line, 2):End()
        local perMass = self:CreateText(line, bar.PerMass, Style.Size.Body, White)
        Layouter(perMass):AtLeftIn(line, Pad + width + 6):AtVerticalCenterIn(fill):Over(line, 2):End()
    end,

    --- Colours a line from edge to edge, inside the card's border, with a stronger line on top.
    ---@param self UICustomLobbyUnitCard
    ---@param line Group
    ---@param height number
    ---@param strong? boolean       # in the stronger of the faction's colours
    AddBand = function(self, line, height, strong)
        local band, top = Bitmap(line), Bitmap(line)
        band:SetSolidColor(strong and self.Look.Line or self.Look.Band)
        top:SetSolidColor(strong and self.Look.Dot or self.Look.Line)
        Layouter(band):AtLeftIn(line, 2):AtRightIn(line, 2):AtTopIn(line):Height(height):Over(line, 1):End()
        Layouter(top):AtLeftIn(line, 1):AtRightIn(line, 1):AtTopIn(line):Height(2):Over(line, 2):End()
    end,

    --- Adds the band with the title of a section, or of two beside each other.
    ---@param self UICustomLobbyUnitCard
    ---@param titles string[]
    ---@param strong? boolean
    AddTitle = function(self, titles, strong)
        self:AddLine(3)
        local line = self:AddLine(TitleHeight + TitleGap)
        self:AddBand(line, TitleHeight, strong)
        for index, title in titles do
            local text = self:CreateText(line, title, strong and StrongSize or Style.Size.Label, White, nil,
                strong and Style.Font.Strong or Style.Font.Title)
            Layouter(text):AtLeftIn(line, Pad + (index - 1) * (self.CardWidth - Pad) / 2):AtTopIn(line, 7):Over(line, 3):End()
        end
    end,

    --- How wide a text is, unscaled.
    ---@param self UICustomLobbyUnitCard
    ---@param text string
    ---@param size number
    ---@return number
    WidthOf = function(self, text, size)
        local ruler = self:CreateText(self.Body, text, size, White)
        local width = ruler.Width() / Scale(1)
        ruler:Destroy()
        return width
    end,

    --- Breaks a text into lines of a width.
    ---@param self UICustomLobbyUnitCard
    ---@param text string
    ---@param size number
    ---@param width number     # unscaled
    ---@return string[]
    Wrap = function(self, text, size, width)
        local ruler = self:CreateText(self.Body, "", size, White)
        local wrapped = WrapText(text, Scale(width), function(part) return ruler:GetStringAdvance(part) end)
        ruler:Destroy()
        return wrapped
    end,

    --- Adds text over as many lines as it needs.
    ---@param self UICustomLobbyUnitCard
    ---@param text string
    ---@param size number
    ---@param color Color
    AddText = function(self, text, size, color)
        for _, part in self:Wrap(text, size, self.CardWidth - 2 * Pad) do
            local line = self:AddLine(LineHeight - 3)
            local control = self:CreateText(line, part, size, color)
            Layouter(control):AtLeftIn(line, Pad):AtVerticalCenterIn(line):End()
        end
    end,

    --- A label with its value.
    ---@param self UICustomLobbyUnitCard
    ---@param stat UICustomLobbyUnitStat
    ---@param width number
    ---@return UICustomLobbyUnitCardFill
    StatEntry = function(self, stat, width)
        return function(line, left)
            local label = self:CreateText(line, stat.Label .. ":", Style.Size.Small, White)
            local labelWidth = label.Width() / Scale(1) + 4
            local value = self:CreateText(line, stat.Value, Style.Size.Body, White, width - labelWidth)
            Layouter(label):AtLeftIn(line, left):AtVerticalCenterIn(line):End()
            Layouter(value):AtLeftIn(line, left + labelWidth):AtVerticalCenterIn(line):End()
        end
    end,

    --- An ability behind a dot in the faction's colour.
    ---@param self UICustomLobbyUnitCard
    ---@param text string
    ---@param width number
    ---@return UICustomLobbyUnitCardFill
    ListEntry = function(self, text, width)
        return function(line, left)
            local dot = Bitmap(line)
            dot:SetTexture(CustomLobbyUnitArt.Folder .. 'dot.png', 0)
            dot:SetColorMask(self.Look.Dot)
            Layouter(dot):AtLeftIn(line, left):AtVerticalCenterIn(line):Width(DotSize):Height(DotSize):End()
            local label = self:CreateText(line, text, Style.Size.Body, White, width - DotSize - 5)
            Layouter(label):AtLeftIn(line, left + DotSize + 5):AtVerticalCenterIn(line):End()
        end
    end,

    --- The entries of a section, and which of them need more than half of the card.
    ---@param self UICustomLobbyUnitCard
    ---@param section UICustomLobbyUnitSection
    ---@return UICustomLobbyUnitCardFill[]
    ---@return boolean[]
    Entries = function(self, section)
        local half = (self.CardWidth - Pad) / 2 - 6
        local entries, wide = {}, {}
        for index, stat in section.Stats or {} do
            wide[index] = self:WidthOf(stat.Label .. ":", Style.Size.Small) + 4 + self:WidthOf(stat.Value, Style.Size.Body) > half
            entries[index] = self:StatEntry(stat, wide[index] and self.CardWidth - 2 * Pad or half)
        end
        for index, text in section.List or {} do
            wide[index] = self:WidthOf(text, Style.Size.Body) + DotSize + 5 > half
            entries[index] = self:ListEntry(text, wide[index] and self.CardWidth - 2 * Pad or half)
        end
        return entries, wide
    end,

    --- Adds the entries of a section, two to a line where both fit in half of it.
    ---@param self UICustomLobbyUnitCard
    ---@param section UICustomLobbyUnitSection
    AddEntries = function(self, section)
        local entries, wide = self:Entries(section)
        local line
        for index, fill in entries do
            if line and not wide[index] then
                fill(line, Pad + (self.CardWidth - Pad) / 2)
                line = nil
            else
                line = self:AddLine(LineHeight)
                fill(line, Pad)
                if wide[index] then
                    line = nil
                end
            end
        end
    end,

    --- Whether a section can share its band with another one, as in the database.
    ---@param self UICustomLobbyUnitCard
    ---@param section UICustomLobbyUnitSection | nil
    ---@return boolean
    IsShort = function(self, section)
        if not section or section.UnderBars or section.Rows or section.Upgrades or not table.empty(section.Costs or {})
            or table.getn(section.Stats or section.List or {}) > MostInHalf
        then
            return false
        end
        local _, wide = self:Entries(section)
        for _, isWide in wide do
            if isWide then
                return false
            end
        end
        return true
    end,

    --- Adds two short sections beside each other.
    ---@param self UICustomLobbyUnitCard
    ---@param left UICustomLobbyUnitSection
    ---@param right UICustomLobbyUnitSection
    AddPair = function(self, left, right)
        self:AddTitle({ left.Title, right.Title })
        local first, second = self:Entries(left), self:Entries(right)
        for index = 1, math.max(table.getn(first), table.getn(second)) do
            local line = self:AddLine(LineHeight)
            if first[index] then
                first[index](line, Pad)
            end
            if second[index] then
                second[index](line, Pad + (self.CardWidth - Pad) / 2)
            end
        end
    end,

    --- Adds something the unit builds by itself, with its cost.
    ---@param self UICustomLobbyUnitCard
    ---@param cost UICustomLobbyUnitCost
    AddCost = function(self, cost)
        self:AddLine(3)
        local line = self:AddLine(2 * LineHeight + 4)
        local rule = Bitmap(line)
        rule:SetSolidColor(self.Look.Line)
        Layouter(rule):AtLeftIn(line, 1):AtRightIn(line, 1):AtTopIn(line):Height(1):End()
        local name = self:CreateText(line, cost.Name, Style.Size.Small, White, self.CardWidth - 2 * Pad, Style.Font.Title)
        Layouter(name):AtLeftIn(line, Pad):AtTopIn(line, 4):End()
        Layouter(self:CreateCosts(line, cost, Style.Size.Body, CostIconSize - 2)):AtLeftIn(line, Pad):AtBottomIn(line, 3):End()
    end,

    --- Adds an upgrade: a band with its name and cost, and what it changes.
    ---@param self UICustomLobbyUnitCard
    ---@param upgrade UICustomLobbyUnitUpgrade
    AddUpgrade = function(self, upgrade)
        local line = self:AddLine(TitleHeight + 2)
        self:AddBand(line, TitleHeight - 1)
        local costs = self:CreateCosts(line, upgrade.Cost, Style.Size.Small, CostIconSize - 2)
        Layouter(costs):AtRightIn(line, Pad):AtVerticalCenterIn(line):Over(line, 3):End()
        local name = self:CreateText(line, upgrade.Cost.Name, Style.Size.Small, White,
            self.CardWidth - 3 * Pad - costs.Width() / Scale(1), Style.Font.Title)
        Layouter(name):AtLeftIn(line, Pad):AtVerticalCenterIn(line):Over(line, 3):End()
        self:AddEntries({ Title = "", Stats = upgrade.Stats })
        self:AddLine(3)
    end,

    --- Adds the weapon table: centred columns with lines between them, as wide as their widest text.
    ---@param self UICustomLobbyUnitCard
    ---@param section UICustomLobbyUnitSection
    AddWeapons = function(self, section)
        local room = self.CardWidth - 12
        local longestName = self.Details and 130 or 74

        -- the header is a row like the others; every cell is a list of lines
        local rows = { { Cells = section.Columns, Header = true, Detail = "" } }
        for _, row in section.Rows do
            if self.Details or not row.Child then
                table.insert(rows, row)
            end
        end
        local cells = {}
        for r, row in rows do
            cells[r] = {}
            for column, text in row.Cells do
                cells[r][column] = column == 1 and self:Wrap(text, TableSteps[1][1], longestName) or LinesOf(text)
            end
        end

        -- the first way in which it fits
        local dropped, widths = {}, {}
        local size, gap
        local function fits()
            local used = 0
            for column in section.Columns do
                if not dropped[column] then
                    widths[column] = 0
                    for r in rows do
                        for _, text in cells[r][column] do
                            widths[column] = math.max(widths[column], self:WidthOf(text, size) + 2 * gap)
                        end
                    end
                    used = used + widths[column]
                end
            end
            return used <= room
        end
        local done = false
        for _, step in TableSteps do
            size, gap = step[1], step[2]
            done = fits()
            if done then
                break
            end
        end
        for _, title in DispensableColumns do
            for column, other in section.Columns do
                if not done and other == title then
                    dropped[column] = true
                    done = fits()
                end
            end
        end

        for r, row in rows do
            local most = 1
            for column in section.Columns do
                if not dropped[column] then
                    most = math.max(most, table.getn(cells[r][column]))
                end
            end
            local height = most * TableLineHeight + (row.Header and 14 or 9)
            local line = self:AddLine(height)
            local left = 6
            for column, title in section.Columns do
                if not dropped[column] then
                    local count = table.getn(cells[r][column])
                    for index, part in cells[r][column] do
                        local text = self:CreateText(line, part, size, White)
                        Layouter(text)
                            :AtLeftIn(line, left + (widths[column] - text.Width() / Scale(1)) / 2)
                            :AtVerticalCenterIn(line, (index - (count + 1) / 2) * TableLineHeight)
                            :End()
                    end
                    if row.Header and title == "DPS\nmass" then
                        local rule = Bitmap(line)
                        rule:SetSolidColor(White)
                        Layouter(rule):AtLeftIn(line, left + gap):AtVerticalCenterIn(line, 1):Width(widths[column] - 2 * gap):Height(1):End()
                    end
                    left = left + widths[column]
                    if section.Columns[column + 1] then
                        local rule = Bitmap(line)
                        rule:SetSolidColor(TableLine)
                        Layouter(rule):AtLeftIn(line, left):AtTopIn(line):AtBottomIn(line):Width(1):End()
                    end
                end
            end
            local below = rows[r + 1]
            if below then
                local rule = Bitmap(line)
                rule:SetSolidColor(row.Child and not below.Child and GroupLine or TableLine)
                Layouter(rule):AtLeftIn(line, 6):AtBottomIn(line):Width(left - 6):Height(1):End()
            end
            if row.Detail ~= "" then
                Tooltip.AddControlTooltipManual(line, row.Cells[1], row.Detail)
            end
        end

        if self.Details then
            for _, note in section.Notes do
                self:AddText(note, Style.Size.Small, White)
            end
        end
    end,

    ---@param self UICustomLobbyUnitCard
    ---@param section UICustomLobbyUnitSection
    AddSection = function(self, section)
        if not section.UnderBars then
            self:AddTitle({ section.Title }, section.Strong)
        end
        self:AddEntries(section)
        for _, cost in section.Costs or {} do
            self:AddCost(cost)
        end
        if section.Rows then
            self:AddWeapons(section)
        end
        for _, upgrade in section.Upgrades or {} do
            self:AddUpgrade(upgrade)
        end
    end,

    --- Adds the sections, as many as fit in the height the card may have.
    ---@param self UICustomLobbyUnitCard
    ---@param sections UICustomLobbyUnitSection[]
    ---@param options UICustomLobbyUnitCardOptions
    AddSections = function(self, sections, options)
        local room = options.MaxHeight and options.MaxHeight - Scale(LineHeight)
        local index = 1
        while sections[index] do
            local count, height = table.getn(self.Lines), self.LinesHeight
            local section, following = sections[index], sections[index + 1]
            if self:IsShort(section) and self:IsShort(following) then
                self:AddPair(section, following)
                index = index + 2
            else
                self:AddSection(section)
                index = index + 1
            end
            if room and self:FullHeight() > room then
                for last = table.getn(self.Lines), count + 1, -1 do
                    self.Lines[last].Control:Destroy()
                    table.remove(self.Lines, last)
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
