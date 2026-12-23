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

-- The buttons under the lobby's map preview: a row with a toggle per map overlay, "enlarge" and the
-- mission briefing, then the host's "change map" and "random map", then the saved setups: presets, the last game
-- and a saved game. The rows span the preview.
--
-- A button is only there while the current map has something to show for it (few maps have
-- civilians, fewer ship terrain masks or a briefing), so the visible
-- buttons share the row's width. TO ADD AN OVERLAY: append it to `Overlays` and teach
-- CustomLobbyScenarioPreview to draw its `Kind`.

local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyBriefing = import("/lua/ui/lobby/customlobby/customlobbybriefing.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyPresetSelect = import("/lua/ui/lobby/customlobby/presetselect/customlobbypresetselect.lua")
local CustomLobbyLargePreview = import("/lua/ui/lobby/customlobby/customlobbylargepreview.lua")
local CustomLobbyMapSelect = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapselect.lua")
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

--- The unscaled height of the three rows.
Height = 3 * Controls.CellHeight + 2 * Controls.CellGap

--- Whether anyone but us is in the lobby, seated or observing.
---@return boolean
local function HasOtherPeers()
    local launch = CustomLobbyLaunchModel.GetSingleton()
    local localId = CustomLobbyLocalModel.GetSingleton().LocalPeerId()
    for slot = 1, CustomLobbyLaunchModel.MaxSlots do
        local player = launch.Players[slot]()
        if player and player.Human and player.OwnerID ~= localId then
            return true
        end
    end
    return table.getn(launch.Observers()) > 0
end

--- An overlay's button.
---@class UICustomLobbyOverlayTool
---@field Kind UICustomLobbyOverlay
---@field Texture FileName
---@field Title string
---@field Body string
---@field On boolean                                              # shown before the player touches it
---@field Available? fun(scenario: UICustomLobbyScenario): any    # whether the map has it (default always)

---@type UICustomLobbyOverlayTool[]
local Overlays = {
    {
        Kind = 'spawns', Texture = '/icons/units/uel0001_icon.dds', On = true,
        Title = "Army icons", Body = "Show or hide the start-position army icons.",
    },
    {
        Kind = 'resources', Texture = '/game/build-ui/icon-mass_bmp.dds', On = true,
        Title = "Mass & hydrocarbon", Body = "Show or hide the mass and hydrocarbon deposit icons.",
    },
    {
        Kind = 'civilians', Texture = '/icons/presets/eng-civilans.dds', On = true,
        Title = "Civilians", Body = "Show or hide where civilian buildings and units stand.",
        Available = function(scenario) return scenario.Markers.Civilians[1] end,
    },
    {
        Kind = 'water', Texture = '/icons/units/sea_up.dds', On = false,
        Title = "Water", Body = "Show or hide the water.",
        Available = function(scenario) return scenario.Masks.Water end,
    },
    {
        Kind = 'cliffs', Texture = '/icons/units/land_up.dds', On = false,
        Title = "Cliffs", Body = "Show or hide the slopes land units can't cross.",
        Available = function(scenario) return scenario.Masks.Cliffs end,
    },
    {
        Kind = 'buildable', Texture = '/game/unit_view_icons/build.dds', On = false,
        Title = "Buildable areas", Body = "Show or hide the large flat areas a base fits on.",
        Available = function(scenario) return scenario.Masks.Buildable end,
    },
}

---@class UICustomLobbyPreviewTools : Group
---@field Trash TrashBag
---@field Toggles UICustomLobbyCell[]    # parallel to `Overlays`
---@field EnlargeButton UICustomLobbyCell
---@field BriefingButton UICustomLobbyCell
---@field ConfigButton UICustomLobbyCell
---@field RandomButton UICustomLobbyCell
---@field PresetsButton UICustomLobbyCell
---@field RehostButton UICustomLobbyCell
---@field LoadButton UICustomLobbyCell
---@field Row Group
---@field IsHostObserver LazyVar
---@field ScenarioObserver LazyVar
---@field CanEditObserver LazyVar
local CustomLobbyPreviewTools = ClassUI(Group) {

    ---@param self UICustomLobbyPreviewTools
    ---@param parent Control
    ---@param surface UICustomLobbyScenarioPreview
    ---@param canEditSetup LazyVar<boolean>
    __init = function(self, parent, surface, canEditSetup)
        Group.__init(self, parent, "CustomLobbyPreviewTools")
        self.Trash = TrashBag()

        self.Row = Group(self, "CustomLobbyPreviewToolRow")
        self.Toggles = {}
        for index, overlay in ipairs(Overlays) do
            local kind = overlay.Kind
            local toggle = Controls.CreateCell(self.Row, {
                Icon = overlay.Texture, Toggle = true, Title = overlay.Title, Body = overlay.Body,
                OnClick = function(_, active) surface:SetOverlayVisible(kind, active) end,
            })
            toggle:SetActive(overlay.On)
            surface:SetOverlayVisible(kind, overlay.On)
            self.Toggles[index] = toggle
        end

        -- for everyone (Story L159)
        self.EnlargeButton = Controls.CreateCell(self.Row, {
            Icon = '/dialogs/zoom_btn/zoom_btn_up.dds',
            Title = "Enlarge", Body = "Open a large view of the map to study it closely.",
            OnClick = function() CustomLobbyLargePreview.Open(GetFrame(0)) end,
        })
        self.BriefingButton = Controls.CreateCell(self.Row, {
            Icon = '/BUTTON/log/_btn_up.dds',
            Title = "Briefing", Body = "Read the mission briefing of this map.",
            OnClick = function() CustomLobbyBriefing.Open(GetFrame(0)) end,
        })

        self.ConfigButton = Controls.CreateCell(self, {
            Label = "<LOC customlobby_0002>Change map",
            Title = "<LOC customlobby_0002>Change map", Body = "Pick a different scenario (host only).",
            OnClick = function() CustomLobbyMapSelect.Open(GetFrame(0)) end,
        })
        self.RandomButton = Controls.CreateCell(self, {
            Label = "<LOC lobui_0501>Random Map",
            Title = "<LOC lobui_0501>Random Map", Body = "Switch to a random map that has a seat for every player (host only).",
            OnClick = function() CustomLobbyController.RequestRandomMap() end,
        })
        self.CanEditObserver = self.Trash:Add(LazyVarDerive(canEditSetup, function(canEditLazy)
            local canEdit = canEditLazy()
            self.ConfigButton:SetEnabled(canEdit)
            self.RandomButton:SetEnabled(canEdit)
        end))
        self:CreateSetupButtons()
    end,

    ---@param self UICustomLobbyPreviewTools
    __post_init = function(self)
        Layouter(self.Row):AtLeftIn(self):AtRightIn(self):AtTopIn(self):Height(Controls.CellHeight):End()
        local step = Controls.CellHeight + Controls.CellGap
        Controls.LayoutCells(self, { self.ConfigButton, self.RandomButton }, 2, step)
        Controls.LayoutCells(self, { self.PresetsButton, self.RehostButton, self.LoadButton }, 3, 2 * step)

        self.ScenarioObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyScenarioDerivedModel.GetScenarioVar(), function(scenarioLazy)
                self:Arrange(scenarioLazy())
            end))
    end,

    --- The buttons that bring back a setup: a preset, the last game, a saved game.
    ---@param self UICustomLobbyPreviewTools
    CreateSetupButtons = function(self)
        self.PresetsButton = Controls.CreateCell(self, {
            Label = "<LOC customlobby_0040>Presets",
            Title = "<LOC customlobby_0040>Presets",
            Body = "Save the current setup as a named preset. The host can also load, rename and delete presets; a client can save and manage its own.",
            OnClick = function() CustomLobbyPresetSelect.Open(GetFrame(0)) end,
        })
        -- the host restores the last launched game (setup, AIs and seats); a client keeps this lobby as
        -- its last game, to host a copy of it
        self.RehostButton = Controls.CreateCell(self, {
            Label = "<LOC tooltipui0696>Rehost",
            Title = "<LOC tooltipui0696>Rehost",
            Body = "Restore the last launched game: its map, options, mods, AIs and seats. Returning players get their seats back as they join. A client keeps this lobby with it, to host the same game after leaving.",
            OnClick = function()
                if CustomLobbyLocalModel.GetSingleton().IsHost() then
                    CustomLobbyController.RequestRehost()
                else
                    CustomLobbyController.CopyLobby()
                end
            end,
        })
        -- the engine's save/load dialog relaunches into the save, as the legacy lobby's single-player Load
        -- button did (Story L160). That would drop every connected peer, so only a host alone may do it.
        self.LoadButton = Controls.CreateCell(self, {
            Label = "<LOC customlobby_0041>Load save",
            Title = "<LOC customlobby_0041>Load save",
            Body = "Load a saved skirmish game (host only, when alone). The game relaunches into the save.",
            OnClick = function()
                if HasOtherPeers() then
                    CustomLobbyDialog.Ask("Loading a saved game is only available when you are hosting alone.", "OK")
                    return
                end
                import("/lua/ui/dialogs/saveload.lua").CreateLoadDialog(GetFrame(0))
            end,
        })
        self.IsHostObserver = self.Trash:Add(LazyVarDerive(CustomLobbyLocalModel.GetSingleton().IsHost, function(isHostLazy)
            self.LoadButton:SetEnabled(isHostLazy())
        end))
    end,

    --- Shows the buttons `scenario` has a use for and spreads them over the row.
    ---@param self UICustomLobbyPreviewTools
    ---@param scenario UICustomLobbyScenario | false
    Arrange = function(self, scenario)
        local shown, hidden = {}, {}
        local function sort(tool, available)
            table.insert(available and shown or hidden, tool)
        end
        for index, overlay in ipairs(Overlays) do
            sort(self.Toggles[index], not overlay.Available or (scenario and overlay.Available(scenario)))
        end
        sort(self.EnlargeButton, true)
        sort(self.BriefingButton, scenario and scenario.Briefing)

        Controls.LayoutCells(self.Row, shown, table.getn(shown), 0)
        for _, tool in hidden do
            -- a hidden control needs a size too
            Controls.LayoutCells(self.Row, { tool }, 1, 0)
            tool:Hide()
        end
        for _, tool in shown do
            tool:Show()
        end
    end,

    ---@param self UICustomLobbyPreviewTools
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

--- Builds the buttons for a preview's `surface`. `canEditSetup` gates the two map buttons.
---@param parent Control
---@param surface UICustomLobbyScenarioPreview
---@param canEditSetup LazyVar<boolean>
---@return UICustomLobbyPreviewTools
Create = function(parent, surface, canEditSetup)
    return CustomLobbyPreviewTools(parent, surface, canEditSetup)
end
