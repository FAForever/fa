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

-- Which of the FAF client's themes the lobby wears. A theme is a skin of generated textures plus the colours of
-- `CustomLobbyThemes`; `CustomLobbyStyle` hands the colours out as LazyVars, so a change shows at once.
--
-- The client says which one its player uses (`CustomLobbyClientFeatures`). It is kept in the preferences, so the
-- lobby starts in it before the client has said a word. The skins only exist while the lobby is open: the game
-- picks among all registered skins, and these are not made for it.

local Prefs = import("/lua/user/prefs.lua")
local UIUtil = import("/lua/ui/uiutil.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")
local Skins = import("/lua/skins/skins.lua").skins
local Themes = import("/lua/ui/lobby/customlobby/customlobbythemes.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local PrefsKey = 'customlobby_client_theme'

--- The theme in use.
---@type string
Current = Themes.Default

--- The skin from before the lobby opened, while it is open.
---@type string | false
local PreviousSkin = false

---@param theme string
---@return string
local function SkinName(theme)
    return 'client-' .. string.lower(theme)
end

--- Adds the skin of a theme to the game's.
---@param theme string
local function Register(theme)
    local color = Themes.Themes[theme]
    local skin = {
        default = "default",
        texturesPath = "/textures/ui/" .. SkinName(theme),
        bodyFont = Themes.Font, buttonFont = Themes.Font, titleFont = Themes.Font, factionFont = Themes.Font,
        dialogButtonFont = Themes.Font,
        fontColor = color.TextBody, fontOverColor = color.White, fontDownColor = color.White,
        bodyColor = color.TextBody, disabledColor = color.TextFaint, highlightColor = color.Selected,
        panelColor = color.Surface, transparentPanelColor = color.Surface,
        dialogCaptionColor = color.TextBright, dialogColumnColor = color.TextSecondary, dialogButtonColor = color.TextBody,
        factionTextColor = color.TextBody, factionBackColor = color.SurfaceRaised,
        tooltipBorderColor = color.TooltipBorder, tooltipTitleColor = color.TooltipTitle,
    }
    Skins[SkinName(theme)] = table.assimilate(skin, Skins.default)
end

local function Wear()
    Style.SetColors(Themes.Themes[Current])
    UIUtil.SetCurrentSkin(SkinName(Current))
    -- the skin's own only counts when the player wants fonts in the colour of the faction
    UIUtil.fontColor:Set(Themes.Themes[Current].TextBody)
    local color = Themes.Themes[Current]
    Tooltip.SetStyle(Style.Size.Label, color.Surface, color.TextBody)
end

--- Puts the lobby into the player's theme. The interface calls it before it builds anything.
function Enter()
    local saved = Prefs.GetFromCurrentProfile(PrefsKey)
    if saved and Themes.Themes[saved] then
        Current = saved
    end
    if not PreviousSkin then
        PreviousSkin = UIUtil.GetCurrentSkinName()
    end
    for theme in Themes.Themes do
        Register(theme)
    end
    Wear()
end

--- Gives the game its own skin back.
function Leave()
    if not PreviousSkin then
        return
    end
    UIUtil.SetCurrentSkin(PreviousSkin)
    Tooltip.SetStyle()
    PreviousSkin = false
    for theme in Themes.Themes do
        Skins[SkinName(theme)] = nil
    end
end

--- Changes the theme and remembers it. Themes this version doesn't know are ignored.
---@param theme any
---@return boolean known
function Set(theme)
    if type(theme) ~= 'string' or not Themes.Themes[theme] then
        return false
    end
    if theme ~= Current then
        Current = theme
        Prefs.SetToCurrentProfile(PrefsKey, theme)
        if PreviousSkin then
            Wear()
        end
    end
    return true
end
