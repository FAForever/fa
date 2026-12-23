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

-- The buttons under the lobby's map preview: a row as wide as it, with a toggle per map overlay, "enlarge"
-- and the mission briefing. (The host changes the map in the options dialog.)
--
-- A button is only there while the current map has something to show for it (few maps have
-- civilians, fewer ship terrain masks or a briefing), so the visible
-- buttons share the row's width. TO ADD AN OVERLAY: append it to `Overlays` and teach
-- CustomLobbyScenarioPreview to draw its `Kind`.

local Group = import("/lua/maui/group.lua").Group
local CustomLobbyBriefing = import("/lua/ui/lobby/customlobby/customlobbybriefing.lua")
local CustomLobbyLargePreview = import("/lua/ui/lobby/customlobby/customlobbylargepreview.lua")
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Gap = 4

--- The unscaled height of the row.
Height = 28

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
---@field Toggles UICustomLobbyPlateButton[]    # parallel to `Overlays`
---@field EnlargeButton UICustomLobbyPlateButton
---@field BriefingButton UICustomLobbyPlateButton
---@field ScenarioObserver LazyVar
local CustomLobbyPreviewTools = ClassUI(Group) {

    ---@param self UICustomLobbyPreviewTools
    ---@param parent Control
    ---@param surface UICustomLobbyScenarioPreview
    __init = function(self, parent, surface)
        Group.__init(self, parent, "CustomLobbyPreviewTools")
        self.Trash = TrashBag()

        self.Toggles = {}
        for index, overlay in ipairs(Overlays) do
            local kind = overlay.Kind
            local toggle = Controls.CreatePlateButton(self, {
                Icon = overlay.Texture, Toggle = true, Title = overlay.Title, Body = overlay.Body,
                OnClick = function(_, active) surface:SetOverlayVisible(kind, active) end,
            })
            toggle:SetActive(overlay.On)
            surface:SetOverlayVisible(kind, overlay.On)
            self.Toggles[index] = toggle
        end

        -- for everyone (Story L159)
        self.EnlargeButton = Controls.CreatePlateButton(self, {
            Icon = '/dialogs/zoom_btn/zoom_btn_up.dds',
            Title = "Enlarge", Body = "Open a large view of the map to study it closely.",
            OnClick = function() CustomLobbyLargePreview.Open(GetFrame(0)) end,
        })
        self.BriefingButton = Controls.CreatePlateButton(self, {
            Icon = '/BUTTON/log/_btn_up.dds',
            Title = "Briefing", Body = "Read the mission briefing of this map.",
            OnClick = function() CustomLobbyBriefing.Open(GetFrame(0)) end,
        })
    end,

    ---@param self UICustomLobbyPreviewTools
    __post_init = function(self)
        self.ScenarioObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyScenarioDerivedModel.GetScenarioVar(), function(scenarioLazy)
                self:Arrange(scenarioLazy())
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

        -- a hidden control needs its size too, so those lie under the visible ones
        Controls.LayoutPlateGrid(self, hidden, 1, 0, Height, -Height)
        Controls.LayoutPlateGrid(self, shown, table.getn(shown), 0, Height, Gap)
        for _, tool in hidden do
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

--- Builds the buttons for a preview's `surface`.
---@param parent Control
---@param surface UICustomLobbyScenarioPreview
---@return UICustomLobbyPreviewTools
Create = function(parent, surface)
    return CustomLobbyPreviewTools(parent, surface)
end
