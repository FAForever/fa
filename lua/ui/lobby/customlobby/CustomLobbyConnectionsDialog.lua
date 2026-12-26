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

-- The connections among everyone in the lobby: a table with a row and a column for each, whose cells have the ping and
-- the colour of that pair. Under it stand the pairs that aren't good in words, and what the colours mean.
--
--   Connections                              x
--             1    2    4    a
--   1 Alice    -   40   55   90
--   2 Bob     40    -   61    ×
--   4 Carol   55   61    -   72
--   a Dave    90    ×   72    -
--   Bob - Dave: No connection
--   ■ Connected  ■ Connecting or slow  ■ No connection
--
-- It follows `CustomLobbyConnectionsDerivedModel` while it is open.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local CustomLobbyConnections = import("/lua/ui/lobby/customlobby/customlobbyconnections.lua")
local CustomLobbyConnectionsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyconnectionsderivedmodel.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local CustomLobbyPingPill = import("/lua/ui/lobby/customlobby/customlobbypingpill.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor

-- unscaled
local MinWidth, MaxWidth, WindowMargin = 520, 980, 40
local Inset = 20
local TableTop = 52
local NameWidth = 170
local RowHeight = 24
local MinCell, MaxCell = 30, 56
local LineHeight = 18
local MaxProblems = 5          -- in words; the table has them all
local LegendHeight = 20
local MaxPeople = 24

--- The legend, by the colour of the state.
local Legend = {
    { State = 'good', Label = "<LOC customlobby_0089>Connected" },
    { State = 'slow', Label = "<LOC customlobby_0095>Connecting or slow" },
    { State = 'failed', Label = "<LOC customlobby_0092>No connection" },
}

---@class UICustomLobbyConnectionsDialog : Group
---@field Trash TrashBag
---@field Title Text
---@field CloseButton Group
---@field Table Group | false                      # built anew when someone comes or goes
---@field Names Text[]
---@field Cells table<string, UICustomLobbyPingPill[]>   # both cells of a pair, by its key
---@field People string                            # who the table is for
---@field Count LazyVar<number>
---@field Problems Text[]
---@field Legend { Sign: Bitmap, Label: Text }[]
---@field ConnectionsObserver LazyVar
local CustomLobbyConnectionsDialog = ClassUI(Group) {

    ---@param self UICustomLobbyConnectionsDialog
    ---@param parent Control
    ---@param onClose fun()
    __init = function(self, parent, onClose)
        Group.__init(self, parent, "CustomLobbyConnectionsDialog")
        self.Trash = TrashBag()
        self.Table = false
        self.Names = {}
        self.Cells = {}
        self.People = ""
        self.Count = self.Trash:Add(LazyVarCreate(0))

        self.Title = UIUtil.CreateText(self, "<LOC customlobby_0087>Connections", Style.Size.Hero, Style.Font.Title)
        self.Title:SetColor(Style.Color.TextBright)
        self.CloseButton = Controls.CreateCloseButton(self, onClose)

        self.Problems = {}
        for index = 1, MaxProblems do
            self.Problems[index] = UIUtil.CreateText(self, "", Style.Size.Body, Style.Font.Body)
        end
        self.Legend = {}
        for index, entry in ipairs(Legend) do
            local sign = Bitmap(self)
            sign:SetSolidColor(CustomLobbyPingPill.Colors[entry.State])
            local label = UIUtil.CreateText(self, entry.Label, Style.Size.Small, Style.Font.Body)
            label:SetColor(Style.Color.TextMuted)
            self.Legend[index] = { Sign = sign, Label = label }
        end
    end,

    ---@param self UICustomLobbyConnectionsDialog
    __post_init = function(self)
        local frame = GetFrame(0)
        self.Width:Set(function()
            local wish = LayoutHelpers.ScaleNumber(math.min(MaxWidth, math.max(MinWidth, 2 * Inset + NameWidth + self.Count() * MaxCell)))
            return math.min(wish, frame.Width() - LayoutHelpers.ScaleNumber(WindowMargin))
        end)
        self.Height:Set(function()
            local rows = (self.Count() + 1) * RowHeight
            return LayoutHelpers.ScaleNumber(TableTop + rows + 12 + MaxProblems * LineHeight + 8 + LegendHeight + Inset - 4)
        end)

        Layouter(self.Title):AtLeftIn(self, Inset):AtTopIn(self, 14):End()
        Layouter(self.CloseButton):AtRightIn(self, Inset - 6):AtTopIn(self, 12):End()

        for index, line in ipairs(self.Problems) do
            Layouter(line):AtLeftIn(self, Inset):AtRightIn(self, Inset)
                :AtBottomIn(self, Inset - 4 + LegendHeight + 8 + (MaxProblems - index) * LineHeight):End()
            line:SetClipToWidth(true)
        end
        local previous
        for _, entry in ipairs(self.Legend) do
            local builder = Layouter(entry.Sign):Width(8):Height(8):AtBottomIn(self, Inset)
            if previous then
                builder:AnchorToRight(previous, 18):End()
            else
                builder:AtLeftIn(self, Inset):End()
            end
            Layouter(entry.Label):AnchorToRight(entry.Sign, 6):AtVerticalCenterIn(entry.Sign):End()
            previous = entry.Label
        end
    end,

    ---@param self UICustomLobbyConnectionsDialog
    Initialize = function(self)
        self.ConnectionsObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyConnectionsDerivedModel.GetConnectionsVar(), function(connectionsLazy)
                self:Render(connectionsLazy())
            end))
    end,

    ---@param self UICustomLobbyConnectionsDialog
    ---@param connections UICustomLobbyConnectionsBundle
    Render = function(self, connections)
        local people = ""
        for _, person in connections.People do
            people = people .. person.Id .. "=" .. person.Name .. "@" .. tostring(person.Seat) .. " "
        end
        if people ~= self.People then
            self.People = people
            self:BuildTable(connections.People)
        end

        local problems = {}
        for key, link in connections.Links do
            for _, cell in self.Cells[key] or {} do
                cell:Render(link.State, link.Ping)
            end
            if link.State ~= 'good' then
                table.insert(problems, link)
            end
        end
        for id, name in self.Names do
            local state = connections.Peers[id].State
            name:SetColor(state == 'good' and Style.Color.TextBody or CustomLobbyPingPill.Colors[state])
        end
        self:RenderProblems(connections, problems)
    end,

    --- Says in words what is wrong, the worst first.
    ---@param self UICustomLobbyConnectionsDialog
    ---@param connections UICustomLobbyConnectionsBundle
    ---@param problems UICustomLobbyLink[]
    RenderProblems = function(self, connections, problems)
        local lines = {}
        for _, state in { 'failed', 'connecting', 'slow' } do
            for _, link in problems do
                if link.State == state then
                    table.insert(lines, {
                        Color = CustomLobbyPingPill.Colors[state],
                        Text = CustomLobbyConnectionsDerivedModel.DescribePair(connections, link) .. ": "
                            .. CustomLobbyConnectionsDerivedModel.DescribeState(link),
                    })
                end
            end
        end
        if table.getn(connections.People) < 2 then
            lines = { { Color = Style.Color.TextMuted, Text = LOC("<LOC customlobby_0096>Nobody else is here yet.") } }
        elseif table.empty(lines) then
            lines = { { Color = Style.Color.TextMuted, Text = LOC("<LOC customlobby_0094>Connected to everyone") } }
        end
        local count = table.getn(lines)
        for index, label in ipairs(self.Problems) do
            local line = lines[index]
            if index == MaxProblems and count > MaxProblems then
                line = { Color = Style.Color.TextMuted, Text = "+ " .. (count - MaxProblems + 1) }
            end
            label:SetText(line and line.Text or "")
            label:SetColor(line and line.Color or Style.Color.TextMuted)
        end
    end,

    --- Builds the rows and columns. A player's sign is the number of the seat, an observer's a letter.
    ---@param self UICustomLobbyConnectionsDialog
    ---@param all UICustomLobbyPerson[]
    BuildTable = function(self, all)
        if self.Table then
            self.Table:Destroy()
        end
        local people, signs, observers = {}, {}, 0
        for index, person in ipairs(all) do
            if index <= MaxPeople then
                people[index] = person
                observers = observers + (person.Seat and 0 or 1)
                signs[index] = person.Seat and tostring(person.Seat) or string.char(96 + observers)
            end
        end
        local count = table.getn(people)
        self.Count:Set(count)
        self.Names = {}
        self.Cells = {}

        local grid = Group(self, "ConnectionsTable")
        self.Table = grid
        Layouter(grid):AtLeftIn(self, Inset):AtRightIn(self, Inset):AtTopIn(self, TableTop):Height((count + 1) * RowHeight):End()

        --- Puts a control into the middle of a cell.
        local function place(control, column, row)
            Layouter(control):AtTopIn(grid, row * RowHeight + (RowHeight - CustomLobbyPingPill.Height) / 2):End()
            control.Left:Set(function()
                local room = grid.Width() - LayoutHelpers.ScaleNumber(NameWidth)
                local cell = math.max(LayoutHelpers.ScaleNumber(MinCell), math.min(LayoutHelpers.ScaleNumber(MaxCell), math.floor(room / count)))
                return math.floor(grid.Left() + LayoutHelpers.ScaleNumber(NameWidth) + (column - 0.5) * cell - control.Width() / 2)
            end)
        end

        for row = 1, count do
            local person = people[row]
            local line = Style.Divider(grid)
            Layouter(line):AtLeftIn(grid):AtRightIn(grid):AtTopIn(grid, row * RowHeight):Height(1):End()

            local heading = UIUtil.CreateText(grid, signs[row], Style.Size.Small, Style.Font.Body)
            heading:SetColor(Style.Color.TextMuted)
            place(heading, row, 0)
            local sign = UIUtil.CreateText(grid, signs[row], Style.Size.Small, Style.Font.Body)
            sign:SetColor(Style.Color.TextMuted)
            Layouter(sign):AtLeftIn(grid, 4):AtTopIn(grid, row * RowHeight + 4):End()
            local name = UIUtil.CreateText(grid, person.Name, Style.Size.Body, Style.Font.Body)
            Layouter(name):AtLeftIn(grid, 26):AtTopIn(grid, row * RowHeight + 4)
                :Right(function() return grid.Left() + LayoutHelpers.ScaleNumber(NameWidth - 8) end):End()
            name:SetClipToWidth(true)
            self.Names[person.Id] = name

            for column = 1, count do
                if column == row then
                    -- nobody is connected to themselves
                    local none = UIUtil.CreateText(grid, "-", Style.Size.Small, Style.Font.Body)
                    none:SetColor(Style.Color.TextFaint)
                    place(none, column, row)
                else
                    local key = CustomLobbyConnections.PairKey(person.Id, people[column].Id)
                    local cell = CustomLobbyPingPill.Create(grid)
                    LayoutHelpers.SetDimensions(cell, count > 16 and MinCell - 2 or 40, CustomLobbyPingPill.Height)
                    place(cell, column, row)
                    cell.Describe = function()
                        local connections = CustomLobbyConnectionsDerivedModel.GetConnectionsVar()()
                        local link = connections.Links[key]
                        if not link then
                            return "", ""
                        end
                        return CustomLobbyConnectionsDerivedModel.DescribePair(connections, link),
                            CustomLobbyConnectionsDerivedModel.DescribeState(link)
                    end
                    self.Cells[key] = self.Cells[key] or {}
                    table.insert(self.Cells[key], cell)
                end
            end
        end
    end,

    ---@param self UICustomLobbyConnectionsDialog
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

-------------------------------------------------------------------------------
--#region Singleton + open / close

local Handle = CustomLobbyDialog.CreateHandle()

---@param parent? Control
function Open(parent)
    Handle:Open(parent, CustomLobbyConnectionsDialog)
end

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
