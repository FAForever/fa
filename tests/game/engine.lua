-- A stand-in for the engine, for tests of the game's own modules in the plain Lua interpreter: files, preferences,
-- threads and time, and the controls of the interface with their real layout, as lua/lazyvar.lua and lua/maui run on
-- it. What it doesn't implement does nothing and returns nil. run.py starts it with the index of the files and a test
--
-- A test starts with `local Engine = StartEngine("user")`, or "sim" for the simulation

local indexFile, testFile = arg[1], arg[2]
arg = nil

-- luft looks for LOG to find out whether it runs in the game
local luft = require "./tests/packages/luft"

-- filled by the index
Files, Assets, EngineFunctions, EngineClasses = nil, nil, nil, nil
dofile(indexFile)

local Files, Assets = Files, Assets
local loadstring = loadstring -- lua/SimHooks.lua removes it

---@class TestEngine
---@field Warnings string[]             # everything that WARN printed
---@field Calls table<string, any[][]>  # arguments of the calls of functions that `Engine.Record` replaced
---@field Preferences table             # what GetPreference reads
---@field Time number                   # seconds since the start
local Engine = {
    Warnings = {},
    Calls = {},
    Preferences = { profile = { current = 1, profiles = { { Name = "Tester", options = {} } } } },
    Time = 0,
}

-- One difference remains: in the game `1 < nil` is false and `nil < 1` is true, here both are errors

--- What `a.b` does in the game: nothing but tables, strings, and engine objects have fields, the others give nil
function __get(object, key)
    local kind = type(object)
    if kind == "table" or kind == "userdata" or kind == "string" then
        return object[key]
    end
end

local function Copy(value)
    if type(value) ~= "table" then
        return value
    end
    local copy = {}
    for key, entry in value do
        copy[key] = Copy(entry)
    end
    return copy
end

--#region Log

local function Join(values)
    local parts = {}
    for k = 1, values.n do
        parts[k] = tostring(values[k])
    end
    return table.concat(parts, "\t")
end

LOG = function() end
SPEW = function() end
_ALERT = function() end

function WARN(...)
    table.insert(Engine.Warnings, Join(arg))
end

--#endregion
--#region Files

--- Adds a file, or replaces one of the repository
---@param path string
---@param text string
function Engine.AddFile(path, text)
    Files[string.lower(path)] = { text = text }
end

---@param path string
function Engine.RemoveFile(path)
    Files[string.lower(path)] = nil
end

function doscript(path, environment)
    local file = Files[string.lower(path)]
    if not file then
        error("there is no file " .. path, 2)
    end
    local text
    if type(file) == "table" then
        text = file.text
    else
        local handle = io.open(file, "rb")
        text = handle:read("*a")
        handle:close()
    end
    local chunk, message = loadstring(text, "@" .. path)
    if not chunk then
        error(message, 2)
    end
    setfenv(chunk, environment or _G)
    chunk()
end

function exists(path)
    path = string.lower(path)
    -- the common textures are files of the game itself
    return (Files[path] or Assets[path] or string.sub(path, 1, 20) == "/textures/ui/common/") and true or false
end

function DiskGetFileInfo(path)
    return exists(path) and { IsFolder = false, SizeBytes = 1, IsReadOnly = true } or false
end

function DiskFindFiles(folder, pattern)
    folder = string.lower(folder)
    if string.sub(folder, -1) ~= "/" then
        folder = folder .. "/"
    end
    pattern = string.gsub(string.lower(pattern), "([%.%-%+])", "%%%1")
    pattern = string.gsub(pattern, "%*", ".*") .. "$"
    local found = {}
    for _, paths in { Files, Assets } do
        for path in paths do
            if string.sub(path, 1, string.len(folder)) == folder and string.find(path, pattern) then
                table.insert(found, path)
            end
        end
    end
    table.sort(found)
    return found
end

--- Resolves the `..` in a path
function FileCollapsePath(path)
    local count
    repeat
        path, count = string.gsub(path, "/[^/]+/%.%./", "/", 1)
    until count == 0
    return path
end

function Dirname(path)
    return (string.gsub(path, "[^/]*$", ""))
end

function Basename(path, stripExtension)
    local name = string.gsub(path, ".*/", "")
    if stripExtension then
        name = string.gsub(name, "%.[^%.]*$", "")
    end
    return name
end

--- The error of an import that failed. The game prints it as a warning, followed by one for each file that imports it.
--- What the file itself warned about comes before that
---@param first number     # the number of warnings before the import
---@return string
function Engine.ImportError(first)
    for index = table.getn(Engine.Warnings), first + 1, -1 do
        if not string.find(Engine.Warnings[index], "Error importing '", 1, true) then
            return Engine.Warnings[index]
        end
    end
    return "The import failed without an error"
end

--#endregion
--#region Preferences

function GetPreference(path, default)
    local value = Engine.Preferences
    for key in string.gfind(path, "[^%.]+") do
        if type(value) ~= "table" then
            return default
        end
        local found = value[key]
        if found == nil then
            found = value[tonumber(key)]
        end
        value = found
        if value == nil then
            return default
        end
    end
    return Copy(value)
end

function SetPreference(path, value)
    local parent, last = Engine.Preferences, nil
    for key in string.gfind(path, "[^%.]+") do
        if last then
            if type(parent[last]) ~= "table" then
                parent[last] = {}
            end
            parent = parent[last]
        end
        last = tonumber(key) or key
    end
    parent[last] = Copy(value)
end

function GetOptions(key)
    return GetPreference("profile.profiles." .. GetPreference("profile.current", 1) .. ".options." .. key)
end

--#endregion
--#region Threads and time

local SecondsPerFrame = 0.1
local frame = 0
local threads = {}
local controlsWithFrames = {}

function ForkThread(callback, ...)
    local values = arg
    local thread = coroutine.create(function() callback(unpack(values)) end)
    threads[thread] = frame
    return thread
end

function KillThread(thread)
    if thread then
        threads[thread] = nil
    end
end

function CurrentThread()
    return Engine.Thread
end

function SuspendCurrentThread()
    coroutine.yield(1e9)
end

function ResumeThread(thread)
    if threads[thread] then
        threads[thread] = frame
    end
end

-- WaitTicks, WaitFrames, and WaitSeconds are functions of Lua: the thread yields for a number of frames or ticks

--- Lets time pass: threads and `OnFrame` of controls run. A frame, and a tick of the simulation, is 0.1 seconds
---@param count number
function Engine.RunFrames(count)
    for _ = 1, count do
        frame = frame + 1
        Engine.Time = Engine.Time + SecondsPerFrame
        local ready = {}
        for thread, wake in threads do
            if wake <= frame then
                table.insert(ready, thread)
            end
        end
        for _, thread in ready do
            if threads[thread] then
                Engine.Thread = thread
                local ok, result = coroutine.resume(thread)
                Engine.Thread = nil
                if not ok then
                    threads[thread] = nil
                    error(result, 0)
                end
                if coroutine.status(thread) == "dead" then
                    threads[thread] = nil
                elseif threads[thread] then
                    threads[thread] = frame + (tonumber(result) or 1)
                end
            end
        end
        for control in Copy(controlsWithFrames) do
            if controlsWithFrames[control] then
                control:OnFrame(SecondsPerFrame)
            end
        end
    end
end

local function GetTime()
    return Engine.Time
end

local function GetTick()
    return math.floor(Engine.Time / SecondsPerFrame + 0.5)
end

CurrentTime, GetSystemTimeSeconds, GetSystemTimeSecondsOnlyForProfileUse = GetTime, GetTime, GetTime
GameTime, GetGameTimeSeconds = GetTime, GetTime

--#endregion
--#region Mathematics and text

do
    local indices = { x = 1, y = 2, z = 3, w = 4 }
    local meta = {
        __index = function(vector, key) return rawget(vector, indices[key]) end,
        __newindex = function(vector, key, value) rawset(vector, indices[key] or key, value) end,
    }
    function Vector(x, y, z) return setmetatable({ x, y, z }, meta) end
    function Vector2(x, y) return setmetatable({ x, y }, meta) end
    function UnsafeQuaternion(x, y, z, w) return setmetatable({ x, y, z, w }, meta) end
    VECTOR3, VECTOR2, Quaternion = Vector, Vector2, UnsafeQuaternion

    function VDist2(x1, y1, x2, y2)
        return math.sqrt((x1 - x2) * (x1 - x2) + (y1 - y2) * (y1 - y2))
    end

    function VDist3(a, b)
        return math.sqrt((a[1] - b[1]) * (a[1] - b[1]) + (a[2] - b[2]) * (a[2] - b[2]) + (a[3] - b[3]) * (a[3] - b[3]))
    end

    -- the same numbers in every run
    local seed = 42
    function Random(low, high)
        seed = math.mod(seed * 16807, 2147483647)
        local value = seed / 2147483647
        if not low then
            return value
        end
        if not high then
            low, high = 1, low
        end
        return low + math.floor(value * (high - low + 1))
    end

    function MATH_IRound(value) return math.floor(value + 0.5) end

    function MATH_Lerp(s, a, b, c, d)
        if c then
            return c + (d - c) * (s - a) / (b - a)
        end
        return a + (b - a) * s
    end

    function STR_itox(number) return string.format("%x", number) end

    function STR_xtoi(text) return tonumber(text, 16) end

    function STR_Utf8Len(text)
        local _, count = string.gsub(text, "[^\128-\191]", "")
        return count
    end

    function STR_GetTokens(text, separators)
        local tokens = {}
        for token in string.gfind(text, "[^" .. separators .. "]+") do
            table.insert(tokens, token)
        end
        return tokens
    end

    function Sound(parameters) return parameters end
end

-- The functions of the game's Lua that the plain interpreter doesn't have. They accept nil
function table.empty(t)
    return type(t) ~= "table" or next(t) == nil
end

function table.getsize(t)
    local size = 0
    for _ in t or {} do
        size = size + 1
    end
    return size
end

function table.clear(t)
    for key in t or {} do
        t[key] = nil
    end
end

function table.clone(t)
    if type(t) ~= "table" then
        return nil
    end
    local clone = {}
    for key, value in t do
        clone[key] = value
    end
    return clone
end

--- In the game every basic type has a metatable, which lua/system/config.lua changes. A thread has no methods here, so
--- that `thread:Destroy()` is an error
do
    local original, metatables = getmetatable, {}
    function getmetatable(value)
        local kind = type(value)
        if kind == "table" or kind == "userdata" or kind == "string" then
            return original(value)
        end
        metatables[kind] = metatables[kind] or {}
        return metatables[kind]
    end
end

--#endregion
--#region Controls

-- the side of a control that belongs to the engine, by control
local states = {}
local destroyed = setmetatable({}, { __mode = "k" })
local TextureSize = 32
local Control = {}

local function State(control)
    local state = states[control]
    if not state then
        error("Game object has been destroyed", 3)
    end
    return state
end

--- What the engine knows of a control: children, hidden, text, color, texture, alpha, ...
Engine.State = State

function IsDestroyed(object)
    return object == nil or destroyed[object] == true
end

local function RemoveFromParent(control)
    local parent = State(control).parent
    if parent and states[parent] then
        local children = states[parent].children
        for k = 1, table.getn(children) do
            if children[k] == control then
                table.remove(children, k)
                break
            end
        end
    end
end

function Control:GetParent() return State(self).parent end

function Control:SetParent(parent)
    RemoveFromParent(self)
    State(self).parent = parent
    if parent then
        table.insert(State(parent).children, self)
    end
end

function Control:ClearChildren()
    local children = State(self).children
    State(self).children = {}
    for _, child in children do
        if states[child] then
            child:Destroy()
        end
    end
end

function Control:Destroy()
    if not states[self] then
        return
    end
    RemoveFromParent(self)
    if self.OnDestroy then
        self:OnDestroy()
    end
    Control.ClearChildren(self)
    states[self] = nil
    destroyed[self] = true
    controlsWithFrames[self] = nil
    if Engine.Focus == self then
        Engine.Focus = nil
    end
end

local function Recursive(control, method, value)
    for _, child in State(control).children do
        child[method](child, value, true)
    end
end

function Control:DisableHitTest(recursive)
    State(self).hitTest = false
    if recursive then Recursive(self, "DisableHitTest", true) end
end

function Control:EnableHitTest(recursive)
    State(self).hitTest = true
    if recursive then Recursive(self, "EnableHitTest", true) end
end

function Control:IsHitTestDisabled() return not State(self).hitTest end

function Control:SetHidden(hidden)
    if self.OnHide and self:OnHide(hidden) then
        return
    end
    State(self).hidden = hidden
    Recursive(self, "SetHidden", hidden)
end

function Control:Show() self:SetHidden(false) end
function Control:Hide() self:SetHidden(true) end
function Control:IsHidden() return State(self).hidden end
function Control:GetAlpha() return State(self).alpha end

function Control:SetAlpha(alpha, recursive)
    State(self).alpha = alpha
    if recursive then Recursive(self, "SetAlpha", alpha) end
end

function Control:SetName(name) State(self).name = name end
function Control:GetName() return State(self).name end
function Control:SetNeedsFrameUpdate(needed) controlsWithFrames[self] = needed and true or nil end
function Control:NeedsFrameUpdate() return controlsWithFrames[self] or false end
function Control:SetRenderPass(pass) State(self).renderPass = pass end
function Control:GetRenderPass() return State(self).renderPass or 0 end

function Control:GetRootFrame()
    local control = self
    while State(control).parent do
        control = State(control).parent
    end
    return control
end

function Control:ApplyFunction(callback)
    callback(self)
    for _, child in State(self).children do
        child:ApplyFunction(callback)
    end
end

function Control:HitTest(x, y)
    return x >= self.Left() and x < self.Right() and y >= self.Top() and y < self.Bottom()
end

function Control:AcquireKeyboardFocus() Engine.Focus = self end
function Control:AbandonKeyboardFocus() if Engine.Focus == self then Engine.Focus = nil end end
function Control:GetCurrentFocusControl() return Engine.Focus end

function Control:GetTopmostDepth()
    local depth = self.Depth()
    for _, child in State(self).children do
        depth = math.max(depth, child:GetTopmostDepth())
    end
    return depth
end

-- bitmaps
function Control:SetNewTexture(texture)
    local state = State(self)
    state.texture, state.color = texture, nil
    if self.BitmapWidth then
        self.BitmapWidth:Set(TextureSize)
        self.BitmapHeight:Set(TextureSize)
    end
end

function Control:InternalSetSolidColor(color)
    local state = State(self)
    state.color, state.texture = color, nil
end

-- text
local function Advance(control, text)
    return math.floor(string.len(text or "") * (State(control).fontSize or 12) * 0.5)
end

function Control:SetNewFont(family, size)
    State(self).fontSize = size
    if self.FontAscent then
        self.FontAscent:Set(math.floor(size * 0.8))
        self.FontDescent:Set(math.floor(size * 0.2))
        self.FontExternalLeading:Set(0)
    end
end

function Control:SetText(text)
    local old = State(self).text or ""
    State(self).text = text
    if self.OnTextChanged and old ~= text then
        self:OnTextChanged(text, old)
    end
    if self.TextAdvance then
        self.TextAdvance:Set(Advance(self, text))
    end
end

function Control:GetText() return State(self).text or "" end
function Control:ClearText() State(self).text = "" end
function Control:SetNewColor(color) State(self).color = color end
function Control:GetStringAdvance(text) return Advance(self, text) end
function Control:SetMaxChars(count) State(self).maxChars = count end
function Control:GetMaxChars() return State(self).maxChars or 1e9 end
function Control:GetCaretPosition() return State(self).caret or 0 end
function Control:SetCaretPosition(position) State(self).caret = position end

-- item lists
function Control:AddItem(item) table.insert(State(self).items, item) end

function Control:DeleteAllItems()
    State(self).items = {}
    State(self).selection = -1
end

function Control:GetItemCount() return table.getn(State(self).items) end
function Control:GetItem(index) return State(self).items[index + 1] end
function Control:ModifyItem(index, item) State(self).items[index + 1] = item end
function Control:Empty() return table.getn(State(self).items) == 0 end
function Control:SetSelection(index) State(self).selection = index end
function Control:GetSelection() return State(self).selection end
function Control:GetRowHeight() return math.floor((State(self).fontSize or 12) * 1.25) end

-- scrollbars
function Control:SetScrollable(control) State(self).scrollable = control end
function Control:DoScrollLines(count) State(self).scrollable:ScrollLines(State(self).axis, count) end
function Control:DoScrollPages(count) State(self).scrollable:ScrollPages(State(self).axis, count) end

--- Defines the function that a control calls in its constructor to create its side of the engine
local function DefineControl(name, properties)
    _G["InternalCreate" .. name] = function(control, parent, axis)
        local LazyVar = import("/lua/lazyvar.lua")
        states[control] = {
            parent = parent, children = {}, hitTest = true, hidden = false, alpha = 1, items = {}, selection = -1,
            axis = axis,
        }
        if parent then
            table.insert(State(parent).children, control)
            states[control].hidden = State(parent).hidden
        end
        for _, property in { "Left", "Top", "Right", "Bottom", "Width", "Height", "Depth" } do
            rawset(control, property, LazyVar.Create())
        end
        for _, property in properties do
            rawset(control, property, LazyVar.Create())
        end
        control:OnInit()
    end
end

for _, name in { "Edit", "Frame", "Group", "Histogram", "ItemList", "MapPreview", "Mesh", "Scrollbar", "WorldView" } do
    DefineControl(name, {})
end
DefineControl("Bitmap", { "BitmapWidth", "BitmapHeight" })
DefineControl("Border", { "BorderWidth", "BorderHeight" })
DefineControl("Movie", { "MovieWidth", "MovieHeight" })
DefineControl("Text", { "FontAscent", "FontDescent", "FontExternalLeading", "TextAdvance" })

function InternalCreateDragger(dragger)
    states[dragger] = { children = {} }
end

function PostDragger(frame, key, dragger)
    Engine.Dragger = dragger
end

--- The control at the place on the screen that gets the events, nil when there is none
---@param x number
---@param y number
---@return Control?
function Engine.ControlAt(x, y)
    local top, topDepth
    local function Visit(control)
        local state = states[control]
        if state.hitTest and not state.hidden and control:HitTest(x, y) then
            local depth = control.Depth()
            if not top or depth >= topDepth then
                top, topDepth = control, depth
            end
        end
        for _, child in state.children do
            Visit(child)
        end
    end
    Visit(GetFrame(0))
    return top
end

--- Sends an event to a control, and to its parents until one of them handles it
---@param control Control
---@param event KeyEvent
function Engine.SendEvent(control, event)
    event.Modifiers = event.Modifiers or {}
    event.Control = control
    while control and states[control] do
        local parent = states[control].parent
        if control.HandleEvent and control:HandleEvent(event) then
            return
        end
        control = parent
    end
end

--- Clicks in the middle of a control. It is an error when another control is in front of it
---@param control Control
function Engine.Click(control)
    local x, y = control.Left() + control.Width() / 2, control.Top() + control.Height() / 2
    if Engine.ControlAt(x, y) ~= control then
        error("another control is in front of the one to click on, or it is hidden", 2)
    end
    for _, kind in { "MouseEnter", "ButtonPress", "ButtonRelease" } do
        if states[control] then
            Engine.SendEvent(control, { Type = kind, MouseX = x, MouseY = y, Modifiers = { Left = true } })
        end
        local dragger = Engine.Dragger
        if dragger then
            Engine.Dragger = nil
            dragger:OnRelease(x, y)
        end
    end
end

--- Returns all texts that are visible in a control
---@param control Control
---@param texts? string[] # defaults to a new table, the texts are added to it
---@return string[]
function Engine.VisibleTexts(control, texts)
    texts = texts or {}
    local state = State(control)
    if not state.hidden then
        if state.text and state.text ~= "" then
            table.insert(texts, state.text)
        end
        for _, child in state.children do
            Engine.VisibleTexts(child, texts)
        end
    end
    return texts
end

--#endregion
--#region Start

--- Replaces functions of the engine by ones that note their arguments in `Engine.Calls` and return nothing
---@param ... string
function Engine.Record(...)
    for _, name in ipairs(arg) do
        local calls = {}
        Engine.Calls[name] = calls
        rawset(_G, name, function(...)
            table.insert(calls, arg)
        end)
    end
end

--- The value of a local variable of a module, which a function of the module uses
---@param callback function
---@param name string
---@return any
function Engine.GetUpvalue(callback, name)
    local k = 1
    while true do
        local found, value = debug.getupvalue(callback, k)
        if not found or found == name then
            return value
        end
        k = k + 1
    end
end

local function DoNothing()
end

--- The tables with the methods of the classes of the engine, that Lua classes derive from
local function CreateClasses()
    moho = {}
    for name in EngineClasses do
        local methods, base = {}, name
        while EngineClasses[base] do
            for _, method in ipairs(EngineClasses[base]) do
                methods[method] = methods[method] or Control[method] or DoNothing
            end
            base = EngineClasses[base].base
        end
        if methods.GetParent then
            methods.GetTopmostDepth = Control.GetTopmostDepth
        end
        moho[name] = methods
    end
end

--- Sets up the environment of the user interface or of the simulation like the engine does
---@param context "user" | "sim"
---@return TestEngine
function StartEngine(context)
    __active_mods = {}
    __blueprints = {}
    ScenarioInfo = { Options = {}, size = { 512, 512 } }

    -- categories are values that can be added, multiplied, and subtracted
    local meta = {}
    local function Operator(sign)
        return function(a, b) return setmetatable({ sign = sign, a, b }, meta) end
    end
    meta.__add, meta.__sub, meta.__mul = Operator("+"), Operator("-"), Operator("*")
    categories = setmetatable({}, {
        __index = function(t, name)
            local category = setmetatable({ name = name }, meta)
            rawset(t, name, category)
            return category
        end
    })

    if context == "user" then
        Prefetcher = { Update = DoNothing }
        GameTick = GetTick
        local cursor = setmetatable({}, { __index = function() return DoNothing end })
        function GetCursor() return cursor end
        function GetNumRootFrames() return 1 end
        function GetFocusArmy() return 1 end
        function GetArmiesTable()
            return {
                focusArmy = 1, numArmies = 1,
                armiesTable = { { nickname = "Tester", color = "ffff0000", faction = 0, human = true } },
            }
        end
        function GetSessionClients()
            return { { name = "Tester", ["local"] = true, connected = true, authorizedCommandSources = { 1 } } }
        end
        function SessionGetScenarioInfo() return ScenarioInfo end
        function SessionIsActive() return true end
        function SessionIsReplay() return false end
        function HasCommandLineArg() return false end
        function GetCommandLineArg() return false end
        function GetTextureDimensions() return TextureSize, TextureSize end
        function GetVolume() return 0 end
        function EnumColorNames() return { "white", "black", "red" } end
        function GetCurrentUIState() return "game" end
        function GetMouseWorldPos() return Vector(0, 0, 0) end
        function IsKeyDown() return false end
    else
        ArmyBrains = {}
        __language = "us"
        GetGameTick = GetTick
    end

    for _, names in { EngineFunctions.Core, context == "user" and EngineFunctions.User or EngineFunctions.Sim } do
        for _, name in ipairs(names) do
            if rawget(_G, name) == nil then
                rawset(_G, name, DoNothing)
            end
        end
    end
    CreateClasses()
    doscript(context == "user" and "/lua/userInit.lua" or "/lua/simInit.lua")

    -- lua/system/config.lua made this an error. Here the message names the line that reads the global, not `__get`
    getmetatable(_G).__index = function(_, key)
        local level = debug.getinfo(2, "f").func == __get and 3 or 2
        error("access to nonexistent global variable " .. tostring(key), level)
    end

    if context == "user" then
        local root
        function GetFrame()
            if not root then
                local class = ClassUI(moho.frame_methods, import("/lua/maui/control.lua").Control) {
                    ResetLayout = DoNothing,
                }
                root = class()
                InternalCreateFrame(root, nil)
                for property, value in { Left = 0, Top = 0, Width = 1920, Height = 1080, Right = 1920, Bottom = 1080, Depth = 0 } do
                    root[property]:Set(value)
                end
            end
            return root
        end
        import("/lua/ui/uiutil.lua").SetCurrentSkin("uef", {})
    end
    return Engine
end

--#endregion

local ok, message = xpcall(
    function()
        dofile(testFile)
    end,
    function(message)
        return debug.traceback(tostring(message))
    end
)
-- luft counts from zero at every `describe`, and adds up what was before
local errors, passes = luft.errors + luft.total_module_errors, luft.passes + luft.total_module_passes
if not ok or errors > 0 then
    local shown = {}
    for _, warning in Engine.Warnings do
        local line = string.gsub(warning, "\n.*", "")
        if not shown[line] then
            shown[line] = true
            print("WARNING: " .. line)
        end
    end
end
if not ok then
    print("The file stopped with an error: " .. message)
elseif errors == 0 and passes > 0 then
    print(passes .. " tests passed")
    os.exit(0)
else
    print(errors .. " tests failed, " .. passes .. " passed")
end
os.exit(1)
