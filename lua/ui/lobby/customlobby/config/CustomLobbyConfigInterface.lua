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

-- The lobby's right column: the map preview pinned on top, three tabs below —
--
--   ┌ map preview (square, bound) ─┐
--   │                              │
--   └──────────────────────────────┘
--   Seton's Clutch
--   20km · 8 players · v3
--   [ Options | Mods | Restrictions ]
--   ┌ active tab's panel ──────────┐
--   │ …                            │
--   └──────────────────────────────┘
--
-- The preview is the shared bound `CustomLobbyMapPreview` (subscribes to `ScenarioFile`, renders
-- faction spawns; the engine caches the single current map's texture, so churn is free). It is
-- pinned above the tabs — only the panel below churns on tab switch — with a short name +
-- size/players/version facts line between them. The three tab panels are all read-only: their own
-- per-domain action buttons are gone (the interface's action-bar Settings button opens the options
-- editor); the change-map / mod-select entry points return when the config rework resumes.
--
-- This used to be a four-tab strip including a Map tab; the Map preview is now the pinned header.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Button = import("/lua/maui/button.lua").Button
local CustomLobbyMapPreview = import("/lua/ui/lobby/customlobby/customlobbymappreview.lua")
local CustomLobbyTabs = import("/lua/ui/lobby/customlobby/customlobbytabs.lua")
local CustomLobbyOptionsPanel = import("/lua/ui/lobby/customlobby/config/customlobbyoptionspanel.lua")
local CustomLobbyModsPanel = import("/lua/ui/lobby/customlobby/config/customlobbymodspanel.lua")
local CustomLobbyUnitsPanel = import("/lua/ui/lobby/customlobby/config/customlobbyunitspanel.lua")
local CustomLobbyMapSelect = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapselect.lua")
local CustomLobbyLargePreview = import("/lua/ui/lobby/customlobby/customlobbylargepreview.lua")
local CustomLobbyOptionSelect = import("/lua/ui/lobby/customlobby/optionselect/customlobbyoptionselect.lua")
local CustomLobbyModSelect = import("/lua/ui/lobby/customlobby/modselect/customlobbymodselect.lua")
local CustomLobbyUnitSelect = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitselect.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
local CustomLobbyOptionsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyoptionsderivedmodel.lua")
local CustomLobbyRestrictionsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyrestrictionsderivedmodel.lua")
local CustomLobbyModsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbymodsderivedmodel.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLinks = import("/lua/ui/lobby/customlobby/customlobbylinks.lua")
local CustomLobbyStyle = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

local Inset = 6
local NameMaxChars = 30
local FactsColor = 'ff9aa0a8'
local AuthorMaxChars = 24
local MetaIconSize = 12
local MassIcon = "/game/build-ui/icon-mass_bmp.dds"
local EnergyIcon = "/game/build-ui/icon-energy_bmp.dds"

--- Formats a resource amount compactly: 1016424 -> "1.0M", 119858 -> "120k", 950 -> "950".
---@param amount number
---@return string
local function FormatAmount(amount)
    if amount >= 1000000 then
        return string.format("%.1fM", amount / 1000000)
    elseif amount >= 1000 then
        return string.format("%.0fk", amount / 1000)
    end
    return string.format("%d", math.floor(amount))
end

-- the preview tool strip (to the right of the map): square icon buttons
local ToolSize = 28
local ToolGap = 6
local ToolIconInset = 5
local ToolIdle = 'ff141a20'
local ToolHover = 'ff1f262e'
local ToolActive = 'ff2c4a5e'        -- a lit toggle's background
local ToolIconDim = 0.40             -- icon alpha when a toggle is off

-- icon textures (skin-relative; resolved through UIFile). The army icon reuses the start-position
-- commander silhouette; resources the mass icon; water a map pin; config an edit glyph.
local ArmyIcon = '/dialogs/mapselect02/commander_alpha.dds'
local ResourceIcon = '/game/build-ui/icon-mass_bmp.dds'
local WaterIcon = '/game/camera-btn/pinned_btn_up.dds'
local ConfigIcon = '/game/menu-btns/config_btn_up.dds'
local EnlargeIcon = '/dialogs/zoom_btn/zoom_btn_up.dds'   -- open the large map preview (Story L159)

-- the per-tab config gear (inside the tab, left of the label): a fully-skinned button
-- (up/down/over/dis) that opens that tab's editor dialog
local GearTextures = {
    up = UIUtil.SkinnableFile('/game/menu-btns/config_btn_up.dds'),
    down = UIUtil.SkinnableFile('/game/menu-btns/config_btn_down.dds'),
    over = UIUtil.SkinnableFile('/game/menu-btns/config_btn_over.dds'),
    dis = UIUtil.SkinnableFile('/game/menu-btns/config_btn_dis.dds'),
}

--- Builds a tab `Action` (a config gear) for `CustomLobbyTabs`: a skinned button that opens
--- `onOpen` on click, with a tooltip. `visibleLazy` (optional) hides the gear when it doesn't apply
--- — e.g. the host-only Options gear is hidden for clients (the tab's label re-centres).
---@param onOpen fun()
---@param title string
---@param body string
---@param visibleLazy? LazyVar
---@return UICustomLobbyTabAction
local function GearAction(onOpen, title, body, visibleLazy)
    return {
        Create = function(parent)
            local gear = Button(parent, GearTextures.up, GearTextures.down, GearTextures.over, GearTextures.dis)
            gear.OnClick = function(button, modifiers)
                onOpen()
            end
            Tooltip.AddControlTooltipManual(gear, title, body)
            return gear
        end,
        Visible = visibleLazy,
    }
end

-- A small square icon button used in the preview tool strip. A toggle flips Active on click and
-- calls `OnToggle(active)`; an action button (isToggle = false) just calls `OnPress`. The look is
-- the tab convention: idle / hover / lit-when-active background, with the icon dimmed when off.
---@class UICustomLobbyPreviewTool : Group
---@field Bg Bitmap
---@field Icon Bitmap
---@field IsToggle boolean
---@field Active boolean
---@field Hovered boolean
---@field OnToggle? fun(active: boolean)
---@field OnPress? fun()
local PreviewTool = ClassUI(Group) {

    ---@param self UICustomLobbyPreviewTool
    ---@param parent Control
    ---@param texture FileName
    ---@param isToggle boolean
    __init = function(self, parent, texture, isToggle)
        Group.__init(self, parent, "CustomLobbyPreviewTool")

        self.IsToggle = isToggle or false
        self.Active = true
        self.Hovered = false

        self.Bg = Bitmap(self)
        self.Bg:SetSolidColor(ToolIdle)

        self.Icon = UIUtil.CreateBitmap(self, texture)
        self.Icon:DisableHitTest()

        self.Bg.HandleEvent = function(control, event)
            if event.Type == 'ButtonPress' then
                if self.IsToggle then
                    self.Active = not self.Active
                    self:ApplyVisual()
                    if self.OnToggle then
                        self.OnToggle(self.Active)
                    end
                elseif self.OnPress then
                    self.OnPress()
                end
                return true
            elseif event.Type == 'MouseEnter' then
                self.Hovered = true
                self:ApplyVisual()
                return true
            elseif event.Type == 'MouseExit' then
                self.Hovered = false
                self:ApplyVisual()
                return true
            end
            return false
        end
    end,

    ---@param self UICustomLobbyPreviewTool
    __post_init = function(self)
        Layouter(self.Bg):Fill(self):End()
        Layouter(self.Icon):AtCenterIn(self):Width(ToolSize - 2 * ToolIconInset):Height(ToolSize - 2 * ToolIconInset):End()
        self:ApplyVisual()
    end,

    --- Repaints the background + icon for the current active/hover state.
    ---@param self UICustomLobbyPreviewTool
    ApplyVisual = function(self)
        local bg = ToolIdle
        if self.IsToggle and self.Active then
            bg = ToolActive
        elseif self.Hovered then
            bg = ToolHover
        end
        self.Bg:SetSolidColor(bg)
        local lit = (not self.IsToggle) or self.Active
        self.Icon:SetAlpha(lit and 1.0 or ToolIconDim)
    end,

    --- Sets the toggle state without firing `OnToggle` (for syncing the initial visual).
    ---@param self UICustomLobbyPreviewTool
    ---@param active boolean
    SetActive = function(self, active)
        self.Active = active
        self:ApplyVisual()
    end,
}

--- Truncates `text` to `maxChars`, appending "…" when it had to cut. (Local copy — drift-fine, see
--- ../CLAUDE.md "On sharing".)
---@param text string
---@param maxChars number
---@return string
local function Truncate(text, maxChars)
    text = text or ""
    if string.len(text) > maxChars then
        return string.sub(text, 1, maxChars - 1) .. "…"
    end
    return text
end

---@class UICustomLobbyConfigInterface : Group
---@field Trash TrashBag
---@field Preview UICustomLobbyMapPreview
---@field Name Text
---@field Info Text
---@field Meta Group             # "by <author>" + the map's reclaim (mass / energy), under the facts
---@field MetaAuthor Text
---@field MetaMass Text
---@field MetaMassIcon Bitmap
---@field MetaEnergy Text
---@field MetaEnergyIcon Bitmap
---@field MapUrl string | false  # the map's allowed web page; the map name opens it
---@field Ranked Text            # amber "Unranked" note under the facts, shown when sim mods / restrictions are active
---@field RankedObserver LazyVar
---@field RestrictionsRankedObserver LazyVar
---@field ArmyToggle UICustomLobbyPreviewTool
---@field ResourceToggle UICustomLobbyPreviewTool
---@field WaterToggle UICustomLobbyPreviewTool
---@field EnlargeButton UICustomLobbyPreviewTool
---@field ConfigButton UICustomLobbyPreviewTool
---@field Tabs UICustomLobbyTabs
---@field OptionsBadge LazyVar    # count of non-default options (Options tab pill)
---@field ModsBadge LazyVar       # "sim / ui" mod counts (Mods tab pill)
---@field RestrictionsBadge LazyVar # restriction count (Restrictions tab pill)
---@field ScenarioObserver LazyVar
---@field IsHostObserver LazyVar
---@field CanEditSetup LazyVar     # host, and the setup isn't locked by everyone being ready
local CustomLobbyConfigInterface = ClassUI(Group) {

    ---@param self UICustomLobbyConfigInterface
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyConfigInterface")

        self.Trash = TrashBag()

        self.Preview = CustomLobbyMapPreview.Create(self, { Bound = true })

        self.Name = UIUtil.CreateText(self, "", 15, UIUtil.titleFont)
        self.Name:SetColor(CustomLobbyStyle.Color.TextBright)
        self.Info = UIUtil.CreateText(self, "", 12, UIUtil.bodyFont)
        self.Info:SetColor(FactsColor)
        self.Info:DisableHitTest()

        self:CreateMeta()

        -- rating-eligibility note under the facts line: amber when the game can't be ranked. Sim mods
        -- are the trigger here (what the server treats as unranked, Story J); other triggers can join.
        self.Ranked = UIUtil.CreateText(self, "", 12, UIUtil.bodyFont)
        self.Ranked:SetColor('ffd0a24c')   -- warning amber
        self.Ranked:DisableHitTest()

        --#region preview tool strip (to the right of the map): overlay toggles + change-scenario
        local surface = self.Preview.Surface

        self.ArmyToggle = PreviewTool(self, ArmyIcon, true)
        self.ArmyToggle.OnToggle = function(active) surface:SetOverlayVisible('spawns', active) end
        Tooltip.AddControlTooltipManual(self.ArmyToggle.Bg, "Army icons", "Show or hide the start-position army icons.")

        self.ResourceToggle = PreviewTool(self, ResourceIcon, true)
        self.ResourceToggle.OnToggle = function(active) surface:SetOverlayVisible('resources', active) end
        Tooltip.AddControlTooltipManual(self.ResourceToggle.Bg, "Mass & hydrocarbon", "Show or hide the mass and hydrocarbon deposit icons.")

        -- water defaults OFF (the surface's dummy mask starts hidden); sync the toggle's look
        self.WaterToggle = PreviewTool(self, WaterIcon, true)
        self.WaterToggle:SetActive(false)
        self.WaterToggle.OnToggle = function(active) surface:SetOverlayVisible('water', active) end
        Tooltip.AddControlTooltipManual(self.WaterToggle.Bg, "Water", "Show or hide the water (placeholder).")

        -- enlarge the preview into a modal large view, for everyone (Story L159)
        self.EnlargeButton = PreviewTool(self, EnlargeIcon, false)
        self.EnlargeButton.OnPress = function() CustomLobbyLargePreview.Open(GetFrame(0)) end
        Tooltip.AddControlTooltipManual(self.EnlargeButton.Bg, "Enlarge", "Open a large view of the map to study it closely.")

        -- host-only action: open the map-select dialog to change the scenario
        self.ConfigButton = PreviewTool(self, ConfigIcon, false)
        self.ConfigButton.OnPress = function() CustomLobbyMapSelect.Open(GetFrame(0)) end
        Tooltip.AddControlTooltipManual(self.ConfigButton.Bg, "Change map", "Pick a different scenario (host only).")
        --#endregion

        -- count badges for the tab strip: computed LazyVars over the derived models (the tabs
        -- container observes them and renders the grey pills). Built before the tabs so each
        -- button can subscribe at creation.

        -- the badges always render, even at 0 (an empty string would collapse the pill)
        self.OptionsBadge = self.Trash:Add(LazyVarCreate())
        self.OptionsBadge:Set(function()
            return tostring(CustomLobbyOptionsDerivedModel.GetOptionsVar()().NonDefaultCount)
        end)

        -- "sim / ui" — game (sim) mods and this peer's UI mods, from the mods derived model
        self.ModsBadge = self.Trash:Add(LazyVarCreate())
        self.ModsBadge:Set(function()
            local mods = CustomLobbyModsDerivedModel.GetModsVar()()
            return mods.GameCount .. " / " .. mods.UiCount
        end)

        -- the count of active unit restrictions (from the restrictions derived model)
        self.RestrictionsBadge = self.Trash:Add(LazyVarCreate())
        self.RestrictionsBadge:Set(function()
            return tostring(CustomLobbyRestrictionsDerivedModel.GetRestrictionsVar()().Count)
        end)

        -- the read-only config tabs below the preview (created-on-select / destroyed-on-switch),
        -- each with a config gear (inside the tab, left of the label) opening that tab's editor.
        -- Options + Restrictions are host-only — their gears hide for clients (the host gate is the
        -- IsHost LazyVar); Mods is open to everyone (UI mods are local, the sim portion is host-gated
        -- in the dialog).
        -- the host edits the setup only while it isn't locked (everyone ready, Story 72); the function
        -- reads model LazyVars only, so it follows host status, readiness and observers on its own
        self.CanEditSetup = self.Trash:Add(LazyVarCreate())
        self.CanEditSetup:Set(function()
            return CustomLobbyLocalModel.GetSingleton().IsHost() and not CustomLobbyController.OptionsLocked()
        end)
        local isHost = self.CanEditSetup
        self.Tabs = CustomLobbyTabs.Create(self, {
            Tabs = {
                {
                    Label = "Options", Create = CustomLobbyOptionsPanel.Create, Badge = self.OptionsBadge,
                    Action = GearAction(function() CustomLobbyOptionSelect.Open(GetFrame(0)) end,
                        "Edit options", "Open the game options editor (host only).", isHost),
                },
                {
                    Label = "Mods", Create = CustomLobbyModsPanel.Create, Badge = self.ModsBadge,
                    Action = GearAction(function() CustomLobbyModSelect.Open(GetFrame(0)) end,
                        "Manage mods", "Pick the game's sim mods (host) and your own UI mods."),
                },
                {
                    Label = "Restrictions", Create = CustomLobbyUnitsPanel.Create, Badge = self.RestrictionsBadge,
                    -- the longest label (+ gear + badge); give it more of the strip than Options/Mods
                    Weight = 1.4,
                    Action = GearAction(function() CustomLobbyUnitSelect.Open(GetFrame(0)) end,
                        "Edit restrictions", "Pick the units and presets to restrict (host only).", isHost),
                },
            },
        })

        -- the derived scenario model already loaded + deduped the map; we just re-render the facts
        -- when the resolved scenario actually changes (a same-map rebroadcast won't re-fire this)
        self.ScenarioObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyScenarioDerivedModel.GetScenarioVar(), function(scenarioLazy)
                scenarioLazy()
                self:RefreshFacts()
            end))
        -- the unranked note reacts to the sim-mod set and the unit restrictions — either makes the
        -- game unranked (what the server does). Both observers recompute the note from both sources.
        self.RankedObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyModsDerivedModel.GetModsVar(), function(modsLazy)
                modsLazy()
                self:RefreshRanked()
            end))
        self.RestrictionsRankedObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyRestrictionsDerivedModel.GetRestrictionsVar(), function(resLazy)
                resLazy()
                self:RefreshRanked()
            end))
        -- the change-map button is host-only and hides while the setup is locked (the gears are gated
        -- per-tab via their Visible LazyVar, the same CanEditSetup)
        self.IsHostObserver = self.Trash:Add(
            LazyVarDerive(self.CanEditSetup, function(canEditLazy)
                if canEditLazy() then
                    self.ConfigButton:Show()
                else
                    self.ConfigButton:Hide()
                end
            end))
    end,

    ---@param self UICustomLobbyConfigInterface
    __post_init = function(self)
        -- the tool strip: a right-aligned vertical column of square buttons; the three toggles stack
        -- from the top, the config button is pinned at the bottom (aligned with the preview's base)
        local function placeTool(tool)
            return Layouter(tool):AtRightIn(self, Inset):Width(ToolSize):Height(ToolSize)
        end
        placeTool(self.ArmyToggle):AtTopIn(self, Inset):End()
        placeTool(self.ResourceToggle):AnchorToBottom(self.ArmyToggle, ToolGap):End()
        placeTool(self.WaterToggle):AnchorToBottom(self.ResourceToggle, ToolGap):End()
        placeTool(self.EnlargeButton):AnchorToBottom(self.WaterToggle, ToolGap):End()
        placeTool(self.ConfigButton):End()
        self.ConfigButton.Top:Set(function() return self.Preview.Bottom() - LayoutHelpers.ScaleNumber(ToolSize) end)

        -- the square preview fills the column from the left inset up to the tool strip
        Layouter(self.Preview):AtLeftIn(self, Inset):AtTopIn(self, Inset):End()
        self.Preview.Right:Set(function() return self.ArmyToggle.Left() - LayoutHelpers.ScaleNumber(ToolGap) end)
        self.Preview.Height:Set(function() return self.Preview.Width() end)

        Layouter(self.Name):AtHorizontalCenterIn(self.Preview):AnchorToBottom(self.Preview, 8):End()
        Layouter(self.Info):AtHorizontalCenterIn(self.Preview):AnchorToBottom(self.Name, 2):End()
        self:LayoutMeta()
        Layouter(self.Ranked):AtHorizontalCenterIn(self.Preview):AnchorToBottom(self.Meta, 2):End()

        -- the tabs fill the rest of the column below the facts line (+ the unranked note's reserved row)
        Layouter(self.Tabs)
            :AtLeftIn(self):AtRightIn(self)
            :AnchorToBottom(self.Ranked, 6):AtBottomIn(self)
            :End()
    end,

    --- Three-phase init: the interface calls this after sizing the column. Forwards to the tabs
    --- container (its first panel's grid needs a concrete height) and renders the first facts line.
    ---@param self UICustomLobbyConfigInterface
    Initialize = function(self)
        self:RefreshFacts()
        self.Tabs:Initialize()
    end,

    --- Renders the map name + the size · players · version facts line — straight from the derived
    --- scenario model (no disk read here; the model already fished the values out).
    ---@param self UICustomLobbyConfigInterface
    RefreshFacts = function(self)
        local scenario = CustomLobbyScenarioDerivedModel.GetScenario()
        if scenario then
            self.Name:SetText(Truncate(scenario.Name, NameMaxChars))
            local parts = {}
            if scenario.Size then
                table.insert(parts, string.format("%dkm", math.floor(scenario.Size[1] / 50)))
            end
            if scenario.ArmyCount > 0 then
                table.insert(parts, scenario.ArmyCount .. " players")
            end
            if scenario.Version then
                table.insert(parts, "v" .. tostring(scenario.Version))
            end
            self.Info:SetText(table.concat(parts, "   ·   "))
        else
            local hasFile = CustomLobbyLaunchModel.GetSingleton().ScenarioFile()
            self.Name:SetText(hasFile and "Unknown map" or "No map selected")
            self.Info:SetText("")
        end
        self:RefreshMeta(scenario and scenario.Info or false)
    end,

    --- Creates the map meta row (author + reclaim) and makes the map name open the map's page. Kept
    --- out of __init, whose closure would pass Lua 5.0's 32-upvalue limit.
    ---@param self UICustomLobbyConfigInterface
    CreateMeta = function(self)
        -- the map's author and reclaim, for every player (UI.md; before, only the host's map browser
        -- showed them). Each part collapses when the map doesn't declare it.
        self.Meta = Group(self, "CustomLobbyMapMeta")
        self.Meta:DisableHitTest()
        self.MetaAuthor = UIUtil.CreateText(self.Meta, "", 12, UIUtil.bodyFont)
        self.MetaAuthor:SetColor(FactsColor)
        self.MetaAuthor:DisableHitTest()
        self.MetaMass = UIUtil.CreateText(self.Meta, "", 12, UIUtil.bodyFont)
        self.MetaMass:SetColor(FactsColor)
        self.MetaMass:DisableHitTest()
        self.MetaMassIcon = Bitmap(self.Meta)
        self.MetaMassIcon:SetTexture(UIUtil.UIFile(MassIcon))
        self.MetaMassIcon:DisableHitTest()
        self.MetaEnergy = UIUtil.CreateText(self.Meta, "", 12, UIUtil.bodyFont)
        self.MetaEnergy:SetColor(FactsColor)
        self.MetaEnergy:DisableHitTest()
        self.MetaEnergyIcon = Bitmap(self.Meta)
        self.MetaEnergyIcon:SetTexture(UIUtil.UIFile(EnergyIcon))
        self.MetaEnergyIcon:DisableHitTest()

        -- the map name opens the map's web page when it has an allowed one (lit on hover)
        self.MapUrl = false
        self.Name.HandleEvent = function(control, event)
            if not self.MapUrl then
                return false
            end
            if event.Type == 'MouseEnter' then
                control:SetColor(CustomLobbyStyle.Color.Accent)
                Tooltip.CreateMouseoverDisplay(control,
                    { text = "Map page", body = "Open the map's web page in your browser." }, nil, true)
            elseif event.Type == 'MouseExit' then
                control:SetColor(CustomLobbyStyle.Color.TextBright)
                Tooltip.DestroyMouseoverDisplay()
            elseif event.Type == 'ButtonPress' and event.Modifiers.Left then
                CustomLobbyLinks.Open(self.MapUrl)
                return true
            end
            return false
        end
    end,

    --- Lays the meta row out under the facts line (its own method for the same upvalue reason).
    ---@param self UICustomLobbyConfigInterface
    LayoutMeta = function(self)
        -- the meta row: [by author] [mass + icon] [energy + icon], centred as one group
        Layouter(self.Meta):AtHorizontalCenterIn(self.Preview):AnchorToBottom(self.Info, 2):End()
        self.Meta.Height:Set(function() return LayoutHelpers.ScaleNumber(MetaIconSize + 4) end)
        self.Meta.Width:Set(function() return self:MetaWidth() end)
        Layouter(self.MetaAuthor):AtLeftIn(self.Meta):AtVerticalCenterIn(self.Meta):End()
        self.MetaMass.Left:Set(function()
            return self.MetaAuthor.Right() + LayoutHelpers.ScaleNumber(self.MetaAuthor:GetText() ~= "" and 12 or 0)
        end)
        Layouter(self.MetaMass):AtVerticalCenterIn(self.Meta):End()
        Layouter(self.MetaMassIcon):AnchorToRight(self.MetaMass, 3):AtVerticalCenterIn(self.Meta)
            :Width(MetaIconSize):Height(MetaIconSize):End()
        Layouter(self.MetaEnergy):AnchorToRight(self.MetaMassIcon, 8):AtVerticalCenterIn(self.Meta):End()
        Layouter(self.MetaEnergyIcon):AnchorToRight(self.MetaEnergy, 3):AtVerticalCenterIn(self.Meta)
            :Width(MetaIconSize):Height(MetaIconSize):End()
    end,

    --- Renders the author + reclaim row and the map-page link from the scenario info (`author`,
    --- `reclaim = { mass, energy }`, `url` — the optional fields of a map's _scenario.lua).
    ---@param self UICustomLobbyConfigInterface
    ---@param info table | false
    RefreshMeta = function(self, info)
        info = info or {}
        local author = info.author
        if type(author) == "string" and author ~= "" then
            self.MetaAuthor:SetText("by " .. Truncate(author, AuthorMaxChars))
        else
            self.MetaAuthor:SetText("")
        end

        local reclaim = info.reclaim
        local hasReclaim = type(reclaim) == "table" and type(reclaim[1]) == "number" and type(reclaim[2]) == "number"
        if hasReclaim then
            self.MetaMass:SetText(FormatAmount(reclaim[1]))
            self.MetaEnergy:SetText(FormatAmount(reclaim[2]))
            self.MetaMass:Show()
            self.MetaMassIcon:Show()
            self.MetaEnergy:Show()
            self.MetaEnergyIcon:Show()
        else
            self.MetaMass:SetText("")
            self.MetaEnergy:SetText("")
            self.MetaMass:Hide()
            self.MetaMassIcon:Hide()
            self.MetaEnergy:Hide()
            self.MetaEnergyIcon:Hide()
        end

        self.MapUrl = CustomLobbyLinks.IsAllowed(info.url) and info.url or false
        self.Name:SetColor(CustomLobbyStyle.Color.TextBright)
    end,

    --- The meta row's width: the author text plus, when the map declares reclaim, the two amounts
    --- and their icons — so the row centres under the preview as one group.
    ---@param self UICustomLobbyConfigInterface
    ---@return number
    MetaWidth = function(self)
        local width = self.MetaAuthor.Width()
        if self.MetaMass:GetText() ~= "" then
            local s = LayoutHelpers.ScaleNumber
            if self.MetaAuthor:GetText() ~= "" then
                width = width + s(12)
            end
            width = width + self.MetaMass.Width() + s(3 + MetaIconSize + 8)
                + self.MetaEnergy.Width() + s(3 + MetaIconSize)
        end
        return width
    end,

    --- Shows an amber "Unranked" note under the facts when the game can't be ranked — active sim mods
    --- (Story J) or active unit restrictions (Story K rating eligibility), the two the server treats as
    --- unranked; blank when neither applies. Reactive via the mods + restrictions derived models.
    ---@param self UICustomLobbyConfigInterface
    RefreshRanked = function(self)
        local gameCount = CustomLobbyModsDerivedModel.GetModsVar()().GameCount or 0
        local restrictions = CustomLobbyRestrictionsDerivedModel.GetRestrictionsVar()().Count or 0
        local reasons = {}
        if gameCount > 0 then
            table.insert(reasons, "sim mods")
        end
        if restrictions > 0 then
            table.insert(reasons, "restrictions")
        end
        self.Ranked:SetText(table.getn(reasons) > 0 and ("Unranked — " .. table.concat(reasons, ", ")) or "")
    end,

    ---@param self UICustomLobbyConfigInterface
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

--- Builds the right-column config composition. The parent sizes it and calls `Initialize()` after
--- mounting (three-phase init).
---@param parent Control
---@return UICustomLobbyConfigInterface
Create = function(parent)
    return CustomLobbyConfigInterface(parent)
end
