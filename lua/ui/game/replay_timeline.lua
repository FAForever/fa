-- The replay viewer's timeline: a slim bar at the bottom of the screen, and an events view that grows upward from it.
--
-- The bar has the previous and next key moment, play and pause, the time, the groove with the replay's key moments as
-- small marks over a wave of how much was destroyed when, its length, the eye (show or hide what is still to come),
-- and the pin. It shows for the replay's first seconds (an option) and fades out, as its end time would tell how long the
-- match lasts. An arrow at the bottom of the screen stands for it then. The mouse near there brings it back, and the pin
-- keeps it. It makes room for the construction panel, which has the same place.
--
-- The events view opens while the mouse is on the Events tab under the bar, and a click on the tab keeps it open. It has a
-- lane for each player with the moments on it, filters, and the teams' mass value over time. A click on a moment goes there
-- five seconds early.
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
local Graph = import('/lua/ui/game/replay_timeline_graph.lua')
local LazyVar = import('/lua/lazyvar.lua').Create

local Scale = LayoutHelpers.ScaleNumber
local Palette = Look.Palette
local Picture = Look.Picture
local Text = Look.Text

-- the bar's sizes, times and colours, in one table: Lua 5.0 allows a function 32 upvalues
local K = {}
K.BarWidth = 986
K.SlimHeight = 42
K.BarBottom = 2
K.TabWidth = 220       -- of the Events tab, which peeks out under the bar
K.TabHeight = 16
K.BarDepth = 9500
K.GrooveLeft = 152     -- from the bar's left: clear of the time with the knob at the start
K.GrooveRight = 112    -- from the bar's right
K.Lane = 24
K.TeamGap = 6         -- between one team's lanes and the next's
K.ViewTop = 37         -- the filters' row, above the first lane
K.ViewBottom = 15      -- below the last lane, the time labels
K.Marker = 22
K.MarkerJoin = 23      -- markers of one lane closer than this (units) share one tile
K.StackStep = 3        -- how far each of the boxes behind a shared tile sticks out
K.LeaveSeconds = 0.45
K.LostSeconds = 0.5    -- how long the mouse's last place holds while the engine gives none
K.CheckSeconds = 1     -- how often the armies are looked at, for new teams and defeats
K.StaleSeconds = 2.5   -- after a jump, GetArmiesTable still has the armies from before it for up to 2 seconds
K.GrowSeconds = 0.18
K.EarlyTicks = 50      -- a click on a moment goes this much before it
K.FadeSeconds = 0.12
K.KeyframeRefreshSeconds = 1
K.ToggleKey = 'Ctrl-T'
K.ShowPref = 'scfa_replay_bar_seconds' -- how long the bar shows when a replay starts (Options; -1: never hides)
K.ShowSeconds = 15     -- that option's default; seconds of the replay's game time, not of the clock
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

--- What lasts for as long as the replay does, also when the bar is built again (a new skin, or new teams)
---@class UIReplayTimelineSession
---@field watched number                # the furthest tick watched, until the player has it forgotten
---@field played number                 # game seconds played since the bar came
---@field locked boolean                # the Events tab keeps the events view open
---@field graph boolean                 # the events view shows the graph
---@field logarithmic boolean           # the graph's scale
---@field off table<string, true>       # kinds of moments that are filtered out

---@return UIReplayTimelineSession
local function NewSession()
    return { watched = 0, played = 0, locked = false, graph = false, logarithmic = false, off = {} }
end

local session = NewSession()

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

--- Keeps the events view open or lets it go, as the Events tab does (the touch HUD's Time button). In a replay
--- with no bar it builds the bar first.
function TogglePinned()
    if not bar and SessionIsReplay() then
        Create()
    end
    if bar then
        bar.mSetLocked(not session.locked)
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

--- Returns who is in which team, to see when that changes
---@param players UIReplayPlayer[]
---@return string
local function TeamKey(players)
    local key = ''
    for _, p in players do
        key = key .. p.army .. ':' .. p.team .. ' '
    end
    return key
end

--- Whether the construction panel shows where the bar is. In the left layout it has another place
---@return boolean
local function IsCovered()
    if UIUtil.currentLayout == 'left' then
        return false
    end
    local controls = import('/lua/ui/game/construction.lua').controls
    local group = controls and controls.constructionGroup
    return group and not group:IsHidden() or false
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

--- Builds the bar. `again` when it is built again in the same replay (a new skin, or new teams), so what was seen stays
---@param again? boolean defaults to `false`
---@return Group
function Create(again)
    if bar then
        return bar
    end
    local parent = GetFrame(0)
    local pal = Palette()
    if not again then
        Events.Reset()
        session = NewSession()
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

    -- `want`: the events view is open or opening. `over`: the part of the bar the mouse is on
    local state = { want = session.locked, ahead = true, outAt = false, shownVersion = -1, hover = false, drawnAt = 0,
        over = false, near = false, nearAt = 0, teamKey = TeamKey(players), checkedAt = 0, jumpedAt = 0 }

    local graph = false
    local lanesHeight = K.ViewTop + K.Lane * table.getn(players) + K.TeamGap * math.max(0, teamCount - 1)
    --- Returns the height of the open events view, in interface units
    ---@return number
    local function FullHeight()
        return lanesHeight + K.ViewBottom + (session.graph and graph.Height or 0)
    end
    -- how much of that is out. It moves over a moment, and the view's contents with it
    local extra = LazyVar(0)

    --- Notes when the mouse is on a part of the bar. On faf-re the mouse has no position while it is over a control
    ---@generic T : Control
    ---@param control T
    ---@return T
    local function Watch(control)
        local Handle = control.HandleEvent
        control.HandleEvent = function(self, event)
            if event.Type == 'MouseEnter' then
                state.over = self
            elseif event.Type == 'MouseExit' and state.over == self then
                state.over = false
            end
            return Handle(self, event)
        end
        return control
    end

    bar = Group(parent, "ReplayTimelineBar")
    bar.Width:Set(function() return math.min(parent.Width() - Scale(40), Scale(K.BarWidth)) end)
    LayoutHelpers.AtHorizontalCenterIn(bar, parent)
    bar.Bottom:Set(function() return parent.Bottom() - Scale(K.BarBottom + K.TabHeight) end)
    bar.Height:Set(function() return Scale(K.SlimHeight + extra()) end)
    bar.Top:Set(function() return bar.Bottom() - bar.Height() end)
    bar.Depth:Set(K.BarDepth)

    Look.Panel(bar)
    local area = Look.Rect(bar, '00000000', 0)
    LayoutHelpers.FillParent(area, bar)
    -- what the mouse is over, for resting and leaving
    area:EnableHitTest()
    area.HandleEvent = function(self, event)
        return false
    end
    Watch(area)

    -- the slim row, at the bar's bottom
    local row = Group(bar)
    row.Left:Set(bar.Left)
    row.Right:Set(bar.Right)
    row.Bottom:Set(bar.Bottom)
    row.Height:Set(function() return Scale(K.SlimHeight) end)
    row.Width:Set(function() return row.Right() - row.Left() end)
    row.Top:Set(function() return row.Bottom() - row.Height() end)
    row.Depth:Set(function() return bar.Depth() + 2 end)

    local prev = Look.SignButton(row, 'prev', 24, { text = "<LOC replay_timeline_previous_tip>Previous key moment" })
    local play = Look.SignButton(row, 'play', 30, { text = "<LOC replay_timeline_play_tip>Play or pause" })
    local nextB = Look.SignButton(row, 'next', 24, { text = "<LOC replay_timeline_next_tip>Next key moment" })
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

    -- the Events tab peeks out under the bar
    local open = Look.Tab(bar, "<LOC replay_timeline_events>Events",
        { text = "<LOC replay_timeline_keep_events_tip>Keep events open" })
    open.Width:Set(function() return Scale(K.TabWidth) end)
    open.Height:Set(function() return Scale(K.TabHeight) end)
    open.Top:Set(bar.Bottom)
    LayoutHelpers.AtHorizontalCenterIn(open, bar)
    open:SetOn(session.locked)

    local eye = Look.SignButton(row, 'eye', 30, { text = "<LOC replay_timeline_spoilers>Show spoilers",
        body = "<LOC replay_timeline_spoilers_tip>Shows the replay's length and future events. Right-click to hide the future watch history." })
    eye.Left:Set(function() return row.Right() - Scale(8) - eye.Width() end)
    LayoutHelpers.AtVerticalCenterIn(eye, row)
    eye:SetOn(state.ahead)

    -- the pin: the bar stays shown; without it the bar hides after the first seconds (saved with the profile)
    state.keep = Prefs.GetFromCurrentProfile(K.PinPref) == true
    -- `session.played`: the first seconds count while the replay plays, not while it loads
    -- or is paused, and run faster at a higher replay speed; a jump forward ends them, one back does not restart them
    state.playedTick = GameTick()
    state.away = false
    local pin = Look.SignButton(row, 'pin', 24, { text = "<LOC replay_timeline_pin>Pin timeline",
        body = "<LOC replay_timeline_pin_tip>Keeps the timeline on the screen." })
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
    scrubber:ForgetAfter(session.watched)
    Watch(scrubber.mCatcher)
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
    Look.Tint(scrubber.mPlayed, 'ff' .. pal.glow)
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
    Look.Knob(knob)

    -- the events view, above the slim row
    local view = Group(bar)
    view.Left:Set(bar.Left)
    view.Right:Set(bar.Right)
    view.Top:Set(bar.Top)
    view.Bottom:Set(row.Top)
    view.Width:Set(function() return view.Right() - view.Left() end)
    view.Height:Set(function() return view.Bottom() - view.Top() end)
    view.Depth:Set(function() return bar.Depth() + 3 end)
    view:DisableHitTest()

    -- the view's contents hang from its upper edge, so they slide with the panel. A part shows once it is clear of the slim
    -- row, and if it has one, while `mWhen` says so
    local viewParts = {}
    ---@generic T : Control
    ---@param control T
    ---@return T
    local function ViewPart(control)
        table.insert(viewParts, control)
        return control
    end
    -- the parts that run down the whole view: they only need some of it
    local tallParts = {}
    local tiles = {}
    ---@param control Control
    ---@param shows boolean
    local function SetShown(control, shows)
        if control:IsHidden() == shows then
            control:SetHidden(not shows)
        end
    end
    local function UpdateParts()
        local lowest = extra() > 0 and row.Top() - Scale(K.ViewBottom) + 1 or -1
        local function Update(part)
            SetShown(part, part.Bottom() <= lowest and (not part.mWhen or part.mWhen()))
        end
        for _, part in viewParts do
            Update(part)
        end
        for _, tile in tiles do
            Update(tile)
        end
        graph.ForEach(Update)
        for _, part in tallParts do
            SetShown(part, extra() > K.ViewTop + K.ViewBottom)
        end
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

    -- filters: one chip per kind of moment, with how many there are, and the graph's two switches
    local chips = {}
    for index, kind in K.Kinds do
        local chip = ViewPart(Watch(Look.Chip(view, kind.glyph, kind.title,
            { text = LOCF("<LOC replay_timeline_toggle_tip>Toggle %s", kind.title) }, true)))
        if index == 1 then
            LayoutHelpers.AtLeftTopIn(chip, view, 8, 7)
        else
            LayoutHelpers.RightOf(chip, chips[index - 1], 4)
        end
        chip.mKind = kind.key
        chip:SetOn(not session.off[kind.key])
        chip.OnClick = function(self)
            session.off[self.mKind] = not session.off[self.mKind] or nil
            self:SetOn(not session.off[self.mKind])
            state.shownVersion = -1
        end
        table.insert(chips, chip)
    end
    local graphChip = ViewPart(Watch(Look.Chip(view, nil, "<LOC replay_timeline_mass_value>Mass Value",
        { text = "<LOC replay_timeline_mass_value>Mass Value",
            body = "<LOC replay_timeline_mass_value_tip>Mass built minus mass lost" })))
    LayoutHelpers.AtRightTopIn(graphChip, view, 8, 7)
    graphChip:SetOn(session.graph)
    graphChip.OnClick = function(self)
        session.graph = not session.graph
        self:SetOn(session.graph)
        state.shownVersion = -1
    end
    local logChip = ViewPart(Watch(Look.Chip(view, nil, "<LOC replay_timeline_log_scale>Log",
        { text = "<LOC replay_timeline_log_scale_title>Logarithmic scale",
            body = "<LOC replay_timeline_log_scale_tip>Makes early changes easier to see" })))
    logChip.Left:Set(function() return graphChip.Left() - Scale(4) - logChip.Width() end)
    logChip.Top:Set(graphChip.Top)
    logChip.mWhen = function() return session.graph end
    logChip:SetOn(session.logarithmic)
    logChip.OnClick = function(self)
        session.logarithmic = not session.logarithmic
        self:SetOn(session.logarithmic)
        state.shownVersion = -1
    end

    -- lanes
    local lanes = {}
    for laneIndex, p in players do
        -- a copy: in Lua 5.0 the layout functions below would see the loop's variable after the loop, nil
        local i = laneIndex
        local lane = {}
        -- the team's colour, which fades out to the right, every other lane a little less
        lane.bg = ViewPart(Picture(view, 'row', Look.Alpha(string.sub(teamColors[p.team], 3), math.mod(i, 2) == 0 and 0x1c or 0x30), 1))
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
        lane.dash = ViewPart(Look.Rect(view, Look.Alpha(pal.dim, 0x20), 2))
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
        lanes[i] = lane
    end

    -- the time grid: a line and a label every five minutes; with the eye closed only those already played (the frame
    -- shows and hides them), so neither their place nor their number tells the replay's length
    local grid = {}
    if totalTicks > 0 then
        for minute = 5, math.floor(totalTicks / 600), 5 do
            local tick = minute * 600
            local line = Look.Rect(view, Look.Alpha(pal.dim, 0x14), 1)
            line.Left:Set(function() return XOf(tick) end)
            line.Width:Set(1)
            line.Top:Set(function() return view.Top() + Scale(K.ViewTop) end)
            line.Bottom:Set(function() return view.Bottom() - Scale(K.ViewBottom) end)
            line.Height:Set(function() return math.max(0, line.Bottom() - line.Top()) end)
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
    state.playheadGlow = Picture(view, 'beam', 'ff' .. pal.glow, 7)
    state.playheadLine = Picture(view, 'beam', 'c0' .. pal.core, 9)
    for _, line in { state.playheadGlow, state.playheadLine } do
        local l = line
        l.Top:Set(function() return view.Top() + Scale(K.ViewTop) end)
        l.Bottom:Set(function() return row.Top() + Scale(K.SlimHeight / 2 - 9) end)
        l.Height:Set(function() return math.max(0, l.Bottom() - l.Top()) end)
        table.insert(tallParts, l)
        -- placed from the start, the frame's update moves it
        l.Left:Set(scrubber.Left)
    end
    state.playheadGlow.Width:Set(function() return Scale(30) end)
    state.playheadLine.Width:Set(function() return Scale(12) end)

    graph = Graph.Create(view, scrubber, players, teamColors, function() return view.Top() + Scale(lanesHeight) end)

    -- the moments: small marks on the groove, tiles on the lanes
    local pips = {}
    local card = false
    --- Returns the moments the filters and the eye let through
    ---@param playhead number tick
    ---@return UIReplayMoment[]
    local function Shown(playhead)
        local out = {}
        for _, m in Events.Moments() do
            local kind = m.k == 'k' and 'x' or m.k
            if not session.off[kind] and (state.ahead or m.t <= playhead) and laneOf[m.p] then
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
    ---@param x number
    ---@param y number | fun(): number
    ---@param size number in interface units
    ---@param parentControl Control
    ---@param depth number above the parent
    ---@return Group
    local function MarkFor(x, y, size, parentControl, depth)
        local tile = Group(parentControl)
        tile.Width:Set(Scale(size))
        tile.Height:Set(Scale(size))
        tile.Left:Set(x - Scale(size) / 2)
        if type(y) == 'number' then
            tile.Top:Set(y - Scale(size) / 2)
        else
            tile.Top:Set(function() return y() - Scale(size) / 2 end)
        end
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
        -- marks on the groove: team 1 above the line, the others below
        local grooveY = scrubber.Top() + scrubber.Height() / 2
        for _, m in shown do
            local kind = m.k == 'k' and 'x' or m.k
            if m.k ~= 'k' then
                counts[kind] = (counts[kind] or 0) + 1
            end
            local p = players[laneOf[m.p]]
            local above = p.team == 1
            local y = grooveY + (above and -1 or 1) * Scale(10)
            local pip
            local shape = ({ c = { 'skull', 17, K.Bad }, g = { 'ender', 17, K.Gold }, n = { 'nuke', 17, K.Amber } })[m.k]
            if shape then
                pip = MarkFor(XOf(m.t), y, shape[2], row, 9)
                LayoutHelpers.AtCenterIn(Look.Sign(pip, shape[1], shape[2], shape[3], 1), pip)
            elseif m.k == 't' then
                pip = MarkFor(XOf(m.t), y, 6, row, 9)
                LayoutHelpers.FillParent(Picture(pip, 'dot', 'ff' .. Palette().soft, 1), pip)
            else
                pip = MarkFor(XOf(m.t), y, 8, row, 9)
                local r = Look.Rect(pip, m.k == 'k' and 'ff' .. Palette().off or teamColors[p.team], 1)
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
        Watch(tile)
    end
    --- Draws a box of a tile, `behind` boxes behind its front one
    ---@param tile Group
    ---@param size number in interface units
    ---@param rim string six hex digits
    ---@param behind number
    ---@return Group
    local function TileBox(tile, size, rim, behind)
        local box = Group(tile)
        box.Width:Set(function() return Scale(size) end)
        box.Height:Set(function() return Scale(size) end)
        LayoutHelpers.AtLeftIn(box, tile, behind * K.StackStep)
        LayoutHelpers.AtBottomIn(box, tile, behind * K.StackStep)
        box.Depth:Set(function() return tile.Depth() + 10 - 4 * behind end)
        box:DisableHitTest()
        for depth, name in { 'tile-fill', 'tile-line' } do
            local face = Picture(box, name, depth == 1 and 'ff26323a' or 'ff' .. rim, depth)
            -- the texture reaches a twelfth of its size out of the tile
            LayoutHelpers.FillParentFixedBorder(face, box, -size / 10)
        end
        return box
    end
    ---@param shown UIReplayMoment[]
    ---@param playhead number tick
    local function DrawTiles(shown, playhead)
        -- a destroyed tile gets no MouseExit, so its card would stay up and keep the view open
        if extra() == 0 then
            state.hover = false
            HideCard()
        elseif state.hover then
            state.tilesSkipped = true
            return
        end
        state.tilesSkipped = false
        -- the same table, as `UpdateParts` goes through it too
        for index = table.getn(tiles), 1, -1 do
            if state.over == tiles[index] then
                state.over = false
            end
            tiles[index]:Destroy()
            table.remove(tiles, index)
        end
        if extra() == 0 then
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
                -- a shared tile is a stack, as large as a single one and in the lane's middle
                local lane = index
                local count = table.getn(g.moments)
                local behind = math.min(count, 3) - 1
                local size = K.Marker - behind * K.StackStep
                local tile = MarkFor(g.x, function() return LaneY(lane) end, K.Marker, view, 8)
                local rim = top.k == 'c' and K.Bad or top.k == 'g' and K.Gold or 'ff' .. LineColor(p.color)
                rim = string.sub(rim, 3)
                for back = behind, 1, -1 do
                    TileBox(tile, size, rim, back)
                end
                local box = TileBox(tile, size, rim, 0)
                -- the unit's own icon for experimentals and game enders, else the kind's picture
                local icon = (top.k == 'x' or top.k == 'k' or top.k == 'g') and UnitIcon(top.u)
                if icon then
                    local picture = Bitmap(box, icon)
                    picture:DisableHitTest()
                    LayoutHelpers.FillParentFixedBorder(picture, box, 2)
                    picture.Depth:Set(function() return box.Depth() + 3 end)
                    if top.k == 'k' then
                        picture:SetAlpha(0.6)
                    end
                else
                    local look = ({ c = { 'skull', K.Bad }, n = { 'nuke', K.Amber }, g = { 'ender', K.Gold },
                        t = { top.lv == 3 and 'tech3' or 'tech2' } })[top.k] or { 'experimental' }
                    LayoutHelpers.AtCenterIn(Look.Sign(box, look[1], size - 2, look[2] or 'ff' .. Palette().core, 3), box)
                end
                if top.k == 'k' then
                    local lost = Look.Sign(box, 'skull', 14, K.Bad, 4)
                    LayoutHelpers.AtRightIn(lost, box, -3)
                    LayoutHelpers.AtBottomIn(lost, box, -3)
                end
                if count > 1 then
                    -- in the corner that sticks out, on a dark ground
                    local badge = Text(tile, tostring(count), 11, 'ffffff', 16)
                    LayoutHelpers.AtRightTopIn(badge, tile, 1, -2)
                    local ground = Look.Rect(tile, 'd0000000', 15)
                    ground.Left:Set(function() return badge.Left() - Scale(1) end)
                    ground.Width:Set(function() return badge.Width() + Scale(2) end)
                    ground.Top:Set(function() return badge.Top() + Scale(2) end)
                    ground.Height:Set(function() return badge.Height() - Scale(3) end)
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
        local color = Look.Alpha(Palette().glow, 0x90)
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
        for _, m in Shown(state.ahead and 1e12 or session.watched) do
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
        local shown = Shown(playhead)
        DrawWave(playhead)
        DrawPips(shown, playhead)
        DrawTiles(shown, playhead)
        if session.graph and extra() > 0 then
            graph.Draw(playhead, state.ahead, session.logarithmic)
        else
            graph.Clear()
        end
        state.UpdateSkips(GameTick())
        UpdateParts()
    end

    --- Opens the events view or closes it
    ---@param want boolean
    local function SetOpen(want)
        state.want = want
        state.outAt = false
        state.hover = false
        open.mSign:SetSign(want and 'down' or 'up')
        HideCard()
    end
    --- Opens the events view for the rest of the replay, or closes it
    ---@param locked boolean
    local function SetLocked(locked)
        session.locked = locked
        open:SetOn(locked)
        SetOpen(locked)
    end
    open.mSign:SetSign(state.want and 'down' or 'up')
    if state.want then
        extra:Set(FullHeight())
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
    -- for a replay that was watched beforehand: how far that went tells how long it is, and so do the moments in it
    eye.OnRightClick = function()
        session.watched = GameTick()
        scrubber:ForgetAfter(session.watched)
        state.shownVersion = -1
    end
    for _, button in { prev, play, nextB, pin, eye } do
        Watch(button)
    end
    open.OnClick = function()
        SetLocked(not session.locked)
    end
    local HandleTab = open.HandleEvent
    open.HandleEvent = function(self, event)
        if event.Type == 'MouseEnter' and not state.want then
            SetOpen(true)
        end
        return HandleTab(self, event)
    end
    Watch(open)

    bar.mSetLocked = SetLocked
    bar.mSession = session
    bar.mExtra = extra
    bar.mState = state
    bar.mGraph = graphChip
    bar.mOpen = open
    -- for replay_timeline_debug.lua: this state is only in upvalues
    bar.mDebug = { Tiles = function() return tiles end, chips = chips, eye = eye,
        Shown = function(tick) return table.getn(Shown(tick)) end }

    -- stands for the bar while it is away
    local arrow = Look.EdgeArrow(parent)
    LayoutHelpers.AtHorizontalCenterIn(arrow, parent)
    arrow.Bottom:Set(parent.Bottom)
    arrow.Top:Set(function() return arrow.Bottom() - arrow.Height() end)
    arrow.Depth:Set(K.BarDepth)
    arrow:Hide()
    Watch(arrow)
    bar.mArrow = arrow

    status = CreateStatus(parent, bar)

    -- Its own control, as a hidden bar has to be able to come back.
    watcher = Group(parent, "ReplayTimelineWatcher")
    LayoutHelpers.SetDimensions(watcher, 1, 1)
    LayoutHelpers.AtLeftTopIn(watcher, parent)
    watcher:DisableHitTest()
    watcher:SetNeedsFrameUpdate(true)
    local untilKeyframeRefresh = 0
    local shownPlayhead = -1
    local shownPaused = nil
    local shownHidden = nil
    local shownCovered = false
    local shownSkin = UIUtil.GetCurrentSkinName and UIUtil.GetCurrentSkinName()

    --- Builds the bar again, as its look or its lanes are made for the skin and the teams it was built with
    local function Rebuild()
        ForkThread(function()
            local wasHidden = hidden
            if bar then
                bar:Destroy()
            end
            Create(true)
            hidden = wasHidden
        end)
    end

    --- Takes where the mouse is: on the bar or its tab, and near the bar's place
    ---@param now number
    ---@return boolean inside
    local function UpdateMouse(now)
        local mouse = GetMouseScreenPos()
        local mx, my = mouse[1], mouse[2]
        local inside
        if mx == mx and my == my then
            inside = mx >= bar.Left() and mx <= bar.Right() and my >= bar.Top() and my <= bar.Bottom()
                or mx >= open.Left() and mx <= open.Right() and my >= open.Top() and my <= open.Bottom()
            if not inside then
                state.over = false
            end
            state.near = my >= parent.Bottom() - Scale(K.BarBottom + K.TabHeight + K.SlimHeight + K.Reveal)
                and mx >= bar.Left() - Scale(K.Reveal) and mx <= bar.Right() + Scale(K.Reveal)
            state.nearAt = now
        else
            -- not a number: on faf-re while it is over a control, and for a moment after a click
            inside = state.over ~= false
            if inside then
                state.near = true
                state.nearAt = now
            elseif now - state.nearAt > K.LostSeconds then
                state.near = false
            end
        end
        return inside
    end

    --- Looks who is defeated, and whether the teams are still those the bar was built with
    ---@param now number
    ---@param tick number
    ---@return boolean changed
    local function CheckArmies(now, tick)
        if now - state.checkedAt < K.CheckSeconds or now - state.jumpedAt < K.StaleSeconds then
            return false
        end
        state.checkedAt = now
        Events.NoteArmies(GetArmiesTable().armiesTable, tick)
        return TeamKey((Players())) ~= state.teamKey
    end

    --- Lets the events view grow or shrink towards its height; reduce motion puts it there at once
    ---@param delta number
    local function Grow(delta)
        local goal = state.want and FullHeight() or 0
        local height = extra()
        if height ~= goal then
            local step = FullHeight() * delta / K.GrowSeconds
            if import('/lua/user/prefs.lua').GetOption('scfa_reduce_motion') then
                step = FullHeight()
            end
            extra:Set(goal > height and math.min(goal, height + step) or math.max(goal, height - step))
            -- the moments and the graph are drawn before the view opens, and stay until it is closed
            if height == 0 or extra() == 0 then
                state.shownVersion = -1
            end
            UpdateParts()
        end
    end

    --- Brings what the shown bar has on it up to date
    ---@param delta number
    ---@param now number
    ---@param tick number
    ---@param playhead number
    ---@param progress table?
    local function UpdateContents(delta, now, tick, playhead, progress)
        -- the eye closed: the groove spans only what was watched
        if scrubber.mConcealed == state.ahead then
            scrubber:SetConcealed(not state.ahead)
            state.shownVersion = -1
        end
        -- During a move the playhead stands at the target, and the scrubber marks where the replay really is.
        scrubber:Update(playhead, progress and progress.currentTick or tick)
        untilKeyframeRefresh = untilKeyframeRefresh - delta
        if untilKeyframeRefresh <= 0 then
            untilKeyframeRefresh = K.KeyframeRefreshSeconds
            local keyframes = GetReplayKeyframeTicks()
            scrubber:SetKeyframes(keyframes)
            local furthest = Events.Furthest()
            for _, t in keyframes or {} do
                furthest = math.max(furthest, t)
            end
            scrubber.mAheadTick = Events.Reading() and furthest > playhead and furthest < totalTicks and furthest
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
            local show = extra() > K.ViewTop + K.ViewBottom and (state.ahead or g.tick <= playhead)
            if g.line:IsHidden() == show then
                g.line:SetHidden(not show)
                g.label:SetHidden(not show)
            end
        end
        -- the lanes' lines run to the playhead, or to the player's defeat
        if extra() > 0 then
            for i, lane in lanes do
                local endTick = math.min(playhead, Events.DefeatedAt(players[i].army) or playhead)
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
        elseif math.floor(tick / 10) ~= state.skipsAt then
            -- during a move the playhead stands still, but the replay runs
            state.UpdateSkips(tick)
        end
    end

    --- Shows the bar or hides it. An arrow stands for it while it is away
    ---@param inside boolean
    ---@param progress table?
    local function UpdateShown(inside, progress)
        -- shown while pinned, in the replay's first seconds (Options: Replay bar shows for), with the mouse near the
        -- bottom or on the bar, with the events view open, or while the replay moves; else it fades out
        local intro = import('/lua/user/prefs.lua').GetOption(K.ShowPref)
        if type(intro) ~= 'number' then
            intro = K.ShowSeconds
        end
        state.away = not (state.keep or intro < 0 or session.played < intro or state.near or inside or state.want or
            extra() > 0 or progress ~= nil or scrubber:IsDragging())

        -- SetHidden shows every child again, so it runs only on a change, and the view's parts follow it; the engine
        -- fades the whole bar (its children keep their own alphas), at once with Reduce motion
        local covered = IsCovered()
        local hide = covered or (hidden or state.away) and not progress and not scrubber:IsDragging()
        if hide ~= shownHidden then
            -- the first answer (the bar just made), making room for the construction panel, and Reduce motion take effect
            -- at once
            local still = shownHidden == nil or covered ~= shownCovered or import('/lua/user/prefs.lua').GetOption('scfa_reduce_motion')
            shownHidden = hide
            if bar.SetHideTransition then
                bar:SetHideTransition(not still and { alpha = { 1, 0 }, seconds = K.FadeOutSeconds, ease = 'linear' } or nil)
                bar:SetShowTransition(not still and { alpha = { 0, 1 }, seconds = K.FadeInSeconds, ease = 'linear' } or nil)
            end
            bar:SetHidden(hide)
            if not hide then
                UpdateParts()
                untilKeyframeRefresh = 0 -- some of the keyframe lines are hidden
            end
        end
        shownCovered = covered
        FlatPanel.SetVisible(arrow, hide and not covered and not hidden)
    end

    watcher.OnFrame = function(self, delta)
        Events.Poll()
        local progress = ReplaySeekProgress()
        local tick = GameTick()
        local playhead = progress and progress.targetTick or tick
        if tick > state.playedTick then
            session.played = session.played + (tick - state.playedTick) / 10 -- the sim runs 10 ticks a game second
        end
        local now = GetSystemTimeSeconds()
        if progress or tick < state.playedTick then
            state.jumpedAt = now
        end
        state.playedTick = tick
        session.watched = math.max(session.watched, tick)
        if CheckArmies(now, tick) then
            Rebuild()
            return
        end

        -- the Events tab opens the view, and it closes when the mouse has left both, unless a click keeps it open
        local inside = UpdateMouse(now)
        if inside or session.locked or not state.want then
            state.outAt = false
        else
            state.outAt = state.outAt or now
            if now - state.outAt > K.LeaveSeconds then
                SetOpen(false)
            end
        end

        Grow(delta)

        UpdateShown(inside, progress)
        if not bar:IsHidden() then
            UpdateContents(delta, now, tick, playhead, progress)
        end

        -- a new skin: build again, with its light
        local skin = UIUtil.GetCurrentSkinName and UIUtil.GetCurrentSkinName()
        if skin ~= shownSkin then
            shownSkin = skin
            Rebuild()
            return
        end

        status:Fade(progress ~= nil, delta, K.FadeSeconds)
        if progress then
            status:Update(progress, delta)
        end
    end
    bar.OnDestroy = function()
        HideCard()
        arrow:Destroy()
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

--- Keeps the events view open (as the Events tab does) or closes it, and shows or hides its graph
---@param open boolean
---@param graph? boolean defaults to leaving the graph as it is
function ShowEvents(open, graph)
    if not bar then
        return
    end
    bar.mSetLocked(open and true or false)
    if graph ~= nil and (graph and true or false) ~= session.graph then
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
