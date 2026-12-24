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

-- The buttons on a map preview, as map apps have them: one column in the upper right corner of the map, the
-- large view first, then a toggle per overlay and the mission briefing. They show while the cursor is on the
-- map (`CustomLobbyEnlargeButton` has their looks), so the map keeps all of the room and stays free.
--
-- In the lobby a button is only there if the current map has something to show for it (few maps ship terrain
-- masks or a briefing). The preview of the options dialog has the overlays that help to choose a map instead. The large
-- view has the overlays of the lobby, in the corner of the window and always there, as its map can be moved away.
-- TO ADD AN OVERLAY: append it to `Overlays` and teach CustomLobbyScenarioPreview to draw its `Kind`.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local CustomLobbyEnlargeButton = import("/lua/ui/lobby/customlobby/config/customlobbyenlargebutton.lua")
local CustomLobbyMapSlopes = import("/lua/ui/lobby/customlobby/client/customlobbymapslopes.lua")
local CustomLobbyBriefing = import("/lua/ui/lobby/customlobby/customlobbybriefing.lua")
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
local CustomLobbyScenarioPreview = import("/lua/ui/lobby/customlobby/customlobbyscenariopreview.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

local LazyVarDerive = import("/lua/lazyvar.lua").Derive

-- unscaled: from the corner of the map, and between the buttons
local Inset = 3
local Gap = 2

--- The ACU as the map shows it, filled.
---@param parent Control
---@return Group
local function CreateACUIcon(parent)
    return CustomLobbyScenarioPreview.CreateACUIcon(parent, Style.Color.TextBright)
end

--- An overlay's button.
---@class UICustomLobbyOverlayTool
---@field Kind UICustomLobbyOverlay
---@field Texture? FileName
---@field CreateIcon? fun(parent: Control): Control             # instead of the texture
---@field Size? number                                          # of the icon, unscaled
---@field Title string
---@field Body string
---@field On boolean                                              # shown before the player touches it
---@field Place? 'lobby' | 'dialog'                                # the preview that has it (default both)
---@field Available? fun(scenario: UICustomLobbyScenario): any    # whether the map has it (default always)

---@type UICustomLobbyOverlayTool[]
local Overlays = {
    {
        Kind = 'spawns', Size = 16, CreateIcon = CreateACUIcon, On = true,
        Title = "Army icons", Body = "Show or hide the start-position army icons.",
    },
    {
        Kind = 'resources', Texture = '/game/build-ui/icon-mass_bmp.dds', On = true,
        Title = "Mass & hydrocarbon", Body = "Show or hide the mass and hydrocarbon deposit icons.",
    },
    {
        Kind = 'wrecks', Place = 'dialog', Texture = '/game/unit_view_icons/reclaim_mass.dds', On = false,
        Title = "Wrecks", Body = "Show or hide the prebuilt wreckage.",
    },
    {
        Kind = 'civilians', Texture = '/lobby/markers/civilian-12.dds', Size = 12, On = false,
        Title = "<LOC customlobby_0133>Civilians",
        Body = "<LOC customlobby_0134>Show or hide where civilian buildings and units stand.",
        -- the options dialog has only the map's info at hand
        Available = function(scenario)
            return not scenario.Markers or table.getn(scenario.Markers.Civilians or {}) > 0
        end,
    },
    {
        Kind = 'slopes', Texture = '/icons/units/land_up.dds', On = false,
        Title = "<LOC customlobby_0102>Pathing",
        Body = "<LOC customlobby_0103>Show or hide where the ground is too steep for units, in the colours of the map editor. Green is flat, yellow is steep and red can't be crossed. The ground under water is coloured too.",
        Available = function(scenario)
            -- a map that is generated to be explored keeps its ground to itself
            return CustomLobbyMapSlopes.IsAvailable() and not scenario.Info.hidePreviewMarkers
        end,
    },
    {
        Kind = 'water', Place = 'lobby', Texture = '/icons/units/sea_up.dds', On = false,
        Title = "Water", Body = "Show or hide the water.",
        Available = function(scenario) return scenario.Masks.Water end,
    },
    {
        Kind = 'cliffs', Place = 'lobby', Texture = '/icons/units/land_up.dds', On = false,
        Title = "Cliffs", Body = "Show or hide the slopes land units can't cross.",
        -- the slopes show them too, and on every map
        Available = function(scenario) return scenario.Masks.Cliffs and not CustomLobbyMapSlopes.IsAvailable() end,
    },
    {
        Kind = 'buildable', Place = 'lobby', Texture = '/game/unit_view_icons/build.dds', On = false,
        Title = "Buildable areas", Body = "Show or hide the large flat areas a base fits on.",
        Available = function(scenario) return scenario.Masks.Buildable end,
    },
}

--- For the large view.
---@class UICustomLobbyLargePreviewToolsOptions
---@field Area Control                               # what the buttons are in the corner of, instead of the map
---@field Shown table<UICustomLobbyOverlay, boolean>    # the overlays to begin with

---@class UICustomLobbyPreviewTools : Group
---@field Trash TrashBag
---@field Preview UICustomLobbyMapPreview
---@field Large UICustomLobbyLargePreviewToolsOptions | false
---@field Buttons { Button: UICustomLobbyMapButton, Used?: boolean, Available?: fun(scenario: UICustomLobbyScenario): any }[]    # from the top down
---@field ScenarioObserver? LazyVar
---@field ClientObserver? LazyVar
local CustomLobbyPreviewTools = ClassUI(Group) {

    ---@param self UICustomLobbyPreviewTools
    ---@param parent Control
    ---@param preview UICustomLobbyMapPreview
    ---@param inLobby boolean
    ---@param large? UICustomLobbyLargePreviewToolsOptions
    __init = function(self, parent, preview, inLobby, large)
        Group.__init(self, parent, "CustomLobbyPreviewTools")
        self:DisableHitTest()
        self.Trash = TrashBag()
        self.Preview = preview
        self.Large = large or false
        self.Buttons = {}

        if inLobby and not large then
            table.insert(self.Buttons, { Button = CustomLobbyEnlargeButton.Create(self, preview) })
        end
        local surface = preview.Surface
        for _, overlay in ipairs(Overlays) do
            if not overlay.Place or (overlay.Place == 'lobby') == inLobby then
                local kind = overlay.Kind
                local button = CustomLobbyEnlargeButton.CreateMapButton(self, preview, {
                    Icon = overlay.Texture, CreateIcon = overlay.CreateIcon, IconSize = overlay.Size or 16, Toggle = true,
                    Title = overlay.Title, Body = overlay.Body,
                    OnClick = function(_, active) surface:SetOverlayVisible(kind, active) end,
                })
                local on = overlay.On
                if large then
                    on = large.Shown[kind] or false
                end
                button:SetActive(on)
                surface:SetOverlayVisible(kind, on)
                table.insert(self.Buttons, { Button = button, Available = overlay.Available })
            end
        end
        if inLobby and not large then
            table.insert(self.Buttons, {
                Button = CustomLobbyEnlargeButton.CreateMapButton(self, preview, {
                    Icon = '/BUTTON/log/_btn_up.dds', IconSize = 16,
                    Title = "Briefing", Body = "Read the mission briefing of this map.",
                    OnClick = function() CustomLobbyBriefing.Open(GetFrame(0)) end,
                }),
                Available = function(scenario) return scenario.Briefing end,
            })
        end
        if inLobby then
            self.ScenarioObserver = self.Trash:Add(
                LazyVarDerive(CustomLobbyScenarioDerivedModel.GetScenarioVar(), function(scenarioLazy)
                    self:Arrange(scenarioLazy())
                end))
            -- the client answers after the lobby is built
            self.ClientObserver = self.Trash:Add(
                LazyVarDerive(CustomLobbyMapSlopes.IsAvailable, function(availableLazy)
                    availableLazy()
                    self:Arrange(CustomLobbyScenarioDerivedModel.GetScenario())
                end))
        end
        preview.OnHoverChanged = function() self:Paint() end
    end,

    ---@param self UICustomLobbyPreviewTools
    __post_init = function(self)
        Layouter(self):Fill(self.Large and self.Large.Area or self.Preview):End()
        self:Arrange(self.ScenarioObserver and CustomLobbyScenarioDerivedModel.GetScenario() or false)
    end,

    --- Puts the buttons `scenario` has a use for under each other. In the options dialog the owner calls it, with the
    --- `Info` of the picked map. The others lie in the corner, unseen and
    --- out of reach.
    ---@param self UICustomLobbyPreviewTools
    ---@param scenario UICustomLobbyScenario | { Info: UILobbyScenarioInfo } | false
    Arrange = function(self, scenario)
        local place = 0
        for _, tool in ipairs(self.Buttons) do
            tool.Used = not tool.Available or (scenario and tool.Available(scenario)) and true or false
            Layouter(tool.Button)
                :AtRightTopIn(self, Inset, Inset + (tool.Used and place or 0) * (CustomLobbyEnlargeButton.Height + Gap)):End()
            if tool.Used then
                tool.Button.Button.Hit:EnableHitTest()
                place = place + 1
            else
                tool.Button.Button.Hit:DisableHitTest()
            end
        end
        self:Paint()
    end,

    ---@param self UICustomLobbyPreviewTools
    Paint = function(self)
        for _, tool in ipairs(self.Buttons) do
            tool.Button:SetShown((self.Large or self.Preview.Hovered) and tool.Used or false)
        end
    end,

    ---@param self UICustomLobbyPreviewTools
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

--- Builds the buttons on `preview`: those of the lobby's map, which follow it, or those of the map picked in the
--- options dialog.
---@param parent Control
---@param preview UICustomLobbyMapPreview
---@param inLobby boolean
---@param large? UICustomLobbyLargePreviewToolsOptions
---@return UICustomLobbyPreviewTools
Create = function(parent, preview, inLobby, large)
    return CustomLobbyPreviewTools(parent, preview, inLobby, large)
end
