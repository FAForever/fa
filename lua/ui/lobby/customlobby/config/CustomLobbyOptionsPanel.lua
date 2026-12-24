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

-- The Options tab of the config interface: the current option values, grouped
-- into Lobby / Scenario / one section per mod (Story 177), each collapsible by a click on its header
-- (Story 178), with a hide-defaults toggle. Every player sees it, so the help tooltips below are how a
-- non-host reads what an option does (Story 179). The grid fills the whole
-- panel.
--
-- While the setup can be changed (`canEdit`: the host, and not everyone is ready), a click on an option lists
-- its values and the picked one is set right away, through the same intent as the options dialog. For everyone
-- else the list only shows.
--
-- It looks like the list of the options dialog (`CustomLobbyOptionColumn`): an option that is not at its default has a
-- bar at its start and a tinted ground, and the values stand in drop-downs while they can be changed. An option's help
-- shows as a tooltip on its label, with the map or mod it comes from. All of this is read straight from the **options
-- derived model** (categorized, enriched, schema-cached) — the panel does no schema gathering or value interpretation
-- itself.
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

local CustomLobbyOptionsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyoptionsderivedmodel.lua")

local CustomLobbyUnitSelect = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitselect.lua")
local CustomLobbyRestrictionsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyrestrictionsderivedmodel.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

local MinRowHeight = 30    -- the option's name on the left, its value on the right; a drop-down stands in it
local HeadHeight = 24      -- the checkbox over the list
local ScrollGap = 18       -- the scrollbar's gutter
local ValueShare = 0.46      -- of a row's width: a drop-down, and the most a value may take as text
local EdgeWidth = 3          -- the bar at the start of a changed option's row
local LabelLeft = 14
local LabelMaxChars = 24
local ListRows = 10          -- a value list shows this many at once
local ListMinShare = 0.5     -- of a row's width
local ListPadding = 44       -- next to the longest value: the list's border and scrollbar

local OptionUtil = import("/lua/ui/optionutil.lua")
local EscapeHandler = import("/lua/ui/dialogs/eschandler.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyView = import("/lua/ui/lobby/customlobby/customlobbyview.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")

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

--- The height of a row, unscaled: that of the options dialog.
---@return number
local function CurrentRowHeight()
    return math.max(MinRowHeight, CustomLobbyView.GetRowHeight())
end

--- Shows a drop-down as it is, under the cursor ('over') or with its list open ('down').
---@param box Combo
---@param state 'up' | 'over' | 'down'
local function PaintValueBox(box, state)
    local art = box.buttonBitmaps
    box._btnLeft:SetTexture(art.left[state])
    box._btnMid:SetTexture(art.mid[state])
    box._btnRight:SetTexture(art.right[state])
end

---@class UICustomLobbyOptionsPanel : Bitmap
---@field RowHeight number             # unscaled
---@field RowHeightObserver LazyVar      # it follows the size of the game's window
---@field Trash TrashBag
---@field Ready boolean
---@field HideDefaults boolean
---@field HideDefaultsToggle Checkbox
---@field OptionsGrid Grid
---@field Scrollbar Scrollbar | false
---@field Empty Text
---@field CanEdit LazyVar<boolean>
---@field Editable boolean              # what `CanEdit` was when the rows were made
---@field ValueList Combo | false       # the open list of an option's values
---@field ValueBox Combo | false        # of the row whose list is open
---@field ClosedBox Combo | false       # of the row whose list the current click has closed
---@field EditObserver LazyVar
---@field OptionsObserver LazyVar
---@field RestrictionsObserver LazyVar
local CustomLobbyOptionsPanel = ClassUI(Bitmap) {

    ---@param self UICustomLobbyOptionsPanel
    ---@param parent Control
    ---@param canEdit LazyVar<boolean>
    __init = function(self, parent, canEdit)
        Bitmap.__init(self, parent)
        self:SetSolidColor(Style.Color.Transparent)
        self:DisableHitTest()

        self.Trash = TrashBag()
        self.Ready = false
        self.HideDefaults = HideDefaults
        self.Scrollbar = false
        self.CanEdit = canEdit
        self.Editable = canEdit() and true or false
        self.ValueList = false
        self.ValueBox = false
        self.ClosedBox = false
        self.RowHeight = CurrentRowHeight()

        self.HideDefaultsToggle = Controls.CreateCheckbox(self, "<LOC customlobby_0051>Only changed options", true, Style.Size.Small)
        self.HideDefaultsToggle:SetCheck(self.HideDefaults, true)
        self.HideDefaultsToggle.OnCheck = function(control, checked)
            self.HideDefaults = checked
            HideDefaults = checked
            self:Refresh()
        end
        Tooltip.AddControlTooltipManual(self.HideDefaultsToggle, "<LOC customlobby_0051>Only changed options",
            "Show only the options that have been changed from their default value.")

        -- the one column is as wide as the grid (the rows bind to it), so the item width doesn't matter
        self.OptionsGrid = Grid(self, 1, self.RowHeight)
        -- an open value list hangs on its row, so it closes when the rows move
        local scrollSetTop = self.OptionsGrid.ScrollSetTop
        self.OptionsGrid.ScrollSetTop = function(grid, axis, top)
            self:CloseValueList()
            scrollSetTop(grid, axis, top)
        end
        self.Empty = UIUtil.CreateText(self, "All options at default", Style.Size.Body, Style.Font.Body)
        self.Empty:SetColor(Style.Color.TextSecondary)
        self.Empty:DisableHitTest()
        self.Empty:Hide()

        -- the panel is created/destroyed with its tab, so it's always the live/visible panel while
        -- it exists — the observer just rebuilds (Refresh is Ready-gated); no show/hide juggling. One
        -- subscription: the derived model already joins scenario + mods + values into the bundle.
        self.OptionsObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyOptionsDerivedModel.GetOptionsVar(), function(lazy) lazy(); self:Refresh() end))
        self.RestrictionsObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyRestrictionsDerivedModel.GetRestrictionsVar(), function(lazy) lazy(); self:Refresh() end))
        -- it is worked out again whenever any seat changes, so only a different answer rebuilds the rows
        self.EditObserver = self.Trash:Add(LazyVarDerive(canEdit, function(lazy)
            local editable = lazy() and true or false
            if editable ~= self.Editable then
                self.Editable = editable
                self:Refresh()
            end
        end))
    end,

    ---@param self UICustomLobbyOptionsPanel
    __post_init = function(self, parent)
        Layouter(self):Fill(parent):End()
        Layouter(self.HideDefaultsToggle):AtLeftIn(self):AtTopIn(self):End()
        Layouter(self.OptionsGrid)
            :AtLeftIn(self):AtRightIn(self, ScrollGap)
            :AtTopIn(self, HeadHeight)
            :End()
        -- the list ends with a whole option
        self.OptionsGrid.Height:Set(function()
            local row = LayoutHelpers.ScaleNumber(CurrentRowHeight())
            return math.max(1, math.floor((self.Bottom() - self.OptionsGrid.Top()) / row)) * row
        end)
        Layouter(self.Empty):AtHorizontalCenterIn(self.OptionsGrid):AtTopIn(self.OptionsGrid, 8):End()
    end,

    --- Builds the grid's scrollbar + does the first render. Called by the tabs container after it
    --- has sized the panel (the grid needs a concrete height — three-phase init, /lua/ui/CLAUDE.md § 1).
    ---@param self UICustomLobbyOptionsPanel
    Initialize = function(self)
        self.Ready = true
        self.Scrollbar = UIUtil.CreateLobbyVertScrollbar(self.OptionsGrid, 2)
        UIUtil.ForwardWheelToScroll(self.OptionsGrid, self.OptionsGrid)
        self:Refresh()
        self:FollowWindow()
    end,

    --- Gives the rows another height when the game's window becomes high enough for it, or too low.
    ---@param self UICustomLobbyOptionsPanel
    FollowWindow = function(self)
        local height = self.Trash:Add(LazyVarCreate(self.RowHeight))
        height:Set(CurrentRowHeight)
        self.RowHeightObserver = self.Trash:Add(LazyVarDerive(height, function(heightLazy)
            if heightLazy() == self.RowHeight then
                return
            end
            -- once everything has its new place
            ForkThread(function()
                WaitFrames(1)
                local now = CurrentRowHeight()
                if IsDestroyed(self) or now == self.RowHeight then
                    return
                end
                self.RowHeight = now
                self:CloseValueList()
                self.OptionsGrid:SetDimensions(1, now)
                self:Refresh()
            end)
        end))
    end,

    --- Rebuilds the options grid from the derived model's categories, with the hide-defaults filter
    --- applied; it stays scrolled to where it was. The bundle is already split + enriched, so the panel only filters + lays out.
    ---@param self UICustomLobbyOptionsPanel
    Refresh = function(self)
        if not self.Ready then
            return
        end
        local options = CustomLobbyOptionsDerivedModel.GetOptions()

        local sections = {}
        -- the unit restrictions come first: they are rare, and every player should notice them
        local restricted = {}
        for _, item in CustomLobbyRestrictionsDerivedModel.GetRestrictions().Items do
            table.insert(restricted, {
                Label = item.Name, Help = item.Tooltip, ValueText = LOC("<LOC customlobby_0064>Restricted"),
                OnClick = function() CustomLobbyUnitSelect.Open(GetFrame(0)) end,
            })
        end
        if table.getn(restricted) > 0 then
            table.insert(sections, { Category = { Key = 'units', Title = "<LOC tooltipui0211>Units" }, Options = restricted })
        end
        for _, category in options.Categories do
            local visible = {}
            for _, option in category.Options do
                if not (self.HideDefaults and option.IsDefault) then
                    table.insert(visible, option)
                end
            end
            if table.getn(visible) > 0 then
                table.insert(sections, { Category = category, Options = visible })
            end
        end

        -- a header only where there is more than one section to tell apart
        local rows = {}
        local titled = table.getn(sections) > 1
        for _, section in sections do
            local category = section.Category
            local collapsed = titled and Collapsed[category.Key] and true or false
            if titled then
                table.insert(rows, { Header = category.Title, Key = category.Key, Collapsed = collapsed, Count = table.getn(section.Options) })
            end
            if not collapsed then
                for _, option in section.Options do
                    table.insert(rows, { Option = option })
                end
            end
        end

        self:CloseValueList()
        local _, _, scrolled = self.OptionsGrid:GetScrollValues("Vert")
        self.OptionsGrid:DeleteAndDestroyAll(true)
        if table.getn(rows) > 0 then
            self.Empty:Hide()
            self.OptionsGrid:AppendCols(1, true)
            self.OptionsGrid:AppendRows(table.getn(rows), true)
            for index, row in rows do
                local control = row.Header and self:CreateSectionHeader(row)
                    or self:CreateOptionRow(row.Option)
                self.OptionsGrid:SetItem(control, 1, index, true)
            end
            self.OptionsGrid:EndBatch()
            self.OptionsGrid:ScrollSetTop("Vert", scrolled + 1)
        else
            self.Empty:Show()
        end
        self:UpdateScrollbar()
    end,

    --- Builds a section header (Lobby / Scenario / one per mod): in capitals on a lighter ground. A click collapses or
    --- expands the section (Story 178); a collapsed one shows how many options it hides.
    ---@param self UICustomLobbyOptionsPanel
    ---@param header { Header: string, Key: string, Collapsed: boolean, Count: number }
    ---@return Group
    CreateSectionHeader = function(self, header)
        local row = Group(self.OptionsGrid)
        LayoutHelpers.SetHeight(row, self.RowHeight)
        row.Width:Set(function() return self.OptionsGrid.Width() end)

        local ground = Style.HeadingGround(row)
        local hover = Style.HoverOverlay(row)
        Layouter(hover):Fill(row):Over(ground, 1):End()

        local title = Truncate(LOC(header.Header), LabelMaxChars)
        if header.Collapsed then
            title = title .. " (" .. header.Count .. ")"
        end
        local label = Controls.CreateCaption(row, title)
        label:SetColor(Style.Color.TextBright)
        Layouter(label):AtLeftIn(row, 6):AtVerticalCenterIn(row):Over(ground, 2):End()

        local marker = UIUtil.CreateText(row, header.Collapsed and "+" or "–", Style.Size.Label, Style.Font.Strong)
        marker:SetColor(Style.Color.TextBright)
        marker:DisableHitTest()
        Layouter(marker):AtRightIn(row, 8):AtVerticalCenterIn(row):Over(ground, 2):End()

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

    --- Builds an option: its name and on the right its value. Both have their help as tooltip. While the setup can be
    --- changed, the value stands in a drop-down and a click on the row lists what the option can be. Everything is
    --- pre-resolved on the bundle.
    ---@param self UICustomLobbyOptionsPanel
    ---@param option UICustomLobbyOption
    ---@return Group
    CreateOptionRow = function(self, option)
        local row = Group(self.OptionsGrid)
        LayoutHelpers.SetHeight(row, self.RowHeight)
        row.Width:Set(function() return self.OptionsGrid.Width() end)

        -- the restricted units have no default
        if option.IsDefault == false then
            local ground = Bitmap(row)
            ground:SetSolidColor(Style.Color.RowChanged)
            ground:DisableHitTest()
            Layouter(ground):Fill(row):End()
            local edge = Bitmap(row)
            edge:SetSolidColor(Style.Color.RowChangedEdge)
            edge:DisableHitTest()
            Layouter(edge):AtLeftIn(row):AtTopIn(row):AtBottomIn(row):Width(EdgeWidth):Over(row, 2):End()
        end
        local line = Style.Divider(row)
        Layouter(line):AtLeftIn(row):AtRightIn(row):AtBottomIn(row):Height(1):Over(row, 2):End()

        -- the restricted units have no values to pick from either
        local values = option.Option and option.Option.values
        local box = false
        local value
        if self.Editable and values and table.getn(values) > 0 then
            -- only the look of a drop-down: its own list would run out of the window (see `OpenValueList`)
            box = Controls.CreateCombo(row, 1)
            box:AddItems({ option.ValueText }, 1)
            box:DisableHitTest(true)
            Layouter(box):AtRightIn(row, 2):AtVerticalCenterIn(row):Over(row, 3):End()
            box.Width:Set(function() return math.floor(row.Width() * ValueShare) end)
            value = box
        else
            value = UIUtil.CreateText(row, option.ValueText, Style.Size.Label, Style.Font.Body)
            value:SetColor(Style.Color.TextBright)
            value:DisableHitTest()
            Layouter(value):AtRightIn(row, 8):AtVerticalCenterIn(row):Over(row, 3):End()
            Controls.CutOff(value, function() return math.floor(row.Width() * ValueShare) end)      -- sets a width of its own, so it goes first
            value.Width:Set(function()
                return math.min(math.floor(row.Width() * ValueShare), math.ceil(value.TextAdvance()))
            end)
        end

        local label = UIUtil.CreateText(row, option.Label, Style.Size.Label, Style.Font.Body)
        label:SetColor(Style.Color.TextBody)
        label:DisableHitTest()
        Layouter(label):AtLeftIn(row, LabelLeft):AnchorToLeft(value, 6):AtVerticalCenterIn(row):Over(row, 3):End()
        Controls.CutOff(label)

        local hover = false
        if option.OnClick then
            hover = Style.HoverOverlay(row)
            Layouter(hover):Fill(row):End()
        end

        local valueZone = self:CreateRowZone(row, box, option, hover)
        Layouter(valueZone):AnchorToRight(label, 2):AtRightIn(row):AtTopIn(row):AtBottomIn(row):Over(row, 20):End()
        local labelZone = self:CreateRowZone(row, box, option, hover)
        Layouter(labelZone):AtLeftIn(row):AnchorToLeft(valueZone):AtTopIn(row):AtBottomIn(row):Over(row, 20):End()
        if option.ValueHelp then
            Tooltip.AddControlTooltipManual(valueZone, option.ValueText, option.ValueHelp)
        end
        local help = option.Help or ""
        if option.Origin then
            local origin = (option.Origin.Kind == 'scenario' and "Map: " or "Mod: ") .. option.Origin.Name
            help = help == "" and origin or help .. " (" .. origin .. ")"
        end
        if help ~= "" then
            Tooltip.AddControlTooltipManual(labelZone, option.Label, help)
        end
        return row
    end,

    --- A part of an option's row that takes the mouse: it carries a tooltip and, with a drop-down, opens the values. The row
    --- of a restricted unit has no values, a click on it opens the unit restrictions.
    ---@param self UICustomLobbyOptionsPanel
    ---@param row Group
    ---@param box Combo | false
    ---@param option UICustomLobbyOption
    ---@param hover Bitmap | false
    ---@return Bitmap
    CreateRowZone = function(self, row, box, option, hover)
        local zone = Bitmap(row)
        zone:SetSolidColor(Style.Color.Transparent)
        zone.HandleEvent = function(_, event)
            if hover and (event.Type == 'MouseEnter' or event.Type == 'MouseExit') then
                hover:SetHovered(event.Type == 'MouseEnter')
                return false
            elseif hover and event.Type == 'ButtonPress' and event.Modifiers.Left then
                Tooltip.DestroyMouseoverDisplay()
                option.OnClick()
                return true
            elseif not box then
                return false
            end
            if (event.Type == 'MouseEnter' or event.Type == 'MouseExit') and self.ValueBox ~= box then
                PaintValueBox(box, event.Type == 'MouseEnter' and 'over' or 'up')
            elseif (event.Type == 'ButtonPress' or event.Type == 'ButtonDClick') and event.Modifiers.Left then
                Tooltip.DestroyMouseoverDisplay()
                -- the second click closes the list, and the drop-down may have done so already
                if self.ValueBox == box then
                    self:CloseValueList()
                elseif self.ClosedBox ~= box then
                    self:OpenValueList(row, option, box)
                end
                return true
            end
            return false
        end
        return zone
    end,

    --- Lists the values of an option under its row, or over it where the screen ends; the picked one is set right
    --- away. It is the drop-down of the options dialog with only its list to see: the row shows the value itself.
    ---@param self UICustomLobbyOptionsPanel
    ---@param row Group
    ---@param option UICustomLobbyOption
    ---@param box Combo
    OpenValueList = function(self, row, option, box)
        self:CloseValueList()

        local schema = option.Option
        local current = OptionUtil.FindValueIndex(schema, option.ValueKey)
        local labels = OptionUtil.ValueLabels(schema)
        local combo = Controls.CreateCombo(self, ListRows)
        combo:AddItems(labels, current)
        for _, part in { combo._btnLeft, combo._btnMid, combo._btnRight, combo._text } do
            part:SetAlpha(0.0)
        end

        local widest = math.floor(row.Width() * ListMinShare)
        for _, text in ipairs(labels) do
            widest = math.max(widest, combo._list:GetStringAdvance(LOC(text)) + LayoutHelpers.ScaleNumber(ListPadding))
        end
        -- fixed numbers: the row is gone as soon as the options change
        local right, top, bottom = row.Right(), row.Top(), row.Bottom()
        local listHeight = combo._dropdown.Height()
        if bottom + listHeight > GetFrame(0).Bottom() then
            bottom = top - listHeight
        end
        local width = math.min(widest, row.Width())
        Layouter(combo):Left(right - width):Top(bottom - combo.Height()):Over(self, 50):End()
        combo.Width:Set(width)

        combo.OnClick = function(_, index)
            self:CloseValueList()
            if index ~= current then
                CustomLobbyController.RequestSetGameOption(option.Key, OptionUtil.ValueKeyOf(schema.values[index]))
            end
        end
        combo.OnHide = function(control)
            if self.ValueList == control then
                self:CloseValueList()
            end
        end
        self.ValueList = combo
        self.ValueBox = box
        PaintValueBox(box, 'down')
        EscapeHandler.PushEscapeHandler(function() self:CloseValueList() end)

        -- after this click, which would close the list again
        ForkThread(function()
            WaitFrames(1)
            if self.ValueList == combo and not IsDestroyed(combo) then
                combo:HandleEvent({ Type = 'ButtonPress', Modifiers = { Left = true } })
                combo._list:ShowItem(current - 1)
            end
        end)
    end,

    ---@param self UICustomLobbyOptionsPanel
    CloseValueList = function(self)
        local combo = self.ValueList
        if not combo then
            return
        end
        self.ValueList = false
        self.ClosedBox = self.ValueBox
        ForkThread(function()
            WaitFrames(1)
            self.ClosedBox = false
        end)
        if not IsDestroyed(self.ValueBox) then
            PaintValueBox(self.ValueBox, 'up')
        end
        self.ValueBox = false
        EscapeHandler.PopEscapeHandler()
        if IsDestroyed(combo) then
            return
        end
        -- hidden first: the drop-downs remember which of them is open
        combo._listhidden = true
        combo._dropdown:SetHidden(true)
        -- it may be in the middle of handling the click that closes it
        ForkThread(function()
            WaitFrames(1)
            if not IsDestroyed(combo) then
                combo:Destroy()
            end
        end)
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
        -- lets go of the colours, which outlive it
        Bitmap.OnDestroy(self)
        self:CloseValueList()
        self.Trash:Destroy()
    end,
}

---@param parent Control
---@param canEdit LazyVar<boolean>     # whether the local player can change the options right now
---@return UICustomLobbyOptionsPanel
Create = function(parent, canEdit)
    return CustomLobbyOptionsPanel(parent, canEdit)
end
