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

-- The options dialog, where the host sets up the game: built like the hosting dialog of the FAF client, with
-- the options in place of its game types.
--
--   Game options                                                          x
--   ( GAME TITLE [                                                        ] )
--   Mods            Map              Selected map      Options
--   [UI  ][Sim   ]  [All ][Favour.]  ┌────────────┐    [All ][Changed]
--   search [Pres.]  search [Filter]  │ preview    │    search
--   ┌────────────┐  ┌────────────┐   │ name       │    ┌────────────┐
--   │            │  │            │   │ facts      │    │            │
--   └────────────┘  └────────────┘   │ description│    └────────────┘
--   [All on][off ]  [ Random     ]   └────────────┘    [Units][Reset]
--                                                      [Cancel][ OK ]
--
-- In a window too narrow for four columns the picked map is a low card over the maps:
--
--   Mods            Selected map                  Options
--   ┌────────────┐  ┌─────────┬ name ──────────┐  ┌────────────┐
--   │            │  │ preview │ facts          │  │            │
--   │            │  └─────────┴────────────────┘  │            │
--   │            │  Map                           │            │
--   │            │  ┌──────────────────────────┐  │            │
--   └────────────┘  └──────────────────────────┘  └────────────┘
--
-- Who doesn't host, and the host while everyone is ready, gets the same dialog to look at (`Viewing`). It follows what
-- the host changes. Only the player's own UI mods can be switched, and OK applies those. A map clicked in the list is
-- only shown; the options stay those of the game.
--
-- The dialog has a fixed size, since the lists make their rows for it. When the game's window changes, it is opened
-- anew with everything the player has picked so far.
--
-- It is a transient picker, NOT a model component: it owns no synced state. The columns work on copies, and
-- OK hands all of it to the host-authoritative intents of the controller at once. Only the unit restrictions
-- have a dialog of their own, which opens over this one and applies its choice itself.
--
-- The option *schema* depends on the picked map and sim mods (`optionutil`, `CustomLobbyMapCatalog`), so the
-- list of options follows both columns while the player picks.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group

local OptionUtil = import("/lua/ui/optionutil.lua")
local ModUtilities = import("/lua/ui/modutilities.lua")
local CustomLobbyModColumn = import("/lua/ui/lobby/customlobby/modselect/customlobbymodcolumn.lua")
local CustomLobbyMapSelect = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapselect.lua")
local CustomLobbyMapDetails = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapdetails.lua")
local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
local CustomLobbyOptionColumn = import("/lua/ui/lobby/customlobby/optionselect/customlobbyoptioncolumn.lua")
local CustomLobbyUnitSelect = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitselect.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyPresets = import("/lua/ui/lobby/customlobby/customlobbypresets.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local CustomLobbyView = import("/lua/ui/lobby/customlobby/customlobbyview.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

-- unscaled; it takes the room of the window up to this size
local MaxWidth, MaxHeight = 1560, 960
local Pad = 20
local CardGap = 8               -- what a card stands out over its content
local ColumnGap = 24
local TitleTop, NameTop, ColumnsTop = 14, 56, 104
local NameHeight = 24
local LineBottom = 64           -- of the line over the buttons
local ButtonWidth, ButtonHeight, ButtonGap = 130, 32, 6

-- Seconds. Maps picked faster than this one after the other, as with a held arrow key, are only shown once the player
-- rests on one: their preview and options take longer than the key needs to repeat, and the engine keeps every preview.
local RestTime = 0.12

--- How the columns share the width: mods, map, picked map, options.
local WideShares = { 0.21, 0.25, 0.23, 0.31 }
--- And mods, map with the picked map under it, options.
local NarrowShares = { 0.25, 0.40, 0.35 }
local MinDetails = 280          -- unscaled: what the picked map needs for a column of its own
local ResizeRest = 0.2          -- in seconds, until the game's window counts as resized

local Handle = CustomLobbyDialog.CreateHandle()

---@class UICustomLobbyOptionSelectResult
---@field Title string
---@field ScenarioFile FileName | false
---@field Mods UIModSelection
---@field Values table<string, any>
---@field WasReset boolean

--- What the columns showed, for the dialog that takes over after a resize.
---@class UICustomLobbyOptionSelectView
---@field Mods { Tab: number, Search: string }
---@field Options { Tab: number, Search: string }

---@class UICustomLobbyOptionSelect : Group
---@field Trash TrashBag
---@field DialogWidth number
---@field DialogHeight number
---@field Viewing boolean                         # only the own UI mods can be changed
---@field SetupObserver LazyVar                   # viewing: what the host changes
---@field Shares number[]
---@field View UICustomLobbyOptionSelectView | false
---@field Narrow boolean                          # the picked map stands over the maps
---@field Room LazyVar<string>                    # changes with the game's window
---@field RoomObserver LazyVar
---@field ResizeThread thread | false
---@field ScenarioFile FileName | false            # the picked map
---@field GameMods table<string, true>             # the picked sim mods
---@field Values table<string, any>
---@field LobbyOptions ScenarioOption[]
---@field MapOptions ScenarioOption[]
---@field ModOptions ScenarioOption[]
---@field PendingMap UILobbyScenarioInfo | false    # picked, but not shown yet
---@field PickedAt number                          # when the last map was picked
---@field MapThread thread | false
---@field WasReset boolean
---@field OnConfirmCb fun(result: UICustomLobbyOptionSelectResult)
---@field Title Text
---@field CloseButton Group
---@field NameRow Group
---@field NameLabel Text
---@field NameBox Edit | Text
---@field Columns UICustomLobbyPickerColumn[]
---@field ModColumn UICustomLobbyModColumn
---@field MapColumn UICustomLobbyMapSelect
---@field MapDetails UICustomLobbyMapDetails
---@field OptionColumn UICustomLobbyOptionColumn
---@field Line Bitmap
---@field Warning Text
---@field ConfirmButton UICustomLobbyPlateButton
---@field CancelButton UICustomLobbyPlateButton
local CustomLobbyOptionSelect = ClassUI(Group) {

    ---@param self UICustomLobbyOptionSelect
    ---@param parent Control
    ---@param current UICustomLobbyOptionSelectResult
    ---@param onConfirm fun(result: UICustomLobbyOptionSelectResult)
    ---@param onCancel fun()
    ---@param view? UICustomLobbyOptionSelectView
    ---@param viewing? boolean
    __init = function(self, parent, current, onConfirm, onCancel, view, viewing)
        Group.__init(self, parent, "CustomLobbyOptionSelect")
        self.Trash = TrashBag()
        self.OnConfirmCb = onConfirm
        self.Viewing = viewing or false
        self.WasReset = current.WasReset
        self.PendingMap = false
        self.PickedAt = 0
        self.MapThread = false

        self.DialogWidth, self.DialogHeight = CustomLobbyView.DialogRoom(MaxWidth, MaxHeight)
        self.Shares = WideShares
        self.Narrow = self:ColumnWidth(3) < MinDetails
        if self.Narrow then
            self.Shares = NarrowShares
        end

        self.ScenarioFile = current.ScenarioFile
        self.GameMods = ModUtilities.FilterSimMods(current.Mods)
        self.Values = table.copy(current.Values)
        self.LobbyOptions = OptionUtil.GetLobbyOptions()
        self.MapOptions = CustomLobbyMapCatalog.LoadOptions(self.ScenarioFile)
        self.ModOptions = OptionUtil.GetModOptions(self.GameMods)

        self.Title = UIUtil.CreateText(self, "<LOC map_sel_0000>Game Options", Style.Size.Hero, Style.Font.Title)
        self.Title:DisableHitTest()
        self.CloseButton = Controls.CreateCloseButton(self, onCancel)
        self.NameRow = Group(self, "NameRow")
        Style.Frame(self.NameRow)
        self.NameLabel = Controls.CreateCaption(self.NameRow, "<LOC customlobby_0052>Game title")
        if self.Viewing then
            self.NameBox = UIUtil.CreateText(self, current.Title, Style.Size.Label, Style.Font.Body)
            self.NameBox:SetColor(Style.Color.TextBright)
            self.NameBox:DisableHitTest()
        else
            self.NameBox = Controls.CreateSearchBox(self, current.Title, "The name of the game in the game list.",
                function() end, function() self:Confirm() end, "<LOC customlobby_0052>Game title")
            self.NameBox:SetMaxChars(CustomLobbyController.MaxTitleLength)
        end

        self.ModColumn = CustomLobbyModColumn.Create(self, current.Mods,
            function(selection) self:OnModsPicked(selection) end, self.Viewing)
        self.MapColumn = CustomLobbyMapSelect.Create(self, self.ScenarioFile,
            function(scenario) self:OnMapPicked(scenario) end, self.Viewing)
        self.MapDetails = CustomLobbyMapDetails.Create(self, self.Narrow)
        self.OptionColumn = CustomLobbyOptionColumn.Create(self, self:ColumnWidth(table.getn(self.Shares)), self.Values,
            function() CustomLobbyUnitSelect.Open(GetFrame(0)) end,
            not self.Viewing and function() self:ResetOptions() end or nil)
        self.Columns = { self.ModColumn, self.MapColumn, self.MapDetails, self.OptionColumn }
        self.View = view or false

        self.Line = Style.Divider(self)
        self.Warning = UIUtil.CreateText(self, "", Style.Size.Body, Style.Font.Body)
        self.Warning:SetColor(Style.Color.NegativeSoft)
        self.Warning:DisableHitTest()
        self.CancelButton = Controls.CreatePlateButton(self, {
            Label = "<LOC _Cancel>Cancel", Title = "<LOC _Cancel>Cancel", Body = self.Viewing and "<LOC customlobby_0121>Keep the UI mods you had." or "Leave the game as it is.",
            OnClick = onCancel,
        })
        self.ConfirmButton = Controls.CreatePlateButton(self, {
            Label = "<LOC _Ok>OK", Primary = true, Title = "<LOC _Ok>OK", Body = self.Viewing and "<LOC customlobby_0120>Use the picked UI mods." or "Play with the picked mods, map and options.",
            OnClick = function() self:Confirm() end,
        })
    end,

    --- The unscaled width of a column.
    ---@param self UICustomLobbyOptionSelect
    ---@param index number
    ---@return number
    ColumnWidth = function(self, index)
        local room = self.DialogWidth - 2 * (Pad + CardGap) - (table.getn(self.Shares) - 1) * ColumnGap
        return math.floor(room * self.Shares[index])
    end,

    ---@param self UICustomLobbyOptionSelect
    __post_init = function(self)
        self.Width:Set(LayoutHelpers.ScaleNumber(self.DialogWidth))
        self.Height:Set(LayoutHelpers.ScaleNumber(self.DialogHeight))

        Layouter(self.Title):AtLeftIn(self, Pad):AtTopIn(self, TitleTop):End()
        Layouter(self.CloseButton):AtRightIn(self, Pad - 6):AtTopIn(self, TitleTop - 2):End()
        Layouter(self.NameRow):AtLeftIn(self, Pad + CardGap):AtRightIn(self, Pad + CardGap):AtTopIn(self, NameTop):Height(NameHeight):End()
        Layouter(self.NameLabel):AtLeftIn(self.NameRow, 4):AtVerticalCenterIn(self.NameRow):End()
        Layouter(self.NameBox):AnchorToRight(self.NameLabel, 20):AtRightIn(self.NameRow):AtVerticalCenterIn(self.NameRow):End()
        if self.Viewing then
            self.NameBox:SetClipToWidth(true)
        else
            LayoutHelpers.SetHeight(self.NameBox, Controls.SearchHeight)
            self.NameBox.Width:Set(function() return self.NameBox.Right() - self.NameBox.Left() end)
        end

        local left = Pad + CardGap
        for index, column in ipairs(self.Narrow and { self.ModColumn, self.MapColumn, self.OptionColumn } or self.Columns) do
            local width = self:ColumnWidth(index)
            Layouter(column)
                :AtLeftIn(self, left):Width(width)
                :AtTopIn(self, ColumnsTop):AtBottomIn(self, LineBottom + 12 + CardGap)
                :End()
            left = left + width + ColumnGap
        end
        if self.Narrow then
            Layouter(self.MapDetails):AtLeftIn(self.MapColumn):AtRightIn(self.MapColumn)
                :AtTopIn(self, ColumnsTop):Height(CustomLobbyMapDetails.CompactHeight):End()
            Layouter(self.MapColumn):AnchorToBottom(self.MapDetails, ColumnGap):End()
        end

        Layouter(self.Line):AtLeftIn(self, Pad):AtRightIn(self, Pad):AtBottomIn(self, LineBottom):Height(1):End()
        Layouter(self.ConfirmButton):AtRightIn(self, Pad):AtBottomIn(self, Pad):Width(ButtonWidth):Height(ButtonHeight):End()
        Layouter(self.CancelButton):AnchorToLeft(self.ConfirmButton, ButtonGap):AtBottomIn(self, Pad):Width(ButtonWidth):Height(ButtonHeight):End()
        Layouter(self.Warning):AtLeftIn(self, Pad):AtVerticalCenterIn(self.ConfirmButton):End()
    end,

    --- Fills the columns. Runs once the dialog is mounted, as the lists need their height (three-phase init,
    --- /lua/ui/CLAUDE.md § 1).
    ---@param self UICustomLobbyOptionSelect
    Initialize = function(self)
        local view = self.View
        if view then
            self.ModColumn:Restore(view.Mods.Tab, view.Mods.Search)
            self.OptionColumn:Restore(view.Options.Tab, view.Options.Search)
        end
        for _, column in self.Columns do
            column:Initialize()
        end
        self:ShowOptions()
        self:ShowMap(self.ScenarioFile and CustomLobbyMapCatalog.LoadInfo(self.ScenarioFile) or nil)
        self:FollowWindow()
        if self.Viewing then
            self:FollowHost()
        end
    end,

    --- Shows what the host changes, as long as the dialog is open. Keeps the UI mods the player has picked in it.
    ---@param self UICustomLobbyOptionSelect
    FollowHost = function(self)
        local setup = self.Trash:Add(LazyVarCreate(false))
        setup:Set(function() return Current() end)
        self.SetupObserver = self.Trash:Add(LazyVarDerive(setup, function(setupLazy)
            local now = setupLazy()
            self.NameBox:SetText(now.Title)
            local changed = not table.equal(now.Values, self.Values)
            for key in table.copy(self.Values) do
                self.Values[key] = nil
            end
            for key, value in now.Values do
                self.Values[key] = value
            end
            local gameMods = ModUtilities.FilterSimMods(now.Mods)
            if not table.equal(gameMods, self.GameMods) then
                changed = true
                self.GameMods = gameMods
                self.ModOptions = OptionUtil.GetModOptions(gameMods)
                self.ModColumn:SetGameMods(gameMods)
            end
            if now.ScenarioFile ~= self.ScenarioFile then
                changed = true
                self.ScenarioFile = now.ScenarioFile
                self.MapOptions = CustomLobbyMapCatalog.LoadOptions(self.ScenarioFile)
                self.PendingMap = false
                self.MapColumn:SetGameMap(self.ScenarioFile)
                self:ShowMap(self.ScenarioFile and CustomLobbyMapCatalog.LoadInfo(self.ScenarioFile) or nil)
            end
            if changed then
                self:ShowOptions()
            end
        end))
    end,

    --- Has the dialog opened anew once the game's window has another size.
    ---@param self UICustomLobbyOptionSelect
    FollowWindow = function(self)
        local frame = GetFrame(0)
        self.ResizeThread = false
        self.Room = self.Trash:Add(LazyVarCreate(""))
        self.Room:Set(function() return frame.Width() .. " " .. frame.Height() end)
        local before = self.Room()
        self.RoomObserver = self.Trash:Add(LazyVarDerive(self.Room, function(roomLazy)
            if roomLazy() == before or self.ResizeThread then
                return
            end
            self.ResizeThread = self.Trash:Add(ForkThread(function()
                local last
                -- not under another dialog: the new one would lie over it
                while last ~= self.Room() or not CustomLobbyDialog.IsOnTop(Handle.Popup) do
                    last = self.Room()
                    WaitSeconds(ResizeRest)
                end
                self.ResizeThread = false
                if last ~= before then
                    self:Reopen()
                end
            end))
        end))
    end,

    --- What the player has picked so far.
    ---@param self UICustomLobbyOptionSelect
    ---@return UICustomLobbyOptionSelectResult
    Result = function(self)
        return {
            Title = self.NameBox:GetText() or "",
            ScenarioFile = self.ScenarioFile,
            Mods = self.ModColumn.Selection,
            Values = self.Values,
            WasReset = self.WasReset,
        }
    end,

    ---@param self UICustomLobbyOptionSelect
    Reopen = function(self)
        self:ApplyPendingMap()
        local function viewOf(column)
            return { Tab = column.ActiveTab, Search = column.Search:GetText() or "" }
        end
        local result, view = self:Result(), { Mods = viewOf(self.ModColumn), Options = viewOf(self.OptionColumn) }
        -- from a thread of its own: this one ends with the dialog
        local viewing = self.Viewing
        ForkThread(function() OpenWith(nil, result, view, viewing) end)
    end,

    ---@param self UICustomLobbyOptionSelect
    ---@param scenario UILobbyScenarioInfo | nil
    ShowMap = function(self, scenario)
        self.MapDetails:SetScenario(scenario)
        self.MapDetails:SetTitle(self.Viewing and scenario and string.lower(scenario.file) ~= string.lower(self.ScenarioFile or "")
            and "<LOC customlobby_0125>Another map" or "<LOC customlobby_0057>Selected map")
        local problem = self.MapDetails.Problem
        self.Warning:SetText(problem or "")
        self.ConfirmButton:SetEnabled(self.Viewing or not problem)
    end,

    ---@param self UICustomLobbyOptionSelect
    ShowOptions = function(self)
        self.OptionColumn:SetSections({
            { Title = "Lobby", Options = self.LobbyOptions },
            { Title = "<LOC customlobby_0066>Map", Options = self.MapOptions },
            { Title = "Mods", Options = self.ModOptions },
        })
    end,

    --- Forgets the values of the options in `old` that `new` doesn't have.
    ---@param self UICustomLobbyOptionSelect
    ---@param old ScenarioOption[]
    ---@param new ScenarioOption[]
    DropValues = function(self, old, new)
        local kept = {}
        for _, option in new do
            kept[option.key] = true
        end
        for _, option in old do
            if not kept[option.key] then
                self.Values[option.key] = nil
            end
        end
    end,

    --- Shows the picked map: once its row is lit, or when the player rests on one while going through them quickly.
    ---@param self UICustomLobbyOptionSelect
    ---@param scenario UILobbyScenarioInfo
    OnMapPicked = function(self, scenario)
        local now = GetSystemTimeSeconds()
        local quick = now - self.PickedAt < RestTime
        self.PickedAt = now
        self.PendingMap = scenario
        if self.MapThread then
            return
        end
        self.MapThread = self.Trash:Add(ForkThread(function()
            WaitFrames(2)
            while (quick or self.PickedAt > now) and GetSystemTimeSeconds() - self.PickedAt < RestTime do
                WaitFrames(1)
            end
            self.MapThread = false
            self:ApplyPendingMap()
        end))
    end,

    --- Takes over the map that was picked last, if that is still to be done.
    ---@param self UICustomLobbyOptionSelect
    ApplyPendingMap = function(self)
        local scenario = self.PendingMap
        self.PendingMap = false
        if self.Viewing then
            if scenario then
                self:ShowMap(scenario)
            end
            return
        end
        if scenario and scenario.file ~= self.ScenarioFile then
            self:ApplyMap(scenario)
        end
    end,

    --- Swaps the options of the previous map for those of the picked one, which have the values of its last game.
    ---@param self UICustomLobbyOptionSelect
    ---@param scenario UILobbyScenarioInfo
    ApplyMap = function(self, scenario)
        self.ScenarioFile = scenario.file
        local options = CustomLobbyMapCatalog.LoadOptions(scenario.file)
        self:DropValues(self.MapOptions, {})
        local last = CustomLobbyPresets.GetMapOptions(scenario.file) or {}
        for _, option in options do
            self.Values[option.key] = last[option.key]
        end
        if not (table.empty(self.MapOptions) and table.empty(options)) then
            self.MapOptions = options
            self:ShowOptions()
        end
        self:ShowMap(scenario)
    end,

    --- Swaps the options of the previous sim mods for those of the picked ones. The mods that stay keep their
    --- values.
    ---@param self UICustomLobbyOptionSelect
    ---@param selection UIModSelection
    OnModsPicked = function(self, selection)
        local gameMods = ModUtilities.FilterSimMods(selection)
        if table.equal(gameMods, self.GameMods) then
            return
        end
        self.GameMods = gameMods
        local options = OptionUtil.GetModOptions(gameMods)
        self:DropValues(self.ModOptions, options)
        self.ModOptions = options
        self:ShowOptions()
    end,

    --- Sets every option to its default. The column shares the table of the values, so it is emptied in place.
    ---@param self UICustomLobbyOptionSelect
    ResetOptions = function(self)
        for key in table.copy(self.Values) do
            self.Values[key] = nil
        end
        -- a reset that is confirmed also unreadies everyone (Story L84)
        self.WasReset = true
        self.OptionColumn:Relist()
    end,

    --- The up and down keys walk through the maps, Enter confirms.
    ---@param self UICustomLobbyOptionSelect
    ---@param keyCode number
    OnDialogKey = function(self, keyCode)
        if keyCode == UIUtil.VK_ENTER then
            self:Confirm()
        elseif keyCode == UIUtil.VK_UP then
            self.MapColumn:PickNext(-1)
        elseif keyCode == UIUtil.VK_DOWN then
            self.MapColumn:PickNext(1)
        end
    end,

    ---@param self UICustomLobbyOptionSelect
    Confirm = function(self)
        self:ApplyPendingMap()
        if self.MapDetails.Problem and not self.Viewing then
            return
        end
        self.OnConfirmCb(self:Result())
    end,

    ---@param self UICustomLobbyOptionSelect
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

-------------------------------------------------------------------------------
--#region Singleton + open / close

--- What the dialog starts from: the game as it is, and this player's own UI mods.
---@return UICustomLobbyOptionSelectResult
function Current()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local mods = table.copy(launch.GameMods() or {})
    for uid in ModUtilities.GetSelectedUIMods() do
        mods[uid] = true
    end
    return {
        Title = CustomLobbySessionModel.GetSingleton().Title() or "",
        ScenarioFile = launch.ScenarioFile(),
        Mods = mods,
        Values = launch.GameOptions() or {},
        WasReset = false,
    }
end

--- Applies what the player picked, through the host-authoritative intents. The options go last: a new map or
--- mod fits the options to itself, and those the player saw in the dialog count.
---@param result UICustomLobbyOptionSelectResult
local function Apply(result)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    ModUtilities.SetSelectedUIMods(result.Mods)
    if result.Title ~= (CustomLobbySessionModel.GetSingleton().Title() or "") then
        CustomLobbyController.RequestSetTitle(result.Title)
    end
    -- everyone got ready while the dialog was open: one refusal says so
    if not CustomLobbyController.OptionsLocked() then
        local gameMods = ModUtilities.FilterSimMods(result.Mods)
        if not table.equal(gameMods, launch.GameMods() or {}) then
            CustomLobbyController.RequestSetGameMods(gameMods)
        end
        if result.ScenarioFile and result.ScenarioFile ~= launch.ScenarioFile() then
            CustomLobbyController.RequestSetScenario(result.ScenarioFile)
        end
    end

    -- only the options that the game has now: a mod that a player lacks doesn't make it into the game
    local schema = {}
    for _, options in {
        OptionUtil.GetLobbyOptions(), CustomLobbyMapCatalog.LoadOptions(launch.ScenarioFile()), OptionUtil.GetModOptions(launch.GameMods() or {}),
    } do
        for _, option in options do
            table.insert(schema, option)
        end
    end
    local values = {}
    for _, option in schema do
        values[option.key] = result.Values[option.key]
    end
    CustomLobbyController.RequestSetGameOptions(OptionUtil.SeedDefaults(schema, values), result.WasReset)
end

--- Opens the dialog with a game to start from. Replaces the one already open.
---@param parent? Control
---@param start UICustomLobbyOptionSelectResult
---@param view? UICustomLobbyOptionSelectView
---@param viewing? boolean
function OpenWith(parent, start, view, viewing)
    Handle:Open(parent, function(frame, close)
        return CustomLobbyOptionSelect(frame, start, function(result)
            if viewing then
                ModUtilities.SetSelectedUIMods(result.Mods)
            else
                Apply(result)
            end
            close()
        end, close, view, viewing)
    end)
end

--- Opens the options dialog over `parent`.
---@param parent? Control
---@param viewing? boolean      # for who can't change the game
function Open(parent, viewing)
    OpenWith(parent, Current(), nil, viewing)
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
