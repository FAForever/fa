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

-- The AI personalities a host can seat: reference data, like the map and mod catalogs. Reads the
-- list from /lua/ui/lobby/aitypes.lua, which gathers the built-in AIs, the cheating variants and the
-- AIs that installed mods declare (`/lua/AI/CustomAIs_v2`). Holds no models and no network, and keeps
-- no cache: the list is small and only read when a menu opens or an AI rating is recomputed, and a
-- cache would outlive the lobby session (see CustomLobbySession).
--
-- A seated AI stores only its personality `Key` (`UICustomLobbyPlayer.AIPersonality`); everything
-- else (display name, rating properties) is looked up here by that key, so the synced player stays
-- small and an AI mod's rating table never travels over the wire.

--- One seatable AI personality.
---@class UICustomLobbyAIType
---@field Key string                       # the personality key the engine launches the AI with
---@field Name string                      # display name, localised (e.g. "AI: Adaptive")
---@field Properties AILobbyProperties     # the aitypes.lua entry (rating fields included)

--- Every seatable AI personality, in the order aitypes.lua lists them (built-in first, then mods).
--- Entries without a key are skipped; a duplicate key keeps its first entry.
---@return UICustomLobbyAIType[]
function GetAITypes()
    local ok, entries = pcall(function()
        return import("/lua/ui/lobby/aitypes.lua").GetAItypes()
    end)
    if not ok then
        WARN("CustomLobby: failed to read the AI types — " .. tostring(entries))
        return {}
    end

    local types, seen = {}, {}
    for _, entry in entries or {} do
        local key = entry.key
        if type(key) == 'string' and key ~= '' and not seen[key] then
            seen[key] = true
            table.insert(types, {
                Key = key,
                Name = LOC(entry.name or key),
                Properties = entry,
            })
        end
    end
    return types
end

--- The AI personality with `key`, or nil when no installed AI declares it (e.g. an AI mod that was
--- removed since the lobby seated it).
---@param key string | nil
---@return UICustomLobbyAIType | nil
function FindAIType(key)
    if not key then
        return nil
    end
    for _, aiType in GetAITypes() do
        if aiType.Key == key then
            return aiType
        end
    end
    return nil
end

-------------------------------------------------------------------------------
--#region Debugging

function __moduleinfo.OnDirty()
    ForkThread(
        function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end
    )
end

--#endregion
