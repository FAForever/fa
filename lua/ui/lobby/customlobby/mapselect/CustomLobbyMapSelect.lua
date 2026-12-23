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

-- The map-select dialog: a searchable, filterable list of scenarios with a preview + info, and
-- Random / Select / Cancel.
--
--   ┌──────────────────── Select map ───────────────────────┐
--   │ Search  [                    ]    ┌ preview ────────┐ │
--   │ Size [=][Any ]   Type [Any   ]    │                 │ │
--   │ Players [=][Any] AI   [Any   ]    └─────────────────┘ │
--   │ ┌ list ───────────────────────┐   [ overlay toggles ] │
--   │ │ name             20km · 8p  │   Name                │
--   │ └─────────────────────────────┘   author      reclaim │
--   │ 553 of 574 maps   [x] hide old    description         │
--   │ [ Random map ]                    [ Select ][ Cancel ]│
--   └───────────────────────────────────────────────────────┘
--
-- It is a transient picker, NOT a persistent model component:
--   * it subscribes to the catalog (CustomLobbyMapCatalog), which streams maps in across frames,
--   * it previews the *highlighted candidate* (decoupled from the launch model) via the shared
--     CustomLobbyMapPreview, created unbound so this dialog drives it (vs. the in-lobby preview's
--     model binding), here with numbered-dot spawns + its name (a link to the map's page) below, and
--   * on Select it calls the controller intent `RequestSetScenario(file)` — the same path a
--     `/map <name>` chat command would use. It owns no synced state.
--
-- This is the first sub-dialog split out of the legacy `dialogs/mapselect.lua` god-dialog: map
-- selection ONLY (options / mods / units become their own components).
--
-- The selection list is text-only — per-row map-preview thumbnails leaked GPU/CPU memory the
-- game needs in-match (the engine never frees MapPreview textures), so only the single candidate
-- preview on the right renders one.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")
local Prefs = import("/lua/user/prefs.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Combo = import("/lua/ui/controls/combo.lua").Combo
local TextArea = import("/lua/ui/controls/textarea.lua").TextArea

local CustomLobbyMapPreview = import("/lua/ui/lobby/customlobby/customlobbymappreview.lua")
local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
local CustomLobbyMapList = import("/lua/ui/lobby/customlobby/mapselect/customlobbymaplist.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local CustomLobbyLinks = import("/lua/ui/lobby/customlobby/customlobbylinks.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor


local DialogWidth = 820
local DialogHeight = 660
local Pad = 22
local ColumnGap = 32      -- between the list and the preview column (their frames stand out by 6)
local PreviewSize = 316   -- square, and the width of its column
local TitleHeight = 30
local ButtonHeight = Controls.PlateHeight
local ButtonGap = 6
local FilterRow = 28      -- from one filter to the next
local FilterHeight = 3 * FilterRow + 8
local StatsHeight = 20
local LabelWidth = 58     -- the filters' labels, so their fields line up
local OperatorWidth = 46

local IconSize = 14
local ValueColor = Style.Color.TextBody
local MassIcon = "/game/build-ui/icon-mass_bmp.dds"
local EnergyIcon = "/game/build-ui/icon-energy_bmp.dds"

local PrefsKey = "customlobby_mapselect"

-- Filter dropdowns. The first entry is the "no filter" option; `value` matches the scenario
-- (size = `scenarioInfo.size[1]` ogrids; players = number of start spots).
local SizeFilters = {
    { label = "<LOC customlobby_0024>Any", value = false },
    { label = "5 km",  value = 256 },
    { label = "10 km", value = 512 },
    { label = "20 km", value = 1024 },
    { label = "40 km", value = 2048 },
    { label = "81 km", value = 4096 },
}

local PlayerFilters = { { label = "<LOC customlobby_0024>Any", value = false } }
for n = 2, 16 do
    table.insert(PlayerFilters, { label = tostring(n), value = n })
end

-- comparison operators applied to the size / player filters
local Operators = { "=", ">=", "<=" }

-- Map-type filter (official / custom). `value` is matched in PassesFilters.
local TypeFilters = {
    { label = "<LOC customlobby_0025>Any type", value = 'any' },
    { label = "<LOC customlobby_0026>Official", value = 'official' },
    { label = "<LOC customlobby_0027>Custom", value = 'custom' },
}

-- AI-markers filter (does the map carry AI pathing markers). Evaluated last and only when active,
-- because it loads each map's save (memoised in MarkerCache).
local AiFilters = {
    { label = "<LOC customlobby_0024>Any", value = 'any' },
    { label = "<LOC customlobby_0028>AI markers", value = 'yes' },
    { label = "<LOC customlobby_0029>No AI markers", value = 'no' },
}

--- The map overlays that can be toggled on the preview.
local Overlays = {
    { Kind = 'spawns', Icon = 'armies', Label = "<LOC customlobby_0034>Spawns", On = true, Body = "Show the start positions." },
    { Kind = 'resources', Icon = 'resources', Label = "<LOC customlobby_0023>Mass", On = false, Body = "Show mass and hydrocarbon deposits." },
    { Kind = 'wrecks', Icon = 'wrecks', Label = "<LOC customlobby_0035>Wrecks", On = false, Body = "Show prebuilt wreckage (if the map defines any)." },
    { Kind = 'civilians', Icon = 'civilians', Label = "<LOC lobui_0291>Civilians", On = false, Body = "Show where civilian buildings and units stand (if the map defines any)." },
}

-- scenario.save (lowercased) -> has-AI-markers boolean. CheckMapHasMarkers loads the whole save, so
-- the result is cached: the AI-markers filter touches a map's save at most once per dialog session.
local MarkerCache = {}

--- Whether a scenario carries AI pathing markers, memoised. Reads the save on first use (the legacy
--- `MapUtil.CheckMapHasMarkers`), so callers evaluate it only when the AI filter is active.
---@param scenario UILobbyScenarioInfo
---@return boolean
local function MapHasAiMarkers(scenario)
    local key = scenario.save and string.lower(scenario.save)
    if not key then
        return false
    end
    if MarkerCache[key] == nil then
        MarkerCache[key] = import("/lua/ui/maputil.lua").CheckMapHasMarkers(scenario) and true or false
    end
    return MarkerCache[key]
end

--- Shows `scrollbar` only when the TextArea's content is taller than the box it sits in.
---@param textArea TextArea
---@param scrollbar Scrollbar | false
local function UpdateTextAreaScrollbar(textArea, scrollbar)
    if not scrollbar then
        return
    end
    if textArea:GetTextHeight() > textArea.Height() then
        scrollbar:Show()
    else
        scrollbar:Hide()
    end
end

--- Pulls the `.label` column out of a filter table for `Combo:AddItems`.
---@param filters table[]
---@return string[]
local function FilterLabels(filters)
    local labels = {}
    for i, filter in filters do
        labels[i] = LOC(filter.label)
    end
    return labels
end

--- Number of start spots a scenario declares, or 0.
---@param scenario UILobbyScenarioInfo
---@return number
local function ArmyCount(scenario)
    local armies = scenario.Configurations
        and scenario.Configurations.standard
        and scenario.Configurations.standard.teams
        and scenario.Configurations.standard.teams[1]
        and scenario.Configurations.standard.teams[1].armies
    return armies and table.getsize(armies) or 0
end

--- Formats a resource amount compactly: 1016424 -> "1.0M", 119858 -> "120k", 950 -> "950".
---@param amount number
---@return string
local function FormatAmount(amount)
    if amount >= 1000000 then
        return string.format("%.1fM", amount / 1000000)
    elseif amount >= 1000 then
        return string.format("%.0fk", amount / 1000)
    end
    return string.format("%d", amount)
end

--- Applies a comparison operator. A nil/false target means "no filter" → always passes.
---@param value number
---@param op string
---@param target number | false
---@return boolean
local function PassesComparison(value, op, target)
    if not target then
        return true
    end
    if op == ">=" then
        return value >= target
    elseif op == "<=" then
        return value <= target
    end
    return value == target
end

--- Clamps a stored combo index to a table's range (defaults to 1).
---@param index any
---@param options table[]
---@return number
local function ClampIndex(index, options)
    if type(index) ~= 'number' or index < 1 or index > table.getn(options) then
        return 1
    end
    return index
end

---@class UICustomLobbyMapSelect : Group
---@field Trash TrashBag
---@field TitleArea Group
---@field LeftArea Group
---@field FilterArea Group
---@field SelectionArea Group
---@field StatsArea Group
---@field PreviewArea Group
---@field ActionArea Group
---@field Title Text
---@field SearchLabel Text
---@field Search Edit
---@field SizeLabel Text
---@field SizeCombo Combo
---@field SizeOpCombo Combo
---@field PlayersLabel Text
---@field PlayersCombo Combo
---@field PlayersOpCombo Combo
---@field TypeLabel Text
---@field TypeCombo Combo
---@field AiLabel Text
---@field AiCombo Combo
---@field ObsoleteCheck Checkbox
---@field SizeFilter number | false
---@field SizeOp string
---@field PlayerFilter number | false
---@field PlayerOp string
---@field TypeFilter string
---@field AiFilter string
---@field HideObsolete boolean
---@field LatestVersionByName table<string, number>
---@field SizeIndex number
---@field SizeOpIndex number
---@field PlayerIndex number
---@field PlayerOpIndex number
---@field TypeIndex number
---@field AiIndex number
---@field MapList UICustomLobbyMapList
---@field EmptyLabel Text
---@field Toggles UICustomLobbyPlateButton[]     # one per map overlay
---@field Preview UICustomLobbyMapPreview
---@field Surface UICustomLobbyScenarioPreview
---@field PreviewTitle Text
---@field AuthorValue Text
---@field ReclaimValue Group
---@field ReclaimMass Text
---@field ReclaimMassIcon Bitmap
---@field ReclaimEnergy Text
---@field ReclaimEnergyIcon Bitmap
---@field Description TextArea
---@field DescriptionScrollbar Scrollbar | false
---@field Warning Text
---@field CurrentUrl string | false
---@field RandomButton UICustomLobbyPlateButton
---@field SelectButton UICustomLobbyPlateButton
---@field CancelButton UICustomLobbyPlateButton
---@field CountLabel Text
---@field Spinner Text
---@field OnConfirmCb fun(scenarioFile: FileName)
---@field OnCancelCb fun()
---@field ScenariosObserver LazyVar
---@field Scenarios UILobbyScenarioInfo[]
---@field Filtered UILobbyScenarioInfo[]
---@field Selected? UILobbyScenarioInfo
---@field LastInspected? UILobbyScenarioInfo
---@field CurrentFile FileName | false
---@field Ready boolean
local CustomLobbyMapSelect = ClassUI(Group) {

    ---@param self UICustomLobbyMapSelect
    ---@param parent Control
    ---@param onConfirm fun(scenarioFile: FileName)
    ---@param onCancel fun()
    __init = function(self, parent, onConfirm, onCancel)
        Group.__init(self, parent, "CustomLobbyMapSelect")

        self.Trash = TrashBag()
        self.OnConfirmCb = onConfirm
        self.OnCancelCb = onCancel

        self.Ready = false
        self.Filtered = {}
        self.Selected = nil
        self.CurrentFile = CustomLobbyLaunchModel.GetSingleton().ScenarioFile()
        self.Scenarios = CustomLobbyMapCatalog.GetScenarios()

        -- restore the last-used filters + search (persisted across opens)
        local saved = Prefs.GetFromCurrentProfile(PrefsKey) or {}
        self.SizeIndex = ClampIndex(saved.sizeIndex, SizeFilters)
        self.SizeOpIndex = ClampIndex(saved.sizeOpIndex, Operators)
        self.PlayerIndex = ClampIndex(saved.playersIndex, PlayerFilters)
        self.PlayerOpIndex = ClampIndex(saved.playersOpIndex, Operators)
        self.TypeIndex = ClampIndex(saved.typeIndex, TypeFilters)
        self.AiIndex = ClampIndex(saved.aiIndex, AiFilters)
        self.SizeFilter = SizeFilters[self.SizeIndex].value
        self.SizeOp = Operators[self.SizeOpIndex]
        self.PlayerFilter = PlayerFilters[self.PlayerIndex].value
        self.PlayerOp = Operators[self.PlayerOpIndex]
        self.TypeFilter = TypeFilters[self.TypeIndex].value
        self.AiFilter = AiFilters[self.AiIndex].value
        self.HideObsolete = saved.hideObsolete ~= false   -- default on, as the legacy map browser

        -- areas
        self.TitleArea = Group(self, "TitleArea")
        self.LeftArea = Group(self, "LeftArea")
        self.FilterArea = Group(self.LeftArea, "FilterArea")
        self.SelectionArea = Group(self.LeftArea, "SelectionArea")
        self.StatsArea = Group(self.LeftArea, "StatsArea")
        self.PreviewArea = Group(self, "PreviewArea")
        self.ActionArea = Group(self, "ActionArea")

        self.Title = UIUtil.CreateText(self.TitleArea, "<LOC customlobby_0022>Select map", Style.Size.Hero, Style.Font.Title)

        --#region filters (in FilterArea)
        self.SearchLabel = UIUtil.CreateText(self.FilterArea, "<LOC customlobby_0033>Search", Style.Size.Body, Style.Font.Body)
        self.SearchLabel:SetColor(Style.Color.TextSecondary)

        self.Search = Controls.CreateSearchBox(self.FilterArea, saved.search or "", "Filter the list by map name or author.",
            function() self:Populate() end, function() self:Confirm() end)

        self.SizeLabel = UIUtil.CreateText(self.FilterArea, "<LOC lobui_0342>Size", Style.Size.Body, Style.Font.Body)
        self.SizeLabel:SetColor(Style.Color.TextSecondary)
        self.SizeCombo, self.SizeOpCombo = self:CreateFilterRow(
            SizeFilters, self.SizeIndex, self.SizeOpIndex,
            function(index) self.SizeIndex = index; self.SizeFilter = SizeFilters[index].value end,
            function(index) self.SizeOpIndex = index; self.SizeOp = Operators[index] end,
            "Map size", "Filter by map dimensions, with a comparison operator.")

        self.PlayersLabel = UIUtil.CreateText(self.FilterArea, "<LOC _Players>Players", Style.Size.Body, Style.Font.Body)
        self.PlayersLabel:SetColor(Style.Color.TextSecondary)
        self.PlayersCombo, self.PlayersOpCombo = self:CreateFilterRow(
            PlayerFilters, self.PlayerIndex, self.PlayerOpIndex,
            function(index) self.PlayerIndex = index; self.PlayerFilter = PlayerFilters[index].value end,
            function(index) self.PlayerOpIndex = index; self.PlayerOp = Operators[index] end,
            "Player count", "Filter by number of start positions, with a comparison operator.")

        self.TypeLabel = UIUtil.CreateText(self.FilterArea, "<LOC customlobby_0030>Type", Style.Size.Body, Style.Font.Body)
        self.TypeLabel:SetColor(Style.Color.TextSecondary)
        self.TypeCombo = self:CreateChoiceCombo(TypeFilters, self.TypeIndex,
            function(index) self.TypeIndex = index; self.TypeFilter = TypeFilters[index].value end,
            "Map type", "Show only official (stock) maps or only custom maps.")

        self.AiLabel = UIUtil.CreateText(self.FilterArea, "<LOC customlobby_0031>AI", Style.Size.Body, Style.Font.Body)
        self.AiLabel:SetColor(Style.Color.TextSecondary)
        self.AiCombo = self:CreateChoiceCombo(AiFilters, self.AiIndex,
            function(index) self.AiIndex = index; self.AiFilter = AiFilters[index].value end,
            "AI markers", "Filter by whether the map carries AI pathing markers (reads the map file).")

        self.ObsoleteCheck = UIUtil.CreateCheckbox(self.StatsArea, '/CHECKBOX/', "<LOC customlobby_0032>Hide old versions", true, 12)
        self.ObsoleteCheck:SetCheck(self.HideObsolete, true)
        self.ObsoleteCheck.OnCheck = function(control, checked)
            self.HideObsolete = checked
            self:Populate()
        end
        Tooltip.AddControlTooltipManual(self.ObsoleteCheck, "<LOC customlobby_0032>Hide old versions",
            "Hide an older version of a custom map when a newer one is installed.")
        --#endregion

        --#region selection list + stats
        self.MapList = CustomLobbyMapList.Create(self.SelectionArea)
        self.MapList.OnSelect = function(scenario, index)
            self:OnMapSelected(scenario)
        end
        self.MapList.OnConfirm = function(scenario)
            self:OnMapSelected(scenario)
            self:Confirm()
        end

        self.EmptyLabel = UIUtil.CreateText(self.SelectionArea, "<LOC customlobby_0038>No maps match", Style.Size.Label, Style.Font.Body)
        self.EmptyLabel:SetColor(Style.Color.TextSecondary)
        self.EmptyLabel:DisableHitTest()
        self.EmptyLabel:Hide()

        self.CountLabel = UIUtil.CreateText(self.StatsArea, "", Style.Size.Body, Style.Font.Body)
        self.CountLabel:SetColor(Style.Color.TextSecondary)
        self.Spinner = UIUtil.CreateText(self.StatsArea, "", Style.Size.Body, Style.Font.Body)
        self.Spinner:SetColor(Style.Color.TextSecondary)
        --#endregion

        --#region preview area (preview, toggles, info, description)
        -- the candidate preview — the same component as the in-lobby preview, created unbound so we
        -- drive it ourselves (no model wiring); spawns render as numbered dots (the surface default).
        self.Preview = CustomLobbyMapPreview.Create(self.PreviewArea)
        self.Surface = self.Preview.Surface
        self.Toggles = {}
        for index, overlay in ipairs(Overlays) do
            local kind = overlay.Kind
            local toggle = Controls.CreatePlateButton(self.PreviewArea, {
                Icon = overlay.Icon, Toggle = true, Title = overlay.Label, Body = overlay.Body,
                OnClick = function(_, active) self.Surface:SetOverlayVisible(kind, active) end,
            })
            toggle:SetActive(overlay.On)
            self.Surface:SetOverlayVisible(kind, overlay.On)
            self.Toggles[index] = toggle
        end

        -- the name opens the map's page when it has an allowed one (lit on hover), as in the lobby
        self.CurrentUrl = false
        self.PreviewTitle = UIUtil.CreateText(self.PreviewArea, "", Style.Size.Subtitle, Style.Font.Title)
        self.PreviewTitle.HandleEvent = function(control, event)
            if not self.CurrentUrl then
                return false
            end
            if event.Type == 'MouseEnter' then
                control:SetColor(Style.Color.Accent)
                Tooltip.CreateMouseoverDisplay(control,
                    { text = "Map page", body = "Open the map's web page in your browser." }, nil, true)
            elseif event.Type == 'MouseExit' then
                control:SetColor(Style.Color.TextBright)
                Tooltip.DestroyMouseoverDisplay()
            elseif event.Type == 'ButtonPress' then
                CustomLobbyLinks.Open(self.CurrentUrl)
                return true
            end
            return false
        end

        self.AuthorValue = UIUtil.CreateText(self.PreviewArea, "", Style.Size.Small, Style.Font.Body)
        self.AuthorValue:SetColor(Style.Color.TextSecondary)
        self.AuthorValue:DisableHitTest()

        -- the reclaim, right-aligned beside the author: amount + mass icon, amount + energy icon
        self.ReclaimValue = Group(self.PreviewArea, "CustomLobbyMapSelectReclaim")
        self.ReclaimValue:DisableHitTest()
        self.ReclaimMass = UIUtil.CreateText(self.ReclaimValue, "", Style.Size.Small, Style.Font.Body)
        self.ReclaimMass:SetColor(ValueColor)
        self.ReclaimMass:DisableHitTest()
        self.ReclaimMassIcon = Bitmap(self.ReclaimValue)
        self.ReclaimMassIcon:SetTexture(UIUtil.UIFile(MassIcon))
        self.ReclaimMassIcon:DisableHitTest()
        self.ReclaimEnergy = UIUtil.CreateText(self.ReclaimValue, "", Style.Size.Small, Style.Font.Body)
        self.ReclaimEnergy:SetColor(ValueColor)
        self.ReclaimEnergy:DisableHitTest()
        self.ReclaimEnergyIcon = Bitmap(self.ReclaimValue)
        self.ReclaimEnergyIcon:SetTexture(UIUtil.UIFile(EnergyIcon))
        self.ReclaimEnergyIcon:DisableHitTest()

        self.Description = TextArea(self.PreviewArea, 200, 80)
        self.Description:SetFont(Style.Font.Body, Style.Size.Small)
        self.Description:SetColors(ValueColor, Style.Color.Transparent, ValueColor, Style.Color.Transparent)

        -- file-health warning (dialog-only); pinned to the bottom of the preview column
        self.Warning = UIUtil.CreateText(self.PreviewArea, "", Style.Size.Body, Style.Font.Body)
        self.Warning:SetColor(Style.Color.NegativeSoft)
        self.Warning:DisableHitTest()
        --#endregion

        --#region actions
        self.RandomButton = Controls.CreatePlateButton(self.ActionArea, {
            Icon = 'random-map',
            Title = "<LOC lobui_0501>Random", Body = "Pick a random map from the current filtered list.",
            OnClick = function() self:PickRandom() end,
        })
        self.SelectButton = Controls.CreatePlateButton(self.ActionArea, {
            Label = "<LOC _Select>Select",
            Title = "<LOC _Select>Select", Body = "Play the highlighted map.",
            OnClick = function() self:Confirm() end,
        })
        self.CancelButton = Controls.CreatePlateButton(self.ActionArea, {
            Label = "<LOC _Cancel>Cancel",
            Title = "<LOC _Cancel>Cancel", Body = "Keep the current map.",
            OnClick = function() self.OnCancelCb() end,
        })
        --#endregion

        self.ScenariosObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyMapCatalog.GetScenariosVar(), function(scenariosLazy)
                self:OnScenariosChanged(scenariosLazy())
            end))

        CustomLobbyMapCatalog.EnsureLoaded()

        -- spin a small throbber beside the count while the catalog is still streaming
        self.Trash:Add(ForkThread(function()
            local frames = { "|", "/", "-", "\\" }
            local i = 1
            while not CustomLobbyMapCatalog.IsLoaded() do
                if IsDestroyed(self) then
                    return
                end
                self.Spinner:SetText(frames[i])
                i = math.mod(i, 4) + 1
                WaitSeconds(0.12)
            end
            if not IsDestroyed(self) then
                self.Spinner:SetText("")
            end
        end))
    end,

    ---@param self UICustomLobbyMapSelect
    __post_init = function(self)
        self.Width:Set(LayoutHelpers.ScaleNumber(DialogWidth))
        self.Height:Set(LayoutHelpers.ScaleNumber(DialogHeight))

        --#region areas
        Layouter(self.TitleArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AtTopIn(self, 14):Height(TitleHeight):End()
        Layouter(self.ActionArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AtBottomIn(self, Pad):Height(ButtonHeight):End()
        Layouter(self.PreviewArea)
            :AtRightIn(self, Pad):Width(PreviewSize)
            :AnchorToBottom(self.TitleArea, 14):AnchorToTop(self.ActionArea, 14)
            :End()
        Layouter(self.LeftArea)
            :AtLeftIn(self, Pad):AnchorToLeft(self.PreviewArea, ColumnGap)
            :AtTopIn(self.PreviewArea):AtBottomIn(self.PreviewArea)
            :End()

        Layouter(self.FilterArea):AtLeftIn(self.LeftArea):AtRightIn(self.LeftArea):AtTopIn(self.LeftArea):Height(FilterHeight):End()
        Layouter(self.StatsArea):AtLeftIn(self.LeftArea):AtRightIn(self.LeftArea):AtBottomIn(self.LeftArea):Height(StatsHeight):End()
        Layouter(self.SelectionArea)
            :AtLeftIn(self.LeftArea):AtRightIn(self.LeftArea)
            :AnchorToBottom(self.FilterArea, 6):AnchorToTop(self.StatsArea, 10)
            :End()
        Style.Frame(self.SelectionArea)
        --#endregion

        Layouter(self.Title):AtCenterIn(self.TitleArea):End()

        self:LayoutFilters()

        --#region selection list + stats
        Layouter(self.MapList):AtLeftIn(self.SelectionArea):AtTopIn(self.SelectionArea):AtBottomIn(self.SelectionArea):End()
        self.MapList.Right:Set(function() return self.SelectionArea.Right() - LayoutHelpers.ScaleNumber(32) end)
        Layouter(self.EmptyLabel):AtCenterIn(self.SelectionArea):End()
        Layouter(self.CountLabel):AtLeftIn(self.StatsArea):AtBottomIn(self.StatsArea):End()
        Layouter(self.Spinner):AnchorToRight(self.CountLabel, 8):AtVerticalCenterIn(self.CountLabel):End()
        Layouter(self.ObsoleteCheck):AtRightIn(self.StatsArea):AtVerticalCenterIn(self.CountLabel):End()
        --#endregion

        self:LayoutPreview()

        --#region actions
        Layouter(self.RandomButton):AtLeftIn(self.LeftArea):AtTopIn(self.ActionArea):Width(64):Height(ButtonHeight):End()
        local buttons = Group(self.ActionArea)
        buttons:DisableHitTest()
        Layouter(buttons):AtLeftIn(self.PreviewArea):AtRightIn(self.PreviewArea):AtTopIn(self.ActionArea):AtBottomIn(self.ActionArea):End()
        Controls.LayoutPlateGrid(buttons, { self.SelectButton, self.CancelButton }, 2, 0, ButtonHeight, ButtonGap)
        --#endregion
    end,

    --- The search over the filters, which stand in two columns with their fields lined up.
    ---@param self UICustomLobbyMapSelect
    LayoutFilters = function(self)
        local area = self.FilterArea
        Layouter(self.Search):AtLeftIn(area, LabelWidth):AtRightIn(area):AtTopIn(area):Height(22):End()
        Layouter(self.SearchLabel):AtLeftIn(area):AtVerticalCenterIn(self.Search):End()

        local function middle()
            return math.floor(area.Left() + area.Width() / 2)
        end
        --- Places a filter in a row of the left or right half. `operator` is its comparison, if it has one.
        local function place(label, combo, operator, row, right)
            Layouter(combo):AtTopIn(area, row * FilterRow + 4):End()
            local gap = LayoutHelpers.ScaleNumber(ColumnGap / 2)
            local fieldLeft = LayoutHelpers.ScaleNumber(LabelWidth + (operator and OperatorWidth + 4 or 0))
            combo.Left:Set(function() return (right and middle() + gap or area.Left()) + fieldLeft end)
            combo.Width:Set(function() return (right and area.Right() or middle() - gap) - combo.Left() end)
            Layouter(label):AtVerticalCenterIn(combo):End()
            label.Left:Set(function() return right and middle() + gap or area.Left() end)
            if operator then
                Layouter(operator):AnchorToLeft(combo, 4):AtTopIn(combo):Width(OperatorWidth):End()
            end
        end
        place(self.SizeLabel, self.SizeCombo, self.SizeOpCombo, 1, false)
        place(self.PlayersLabel, self.PlayersCombo, self.PlayersOpCombo, 2, false)
        place(self.TypeLabel, self.TypeCombo, nil, 1, true)
        place(self.AiLabel, self.AiCombo, nil, 2, true)
    end,

    --- The preview, its toggles, and the name, author + reclaim and description under them.
    ---@param self UICustomLobbyMapSelect
    LayoutPreview = function(self)
        local area = self.PreviewArea
        Layouter(self.Preview):AtLeftIn(area):AtTopIn(area):Width(PreviewSize):Height(PreviewSize):End()
        Style.Frame(self.Preview)
        Controls.LayoutPlateGrid(area, self.Toggles, table.getn(self.Toggles), PreviewSize + 10, Controls.PlateHeight, 4)

        Layouter(self.PreviewTitle):AtLeftIn(area):AtRightIn(area):AnchorToBottom(self.Toggles[1], 12):End()
        self.PreviewTitle:SetClipToWidth(true)
        Layouter(self.ReclaimValue):AtRightIn(area):AnchorToBottom(self.PreviewTitle, 2):Height(IconSize + 4):End()
        self.ReclaimValue.Left:Set(function() return self.ReclaimMass.Left() end)
        Layouter(self.ReclaimEnergyIcon):AtRightIn(self.ReclaimValue):AtVerticalCenterIn(self.ReclaimValue):Width(IconSize):Height(IconSize):End()
        Layouter(self.ReclaimEnergy):AnchorToLeft(self.ReclaimEnergyIcon, 3):AtVerticalCenterIn(self.ReclaimValue):End()
        Layouter(self.ReclaimMassIcon):AnchorToLeft(self.ReclaimEnergy, 10):AtVerticalCenterIn(self.ReclaimValue):Width(IconSize):Height(IconSize):End()
        Layouter(self.ReclaimMass):AnchorToLeft(self.ReclaimMassIcon, 3):AtVerticalCenterIn(self.ReclaimValue):End()
        Layouter(self.AuthorValue):AtLeftIn(area):AnchorToLeft(self.ReclaimMass, 8):AtVerticalCenterIn(self.ReclaimValue):End()
        self.AuthorValue:SetClipToWidth(true)

        Layouter(self.Warning):AtLeftIn(area):AtBottomIn(area):End()

        -- the sides are fixed here so its Width can be bound in Initialize (the TextArea reflows on the
        -- Width bind, which reads Left/Right); PlaceDescription sets the top and bottom
        Layouter(self.Description):AtLeftIn(area):AtRightIn(area, 32):End()
        self.DescriptionScrollbar = UIUtil.CreateVertScrollbarFor(self.Description)
        UIUtil.ForwardWheelToScroll(self.Description, self.Description)
    end,

    --- The arrow keys walk the list, Enter picks the highlighted map.
    ---@param self UICustomLobbyMapSelect
    ---@param keyCode number
    OnDialogKey = function(self, keyCode)
        if keyCode == UIUtil.VK_ENTER then
            self:Confirm()
            return
        end
        local step = (keyCode == UIUtil.VK_DOWN and 1) or (keyCode == UIUtil.VK_UP and -1)
        if not step then
            return
        end
        for row, scenario in self.Filtered do
            if scenario == self.Selected then
                local target = self.Filtered[row + step]
                if target then
                    self.MapList:SetSelection(row + step)
                    self.MapList:ShowItem(row + step)
                    self:OnMapSelected(target)
                end
                return
            end
        end
    end,

    --- Builds a value-combo + comparison-operator-combo pair in the filter area. Returns both.
    ---@param self UICustomLobbyMapSelect
    ---@param values table[]
    ---@param valueIndex number
    ---@param opIndex number
    ---@param onValue fun(index: number)
    ---@param onOp fun(index: number)
    ---@param tooltipTitle string
    ---@param tooltipBody string
    ---@return Combo valueCombo
    ---@return Combo opCombo
    CreateFilterRow = function(self, values, valueIndex, opIndex, onValue, onOp, tooltipTitle, tooltipBody)
        local valueCombo = Combo(self.FilterArea, 14, 8, nil, nil, "UI_Tab_Click_01", "UI_Tab_Rollover_01")
        valueCombo:AddItems(FilterLabels(values), valueIndex)
        valueCombo.OnClick = function(combo, index, text)
            onValue(index)
            self:Populate()
        end
        Tooltip.AddControlTooltipManual(valueCombo, tooltipTitle, tooltipBody)

        local opCombo = Combo(self.FilterArea, 14, 3, nil, nil, "UI_Tab_Click_01", "UI_Tab_Rollover_01")
        opCombo:AddItems(Operators, opIndex)
        opCombo.OnClick = function(combo, index, text)
            onOp(index)
            self:Populate()
        end
        Tooltip.AddControlTooltipManual(opCombo, tooltipTitle, "Comparison operator (=, at least, at most).")

        return valueCombo, opCombo
    end,

    --- Builds a single choice combo (no comparison operator) over `values` ({label, value} rows),
    --- wired to `onValue(index)` + a re-populate, with a tooltip. For the type / AI-markers filters.
    ---@param self UICustomLobbyMapSelect
    ---@param values table[]
    ---@param index number
    ---@param onValue fun(index: number)
    ---@param tooltipTitle string
    ---@param tooltipBody string
    ---@return Combo
    CreateChoiceCombo = function(self, values, index, onValue, tooltipTitle, tooltipBody)
        local combo = Combo(self.FilterArea, 14, table.getn(values), nil, nil, "UI_Tab_Click_01", "UI_Tab_Rollover_01")
        combo:AddItems(FilterLabels(values), index)
        combo.OnClick = function(c, i, text)
            onValue(i)
            self:Populate()
        end
        Tooltip.AddControlTooltipManual(combo, tooltipTitle, tooltipBody)
        return combo
    end,

    --- Builds the list pool + populates. Called by the opener after the dialog is mounted +
    --- centred by Popup (three-phase init, /lua/ui/CLAUDE.md § 1).
    ---@param self UICustomLobbyMapSelect
    Initialize = function(self)
        self.Ready = true

        -- TextArea pins Width to its constructor value and wraps to Width(), not Left..Right. Bind
        -- it to the laid-out (map-wide) span now — not in __post_init: the bind eagerly fires
        -- Width.OnDirty → ReflowText, which reads parent geometry that's circular until mounted.
        self.Description.Width:Set(function() return self.Description.Right() - self.Description.Left() end)

        self.MapList:Initialize()
        self:Populate()
    end,

    --- The catalog published a new (possibly larger) map list: recount always, and re-list
    --- once we're mounted.
    ---@param self UICustomLobbyMapSelect
    ---@param scenarios UILobbyScenarioInfo[]
    OnScenariosChanged = function(self, scenarios)
        self.Scenarios = scenarios
        if self.Ready then
            self:Populate()
        else
            self:UpdateCount()
        end
    end,

    --- Updates the footer: "X of Y maps" when a filter/search narrows it, else "Y maps".
    ---@param self UICustomLobbyMapSelect
    UpdateCount = function(self)
        local total = table.getn(self.Scenarios)
        local shown = table.getn(self.Filtered)
        if self.Ready and shown < total then
            self.CountLabel:SetText(LOCF("<LOC customlobby_0037>%d of %d maps", shown, total))
        else
            self.CountLabel:SetText(LOCF("<LOC customlobby_0036>%d maps", total))
        end
    end,

    --- Persists the current filters + search for next time.
    ---@param self UICustomLobbyMapSelect
    SavePrefs = function(self)
        Prefs.SetToCurrentProfile(PrefsKey, {
            sizeIndex = self.SizeIndex,
            sizeOpIndex = self.SizeOpIndex,
            playersIndex = self.PlayerIndex,
            playersOpIndex = self.PlayerOpIndex,
            typeIndex = self.TypeIndex,
            aiIndex = self.AiIndex,
            hideObsolete = self.HideObsolete,
            search = self.Search:GetText() or "",
        })
    end,

    --- Rebuilds the list from the catalog, applying the name search + size/player filters and
    --- keeping the current highlight selected (falling back to the lobby's active map).
    ---@param self UICustomLobbyMapSelect
    Populate = function(self)
        local search = string.lower(self.Search:GetText() or "")
        local targetFile = (self.Selected and self.Selected.file) or self.CurrentFile
        local target = targetFile and string.lower(targetFile)

        self.Filtered = {}
        local selectedRow = 0

        -- the newest installed version of each map name, so the hide-obsolete filter can drop an
        -- older copy (computed once per rebuild rather than scanning the whole list per scenario)
        local latest = {}
        for _, scenario in self.Scenarios do
            local name = string.lower(scenario.name or "")
            local version = scenario.map_version or 0
            if not latest[name] or version > latest[name] then
                latest[name] = version
            end
        end
        self.LatestVersionByName = latest

        for _, scenario in self.Scenarios do
            -- search matches the map name or (when the scenario provides one) its author
            local haystack = string.lower(scenario.name or "")
            if scenario.author then
                haystack = haystack .. " " .. string.lower(scenario.author)
            end
            local matchesName = search == "" or string.find(haystack, search, 1, true)
            if matchesName and self:PassesFilters(scenario) then
                table.insert(self.Filtered, scenario)
                if target and string.lower(scenario.file) == target then
                    selectedRow = table.getn(self.Filtered)
                end
            end
        end

        self.MapList:SetItems(self.Filtered)

        if table.getn(self.Filtered) > 0 then
            self.EmptyLabel:Hide()
            local row = selectedRow > 0 and selectedRow or 1
            self.MapList:SetSelection(row)
            self.MapList:ShowItem(row)
            self:OnMapSelected(self.Filtered[row])
        else
            self.EmptyLabel:Show()
            self.Selected = nil
            self:ClearDetails()
            self.SelectButton:SetEnabled(false)
            self.RandomButton:SetEnabled(false)
        end

        self:UpdateCount()
    end,

    --- Whether a scenario passes the size + player-count filters (with their comparators).
    ---@param self UICustomLobbyMapSelect
    ---@param scenario UILobbyScenarioInfo
    ---@return boolean
    PassesFilters = function(self, scenario)
        local size = scenario.size and scenario.size[1] or 0
        if not PassesComparison(size, self.SizeOp, self.SizeFilter) then
            return false
        end
        if not PassesComparison(ArmyCount(scenario), self.PlayerOp, self.PlayerFilter) then
            return false
        end

        -- type: official (stock) vs custom
        local official = CustomLobbyMapCatalog.IsOfficial(scenario)
        if self.TypeFilter == 'official' and not official then
            return false
        end
        if self.TypeFilter == 'custom' and official then
            return false
        end

        -- hide obsolete: a non-official map with a newer same-named version installed (official maps
        -- are never obsolete). A newer copy wins; the older one is hidden.
        if self.HideObsolete and not official then
            local newest = self.LatestVersionByName and self.LatestVersionByName[string.lower(scenario.name or "")]
            if newest and (scenario.map_version or 0) < newest then
                return false
            end
        end

        -- AI markers last: it reads the map's save (memoised), so only touch it when the filter is on
        if self.AiFilter == 'yes' and not MapHasAiMarkers(scenario) then
            return false
        end
        if self.AiFilter == 'no' and MapHasAiMarkers(scenario) then
            return false
        end

        return true
    end,

    --- Highlights a random map from the current filtered set (leaves confirming to the user).
    ---@param self UICustomLobbyMapSelect
    PickRandom = function(self)
        local count = table.getn(self.Filtered)
        if count == 0 then
            return
        end
        local row = math.random(1, count)
        self.MapList:SetSelection(row)
        self.MapList:ShowItem(row)
        self:OnMapSelected(self.Filtered[row])
    end,

    --- A map was selected: make it the candidate and refresh the preview + info.
    ---@param self UICustomLobbyMapSelect
    ---@param scenario UILobbyScenarioInfo
    OnMapSelected = function(self, scenario)
        if not scenario then
            return
        end
        self.Selected = scenario
        if self.LastInspected ~= scenario then
            self.LastInspected = scenario
            self:Inspect(scenario)
        end
    end,

    --- Shows a candidate: hands the scenario to the preview surface, fills the info, and runs a
    --- file-health check that gates Select.
    ---@param self UICustomLobbyMapSelect
    ---@param scenario UILobbyScenarioInfo
    Inspect = function(self, scenario)
        local problems = {}
        if not DiskGetFileInfo(scenario.map) then
            table.insert(problems, "map missing")
        end
        if not DiskGetFileInfo(scenario.script) then
            table.insert(problems, "script missing")
        end

        if not DiskGetFileInfo(scenario.save) then
            table.insert(problems, "save missing")
        end

        -- the catalog owns scenario loading + caching (the save doscript is expensive and we
        -- re-inspect the same maps as you browse); it also extracts the markers the surface renders
        self.Surface:SetScenario(scenario, CustomLobbyMapCatalog.LoadMarkers(scenario))
        self:UpdateInfo(scenario)
        self.RandomButton:SetEnabled(true)

        if table.getn(problems) > 0 then
            self.Warning:SetText("! " .. table.concat(problems, ", "))
            self.SelectButton:SetEnabled(false)
        else
            self.Warning:SetText("")
            self.SelectButton:SetEnabled(true)
        end
    end,

    --- Puts the description under the author line, or right under the name of a map without one.
    ---@param self UICustomLobbyMapSelect
    ---@param hasDetails boolean
    PlaceDescription = function(self, hasDetails)
        Layouter(self.Description)
            :AnchorToBottom(hasDetails and self.ReclaimValue or self.PreviewTitle, 6):AnchorToTop(self.Warning, 4)
            :End()
        UpdateTextAreaScrollbar(self.Description, self.DescriptionScrollbar)
    end,

    --- Fills the name (a link when the map has an allowed `url`), the author, the reclaim and the
    --- description. Size and players stand in the list.
    ---@param self UICustomLobbyMapSelect
    ---@param scenario UILobbyScenarioInfo
    UpdateInfo = function(self, scenario)
        self.PreviewTitle:SetText(LOC(scenario.name) or "?")

        local author = scenario.author
        local reclaim = scenario.reclaim
        local hasAuthor = type(author) == "string" and author ~= ""
        local hasReclaim = type(reclaim) == "table" and (reclaim[1] or 0) + (reclaim[2] or 0) > 0
        local details = {}
        if hasAuthor then
            table.insert(details, LOCF("<LOC customlobby_0039>by %s", author))
        end
        if scenario.map_version then
            table.insert(details, "v" .. scenario.map_version)
        end
        self.AuthorValue:SetText(table.concat(details, "  ·  "))
        if hasReclaim then
            self.ReclaimMass:SetText(FormatAmount(reclaim[1] or 0))
            self.ReclaimEnergy:SetText(FormatAmount(reclaim[2] or 0))
            self.ReclaimValue:Show()
        else
            self.ReclaimMass:SetText("")
            self.ReclaimEnergy:SetText("")
            self.ReclaimValue:Hide()
        end
        self.Description:SetText(scenario.description and LOC(scenario.description) or "")
        self.CurrentUrl = scenario.url and CustomLobbyLinks.IsAllowed(scenario.url) and scenario.url or false
        self.PreviewTitle:SetColor(Style.Color.TextBright)

        self:PlaceDescription(hasReclaim or not table.empty(details))
    end,

    --- Clears the preview + info (no candidate / empty list).
    ---@param self UICustomLobbyMapSelect
    ClearDetails = function(self)
        self.LastInspected = nil
        self.Surface:Clear()
        self.PreviewTitle:SetText("")
        self.AuthorValue:SetText("")
        self.ReclaimMass:SetText("")
        self.ReclaimEnergy:SetText("")
        self.ReclaimValue:Hide()
        self.Warning:SetText("")
        self.Description:SetText("")
        self.CurrentUrl = false
        self:PlaceDescription(false)
    end,

    --- Commits the highlighted candidate via the controller intent.
    ---@param self UICustomLobbyMapSelect
    Confirm = function(self)
        if not self.Selected then
            return
        end
        self.OnConfirmCb(self.Selected.file)
    end,

    ---@param self UICustomLobbyMapSelect
    OnDestroy = function(self)
        self:SavePrefs()
        self.Trash:Destroy()
    end,
}

-------------------------------------------------------------------------------
--#region Singleton + open / close

local Handle = CustomLobbyDialog.CreateHandle()

--- Opens the map-select dialog over `parent` (defaults to the root frame). Confirming sets
--- the scenario through the host-authoritative `RequestSetScenario` intent. Replaces any
--- dialog already open.
---@param parent? Control
function Open(parent)
    Handle:Open(parent, function(frame, close)
        return CustomLobbyMapSelect(frame, function(scenarioFile)
            CustomLobbyController.RequestSetScenario(scenarioFile)
            close()
        end, close)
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
