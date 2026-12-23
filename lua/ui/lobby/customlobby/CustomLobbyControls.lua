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
-- (`DialogButton`) and search box (`SearchBox`), the FAF lobby's tool buttons (`ArtButton`) and the strip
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
--#region Art button

---@class UICustomLobbyArtButtonOptions
---@field Art FileName            # a folder of button art with the glyph on it, e.g. '/BUTTON/observer/'
---@field Icon? FileName          # a glyph to lay over plain art
---@field Title string            # tooltip title
---@field Body string             # tooltip text
---@field OnClick fun(modifiers: KeyModifiers)

---@class UICustomLobbyArtButton : Button
---@field Glyph? Bitmap
---@field SetArt fun(self: UICustomLobbyArtButton, art: FileName)
---@field SetEnabled fun(self: UICustomLobbyArtButton, enabled: boolean)

--- The size of the FAF lobby's small tool buttons. The visible button is 64 wide, so neighbours overlap.
ArtButtonWidth = 100
ArtButtonHeight = 44

--- One of the FAF lobby's small tool buttons, whose art carries the glyph. Pass `Icon` for a tool that
--- has no art of its own. The owner places it.
---@param parent Control
---@param options UICustomLobbyArtButtonOptions
---@return UICustomLobbyArtButton
function CreateArtButton(parent, options)
    local button = UIUtil.CreateButtonStd(parent, options.Art) --[[@as UICustomLobbyArtButton]]
    LayoutHelpers.SetDimensions(button, ArtButtonWidth, ArtButtonHeight)
    if options.Icon then
        button.Glyph = UIUtil.CreateBitmap(button, options.Icon)
        button.Glyph:DisableHitTest()
        Layouter(button.Glyph):AtCenterIn(button, -1):Width(22):Height(22):End()
    end
    button.OnClick = function(_, modifiers)
        options.OnClick(modifiers)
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
