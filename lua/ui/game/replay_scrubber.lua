-- The replay's timeline, drawn from rectangles: a groove, what has played, thin lines at the keyframes, a playhead, and
-- while the replay is on its way to a chosen time, a mark at where it really is. The whole height takes the mouse, not
-- just the thin groove.

local Bitmap = import('/lua/maui/bitmap.lua').Bitmap
local Dragger = import('/lua/maui/dragger.lua').Dragger
local Group = import('/lua/maui/group.lua').Group
local LayoutHelpers = import('/lua/maui/layouthelpers.lua')
local UIUtil = import('/lua/ui/uiutil.lua')
local FlatPanel = import('/lua/ui/controls/flat_panel.lua')
local Look = import('/lua/ui/game/replay_timeline_look.lua')
local Prefs = import('/lua/user/prefs.lua')

local kGroove = 'ff26323a'
local kPending = '7036505c'
local kActual = 'ffffc040'
local kPlayhead = 'ffffffff'
local kHoverLine = 'a0ffffff'
local kKeyframeLine = '90a8c4cc'
local kKeyframeLineHeight = 12
local kKeyframeSnap = 3
local kGrooveHeight = 4
local kGrooveHeightOver = 6
local kPlayheadHeight = 18
local kAheadHeight = 15       -- between the playhead and the keyframe lines
local kSweepSeconds = 2.4
local kBubbleLift = 10
-- What a click at the time under the mouse would do, by what `SeekKind` returns.
local kSeekLooks = {
    load = {text = "<LOC replay_timeline_seek_load>Jump", color = 'ff7fd4ff'},
    play = {text = "<LOC replay_timeline_seek_play>Fast forward", color = kActual},
}

---@class UIReplayScrubber : Group
---@field mCatcher Bitmap              # what takes the mouse
---@field mTotal number                 # the replay's length in ticks
---@field mFormat fun(ticks: number): string
---@field mEnabled boolean
---@field mOver boolean
---@field mMouseX number
---@field mDragTick number | false
---@field mShownLook table | false | nil
---@field mConcealed boolean            # whether the groove spans only what was watched, so it doesn't tell the length
---@field mNow number                   # the furthest tick played
---@field mGroove Bitmap
---@field mPending Bitmap
---@field mPlayed Bitmap
---@field mActual Bitmap
---@field mHover Bitmap
---@field mPlayhead Bitmap
---@field mAheadTick number | false     # how far the replay was read ahead, while that goes on
---@field mAhead Bitmap                 # the mark there
---@field mSweep Bitmap                 # the light from there on, into what is not read yet
---@field mKeyframeLines Bitmap[]
---@field mKeyframeTicks number[]
---@field mBubble FlatPanel
---@field mBubbleText Text
Scrubber = ClassUI(Group) {
    --- `format` turns ticks into the text of the time bubble.
    ---@param self UIReplayScrubber
    ---@param parent Control
    ---@param totalTicks number
    ---@param format fun(ticks: number): string
    __init = function(self, parent, totalTicks, format)
        Group.__init(self, parent, "ReplayScrubber")
        self.mTotal = math.max(totalTicks, 1)
        self.mFormat = format
        self.mEnabled = totalTicks > 0
        self.mOver = false
        self.mMouseX = 0
        self.mDragTick = false
        self.mShownLook = false
        -- Concealed (the replay's length hidden): the groove spans what was watched, not the whole replay, and a click goes
        -- to a time within that
        self.mConcealed = false
        self.mNow = 0

        -- Takes the events, and is the only part here that does.
        local catcher = Bitmap(self)
        self.mCatcher = catcher
        catcher:SetSolidColor('00000000')
        LayoutHelpers.FillParent(catcher, self)
        catcher.Depth:Set(function() return self.Depth() + 8 end)
        catcher.HandleEvent = function(control, event)
            return self:OnMouse(event)
        end

        local function Line(color, depthAbove)
            local line = FlatPanel.Rectangle(self, color, depthAbove)
            line.Top:Set(function() return math.floor(self.Top() + (self.Height() - line.Height()) / 2) end)
            return line
        end

        self.mGroove = Line(kGroove, 1)
        self.mGroove.Left:Set(self.Left)
        self.mGroove.Right:Set(self.Right)

        self.mPending = Line(kPending, 2)
        self.mPlayed = Line(UIUtil.factionBackColor(), 3)
        self.mActual = Line(kActual, 4)
        self.mActual.Width:Set(function() return LayoutHelpers.ScaleNumber(2) end)
        self.mActual.Height:Set(function() return LayoutHelpers.ScaleNumber(kPlayheadHeight - 6) end)
        self.mHover = Line(kHoverLine, 5)
        self.mHover.Width:Set(1)
        self.mHover.Height:Set(function() return LayoutHelpers.ScaleNumber(kPlayheadHeight - 4) end)
        self.mPlayhead = Line(kPlayhead, 6)
        self.mPlayhead.Width:Set(function() return LayoutHelpers.ScaleNumber(3) end)
        self.mPlayhead.Height:Set(function() return LayoutHelpers.ScaleNumber(kPlayheadHeight) end)
        -- At the start until the first update places them. A frame drawn before that would read an edge that depends on
        -- itself, and `Right` then stays 0: the played part reached from the screen's edge to the groove
        for _, line in {self.mPending, self.mPlayed, self.mActual, self.mHover, self.mPlayhead} do
            line.Left:Set(self.Left)
        end
        self.mPending.Width:Set(0)
        self.mPlayed.Width:Set(0)

        self.mAheadTick = false
        self.mAhead = Line(kPlayhead, 4)
        self.mAhead.Left:Set(self.Left)
        self.mAhead.Width:Set(function() return LayoutHelpers.ScaleNumber(2) end)
        self.mAhead.Height:Set(function() return LayoutHelpers.ScaleNumber(kAheadHeight) end)
        self.mSweep = Look.Picture(self, 'sweep', kPlayhead, 3)
        self.mSweep.Left:Set(self.Left)
        self.mSweep.Width:Set(0)
        self.mSweep.Height:Set(function() return LayoutHelpers.ScaleNumber(kGrooveHeight) end)
        self.mSweep.Top:Set(function() return math.floor(self.Top() + (self.Height() - self.mSweep.Height()) / 2) end)

        self.mKeyframeLines = {}
        self.mKeyframeTicks = {}

        self.mBubble = FlatPanel.FlatPanel(self, "ReplayScrubberBubble", true)
        Look.Box(self.mBubble)
        self.mBubble.Depth:Set(function() return self.Depth() + 20 end)
        self.mBubble:DisableHitTest(true)
        self.mBubbleText = UIUtil.CreateText(self.mBubble, "", 12, UIUtil.bodyFont)
        self.mBubbleText:SetColor(UIUtil.fontColor())
        self.mBubbleText:DisableHitTest()
        LayoutHelpers.AtCenterIn(self.mBubbleText, self.mBubble)
        self.mBubbleText.Depth:Set(function() return self.mBubble.Depth() + 3 end)
        self.mBubble.Width:Set(function() return self.mBubbleText.Width() + LayoutHelpers.ScaleNumber(12) end)
        self.mBubble.Height:Set(function() return self.mBubbleText.Height() + LayoutHelpers.ScaleNumber(6) end)
        self.mBubble.Bottom:Set(function() return self.Top() - LayoutHelpers.ScaleNumber(kBubbleLift) end)
        self.mBubble.Left:Set(self.Left)
    end,

    --- The ticks the groove spans: the replay's length, or while concealed the part watched so far.
    ---@param self UIReplayScrubber
    ---@return number
    Span = function(self)
        return self.mConcealed and math.max(self.mNow, 1) or self.mTotal
    end,

    ---@param self UIReplayScrubber
    ---@param tick number
    ---@return number
    XOf = function(self, tick)
        local share = math.min(math.max(tick / self:Span(), 0), 1)
        return math.floor(self.Left() + share * self.Width())
    end,

    ---@param self UIReplayScrubber
    ---@param x number
    ---@return number
    TickAt = function(self, x)
        local share = math.min(math.max((x - self.Left()) / math.max(self.Width(), 1), 0), 1)
        return math.floor(share * self:Span())
    end,

    --- Hides (or shows again) the replay's length: see mConcealed.
    ---@param self UIReplayScrubber
    ---@param concealed boolean
    SetConcealed = function(self, concealed)
        concealed = concealed and true or false
        if concealed == self.mConcealed then
            return
        end
        self.mConcealed = concealed
        self:SetKeyframes(self.mKeyframeTicks)
    end,

    --- Forgets what was watched after a tick, so a concealed groove ends there.
    ---@param self UIReplayScrubber
    ---@param tick number
    ForgetAfter = function(self, tick)
        self.mNow = tick
        self:SetKeyframes(self.mKeyframeTicks)
    end,

    --- Whether a keyframe line shows: while concealed, one further on would say how far the replay was read.
    ---@param self UIReplayScrubber
    ---@param tick number
    ---@return boolean
    ShowsKeyframe = function(self, tick)
        return not self.mConcealed or tick <= self.mNow
    end,

    --- The tick a click here would go to: a keyframe line this close, as nothing is quicker to reach.
    ---@param self UIReplayScrubber
    ---@param x number
    ---@return number
    TargetAt = function(self, x)
        local reach = LayoutHelpers.ScaleNumber(kKeyframeSnap)
        local target = self:TickAt(x)
        for _, tick in self.mKeyframeTicks do
            local distance = math.abs(self:XOf(tick) - x)
            if distance <= reach and self:ShowsKeyframe(tick) then
                reach = distance
                target = tick
            end
        end
        return target
    end,

    ---@param self UIReplayScrubber
    ---@return boolean
    IsDragging = function(self)
        return self.mDragTick ~= false
    end,

    ---@param self UIReplayScrubber
    ---@param event KeyEvent
    ---@return boolean
    OnMouse = function(self, event)
        if event.Type == 'MouseEnter' then
            self.mOver = true
            self.mMouseX = event.MouseX
        elseif event.Type == 'MouseExit' then
            self.mOver = false
        elseif event.Type == 'MouseMotion' then
            self.mMouseX = event.MouseX
        elseif event.Type == 'ButtonPress' and self.mEnabled and event.Modifiers.Left then
            self:BeginDrag(event)
            return true
        end
        return false
    end,

    ---@param self UIReplayScrubber
    ---@param event KeyEvent
    BeginDrag = function(self, event)
        self.mDragTick = self:TargetAt(event.MouseX)
        self:OnScrub(self.mDragTick)
        local dragger = Dragger()
        dragger.OnMove = function(control, x, y)
            self.mMouseX = x
            self.mDragTick = self:TargetAt(x)
            self:OnScrub(self.mDragTick)
        end
        dragger.OnRelease = function(control, x, y)
            local tick = self:TargetAt(x)
            self.mDragTick = false
            dragger:Destroy()
            self:OnSeek(tick)
        end
        dragger.OnCancel = function(control)
            self.mDragTick = false
            dragger:Destroy()
        end
        PostDragger(self:GetRootFrame(), event.KeyCode, dragger)
    end,

    --- Thin lines at these ticks, where a move back is quick.
    ---@param self UIReplayScrubber
    ---@param ticks number[]
    SetKeyframes = function(self, ticks)
        self.mKeyframeTicks = ticks
        local count = table.getn(ticks)
        for index = table.getn(self.mKeyframeLines) + 1, count do
            local line = FlatPanel.Rectangle(self, kKeyframeLine, 4)
            line.Width:Set(1)
            line.Height:Set(function() return LayoutHelpers.ScaleNumber(kKeyframeLineHeight) end)
            line.Top:Set(function() return math.floor(self.Top() + (self.Height() - line.Height()) / 2) end)
            self.mKeyframeLines[index] = line
        end
        for index, line in self.mKeyframeLines do
            local tick = ticks[index]
            FlatPanel.SetVisible(line, tick ~= nil and self:ShowsKeyframe(tick))
            if tick then
                line.Left:Set(self:XOf(tick))
            end
        end
    end,

    --- The tick the playhead stands at; `actual` is where the replay is. Each frame.
    ---@param self UIReplayScrubber
    ---@param playhead number
    ---@param actual number
    Update = function(self, playhead, actual)
        self.mNow = math.max(self.mNow, actual or 0)
        if self.mDragTick ~= false then
            playhead = self.mDragTick
        end
        local left = self.Left()
        local playheadX = self:XOf(playhead)
        local actualX = self:XOf(actual)
        local moving = actualX ~= playheadX

        local active = self.mOver or self.mDragTick ~= false
        local thick = LayoutHelpers.ScaleNumber(active and kGrooveHeightOver or kGrooveHeight)
        for _, line in {self.mGroove, self.mPending, self.mPlayed} do
            line.Height:Set(thick)
        end

        local playedEnd = math.min(playheadX, actualX)
        self.mPlayed.Left:Set(left)
        self.mPlayed.Width:Set(playedEnd - left)

        -- how far the replay was read ahead, and a light that runs from there into what is not read yet
        local reading = self.mAheadTick ~= false and not self.mConcealed
        FlatPanel.SetVisible(self.mAhead, reading)
        FlatPanel.SetVisible(self.mSweep, reading and not Prefs.GetOption('scfa_reduce_motion'))
        if reading then
            local aheadX = self:XOf(self.mAheadTick)
            local width = left + self.Width() - aheadX
            local length = math.max(1, math.floor(width / 3))
            local phase = math.mod(GetSystemTimeSeconds(), kSweepSeconds) / kSweepSeconds
            local from = aheadX - length + phase * (width + length)
            local x0 = math.max(aheadX, math.floor(from))
            local x1 = math.min(aheadX + width, math.floor(from + length))
            self.mAhead.Left:Set(aheadX - math.floor(self.mAhead.Width() / 2))
            self.mSweep.Left:Set(x0)
            self.mSweep.Width:Set(math.max(0, x1 - x0))
        end
        FlatPanel.SetVisible(self.mPending, moving)
        FlatPanel.SetVisible(self.mActual, moving)
        if moving then
            self.mPending.Left:Set(playedEnd)
            self.mPending.Width:Set(math.max(playheadX, actualX) - playedEnd)
            self.mActual.Left:Set(actualX - math.floor(self.mActual.Width() / 2))
        end

        self.mPlayhead.Left:Set(playheadX - math.floor(self.mPlayhead.Width() / 2))

        -- The time under the mouse, or the one being dragged to.
        local showBubble = self.mEnabled and (self.mOver or self.mDragTick ~= false)
        FlatPanel.SetVisible(self.mHover, showBubble and self.mDragTick == false)
        FlatPanel.SetVisible(self.mBubble, showBubble)
        if showBubble then
            local tick = self.mDragTick ~= false and self.mDragTick or self:TargetAt(self.mMouseX)
            local x = self:XOf(tick)
            self.mHover.Left:Set(x)
            local look = kSeekLooks[self:SeekKind(tick) or '']
            self.mBubbleText:SetText(look and LOCF("%s  %s", self.mFormat(tick), look.text) or self.mFormat(tick))
            if look ~= self.mShownLook then
                self.mShownLook = look
                self.mBubbleText:SetColor(look and look.color or UIUtil.fontColor())
                self.mHover:SetSolidColor(look and look.color or kHoverLine)
            end
            self.mBubble.Left:Set(math.floor(x - self.mBubble.Width() / 2))
        end
    end,

    --- What a move to this tick would do: a key of `kSeekLooks`, or nil to say nothing.
    ---@param self UIReplayScrubber
    ---@param tick number
    ---@return 'load' | 'play' | nil
    SeekKind = function(self, tick)
    end,

    --- While dragging: the tick under the mouse.
    ---@param self UIReplayScrubber
    ---@param tick number
    OnScrub = function(self, tick)
    end,

    --- A click, or the end of a drag.
    ---@param self UIReplayScrubber
    ---@param tick number
    OnSeek = function(self, tick)
    end,
}
