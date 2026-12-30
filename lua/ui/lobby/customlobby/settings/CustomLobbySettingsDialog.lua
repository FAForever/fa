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

-- The lobby settings dialog (Story 152), opened from the title bar's gear: the player's own look of
-- the lobby. Every control writes through CustomLobbySettings.Set, so the change shows at once
-- (the views read the settings' LazyVars) and is saved. Local only — nothing here is synced.
-- The background image is CustomLobbyBackgrounds' own choice, made here too.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Slider = import("/lua/maui/slider.lua").Slider

local CustomLobbyBackgrounds = import("/lua/ui/lobby/customlobby/customlobbybackgrounds.lua")
local Settings = import("/lua/ui/lobby/customlobby/customlobbysettings.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local CustomLobbyTheme = import("/lua/ui/lobby/customlobby/customlobbytheme.lua")
local CustomLobbyView = import("/lua/ui/lobby/customlobby/customlobbyview.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

local DialogWidth = 420
local DialogHeight = 402
local SliderWidth = 200      -- the skinned slider's width
local SliderHeight = 42      -- its label and the slider below
local Inset = Style.Space.Xxl
local RowGap = Style.Space.Lg

--- A labelled slider row: "<label>: <value>" above a skinned slider. Writes the setting on change.
---@param parent Control
---@param label string
---@param name string        # the CustomLobbySettings setting
---@param min number
---@param max number
---@param unit? string       # after the value
---@return Group
local function SliderRow(parent, label, name, min, max, unit)
    label = LOC(label)
    unit = unit or ""
    local row = Group(parent)
    LayoutHelpers.SetDimensions(row, SliderWidth, SliderHeight)
    local current = Settings.Get(name)()
    row.Label = UIUtil.CreateText(row, label .. ": " .. current .. unit, Style.Size.Label, Style.Font.Body)
    row.Label:SetColor(Style.Color.TextBody)
    row.Slider = Slider(row, false, min, max,
        UIUtil.SkinnableFile('/slider02/slider_btn_up.dds'),
        UIUtil.SkinnableFile('/slider02/slider_btn_over.dds'),
        UIUtil.SkinnableFile('/slider02/slider_btn_down.dds'),
        UIUtil.SkinnableFile('/slider02/slider-back_bmp.dds'))
    row.Slider:SetValue(current)
    row.Slider.OnValueChanged = function(_, value)
        local whole = math.floor(value)
        row.Label:SetText(label .. ": " .. whole .. unit)
        if whole ~= Settings.Get(name)() then
            Settings.Set(name, whole)
        end
    end
    Layouter(row.Label):AtLeftTopIn(row):End()
    Layouter(row.Slider):AtLeftIn(row):AnchorToBottom(row.Label, Style.Space.Sm):End()
    return row
end

--- A labelled checkbox writing a boolean setting.
---@param parent Control
---@param label string
---@param name string
---@param tooltip string
---@return Checkbox
local function CheckRow(parent, label, name, tooltip)
    local box = Controls.CreateCheckbox(parent, label, false, 12)
    box:SetCheck(Settings.Get(name)() and true or false, true)
    box.OnCheck = function(_, checked)
        Settings.Set(name, checked)
    end
    Tooltip.AddCheckboxTooltip(box, { text = label, body = tooltip })
    return box
end

--- The background picker: every image in the backgrounds folder after a leading "None". The choice goes
--- through CustomLobbyBackgrounds.Select, and the lobby's background follows on its own.
---@param parent Control
---@return Combo
local function BackgroundCombo(parent)
    local labels = { "None" }
    local paths = { false }
    local selected = CustomLobbyBackgrounds.GetSelected()
    local selectedIndex = 1
    for _, background in CustomLobbyBackgrounds.Discover() do
        table.insert(labels, background.Name)
        table.insert(paths, background.Path)
        if background.Path == selected then
            selectedIndex = table.getn(paths)
        end
    end
    local combo = Controls.CreateCombo(parent, 8)
    combo:AddItems(labels, selectedIndex)
    combo.OnClick = function(_, index)
        CustomLobbyBackgrounds.Select(paths[index] or false)
    end
    Tooltip.AddControlTooltipManual(combo, "Background", "The image behind the lobby. Only you see it.")
    return combo
end

--- The looks the lobby can have, and their names.
local Looks = {
    { Key = 'client', Name = "<LOC customlobby_0085>FAForever client" },
    { Key = 'vanilla', Name = "<LOC customlobby_0086>Vanilla" },
}

--- The views the lobby can have, and their names.
local Views = {
    { Key = 'dynamic', Name = "<LOC customlobby_0100>Dynamic" },
    { Key = 'compact', Name = "<LOC customlobby_0101>Compact" },
}

--- The scales of the game's own "UI Scale" option, and the one in use if it is another.
---@return { Key: number, Name: UnlocalizedString }[]
local function Scales()
    local current = CustomLobbyView.GetOptionFactor()
    local choices, listed = {}, false
    for _, state in import("/lua/options/optionslogic.lua").FindOptionItem('ui_scale').custom.states do
        table.insert(choices, { Key = state.key, Name = state.text })
        listed = listed or state.key == current
    end
    if not listed then
        table.insert(choices, 1, { Key = current, Name = math.floor(current * 100 + 0.5) .. "%" })
    end
    return choices
end

--- A choice the lobby is built anew for, and this dialog with it.
---@generic T: string | number
---@param parent Control
---@param choices { Key: T, Name: UnlocalizedString }[]
---@param current T
---@param choose fun(key: T)
---@param title UnlocalizedString
---@param help UnlocalizedString
---@return Combo
local function RebuildCombo(parent, choices, current, choose, title, help)
    local names, selected = {}, 1
    for index, choice in choices do
        names[index] = LOC(choice.Name)
        if choice.Key == current then
            selected = index
        end
    end
    local combo = Controls.CreateCombo(parent, table.getn(choices))
    combo:AddItems(names, selected)
    combo.OnClick = function(_, index)
        local key = choices[index].Key
        if key ~= current then
            -- not from within the combo, which goes with the dialog
            ForkThread(function()
                Close()
                choose(key)
                import("/lua/ui/lobby/customlobby/customlobbyinterface.lua").Rebuild()
                Open(GetFrame(0))
            end)
        end
    end
    Tooltip.AddControlTooltipManual(combo, title, help)
    return combo
end

---@class UICustomLobbySettingsDialog : Group
local SettingsContent = ClassUI(Group) {

    ---@param self UICustomLobbySettingsDialog
    ---@param parent Control
    ---@param onClose fun()
    __init = function(self, parent, onClose)
        Group.__init(self, parent, "CustomLobbySettingsDialog")
        LayoutHelpers.SetDimensions(self, DialogWidth, DialogHeight)

        self.Title = UIUtil.CreateText(self, "<LOC lobui_0611>Lobby Settings", Style.Size.Title, Style.Font.Title)
        self.Title:SetColor(Style.Color.TextBright)

        self.LookLabel = UIUtil.CreateText(self, "<LOC customlobby_0083>Theme", Style.Size.Label, Style.Font.Body)
        self.LookLabel:SetColor(Style.Color.TextBody)
        self.Look = RebuildCombo(self, Looks, CustomLobbyTheme.GetLook(), CustomLobbyTheme.SetLook, "<LOC customlobby_0083>Theme",
            "<LOC customlobby_0084>The lobby looks like the FAForever client, or like the lobby of the game itself.")

        self.ViewLabel = UIUtil.CreateText(self, "<LOC customlobby_0098>View", Style.Size.Label, Style.Font.Body)
        self.ViewLabel:SetColor(Style.Color.TextBody)
        self.View = RebuildCombo(self, Views, Settings.Get('View')(), function(key) Settings.Set('View', key) end, "<LOC customlobby_0098>View",
            "<LOC customlobby_0099>Dynamic uses the room of a large window: the lobby grows with it, and on very large ones the text too. Compact stays as small as on the smallest resolution.")

        self.ScaleLabel = UIUtil.CreateText(self, "<LOC OPTIONS_0283>UI Scale", Style.Size.Label, Style.Font.Body)
        self.ScaleLabel:SetColor(Style.Color.TextBody)
        self.Scale = RebuildCombo(self, Scales(), CustomLobbyView.GetOptionFactor(), CustomLobbyView.SetOptionFactor, "<LOC OPTIONS_0283>UI Scale",
            "<LOC customlobby_0135>The scale of the game's options, also for the match. The lobby grows only as far as it fits into the window. The menus follow when the game starts again.")

        self.BackgroundLabel = UIUtil.CreateText(self, "Background", Style.Size.Label, Style.Font.Body)
        self.BackgroundLabel:SetColor(Style.Color.TextBody)
        self.Background = BackgroundCombo(self)

        self.FontSize = SliderRow(self, "Chat font size", 'ChatFontSize', Settings.MinChatFontSize, Settings.MaxChatFontSize)
        self.Snowflakes = SliderRow(self, "Snowflakes", 'Snowflakes', 0, Settings.MaxSnowflakes)
        self.Transparency = SliderRow(self, "<LOC customlobby_0081>Transparency", 'Transparency', 0, 100, "%")
        Tooltip.AddControlTooltipManual(self.Transparency.Label, "<LOC customlobby_0081>Transparency",
            "<LOC customlobby_0082>How much of the background shows through the lobby window.")

        self.PlayerColor = CheckRow(self, "Player color in chat", 'ChatPlayerColor',
            "Show a seated player's chat lines in their army color.")
        self.Stretch = CheckRow(self, "<LOC lobui_0400>Stretch Background", 'BackgroundStretch',
            "Stretch the background image to the window instead of covering it at its own proportions.")
        self.Windowed = CheckRow(self, "Windowed lobby", 'WindowedLobby',
            "Show the lobby in a window; the game goes back to your display setting at launch.")
        if Settings.AlreadyWindowed() then
            -- the game runs windowed anyway (or has no display setting to return to)
            self.Windowed:Disable()
        end

        self.CloseButton = Controls.CreateDialogButton(self, "<LOC _Close>Close",
            function(modifiers) onClose() end)
    end,

    ---@param self UICustomLobbySettingsDialog
    __post_init = function(self)
        Layouter(self.Title):AtLeftTopIn(self, Inset, Inset):End()
        Layouter(self.Look):AtRightIn(self, Inset):AnchorToBottom(self.Title, Style.Space.Xl):Width(260):End()
        Layouter(self.LookLabel):AtLeftIn(self, Inset):AtVerticalCenterIn(self.Look):End()
        Layouter(self.View):AtRightIn(self, Inset):AnchorToBottom(self.Look, Style.Space.Xl):Width(260):End()
        Layouter(self.ViewLabel):AtLeftIn(self, Inset):AtVerticalCenterIn(self.View):End()
        Layouter(self.Scale):AtRightIn(self, Inset):AnchorToBottom(self.View, Style.Space.Xl):Width(260):End()
        Layouter(self.ScaleLabel):AtLeftIn(self, Inset):AtVerticalCenterIn(self.Scale):End()
        Layouter(self.Background):AtRightIn(self, Inset):AnchorToBottom(self.Scale, Style.Space.Xl):Width(260):End()
        Layouter(self.BackgroundLabel):AtLeftIn(self, Inset):AtVerticalCenterIn(self.Background):End()
        Layouter(self.FontSize):AtLeftIn(self, Inset):AnchorToBottom(self.Background, Style.Space.Xl):End()
        Layouter(self.Snowflakes):AtLeftIn(self, Inset):AnchorToBottom(self.FontSize, RowGap):End()
        Layouter(self.Transparency):AtLeftIn(self, Inset):AnchorToBottom(self.Snowflakes, RowGap):End()
        Layouter(self.PlayerColor):AtRightIn(self, Inset):AnchorToBottom(self.Background, Style.Space.Xl):End()
        Layouter(self.Stretch):AtRightIn(self, Inset):AnchorToBottom(self.PlayerColor, RowGap):End()
        Layouter(self.Windowed):AtRightIn(self, Inset):AnchorToBottom(self.Stretch, RowGap):End()
        Layouter(self.CloseButton):AtHorizontalCenterIn(self):AtBottomIn(self, Style.Space.Lg):End()
    end,
}

local Handle = CustomLobbyDialog.CreateHandle()

--- Opens the lobby settings dialog over `parent`.
---@param parent? Control
function Open(parent)
    -- the controls stored each change in the prefs; write them to disk once, on closing
    Handle:Open(parent, SettingsContent, SavePreferences)
end

--- Closes the dialog if open.
function Close()
    Handle:Close()
end
