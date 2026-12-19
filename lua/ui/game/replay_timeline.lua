-- The replay viewer's timeline. A slim bar at the bottom of the screen: the previous and next key moment, play and
-- pause, the time, the groove with the replay's key moments as small marks, its length, the eye (show or hide what is
-- still to come) and Events. Resting the mouse on the bar for 0.7 s opens the events view, which grows upward from it:
-- a lane for each player with the moments on it, filters, and the armies' value over time; leaving the bar closes it
-- again, and Events keeps it open. A click on a moment goes there five seconds early. A status strip shows above the
-- bar while the replay moves to a chosen time; the engine does the moving (ReplaySeek) behind this session, so the
-- view, this UI and this file all stay. Ctrl-T hides the bar or shows it again.
--
-- The moments come from replay_events.lua. Sizes are in interface units (scaled with UI Scale), with the faction's
-- light. The glass frame, buttons, chips, groove and knob are drawn by the faf-re engine's own interface files (/scfa/)
-- when the engine has them; without them the bar draws them as plain rectangles.

local UIUtil = import('/lua/ui/uiutil.lua')
local LayoutHelpers = import('/lua/maui/layouthelpers.lua')
local Bitmap = import('/lua/maui/bitmap.lua').Bitmap
local Group = import('/lua/maui/group.lua').Group
local FlatPanel = import('/lua/ui/controls/flat_panel.lua')
local FlatProgress = import('/lua/ui/controls/flat_progress.lua').FlatProgress
local FlatTextButton = import('/lua/ui/controls/flat_text_button.lua').FlatTextButton
local Scrubber = import('/lua/ui/game/replay_scrubber.lua').Scrubber
local Events = import('/lua/ui/game/replay_events.lua')

--- A module of the faf-re engine's own interface files, or nil when this engine doesn't have it.
local function EngineModule(path)
    if not DiskGetFileInfo(path) then
        return nil
    end
    local ok, module = pcall(import, path)
    return ok and module or nil
end

-- the engine's glass frames; any error there leaves the plain look
local EngineFrame = EngineModule('/scfa/modules/lua/ui/remaster/frame.lua')
local Frame = {
    Has = function(name, skin)
        local ok, has = pcall(function() return EngineFrame and EngineFrame.Has(name, skin) end)
        return ok and has or false
    end,
    Attach = function(control, name, skin, depth)
        local ok, frame = pcall(function() return EngineFrame and EngineFrame.Attach(control, name, skin, depth) end)
        return ok and frame or nil
    end,
}
local Remaster = EngineModule('/scfa/modules/lua/ui/remaster/remaster.lua')

local Scale = LayoutHelpers.ScaleNumber

-- the bar's sizes, times and colours, in one table: Lua 5.0 allows a function 32 upvalues
local K = {}
K.BarWidth = 986
K.SlimHeight = 38
K.BarBottom = 8
K.BarDepth = 9500
K.GrooveLeft = 134     -- from the bar's left
K.GrooveRight = 135    -- from the bar's right
K.Lane = 22
K.TeamGap = 6         -- between one team's lanes and the next's
K.ViewTop = 37         -- the filters' row, above the first lane
K.ViewBottom = 13      -- below the last lane, the time labels
K.Graph = 78
K.Marker = 19
K.MarkerJoin = 20      -- markers of one lane closer than this (units) share one tile
K.RestSeconds = 0.7
K.RestStill = 8
K.LeaveSeconds = 0.45
K.GrowSeconds = 0.18
K.EarlyTicks = 50      -- a click on a moment goes this much before it
K.FadeSeconds = 0.12
K.KeyframeRefreshSeconds = 1
K.BoldFont = 'Arial Bold' -- labels, names and times
if Remaster then
    local ok, font = pcall(Remaster.BoldFont)
    if ok and font then
        K.BoldFont = font
    end
end
K.ToggleKey = 'Ctrl-T'

-- The light of each faction.
K.Palettes = {
    uef = { core = 'f2fdff', glow = '8ed3de', dim = '6a98a2', tint = '0a161b', text = 'cfe6ea', soft = '8fb4bc', arrow = 'c9f6ff' },
    cybran = { core = 'ffb9ac', glow = 'ff2a1c', dim = 'a8382e', tint = '180909', text = 'f0d6d2', soft = 'c08c86', arrow = 'ffb238' },
    aeon = { core = 'f0ffd0', glow = '86e62a', dim = '6f9c46', tint = '0b170b', text = 'dcecd2', soft = '9bb98a', arrow = 'c4ff4a' },
    seraphim = { core = 'fff8da', glow = 'eebf3a', dim = 'a88f4a', tint = '17130b', text = 'efe6cc', soft = 'bcae83', arrow = 'ffcb45' },
}
K.Teams = { 'ff5cc0ff', 'ffffa24a', 'ffb07cff', 'ff7cffb0' }
K.Bad = 'ffff4a3c'

-- The design's pictures (kit.js, replay.js), on a 48 unit grid.
K.Icons = {
    prev = '<path d="M40 9V39L20 24Z" fill="currentColor"/><path d="M11 9L5 16V32L11 39L17 32V16Z" fill="currentColor"/>',
    next = '<path d="M8 9V39L28 24Z" fill="currentColor"/><path d="M37 9L43 16V32L37 39L31 32V16Z" fill="currentColor"/>',
    play = '<path d="M14 8V40L39 24Z" fill="currentColor"/>',
    pause = '<rect x="13" y="11" width="8" height="26" fill="currentColor"/><rect x="27" y="11" width="8" height="26" fill="currentColor"/>',
    eye = '<path d="M3 24C12 10 36 10 45 24C36 38 12 38 3 24Z" fill="none" stroke="currentColor" stroke-width="3.4"/><circle cx="24" cy="24" r="6.5" fill="currentColor"/>',
    eyeOff = '<path d="M3 24C12 10 36 10 45 24C36 38 12 38 3 24Z" fill="none" stroke="currentColor" stroke-width="3.4"/><circle cx="24" cy="24" r="6.5" fill="currentColor"/><path d="M8 41L40 7" fill="none" stroke="currentColor" stroke-width="4"/>',
    up = '<path d="M9 32L24 17L39 32" fill="none" stroke="currentColor" stroke-width="5.5"/>',
    down = '<path d="M9 16L24 31L39 16" fill="none" stroke="currentColor" stroke-width="5.5"/>',
    acu = '<path d="M18 4H30L35 8L37 17L43 23V33H36.5L35 26L32.5 21.5L31.5 27L35.5 37L36.5 44H27.5L26.5 33L24 26.5L21.5 33L20.5 44H11.5L12.5 37L16.5 27L15.5 21.5L13 26L11.5 33H5V23L11 17L13 8Z" fill="currentColor"/>',
    exp = '<path d="M24 3L33 9V20L44 26V38L24 45L4 38V26L15 20V9Z" fill="none" stroke="currentColor" stroke-width="3.6"/><circle cx="24" cy="27" r="7" fill="currentColor"/>',
    cross = '<path d="M6 6L42 42M42 6L6 42" fill="none" stroke="currentColor" stroke-width="7"/>',
    graph = '<path d="M5 40H44M7 33L18 20L27 27L42 9" fill="none" stroke="currentColor" stroke-width="4"/>',
    diamond = '<path d="M24 3L45 24L24 45L3 24Z" fill="currentColor" stroke="#05090b" stroke-width="4"/>',
    shapes = '<path d="M6 40L16 12H32L42 40Z" fill="none" stroke="currentColor" stroke-width="4"/><path d="M18 30H30" stroke="currentColor" stroke-width="4"/>',
}
K.Kinds = {
    { key = 'x', title = "Experimentals", glyph = 'exp' },
    { key = 'c', title = "Commanders lost", glyph = 'acu' },
}
K.Rank = { c = 3, x = 2, k = 1 }

local bar = false
local status = false
local watcher = false
local hidden = false

local function Skin()
    return UIUtil.GetCurrentSkinName and UIUtil.GetCurrentSkinName() or 'uef'
end

local function Palette()
    return K.Palettes[Skin()] or K.Palettes.uef
end

local function Alpha(color, alpha)
    return string.format('%02x', alpha) .. color
end

local function FormatTicks(ticks)
    local seconds = math.floor(math.max(ticks or 0, 0) / 10)
    local hours = math.floor(seconds / 3600)
    local minutes = math.floor(math.mod(seconds, 3600) / 60)
    if hours > 0 then
        return string.format("%d:%02d:%02d", hours, minutes, math.mod(seconds, 60))
    end
    return string.format("%02d:%02d", minutes, math.mod(seconds, 60))
end

local function IconPath(name, px, color)
    local icon = rawget(_G, 'ScfaUi_Icon')
    return icon and K.Icons[name] and icon(K.Icons[name], px, 'ff' .. color, 1, 48) or nil
end

local function Rect(parent, color, depth)
    local r = Bitmap(parent)
    r:SetSolidColor(color)
    r:DisableHitTest()
    r.Depth:Set(function() return parent.Depth() + (depth or 1) end)
    return r
end

local function Glyph(parent, name, size, color, depth)
    local px = Scale(size)
    local b = Bitmap(parent)
    b:DisableHitTest()
    b.Width:Set(px)
    b.Height:Set(px)
    b.Depth:Set(function() return parent.Depth() + (depth or 3) end)
    b.SetIcon = function(self, iconName, iconColor)
        if self.mName == iconName and self.mColor == iconColor then
            return
        end
        self.mName = iconName
        self.mColor = iconColor
        local path = IconPath(iconName, px, iconColor)
        if path then
            self:SetTexture(path)
        else
            self:SetSolidColor('00000000')
        end
        self.Width:Set(px)
        self.Height:Set(px)
    end
    b:SetIcon(name, color)
    return b
end

-- K.BoldFont for labels, names and times, as the design's bold face.
local function Text(parent, text, size, color, depth, bold)
    local t = UIUtil.CreateText(parent, text, size, bold and K.BoldFont or UIUtil.bodyFont)
    t:SetColor('ff' .. color)
    t:DisableHitTest()
    t.Depth:Set(function() return parent.Depth() + (depth or 4) end)
    return t
end

-- The light tube: a bright core in a soft glow, along one edge of `box`.
local function Tube(parent, box, side, pal, depth)
    local glow = Rect(parent, Alpha(pal.glow, 0x50), depth)
    local core = Rect(parent, Alpha(pal.core, 0xe0), (depth or 1) + 1)
    local function Place(line, thick)
        if side == 'top' or side == 'bottom' then
            line.Left:Set(box.Left)
            line.Right:Set(box.Right)
            line.Height:Set(function() return Scale(thick) end)
            line.Width:Set(function() return line.Right() - line.Left() end)
            local edge = side == 'top' and box.Top or box.Bottom
            line.Top:Set(function() return math.floor(edge() - line.Height() / 2) end)
        else
            line.Top:Set(box.Top)
            line.Bottom:Set(box.Bottom)
            line.Width:Set(function() return Scale(thick) end)
            line.Height:Set(function() return line.Bottom() - line.Top() end)
            local edge = side == 'left' and box.Left or box.Right
            line.Left:Set(function() return math.floor(edge() - line.Width() / 2) end)
        end
    end
    Place(glow, 4)
    Place(core, 1.5)
    return { glow = glow, core = core }
end

-- A small framed button with an icon or a label. `OnClick` is called on a left click. A chip (a filter) has its
-- picture before its label and a count after it.
local function Button(parent, width, icon, label, tip, chip)
    local pal = Palette()
    local b = Group(parent)
    b.Width:Set(function() return Scale(width) end)
    b.Height:Set(function() return Scale(chip and 21 or 22) end)
    b.Depth:Set(function() return parent.Depth() + 6 end)
    local style = chip and 'chip_' or 'btn_'
    local frame = Frame.Attach(b, style .. 'off', Skin(), 1)
    local face = Rect(b, frame and '00000000' or Alpha('04080a', 0x99), 1)
    LayoutHelpers.FillParent(face, b)
    local rims = {}
    for _, side in frame and {} or { 'top', 'bottom', 'left', 'right' } do
        local r = Rect(b, Alpha(pal.dim, 0x99), 2)
        if side == 'top' or side == 'bottom' then
            r.Left:Set(b.Left)
            r.Right:Set(b.Right)
            r.Width:Set(function() return r.Right() - r.Left() end)
            r.Height:Set(1)
            if side == 'top' then r.Top:Set(b.Top) else r.Top:Set(function() return b.Bottom() - 1 end) end
        else
            r.Top:Set(b.Top)
            r.Bottom:Set(b.Bottom)
            r.Height:Set(function() return r.Bottom() - r.Top() end)
            r.Width:Set(1)
            if side == 'left' then r.Left:Set(b.Left) else r.Left:Set(function() return b.Right() - 1 end) end
        end
        table.insert(rims, r)
    end
    if chip then
        b.mIcon = Glyph(b, icon, 14, 'ffffff')
        LayoutHelpers.AtLeftIn(b.mIcon, b, 6)
        LayoutHelpers.AtVerticalCenterIn(b.mIcon, b)
        b.mLabel = Text(b, label, 10, pal.text, nil, true)
        LayoutHelpers.AtLeftIn(b.mLabel, b, 24)
        LayoutHelpers.AtVerticalCenterIn(b.mLabel, b)
    elseif icon then
        b.mIcon = Glyph(b, icon, 14, pal.arrow)
        LayoutHelpers.AtCenterIn(b.mIcon, b)
    end
    if label and not chip then
        b.mLabel = Text(b, label, 10, pal.text, nil, true)
        LayoutHelpers.AtLeftIn(b.mLabel, b, 6)
        LayoutHelpers.AtVerticalCenterIn(b.mLabel, b)
        b.mArrow = Glyph(b, 'up', 10, pal.arrow)
        LayoutHelpers.AtRightIn(b.mArrow, b, 5)
        LayoutHelpers.AtVerticalCenterIn(b.mArrow, b)
    end
    b.mOn = false
    b.mOver = false
    b.Restyle = function(self)
        local p = Palette()
        if frame then
            frame:Set(style .. (self.mOn and 'on' or chip and 'off' or self.mOver and 'over' or 'off'))
        else
            face:SetSolidColor(self.mOn and Alpha(p.glow, 0x4c) or Alpha('04080a', 0x99))
        end
        if chip and self.mIcon then
            self.mIcon:SetIcon(self.mIcon.mName, self.mOn and 'ffffff' or p.soft)
        end
        for _, r in rims do
            r:SetSolidColor(self.mOver and 'ffffffff' or self.mOn and Alpha(p.core, 0xe6) or Alpha(p.dim, 0x99))
        end
        if self.mLabel then
            self.mLabel:SetColor(self.mOn and 'ffffffff' or 'ff' .. p.text)
        end
    end
    b.SetOn = function(self, on)
        self.mOn = on
        self:Restyle()
    end
    b.HandleEvent = function(self, event)
        if event.Type == 'MouseEnter' then
            self.mOver = true
            self:Restyle()
        elseif event.Type == 'MouseExit' then
            self.mOver = false
            self:Restyle()
        elseif event.Type == 'ButtonPress' and event.Modifiers.Left then
            if self.OnClick then
                self:OnClick()
            end
            return true
        end
        return false
    end
    if tip then
        import('/lua/ui/game/tooltip.lua').AddControlTooltip(b, { text = tip, body = '' })
    end
    return b
end

--- Moves the replay to a tick, either way, keeping the view.
function Seek(tick)
    ReplaySeek(math.floor(math.max(tick, 0)))
end

--- Before a new sim's first beat. Its units are new objects under the same ids, and FAF's ACU icons look units up
--- by id, so they would go on using the old ones; a change of focus army is what drops them.
function OnSimReplaced()
    import('/lua/ui/game/avatars.lua').FocusArmyChanged()
    import('/lua/ui/notify/notify.lua').KillAllWatchers()
end

--- Esc, before anything else it does: true when it stopped a move, or has to wait as the sim is being replaced.
function OnEscape()
    local progress = bar and ReplaySeekProgress()
    if not progress then
        return false
    end
    if not progress.restarting then
        ReplayCancelSeek()
    end
    return true
end

--- The hotkey: hides the bar or shows it again. In a replay with no bar, as after a reload of this file that failed
--- to load (see `__moduleinfo.OnReload` below), it builds the bar first.
function Toggle()
    if not bar and SessionIsReplay() then
        Create()
        return
    end
    hidden = not hidden
end

--- Keeps the events view open or lets it go, as the Events button does (the touch HUD's Time button). In a replay
--- with no bar it builds the bar first.
function TogglePinned()
    if not bar and SessionIsReplay() then
        Create()
    end
    if bar then
        local pin = not bar.mState.pinned
        bar.mSetOpen(pin, pin)
    end
end

-- The "Going to" panel above the bar while the replay moves: the bar's glass card with the faction's light, or the
-- flat panel without the design's pieces.
local function CreateStatus(parent, anchor)
    local glass = Frame.Has('card', Skin())
    local pal = Palette()
    local panel = FlatPanel.FlatPanel(parent, "ReplaySeekStatus", glass)
    LayoutHelpers.SetDimensions(panel, 340, 46)
    LayoutHelpers.AtHorizontalCenterIn(panel, parent)
    panel.Bottom:Set(function() return anchor.Top() - Scale(8) end)
    panel.Depth:Set(K.BarDepth + 20)
    if glass then
        Frame.Attach(panel, 'card', Skin(), 0)
    end

    local title = UIUtil.CreateText(panel, "", 13, UIUtil.bodyFont)
    title:SetColor(glass and 'ffffffff' or UIUtil.fontColor())
    LayoutHelpers.AtLeftTopIn(title, panel, 12, 8)
    title.Depth:Set(function() return panel.Depth() + 3 end)

    local cancel
    if glass then
        cancel = Button(panel, 58, nil, nil, nil)
        local label = Text(cancel, LOC("<LOC _Cancel>Cancel"), 10, pal.text)
        LayoutHelpers.AtCenterIn(label, cancel)
        cancel.mLabel = label
        cancel.Top:Set(function() return panel.Top() + Scale(5) end)
    else
        cancel = FlatTextButton(panel, LOC("<LOC _Cancel>Cancel"), 12)
        cancel.Top:Set(function() return panel.Top() + Scale(5) end)
    end
    LayoutHelpers.AtRightIn(cancel, panel, 6)
    cancel.Depth:Set(function() return panel.Depth() + 3 end)
    cancel.OnClick = function()
        ReplayCancelSeek()
    end

    local detail = UIUtil.CreateText(panel, "", 12, UIUtil.bodyFont)
    detail:SetColor(glass and 'ff' .. pal.core or UIUtil.highlightColor())
    detail.Right:Set(function() return cancel.Left() - Scale(6) end)
    detail.Top:Set(function() return panel.Top() + Scale(9) end)
    detail.Depth:Set(function() return panel.Depth() + 3 end)

    local progressLine
    if glass then
        -- a dim track with a lit fill; with no measure a lit block travels along it
        local track = Rect(panel, Alpha(pal.dim, 0x66), 3)
        LayoutHelpers.AtLeftIn(track, panel, 12)
        LayoutHelpers.AtRightIn(track, panel, 12)
        track.Width:Set(function() return track.Right() - track.Left() end)
        LayoutHelpers.SetHeight(track, 2)
        LayoutHelpers.AtBottomIn(track, panel, 10)
        local glow = Rect(panel, Alpha(pal.glow, 0x50), 4)
        local fill = Rect(panel, Alpha(pal.core, 0xf0), 5)
        glow.Top:Set(function() return track.Top() - Scale(1) end)
        glow.Height:Set(function() return track.Height() + Scale(2) end)
        fill.Top:Set(track.Top)
        fill.Height:Set(track.Height)
        local swept = 0
        local function Place(from, width)
            fill.Left:Set(math.floor(track.Left() + from))
            fill.Width:Set(math.max(0, math.floor(width)))
            glow.Left:Set(function() return fill.Left() end)
            glow.Width:Set(function() return fill.Width() end)
        end
        progressLine = {
            SetProgress = function(self, q)
                Place(0, track.Width() * math.min(1, math.max(0, q or 0)))
            end,
            Sweep = function(self, delta)
                swept = math.mod(swept + (delta or 0) / 1.5, 1)
                local block = track.Width() / 5
                Place((track.Width() - block) * swept, block)
            end,
        }
        progressLine:SetProgress(0)
    else
        progressLine = FlatProgress(panel)
        LayoutHelpers.AtLeftIn(progressLine, panel, 12)
        LayoutHelpers.AtRightIn(progressLine, panel, 12)
        LayoutHelpers.SetHeight(progressLine, 3)
        LayoutHelpers.AtBottomIn(progressLine, panel, 9)
        progressLine.Depth:Set(function() return panel.Depth() + 3 end)
    end

    panel.Update = function(self, progress, delta)
        local back = progress.targetTick < progress.currentTick
        if progress.restarting then
            title:SetText(LOCF("%s %s", back and "Going back to" or "Going to", FormatTicks(progress.targetTick)))
            detail:SetText("")
            progressLine:Sweep(delta)
            FlatPanel.SetVisible(cancel, false)
        else
            title:SetText(LOCF("%s %s", "Going to", FormatTicks(progress.targetTick)))
            detail:SetText(FormatTicks(progress.currentTick))
            progressLine:SetProgress(progress.progress)
            FlatPanel.SetVisible(cancel, true)
        end
    end

    panel:SetShown(false)
    return panel
end

-- The players, in the score's order, with their team (allies share one) and colour.
local function Players()
    local players = {}
    local armies = GetArmiesTable().armiesTable
    local teams = {}
    for index, army in armies do
        if not army.civilian then
            local team = nil
            for t, first in teams do
                if IsAlly(first, index) then
                    team = t
                    break
                end
            end
            if not team then
                table.insert(teams, index)
                team = table.getn(teams)
            end
            table.insert(players, { army = index, name = army.nickname, color = army.color, team = team,
                faction = army.faction })
        end
    end
    table.sort(players, function(a, b)
        if a.team ~= b.team then return a.team < b.team end
        return a.army < b.army
    end)
    return players, table.getn(teams)
end

local function ArmyColor(color)
    if type(color) ~= 'string' then
        return 'ffffffff'
    end
    color = string.gsub(color, '#', '')
    if string.len(color) == 6 then
        return 'ff' .. color
    end
    return color
end

--- Builds the bar. `keepMoments` when it is built again in the same replay (a new skin), so what was seen stays.
function Create(keepMoments)
    if bar then
        return bar
    end
    local parent = GetFrame(0)
    local pal = Palette()
    if not keepMoments then
        Events.Reset()
    end
    local players, teamCount = Players()
    local laneOf = {}
    for i, p in players do
        laneOf[p.army] = i
    end
    local totalTicks = GetReplayTotalTicks()

    -- open: 0 slim .. 1 the events view at full height
    local state = { open = 0, want = false, pinned = false, graph = false, ahead = true, off = {},
        restX = false, restY = false, restAt = false, outAt = false, shownVersion = -1, hover = false }

    local function ExtraHeight()
        return K.ViewTop + K.Lane * table.getn(players) + K.TeamGap * math.max(0, teamCount - 1) + K.ViewBottom +
            (state.graph and K.Graph or 0)
    end

    bar = Group(parent, "ReplayTimelineBar")
    bar.Width:Set(function() return math.min(parent.Width() - Scale(40), Scale(K.BarWidth)) end)
    LayoutHelpers.AtHorizontalCenterIn(bar, parent)
    bar.Bottom:Set(function() return parent.Bottom() - Scale(K.BarBottom) end)
    bar.Height:Set(function() return Scale(K.SlimHeight + ExtraHeight() * state.open) end)
    bar.Top:Set(function() return bar.Bottom() - bar.Height() end)
    bar.Depth:Set(K.BarDepth)
    -- the height again after a change it can't see (the graph shown or hidden)
    bar.mRelayout = function()
        bar.Height:Set(function() return Scale(K.SlimHeight + ExtraHeight() * state.open) end)
    end

    -- the frame: smoked glass with the light along its edge, from the engine's pieces when it has them
    local frame = Frame.Attach(bar, 'tl', Skin(), 0)
    bar.mFrame = frame
    local glass = Rect(bar, frame and '00000000' or Alpha(pal.tint, 0xcc), 0)
    LayoutHelpers.FillParent(glass, bar)
    local tubes = {}
    for _, side in frame and {} or { 'top', 'bottom', 'left', 'right' } do
        table.insert(tubes, Tube(bar, bar, side, pal, 1))
    end
    -- what the mouse is over, for resting and leaving
    glass:EnableHitTest()
    glass.HandleEvent = function(self, event)
        return false
    end

    -- the slim row, at the bar's bottom
    local row = Group(bar)
    row.Left:Set(bar.Left)
    row.Right:Set(bar.Right)
    row.Bottom:Set(bar.Bottom)
    row.Height:Set(function() return Scale(K.SlimHeight) end)
    row.Width:Set(function() return row.Right() - row.Left() end)
    row.Top:Set(function() return row.Bottom() - row.Height() end)
    row.Depth:Set(function() return bar.Depth() + 2 end)

    local prev = Button(row, 22, 'prev', nil, "Previous key moment")
    local play = Button(row, 27, 'pause', nil, "Play or pause")
    local nextB = Button(row, 22, 'next', nil, "Next key moment")
    LayoutHelpers.AtLeftIn(prev, row, 11)
    LayoutHelpers.AtVerticalCenterIn(prev, row)
    play.Left:Set(function() return prev.Right() + Scale(2) end)
    LayoutHelpers.AtVerticalCenterIn(play, row)
    nextB.Left:Set(function() return play.Right() + Scale(2) end)
    LayoutHelpers.AtVerticalCenterIn(nextB, row)

    local current = Text(row, "00:00", 15, 'ffffff', nil, true)
    current.Left:Set(function() return nextB.Right() + Scale(6) end)
    LayoutHelpers.AtVerticalCenterIn(current, row)

    local total = Text(row, totalTicks > 0 and FormatTicks(totalTicks) or "--:--", 12, pal.soft)
    total.Left:Set(function() return row.Right() - Scale(K.GrooveRight) + Scale(8) end)
    LayoutHelpers.AtVerticalCenterIn(total, row)

    local eye = Button(row, 27, 'eye', nil, "Show or hide what is still to come")
    eye.Left:Set(function() return row.Right() - Scale(92) end)
    LayoutHelpers.AtVerticalCenterIn(eye, row)
    eye:SetOn(true)

    local open = Button(row, 51, nil, "Events", "Keep the events view open, or close it")
    open.Left:Set(function() return row.Right() - Scale(61) end)
    LayoutHelpers.AtVerticalCenterIn(open, row)

    local scrubber = Scrubber(row, totalTicks, FormatTicks)
    scrubber.Left:Set(function() return row.Left() + Scale(K.GrooveLeft) end)
    scrubber.Right:Set(function() return row.Right() - Scale(K.GrooveRight) end)
    scrubber.Width:Set(function() return scrubber.Right() - scrubber.Left() end)
    scrubber.Top:Set(row.Top)
    scrubber.Bottom:Set(row.Bottom)
    scrubber.Height:Set(function() return scrubber.Bottom() - scrubber.Top() end)
    scrubber.Depth:Set(function() return row.Depth() + 4 end)
    scrubber.OnScrub = function(self, tick)
        current:SetText(FormatTicks(tick))
    end
    scrubber.OnSeek = function(self, tick)
        Seek(tick)
    end
    scrubber.SeekKind = function(self, tick)
        return ReplaySeekKind(tick)
    end
    -- the groove in the design's colours: dark, with the light up to the playhead; its metal channel and the knob
    -- from the design's pieces when there
    scrubber.mGroove:SetSolidColor('ff020405')
    scrubber.mPlayed:SetSolidColor('ff' .. pal.core)
    scrubber.mPlayhead:SetSolidColor('ff' .. pal.core)
    local channel = Group(row)
    channel.Left:Set(function() return scrubber.Left() - Scale(5) end)
    channel.Right:Set(function() return scrubber.Right() + Scale(5) end)
    channel.Width:Set(function() return channel.Right() - channel.Left() end)
    channel.Height:Set(function() return Scale(6.4) end)
    channel.Top:Set(function() return math.floor(scrubber.Top() + (scrubber.Height() - channel.Height()) / 2) end)
    channel.Depth:Set(function() return scrubber.Depth() end)
    channel:DisableHitTest()
    if Frame.Attach(channel, 'groove', Skin(), 0) then
        scrubber.mGroove:SetSolidColor('00000000')
    end
    local knob = Group(row)
    knob.Width:Set(function() return Scale(9.6) end)
    knob.Height:Set(function() return Scale(19.2) end)
    knob.Left:Set(function() return scrubber.mPlayhead.Left() + scrubber.mPlayhead.Width() / 2 - knob.Width() / 2 end)
    knob.Top:Set(function() return math.floor(scrubber.Top() + (scrubber.Height() - knob.Height()) / 2) end)
    knob.Depth:Set(function() return scrubber.Depth() + 7 end)
    knob:DisableHitTest()
    if Frame.Attach(knob, 'knob', Skin(), 0) then
        scrubber.mPlayhead:SetSolidColor('00000000')
    end

    -- the events view, above the slim row
    local view = Group(bar)
    view.Left:Set(bar.Left)
    view.Right:Set(bar.Right)
    view.Top:Set(function() return bar.Bottom() - Scale(K.SlimHeight + ExtraHeight()) end)
    local barRelayout = bar.mRelayout
    bar.mRelayout = function()
        barRelayout()
        view.Top:Set(function() return bar.Bottom() - Scale(K.SlimHeight + ExtraHeight()) end)
    end
    view.Bottom:Set(row.Top)
    view.Width:Set(function() return view.Right() - view.Left() end)
    view.Height:Set(function() return view.Bottom() - view.Top() end)
    view.Depth:Set(function() return bar.Depth() + 3 end)
    view:DisableHitTest()

    -- a part of the view shows only while the bar is tall enough for it
    local viewParts = {}
    local function ViewPart(control)
        table.insert(viewParts, control)
        return control
    end

    local function XOf(tick)
        return scrubber:XOf(tick)
    end
    local function LaneY(index)
        local team = players[index] and players[index].team or 1
        return view.Top() + Scale(K.ViewTop + (index - 1) * K.Lane + (team - 1) * K.TeamGap + K.Lane / 2)
    end

    -- filters: one chip per kind of moment, with how many there are, and the army value graph
    local chips = {}
    local chipX = 11
    for _, kind in K.Kinds do
        local width = 46 + string.len(kind.title) * 5.7
        local chip = ViewPart(Button(view, width, kind.glyph, kind.title, "Show or hide these", true))
        LayoutHelpers.AtLeftTopIn(chip, view, chipX, 9)
        chip.mCount = Text(chip, "0", 10, pal.core, 7, true)
        LayoutHelpers.AtRightIn(chip.mCount, chip, 7)
        LayoutHelpers.AtVerticalCenterIn(chip.mCount, chip)
        chip:SetOn(true)
        chip.mKind = kind.key
        chip.OnClick = function(self)
            state.off[self.mKind] = not state.off[self.mKind] or nil
            self:SetOn(not state.off[self.mKind])
            state.shownVersion = -1
        end
        chipX = chipX + width + 6
        table.insert(chips, chip)
    end
    local graphChip = ViewPart(Button(view, 86, 'graph', "Army value", "Show both teams' army value over time", true))
    LayoutHelpers.AtRightTopIn(graphChip, view, 11, 9)
    -- how far the replay has been read ahead (its furthest prepared keyframe), beside the graph's chip
    local readAhead = ViewPart(Text(view, '', 10, pal.soft))
    readAhead.Right:Set(function() return graphChip.Left() - Scale(8) end)
    readAhead.Top:Set(function() return graphChip.Top() + (graphChip.Height() - readAhead.Height()) / 2 end)
    scrubber.mReadAhead = readAhead
    graphChip.OnClick = function(self)
        state.graph = not state.graph
        self:SetOn(state.graph)
        bar.mRelayout()
        state.shownVersion = -1
    end

    -- lanes
    local lanes = {}
    for laneIndex, p in players do
        -- a copy: in Lua 5.0 the layout functions below would see the loop's variable after the loop, nil
        local i = laneIndex
        local lane = {}
        lane.bg = ViewPart(Rect(view, math.mod(i, 2) == 0 and '38000000' or Alpha(pal.glow, 0x0c), 1))
        lane.bg.Left:Set(function() return view.Left() + Scale(6) end)
        lane.bg.Right:Set(function() return view.Right() - Scale(6) end)
        lane.bg.Width:Set(function() return lane.bg.Right() - lane.bg.Left() end)
        lane.bg.Height:Set(function() return Scale(K.Lane - 2) end)
        lane.bg.Top:Set(function() return LaneY(i) - Scale(K.Lane / 2 - 1) end)
        lane.strip = ViewPart(Rect(view, K.Teams[p.team] or 'ffa0a0a0', 2))
        lane.strip.Left:Set(lane.bg.Left)
        lane.strip.Top:Set(lane.bg.Top)
        lane.strip.Width:Set(function() return Scale(3) end)
        lane.strip.Height:Set(lane.bg.Height)
        -- the army's colour: under the game's cut-out icon when the faction has no large sign
        lane.swatch = ViewPart(Rect(view, ArmyColor(p.color), 3))
        lane.swatch.Left:Set(function() return lane.bg.Left() + Scale(8) end)
        lane.swatch.Width:Set(function() return Scale(12) end)
        lane.swatch.Height:Set(function() return Scale(12) end)
        lane.swatch.Top:Set(function() return LaneY(i) - Scale(6) end)
        -- the faction's shape itself in the army's colour, with no square behind it, as the design draws it
        local glass = p.faction and EngineModule('/scfa/modules/lua/ui/remaster/glass.lua')
        local made, shape = pcall(function() return glass and glass.Sign(p.faction + 1, ArmyColor(p.color), Scale(12)) end)
        shape = made and shape or nil
        if shape then
            local mark = ViewPart(Bitmap(view))
            mark:SetTexture(shape)
            mark:DisableHitTest()
            LayoutHelpers.FillParent(mark, lane.swatch)
            mark.Depth:Set(function() return lane.swatch.Depth() + 1 end)
            lane.swatch:SetAlpha(0)
        elseif p.faction and UIUtil.GetFactionIcon then
            local ok, icon = pcall(UIUtil.GetFactionIcon, p.faction)
            if ok and icon then
                local mark = ViewPart(Bitmap(view, UIUtil.UIFile(icon)))
                mark:DisableHitTest()
                LayoutHelpers.FillParent(mark, lane.swatch)
                mark.Depth:Set(function() return lane.swatch.Depth() + 1 end)
            end
        end
        lane.name = ViewPart(Text(view, p.name or ('Player ' .. i), 11, 'eef4f5', nil, true))
        lane.name.Left:Set(function() return lane.swatch.Right() + Scale(5) end)
        lane.name.Top:Set(function() return LaneY(i) - lane.name.Height() / 2 end)
        lane.dash = ViewPart(Rect(view, Alpha(pal.dim, 0x5a), 2))
        lane.dash.Left:Set(scrubber.Left)
        lane.dash.Right:Set(scrubber.Right)
        lane.dash.Width:Set(function() return lane.dash.Right() - lane.dash.Left() end)
        lane.dash.Height:Set(1)
        lane.dash.Top:Set(function() return LaneY(i) end)
        lane.life = ViewPart(Rect(view, ArmyColor(p.color), 3))
        lane.life:SetAlpha(0.75)
        lane.life.Left:Set(scrubber.Left)
        lane.life.Height:Set(function() return Scale(2) end)
        lane.life.Width:Set(0)
        lane.life.Top:Set(function() return LaneY(i) - Scale(1) end)
        lane.count = ViewPart(Text(view, "0", 10, pal.soft))
        lane.count.Right:Set(function() return lane.bg.Right() - Scale(6) end)
        lane.count.Top:Set(function() return LaneY(i) - lane.count.Height() / 2 end)
        lanes[i] = lane
    end

    -- the time grid: a line and a label every five minutes
    local grid = {}
    if totalTicks > 0 then
        for minute = 5, math.floor(totalTicks / 600), 5 do
            local tick = minute * 600
            local line = ViewPart(Rect(view, Alpha(pal.dim, 0x29), 1))
            line.Left:Set(function() return XOf(tick) end)
            line.Width:Set(1)
            line.Top:Set(function() return view.Top() + Scale(K.ViewTop) end)
            line.Bottom:Set(function() return view.Bottom() - Scale(K.ViewBottom) end)
            line.Height:Set(function() return line.Bottom() - line.Top() end)
            local label = ViewPart(Text(view, FormatTicks(tick), 9, pal.soft))
            label.Left:Set(function() return XOf(tick) - label.Width() / 2 end)
            label.Bottom:Set(function() return view.Bottom() - Scale(1) end)
            table.insert(grid, line)
        end
    end

    -- the playhead's line down through the lanes to the groove
    state.playheadGlow = ViewPart(Rect(view, Alpha(pal.glow, 0x59), 8))
    state.playheadLine = ViewPart(Rect(view, 'ff' .. pal.core, 9))
    for _, line in { state.playheadGlow, state.playheadLine } do
        local l = line
        l.Top:Set(function() return view.Top() + Scale(K.ViewTop) end)
        l.Bottom:Set(function() return row.Top() + Scale(K.SlimHeight / 2 - 9) end)
        l.Height:Set(function() return l.Bottom() - l.Top() end)
    end
    state.playheadGlow.Width:Set(function() return Scale(4) end)
    state.playheadLine.Width:Set(function() return math.max(1, Scale(1.2)) end)

    -- the army value graph, under the lanes: a line for each team (mass built less mass lost, its players summed),
    -- the team's colour key on the left, and each team's value where the playhead stands
    local graphParts = {}
    local function GraphPart(control)
        table.insert(graphParts, control)
        return control
    end
    local function Thousands(v)
        if v >= 1000 then
            return string.format("%dk", math.floor(v / 1000 + 0.5))
        end
        return string.format("%d", math.floor(v + 0.5))
    end
    local function DrawGraph(playhead)
        for _, c in graphParts do
            c:Destroy()
        end
        graphParts = {}
        if not state.graph or state.open < 0.99 then
            return
        end
        local values = Events.Values()
        local limit = state.ahead and Events.Furthest() or math.min(playhead, Events.Furthest())
        -- each team's value per column of a few pixels, in time order
        local step = math.max(2, Scale(3))
        local columns = {}
        local top = 1
        for _, p in players do
            for _, sample in values[p.army] or {} do
                if sample.t <= limit then
                    local x = math.floor((XOf(sample.t) - scrubber.Left()) / step)
                    columns[p.team] = columns[p.team] or {}
                    local byArmy = columns[p.team][x] or {}
                    byArmy[p.army] = sample.v
                    columns[p.team][x] = byArmy
                end
            end
        end
        local series = {}
        for team, byColumn in columns do
            local list = {}
            for x, byArmy in byColumn do
                local sum = 0
                for _, v in byArmy do
                    sum = sum + v
                end
                table.insert(list, { x = x, v = sum })
                top = math.max(top, sum)
            end
            table.sort(list, function(a, b) return a.x < b.x end)
            series[team] = list
        end
        top = top * 1.08
        local base = view.Bottom() - Scale(16)
        local height = Scale(62)
        local left = scrubber.Left()
        for k, alpha in { [0] = 0x80, [1] = 0x38 } do
            local line = GraphPart(Rect(view, Alpha(pal.dim, alpha), 2))
            line.Left:Set(left)
            line.Width:Set(scrubber.Width())
            line.Top:Set(math.floor(base - k * height))
            line.Height:Set(1)
        end
        local px = XOf(playhead)
        for team, list in series do
            local color = K.Teams[team] or 'ffa0a0a0'
            local lastY = false
            local atPlayhead = false
            for _, point in list do
                local x = left + point.x * step
                local y = math.floor(base - point.v / top * height)
                local flat = GraphPart(Rect(view, color, 5))
                flat.Left:Set(x)
                flat.Width:Set(step)
                flat.Top:Set(y - 1)
                flat.Height:Set(2)
                if lastY and math.abs(lastY - y) > 1 then
                    local rise = GraphPart(Rect(view, color, 5))
                    rise.Left:Set(x - 1)
                    rise.Width:Set(2)
                    rise.Top:Set(math.min(lastY, y) - 1)
                    rise.Height:Set(math.abs(lastY - y) + 2)
                end
                lastY = y
                if x <= px then
                    atPlayhead = { y = y, v = point.v }
                end
            end
            if atPlayhead then
                local dot = GraphPart(Rect(view, color, 6))
                dot.Width:Set(Scale(5))
                dot.Height:Set(Scale(5))
                dot.Left:Set(px - dot.Width() / 2)
                dot.Top:Set(atPlayhead.y - dot.Height() / 2)
                local side = px > scrubber.Right() - Scale(100) and -1 or 1
                local tag = GraphPart(Rect(view, 'e605090b', 6))
                tag.Width:Set(Scale(37))
                tag.Height:Set(Scale(12))
                tag.Left:Set(side > 0 and px + Scale(7) or px - Scale(44))
                tag.Top:Set(atPlayhead.y - Scale(6) + (team == 1 and -Scale(6) or Scale(6)))
                local label = GraphPart(Text(view, Thousands(atPlayhead.v), 9, string.sub(color, 3), 7))
                LayoutHelpers.AtCenterIn(label, tag)
            end
        end
        local title = GraphPart(Text(view, "Army value", 10, pal.text, 5))
        title.Left:Set(view.Left() + Scale(15))
        title.Top:Set(base - height + Scale(2))
        for team = 1, teamCount do
            local key = GraphPart(Rect(view, K.Teams[team] or 'ffa0a0a0', 5))
            key.Left:Set(view.Left() + Scale(15))
            key.Width:Set(Scale(8))
            key.Height:Set(Scale(8))
            key.Top:Set(base - height + Scale(18 + (team - 1) * 16))
            local name = GraphPart(Text(view, LOCF("Team %d", team), 10, 'ffffff', 5))
            name.Left:Set(view.Left() + Scale(28))
            name.Top:Set(key.Top() - Scale(2))
        end
    end

    -- the moments: small marks on the groove, tiles on the lanes
    local pips = {}
    local tiles = {}
    local card = false
    local function Shown(playhead)
        local out = {}
        for _, m in Events.Moments() do
            local kind = m.k == 'k' and 'x' or m.k
            if not state.off[kind] and (state.ahead or m.t <= playhead) and laneOf[m.p] then
                table.insert(out, m)
            end
        end
        return out
    end
    local function Describe(m)
        local p = players[laneOf[m.p]] or {}
        if m.k == 'c' then
            local by = m.by and players[laneOf[m.by]]
            return "Commander lost", by and LOCF("Destroyed by %s", by.name) or "Destroyed"
        elseif m.k == 'x' then
            return m.n > 1 and LOCF("%d experimentals finished", m.n) or "Experimental finished", p.name or ''
        end
        return m.n > 1 and LOCF("%d experimentals lost", m.n) or "Experimental lost", p.name or ''
    end
    local function HideCard()
        if card then
            card:Destroy()
            card = false
        end
    end
    local function ShowCard(group, anchorX, anchorY)
        HideCard()
        card = Group(parent)
        card.Depth:Set(K.BarDepth + 40)
        local rows = table.getn(group.moments)
        card.Width:Set(Scale(240))
        card.Height:Set(Scale(rows * 34 + 12))
        card.Left:Set(math.max(bar.Left(), math.min(bar.Right() - card.Width(), anchorX - card.Width() / 2)))
        card.Bottom:Set(anchorY - Scale(10))
        if not Frame.Attach(card, 'card', Skin(), 0) then
            local back = Rect(card, Alpha('05090b', 0xf0), 0)
            LayoutHelpers.FillParent(back, card)
            for _, side in { 'top', 'bottom', 'left', 'right' } do
                Tube(card, card, side, Palette(), 1)
            end
        end
        for i, m in group.moments do
            local title, detail = Describe(m)
            local y = (i - 1) * 34 + 7
            local t1 = Text(card, title, 12, 'ffffff', 5)
            LayoutHelpers.AtLeftTopIn(t1, card, 10, y)
            local t2 = Text(card, FormatTicks(m.t), 11, Palette().core, 5)
            LayoutHelpers.AtRightTopIn(t2, card, 10, y)
            local t3 = Text(card, detail, 10, Palette().soft, 5)
            LayoutHelpers.AtLeftTopIn(t3, card, 10, y + 16)
        end
        card:DisableHitTest(true)
    end
    local function MarkFor(m, x, y, size, parentControl, depth)
        local tile = Group(parentControl)
        tile.Width:Set(Scale(size))
        tile.Height:Set(Scale(size))
        tile.Left:Set(x - Scale(size) / 2)
        tile.Top:Set(y - Scale(size) / 2)
        tile.Depth:Set(function() return parentControl.Depth() + depth end)
        return tile
    end
    -- Lua 5.0 allows a function 32 upvalues, so the marks on the groove, the lane tiles and a tile's pointer
    -- handling are drawn by separate functions.
    local function DrawPips(shown, playhead)
        for _, p in pips do
            p:Destroy()
        end
        pips = {}
        local counts = { x = 0, c = 0 }
        local perLane = {}
        -- marks on the groove: team 1 above the line, the others below
        local grooveY = scrubber.Top() + scrubber.Height() / 2
        for _, m in shown do
            local kind = m.k == 'k' and 'x' or m.k
            if m.k ~= 'k' then
                counts[kind] = (counts[kind] or 0) + 1
            end
            local p = players[laneOf[m.p]]
            perLane[laneOf[m.p]] = (perLane[laneOf[m.p]] or 0) + (m.k ~= 'k' and 1 or 0)
            local above = p.team == 1
            local y = grooveY + (above and -1 or 1) * Scale(10)
            local pip
            if m.k == 'c' then
                pip = MarkFor(m, XOf(m.t), y, 10, row, 9)
                local i = Glyph(pip, 'diamond', 10, 'ff4a3c', 1)
                LayoutHelpers.AtCenterIn(i, pip)
            else
                pip = MarkFor(m, XOf(m.t), y, 8, row, 9)
                local r = Rect(pip, m.k == 'k' and 'ff05090b' or (K.Teams[p.team] or 'ffa0a0a0'), 1)
                r.Left:Set(function() return pip.Left() + Scale(2) end)
                r.Width:Set(function() return Scale(4) end)
                r.Top:Set(pip.Top)
                r.Height:Set(pip.Height)
            end
            pip:DisableHitTest(true)
            if m.t > playhead then
                pip:SetAlpha(0.75, true)
            end
            table.insert(pips, pip)
        end
        for _, chip in chips do
            chip.mCount:SetText(tostring(counts[chip.mKind] or 0))
        end
        for i, lane in lanes do
            lane.count:SetText(tostring(perLane[i] or 0))
        end
    end
    local function TileEvents(tile, g)
        tile:EnableHitTest()
        tile.HandleEvent = function(self, event)
            if event.Type == 'MouseEnter' then
                state.hover = true
                ShowCard(g, g.x, self.Top())
            elseif event.Type == 'MouseExit' then
                state.hover = false
                HideCard()
            elseif event.Type == 'ButtonPress' and event.Modifiers.Left then
                HideCard()
                Seek(g.moments[1].t - K.EarlyTicks)
                return true
            end
            return false
        end
    end
    local function DrawTiles(shown, playhead)
        for _, t in tiles do
            t:Destroy()
        end
        tiles = {}
        if state.open < 0.99 then
            return
        end
        -- tiles on the lanes: moments of one lane that would touch share a tile, the weightiest one's picture
        local groups = {}
        for _, m in shown do
            local index = laneOf[m.p]
            local x = XOf(m.t)
            local g = groups[index] and groups[index][table.getn(groups[index])]
            if g and x - g.x < Scale(K.MarkerJoin) then
                table.insert(g.moments, m)
            else
                groups[index] = groups[index] or {}
                table.insert(groups[index], { x = x, moments = { m } })
            end
        end
        for index, list in groups do
            for _, g in list do
                local top = g.moments[1]
                for _, m in g.moments do
                    if (K.Rank[m.k] or 0) > (K.Rank[top.k] or 0) then
                        top = m
                    end
                end
                local p = players[index]
                local tile = MarkFor(top, g.x, LaneY(index), K.Marker, view, 8)
                local rim = top.k == 'c' and K.Bad or ArmyColor(p.color)
                local face = Rect(tile, 'ff070c0e', 1)
                LayoutHelpers.FillParent(face, tile)
                for _, side in { 'top', 'bottom', 'left', 'right' } do
                    local r = Rect(tile, rim, 2)
                    if side == 'top' or side == 'bottom' then
                        r.Left:Set(tile.Left)
                        r.Width:Set(tile.Width)
                        r.Height:Set(1)
                        if side == 'top' then r.Top:Set(tile.Top) else r.Top:Set(function() return tile.Bottom() - 1 end) end
                    else
                        r.Top:Set(tile.Top)
                        r.Height:Set(tile.Height)
                        r.Width:Set(1)
                        if side == 'left' then r.Left:Set(tile.Left) else r.Left:Set(function() return tile.Right() - 1 end) end
                    end
                end
                local mark = Glyph(tile, top.k == 'c' and 'acu' or 'exp', K.Marker - 5,
                    top.k == 'c' and 'f1f6f7' or string.sub(ArmyColor(p.color), 3), 3)
                LayoutHelpers.AtCenterIn(mark, tile)
                if top.k ~= 'x' then
                    local x = Glyph(tile, 'cross', 9, 'ff4a3c', 4)
                    LayoutHelpers.AtRightIn(x, tile, 0)
                    LayoutHelpers.AtBottomIn(x, tile, 0)
                end
                if table.getn(g.moments) > 1 then
                    local badge = Text(tile, tostring(table.getn(g.moments)), 9, 'ffffff', 6)
                    LayoutHelpers.AtRightTopIn(badge, tile, -4, -6)
                end
                if top.t > playhead then
                    tile:SetAlpha(0.7, true)
                end
                TileEvents(tile, g)
                table.insert(tiles, tile)
            end
        end
    end
    local function DrawMoments(playhead)
        local shown = Shown(playhead)
        DrawPips(shown, playhead)
        DrawTiles(shown, playhead)
    end

    local function NextMoment(direction, playhead)
        local best = nil
        for _, m in Shown(1e12) do
            local target = m.t - K.EarlyTicks
            if direction > 0 and target > playhead + 10 and (not best or target < best) then
                best = target
            elseif direction < 0 and target < playhead - 10 and (not best or target > best) then
                best = target
            end
        end
        if best then
            Seek(best)
        end
    end

    local function SetOpen(want, pinned)
        state.want = want
        state.pinned = pinned and true or false
        open:SetOn(state.pinned)
        open.mArrow:SetIcon(state.pinned and 'down' or 'up', Palette().arrow)
        state.restAt = false
        HideCard()
    end

    prev.OnClick = function() NextMoment(-1, GameTick()) end
    nextB.OnClick = function() NextMoment(1, GameTick()) end
    play.OnClick = function()
        if SessionIsPaused() then
            SessionResume()
        else
            SessionRequestPause()
        end
    end
    eye.OnClick = function(self)
        state.ahead = not state.ahead
        self:SetOn(state.ahead)
        self.mIcon:SetIcon(state.ahead and 'eye' or 'eyeOff', Palette().arrow)
        state.shownVersion = -1
    end
    open.OnClick = function()
        if state.pinned then
            SetOpen(false, false)
        else
            SetOpen(true, true)
        end
    end

    bar.mSetOpen = SetOpen
    bar.mState = state
    bar.mGraph = graphChip
    -- for tests: the lane tiles now, the filter chips, the eye, and how many moments show at a tick
    bar.mTest = { Tiles = function() return tiles end, chips = chips, eye = eye,
        Shown = function(tick) return table.getn(Shown(tick)) end }

    -- the line that grows while the mouse rests on the bar, then the view opens
    local restLine = Rect(bar, 'ff' .. pal.core, 12)
    restLine.Height:Set(function() return Scale(2) end)
    restLine.Top:Set(function() return row.Top() end)
    restLine.Width:Set(0)
    restLine.Left:Set(function() return bar.Left() + bar.Width() / 2 end)

    status = CreateStatus(parent, bar)

    -- Its own control, as a hidden bar has to be able to come back.
    watcher = Group(parent, "ReplayTimelineWatcher")
    LayoutHelpers.SetDimensions(watcher, 1, 1)
    LayoutHelpers.AtLeftTopIn(watcher, parent)
    watcher:DisableHitTest()
    watcher:SetNeedsFrameUpdate(true)
    local untilKeyframeRefresh = 0
    local shownOpen = -1
    local shownPlayhead = -1
    local shownPaused = nil
    local shownHidden = nil
    local shownSkin = UIUtil.GetCurrentSkinName and UIUtil.GetCurrentSkinName()
    watcher.OnFrame = function(self, delta)
        local progress = ReplaySeekProgress()
        local tick = GameTick()
        local playhead = progress and progress.targetTick or tick

        -- the mouse: resting on the bar opens the view, leaving it closes it unless Events keeps it open
        local mouse = GetMouseScreenPos()
        local mx, my = mouse[1], mouse[2]
        local inside = mx == mx and my == my and mx >= bar.Left() and mx <= bar.Right() and my >= bar.Top() and my <= bar.Bottom()
        local now = GetSystemTimeSeconds()
        if inside then
            state.outAt = false
            local overButton = my >= row.Top() and (mx < scrubber.Left() or mx > scrubber.Right())
            if not state.want and not overButton and not scrubber:IsDragging() then
                if not state.restAt or math.abs(mx - state.restX) > Scale(K.RestStill) or math.abs(my - state.restY) > Scale(K.RestStill) then
                    state.restAt, state.restX, state.restY = now, mx, my
                end
                local q = (now - state.restAt - 0.15) / (K.RestSeconds - 0.15)
                if q >= 1 then
                    SetOpen(true, false)
                    restLine.Width:Set(0)
                elseif q > 0 then
                    local w = bar.Width() * 0.6 * q
                    restLine.Width:Set(w)
                    restLine.Left:Set(bar.Left() + (bar.Width() - w) / 2)
                else
                    restLine.Width:Set(0)
                end
            else
                state.restAt = false
                restLine.Width:Set(0)
            end
        else
            state.restAt = false
            restLine.Width:Set(0)
            if state.want and not state.pinned and not state.hover then
                state.outAt = state.outAt or now
                if now - state.outAt > K.LeaveSeconds then
                    SetOpen(false, false)
                end
            end
        end

        -- grow or shrink, eased; reduce motion puts it at its end at once
        local goal = state.want and 1 or 0
        if state.open ~= goal then
            local step = delta / K.GrowSeconds
            if import('/lua/user/prefs.lua').GetOption('scfa_reduce_motion') then
                step = 1
            end
            state.open = goal > state.open and math.min(goal, state.open + step) or math.max(goal, state.open - step)
            bar.Height:Set(function() return Scale(K.SlimHeight + ExtraHeight() * state.open) end)
        end
        if shownOpen ~= state.open then
            local full = state.open >= 0.99
            for _, c in viewParts do
                if full then c:Show() else c:Hide() end
            end
            shownOpen = state.open
            state.shownVersion = -1
        end

        -- SetHidden shows every child again, so it runs only on a change, and the view's parts follow it
        local hide = hidden and not progress and not scrubber:IsDragging() and true or false
        if hide ~= shownHidden then
            shownHidden = hide
            bar:SetHidden(hide)
            if not hide then
                local full = state.open >= 0.99
                for _, c in viewParts do
                    if full then c:Show() else c:Hide() end
                end
            end
        end
        if not bar:IsHidden() then
            -- During a move the playhead stands at the target, and the scrubber marks where the replay really is.
            scrubber:Update(playhead, progress and progress.currentTick or tick)
            untilKeyframeRefresh = untilKeyframeRefresh - delta
            if untilKeyframeRefresh <= 0 then
                untilKeyframeRefresh = K.KeyframeRefreshSeconds
                local keyframes = GetReplayKeyframeTicks()
                scrubber:SetKeyframes(keyframes)
                local furthest = 0
                for _, t in keyframes or {} do
                    furthest = math.max(furthest, t)
                end
                scrubber.mReadAhead:SetText(furthest > playhead and ('Reading ahead ' .. FormatTicks(furthest)) or '')
            end
            if not scrubber:IsDragging() then
                current:SetText(FormatTicks(playhead))
            end
            local paused = SessionIsPaused()
            if paused ~= shownPaused then
                shownPaused = paused
                play.mIcon:SetIcon(paused and 'play' or 'pause', Palette().arrow)
                play:SetOn(not paused)
            end
            -- the lanes' lines run to the playhead, or to the commander's loss
            if state.open >= 0.99 then
                for i, lane in lanes do
                    local endTick = playhead
                    for _, m in Events.Moments() do
                        if m.k == 'c' and laneOf[m.p] == i and m.t <= playhead then
                            endTick = math.min(endTick, m.t)
                        end
                    end
                    lane.life.Width:Set(math.max(0, XOf(endTick) - scrubber.Left()))
                end
                local x = XOf(playhead)
                state.playheadGlow.Left:Set(x - math.floor(state.playheadGlow.Width() / 2))
                state.playheadLine.Left:Set(x - math.floor(state.playheadLine.Width() / 2))
            end
            -- redraw the moments when there are new ones, or the playhead crossed a second
            local version = Events.Version()
            if version ~= state.shownVersion or math.floor(playhead / 10) ~= math.floor(shownPlayhead / 10) then
                state.shownVersion = version
                shownPlayhead = playhead
                DrawMoments(playhead)
                DrawGraph(playhead)
            end
        end

        -- a new skin: build again, with its light
        local skin = UIUtil.GetCurrentSkinName and UIUtil.GetCurrentSkinName()
        if skin ~= shownSkin then
            shownSkin = skin
            ForkThread(function()
                local wasHidden = hidden
                if bar then
                    bar:Destroy()
                end
                Create(true)
                hidden = wasHidden
            end)
            return
        end

        status:Fade(progress ~= nil, delta, K.FadeSeconds)
        if progress then
            status:Update(progress, delta)
        end
    end
    bar.OnDestroy = function()
        HideCard()
        if status then
            status:Destroy()
            status = false
        end
        if watcher then
            watcher:Destroy()
            watcher = false
        end
        bar = false
    end

    -- The options screen sets these when changed; a game starts with the engine's defaults. GetOptions and not
    -- GetOption, which gives an unset option's default, and that would overwrite /con.
    local GetOptions = import('/lua/user/prefs.lua').GetOptions
    local budget = GetOptions('replay_keyframe_budget')
    if budget then
        ConExecute("replay_KeyframeMaxMB " .. tostring(budget))
    end
    local spacing = GetOptions('replay_keyframe_spacing')
    if spacing then
        ConExecute("replay_KeyframeEvery " .. tostring(math.floor(spacing) * 10))
    end
    local prepare = GetOptions('replay_keyframe_prepare')
    if prepare then
        ConExecute("replay_PrepareKeyframes " .. tostring(prepare))
    end

    IN_AddKeyMapTable({[K.ToggleKey] = {action = "UI_Lua import('/lua/ui/game/replay_timeline.lua').Toggle()"}})
    return bar
end

--- The events view kept open (as Events does) or closed, and with the army graph or without: for tests and keys.
function ShowEvents(open, graph)
    if not bar then
        return
    end
    bar.mSetOpen(open and true or false, open and true or false)
    if graph ~= nil and (graph and true or false) ~= bar.mState.graph then
        bar.mGraph:OnClick()
    end
end

--- How the events view is now: open (0 slim .. 1 full), whether Events keeps it, how many moments are known, and
--- where its frame's pieces are: for tests.
function ViewState()
    if not bar then
        return nil
    end
    local pieces = {}
    for _, cell in (bar.mFrame and bar.mFrame.cells or {}) do
        local b = cell.bitmap
        table.insert(pieces, string.format('%d%d:%d,%d,%dx%d%s', cell.row, cell.column, b.Left(), b.Top(), b.Width(),
            b.Height(), b:IsHidden() and 'h' or ''))
    end
    return { open = bar.mState.open, pinned = bar.mState.pinned, want = bar.mState.want,
        moments = table.getn(Events.Moments()), frame = table.concat(pieces, ' '),
        rect = { bar.Left(), bar.Top(), bar.Right(), bar.Bottom() }, test = bar.mTest }
end

--- A reload of this file (the module manager in /lua/system/import.lua, when the file changes on disk): the old
--- module's bar goes, and the new module builds its own, keeping it hidden or shown. Without this the old bar stayed on
--- screen while Esc and the hotkey reached the new module, which had none.
local rebuild = false

function __moduleinfo.OnDirty()
    rebuild = bar ~= false
    if bar then
        bar:Destroy()
    end
    if rebuild then
        ForkThread(function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end)
    end
end

--- import.lua calls this before it knows the new module loaded, and drops one that failed (an error in the file):
--- a frame later, only a module that is still there gets the bar. After a failed load the next module that loads has
--- no old one to call this on, and the hotkey builds the bar again once the file is fixed (`Toggle`).
function __moduleinfo.OnReload(newModule)
    if not rebuild then
        return
    end
    local name = __moduleinfo.name
    local wasHidden = hidden
    ForkThread(function()
        WaitFrames(1)
        if __modules[name] == newModule and rawget(newModule, 'Create') then
            newModule.Create(true)
            if wasHidden then
                newModule.Toggle()
            end
        end
    end)
end
