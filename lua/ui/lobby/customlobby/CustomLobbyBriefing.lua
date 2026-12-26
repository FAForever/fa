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

-- The mission briefing of the current map (Story L158), as text: a campaign map's `_strings.lua` holds
-- who says what before the operation starts. The legacy lobby played the campaign's own briefing
-- screen, with its movie; here everyone reads the same lines, at their own pace, without leaving the
-- lobby. Opened from the preview's tool strip, which only offers it for a map that has a briefing.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local TextArea = import("/lua/ui/controls/textarea.lua").TextArea
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

local DialogWidth = 620
local DialogHeight = 480
local Inset = Style.Space.Xxl
local ScrollbarInset = 32

--- The briefing as one text: a paragraph per line, the speaker's name where it changes.
---@param lines UICustomLobbyBriefingLine[]
---@return string
local function Format(lines)
    local paragraphs = {}
    local speaker = ""
    for _, line in lines do
        if line.Speaker ~= "" and line.Speaker ~= speaker then
            table.insert(paragraphs, line.Speaker .. ": " .. line.Text)
        else
            table.insert(paragraphs, line.Text)
        end
        speaker = line.Speaker
    end
    return table.concat(paragraphs, "\n\n")
end

---@class UICustomLobbyBriefing : Group
---@field Lines UICustomLobbyBriefingLine[]
---@field Title Text
---@field Text TextArea
---@field CloseButton Button
local CustomLobbyBriefing = ClassUI(Group) {

    ---@param self UICustomLobbyBriefing
    ---@param parent Control
    ---@param scenario UICustomLobbyScenario
    ---@param close fun()
    __init = function(self, parent, scenario, close)
        Group.__init(self, parent, "CustomLobbyBriefing")
        self.Lines = scenario.Briefing

        self.Title = UIUtil.CreateText(self, scenario.Name, Style.Size.Hero, Style.Font.Title)
        self.Title:DisableHitTest()

        self.Text = TextArea(self, DialogWidth - 2 * Inset - ScrollbarInset, 100)
        self.Text:SetFont(Style.Font.Body, Style.Size.Label)
        self.Text:SetColors(Style.Color.TextBody, Style.Color.Transparent, Style.Color.TextBody, Style.Color.Transparent)

        self.CloseButton = Controls.CreateDialogButton(self, "<LOC _Close>Close", close)
    end,

    ---@param self UICustomLobbyBriefing
    __post_init = function(self)
        Layouter(self):Width(DialogWidth):Height(DialogHeight):End()
        Layouter(self.Title):AtHorizontalCenterIn(self):AtTopIn(self, Inset):End()
        Layouter(self.CloseButton):AtHorizontalCenterIn(self):AtBottomIn(self, Style.Space.Lg):End()
        Layouter(self.Text)
            :AtLeftIn(self, Inset)
            :AnchorToBottom(self.Title, Inset):AnchorToTop(self.CloseButton, Style.Space.Lg)
            :ResetHeight()
            :End()
    end,

    ---@param self UICustomLobbyBriefing
    Initialize = function(self)
        self.Text:SetText(Format(self.Lines))
        if self.Text:GetTextHeight() > self.Text.Height() then
            UIUtil.CreateVertScrollbarFor(self.Text)
        end
    end,

    --- Up / Down scroll the text.
    ---@param self UICustomLobbyBriefing
    ---@param keyCode number
    OnDialogKey = function(self, keyCode)
        if keyCode == UIUtil.VK_UP then
            self.Text:ScrollLines(nil, -1)
        elseif keyCode == UIUtil.VK_DOWN then
            self.Text:ScrollLines(nil, 1)
        end
    end,
}

local Handle = CustomLobbyDialog.CreateHandle()

--- Opens the current map's briefing over `parent`; does nothing when it has none.
---@param parent? Control
function Open(parent)
    local scenario = CustomLobbyScenarioDerivedModel.GetScenario()
    if scenario and scenario.Briefing then
        Handle:Open(parent, function(dialogParent, close)
            return CustomLobbyBriefing(dialogParent, scenario, close)
        end)
    end
end

--- Closes the dialog if open.
function Close()
    Handle:Close()
end
