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
--   │ 3840 Hotfix date │ │ - what changed        │
--   └──────────────────┘ └───────────────────────┘
--   [Report a bug]                [View in client]
--
-- The notes come with the game (/lua/ui/lobby/changelog/generated), as lines of Markdown. `ParseNotes` turns them into
-- paragraphs, and the view wraps those to its width. The FAF lobby and the main menu have a dialog of their own for
-- the same files (/lua/ui/lobby/changelog/ChangelogDialog.lua).

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Prefs = import("/lua/user/prefs.lua")
local WrapText = import("/lua/maui/text.lua").WrapText

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap

local ChangelogOverview = import("/lua/ui/lobby/changelog/generated/overview.lua")
local CustomLobbyClientFeatures = import("/lua/ui/lobby/customlobby/client/customlobbyclientfeatures.lua")
local CustomLobbyClientLink = import("/lua/ui/lobby/customlobby/client/customlobbyclientlink.lua")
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

local BugUrl = "http://discord.gg/pK94Dk9hNz"
--- The game version whose notes the player has seen, shared with the other changelog dialog.
local SeenKey = "LobbyChangelog"

-------------------------------------------------------------------------------
--#region Notes

---@class UICustomLobbyNoteBlock
---@field Text string
---@field Heading number | false     # its level
---@field Indent number              # of a point of a list, 0 = none

--- From this length on a line of prose was broken by the source's width, so the next one continues it.
local BrokenLineLength = 80

--- The text of a line of Markdown without its marks.
---@param line string
---@return string
local function StripMarks(line)
    line = string.gsub(line, "%s*{%%%s*endunit%s*%%}", ":")     -- the name of a unit, which has its icon on the website
    line = string.gsub(line, "{%%.-%%}%s*", "")
    line = string.gsub(line, "!%[.-%]%(.-%)", "")
    line = string.gsub(line, "%[(.-)%]%(.-%)", "%1")
    line = string.gsub(line, "%*%*", "")
    return (string.gsub(line, "`", ""))
end

--- Joins the lines of a changelog into headings, paragraphs and points. An empty text is an empty line.
---@param lines string[]
---@return UICustomLobbyNoteBlock[]
function ParseNotes(lines)
    local blocks = {}
    local open = false      -- the block a following line may continue
    local before = ""
    for _, raw in lines do
        local line = StripMarks(raw)
        local _, _, marks, heading = string.find(line, "^(#+)%s+(.*)$")
        local _, _, space, point = string.find(line, "^(%s*)[-*]%s+(.*)$")
        local _, _, text = string.find(line, "^%s*(.-)%s*$")
        if heading then
            table.insert(blocks, { Text = heading, Heading = string.len(marks), Indent = 0 })
            open = false
        elseif point then
            open = { Text = point, Heading = false, Indent = math.floor(string.len(space) / 2) + 1 }
            table.insert(blocks, open)
        elseif text == "" then
            open = false
            -- one empty line at a time, and none at the start or between points
            local last = blocks[table.getn(blocks)]
            if last and last.Text ~= "" then
                table.insert(blocks, { Text = "", Heading = false, Indent = 0 })
            end
        elseif open and (open.Indent > 0 or string.len(before) >= BrokenLineLength) then
            open.Text = open.Text .. " " .. text
        else
            open = { Text = text, Heading = false, Indent = 0 }
            table.insert(blocks, open)
        end
        before = raw
    end
    return blocks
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
        self.Notes.CreateRow = function(list)
            local row = Group(list)
            row.Text = UIUtil.CreateText(row, "", Style.Size.Label, Style.Font.Body)
            row.Point = UIUtil.CreateText(row, "", Style.Size.Label, Style.Font.Body)
            row.Point:SetColor(Style.Color.TextMuted)
            Layouter(row.Text):AtLeftIn(row):AtVerticalCenterIn(row):End()
            Layouter(row.Point):AtLeftIn(row):AtVerticalCenterIn(row):End()
            row:DisableHitTest(true)
            return row
        end
        self.Notes.PaintRow = function(row, line)
            local indent = LayoutHelpers.ScaleNumber(line.Indent * IndentWidth)
            row.Text:SetFont(Style.Font.Body, line.Size)
            row.Text:SetText(line.Text)
            row.Text:SetColor(line.Heading and Style.Color.TextBright or Style.Color.TextBody)
            row.Text.Left:Set(function() return row.Left() + indent end)
            row.Point:SetText(line.Point and "•" or "")
            row.Point.Left:Set(function() return row.Left() + indent - LayoutHelpers.ScaleNumber(11) end)
        end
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
        self.Notes:SetItems(self:WrapNotes(ParseNotes(notes)))
    end,

    --- Breaks the paragraphs into the lines of the view.
    ---@param self UICustomLobbyPatchnotes
    ---@param blocks UICustomLobbyNoteBlock[]
    ---@return { Text: string, Size: number, Heading: boolean, Indent: number, Point: boolean }[]
    WrapNotes = function(self, blocks)
        local lines = {}
        local measure = UIUtil.CreateText(self, "", Style.Size.Label, Style.Font.Body)
        measure:SetAlpha(0.0)
        local room = self.Notes.Width() - LayoutHelpers.ScaleNumber(ScrollGap + 4)
        for _, block in blocks do
            local size = block.Heading and (block.Heading == 1 and Style.Size.Title or 15) or Style.Size.Label
            measure:SetFont(Style.Font.Body, size)
            local width = room - LayoutHelpers.ScaleNumber(block.Indent * IndentWidth)
            local wrapped = block.Text == "" and { "" }
                or WrapText(block.Text, width, function(text) return measure:GetStringAdvance(text) end)
            for place, text in ipairs(wrapped) do
                table.insert(lines, {
                    Text = text, Size = size, Heading = block.Heading and true or false, Indent = block.Indent,
                    Point = block.Indent > 0 and place == 1,
                })
            end
        end
        measure:Destroy()
        return lines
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
