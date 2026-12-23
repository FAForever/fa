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

-- The options dialog: the lobby options in a column of their own and next to it, one above the other,
-- those of the selected scenario and mods. The third sibling of the map- and mod-select dialogs.
--
-- It is a transient picker, NOT a model component: it owns no synced state. Its inputs are the
-- selected `ScenarioFile`, the selected sim mods (`GameMods`) and the existing option *values*;
-- it derives the option *schema* per column via `optionutil` (lobby = lobbyOptions.lua, scenario =
-- the map's `_options.lua`, mods = each sim mod's lobbyoptions). Only options from the selected
-- scenario / mods are shown, so a column is empty (with an empty state) when that source has none.
--
-- It edits a working copy of the values and, on OK, hands the complete value set (defaults seeded
-- for everything untouched) to an `onConfirm` callback. The in-lobby opener routes that through
-- the host-authoritative `RequestSetGameOptions` intent (game options are synced). An option that
-- is *not* at its default is marked per row (a dot + tinted label) by the column.
--
-- It is also the way to the map: "Change map" opens the map-select dialog over it. A map picked there counts
-- at once; this dialog stays open and swaps the scenario's options for those of the new map.
--
-- Top bar: a search filter (by option label) and a "<LOC lobui_0422>Hide default options" toggle. (Per-column show/hide
-- toggles would need the columns to reflow, which the Grid can't do without rebuilding — left for
-- later; the three columns are fixed for now.)

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap

local OptionUtil = import("/lua/ui/optionutil.lua")
local CustomLobbyModSelect = import("/lua/ui/lobby/customlobby/modselect/customlobbymodselect.lua")
local CustomLobbyMapSelect = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapselect.lua")
local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
local CustomLobbyOptionColumn = import("/lua/ui/lobby/customlobby/optionselect/customlobbyoptioncolumn.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor


local DialogWidth = 980
local DialogHeight = 620
local Pad = 12
local ColGap = 16
local TitleHeight = 32
local FilterHeight = 28
local ActionHeight = 48

-- three equal columns spanning the inner width, each reserving room on its right for a scrollbar
local ColTotalWidth = math.floor((DialogWidth - 2 * Pad - ColGap) / 2)
local ColContentWidth = ColTotalWidth - 32   -- reserve the standard 32px scrollbar gutter

local PrefsKey = "customlobby_optionselect"

--- Concatenates the three columns' option lists into one (for seeding defaults across all of them).
---@param lobby ScenarioOption[]
---@param scenario ScenarioOption[]
---@param mods ScenarioOption[]
---@return ScenarioOption[]
local function ConcatOptions(lobby, scenario, mods)
    local all = {}
    for _, list in { lobby, scenario, mods } do
        for _, option in list do
            table.insert(all, option)
        end
    end
    return all
end

---@class UICustomLobbyOptionSelect : Group
---@field Trash TrashBag
---@field Values table<string, any>
---@field LobbyOptions ScenarioOption[]
---@field ScenarioOptions ScenarioOption[]
---@field ModOptions ScenarioOption[]
---@field OnConfirmCb fun(values: table<string, any>)
---@field OnCancelCb fun()
---@field ScenarioFile FileName | false      # the map whose options are shown
---@field GameMods table<string, true>     # the mods whose options are shown
---@field HideDefaults boolean
---@field TitleArea Group
---@field ActionArea Group
---@field Title Text
---@field SearchLabel Text
---@field Search Edit
---@field HideDefaultsToggle Checkbox
---@field LobbyColumn UICustomLobbyOptionColumn
---@field ScenarioColumn UICustomLobbyOptionColumn
---@field ModColumn UICustomLobbyOptionColumn
---@field ScenarioObserver LazyVar
---@field MapButton Button
---@field ModsButton Button
---@field ModsObserver LazyVar
---@field ResetButton Button
---@field SelectButton Button
---@field CancelButton Button
---@field Ready boolean
local CustomLobbyOptionSelect = ClassUI(Group) {

    ---@param self UICustomLobbyOptionSelect
    ---@param parent Control
    ---@param options { scenarioFile: FileName|false, gameMods: table<string,true>, values: table<string,any>, onConfirm: fun(values: table<string,any>), onCancel: fun() }
    __init = function(self, parent, options)
        Group.__init(self, parent, "CustomLobbyOptionSelect")

        self.Trash = TrashBag()
        self.OnConfirmCb = options.onConfirm
        self.OnCancelCb = options.onCancel
        self.ScenarioFile = options.scenarioFile
        self.GameMods = options.gameMods
        self.Ready = false

        -- working copy of the values; the columns read + write this same table
        self.Values = table.copy(options.values or {})

        -- the schema, derived per-column from the selected scenario + mods (reference data)
        self.LobbyOptions = OptionUtil.GetLobbyOptions()
        self.ScenarioOptions = CustomLobbyMapCatalog.LoadOptions(options.scenarioFile)
        self.ModOptions = OptionUtil.GetModOptions(options.gameMods)

        local saved = import("/lua/user/prefs.lua").GetFromCurrentProfile(PrefsKey) or {}
        self.HideDefaults = saved.hideDefaults == true

        self.TitleArea = Group(self, "TitleArea")
        self.ActionArea = Group(self, "ActionArea")

        self.Title = UIUtil.CreateText(self.TitleArea, "<LOC map_sel_0000>Game Options", Style.Size.Hero, Style.Font.Title)

        --#region top filter bar
        self.SearchLabel = UIUtil.CreateText(self, "Search", Style.Size.Body, Style.Font.Body)
        self.SearchLabel:SetColor(Style.Color.TextSecondary)

        self.Search = Controls.CreateSearchBox(self, saved.search or "", "Filter options by name across all three columns.",
            function() self:RefreshColumns() end)

        self.HideDefaultsToggle = UIUtil.CreateCheckbox(self, '/CHECKBOX/', "<LOC lobui_0422>Hide default options", true, 12)
        self.HideDefaultsToggle:SetCheck(self.HideDefaults, true)
        self.HideDefaultsToggle.OnCheck = function(control, checked)
            self.HideDefaults = checked
            self:RefreshColumns()
        end
        Tooltip.AddControlTooltipManual(self.HideDefaultsToggle, "<LOC lobui_0422>Hide default options",
            "Show only the options that have been changed from their default value.")
        --#endregion

        --#region columns
        self.LobbyColumn = CustomLobbyOptionColumn.Create(self, "Lobby", ColContentWidth)
        self.ScenarioColumn = CustomLobbyOptionColumn.Create(self, "Scenario", ColContentWidth)
        self.ModColumn = CustomLobbyOptionColumn.Create(self, "Mods", ColContentWidth)

        self.LobbyColumn:SetData(self.LobbyOptions, self.Values)
        self.ScenarioColumn:SetData(self.ScenarioOptions, self.Values)
        self.ModColumn:SetData(self.ModOptions, self.Values)
        --#endregion

        --#region actions
        self.ResetButton = Controls.CreateDialogButton(self.ActionArea, "<LOC _Reset>Reset",
            function(modifiers) self:ResetToDefaults() end,
            "Reset every option to its default value.")

        self.MapButton = Controls.CreateDialogButton(self.ActionArea, "<LOC customlobby_0002>Change map",
            function(modifiers) CustomLobbyMapSelect.Open(GetFrame(0)) end,
            "Pick a different map. What you changed here stays.")

        self.ModsButton = Controls.CreateDialogButton(self.ActionArea, "Mods",
            function(modifiers) CustomLobbyModSelect.Open(GetFrame(0)) end,
            "Pick the mods. What you changed here stays.")

        self.SelectButton = Controls.CreateDialogButton(self.ActionArea, "<LOC _Ok>OK",
            function(modifiers) self:Confirm() end)

        self.CancelButton = Controls.CreateDialogButton(self.ActionArea, "<LOC _Cancel>Cancel",
            function(modifiers) self.OnCancelCb() end)
        --#endregion

        self.ScenarioObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyLaunchModel.GetSingleton().ScenarioFile, function(fileLazy)
                self:OnScenarioChanged(fileLazy())
            end))
        self.ModsObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyLaunchModel.GetSingleton().GameMods, function(modsLazy)
                self:OnGameModsChanged(modsLazy())
            end))
    end,

    ---@param self UICustomLobbyOptionSelect
    __post_init = function(self)
        self.Width:Set(LayoutHelpers.ScaleNumber(DialogWidth))
        self.Height:Set(LayoutHelpers.ScaleNumber(DialogHeight))

        Layouter(self.TitleArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AtTopIn(self, Pad):Height(TitleHeight):End()
        Layouter(self.ActionArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AtBottomIn(self, Pad):Height(ActionHeight):End()
        Layouter(self.Title):AtHorizontalCenterIn(self.TitleArea):AtVerticalCenterIn(self.TitleArea):End()

        --#region top filter bar
        Layouter(self.SearchLabel):AtLeftIn(self, Pad):AnchorToBottom(self.TitleArea, 10):End()
        Layouter(self.Search):AnchorToRight(self.SearchLabel, 12):AtVerticalCenterIn(self.SearchLabel):Width(216):Height(Controls.SearchHeight):End()
        Layouter(self.HideDefaultsToggle):AnchorToRight(self.Search, 24):AtVerticalCenterIn(self.Search):End()
        --#endregion

        --#region columns
        Layouter(self.LobbyColumn)
            :AtLeftIn(self, Pad):Width(ColTotalWidth)
            :AnchorToBottom(self.Search, 12):AnchorToTop(self.ActionArea, 10)
            :End()
        local function halfHeight()
            return math.floor((self.LobbyColumn.Height() - LayoutHelpers.ScaleNumber(ColGap)) / 2)
        end
        Layouter(self.ScenarioColumn):AnchorToRight(self.LobbyColumn, ColGap):Width(ColTotalWidth):AtTopIn(self.LobbyColumn):End()
        self.ScenarioColumn.Height:Set(halfHeight)
        Layouter(self.ModColumn):AnchorToRight(self.LobbyColumn, ColGap):Width(ColTotalWidth):AtBottomIn(self.LobbyColumn):End()
        self.ModColumn.Height:Set(halfHeight)
        --#endregion

        --#region actions
        Layouter(self.SelectButton):AtRightIn(self.ActionArea):AtVerticalCenterIn(self.ActionArea):End()
        Layouter(self.CancelButton):AnchorToLeft(self.SelectButton, 12):AtVerticalCenterIn(self.ActionArea):End()
        Layouter(self.MapButton):AtLeftIn(self.ActionArea):AtVerticalCenterIn(self.ActionArea):End()
        Layouter(self.ModsButton):AnchorToRight(self.MapButton, 12):AtVerticalCenterIn(self.ActionArea):End()
        Layouter(self.ResetButton):AnchorToRight(self.ModsButton, 12):AtVerticalCenterIn(self.ActionArea):End()
        --#endregion
    end,

    --- Builds the columns' scrollbars + first render. Called by the opener after Popup mounts (the
    --- Grids need a concrete height — three-phase init, /lua/ui/CLAUDE.md § 1).
    ---@param self UICustomLobbyOptionSelect
    Initialize = function(self)
        self.Ready = true
        self.LobbyColumn:Initialize()
        self.ScenarioColumn:Initialize()
        self.ModColumn:Initialize()
        self:RefreshColumns()
    end,

    --- Swaps the options of the previous map for those of a newly picked one, which start at their defaults.
    ---@param self UICustomLobbyOptionSelect
    ---@param scenarioFile FileName | false
    OnScenarioChanged = function(self, scenarioFile)
        if scenarioFile == self.ScenarioFile then
            return
        end
        self.ScenarioFile = scenarioFile
        for _, option in self.ScenarioOptions do
            self.Values[option.key] = nil
        end
        self.ScenarioOptions = CustomLobbyMapCatalog.LoadOptions(scenarioFile)
        self.ScenarioColumn:SetData(self.ScenarioOptions, self.Values)
        self:RefreshColumns()
    end,

    --- Swaps the options of the previous mods for those of the newly picked ones. What a mod that stays was
    --- set to is kept.
    ---@param self UICustomLobbyOptionSelect
    ---@param gameMods table<string, true>
    OnGameModsChanged = function(self, gameMods)
        if gameMods == self.GameMods then
            return
        end
        self.GameMods = gameMods
        local kept = {}
        local options = OptionUtil.GetModOptions(gameMods)
        for _, option in options do
            kept[option.key] = true
        end
        for _, option in self.ModOptions do
            if not kept[option.key] then
                self.Values[option.key] = nil
            end
        end
        self.ModOptions = options
        self.ModColumn:SetData(self.ModOptions, self.Values)
        self:RefreshColumns()
    end,

    --- Re-applies the search + hide-defaults filter to every column.
    ---@param self UICustomLobbyOptionSelect
    RefreshColumns = function(self)
        if not self.Ready then
            return
        end
        local search = string.lower(self.Search:GetText() or "")
        self.LobbyColumn:Refresh(search, self.HideDefaults)
        self.ScenarioColumn:Refresh(search, self.HideDefaults)
        self.ModColumn:Refresh(search, self.HideDefaults)
    end,

    --- Resets every option to its default by clearing the working values in place (the columns
    --- share the table by reference), then re-rendering.
    ---@param self UICustomLobbyOptionSelect
    ResetToDefaults = function(self)
        for key in self.Values do
            self.Values[key] = nil
        end
        -- a reset confirmed with OK also unreadies everyone (Story L84)
        self.WasReset = true
        self:RefreshColumns()
    end,

    --- Persists the search + hide-defaults filter for next time. Called once on close (not per
    --- interaction — `SetToCurrentProfile` writes the profile, too costly to fire per keystroke).
    ---@param self UICustomLobbyOptionSelect
    SavePrefs = function(self)
        import("/lua/user/prefs.lua").SetToCurrentProfile(PrefsKey, {
            hideDefaults = self.HideDefaults,
            search = self.Search:GetText() or "",
        })
    end,

    --- Commits the complete value set (defaults seeded for every untouched option) via the opener.
    ---@param self UICustomLobbyOptionSelect
    Confirm = function(self)
        local all = ConcatOptions(self.LobbyOptions, self.ScenarioOptions, self.ModOptions)
        self.OnConfirmCb(OptionUtil.SeedDefaults(all, self.Values), self.WasReset and true or false)
    end,

    ---@param self UICustomLobbyOptionSelect
    OnDestroy = function(self)
        self:SavePrefs()
        self.Trash:Destroy()
    end,
}

-------------------------------------------------------------------------------
--#region Singleton + open / close

local Handle = CustomLobbyDialog.CreateHandle()

--- Opens the options dialog over `parent`, seeded from the launch model's scenario / mods /
--- option values. Confirming routes the new values through the host-authoritative
--- `RequestSetGameOptions` intent (game options are synced). Replaces any dialog already open.
---@param parent? Control
function Open(parent)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    Handle:Open(parent, function(frame, close)
        return CustomLobbyOptionSelect(frame, {
            scenarioFile = launch.ScenarioFile(),
            gameMods = launch.GameMods(),
            values = launch.GameOptions(),
            onConfirm = function(values, wasReset)
                CustomLobbyController.RequestSetGameOptions(values, wasReset)
                close()
            end,
            onCancel = close,
        })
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
