---@declare-global
---@diagnostic disable: lowercase-global
--******************************************************************************************************
-- MIT LICENSE
--
-- Copyright (c) 2022 Enrique García Cota
--
-- Permission is hereby granted, free of charge, to any person obtaining a
-- copy of this software and associated documentation files (the
-- "Software"), to deal in the Software without restriction, including
-- without limitation the rights to use, copy, modify, merge, publish,
-- distribute, sublicense, and/or sell copies of the Software, and to
-- permit persons to whom the Software is furnished to do so, subject to
-- the following conditions:
--
-- The above copyright notice and this permission notice shall be included
-- in all copies or substantial portions of the Software.
--
-- THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS
-- OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
-- MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.
-- IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY
-- CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT,
-- TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE
-- SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
--******************************************************************************************************

---@class DebugInspector
---@field buf table
---@field depth integer
---@field level integer
---@field ids table<any, integer>
---@field newline string
---@field meta boolean
---@field indent string
local Inspector = {}
local Inspector_mt = { __index = Inspector }

---@class DebugInspectOptions
---@field depth? number # default `2`
---@field newline? string # default `'\n'`
---@field indent? string # default `'  '`
---@field meta? boolean # default `false`

-- upvalue scope for performance
local tostring = tostring
local rep = string.rep
local flr = math.floor
local match = string.match
local gsub = string.gsub
local fmt = string.format
local _rawget = rawget
local type = type

local TableSort = table.sort

---@param t table
---@return function
---@return table
---@return nil
local function rawpairs(t)
    return next, t, nil
end

---@param str string
---@return string
local function smartQuote(str)
    if match(str, '"') and not match(str, "'") then
        return "'" .. str .. "'"
    end
    return '"' .. gsub(str, '"', '\\"') .. '"'
end

---@type table<string, boolean>
local luaKeywords = {
    ['and'] = true,
    ['break'] = true,
    ['continue'] = true, -- FAF Lua extension
    ['do'] = true,
    ['else'] = true,
    ['elseif'] = true,
    ['end'] = true,
    ['false'] = true,
    ['for'] = true,
    ['function'] = true,
    ['goto'] = true,
    ['if'] = true,
    ['in'] = true,
    ['local'] = true,
    ['nil'] = true,
    ['not'] = true,
    ['or'] = true,
    ['repeat'] = true,
    ['return'] = true,
    ['then'] = true,
    ['true'] = true,
    ['until'] = true,
    ['while'] = true,
}

---@param str any
---@return boolean
local function isIdentifier(str)
    return type(str) == "string" and
        not not str:match("^[_%a][_%a%d]*$") and
        not luaKeywords[str]
end

---@param k any
---@param sequenceLength integer
---@return boolean
local function isSequenceKey(k, sequenceLength)
    return type(k) == "number" and
        flr(k) == k and
        1 <= (k) and
        k <= sequenceLength
end

---@type table<string, number>
local defaultTypeOrders = {
    ['number'] = 1, ['boolean'] = 2, ['string'] = 3, ['table'] = 4,
    ['function'] = 5, ['userdata'] = 6, ['thread'] = 7,
}

---@param a any
---@param b any
---@return boolean
local function sortKeys(a, b)
    local ta, tb = type(a), type(b)


    if ta == tb and (ta == 'string' or ta == 'number') then
        return (a) < (b)
    end

    local dta = defaultTypeOrders[ta] or 100
    local dtb = defaultTypeOrders[tb] or 100


    return dta == dtb and ta < tb or dta < dtb
end

---@param t table
---@return table
---@return integer
---@return integer
local function getKeys(t)

    local seqLen = 1
    while _rawget(t, seqLen) ~= nil do
        seqLen = seqLen + 1
    end
    seqLen = seqLen - 1

    local keys, keysLen = {}, 0
    for k in rawpairs(t) do
        if not isSequenceKey(k, seqLen) then
            keysLen = keysLen + 1
            keys[keysLen] = k
        end
    end
    TableSort(keys, sortKeys)
    return keys, keysLen, seqLen
end

---@param buf table
---@param str string
local function puts(buf, str)
    buf.n = buf.n + 1
    buf[buf.n] = str
end

---@param inspector DebugInspector
local function tabify(inspector)
    puts(inspector.buf, inspector.newline .. rep(inspector.indent, inspector.level))
end

---@param v any
---@return string
function Inspector:getId(v)
    local id = self.ids[v]
    local ids = self.ids
    if not id then
        local tv = type(v)
        id = (ids[tv] or 0) + 1
        ids[v], ids[tv] = id, id
    end
    return tostring(id)
end

--- Puts a table key: `name` for identifiers, `[value]` otherwise. Consecutive keys form a path such as `Weapon[1].Label`
---@param k any
---@param first boolean # If false, identifiers get a leading dot
function Inspector:putKey(k, first)
    local buf = self.buf
    if isIdentifier(k) then
        if not first then
            puts(buf, '.')
        end
        puts(buf, k)
    else
        puts(buf, "[")
        self:putValue(k)
        puts(buf, "]")
    end
end

---@param v any
function Inspector:putValue(v)
    local buf = self.buf
    local tv = type(v)
    if tv == 'string' then
        puts(buf, smartQuote(v))
    elseif tv == 'number' or tv == 'boolean' or tv == 'nil' or
        tv == 'cdata' or tv == 'ctype' then
        puts(buf, tostring(v))
    elseif tv == 'table' and not self.ids[v] then
        local t = v

        if self.level >= self.depth then
            puts(buf, string.format("{...} -- %s (%g bytes)", tostring(t), debug.allocatedsize(t)))
        else
            local keys, keysLen, seqLen = getKeys(t)

            puts(buf, string.format("{ -- %s (%d bytes)", tostring(t), debug.allocatedsize(t)))
            self.level = self.level + 1

            for i = 1, seqLen + keysLen do
                if i > 1 then puts(buf, ',') end
                if i <= seqLen then
                    tabify(self)
                    self:putValue(t[i])
                else
                    local k = keys[i - seqLen]
                    tabify(self)
                    self:putKey(k, true)
                    puts(buf, ' = ')
                    self:putValue(t[k])
                end
            end

            local mt = getmetatable(t)
            if self.meta then
                if type(mt) == 'table' and not table.empty(mt) then
                    if seqLen + keysLen > 0 then puts(buf, ',') end
                    tabify(self)
                    puts(buf, '<metatable> = ')
                    self:putValue(mt)
                end
            end

            self.level = self.level - 1

            if keysLen > 0 or (self.meta and type(mt) == 'table' and not table.empty(mt)) then
                tabify(self)
            elseif seqLen > 0 then
                puts(buf, ' ')
            end

            puts(buf, '}')
        end

    else
        puts(buf, fmt('<%s %d>', tv, self:getId(v)))
    end
end

---@param options? DebugInspectOptions
---@return DebugInspector
local function newInspector(options)
    options = options or {}

    ---@type DebugInspector
    local inspector = setmetatable({
        buf = { n = 0 },
        ids = {},
        depth = options.depth or 3,
        meta = options.meta or false,
        level = 0,
        newline = options.newline or '\n',
        indent = options.indent or '  ',
    }, Inspector_mt)

    return inspector
end

--- Debugging code to inspect a table. This can be an extensive operation, at no point should this code run outside of a debugging session!
---@param root any
---@param options? DebugInspectOptions
---@return string
local function inspect(root, options)
    local inspector = newInspector(options)
    inspector:putValue(root)
    return table.concat(inspector.buf)
end

--- Compares paths key by key, in the order `inspect` prints hash keys
---@param a TableDiffEntry
---@param b TableDiffEntry
---@return boolean
local function sortDiffEntries(a, b)
    local pa, pb = a.path, b.path
    local na, nb = table.getn(pa), table.getn(pb)
    for i = 1, math.min(na, nb) do
        local ka, kb = pa[i], pb[i]
        if sortKeys(ka, kb) then return true end
        if sortKeys(kb, ka) then return false end
    end
    return na < nb
end

---@param inspector DebugInspector
---@param marker string
---@param path any[]
---@param value any
local function putDiffSide(inspector, marker, path, value)
    local buf = inspector.buf
    if buf.n > 0 then
        puts(buf, inspector.newline)
    end
    puts(buf, marker)

    local first = buf.n + 1
    local n = table.getn(path)
    for i = 1, n do
        inspector:putKey(path[i], i == 1)
    end
    if n > 0 then
        puts(buf, ' = ')
    end
    inspector:putValue(value)

    -- Marks every line of a multi-line key or value, including line breaks inside strings
    for i = first, buf.n do
        buf[i] = gsub(buf[i], '\n', '\n' .. marker)
    end
end

--- Debugging code to print the differences between two values, formatted like `repr`. Returns an empty string when they are equal
---
--- Each difference is a `- path = value` line for `t1` and a `+ path = value` line for `t2`, without the side where the key is absent
---
--- ```lua
--- LOG(reprdiff({ a = 1, b = { c = "x" }, [2] = true }, { a = 1, b = { c = "y" }, d = { 1 } }))
--- -- - [2] = true
--- -- - b.c = "x"
--- -- + b.c = "y"
--- -- + d = { -- table: 1A2B3C4D (40 bytes)
--- -- +   1 }
--- ```
---@see table.diff # for what counts as a difference
---@param t1 any
---@param t2 any
---@param options? DebugInspectOptions
---@return string
local function inspectDiff(t1, t2, options)
    local entries = table.diff(t1, t2)
    TableSort(entries, sortDiffEntries)

    local inspector = newInspector(options)
    for i = 1, table.getn(entries) do
        local entry = entries[i]
        if entry.left ~= nil then
            putDiffSide(inspector, '- ', entry.path, entry.left)
        end
        if entry.right ~= nil then
            putDiffSide(inspector, '+ ', entry.path, entry.right)
        end
    end

    return table.concat(inspector.buf)
end

-- backwards compatibility for mods

repr = inspect
repru = inspect
reprs = inspect
reprdiff = inspectDiff

---@param root any
---@param options? DebugInspectOptions
---@return string
reprsl = function(root, options)
    local str = inspect(root, options)
    LOG(str)
    return str
end
