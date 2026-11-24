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

-- The lobby settings dialog (Story 152), opened from the Chat tab's gear: the player's own look of
-- the lobby. Every control writes through CustomLobbySettings.Set, so the change shows at once
-- (the views read the settings' LazyVars) and is saved. Local only — nothing here is synced.
-- The background image itself is chosen in the title bar's picker.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Slider = import("/lua/maui/slider.lua").Slider
local Popup = import("/lua/ui/controls/popups/popup.lua").Popup

local Settings = import("/lua/ui/lobby/customlobby/customlobbysettings.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

local DialogWidth = 420
local DialogHeight = 300
local Inset = Style.Space.Xxl
local RowGap = Style.Space.Lg

--- A labelled slider row: "<label>: <value>" above a skinned slider. Writes the setting on change.
---@param parent Control
---@param label string
---@param name string        # the CustomLobbySettings setting
---@param min number
---@param max number
---@return Group
local function SliderRow(parent, label, name, min, max)
    local row = Group(parent)
    local current = Settings.Get(name)()
    row.Label = UIUtil.CreateText(row, label .. ": " .. current, Style.Size.Label, Style.Font.Body)
    row.Label:SetColor(Style.Color.TextBody)
    row.Slider = Slider(row, false, min, max,
        UIUtil.SkinnableFile('/slider02/slider_btn_up.dds'),
        UIUtil.SkinnableFile('/slider02/slider_btn_over.dds'),
        UIUtil.SkinnableFile('/slider02/slider_btn_down.dds'),
        UIUtil.SkinnableFile('/slider02/slider-back_bmp.dds'))
    row.Slider:SetValue(current)
    row.Slider.OnValueChanged = function(_, value)
        local whole = math.floor(value)
        row.Label:SetText(label .. ": " .. whole)
        if whole ~= Settings.Get(name)() then
            Settings.Set(name, whole)
        end
    end
    Layouter(row.Label):AtLeftTopIn(row):End()
    Layouter(row.Slider):AtLeftIn(row):AnchorToBottom(row.Label, Style.Space.Sm):End()
    row.Height:Set(function() return row.Slider.Bottom() - row.Label.Top() end)
    return row
end

--- A labelled checkbox writing a boolean setting.
---@param parent Control
---@param label string
---@param name string
---@param tooltip string
---@return Checkbox
local function CheckRow(parent, label, name, tooltip)
    local box = UIUtil.CreateCheckbox(parent, '/CHECKBOX/', label)
    box:SetCheck(Settings.Get(name)() and true or false, true)
    box.OnCheck = function(_, checked)
        Settings.Set(name, checked)
    end
    Tooltip.AddCheckboxTooltip(box, { text = label, body = tooltip })
    return box
end

---@class UICustomLobbySettingsDialog : Group
local SettingsContent = ClassUI(Group) {

    ---@param self UICustomLobbySettingsDialog
    ---@param parent Control
    ---@param onClose fun()
    __init = function(self, parent, onClose)
        Group.__init(self, parent, "CustomLobbySettingsDialog")
        LayoutHelpers.SetDimensions(self, DialogWidth, DialogHeight)

        self.Title = UIUtil.CreateText(self, "Lobby settings", Style.Size.Title, Style.Font.Title)
        self.Title:SetColor(Style.Color.TextBright)

        self.FontSize = SliderRow(self, "Chat font size", 'ChatFontSize', Settings.MinChatFontSize, Settings.MaxChatFontSize)
        self.Snowflakes = SliderRow(self, "Snowflakes", 'Snowflakes', 0, Settings.MaxSnowflakes)

        self.PlayerColor = CheckRow(self, "Player colour in chat", 'ChatPlayerColor',
            "Show a seated player's chat lines in their army colour.")
        self.Stretch = CheckRow(self, "Stretch background", 'BackgroundStretch',
            "Stretch the background image to the window instead of covering it at its own proportions.")
        self.Windowed = CheckRow(self, "Windowed lobby", 'WindowedLobby',
            "Show the lobby in a window; the game goes back to your display setting at launch.")
        if Settings.AlreadyWindowed() then
            -- the game runs windowed anyway (or has no display setting to return to)
            self.Windowed:Disable()
        end

        self.CloseButton = UIUtil.CreateButtonWithDropshadow(self, '/BUTTON/medium/', "Close")
        self.CloseButton.OnClick = function()
            onClose()
        end
    end,

    ---@param self UICustomLobbySettingsDialog
    __post_init = function(self)
        Layouter(self.Title):AtLeftTopIn(self, Inset, Inset):End()
        Layouter(self.FontSize):AtLeftIn(self, Inset):AnchorToBottom(self.Title, Style.Space.Xl):End()
        Layouter(self.Snowflakes):AtLeftIn(self, Inset):AnchorToBottom(self.FontSize, RowGap):End()
        Layouter(self.PlayerColor):AtRightIn(self, Inset):AnchorToBottom(self.Title, Style.Space.Xl):End()
        Layouter(self.Stretch):AtRightIn(self, Inset):AnchorToBottom(self.PlayerColor, RowGap):End()
        Layouter(self.Windowed):AtRightIn(self, Inset):AnchorToBottom(self.Stretch, RowGap):End()
        Layouter(self.CloseButton):AtHorizontalCenterIn(self):AtBottomIn(self, Style.Space.Lg):End()
    end,
}

--- The open dialog's popup, or false.
---@type Popup | false
local Instance = false

--- Opens the lobby settings dialog over `parent`.
---@param parent? Control
function Open(parent)
    parent = parent or GetFrame(0)
    if Instance then
        Instance:Close()
    end
    local popup
    local content = SettingsContent(parent, function()
        if popup then
            popup:Close()
        end
    end)
    popup = Popup(parent, content)
    local baseOnClosed = popup.OnClosed
    popup.OnClosed = function(self)
        baseOnClosed(self)
        Instance = false
        -- the controls stored each change in the prefs; write them to disk once, here
        SavePreferences()
    end
    Instance = popup
end

--- Closes the dialog if open.
function Close()
    if Instance then
        Instance:Close()
        Instance = false
    end
end
