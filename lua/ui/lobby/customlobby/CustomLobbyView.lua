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

-- How much room the lobby takes, which the player chooses in its settings:
--
--   * dynamic: the window and the dialogs grow with the game's window, and once that has more room than the lobby has
--     use for, as on a 4K screen, everything in it becomes larger too;
--   * compact: the arrangement of the smallest resolution, 1024 x 768, wherever it is shown.
--
-- Nothing but the lobby uses the larger scale, so it is only set while the lobby is open (`Enter`, `Leave`). It never
-- goes below the "UI Scale" of the game's options, unless the window is too small for that. A control reads its sizes
-- when it is made, so the interface is built anew when the view or the scale changes.

local LazyVarCreate = import("/lua/lazyvar.lua").Create

local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Prefs = import("/lua/user/prefs.lua")
local CustomLobbyRules = import("/lua/ui/lobby/customlobby/customlobbyrules.lua")
local Settings = import("/lua/ui/lobby/customlobby/customlobbysettings.lua")

local LowRow, HighRow = 28, 34
local RoomyHeight = 860          -- unscaled, of the game's window

--- The scale of the menus around the lobby, while it is open.
---@type number | false
local GameFactor = false

--- The "UI Scale" of the game's options, which the lobby's settings can change.
---@type LazyVar<number> | false
local OptionFactor = false

---@return number
local function StoredOptionFactor()
    return tonumber((Prefs.GetFromCurrentProfile('options') or {}).ui_scale) or 1
end

---@return LazyVar<number>
local function GetOptionFactorVar()
    if not OptionFactor then
        OptionFactor = LazyVarCreate(StoredOptionFactor())
    end
    return OptionFactor
end

---@return number
function GetOptionFactor()
    return GetOptionFactorVar()()
end

--- Changes the "UI Scale" of the game's options. The lobby follows at once, the match when it starts, and the menus
--- when the game starts the next time.
---@param factor number
function SetOptionFactor(factor)
    local options = table.copy(Prefs.GetFromCurrentProfile('options') or {})
    options.ui_scale = factor
    Prefs.SetToCurrentProfile('options', options)
    GetOptionFactorVar():Set(factor)
end

---@return boolean
function IsCompact()
    return Settings.Get('View')() == 'compact'
end

--- One of two values, by the view.
---@generic T
---@param compact T
---@param dynamic T
---@return T
function Pick(compact, dynamic)
    if IsCompact() then
        return compact
    end
    return dynamic
end

--- The unscaled height of a row in a dialog's list: lower where only few would fit.
---@return number
function GetRowHeight()
    local low = IsCompact() or LayoutHelpers.InvScaleNumber(GetFrame(0).Height()) < RoomyHeight
    return low and LowRow or HighRow
end

--- The scale for the view and the size of the game's window (`CustomLobbyRules.ViewFactor`). Reads LazyVars.
---@return number
function GetFactor()
    local frame = GetFrame(0)
    return CustomLobbyRules.ViewFactor(frame.Width(), frame.Height(), GetOptionFactor(), IsCompact())
end

--- The factor as a LazyVar, for the interface to follow.
---@type LazyVar<number> | false
local FactorVar = false

---@return LazyVar<number>
function GetFactorVar()
    if not FactorVar then
        FactorVar = LazyVarCreate()
        FactorVar:Set(GetFactor)
    end
    return FactorVar
end

--- Sets the scale. To be called before the lobby is built.
function Enter()
    GameFactor = GameFactor or LayoutHelpers.GetPixelScaleFactor()
    GetOptionFactorVar():Set(StoredOptionFactor())      -- the options dialog may have changed it since the last lobby
    LayoutHelpers.SetPixelScaleFactor(GetFactor())
end

--- Gives the game its own scale back.
function Leave()
    if GameFactor then
        LayoutHelpers.SetPixelScaleFactor(GameFactor)
        GameFactor = false
    end
end

--- The unscaled room for a dialog: the game's window less a margin, up to a size that depends on the view.
---@param width number          # at most, in the dynamic view
---@param height number
---@return number width
---@return number height
function DialogRoom(width, height)
    local frame = GetFrame(0)
    local maxWidth, maxHeight = Pick(CompactWidth, width), Pick(CompactHeight, height)
    return math.floor(math.min(maxWidth, LayoutHelpers.InvScaleNumber(frame.Width()) - DialogMargin)),
        math.floor(math.min(maxHeight, LayoutHelpers.InvScaleNumber(frame.Height()) - DialogMargin))
end

--- What a dialog leaves of the window, and what it takes in the compact view.
DialogMargin = 40
CompactWidth, CompactHeight = 984, 728

-------------------------------------------------------------------------------
--#region Debugging

function __moduleinfo.OnDirty()
    Leave()
    ForkThread(
        function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end
    )
end

--#endregion
