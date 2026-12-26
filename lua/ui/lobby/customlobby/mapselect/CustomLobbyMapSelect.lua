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

-- The map column of the options dialog: the installed maps, all or the favourites, with a search, a filter
-- (`CustomLobbyMapFilter`) and a button for a random one.
--
-- It owns no synced state and changes nothing itself: `OnPicked` tells the dialog which map the player
-- clicked, and the dialog sets it on OK. A filter never changes the picked map, also when it hides it.
--
-- For who can't change the game (`Viewing`) a click only shows the map, and the button leads back to the map of the game.
--
-- The list is text-only: a preview per row takes too much memory while it shows (see CLAUDE.md). The one preview is
-- that of the picked map (`CustomLobbyMapDetails`).

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Prefs = import("/lua/user/prefs.lua")

local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
local CustomLobbyMapFavorites = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapfavorites.lua")
local CustomLobbyMapFilter = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapfilter.lua")
local CustomLobbyMapList = import("/lua/ui/lobby/customlobby/mapselect/customlobbymaplist.lua")
local CustomLobbyPickerColumn = import("/lua/ui/lobby/customlobby/optionselect/customlobbypickercolumn.lua").CustomLobbyPickerColumn
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

local PrefsKey = "customlobby_mapselect"

local AllTab, FavoritesTab = 1, 2

---@class UICustomLobbyMapSelect : UICustomLobbyPickerColumn
---@field Filter UICustomLobbyMapFilter
---@field List UICustomLobbyMapList
---@field Empty Text
---@field Viewing boolean
---@field GameFile FileName | false            # lowercased; the map of the game
---@field PickedFile FileName | false          # lowercased
---@field Scenarios UILobbyScenarioInfo[]
---@field Filtered UILobbyScenarioInfo[]
---@field Ready boolean
---@field OnPicked fun(scenario: UILobbyScenarioInfo)
---@field ScenariosObserver LazyVar
---@field FavoritesObserver LazyVar
local CustomLobbyMapSelect = ClassUI(CustomLobbyPickerColumn) {

    ---@param self UICustomLobbyMapSelect
    ---@param parent Control
    ---@param scenarioFile FileName | false     # the map to start on
    ---@param onPicked fun(scenario: UILobbyScenarioInfo)
    ---@param viewing? boolean
    __init = function(self, parent, scenarioFile, onPicked, viewing)
        CustomLobbyPickerColumn.__init(self, parent, { Title = "<LOC customlobby_0066>Map", Sign = 'maps' })
        self.PickedFile = scenarioFile and string.lower(scenarioFile)
        self.GameFile = self.PickedFile
        self.Viewing = viewing or false
        self.OnPicked = onPicked
        self.Scenarios = CustomLobbyMapCatalog.GetScenarios()
        self.Filtered = {}
        self.Ready = false

        local saved = Prefs.GetFromCurrentProfile(PrefsKey) or {}
        self.Filter = CustomLobbyMapFilter.CreateFilter(saved)

        self:SetTabs({
            { Title = "<LOC customlobby_0024>Any", Body = "Every installed map that passes the filter." },
            { Title = "<LOC customlobby_0054>Favourites", Body = "The maps you marked with the star at the end of their row." },
        }, function() self:Populate() end)
        self:SelectTab(saved.favorites and FavoritesTab or AllTab)
        self:SetSearch(saved.search or "", "Filter the list by map name or author.", function() self:Populate() end, {
            Sign = 'filter', Label = "<LOC customlobby_0056>Filter", Title = "<LOC customlobby_0056>Filter",
            Body = "Filter the list by size, player count and kind of map.",
            OnClick = function()
                CustomLobbyMapFilter.Open(self.Tool, self.Filter, function() self:Populate() end)
            end,
        })
        self:SetFooter({ self.Viewing and {
            Sign = 'maps', Label = "<LOC customlobby_0126>Map of the game", Title = "<LOC customlobby_0126>Map of the game",
            Body = "<LOC customlobby_0127>Show the map the host has picked again.",
            OnClick = function() self:PickGameMap() end,
        } or {
            Sign = 'refresh', Label = "<LOC lobui_0501>Random", Title = "<LOC lobui_0501>Random", Body = "Pick a random map of the list above.",
            OnClick = function() self:PickRandom() end,
        } })

        self.List = CustomLobbyMapList.Create(self.Body)
        self.List.OnSelect = function(scenario) self:Pick(scenario) end
        self.List.IsFavorite = function(scenario) return CustomLobbyMapFavorites.IsFavorite(scenario.file) end
        self.List.OnFavorite = function(scenario) CustomLobbyMapFavorites.Toggle(scenario.file) end

        self.Empty = UIUtil.CreateText(self.Body, "<LOC customlobby_0038>No maps match", Style.Size.Label, Style.Font.Body)
        self.Empty:SetColor(Style.Color.TextSecondary)
        self.Empty:DisableHitTest()
        self.Empty:Hide()

        -- the catalog streams the maps in over many frames
        self.ScenariosObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyMapCatalog.GetScenariosVar(), function(scenariosLazy)
                self.Scenarios = scenariosLazy()
                self:Populate()
            end))
        -- also when the client changes them
        self.FavoritesObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyMapFavorites.GetFavoritesVar(), function(favoritesLazy)
                favoritesLazy()
                local top = self.List.ScrollTop
                self:Populate()
                self.List:ScrollSetTop(nil, top)
            end))
        CustomLobbyMapCatalog.EnsureLoaded()
    end,

    ---@param self UICustomLobbyMapSelect
    __post_init = function(self)
        CustomLobbyPickerColumn.__post_init(self)
        Layouter(self.List):Fill(self.Body):End()
        Layouter(self.Empty):AtHorizontalCenterIn(self.Body):AtTopIn(self.Body, 12):End()
    end,

    --- Builds the rows; the dialog calls this once the column has its size.
    ---@param self UICustomLobbyMapSelect
    Initialize = function(self)
        self.Ready = true
        self.List:Initialize()
        self:Populate()
    end,

    --- Lists the maps that pass the tab, the search and the filter.
    ---@param self UICustomLobbyMapSelect
    Populate = function(self)
        if not self.Ready then
            return
        end
        local latest = {}
        for _, scenario in self.Scenarios do
            local name = string.lower(scenario.name or "")
            local version = scenario.map_version or 0
            if not latest[name] or version > latest[name] then
                latest[name] = version
            end
        end

        local search = self:SearchText()
        local all, favorites = {}, {}
        for _, scenario in self.Scenarios do
            local text = string.lower((scenario.name or "") .. " " .. (scenario.author or ""))
            if (search == "" or string.find(text, search, 1, true)) and self.Filter:Passes(scenario, latest) then
                table.insert(all, scenario)
                if CustomLobbyMapFavorites.IsFavorite(scenario.file) then
                    table.insert(favorites, scenario)
                end
            end
        end

        self.Filtered = self.ActiveTab == FavoritesTab and favorites or all
        self.List:SetItems(self.Filtered)
        self:ShowPicked()
        if table.empty(self.Filtered) then
            self.Empty:Show()
        else
            self.Empty:Hide()
        end

        self.Count:SetText(LOCF("<LOC customlobby_0036>%d maps", table.getn(self.Filtered)))
        self.Tabs[AllTab]:SetLabel(LOCF("<LOC customlobby_0053>All (%d)", table.getn(all)))
        self.Tabs[FavoritesTab]:SetLabel(LOC("<LOC customlobby_0054>Favourites") .. " (" .. table.getn(favorites) .. ")")
        local narrowed = self.Filter:Count()
        self.Tool:SetLabel(LOC("<LOC customlobby_0056>Filter") .. (narrowed > 0 and " " .. narrowed or ""))
        self:PaintFooter()
    end,

    ---@param self UICustomLobbyMapSelect
    PaintFooter = function(self)
        if self.Viewing then
            self.Footer[1]:SetEnabled(self.GameFile and self.PickedFile ~= self.GameFile and true or false)
        else
            self.Footer[1]:SetEnabled(not table.empty(self.Filtered))
        end
    end,

    --- Lights the map the host has picked, instead of the one the player looks at.
    ---@param self UICustomLobbyMapSelect
    ---@param file FileName | false
    SetGameMap = function(self, file)
        self.GameFile = file and string.lower(file)
        self.PickedFile = self.GameFile
        self:ShowPicked()
        self:PaintFooter()
    end,

    --- Goes back to the map of the game, also when the filter hides it.
    ---@param self UICustomLobbyMapSelect
    PickGameMap = function(self)
        local scenario = self.GameFile and CustomLobbyMapCatalog.LoadInfo(self.GameFile)
        if scenario then
            self:Pick(scenario)
        end
    end,

    --- The picked map's row, or nil while the list doesn't have it.
    ---@param self UICustomLobbyMapSelect
    ---@return number?
    PickedRow = function(self)
        for row, scenario in self.Filtered do
            if string.lower(scenario.file) == self.PickedFile then
                return row
            end
        end
    end,

    --- Lights the picked map's row and scrolls to it.
    ---@param self UICustomLobbyMapSelect
    ShowPicked = function(self)
        self.List:ShowSelection(self:PickedRow() or false)
    end,

    ---@param self UICustomLobbyMapSelect
    ---@param scenario UILobbyScenarioInfo
    Pick = function(self, scenario)
        local file = string.lower(scenario.file)
        if file ~= self.PickedFile then
            self.PickedFile = file
            self.OnPicked(scenario)
            self:PaintFooter()
        end
        self:ShowPicked()
    end,

    ---@param self UICustomLobbyMapSelect
    PickRandom = function(self)
        local count = table.getn(self.Filtered)
        if count > 0 then
            self:Pick(self.Filtered[math.random(1, count)])
        end
    end,

    --- Picks the map above or below the picked one.
    ---@param self UICustomLobbyMapSelect
    ---@param step number     # -1 or 1
    PickNext = function(self, step)
        local row = self:PickedRow()
        local scenario = self.Filtered[row and row + step or 1]
        if scenario then
            self:Pick(scenario)
        end
    end,

    ---@param self UICustomLobbyMapSelect
    OnDestroy = function(self)
        CustomLobbyMapFilter.Close()
        local prefs = { search = self.Search:GetText() or "", favorites = self.ActiveTab == FavoritesTab }
        self.Filter:Save(prefs)
        Prefs.SetToCurrentProfile(PrefsKey, prefs)
        CustomLobbyPickerColumn.OnDestroy(self)
    end,
}

---@param parent Control
---@param scenarioFile FileName | false
---@param onPicked fun(scenario: UILobbyScenarioInfo)
---@param viewing? boolean
---@return UICustomLobbyMapSelect
Create = function(parent, scenarioFile, onPicked, viewing)
    return CustomLobbyMapSelect(parent, scenarioFile, onPicked, viewing)
end
