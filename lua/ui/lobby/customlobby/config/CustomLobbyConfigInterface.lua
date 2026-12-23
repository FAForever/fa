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

-- The lobby's right column: a card for the map, one for the options, and under it the two buttons for the setup.
--
--   ┌ map ─────────────────────────┐
--   │ Seton's Clutch               │    opens the map's page
--   │ Game quality: 80%            │    only for two teams
--   │ preview (square, bound)      │    its buttons lie on it (CustomLobbyPreviewTools)
--   │ 20x20  8p  36 m  4 e         │    size, players, mass and hydrocarbon points
--   │ by <author>  Reclaim 1.2M ...│    only for a map that declares them
--   │ Unranked - ...               │    only for a game that is
--   └──────────────────────────────┘
--   ┌ options ─────────────────────┐
--   │ …                            │    and the unit restrictions, if there are any
--   └──────────────────────────────┘
--   [   Options   ][   Presets    ]
--
-- The preview is the shared bound `CustomLobbyMapPreview` (subscribes to `ScenarioFile`, renders
-- faction spawns; the engine caches the single current map's texture, so churn is free).

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local CustomLobbyMapPreview = import("/lua/ui/lobby/customlobby/customlobbymappreview.lua")
local CustomLobbyPreviewTools = import("/lua/ui/lobby/customlobby/config/customlobbypreviewtools.lua")
local CustomLobbyOptionsPanel = import("/lua/ui/lobby/customlobby/config/customlobbyoptionspanel.lua")
local CustomLobbyModSelect = import("/lua/ui/lobby/customlobby/modselect/customlobbymodselect.lua")
local CustomLobbyOptionSelect = import("/lua/ui/lobby/customlobby/optionselect/customlobbyoptionselect.lua")
local CustomLobbyPresetSelect = import("/lua/ui/lobby/customlobby/presetselect/customlobbypresetselect.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
local CustomLobbyRestrictionsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyrestrictionsderivedmodel.lua")
local CustomLobbyModsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbymodsderivedmodel.lua")
local CustomLobbySlotsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyslotsderivedmodel.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
local CustomLobbyLinks = import("/lua/ui/lobby/customlobby/customlobbylinks.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

local NameMaxChars = 30
local MetaColor = Style.Color.TextSecondary
local NameColor = Style.Color.TextBright
local HeadHeight = 30            -- the map's name and beside it the match quality, over the preview
local ButtonGap = 8
local ButtonsGap = 18            -- between the options and the buttons under them
local BoxGap = 26                -- between the areas, whose cards stand out by 8 each
local AuthorMaxChars = 24
local MetaIconSize = 12
local FactsGap = 12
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
---@field MapBox Group
---@field MapFrame Border
---@field OptionsBox Group
---@field OptionsFrame Border
---@field Options UICustomLobbyOptionsPanel
---@field OptionsButton UICustomLobbyPlateButton
---@field PresetsButton UICustomLobbyPlateButton      # the setup presets (host loads and saves; a client saves only)
---@field Facts Group            # the map's size, players, mass and hydrocarbon points
---@field HasFacts LazyVar<boolean>
---@field FactsSize Text
---@field FactsPlayers Text
---@field FactsMass Text
---@field FactsMassIcon Bitmap
---@field FactsHydro Text
---@field FactsHydroIcon Bitmap
---@field Meta Group             # "by <author>" + the map's reclaim (mass / energy), "" for most maps
---@field HasMeta LazyVar<boolean>
---@field MetaAuthor Text
---@field MetaMass Text
---@field MetaMassIcon Bitmap
---@field MetaEnergy Text
---@field MetaEnergyIcon Bitmap
---@field MapUrl string | false  # the map's allowed web page; the map name opens it
---@field IsUnranked LazyVar<boolean>
---@field Ranked Text            # amber "Unranked" note under the map, shown when sim mods / restrictions are active
---@field RankedObserver LazyVar
---@field RestrictionsRankedObserver LazyVar
---@field Tools UICustomLobbyPreviewTools
---@field ScenarioObserver LazyVar
---@field CanEditSetup LazyVar     # host, and the setup isn't locked by everyone being ready
local CustomLobbyConfigInterface = ClassUI(Group) {

    ---@param self UICustomLobbyConfigInterface
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyConfigInterface")

        self.Trash = TrashBag()

        self.MapBox = Group(self, "CustomLobbyMapBox")
        self.MapBox:DisableHitTest()
        self.OptionsBox = Group(self, "CustomLobbyOptionsBox")
        self.OptionsBox:DisableHitTest()

        self.Preview = CustomLobbyMapPreview.Create(self, { Bound = true })

        self.Name = UIUtil.CreateText(self, "", Style.Size.Title, Style.Font.Title)
        self.Name:SetColor(NameColor)
        self.Quality = UIUtil.CreateText(self, "", Style.Size.Small, Style.Font.Label)
        self.Quality:SetColor(Style.Color.TextMuted)
        Tooltip.AddControlTooltipManual(self.Quality, "Match quality",
            "How likely an even game is, by the players' ratings (Trueskill). It shows for two teams only, and not when a spawn mode moves players at launch.")

        self:CreateFacts()
        self:CreateMeta()

        -- rating-eligibility note under the map: amber when the game can't be ranked. Sim mods
        -- are the trigger here (what the server treats as unranked, Story J); other triggers can join.
        self.IsUnranked = self.Trash:Add(LazyVarCreate(false))
        self.Ranked = UIUtil.CreateText(self, "", Style.Size.Small, Style.Font.Body)
        self.Ranked:SetColor(Style.Color.Warning)   -- warning amber
        self.Ranked:DisableHitTest()

        -- the host edits the setup only while it isn't locked (everyone ready, Story 72); the function
        -- reads model LazyVars only, so it follows host status, readiness and observers on its own
        self.CanEditSetup = self.Trash:Add(LazyVarCreate())
        self.CanEditSetup:Set(function()
            return CustomLobbyLocalModel.GetSingleton().IsHost() and not CustomLobbyController.OptionsLocked()
        end)
        self.Tools = CustomLobbyPreviewTools.Create(self, self.Preview, true)
        self.Options = CustomLobbyOptionsPanel.Create(self.OptionsBox, self.CanEditSetup)
        self:CreateButtons()
        self.MapFrame = Style.Frame(self.MapBox)
        self.OptionsFrame = Style.Frame(self.OptionsBox)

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
        Layouter(self.MapBox):AtLeftIn(self):AtRightIn(self):AtTopIn(self):End()
        self.MapBox.Bottom:Set(function()
            return self.IsUnranked() and self.Ranked.Bottom() or self.HasMeta() and self.Meta.Bottom()
                or self.HasFacts() and self.Facts.Bottom() or self.Preview.Bottom()
        end)
        self.MapBox.Height:Set(function() return self.MapBox.Bottom() - self.MapBox.Top() end)

        -- the map's name and the quality stand over the preview
        Layouter(self.Name):AtLeftIn(self.MapBox, 2):AtTopIn(self.MapBox, -2):End()
        self.Name:SetClipToWidth(true)
        self.Name.Width:Set(function()
            local room = self.MapBox.Width() - LayoutHelpers.ScaleNumber(4)
            local quality = self.Quality.TextAdvance()
            return math.min(self.Name.TextAdvance(), quality > 0 and room - quality - LayoutHelpers.ScaleNumber(12) or room)
        end)
        Layouter(self.Quality):AtRightIn(self.MapBox, 2):AtVerticalCenterIn(self.Name, 1):End()

        Layouter(self.Preview):AtLeftIn(self.MapBox):AtRightIn(self.MapBox):AtTopIn(self.MapBox, HeadHeight):End()
        self.Preview.Height:Set(function() return self.Preview.Width() end)

        self:LayoutFacts()
        self:LayoutMeta()
        Layouter(self.Ranked):AtHorizontalCenterIn(self):AnchorToBottom(self.Meta, 1):End()

        -- the buttons stand at the bottom and the options take the rest of the column
        local buttons = { self.OptionsButton, self.PresetsButton }
        for index, control in ipairs(buttons) do
            local button, first = control, index == 1     -- a loop's own variables are shared by its closures
            Layouter(button):AtBottomIn(self):Height(Controls.PlateHeight):End()     -- they are as wide as the cards
            local outset = LayoutHelpers.ScaleNumber(8)
            button.Width:Set(function() return math.floor((self.Width() + 2 * outset - LayoutHelpers.ScaleNumber(ButtonGap)) / 2) end)
            button.Left:Set(function() return first and self.Left() - outset or self.Right() + outset - button.Width() end)
        end
        Layouter(self.OptionsBox)
            :AtLeftIn(self):AtRightIn(self):AnchorToBottom(self.MapBox, BoxGap):AtBottomIn(self, Controls.PlateHeight + ButtonsGap)
            :End()
    end,

    --- Three-phase init: the interface calls this after sizing the column. Forwards to the
    --- options (their grid needs a concrete height) and renders the map's name.
    ---@param self UICustomLobbyConfigInterface
    Initialize = function(self)
        self:RefreshMap()
        self.Options:Initialize()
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
        self:RefreshFacts(scenario)
        self:RefreshMeta(scenario and scenario.Info or false)
    end,

    --- Creates the buttons under the options. The host's one opens the setup of the game while it can be changed;
    --- for everyone else it is the way to their own UI mods, as in the FAF lobby.
    ---@param self UICustomLobbyConfigInterface
    CreateButtons = function(self)
        self.OptionsButton = Controls.CreatePlateButton(self, {
            Label = "<LOC _Options>Options", Title = "<LOC _Options>Options",
            Body = "The host sets up the game here: its map, mods, options and unit restrictions. The other players pick their own UI mods.",
            OnClick = function()
                local dialog = self.CanEditSetup() and CustomLobbyOptionSelect or CustomLobbyModSelect
                dialog.Open(GetFrame(0))
            end,
        })
        -- a client can save the host's setup for when it hosts itself; the dialog keeps loading to the host
        self.PresetsButton = Controls.CreatePlateButton(self, {
            Label = "<LOC customlobby_0040>Presets", Title = "<LOC lobui_0424>Presets",
            Body = "Save the current setup as a named preset. The host can also load, rename and delete presets; a client can save and manage its own.",
            OnClick = function() CustomLobbyPresetSelect.Open(GetFrame(0)) end,
        })
    end,

    --- Creates the row of facts under the preview: the size, the players, the mass and the hydrocarbon points.
    ---@param self UICustomLobbyConfigInterface
    CreateFacts = function(self)
        self.Facts = Group(self, "CustomLobbyMapFacts")
        self.HasFacts = self.Trash:Add(LazyVarCreate(false))
        for _, name in { 'FactsSize', 'FactsPlayers', 'FactsMass', 'FactsHydro' } do
            self[name] = UIUtil.CreateText(self.Facts, "", Style.Size.Small, Style.Font.Body)
            self[name]:SetColor(MetaColor)
        end
        self.FactsMassIcon = Bitmap(self.Facts, UIUtil.UIFile(MassIcon))
        self.FactsHydroIcon = Bitmap(self.Facts, UIUtil.UIFile(EnergyIcon))
        self.Facts:DisableHitTest(true)
    end,

    ---@param self UICustomLobbyConfigInterface
    LayoutFacts = function(self)
        Layouter(self.Facts):AtHorizontalCenterIn(self):AnchorToBottom(self.Preview, 5):End()
        self.Facts.Height:Set(function() return LayoutHelpers.ScaleNumber(self.HasFacts() and MetaIconSize + 4 or 0) end)
        self.Facts.Width:Set(function()
            return self.FactsSize.Width() + self.FactsPlayers.Width() + self.FactsMass.Width() + self.FactsHydro.Width()
                + LayoutHelpers.ScaleNumber(3 * FactsGap + 2 * (MetaIconSize + 3))
        end)
        Layouter(self.FactsSize):AtLeftIn(self.Facts):AtVerticalCenterIn(self.Facts):End()
        Layouter(self.FactsPlayers):AnchorToRight(self.FactsSize, FactsGap):AtVerticalCenterIn(self.Facts):End()
        Layouter(self.FactsMass):AnchorToRight(self.FactsPlayers, FactsGap):AtVerticalCenterIn(self.Facts):End()
        Layouter(self.FactsMassIcon):AnchorToRight(self.FactsMass, 3):AtVerticalCenterIn(self.Facts)
            :Width(MetaIconSize):Height(MetaIconSize):End()
        Layouter(self.FactsHydro):AnchorToRight(self.FactsMassIcon, FactsGap):AtVerticalCenterIn(self.Facts):End()
        Layouter(self.FactsHydroIcon):AnchorToRight(self.FactsHydro, 3):AtVerticalCenterIn(self.Facts)
            :Width(MetaIconSize):Height(MetaIconSize):End()
    end,

    ---@param self UICustomLobbyConfigInterface
    ---@param scenario UICustomLobbyScenario | false
    RefreshFacts = function(self, scenario)
        self.HasFacts:Set(scenario and true or false)
        if not scenario then
            self.Facts:Hide()
            return
        end
        self.Facts:Show()
        local width, height = CustomLobbyMapCatalog.SizeInKm(scenario.Info)
        self.FactsSize:SetText((width or "?") .. "x" .. (height or "?"))
        self.FactsPlayers:SetText(scenario.ArmyCount .. "p")
        -- a map that is generated to be explored keeps its deposits to itself
        local hidden = scenario.Info.hidePreviewMarkers
        self.FactsMass:SetText(hidden and "?" or tostring(table.getn(scenario.Markers.MassPoints)))
        self.FactsHydro:SetText(hidden and "?" or tostring(table.getn(scenario.Markers.HydroPoints)))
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

    --- Lays the meta row out under the preview (its own method for the same upvalue reason).
    ---@param self UICustomLobbyConfigInterface
    LayoutMeta = function(self)
        -- the meta row: [by author] [mass + icon] [energy + icon], centred as one group
        Layouter(self.Meta):AtHorizontalCenterIn(self):AnchorToBottom(self.Facts, 2):End()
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
            self.MetaMass:SetText(LOC("<LOC customlobby_0063>Reclaim") .. " " .. FormatAmount(reclaim[1]))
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
            table.insert(reasons, "units")
        end
        self.IsUnranked:Set(table.getn(reasons) > 0)
        self.Ranked:SetText(table.getn(reasons) > 0 and ("Unranked: " .. table.concat(reasons, ", ")) or "")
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
