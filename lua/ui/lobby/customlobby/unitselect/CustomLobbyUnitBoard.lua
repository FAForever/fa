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

-- The units as FAF's unit database shows them (https://unitdb.faforever.com, "View A"): a box per section, in it the
-- tech levels beside each other with a dashed line between, and a row of tiles per faction.
--
-- `CustomLobbyUnitCategories` says what goes where, this places it: the boxes are lined up as the database does it,
-- and whatever is too tall scrolls. The engine can't clip a control, so the board does it itself: what reaches over
-- its edge is drawn in part (`SetUV`), and a text that doesn't fit whole is left out. A tile is made once per unit and
-- only moved when the filters change. That takes a while for all of them, so the boxes stand first and the tiles are
-- made in the frames after that: those in sight from the top down, then the others, so that scrolling finds them there.
--
-- The board knows nothing of restrictions. Its owner says how a unit looks (`LookOf`) and gets the clicks.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap

local CustomLobbyUnitArt = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitart.lua")
local CustomLobbyUnitCategories = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitcategories.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

-- the database's measures, in its pixels; the board scales them down where the widest box doesn't fit
local Tile = 48
local TileGap = 6
local TilePad = 4               -- around the unit's picture
local TierGap = 14              -- with the dashed line in the middle
local BoxSide = 8               -- a box's border and padding
local BoxHead = 32              -- a box's title
local BoxFoot = 9
local BoxGap = 10
local BoxMinWidth = 74

local Ground = 'ff101010'
local Folder = CustomLobbyUnitArt.Folder
local BoxTexture, BoxTextureSize, BoxCorner = Folder .. 'section.png', 88, 36
local TierTexture, TierTextureHeight = Folder .. 'tier.png', 512
-- how long a frame may be held up by making tiles, in seconds: by those in sight, and by the others
local SightShare, HiddenShare = 0.016, 0.004
local LabelHeight = 20          -- of the tiers' labels, for a box whose tiers have some
local GreylessAlpha = 0.35      -- of an icon there is no black and white copy of

--- The factions with tiles of their own; one of a mod gets the last.
local TileNames = { UEF = 'uef', CYBRAN = 'cybran', AEON = 'aeon', SERAPHIM = 'seraphim', NOMADS = 'nomads' }

--- How far one notch of the wheel goes, in tiles' rows.
local LinesPerNotch = 2

--- The boxes that go first, and those that go last if they can: from the database's `homeview/config.js`.
local Priorities = {
    ["Land"] = 1000000, ["Air"] = 10000, ["Naval"] = 1000, ["Structures - Intelligence"] = -1, ["Structures - Support"] = 0,
}
local FirstPriority = 100       -- from here on a box is placed before all others
local WidthPerPriority = 100
local WidthPerPenalty = 50

-------------------------------------------------------------------------------
--#region Lining up the boxes

--- Lines the boxes up as the database does (`useOptimalLayout.js`): row after row takes the boxes that fill it best,
--- the important ones first. Returns the rows of indices.
---@param names string[]
---@param widths number[]      # with the gap beside each
---@param room number
---@return number[][]
local function LineUp(names, widths, room)
    local function priority(index)
        return Priorities[names[index]] or 1
    end
    local function before(a, b)
        if priority(a) ~= priority(b) then
            return priority(a) > priority(b)
        end
        return a < b
    end

    local left, first = {}, {}
    for index in names do
        table.insert(left, index)
        if priority(index) > FirstPriority then
            table.insert(first, index)
        end
    end
    table.sort(left, before)
    table.sort(first, before)

    local rows = {}
    while left[1] do
        local must = first[1]
        local best, bestWidth = false, -1
        -- every choice of the boxes left, one decision per box
        local function try(position, width, value, chosen, hasMust)
            local index = left[position]
            if not index then
                if chosen[1] and (hasMust or not must) and value > bestWidth then
                    best, bestWidth = table.copy(chosen), value
                end
                return
            end
            if width + widths[index] <= room then
                table.insert(chosen, index)
                try(position + 1, width + widths[index],
                    value + widths[index] + math.min(priority(index), 0) * WidthPerPenalty, chosen, hasMust or index == must)
                table.remove(chosen)
            end
            try(position + 1, width, value, chosen, hasMust)
        end
        try(1, 0, 0, {}, false)
        best = best or { must or left[1] }
        table.insert(rows, best)
        for _, index in best do
            table.removeByValue(left, index)
            table.removeByValue(first, index)
        end
    end

    local scores = {}
    for _, row in rows do
        local score = 0
        for _, index in row do
            score = score + priority(index) + widths[index] / WidthPerPriority
        end
        scores[row] = score
        table.sort(row, function(a, b)
            if priority(a) ~= priority(b) then
                return priority(a) > priority(b)
            elseif widths[a] ~= widths[b] then
                return widths[a] > widths[b]
            end
            return a < b
        end)
    end
    table.sort(rows, function(a, b) return scores[a] > scores[b] end)
    return rows
end

--#endregion

--- Something on the board: a control and where it belongs, in the database's pixels from the board's upper left.
---@class UICustomLobbyUnitBoardItem
---@field Control Control
---@field X number
---@field Y number
---@field Width number
---@field Height number
---@field UV? number[]          # the part of the texture it shows; without one it can't be cut and hides instead

---@class UICustomLobbyUnitTile
---@field Unit table
---@field Plate Bitmap
---@field Icon Bitmap
---@field Texture FileName          # the icon's
---@field Sign Bitmap | false
---@field Grey boolean              # whether it is drawn without colour
---@field Mark Text | false
---@field SignArt UICustomLobbyUnitSign | false
---@field Hovered boolean
---@field Shown boolean

--- Where the tile of a unit goes. It is made when that is in sight.
---@class UICustomLobbyUnitSpot
---@field Unit table
---@field X number
---@field Y number
---@field Items UICustomLobbyUnitBoardItem[] | false     # the tile's parts, once it is made

---@class UICustomLobbyUnitBoardOptions
---@field LookOf fun(bp: table): boolean, boolean     # whether the unit is restricted, and whether it is marked
---@field TextureOf fun(bp: table): FileName
---@field OnClick fun(bp: table)
---@field OnMark fun(bp: table)
---@field OnHover fun(bp: table, tile: Control)
---@field OnHoverEnd fun()

---@class UICustomLobbyUnitBoard : Group
---@field Options UICustomLobbyUnitBoardOptions
---@field Tiles table<table, UICustomLobbyUnitTile>    # by blueprint
---@field Boxes Control[]
---@field Items UICustomLobbyUnitBoardItem[]     # the boxes and their texts
---@field Spots UICustomLobbyUnitSpot[]
---@field Trash TrashBag
---@field Filler thread | false                  # makes the tiles
---@field ContentHeight number
---@field Offset number
---@field Zoom number
CustomLobbyUnitBoard = ClassUI(Group) {

    ---@param self UICustomLobbyUnitBoard
    ---@param parent Control
    ---@param options UICustomLobbyUnitBoardOptions
    __init = function(self, parent, options)
        Group.__init(self, parent, "CustomLobbyUnitBoard")
        self.Options = options
        self.Tiles = {}
        self.Boxes = {}
        self.Items = {}
        self.Spots = {}
        self.Trash = TrashBag()
        self.Filler = false
        self.ContentHeight = 0
        self.Offset = 0
        self.Zoom = 1

        self.Ground = Bitmap(self)
        self.Ground:SetSolidColor(Ground)
        UIUtil.ForwardWheelToScroll(self.Ground, self, LinesPerNotch)
    end,

    ---@param self UICustomLobbyUnitBoard
    __post_init = function(self)
        Layouter(self.Ground):Fill(self):End()
    end,

    ---------------------------------------------------------------------------
    --#region Content

    --- Shows these sections. Needs the board's size.
    ---@param self UICustomLobbyUnitBoard
    ---@param sections UICustomLobbyUnitSection[]
    ---@param extra UICustomLobbyUnitSection[]     # come after all others, in this order
    SetSections = function(self, sections, extra)
        for _, control in self.Boxes do
            control:Destroy()
        end
        self.Boxes = {}
        self.Items = {}
        self.Spots = {}
        for _, tile in self.Tiles do
            self:HideTile(tile)
        end

        local names, widths, widest = {}, {}, 0
        for index, section in sections do
            names[index] = section.Name
            widths[index] = self:WidthOf(section) + BoxGap
            widest = math.max(widest, widths[index])
        end
        for _, section in extra do
            widest = math.max(widest, self:WidthOf(section) + BoxGap)
        end

        local width = self.Width() / LayoutHelpers.ScaleNumber(1000) * 1000
        self.Zoom = math.min(1, width / math.max(1, widest - BoxGap))
        local room = math.max(width / self.Zoom + BoxGap, widest)

        local top = 0
        local function addRow(row)
            local left, height = 0, 0
            for _, section in row do
                local boxWidth = self:WidthOf(section)
                height = math.max(height, self:AddBox(section, left, top, boxWidth))
                left = left + boxWidth + BoxGap
            end
            top = top + height + BoxGap
        end
        for _, indices in LineUp(names, widths, room) do
            local row = {}
            for position, index in indices do
                row[position] = sections[index]
            end
            addRow(row)
        end
        local row, taken = {}, 0
        for _, section in extra do
            local boxWidth = self:WidthOf(section) + BoxGap
            if row[1] and taken + boxWidth > room then
                addRow(row)
                row, taken = {}, 0
            end
            table.insert(row, section)
            taken = taken + boxWidth
        end
        if row[1] then
            addRow(row)
        end

        self.ContentHeight = math.max(0, top - BoxGap)
        self:ScrollTo(self.Offset)
        if not self.Filler then
            self.Filler = self.Trash:Add(ForkThread(function()
                WaitFrames(1)
                while self:MakeTiles() do
                    WaitFrames(1)
                end
                self.Filler = false
            end))
        end
    end,

    --- Makes as many of the missing tiles as one frame has time for. False once all are there.
    ---@param self UICustomLobbyUnitBoard
    ---@return boolean
    MakeTiles = function(self)
        local start = CurrentTime()
        local room, offset = self.Height(), self:Scaled(self.Offset)
        local hidden = {}
        for _, spot in self.Spots do
            if not self.Tiles[spot.Unit] then
                if self:IsInSight(spot, offset, room) then
                    self:TileOf(spot).Shown = true
                    self:PlaceItems(spot.Items, offset, room)
                    if CurrentTime() - start > SightShare then
                        return true
                    end
                else
                    table.insert(hidden, spot)
                end
            end
        end
        for _, spot in hidden do
            if CurrentTime() - start > HiddenShare then
                return true
            end
            self:HideTile(self:TileOf(spot))
        end
        return false
    end,

    ---@param self UICustomLobbyUnitBoard
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,

    ---@param self UICustomLobbyUnitBoard
    ---@param tier UICustomLobbyUnitTier
    ---@return number
    WidthOfTier = function(self, tier)
        local longest = 0
        for _, row in tier.Rows do
            longest = math.max(longest, table.getn(row))
        end
        return longest * (Tile + TileGap) - TileGap
    end,

    ---@param self UICustomLobbyUnitBoard
    ---@param section UICustomLobbyUnitSection
    ---@return number
    WidthOf = function(self, section)
        local width = 2 * BoxSide - TierGap
        for _, tier in section.Tiers do
            width = width + self:WidthOfTier(tier) + TierGap
        end
        return math.max(width, BoxMinWidth)
    end,

    --- Adds a section's box with everything in it, and returns its height.
    ---@param self UICustomLobbyUnitBoard
    ---@param section UICustomLobbyUnitSection
    ---@param left number
    ---@param top number
    ---@param width number
    ---@return number
    AddBox = function(self, section, left, top, width)
        -- the same row for a faction in all tech levels, also where it has nothing
        local factions, seen = {}, {}
        for _, tier in section.Tiers do
            for faction in tier.Rows do
                if not seen[faction] then
                    seen[faction] = true
                    table.insert(factions, faction)
                end
            end
        end
        table.sort(factions, function(a, b)
            local first, second = CustomLobbyUnitCategories.OrderOfFaction(a), CustomLobbyUnitCategories.OrderOfFaction(b)
            if first == second then
                return a < b
            end
            return first < second
        end)
        local labels = false
        for _, tier in section.Tiers do
            labels = labels or tier.Label
        end
        local head = BoxHead + (labels and LabelHeight or 0)
        local tilesHeight = table.getn(factions) * (Tile + TileGap) - TileGap
        local height = head + tilesHeight + BoxFoot

        self:AddFrame(left, top, width, height)
        local title = UIUtil.CreateText(self, section.Name, Style.Size.Title, Style.Font.Title)
        title:SetColor('ffffffff')
        title:DisableHitTest()
        -- the client's font is wider than the database's; a narrow box keeps what comes after the dash
        local short = string.gsub(section.Name, "^.* %- ", "")
        if title.Width() > self:Scaled(width - 2 * BoxSide) then
            title:SetText(short)
        end
        for size = Style.Size.Title - 1, 9, -1 do
            if title.Width() <= self:Scaled(width - 2 * BoxSide) then
                break
            end
            title:SetFont(Style.Font.Title, size)
        end
        table.insert(self.Boxes, title)
        local titleWidth = title.Width() / self:Scaled(1000) * 1000
        local titleHeight = title.Height() / self:Scaled(1000) * 1000
        self:AddItem(title, left + (width - titleWidth) / 2, top + (BoxHead - titleHeight) / 2, titleWidth, titleHeight)

        local x = left + BoxSide
        for index, tier in section.Tiers do
            if index > 1 then
                local line = Bitmap(self, TierTexture)
                line:DisableHitTest()
                table.insert(self.Boxes, line)
                self:AddItem(line, x - TierGap / 2 - 2, top + head, 4, tilesHeight, { 0, 0, 1, tilesHeight / TierTextureHeight })
            end
            if tier.Label then
                self:AddLabel(tier.Label, x, top + BoxHead - 2, self:WidthOfTier(tier))
            end
            for row, faction in factions do
                for column, bp in tier.Rows[faction] or {} do
                    table.insert(self.Spots, {
                        Unit = bp, X = x + (column - 1) * (Tile + TileGap), Y = top + head + (row - 1) * (Tile + TileGap), Items = false,
                    })
                end
            end
            x = x + self:WidthOfTier(tier) + TierGap
        end
        return height
    end,

    --- Adds the label over the tiles of a tier, in the middle.
    ---@param self UICustomLobbyUnitBoard
    ---@param label UnlocalizedString
    ---@param left number
    ---@param top number
    ---@param width number
    AddLabel = function(self, label, left, top, width)
        local text = UIUtil.CreateText(self, label, Style.Size.Label + 2, Style.Font.Strong)
        text:SetColor('ffffffff')
        text:DisableHitTest()
        table.insert(self.Boxes, text)
        local textWidth = text.Width() / self:Scaled(1000) * 1000
        local textHeight = text.Height() / self:Scaled(1000) * 1000
        self:AddItem(text, left + (width - textWidth) / 2, top + (LabelHeight - textHeight) / 2, textWidth, textHeight)
    end,

    --- Adds a box's border and ground, in nine pieces, so the corners keep their shape.
    ---@param self UICustomLobbyUnitBoard
    ---@param left number
    ---@param top number
    ---@param width number
    ---@param height number
    AddFrame = function(self, left, top, width, height)
        local corner = math.min(BoxCorner, width / 2, height / 2)
        local far = BoxTextureSize - corner
        -- the middle stretches, so it stays half a texel away from the corners
        local columns = { { 0, corner, 0, corner }, { corner, width - 2 * corner, corner + 0.5, far - 0.5 }, { width - corner, corner, far, BoxTextureSize } }
        local rows = { { 0, corner, 0, corner }, { corner, height - 2 * corner, corner + 0.5, far - 0.5 }, { height - corner, corner, far, BoxTextureSize } }
        for _, row in rows do
            for _, column in columns do
                if row[2] > 0 and column[2] > 0 then
                    local piece = Bitmap(self)
                    piece:SetTexture(BoxTexture, 0)
                    piece:DisableHitTest()
                    table.insert(self.Boxes, piece)
                    self:AddItem(piece, left + column[1], top + row[1], column[2], row[2],
                        { column[3] / BoxTextureSize, row[3] / BoxTextureSize, column[4] / BoxTextureSize, row[4] / BoxTextureSize })
                end
            end
        end
    end,

    --- Puts something on the board.
    ---@param self UICustomLobbyUnitBoard
    ---@param control Control
    ---@param x number
    ---@param y number
    ---@param width number
    ---@param height number
    ---@param uv? number[]
    ---@param level? number        # over the boxes
    ---@param crisp? boolean    # keeps its size when the board is scaled to fit
    ---@param items? UICustomLobbyUnitBoardItem[]    # where to note it (default: with the boxes)
    AddItem = function(self, control, x, y, width, height, uv, level, crisp, items)
        level = level or 1
        control.Depth:Set(function() return self.Depth() + level end)
        table.insert(items or self.Items, { Control = control, X = x, Y = y, Width = width, Height = height, UV = uv, Crisp = crisp })
    end,

    --#endregion

    ---------------------------------------------------------------------------
    --#region Tiles

    --- The tile of a spot with its parts in place, made if it isn't there yet.
    ---@param self UICustomLobbyUnitBoard
    ---@param spot UICustomLobbyUnitSpot
    ---@return UICustomLobbyUnitTile
    TileOf = function(self, spot)
        local bp, x, y = spot.Unit, spot.X, spot.Y
        local tile = self.Tiles[bp] or self:CreateTile(bp)
        self.Tiles[bp] = tile
        if spot.Items then
            return tile
        end
        local items = {}
        spot.Items = items
        self:AddItem(tile.Plate, x, y, Tile, Tile, { 0, 0, 1, 1 }, 2, nil, items)
        local size = Tile - 2 * TilePad
        self:AddItem(tile.Icon, x + TilePad, y + TilePad, size, size, { 0, 0, 1, 1 }, 3, nil, items)
        if tile.Sign then
            local sign = tile.SignArt
            self:AddItem(tile.Sign, x + 2, y + 2, sign.Width, sign.Height, sign.UV, 4, true, items)
        end
        if tile.Mark then
            local width = tile.Mark.Width() / self:Scaled(1000) * 1000
            local height = tile.Mark.Height() / self:Scaled(1000) * 1000
            self:AddItem(tile.Mark, x + Tile - width - 3, y + 1, width, height, nil, 5, nil, items)
        end
        self:PaintTile(tile)
        return tile
    end,

    ---@param self UICustomLobbyUnitBoard
    ---@param bp table
    ---@return UICustomLobbyUnitTile
    CreateTile = function(self, bp)
        local options = self.Options
        ---@type UICustomLobbyUnitTile
        local tile = { Unit = bp, Hovered = false, Shown = true, Grey = false, Sign = false, SignArt = false, Mark = false }

        tile.Plate = Bitmap(self)
        tile.Plate.HandleEvent = function(control, event)
            if event.Type == 'MouseEnter' then
                tile.Hovered = true
                self:PaintTile(tile)
                options.OnHover(bp, control)
                return true
            elseif event.Type == 'MouseExit' then
                tile.Hovered = false
                self:PaintTile(tile)
                options.OnHoverEnd()
                return true
            elseif event.Type == 'ButtonPress' or event.Type == 'ButtonDClick' then
                if event.Modifiers.Right then
                    options.OnMark(bp)
                else
                    options.OnClick(bp)
                end
                return true
            end
            return false
        end
        UIUtil.ForwardWheelToScroll(tile.Plate, self, LinesPerNotch)

        tile.Texture = options.TextureOf(bp)
        tile.Icon = Bitmap(self)
        -- the engine leaves out the outermost texels otherwise
        tile.Icon:SetTexture(CustomLobbyUnitArt.GetIcon(tile.Texture), 0)
        tile.Icon:DisableHitTest()

        tile.SignArt = CustomLobbyUnitArt.GetSign(bp.StrategicIconName, bp.Faction) or false
        if tile.SignArt then
            tile.Sign = Bitmap(self)
            tile.Sign:DisableHitTest()
        end
        if bp.Type ~= 'UPGRADE' and CustomLobbyUnitCategories.IsHeadquarters(bp) then
            tile.Mark = UIUtil.CreateText(self, "HQ", 10, Style.Font.Body, true)
            tile.Mark:SetColor('ffffffff')
            tile.Mark:DisableHitTest()
        end
        return tile
    end,

    ---@param self UICustomLobbyUnitBoard
    ---@param tile UICustomLobbyUnitTile
    HideTile = function(self, tile)
        if not tile.Shown then
            return
        end
        tile.Shown = false
        tile.Plate:Hide()
        tile.Icon:Hide()
        if tile.Sign then
            tile.Sign:Hide()
        end
        if tile.Mark then
            tile.Mark:Hide()
        end
    end,

    ---@param self UICustomLobbyUnitBoard
    ---@param tile UICustomLobbyUnitTile
    PaintTile = function(self, tile)
        local restricted, marked = self.Options.LookOf(tile.Unit)
        local name = restricted and not marked and 'off' or TileNames[tile.Unit.Faction] or 'nomads'
        local state = marked and 'marked' or tile.Hovered and 'over' or 'up'
        tile.Plate:SetTexture(Folder .. 'tile-' .. name .. '-' .. state .. '.png', 0)
        if restricted ~= tile.Grey then
            tile.Grey = restricted
            local grey = restricted and CustomLobbyUnitArt.GetGreyIcon(tile.Texture)
            tile.Icon:SetTexture(grey or CustomLobbyUnitArt.GetIcon(tile.Texture), 0)
            tile.Icon:SetAlpha(restricted and not grey and GreylessAlpha or 1)
        end
        if tile.Sign then
            tile.Sign:SetTexture(restricted and tile.SignArt.Grey or tile.SignArt.Texture, 0)
        end
    end,

    --- Paints all tiles anew, after what `LookOf` says has changed.
    ---@param self UICustomLobbyUnitBoard
    Repaint = function(self)
        for _, tile in self.Tiles do
            self:PaintTile(tile)
        end
    end,

    --#endregion

    ---------------------------------------------------------------------------
    --#region Placing and scrolling

    --- The database's pixels in the screen's.
    ---@param self UICustomLobbyUnitBoard
    ---@param size number
    ---@return number
    Scaled = function(self, size)
        return LayoutHelpers.ScaleNumber(size * self.Zoom)
    end,

    --- Moves everything to where the offset puts it.
    ---@param self UICustomLobbyUnitBoard
    Place = function(self)
        local room = self.Height()
        local offset = self:Scaled(self.Offset)
        self:PlaceItems(self.Items, offset, room)
        for _, spot in self.Spots do
            -- one that isn't there yet comes with `MakeTiles`
            local tile = self.Tiles[spot.Unit]
            if tile and self:IsInSight(spot, offset, room) then
                self:TileOf(spot).Shown = true
                self:PlaceItems(spot.Items, offset, room)
            elseif tile then
                self:HideTile(tile)
            end
        end
    end,

    ---@param self UICustomLobbyUnitBoard
    ---@param spot UICustomLobbyUnitSpot
    ---@param offset number     # how far the content is scrolled, on the screen
    ---@param room number       # the board's height
    ---@return boolean
    IsInSight = function(self, spot, offset, room)
        local top = self:Scaled(spot.Y) - offset
        return top < room and top + self:Scaled(Tile) > 0
    end,

    ---@param self UICustomLobbyUnitBoard
    ---@param items UICustomLobbyUnitBoardItem[]
    ---@param offset number     # how far the content is scrolled, on the screen
    ---@param room number       # the board's height
    PlaceItems = function(self, items, offset, room)
        for _, item in items do
            local control, uv = item.Control, item.UV
            local left = math.floor(self:Scaled(item.X))
            local top = math.floor(self:Scaled(item.Y) - offset)
            local width = math.floor(self:Scaled(item.X + item.Width)) - left
            local height = math.floor(self:Scaled(item.Y + item.Height) - offset) - top
            if item.Crisp then
                width, height = LayoutHelpers.ScaleNumber(item.Width), LayoutHelpers.ScaleNumber(item.Height)
            end
            local cutTop, cutBottom = math.max(0, -top), math.max(0, top + height - room)
            if cutTop + cutBottom >= height or (not uv and cutTop + cutBottom > 0) then
                control:Hide()
            else
                control:Show()
                local shownTop = top + cutTop
                control.Left:Set(function() return self.Left() + left end)
                control.Top:Set(function() return self.Top() + shownTop end)
                if uv then
                    local perPixel = (uv[4] - uv[2]) / height
                    control.Width:Set(width)
                    control.Height:Set(height - cutTop - cutBottom)
                    control:SetUV(uv[1], uv[2] + cutTop * perPixel, uv[3], uv[4] - cutBottom * perPixel)
                end
            end
        end
    end,

    --- How much of the content is seen at once.
    ---@param self UICustomLobbyUnitBoard
    ---@return number
    Room = function(self)
        return self.Height() / self:Scaled(1000) * 1000
    end,

    ---@param self UICustomLobbyUnitBoard
    ---@param offset number
    ScrollTo = function(self, offset)
        self.Offset = math.max(0, math.min(offset, self.ContentHeight - self:Room()))
        self:Place()
    end,

    ---@param self UICustomLobbyUnitBoard
    ---@return number rangeMin
    ---@return number rangeMax
    ---@return number visibleMin
    ---@return number visibleMax
    GetScrollValues = function(self, axis)
        return 0, self.ContentHeight, self.Offset, math.min(self.Offset + self:Room(), self.ContentHeight)
    end,

    ScrollLines = function(self, axis, delta)
        self:ScrollTo(self.Offset + delta * (Tile + TileGap))
    end,

    ScrollPages = function(self, axis, delta)
        self:ScrollTo(self.Offset + delta * self:Room())
    end,

    ScrollSetTop = function(self, axis, top)
        self:ScrollTo(top)
    end,

    IsScrollable = function(self, axis)
        return self.ContentHeight > self:Room()
    end,

    --#endregion
}

---@param parent Control
---@param options UICustomLobbyUnitBoardOptions
---@return UICustomLobbyUnitBoard
function Create(parent, options)
    return CustomLobbyUnitBoard(parent, options)
end

-------------------------------------------------------------------------------
--#region Debugging

--- Closes the open dialog, which shows a board of the old module.
function __moduleinfo.OnDirty()
    import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitselect.lua").Close()
end

--#endregion
