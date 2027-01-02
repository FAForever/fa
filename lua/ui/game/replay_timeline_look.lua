-- The look of the replay timeline: its panels, buttons, signs, groove and knob. The frames, the buttons' faces, the groove
-- and the knob are the game's own textures, in the four faction skins, so the bar looks like the panels beside it.
-- replay_timeline.lua decides what is shown and what a click does, this file only how it looks
--
-- The signs, the lanes and the lights are textures of the timeline's own. They are white and get their colour here
-- (`Tint`), so one set serves all skins. scripts/generate-replay-timeline-textures.py draws them, at twice their size in
-- the interface. docs/development/classic-ui.md has the rules

local LayoutHelpers = import('/lua/maui/layouthelpers.lua')
local UIUtil = import('/lua/ui/uiutil.lua')
local Bitmap = import('/lua/maui/bitmap.lua').Bitmap
local Group = import('/lua/maui/group.lua').Group
local NinePatch = import('/lua/ui/controls/ninepatch.lua')
local LazyVar = import('/lua/lazyvar.lua').Create
local Prefs = import('/lua/user/prefs.lua')
local Tooltip = import('/lua/ui/game/tooltip.lua')

local Scale = LayoutHelpers.ScaleNumber
local SkinnableFile = UIUtil.SkinnableFile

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
---@field OnRightClick? fun(self: UIReplayTimelineButton)

---@class UIReplayTimelineTip
---@field text UnlocalizedString    # the title
---@field body? UnlocalizedString   # the description

---@class UIReplayTimelinePicture : Bitmap
---@field mAlpha number         # 0 to 1, what `Fade` counts from
---@field mPicture string
---@field mGame? boolean       # one of the game's own pictures, which keeps its colours

---@class UIReplayTimelinePalette
---@field core string           # the brightest: the playhead
---@field glow string           # the skin's light: what was played, the wave, the signs on the buttons
---@field dim string            # thin lines
---@field text string           # labels
---@field soft string           # counts, details and the time grid
---@field off string            # the label of what is switched off
---@field fill string           # behind small numbers
---@field shade number          # 0 to 255, how much a panel darkens what is behind it, on top of its texture's own fill

-- Read off the skins' own textures (panel_brd, construct-sm_btn, menu-btns), as skins.lua has no colours for these. Six
-- hex digits, `Alpha` adds the rest. The fills of the skins' panels let through very different amounts of the map, so
-- `shade` brings all four to about the same
---@type table<string, UIReplayTimelinePalette>
local Palettes = {
    uef = { core = 'e7f3ef', glow = '8fdde2', dim = '738e94', text = 'e3f1f1', soft = 'a3bcc0', off = '78898e', fill = '05080a', shade = 0x3e },
    cybran = { core = 'ffd9b0', glow = 'ff8a45', dim = 'ad5040', text = 'fae3d6', soft = 'cfa08c', off = '94706a', fill = '0a0505', shade = 0x82 },
    aeon = { core = 'f0ffd0', glow = 'a5fb84', dim = '6baa4a', text = 'e6f4dc', soft = 'a9c79d', off = '758a6b', fill = '060a05', shade = 0x77 },
    seraphim = { core = 'fff6c8', glow = 'ffd23a', dim = 'b09a50', text = 'f7f0d8', soft = 'c8bb92', off = '8d825f', fill = '0a0905', shade = 0x92 },
}

-- How long a button takes to change its colours
local FadeSeconds = 0.14

-- The signs that are the game's own pictures, in the skin's version where it has one. Players know them, so they keep
-- their colours. `uv` leaves out the empty rim around the picture, so all look equally large
local GameSigns = {
    -- the ring of the construction panel's experimental button
    experimental = { file = '/game/construct-tech_btn/t4_btn_up.dds', uv = { 0.19, 0.19, 0.81, 0.81 } },
    tech2 = { file = '/game/construct-tech_btn/t2_btn_up.dds', uv = { 0.19, 0.19, 0.81, 0.81 } },
    tech3 = { file = '/game/construct-tech_btn/t3_btn_up.dds', uv = { 0.19, 0.19, 0.81, 0.81 } },
    skull = { file = '/game/unit-over/icon-skull_bmp.dds', uv = { 0.08, 0.08, 0.92, 0.92 } },
    -- the one of the waypoints, as the order button has a ring around its sign
    nuke = { file = '/game/waypoints/nuke_btn_up.dds', uv = { 0.1, 0.1, 0.9, 0.9 } },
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

--- Creates a text in the skin's body font, with the drop shadow the score panel's texts have
---@param parent Control
---@param text UnlocalizedString
---@param size number
---@param color string six hex digits
---@param depth? number above the parent, defaults to `4`
---@return Text
function Text(parent, text, size, color, depth)
    local t = UIUtil.CreateText(parent, text, size, UIUtil.bodyFont, true)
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

--- Creates the icon of a faction we have no picture of our own for, such as Nomads: its cut-out icon on a square in the
--- army's colour
---@param parent Control
---@param faction? number counts from 0
---@param color Color eight hex digits
---@param depth number above the parent
---@return Bitmap? # nil when the faction is not known or has no icon
local function CustomFactionIcon(parent, faction, color, depth)
    local ok, file = pcall(UIUtil.GetFactionIcon, faction)
    if not (ok and file) then
        return nil
    end
    local square = Rect(parent, color, depth)
    square.Width:Set(function() return Scale(16) end)
    square.Height:Set(function() return Scale(16) end)
    local icon = Bitmap(square, UIUtil.SkinnableFile(file))
    icon:DisableHitTest()
    LayoutHelpers.FillParent(icon, square)
    icon.Depth:Set(function() return square.Depth() + 1 end)
    return square
end

--- Creates a faction's icon in a colour, 20 units square. At a UI scale of 100% it is drawn pixel for pixel
---@param parent Control
---@param faction? number counts from 0; without one it is a dot
---@param color Color eight hex digits
---@param depth? number above the parent, defaults to `1`
---@return UIReplayTimelinePicture | Bitmap
function FactionIcon(parent, faction, color, depth)
    local name = Factions[faction or -1]
    local custom = not name and CustomFactionIcon(parent, faction, color, depth or 1)
    if custom then
        return custom
    end
    if name and LayoutHelpers.GetPixelScaleFactor() <= 1 then
        name = name .. '-small'
    end
    local icon = Picture(parent, name or 'dot', color, depth)
    icon.Width:Set(function() return Scale(name and 20 or 8) end)
    icon.Height:Set(function() return Scale(name and 20 or 8) end)
    return icon
end

--- Puts one of the game's borders around a control: nine textures, named `_brd_*`
---@param control Control
---@param path FileName without `_brd_*`
---@param corner number how far a corner reaches out of the patch it is put around, in interface units
---@param reach number how far the frame reaches out of the control, in interface units
local function Border(control, path, corner, reach)
    local function File(part)
        return SkinnableFile(path .. '_brd_' .. part .. '.dds')
    end
    local patch = NinePatch.NinePatch(control, File('m'), File('ul'), File('ur'), File('ll'), File('lr'), File('vert_l'),
        File('vert_r'), File('horz_um'), File('lm'))
    patch:Surround(control, corner - reach, corner - reach)
    patch.Depth:Set(control.Depth)
end

--- Darkens what is behind a control, except at its corners, as the skins' frames cut or round them
---@param control Control
---@param color Color
---@param cut number in interface units
local function Shade(control, color, cut)
    local function Part(left, right, inset)
        local part = Rect(control, color, -1)
        part.mAlpha = tonumber(string.sub(color, 1, 2), 16) / 255
        part.Left:Set(left)
        part.Width:Set(function() return math.max(0, right() - left()) end)
        part.Top:Set(function() return control.Top() + Scale(inset) end)
        part.Height:Set(function() return math.max(0, control.Height() - 2 * Scale(inset)) end)
    end
    local function InnerLeft() return control.Left() + Scale(cut) end
    local function InnerRight() return control.Right() - Scale(cut) end
    Part(InnerLeft, InnerRight, 0)
    Part(control.Left, InnerLeft, cut)
    Part(InnerRight, control.Right, cut)
end

--- Puts the skin's panel behind a control. The map shows through it, as through the panels beside it. Rows of small text
--- and graphs need more: put a `Backing` behind those
---@param control Control
function Panel(control)
    Shade(control, Alpha('000000', Palette().shade), 6)
    -- a corner is 24 units, with 2 of them empty
    Border(control, '/game/panel/panel', 24, 2)
end

--- Creates a dark area for small text or a graph on a panel, so they can be read over bright terrain. The caller gives it a
--- place and a size
---@param parent Control
---@return Bitmap
function Backing(parent)
    local backing = Rect(parent, '68000000', 0)
    backing.mAlpha = 0x68 / 255
    return backing
end

--- Puts the skin's drop-down box behind a control, for what lies over the panel
---@param control Control
function Box(control)
    LayoutHelpers.FillParent(Rect(control, 'd0000000', 0), control)
    Border(control, '/game/chat_brd/drop-box', 16, 3)
end

--- Stretches a texture over a control without stretching its ends: a left end, a middle and a right end cut out of it
---@param control Control
---@param width number of the texture, in its pixels
---@param cap number width of an end, in its pixels
---@param out number how far the texture reaches out of the control, in interface units
---@param depth number above the control
---@return fun(file: FileName) SetFile
local function Stretch(control, width, cap, out, depth)
    local parts = {}
    local cuts = { 0, cap / width, 1 - cap / width, 1 }
    local edges = {
        function() return control.Left() - Scale(out) end,
        function() return control.Left() - Scale(out) + Scale(cap) end,
        function() return control.Right() + Scale(out) - Scale(cap) end,
        function() return control.Right() + Scale(out) end,
    }
    for index = 1, 3 do
        local i = index
        local part = Bitmap(control)
        part:DisableHitTest()
        part.Depth:Set(function() return control.Depth() + depth end)
        part.Left:Set(edges[i])
        part.Width:Set(function() return math.max(0, edges[i + 1]() - edges[i]()) end)
        part.Top:Set(function() return control.Top() - Scale(out) end)
        part.Height:Set(function() return control.Height() + 2 * Scale(out) end)
        parts[i] = part
    end
    local shown = false
    return function(file)
        if file == shown then
            return
        end
        shown = file
        for index, part in parts do
            part:SetTexture(SkinnableFile(file))
            part:SetUV(cuts[index], 0, cuts[index + 1], 1)
        end
    end
end

--- The channel the played part runs in, the back of the economy panel's bars
---@param control Control
function Groove(control)
    Stretch(control, 160, 8, 0, 0)('/game/resource-bars/mini-energy-bar-back_bmp.dds')
end

--- The knob on the groove, the light the time panel's tabs have
---@param control Control
function Knob(control)
    local light = Bitmap(control, SkinnableFile('/dialogs/time-units-tabs/energy_bmp.dds'))
    light:DisableHitTest()
    LayoutHelpers.AtCenterIn(light, control)
    light.Depth:Set(control.Depth)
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

-- The face of the construction panel's queue buttons. Its texture is 28 units high and has an empty rim
local ButtonFace = '/game/construct-sm_horiz_btn/que_btn_'

--- Creates what every button is: the face of the construction panel's flat buttons, darker in its middle so that a label
--- can be read on it. `Recolor` gets the label's and the sign's colour, `OnClick` is called on a left click
---@param parent Control
---@param tip? UIReplayTimelineTip
---@param toggle boolean whether the button is a switch, which looks switched off when it is not on
---@param Recolor fun(self: UIReplayTimelineButton, label: Color, sign: Color)
---@return UIReplayTimelineButton
local function Button(parent, tip, toggle, Recolor)
    local b = Group(parent)
    b.Height:Set(function() return Scale(26) end)
    b.Depth:Set(function() return parent.Depth() + 6 end)
    b.mOn = false
    b.mOver = false
    b.mDown = false
    b.mIdle = false
    b.mShift = LazyVar(0)

    local SetFace = Stretch(b, 60, 12, 1, 0)
    local shade = Rect(b, '00000000', 1)
    LayoutHelpers.FillParentFixedBorder(shade, b, 3)

    local SetColors = Fading(b, function(colors)
        shade:SetSolidColor(colors[1])
        Recolor(b, colors[2], colors[3])
    end)

    b.Restyle = function(self)
        local pal = Palette()
        self.mShift:Set(self.mDown and 1 or 0)
        if self.mDown then
            SetFace(ButtonFace .. 'over.dds')
            SetColors({ '20000000', 'ffffffff', 'ffffffff' })
        elseif self.mOver then
            SetFace(ButtonFace .. 'over.dds')
            SetColors({ '78000000', 'ffffffff', 'ffffffff' })
        elseif (toggle and not self.mOn) or self.mIdle then
            SetFace(ButtonFace .. 'dis.dds')
            SetColors({ '60000000', 'ff' .. pal.off, 'ff' .. pal.off })
        else
            SetFace(ButtonFace .. 'up.dds')
            SetColors({ '90000000', 'ff' .. pal.text, 'ff' .. pal.glow })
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
        elseif event.Type == 'ButtonPress' and event.Modifiers.Right and self.OnRightClick then
            PlaySound(Sound({ Cue = 'UI_Menu_MouseDown_Sml', Bank = 'Interface' }))
            self:OnRightClick()
            return true
        elseif event.Type == 'ButtonRelease' then
            self.mDown = false
            self:Restyle()
            return true
        end
        return false
    end
    if tip then
        Tooltip.AddControlTooltip(b, { text = LOC(tip.text), body = tip.body and LOC(tip.body) or '' })
    end
    return b
end

--- Creates a button that has a sign for a label
---@param parent Control
---@param name 'prev' | 'next' | 'play' | 'pin' | 'eye'
---@param width number in interface units
---@param tip? UIReplayTimelineTip
---@return UIReplayTimelineButton
function SignButton(parent, name, width, tip)
    local look = SignButtons[name]
    local b = Button(parent, tip, look.toggle or false, function(self, _, color)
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

--- Creates a button with a label, as wide as it
---@param parent Control
---@param label UnlocalizedString
---@param tip? UIReplayTimelineTip
---@return UIReplayTimelineButton
function TextButton(parent, label, tip)
    local b = Button(parent, tip, false, function(self, color)
        self.mLabel:SetColor(color)
    end)
    b.mLabel = Text(b, label, 12, Palette().text)
    b.mLabel.Left:Set(function() return b.Left() + Scale(12) end)
    OnButton(b.mLabel, b)
    b.Width:Set(function() return b.mLabel.Width() + Scale(24) end)
    b:Restyle()
    return b
end

--- Creates the tab that peeks out under a panel, with a label and an arrow. It is on while what it opens stays open. The
--- caller gives it a place and a size
---@param parent Control
---@param label UnlocalizedString
---@param tip? UIReplayTimelineTip
---@return UIReplayTimelineButton
function Tab(parent, label, tip)
    local b = Group(parent)
    b.Depth:Set(function() return parent.Depth() + 1 end)
    b.mOn = false
    b.mOver = false
    local fill = Rect(b, 'c0000000', 0)
    LayoutHelpers.FillParent(fill, b)
    -- its own border: the panel's edge is the fourth side
    local lines = {}
    for index = 1, 3 do
        lines[index] = Rect(b, 'ffffffff', 1)
    end
    for index = 1, 2 do
        local line = lines[index]
        line.Left:Set(index == 1 and b.Left or function() return b.Right() - Scale(1) end)
        line.Top:Set(b.Top)
        line.Width:Set(function() return Scale(1) end)
        line.Height:Set(b.Height)
    end
    lines[3].Left:Set(b.Left)
    lines[3].Top:Set(function() return b.Bottom() - Scale(1) end)
    lines[3].Width:Set(b.Width)
    lines[3].Height:Set(function() return Scale(1) end)

    b.mLabel = Text(b, label, 11, Palette().text)
    b.mSign = Sign(b, 'up', 16, 'ffffffff', 4)
    b.mLabel.Left:Set(function()
        return math.floor(b.Left() + (b.Width() - b.mLabel.Width() - Scale(2) - b.mSign.Width()) / 2)
    end)
    b.mSign.Left:Set(function() return b.mLabel.Right() + Scale(2) end)
    LayoutHelpers.AtVerticalCenterIn(b.mLabel, b)
    LayoutHelpers.AtVerticalCenterIn(b.mSign, b)

    b.Restyle = function(self)
        local pal = Palette()
        local lit = self.mOn or self.mOver
        fill:SetSolidColor(self.mOn and Alpha(pal.glow, 0x50) or self.mOver and Alpha(pal.glow, 0x30) or 'c0000000')
        for _, line in lines do
            line:SetSolidColor('ff' .. (lit and pal.glow or pal.dim))
        end
        self.mLabel:SetColor(lit and 'ffffffff' or 'ff' .. pal.text)
        Tint(self.mSign, lit and 'ffffffff' or 'ff' .. pal.glow)
    end
    b.SetOn = function(self, on)
        self.mOn = on and true or false
        self:Restyle()
    end
    b.HandleEvent = function(self, event)
        if event.Type == 'MouseEnter' then
            self.mOver = true
            self:Restyle()
            PlaySound(Sound({ Cue = 'UI_Menu_Rollover_Sml', Bank = 'Interface' }))
        elseif event.Type == 'MouseExit' then
            self.mOver = false
            self:Restyle()
        elseif (event.Type == 'ButtonPress' or event.Type == 'ButtonDClick') and event.Modifiers.Left then
            PlaySound(Sound({ Cue = 'UI_Menu_MouseDown_Sml', Bank = 'Interface' }))
            if self.OnClick then
                self:OnClick()
            end
            return true
        end
        return false
    end
    if tip then
        Tooltip.AddControlTooltip(b, { text = LOC(tip.text), body = tip.body and LOC(tip.body) or '' })
    end
    b:Restyle()
    return b
end

--- Creates the arrow tab at the screen's bottom edge that stands for a hidden panel: the one at the top edge, upside down
---@param parent Control
---@return Bitmap
function EdgeArrow(parent)
    local arrow = Bitmap(parent)
    local function SetFile(state)
        arrow:SetTexture(UIUtil.UIFile('/game/tab-t-btn/tab-open_btn_' .. state .. '.dds'))
        arrow:SetUV(0, 1, 1, 0)
    end
    SetFile('up')
    arrow.Width:Set(function() return Scale(28) end)
    arrow.Height:Set(function() return Scale(20) end)
    arrow.HandleEvent = function(self, event)
        if event.Type == 'MouseEnter' then
            SetFile('over')
        elseif event.Type == 'MouseExit' then
            SetFile('up')
        end
        return false
    end
    return arrow
end

--- Creates a filter's button: a sign, a label, and a count after it (`mCount`) when `counted`. It is as wide as they need
---@param parent Control
---@param sign? string
---@param label UnlocalizedString
---@param tip? UIReplayTimelineTip
---@param counted? boolean defaults to `false`
---@return UIReplayTimelineButton
function Chip(parent, sign, label, tip, counted)
    local b = Button(parent, tip, true, function(self, color)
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
