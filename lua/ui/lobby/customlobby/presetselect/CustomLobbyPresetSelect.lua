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

-- The setup-presets dialog: a host-only list of named setup snapshots (map / options / mods /
-- restrictions) you can Load / Save / Rename / Delete — the customlobby-native rebuild of the legacy
-- `/lua/ui/lobby/presets.lua` dialog. Built to the map/mod-select shape (areas layout, three-phase
-- init, Popup singleton).
--
-- It is a transient picker, NOT a model component: it owns no synced state. Persistence is in
-- CustomLobbyPresets (pure prefs); applying a preset to the synced launch state is host-authoritative
-- and goes through the controller intents (`RequestLoadSetupPreset` / `RequestSaveSetupPreset`).
--
-- Scope note (§ O): a preset is **setup-only** — scenario / options / mods / restrictions. Players,
-- observers and auto-teams / spawn-mex are not stored (a preset reconfigures a lobby, it doesn't
-- restore a roster). The reserved `lastGame` preset (auto-saved at launch) is shown as a pinned
-- "Last game" entry; rehosting adds the seats from its own capture. See ../CLAUDE.md.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local ItemList = import("/lua/maui/itemlist.lua").ItemList

local CustomLobbyPresets = import("/lua/ui/lobby/customlobby/customlobbypresets.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local CustomLobbyQuestion = import("/lua/ui/lobby/customlobby/customlobbyquestion.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor


-- the five action buttons (Load / Save / Rename / Delete · Close) sit in one row, each a
-- `/BUTTON/medium/` (132×44 unscaled — the same standard button the lobby's Leave/Launch use; the
-- `/BUTTON/` tree isn't in texture-dimensions.csv, these dims are from the DDS headers). The dialog
-- is sized to hold 5×132 + the inter-button gaps + padding without overlap.
local DialogWidth = 720
local DialogHeight = 470
local Pad = 12
local ColumnGap = 20
local ListWidth = 250
local ScrollbarInset = 32
local TitleHeight = 32
local ButtonGap = 8
local ActionHeight = 52

local LabelColor = Style.Color.TextBody

--- The user-facing label for a preset name (the reserved last-game key shows as "Last game").
---@param name string
---@return string
local function DisplayName(name)
    if name == CustomLobbyPresets.LastGamePresetName then
        return "Last game"
    end
    return name
end

--- The map's display name for a snapshot, or "(none)" / the raw file when it can't be read.
---@param setup UICustomLobbySetupSnapshot
---@return string
local function MapNameOf(setup)
    local scenarioFile = setup.ScenarioFile
    if not scenarioFile then
        return "(none)"
    end
    local ok, info = pcall(function()
        return import("/lua/ui/maputil.lua").LoadScenario(scenarioFile)
    end)
    if ok and info and info.name then
        return info.name
    end
    return tostring(scenarioFile)
end

--- The read-only fact lines shown for the selected preset.
---@param setup UICustomLobbySetupSnapshot
---@return string[]
local function FactsFor(setup)
    return {
        "Map:  " .. MapNameOf(setup),
        "Mods:  " .. table.getsize(setup.GameMods or {}),
        "Restrictions:  " .. table.getn(setup.Restrictions or {}),
    }
end

---@class UICustomLobbyPresetSelect : Group
---@field Trash TrashBag
---@field OnCloseCb fun()
---@field TitleArea Group
---@field ListArea Group
---@field DetailArea Group
---@field ActionArea Group
---@field Title Text
---@field ListFrame UICustomLobbyBox
---@field PresetList ItemList
---@field Scrollbar Scrollbar
---@field DetailList ItemList
---@field EmptyLabel Text
---@field LoadButton Button
---@field SaveButton Button
---@field RenameButton Button
---@field DeleteButton Button
---@field CloseButton Button
---@field OrderedNames string[]    # actual preset names, parallel to the list rows (0-based +1)
---@field Ready boolean
---@field PresetsObserver LazyVar
local CustomLobbyPresetSelect = ClassUI(Group) {

    ---@param self UICustomLobbyPresetSelect
    ---@param parent Control
    ---@param options { onClose: fun() }
    __init = function(self, parent, options)
        Group.__init(self, parent, "CustomLobbyPresetSelect")

        self.Trash = TrashBag()
        self.OnCloseCb = options.onClose
        self.Ready = false
        self.OrderedNames = {}

        -- areas
        self.TitleArea = Group(self, "TitleArea")
        self.ListArea = Group(self, "ListArea")
        self.DetailArea = Group(self, "DetailArea")
        self.ActionArea = Group(self, "ActionArea")

        self.Title = UIUtil.CreateText(self.TitleArea, "Setup presets", Style.Size.Hero, Style.Font.Title)
        self.Title:DisableHitTest()

        --#region preset list (left)
        self.ListFrame = Style.Frame(self.ListArea, 'well', 0)
        self.PresetList = ItemList(self.ListArea)
        self.PresetList:SetFont(Style.Font.Body, Style.Size.Label)
        self.PresetList:SetColors(Style.Color.TextBody, Style.Color.Transparent,
            Style.Color.White, Style.Color.Selected, Style.Color.White, Style.Color.RowHover)
        self.PresetList:ShowMouseoverItem(true)
        self.PresetList.OnClick = function(control, row, event)
            control:SetSelection(row)
            self:OnSelectRow(row)
        end
        self.PresetList.OnKeySelect = function(control, row)
            self:OnSelectRow(row)
        end
        self.PresetList.OnDoubleClick = function(control, row)
            self:OnSelectRow(row)
            self:LoadSelected()
        end

        self.EmptyLabel = UIUtil.CreateText(self.ListArea, "No saved presets", Style.Size.Label, Style.Font.Body)
        self.EmptyLabel:SetColor(Style.Color.TextSecondary)
        self.EmptyLabel:DisableHitTest()
        self.EmptyLabel:Hide()
        --#endregion

        --#region detail (right) — a read-only fact list
        self.DetailList = ItemList(self.DetailArea)
        self.DetailList:SetFont(Style.Font.Body, Style.Size.Body)
        self.DetailList:SetColors(LabelColor, Style.Color.Transparent)
        self.DetailList:DisableHitTest()
        --#endregion

        --#region actions
        self.LoadButton = Controls.CreateDialogButton(self.ActionArea, "<LOC _Load>Load",
            function(modifiers) self:LoadSelected(modifiers and modifiers.Shift)   -- Shift keeps the map (Story L176)
            end,
            "Apply the selected preset's map, options, mods and restrictions to the lobby (host only). Shift-click to keep the current map and apply only the rest.")

        self.SaveButton = Controls.CreateDialogButton(self.ActionArea, "<LOC _Save>Save",
            function(modifiers) self:PromptSave() end,
            "Save the current lobby setup as a named preset.")

        self.RenameButton = Controls.CreateDialogButton(self.ActionArea, "<LOC _Rename>Rename",
            function(modifiers) self:PromptRename() end,
            "Rename the selected preset.")

        self.DeleteButton = Controls.CreateDialogButton(self.ActionArea, "<LOC _Delete>Delete",
            function(modifiers) self:DeleteSelected() end,
            "Delete the selected preset.")

        self.CloseButton = Controls.CreateDialogButton(self.ActionArea, "<LOC _Close>Close",
            function(modifiers) self.OnCloseCb() end)
        --#endregion
    end,

    ---@param self UICustomLobbyPresetSelect
    __post_init = function(self)
        self.Width:Set(LayoutHelpers.ScaleNumber(DialogWidth))
        self.Height:Set(LayoutHelpers.ScaleNumber(DialogHeight))

        --#region areas
        Layouter(self.TitleArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AtTopIn(self, Pad):Height(TitleHeight):End()
        Layouter(self.ActionArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AtBottomIn(self, Pad):Height(ActionHeight):End()
        Layouter(self.ListArea)
            :AtLeftIn(self, Pad):Width(ListWidth)
            :AnchorToBottom(self.TitleArea, Pad):AnchorToTop(self.ActionArea, Pad)
            :End()
        Layouter(self.DetailArea)
            :AnchorToRight(self.ListArea, ColumnGap):AtRightIn(self, Pad)
            :AnchorToBottom(self.TitleArea, Pad):AnchorToTop(self.ActionArea, Pad)
            :End()
        --#endregion

        Layouter(self.Title):AtHorizontalCenterIn(self.TitleArea):AtVerticalCenterIn(self.TitleArea):End()

        --#region list + detail
        Layouter(self.PresetList):AtLeftIn(self.ListArea):AtTopIn(self.ListArea):AtBottomIn(self.ListArea):End()
        self.PresetList.Right:Set(function() return self.ListArea.Right() - LayoutHelpers.ScaleNumber(ScrollbarInset) end)
        self.Scrollbar = UIUtil.CreateVertScrollbarFor(self.PresetList)
        Layouter(self.EmptyLabel):AtHorizontalCenterIn(self.ListArea):AtVerticalCenterIn(self.ListArea):End()

        Layouter(self.DetailList):AtLeftIn(self.DetailArea):AtTopIn(self.DetailArea):AtBottomIn(self.DetailArea):End()
        self.DetailList.Right:Set(function() return self.DetailArea.Right() - LayoutHelpers.ScaleNumber(ScrollbarInset) end)
        --#endregion

        --#region actions: Load / Save / Rename / Delete cluster on the left, Close on the right
        Layouter(self.LoadButton):AtLeftIn(self.ActionArea):AtVerticalCenterIn(self.ActionArea):End()
        Layouter(self.SaveButton):AnchorToRight(self.LoadButton, ButtonGap):AtVerticalCenterIn(self.ActionArea):End()
        Layouter(self.RenameButton):AnchorToRight(self.SaveButton, ButtonGap):AtVerticalCenterIn(self.ActionArea):End()
        Layouter(self.DeleteButton):AnchorToRight(self.RenameButton, ButtonGap):AtVerticalCenterIn(self.ActionArea):End()
        Layouter(self.CloseButton):AtRightIn(self.ActionArea):AtVerticalCenterIn(self.ActionArea):End()
        --#endregion
    end,

    --- Post-mount first render (the opener calls this after Popup centres the dialog).
    ---@param self UICustomLobbyPresetSelect
    Initialize = function(self)
        self.Ready = true
        -- also when the client changes them
        self.PresetsObserver = self.Trash:Add(LazyVarDerive(CustomLobbyPresets.Revision, function(revisionLazy)
            revisionLazy()
            self:RefreshList(self:NameForRow(self.PresetList:GetSelection()))
        end))
    end,

    --- Rebuilds the preset list from prefs, preserving the selection by name where possible.
    ---@param self UICustomLobbyPresetSelect
    ---@param keepName? string
    RefreshList = function(self, keepName)
        local presets = CustomLobbyPresets.GetPresets()
        self.OrderedNames = {}
        self.PresetList:DeleteAllItems()
        for _, preset in presets do
            table.insert(self.OrderedNames, preset.Name)
            self.PresetList:AddItem(" " .. DisplayName(preset.Name))
        end
        if self.PresetList:NeedsScrollBar() then
            self.Scrollbar:Show()
        else
            self.Scrollbar:Hide()
        end

        local count = table.getn(self.OrderedNames)
        if count == 0 then
            self.EmptyLabel:Show()
            self:OnSelectRow(nil)
            return
        end
        self.EmptyLabel:Hide()

        -- restore the previous selection by name, else select the first row
        local select = 0
        if keepName then
            for index, name in self.OrderedNames do
                if name == keepName then
                    select = index - 1
                    break
                end
            end
        end
        self.PresetList:SetSelection(select)
        self:OnSelectRow(select)
    end,

    --- The actual preset name for a 0-based list row, or nil.
    ---@param self UICustomLobbyPresetSelect
    ---@param row number | nil
    ---@return string | nil
    NameForRow = function(self, row)
        if type(row) ~= 'number' then
            return nil
        end
        return self.OrderedNames[row + 1]
    end,

    --- Updates the detail panel + button enablement for the selected row (nil = no selection).
    ---@param self UICustomLobbyPresetSelect
    ---@param row number | nil
    OnSelectRow = function(self, row)
        local name = self:NameForRow(row)
        self.DetailList:DeleteAllItems()
        if not name then
            self.LoadButton:Disable()
            self.RenameButton:Disable()
            self.DeleteButton:Disable()
            return
        end

        -- loading applies to the synced launch state (host-authoritative `ApplySetup`), so only the
        -- host may Load; a client can still Save / Rename / Delete its own local presets (Story L175)
        if CustomLobbyLocalModel.GetSingleton().IsHost() then
            self.LoadButton:Enable()
        else
            self.LoadButton:Disable()
        end
        self.DeleteButton:Enable()
        -- the reserved last-game entry can't be renamed (its name is the rehost contract)
        if name == CustomLobbyPresets.LastGamePresetName then
            self.RenameButton:Disable()
        else
            self.RenameButton:Enable()
        end

        local setup = CustomLobbyPresets.GetPreset(name)
        if setup then
            for _, line in FactsFor(setup) do
                self.DetailList:AddItem(line)
            end
        end
    end,

    --- Loads (applies) the selected preset and closes the dialog.
    ---@param self UICustomLobbyPresetSelect
    ---@param keepMap? boolean   # keep the lobby's current map, apply the rest
    LoadSelected = function(self, keepMap)
        local name = self:NameForRow(self.PresetList:GetSelection())
        if not name then
            return
        end
        CustomLobbyController.RequestLoadSetupPreset(name, keepMap and true or false)
        self.OnCloseCb()
    end,

    --- Prompts for a name and saves the current lobby setup as a preset.
    ---@param self UICustomLobbyPresetSelect
    PromptSave = function(self)
        CustomLobbyQuestion.Prompt("Name this preset", nil, function(name)
            if name == "" then
                return
            end
            CustomLobbyController.RequestSaveSetupPreset(name)
            self:RefreshList(name)
        end)
    end,

    --- Prompts for a new name and renames the selected preset.
    ---@param self UICustomLobbyPresetSelect
    PromptRename = function(self)
        local oldName = self:NameForRow(self.PresetList:GetSelection())
        if not oldName or oldName == CustomLobbyPresets.LastGamePresetName then
            return
        end
        CustomLobbyQuestion.Prompt("Rename preset", oldName, function(newName)
            if CustomLobbyPresets.RenamePreset(oldName, newName) then
                self:RefreshList(newName)
            end
        end)
    end,

    --- Deletes the selected preset.
    ---@param self UICustomLobbyPresetSelect
    DeleteSelected = function(self)
        local name = self:NameForRow(self.PresetList:GetSelection())
        if not name then
            return
        end
        CustomLobbyPresets.DeletePreset(name)
        self:RefreshList()
    end,

    ---@param self UICustomLobbyPresetSelect
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

-------------------------------------------------------------------------------
--#region Singleton + open / close

local Handle = CustomLobbyDialog.CreateHandle()

--- Opens the setup-presets dialog over `parent` (host-only entry point — the action-bar button).
---@param parent? Control
function Open(parent)
    Handle:Open(parent, function(frame, close)
        return CustomLobbyPresetSelect(frame, { onClose = close })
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
