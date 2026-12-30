-- Reads and drives the replay timeline from the console or a test, as in:
--
--   UI_Lua LOG(repr(import('/lua/ui/game/replay_timeline_debug.lua').ViewState()))

local Timeline = import('/lua/ui/game/replay_timeline.lua')
local Events = import('/lua/ui/game/replay_events.lua')

--- Returns the edges of a control
---@param control Control
---@return number[] # left, top, right, bottom
local function Edges(control)
    return { control.Left(), control.Top(), control.Right(), control.Bottom() }
end

--- Returns what the bar and the events view show, and where, or nil without a bar
---@return table?
function ViewState()
    local bar = Timeline.GetBar()
    if not bar then
        return nil
    end

    local frame = {}
    for _, cell in (bar.mFrame and bar.mFrame.cells or {}) do
        local b = cell.bitmap
        table.insert(frame, string.format('%d%d:%d,%d,%dx%d%s', cell.row, cell.column, b.Left(), b.Top(), b.Width(),
            b.Height(), b:IsHidden() and ' hidden' or ''))
    end

    local grid = {}
    for _, g in bar.mGrid do
        table.insert(grid, string.format('%d@%d%s', g.tick, g.line.Left(), g.line:IsHidden() and ' hidden' or ''))
    end

    local state = bar.mState
    return {
        Shown = not bar:IsHidden(),
        Fading = bar.IsTransitioning and bar:IsTransitioning() or false,
        Open = state.open,          -- from 0 (the slim bar) to 1 (the full events view)
        Wanted = state.want,
        PinnedOpen = state.pinned,
        KeptShown = state.keep,
        Away = state.away,
        MouseNear = state.near,
        Ahead = state.ahead,
        Played = state.played,
        Moments = table.getn(Events.Moments()),
        Tiles = table.getn(bar.mDebug.Tiles()),
        Total = bar.mTotal:GetText(),
        Bar = Edges(bar),
        TotalEdges = Edges(bar.mTotal),
        Pin = Edges(bar.mPin),
        Frame = frame,
        Grid = grid,
        Scrubber = ScrubberState(),
    }
end

--- Returns what the groove shows, and where, or nil without a bar
---@return table?
function ScrubberState()
    local bar = Timeline.GetBar()
    if not bar then
        return nil
    end

    local scrubber = bar.mScrubber
    return {
        Concealed = scrubber.mConcealed,
        Sweep = scrubber.mSweep and not scrubber.mSweep:IsHidden() and scrubber.mSweep.Left() or false,
        Knob = not bar.mState.knob:IsHidden(),
        Played = not scrubber.mPlayed:IsHidden(),
        PlayheadX = scrubber:XOf(scrubber.mNow),
        Edges = Edges(scrubber),
        ReadAhead = scrubber.mReadAhead:GetText(),
    }
end

--- Returns how many moments the filters and the eye let through at a tick
---@param tick number
---@return number
function CountShown(tick)
    local bar = Timeline.GetBar()
    return bar and bar.mDebug.Shown(tick) or 0
end

--- Clicks the eye
function ClickEye()
    local bar = Timeline.GetBar()
    if bar then
        bar.mEye:OnClick()
    end
end

--- Shows a text as the replay's length, to see how a long one fits
---@param text string
function SetTotal(text)
    local bar = Timeline.GetBar()
    if bar then
        bar.mTotal:SetText(text)
    end
end

--- Hot-reload hook: re-imports this module on save
function __moduleinfo.OnDirty()
    import(__moduleinfo.name)
end
