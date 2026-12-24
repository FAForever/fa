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

-- The look of the game's own lobby, for players who don't want the client's theme (`CustomLobbyTheme`): its colours,
-- its sizes of text, and its frames and buttons for the boxes. The art is the game's, in the skin of the faction.

--- The same roles as the client's themes (`CustomLobbyThemes`).
---@type table<string, Color>
Colors = {
    -- surfaces
    SurfaceSunken = 'ff0a0b0d', BackdropDeep = 'ff000000', Surface = 'ff17191c', SurfaceRaised = 'ff2a2d30',
    Panel = '90000000', Row = '66000000', RowHover = 'ff26292c', RowOwn = 'ff303437', Popup = 'ff000000',
    Selected = 'ff353c40', Button = 'ff2a2d30', ButtonHover = 'ff44494c', Badge = 'ff3a3e41', Scrim = 'd0000000',
    Transparent = '00000000', Bar = 'ff000000',
    -- borders
    BorderSubtle = 'ff333333', Border = 'ff43494c', BorderStrong = 'ff8a9696',
    -- text
    White = 'ffffffff', Black = 'ff000000', TextBright = 'ffe4eded', TextBody = 'ffbadbdb', TextSecondary = 'ffb9bfb9',
    TextMuted = 'ff8b9393', TextFaint = 'ff626a6a', TextInverse = 'ffe4eded',      -- its launch button is dark too
    -- accents
    Accent = 'ff7fb3ff', AccentStrong = 'ff4060cc', AccentSoft = 'ffaecbff', Gold = 'ffd9c97a', Warning = 'ffd0a24c',
    Positive = 'ff7ad97a', Negative = 'ffcc4040', NegativeSoft = 'ffff6b6b', NegativeFill = 'ff7a2d2d',
    Rejected = 'ff8a5a52', WhisperBorder = 'ff6a5680', Whisper = 'ffc9a6e0',
    -- player names
    NameHost = 'ffffc726', NameOwn = 'ff8f8fff', NamePlayer = 'ff64d264', NameAI = 'ffdbdbb9', NameFriend = 'ff7ad97a',
    NameFoe = 'ffff6b6b', SeatClosed = 'ffdc143c', SeatSpawnMex = 'ff3fa548',
    -- behind the game's white icons
    IconGround = '00000000',
    -- a list's rows that are switched on, and an option that is not at its default
    RowOn = 'ff17251a', RowOnHover = 'ff1f3323', RowOnEdge = 'ff7ad97a', RowChanged = 'ff262116', RowChangedEdge = 'ffd0a24c',
    Patch = 'ff7fb3ff',
    -- overlays and the numbers on a map
    OverlayHover = '22ffffff', OverlayPress = '33ffffff', Marker = 'cc1c2228', MarkerMuted = '661c2228',
    TooltipTitle = 'ff2a2d30', TooltipBorder = 'ff43494c',
}

--- The game's font looks bold when it is larger than 12.
Sizes = { Tiny = 11, Small = 12, Body = 12, Label = 12, Subtitle = 12, Title = 18, Hero = 18 }

--- Its letters stand high in their line.
TextDrop = 1

--- The metal button. Its art has a margin.
---@param state string
---@return UICustomLobbyBoxShape
local function Plate(state)
    return { File = '/BUTTON/medium/_btn_' .. state .. '.dds', Size = { 132, 44 }, Area = { 16, 3, 116, 40 }, Corner = { 24, 12 } }
end

--- How the looks of `CustomLobbyBox` are drawn.
---@type table<string, UICustomLobbyBoxShape>
Shapes = {
    window = { Frame = '/scx_menu/lan-game-lobby/frame/', Fill = 'a0000000' },
    card = { Frame = '/scx_menu/lan-game-lobby/frame/', Fill = '90000000' },
    well = { Fill = '80000000', Edge = Colors.BorderSubtle },
    menu = { Fill = Colors.Popup, Edge = Colors.Border },
    field = { Fill = Colors.SurfaceSunken, Edge = Colors.BorderSubtle },
    input = { Fill = Colors.SurfaceSunken, Edge = Colors.Border },
    pill_good = { Fill = 'ff14261a', Edge = 'ff2f5c3a' }, pill_warn = { Fill = 'ff2b2212', Edge = 'ff69512a' },
    pill_bad = { Fill = 'ff2e1212', Edge = 'ff7a2d2d' },
    field_over = { Fill = Colors.RowHover, Edge = Colors.BorderStrong },
    ghost_up = Plate('up'), ghost_over = Plate('over'), ghost_dis = Plate('dis'),
    primary_up = Plate('up'), primary_over = Plate('over'), primary_dis = Plate('dis'),
    launch_up = Plate('up'), launch_over = Plate('over'), launch_dis = Plate('dis'),
}
