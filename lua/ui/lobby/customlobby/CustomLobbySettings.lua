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

-- The player's own lobby look (USER_STORIES.md Story 152): local, never synced, saved in the game
-- prefs. Each setting is a LazyVar, so a view that reads it re-renders the moment the settings
-- dialog changes it, and `Set` writes the pref at once — "immediate + persisted".
--
-- Keys the legacy lobby already used keep their pref name (player colour in chat, windowed lobby), so a
-- player's old choice carries over; those that mean something new here (the chat's font size in another
-- font, stretch over the new cover-fit background, snowflakes off by default) have their own key.
-- The background *image* is CustomLobbyBackgrounds' (picked in the same dialog), not this module's.

local Prefs = import("/lua/user/prefs.lua")
local Create = import("/lua/lazyvar.lua").Create

--- Each setting: its pref key, its default, and how to clean a stored value.
---@type table<string, { Key: string, Default: any, Clean: fun(value: any): any }>
local Definitions = {
    ChatFontSize = {
        -- not the old lobby's `LobbyChatFontSize`: that was for another font, and this one looks bold from 13 on
        Key = 'customlobby_chat_font_size',
        Default = 12,
        Clean = function(value)
            local size = math.floor(tonumber(value) or 12)
            return math.max(MinChatFontSize, math.min(MaxChatFontSize, size))
        end,
    },
    ChatPlayerColor = {
        Key = 'ChatPlayerColor',
        Default = true,
        Clean = function(value) return value ~= false and value ~= 'false' end,
    },
    BackgroundStretch = {
        Key = 'customlobby_background_stretch',
        Default = false,
        Clean = function(value) return value == true or value == 'true' end,
    },
    Transparency = {
        Key = 'customlobby_transparency',
        Default = 0,
        Clean = function(value)
            local percent = math.floor(tonumber(value) or 0)
            return math.max(0, math.min(100, percent))
        end,
    },
    Snowflakes = {
        Key = 'customlobby_snowflakes',
        Default = 0,
        Clean = function(value)
            local count = math.floor(tonumber(value) or 0)
            return math.max(0, math.min(MaxSnowflakes, count))
        end,
    },
    View = {
        Key = 'customlobby_view',
        Default = 'dynamic',
        Clean = function(value) return value == 'compact' and 'compact' or 'dynamic' end,
    },
    WindowedLobby = {
        Key = 'WindowedLobby',
        Default = false,
        Clean = function(value) return value == true or value == 'true' end,
    },
}

--- The chat font size range (the legacy dialog's slider range).
MinChatFontSize = 9
MaxChatFontSize = 20

--- The most snowflakes the slider offers (the legacy slider's top).
MaxSnowflakes = 1000

--- The LazyVars, created on first access from the stored prefs.
---@type table<string, LazyVar>
local Vars = {}

--- The LazyVar of a setting (`ChatFontSize`, `ChatPlayerColor`, `BackgroundStretch`, `Transparency`,
--- `Snowflakes`, `WindowedLobby`, `View`). Read it inside a LazyVar function or a Derive to follow changes.
---@param name string
---@return LazyVar
function Get(name)
    local var = Vars[name]
    if not var then
        local definition = Definitions[name]
        local stored = Prefs.GetFromCurrentProfile(definition.Key)
        if stored == nil then
            stored = definition.Default
        end
        var = Create(definition.Clean(stored))
        Vars[name] = var
    end
    return var
end

--- Changes a setting: cleans the value, updates the LazyVar (views follow) and stores the pref. A
--- slider calls this on every step, so it doesn't write the file each time: the dialog saves the
--- prefs when it closes (and the game saves them on exit).
---@param name string
---@param value any
function Set(name, value)
    local definition = Definitions[name]
    local clean = definition.Clean(value)
    Get(name):Set(clean)
    Prefs.SetToCurrentProfile(definition.Key, clean)
end

-------------------------------------------------------------------------------
--#region Windowed lobby (mirrors the legacy lobby's SetWindowedLobby)

--- The display mode the player configured for the game, which the lobby returns to at launch.
local ConfiguredMode = (HasCommandLineArg("/windowed") and "windowed")
    or (Prefs.GetFromCurrentProfile('options') or {}).primary_adapter

--- Whether the lobby currently runs windowed because of this setting.
local LobbyWindowed = false

--- Whether the game already runs windowed, so the setting has nothing to do (the dialog greys it).
---@return boolean
function AlreadyWindowed()
    -- without a configured mode there is nothing to return to, so the lobby leaves the window alone
    return ConfiguredMode == "windowed" or ConfiguredMode == nil
end

--- Puts the lobby window in or out of windowed mode. A no-op when the game is windowed anyway or
--- nothing changes. `false` restores the player's configured mode (called at launch and on leave).
---@param windowed boolean
function ApplyWindowed(windowed)
    if AlreadyWindowed() or windowed == LobbyWindowed then
        return
    end
    if windowed then
        ConExecute('SC_PrimaryAdapter windowed')
    else
        ConExecute('SC_PrimaryAdapter ' .. tostring(ConfiguredMode))
    end
    LobbyWindowed = windowed
end

--#endregion
