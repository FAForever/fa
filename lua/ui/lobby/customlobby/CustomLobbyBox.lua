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

-- A box behind something, cut into nine pieces so its corners keep their shape at any size. It takes no clicks.
--
-- Looks: 'window' (what the lobby lies on), 'card' (an area of the lobby), 'well' (a list or field inside a card or
-- dialog), 'menu' (what floats over the rest), 'field' (a box to search in), 'input' (one to write in), 'field_over' (a
-- value that can be changed, under the cursor), and 'ghost' / 'primary' / 'launch' with '_up', '_over'
-- and '_dis' (buttons; 'launch' is the one that starts the game).
--
-- In the client's themes a look is one small texture of the skin (`/client/<look>.dds`, see
-- scripts/GenerateClientSkins.py). The game's own look draws them with its art instead, or plainly
-- (`CustomLobbyVanilla.Shapes`, in `Style.Shapes`).

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

--- How a look is drawn: with a texture, with the textures of a frame, or with a line around a colour.
---@class UICustomLobbyBoxShape
---@field File? FileName         # of the skin
---@field Size? number[]         # the texture's width and height
---@field Area? number[]         # the part of it that is drawn: left, top, right, bottom
---@field Corner? number[]       # width and height of a corner in it
---@field Frame? FileName        # a folder of the skin with `topLeft.dds` and so on
---@field Fill? Color
---@field Edge? Color

--- The theme's textures that serve for two looks.
local Files = { window = 'well' }
--- The size of a corner in the theme's textures, whose middle is another 8 wide.
local Corner = 8
local Corners = { card = 12 }
local Middle = 8

-- the game's frames: the size of a corner's texture, how much of it is the corner, and where its line runs in it
local FrameTexture, FrameCorner, FrameInset = 80, 58, 13
local FrameNames = { { 'topLeft', 'top', 'topRight' }, { 'left', false, 'right' }, { 'bottomLeft', 'bottom', 'bottomRight' } }

---@param look string
---@return UICustomLobbyBoxShape
local function ShapeOf(look)
    if Style.Shapes[look] then
        return Style.Shapes[look]
    end
    local corner = Corners[look] or Corner
    local size = corner * 2 + Middle
    return { File = '/client/' .. (Files[look] or look) .. '.dds', Size = { size, size }, Area = { 0, 0, size, size }, Corner = { corner, corner } }
end

---@class UICustomLobbyBox : Group
---@field Pieces Bitmap[][]     # by row and column
---@field Fill Bitmap | false   # inside a frame
---@field Look string | false
---@field CornerSize number[]   # unscaled width and height of a corner
---@field Outset number         # unscaled, how far the pieces stand out
local Box = ClassUI(Group) {

    ---@param self UICustomLobbyBox
    ---@param parent Control
    ---@param look string
    __init = function(self, parent, look)
        Group.__init(self, parent, "CustomLobbyBox")
        self.Look = false
        local shape = ShapeOf(look)
        self.CornerSize = shape.Frame and { FrameCorner, FrameCorner } or shape.Corner or { 1, 1 }
        self.Outset = shape.Frame and FrameInset or 0
        self.Fill = false
        if shape.Frame then
            self.Fill = Bitmap(self)
            self.Fill:SetSolidColor(shape.Fill)
            self.Fill:DisableHitTest()
        end
        self.Pieces = {}
        for row = 1, 3 do
            self.Pieces[row] = {}
            for column = 1, 3 do
                local piece = Bitmap(self)
                piece:DisableHitTest()
                self.Pieces[row][column] = piece
            end
        end
        self:DisableHitTest()
        self:SetLook(look)
    end,

    ---@param self UICustomLobbyBox
    __post_init = function(self)
        local outset = LayoutHelpers.ScaleNumber(self.Outset)
        -- a box smaller than its corners shares the room between them
        local function corner(index, size)
            return math.min(LayoutHelpers.ScaleNumber(self.CornerSize[index]), math.floor(size / 2))
        end
        local function width()
            return self.Width() + 2 * outset
        end
        local function height()
            return self.Height() + 2 * outset
        end
        for row = 1, 3 do
            for column = 1, 3 do
                local piece, r, c = self.Pieces[row][column], row, column
                piece.Left:Set(function()
                    local size = width()
                    return self.Left() - outset + (c == 1 and 0 or c == 2 and corner(1, size) or size - corner(1, size))
                end)
                piece.Top:Set(function()
                    local size = height()
                    return self.Top() - outset + (r == 1 and 0 or r == 2 and corner(2, size) or size - corner(2, size))
                end)
                piece.Width:Set(function()
                    local size = width()
                    return c == 2 and size - 2 * corner(1, size) or corner(1, size)
                end)
                piece.Height:Set(function()
                    local size = height()
                    return r == 2 and size - 2 * corner(2, size) or corner(2, size)
                end)
                piece.Depth:Set(function() return self.Depth() end)
            end
        end
        if self.Fill then
            Layouter(self.Fill):Fill(self):End()
            self.Fill.Depth:Set(function() return self.Depth() - 0.1 end)
        end
    end,

    --- Lets what is behind the box shine through. A metal frame stays, only what it encloses fades.
    ---@param self UICustomLobbyBox
    ---@param alpha number
    SetGroundAlpha = function(self, alpha)
        if self.Fill then
            self.Fill:SetAlpha(alpha)
        else
            self:SetAlpha(alpha, true)
        end
    end,

    --- Shows another look, which has to be drawn in the same way and with the same corners.
    ---@param self UICustomLobbyBox
    ---@param look string
    SetLook = function(self, look)
        if look == self.Look then
            return
        end
        self.Look = look
        local shape = ShapeOf(look)
        for row = 1, 3 do
            for column = 1, 3 do
                local piece = self.Pieces[row][column]
                if shape.Frame then
                    self:PaintFramePiece(piece, shape, row, column)
                elseif shape.File then
                    self:PaintSlice(piece, shape, row, column)
                else
                    piece:SetSolidColor(row == 2 and column == 2 and shape.Fill or shape.Edge)
                end
            end
        end
    end,

    --- Cuts a piece out of the look's one texture.
    ---@param self UICustomLobbyBox
    ---@param piece Bitmap
    ---@param shape UICustomLobbyBoxShape
    ---@param row number
    ---@param column number
    PaintSlice = function(self, piece, shape, row, column)
        local area, size, corner = shape.Area, shape.Size, shape.Corner
        -- the middle stretches, so it stays half a texel away from the corners
        local function cut(index, axis)
            local low, high = area[axis], area[axis + 2]
            if index == 1 then
                return low / size[axis], (low + corner[axis]) / size[axis]
            elseif index == 2 then
                return (low + corner[axis] + 0.5) / size[axis], (high - corner[axis] - 0.5) / size[axis]
            end
            return (high - corner[axis]) / size[axis], high / size[axis]
        end
        local left, right = cut(column, 1)
        local top, bottom = cut(row, 2)
        -- without a border of 0 the engine leaves out the outermost texels, which are the box's outline
        piece:SetTexture(UIUtil.SkinnableFile(shape.File), 0)
        piece:SetUV(left, top, right, bottom)
    end,

    --- Takes a piece of a frame from the texture it has for it. The sides are as wide as the corners, in the direction
    --- they don't stretch.
    ---@param self UICustomLobbyBox
    ---@param piece Bitmap
    ---@param shape UICustomLobbyBoxShape
    ---@param row number
    ---@param column number
    PaintFramePiece = function(self, piece, shape, row, column)
        local name = FrameNames[row][column]
        if not name then
            piece:SetSolidColor('00000000')
            return
        end
        local part = FrameCorner / FrameTexture
        local function cut(index)
            if index == 1 then
                return 0, part
            elseif index == 2 then
                -- some of the art isn't clean at the ends of a side
                return 0.4, 0.6
            end
            return 1 - part, 1
        end
        local left, right = cut(column)
        local top, bottom = cut(row)
        piece:SetTexture(UIUtil.SkinnableFile(shape.Frame .. name .. '.dds'), 0)
        piece:SetUV(left, top, right, bottom)
    end,
}

---@param parent Control
---@param look string
---@return UICustomLobbyBox
function Create(parent, look)
    return Box(parent, look)
end

--- Puts a box behind `control`, a little larger than it.
---@param control Control
---@param look? string       # default 'card'
---@param side? number       # unscaled, how far it stands out to the left and right (default 8)
---@param above? number      # the same at the top and bottom
---@return UICustomLobbyBox
function Surround(control, look, side, above)
    side = -(side or 8)
    above = -(above or 8)
    local box = Box(control, look or 'card')
    Layouter(box):AtLeftIn(control, side):AtRightIn(control, side):AtTopIn(control, above):AtBottomIn(control, above):End()
    -- under the control itself, but over whatever that stands on
    box.Depth:Set(function() return control.Depth() - 0.5 end)
    return box
end
