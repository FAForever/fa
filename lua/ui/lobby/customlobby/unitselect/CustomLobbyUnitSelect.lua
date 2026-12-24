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

-- The unit-restriction dialog: the custom-lobby rebuild of the legacy UnitsManager, laid out as
--   * a box with the few essential restriction **presets** on top (a tech level, a kind of unit, a faction),
--     which restrict by category for everyone;
--   * a row of **filters**: a search, the factions, the kinds and the tech levels, as in FAF's unit database;
--   * the **units**, sorted and drawn as in that database (`CustomLobbyUnitBoard`), each to be restricted
--     on its own, and after them the commanders' upgrades, which the database has on its unit cards. What nobody
--     can build, by itself or through a preset, is black and white.
--
-- It is a transient `Popup`, NOT a model component: it owns a *working selection* (a set of keys)
-- and on OK hands the **array of keys** to `onConfirm`. A key is either a preset key
-- (UnitsRestrictions) or a raw unit blueprint id — the sim expands both at launch (a non-preset key
-- is treated as a custom category/id expression — see simInit.lua). `Open` routes the result through
-- the host-authoritative `RequestSetRestrictions` intent (synced via the launch model's
-- `Restrictions`). `editable = false` → read-only (tiles can't toggle; OK / Clear hidden).
--
-- The unit blueprints come from `CustomLobbyUnitCatalog` (reference data, streamed in by
-- `UnitsAnalyzer` for the lobby's sim mods). The lobby loads them ahead; whoever is faster sees how far that is.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")
local Mods = import("/lua/mods.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Factions = import("/lua/factions.lua").Factions

local UnitsRestrictions = import("/lua/ui/lobby/unitsrestrictions.lua")
local UnitsAnalyzer = import("/lua/ui/lobby/unitsanalyzer.lua")
local CustomLobbyUnitCatalog = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitcatalog.lua")
local CustomLobbyUnitBoard = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitboard.lua")
local CustomLobbyUnitCategories = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitcategories.lua")
local CustomLobbyUnitStats = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitstats.lua")
local CustomLobbyUnitHover = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunithover.lua")
local CustomLobbyUnitCompare = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitcompare.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyView = import("/lua/ui/lobby/customlobby/customlobbyview.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor


-- as large as the lobby's window allows, up to where the units need no more; at least for its 1024x768 floor
local DialogWidth, DialogMaxWidth = 960, 1560
local DialogHeight, DialogMaxHeight = 710, 1080
local ScreenMargin = 32
local Pad = 12
local TitleHeight = 32
local FiltersHeight = 32
local FilterGap = 4
local FilterGroupGap = 16
local SearchWidth = 180
local ActionHeight = 44
local BoardGutter = 20       -- the same beside the units
local ProgressWidth, ProgressHeight = 280, 4
local SearchDelay = 0.15     -- the units wait this long for the next letter

local DimColor = Style.Color.TextSecondary

--- Where on a commander an upgrade goes, in the order of the unit cards.
---@type { Slot: string, Label: UnlocalizedString }[]
local UpgradePlaces = {
    { Slot = 'RIGHT', Label = "<LOC customlobby_0106>Right arm" },
    { Slot = 'BACK', Label = "<LOC customlobby_0107>Back" },
    { Slot = 'LEFT', Label = "<LOC customlobby_0108>Left arm" },
    { Slot = 'OTHER', Label = "<LOC customlobby_0109>Other" },
}
local KnownSlots = { RIGHT = true, BACK = true, LEFT = true }

--- The presets the dialog offers, in groups: by tech level, by kind of unit, and by faction. The game has many more for
--- single kinds of units (`UnitsRestrictions`); those units can be picked one by one.
local PresetGroups = {
    { 'T1', 'T2', 'T3', 'T4' },
    { 'LAND', 'AIR', 'NAVAL', 'BASE' },
    { 'UEF', 'CYBRAN', 'AEON', 'SERAPHIM' },
}

-- the presets' tiles, in their box beside its title
local TileSize = 28
local TileGap = 1
local PresetGroupGap = 11        -- with a line in the middle
local PresetPad = 8
local PresetTitleWidth = 134
local TileIconInset = 3
local TileIconDim = 0.7          -- of what isn't selected
local TileIdle = Style.Color.IconGround  -- the icons are white

--- One preset's tile: its icon, with an outline while it is selected. Clicking toggles the restriction (when editable).
--- The owner wires `OnToggle`.
---@class UICustomLobbyIconTile : Group
---@field Editable boolean
---@field Selected boolean
---@field Hovered boolean
---@field OnToggle? fun(selected: boolean)
---@field Edge Bitmap
---@field Bg Bitmap
---@field Icon Bitmap
local IconTile = ClassUI(Group) {

    ---@param self UICustomLobbyIconTile
    ---@param parent Control
    ---@param texture FileName
    ---@param selected boolean
    ---@param editable boolean
    __init = function(self, parent, texture, selected, editable)
        Group.__init(self, parent, "CustomLobbyIconTile")

        self.Editable = editable
        self.Selected = selected and true or false
        self.Hovered = false

        self.Edge = Bitmap(self)
        self.Edge:SetSolidColor(Style.Color.Accent)
        self.Edge:DisableHitTest()
        self.Bg = Bitmap(self)
        self.Icon = Bitmap(self)
        if texture then
            -- some reach to the texture's edge, which the engine leaves out otherwise
            self.Icon:SetTexture(texture, 0)
        end
        self.Icon:DisableHitTest()

        self.Bg.HandleEvent = function(control, event)
            if event.Type == 'MouseEnter' or event.Type == 'MouseExit' then
                self.Hovered = event.Type == 'MouseEnter'
                self:ApplyVisual()
                return true
            elseif event.Type == 'ButtonPress' and self.Editable then
                self.Selected = not self.Selected
                self:ApplyVisual()
                if self.OnToggle then self.OnToggle(self.Selected) end
                return true
            end
            return false
        end
    end,

    ---@param self UICustomLobbyIconTile
    __post_init = function(self)
        Layouter(self.Edge):Fill(self):Over(self, 1):End()
        Layouter(self.Bg):AtLeftIn(self, 1):AtRightIn(self, 1):AtTopIn(self, 1):AtBottomIn(self, 1):Over(self, 2):End()
        Layouter(self.Icon):AtCenterIn(self):Width(TileSize - 2 * TileIconInset):Height(TileSize - 2 * TileIconInset):Over(self, 3):End()
        self:ApplyVisual()
    end,

    ---@param self UICustomLobbyIconTile
    ApplyVisual = function(self)
        self.Edge:SetAlpha(self.Selected and 1.0 or 0.0)
        self.Bg:SetSolidColor(self.Selected and Style.Color.Selected or self.Hovered and Style.Color.RowHover or TileIdle)
        self.Icon:SetAlpha((self.Selected or self.Hovered) and 1.0 or TileIconDim)
    end,

    --- Sets the selected state without firing `OnToggle` (initial paint + Clear).
    ---@param self UICustomLobbyIconTile
    ---@param selected boolean
    SetSelected = function(self, selected)
        self.Selected = selected and true or false
        self:ApplyVisual()
    end,
}

--- The faction's coloured sign, or nil for one the game doesn't have.
---@param name string
---@return FileName | nil
local function FactionSign(name)
    for _, faction in Factions do
        if string.upper(faction.Category) == name then
            return faction.SmallIcon
        end
    end
end

---@class UICustomLobbyUnitSelect : Group
---@field Trash TrashBag
---@field Editable boolean
---@field ActiveMods table[]
---@field Selection table<string, true>
---@field OnConfirmCb fun(keys: string[])
---@field OnCancelCb fun()
---@field Ready boolean
---@field PresetTiles table<string, UICustomLobbyIconTile>
---@field Compared UICustomLobbyComparedUnit[]
---@field CompareButton Button
---@field Factions UICustomLobbyFaction[]
---@field Covered table<string, table<string, true>>    # the units and upgrades each preset looked at so far takes away
---@field TitleArea Group
---@field PresetArea Group
---@field FiltersArea Group
---@field UnitArea Group
---@field ActionArea Group
---@field Title Text
---@field Stats Text
---@field PresetFrame UICustomLobbyBox
---@field PresetLabel Text
---@field Board UICustomLobbyUnitBoard
---@field Search Edit
---@field SearchThread thread | false
---@field Filters UICustomLobbyPlateButton[]
---@field SearchHint Text
---@field Wanted { Faction: table<string, true>, Kind: table<string, true>, Tech: table<string, true> }
---@field Units { Unit: table, Text: string }[]         # what the board can show, with what the search looks through
---@field Presets { Unit: table, Text: string }[]    # SACUs that come with their upgrades
---@field Upgrades { Unit: table, Text: string }[]
---@field UnitScrollbar Scrollbar | false
---@field ProgressLabel Text
---@field ProgressCount Text
---@field ProgressTrack Bitmap
---@field ProgressBar Bitmap
---@field ProgressShare LazyVar<number>
---@field SelectButton Button
---@field CancelButton Button
---@field ClearButton Button
---@field FactionsObserver LazyVar
---@field ProgressObserver LazyVar
local CustomLobbyUnitSelect = ClassUI(Group) {

    ---@param self UICustomLobbyUnitSelect
    ---@param parent Control
    ---@param options { initial: string[], editable: boolean, activeMods: table[], onConfirm: fun(keys: string[]), onCancel: fun() }
    __init = function(self, parent, options)
        Group.__init(self, parent, "CustomLobbyUnitSelect")

        self.Trash = TrashBag()
        self.OnConfirmCb = options.onConfirm
        self.OnCancelCb = options.onCancel
        self.Editable = options.editable ~= false
        self.ActiveMods = options.activeMods or {}
        self.Ready = false
        self.PresetTiles = {}
        self.Compared = {}
        self.Factions = {}
        self.Units = {}
        self.Presets = {}
        self.Upgrades = {}
        self.Filters = {}
        self.Wanted = { Faction = {}, Kind = {}, Tech = {} }
        self.SearchThread = false
        self.Covered = {}
        self.UnitScrollbar = false

        -- working selection: a set built from the initial key array
        self.Selection = {}
        for _, key in (options.initial or {}) do
            self.Selection[key] = true
        end

        -- areas
        self.TitleArea = Group(self, "TitleArea")
        self.PresetArea = Group(self, "PresetArea")
        self.FiltersArea = Group(self, "FiltersArea")
        self.UnitArea = Group(self, "UnitArea")
        self.ActionArea = Group(self, "ActionArea")

        self.Title = UIUtil.CreateText(self.TitleArea, "<LOC lobui_0332>Unit Manager", Style.Size.Hero, Style.Font.Title)
        self.Title:DisableHitTest()
        self.Stats = UIUtil.CreateText(self.TitleArea, "", Style.Size.Label, Style.Font.Body)
        self.Stats:SetColor(DimColor)
        self.Stats:DisableHitTest()

        self.PresetFrame = Style.Frame(self.PresetArea, 'well', 0, 0)
        self.PresetLabel = UIUtil.CreateText(self.PresetArea, "<LOC lobui_0424>Presets", Style.Size.Body, Style.Font.Title)
        self.PresetLabel:SetColor(DimColor)
        self.PresetLabel:DisableHitTest()
        self.Board = CustomLobbyUnitBoard.Create(self.UnitArea, {
            LookOf = function(bp) return self:IsRestricted(bp), self:IsCompared(bp.Key or bp.ID) end,
            TextureOf = function(bp) return UnitsAnalyzer.GetImagePath(bp, bp.Faction) end,
            OnClick = function(bp)
                -- what a preset takes away is not there to be restricted once more
                if self.Editable and not self:IsCovered(bp) then
                    self:ToggleKey(bp.ID, not self.Selection[bp.ID])
                end
            end,
            OnMark = function(bp) self:ToggleCompared(bp) end,
            OnHover = function(bp, tile)
                CustomLobbyUnitHover.Show(tile, UnitsAnalyzer.GetImagePath(bp, bp.Faction), function() return self:Describe(bp) end)
            end,
            OnHoverEnd = function() CustomLobbyUnitHover.Hide() end,
        })
        self.Search = Controls.CreateSearchBox(self.FiltersArea, "", "Shows only the units with this in their name or description.",
            function()
                self.SearchHint:SetAlpha(self.Search:GetText() == "" and 1.0 or 0.0)
                self:FilterSoon()
            end)
        self.SearchHint = UIUtil.CreateText(self.FiltersArea, "<LOC customlobby_0033>Search", Style.Size.Label, Style.Font.Body)
        self.SearchHint:SetColor(Style.Color.TextFaint)
        self.SearchHint:DisableHitTest()

        self:CreateProgress()

        --#region actions
        self.SelectButton = Controls.CreateDialogButton(self.ActionArea, "<LOC _Ok>OK",
            function() self:Confirm() end)
        self.CancelButton = Controls.CreateDialogButton(self.ActionArea,
            self.Editable and "<LOC _Cancel>Cancel" or "<LOC _Close>Close",
            function() self.OnCancelCb() end)
        self.ClearButton = Controls.CreateDialogButton(self.ActionArea, "Clear",
            function() self:ClearSelection() end,
            "Remove every unit restriction.")
        self.CompareButton = Controls.CreateDialogButton(self.ActionArea, "Compare",
            function() self:OpenComparison() end,
            "Show the units you marked with a right-click next to each other.")

        if not self.Editable then
            self.SelectButton:Hide()
            self.ClearButton:Hide()
        end
        --#endregion

        -- react to the catalog streaming in (gated by Ready so the immediate fire on creation —
        -- e.g. when already loaded from a previous open — doesn't build grids before we're sized)
        self.FactionsObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyUnitCatalog.GetFactionsVar(), function(factionsLazy)
                local factions = factionsLazy()
                if self.Ready and table.getn(factions) > 0 then
                    self:OnFactionsLoaded(factions)
                end
            end))
        self.ProgressObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyUnitCatalog.GetProgressVar(), function(progressLazy)
                local progress = progressLazy()
                local share = progress.Total > 0 and math.min(1, progress.Done / progress.Total) or 0
                self.ProgressShare:Set(share)
                self.ProgressCount:SetText(progress.Total > 0
                    and LOCF("<LOC customlobby_0104>%s of %s files, %s%%", progress.Done, progress.Total, math.floor(share * 100)) or "")
            end))
    end,

    --- What shows in the units' place while they load: a bar and how many files are read.
    ---@param self UICustomLobbyUnitSelect
    CreateProgress = function(self)
        self.ProgressShare = self.Trash:Add(LazyVarCreate(0))
        self.ProgressLabel = UIUtil.CreateText(self.UnitArea, "<LOC customlobby_0105>Reading the unit data", Style.Size.Subtitle, Style.Font.Title)
        self.ProgressLabel:SetColor(Style.Color.TextBody)
        self.ProgressCount = UIUtil.CreateText(self.UnitArea, "", Style.Size.Small, Style.Font.Body)
        self.ProgressCount:SetColor(DimColor)
        self.ProgressTrack = Bitmap(self.UnitArea)
        self.ProgressTrack:SetSolidColor(Style.Color.Border)
        self.ProgressBar = Bitmap(self.UnitArea)
        self.ProgressBar:SetSolidColor(Style.Color.Accent)
        for _, part in { self.ProgressLabel, self.ProgressCount, self.ProgressTrack, self.ProgressBar } do
            part:DisableHitTest()
        end
    end,

    ---@param self UICustomLobbyUnitSelect
    LayoutProgress = function(self)
        Layouter(self.ProgressTrack):AtCenterIn(self.UnitArea):Width(ProgressWidth):Height(ProgressHeight):Over(self.Board, 10):End()
        Layouter(self.ProgressBar):AtLeftIn(self.ProgressTrack):AtTopIn(self.ProgressTrack):Height(ProgressHeight):Over(self.Board, 11):End()
        local track, share = self.ProgressTrack, self.ProgressShare
        self.ProgressBar.Width:Set(function() return math.floor(track.Width() * share()) end)
        Layouter(self.ProgressLabel):AtHorizontalCenterIn(self.ProgressTrack):AnchorToTop(self.ProgressTrack, 10):Over(self.Board, 10):End()
        Layouter(self.ProgressCount):AtHorizontalCenterIn(self.ProgressTrack):AnchorToBottom(self.ProgressTrack, 8):Over(self.Board, 10):End()
    end,

    ---@param self UICustomLobbyUnitSelect
    ---@param shown boolean
    ShowProgress = function(self, shown)
        for _, part in { self.ProgressLabel, self.ProgressCount, self.ProgressTrack, self.ProgressBar } do
            part:SetHidden(not shown)
        end
    end,

    ---@param self UICustomLobbyUnitSelect
    __post_init = function(self)
        local frame, scale = GetFrame(0), LayoutHelpers.ScaleNumber
        self.Width:Set(math.max(scale(DialogWidth), math.min(scale(CustomLobbyView.Pick(CustomLobbyView.CompactWidth, DialogMaxWidth)), frame.Width() - scale(2 * ScreenMargin))))
        self.Height:Set(math.max(scale(DialogHeight), math.min(scale(CustomLobbyView.Pick(CustomLobbyView.CompactHeight, DialogMaxHeight)), frame.Height() - scale(2 * ScreenMargin))))

        Layouter(self.TitleArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AtTopIn(self, Pad):Height(TitleHeight):End()
        Layouter(self.PresetArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AnchorToBottom(self.TitleArea, Pad):End()
        self:PlacePresets()
        Layouter(self.FiltersArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AnchorToBottom(self.PresetArea, Pad):Height(FiltersHeight):End()
        Layouter(self.Search):AtLeftIn(self.FiltersArea, Controls.SearchInset):AtVerticalCenterIn(self.FiltersArea):Width(SearchWidth):End()
        Layouter(self.SearchHint):AtLeftIn(self.Search):AtVerticalCenterIn(self.Search):Over(self.Search, 2):End()
        Layouter(self.ActionArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AtBottomIn(self, Pad):Height(ActionHeight):End()
        Layouter(self.UnitArea)
            :AtLeftIn(self, Pad):AtRightIn(self, Pad)
            :AnchorToBottom(self.FiltersArea, Pad):AnchorToTop(self.ActionArea, Pad)
            :End()

        Layouter(self.Title):AtLeftIn(self.TitleArea):AtVerticalCenterIn(self.TitleArea):End()
        Layouter(self.Stats):AtRightIn(self.TitleArea):AtVerticalCenterIn(self.TitleArea):End()

        Layouter(self.PresetLabel):AtLeftIn(self.PresetArea, PresetPad + 4):AtTopIn(self.PresetArea, PresetPad + 4):Over(self.PresetArea, 2):End()

        Layouter(self.Board):AtLeftIn(self.UnitArea):AtTopIn(self.UnitArea):AtBottomIn(self.UnitArea):AtRightIn(self.UnitArea, BoardGutter):End()
        self:LayoutProgress()

        -- one row: Clear on the left, the Cancel / OK pair on the right
        Layouter(self.ClearButton):AtLeftIn(self.ActionArea):AtVerticalCenterIn(self.ActionArea):End()
        if self.Editable then
            Layouter(self.CompareButton):AnchorToRight(self.ClearButton, 12):AtVerticalCenterIn(self.ActionArea):End()
        else
            Layouter(self.CompareButton):AtLeftIn(self.ActionArea):AtVerticalCenterIn(self.ActionArea):End()
        end
        Layouter(self.SelectButton):AtRightIn(self.ActionArea):AtVerticalCenterIn(self.ActionArea):End()
        Layouter(self.CancelButton):AnchorToLeft(self.SelectButton, 12):AtVerticalCenterIn(self.SelectButton):End()
    end,

    --- Three-phase init: the opener calls this after Popup mounts + centres the dialog (the board
    --- needs its size). Kicks off the blueprint load, and renders the factions if they're already cached.
    ---@param self UICustomLobbyUnitSelect
    Initialize = function(self)
        self.Ready = true

        if not self.UnitScrollbar then
            self.UnitScrollbar = UIUtil.CreateVertScrollbarFor(self.Board)
        end

        CustomLobbyUnitCatalog.EnsureLoaded(self.ActiveMods)
        if CustomLobbyUnitCatalog.IsLoaded() then
            self:OnFactionsLoaded(CustomLobbyUnitCatalog.GetFactions())
        else
            self:ShowProgress(true)
        end

        self:UpdateStats()
        self:UpdatePresetLabel()
        self:UpdateCompareButton()
    end,

    ---------------------------------------------------------------------------
    --#region Presets

    --- Puts the presets into their box, group after group with a line between, over as many rows as it takes. Sets the
    --- height of the box.
    ---@param self UICustomLobbyUnitSelect
    PlacePresets = function(self)
        local presets = UnitsRestrictions.GetPresetsData()
        local groups, offered = {}, {}
        local function addGroup(keys)
            local group = {}
            for _, key in keys do
                if presets[key] and presets[key].name then
                    table.insert(group, presets[key])
                    offered[key] = true
                end
            end
            if group[1] then
                table.insert(groups, group)
            end
        end
        for _, keys in PresetGroups do
            addGroup(keys)
        end
        -- one of the others can come with a saved setup, and has to be there to be taken back
        local others = {}
        for _, key in UnitsRestrictions.GetPresetsOrder() do
            if self.Selection[key] and not offered[key] then
                table.insert(others, key)
            end
        end
        addGroup(others)

        local left = PresetPad + PresetTitleWidth
        -- the areas have no place yet, the dialog has its width
        local right = self.Width() / LayoutHelpers.ScaleNumber(1000) * 1000 - 2 * Pad - PresetPad
        local x, row = left, 0
        local function wrap(width)
            if x + width > right and x > left then
                x, row = left, row + 1
                return true
            end
        end
        for index, group in groups do
            -- a group stays together if it doesn't need a row of its own
            local width = table.getn(group) * (TileSize + TileGap) - TileGap
            if group[1] and index > 1 then
                x = x + PresetGroupGap - TileGap
                if not wrap(math.min(width, (right - left) / 3)) then
                    local line = Style.Divider(self.PresetArea)
                    Layouter(line)
                        :AtLeftIn(self.PresetArea, x - (PresetGroupGap + 1) / 2):AtTopIn(self.PresetArea, PresetPad + row * (TileSize + TileGap) + 4)
                        :Width(1):Height(TileSize - 8):Over(self.PresetArea, 2)
                        :End()
                end
            end
            for _, preset in group do
                wrap(TileSize)
                Layouter(self:CreatePresetTile(preset))
                    :AtLeftIn(self.PresetArea, x):AtTopIn(self.PresetArea, PresetPad + row * (TileSize + TileGap))
                    :Width(TileSize):Height(TileSize):Over(self.PresetArea, 2)
                    :End()
                x = x + TileSize + TileGap
            end
        end
        LayoutHelpers.SetHeight(self.PresetArea, 2 * PresetPad + (row + 1) * (TileSize + TileGap) - TileGap)
    end,

    --- Builds a preset's tile, wired to the working selection.
    ---@param self UICustomLobbyUnitSelect
    ---@param preset table
    ---@return UICustomLobbyIconTile
    CreatePresetTile = function(self, preset)
        local key = preset.key
        local tile = IconTile(self.PresetArea, preset.Icon, self.Selection[key] == true, self.Editable)
        tile.OnToggle = function(selected) self:ToggleKey(key, selected) end
        if preset.tooltip then
            Tooltip.AddControlTooltipManual(tile.Bg, LOC(preset.name) or key, LOC(preset.tooltip) or "")
        end
        self.PresetTiles[key] = tile
        return tile
    end,

    --#endregion

    ---------------------------------------------------------------------------
    --#region Filters + units

    --- The catalog finished loading: takes what the board shows out of it, and builds the filters.
    ---@param self UICustomLobbyUnitSelect
    ---@param factions UICustomLobbyFaction[]
    OnFactionsLoaded = function(self, factions)
        self.Factions = factions
        self:ShowProgress(false)

        self.Covered = {}
        self.Units, self.Presets, self.Upgrades = {}, {}, {}
        for _, faction in factions do
            for _, bp in faction.Blueprints do
                local name = LOC(bp.Type == 'UPGRADE' and bp.Name or bp.General.UnitName) or ""
                local entry = { Unit = bp, Text = string.lower(bp.ID .. " " .. name .. " " .. (LOC(bp.Description) or "")
                    .. " " .. (bp.Description or "") .. " " .. bp.Faction) }
                if bp.Type == 'UPGRADE' then
                    table.insert(self.Upgrades, entry)
                elseif bp.CategoriesHash.ISPREENHANCEDUNIT then
                    table.insert(self.Presets, entry)
                elseif CustomLobbyUnitCategories.IsShown(bp) then
                    table.insert(self.Units, entry)
                end
            end
        end
        for _, list in { self.Units, self.Presets, self.Upgrades } do
            table.sort(list, function(a, b) return (a.Unit.Key or a.Unit.ID) < (b.Unit.Key or b.Unit.ID) end)
        end
        self:BuildFilters()
        self:ApplyFilters()
    end,

    --- Creates the filters beside the search: the factions there are, the kinds and the tech levels. None of a group
    --- lit means all of it, as in the database.
    ---@param self UICustomLobbyUnitSelect
    BuildFilters = function(self)
        for _, button in self.Filters do
            button:Destroy()
        end
        self.Filters = {}

        local previous = self.Search
        local function add(group, value, options, width, gap)
            options.Toggle = true
            options.IsIdle = function() return table.empty(self.Wanted[group]) end
            options.OnClick = function(_, active)
                self.Wanted[group][value] = active or nil
                for _, button in self.Filters do
                    button:ApplyVisual()
                end
                self:ApplyFilters()
            end
            local button = Controls.CreatePlateButton(self.FiltersArea, options)
            button:SetActive(self.Wanted[group][value] == true)
            Layouter(button):AnchorToRight(previous, gap):AtVerticalCenterIn(self.FiltersArea):Width(width):Height(FiltersHeight):End()
            table.insert(self.Filters, button)
            previous = button
        end

        local names = {}
        for _, faction in self.Factions do
            table.insert(names, faction.Name)
        end
        table.sort(names, function(a, b)
            return CustomLobbyUnitCategories.OrderOfFaction(a) < CustomLobbyUnitCategories.OrderOfFaction(b)
        end)
        for index, name in names do
            local sign = FactionSign(name)
            add('Faction', name, { Icon = sign, Label = not sign and name or nil }, sign and FiltersHeight or 80,
                index == 1 and FilterGroupGap or FilterGap)
        end
        for index, kind in CustomLobbyUnitCategories.KindOrder do
            add('Kind', kind, { Label = kind }, 58, index == 1 and FilterGroupGap or FilterGap)
        end
        for index, tech in CustomLobbyUnitCategories.TechOrder do
            add('Tech', tech, { Label = tech }, 44, index == 1 and FilterGroupGap or FilterGap)
        end
    end,

    --- Filters once the player stops typing: the board is a lot to move for every letter.
    ---@param self UICustomLobbyUnitSelect
    FilterSoon = function(self)
        if self.SearchThread then
            KillThread(self.SearchThread)
        end
        self.SearchThread = self.Trash:Add(ForkThread(function()
            WaitSeconds(SearchDelay)
            self.SearchThread = false
            self:ApplyFilters()
        end))
    end,

    --- Shows the units that pass the filters.
    ---@param self UICustomLobbyUnitSelect
    ApplyFilters = function(self)
        if not self.Units[1] then
            return
        end
        CustomLobbyUnitHover.Hide()
        local wanted = self.Wanted
        local search = string.lower(self.Search:GetText())
        local function passes(entry)
            local bp = entry.Unit
            return (table.empty(wanted.Faction) or wanted.Faction[bp.Faction])
                and (search == "" or string.find(entry.Text, search, 1, true))
        end

        local function passesAsUnit(entry)
            local bp = entry.Unit
            return passes(entry) and (table.empty(wanted.Kind) or wanted.Kind[CustomLobbyUnitCategories.KindOf(bp)])
                and (table.empty(wanted.Tech) or wanted.Tech[CustomLobbyUnitCategories.TechOf(bp)])
        end

        local units = {}
        for _, entry in self.Units do
            if passesAsUnit(entry) then
                table.insert(units, entry.Unit)
            end
        end

        -- what the database doesn't list comes after it, in boxes like its own
        local extra = {}
        ---@param tiers { Label?: UnlocalizedString, Accepts: fun(entry: table): any }[]
        local function addExtra(name, entries, tiers)
            local section = { Name = name, Tiers = {} }
            for _, tier in ipairs(tiers) do
                local rows = {}
                for _, entry in entries do
                    local bp = entry.Unit
                    if tier.Accepts(entry) then
                        rows[bp.Faction] = rows[bp.Faction] or {}
                        table.insert(rows[bp.Faction], bp)
                    end
                end
                if not table.empty(rows) then
                    table.insert(section.Tiers, { Tech = '', Label = tier.Label, Rows = rows })
                end
            end
            if section.Tiers[1] then
                table.insert(extra, section)
            end
        end
        addExtra("SACU presets", self.Presets, { { Accepts = passesAsUnit } })
        -- an upgrade is no kind of unit and has no tech, so those filters leave none
        if table.empty(wanted.Kind) and table.empty(wanted.Tech) then
            for _, commander in { { 'COMMAND', "Upgrades - ACU" }, { 'SUBCOMMANDER', "Upgrades - SACU" } } do
                local category = commander[1]
                local tiers = {}
                for index, place in ipairs(UpgradePlaces) do
                    local slot = place.Slot     -- a loop's own variables are shared by its closures
                    tiers[index] = { Label = place.Label, Accepts = function(entry)
                        return entry.Unit.CategoriesHash[category] and passes(entry)
                            and (KnownSlots[entry.Unit.Slot] and entry.Unit.Slot or 'OTHER') == slot
                    end }
                end
                addExtra(commander[2], self.Upgrades, tiers)
            end
        end

        self.Board:SetSections(CustomLobbyUnitCategories.BuildSections(units), extra)
        self:UpdateScrollbar(self.Board, self.UnitScrollbar)
    end,

    --#endregion

    ---------------------------------------------------------------------------
    --#region Comparison

    ---@param self UICustomLobbyUnitSelect
    ---@param key string
    ---@return boolean
    IsCompared = function(self, key)
        for _, unit in self.Compared do
            if unit.Id == key then
                return true
            end
        end
        return false
    end,

    --- Takes a unit out of the comparison. False if it isn't part of it.
    ---@param self UICustomLobbyUnitSelect
    ---@param key string
    ---@return boolean
    RemoveCompared = function(self, key)
        for index, unit in self.Compared do
            if unit.Id == key then
                table.remove(self.Compared, index)
                self.Board:Repaint()
                self:UpdateCompareButton()
                return true
            end
        end
        return false
    end,

    ---@param self UICustomLobbyUnitSelect
    ---@param bp table
    ---@return UICustomLobbyUnitDescription
    Describe = function(self, bp)
        return CustomLobbyUnitStats.Describe(bp, CustomLobbyUnitCatalog.GetProjectiles())
    end,

    --- Marks a unit for the comparison, or takes it out again.
    ---@param self UICustomLobbyUnitSelect
    ---@param bp table
    ToggleCompared = function(self, bp)
        -- an upgrade is restricted by its name, which several units may share; `Key` is its own
        local key = bp.Key or bp.ID
        if not self:RemoveCompared(key) then
            table.insert(self.Compared, { Id = key, Icon = UnitsAnalyzer.GetImagePath(bp, bp.Faction), Description = self:Describe(bp) })
            self.Board:Repaint()
            self:UpdateCompareButton()
        end
    end,

    ---@param self UICustomLobbyUnitSelect
    OpenComparison = function(self)
        CustomLobbyUnitHover.Hide()
        CustomLobbyUnitCompare.Open(GetFrame(0), self.Compared, function(key) self:RemoveCompared(key) end)
    end,

    ---@param self UICustomLobbyUnitSelect
    UpdateCompareButton = function(self)
        local count = table.getn(self.Compared)
        self.CompareButton.label:SetText(count > 0 and ("Compare (" .. count .. ")") or "Compare")
        if count > 0 then
            self.CompareButton:Enable()
        else
            self.CompareButton:Disable()
        end
    end,

    --#endregion

    ---------------------------------------------------------------------------
    --#region Selection

    --- What a preset takes away, by blueprint: worked out once, as the simulation does at launch (simInit.lua).
    ---@param self UICustomLobbyUnitSelect
    ---@param key string
    ---@return table<string, true>
    CoveredBy = function(self, key)
        local covered = self.Covered[key]
        if covered then
            return covered
        end
        covered = {}
        self.Covered[key] = covered
        local preset = UnitsRestrictions.GetPresetsData()[key]
        for _, list in { self.Units, self.Presets } do
            for _, entry in list do
                if preset.categories and UnitsAnalyzer.Contains(entry.Unit, preset.categories) then
                    covered[entry.Unit.ID] = true
                end
            end
        end
        for _, enhancement in preset.enhancements or {} do
            covered[enhancement] = true
        end
        return covered
    end,

    --- Whether a selected preset takes the unit or upgrade away.
    ---@param self UICustomLobbyUnitSelect
    ---@param bp table
    ---@return boolean
    IsCovered = function(self, bp)
        local presets = UnitsRestrictions.GetPresetsData()
        for key in self.Selection do
            if presets[key] and self:CoveredBy(key)[bp.ID] then
                return true
            end
        end
        return false
    end,

    ---@param self UICustomLobbyUnitSelect
    ---@param bp table
    ---@return boolean
    IsRestricted = function(self, bp)
        return self.Selection[bp.ID] == true or self:IsCovered(bp)
    end,

    --- Adds or removes a key (preset key or unit id) from the working selection and refreshes the
    --- stats and the tiles.
    ---@param self UICustomLobbyUnitSelect
    ---@param key string
    ---@param selected boolean
    ToggleKey = function(self, key, selected)
        if selected then
            self.Selection[key] = true
        else
            self.Selection[key] = nil
        end
        if self.PresetTiles[key] then self.PresetTiles[key]:SetSelected(selected) end
        self.Board:Repaint()
        self:UpdateStats()
        self:UpdatePresetLabel()
    end,

    --- Clears the whole working selection and unlights every tile.
    ---@param self UICustomLobbyUnitSelect
    ClearSelection = function(self)
        self.Selection = {}
        for _, tile in self.PresetTiles do tile:SetSelected(false) end
        self.Board:Repaint()
        self:UpdateStats()
        self:UpdatePresetLabel()
    end,

    --- Updates the "N restrictions" stat (total selected keys).
    ---@param self UICustomLobbyUnitSelect
    UpdateStats = function(self)
        local count = table.getsize(self.Selection)
        if count == 0 then
            self.Stats:SetText("No restrictions")
        elseif count == 1 then
            self.Stats:SetText("1 restriction")
        else
            self.Stats:SetText(count .. " restrictions")
        end
    end,

    --- Updates the presets' title with the count of selected presets.
    ---@param self UICustomLobbyUnitSelect
    UpdatePresetLabel = function(self)
        local presets = UnitsRestrictions.GetPresetsData()
        local count = 0
        for key in self.Selection do
            if presets[key] then
                count = count + 1
            end
        end
        self.PresetLabel:SetText(LOC("<LOC lobui_0424>Presets") .. (count > 0 and " (" .. count .. ")" or ""))
    end,

    --- Shows a grid's scrollbar only when it actually overflows.
    ---@param self UICustomLobbyUnitSelect
    ---@param grid UICustomLobbyUnitBoard
    ---@param scrollbar Scrollbar | false
    UpdateScrollbar = function(self, grid, scrollbar)
        if not scrollbar then
            return
        end
        if grid:IsScrollable("Vert") then
            scrollbar:Show()
        else
            scrollbar:Hide()
        end
    end,

    --- Commits the working selection (as a key array) via the opener's callback.
    ---@param self UICustomLobbyUnitSelect
    Confirm = function(self)
        local keys = {}
        for key in self.Selection do
            table.insert(keys, key)
        end
        self.OnConfirmCb(keys)
    end,

    --#endregion

    ---@param self UICustomLobbyUnitSelect
    OnDestroy = function(self)
        CustomLobbyUnitHover.Hide()
        CustomLobbyUnitCompare.Close()
        self.Trash:Destroy()
    end,
}

-------------------------------------------------------------------------------
--#region Singleton + open / close

local Handle = CustomLobbyDialog.CreateHandle()

--- Opens the unit-restriction dialog. Seeds from the synced `Restrictions`; the host can edit and
--- on OK the new key list routes through the host-authoritative `RequestSetRestrictions` intent. A
--- non-host opens it read-only (a window into the host's choice).
---@param parent? Control
function Open(parent)
    local launch = CustomLobbyLaunchModel.GetSingleton()
    Handle:Open(parent, function(frame, close)
        return CustomLobbyUnitSelect(frame, {
            initial = launch.Restrictions() or {},
            editable = CustomLobbyLocalModel.GetSingleton().IsHost() and not CustomLobbyController.OptionsLocked(),
            activeMods = Mods.GetGameMods(launch.GameMods()),
            onConfirm = function(keys)
                CustomLobbyController.RequestSetRestrictions(keys)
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
