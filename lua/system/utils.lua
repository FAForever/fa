---@declare-global

---@diagnostic disable: lowercase-global
-- ==========================================================================================
-- * File       : lua/system/utils.lua
-- * Authors    : Gas Powered Games, FAF Community, HUSSAR
-- * Summary    : Contains global functions for working with tables and strings
-- ==========================================================================================


-- upvalue globals for performance
local type = type 
local pcall = pcall 
local unpack = unpack 
local next = next
local getmetatable = getmetatable
local rawget = rawget
local rawequal = rawequal
local setmetatable = setmetatable

-- local Random = Random

-- upvalue table operations for performance
local TableInsert = table.insert 
local TableGetn = table.getn 
local TableRemove = table.remove 
local TableSort = table.sort

--- RandomIter(table) returns a function that when called, returns a pseudo-random element of the supplied table.
--- Each element of the table will be returned once. This is essentially for "shuffling" sets.
function RandomIter(someSet)
    local keyList = {}
    for key, val in someSet do
        TableInsert(keyList, key)
    end

    return function()
        local size = TableGetn(keyList)

        if size > 0 then
            local key = TableRemove(keyList, Random(1, size))
            return key, someSet[key]
        else
            return
        end
    end
end

--- safecall(msg, fn, ...) calls the given function with the given args, and
--- catches any error and logs a warning including the given message.
--- Returns nil if the function failed, otherwise returns the function's result.
function safecall(msg, fn, ...)
    local ok, result = pcall(fn, unpack(arg))
    if ok then
        return result
    else
        WARN("Problem " .. tostring(msg) .. ":\n" .. result)
        return
    end
end


if not rawget(table, 'empty') then
    -- This function should be defined in the engine for performance.
    -- See also: 
    -- - https://github.com/FAForever/FA-Binary-Patches/pull/98

    --- table.empty(t) returns true iff t has no keys/values.
    ---@param t? table
    ---@return boolean
    function table.empty(t)
        if type(t) ~= 'table' then return true end
        return next(t) == nil
    end
end

if not rawget(table, 'getsize') then
    -- This function should be defined in the engine for performance.
    -- See also: 
    -- - https://github.com/FAForever/FA-Binary-Patches/pull/98

    --- Returns actual size of a table, including string keys
    ---@param t table
    ---@return integer
    function table.getsize(t)
        if type(t) ~= 'table' then return 0 end
        local size = 0
        for k, v in t do
            size = size + 1
        end
        return size
    end

end

--- Returns a shallow copy of t
---@generic T
---@param t T
---@return T
function table.copy(t)
    if type(t) ~= 'table' then return t end

    local r = {}
    for k, v in t do
        r[k] = v
    end
    return r
end

---Returns the key of the first occurrence of `what` in this table, or `nil` if there are none.
---@generic K, V
---@param t table<K, V>?
---@param what V
---@return K? key
function table.find(t, what)
    if not t then return end
    for k,v in t do
        if v == what then return k end
    end
end

---Returns the key of the first element in the table that causes `fn` to return `true`, or `nil` if there are none.
---@generic K, V
---@param t table<K, V>
---@param fn fun(value: V): boolean?
---@return K? key
function table.findCustom(t, fn)
    if not t then return end
    for k, v in t do
        if fn(v) then return k end
    end
end

---Returns `true` if the table contains the given `value`.
---@generic K, V
---@param t table<K, V>
---@param value V
---@return boolean
function table.has(t, value)
    if not t then return false end
    for k, v in t do
        if v == value then return true end
    end
    return false
end

--- table.subset(t1,t2) returns true iff every key/value pair in t1 is also in t2
function table.subset(t1,t2)
    if not t1 and not t2 then return true end  -- nothing is in nothing
    if not t1 then return true end  -- nothing is in something
    if not t2 then return false end -- something is not in nothing
    for k,v in t1 do
        if t2[k] ~= v then return false end
    end
    return true
end

--- table.equal(t1,t2) returns true iff t1 and t2 contain the same key/value pairs.
function table.equal(t1,t2)
    return table.subset(t1,t2) and table.subset(t2,t1)
end

--- table.removeByValue(t,val) remove a field by value instead of by index
function table.removeByValue(t,val)
    if not t then return end -- prevent looping over nil table
    for k,v in t do
        if v == val then
            TableRemove(t,k)
            return
        end
    end
end

---@generic T
---@param t T
---@param backrefs? table
---@return T
function table.deepcopy(t,backrefs)
    backrefs = backrefs or { }

    if type(t) == 'table' then

        -- do not deep-copy anything with a metatable as that doesn't make sense. With this we
        -- naturally exclude deep-copying a brain, unit or other tables that are usually unique
        if not table.empty(getmetatable(t)) then
                WARN(reprs(debug.traceback()))
            return t
        end

        local b = backrefs[t]
        if b then
            return b
        end

        local r = {}
        backrefs[t] = r
        for k,v in t do
            r[k] = table.deepcopy(v,backrefs)
        end

        return r
    else
        return t
    end
end

--- Overwrites fields in t1 with fields from t2, and returns t1.  
--- The returned table may share structure with t2, so it is not safe to modify.  
--- For example: 
--- ```lua
---   t1 = { x=1, y=2, sub1={z=3}, sub2={w=4} }  
---   t2 = { y=5, sub1={a=6}, sub2="Fred" }  
---   merged(t2,t1) -> t1: { x=1, y=2, sub1={a=6,z=3}, sub2={w=4} }
---   merged(t1,t2) -> t1: { x=1, y=5, sub1={a=6,z=3}, sub2="Fred" }  
--- ```
---@param t1 table
---@param t2 table # Overwrites t1
---@return table
function table.merged(t1, t2)

    if t1==t2 then
        return t1
    end

    if type(t1)~='table' or type(t2)~='table' then
        return t2
    end

    local copied = nil
    for k,v in t2 do
        if type(v)=='table' then
            v = table.merged(t1[k], v)
        end
        if t1[k] ~= v then
            copied = copied or table.copy(t1)
            t1 = copied
            t1[k] = v
        end
    end

    return t1
end

--- Write all undefined keys from t2 into t1.
function table.assimilate(t1, t2)
    if not t2 then return t1 end -- prevent looping over nil table
    for k, v in t2 do
        if t1[k] == nil then
            t1[k] = v
        end
    end

    return t1
end

--- Remove all keys in t2 from t1.
function table.subtract(t1, t2)
    if not t2 then return t1 end -- prevent looping over nil table
    for k, v in t2 do
        t1[k] = nil
    end

    return t1
end

--- table.cat(t1, t2) performs a shallow "merge" of t1 and t2, where t1 and t2
--- are expected to be numerically keyed (existing keys are discarded).
--- e.g. table.cat({1, 2, 3}, {'A', 'House', 3.14})  ->  {1, 2, 3, 'A', 'House', 3.14}
---@return table
function table.cat(t1, t2)
    -- handling nil tables before lopping
    if not t1 then return table.copy(t2) end
    if not t2 then return table.copy(t1) end
    local r = {}
    for i,v in t1 do
        TableInsert(r, v)
    end

    for i,v in t2 do
        TableInsert(r, v)
    end

    return r
end

--- Concatenate arbitrarily-many tables (equivalent to table.cat, but varargs.
--- Slightly more overhead, but can constructively concat *all* the things)
function table.concatenate(...)
    local ret = {}

    for index = 1, TableGetn(arg) do
        if arg[index] then
            for k, v in arg[index] do
                TableInsert(ret, v)
            end
        end
    end

    return ret
end

--- Destructively concatenate two tables. (numerical keys only)
--- Appends the keys of t2 onto t1, returning it. The original t1 is destroyed,
--- but this avoids the need to copy the values in t1, saving some time.
function table.destructiveCat(t1, t2)
    for k, v in t2 do
        TableInsert(t1, v)
    end
end

--- table.sorted(t, [comp]) is the same as table.sort(t, comp) except it returns
--- a sorted copy of t, leaving the original unchanged.
---@generic T
---@param t T[]
---@param comp? fun(v: T): boolean An optional comparison function, defaulting to less-than.
---@return T[] copy Sorted copy of the original table
function table.sorted(t, comp)
    local r = table.copy(t)
    TableSort(r, comp)
    return r
end

--- sort_by(field) provides a handy comparison function for sorting
--- a list of tables by some field.
---
--- For example,
---       my_list={ {name="Fred", ...}, {name="Wilma", ...}, {name="Betty", ...} ... }
---
---       table.sort(my_list, sort_by 'name')
---           to get names in increasing order
---
---       table.sort(my_list, sort_down_by 'name')
---           to get names in decreasing order
function sort_by(field)
    return function(t1,t2)
        return t1[field] < t2[field]
    end
end

function sort_down_by(field)
    return function(t1,t2)
        return t2[field] < t1[field]
    end
end

--- table.keys(t, [comp]) returns a list of the keys of t, sorted.
--- [comp] is an optional comparison function, defaulting to less-than, e.g.
-- table.keys(t) -- returns keys in increasing order (low performance with large tables)
-- table.keys(t, function(a, b) return a > b end) -- returns keys in decreasing order (low performance with large tables)
-- table.keys(t, false) -- returns keys without comparing/sorting (better performance with large tables)
function table.keys(t, comp)
    local r = {}
    if not t then return r end -- prevents looping over nil table
    local n = 1
    for k,v in t do
        r[n] = k -- faster than table.insert(r,k)
        n = n + 1
    end
    if comp ~= false then TableSort(r, comp) end
    return r
end

--- table.values(t) Return a list of the values of t, in unspecified order.
function table.values(t)
    local r = {}
    if not t then return r end -- prevents looping over nil table
    local n = 1
    for k,v in t do
        r[n] = v -- faster than table.insert(r,v)
        n = n + 1
    end
    return r
end

--- Concatenate keys of a table into a string and separates them by optional string.
function table.concatkeys(t, sep)
    sep = sep or ", "
    local tt = table.keys(t)
    return table.concat(tt,sep)
end

--- Iterates over a table in key-sorted order:
---   for k,v in sortedpairs(t) do
---       print(k,v)
---   end
--- comp is an optional comparison function, defaulting to less-than.
---@generic K, V
---@param t table<K, V>
---@param comp? fun(a: K, b: K):boolean
---@return fun(): K, V
function sortedpairs(t, comp)
    local keys = table.keys(t, comp)
    local i=1
    return function()
        local k = keys[i]
        if k~=nil then
            i=i+1
            return k,t[k]
        end
    end
end

--- Returns a table with keys and values from t reversed.
--- e.g. table.inverse {'one','two','three'} => {one=1, two=2, three=3}
---      table.inverse {foo=17, bar=100}     => {[17]=foo, [100]=bar}
--- If t contains duplicate values, it is unspecified which one will be returned.
--- e.g. table.inverse {foo='x', bar='x'} => possibly {x='bar'} or {x='foo'}
function table.inverse(t)
    if not t then return {} end -- prevents looping over nil table
    local r = {}
    for k,v in t do
        r[v] = k
    end
    return r
end

--- Reverses order of values in a table using their index
--- table.reverse {'one','two','three'} => {'three', 'two', 'one'}
function table.reverse(t)
    if not t then return {} end -- prevents looping over nil table
    local r = {}
    local items = table.indexize(t) -- convert from hash table
    local itemsCount = table.getn(t)
    for k, v in ipairs(items) do
        r[itemsCount + 1 - k] = v
    end
    return r
end

--- Combines a series of tables into one table. Returns a new table. The parameters are merged into the new table in order
---@see table.assimilate
---@param ... table[]
---@return table
function table.combine(...)
    local combined = { }
    for k = 1, arg.n do
        for key, value in arg[k] do
            combined[key] = value
        end
    end

    return combined
end

--- Converts hash table to a new table with keys from 1 to size of table and the same values
--- it is useful for preparing hash table before sorting its values
--- table.indexize { [a] = 'one', [b] = 'two', [c] = 'three' } =>
---                { [1] = 'one', [2] = 'two', [3] = 'three' }
function table.indexize(t)
    if not t then return {} end -- prevents looping over nil table
    local r = {}
    local n = 1
    for k, v in t do
        r[n] = v -- faster than table.insert(r, v)
        n = n + 1
    end
    return r
end

--- Converts a table to a new table with values as keys and values equal to true, duplicated table values are discarded
--- it is useful for quickly looking up values in tables instead of looping over them
--- table.hash { [1] = 'A',  [2] = 'B',  [3] = 'C',  [4] = 'C' } =>
---            { [A] = true, [B] = true, [C] = true }
---@generic K, V
---@param t table<K, V>
---@return table<V, true>
function table.hash(t)
    if not t then return {} end -- prevents looping over nil table
    local r = {}
    for k, v in t do
        if type(v) ~= "string" and type(v) ~= 'number' then
            r[tostring(v)] = true
        else
            r[v] = true
        end
    end
    return r
end

--- Converts a table to a new table with values as keys only if their values are true
--- it is reverse logic of table.hash(t)
--- table.unhash { [A] = true, [B] = true, [C] = false }  =>
--               { [1] = 'A',  [2] = 'B', }
function table.unhash(t)
    if not t then return {} end -- prevents looping over nil table
    local r = {}
    local n = 1
    for k, v in t do
        if v then
            r[n] = k -- faster than table.insert(r, k)
            n = n + 1
        end
    end
    return r
end

--- Gets keys of hash table if their values equal to specified boolean value, defaults to true
--- it is useful to check which keys are present or not in a hash table
--- t = { [A] = true, [B] = true, [C] = false }
--- table.hashkeys(t, true)  =>  { 'A', 'B' }
--- table.hashkeys(t, false) =>  { 'C' }
function table.hashkeys(t, value)
    if value == nil then value = true end -- defaulting to true
    local r = table.filter(t, function(v) return v == value end)
    return table.keys(r)
end

--- table.map(fn,t) returns a table with the same keys as t but with `fn` applied to each value.
---@generic T
---@param t T[]
---@param fn fun(v: T): any
---@return table
function table.map(t, fn)
    if not t then return {} end -- prevents looping over nil table
    local r = {}
    for k,v in t do
        r[k] = fn(v)
    end
    return r
end

--- table.shuffle(t) returns a shuffled table
function table.shuffle(t)
    local r = {}
    for key, val in RandomIter(t) do
        if type(key) == 'number' then
            TableInsert(r, val)
        else
            r[key] = val
        end
    end
    return r
end

-- table.binsert(t, value, cmp) binary insert value into table using cmp-func
function table.binsert(t, value, cmp)
      local cmp = cmp or (function(a,b) return a < b end)
      local start, stop, mid, state = 1, table.getsize(t), 1, 0
      while start <= stop do
         mid = math.floor((start + stop) / 2)
         if cmp(value, t[mid]) then
            stop, state = mid - 1, 0
         else
            start, state = mid + 1, 1
         end
      end

      TableInsert(t, mid + state, value)
      return mid + state
   end

-- Pretty-print a table. Depressingly large amount of wheel-reinvention were required, thanks to
-- SC's LUA being a bit weird and the existing solutions to this problem being aggressively optimized
function printField(k, v, tblName, printer)
    if not printer then printer = WARN end
    if not tblName then tblName = "" end
    if "table" == type(k) then
        table.print(k, tblName .. " ", printer)
    else
        tblName = tblName .. '' .. tostring(k)
    end
    if "string" == type(v) then
        printer(tblName .. " = " .. "\"" .. v .. "\"")
    elseif "table" == type(v) then
        --printer(tblName .. k .. " = ")
        table.print(v, tblName .. "  ", printer)
    else
        printer(tblName .. " = " .. tostring(v))
    end
end

--- Prints keys and values of a table and sub-tables if present
--- @param tbl? table specifies a table to print
--- @param tblPrefix? string specifies optional table prefix/name
--- @param printer? function specifies optional message printer: LOG, WARN, error, etc.
--- e.g. table.print(categories)
---      table.print(categories, 'categories')
---      table.print(categories, 'categories', 'WARN')
function table.print(tbl, tblPrefix, printer)
    if not printer then printer = LOG end
    if not tblPrefix then tblPrefix = "" end
    if not tbl then
        printer(tblPrefix .." table is nil")
        return
    end
    if table.empty(tbl) then
        printer(tblPrefix .." { }")
        return
    end
    printer(tblPrefix.." {")
    for k, v in pairs(tbl) do
        printField(k, v, tblPrefix .. "    ", printer)
    end

    printer(tblPrefix.." }")
end

--- Return shallow-copied, filtered table containing every mapping from table for which function `fn` returns true when passed the value.
---@generic K, V
---@param t table<K, V> # table to filter
---@param fn? fun(value: V): boolean # Value filter function. Defaults to checking if a value is truthy
function table.filter(t, fn)
    local r = {}
    if not fn then fn = function(v) return v end end
    for k, v in t do
        if fn(v) then
            r[k] = v
        end
    end
    return r
end

---@class TableDiffEntry
---@field path any[] # Keys leading from the roots to the differing values, outermost first. Empty when the roots themselves differ
---@field left any # Value in the first table, or `nil` when the key is absent there
---@field right any # Value in the second table, or `nil` when the key is absent there

---@class TableDiffNode
---@field left table
---@field right table
---@field parent? TableDiffNode
---@field key any # Key in the parent
---@field depth number # Length of the path, 0 for the roots

---@param node TableDiffNode
---@param key any
---@return any[]
local function TableDiffPath(node, key)
    local path = {}
    path[node.depth + 1] = key
    while node.parent do
        path[node.depth] = node.key
        node = node.parent
    end
    return path
end

--- Returns every value that differs between two tables, in no particular order. Use `reprdiff` for a sorted, readable version
---
--- - Nested tables are compared by content and may contain cycles. Metatables are ignored
--- - A pair of tables that can be reached by several paths is compared once, and reported under a shortest path
--- - Array elements are compared by index, so removing one from the middle reports every element after it
--- - Arguments that aren't tables are compared directly
---
--- ```lua
--- local diff = table.diff({ a = 1, b = { c = 2 } }, { a = 1, b = { c = 3 }, d = false })
--- -- diff = {
--- --     { path = { "b", "c" }, left = 2, right = 3 },
--- --     { path = { "d" }, right = false },
--- -- }
--- table.empty(table.diff({ 1, { 2 } }, { 1, { 2 } })) -- true
--- ```
---@param t1 any
---@param t2 any
---@return TableDiffEntry[]
function table.diff(t1, t2)
    if rawequal(t1, t2) then
        return {}
    end
    if type(t1) ~= 'table' or type(t2) ~= 'table' then
        return { { path = {}, left = t1, right = t2 } }
    end

    ---@type TableDiffEntry[]
    local entries = {}
    local entryCount = 0

    -- Breadth-first, so that shared tables are reached by their shortest path
    ---@type TableDiffNode[]
    local queue = { { left = t1, right = t2, depth = 0 } }
    local queueCount = 1
    local head = 1

    ---@type table<table, table<table, true>>
    local seen = { [t1] = { [t2] = true } }

    while head <= queueCount do
        local node = queue[head]
        local left, right = node.left, node.right
        head = head + 1

        for k, l in next, left do
            local r = rawget(right, k)
            if type(l) == 'table' and type(r) == 'table' then
                local seenRight = seen[l]
                if not seenRight then
                    seenRight = {}
                    seen[l] = seenRight
                end
                if not rawequal(l, r) and not seenRight[r] then
                    seenRight[r] = true
                    queueCount = queueCount + 1
                    queue[queueCount] = { left = l, right = r, parent = node, key = k, depth = node.depth + 1 }
                end
            elseif not rawequal(l, r) then
                entryCount = entryCount + 1
                entries[entryCount] = { path = TableDiffPath(node, k), left = l, right = r }
            end
        end

        for k, r in next, right do
            if rawget(left, k) == nil then
                entryCount = entryCount + 1
                entries[entryCount] = { path = TableDiffPath(node, k), right = r }
            end
        end
    end

    return entries
end

--- Returns total count of values that match function `fn`
---@generic K, V
---@param t table<K, V>
---@param fn? fun(value: V): boolean # Defaults to checking if value is truthy
function table.count(t, fn)
    if not t then return 0 end -- prevents looping over nil table
    if not fn then fn = function(v) return v end end
    local r = table.filter(t, fn)
    return table.getsize(r)
end

--- Returns a new table with unique values stored using numeric keys and it does not preserve keys of the original table
---@generic T, G
---@param t? table<T, G>
---@return table<T, G> | nil
function table.unique(t)
    if not t then return end -- prevents looping over nil table
    local unique = {}
    local ins = {}
    local n = 0
    for k, v in t do
        if not ins[v] then
            n = n + 1
            unique[n] = v -- faster than table.insert(unique, v)
            ins[v] = true
        end
    end

    return unique
end


---Returns a random entry from an array
---@generic T
---@param array T[]
---@return T
function table.random(array)
    return array[Random(1, TableGetn(array))]
end

---Removes all elements from the table
---@param t table
function table.clear(t)
    if not t then return end
    for k, _ in t do
        t[k] = nil
    end
end


-- Lua 5.0 implementation of the Lua 5.1 function string.match
-- Returns a regex match
-- optional param init defines where to start searching. Can be negative to search from the end.
rawset(string, 'match', function(input, exp, init)
    local match
    string.gsub(input:sub(init or 1), exp, function(...) match = arg end, 1)
    if match then
        return unpack(match)
    end
end)

-- gfind was renamed to gmatch in Lua 5.1. added gmatch for additional compatibility
rawset(string, 'gmatch', string.gfind)

--- Concatenates a list of strings into one, separated by `sep`. Alias of `table.concat`.
---@type fun(list: string[], sep?: string): string
string.join = table.concat

--- "explode" a string into a series of tokens, using a separator character `sep`
---@param str string
---@param sep? string Defaults to `:`
---@return string[]
function string.split(str, sep)
    sep = sep or ":"
    local fields = {}
    local pattern = string.format("([^%s]+)", sep)
    ---@diagnostic disable-next-line: discard-returns
    str:gsub(pattern, function(c) fields[table.getn(fields)+1] = c end)
    return fields
end

--- Extracts a string between two specified strings
---
--- e.g. `string.extractBetween('/path/name_end.lua', '/', '_end', true)` --> name
---@param str string
---@param from string
---@param to string
---@param fromEnd? boolean Defaults to `false`
---@return string?
function string.extractBetween(str, from, to, fromEnd)
    local pattern = from .. '(.*)' .. to
    if fromEnd then pattern = '.*' .. pattern end
    local _, _, m = str:find(pattern)
    return m
end

--- Adds comma as thousands separator in specified value
--- e.g. string.commaFormat(10000) --> 10,000
---@param value number
---@return string
function string.commaFormat(value)
    local str = value or 0 ---@type number | string
    while true do
      local k
      str, k = string.gsub(str, "^(-?%d+)(%d%d%d)", '%1,%2')
      ---@cast str string
      if k == 0 then
        break
      end
    end
    return str
end

--- Prepends a string with specified symbol or one space
---@param str string
---@param symbol string? # Defaults to `" "`
---@return string
function string.prepend(str, symbol)
    if not symbol then symbol = ' ' end
    return symbol .. str
end

--- Splits a string with camel case to a string with separate words
--- e.g. string.splitCamelCase('SupportCommanderUnit') -> 'Support Commander Unit'
---@param str string
---@return string
function string.splitCamelCase(str)
    local first = str:sub(1, 1)
    local split = first .. str:sub(2):gsub("[A-Z]", string.prepend)
    return (split:gsub("^.", string.upper))
end


if not rawget(string, 'reverse') then
    -- The Moho engine's Lua runtime is Lua 5.0, which predates `string.reverse` (a Lua 5.1
    -- addition) -- see engine/Library.lua where it is explicitly annotated as absent. This
    -- polyfill should be defined in the engine for performance if that ever changes.

    --- Reverses order of letters for specified string
    --- e.g. string.reverse('abc123') --> 321cba
    ---@param str string
    ---@return string
    function string.reverse(str)
        local tbl = {}
        str:gsub(".", function(c) table.insert(tbl,c) end)
        tbl = table.reverse(tbl)
        return table.concat(tbl)
    end
end

--- Capitalizes each word in specified string
--- e.g. string.capitalize('hello supreme commander') --> Hello Supreme Commander
---@param str string
---@return string
function string.capitalize(str)
    return string.gsub(" "..str, "%W%l", string.upper):sub(2)
end

---Check if a given string starts with specified string
---@param str string
---@param startString string
---@return boolean
function string.startsWith(str, startString)
   return str:sub(1, startString:len()) == startString
end

---Check if a given string ends with specified string
---@param str string
---@param endString string
---@return boolean
function string.endsWith(str, endString)
   return endString == '' or str:sub(-endString:len()) == endString
end

local name = type('')
local mmt = {
    __newindex = function(_, key, _)
        error(("Attempt to set attribute '%s' on %s"):format(tostring(key), name), 2)
    end,
}
setmetatable(getmetatable(''), mmt)

--- Sorts two variables based on their numeric value or alpha order (strings)
function Sort(itemA, itemB)
    if not itemA or not itemB then return 0 end

    if type(itemA) == "string" or
       type(itemB) == "string" then
        if itemA:lower() == itemB:lower() then
            return 0
        else
            -- sort string using alpha order
            return itemA:lower() < itemB:lower()
        end
    else
       if math.abs(itemA - itemB) < 0.0001 then
            return 0
       else
            -- sort numbers in decreasing order
            return itemA > itemB
       end
    end
end

---Rounds a number to specified double precision
---@param num number
---@param idp? number
---@return number
function math.round(num,idp)
    if not idp then
        return math.floor(num+.5)
    end

    idp = math.pow(10,idp)
    return math.floor(num*idp+.5)/idp
end

--- Clamps numeric value to specified Min and Max range
---@param v number
---@param min number
---@param max number
---@return number
function math.clamp(v, min, max)
    if v <= min then return min end
    if v >= max then return max end
    return v
end

-- Return a table parsed from key:value pairs passed on the command line
-- Example:
--  command line args: /arg key1:value1 key2:value2
--  GetCommandLineArgTable("/arg") -> {key1="value1", key2="value2"}
function GetCommandLineArgTable(option)
    -- Find total number of args
    local nextMax = 1
    local args, nextArgs = nil, nil
    repeat
        nextArgs, args = GetCommandLineArg(option, nextMax), nextArgs
        nextMax = nextMax + 1
        -- GetCommandLineArg tokenizes without being limited by `/`, so we need to stop manually
    until not nextArgs or nextArgs[nextMax - 1]:sub(0,1) == "/"

    -- Construct result table
    local result = {}
    if args then
        for _, arg in args do
            local pair = string.split(arg, ":")
            local name, value = pair[1], pair[2]
            result[name] = value
        end
    end

    return result
end

--- Creates timer for profiling task(s) and calculating time delta between consecutive function calls, e.g.
--- local timer = CreateTimer()
--- timer:Start() -- then execute some LUA code
--- timer:Stop()
--- or
--- timer:Start('task1') -- then execute task --1
--- timer:Stop('task1')
--- timer:Start('task2') -- then execute task --2
--- timer:Stop('task2')
function CreateTimer()
    return {
        tasks = {},
        Reset = function(self)
            self.tasks = {}
        end,
        -- starts profiling timer for optional task name
        Start = function(self, name, useLogging)
            name = self:Verify(name)
            -- capture start time
            self.tasks[name].stop  = nil
            self.tasks[name].start = CurrentTime()
            self.tasks[name].calls = self.tasks[name].calls + 1

            if useLogging then
                LOG('Timing task: ' ..  name .. ' started')
            end
        end,
        -- stops profiling timer and calculates stats for optional task name
        Stop = function(self, name, useLogging)
            name = self:Verify(name)
            -- capture stop time
            self.tasks[name].stop  = CurrentTime()
            self.tasks[name].time  = self.tasks[name].stop - self.tasks[name].start
            self.tasks[name].total = self.tasks[name].total + self.tasks[name].time
            -- track improvements between consecutive profiling of the same task
            if self.tasks[name].last then
               self.tasks[name].delta = self.tasks[name].last - self.tasks[name].time
            end
            -- save current time for comparing with the next task profiling
            self.tasks[name].last = self.tasks[name].time

            if useLogging then
                LOG('Timing task: ' ..  name ..' completed in ' ..  self:ToString(name))
            end
            return self:ToString(name)
        end,
        -- verifies if profiling timer has stats for optional task name
        Verify = function(self, name)
            if not name then name = 'default-task' end
            if not self.tasks[name] then
                self.tasks[name] = {}
                self.tasks[name].name  = name
                self.tasks[name].start = nil
                self.tasks[name].stop  = nil
                self.tasks[name].delta = nil
                self.tasks[name].last  = nil
                self.tasks[name].calls = 0
                self.tasks[name].total = 0
                self.tasks[name].time  = 0
            end
            return name
        end,
        -- gets stats for optional task name
        GetStats = function(self, name)
            name = self:Verify(name)
            return self.tasks[name]
        end,
        -- gets time for optional task name
        GetTime = function(self, name)
            name = self:Verify(name)
            local ret = ''
            if not self.tasks[name].start then
                WARN('Timer cannot get time duration for not started task: ' ..  tostring(name))
            elseif not self.tasks[name].stop then
                WARN('Timer cannot get time duration for not stopped task: ' ..  tostring(name))
            else
                ret = string.format("%0.3f seconds", self.tasks[name].time)
            end
            return ret
        end,
        -- gets time delta between latest and previous profiling of named tasks
        GetDelta = function(self, name)
            name = self:Verify(name)
            local ret = ''
            if not self.tasks[name].delta then
                WARN('Timer cannot get time delta after just one profiling of task: ' ..  tostring(name))
            else
                ret = string.format("%0.3f seconds", self.tasks[name].delta)
                if self.tasks[name].delta > 0 then
                    ret = '+' .. ret
                end
            end
            return ret
        end,
        -- gets time total of all profiling calls of named tasks
        GetTotal = function(self, name)
            name = self:Verify(name)
            local ret = ''
            if not self.tasks[name].start then
                WARN('Timer cannot get time total for not started task: ' ..  tostring(name))
            else
                ret = string.format("%0.3f seconds", self.tasks[name].total)
            end
            return ret
        end,
        -- converts profiling stats for optional named task to string
        ToString = function(self, name)
            name = self:Verify(name)
            local ret = self:GetTime(name)
            if self.tasks[name].delta then
                ret = ret .. ', delta: ' .. self:GetDelta(name)
            end
            if self.tasks[name].calls > 1 then
                ret = ret .. ', calls: ' .. tostring(self.tasks[name].calls)
                ret = ret .. ', total: ' .. self:GetTotal(name)
            end
            return ret
         end,
        -- prints profiling stats of all tasks in increasing order of tasks
        -- @param key is optional sorting argument of tasks, e.g. 'stop', 'time', 'start'
         Print = function(self, key)
            key = key or 'stop'
            local sorted = table.indexize(self.tasks)
            sorted = table.sorted(sorted, sort_by(key))
            for _, task in sorted do
                if task.stop then
                    LOG('Timing task: ' ..  task.name ..' completed in ' ..  self:ToString(task.name))
                end
            end
         end
    }
end



local vector_metatable = getmetatable(Vector2(0, 0))

function UnsafeQuaternion(x, y, z, w)
    return setmetatable({x, y, z, w}, vector_metatable)
end

--- Constructs a quaternion with the given components. Absent ones default to `0`.
--- If the quaternion isn't of unit length, then it is normalized.
---@param x? number
---@param y? number
---@param z? number
---@param w? number
---@return Quaternion
function Quaternion(x, y, z, w)
    x, y, z, w = x or 0, y or 0, z or 0, w or 0
    local lenSq = x*x + y*y + z*z + w*w
    local dif = 1 - lenSq
    -- maximum residual to unit length from `EulerToQuaternion` magnitude squared appears to be about 3.5e-7
    -- squaring this is easier than using `math.abs`
    if dif*dif > 1.6e-13 then
        -- normalize any quaternions that break the unit length invariant
        lenSq = math.sqrt(lenSq)
        x, y, z, w = x / lenSq, y / lenSq, z / lenSq, w / lenSq -- let any divide-by-zero fail
    end
    return UnsafeQuaternion(x, y, z, w)
end


-- In these functions, we use `z` instead of `3` when we don't know which type of vector it is
-- because the builtin `__index` method throws a fit if it can't find the field for a Vector2
-- (but it handles `z` fine as it knows that it maps to `3`, which happens to be nil).
-- Similarly, we `rawget` index 4 so that non-quaternions don't crash the game.

---@overload fun(self: Vector2): Vector2
---@param self Vector
---@return Vector
function vector_metatable.__unm(self)
    if rawget(self, 4) then
        -- negative orientation???
        error("incompatible vector type for negation: quaternion")
    end

    local newX, newY, z = -self[1], -self[2], self.z
    if z then
        return Vector(newX, newY, -z)
    end

    ---@diagnostic disable-next-line: return-type-mismatch
    return Vector2(newX, newY)
end

---@overload fun(a: Vector2, b: Vector2): Vector2
---@param a Vector
---@param b Vector
---@return Vector
function vector_metatable.__add(a, b)
    if getmetatable(a) ~= getmetatable(b) then
        error("invalid argument for vector addition")
    end

    if rawget(a, 4) or rawget(b, 4) then
        --- translating orientation doesn't make sense
        error("incompatible vector type for addition: quaternion")
    end

    local a3, b3 = a.z, b.z
    if a3 then
        if b3 then
            return setmetatable({b[1] + a[1], b[2] + a[2], b3 + a3}, vector_metatable)
        else
            error("incompatible vector types for addition: Vector + Vector2")
        end
    else
        if b3 then
            error("incompatible vector types for addition: Vector2 + Vector")
        end

        return setmetatable({b[1] + a[1], b[2] + a[2]}, vector_metatable)
    end
end

---@overload fun(a: Vector2, b: Vector2): Vector2
---@param a Vector
---@param b Vector
---@return Vector
function vector_metatable.__sub(a, b)
    if getmetatable(a) ~= getmetatable(b) then
        error("invalid argument for vector subtraction")
    end

    if rawget(a, 4) or rawget(b, 4) then
        --- translating orientation doesn't make sense
        error("incompatible vector type for subtraction: quaternion")
    end

    local a3, b3 = a.z, b.z
    if a3 then
        if b3 then
            return setmetatable({b[1] - a[1], b[2] - a[2], b3 - a3}, vector_metatable)
        else
            error("incompatible vector types for subtraction: Vector - Vector2")
        end
    else
        if b3 then
            error("incompatible vector types for subtraction: Vector2 - Vector")
        end

        return setmetatable({b[1] - a[1], b[2] - a[2]}, vector_metatable)
    end
end

---@overload fun(a: Quaternion, b: Vector): Quaternion   rotation composition
---@overload fun(a: Quaternion, b: number): Quaternion   scaling
---@overload fun(a: Vector, b: Quaternion): Quaternion   rotation composition
---@overload fun(a: Vector, b: Vector): Vector           cross product
---@overload fun(a: Vector, b: number): Vector           scaling
---@overload fun(a: Vector2, b: number): Vector2         scaling
---@param a Quaternion
---@param b Quaternion
---@return Quaternion
function vector_metatable.__mul(a, b)
    local a3 = a.z
    if type(b) == "number" then
        if rawget(a, 4) then
            -- Even though we could multiply each component by the scalar, scaling an orientation
            -- doesn't make sense and would break the unit length invariant
            error("incompatible vector type for scalar multiplication: quaternion")
        end
        if a3 then
            -- Vector * Scalar
            ---@diagnostic disable-next-line: return-type-mismatch
            return Vector(a[1] * b, a[2] * b, a3 * b)
        end
        -- Vector2 * Scalar
        ---@diagnostic disable-next-line: return-type-mismatch
        return Vector2(a[1] * b, a[2] * b)
    end

    if getmetatable(a) ~= getmetatable(b) then
        error("invalid argument for vector multiplication")
    end
    local b3 = b.z
    if not a3 or not b3 then
        error("incompatible vector type for multiplication: Vector2")
    end

    local a1, a2, a4 = a[1], a[2], rawget(a, 4)
    local b1, b2, b4 = b[1], b[2], rawget(b, 4)
    if a4 then
        if b4 then
            -- Quaternion * Quaternion
            return UnsafeQuaternion(
                a1 * b4 + a4 * b1 - a3 * b2 + a2 * b3,
                a2 * b4 + a3 * b1 + a4 * b2 - a1 * b3,
                a3 * b4 - a2 * b1 + a1 * b2 + a4 * b3,
                a4 * b4 - a1 * b1 - a2 * b2 - a3 * b3
            )
        end

        -- Quaternion * Vector (Quaternion with no spin)
        return UnsafeQuaternion(
             a4 * b1 - a3 * b2 + a2 * b3,
             a3 * b1 + a4 * b2 - a1 * b3,
            -a2 * b1 + a1 * b2 + a4 * b3,
            -a1 * b1 - a2 * b2 - a3 * b3
        )
    end

    if b4 then
        -- Vector (Quaternion with no spin) * Quaternion
        return UnsafeQuaternion(
             a1 * b4 - a3 * b2 + a2 * b3,
             a2 * b4 + a3 * b1 - a1 * b3,
             a3 * b4 - a2 * b1 + a1 * b2,
            -a1 * b1 - a2 * b2 - a3 * b3
        )
    end

    -- Vector x Vector (cross-product)
    ---@diagnostic disable-next-line: return-type-mismatch
    return Vector(
        a2 * b3 - a3 * b2,
        a3 * b1 - a1 * b3,
        a1 * b2 - a2 * b1
    )
end

-- ==========================================================================================
-- * Deprecated aliases - kept for backwards compatibility with code that hasn't been
-- * updated to use the string library equivalents yet.
-- ==========================================================================================

---@deprecated Use `string.join` instead.
StringJoin = string.join
---@deprecated Use `string.split` instead.
StringSplit = string.split
---@deprecated Use `string.extractBetween` instead.
StringExtract = string.extractBetween
---@deprecated Use `string.commaFormat` instead.
StringComma = string.commaFormat
---@deprecated Use `string.prepend` instead.
StringPrepend = string.prepend
---@deprecated Use `string.splitCamelCase` instead.
StringSplitCamel = string.splitCamelCase
---@deprecated Use `string.reverse` instead.
StringReverse = string.reverse
---@deprecated Use `string.capitalize` instead.
StringCapitalize = string.capitalize
---@deprecated Use `string.startsWith` instead.
StringStarts = string.startsWith
---@deprecated Use `string.startsWith` instead.
StringStartsWith = string.startsWith
---@deprecated Use `string.endsWith` instead.
StringEnds = string.endsWith
