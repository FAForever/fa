-- The replay viewer's timeline: a slim bar at the bottom of the screen, and an events view that grows upward from it.
--
-- The bar has the previous and next key moment, play and pause, the time, the groove with the replay's key moments as
-- small marks over a wave of how much was destroyed when, its length, the eye (show or hide what is still to come),
-- the pin, and Events. It shows for the replay's first seconds (an option) and fades out, as its end time would tell
-- how long the match lasts. The mouse near the bottom of the screen brings it back, and the pin keeps it.
--
-- The events view opens when the mouse rests on the bar. It has a lane for each player with the moments on it, filters,
-- and the armies' value over time. Events keeps it open. A click on a moment goes there five seconds early.
--
-- The faf-re engine does the seeking (ReplaySeek) behind this session, so the view, this UI, and this file all stay. A
-- status strip shows above the bar meanwhile. Ctrl-T hides the bar or shows it again.
--
-- The moments come from replay_events.lua, and the look, the frame and buttons of the game's own panels, from
-- replay_timeline_look.lua. The engine has its own view with a glass look, which it can show in place of this one
-- (Draiget/scfa-re#712)

---@class UIReplayPlayer
---@field army number
---@field name? string
---@field color? string
---@field team number           # index of the team, allies share one
---@field faction? number       # 0-based

local UIUtil = import('/lua/ui/uiutil.lua')
local LayoutHelpers = import('/lua/maui/layouthelpers.lua')
local Bitmap = import('/lua/maui/bitmap.lua').Bitmap
local Group = import('/lua/maui/group.lua').Group
local FlatPanel = import('/lua/ui/controls/flat_panel.lua')
local Scrubber = import('/lua/ui/game/replay_scrubber.lua').Scrubber
local Events = import('/lua/ui/game/replay_events.lua')
local Look = import('/lua/ui/game/replay_timeline_look.lua')

local Scale = LayoutHelpers.ScaleNumber
local Palette = Look.Palette
local Alpha = Look.Alpha
local Rect = Look.Rect
local Picture = Look.Picture
local Sign = Look.Sign
local Tint = Look.Tint
local Text = Look.Text

-- the bar's sizes, times and colours, in one table: Lua 5.0 allows a function 32 upvalues
local K = {}
K.BarWidth = 986
K.SlimHeight = 42
K.BarBottom = 6
K.BarDepth = 9500
K.GrooveLeft = 152     -- from the bar's left: clear of the time with the knob at the start
K.GrooveRight = 162    -- from the bar's right
K.Lane = 24
K.TeamGap = 6         -- between one team's lanes and the next's
K.ViewTop = 37         -- the filters' row, above the first lane
K.ViewBottom = 15      -- below the last lane, the time labels
K.Graph = 78
K.Marker = 22
K.MarkerJoin = 23      -- markers of one lane closer than this (units) share one tile
K.RestSeconds = 0.7
K.RestStill = 8
K.LeaveSeconds = 0.45
K.GrowSeconds = 0.18
K.EarlyTicks = 50      -- a click on a moment goes this much before it
K.FadeSeconds = 0.12
K.KeyframeRefreshSeconds = 1
K.ToggleKey = 'Ctrl-T'
K.ShowPref = 'scfa_replay_bar_seconds' -- how long the bar shows when a replay starts (Options; -1: never hides)
K.ShowSeconds = 5      -- that option's default; seconds of the replay's game time, not of the clock
K.Reveal = 34          -- the mouse this close above the bar's place (units) brings it back
K.FadeOutSeconds = 1
K.FadeInSeconds = 0.15
K.PinPref = 'scfa_replay_bar_pinned'
K.AheadPref = 'scfa_replay_show_ahead' -- the eye: the replay's length and the moments still to come, hidden at first

K.Bad = 'ffff5a4c'

K.Kinds = {
    { key = 'x', title = "<LOC replay_timeline_experimentals>Experimentals", glyph = 'experimental' },
    { key = 'c', title = "<LOC replay_timeline_commanders>Commanders lost", glyph = 'skull' },
    { key = 'g', title = "<LOC replay_timeline_game_enders>Game enders", glyph = 'ender' },
    { key = 'n', title = "<LOC replay_timeline_nukes>Nukes", glyph = 'nuke' },
    { key = 't', title = "<LOC replay_timeline_tech_levels>Tech levels", glyph = 'tech3' },
}
K.Rank = { c = 5, g = 4, n = 3, x = 2, k = 1, t = 0 }
K.Gold = 'ffffd76a'   -- game enders
K.Amber = 'ffffc02e'  -- nukes
K.WaveHeight = 15     -- the wave's reach above and below the groove at its highest (units)
K.WaveColumn = 4      -- the wave's columns (units); each is a control, so fewer are cheaper to draw

local bar = false
local status = false
local watcher = false
local hidden = false

--- Formats a number of ticks as `mm:ss`, or `h:mm:ss` from an hour
---@param ticks? number defaults to `0`
---@return string
local function FormatTicks(ticks)
    local seconds = math.floor(math.max(ticks or 0, 0) / 10)
    local hours = math.floor(seconds / 3600)
    local minutes = math.floor(math.mod(seconds, 3600) / 60)
    if hours > 0 then
        return string.format("%d:%02d:%02d", hours, minutes, math.mod(seconds, 60))
    end
    return string.format("%02d:%02d", minutes, math.mod(seconds, 60))
end

--- Moves the replay to a tick, either way, keeping the view
---@param tick number
function Seek(tick)
    ReplaySeek(math.floor(math.max(tick, 0)))
end

--- Before a new sim's first beat. Its units are new objects under the same ids, and FAF's ACU icons look units up
--- by id, so they would go on using the old ones; a change of focus army is what drops them.
function OnSimReplaced()
    import('/lua/ui/game/avatars.lua').FocusArmyChanged()
    import('/lua/ui/notify/notify.lua').KillAllWatchers()
end

--- Esc, before anything else it does: true when it stopped a move, or has to wait as the sim is being replaced
---@return boolean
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

--- The "Going to" panel above the bar while the replay moves
---@param parent Control
---@param anchor Control
---@return FlatPanel
local function CreateStatus(parent, anchor)
    local pal = Palette()
    local panel = FlatPanel.FlatPanel(parent, "ReplaySeekStatus", true)
    LayoutHelpers.SetDimensions(panel, 360, 58)
    LayoutHelpers.AtHorizontalCenterIn(panel, parent)
    panel.Bottom:Set(function() return anchor.Top() - Scale(8) end)
    panel.Depth:Set(K.BarDepth + 20)
    Look.Panel(panel)

    local title = Text(panel, "", 14, pal.text)
    LayoutHelpers.AtLeftTopIn(title, panel, 12, 11)

    local cancel = Look.TextButton(panel, "<LOC _Cancel>Cancel")
    LayoutHelpers.AtRightTopIn(cancel, panel, 8, 7)
    cancel.OnClick = function()
        ReplayCancelSeek()
    end

    local detail = Text(panel, "", 12, pal.core)
    detail.Right:Set(function() return cancel.Left() - Scale(10) end)
    detail.Top:Set(function() return panel.Top() + Scale(13) end)

    -- a channel with a lit fill; with no measure a lit block travels along it
    local track = Group(panel)
    LayoutHelpers.AtLeftIn(track, panel, 8)
    LayoutHelpers.AtRightIn(track, panel, 8)
    track.Width:Set(function() return track.Right() - track.Left() end)
    LayoutHelpers.SetHeight(track, 10)
    LayoutHelpers.AtBottomIn(track, panel, 7)
    track.Depth:Set(function() return panel.Depth() + 3 end)
    track:DisableHitTest()
    Look.Groove(track)
    local fill = Picture(track, 'level', 'ff' .. pal.glow, 2)
    LayoutHelpers.AtTopIn(fill, track, 3)
    LayoutHelpers.SetHeight(fill, 4)
    local swept = 0
    ---@param from number share of the channel, from 0 to 1
    ---@param length number share of the channel
    local function Place(from, length)
        local inset = Scale(3)
        local room = track.Width() - 2 * inset
        fill.Left:Set(math.floor(track.Left() + inset + from * room))
        fill.Width:Set(math.max(0, math.floor(length * room)))
    end
    local progressLine = {
        SetProgress = function(self, share)
            Place(0, math.min(1, math.max(0, share or 0)))
        end,
        Sweep = function(self, delta)
            swept = math.mod(swept + (delta or 0) / 1.5, 1)
            Place(0.8 * swept, 0.2)
        end,
    }
    progressLine:SetProgress(0)

    panel.Update = function(self, progress, delta)
        local back = progress.targetTick < progress.currentTick
        if progress.restarting then
            title:SetText(LOCF(back and "<LOC replay_timeline_going_back_to>Going back to %s"
                or "<LOC replay_timeline_going_to>Going to %s", FormatTicks(progress.targetTick)))
            detail:SetText("")
            progressLine:Sweep(delta)
            FlatPanel.SetVisible(cancel, false)
        else
            title:SetText(LOCF("<LOC replay_timeline_going_to>Going to %s", FormatTicks(progress.targetTick)))
            detail:SetText(FormatTicks(progress.currentTick))
            progressLine:SetProgress(progress.progress)
            FlatPanel.SetVisible(cancel, true)
        end
    end

    -- each part from its own alpha, where the flat panel's gives all of them the same
    panel.SetAlpha = function(self, opacity)
        Look.Fade(self, opacity)
    end
    panel:SetShown(false)
    return panel
end

--- The players, in the score's order, with their team (allies share one) and colour
---@return UIReplayPlayer[]
---@return number teamCount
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

--- A unit's name as the game shows it, from its blueprint id; nil when not known
---@param id? UnitId
---@return LocalizedString?
local function UnitName(id)
    local bp = id and __blueprints[id]
    if not bp then
        return nil
    end
    local name = bp.General and bp.General.UnitName
    if name then
        return LOC(name)
    end
    return bp.Description and LOC(bp.Description) or nil
end

--- A unit's icon file, as the build menu shows it, or nil
---@param id? UnitId
---@return FileName?
local function UnitIcon(id)
    local bp = id and __blueprints[id]
    local name = bp and bp.Display and bp.Display.IconName or id
    if not name then
        return nil
    end
    local path = UIUtil.UIFile('/icons/units/' .. name .. '_icon.dds', true)
    if path and DiskGetFileInfo(path) then
        return path
    end
    return nil
end

--- Returns an army's colour with its alpha, or white when it has none
---@param color? string
---@return Color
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

--- Returns an army's colour for thin lines on the dark panel: a dark one, such as purple, is lightened until it shows
---@param color? string
---@return string six hex digits
local function LineColor(color)
    color = ArmyColor(color)
    local r = tonumber(string.sub(color, 3, 4), 16) or 255
    local g = tonumber(string.sub(color, 5, 6), 16) or 255
    local b = tonumber(string.sub(color, 7, 8), 16) or 255
    local light = 0.3 * r + 0.59 * g + 0.11 * b
    local mix = light < 95 and (95 - light) / (255 - light) or 0
    return string.format('%02x%02x%02x', r + (255 - r) * mix, g + (255 - g) * mix, b + (255 - b) * mix)
end

--- Builds the bar. `keepMoments` when it is built again in the same replay (a new skin), so what was seen stays
---@param keepMoments? boolean defaults to `false`
---@return Group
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
    -- a team has the colour of its first player, as the game knows no colour of a team
    local teamColors = {}
    for _, p in players do
        teamColors[p.team] = teamColors[p.team] or 'ff' .. LineColor(p.color)
    end
    local totalTicks = GetReplayTotalTicks()

    -- open: 0 slim .. 1 the events view at full height
    local state = { open = 0, want = false, pinned = false, graph = false, ahead = true, off = {},
        restX = false, restY = false, restAt = false, outAt = false, shownVersion = -1, hover = false, watched = 0,
        drawnAt = 0, lostAt = {} }

    --- Returns the height of the open events view, in interface units
    ---@return number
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

    Look.Panel(bar)
    local area = Rect(bar, '00000000', 0)
    LayoutHelpers.FillParent(area, bar)
    -- what the mouse is over, for resting and leaving
    area:EnableHitTest()
    area.HandleEvent = function(self, event)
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

    local prev = Look.SignButton(row, 'prev', 24, "<LOC replay_timeline_previous_tip>Previous key moment")
    local play = Look.SignButton(row, 'play', 30, "<LOC replay_timeline_play_tip>Play or pause")
    local nextB = Look.SignButton(row, 'next', 24, "<LOC replay_timeline_next_tip>Next key moment")
    LayoutHelpers.AtLeftIn(prev, row, 8)
    LayoutHelpers.AtVerticalCenterIn(prev, row)
    play.Left:Set(function() return prev.Right() + Scale(2) end)
    LayoutHelpers.AtVerticalCenterIn(play, row)
    nextB.Left:Set(function() return play.Right() + Scale(2) end)
    LayoutHelpers.AtVerticalCenterIn(nextB, row)

    local current = Text(row, "00:00", 16, pal.core)
    current.Left:Set(function() return nextB.Right() + Scale(8) end)
    LayoutHelpers.AtVerticalCenterIn(current, row)

    -- the replay's length only with the eye open: it tells how long the match lasts
    local Prefs = import('/lua/user/prefs.lua')
    state.ahead = Prefs.GetFromCurrentProfile(K.AheadPref) == true
    ---@return string
    local function TotalText()
        return (state.ahead and totalTicks > 0) and FormatTicks(totalTicks) or "--:--"
    end
    local total = Text(row, TotalText(), 13, pal.soft)
    LayoutHelpers.AtVerticalCenterIn(total, row)

    -- Events is as wide as its label and its arrow, at the bar's right end; the eye sits just before it
    local open = Look.TextButton(row, "<LOC replay_timeline_events>Events",
        "<LOC replay_timeline_events_tip>Keep the events view open, or close it", 'up')
    open.Left:Set(function() return row.Right() - Scale(8) - open.Width() end)
    LayoutHelpers.AtVerticalCenterIn(open, row)

    local eye = Look.SignButton(row, 'eye', 30,
        "<LOC replay_timeline_ahead_tip>Show or hide what is still to come: the replay's length and the moments ahead")
    eye.Left:Set(function() return open.Left() - Scale(2) - eye.Width() end)
    LayoutHelpers.AtVerticalCenterIn(eye, row)
    eye:SetOn(state.ahead)

    -- the pin: the bar stays shown; without it the bar hides after the first seconds (saved with the profile)
    state.keep = Prefs.GetFromCurrentProfile(K.PinPref) == true
    state.bornAt = GetSystemTimeSeconds()
    -- game seconds played since the bar came: the first seconds count while the replay plays, not while it loads
    -- or is paused, and run faster at a higher replay speed; a jump forward ends them, one back does not restart them
    state.played = 0
    state.playedTick = GameTick()
    state.away = false
    local pin = Look.SignButton(row, 'pin', 24,
        "<LOC replay_timeline_pin_tip>Keep the bar shown. Otherwise it hides after the first seconds, until the mouse comes to the bottom")
    pin.Left:Set(function() return eye.Left() - Scale(2) - pin.Width() end)
    LayoutHelpers.AtVerticalCenterIn(pin, row)
    pin:SetOn(state.keep)
    pin.OnClick = function(self)
        state.keep = not state.keep
        self:SetOn(state.keep)
        Prefs.SetToCurrentProfile(K.PinPref, state.keep)
        Prefs.SavePreferences()
    end
    bar.mPin = pin
    bar.mTotal = total

    local scrubber = Scrubber(row, totalTicks, FormatTicks)
    bar.mScrubber = scrubber
    bar.mEye = eye
    scrubber.Left:Set(function() return math.max(row.Left() + Scale(K.GrooveLeft), current.Right() + Scale(8)) end)
    -- an hour-long replay's length is wider than the room kept for it, so the groove gets shorter
    scrubber.Right:Set(function()
        return math.min(row.Right() - Scale(K.GrooveRight), pin.Left() - Scale(6) - total.Width() - Scale(8))
    end)
    total.Left:Set(function() return scrubber.Right() + Scale(8) end)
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
    -- the groove and the knob are the look's
    scrubber.mGroove:SetSolidColor('00000000')
    Look.SetPicture(scrubber.mPlayed, 'level')
    Tint(scrubber.mPlayed, 'ff' .. pal.glow)
    scrubber.mPlayhead:SetSolidColor('00000000')
    local channel = Group(row)
    channel.Left:Set(function() return scrubber.Left() - Scale(3) end)
    channel.Right:Set(function() return scrubber.Right() + Scale(3) end)
    channel.Width:Set(function() return channel.Right() - channel.Left() end)
    channel.Height:Set(function() return Scale(10) end)
    channel.Top:Set(function() return math.floor(scrubber.Top() + (scrubber.Height() - channel.Height()) / 2) end)
    channel.Depth:Set(function() return scrubber.Depth() end)
    channel:DisableHitTest()
    Look.Groove(channel)
    local knob = Group(row)
    knob.Width:Set(function() return Scale(5) end)
    knob.Height:Set(function() return Scale(18) end)
    knob.Left:Set(function() return scrubber.mPlayhead.Left() + scrubber.mPlayhead.Width() / 2 - knob.Width() / 2 end)
    knob.Top:Set(function() return math.floor(scrubber.Top() + (scrubber.Height() - knob.Height()) / 2) end)
    knob.Depth:Set(function() return scrubber.Depth() + 7 end)
    knob:DisableHitTest()
    state.knob = knob -- hidden with the eye closed (the frame's update reads it here)
    Look.Knob(knob)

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
    ---@generic T : Control
    ---@param control T
    ---@return T
    local function ViewPart(control)
        table.insert(viewParts, control)
        return control
    end

    ---@param tick number
    ---@return number
    local function XOf(tick)
        return scrubber:XOf(tick)
    end
    --- Returns the middle of a player's lane
    ---@param index number
    ---@return number
    local function LaneY(index)
        local team = players[index] and players[index].team or 1
        return view.Top() + Scale(K.ViewTop + (index - 1) * K.Lane + (team - 1) * K.TeamGap + K.Lane / 2)
    end

    -- filters: one chip per kind of moment, with how many there are, and the army value graph
    local chips = {}
    for index, kind in K.Kinds do
        local chip = ViewPart(Look.Chip(view, kind.glyph, kind.title, "<LOC replay_timeline_filter_tip>Show or hide these", true))
        if index == 1 then
            LayoutHelpers.AtLeftTopIn(chip, view, 8, 7)
        else
            LayoutHelpers.RightOf(chip, chips[index - 1], 4)
        end
        chip:SetOn(true)
        chip.mKind = kind.key
        chip.OnClick = function(self)
            state.off[self.mKind] = not state.off[self.mKind] or nil
            self:SetOn(not state.off[self.mKind])
            state.shownVersion = -1
        end
        table.insert(chips, chip)
    end
    local graphChip = ViewPart(Look.Chip(view, nil, "<LOC replay_timeline_army_value>Army value",
        "<LOC replay_timeline_army_value_tip>Show the army value of the teams over time"))
    LayoutHelpers.AtRightTopIn(graphChip, view, 8, 7)
    -- how far the replay has been read ahead (its furthest prepared keyframe), beside the graph's chip
    local readAhead = ViewPart(Text(view, '', 11, pal.soft))
    readAhead.Right:Set(function() return graphChip.Left() - Scale(8) end)
    readAhead.Top:Set(function() return graphChip.Top() + (graphChip.Height() - readAhead.Height()) / 2 end)
    scrubber.mReadAhead = readAhead
    -- a narrow bar has no room for it between the chips
    readAhead.Fit = function(self, text)
        self:SetText(text)
        if self.Left() < chips[table.getn(chips)].Right() + Scale(8) then
            self:SetText('')
        end
    end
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
        -- the team's colour, which fades out to the right, every other lane a little less
        lane.bg = ViewPart(Picture(view, 'row', Alpha(string.sub(teamColors[p.team], 3), math.mod(i, 2) == 0 and 0x1c or 0x30), 1))
        lane.bg.Left:Set(function() return view.Left() + Scale(6) end)
        lane.bg.Right:Set(function() return view.Right() - Scale(6) end)
        lane.bg.Width:Set(function() return lane.bg.Right() - lane.bg.Left() end)
        lane.bg.Height:Set(function() return Scale(K.Lane - 2) end)
        lane.bg.Top:Set(function() return LaneY(i) - Scale(K.Lane / 2 - 1) end)
        LayoutHelpers.FillParent(ViewPart(Look.Backing(view)), lane.bg)
        -- the faction in the army's colour, or a dot
        lane.swatch = ViewPart(Look.FactionIcon(view, p.faction, 'ff' .. LineColor(p.color), 3))
        lane.swatch.Left:Set(function() return math.floor(lane.bg.Left() + Scale(4)) end)
        lane.swatch.Top:Set(function() return math.floor(LaneY(i) - lane.swatch.Height() / 2) end)
        lane.name = ViewPart(Text(view, p.name or LOCF("<LOC replay_timeline_player>Player %d", i), 13, 'ffffff'))
        lane.name.Left:Set(function() return lane.swatch.Right() + Scale(3) end)
        lane.name.Top:Set(function() return LaneY(i) - lane.name.Height() / 2 end)
        -- a long name gets smaller letters, and if it is still too long it ends before the lane
        for size = 12, 11, -1 do
            if lane.name.TextAdvance() > scrubber.Left() - Scale(4) - lane.name.Left() then
                lane.name:SetFont(UIUtil.bodyFont, size)
            end
        end
        lane.name.Right:Set(function() return scrubber.Left() - Scale(4) end)
        lane.name:SetClipToWidth(true)
        lane.dash = ViewPart(Rect(view, Alpha(pal.dim, 0x20), 2))
        lane.dash.Left:Set(scrubber.Left)
        lane.dash.Right:Set(scrubber.Right)
        lane.dash.Width:Set(function() return lane.dash.Right() - lane.dash.Left() end)
        lane.dash.Height:Set(1)
        lane.dash.Top:Set(function() return LaneY(i) end)
        lane.life = ViewPart(Picture(view, 'wire', 'ff' .. LineColor(p.color), 3))
        lane.life.Left:Set(scrubber.Left)
        lane.life.Height:Set(function() return Scale(8) end)
        lane.life.Width:Set(0)
        lane.life.Top:Set(function() return LaneY(i) - Scale(4) end)
        lane.count = ViewPart(Text(view, "0", 12, pal.soft))
        -- under these single digits the shadow looks like a line
        lane.count:SetDropShadow(false)
        lane.count.Right:Set(function() return lane.bg.Right() - Scale(6) end)
        lane.count.Top:Set(function() return LaneY(i) - lane.count.Height() / 2 end)
        lanes[i] = lane
    end

    -- the time grid: a line and a label every five minutes; with the eye closed only those already played (the frame
    -- shows and hides them), so neither their place nor their number tells the replay's length
    local grid = {}
    if totalTicks > 0 then
        for minute = 5, math.floor(totalTicks / 600), 5 do
            local tick = minute * 600
            local line = Rect(view, Alpha(pal.dim, 0x14), 1)
            line.Left:Set(function() return XOf(tick) end)
            line.Width:Set(1)
            line.Top:Set(function() return view.Top() + Scale(K.ViewTop) end)
            line.Bottom:Set(function() return view.Bottom() - Scale(K.ViewBottom) end)
            line.Height:Set(function() return line.Bottom() - line.Top() end)
            line:Hide()
            local label = Text(view, FormatTicks(tick), 11, pal.soft)
            label.Left:Set(function() return XOf(tick) - label.Width() / 2 end)
            label.Bottom:Set(function() return view.Bottom() - Scale(1) end)
            label:Hide()
            table.insert(grid, { tick = tick, line = line, label = label })
        end
    end
    bar.mGrid = grid

    -- the playhead's line down through the lanes to the groove
    state.playheadGlow = ViewPart(Picture(view, 'beam', 'ff' .. pal.glow, 7))
    state.playheadLine = ViewPart(Picture(view, 'beam', 'c0' .. pal.core, 9))
    for _, line in { state.playheadGlow, state.playheadLine } do
        local l = line
        l.Top:Set(function() return view.Top() + Scale(K.ViewTop) end)
        l.Bottom:Set(function() return row.Top() + Scale(K.SlimHeight / 2 - 9) end)
        l.Height:Set(function() return l.Bottom() - l.Top() end)
        -- placed from the start, the frame's update moves it
        l.Left:Set(scrubber.Left)
    end
    state.playheadGlow.Width:Set(function() return Scale(30) end)
    state.playheadLine.Width:Set(function() return Scale(12) end)

    -- the army value graph, under the lanes: a line for each team (mass built less mass lost, its players summed),
    -- the team's colour key on the left, and each team's value where the playhead stands
    local graphParts = {}
    ---@generic T : Control
    ---@param control T
    ---@return T
    local function GraphPart(control)
        table.insert(graphParts, control)
        return control
    end
    ---@param v number
    ---@return string
    local function Thousands(v)
        if v >= 1000 then
            return string.format("%dk", math.floor(v / 1000 + 0.5))
        end
        return string.format("%d", math.floor(v + 0.5))
    end
    ---@param playhead number tick
    local function DrawGraph(playhead)
        for _, c in graphParts do
            c:Destroy()
        end
        graphParts = {}
        if not state.graph or state.open < 0.99 then
            return
        end
        local limit = state.ahead and Events.Furthest() or math.min(playhead, Events.Furthest())
        local values = Events.Values(not state.ahead and limit or nil)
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
        local backing = GraphPart(Look.Backing(view))
        backing.Left:Set(view.Left() + Scale(6))
        backing.Width:Set(view.Width() - Scale(12))
        backing.Top:Set(math.floor(base - height - Scale(4)))
        backing.Height:Set(height + Scale(4))
        for k, alpha in { [0] = 0x80, [1] = 0x38 } do
            local line = GraphPart(Rect(view, Alpha(pal.dim, alpha / 2), 2))
            line.Left:Set(left)
            line.Width:Set(scrubber.Width())
            line.Top:Set(math.floor(base - k * height))
            line.Height:Set(1)
        end
        local px = XOf(playhead)
        for team, list in series do
            local color = teamColors[team]
            local lastY = false
            local atPlayhead = false
            for index, point in list do
                local x = left + point.x * step
                -- to the next point: with few samples or a wide bar there are columns without one
                local following = list[index + 1]
                local y = math.floor(base - point.v / top * height)
                local flat = GraphPart(Rect(view, color, 5))
                flat.Left:Set(x)
                flat.Width:Set(following and (following.x - point.x) * step or step)
                flat.Top:Set(y - 1)
                flat.Height:Set(2)
                if y < base then
                    local area = GraphPart(Picture(view, 'area', Alpha(string.sub(color, 3), 0x38), 3))
                    area.Left:Set(x)
                    area.Width:Set(following and (following.x - point.x) * step or step)
                    area.Top:Set(y)
                    area.Height:Set(base - y)
                end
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
                local tag = GraphPart(Rect(view, 'd8' .. pal.fill, 6))
                tag.Width:Set(Scale(40))
                tag.Height:Set(Scale(14))
                tag.Left:Set(side > 0 and px + Scale(7) or px - Scale(47))
                tag.Top:Set(atPlayhead.y - Scale(7) + (team == 1 and -Scale(7) or Scale(7)))
                local label = GraphPart(Text(view, Thousands(atPlayhead.v), 11, string.sub(color, 3), 7))
                LayoutHelpers.AtCenterIn(label, tag)
            end
        end
        local title = GraphPart(Text(view, "<LOC replay_timeline_army_value>Army value", 11, pal.text, 5))
        title.Left:Set(view.Left() + Scale(15))
        title.Top:Set(base - height + Scale(2))
        -- a short piece of the team's line; the rows of the teams after these would not fit
        for team = 1, math.min(teamCount, 3) do
            local key = GraphPart(Picture(view, 'wire', teamColors[team], 5))
            key.Left:Set(view.Left() + Scale(15))
            key.Width:Set(Scale(18))
            key.Height:Set(Scale(8))
            key.Top:Set(base - height + Scale(18 + (team - 1) * 16))
            local name = GraphPart(Text(view, LOCF("<LOC replay_timeline_team>Team %d", team), 11, 'ffffff', 5))
            name.Left:Set(view.Left() + Scale(39))
            name.Top:Set(math.floor(key.Top() + (key.Height() - name.Height()) / 2))
        end
    end

    -- the moments: small marks on the groove, tiles on the lanes
    local pips = {}
    local tiles = {}
    local card = false
    --- Returns the moments the filters and the eye let through
    ---@param playhead number tick
    ---@return UIReplayMoment[]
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
    ---@param m UIReplayMoment
    ---@return UnlocalizedString title
    ---@return UnlocalizedString detail
    local function Describe(m)
        local p = players[laneOf[m.p]] or {}
        if m.k == 'c' then
            local by = m.by and players[laneOf[m.by]]
            return "<LOC replay_timeline_commander_lost>Commander lost",
                by and LOCF("<LOC replay_timeline_destroyed_by>Destroyed by %s", by.name) or "<LOC replay_timeline_destroyed>Destroyed"
        elseif m.k == 'x' or m.k == 'g' then
            local name = UnitName(m.u)
            if name then
                return LOCF("<LOC replay_timeline_unit_finished>%s finished", name), p.name or ''
            elseif m.k == 'g' then
                return "<LOC replay_timeline_game_ender_finished>Game ender finished", p.name or ''
            end
            return m.n > 1 and LOCF("<LOC replay_timeline_experimentals_finished>%d experimentals finished", m.n)
                or "<LOC replay_timeline_experimental_finished>Experimental finished", p.name or ''
        elseif m.k == 'n' then
            return "<LOC replay_timeline_nuke_launched>Nuclear launch", p.name or ''
        elseif m.k == 't' then
            -- the first of the match, or of the player's team, says so
            local first, teamFirst = true, true
            for _, o in Events.Moments() do
                if o.k == 't' and o.lv == m.lv and o.t < m.t then
                    first = false
                    local q = players[laneOf[o.p]]
                    if q and q.team == p.team then
                        teamFirst = false
                    end
                end
            end
            local title
            if first then
                title = LOCF("<LOC replay_timeline_first_factory_match>First Tech %d factory of the match", m.lv or 2)
            elseif teamFirst and teamCount > 1 then
                title = LOCF("<LOC replay_timeline_first_factory_team>First Tech %d factory of team %d", m.lv or 2, p.team or 1)
            else
                title = LOCF("<LOC replay_timeline_first_factory>First Tech %d factory", m.lv or 2)
            end
            return title, p.name or ''
        end
        return m.n > 1 and LOCF("<LOC replay_timeline_experimentals_lost>%d experimentals lost", m.n)
            or "<LOC replay_timeline_experimental_lost>Experimental lost", p.name or ''
    end
    local function HideCard()
        if card then
            card:Destroy()
            card = false
        end
    end
    --- Shows what the moments of a tile are
    ---@param group { x: number, moments: UIReplayMoment[] }
    ---@param anchorX number
    ---@param anchorY number
    local function ShowCard(group, anchorX, anchorY)
        HideCard()
        card = Group(parent)
        card.Depth:Set(K.BarDepth + 40)
        local rows = table.getn(group.moments)
        card.Height:Set(Scale(rows * 34 + 12))
        card.Bottom:Set(anchorY - Scale(10))
        local width = Scale(240)
        for i, m in group.moments do
            local title, detail = Describe(m)
            local y = (i - 1) * 34 + 7
            local t1 = Text(card, title, 13, 'ffffff', 5)
            LayoutHelpers.AtLeftTopIn(t1, card, 10, y)
            local t2 = Text(card, FormatTicks(m.t), 12, Palette().core, 5)
            LayoutHelpers.AtRightTopIn(t2, card, 10, y)
            local t3 = Text(card, detail, 12, Palette().soft, 5)
            LayoutHelpers.AtLeftTopIn(t3, card, 10, y + 16)
            width = math.max(width, t1.Width() + t2.Width() + Scale(30), t3.Width() + Scale(20))
        end
        card.Width:Set(width)
        card.Left:Set(math.max(bar.Left(), math.min(bar.Right() - width, math.floor(anchorX - width / 2))))
        Look.Box(card)
        card:DisableHitTest(true)
    end
    ---@param m UIReplayMoment
    ---@param x number
    ---@param y number
    ---@param size number in interface units
    ---@param parentControl Control
    ---@param depth number above the parent
    ---@return Group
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
    -- handling are drawn by separate functions
    ---@param shown UIReplayMoment[]
    ---@param playhead number tick
    local function DrawPips(shown, playhead)
        for _, p in pips do
            p:Destroy()
        end
        pips = {}
        local counts = {}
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
            local shape = ({ c = { 'skull', 17, K.Bad }, g = { 'ender', 17, K.Gold }, n = { 'nuke', 17, K.Amber } })[m.k]
            if shape then
                pip = MarkFor(m, XOf(m.t), y, shape[2], row, 9)
                LayoutHelpers.AtCenterIn(Sign(pip, shape[1], shape[2], shape[3], 1), pip)
            elseif m.k == 't' then
                pip = MarkFor(m, XOf(m.t), y, 6, row, 9)
                LayoutHelpers.FillParent(Picture(pip, 'dot', 'ff' .. Palette().soft, 1), pip)
            else
                pip = MarkFor(m, XOf(m.t), y, 8, row, 9)
                local r = Rect(pip, m.k == 'k' and 'ff' .. Palette().off or teamColors[p.team], 1)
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
    ---@param tile Group
    ---@param g { x: number, moments: UIReplayMoment[] }
    local function TileEvents(tile, g)
        tile:EnableHitTest()
        tile.HandleEvent = function(self, event)
            if event.Type == 'MouseEnter' then
                state.hover = true
                ShowCard(g, g.x, self.Top())
            elseif event.Type == 'MouseExit' then
                state.hover = false
                HideCard()
                if state.tilesSkipped then
                    state.shownVersion = -1
                end
            elseif (event.Type == 'ButtonPress' or event.Type == 'ButtonDClick') and event.Modifiers.Left then
                -- the jump can put this tile ahead of the playhead, where the closed eye hides it
                state.hover = false
                state.shownVersion = -1
                HideCard()
                Seek(g.moments[1].t - K.EarlyTicks)
                return true
            end
            return false
        end
    end
    ---@param shown UIReplayMoment[]
    ---@param playhead number tick
    local function DrawTiles(shown, playhead)
        -- a destroyed tile gets no MouseExit, so its card would stay up and keep the view open
        if state.open < 0.99 then
            state.hover = false
            HideCard()
        elseif state.hover then
            state.tilesSkipped = true
            return
        end
        state.tilesSkipped = false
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
                local rim = top.k == 'c' and K.Bad or top.k == 'g' and K.Gold or 'ff' .. LineColor(p.color)
                for depth, name in { 'tile-fill', 'tile-line' } do
                    -- the texture reaches 2 units out of the tile
                    local face = Picture(tile, name, depth == 1 and 'ff26323a' or 'ff' .. string.sub(rim, 3), depth)
                    LayoutHelpers.FillParentFixedBorder(face, tile, -2)
                end
                -- the unit's own icon for experimentals and game enders, else the kind's picture
                local icon = (top.k == 'x' or top.k == 'k' or top.k == 'g') and UnitIcon(top.u)
                if icon then
                    local picture = Bitmap(tile, icon)
                    picture:DisableHitTest()
                    LayoutHelpers.FillParentFixedBorder(picture, tile, 2)
                    picture.Depth:Set(function() return tile.Depth() + 3 end)
                    if top.k == 'k' then
                        picture:SetAlpha(0.6)
                    end
                else
                    local look = ({ c = { 'skull', K.Bad }, n = { 'nuke', K.Amber }, g = { 'ender', K.Gold },
                        t = { top.lv == 3 and 'tech3' or 'tech2' } })[top.k] or { 'experimental' }
                    LayoutHelpers.AtCenterIn(Sign(tile, look[1], 20, look[2] or 'ff' .. Palette().core, 3), tile)
                end
                if top.k == 'k' then
                    local lost = Sign(tile, 'skull', 14, K.Bad, 4)
                    LayoutHelpers.AtRightIn(lost, tile, -3)
                    LayoutHelpers.AtBottomIn(lost, tile, -3)
                end
                if table.getn(g.moments) > 1 then
                    local badge = Text(tile, tostring(table.getn(g.moments)), 11, 'ffffff', 6)
                    LayoutHelpers.AtRightTopIn(badge, tile, -4, -6)
                end
                if top.t > playhead then
                    tile:SetAlpha(0.75, true)
                end
                TileEvents(tile, g)
                table.insert(tiles, tile)
            end
        end
    end
    -- the wave on the groove: the mass every army lost, per column of a few pixels, smoothed, reaching up and down
    -- from the groove. Full height is the 90th percentile of the columns, not the largest: a game's end (a defeated
    -- army loses every unit at once) loses tens of times more than any fight, and would flatten the rest; the square
    -- root lets the smaller fights show beside the large ones
    local waves = {}
    --- Destroys the wave's columns after the first `count`
    ---@param count number
    local function TrimWave(count)
        for index = table.getn(waves), count + 1, -1 do
            waves[index]:Destroy()
            table.remove(waves, index)
        end
    end
    ---@param playhead number tick
    local function DrawWave(playhead)
        local limit = state.ahead and Events.Furthest() or math.min(playhead, Events.Furthest())
        local list, every = Events.Heat(not state.ahead and limit or nil)
        local column = math.max(2, Scale(K.WaveColumn))
        local left = scrubber.Left()
        local sums = {}
        for _, stretch in list do
            if stretch.t <= limit then
                local first = math.floor((XOf(stretch.t) - left) / column)
                local last = math.max(first, math.floor((XOf(math.min(stretch.t + every, limit)) - left) / column))
                for c = first, last do
                    sums[c] = (sums[c] or 0) + stretch.v / (last - first + 1)
                end
            end
        end
        local smooth = {}
        for c, v in sums do
            for d = -2, 2 do
                smooth[c + d] = (smooth[c + d] or 0) + v * (3 - math.abs(d)) / 9
            end
        end
        local sorted = {}
        for _, v in smooth do
            if v > 0 then
                table.insert(sorted, v)
            end
        end
        local count = table.getn(sorted)
        if count == 0 then
            TrimWave(0)
            return
        end
        table.sort(sorted)
        local top = sorted[math.max(1, math.ceil(count * 0.9))]
        local grooveY = scrubber.Top() + scrubber.Height() / 2
        local reach = Scale(K.WaveHeight)
        local color = Alpha(Palette().glow, 0x90)
        -- the columns of the last time are used again: this runs every second, and new controls are expensive
        local used = 0
        for c, v in smooth do
            local h = math.floor(reach * math.sqrt(math.min(1, v / top)))
            local x = left + c * column
            if h >= 1 and x >= left and x < scrubber.Right() then
                used = used + 1
                local w = waves[used]
                if not w then
                    w = Picture(row, 'wave', color, 3)
                    table.insert(waves, w)
                end
                w.Left:Set(x)
                w.Width:Set(column)
                w.Top:Set(math.floor(grooveY - h))
                w.Height:Set(2 * h)
            end
        end
        TrimWave(used)
    end
    --- Returns where the previous or the next key moment's click goes to, or nil when there is none. With the eye closed
    --- only what was watched counts: the moments still to come are known, and would give the game away
    ---@param direction 1 | -1
    ---@param playhead number tick
    ---@return number?
    local function MomentFrom(direction, playhead)
        local best = nil
        for _, m in Shown(state.ahead and 1e12 or state.watched) do
            local target = m.t - K.EarlyTicks
            if direction > 0 and target > playhead + 10 and (not best or target < best) then
                best = target
            elseif direction < 0 and target < playhead - 10 and (not best or target > best) then
                best = target
            end
        end
        return best
    end
    ---@param direction 1 | -1
    local function NextMoment(direction)
        local target = MomentFrom(direction, GameTick())
        if target then
            Seek(target)
        end
    end
    --- Greys the previous and next buttons while their click would do nothing. It counts from the replay's own tick, as the
    --- click does, and not from the playhead, which stands at the target during a move
    ---@param tick number
    state.UpdateSkips = function(tick)
        state.skipsAt = math.floor(tick / 10)
        prev:SetIdle(not MomentFrom(-1, tick))
        nextB:SetIdle(not MomentFrom(1, tick))
    end
    ---@param playhead number tick
    local function DrawMoments(playhead)
        -- the tick of each lane's first commander loss, kept as the frame's update needs it for every lane
        state.lostAt = {}
        for _, m in Events.Moments() do
            local lane = m.k == 'c' and laneOf[m.p]
            if lane then
                state.lostAt[lane] = math.min(m.t, state.lostAt[lane] or m.t)
            end
        end

        local shown = Shown(playhead)
        DrawWave(playhead)
        DrawPips(shown, playhead)
        DrawTiles(shown, playhead)
        state.UpdateSkips(GameTick())
    end

    ---@param want boolean
    ---@param pinned boolean
    local function SetOpen(want, pinned)
        state.want = want
        state.pinned = pinned and true or false
        open.mSign:SetSign(want and 'down' or 'up')
        state.restAt = false
        HideCard()
    end

    prev.OnClick = function() NextMoment(-1) end
    nextB.OnClick = function() NextMoment(1) end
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
        total:SetText(TotalText())
        Prefs.SetToCurrentProfile(K.AheadPref, state.ahead)
        Prefs.SavePreferences()
        state.shownVersion = -1
    end
    open.OnClick = function()
        if state.want then
            SetOpen(false, false)
            -- closed by hand: resting opens it again only after the mouse has left the bar
            state.closed = true
        else
            SetOpen(true, true)
        end
    end

    bar.mSetOpen = SetOpen
    bar.mState = state
    bar.mGraph = graphChip
    bar.mOpen = open
    -- for replay_timeline_debug.lua: this state is only in upvalues
    bar.mDebug = { Tiles = function() return tiles end, chips = chips, eye = eye,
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
        Events.Poll()
        local progress = ReplaySeekProgress()
        local tick = GameTick()
        local playhead = progress and progress.targetTick or tick
        if tick > state.playedTick then
            state.played = state.played + (tick - state.playedTick) / 10 -- the sim runs 10 ticks a game second
        end
        state.playedTick = tick
        state.watched = math.max(state.watched, tick)

        -- the mouse: resting on the bar opens the view, leaving it closes it unless Events keeps it open
        local mouse = GetMouseScreenPos()
        local mx, my = mouse[1], mouse[2]
        local inside = mx == mx and my == my and mx >= bar.Left() and mx <= bar.Right()
            and my >= bar.Top() and my <= bar.Bottom()
        local now = GetSystemTimeSeconds()
        if inside then
            state.outAt = false
            local overButton = my >= row.Top() and (mx < scrubber.Left() or mx > scrubber.Right())
            if not state.want and not state.closed and not overButton and not scrubber:IsDragging() then
                if not state.restAt or math.abs(mx - state.restX) > Scale(K.RestStill)
                    or math.abs(my - state.restY) > Scale(K.RestStill)
                then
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
            state.closed = false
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

        -- shown while pinned, in the replay's first seconds (Options: Replay bar shows for), with the mouse near the
        -- bottom or on the bar, with the events view open, or while the replay moves; else it fades out
        local restTop = parent.Bottom() - Scale(K.BarBottom + K.SlimHeight + K.Reveal)
        -- right after a click the position can read as not a number for a moment: the last answer holds then
        local near = state.near
        if mx == mx and my == my then
            near = my >= restTop and mx >= bar.Left() - Scale(K.Reveal) and mx <= bar.Right() + Scale(K.Reveal)
            state.near = near
        end
        local intro = import('/lua/user/prefs.lua').GetOption(K.ShowPref)
        if type(intro) ~= 'number' then
            intro = K.ShowSeconds
        end
        state.away = not (state.keep or intro < 0 or state.played < intro or near or inside or state.want or
            progress ~= nil or scrubber:IsDragging())

        -- SetHidden shows every child again, so it runs only on a change, and the view's parts follow it; the engine
        -- fades the whole bar (its children keep their own alphas), at once with Reduce motion
        local hide = (hidden or state.away) and not progress and not scrubber:IsDragging() and true or false
        if hide ~= shownHidden then
            -- the first answer (the bar just made) and Reduce motion take effect at once
            local still = shownHidden == nil or import('/lua/user/prefs.lua').GetOption('scfa_reduce_motion')
            shownHidden = hide
            if bar.SetHideTransition then
                bar:SetHideTransition(not still and { alpha = { 1, 0 }, seconds = K.FadeOutSeconds, ease = 'linear' } or nil)
                bar:SetShowTransition(not still and { alpha = { 0, 1 }, seconds = K.FadeInSeconds, ease = 'linear' } or nil)
            end
            bar:SetHidden(hide)
            if not hide then
                local full = state.open >= 0.99
                for _, c in viewParts do
                    if full then c:Show() else c:Hide() end
                end
            end
        end
        if not bar:IsHidden() then
            -- the eye closed: the groove spans the replay so far and a light sweeps along it, so neither the played
            -- part nor the knob tells how far into the replay this is
            if scrubber.mConcealed == state.ahead then
                scrubber:SetConcealed(not state.ahead)
                if scrubber.mSweep then
                    Look.SetPicture(scrubber.mSweep, 'sweep')
                    Tint(scrubber.mSweep, 'ff' .. Palette().core)
                end
                state.shownVersion = -1
            end
            -- every frame: the bar shown again shows all its children
            if state.knob:IsHidden() == state.ahead then
                state.knob:SetHidden(not state.ahead)
            end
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
                scrubber.mReadAhead:Fit((furthest > playhead and state.ahead) and LOCF("<LOC replay_timeline_reading_ahead>Reading ahead %s", FormatTicks(furthest)) or '')
            end
            if not scrubber:IsDragging() then
                current:SetText(FormatTicks(playhead))
            end
            local paused = SessionIsPaused()
            if paused ~= shownPaused then
                shownPaused = paused
                play:SetOn(not paused)
            end
            -- the grid: in the open view, the lines the eye allows (the bar shown again showed them all)
            for _, g in grid do
                local show = state.open >= 0.99 and (state.ahead or g.tick <= playhead)
                if g.line:IsHidden() == show then
                    g.line:SetHidden(not show)
                    g.label:SetHidden(not show)
                end
            end
            -- the lanes' lines run to the playhead, or to the commander's loss
            if state.open >= 0.99 then
                for i, lane in lanes do
                    local endTick = math.min(playhead, state.lostAt[i] or playhead)
                    lane.life.Width:Set(math.max(0, XOf(endTick) - scrubber.Left()))
                end
                local x = XOf(playhead)
                state.playheadGlow.Left:Set(x - math.floor(state.playheadGlow.Width() / 2))
                state.playheadLine.Left:Set(x - math.floor(state.playheadLine.Width() / 2))
            end
            -- redraw the moments when there are new ones or the playhead crossed a second, at most once a second (the
            -- hidden process adds some every half second, and a fast replay crosses many seconds); a change of the view
            -- itself (shownVersion -1) at once
            local version = Events.Version()
            local changed = version ~= state.shownVersion or math.floor(playhead / 10) ~= math.floor(shownPlayhead / 10)
            if changed and (state.shownVersion == -1 or now - state.drawnAt >= 1) then
                state.drawnAt = now
                state.shownVersion = version
                shownPlayhead = playhead
                DrawMoments(playhead)
                DrawGraph(playhead)
            elseif math.floor(tick / 10) ~= state.skipsAt then
                -- during a move the playhead stands still, but the replay runs
                state.UpdateSkips(tick)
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

--- Keeps the events view open (as Events does) or closes it, and shows or hides its army value graph
---@param open boolean
---@param graph? boolean defaults to leaving the graph as it is
function ShowEvents(open, graph)
    if not bar then
        return
    end
    bar.mSetOpen(open and true or false, open and true or false)
    if graph ~= nil and (graph and true or false) ~= bar.mState.graph then
        bar.mGraph:OnClick()
    end
end

--- Returns the bar, for replay_timeline_debug.lua
---@return Group | false
function GetBar()
    return bar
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
--- no old one to call this on, and the hotkey builds the bar again once the file is fixed (`Toggle`)
---@param newModule table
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
