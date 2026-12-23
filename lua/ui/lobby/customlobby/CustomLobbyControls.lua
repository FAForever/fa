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

-- The lobby's small shared controls, so every tool strip, tab gear and in-row button looks and reacts
-- the same: a square icon button (`ToolButton`), a small text button (`TextButton`), a dialog's button
-- (`DialogButton`) and search box (`SearchBox`), the flat button that fills a cell of a panel (`Cell`), a panel's title bar (`TitleBar`) and the strip
-- of a drop-down (`Field`).
-- Colours, sizes and fonts come from CustomLobbyStyle.
--
-- They hold no lobby state: the owner sets the callbacks (`OnPress` / `OnToggle`) and drives
-- `SetActive` / `SetEnabled` from whatever model it observes.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Edit = import("/lua/maui/edit.lua").Edit
local AddUnicodeCharToEditText = import("/lua/utf.lua").AddUnicodeCharToEditText
local EscapeHandler = import("/lua/ui/dialogs/eschandler.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

--- The icon alpha of a disabled button, and of a toggle that is off.
local DisabledAlpha = 0.3
local OffAlpha = 0.45

-------------------------------------------------------------------------------
--#region Icon button

---@class UICustomLobbyToolButtonOptions
---@field Texture FileName           # the icon (skin-relative)
---@field ActiveTexture? FileName    # the icon while active; the plain icon otherwise
---@field IconSize? number           # unscaled icon size (default 18)
---@field IconWidth? number          # for art that isn't square (default IconSize)
---@field Toggle? boolean            # a click flips Active itself and calls OnToggle
---@field Title string               # tooltip title
---@field Body string                # tooltip text

--- A square icon button: idle / hover / active background, dimmed icon while disabled or toggled off.
--- The owner sizes it.
---@class UICustomLobbyToolButton : Group
---@field Bg Bitmap
---@field Icon Bitmap
---@field Options UICustomLobbyToolButtonOptions
---@field Active boolean
---@field Enabled boolean
---@field Hovered boolean
---@field OnPress? fun()
---@field OnToggle? fun(active: boolean)
local ToolButton = Class(Group) {

    ---@param self UICustomLobbyToolButton
    ---@param parent Control
    ---@param options UICustomLobbyToolButtonOptions
    __init = function(self, parent, options)
        Group.__init(self, parent, "CustomLobbyToolButton")
        self.Options = options
        self.Active = false
        self.Enabled = true
        self.Hovered = false

        self.Bg = Bitmap(self)
        self.Icon = UIUtil.CreateBitmap(self, options.Texture)
        self.Icon:DisableHitTest()

        self.Bg.HandleEvent = function(control, event)
            if event.Type == 'ButtonPress' then
                self:Press()
                return true
            elseif event.Type == 'MouseEnter' then
                self.Hovered = true
                self:ApplyVisual()
                return true
            elseif event.Type == 'MouseExit' then
                self.Hovered = false
                self:ApplyVisual()
                return true
            end
            return false
        end
        Tooltip.AddControlTooltipManual(self.Bg, options.Title, options.Body)
    end,

    ---@param self UICustomLobbyToolButton
    __post_init = function(self)
        local size = self.Options.IconSize or 18
        Layouter(self.Bg):Fill(self):End()
        Layouter(self.Icon):AtCenterIn(self):Width(self.Options.IconWidth or size):Height(size):End()
        self:ApplyVisual()
    end,

    ---@param self UICustomLobbyToolButton
    Press = function(self)
        if not self.Enabled then
            return
        end
        if self.Options.Toggle then
            self:SetActive(not self.Active)
            if self.OnToggle then
                self.OnToggle(self.Active)
            end
        elseif self.OnPress then
            self.OnPress()
        end
    end,

    --- Repaints the background and the icon for the current state.
    ---@param self UICustomLobbyToolButton
    ApplyVisual = function(self)
        local color = Style.Color.Button
        if self.Enabled and self.Active then
            color = Style.Color.Selected
        elseif self.Enabled and self.Hovered then
            color = Style.Color.ButtonHover
        end
        self.Bg:SetSolidColor(color)

        local alpha = 1.0
        if not self.Enabled then
            alpha = DisabledAlpha
        elseif self.Options.Toggle and not self.Active then
            alpha = OffAlpha
        end
        self.Icon:SetAlpha(alpha)
        if self.Options.ActiveTexture then
            self.Icon:SetTexture(UIUtil.UIFile(self.Active and self.Options.ActiveTexture or self.Options.Texture))
        end
    end,

    --- Lights the button (a toggle that is on). Does not call `OnToggle`.
    ---@param self UICustomLobbyToolButton
    ---@param active boolean
    SetActive = function(self, active)
        self.Active = active and true or false
        self:ApplyVisual()
    end,

    --- A disabled button ignores presses and is dimmed.
    ---@param self UICustomLobbyToolButton
    ---@param enabled boolean
    SetEnabled = function(self, enabled)
        self.Enabled = enabled and true or false
        self:ApplyVisual()
    end,

    --- Swaps the icon, for a button that shows the current mode.
    ---@param self UICustomLobbyToolButton
    ---@param texture FileName
    SetIcon = function(self, texture)
        self.Icon:SetTexture(UIUtil.UIFile(texture))
    end,
}

---@param parent Control
---@param options UICustomLobbyToolButtonOptions
---@return UICustomLobbyToolButton
function CreateToolButton(parent, options)
    return ToolButton(parent, options)
end

--#endregion

-------------------------------------------------------------------------------
--#region Text button

--- A small labelled button for use inside rows. The owner sizes it and sets `OnPress`.
---@class UICustomLobbyTextButton : Group
---@field Bg Bitmap
---@field Label Text
---@field OnPress? fun()
local TextButton = Class(Group) {

    ---@param self UICustomLobbyTextButton
    ---@param parent Control
    ---@param label string
    __init = function(self, parent, label)
        Group.__init(self, parent, "CustomLobbyTextButton")
        self.Bg = Bitmap(self)
        self.Bg:SetSolidColor(Style.Color.Button)
        self.Label = UIUtil.CreateText(self, label, Style.Size.Small, Style.Font.Body)
        self.Label:SetColor(Style.Color.TextBright)
        self.Label:DisableHitTest()
        self.Bg.HandleEvent = function(control, event)
            if event.Type == 'ButtonPress' then
                if self.OnPress then
                    self.OnPress()
                end
                return true
            elseif event.Type == 'MouseEnter' then
                control:SetSolidColor(Style.Color.ButtonHover)
                return true
            elseif event.Type == 'MouseExit' then
                control:SetSolidColor(Style.Color.Button)
                return true
            end
            return false
        end
    end,

    ---@param self UICustomLobbyTextButton
    __post_init = function(self)
        Layouter(self.Bg):Fill(self):End()
        Layouter(self.Label):AtCenterIn(self):End()
    end,

    ---@param self UICustomLobbyTextButton
    ---@param label string
    SetLabel = function(self, label)
        self.Label:SetText(label)
    end,
}

---@param parent Control
---@param label string
---@param onPress? fun()
---@return UICustomLobbyTextButton
function CreateTextButton(parent, label, onPress)
    local button = TextButton(parent, label)
    button.OnPress = onPress
    return button
end

--#endregion

-------------------------------------------------------------------------------
--#region Dialog parts

--- A dialog's (or the action bar's) skinned button.
---@param parent Control
---@param label UnlocalizedString
---@param onClick fun(modifiers: KeyModifiers | nil)
---@param body? string        # tooltip text; the label is its title
---@return Button
function CreateDialogButton(parent, label, onClick, body)
    local button = UIUtil.CreateButtonWithDropshadow(parent, '/BUTTON/medium/', label)
    button.OnClick = function(_, modifiers)
        onClick(modifiers)
    end
    if body then
        Tooltip.AddControlTooltipManual(button, LOC(label), body)
    end
    return button
end

--- A search field: `onChange` runs on every edit, `onEnter` on Enter. Esc empties it, and closes the
--- dialog when it is empty already. The owner places it.
---@param parent Control
---@param text string
---@param body string         # tooltip text
---@param onChange fun()
---@param onEnter? fun()
---@return Edit
function CreateSearchBox(parent, text, body, onChange, onEnter)
    local box = Edit(parent)
    Layouter(box):Left(0):Top(0):Width(96):Height(22):End()
    box:SetFont(Style.Font.Body, Style.Size.Label)
    box:SetForegroundColor(Style.Color.TextBright)
    box:ShowBackground(true)
    box:SetBackgroundColor(Style.Color.SurfaceRaised)
    box:SetText(text)
    box.OnTextChanged = function()
        onChange()
    end
    box.OnEnterPressed = function()
        if onEnter then
            onEnter()
        end
        return true
    end
    box.OnNonTextKeyPressed = function(control, keyCode, event)
        AddUnicodeCharToEditText(control, keyCode)
        if keyCode == UIUtil.VK_UP or keyCode == UIUtil.VK_DOWN then
            CustomLobbyDialog.ForwardKey(keyCode, event)
        end
    end
    box.OnEscPressed = function(control, current)
        if current ~= "" then
            control:SetText("")
        else
            EscapeHandler.HandleEsc(false)
        end
        return true
    end
    box.OnLoseKeyboardFocus = function()
        CustomLobbyDialog.RestoreFocus()
    end
    Tooltip.AddControlTooltipManual(box, "Search", body)
    return box
end

--#endregion

-------------------------------------------------------------------------------
--#region Cells and title bars

--- The height of a panel's title bar and of a row of cells in it (unscaled).
TitleHeight = 22
CellHeight = 26

--- The line between two cells (unscaled).
CellGap = 1

---@class UICustomLobbyCellOptions
---@field Label? UnlocalizedString
---@field Icon? FileName                                 # instead of a label
---@field IconSize? number                               # unscaled (default 18)
---@field Toggle? boolean                                # a click flips Active before OnClick runs
---@field Title UnlocalizedString                        # tooltip title
---@field Body UnlocalizedString                         # tooltip text
---@field OnClick fun(modifiers: KeyModifiers, active: boolean)

--- A button that is part of its panel: a flat field that fills a cell of the panel's grid (`LayoutCells`).
--- An active one is lit, with a line along its bottom. The metal buttons are for the frame of the lobby
--- and for closing a dialog, nothing else.
---@class UICustomLobbyCell : Group
---@field Bg Bitmap
---@field Lamp Bitmap
---@field Label Text
---@field Icon Bitmap | false
---@field Options UICustomLobbyCellOptions
---@field Active boolean
---@field Enabled boolean
---@field Hovered boolean
local Cell = Class(Group) {

    ---@param self UICustomLobbyCell
    ---@param parent Control
    ---@param options UICustomLobbyCellOptions
    __init = function(self, parent, options)
        Group.__init(self, parent, "CustomLobbyCell")
        self.Options = options
        self.Active = false
        self.Enabled = true
        self.Hovered = false

        self.Bg = Bitmap(self)
        self.Lamp = Bitmap(self)
        self.Lamp:SetSolidColor(Style.Color.Gold)
        self.Lamp:DisableHitTest()
        self.Icon = options.Icon and UIUtil.CreateBitmap(self, options.Icon) or false
        if self.Icon then
            self.Icon:DisableHitTest()
        end
        self.Label = UIUtil.CreateText(self, options.Label or "", Style.Size.Small, Style.Font.Body)
        self.Label:DisableHitTest()

        self.Bg.HandleEvent = function(_, event)
            if event.Type == 'ButtonPress' or event.Type == 'ButtonDClick' then
                self:Press(event.Modifiers)
                return true
            elseif event.Type == 'MouseEnter' or event.Type == 'MouseExit' then
                self.Hovered = event.Type == 'MouseEnter'
                self:ApplyVisual()
            end
            return false
        end
        Tooltip.AddControlTooltipManual(self.Bg, options.Title, options.Body)
    end,

    ---@param self UICustomLobbyCell
    __post_init = function(self)
        Layouter(self.Bg):Fill(self):End()
        Layouter(self.Lamp):AtLeftIn(self):AtRightIn(self):AtBottomIn(self):Height(2):Over(self, 2):End()
        if self.Icon then
            local size = self.Options.IconSize or 18
            Layouter(self.Icon):AtCenterIn(self):Width(size):Height(size):Over(self, 3):End()
        end
        Layouter(self.Label):AtCenterIn(self):Over(self, 3):End()
        self:ApplyVisual()
    end,

    ---@param self UICustomLobbyCell
    ---@param modifiers KeyModifiers
    Press = function(self, modifiers)
        if not self.Enabled then
            return
        end
        PlaySound(Sound({ Cue = "UI_Menu_MouseDown_Sml", Bank = "Interface" }))
        if self.Options.Toggle then
            self:SetActive(not self.Active)
        end
        self.Options.OnClick(modifiers, self.Active)
    end,

    --- Paints the field, the label and the icon for the current state.
    ---@param self UICustomLobbyCell
    ApplyVisual = function(self)
        local lit = self.Enabled and self.Active
        local fill = lit and Style.Color.ButtonHover or Style.Color.Button
        if self.Enabled and self.Hovered then
            fill = Style.Color.Selected
        end
        self.Bg:SetSolidColor(fill)
        self.Lamp:SetAlpha(lit and 1.0 or 0.0)
        self.Label:SetColor(self.Enabled and Style.Color.TextBright or Style.Color.TextFaint)
        if self.Icon then
            self.Icon:SetAlpha(not self.Enabled and DisabledAlpha
                or self.Options.Toggle and not self.Active and OffAlpha or 1.0)
        end
    end,

    ---@param self UICustomLobbyCell
    ---@param label UnlocalizedString
    SetLabel = function(self, label)
        self.Label:SetText(LOC(label))
    end,

    --- Lights the cell without calling `OnClick`.
    ---@param self UICustomLobbyCell
    ---@param active boolean
    SetActive = function(self, active)
        self.Active = active and true or false
        self:ApplyVisual()
    end,

    --- A disabled cell ignores presses and is dimmed.
    ---@param self UICustomLobbyCell
    ---@param enabled boolean
    SetEnabled = function(self, enabled)
        self.Enabled = enabled and true or false
        self:ApplyVisual()
    end,
}

---@param parent Control
---@param options UICustomLobbyCellOptions
---@return UICustomLobbyCell
function CreateCell(parent, options)
    return Cell(parent, options)
end

--- Lays `cells` (or any controls) out in rows of equal columns that fill the width of `area`.
---@param area Control
---@param cells Control[]
---@param columns number
---@param top number           # unscaled, from the area's top
---@param height? number       # unscaled height of a row (default CellHeight)
function LayoutCells(area, cells, columns, top, height)
    height = height or CellHeight
    for index, cell in ipairs(cells) do
        local column = math.mod(index - 1, columns)
        local row = math.floor((index - 1) / columns)
        -- the columns start on whole pixels, and each ends a gap before the next one starts
        local function edge(k)
            return area.Left() + math.floor(k * (area.Width() + LayoutHelpers.ScaleNumber(CellGap)) / columns)
        end
        Layouter(cell):AtTopIn(area, top + row * (height + CellGap)):Height(height):End()
        cell.Left:Set(function() return edge(column) end)
        cell.Width:Set(function() return edge(column + 1) - LayoutHelpers.ScaleNumber(CellGap) - edge(column) end)
    end
end

---@class UICustomLobbyTitleBar : Group
---@field Bg Bitmap
---@field Label Text

--- The bar with a panel's title. It looks like the active tab of a tabbed panel. The owner places it.
---@param parent Control
---@param text UnlocalizedString
---@return UICustomLobbyTitleBar
function CreateTitleBar(parent, text)
    local bar = Group(parent, "CustomLobbyTitleBar") --[[@as UICustomLobbyTitleBar]]
    bar:DisableHitTest()
    bar.Bg = Bitmap(bar)
    bar.Bg:SetSolidColor(Style.Color.Selected)
    bar.Bg:DisableHitTest()
    Layouter(bar.Bg):Fill(bar):End()
    bar.Label = UIUtil.CreateText(bar, text, Style.Size.Small, Style.Font.Label)
    bar.Label:SetColor(Style.Color.TextBright)
    bar.Label:DisableHitTest()
    Layouter(bar.Label):AtCenterIn(bar):Over(bar, 2):End()
    return bar
end

--#endregion

-------------------------------------------------------------------------------
--#region Field

---@alias UICustomLobbyFieldState 'up' | 'over' | 'dis'

--- The dark strip of a drop-down behind a value: with an arrow while the value can be changed ('up',
--- 'over'), without it otherwise ('dis'). Only the look; the owner handles the clicks.
---@class UICustomLobbyField : Group
---@field Parts table<string, Bitmap>
---@field State UICustomLobbyFieldState | false
local Field = Class(Group) {

    ---@param self UICustomLobbyField
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyField")
        self.Parts = { l = Bitmap(self), m = Bitmap(self), r = Bitmap(self) }
        self.State = false
        self:SetState('dis')
        self:DisableHitTest(true)
    end,

    ---@param self UICustomLobbyField
    __post_init = function(self)
        Layouter(self.Parts.l):AtLeftIn(self):AtTopIn(self):AtBottomIn(self):Width(20):End()
        Layouter(self.Parts.r):AtRightIn(self):AtTopIn(self):AtBottomIn(self):Width(24):End()
        Layouter(self.Parts.m)
            :AnchorToRight(self.Parts.l):AnchorToLeft(self.Parts.r):AtTopIn(self):AtBottomIn(self)
            :End()
    end,

    --- Shows or hides the strip through its opacity: `Show()` of the row would bring back a hidden one.
    ---@param self UICustomLobbyField
    ---@param shown boolean
    SetShown = function(self, shown)
        for _, part in self.Parts do
            part:SetAlpha(shown and 1.0 or 0.0)
        end
    end,

    ---@param self UICustomLobbyField
    ---@param state UICustomLobbyFieldState
    SetState = function(self, state)
        if self.State == state then
            return
        end
        self.State = state
        for side, part in self.Parts do
            part:SetTexture(UIUtil.UIFile('/widgets/drop-down/drop_btn_' .. state .. '_' .. side .. '.dds'))
        end
    end,
}

---@param parent Control
---@return UICustomLobbyField
function CreateField(parent)
    return Field(parent)
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

function __moduleinfo.OnDirty()
    ForkThread(
        function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end
    )
end

--#endregion
