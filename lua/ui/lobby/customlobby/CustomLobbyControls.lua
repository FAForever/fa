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
-- (`DialogButton`) and search box (`SearchBox`), the client's button in any size (`PlateButton`) and the box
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
local Combo = import("/lua/ui/controls/combo.lua").Combo
local AddUnicodeCharToEditText = import("/lua/utf.lua").AddUnicodeCharToEditText
local EscapeHandler = import("/lua/ui/dialogs/eschandler.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local CustomLobbyBox = import("/lua/ui/lobby/customlobby/customlobbybox.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

--- The icon alpha of a disabled button, and of a toggle that is off.
local DisabledAlpha = 0.3
local OffAlpha = 0.45

--- The label and the icon of a large button, as on the client's "Enter tournament".
local LargeLabelSize, LargeSignSize = 15, 18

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
---@field Bg UICustomLobbyBox
---@field Hit Bitmap
---@field Label Text
---@field OnPress? fun()
local TextButton = Class(Group) {

    ---@param self UICustomLobbyTextButton
    ---@param parent Control
    ---@param label string
    __init = function(self, parent, label)
        Group.__init(self, parent, "CustomLobbyTextButton")
        self.Bg = CustomLobbyBox.Create(self, 'ghost_up')
        self.Hit = Bitmap(self)
        self.Hit:SetSolidColor(Style.Color.Transparent)
        self.Label = UIUtil.CreateText(self, label, Style.Size.Small, Style.Font.Body)
        self.Label:SetColor(Style.Color.TextBright)
        self.Label:DisableHitTest()
        self.Hit.HandleEvent = function(_, event)
            if event.Type == 'ButtonPress' then
                if self.OnPress then
                    self.OnPress()
                end
                return true
            elseif event.Type == 'MouseEnter' then
                self.Bg:SetLook('ghost_over')
                return true
            elseif event.Type == 'MouseExit' then
                self.Bg:SetLook('ghost_up')
                return true
            end
            return false
        end
    end,

    ---@param self UICustomLobbyTextButton
    __post_init = function(self)
        Layouter(self.Bg):Fill(self):End()
        Layouter(self.Hit):Fill(self):Over(self, 5):End()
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
    local button = UIUtil.CreateButtonStd(parent, '/BUTTON/medium/', label, Style.Size.Body)
    button.OnClick = function(_, modifiers)
        onClick(modifiers)
    end
    if body then
        Tooltip.AddControlTooltipManual(button, LOC(label), body)
    end
    return button
end

--- The cross in the upper right corner of a dialog. The owner places it.
---@param parent Control
---@param onClick fun()
---@return Group
function CreateCloseButton(parent, onClick)
    local button = Group(parent, "CustomLobbyCloseButton")
    LayoutHelpers.SetDimensions(button, 28, 28)
    local cross = UIUtil.CreateText(button, "×", 22, Style.Font.Body)
    cross:SetColor(Style.Color.TextMuted)
    cross:DisableHitTest()
    local hit = Bitmap(button)
    hit:SetSolidColor(Style.Color.Transparent)
    hit.HandleEvent = function(_, event)
        if event.Type == 'ButtonPress' then
            onClick()
            return true
        elseif event.Type == 'MouseEnter' or event.Type == 'MouseExit' then
            cross:SetColor(event.Type == 'MouseEnter' and Style.Color.TextBright or Style.Color.TextMuted)
        end
        return false
    end
    Layouter(cross):AtCenterIn(button):End()
    Layouter(hit):Fill(button):Over(button, 5):End()
    return button
end

--- A small button with a cross that removes what its row shows. It turns red under the cursor.
---@param parent Control
---@param title string        # of the tooltip
---@param body string
---@param onClick fun()
---@return Group
function CreateRemoveButton(parent, title, body, onClick)
    local button = Group(parent, "CustomLobbyRemoveButton")
    LayoutHelpers.SetDimensions(button, 16, 16)
    local ground = CustomLobbyBox.Create(button, 'ghost_up')
    local cross = CreateSign(button, 'close', Style.Color.TextMuted)
    local hit = Bitmap(button)
    hit:SetSolidColor(Style.Color.Transparent)

    local function light(on)
        ground:SetLook(on and 'pill_bad' or 'ghost_up')
        cross:SetTint(on and Style.Color.Negative or Style.Color.TextSecondary)
    end
    hit.HandleEvent = function(_, event)
        if event.Type == 'ButtonPress' then
            Tooltip.DestroyMouseoverDisplay()
            onClick()
            return true
        elseif event.Type == 'MouseEnter' then
            light(true)
            Tooltip.CreateMouseoverDisplay(button, { text = title, body = body }, nil, true)
        elseif event.Type == 'MouseExit' then
            light(false)
            Tooltip.DestroyMouseoverDisplay()
        end
        return false
    end
    Layouter(ground):Fill(button):End()
    Layouter(cross):AtCenterIn(button):Width(10):Height(10):Over(button, 2):End()
    Layouter(hit):Fill(button):Over(button, 5):End()
    return button
end

--- The small headline of a column or field, in capitals as the client has them.
---@param parent Control
---@param label UnlocalizedString
---@return Text
function CreateCaption(parent, label)
    local caption = UIUtil.CreateText(parent, Style.Capitals(LOC(label)), Style.Size.Small, Style.Font.Title)
    caption:SetColor(Style.Color.TextMuted)
    caption:DisableHitTest()
    return caption
end

--- One of the client's icons, in the colour of the text it stands with.
---@class UICustomLobbySign : Bitmap
---@field Tint LazyVar | false
local Sign = Class(Bitmap) {

    ---@param self UICustomLobbySign
    ---@param parent Control
    ---@param name string       # of a file in /textures/ui/common/client/icons
    __init = function(self, parent, name)
        Bitmap.__init(self, parent)
        self.Tint = false
        -- the outermost texels stay with a border of 0
        self:SetTexture(UIUtil.UIFile('/client/icons/' .. name .. '.dds'), 0)
        self:DisableHitTest()
        Layouter(self):Width(SignSize):Height(SignSize):End()
    end,

    --- Follows a colour of the style.
    ---@param self UICustomLobbySign
    ---@param color LazyVar<Color>
    SetTint = function(self, color)
        if self.Tint then
            self.Tint:Destroy()
        end
        self.Tint = LazyVarDerive(color, function(colorLazy) self:SetColorMask(colorLazy()) end)
    end,

    ---@param self UICustomLobbySign
    OnDestroy = function(self)
        -- lets go of the colours, which outlive it
        Bitmap.OnDestroy(self)
        if self.Tint then
            self.Tint:Destroy()
            self.Tint = false
        end
    end,
}

--- The unscaled size of a sign, and the gap to its text.
SignSize, SignGap = 14, 7

---@param parent Control
---@param name string
---@param color LazyVar<Color>
---@return UICustomLobbySign
function CreateSign(parent, name, color)
    local sign = Sign(parent, name)
    sign:SetTint(color)
    return sign
end

--- The height of a search box, and what its field adds over and under it.
SearchHeight, SearchMargin = 18, 3

--- The room left of a search box's text, for its sign. The owner keeps it free.
SearchInset = 28

--- The checkbox of the game with a plain label, without the shadow it has elsewhere.
---@param parent Control
---@param label UnlocalizedString
---@param labelRight boolean
---@param size? number
---@return Checkbox
function CreateCheckbox(parent, label, labelRight, size)
    local box = UIUtil.CreateCheckbox(parent, '/CHECKBOX/', label, labelRight, size or Style.Size.Small)
    if box.label then
        local label = box.label
        label:SetDropShadow(false)
        -- it centres its text by itself, which may be on half a pixel and blurs it then
        label:SetCenteredVertically(false)
        label.Height:Set(function() return math.floor(label.FontAscent() + label.FontDescent()) end)
        label.Top:Set(function() return math.floor(box.Top() + (box.Height() - label.Height()) / 2) end)
        -- its own size is scaled twice
        box.Width:Set(function() return box.checkBmp.Width() + label.Width() end)
        box.Height:Set(function() return box.checkBmp.Height() end)
    end
    return box
end

--- A search field: `onChange` runs on every edit, `onEnter` on Enter. Esc empties it, and closes the
--- dialog when it is empty already. The owner places it; its field reaches `SearchMargin` over and under it,
--- as the engine writes at the top of an edit box.
---@param parent Control
---@param text string
---@param body string         # tooltip text
---@param onChange fun()
---@param onEnter? fun()
---@param title? UnlocalizedString     # tooltip title, for a box that is not for searching
---@return Edit
function CreateSearchBox(parent, text, body, onChange, onEnter, title)
    local box = Edit(parent)
    Layouter(box):Left(0):Top(0):Width(96):Height(SearchHeight):Over(parent, 6):End()
    box:SetFont(Style.Font.Body, Style.Size.Label)
    box:SetForegroundColor(Style.Color.TextBright)
    box:ShowBackground(false)
    local look = CustomLobbyBox.Create(box, title and 'input' or 'field')
    local field = Bitmap(box)
    field:SetSolidColor(Style.Color.Transparent)
    field.HandleEvent = function(_, event)
        if event.Type == 'ButtonPress' then
            box:AcquireFocus()
            return true
        end
        return false
    end
    if not title then
        local sign = CreateSign(box, 'search', Style.Color.TextFaint)
        Layouter(sign):AtLeftIn(field, 8):AtVerticalCenterIn(box):Over(box, 2):End()
    end
    Layouter(field):AtLeftIn(box, title and -8 or -SearchInset):AtRightIn(box):AtTopIn(box, -SearchMargin):AtBottomIn(box, -SearchMargin)
        :Under(box):End()
    Layouter(look):Fill(field):End()
    look.Depth:Set(function() return field.Depth() - 0.5 end)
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
    if body ~= "" then
        Tooltip.AddControlTooltipManual(box, title or "<LOC customlobby_0033>Search", body)
    end
    return box
end

--#endregion

-------------------------------------------------------------------------------
--#region Plate button

--- The usual unscaled height of a plate button.
PlateHeight = 32

---@class UICustomLobbyPlateButtonOptions
---@field Label? UnlocalizedString
---@field Icon? FileName                                 # one of the game's icons, instead of a label
---@field IconSize? number                               # unscaled (default 20)
---@field Sign? string                                  # one of the client's icons before the label, see `CreateSign`
---@field CreateIcon? fun(parent: Control): Control    # builds the icon, for one that is no texture
---@field Toggle? boolean                                # a click flips Active before OnClick runs
---@field IsIdle? fun(): boolean                         # a toggle that isn't dimmed while this holds: a filter, while none of its group is on
---@field Primary? boolean                               # the way forward, or the tool of a list: filled with the accent colour
---@field Large? boolean                                 # the main button of its page: a larger, bolder label
---@field Title? UnlocalizedString                       # tooltip title; without one there is no tooltip
---@field Body? UnlocalizedString                        # tooltip text
---@field OnClick fun(modifiers: KeyModifiers, active: boolean)

--- The client's button in any size. The owner sizes it.
---@class UICustomLobbyPlateButton : Group
---@field Plate UICustomLobbyBox
---@field Look string                 # of the plate, without the state
---@field Label Text
---@field Icon Bitmap | false
---@field Sign UICustomLobbySign | false
---@field Hit Bitmap
---@field Options UICustomLobbyPlateButtonOptions
---@field Active boolean
---@field Enabled boolean
---@field Hovered boolean
local PlateButton = Class(Group) {

    ---@param self UICustomLobbyPlateButton
    ---@param parent Control
    ---@param options UICustomLobbyPlateButtonOptions
    __init = function(self, parent, options)
        Group.__init(self, parent, "CustomLobbyPlateButton")
        self.Options = options
        self.Active = false
        self.Enabled = true
        self.Hovered = false

        self.Look = options.Primary and 'primary' or 'ghost'
        self.Plate = CustomLobbyBox.Create(self, self.Look .. '_up')
        self.Icon = options.CreateIcon and options.CreateIcon(self)
            or options.Icon and UIUtil.CreateBitmap(self, options.Icon) or false
        if self.Icon then
            self.Icon:DisableHitTest()
        end
        self.Label = UIUtil.CreateText(self, options.Label or "",
            options.Large and LargeLabelSize or Style.Size.Body, options.Large and Style.Font.Strong or Style.Font.Button)
        self.Label:DisableHitTest()
        self.Sign = options.Sign and CreateSign(self, options.Sign, Style.Color.TextBright) or false

        self.Hit = Bitmap(self)
        self.Hit:SetSolidColor(Style.Color.Transparent)
        self.Hit.HandleEvent = function(_, event)
            if event.Type == 'ButtonPress' or event.Type == 'ButtonDClick' then
                self:Press(event.Modifiers)
                return true
            elseif event.Type == 'MouseEnter' or event.Type == 'MouseExit' then
                self.Hovered = event.Type == 'MouseEnter'
                self:ApplyVisual()
            end
            return false
        end
        if options.Title then
            Tooltip.AddControlTooltipManual(self.Hit, options.Title, options.Body)
        end
    end,

    ---@param self UICustomLobbyPlateButton
    __post_init = function(self)
        Layouter(self.Plate):Fill(self):Over(self, 1):End()
        if self.Icon then
            local size = self.Options.IconSize or 20
            Layouter(self.Icon):AtCenterIn(self):Width(size):Height(size):Over(self, 2):End()
        end
        Layouter(self.Label):AtCenterIn(self):Over(self, 2):End()
        if self.Sign then
            -- the two stand in the middle together
            local size = self.Options.Large and LargeSignSize or SignSize
            Layouter(self.Label):AtHorizontalCenterIn(self, (size + SignGap) / 2):End()
            Layouter(self.Sign):Width(size):Height(size):AnchorToLeft(self.Label, SignGap):AtVerticalCenterIn(self):Over(self, 2):End()
        end
        Layouter(self.Hit):Fill(self):Over(self, 3):End()
        self:ApplyVisual()
    end,

    ---@param self UICustomLobbyPlateButton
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

    --- Paints the plate, the label and the icon for the current state.
    ---@param self UICustomLobbyPlateButton
    ApplyVisual = function(self)
        local options = self.Options
        local off = options.Toggle and not self.Active and not (options.IsIdle and options.IsIdle())
        local lit = self.Hovered or options.Toggle and self.Active
        self.Plate:SetLook(self.Look .. '_' .. (not self.Enabled and 'dis' or lit and 'over' or 'up'))

        local color = self.Look ~= 'ghost' and Style.Color.TextInverse or Style.Color.TextBright
        if not self.Enabled then
            color = Style.Color.TextFaint
        elseif off then
            color = Style.Color.TextMuted
        end
        self.Label:SetColor(color)
        if self.Sign then
            self.Sign:SetTint(color)
        end
        if self.Icon then
            local alpha = not self.Enabled and DisabledAlpha or off and OffAlpha or 1.0
            self.Icon:SetAlpha(alpha, true)
        end
    end,

    --- Sets the label.
    ---@param self UICustomLobbyPlateButton
    ---@param label UnlocalizedString
    SetLabel = function(self, label)
        self.Label:SetText(LOC(label))
        self:ApplyVisual()
    end,

    --- Gives the plate another look, for a button that isn't always the way forward.
    ---@param self UICustomLobbyPlateButton
    ---@param look 'ghost' | 'primary'
    SetLook = function(self, look)
        self.Look = look
        self:ApplyVisual()
    end,

    --- Lights the button, without calling `OnClick`.
    ---@param self UICustomLobbyPlateButton
    ---@param active boolean
    SetActive = function(self, active)
        self.Active = active and true or false
        self:ApplyVisual()
    end,

    --- A disabled button ignores presses and is dimmed.
    ---@param self UICustomLobbyPlateButton
    ---@param enabled boolean
    SetEnabled = function(self, enabled)
        self.Enabled = enabled and true or false
        self:ApplyVisual()
    end,
}

---@param parent Control
---@param options UICustomLobbyPlateButtonOptions
---@return UICustomLobbyPlateButton
function CreatePlateButton(parent, options)
    return PlateButton(parent, options)
end

--#endregion

-------------------------------------------------------------------------------
--#region Tab

--- One of a list's tabs: a word with a line under it while it is the active one. The owner sizes it.
---@class UICustomLobbyListTab : Group
---@field Label Text
---@field Line Bitmap
---@field Hit Bitmap
---@field Active boolean
---@field Hovered boolean
local ListTab = Class(Group) {

    ---@param self UICustomLobbyListTab
    ---@param parent Control
    ---@param options UICustomLobbyPlateButtonOptions     # Label, Title, Body and OnClick
    __init = function(self, parent, options)
        Group.__init(self, parent, "CustomLobbyListTab")
        self.Active = false
        self.Hovered = false
        self.Label = UIUtil.CreateText(self, options.Label, Style.Size.Small, Style.Font.Button)
        self.Label:DisableHitTest()
        self.Line = Bitmap(self)
        self.Line:DisableHitTest()
        self.Hit = Bitmap(self)
        self.Hit:SetSolidColor(Style.Color.Transparent)
        self.Hit.HandleEvent = function(_, event)
            if event.Type == 'ButtonPress' or event.Type == 'ButtonDClick' then
                PlaySound(Sound({ Cue = "UI_Menu_MouseDown_Sml", Bank = "Interface" }))
                options.OnClick(event.Modifiers, self.Active)
                return true
            elseif event.Type == 'MouseEnter' or event.Type == 'MouseExit' then
                self.Hovered = event.Type == 'MouseEnter'
                self:ApplyVisual()
            end
            return false
        end
        Tooltip.AddControlTooltipManual(self.Hit, options.Title, options.Body)
    end,

    ---@param self UICustomLobbyListTab
    __post_init = function(self)
        Layouter(self.Label):AtCenterIn(self):Over(self, 2):End()
        Layouter(self.Line):AtLeftIn(self):AtRightIn(self):AtBottomIn(self):Height(2):Over(self, 2):End()
        Layouter(self.Hit):Fill(self):Over(self, 3):End()
        self:ApplyVisual()
    end,

    ---@param self UICustomLobbyListTab
    ApplyVisual = function(self)
        self.Label:SetColor((self.Active or self.Hovered) and Style.Color.TextBright or Style.Color.TextMuted)
        self.Line:SetSolidColor(self.Active and Style.Color.TextBright or Style.Color.Transparent)
    end,

    ---@param self UICustomLobbyListTab
    ---@param label UnlocalizedString
    SetLabel = function(self, label)
        self.Label:SetText(LOC(label))
    end,

    ---@param self UICustomLobbyListTab
    ---@param active boolean
    SetActive = function(self, active)
        self.Active = active
        self:ApplyVisual()
    end,
}

---@param parent Control
---@param options UICustomLobbyPlateButtonOptions
---@return UICustomLobbyListTab
function CreateListTab(parent, options)
    return ListTab(parent, options)
end

--- Lays `buttons` out in a grid of equal columns that fills `area` from `top` down.
---@param area Control
---@param buttons UICustomLobbyPlateButton[]
---@param columns number
---@param top number           # unscaled, from the area's top
---@param height number        # unscaled height of a button
---@param gap number           # unscaled, between the buttons
function LayoutPlateGrid(area, buttons, columns, top, height, gap)
    for index, button in ipairs(buttons) do
        local column = math.mod(index - 1, columns)
        local row = math.floor((index - 1) / columns)
        Layouter(button):AtTopIn(area, top + row * (height + gap)):Height(height):End()
        button.Width:Set(function()
            return math.floor((area.Width() - (columns - 1) * LayoutHelpers.ScaleNumber(gap)) / columns)
        end)
        button.Left:Set(function()
            return math.floor(area.Left() + column * (area.Width() + LayoutHelpers.ScaleNumber(gap)) / columns)
        end)
    end
end

--#endregion

-------------------------------------------------------------------------------
--#region Art button

---@class UICustomLobbyArtButtonOptions
---@field Art FileName            # a folder of button art with the glyph on it, e.g. '/BUTTON/observer/'
---@field Title string            # tooltip title
---@field Body string             # tooltip text
---@field OnClick fun(modifiers: KeyModifiers)

---@class UICustomLobbyArtButton : Button
---@field SetArt fun(self: UICustomLobbyArtButton, art: FileName)
---@field SetEnabled fun(self: UICustomLobbyArtButton, enabled: boolean)

--- The size of the FAF lobby's small tool buttons. The visible button is 64 wide, so neighbours overlap.
ArtButtonWidth = 100
ArtButtonHeight = 44

--- One of the FAF lobby's small tool buttons, whose art carries the glyph. A tool
--- that has none gets a plate button with a label. The owner places it.
---@param parent Control
---@param options UICustomLobbyArtButtonOptions
---@return UICustomLobbyArtButton
function CreateArtButton(parent, options)
    local button = UIUtil.CreateButtonStd(parent, options.Art) --[[@as UICustomLobbyArtButton]]
    LayoutHelpers.SetDimensions(button, ArtButtonWidth, ArtButtonHeight)
    button.OnClick = function(_, modifiers)
        options.OnClick(modifiers)
    end
    -- a button waits for the release of the left mouse button only, so a right click acts on the press
    local handleEvent = button.HandleEvent
    button.HandleEvent = function(self, event)
        if event.Type == 'ButtonPress' and event.Modifiers.Right then
            if not self:IsDisabled() then
                options.OnClick(event.Modifiers)
            end
            return true
        end
        return handleEvent(self, event)
    end
    button.SetArt = function(self, art)
        self:SetNewTextures(
            UIUtil.SkinnableFile(art .. '_btn_up.dds'), UIUtil.SkinnableFile(art .. '_btn_down.dds'),
            UIUtil.SkinnableFile(art .. '_btn_over.dds'), UIUtil.SkinnableFile(art .. '_btn_dis.dds'))
        self:ApplyTextures()
    end
    button.SetEnabled = function(self, enabled)
        if enabled then
            self:Enable()
        else
            self:Disable()
        end
    end
    Tooltip.AddControlTooltipManual(button, options.Title, options.Body)
    return button
end

--#endregion

-------------------------------------------------------------------------------
--#region Text that is cut off

--- Ends `text` in "..." where it has no room, instead of in the middle of a word. From then on its `SetText` takes the
--- whole text. A text whose width depends on what it says needs `room`, or it would shrink with every cut.
---@param text Text
---@param room? fun(): number      # in pixels, what it may take up (default: its width)
function CutOff(text, room)
    text:SetClipToWidth(true)
    room = room or function() return text.Width() end
    local setText = text.SetText
    local whole = text:GetText() or ""
    local observer = false

    local function fit(width)
        local shown = whole
        if width > 0 and text:GetStringAdvance(whole) > width + 1 then
            local low, high = 0, STR_Utf8Len(whole)
            while low < high do
                local middle = math.ceil((low + high) / 2)
                if text:GetStringAdvance(STR_Utf8SubString(whole, 1, middle) .. "...") <= width then
                    low = middle
                else
                    high = middle - 1
                end
            end
            shown = string.gsub(STR_Utf8SubString(whole, 1, low), "%s+$", "") .. "..."
        end
        setText(text, shown)
    end

    text.SetText = function(control, value)
        whole = value ~= nil and LOC(tostring(value)) or ""
        if observer then
            fit(room())
        else
            setText(control, whole)
        end
    end

    -- its place is not known before the owner is done with the layout
    ForkThread(function()
        repeat
            WaitFrames(1)
            if IsDestroyed(text) then
                return
            end
        until pcall(room)
        observer = LazyVarDerive(room, function(roomLazy) fit(roomLazy()) end)
    end)
    local onDestroy = text.OnDestroy
    text.OnDestroy = function(control)
        if observer then
            observer:Destroy()
        end
        if onDestroy then
            onDestroy(control)
        end
    end
end

--#endregion

-------------------------------------------------------------------------------
--#region Drop-down

--- A drop-down whose text stands in the middle of its strip. The owner places it and fills it in.
---@param parent Control
---@param rows number     # shown at once when it is open
---@return Combo
function CreateCombo(parent, rows)
    local combo = Combo(parent, Style.Size.Label, rows, nil, nil, "UI_Tab_Rollover_01", "UI_Tab_Click_01", nil, nil, false)
    LayoutHelpers.AtVerticalCenterIn(combo._text, combo._btnMid, Style.TextDrop)
    LayoutHelpers.AtLeftIn(combo._text, combo._btnLeft, 9)
    combo._text:SetDropShadow(false)
    CutOff(combo._text)
    combo._list:SetColors(Style.Color.TextBody, Style.Color.Popup, Style.Color.TextBright, Style.Color.RowHover,
        Style.Color.TextBright, Style.Color.RowHover)
    -- the second of two quick clicks closes it again, like a slow one
    local handleEvent = combo.HandleEvent
    combo.HandleEvent = function(control, event)
        if event.Type == 'ButtonDClick' then
            event = table.copy(event)
            event.Type = 'ButtonPress'
        end
        return handleEvent(control, event)
    end
    return combo
end

--#endregion

-------------------------------------------------------------------------------
--#region Field

---@alias UICustomLobbyFieldState 'up' | 'over' | 'dis'

--- What marks a value in a table that can be changed: an arrow ('up'), and a box around it under the cursor
--- ('over'). There is nothing at all while it can't be ('dis'), so the table stays calm. Only the look; the owner
--- handles the clicks.
---@class UICustomLobbyField : Group
---@field Box UICustomLobbyBox
---@field Arrow Bitmap
---@field ArrowInset number      # unscaled, from the right edge
---@field Shown boolean
---@field State UICustomLobbyFieldState | false
local Field = Class(Group) {

    ---@param self UICustomLobbyField
    ---@param parent Control
    ---@param arrowInset? number
    __init = function(self, parent, arrowInset)
        Group.__init(self, parent, "CustomLobbyField")
        self.ArrowInset = arrowInset or 5
        self.Box = CustomLobbyBox.Create(self, 'field_over')
        self.Arrow = Bitmap(self)
        self.Shown = true
        self.State = false
        self:SetState('dis')
        self:DisableHitTest(true)
    end,

    ---@param self UICustomLobbyField
    __post_init = function(self)
        Layouter(self.Box):Fill(self):End()
        -- a little lower than the middle, where the digits and small letters beside it have theirs
        Layouter(self.Arrow):AtRightIn(self, self.ArrowInset):AtVerticalCenterIn(self, 1):Width(14):Height(14):Over(self, 2):End()
    end,

    --- Shows or hides the strip through its opacity: `Show()` of the row would bring back a hidden one.
    ---@param self UICustomLobbyField
    ---@param shown boolean
    SetShown = function(self, shown)
        self.Shown = shown
        self.Box:SetAlpha(shown and self.State == 'over' and 1.0 or 0.0, true)
        self.Arrow:SetAlpha(shown and self.State ~= 'dis' and 1.0 or 0.0)
    end,

    ---@param self UICustomLobbyField
    ---@param state UICustomLobbyFieldState
    SetState = function(self, state)
        if self.State == state then
            return
        end
        self.State = state
        self.Arrow:SetTexture(UIUtil.SkinnableFile(state == 'over' and '/client/chevron_over.dds' or '/client/chevron.dds'))
        self:SetShown(self.Shown)
    end,
}

---@param parent Control
---@param arrowInset? number     # unscaled, of the arrow from the right edge (default 5)
---@return UICustomLobbyField
function CreateField(parent, arrowInset)
    return Field(parent, arrowInset)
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
