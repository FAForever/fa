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

-- The **large map preview** (Story L159): a modal `Popup` that shows the lobby's current map at a
-- big size so a player can study it closely — the same bound `CustomLobbyMapPreview` the config
-- column uses, so it renders the live state (faction spawns, team badges, resource/wreck overlays)
-- and stays in sync while open; it even stays interactive (click a spot to take/swap, as in the
-- small preview). Opened from the config column's preview tool strip; dismissed with Esc or a click
-- outside (the Popup's own behaviour).
--
-- A transient singleton (like the other lobby dialogs): one instance, re-opening closes the prior.
-- The preview loads one map texture per open — bounded, so the texture-leak rule (see mapselect/
-- CLAUDE.md) isn't tripped.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local CustomLobbyMapPreview = import("/lua/ui/lobby/customlobby/customlobbymappreview.lua")
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

-- the dialog is a square preview + a title line; sized to a large square that fits the 1024x768 floor
local PreviewSize = 680
local TitleHeight = 28
local Pad = 10

---@class UICustomLobbyLargePreview : Group
---@field Preview UICustomLobbyMapPreview
---@field Title Text
local CustomLobbyLargePreview = ClassUI(Group) {

    ---@param self UICustomLobbyLargePreview
    ---@param parent Control
    ---@param slopes? boolean
    __init = function(self, parent, slopes)
        Group.__init(self, parent, "CustomLobbyLargePreview")

        self.Preview = CustomLobbyMapPreview.Create(self, { Bound = true })
        self.Preview.Surface:SetOverlayVisible('slopes', slopes or false)

        local scenario = CustomLobbyScenarioDerivedModel.GetScenario()
        self.Title = UIUtil.CreateText(self, (scenario and scenario.Name) or "Map preview", Style.Size.Title, Style.Font.Title)
        self.Title:DisableHitTest()
    end,

    ---@param self UICustomLobbyLargePreview
    __post_init = function(self)
        Layouter(self):Width(PreviewSize + 2 * Pad):Height(PreviewSize + TitleHeight + 3 * Pad):End()
        Layouter(self.Title):AtHorizontalCenterIn(self):AtTopIn(self, Pad):End()
        Layouter(self.Preview)
            :AtHorizontalCenterIn(self)
            :AnchorToBottom(self.Title, Pad)
            :Width(PreviewSize):Height(PreviewSize)
            :End()
    end,
}

local Handle = CustomLobbyDialog.CreateHandle()

--- Opens the large preview over `parent`; re-opening closes the prior. Dismissed with Esc / click-out.
---@param parent? Control
---@param slopes? boolean     # whether it shows where units can go, as the preview it was opened from
function Open(parent, slopes)
    Handle:Open(parent, function(owner) return CustomLobbyLargePreview(owner, slopes) end)
end

--- Closes the dialog if open.
function Close()
    Handle:Close()
end
