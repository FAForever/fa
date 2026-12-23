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

-- The lobby's right column, all of it as wide as the column:
--
--                    Seton's Clutch     map name (opens the map's page) and match quality
--   ┌ map preview (square, bound) ─┐
--   │                              │
--   └──────────────────────────────┘
--   [ o ][ o ][ + ]                     overlays, enlarge, briefing   (CustomLobbyPreviewTools)
--   [ Change map  ][ Random map   ]
--   by <author>  1.2M  300k             only for a map that declares them
--   ┌ Options | Mods | Units ──────┐
--   │ the active tab's panel       │
--   │ [ Change options ][ Reset ]  │    acts on the active tab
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
local NameColor = Style.Color.TextSecondary
local HeadHeight = 44            -- the map's name and the match quality, over the preview
local ButtonHeight = 26          -- the buttons under the tabs
local ButtonGap = 4
local ResetWidth = 88
local Gap = 10                   -- between the preview, its buttons and the tabs (their frames stand out by 6)
local AuthorMaxChars = 24
local MetaIconSize = 12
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
---@field PreviewFrame Border
---@field TabsArea Group
---@field TabsFrame Border
---@field HasReset LazyVar<boolean>
---@field EditButton UICustomLobbyPlateButton    # opens the editor of the active tab
---@field ResetButton UICustomLobbyPlateButton   # default options, on the options tab
---@field EditObserver LazyVar
---@field Meta Group             # "by <author>" + the map's reclaim (mass / energy), "" for most maps
---@field HasMeta LazyVar<boolean>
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

        self.Preview = CustomLobbyMapPreview.Create(self, { Bound = true })

        self.Name = UIUtil.CreateText(self, "", Style.Size.Title, Style.Font.Label, true)
        self.Name:SetColor(NameColor)
        self.Quality = UIUtil.CreateText(self, "", Style.Size.Tiny, Style.Font.Label, true)
        self.Quality:SetColor(Style.Color.TextBody)
        Tooltip.AddControlTooltipManual(self.Quality, "Match quality",
            "How likely an even game is, by the players' ratings (Trueskill). It shows for two teams only, and not when a spawn mode moves players at launch.")

        self:CreateMeta()

        -- rating-eligibility note under the map: amber when the game can't be ranked. Sim mods
        -- are the trigger here (what the server treats as unranked, Story J); other triggers can join.
        self.Ranked = UIUtil.CreateText(self, "", Style.Size.Small, Style.Font.Body)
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
        self.Tools = CustomLobbyPreviewTools.Create(self, self.Preview.Surface, self.CanEditSetup)
        self.Tabs = CustomLobbyTabs.Create(self, {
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
        self.PreviewFrame = Style.Frame(self.Preview)

        self.QualityObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbySlotsDerivedModel.GetTeamsVar(), function(teamsLazy)
                local quality = teamsLazy().Quality
                self.Quality:SetText(quality and LOCF("<LOC lobui_0418>Game quality: %s%%", string.format("%.2f", quality)) or "")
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
        -- the map's name and the quality stand over the preview, right-aligned as in the FAF lobby
        Layouter(self.Name):AtLeftIn(self):AtRightIn(self, 2):AtTopIn(self):End()
        self.Name:SetClipToWidth(true)
        self.Name.Left:Set(function()
            return math.max(self.Left(), self.Right() - LayoutHelpers.ScaleNumber(2) - self.Name.TextAdvance())
        end)
        Layouter(self.Quality):AtRightIn(self, 2):AtTopIn(self, 21):End()

        Layouter(self.Preview):AtLeftIn(self):AtRightIn(self):AtTopIn(self, HeadHeight):End()
        self.Preview.Height:Set(function() return self.Preview.Width() end)
        Layouter(self.Tools)
            :AtLeftIn(self):AtRightIn(self):AnchorToBottom(self.Preview, Gap):Height(CustomLobbyPreviewTools.Height)
            :End()

        self:LayoutMeta()
        Layouter(self.Ranked):AtHorizontalCenterIn(self):AnchorToBottom(self.Meta, 1):End()

        -- the tabs fill the rest of the column, with their buttons inside the frame
        Layouter(self.Tabs)
            :AtLeftIn(self):AtRightIn(self)
            :AnchorToBottom(self.Ranked, 8):AtBottomIn(self, ButtonHeight + ButtonGap)
            :End()
        Layouter(self.TabsArea):AtLeftIn(self):AtRightIn(self):AtTopIn(self.Tabs):AtBottomIn(self):End()
        self.TabsFrame = Style.Frame(self.TabsArea)
        Layouter(self.EditButton):AtLeftIn(self):AtBottomIn(self):Height(ButtonHeight):End()
        Layouter(self.ResetButton):AtRightIn(self):AtBottomIn(self):Height(ButtonHeight):End()
        self.ResetButton.Width:Set(function() return LayoutHelpers.ScaleNumber(self.HasReset() and ResetWidth or 0) end)
        self.EditButton.Right:Set(function()
            return self.ResetButton.Left() - LayoutHelpers.ScaleNumber(self.HasReset() and ButtonGap or 0)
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
        self.TabsArea = Group(self, "CustomLobbyTabsArea")
        self.TabsArea:DisableHitTest()
        self.HasReset = self.Trash:Add(LazyVarCreate(true))
        self.EditButton = Controls.CreatePlateButton(self, {
            Label = Editors[1].Label,
            Title = "<LOC customlobby_0003>Change", Body = "Edit what the tab shows. Options and units are up to the host; your own UI mods are up to you.",
            OnClick = function() Editors[self.Tabs.ActiveTab].Open(GetFrame(0)) end,
        })
        self.ResetButton = Controls.CreatePlateButton(self, {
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

    --- Creates the map meta row (author + reclaim) and makes the map name open the map's page. Kept
    --- out of __init, whose closure would pass Lua 5.0's 32-upvalue limit.
    ---@param self UICustomLobbyConfigInterface
    CreateMeta = function(self)
        -- the map's author and reclaim, for every player (UI.md; before, only the host's map browser
        -- showed them). Each part collapses when the map doesn't declare it.
        self.Meta = Group(self, "CustomLobbyMapMeta")
        self.Meta:DisableHitTest()
        self.HasMeta = self.Trash:Add(LazyVarCreate(false))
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

    --- Lays the meta row out under the preview's buttons (its own method for the same upvalue reason).
    ---@param self UICustomLobbyConfigInterface
    LayoutMeta = function(self)
        -- the meta row: [by author] [mass + icon] [energy + icon], centred as one group
        Layouter(self.Meta):AtHorizontalCenterIn(self):AnchorToBottom(self.Tools, 2):End()
        self.Meta.Height:Set(function() return LayoutHelpers.ScaleNumber(self.HasMeta() and MetaIconSize + 4 or 0) end)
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
            and reclaim[1] + reclaim[2] > 0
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

        self.HasMeta:Set(hasReclaim or self.MetaAuthor:GetText() ~= "")
        self.MapUrl = CustomLobbyLinks.IsAllowed(info.url) and info.url or false
        self.Name:SetColor(NameColor)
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

    --- Shows an amber "Unranked" note under the map when the game can't be ranked — active sim mods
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
