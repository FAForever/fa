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

-- The patchnotes, as the changelog of the FAF client shows them: the versions on the left, the notes of the picked one
-- on the right, and a button that opens them in the client.
--
--   Patchnotes                                   x
--   ┌ versions ────────┐ ┌ notes ────────────────┐
--   │ 3841 Patch  date │ │ # Heading             │
--   │ 3840 Hotfix date │ │ [icon] Unit           │
--   │                  │ │ - Health: 500 -> 600  │
--   └──────────────────┘ └───────────────────────┘
--   [Report a bug]                [View in client]
--
-- The notes come with the game (/lua/ui/lobby/changelog/generated), as lines of Markdown. `CustomLobbyPatchParser` turns
-- them into blocks, and the view wraps those to its width. They look as in the client: a unit has its picture, and the
-- new value of a change is green where it is good for the unit and red where it is bad. The FAF lobby and the main menu have a dialog of their own for
-- the same files (/lua/ui/lobby/changelog/ChangelogDialog.lua).

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Prefs = import("/lua/user/prefs.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap

local ChangelogOverview = import("/lua/ui/lobby/changelog/generated/overview.lua")
local CustomLobbyClientFeatures = import("/lua/ui/lobby/customlobby/client/customlobbyclientfeatures.lua")
local CustomLobbyClientLink = import("/lua/ui/lobby/customlobby/client/customlobbyclientlink.lua")
local CustomLobbyPatchParser = import("/lua/ui/lobby/customlobby/patchnotes/customlobbypatchparser.lua")
local CustomLobbyUnitArt = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitart.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

-- unscaled; it takes the room of the window up to this size
local MaxWidth, MaxHeight = 1000, 720
local WindowMargin = 40
local Pad = 20
local CardGap = 8               -- what a card stands out over its content
local TitleTop, BodyTop = 14, 60
local VersionsWidth = 230
local ButtonWidth, ButtonHeight = 150, 32
local LineBottom = 64           -- of the line over the buttons
local ScrollGap = 18

local VersionHeight, LineHeight = 30, 20
local IndentWidth = 16
local HeadingSize = 15
-- a unit's caption takes some lines, and each of them draws its part of the pictures
local CaptionLines = 3
local PictureSize = 48
local PictureTop = (CaptionLines * LineHeight - PictureSize) / 2
local PictureGap = 4

local BugUrl = "http://discord.gg/pK94Dk9hNz"
--- The game version whose notes the player has seen, shared with the other changelog dialog.
local SeenKey = "LobbyChangelog"

-------------------------------------------------------------------------------
--#region Lines
--
-- The view is a list with rows of one height, so the notes are cut into lines first.

--- A stretch of text in one look.
---@class UICustomLobbyNoteRun
---@field Text string
---@field Color LazyVar<Color>
---@field Struck? boolean

--- What a line has of a run, placed. In the screen's pixels.
---@class UICustomLobbyNotePiece
---@field Run UICustomLobbyNoteRun
---@field Text string
---@field Left number
---@field Width number

---@class UICustomLobbyNoteLine
---@field Pieces UICustomLobbyNotePiece[]
---@field Size number
---@field Indent number
---@field Point boolean             # whether a point starts here
---@field Divider boolean
---@field Units string[] | false    # blueprint ids whose pictures it has a part of
---@field Part number               # which of the lines of the caption it is

---@param pieces? UICustomLobbyNotePiece[]
---@param size? number
---@return UICustomLobbyNoteLine
local function CreateLine(pieces, size)
    return { Pieces = pieces or {}, Size = size or Style.Size.Label, Indent = 0, Point = false, Divider = false, Units = false, Part = 0 }
end

--- Breaks runs of text into lines.
---@param runs UICustomLobbyNoteRun[]
---@param width number
---@param advance fun(text: string): number
---@return UICustomLobbyNotePiece[][]
local function WrapRuns(runs, width, advance)
    local space = advance("a a") - 2 * advance("a")
    local lines, pieces = {}, {}
    for _, run in runs do
        for word in string.gfind(run.Text, "%S+") do
            local last = pieces[table.getn(pieces)]
            local extends = last and last.Run == run
            local text = extends and last.Text .. " " .. word or word
            local left = extends and last.Left or last and last.Left + last.Width + space or 0
            local size = advance(text)
            if last and left + size > width then
                table.insert(lines, pieces)
                pieces, extends, text, left, size = {}, false, word, 0, advance(word)
            end
            if extends then
                last.Text, last.Width = text, size
            else
                table.insert(pieces, { Run = run, Text = text, Left = left, Width = size })
            end
        end
    end
    table.insert(lines, pieces)
    return lines
end

--- The runs of a block's text.
---@param block UICustomLobbyNoteBlock
---@return UICustomLobbyNoteRun[]
local function RunsOf(block)
    local change = block.Change
    if not change then
        return { { Text = block.Text, Color = block.Kind == 'heading' and Style.Color.TextBright or Style.Color.TextBody } }
    end
    local color = block.Verdict == 'buff' and Style.Color.Positive or block.Verdict == 'nerf' and Style.Color.NegativeSoft
        or Style.Color.TextBright
    return {
        { Text = change.Label .. ":", Color = Style.Color.TextBody },
        { Text = change.Old, Color = Style.Color.TextMuted, Struck = true },
        { Text = "->", Color = Style.Color.TextFaint },
        { Text = change.New, Color = color },
    }
end

--- What each unit stands on in its picture, which only its blueprint says.
---@type table<string, string | false>
local Grounds = {}

--- The ground behind a unit's icon in the game's construction menu: 'land', 'air', 'sea' or 'amph'.
---@param id string
---@return string | false
local function GroundOf(id)
    if Grounds[id] == nil then
        Grounds[id] = false
        local file = string.format("/units/%s/%s_unit.bp", id, id)
        if DiskGetFileInfo(file) then
            -- the rest of a blueprint calls functions that are of no interest here
            local environment = setmetatable({
                UnitBlueprint = function(blueprint)
                    Grounds[id] = blueprint.General and blueprint.General.Icon or false
                end,
            }, { __index = function() return function(value) return value end end })
            pcall(doscript, file, environment)
        end
    end
    return Grounds[id]
end

--#endregion

-------------------------------------------------------------------------------
--#region List

--- A list of any length with rows of one height: it has as many rows as fit and paints them anew when it scrolls.
---@class UICustomLobbyPatchnotesList : Group
---@field RowHeight number           # unscaled
---@field Items table[]
---@field Rows Group[]
---@field First number               # items above the first row
---@field Scrollbar Scrollbar | false
---@field CreateRow fun(list: UICustomLobbyPatchnotesList): Group
---@field PaintRow fun(row: Group, item: table, index: number)
local List = ClassUI(Group) {

    ---@param self UICustomLobbyPatchnotesList
    ---@param parent Control
    ---@param rowHeight number
    __init = function(self, parent, rowHeight)
        Group.__init(self, parent, "CustomLobbyPatchnotesList")
        self.RowHeight = rowHeight
        self.Items = {}
        self.Rows = {}
        self.First = 0
        self.Scrollbar = false
    end,

    ---@param self UICustomLobbyPatchnotesList
    ---@param event KeyEvent
    HandleEvent = function(self, event)
        if event.Type == 'WheelRotation' then
            self:ScrollLines(nil, event.WheelRotation > 0 and -3 or 3)
            return true
        end
        return false
    end,

    --- Makes the rows, once the list has its size.
    ---@param self UICustomLobbyPatchnotesList
    Initialize = function(self)
        for index = 1, math.floor(self.Height() / LayoutHelpers.ScaleNumber(self.RowHeight)) do
            local row = self.CreateRow(self)
            Layouter(row):AtLeftIn(self):AtRightIn(self, ScrollGap):AtTopIn(self, (index - 1) * self.RowHeight)
                :Height(self.RowHeight):End()
            self.Rows[index] = row
        end
        self.Scrollbar = UIUtil.CreateLobbyVertScrollbar(self, 2 - ScrollGap)
        self:CalcVisible()
    end,

    ---@param self UICustomLobbyPatchnotesList
    ---@param items table[]
    SetItems = function(self, items)
        self.Items = items
        self.First = 0
        self:CalcVisible()
    end,

    ---@param self UICustomLobbyPatchnotesList
    CalcVisible = function(self)
        for place, row in ipairs(self.Rows) do
            local index = self.First + place
            local item = self.Items[index]
            if item then
                row:Show()
                self.PaintRow(row, item, index)
            else
                row:Hide()
            end
        end
        if self.Scrollbar then
            if table.getn(self.Items) > table.getn(self.Rows) then
                self.Scrollbar:Show()
            else
                self.Scrollbar:Hide()
            end
        end
    end,

    ---@param self UICustomLobbyPatchnotesList
    GetScrollValues = function(self, axis)
        local size = table.getn(self.Items)
        return 0, size, self.First, math.min(self.First + table.getn(self.Rows), size)
    end,

    ---@param self UICustomLobbyPatchnotesList
    ScrollLines = function(self, axis, delta)
        self:ScrollSetTop(axis, self.First + math.floor(delta))
    end,

    ---@param self UICustomLobbyPatchnotesList
    ScrollPages = function(self, axis, delta)
        self:ScrollSetTop(axis, self.First + math.floor(delta) * table.getn(self.Rows))
    end,

    ---@param self UICustomLobbyPatchnotesList
    ScrollSetTop = function(self, axis, top)
        local last = math.max(0, table.getn(self.Items) - table.getn(self.Rows))
        self.First = math.max(0, math.min(last, math.floor(top)))
        self:CalcVisible()
    end,

    ---@param self UICustomLobbyPatchnotesList
    IsScrollable = function(self, axis)
        return true
    end,
}

--#endregion

-------------------------------------------------------------------------------
--#region Dialog

---@class UICustomLobbyPatchnotes : UICustomLobbyDialogContent
---@field Trash TrashBag
---@field Picked number                     # index in the overview
---@field Title Text
---@field CloseButton Group
---@field Versions UICustomLobbyPatchnotesList
---@field Notes UICustomLobbyPatchnotesList
---@field Line Bitmap
---@field BugButton UICustomLobbyPlateButton
---@field ClientButton UICustomLobbyPlateButton
---@field ClientObserver LazyVar
local Patchnotes = ClassUI(Group) {

    ---@param self UICustomLobbyPatchnotes
    ---@param parent Control
    ---@param onClose fun()
    __init = function(self, parent, onClose)
        Group.__init(self, parent, "CustomLobbyPatchnotes")
        self.Trash = TrashBag()
        self.Picked = 1

        self.Title = UIUtil.CreateText(self, "<LOC tooltipui2000>Patchnotes", Style.Size.Hero, Style.Font.Title)
        self.Title:SetColor(Style.Color.TextBright)
        self.Title:DisableHitTest()
        self.CloseButton = Controls.CreateCloseButton(self, onClose)

        self.Versions = List(self, VersionHeight)
        self.Versions.CreateRow = function(list) return self:CreateVersionRow(list) end
        self.Versions.PaintRow = function(row, version, index) self:PaintVersion(row, version, index) end
        Style.Frame(self.Versions)
        self.Notes = List(self, LineHeight)
        self.Notes.CreateRow = function(list) return self:CreateNoteRow(list) end
        self.Notes.PaintRow = function(row, line) self:PaintNoteLine(row, line) end
        Style.Frame(self.Notes)

        self.Line = Style.Divider(self)
        self.BugButton = Controls.CreatePlateButton(self, {
            Label = "<LOC uilobby_0006>Report a bug", Title = "<LOC uilobby_0006>Report a bug", Body = "Opens the Discord server of the game's developers.",
            OnClick = function() OpenURL(BugUrl) end,
        })
        self.ClientButton = Controls.CreatePlateButton(self, {
            Label = "<LOC customlobby_0074>View in the client", Title = "<LOC customlobby_0074>View in the client",
            Body = "<LOC customlobby_0075>Opens these patchnotes in your FAF client. This needs a client that is connected to the lobby.",
            OnClick = function()
                CustomLobbyClientFeatures.OpenPatchnotes(ChangelogOverview.Overview.Changelogs[self.Picked].Version)
            end,
        })
        self.ClientObserver = self.Trash:Add(LazyVarDerive(CustomLobbyClientLink.Peer, function(peerLazy)
            peerLazy()
            self.ClientButton:SetEnabled(CustomLobbyClientLink.Supports('OpenPatchnotes'))
        end))
    end,

    ---@param self UICustomLobbyPatchnotes
    __post_init = function(self)
        local frame = GetFrame(0)
        Layouter(self)
            :Width(math.floor(math.min(MaxWidth, LayoutHelpers.InvScaleNumber(frame.Width()) - WindowMargin)))
            :Height(math.floor(math.min(MaxHeight, LayoutHelpers.InvScaleNumber(frame.Height()) - WindowMargin)))
            :End()
        Layouter(self.Title):AtLeftIn(self, Pad):AtTopIn(self, TitleTop):End()
        Layouter(self.CloseButton):AtRightIn(self, Pad - 6):AtTopIn(self, TitleTop - 2):End()

        local left, bottom = Pad + CardGap, LineBottom + 12 + CardGap
        Layouter(self.Versions):AtLeftIn(self, left):AtTopIn(self, BodyTop):AtBottomIn(self, bottom):Width(VersionsWidth):End()
        Layouter(self.Notes):AtLeftIn(self, left + VersionsWidth + 2 * CardGap + 14):AtRightIn(self, left)
            :AtTopIn(self, BodyTop):AtBottomIn(self, bottom):End()

        Layouter(self.Line):AtLeftIn(self, Pad):AtRightIn(self, Pad):AtBottomIn(self, LineBottom):Height(1):End()
        Layouter(self.BugButton):AtLeftIn(self, Pad):AtBottomIn(self, Pad):Width(ButtonWidth):Height(ButtonHeight):End()
        Layouter(self.ClientButton):AtRightIn(self, Pad):AtBottomIn(self, Pad):Width(ButtonWidth):Height(ButtonHeight):End()
    end,

    ---@param self UICustomLobbyPatchnotes
    Initialize = function(self)
        self.Versions:Initialize()
        self.Notes:Initialize()
        self.Versions:SetItems(ChangelogOverview.Overview.Changelogs)
        self:Pick(1)
    end,

    --- A row of the versions: number, kind and date.
    ---@param self UICustomLobbyPatchnotes
    ---@param list UICustomLobbyPatchnotesList
    ---@return Group
    CreateVersionRow = function(self, list)
        local row = Group(list)
        row.Index = 0
        row.Hovered = false
        row.Background = Bitmap(row)
        row.Number = UIUtil.CreateText(row, "", Style.Size.Label, Style.Font.Body)
        row.Kind = UIUtil.CreateText(row, "", Style.Size.Small, Style.Font.Body)
        row.Date = UIUtil.CreateText(row, "", Style.Size.Small, Style.Font.Body)
        row.Date:SetColor(Style.Color.TextFaint)
        for _, text in { row.Number, row.Kind, row.Date } do
            text:DisableHitTest()
        end
        Layouter(row.Background):Fill(row):End()
        Layouter(row.Number):AtLeftIn(row, 8):AtVerticalCenterIn(row):End()
        Layouter(row.Kind):AtLeftIn(row, 46):AtVerticalCenterIn(row):End()
        Layouter(row.Date):AtRightIn(row, 8):AtVerticalCenterIn(row):End()
        row.Background.HandleEvent = function(_, event)
            if event.Type == 'ButtonPress' then
                self:Pick(row.Index)
                return true
            elseif event.Type == 'MouseEnter' or event.Type == 'MouseExit' then
                row.Hovered = event.Type == 'MouseEnter'
                self:PaintVersion(row, ChangelogOverview.Overview.Changelogs[row.Index], row.Index)
                return true
            end
            return false
        end
        return row
    end,

    ---@param self UICustomLobbyPatchnotes
    ---@param row Group
    ---@param version UIChangelogMetadata | nil
    ---@param index number
    PaintVersion = function(self, row, version, index)
        if not version then
            return
        end
        row.Index = index
        local _, _, kind = string.find(version.Name, "%-%s*(.*)$")
        local isPatch = kind and string.find(kind, "Patch") and true or false
        local color = isPatch and Style.Color.Patch or Style.Color.TextMuted
        row.Number:SetText(tostring(version.Version))
        row.Number:SetColor(color)
        row.Kind:SetText(kind or "")
        row.Kind:SetColor(color)
        row.Date:SetText(version.Date)
        row.Background:SetSolidColor(index == self.Picked and Style.Color.SurfaceRaised
            or row.Hovered and Style.Color.RowHover or Style.Color.Transparent)
    end,

    --- Shows the notes of a version.
    ---@param self UICustomLobbyPatchnotes
    ---@param index number     # in the overview
    Pick = function(self, index)
        local version = ChangelogOverview.Overview.Changelogs[index]
        if not version then
            return
        end
        self.Picked = index
        self.Versions:CalcVisible()
        local patch = import(version.Path).Changelog
        local notes = patch and (patch[LOC("<LOC ChangelogDescriptionIdentifier>")] or patch.Description) or {}
        self.Notes:SetItems(self:WrapNotes(CustomLobbyPatchParser.Parse(notes)))
    end,

    --- Breaks the blocks into the lines of the view.
    ---@param self UICustomLobbyPatchnotes
    ---@param blocks UICustomLobbyNoteBlock[]
    ---@return UICustomLobbyNoteLine[]
    WrapNotes = function(self, blocks)
        ---@type UICustomLobbyNoteLine[]
        local lines = {}
        local measure = UIUtil.CreateText(self, "", Style.Size.Label, Style.Font.Body)
        measure:SetAlpha(0.0)
        local advance = function(text) return measure:GetStringAdvance(text) end
        local room = self.Notes.Width() - LayoutHelpers.ScaleNumber(ScrollGap + 4)
        for index, block in ipairs(blocks) do
            local size = block.Kind == 'heading' and (block.Level == 1 and Style.Size.Title or HeadingSize)
                or block.Kind == 'unit' and HeadingSize or Style.Size.Label
            measure:SetFont(Style.Font.Body, size)
            if block.Kind == 'space' then
                -- a line ends what belongs to a unit
                local follower = blocks[index + 1]
                local line = CreateLine()
                line.Divider = follower and follower.Kind == 'unit' and blocks[index - 1].Kind ~= 'heading' or false
                table.insert(lines, line)
            elseif block.Kind == 'unit' then
                self:AddCaption(lines, block, room, advance)
            else
                local width = room - LayoutHelpers.ScaleNumber(block.Indent * IndentWidth)
                for place, pieces in ipairs(WrapRuns(RunsOf(block), width, advance)) do
                    local line = CreateLine(pieces, size)
                    line.Indent = block.Indent
                    line.Point = block.Kind == 'point' and place == 1
                    table.insert(lines, line)
                end
            end
        end
        measure:Destroy()
        return lines
    end,

    --- Adds a unit's caption: its pictures, and beside them its name.
    ---@param self UICustomLobbyPatchnotes
    ---@param lines UICustomLobbyNoteLine[]
    ---@param block UICustomLobbyNoteBlock
    ---@param room number
    ---@param advance fun(text: string): number
    AddCaption = function(self, lines, block, room, advance)
        local runs = { { Text = block.Text, Color = Style.Color.TextBright } }
        local units = {}
        for _, id in block.Units do
            if DiskGetFileInfo('/textures/ui/common/icons/units/' .. id .. '_icon.dds') then
                table.insert(units, id)
            end
        end
        if not units[1] then
            for _, pieces in WrapRuns(runs, room, advance) do
                table.insert(lines, CreateLine(pieces, HeadingSize))
            end
            return
        end
        local left = LayoutHelpers.ScaleNumber(table.getn(units) * (PictureSize + PictureGap) + 8)
        local wrapped = WrapRuns(runs, room - left, advance)
        -- the name is in the middle, over two lines at the most
        local first = table.getn(wrapped) > 1 and 1 or 2
        for part = 1, CaptionLines do
            local pieces = wrapped[part - first + 1] or {}
            for _, piece in pieces do
                piece.Left = piece.Left + left
            end
            local line = CreateLine(pieces, HeadingSize)
            line.Units, line.Part = units, part
            table.insert(lines, line)
        end
    end,

    --- A row of the notes. It gets its texts and pictures when a line needs them (`PaintNoteLine`).
    ---@param self UICustomLobbyPatchnotes
    ---@param list UICustomLobbyPatchnotesList
    ---@return Group
    CreateNoteRow = function(self, list)
        local row = Group(list)
        row.Texts, row.Strokes, row.Pictures = {}, {}, {}
        row.Point = UIUtil.CreateText(row, "•", Style.Size.Label, Style.Font.Body)
        row.Point:SetColor(Style.Color.TextMuted)
        row.Divider = Style.Divider(row)
        Layouter(row.Point):AtLeftIn(row):AtVerticalCenterIn(row):End()
        Layouter(row.Divider):AtLeftIn(row):AtRightIn(row):AtVerticalCenterIn(row):Height(1):End()
        row:DisableHitTest(true)
        return row
    end,

    ---@param self UICustomLobbyPatchnotes
    ---@param row Group
    ---@param line UICustomLobbyNoteLine
    PaintNoteLine = function(self, row, line)
        local indent = LayoutHelpers.ScaleNumber(line.Indent * IndentWidth)
        row.Point:SetHidden(not line.Point)
        row.Point.Left:Set(function() return row.Left() + indent - LayoutHelpers.ScaleNumber(11) end)
        row.Divider:SetHidden(not line.Divider)

        for index, piece in ipairs(line.Pieces) do
            local text = row.Texts[index]
            if not text then
                text = UIUtil.CreateText(row, "", Style.Size.Label, Style.Font.Body)
                text:DisableHitTest()
                Layouter(text):AtLeftIn(row):AtVerticalCenterIn(row):End()
                row.Texts[index] = text
            end
            local left = indent + piece.Left
            text:SetFont(Style.Font.Body, line.Size)
            text:SetText(piece.Text)
            text:SetColor(piece.Run.Color)
            text.Left:Set(function() return row.Left() + left end)
            text:Show()
            self:PaintStroke(row, index, piece, left)
        end
        for index = table.getn(line.Pieces) + 1, table.getn(row.Texts) do
            row.Texts[index]:Hide()
            if row.Strokes[index] then
                row.Strokes[index]:Hide()
            end
        end
        self:PaintPictures(row, line)
    end,

    --- Strikes an old value through.
    ---@param self UICustomLobbyPatchnotes
    ---@param row Group
    ---@param index number
    ---@param piece UICustomLobbyNotePiece
    ---@param left number
    PaintStroke = function(self, row, index, piece, left)
        local stroke = row.Strokes[index]
        if not piece.Run.Struck then
            if stroke then
                stroke:Hide()
            end
            return
        end
        if not stroke then
            stroke = Bitmap(row)
            stroke:SetSolidColor(Style.Color.TextMuted)
            stroke:DisableHitTest()
            Layouter(stroke):AtLeftIn(row):AtVerticalCenterIn(row):Height(1):Over(row, 5):End()
            row.Strokes[index] = stroke
        end
        local width = piece.Width
        stroke.Left:Set(function() return row.Left() + left end)
        stroke.Width:Set(width)
        stroke:Show()
    end,

    --- Draws the part of the units' pictures that is in this row: the ground, and the unit on it.
    ---@param self UICustomLobbyPatchnotes
    ---@param row Group
    ---@param line UICustomLobbyNoteLine
    PaintPictures = function(self, row, line)
        local units = line.Units or {}
        local lineTop = (line.Part - 1) * LineHeight
        local top = math.max(PictureTop, lineTop)
        local bottom = math.min(PictureTop + PictureSize, lineTop + LineHeight)
        for index, id in ipairs(units) do
            local picture = row.Pictures[index]
            if not picture then
                picture = { Ground = Bitmap(row), Icon = Bitmap(row) }
                for level, part in ipairs({ picture.Ground, picture.Icon }) do
                    part:DisableHitTest()
                    Layouter(part):AtLeftIn(row, (index - 1) * (PictureSize + PictureGap)):AtTopIn(row):Width(PictureSize):Over(row, level):End()
                end
                row.Pictures[index] = picture
            end
            local ground = GroundOf(id)
            picture.Ground:SetHidden(not ground)
            if ground then
                picture.Ground:SetTexture(UIUtil.UIFile('/icons/units/' .. ground .. '_up.dds'), 0)
            end
            picture.Icon:SetTexture(CustomLobbyUnitArt.GetIcon('/textures/ui/common/icons/units/' .. id .. '_icon.dds'), 0)
            picture.Icon:Show()
            for _, part in { picture.Ground, picture.Icon } do
                LayoutHelpers.AtTopIn(part, row, top - lineTop)
                LayoutHelpers.SetHeight(part, bottom - top)
                part:SetUV(0, (top - PictureTop) / PictureSize, 1, (bottom - PictureTop) / PictureSize)
            end
        end
        for index = table.getn(units) + 1, table.getn(row.Pictures) do
            row.Pictures[index].Ground:Hide()
            row.Pictures[index].Icon:Hide()
        end
    end,

    --- The up and down keys walk through the versions.
    ---@param self UICustomLobbyPatchnotes
    ---@param keyCode number
    OnDialogKey = function(self, keyCode)
        if keyCode == UIUtil.VK_UP then
            self:Pick(self.Picked - 1)
        elseif keyCode == UIUtil.VK_DOWN then
            self:Pick(self.Picked + 1)
        end
    end,

    ---@param self UICustomLobbyPatchnotes
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

local Handle = CustomLobbyDialog.CreateHandle()

--- Opens the patchnotes over `parent`. Replaces the ones already open.
---@param parent? Control
function Open(parent)
    Handle:Open(parent, function(frame, close)
        return Patchnotes(frame, close)
    end, function()
        Prefs.SetToCurrentProfile(SeenKey, tonumber((import("/lua/version.lua").GetVersionData())))
    end)
end

--- Closes the dialog if open.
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
