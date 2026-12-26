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

-- The naming rules of the lobby entry screens (USER_STORIES.md § A): a nickname is 2-32 characters
-- without spaces, a game name 1-32 characters that aren't all spaces. Pure functions, no UI: the
-- entry dialogs (`gameselect.lua`, `gamecreate.lua`) show the returned reason.

--- The longest nickname or game name, in characters (the engine's edit fields hold 32 too).
MaxNameLength = 32

--- The shortest nickname, in characters.
MinNicknameLength = 2

--- `text` without leading and trailing whitespace ("" for nil).
---@param text string | nil
---@return string
function Trim(text)
    return (string.gsub(text or "", "^%s*(.-)%s*$", "%1"))
end

--- The length of `text` in characters, not bytes (a nickname may hold accents or Cyrillic).
---@param text string
---@return number
local function CharCount(text)
    if STR_Utf8Len then
        return STR_Utf8Len(text)
    end
    return string.len(text)
end

--- Why `name` can't be used as a nickname, or nil when it can. Surrounding spaces don't count; a
--- space inside does, since other players type the name in /whisper.
---@param name string | nil
---@return string | nil
function NicknameProblem(name)
    local trimmed = Trim(name)
    if trimmed == "" then
        return "Please fill in your nickname."
    end
    if string.find(trimmed, "%s") then
        return "A nickname can't contain spaces."
    end
    local count = CharCount(trimmed)
    if count < MinNicknameLength then
        return "A nickname needs at least " .. MinNicknameLength .. " characters."
    end
    if count > MaxNameLength then
        return "A nickname can have at most " .. MaxNameLength .. " characters."
    end
    return nil
end

--- Why `name` can't be used as a game name, or nil when it can.
---@param name string | nil
---@return string | nil
function GameNameProblem(name)
    local trimmed = Trim(name)
    if trimmed == "" then
        return "Please choose a game name that isn't only spaces."
    end
    if CharCount(trimmed) > MaxNameLength then
        return "A game name can have at most " .. MaxNameLength .. " characters."
    end
    return nil
end
