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

-- The mod column of the options dialog: the installed mods in two tabs, the player's own UI mods and the sim
-- mods of the game, with a search, the saved presets, and buttons that switch the listed ones on or off.
--
-- It works on a selection of its own and owns no synced state: `OnChanged` hands every new selection to the
-- dialog, which applies it on OK. Requirements and conflicts are resolved by `ModUtilities`. The dialog with
-- the details of each mod is `CustomLobbyModSelect`, for the main menu.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")
local ModUtilities = import("/lua/ui/modutilities.lua")

local CustomLobbyModCatalog = import("/lua/ui/lobby/customlobby/modselect/customlobbymodcatalog.lua")
local CustomLobbyModList = import("/lua/ui/lobby/customlobby/modselect/customlobbymodlist.lua")
local CustomLobbyPickerColumn = import("/lua/ui/lobby/customlobby/optionselect/customlobbypickercolumn.lua").CustomLobbyPickerColumn
local CustomLobbyContextMenu = import("/lua/ui/lobby/customlobby/customlobbycontextmenu.lua")
local CustomLobbyQuestion = import("/lua/ui/lobby/customlobby/customlobbyquestion.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

local UITab, SimTab = 1, 2
local TooltipMaxChars = 400

---@class UICustomLobbyModColumn : UICustomLobbyPickerColumn
---@field Selection UIModSelection
---@field Viewing boolean                   # the sim mods are the host's: only those that are on, and they stay on
---@field ListedFirst UIModSelection         # the selection the list is sorted by
---@field OnChanged fun(selection: UIModSelection)
---@field List UICustomLobbyModList
---@field Empty Text
---@field Mods UILobbyModInfo[]
---@field Filtered UILobbyModInfo[]
---@field Ready boolean
---@field ModsObserver LazyVar
local CustomLobbyModColumn = ClassUI(CustomLobbyPickerColumn) {

    ---@param self UICustomLobbyModColumn
    ---@param parent Control
    ---@param selection UIModSelection
    ---@param onChanged fun(selection: UIModSelection)
    ---@param viewing? boolean
    __init = function(self, parent, selection, onChanged, viewing)
        CustomLobbyPickerColumn.__init(self, parent, { Title = "Mods", Sign = 'mods' })
        self.Selection = table.copy(selection)
        self.ListedFirst = self.Selection
        self.OnChanged = onChanged
        self.Viewing = viewing or false
        self.Mods = CustomLobbyModCatalog.GetMods()
        self.Filtered = {}
        self.Ready = false

        self:SetTabs({
            { Title = "UI", Body = "<LOC customlobby_0136>Your own mods. They change only your interface; every player has their own. What they add to the lobby itself comes with the next lobby." },
            { Title = "Sim", Body = self.Viewing and "<LOC customlobby_0122>The mods of the game, which the host picks."
                or "The mods of the game. They change it for everyone, so every player needs them, and the game is unranked." },
        }, function() self:Relist() end)
        self:SetSearch("", "Filter the list by mod name or author.", function() self:Relist() end, {
            Sign = 'folder', Label = "<LOC customlobby_0040>Presets", Title = "<LOC lobui_0424>Presets", Body = "Save this selection of mods, or load a saved one.",
            OnClick = function() self:OpenPresets() end,
        })
        self:SetFooter({
            {
                Label = "<LOC customlobby_0058>All on", Title = "<LOC customlobby_0058>All on", Body = "Switch every listed mod on.",
                OnClick = function() self:SwitchListed(true) end,
            },
            {
                Label = "<LOC customlobby_0059>All off", Title = "<LOC customlobby_0059>All off", Body = "Switch every listed mod off.",
                OnClick = function() self:SwitchListed(false) end,
            },
        })

        self.List = CustomLobbyModList.Create(self.Body, true)
        self.List:SetCanToggle(function(mod) return self:CanSwitch(mod) end)
        self.List.OnToggle = function(mod, checked) self:Switch(mod, checked) end
        self.List.OnSelect = function(mod)
            self.List:SetSelection(false)
            self:Switch(mod, not self.Selection[mod.uid])
        end
        self.List.OnHover = function(mod, row) self:ShowTooltip(mod, row) end

        self.Empty = UIUtil.CreateText(self.Body, "<LOC customlobby_0067>No mods found", Style.Size.Label, Style.Font.Body)
        self.Empty:SetColor(Style.Color.TextSecondary)
        self.Empty:DisableHitTest()
        self.Empty:Hide()

        self.ModsObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyModCatalog.GetModsVar(), function(modsLazy)
                self.Mods = modsLazy()
                self:Relist()
            end))
        CustomLobbyModCatalog.EnsureLoaded()
    end,

    ---@param self UICustomLobbyModColumn
    __post_init = function(self)
        CustomLobbyPickerColumn.__post_init(self)
        Layouter(self.List):Fill(self.Body):End()
        Layouter(self.Empty):AtHorizontalCenterIn(self.Body):AtTopIn(self.Body, 12):End()
    end,

    --- Builds the rows; the dialog calls this once the column has its size.
    ---@param self UICustomLobbyModColumn
    Initialize = function(self)
        self.Ready = true
        self.List:Initialize()
        self:Relist()
    end,

    --- Lists the usable mods of the tab that match the search, those that are on first. Switching a mod
    --- doesn't sort the list anew, so its row stays under the cursor.
    ---@param self UICustomLobbyModColumn
    Relist = function(self)
        if not self.Ready then
            return
        end
        local search = self:SearchText()
        local uiOnly = self.ActiveTab == UITab
        self.Filtered = {}
        for _, mod in self.Mods do
            local text = string.lower((mod.title or "") .. " " .. (mod.author or ""))
            if mod.type ~= 'BLACKLISTED' and mod.type ~= 'NO_DEPENDENCY' and (mod.ui_only and true or false) == uiOnly
                and (search == "" or string.find(text, search, 1, true))
                and (uiOnly or not self.Viewing or self.Selection[mod.uid]) then
                table.insert(self.Filtered, mod)
            end
        end

        self.ListedFirst = self.Selection
        local first = self.ListedFirst
        table.sort(self.Filtered, function(a, b)
            if (first[a.uid] and true or false) ~= (first[b.uid] and true or false) then
                return first[a.uid] and true or false
            end
            return string.lower(a.title or a.uid) < string.lower(b.title or b.uid)
        end)

        self.List:SetItems(self.Filtered)
        if table.empty(self.Filtered) then
            self.Empty:Show()
        else
            self.Empty:Hide()
        end
        self:Paint()
    end,

    --- Shows the selection in the list and in the counts.
    ---@param self UICustomLobbyModColumn
    Paint = function(self)
        self.List:SetChecked(self.Selection)
        local ui = table.getsize(ModUtilities.FilterUIMods(self.Selection))
        local sim = table.getsize(ModUtilities.FilterSimMods(self.Selection))
        self.Tabs[UITab]:SetLabel("UI (" .. ui .. ")")
        self.Tabs[SimTab]:SetLabel("Sim (" .. sim .. ")")
        self.Count:SetText(LOCF("<LOC customlobby_0060>%d active", ui + sim))

        local on, off = false, false
        for _, mod in self.Filtered do
            if self.Selection[mod.uid] then
                on = true
            else
                off = true
            end
        end
        local locked = self.Viewing and self.ActiveTab == SimTab
        self.Footer[1]:SetEnabled(off and not locked)
        self.Footer[2]:SetEnabled(on and not locked)
    end,

    ---@param self UICustomLobbyModColumn
    ---@param selection UIModSelection
    SetSelection = function(self, selection)
        if self.Viewing then
            -- a preset or a requirement may bring sim mods along
            selection = table.assimilate(table.copy(ModUtilities.FilterUIMods(selection)), ModUtilities.FilterSimMods(self.Selection))
        end
        self.Selection = selection
        self:Paint()
        self.OnChanged(selection)
    end,

    ---@param self UICustomLobbyModColumn
    ---@param mod UILobbyModInfo
    ---@param on boolean
    Switch = function(self, mod, on)
        if not self:CanSwitch(mod) then
            return
        end
        self:SetSelection(on and ModUtilities.ResolveEnable(self.Selection, mod.uid)
            or ModUtilities.ResolveDisable(self.Selection, mod.uid))
    end,

    ---@param self UICustomLobbyModColumn
    ---@param mod UILobbyModInfo
    ---@return boolean
    CanSwitch = function(self, mod)
        return not self.Viewing or mod.ui_only and true or false
    end,

    --- Takes over the sim mods of the game, next to the UI mods picked here.
    ---@param self UICustomLobbyModColumn
    ---@param gameMods UIModSelection
    SetGameMods = function(self, gameMods)
        self.Selection = table.assimilate(table.copy(ModUtilities.FilterUIMods(self.Selection)), gameMods)
        self:Relist()
    end,

    ---@param self UICustomLobbyModColumn
    ---@param on boolean
    SwitchListed = function(self, on)
        local resolve = on and ModUtilities.ResolveEnable or ModUtilities.ResolveDisable
        local selection = self.Selection
        for _, mod in self.Filtered do
            selection = resolve(selection, mod.uid)
        end
        self:SetSelection(selection)
    end,

    --- Shows who made a mod and what it does while the cursor is on its row.
    ---@param self UICustomLobbyModColumn
    ---@param mod UILobbyModInfo | false
    ---@param row Control
    ShowTooltip = function(self, mod, row)
        if not mod then
            Tooltip.DestroyMouseoverDisplay()
            return
        end
        local lines = {}
        if mod.author and mod.author ~= "" then
            table.insert(lines, LOCF("<LOC customlobby_0039>by %s", mod.author))
        end
        local description = mod.description and LOC(mod.description) or ""
        if string.len(description) > TooltipMaxChars then
            description = string.sub(description, 1, TooltipMaxChars) .. "..."
        end
        table.insert(lines, description)
        for title, uids in { ["Requires: "] = mod.requires or {}, ["Conflicts with: "] = mod.conflicts or {} } do
            local names = {}
            for uid in uids do
                local other = CustomLobbyModCatalog.FindByUid(uid)
                table.insert(names, other and other.title or uid)
            end
            if not table.empty(names) then
                table.insert(lines, title .. table.concat(names, ", "))
            end
        end
        Tooltip.CreateMouseoverDisplay(row, { text = mod.title or "?", body = table.concat(lines, "\n") }, nil, true)
    end,

    --- Opens the menu with the saved selections, which are shared with the mod dialog.
    ---@param self UICustomLobbyModColumn
    OpenPresets = function(self)
        local entries = { {
            label = LOC("<LOC customlobby_0069>Save selection..."),
            action = function()
                CustomLobbyQuestion.Prompt("Name this preset", nil, function(name)
                    if name ~= "" then
                        ModUtilities.SavePreset(name, self.Selection)
                    end
                end)
            end,
        } }
        local presets = ModUtilities.GetPresets()
        for _, preset in ipairs(presets) do
            local mods = preset.Mods
            table.insert(entries, {
                label = preset.Name,
                action = function()
                    self:SetSelection(ModUtilities.PruneMissing(mods))
                    self:Relist()
                end,
            })
        end
        for _, preset in ipairs(presets) do
            local name = preset.Name
            table.insert(entries, {
                label = LOCF("<LOC customlobby_0070>Delete %s", name),
                action = function() ModUtilities.DeletePreset(name) end,
            })
        end
        CustomLobbyContextMenu.Show(entries, self.Tool.Left(), self.Tool.Bottom())
    end,
}

---@param parent Control
---@param selection UIModSelection
---@param onChanged fun(selection: UIModSelection)
---@param viewing? boolean
---@return UICustomLobbyModColumn
Create = function(parent, selection, onChanged, viewing)
    return CustomLobbyModColumn(parent, selection, onChanged, viewing)
end
