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

-- The tool strip beside the lobby's map preview: a toggle per map overlay, then "enlarge" and the
-- mission briefing, and the host's "change map" at the bottom.
--
-- A button is only there while the current map has something to show for it (few maps have
-- civilians, fewer ship terrain masks or a briefing), so the strip closes the gaps itself: the visible buttons are
-- stacked from the top. TO ADD AN OVERLAY: append it to `Overlays` and teach
-- CustomLobbyScenarioPreview to draw its `Kind`.

local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local CustomLobbyBriefing = import("/lua/ui/lobby/customlobby/customlobbybriefing.lua")
local CustomLobbyLargePreview = import("/lua/ui/lobby/customlobby/customlobbylargepreview.lua")
local CustomLobbyMapSelect = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapselect.lua")
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

--- The strip's width, which is the size of its square buttons.
Width = 28
local Gap = 6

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
        Kind = 'spawns', Texture = '/dialogs/mapselect02/commander_alpha.dds', On = true,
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
---@field Toggles UICustomLobbyToolButton[]    # parallel to `Overlays`
---@field EnlargeButton UICustomLobbyToolButton
---@field BriefingButton UICustomLobbyToolButton
---@field ConfigButton UICustomLobbyToolButton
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

        self.Toggles = {}
        for index, overlay in ipairs(Overlays) do
            local kind = overlay.Kind
            local toggle = Controls.CreateToolButton(self, {
                Texture = overlay.Texture, Toggle = true, Title = overlay.Title, Body = overlay.Body,
            })
            toggle:SetActive(overlay.On)
            surface:SetOverlayVisible(kind, overlay.On)
            toggle.OnToggle = function(active) surface:SetOverlayVisible(kind, active) end
            self.Toggles[index] = toggle
        end

        -- for everyone (Story L159)
        self.EnlargeButton = Controls.CreateToolButton(self, {
            Texture = '/dialogs/zoom_btn/zoom_btn_up.dds',
            Title = "Enlarge", Body = "Open a large view of the map to study it closely.",
        })
        self.EnlargeButton.OnPress = function() CustomLobbyLargePreview.Open(GetFrame(0)) end

        self.BriefingButton = Controls.CreateToolButton(self, {
            Texture = '/BUTTON/log/_btn_up.dds',
            Title = "Briefing", Body = "Read the mission briefing of this map.",
        })
        self.BriefingButton.OnPress = function() CustomLobbyBriefing.Open(GetFrame(0)) end

        self.ConfigButton = Controls.CreateToolButton(self, {
            Texture = '/dialogs/config_btn/config_btn_up.dds', IconSize = 22,
            Title = "Change map", Body = "Pick a different scenario (host only).",
        })
        self.ConfigButton.OnPress = function() CustomLobbyMapSelect.Open(GetFrame(0)) end

        self.CanEditObserver = self.Trash:Add(LazyVarDerive(canEditSetup, function(canEditLazy)
            if canEditLazy() then
                self.ConfigButton:Show()
            else
                self.ConfigButton:Hide()
            end
        end))
    end,

    ---@param self UICustomLobbyPreviewTools
    __post_init = function(self)
        for _, toggle in self.Toggles do
            Layouter(toggle):AtLeftIn(self):AtTopIn(self):Width(Width):Height(Width):End()
        end
        Layouter(self.EnlargeButton):AtLeftIn(self):AtTopIn(self):Width(Width):Height(Width):End()
        Layouter(self.BriefingButton):AtLeftIn(self):AtTopIn(self):Width(Width):Height(Width):End()
        Layouter(self.ConfigButton):AtLeftIn(self):AtBottomIn(self):Width(Width):Height(Width):End()

        self.ScenarioObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyScenarioDerivedModel.GetScenarioVar(), function(scenarioLazy)
                self:Stack(scenarioLazy())
            end))
    end,

    --- Shows the buttons `scenario` has a use for and stacks them from the top.
    ---@param self UICustomLobbyPreviewTools
    ---@param scenario UICustomLobbyScenario | false
    Stack = function(self, scenario)
        local row = 0
        local function place(tool, available)
            if available then
                tool:Show()
                LayoutHelpers.AtTopIn(tool, self, row * (Width + Gap))
                row = row + 1
            else
                tool:Hide()
            end
        end
        for index, overlay in ipairs(Overlays) do
            place(self.Toggles[index], not overlay.Available or (scenario and overlay.Available(scenario)))
        end
        place(self.EnlargeButton, true)
        place(self.BriefingButton, scenario and scenario.Briefing)
    end,

    ---@param self UICustomLobbyPreviewTools
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

--- Builds the strip for a preview's `surface`. `canEditSetup` gates the "change map" button.
---@param parent Control
---@param surface UICustomLobbyScenarioPreview
---@param canEditSetup LazyVar<boolean>
---@return UICustomLobbyPreviewTools
Create = function(parent, surface, canEditSetup)
    return CustomLobbyPreviewTools(parent, surface, canEditSetup)
end
