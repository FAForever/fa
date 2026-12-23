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

-- The lobby's right column, two panels:
--
--   ┌ Seton's Clutch ──────────────┐    opens the map's page
--   │ map preview (square, bound)  │
--   │ by <author>    quality 71 %  │    on the map: or "Unranked", or the map's reclaim
--   │  o   |   o   |   +           │    overlays, enlarge, briefing     (CustomLobbyPreviewTools)
--   │ Change map   | Random map    │
--   │ Presets | Rehost | Load save │
--   └──────────────────────────────┘
--   ┌ Options | Mods | Units ──────┐
--   │ the active tab's panel       │
--   │ Change options    | Defaults │    acts on the active tab
--   └──────────────────────────────┘
--
-- The preview is the shared bound `CustomLobbyMapPreview` (subscribes to `ScenarioFile`, renders
-- faction spawns; the engine caches the single current map's texture, so churn is free). The tab panels
-- are read-only; the button under them opens the editor of the active one, so no domain shows up twice.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local CustomLobbyMapPreview = import("/lua/ui/lobby/customlobby/customlobbymappreview.lua")
local CustomLobbyPreviewTools = import("/lua/ui/lobby/customlobby/config/customlobbypreviewtools.lua")
local CustomLobbyTabs = import("/lua/ui/lobby/customlobby/customlobbytabs.lua")
local CustomLobbyOptionsPanel = import("/lua/ui/lobby/customlobby/config/customlobbyoptionspanel.lua")
local CustomLobbyModsPanel = import("/lua/ui/lobby/customlobby/config/customlobbymodspanel.lua")
local CustomLobbyUnitsPanel = import("/lua/ui/lobby/customlobby/config/customlobbyunitspanel.lua")
local CustomLobbyOptionSelect = import("/lua/ui/lobby/customlobby/optionselect/customlobbyoptionselect.lua")
local CustomLobbyModSelect = import("/lua/ui/lobby/customlobby/modselect/customlobbymodselect.lua")
local CustomLobbyUnitSelect = import("/lua/ui/lobby/customlobby/unitselect/customlobbyunitselect.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
local CustomLobbyOptionsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyoptionsderivedmodel.lua")
local CustomLobbyRestrictionsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyrestrictionsderivedmodel.lua")
local CustomLobbyModsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbymodsderivedmodel.lua")
local CustomLobbySlotsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyslotsderivedmodel.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local CustomLobbyLinks = import("/lua/ui/lobby/customlobby/customlobbylinks.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

local NameMaxChars = 30
local MetaColor = Style.Color.TextSecondary
local NameColor = Style.Color.TextBright
local ResetWidth = 80

--- The column's unscaled width: with it the title, the square preview and the buttons are exactly as high
--- as the slots beside them. And the heights of the map panel and of the gap to the panel below it.
Width = 271
MapHeight = Controls.TitleHeight + Width + Controls.CellGap + CustomLobbyPreviewTools.Height
PanelGap = 15
local AuthorMaxChars = 24
local MetaIconSize = 12
local LineHeight = 18
local MassIcon = "/game/build-ui/icon-mass_bmp.dds"
local EnergyIcon = "/game/build-ui/icon-energy_bmp.dds"

--- What the button under the tabs does, by tab. Everyone may pick mods: the UI mods are their own, and
--- the dialog keeps the sim mods to the host.
local Editors = {
    { Label = "<LOC customlobby_0004>Change options", Open = CustomLobbyOptionSelect.Open },
    { Label = "<LOC customlobby_0005>Choose mods", Open = CustomLobbyModSelect.Open, Everyone = true },
    { Label = "<LOC customlobby_0006>Restrict units", Open = CustomLobbyUnitSelect.Open },
}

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

--- Truncates `text` to `maxChars`, appending "..." when it had to cut. (Local copy — drift-fine, see
--- ../CLAUDE.md "On sharing".)
---@param text string
---@param maxChars number
---@return string
local function Truncate(text, maxChars)
    text = text or ""
    if string.len(text) > maxChars then
        return string.sub(text, 1, maxChars - 3) .. "..."
    end
    return text
end

---@class UICustomLobbyConfigInterface : Group
---@field Trash TrashBag
---@field Preview UICustomLobbyMapPreview
---@field Name Text
---@field Quality Text          # the match quality, "" without two teams
---@field QualityObserver LazyVar
---@field MapArea Group
---@field TitleBar UICustomLobbyTitleBar
---@field TabsArea Group
---@field HasReset LazyVar<boolean>
---@field EditButton UICustomLobbyCell    # opens the editor of the active tab
---@field ResetButton UICustomLobbyCell   # default options, on the options tab
---@field EditObserver LazyVar
---@field Meta Group             # the line under the preview
---@field MetaShade Bitmap
---@field HasReclaim boolean
---@field MetaAuthor Text
---@field MetaMass Text
---@field MetaMassIcon Bitmap
---@field MetaEnergy Text
---@field MetaEnergyIcon Bitmap
---@field MapUrl string | false  # the map's allowed web page; the map name opens it
---@field Ranked Text            # amber "Unranked" note under the map, shown when sim mods / restrictions are active
---@field RankedObserver LazyVar
---@field RestrictionsRankedObserver LazyVar
---@field Tools UICustomLobbyPreviewTools
---@field Tabs UICustomLobbyTabs
---@field OptionsBadge LazyVar    # count of non-default options (Options tab pill)
---@field ModsBadge LazyVar       # "sim / ui" mod counts (Mods tab pill)
---@field RestrictionsBadge LazyVar # restriction count (Restrictions tab pill)
---@field ScenarioObserver LazyVar
---@field CanEditSetup LazyVar     # host, and the setup isn't locked by everyone being ready
local CustomLobbyConfigInterface = ClassUI(Group) {

    ---@param self UICustomLobbyConfigInterface
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyConfigInterface")

        self.Trash = TrashBag()

        self.MapArea = Style.Panel(self, "CustomLobbyMapArea")
        self.TabsArea = Style.Panel(self, "CustomLobbyTabsArea")
        self.Preview = CustomLobbyMapPreview.Create(self.MapArea, { Bound = true })

        self.TitleBar = Controls.CreateTitleBar(self.MapArea, "")
        self.Name = self.TitleBar.Label
        self.Name:EnableHitTest()
        self.Name:SetColor(NameColor)
        self:CreateMeta()
        self.Quality = UIUtil.CreateText(self.Meta, "", Style.Size.Small, Style.Font.Body)
        self.Quality:SetColor(Style.Color.TextBody)
        Tooltip.AddControlTooltipManual(self.Quality, "Match quality",
            "How likely an even game is, by the players' ratings (Trueskill). It shows for two teams only, and not when a spawn mode moves players at launch.")

        -- rating-eligibility note under the map: amber when the game can't be ranked. Sim mods
        -- are the trigger here (what the server treats as unranked, Story J); other triggers can join.
        self.Ranked = UIUtil.CreateText(self.Meta, "", Style.Size.Small, Style.Font.Body)
        self.Ranked:SetColor(Style.Color.Warning)   -- warning amber
        self.Ranked:DisableHitTest()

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

        -- the host edits the setup only while it isn't locked (everyone ready, Story 72); the function
        -- reads model LazyVars only, so it follows host status, readiness and observers on its own
        self.CanEditSetup = self.Trash:Add(LazyVarCreate())
        self.CanEditSetup:Set(function()
            return CustomLobbyLocalModel.GetSingleton().IsHost() and not CustomLobbyController.OptionsLocked()
        end)
        self.Tools = CustomLobbyPreviewTools.Create(self.MapArea, self.Preview.Surface, self.CanEditSetup)
        self.Tabs = CustomLobbyTabs.Create(self.TabsArea, {
            Tabs = {
                {
                    Label = "<LOC _Options>Options", Create = CustomLobbyOptionsPanel.Create, Badge = self.OptionsBadge,
                },
                {
                    Label = "Mods", Create = CustomLobbyModsPanel.Create, Badge = self.ModsBadge,
                },
                {
                    Label = "<LOC tooltipui0211>Units", Create = CustomLobbyUnitsPanel.Create, Badge = self.RestrictionsBadge,
                },
            },
            OnSelect = function(index) self:RefreshButtons(index) end,
        })
        self:CreateButtons()

        self.QualityObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbySlotsDerivedModel.GetTeamsVar(), function(teamsLazy)
                local quality = teamsLazy().Quality
                self.Quality:SetText(quality and LOCF("<LOC lobui_0418>Game quality: %s%%", string.format("%.2f", quality)) or "")
                self:RefreshLine()
            end))

        -- the derived scenario model already loaded + deduped the map; we just re-render the name
        -- when the resolved scenario actually changes (a same-map rebroadcast won't re-fire this)
        self.ScenarioObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyScenarioDerivedModel.GetScenarioVar(), function(scenarioLazy)
                scenarioLazy()
                self:RefreshMap()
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
    end,

    ---@param self UICustomLobbyConfigInterface
    __post_init = function(self)
        Layouter(self.MapArea):AtLeftIn(self):AtRightIn(self):AtTopIn(self):Height(MapHeight):End()
        Layouter(self.TabsArea)
            :AtLeftIn(self):AtRightIn(self):AnchorToBottom(self.MapArea, PanelGap):AtBottomIn(self)
            :End()

        Layouter(self.TitleBar):AtLeftIn(self.MapArea):AtRightIn(self.MapArea):AtTopIn(self.MapArea):Height(Controls.TitleHeight):End()
        Layouter(self.Preview):AtLeftIn(self.MapArea):AtRightIn(self.MapArea):AnchorToBottom(self.TitleBar):End()
        self.Preview.Height:Set(function() return self.Preview.Width() end)
        Layouter(self.Tools)
            :AtLeftIn(self.MapArea):AtRightIn(self.MapArea):AtBottomIn(self.MapArea):Height(CustomLobbyPreviewTools.Height)
            :End()
        self:LayoutLine()

        local foot = Controls.CellHeight + Controls.CellGap
        Layouter(self.Tabs):AtLeftIn(self.TabsArea):AtRightIn(self.TabsArea):AtTopIn(self.TabsArea):AtBottomIn(self.TabsArea, foot):End()
        for _, cell in { self.EditButton, self.ResetButton } do
            Layouter(cell):AtBottomIn(self.TabsArea):Height(Controls.CellHeight):End()
        end
        Layouter(self.ResetButton):AtRightIn(self.TabsArea):End()
        self.ResetButton.Width:Set(function() return LayoutHelpers.ScaleNumber(self.HasReset() and ResetWidth or 0) end)
        Layouter(self.EditButton):AtLeftIn(self.TabsArea):End()
        self.EditButton.Right:Set(function()
            return self.ResetButton.Left() - LayoutHelpers.ScaleNumber(self.HasReset() and Controls.CellGap or 0)
        end)
    end,

    --- Three-phase init: the interface calls this after sizing the column. Forwards to the tabs
    --- container (its first panel's grid needs a concrete height) and renders the map's name.
    ---@param self UICustomLobbyConfigInterface
    Initialize = function(self)
        self:RefreshMap()
        self.Tabs:Initialize()
    end,

    --- Renders the map's name, author and reclaim, straight from the derived scenario model.
    ---@param self UICustomLobbyConfigInterface
    RefreshMap = function(self)
        local scenario = CustomLobbyScenarioDerivedModel.GetScenario()
        if scenario then
            self.Name:SetText(Truncate(scenario.Name, NameMaxChars))
        else
            local hasFile = CustomLobbyLaunchModel.GetSingleton().ScenarioFile()
            self.Name:SetText(hasFile and "Unknown map" or "No map selected")
        end
        self:RefreshMeta(scenario and scenario.Info or false)
    end,

    --- Creates the buttons under the tabs. The active tab decides what they do.
    ---@param self UICustomLobbyConfigInterface
    CreateButtons = function(self)
        self.HasReset = self.Trash:Add(LazyVarCreate(true))
        self.EditButton = Controls.CreateCell(self.TabsArea, {
            Label = Editors[1].Label,
            Title = "<LOC customlobby_0003>Change", Body = "Edit what the tab shows. Options and units are up to the host; your own UI mods are up to you.",
            OnClick = function() Editors[self.Tabs.ActiveTab].Open(GetFrame(0)) end,
        })
        self.ResetButton = Controls.CreateCell(self.TabsArea, {
            Label = "<LOC customlobby_0007>Defaults",
            Title = "<LOC customlobby_0007>Defaults", Body = "Set every game option back to its default. Everyone is set to not ready.",
            OnClick = function()
                CustomLobbyDialog.Ask("<LOC options_0002>Are you sure you want to reset to default values?",
                    "<LOC _Yes>Yes", function() CustomLobbyController.RequestResetGameOptions() end, "<LOC _Cancel>Cancel")
            end,
        })
        self.EditObserver = self.Trash:Add(LazyVarDerive(self.CanEditSetup, function(canEditLazy)
            canEditLazy()
            self:RefreshButtons(self.Tabs.ActiveTab)
        end))
    end,

    --- Fits the buttons under the tabs to the active one. A button that doesn't apply is hidden, one the
    --- player may not use is disabled.
    ---@param self UICustomLobbyConfigInterface
    ---@param tab number
    RefreshButtons = function(self, tab)
        local editor = Editors[tab]
        local canEdit = self.CanEditSetup()
        self.EditButton:SetLabel(editor.Label)
        self.EditButton:SetEnabled(editor.Everyone or canEdit)
        self.HasReset:Set(tab == 1)
        self.ResetButton:SetEnabled(canEdit)
        if tab == 1 then
            self.ResetButton:Show()
        else
            self.ResetButton:Hide()
        end
    end,

    --- Creates the line under the preview (author + reclaim) and makes the map name open the map's page. Kept
    --- out of __init, whose closure would pass Lua 5.0's 32-upvalue limit.
    ---@param self UICustomLobbyConfigInterface
    CreateMeta = function(self)
        -- the map's author and reclaim, for every player (UI.md; before, only the host's map browser
        -- showed them). Each part collapses when the map doesn't declare it.
        self.Meta = Group(self.MapArea, "CustomLobbyMapMeta")
        self.Meta:DisableHitTest()
        self.MetaShade = Bitmap(self.Meta)
        self.MetaShade:SetSolidColor(Style.Color.Shade)
        self.MetaShade:DisableHitTest()
        self.HasReclaim = false
        self.MetaAuthor = UIUtil.CreateText(self.Meta, "", Style.Size.Small, Style.Font.Body)
        self.MetaAuthor:SetColor(MetaColor)
        self.MetaAuthor:DisableHitTest()
        self.MetaMass = UIUtil.CreateText(self.Meta, "", Style.Size.Small, Style.Font.Body)
        self.MetaMass:SetColor(MetaColor)
        self.MetaMass:DisableHitTest()
        self.MetaMassIcon = Bitmap(self.Meta)
        self.MetaMassIcon:SetTexture(UIUtil.UIFile(MassIcon))
        self.MetaMassIcon:DisableHitTest()
        self.MetaEnergy = UIUtil.CreateText(self.Meta, "", Style.Size.Small, Style.Font.Body)
        self.MetaEnergy:SetColor(MetaColor)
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
                control:SetColor(Style.Color.Accent)
                Tooltip.CreateMouseoverDisplay(control,
                    { text = "Map page", body = "Open the map's web page in your browser." }, nil, true)
            elseif event.Type == 'MouseExit' then
                control:SetColor(NameColor)
                Tooltip.DestroyMouseoverDisplay()
            elseif event.Type == 'ButtonPress' and event.Modifiers.Left then
                CustomLobbyLinks.Open(self.MapUrl)
                return true
            end
            return false
        end
    end,

    --- Lays out the line at the bottom of the preview, on a dark strip that is only there with something to say: the author or the "unranked" note on the left,
    --- the match quality or the reclaim on the right.
    ---@param self UICustomLobbyConfigInterface
    LayoutLine = function(self)
        Layouter(self.Meta)
            :AtLeftIn(self.Preview, 6):AtRightIn(self.Preview, 6):AtBottomIn(self.Preview):Height(LineHeight)
            :Over(self.Preview, 60)
            :End()
        Layouter(self.MetaShade):AtLeftIn(self.Preview):AtRightIn(self.Preview):AtTopIn(self.Meta):AtBottomIn(self.Meta):End()
        for _, text in { self.MetaAuthor, self.Ranked } do
            Layouter(text):AtLeftIn(self.Meta):AtVerticalCenterIn(self.Meta):End()
        end
        Layouter(self.Quality):AtRightIn(self.Meta):AtVerticalCenterIn(self.Meta):End()
        Layouter(self.MetaEnergyIcon):AtRightIn(self.Meta):AtVerticalCenterIn(self.Meta):Width(MetaIconSize):Height(MetaIconSize):End()
        Layouter(self.MetaEnergy):AnchorToLeft(self.MetaEnergyIcon, 3):AtVerticalCenterIn(self.Meta):End()
        Layouter(self.MetaMassIcon):AnchorToLeft(self.MetaEnergy, 8):AtVerticalCenterIn(self.Meta):Width(MetaIconSize):Height(MetaIconSize):End()
        Layouter(self.MetaMass):AnchorToLeft(self.MetaMassIcon, 3):AtVerticalCenterIn(self.Meta):End()
    end,

    --- Decides what the line shows: the note goes before the author, the quality before the reclaim. By
    --- opacity, since `Show()` of the panel would bring back a hidden one.
    ---@param self UICustomLobbyConfigInterface
    RefreshLine = function(self)
        self.MetaAuthor:SetAlpha(self.Ranked:GetText() == "" and 1.0 or 0.0)
        local reclaim = self.HasReclaim and self.Quality:GetText() == ""
        for _, control in { self.MetaMass, self.MetaMassIcon, self.MetaEnergy, self.MetaEnergyIcon } do
            control:SetAlpha(reclaim and 1.0 or 0.0)
        end
        local empty = self.Ranked:GetText() == "" and self.MetaAuthor:GetText() == "" and self.Quality:GetText() == "" and not reclaim
        self.MetaShade:SetAlpha(empty and 0.0 or 1.0)
    end,

    --- Renders the author + reclaim and the map-page link from the scenario info (`author`,
    --- `reclaim = { mass, energy }`, `url` — the optional fields of a map's _scenario.lua).
    ---@param self UICustomLobbyConfigInterface
    ---@param info table | false
    RefreshMeta = function(self, info)
        info = info or {}
        local author = info.author
        if type(author) == "string" and author ~= "" then
            self.MetaAuthor:SetText(LOCF("<LOC customlobby_0039>by %s", Truncate(author, AuthorMaxChars)))
        else
            self.MetaAuthor:SetText("")
        end

        local reclaim = info.reclaim
        local hasReclaim = type(reclaim) == "table" and type(reclaim[1]) == "number" and type(reclaim[2]) == "number"
            and reclaim[1] + reclaim[2] > 0
        if hasReclaim then
            self.MetaMass:SetText(FormatAmount(reclaim[1]))
            self.MetaEnergy:SetText(FormatAmount(reclaim[2]))
        end

        self.HasReclaim = hasReclaim
        self:RefreshLine()
        self.MapUrl = CustomLobbyLinks.IsAllowed(info.url) and info.url or false
        self.Name:SetColor(NameColor)
    end,

    --- Shows an amber "Unranked" note under the map when the game can't be ranked — active sim mods
    --- (Story J) or active unit restrictions (Story K rating eligibility), the two the server treats as
    --- unranked; blank when neither applies. Reactive via the mods + restrictions derived models.
    ---@param self UICustomLobbyConfigInterface
    RefreshRanked = function(self)
        local gameCount = CustomLobbyModsDerivedModel.GetModsVar()().GameCount or 0
        local restrictions = CustomLobbyRestrictionsDerivedModel.GetRestrictionsVar()().Count or 0
        local reasons = {}
        if gameCount > 0 then
            table.insert(reasons, "Mods")
        end
        if restrictions > 0 then
            table.insert(reasons, LOC("<LOC tooltipui0211>Units"))
        end
        self.Ranked:SetText(table.getn(reasons) > 0 and (LOC("<LOC customlobby_0042>Unranked: ") .. table.concat(reasons, ", ")) or "")
        self:RefreshLine()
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
