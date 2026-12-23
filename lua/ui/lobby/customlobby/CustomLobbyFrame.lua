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

-- The metal frame around the lobby: the FAF lobby's 1024x768 art, continued to the window's edges. Its line
-- along the top and the bottom has a notch for everything that stands there, wherever that is: the art is
-- cut into a low and a high stretch and the two slopes between them, and those are put together anew.
--
-- A button on the frame gets a notch: add its centre and width to the list the interface passes.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap

local Layouter = LayoutHelpers.ReusedLayoutFor

local Art = '/scx_menu/lan-game-lobby/lobby.dds'
local SideArt = '/scx_menu/lan-game-lobby/wide.dds'
local ArtWidth, ArtHeight = 1024, 768
local StripHeight = 30        -- of the art's top and bottom that holds the line

-- where the pieces of the line are in the art (left, right)
local High = { 200, 340 }
local Low = { 80, 144 }
local SlopeIn = { 46, 68 }
local SlopeOut = { 156, 178 }
local SlopeWidth = 22
local SlopeRoom = 5           -- the slopes' flat ends belong to the notch

---@class UICustomLobbyNotch
---@field Centre number       # unscaled, from the frame's left
---@field Width number        # unscaled width of what stands in it

---@class UICustomLobbyFrame : Group
---@field Middle Bitmap
---@field SideLeft Bitmap
---@field SideRight Bitmap
---@field TopStrip Group
---@field BottomStrip Group
---@field Window Control
---@field Pieces Bitmap[]
local CustomLobbyFrame = Class(Group) {

    ---@param self UICustomLobbyFrame
    ---@param parent Control
    ---@param window Control                  # the sides reach to its edges
    ---@param top UICustomLobbyNotch[]        # from left to right
    ---@param bottom UICustomLobbyNotch[]
    __init = function(self, parent, window, top, bottom)
        Group.__init(self, parent, "CustomLobbyFrame")
        self.Window = window
        self.Pieces = {}
        self.Middle = self:Piece(self, 0, ArtWidth, StripHeight, ArtHeight - StripHeight)
        self.SideLeft = Bitmap(self, UIUtil.SkinnableFile(SideArt))
        self.SideRight = Bitmap(self, UIUtil.SkinnableFile(SideArt))
        table.insert(self.Pieces, self.SideLeft)
        table.insert(self.Pieces, self.SideRight)
        self.TopStrip = self:Strip(top, 0)
        self.BottomStrip = self:Strip(bottom, ArtHeight - StripHeight)
    end,

    ---@param self UICustomLobbyFrame
    __post_init = function(self)
        LayoutHelpers.SetDimensions(self, ArtWidth, ArtHeight)
        Layouter(self.TopStrip):AtLeftIn(self):AtRightIn(self):AtTopIn(self):Height(StripHeight):End()
        Layouter(self.BottomStrip):AtLeftIn(self):AtRightIn(self):AtBottomIn(self):Height(StripHeight):End()
        Layouter(self.Middle)
            :AtLeftIn(self):AtRightIn(self):AnchorToBottom(self.TopStrip):AnchorToTop(self.BottomStrip)
            :End()
        Layouter(self.SideLeft):AtLeftIn(self.Window):AnchorToLeft(self):AtTopIn(self):AtBottomIn(self):End()
        Layouter(self.SideRight):AtRightIn(self.Window):AnchorToRight(self):AtTopIn(self):AtBottomIn(self):End()
        self:DisableHitTest(true)
        -- the art lies as low as the frame itself, under everything beside it
        for _, piece in self.Pieces do
            LayoutHelpers.DepthOverParent(piece, self, 0)
        end
    end,

    --- A part of the art, given by its edges there.
    ---@param self UICustomLobbyFrame
    ---@param parent Control
    ---@param left number
    ---@param right number
    ---@param top number
    ---@param bottom number
    ---@return Bitmap
    Piece = function(self, parent, left, right, top, bottom)
        local piece = Bitmap(parent, UIUtil.SkinnableFile(Art))
        piece:SetUV(left / ArtWidth, top / ArtHeight, right / ArtWidth, bottom / ArtHeight)
        table.insert(self.Pieces, piece)
        return piece
    end,

    --- The line with its notches, along the top or the bottom.
    ---@param self UICustomLobbyFrame
    ---@param notches UICustomLobbyNotch[]
    ---@param artTop number       # where the strip begins in the art
    ---@return Group
    Strip = function(self, notches, artTop)
        local strip = Group(self, "CustomLobbyFrameStrip")
        --- Adds a stretch of the line between two unscaled places.
        local function add(source, from, to)
            local piece = self:Piece(strip, source[1], source[2], artTop, artTop + StripHeight)
            Layouter(piece):AtTopIn(strip):AtBottomIn(strip):End()
            piece.Left:Set(function() return math.floor(strip.Left() + LayoutHelpers.ScaleNumber(from)) end)
            piece.Right:Set(function() return math.floor(strip.Left() + LayoutHelpers.ScaleNumber(to)) end)
        end

        local reached = 0
        for _, notch in ipairs(notches) do
            local left = notch.Centre - notch.Width / 2 + SlopeRoom
            local right = notch.Centre + notch.Width / 2 - SlopeRoom
            add(High, reached, left - SlopeWidth)
            add(SlopeIn, left - SlopeWidth, left)
            add(Low, left, right)
            add(SlopeOut, right, right + SlopeWidth)
            reached = right + SlopeWidth
        end
        add(High, reached, ArtWidth)
        return strip
    end,
}

---@param parent Control
---@param window Control
---@param top UICustomLobbyNotch[]
---@param bottom UICustomLobbyNotch[]
---@return UICustomLobbyFrame
Create = function(parent, window, top, bottom)
    return CustomLobbyFrame(parent, window, top, bottom)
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
