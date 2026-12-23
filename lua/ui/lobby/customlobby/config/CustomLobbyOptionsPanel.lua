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

-- The Options tab of the config interface: a read-only view of the current option values, grouped
-- into Lobby / Scenario / one section per mod (Story 177), each collapsible by a click on its header
-- (Story 178), with a hide-defaults toggle. Every player sees it, so the help tooltips below are how a
-- non-host reads what an option does (Story 179). The grid fills the whole
-- panel — the per-domain action buttons (open editor / reset) are gone; the interface's action-bar
-- Settings button owns opening the options editor, and they'll be reconsidered when the config
-- rework resumes.
--
-- Options that come from the map or a mod are flagged with a gold marker + tinted label; the
-- marker's tooltip names the precise origin (`Map: …` / `Mod: …`), and an option's help shows as a
-- tooltip on its label. All of this is read straight from the **options derived model** (categorized,
-- enriched, schema-cached) — the panel does no schema gathering or value interpretation itself.
--
-- It is a tab panel: created when its tab is selected and destroyed on switch, so it's the
-- live/visible panel for its whole lifetime — model observers just rebuild it. `Initialize` (called
-- by the tabs container after sizing it) builds the grid's scrollbar + does the first render; the
-- grid needs a concrete height by then.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Grid = import("/lua/maui/grid.lua").Grid

local CustomLobbyModSelect = import("/lua/ui/lobby/customlobby/modselect/customlobbymodselect.lua")
local CustomLobbyModsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbymodsderivedmodel.lua")
local CustomLobbyOptionsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyoptionsderivedmodel.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

local RowHeight = 18       -- a section header is one row, an option two: its bar and its value
local ScrollGap = 28       -- the scrollbar's gutter
local GridContentWidth = 240 - ScrollGap
local LabelMaxChars = 28

local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local SpecialColor = Style.Color.Warning      -- marker + label tint for a map/mod option
local NormalColor = Style.Color.TextBody
local ValueColor = Style.Color.White

--- The collapsed categories, by category key (Story 178). Module-level so it survives the panel
--- being destroyed and rebuilt on every tab switch; per player, never synced.
---@type table<string, boolean>
local Collapsed = {}

--- Whether only changed options show. Module-level like `Collapsed`; everything shows at first, as in the
--- FAF lobby.
local HideDefaults = false

--- Truncates `text` to `maxChars`, appending "…" when it had to cut.
---@param text string
---@param maxChars number
---@return string
local function Truncate(text, maxChars)
    text = text or ""
    if string.len(text) > maxChars then
        local limit = math.max(1, math.floor(maxChars))
        return string.sub(text, 1, limit - 1) .. "…"
    end
    return text
end

--- Opens the mod manager. Anyone may: the game's mods are up to the host, the UI mods to each player.
local function OpenMods()
    CustomLobbyModSelect.Open(GetFrame(0))
end

--- The entry for the mods, in the shape of an option: how many there are, and their names as the tooltip.
---@return { Label: string, ValueText: string, Help: string, ValueHelp: string }
local function ModsEntry()
    local mods = CustomLobbyModsDerivedModel.GetMods()
    local names = {}
    for _, group in mods.Groups do
        for _, mod in group.Mods do
            table.insert(names, mod.Name)
        end
    end
    local help = "Click to open the mod manager. The game's mods are up to the host, your own UI mods are up to you."
    if table.getn(names) > 0 then
        help = help .. "\n\n" .. table.concat(names, "\n")
    end
    return {
        Label = "Mods",
        ValueText = mods.GameCount .. " Game, " .. mods.UiCount .. " UI",
        Help = help, ValueHelp = help,
    }
end

---@class UICustomLobbyOptionsPanel : Bitmap
---@field Trash TrashBag
---@field Ready boolean
---@field HideDefaults boolean
---@field HideDefaultsToggle Checkbox
---@field OptionsGrid Grid
---@field Scrollbar Scrollbar | false
---@field Empty Text
---@field OptionsObserver LazyVar
---@field ModsObserver LazyVar
local CustomLobbyOptionsPanel = ClassUI(Bitmap) {

    ---@param self UICustomLobbyOptionsPanel
    ---@param parent Control
    __init = function(self, parent)
        Bitmap.__init(self, parent)
        self:SetSolidColor(Style.Color.Transparent)
        self:DisableHitTest()

        self.Trash = TrashBag()
        self.Ready = false
        self.HideDefaults = HideDefaults
        self.Scrollbar = false

        self.HideDefaultsToggle = UIUtil.CreateCheckbox(self, '/CHECKBOX/', "<LOC lobui_0422>Hide default options", true, 11)
        self.HideDefaultsToggle:SetCheck(self.HideDefaults, true)
        self.HideDefaultsToggle.OnCheck = function(control, checked)
            self.HideDefaults = checked
            HideDefaults = checked
            self:Refresh()
        end
        Tooltip.AddControlTooltipManual(self.HideDefaultsToggle, "<LOC lobui_0422>Hide default options",
            "Show only the options that have been changed from their default value.")

        self.OptionsGrid = Grid(self, GridContentWidth, RowHeight)
        self.Empty = UIUtil.CreateText(self, "All options at default", Style.Size.Body, Style.Font.Body)
        self.Empty:SetColor(Style.Color.TextSecondary)
        self.Empty:DisableHitTest()
        self.Empty:Hide()

        -- the panel is created/destroyed with its tab, so it's always the live/visible panel while
        -- it exists — the observer just rebuilds (Refresh is Ready-gated); no show/hide juggling. One
        -- subscription: the derived model already joins scenario + mods + values into the bundle.
        self.OptionsObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyOptionsDerivedModel.GetOptionsVar(), function(lazy) lazy(); self:Refresh() end))
        self.ModsObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyModsDerivedModel.GetModsVar(), function(lazy) lazy(); self:Refresh() end))
    end,

    ---@param self UICustomLobbyOptionsPanel
    __post_init = function(self, parent)
        Layouter(self):Fill(parent):End()
        Layouter(self.HideDefaultsToggle):AtLeftIn(self, 2):AtTopIn(self):End()
        Layouter(self.OptionsGrid)
            :AtLeftIn(self):Width(GridContentWidth)
            :AnchorToBottom(self.HideDefaultsToggle, 2):AtBottomIn(self)
            :End()
        Layouter(self.Empty):AtHorizontalCenterIn(self.OptionsGrid):AtTopIn(self.OptionsGrid, 8):End()
    end,

    --- Builds the grid's scrollbar + does the first render. Called by the tabs container after it
    --- has sized the panel (the grid needs a concrete height — three-phase init, /lua/ui/CLAUDE.md § 1).
    ---@param self UICustomLobbyOptionsPanel
    Initialize = function(self)
        self.Ready = true
        self.Scrollbar = UIUtil.CreateVertScrollbarFor(self.OptionsGrid)
        UIUtil.ForwardWheelToScroll(self.OptionsGrid, self.OptionsGrid)
        self:Refresh()
    end,

    --- Rebuilds the read-only options grid from the derived model's categories, with the hide-defaults
    --- filter applied. The bundle is already split + enriched, so the panel only filters + lays out.
    ---@param self UICustomLobbyOptionsPanel
    Refresh = function(self)
        if not self.Ready then
            return
        end
        local options = CustomLobbyOptionsDerivedModel.GetOptions()

        -- the mods come first, as in the FAF lobby
        local rows = { { Option = ModsEntry(), Click = OpenMods }, { Option = ModsEntry(), Value = true, Click = OpenMods } }
        for _, category in options.Categories do
            local visible = {}
            for _, option in category.Options do
                if not (self.HideDefaults and option.IsDefault) then
                    table.insert(visible, option)
                end
            end
            if table.getn(visible) > 0 then
                local collapsed = Collapsed[category.Key] and true or false
                table.insert(rows, { Header = category.Title, Key = category.Key, Collapsed = collapsed, Count = table.getn(visible) })
                if not collapsed then
                    for _, option in visible do
                        table.insert(rows, { Option = option })
                        table.insert(rows, { Option = option, Value = true })
                    end
                end
            end
        end

        self.OptionsGrid:DeleteAndDestroyAll(true)
        if table.getn(rows) > 0 then
            self.Empty:Hide()
            self.OptionsGrid:AppendCols(1, true)
            self.OptionsGrid:AppendRows(table.getn(rows), true)
            for index, row in rows do
                local control = row.Header and self:CreateSectionHeader(row)
                    or row.Value and self:CreateValueRow(row.Option)
                    or self:CreateLabelRow(row.Option)
                if row.Click then
                    self:MakeClickable(control, row.Click)
                end
                self.OptionsGrid:SetItem(control, 1, index, true)
            end
            self.OptionsGrid:EndBatch()
        else
            self.Empty:Show()
        end
        self:UpdateScrollbar()
    end,

    --- Builds a section header (Lobby / Scenario / one per mod): one quiet line. A click collapses or
    --- expands the section (Story 178); a collapsed one shows how many options it hides.
    ---@param self UICustomLobbyOptionsPanel
    ---@param header { Header: string, Key: string, Collapsed: boolean, Count: number }
    ---@return Group
    CreateSectionHeader = function(self, header)
        local row = Group(self.OptionsGrid)
        LayoutHelpers.SetDimensions(row, GridContentWidth, RowHeight)

        local hover = Style.HoverOverlay(row)
        Layouter(hover):Fill(row):End()

        local title = Truncate(LOC(header.Header), LabelMaxChars)
        if header.Collapsed then
            title = title .. " (" .. header.Count .. ")"
        end
        local label = UIUtil.CreateText(row, title, Style.Size.Tiny, Style.Font.Body)
        label:SetColor(Style.Color.TextMuted)
        label:DisableHitTest()
        Layouter(label):AtLeftIn(row, 5):AtVerticalCenterIn(row):End()

        local marker = UIUtil.CreateText(row, header.Collapsed and "+" or "–", Style.Size.Tiny, Style.Font.Body)
        marker:SetColor(Style.Color.TextFaint)
        marker:DisableHitTest()
        Layouter(marker):AtRightIn(row, 5):AtVerticalCenterIn(row):End()

        row:EnableHitTest()
        row.HandleEvent = function(_, event)
            if event.Type == 'MouseEnter' then
                hover:SetHovered(true)
            elseif event.Type == 'MouseExit' then
                hover:SetHovered(false)
            elseif event.Type == 'ButtonPress' and event.Modifiers.Left then
                Collapsed[header.Key] = not Collapsed[header.Key]
                -- the rebuild destroys this row, so not from inside its own event handler
                ForkThread(function()
                    if not IsDestroyed(self) then
                        self:Refresh()
                    end
                end)
                return true
            end
            return false
        end
        Tooltip.AddControlTooltipManual(row, header.Header,
            header.Collapsed and "Click to show these options." or "Click to hide these options.")

        return row
    end,

    --- Builds the first line of an option, a grey bar: origin marker (special only) + label, with the
    --- option's help as its tooltip. Everything is pre-resolved on the bundle.
    ---@param self UICustomLobbyOptionsPanel
    ---@param option UICustomLobbyOption
    ---@return Group
    CreateLabelRow = function(self, option)
        local row = Group(self.OptionsGrid)
        LayoutHelpers.SetDimensions(row, GridContentWidth, RowHeight)

        local bar = Bitmap(row)
        bar:SetSolidColor(Style.Color.Bar)
        bar:DisableHitTest()
        Layouter(bar):Fill(row):End()

        local labelLeft = 5
        if option.Origin then
            local marker = Bitmap(row)
            marker:SetSolidColor(SpecialColor)
            Layouter(marker):AtLeftIn(row, 5):AtTopIn(row, 5):Width(8):Height(8):End()
            local prefix = (option.Origin.Kind == 'scenario') and "Map: " or "Mod: "
            Tooltip.AddControlTooltipManual(marker, "Source", prefix .. option.Origin.Name)
            labelLeft = 18
        end

        local label = UIUtil.CreateText(row, option.Label, Style.Size.Body, Style.Font.Body)
        label:SetColor(option.Origin and SpecialColor or NormalColor)
        -- the option's help reads as a tooltip on its label (hit-test stays on for that); no help → inert
        if option.Help then
            Tooltip.AddControlTooltipManual(label, option.Label, option.Help)
        else
            label:DisableHitTest()
        end
        Layouter(label):AtLeftIn(row, labelLeft):AtRightIn(row, 4):AtVerticalCenterIn(row, Style.TextDrop):End()
        label:SetClipToWidth(true)
        return row
    end,

    --- Builds the second line of an option: its value, right-aligned on black, over a gap to the next one.
    ---@param self UICustomLobbyOptionsPanel
    ---@param option UICustomLobbyOption
    ---@return Group
    CreateValueRow = function(self, option)
        local row = Group(self.OptionsGrid)
        LayoutHelpers.SetDimensions(row, GridContentWidth, RowHeight)

        local edge = Bitmap(row)
        edge:SetSolidColor(Style.Color.Bar)
        edge:DisableHitTest()
        Layouter(edge):AtLeftIn(row):AtRightIn(row):AtTopIn(row):AtBottomIn(row, 2):End()
        local well = Bitmap(row)
        well:SetSolidColor(Style.Color.Black)
        well:DisableHitTest()
        Layouter(well):AtLeftIn(row, 1):AtRightIn(row, 1):AtTopIn(row):AtBottomIn(row, 3):End()

        local value = UIUtil.CreateText(row, option.ValueText, Style.Size.Body, Style.Font.Body)
        value:SetColor(ValueColor)
        if option.ValueHelp then
            Tooltip.AddControlTooltipManual(value, option.ValueText, option.ValueHelp)
        else
            value:DisableHitTest()
        end
        Layouter(value):AtRightIn(row, 5):AtTopIn(row):End()
        value:SetClipToWidth(true)
        value.Left:Set(function()
            return math.max(row.Left() + LayoutHelpers.ScaleNumber(5), value.Right() - value.TextAdvance())
        end)
        return row
    end,

    --- Makes a row of the list a button: it lights up under the cursor.
    ---@param self UICustomLobbyOptionsPanel
    ---@param row Group
    ---@param onClick fun()
    MakeClickable = function(self, row, onClick)
        local hover = Style.HoverOverlay(row)
        Layouter(hover):Fill(row):Over(row, 20):End()
        row:EnableHitTest()
        row.HandleEvent = function(_, event)
            if event.Type == 'MouseEnter' then
                hover:SetHovered(true)
            elseif event.Type == 'MouseExit' then
                hover:SetHovered(false)
            elseif event.Type == 'ButtonPress' and event.Modifiers.Left then
                onClick()
                return true
            end
            return false
        end
    end,

    --- Shows the scrollbar only when the grid overflows.
    ---@param self UICustomLobbyOptionsPanel
    UpdateScrollbar = function(self)
        if not self.Scrollbar then
            return
        end
        if self.OptionsGrid:IsScrollable("Vert") then
            self.Scrollbar:Show()
        else
            self.Scrollbar:Hide()
        end
    end,

    ---@param self UICustomLobbyOptionsPanel
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

---@param parent Control
---@return UICustomLobbyOptionsPanel
Create = function(parent)
    return CustomLobbyOptionsPanel(parent)
end
