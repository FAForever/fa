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

local Group = import("/lua/maui/group.lua").Group
local TextArea = import("/lua/ui/controls/textarea.lua").TextArea
local CustomLobbyMapPreview = import("/lua/ui/lobby/customlobby/customlobbymappreview.lua")
local CustomLobbyPreviewTools = import("/lua/ui/lobby/customlobby/config/customlobbypreviewtools.lua")
local CustomLobbyMapFacts = import("/lua/ui/lobby/customlobby/config/customlobbymapfacts.lua")
local CustomLobbyMapCatalog = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapcatalog.lua")
local CustomLobbyMapFilter = import("/lua/ui/lobby/customlobby/mapselect/customlobbymapfilter.lua")
local CustomLobbyPickerColumn = import("/lua/ui/lobby/customlobby/optionselect/customlobbypickercolumn.lua").CustomLobbyPickerColumn
local CustomLobbyLinks = import("/lua/ui/lobby/customlobby/customlobbylinks.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

local Pad = 2
local StripGap = 10          -- under the preview
local NameGap = 12
local FactHeight = 18
local ScrollGap = 18
local SideGap = 12           -- compact: between the preview and what stands beside it
local TipLength = 600        -- of the description, in a tooltip

--- The unscaled height of the compact card.
CompactHeight = 176

--- The other facts, one line each. A line whose map declares no value is left out.
---@type { Label: UnlocalizedString, Of: fun(scenario: UILobbyScenarioInfo): string | nil }[]
local Facts = {
    {
        Label = "<LOC customlobby_0062>Author",
        Of = function(scenario) return type(scenario.author) == "string" and scenario.author ~= "" and scenario.author end,
    },
    {
        Label = "<LOC customlobby_0061>Version",
        Of = function(scenario) return scenario.map_version and tostring(scenario.map_version) end,
    },
}

---@class UICustomLobbyMapDetails : UICustomLobbyPickerColumn
---@field Compact boolean             # low and wide: the preview on the left, the rest beside it, the description in a tooltip
---@field Side Group                  # where everything but the preview stands
---@field About string                # the description, for the tooltip
---@field Preview UICustomLobbyMapPreview
---@field Tools UICustomLobbyPreviewTools
---@field Strip UICustomLobbyMapFacts
---@field Name Text
---@field Url string | false          # the map's allowed web page; the name opens it
---@field Facts { Label: Text, Value: Text }[]
---@field Description TextArea | false
---@field DescriptionScrollbar Scrollbar
---@field Problem string | false       # what is missing for the map to be played
local CustomLobbyMapDetails = ClassUI(CustomLobbyPickerColumn) {

    ---@param self UICustomLobbyMapDetails
    ---@param parent Control
    ---@param compact? boolean
    __init = function(self, parent, compact)
        CustomLobbyPickerColumn.__init(self, parent, { Title = "<LOC customlobby_0057>Selected map", Sign = 'info', Tall = true })
        self.Problem = false
        self.Url = false
        self.About = ""
        self.Compact = compact or false
        self.Side = Group(self.Body, "Side")
        self.Side:DisableHitTest()

        self.Preview = CustomLobbyMapPreview.Create(self.Body)
        self.Tools = CustomLobbyPreviewTools.Create(self.Body, self.Preview, false)

        self.Strip = CustomLobbyMapFacts.Create(self.Body, self.Compact)

        self.Name = UIUtil.CreateText(self.Body, "", Style.Size.Subtitle, Style.Font.Title)
        self.Name:SetColor(Style.Color.TextBright)
        self.Name.HandleEvent = function(control, event)
            if not self.Url and self.About == "" then
                return false
            end
            if event.Type == 'MouseEnter' then
                if self.Url then
                    control:SetColor(Style.Color.Accent)
                end
                Tooltip.CreateMouseoverDisplay(control, self.About ~= "" and { text = self.Name:GetText(), body = self.About }
                    or { text = "Map page", body = "Open the map's web page in your browser." }, nil, true)
            elseif event.Type == 'MouseExit' then
                control:SetColor(Style.Color.TextBright)
                Tooltip.DestroyMouseoverDisplay()
            elseif event.Type == 'ButtonPress' and self.Url then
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

        self.Description = false
        if not self.Compact then
            self.Description = TextArea(self.Body, 100, 80)
            self.Description:SetFont(Style.Font.Body, Style.Size.Small)
            self.Description:SetColors(Style.Color.TextBody, Style.Color.Transparent, Style.Color.TextBody, Style.Color.Transparent)
        end
    end,

    ---@param self UICustomLobbyMapDetails
    __post_init = function(self)
        CustomLobbyPickerColumn.__post_init(self)
        local body, side = self.Body, self.Side
        if self.Compact then
            Layouter(self.Preview):AtLeftIn(body):AtTopIn(body):AtBottomIn(body):End()
            self.Preview.Width:Set(function() return self.Preview.Height() end)
            Layouter(side):AnchorToRight(self.Preview, SideGap):AtRightIn(body):AtTopIn(body):AtBottomIn(body):End()
            Layouter(self.Name):AtLeftIn(side):AtRightIn(side):AtTopIn(side):End()
            Layouter(self.Strip):AtLeftIn(side):AtRightIn(side):AnchorToBottom(self.Name, 6):End()
        else
            Layouter(self.Preview):AtLeftIn(body):AtRightIn(body):AtTopIn(body):End()
            self.Preview.Height:Set(function() return self.Preview.Width() end)
            Layouter(side):AtLeftIn(body, Pad):AtRightIn(body, Pad):AtTopIn(body):AtBottomIn(body):End()
            Layouter(self.Strip):AtLeftIn(side):AtRightIn(side):AnchorToBottom(self.Preview, StripGap):End()
            Layouter(self.Name):AtLeftIn(side):AtRightIn(side):AnchorToBottom(self.Strip, NameGap):End()
        end
        self.Name:SetClipToWidth(true)
        for _, fact in self.Facts do
            Layouter(fact.Label):AtLeftIn(side):End()
            Layouter(fact.Value):AtRightIn(side):AnchorToRight(fact.Label, 8):AtVerticalCenterIn(fact.Label):End()
            fact.Value:SetClipToWidth(true)
            local label, value = fact.Label, fact.Value
            value.Left:Set(function()
                return math.max(label.Right() + LayoutHelpers.ScaleNumber(8), value.Right() - value.TextAdvance())
            end)
        end
        self:PlaceFacts({})
        if not self.Description then
            return
        end

        -- the text area keeps the size it was made with until `Initialize` binds it: it wraps its text on
        -- that, which reads the sides of a parent that has no place yet
        Layouter(self.Description):AtLeftIn(body, Pad):AtRightIn(body, ScrollGap + 2):AtBottomIn(body, 4):End()
        self.DescriptionScrollbar = UIUtil.CreateLobbyVertScrollbar(self.Description, 2)
        UIUtil.ForwardWheelToScroll(self.Description, self.Description)
    end,

    ---@param self UICustomLobbyMapDetails
    Initialize = function(self)
        local description = self.Description
        if not description then
            return
        end
        description.Height:Set(function() return description.Bottom() - description.Top() end)
        description.Width:Set(function() return description.Right() - description.Left() end)
        self:UpdateScrollbar()
    end,

    --- Puts the facts that have a value under the name and the description under them.
    ---@param self UICustomLobbyMapDetails
    ---@param values table<number, string>     # by the fact's place in `Facts`
    PlaceFacts = function(self, values)
        local shown = 0
        local above = self.Compact and self.Strip or self.Name
        for index, fact in ipairs(self.Facts) do
            local value = values[index]
            Layouter(fact.Label):AnchorToBottom(above, (self.Compact and 2 or 6) + shown * FactHeight):End()
            fact.Value:SetText(value or "")
            fact.Label:SetAlpha(value and 1.0 or 0.0)
            if value then
                shown = shown + 1
            end
        end
        if self.Description then
            Layouter(self.Description):AnchorToBottom(self.Name, 12 + shown * FactHeight):End()
        end
    end,

    --- Shows a map.
    ---@param self UICustomLobbyMapDetails
    ---@param scenario UILobbyScenarioInfo | nil
    SetScenario = function(self, scenario)
        self.Problem = false
        self.Tools:Arrange(scenario and { Info = scenario } or false)
        if not scenario then
            self.Preview.Surface:Clear()
            self.Strip:Hide()
            self.Strip:SetScenario(false, 0)
            self.Name:SetText("")
            self.Url = false
            self:PlaceFacts({})
            self:Describe("")
            return
        end
        for _, part in { 'map', 'script', 'save' } do
            if not DiskGetFileInfo(scenario[part]) then
                self.Problem = "The map can't be played, its " .. part .. " file is missing"
            end
        end

        local markers = CustomLobbyMapCatalog.LoadMarkers(scenario)
        self.Preview.Surface:SetScenario(scenario, markers)
        self.Strip:Show()
        self.Strip:SetScenario(scenario, CustomLobbyMapFilter.ArmyCount(scenario), markers)
        self.Name:SetText(LOC(scenario.name) or "?")
        self.Name:SetColor(Style.Color.TextBright)
        self.Url = scenario.url and CustomLobbyLinks.IsAllowed(scenario.url) and scenario.url or false
        local values = {}
        for index, fact in ipairs(Facts) do
            -- the compact card has a line for one of them
            values[index] = not (self.Compact and index > 1) and fact.Of(scenario) or nil
        end
        self:PlaceFacts(values)
        self:Describe(scenario.description and LOC(scenario.description) or "")
    end,

    --- Shows the description under the facts, or keeps it for the name's tooltip.
    ---@param self UICustomLobbyMapDetails
    ---@param text string
    Describe = function(self, text)
        if self.Description then
            self.Description:SetText(text)
            self:UpdateScrollbar()
        else
            self.About = string.len(text) > TipLength and string.sub(text, 1, TipLength) .. "..." or text
        end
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
---@param compact? boolean
---@return UICustomLobbyMapDetails
Create = function(parent, compact)
    return CustomLobbyMapDetails(parent, compact)
end
