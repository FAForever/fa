-- The look of the replay timeline: its panels, buttons, signs, groove and knob. Dark glass with soft light: rounded
-- panels with a shadow, gradients, thin lines that are brighter at their top, and the skin's colour only where it says
-- something. replay_timeline.lua decides what is shown and what a click does, this file only how it looks
--
-- The textures are white and get their colour here (`Tint`), so one set serves all four faction skins.
-- scripts/generate-replay-timeline-textures.py draws them, at twice their size in the interface.
-- docs/development/classic-ui.md has the rules

local LayoutHelpers = import('/lua/maui/layouthelpers.lua')
local UIUtil = import('/lua/ui/uiutil.lua')
local Bitmap = import('/lua/maui/bitmap.lua').Bitmap
local Group = import('/lua/maui/group.lua').Group
local LazyVar = import('/lua/lazyvar.lua').Create
local Prefs = import('/lua/user/prefs.lua')
local Tooltip = import('/lua/ui/game/tooltip.lua')

local Scale = LayoutHelpers.ScaleNumber

---@class UIReplayTimelineButton : Group
---@field mSign? UIReplayTimelinePicture
---@field mLabel? Text
---@field mCount? Text          # of a filter chip
---@field mKind? string         # of a filter chip, the kind of moment it filters
---@field mOn boolean
---@field mOver boolean
---@field mDown boolean
---@field mIdle boolean         # a click would do nothing now, so it looks switched off
---@field mShift Lazy<number>   # how far what is on it moves down while it is pressed
---@field OnClick? fun(self: UIReplayTimelineButton)

---@class UIReplayTimelinePicture : Bitmap
---@field mAlpha number         # 0 to 1, what `Fade` counts from
---@field mPicture string
---@field mGame? boolean       # one of the game's own pictures, which keeps its colours

---@class UIReplayTimelinePalette
---@field core string           # the brightest: the playhead, the label of a button that is on
---@field glow string           # the skin's light: what was played, the wave, a button that is on
---@field fill string           # the glass, almost black with a touch of the skin

-- Six hex digits, `Alpha` adds the rest
---@type table<string, UIReplayTimelinePalette>
local Palettes = {
    uef = { core = 'e9fbff', glow = '63cfe0', fill = '0a1116' },
    cybran = { core = 'fff0e6', glow = 'ff6a3a', fill = '120c0c' },
    aeon = { core = 'f3ffe8', glow = '8fe065', fill = '0b110c' },
    seraphim = { core = 'fff9e2', glow = 'ffc63f', fill = '110f0a' },
}
-- The same in every skin: labels, counts and details, what is switched off, and thin lines
for _, palette in Palettes do
    palette.text = 'eef3f6'
    palette.soft = 'b4c0c8'
    palette.off = '87939b'
    palette.dim = 'a9bac4'
end

-- How long a button takes to change its colours
local FadeSeconds = 0.14

-- The boxes that are cut into nine: the texture's size, its corner's, and how far it reaches out of the control. In
-- interface units, as in the script that draws them. `hollow` for one with nothing in its middle
local Boxes = {
    ['panel-fill'] = { size = 48, corner = 12, out = 0 },
    ['panel-line'] = { size = 48, corner = 12, out = 0, hollow = true },
    ['panel-shadow'] = { size = 88, corner = 40, out = 22, hollow = true },
    ['button-fill'] = { size = 24, corner = 6, out = 0 },
    ['button-line'] = { size = 24, corner = 6, out = 0, hollow = true },
    ['button-glow'] = { size = 40, corner = 18, out = 10, hollow = true },
    ['groove-line'] = { size = 16, corner = 4, out = 0, hollow = true },
}

-- The signs that are the game's own pictures, in the skin's version where it has one. Players know them, so they keep
-- their colours. `uv` leaves out the empty rim around the picture, so all look equally large
local GameSigns = {
    -- the ring of the construction panel's experimental button
    experimental = { file = '/game/construct-tech_btn/t4_btn_up.dds', uv = { 0.19, 0.19, 0.81, 0.81 } },
    tech2 = { file = '/game/construct-tech_btn/t2_btn_up.dds', uv = { 0.19, 0.19, 0.81, 0.81 } },
    tech3 = { file = '/game/construct-tech_btn/t3_btn_up.dds', uv = { 0.19, 0.19, 0.81, 0.81 } },
    skull = { file = '/game/unit-over/icon-skull_bmp.dds', uv = { 0.08, 0.08, 0.92, 0.92 } },
    -- the sign without the round button it lies on
    nuke = { file = '/game/orders/nuke_btn_up.dds', uv = { 9 / 48, 8 / 48, 39 / 48, 38 / 48 } },
}

-- By the army's faction
local Factions = { [0] = 'faction-uef', [1] = 'faction-aeon', [2] = 'faction-cybran', [3] = 'faction-seraphim' }

-- The buttons with a sign for a label: the sign, and the one while the button is on. `toggle` for one that looks
-- switched on then
local SignButtons = {
    prev = { sign = 'prev' },
    next = { sign = 'next' },
    -- on while the replay plays, and then shows what a click does: pause
    play = { sign = 'play', on = 'pause' },
    pin = { sign = 'pin', on = 'pinned', toggle = true },
    eye = { sign = 'eye-closed', on = 'eye', toggle = true },
}

--- Returns the colours of the current skin
---@return UIReplayTimelinePalette
function Palette()
    return Palettes[UIUtil.GetCurrentSkinName()] or Palettes.uef
end

---@param color string six hex digits
---@param alpha number 0 to 255
---@return Color
function Alpha(color, alpha)
    return string.format('%02x', alpha) .. color
end

--- Gives a white texture its colour. The alpha is kept for `Fade`
---@param picture UIReplayTimelinePicture
---@param color Color eight hex digits
function Tint(picture, color)
    picture:SetColorMask('ff' .. string.sub(color, 3))
    picture.mAlpha = tonumber(string.sub(color, 1, 2), 16) / 255
    picture:SetAlpha(picture.mAlpha)
end

--- Fades what is on a control, each part from the alpha it has when it is shown. Not the control itself: its `SetAlpha`
--- may be what calls this
---@param control Control
---@param opacity number 0 to 1
function Fade(control, opacity)
    control:ApplyFunction(function(child)
        if child ~= control then
            child:SetAlpha((child.mAlpha or 1) * opacity)
        end
    end)
end

--- Shows another of the timeline's textures on a bitmap
---@param bitmap Bitmap
---@param name string
function SetPicture(bitmap, name)
    bitmap:SetTexture(UIUtil.UIFile('/game/replay-timeline/' .. name .. '.dds'), 0)
    -- signs and faction icons have an empty rim, and stay sharp only pixel for pixel
    if string.find(name, '^sign') or string.find(name, '^faction') then
        bitmap:SetUV(0, 0, 1, 1)
        return
    end
    -- from the middle of the first pixel to that of the last: at the very edge the filter mixes in the opposite edge
    local x, y = 0.5 / math.max(bitmap.BitmapWidth(), 8), 0.5 / math.max(bitmap.BitmapHeight(), 8)
    bitmap:SetUV(x, y, 1 - x, 1 - y)
end

--- Creates one of the timeline's textures, which takes no events. The caller gives it a place and a size
---@param parent Control
---@param name string
---@param color Color eight hex digits
---@param depth? number above the parent, defaults to `1`
---@return UIReplayTimelinePicture
function Picture(parent, name, color, depth)
    local picture = Bitmap(parent)
    picture:DisableHitTest()
    picture.Depth:Set(function() return parent.Depth() + (depth or 1) end)
    SetPicture(picture, name)
    Tint(picture, color)
    return picture
end

--- Creates a rectangle that takes no events
---@param parent Control
---@param color Color
---@param depth? number above the parent, defaults to `1`
---@return Bitmap
function Rect(parent, color, depth)
    local r = Bitmap(parent)
    r:SetSolidColor(color)
    r:DisableHitTest()
    r.Depth:Set(function() return parent.Depth() + (depth or 1) end)
    return r
end

--- Creates a text in the skin's body font. It has no drop shadow: the glass is dark enough
---@param parent Control
---@param text UnlocalizedString
---@param size number
---@param color string six hex digits
---@param depth? number above the parent, defaults to `4`
---@return Text
function Text(parent, text, size, color, depth)
    local t = UIUtil.CreateText(parent, text, size, UIUtil.bodyFont)
    t:SetColor('ff' .. color)
    t:DisableHitTest()
    t.Depth:Set(function() return parent.Depth() + (depth or 4) end)
    return t
end

--- Creates a sign, a square picture: one of `GameSigns`, or one of the timeline's own, which gets the colour. What there
--- is to see is about three quarters of its size
---@param parent Control
---@param name string without `sign-`
---@param size number in interface units
---@param color Color eight hex digits
---@param depth? number above the parent, defaults to `3`
---@return UIReplayTimelinePicture
function Sign(parent, name, size, color, depth)
    local game = GameSigns[name]
    local sign
    if game then
        local uv = game.uv
        sign = Bitmap(parent, UIUtil.SkinnableFile(game.file))
        sign:SetUV(uv[1], uv[2], uv[3], uv[4])
        sign:DisableHitTest()
        sign.Depth:Set(function() return parent.Depth() + (depth or 3) end)
        sign.mGame = true
    else
        sign = Picture(parent, 'sign-' .. name, color, depth or 3)
    end
    sign.mPicture = name
    sign.SetSign = function(self, newName)
        if newName ~= self.mPicture then
            self.mPicture = newName
            SetPicture(self, 'sign-' .. newName)
        end
    end
    sign.Width:Set(function() return Scale(size) end)
    sign.Height:Set(function() return Scale(size) end)
    return sign
end

--- Creates a faction's icon in a colour, 20 units square. At a UI scale of 100% it is drawn pixel for pixel
---@param parent Control
---@param faction? number counts from 0; without one it is a dot
---@param color Color eight hex digits
---@param depth? number above the parent, defaults to `1`
---@return UIReplayTimelinePicture
function FactionIcon(parent, faction, color, depth)
    local name = Factions[faction or -1]
    if name and LayoutHelpers.GetPixelScaleFactor() <= 1 then
        name = name .. '-small'
    end
    local icon = Picture(parent, name or 'dot', color, depth)
    icon.Width:Set(function() return Scale(name and 20 or 8) end)
    icon.Height:Set(function() return Scale(name and 20 or 8) end)
    return icon
end

--- Puts one of `Boxes` around or behind a control. It is cut into nine parts, so its corners keep their shape
---@param control Control
---@param name string
---@param color Color eight hex digits
---@param depth? number above the control, defaults to `0`
---@return fun(color: Color) SetColor
function Slice(control, name, color, depth)
    local look = Boxes[name]
    local cut = look.corner / look.size
    -- half a pixel in from the edges, as in `SetPicture`; the texture has two for each unit
    local edge = 0.25 / look.size
    local uv = { edge, cut, 1 - cut, 1 - edge }
    local function Out() return Scale(look.out) end
    -- a control lower or narrower than two corners has smaller ones
    local function Corner()
        return math.min(Scale(look.corner), math.floor((math.min(control.Width(), control.Height()) + 2 * Out()) / 2))
    end
    local xs = {
        function() return control.Left() - Out() end,
        function() return control.Left() - Out() + Corner() end,
        function() return control.Right() + Out() - Corner() end,
        function() return control.Right() + Out() end,
    }
    local ys = {
        function() return control.Top() - Out() end,
        function() return control.Top() - Out() + Corner() end,
        function() return control.Bottom() + Out() - Corner() end,
        function() return control.Bottom() + Out() end,
    }
    local parts = {}
    for column = 1, 3 do
        for row = 1, 3 do
            if not (look.hollow and column == 2 and row == 2) then
                local c, r = column, row
                local part = Picture(control, name, color, depth or 0)
                part:SetUV(uv[c], uv[r], uv[c + 1], uv[r + 1])
                part.Left:Set(xs[c])
                part.Top:Set(ys[r])
                part.Width:Set(function() return math.max(0, xs[c + 1]() - xs[c]()) end)
                part.Height:Set(function() return math.max(0, ys[r + 1]() - ys[r]()) end)
                table.insert(parts, part)
            end
        end
    end
    return function(newColor)
        for _, part in parts do
            Tint(part, newColor)
        end
    end
end

--- Puts the glass behind a control: a shadow around it, light from above, and a line that is brightest at the top
---@param control Control
function Panel(control)
    local pal = Palette()
    Slice(control, 'panel-shadow', 'ffffffff', -4)
    Slice(control, 'panel-fill', Alpha(pal.fill, 0xf0), -3)
    local sheen = Picture(control, 'sheen', Alpha(pal.glow, 0x1e), -2)
    sheen.Left:Set(control.Left)
    sheen.Width:Set(control.Width)
    sheen.Top:Set(control.Top)
    sheen.Height:Set(function() return math.min(control.Height(), Scale(90)) end)
    Slice(control, 'panel-line', Alpha(pal.dim, 0x70), -1)
    local edge = Picture(control, 'edge', Alpha(pal.glow, 0xf0), 0)
    edge.Left:Set(control.Left)
    edge.Width:Set(control.Width)
    edge.Height:Set(function() return Scale(4) end)
    edge.Top:Set(function() return control.Top() - Scale(2) end)
end

--- Puts a smaller glass behind a control, for what lies over the panel
---@param control Control
function Box(control)
    local pal = Palette()
    Slice(control, 'panel-shadow', 'ffffffff', 0)
    Slice(control, 'button-fill', Alpha('1b252c', 0xf8), 1)
    Slice(control, 'button-line', Alpha(pal.glow, 0x90), 2)
end

--- The channel the played part runs in
---@param control Control
function Groove(control)
    Slice(control, 'button-fill', 'd0000000', 0)
    Slice(control, 'groove-line', '50ffffff', 1)
end

--- The knob on the groove: a bright bar in a halo
---@param control Control
function Knob(control)
    local pal = Palette()
    local halo = Picture(control, 'halo', Alpha(pal.glow, 0xc0), 0)
    halo.Width:Set(function() return Scale(40) end)
    halo.Height:Set(function() return Scale(40) end)
    LayoutHelpers.AtCenterIn(halo, control)
    LayoutHelpers.FillParent(Rect(control, 'ff' .. pal.core, 1), control)
end

---@param color Color eight hex digits
---@return number[] channels
local function Channels(color)
    local channels = {}
    for index = 1, 4 do
        channels[index] = tonumber(string.sub(color, 2 * index - 1, 2 * index), 16)
    end
    return channels
end

--- Gives a button its colours, at once the first time and over a moment after that
---@param button UIReplayTimelineButton
---@param apply fun(colors: Color[])
---@return fun(colors: Color[]) SetColors
local function Fading(button, apply)
    local from, to, shown = false, false, false
    local wanted = ''
    local passed = 0
    local function Show(share)
        shown = {}
        local colors = {}
        for index, target in to do
            local start = from[index]
            local mixed = {}
            for channel = 1, 4 do
                mixed[channel] = math.floor(start[channel] + (target[channel] - start[channel]) * share + 0.5)
            end
            shown[index] = mixed
            colors[index] = string.format('%02x%02x%02x%02x', mixed[1], mixed[2], mixed[3], mixed[4])
        end
        apply(colors)
    end
    button.OnFrame = function(self, delta)
        passed = passed + delta
        local share = math.min(1, passed / FadeSeconds)
        Show(share)
        if share == 1 then
            self:SetNeedsFrameUpdate(false)
        end
    end
    return function(colors)
        local key = table.concat(colors)
        if key == wanted then
            return
        end
        wanted = key
        to = {}
        for index, color in colors do
            to[index] = Channels(color)
        end
        if not shown or Prefs.GetOption('scfa_reduce_motion') then
            from = to
            button:SetNeedsFrameUpdate(false)
            Show(1)
            return
        end
        from = shown
        passed = 0
        button:SetNeedsFrameUpdate(true)
    end
end

--- Puts something in the middle of a button's height. It goes down with the button when that is pressed
---@param control Control
---@param button UIReplayTimelineButton
local function OnButton(control, button)
    control.Top:Set(function()
        return math.floor(button.Top() + (button.Height() - control.Height()) / 2) + Scale(button.mShift())
    end)
end

--- Creates what every button is: glass with a thin line, and a label. One that is on has the skin's colour and a light at
--- its bottom, so its state is not in the colour alone. Under the mouse it shines. `Recolor` gets the label's colour,
--- `OnClick` is called on a left click
---@param parent Control
---@param height number in interface units
---@param tip? UnlocalizedString
---@param toggle boolean whether the button is a switch, which looks switched off when it is not on
---@param Recolor fun(self: UIReplayTimelineButton, label: Color)
---@return UIReplayTimelineButton
local function Button(parent, height, tip, toggle, Recolor)
    local b = Group(parent)
    b.Height:Set(function() return Scale(height) end)
    b.Depth:Set(function() return parent.Depth() + 6 end)
    b.mOn = false
    b.mOver = false
    b.mDown = false
    b.mIdle = false
    b.mShift = LazyVar(0)

    local SetGlow = Slice(b, 'button-glow', '00ffffff', 0)
    local SetFill = Slice(b, 'button-fill', '00ffffff', 1)
    local SetLine = Slice(b, 'button-line', '00ffffff', 2)
    local light = Picture(b, 'underline', '00ffffff', 3)
    light.Left:Set(b.Left)
    light.Width:Set(b.Width)
    light.Height:Set(function() return Scale(8) end)
    light.Top:Set(function() return b.Bottom() - Scale(6) end)

    local SetColors = Fading(b, function(colors)
        SetLine(colors[1])
        SetFill(colors[2])
        Recolor(b, colors[3])
        Tint(light, colors[4])
        SetGlow(colors[5])
    end)

    b.Restyle = function(self)
        local pal = Palette()
        local on = self.mOn and toggle
        local lit = Alpha(pal.glow, on and 0xff or 0)
        self.mShift:Set(self.mDown and 1 or 0)
        if self.mDown then
            SetColors({ Alpha(pal.glow, 0xff), Alpha(pal.glow, 0x90), 'ffffffff', lit, Alpha(pal.glow, 0x90) })
        elseif self.mOver then
            SetColors({ Alpha(pal.glow, 0xe0), Alpha(pal.glow, 0x50), 'ffffffff', lit, Alpha(pal.glow, 0x60) })
        elseif on then
            SetColors({ Alpha(pal.glow, 0x60), Alpha(pal.glow, 0x2e), 'ff' .. pal.core, lit, Alpha(pal.glow, 0) })
        elseif toggle or self.mIdle then
            SetColors({ Alpha(pal.dim, 0x20), Alpha(pal.dim, 0x06), 'ff' .. pal.off, lit, Alpha(pal.glow, 0) })
        else
            SetColors({ Alpha(pal.dim, 0x48), Alpha(pal.dim, 0x1c), 'ff' .. pal.text, lit, Alpha(pal.glow, 0) })
        end
    end
    b.SetOn = function(self, on)
        self.mOn = on and true or false
        self:Restyle()
    end
    b.SetIdle = function(self, idle)
        if idle ~= self.mIdle then
            self.mIdle = idle
            self:Restyle()
        end
    end
    b.HandleEvent = function(self, event)
        if event.Type == 'MouseEnter' then
            self.mOver = true
            self:Restyle()
            PlaySound(Sound({ Cue = 'UI_Menu_Rollover_Sml', Bank = 'Interface' }))
        elseif event.Type == 'MouseExit' then
            self.mOver = false
            self.mDown = false
            self:Restyle()
        -- a quick second click comes as a double click: it is a click too (pause and play, the eye, the pin)
        elseif (event.Type == 'ButtonPress' or event.Type == 'ButtonDClick') and event.Modifiers.Left then
            self.mDown = true
            PlaySound(Sound({ Cue = 'UI_Menu_MouseDown_Sml', Bank = 'Interface' }))
            if self.OnClick then
                self:OnClick()
            end
            self:Restyle()
            return true
        elseif event.Type == 'ButtonRelease' then
            self.mDown = false
            self:Restyle()
            return true
        end
        return false
    end
    if tip then
        Tooltip.AddControlTooltip(b, { text = LOC(tip), body = '' })
    end
    return b
end

--- Creates a button that has a sign for a label
---@param parent Control
---@param name 'prev' | 'next' | 'play' | 'pin' | 'eye'
---@param width number in interface units
---@param tip? UnlocalizedString
---@return UIReplayTimelineButton
function SignButton(parent, name, width, tip)
    local look = SignButtons[name]
    local b = Button(parent, 26, tip, look.toggle or false, function(self, color)
        Tint(self.mSign, color)
    end)
    b.Width:Set(function() return Scale(width) end)
    b.mSign = Sign(b, look.sign, 20, 'ffffffff', 4)
    LayoutHelpers.AtHorizontalCenterIn(b.mSign, b)
    OnButton(b.mSign, b)
    local Restyle = b.Restyle
    b.Restyle = function(self)
        self.mSign:SetSign(self.mOn and look.on or look.sign)
        Restyle(self)
    end
    b:Restyle()
    return b
end

--- Creates a button with a label, as wide as it. With `sign` it has a sign after the label, in `mSign`
---@param parent Control
---@param label UnlocalizedString
---@param tip? UnlocalizedString
---@param sign? string
---@return UIReplayTimelineButton
function TextButton(parent, label, tip, sign)
    local b = Button(parent, 26, tip, false, function(self, color)
        self.mLabel:SetColor(color)
        if self.mSign then
            Tint(self.mSign, color)
        end
    end)
    b.mLabel = Text(b, label, 12, Palette().text)
    b.mLabel.Left:Set(function() return b.Left() + Scale(12) end)
    OnButton(b.mLabel, b)
    if sign then
        b.mSign = Sign(b, sign, 20, 'ffffffff', 4)
        b.mSign.Left:Set(function() return b.Right() - Scale(7) - b.mSign.Width() end)
        OnButton(b.mSign, b)
    end
    b.Width:Set(function() return b.mLabel.Width() + Scale(sign and 42 or 24) end)
    b:Restyle()
    return b
end

--- Creates a filter's button: a sign, a label, and a count after it (`mCount`) when `counted`. It is as wide as they need
---@param parent Control
---@param sign? string
---@param label UnlocalizedString
---@param tip? UnlocalizedString
---@param counted? boolean defaults to `false`
---@return UIReplayTimelineButton
function Chip(parent, sign, label, tip, counted)
    local b = Button(parent, 24, tip, true, function(self, color)
        local pal = Palette()
        local lit = self.mOn or self.mOver
        self.mLabel:SetColor(color)
        if self.mCount then
            self.mCount:SetColor('ff' .. (lit and pal.glow or pal.off))
        end
        if self.mSign then
            if self.mSign.mGame then
                self.mSign:SetAlpha(lit and 1 or 0.4)
            else
                Tint(self.mSign, 'ff' .. (lit and pal.glow or pal.off))
            end
        end
    end)
    local left = sign and 29 or 12
    if sign then
        b.mSign = Sign(b, sign, 20, 'ffffffff', 4)
        b.mSign.Left:Set(function() return b.Left() + Scale(6) end)
        OnButton(b.mSign, b)
    end
    b.mLabel = Text(b, label, 12, Palette().text)
    b.mLabel.Left:Set(function() return b.Left() + Scale(left) end)
    OnButton(b.mLabel, b)
    if counted then
        b.mCount = Text(b, '0', 12, Palette().glow)
        b.mCount.Left:Set(function() return b.mLabel.Right() + Scale(8) end)
        OnButton(b.mCount, b)
    end
    b.Width:Set(function()
        return b.mLabel.Width() + Scale(left + 11) + (counted and b.mCount.Width() + Scale(8) or 0)
    end)
    b:Restyle()
    return b
end
