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
-- (`DialogButton`) and search box (`SearchBox`), the metal button in any size (`PlateButton`) and the strip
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

--- The height of a search box, and what its field adds over and under it.
SearchHeight, SearchMargin = 16, 3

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
    local field = Bitmap(box)
    field:SetSolidColor(Style.Color.SurfaceRaised)
    field.HandleEvent = function(_, event)
        if event.Type == 'ButtonPress' then
            box:AcquireFocus()
            return true
        end
        return false
    end
    Layouter(field):AtLeftIn(box, -4):AtRightIn(box):AtTopIn(box, -SearchMargin):AtBottomIn(box, -SearchMargin)
        :Under(box):End()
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
    Tooltip.AddControlTooltipManual(box, title or "<LOC customlobby_0033>Search", body)
    return box
end

--#endregion

-------------------------------------------------------------------------------
--#region Plate button

-- the metal plate in the medium button's 132x44 art, and how much of its sides must not be stretched
local PlateArt = '/BUTTON/medium/_btn_'
local PlateLeft, PlateRight, PlateTop, PlateBottom = 16 / 132, 116 / 132, 3 / 44, 40 / 44
local PlateSide = 24

--- The usual unscaled height of a plate button.
PlateHeight = 32

---@class UICustomLobbyPlateButtonOptions
---@field Label? UnlocalizedString
---@field Icon? FileName                                 # one of the game's icons, instead of a label
---@field IconSize? number                               # unscaled (default 20)
---@field CreateIcon? fun(parent: Control): Control    # builds the icon, for one that is no texture
---@field Toggle? boolean                                # a click flips Active before OnClick runs
---@field Title UnlocalizedString                        # tooltip title
---@field Body UnlocalizedString                         # tooltip text
---@field OnClick fun(modifiers: KeyModifiers, active: boolean)

--- The game's metal button in any size: its sides keep their shape and the middle stretches, so buttons
--- can fill a column or a grid. The owner sizes it.
---@class UICustomLobbyPlateButton : Group
---@field Parts table<string, Bitmap>
---@field Label Text
---@field Icon Bitmap | false
---@field Lamp Bitmap            # the lit line along the bottom of an active button
---@field Hit Bitmap
---@field Options UICustomLobbyPlateButtonOptions
---@field Active boolean
---@field Enabled boolean
---@field Hovered boolean
---@field State string | false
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
        self.State = false

        self.Parts = { l = Bitmap(self), m = Bitmap(self), r = Bitmap(self) }
        for _, part in self.Parts do
            part:DisableHitTest()
        end
        self.Icon = options.CreateIcon and options.CreateIcon(self)
            or options.Icon and UIUtil.CreateBitmap(self, options.Icon) or false
        if self.Icon then
            self.Icon:DisableHitTest()
        end
        self.Label = UIUtil.CreateText(self, options.Label or "", Style.Size.Tiny, Style.Font.Button)
        self.Label:DisableHitTest()

        self.Lamp = Bitmap(self)
        self.Lamp:SetSolidColor(Style.Color.Gold)
        self.Lamp:DisableHitTest()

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
        Tooltip.AddControlTooltipManual(self.Hit, options.Title, options.Body)
    end,

    ---@param self UICustomLobbyPlateButton
    __post_init = function(self)
        Layouter(self.Parts.l):AtLeftIn(self):AtTopIn(self):AtBottomIn(self):End()
        Layouter(self.Parts.r):AtRightIn(self):AtTopIn(self):AtBottomIn(self):End()
        for _, side in { self.Parts.l, self.Parts.r } do
            side.Width:Set(function() return math.min(LayoutHelpers.ScaleNumber(PlateSide), math.floor(self.Width() / 2)) end)
        end
        Layouter(self.Parts.m)
            :AnchorToRight(self.Parts.l):AnchorToLeft(self.Parts.r):AtTopIn(self):AtBottomIn(self)
            :End()
        for _, part in self.Parts do
            LayoutHelpers.DepthOverParent(part, self, 1)
        end
        if self.Icon then
            local size = self.Options.IconSize or 20
            Layouter(self.Icon):AtCenterIn(self):Width(size):Height(size):Over(self, 2):End()
        end
        Layouter(self.Label):AtCenterIn(self):Over(self, 2):End()
        Layouter(self.Lamp):AtLeftIn(self, 14):AtRightIn(self, 14):AtBottomIn(self, 3):Height(1):Over(self, 2):End()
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
        local state = not self.Enabled and 'dis' or self.Hovered and 'over' or 'up'
        if state ~= self.State then
            self.State = state
            -- where the unstretched sides end in the art
            local side = PlateSide / 132
            local span = {
                l = { PlateLeft, PlateLeft + side },
                m = { PlateLeft + side, PlateRight - side },
                r = { PlateRight - side, PlateRight },
            }
            for key, part in self.Parts do
                part:SetTexture(UIUtil.SkinnableFile(PlateArt .. state .. '.dds'))
                part:SetUV(span[key][1], PlateTop, span[key][2], PlateBottom)
            end
        end

        local off = self.Options.Toggle and not self.Active
        local color = Style.Color.TextBright
        if not self.Enabled then
            color = Style.Color.TextFaint
        elseif off then
            color = Style.Color.TextMuted
        elseif self.Options.Toggle then
            color = Style.Color.Gold
        end
        self.Label:SetColor(color)
        self.Lamp:SetAlpha(self.Enabled and self.Active and 1.0 or 0.0)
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
--#region Drop-down

--- A drop-down whose text stands in the middle of its strip. The owner places it and fills it in.
---@param parent Control
---@param rows number     # shown at once when it is open
---@return Combo
function CreateCombo(parent, rows)
    local combo = Combo(parent, Style.Size.Label, rows, nil, nil, "UI_Tab_Rollover_01", "UI_Tab_Click_01")
    LayoutHelpers.AtVerticalCenterIn(combo._text, combo._btnMid, Style.TextDrop)
    return combo
end

--#endregion

-------------------------------------------------------------------------------
--#region Field

---@alias UICustomLobbyFieldState 'up' | 'over' | 'dis'

--- Cuts a rectangle out of a texture, in its pixels.
---@param bitmap Bitmap
---@param width number
---@param left number
---@param top number
---@param right number
---@param bottom number
local function Crop(bitmap, width, left, top, right, bottom)
    bitmap:SetUV(left / width, top / 20, right / width, bottom / 20)
end

--- The dark strip of a drop-down behind a value: with an arrow while the value can be changed ('up',
--- 'over'), without it otherwise ('dis'). Only the look; the owner handles the clicks.
---
--- The game's art has a transparent margin around each of its pieces and a rim inside the left one, which
--- show as a seam where the pieces meet. So the strip is the middle piece and the slanted end only, both cut
--- out of their margins, with the arrow cut out of the end that has one.
---@class UICustomLobbyField : Group
---@field Fill Bitmap
---@field Slant Bitmap
---@field Arrow Bitmap
---@field Shown boolean
---@field State UICustomLobbyFieldState | false
local Field = Class(Group) {

    ---@param self UICustomLobbyField
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyField")
        self.Fill = Bitmap(self)
        self.Slant = Bitmap(self)
        self.Arrow = Bitmap(self)
        self.Shown = true
        self.State = false
        self:SetState('dis')
        self:DisableHitTest(true)
    end,

    ---@param self UICustomLobbyField
    __post_init = function(self)
        Layouter(self.Slant):AtRightIn(self, 6):AtTopIn(self, 1):AtBottomIn(self, 2):Width(17):End()
        Layouter(self.Fill):AtLeftIn(self, 1):AnchorToLeft(self.Slant):AtTopIn(self, 1):AtBottomIn(self, 2):End()
        Layouter(self.Arrow):AtRightIn(self, 1):AtTopIn(self, 6):Width(9):Height(5):End()
    end,

    --- Shows or hides the strip through its opacity: `Show()` of the row would bring back a hidden one.
    ---@param self UICustomLobbyField
    ---@param shown boolean
    SetShown = function(self, shown)
        self.Shown = shown
        self.Fill:SetAlpha(shown and 1.0 or 0.0)
        self.Slant:SetAlpha(shown and 1.0 or 0.0)
        self.Arrow:SetAlpha(shown and self.State ~= 'dis' and 1.0 or 0.0)
    end,

    ---@param self UICustomLobbyField
    ---@param state UICustomLobbyFieldState
    SetState = function(self, state)
        if self.State == state then
            return
        end
        self.State = state
        local art = '/widgets/drop-down/drop_btn_'
        local strip = art .. (state == 'over' and 'over' or 'dis')
        self.Fill:SetTexture(UIUtil.UIFile(strip .. '_m.dds'))
        Crop(self.Fill, 8, 0, 1, 8, 18)
        self.Slant:SetTexture(UIUtil.UIFile(strip .. '_r.dds'))
        Crop(self.Slant, 24, 1, 1, 18, 18)
        self.Arrow:SetTexture(UIUtil.UIFile(art .. (state == 'over' and 'over' or 'up') .. '_r.dds'))
        Crop(self.Arrow, 24, 14, 6, 23, 11)
        self:SetShown(self.Shown)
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
