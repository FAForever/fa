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

-- The column of the options dialog that shows the picked map: its preview, its name, the facts it declares
-- and its description. The dialog hands it the scenario (`SetScenario`).

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local TextArea = import("/lua/ui/controls/textarea.lua").TextArea
local CustomLobbyMapPreview = import("/lua/ui/lobby/customlobby/customlobbymappreview.lua")
local CustomLobbyPreviewTools = import("/lua/ui/lobby/customlobby/config/customlobbypreviewtools.lua")
local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
local CustomLobbyMapFilter = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapfilter.lua")
local CustomLobbyPickerColumn = import("/lua/ui/lobby/customlobby/optionselect/customlobbypickercolumn.lua").CustomLobbyPickerColumn
local CustomLobbyLinks = import("/lua/ui/lobby/customlobby/customlobbylinks.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

local Pad = 2
local NameGap = 12           -- under the preview
local FactHeight = 18
local ScrollGap = 18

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

--- The facts, one line each. A line whose map declares no value is left out.
---@type { Label: UnlocalizedString, Of: fun(scenario: UILobbyScenarioInfo): string | nil }[]
local Facts = {
    {
        Label = "<LOC _Players>Players",
        Of = function(scenario) return tostring(CustomLobbyMapFilter.ArmyCount(scenario)) end,
    },
    {
        Label = "<LOC lobui_0342>Size",
        Of = function(scenario)
            local width, height = CustomLobbyMapCatalog.SizeInKm(scenario)
            return width and width .. " x " .. height .. " km"
        end,
    },
    {
        Label = "<LOC customlobby_0062>Author",
        Of = function(scenario) return type(scenario.author) == "string" and scenario.author ~= "" and scenario.author end,
    },
    {
        Label = "<LOC customlobby_0061>Version",
        Of = function(scenario) return scenario.map_version and tostring(scenario.map_version) end,
    },
    {
        Label = "<LOC customlobby_0063>Reclaim",
        Of = function(scenario)
            local reclaim = scenario.reclaim
            if type(reclaim) == "table" and (reclaim[1] or 0) + (reclaim[2] or 0) > 0 then
                return FormatAmount(reclaim[1] or 0) .. " / " .. FormatAmount(reclaim[2] or 0)
            end
        end,
    },
}

---@class UICustomLobbyMapDetails : UICustomLobbyPickerColumn
---@field Preview UICustomLobbyMapPreview
---@field Tools UICustomLobbyPreviewTools
---@field Name Text
---@field Url string | false          # the map's allowed web page; the name opens it
---@field Facts { Label: Text, Value: Text }[]
---@field Description TextArea
---@field DescriptionScrollbar Scrollbar
---@field Problem string | false       # what is missing for the map to be played
local CustomLobbyMapDetails = ClassUI(CustomLobbyPickerColumn) {

    ---@param self UICustomLobbyMapDetails
    ---@param parent Control
    __init = function(self, parent)
        CustomLobbyPickerColumn.__init(self, parent, { Title = "<LOC customlobby_0057>Selected map", Sign = 'info', Tall = true })
        self.Problem = false
        self.Url = false

        self.Preview = CustomLobbyMapPreview.Create(self.Body)
        self.Tools = CustomLobbyPreviewTools.Create(self.Body, self.Preview, false)

        self.Name = UIUtil.CreateText(self.Body, "", Style.Size.Subtitle, Style.Font.Title)
        self.Name:SetColor(Style.Color.TextBright)
        self.Name.HandleEvent = function(control, event)
            if not self.Url then
                return false
            end
            if event.Type == 'MouseEnter' then
                control:SetColor(Style.Color.Accent)
                Tooltip.CreateMouseoverDisplay(control,
                    { text = "Map page", body = "Open the map's web page in your browser." }, nil, true)
            elseif event.Type == 'MouseExit' then
                control:SetColor(Style.Color.TextBright)
                Tooltip.DestroyMouseoverDisplay()
            elseif event.Type == 'ButtonPress' then
                CustomLobbyLinks.Open(self.Url)
                return true
            end
            return false
        end

        self.Facts = {}
        for index, fact in ipairs(Facts) do
            local label = UIUtil.CreateText(self.Body, fact.Label, Style.Size.Small, Style.Font.Body)
            label:SetColor(Style.Color.TextMuted)
            label:DisableHitTest()
            local value = UIUtil.CreateText(self.Body, "", Style.Size.Small, Style.Font.Body)
            value:SetColor(Style.Color.TextBody)
            value:DisableHitTest()
            self.Facts[index] = { Label = label, Value = value }
        end

        self.Description = TextArea(self.Body, 100, 80)
        self.Description:SetFont(Style.Font.Body, Style.Size.Small)
        self.Description:SetColors(Style.Color.TextBody, Style.Color.Transparent, Style.Color.TextBody, Style.Color.Transparent)
    end,

    ---@param self UICustomLobbyMapDetails
    __post_init = function(self)
        CustomLobbyPickerColumn.__post_init(self)
        local body = self.Body
        Layouter(self.Preview):AtLeftIn(body):AtRightIn(body):AtTopIn(body):End()
        self.Preview.Height:Set(function() return self.Preview.Width() end)
        Layouter(self.Name):AtLeftIn(body, Pad):AtRightIn(body, Pad):AnchorToBottom(self.Preview, NameGap):End()
        self.Name:SetClipToWidth(true)
        for _, fact in self.Facts do
            Layouter(fact.Label):AtLeftIn(body, Pad):End()
            Layouter(fact.Value):AtRightIn(body, Pad):AnchorToRight(fact.Label, 8):AtVerticalCenterIn(fact.Label):End()
            fact.Value:SetClipToWidth(true)
            local label, value = fact.Label, fact.Value
            value.Left:Set(function()
                return math.max(label.Right() + LayoutHelpers.ScaleNumber(8), value.Right() - value.TextAdvance())
            end)
        end
        self:PlaceFacts({})

        -- the text area keeps the size it was made with until `Initialize` binds it: it wraps its text on
        -- that, which reads the sides of a parent that has no place yet
        Layouter(self.Description):AtLeftIn(body, Pad):AtRightIn(body, ScrollGap + 2):AtBottomIn(body, 4):End()
        self.DescriptionScrollbar = UIUtil.CreateLobbyVertScrollbar(self.Description, 2)
        UIUtil.ForwardWheelToScroll(self.Description, self.Description)
    end,

    ---@param self UICustomLobbyMapDetails
    Initialize = function(self)
        local description = self.Description
        description.Height:Set(function() return description.Bottom() - description.Top() end)
        description.Width:Set(function() return description.Right() - description.Left() end)
        self:UpdateScrollbar()
    end,

    --- Puts the facts that have a value under the name and the description under them.
    ---@param self UICustomLobbyMapDetails
    ---@param values table<number, string>     # by the fact's place in `Facts`
    PlaceFacts = function(self, values)
        local shown = 0
        for index, fact in ipairs(self.Facts) do
            local value = values[index]
            Layouter(fact.Label):AnchorToBottom(self.Name, 6 + shown * FactHeight):End()
            fact.Value:SetText(value or "")
            fact.Label:SetAlpha(value and 1.0 or 0.0)
            if value then
                shown = shown + 1
            end
        end
        Layouter(self.Description):AnchorToBottom(self.Name, 12 + shown * FactHeight):End()
    end,

    --- Shows a map.
    ---@param self UICustomLobbyMapDetails
    ---@param scenario UILobbyScenarioInfo | nil
    SetScenario = function(self, scenario)
        self.Problem = false
        self.Tools:Arrange(scenario and { Info = scenario } or false)
        if not scenario then
            self.Preview.Surface:Clear()
            self.Name:SetText("")
            self.Url = false
            self.Description:SetText("")
            self:PlaceFacts({})
            self:UpdateScrollbar()
            return
        end
        for _, part in { 'map', 'script', 'save' } do
            if not DiskGetFileInfo(scenario[part]) then
                self.Problem = "The map can't be played, its " .. part .. " file is missing"
            end
        end

        self.Preview.Surface:SetScenario(scenario, CustomLobbyMapCatalog.LoadMarkers(scenario))
        self.Name:SetText(LOC(scenario.name) or "?")
        self.Name:SetColor(Style.Color.TextBright)
        self.Url = scenario.url and CustomLobbyLinks.IsAllowed(scenario.url) and scenario.url or false
        self.Description:SetText(scenario.description and LOC(scenario.description) or "")

        local values = {}
        for index, fact in ipairs(Facts) do
            values[index] = fact.Of(scenario) or nil
        end
        self:PlaceFacts(values)
        self:UpdateScrollbar()
    end,

    --- Shows the scrollbar only for a description that doesn't fit.
    ---@param self UICustomLobbyMapDetails
    UpdateScrollbar = function(self)
        if self.Description:GetTextHeight() > self.Description.Height() then
            self.DescriptionScrollbar:Show()
        else
            self.DescriptionScrollbar:Hide()
        end
    end,
}

---@param parent Control
---@return UICustomLobbyMapDetails
Create = function(parent)
    return CustomLobbyMapDetails(parent)
end
