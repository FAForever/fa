-- The mass value graph of the replay timeline's events view, under the lanes: a line for each team, its players summed, with
-- the teams' names on the left and each team's value where the playhead stands. replay_events.lua has the values.
--
-- The lines are only drawn again when they change, as they are many controls. The values at the playhead move every second

local UIUtil = import('/lua/ui/uiutil.lua')
local LayoutHelpers = import('/lua/maui/layouthelpers.lua')
local Events = import('/lua/ui/game/replay_events.lua')
local Look = import('/lua/ui/game/replay_timeline_look.lua')

local Scale = LayoutHelpers.ScaleNumber
local Rect = Look.Rect
local Picture = Look.Picture
local Text = Look.Text

local TitleHeight = 16
local RowHeight = 14      -- of a team's name, and of its value at the playhead
local BottomMargin = 16   -- below the lines
local MinHeight = 78
local LogStart = 500      -- mass: the logarithmic scale is about linear below this

---@class UIReplayTimelineGraph
---@field Height number       # in interface units
---@field Draw fun(playhead: number, ahead: boolean, logarithmic: boolean)
---@field Clear fun()
---@field ForEach fun(callback: fun(part: Control))

---@param value number
---@return string
local function Thousands(value)
    if math.abs(value) >= 1000 then
        return string.format("%dk", math.floor(value / 1000 + 0.5))
    end
    return string.format("%d", math.floor(value + 0.5))
end

---@param parts Control[]
local function DestroyAll(parts)
    for _, part in parts do
        part:Destroy()
    end
end

--- Creates the graph, which draws nothing before its first `Draw`
---@param view Control
---@param scrubber UIReplayScrubber       # has the time axis
---@param players UIReplayPlayer[]
---@param teamColors Color[]
---@param Top fun(): number               # the graph's upper edge, which moves while the view opens
---@return UIReplayTimelineGraph
function Create(view, scrubber, players, teamColors, Top)
    local teamCount = table.getn(teamColors)
    local height = math.max(MinHeight, BottomMargin + TitleHeight + RowHeight * teamCount)
    local lineParts, tagParts = {}, {}
    local drawnKey = false
    ---@type table<number, { x: number, v: number, y: number }[]>
    local series = {}

    --- Places a part `offset` pixels below the graph's upper edge, so it moves with the view
    ---@param part Control
    ---@param left number
    ---@param offset number
    ---@param width? number
    ---@param partHeight? number
    local function Place(part, left, offset, width, partHeight)
        offset = math.floor(offset)
        part.Left:Set(math.floor(left))
        part.Top:Set(function() return Top() + offset end)
        if width then
            part.Width:Set(width)
            part.Height:Set(partHeight)
        end
    end

    --- Returns the name of a team, which for a team of one is the player's
    ---@param team number
    ---@return string
    local function TeamName(team)
        local name, count = nil, 0
        for _, p in players do
            if p.team == team then
                name = p.name
                count = count + 1
            end
        end
        return count == 1 and name or LOCF("<LOC replay_timeline_team>Team %d", team)
    end

    ---@param limit number tick
    ---@param ahead boolean
    ---@param step number pixels
    ---@return number top
    local function ReadSeries(limit, ahead, step)
        local values = Events.Values(not ahead and limit or nil)
        -- each team's value per column of a few pixels, in time order
        local columns = {}
        for _, p in players do
            for _, sample in values[p.army] or {} do
                if sample.t <= limit then
                    local x = math.floor((scrubber:XOf(sample.t) - scrubber.Left()) / step)
                    columns[p.team] = columns[p.team] or {}
                    columns[p.team][x] = columns[p.team][x] or {}
                    columns[p.team][x][p.army] = sample.v
                end
            end
        end
        local top = 1
        series = {}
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
        return top * 1.08
    end

    ---@param limit number tick
    ---@param ahead boolean
    ---@param logarithmic boolean
    local function DrawLines(limit, ahead, logarithmic)
        DestroyAll(lineParts)
        lineParts = {}
        local function Part(part)
            table.insert(lineParts, part)
            return part
        end
        local step = math.max(2, Scale(3))
        local top = ReadSeries(limit, ahead, step)
        local base = Scale(height - 1)
        local reach = Scale(height - BottomMargin)
        local left = scrubber.Left()
        Place(Part(Look.Backing(view)), view.Left() + Scale(6), base - reach - Scale(4), view.Width() - Scale(12),
            reach + Scale(4))
        for share, alpha in { [0] = 0x40, [1] = 0x1c } do
            Place(Part(Rect(view, Look.Alpha(Look.Palette().dim, alpha), 2)), left, base - share * reach, scrubber.Width(), 1)
        end

        for team, list in series do
            local color = teamColors[team]
            local lastY = false
            for index, point in list do
                -- a team can have lost more than it built, as units it was given only count when they are lost
                local value = math.max(0, point.v)
                local share = logarithmic and math.log(1 + value / LogStart) / math.log(1 + top / LogStart) or value / top
                local y = math.floor(base - share * reach)
                point.y = y
                local x = left + point.x * step
                -- to the next point: with few samples or a wide bar there are columns without one
                local following = list[index + 1]
                local width = following and (following.x - point.x) * step or step
                Place(Part(Rect(view, color, 5)), x, y - 1, width, 2)
                if y < base then
                    Place(Part(Picture(view, 'area', Look.Alpha(string.sub(color, 3), 0x38), 3)), x, y, width, base - y)
                end
                if lastY and math.abs(lastY - y) > 1 then
                    Place(Part(Rect(view, color, 5)), x - 1, math.min(lastY, y) - 1, 2, math.abs(lastY - y) + 2)
                end
                lastY = y
            end
        end

        local title = Part(Text(view, "<LOC replay_timeline_mass_value>Mass Value", 11, Look.Palette().text, 5))
        Place(title, view.Left() + Scale(15), base - reach)
        for team = 1, teamCount do
            -- a short piece of the team's line, then its name
            local y = base - reach + Scale(TitleHeight + (team - 1) * RowHeight)
            Place(Part(Picture(view, 'wire', teamColors[team], 5)), view.Left() + Scale(15), y + Scale(3), Scale(18), Scale(8))
            local name = Part(Text(view, TeamName(team), 11, 'ffffff', 5))
            Place(name, view.Left() + Scale(39), y)
            name.Right:Set(function() return scrubber.Left() - Scale(4) end)
            name:SetClipToWidth(true)
        end
    end

    --- Draws each team's value at the playhead. Values close to each other move apart, in their order
    ---@param playhead number tick
    local function DrawTags(playhead)
        DestroyAll(tagParts)
        tagParts = {}
        local function Part(part)
            table.insert(tagParts, part)
            return part
        end
        local step = math.max(2, Scale(3))
        local px = scrubber:XOf(playhead)
        local tags = {}
        for team, list in series do
            local at = false
            for _, point in list do
                if scrubber.Left() + point.x * step <= px then
                    at = point
                end
            end
            if at then
                table.insert(tags, { team = team, y = at.y, v = at.v })
            end
        end
        table.sort(tags, function(a, b)
            if a.y ~= b.y then return a.y < b.y end
            return a.team < b.team
        end)
        local row = Scale(RowHeight)
        local count = table.getn(tags)
        local free = Scale(height - 1) - Scale(height - BottomMargin) - Scale(4) -- the lines' area and a little above it
        for _, tag in tags do
            tag.top = math.max(free, tag.y - math.floor(row / 2))
            free = tag.top + row
        end
        local lowest = Scale(height - 1)
        for index = count, 1, -1 do
            tags[index].top = math.min(tags[index].top, lowest - row)
            lowest = tags[index].top
        end

        local onLeft = px > scrubber.Right() - Scale(100)
        for _, tag in tags do
            local color = teamColors[tag.team]
            local dot = Scale(5)
            Place(Part(Rect(view, color, 6)), px - dot / 2, tag.y - dot / 2, dot, dot)
            local box = Part(Rect(view, 'd8' .. Look.Palette().fill, 6))
            Place(box, onLeft and px - Scale(47) or px + Scale(7), tag.top, Scale(40), row)
            local label = Part(Text(view, Thousands(tag.v), 11, string.sub(color, 3), 7))
            LayoutHelpers.AtCenterIn(label, box)
        end
    end

    local graph = { Height = height }

    graph.Clear = function()
        DestroyAll(lineParts)
        DestroyAll(tagParts)
        lineParts, tagParts = {}, {}
        drawnKey = false
    end

    graph.Draw = function(playhead, ahead, logarithmic)
        local limit = ahead and Events.Furthest() or math.min(playhead, Events.Furthest())
        local key = string.format('%d %d %d %d %s %s', Events.Version(), limit, scrubber.Left(), scrubber.Width(),
            tostring(ahead), tostring(logarithmic))
        if key ~= drawnKey then
            drawnKey = key
            DrawLines(limit, ahead, logarithmic)
        end
        DrawTags(playhead)
    end

    graph.ForEach = function(callback)
        for _, part in lineParts do
            callback(part)
        end
        for _, part in tagParts do
            callback(part)
        end
    end

    return graph
end
