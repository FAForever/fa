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

-- Reads the notes of a game version, which come as lines of Markdown (/lua/ui/lobby/changelog/generated), into headings,
-- the units they are about, paragraphs, and points of lists. A point like "Health: 500 -> 600" is a change.
--
-- It finds units and changes in the same places as the FAF client: in the website's `{% unit UEL0201 %}` tags, and in the
-- older notes in captions like "**Yathsou: T3 Submarine Hunter (XSS0304):**".

local CustomLobbyPatchVerdict = import("/lua/ui/lobby/customlobby/patchnotes/customlobbypatchverdict.lua")

---@class UICustomLobbyNoteBlock
---@field Kind 'heading' | 'unit' | 'text' | 'point' | 'space'
---@field Text string
---@field Level number              # of a heading
---@field Indent number             # of a point, 1 is the outermost
---@field Units string[]            # blueprint ids, of a unit's caption
---@field Change UICustomLobbyPatchChange | false
---@field Verdict UICustomLobbyPatchVerdict | false

--- From this length on a line of prose was broken by the source's width, so the next one continues it.
local BrokenLineLength = 80

--- Captions that name a whole class of units, with its units by faction.
local ClassFactions = { { 'uef' }, { 'aeon' }, { 'cybran' }, { 'seraphim', 'sera' } }
local Classes = {
    { Words = { 'sacu', 'sacus' }, Units = { 'UEL0301', 'UAL0301', 'URL0301', 'XSL0301' } },
    { Words = { 'acu', 'acus' }, Units = { 'UEL0001', 'UAL0001', 'URL0001', 'XSL0001' } },
    { Words = { 'tml', 'tmls' }, Units = { 'UEB2108', 'UAB2108', 'URB2108', 'XSB2108' } },
    { Words = { 'tmd', 'tmds' }, Units = { 'UEB4201', 'UAB4201', 'URB4201', 'XSB4201' } },
}
local FactionLabels = { uef = true, aeon = true, cybran = true, seraphim = true, sera = true, nomads = true, ['all factions'] = true }

---@param text string
---@return string
local function Trim(text)
    local _, _, trimmed = string.find(text, "^%s*(.-)%s*$")
    return trimmed
end

--- The text of a line of Markdown without its marks.
---@param line string
---@return string
local function StripMarks(line)
    line = string.gsub(line, "{%%.-%%}%s*", "")
    line = string.gsub(line, "!%[.-%]%(.-%)", "")
    line = string.gsub(line, "%[(.-)%]%(.-%)", "%1")
    line = string.gsub(line, "%*%*", "")
    return (string.gsub(line, "`", ""))
end

---@param text string
---@return UICustomLobbyPatchChange | false
local function ParseChange(text)
    local _, _, label, values = string.find(text, "^([^:]+):(.+)$")
    if not label or string.find(label, "](", 1, true) then
        return false
    end
    local old, new = CustomLobbyPatchVerdict.SplitOnArrow(values)
    label = Trim(StripMarks(label))
    if not old or old == "" or new == "" or label == "" then
        return false
    end
    return { Label = label, Old = Trim(StripMarks(old)), New = Trim(StripMarks(new)) }
end

--- The blueprint ids in a text that has nothing else, like "UEL0201, URL0107 and DSLK004".
---@param text string
---@return string[] | nil
local function ParseIds(text)
    local ids = {}
    for word in string.gfind(text, "[^%s,&]+") do
        if string.len(word) == 7 and (string.find(word, "^%a%a%a%d%d%d%d$") or string.find(word, "^%a%a%a%a%d%d%d$")) then
            table.insert(ids, string.upper(word))
        elseif string.lower(word) ~= 'and' then
            return nil
        end
    end
    return ids[1] and ids or nil
end

--- A caption without the ids it has in brackets, and those.
---@param caption string
---@return string name
---@return string[] ids
local function SplitCaption(caption)
    local ids, seen = {}, {}
    local name = string.gsub(caption, "%(([^()]*)%)", function(brackets)
        local found = ParseIds(brackets)
        if not found then
            return "(" .. brackets .. ")"
        end
        for _, id in found do
            if not seen[id] then
                seen[id] = true
                table.insert(ids, id)
            end
        end
        return ""
    end)
    name = string.gsub(name, "%s+", " ")
    name = string.gsub(name, "[%s:]+$", "")
    return Trim(name), ids
end

--- A caption that ends with the ids of its units.
---@param caption string
---@return string | nil name
---@return string[] | nil ids
local function ParseCaption(caption)
    local _, _, brackets = string.find(caption, "%(([^()]*)%)%s*:?%s*$")
    if brackets and ParseIds(brackets) then
        local name, ids = SplitCaption(caption)
        if name ~= "" then
            return name, ids
        end
    end
end

--- The units that a caption names by their class: "All ACUs, as well as Aeon and Seraphim SACUs".
---@param name string
---@return string[]
local function ClassUnits(name)
    local ids = {}
    for clause in string.gfind(string.lower(name), "[^,;]+") do
        local words = {}
        for word in string.gfind(clause, "%w+") do
            words[word] = true
        end
        local named = {}
        for index, names in ClassFactions do
            for _, faction in names do
                named[index] = named[index] or words[faction]
            end
        end
        for _, class in Classes do
            if words[class.Words[1]] or words[class.Words[2]] then
                for index, id in class.Units do
                    if not next(named) or named[index] then
                        table.insert(ids, id)
                    end
                end
            end
        end
    end
    return ids
end

--- Whether a caption is only about factions, which divides the changes of a unit.
---@param caption string
---@return boolean
local function IsFactionLabel(caption)
    caption = string.gsub(string.lower(caption), "%sand%s", ",")
    for part in string.gfind(caption, "[^,&/]+") do
        if not FactionLabels[Trim(part)] then
            return false
        end
    end
    return true
end

--- The spaces a line starts with, its text, and whether that is a point of a list.
---@param line string
---@return number indent
---@return string text
---@return boolean isPoint
local function SplitLine(line)
    local _, _, space, text = string.find(line, "^(%s*)(.-)%s*$")
    local _, _, point = string.find(text, "^[-*]%s+(.*)$")
    return string.len(space), point or text, point and true or false
end

--- Joins the lines of the notes into blocks.
---@param lines string[]
---@return UICustomLobbyNoteBlock[]
function Parse(lines)
    ---@type UICustomLobbyNoteBlock[]
    local blocks = {}
    local open = false              -- the block a following line may continue
    local before = ""
    local inBalance = false         -- under a heading that says so
    local levels = {}               -- the points that are open: their indent, and their block
    local context                   -- the point above the last change, if that names its stat

    ---@param kind string
    ---@param text string
    local function add(kind, text)
        local block = { Kind = kind, Text = text, Level = 0, Indent = 0, Units = {}, Change = false, Verdict = false }
        table.insert(blocks, block)
        return block
    end

    local function addUnit(name, ids)
        add('unit', Trim(StripMarks(name))).Units = ids
        open, levels = false, {}
    end

    ---@param indent number
    ---@param text string       # with its marks
    local function addPoint(indent, text)
        while levels[1] and levels[table.getn(levels)].Indent >= indent do
            table.remove(levels)
        end
        local block = add('point', Trim(StripMarks(text)))
        block.Indent = table.getn(levels) + 1
        context = nil
        block.Change = ParseChange(text)
        if block.Change then
            local parent = levels[1] and levels[table.getn(levels)].Block
            context = parent and not parent.Change and string.find(parent.Text, ":$") and parent.Text or nil
            block.Verdict = CustomLobbyPatchVerdict.GetVerdict(block.Change, context) or false
        end
        table.insert(levels, { Indent = indent, Block = block })
        open = block
    end

    --- The next line that isn't empty.
    local function peek(index)
        repeat
            index = index + 1
        until not lines[index] or string.find(lines[index], "%S")
        return lines[index]
    end

    for index, line in ipairs(lines) do
        local source = line
        local _, _, id, name, rest = string.find(line, "^%s*{%%%s*unit%s+<?(.-)>?%s*%%}%s*(.-)%s*{%%%s*endunit%s*%%}%s*(.*)$")
        if id then
            -- one of them names an upgrade by the path of its picture on the website, which the game doesn't have
            addUnit(name, ParseIds(id) or {})
            line = rest
        end

        local indent, text, isPoint = SplitLine(line)
        local _, _, marks, heading = string.find(text, "^(#+)%s+(.*)$")
        local _, _, caption = string.find(text, "^%*%*([^*]+)%*%*%s*:?$")
        local captionName, captionIds
        if caption then
            captionName, captionIds = ParseCaption(caption)
            local follower = peek(index)
            if not captionName and not isPoint and inBalance and not IsFactionLabel(caption) and follower then
                local _, _, followerIsPoint = SplitLine(follower)
                if followerIsPoint then
                    captionName, captionIds = SplitCaption(caption)
                    captionIds = captionIds[1] and captionIds or ClassUnits(captionName)
                end
            end
        elseif isPoint and inBalance then
            -- without bold type only if its changes follow
            local follower = lines[index + 1]
            if follower and SplitLine(follower) > indent then
                captionName, captionIds = ParseCaption(text)
            end
        end

        if text == "" then
            open = false
            local last = blocks[table.getn(blocks)]
            -- one empty line at a time, and none at the start or after a unit's name
            if last and last.Kind ~= 'space' and last.Kind ~= 'unit' then
                add('space', "")
            end
        elseif heading and not isPoint then
            local block = add('heading', Trim(StripMarks(heading)))
            block.Level = string.len(marks)
            if block.Level <= 2 then
                inBalance = string.find(string.lower(heading), "balance") and true or false
            end
            open, levels = false, {}
        elseif captionName then
            addUnit(captionName, captionIds)
        elseif isPoint then
            -- some have their mark twice
            local _, _, doubled = string.find(text, "^%-%s+(.*)$")
            addPoint(indent, doubled and ParseChange(doubled) and doubled or text)
        elseif levels[1] and indent >= levels[table.getn(levels)].Indent + 2 and ParseChange(text) then
            -- a change under a point that has no mark of its own
            addPoint(indent, text)
            table.remove(levels)
            open = false
        elseif open and open.Change and string.len(before) >= BrokenLineLength then
            open.Change.New = open.Change.New .. " " .. Trim(StripMarks(text))
            open.Verdict = CustomLobbyPatchVerdict.GetVerdict(open.Change, context) or false
        elseif open and (open.Kind == 'point' and not open.Change or string.len(before) >= BrokenLineLength) then
            open.Text = open.Text .. " " .. Trim(StripMarks(text))
        else
            open = add('text', Trim(StripMarks(text)))
            levels = {}
        end
        before = source
    end
    return blocks
end
