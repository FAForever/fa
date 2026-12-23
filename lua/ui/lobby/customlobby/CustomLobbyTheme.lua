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

-- How the lobby looks: like the FAF client that started it, in one of the client's themes, or like the game's own lobby
-- ("vanilla"). The player chooses in the lobby's settings. Until then it is the client's look when the client that
-- started the game has a link to the lobby, and the game's own otherwise.
--
-- A theme of the client is a skin of generated textures plus the colours of `CustomLobbyThemes`; `CustomLobbyStyle`
-- hands the colours out as LazyVars, so a change shows at once. The client says which one its player uses
-- (`CustomLobbyClientFeatures`). It is kept in the preferences, so the lobby starts in it before the client has said a
-- word. The game's own look is `CustomLobbyVanilla`, in the skin of the faction we picked. Between the two the sizes of
-- text and the boxes differ, so the interface is built anew after `SetLook`.
--
-- The skins only exist while the lobby is open: the game picks among all registered skins, and these are not made for it.

local Prefs = import("/lua/user/prefs.lua")
local UIUtil = import("/lua/ui/uiutil.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")
local Skins = import("/lua/skins/skins.lua").skins
local Factions = import("/lua/factions.lua").Factions
local Themes = import("/lua/ui/lobby/customlobby/customlobbythemes.lua")
local Vanilla = import("/lua/ui/lobby/customlobby/customlobbyvanilla.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local CustomLobbyOwnSeat = import("/lua/ui/lobby/customlobby/customlobbyownseat.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local ThemeKey = 'customlobby_client_theme'
local LookKey = 'customlobby_look'

---@alias UICustomLobbyLook 'client' | 'vanilla'

--- The client's theme in use, or that would be.
---@type string
Current = Themes.Default

--- The skin from before the lobby opened, while it is open.
---@type string | false
local PreviousSkin = false

--- The skin that has what the game's own look needs besides the game's art.
local VanillaSkin = 'client-vanilla'

--- Dresses the lobby in the faction's skin while it has the game's own look.
---@type LazyVar | false
local FactionObserver = false

---@param name string      # of a theme, or of a faction in the game's own look
---@return string
local function SkinName(name)
    return 'client-' .. string.lower(name)
end

---@param key string       # of a faction
---@return string
local function FactionSkinName(key)
    return VanillaSkin .. '-' .. key
end

--- Which look the lobby has.
---@return UICustomLobbyLook
function GetLook()
    local chosen = Prefs.GetFromCurrentProfile(LookKey)
    if chosen == 'client' or chosen == 'vanilla' then
        return chosen
    end
    return HasCommandLineArg('/lobbylink') and 'client' or 'vanilla'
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

--- Adds a faction's skin once more, with our few signs behind its art, and with the font of its buttons for everything.
---@param key string
local function RegisterFaction(key)
    local skin = Skins[key]
    Skins[FactionSkinName(key)] = table.assimilate({ default = VanillaSkin, bodyFont = skin.buttonFont }, skin)
end

---@param key string       # of the faction, or 'random'
local function WearFaction(key)
    if not Skins[FactionSkinName(key)] then
        key = Skins[FactionSkinName(PreviousSkin)] and PreviousSkin or 'uef'
    end
    UIUtil.SetCurrentSkin(FactionSkinName(key))
end

local function Wear()
    if FactionObserver then
        FactionObserver:Destroy()
        FactionObserver = false
    end
    if GetLook() == 'vanilla' then
        Style.SetColors(Vanilla.Colors)
        Style.SetForm(Vanilla.Sizes, Vanilla.Shapes, Vanilla.TextDrop)
        Tooltip.SetStyle(Style.Size.Label)
        local faction = LazyVarCreate()
        faction:Set(CustomLobbyOwnSeat.FactionKey)
        FactionObserver = LazyVarDerive(faction, function(factionLazy) WearFaction(factionLazy()) end)
        return
    end
    local color = Themes.Themes[Current]
    Style.SetColors(color)
    Style.SetForm()
    UIUtil.SetCurrentSkin(SkinName(Current))
    -- the skin's own only counts when the player wants fonts in the colour of the faction
    UIUtil.fontColor:Set(color.TextBody)
    Tooltip.SetStyle(Style.Size.Label, color.Surface, color.TextBody)
end

--- Puts the lobby into its look. The interface calls it before it builds anything.
function Enter()
    local saved = Prefs.GetFromCurrentProfile(ThemeKey)
    if saved and Themes.Themes[saved] then
        Current = saved
    end
    if not PreviousSkin then
        PreviousSkin = UIUtil.GetCurrentSkinName()
    end
    for theme in Themes.Themes do
        Register(theme)
    end
    Skins[VanillaSkin] = table.assimilate({ default = "default", texturesPath = "/textures/ui/" .. VanillaSkin }, Skins.default)
    for _, faction in Factions do
        if Skins[faction.Key] then
            RegisterFaction(faction.Key)
        end
    end
    Wear()
end

--- Gives the game its own skin back.
function Leave()
    if not PreviousSkin then
        return
    end
    if FactionObserver then
        FactionObserver:Destroy()
        FactionObserver = false
    end
    UIUtil.SetCurrentSkin(PreviousSkin)
    Tooltip.SetStyle()
    PreviousSkin = false
    for theme in Themes.Themes do
        Skins[SkinName(theme)] = nil
    end
    for _, faction in Factions do
        Skins[FactionSkinName(faction.Key)] = nil
    end
    Skins[VanillaSkin] = nil
end

--- Changes the client's theme and remembers it. Themes this version doesn't know are ignored.
---@param theme any
---@return boolean known
function Set(theme)
    if type(theme) ~= 'string' or not Themes.Themes[theme] then
        return false
    end
    if theme ~= Current then
        Current = theme
        Prefs.SetToCurrentProfile(ThemeKey, theme)
        if PreviousSkin and GetLook() == 'client' then
            Wear()
        end
    end
    return true
end

--- The player's choice between the client's look and the game's own. It shows when the interface is built anew, which
--- calls `Enter` again: what is built already can't take the other look's art.
---@param look UICustomLobbyLook
function SetLook(look)
    Prefs.SetToCurrentProfile(LookKey, look)
end
