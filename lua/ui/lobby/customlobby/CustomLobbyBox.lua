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

-- A box in the style of the FAF client: round corners, a hairline around it and a fill. Its look is one small
-- texture of the theme's skin (`/client/<look>.dds`, see scripts/GenerateClientSkins.py), cut into nine pieces so
-- the corners keep their shape at any size. It takes no clicks.
--
-- Looks: 'card' (an area of the lobby), 'well' (a list or field inside a card or dialog), 'menu' (what floats over
-- the rest), 'field' (a box to search in), 'input' (one to write
-- in, and a tool over a list), 'field_over' (a value that can be changed, under the cursor), and 'ghost' / 'primary' with '_up', '_over' and
-- '_dis' (buttons).

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap

local Layouter = LayoutHelpers.ReusedLayoutFor

--- The size of a corner in a look's texture, whose middle is another 8 wide.
local Corner = 8
local Corners = { card = 12 }
local Middle = 8

---@class UICustomLobbyBox : Group
---@field Pieces Bitmap[][]     # by row and column
---@field Look string | false
---@field Corner number
local Box = ClassUI(Group) {

    ---@param self UICustomLobbyBox
    ---@param parent Control
    ---@param look string
    __init = function(self, parent, look)
        Group.__init(self, parent, "CustomLobbyBox")
        self.Look = false
        self.Corner = Corners[look] or Corner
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
        -- a box smaller than its corners shares the room between them
        local function corner(size)
            return math.min(LayoutHelpers.ScaleNumber(self.Corner), math.floor(size / 2))
        end
        for row = 1, 3 do
            for column = 1, 3 do
                local piece, r, c = self.Pieces[row][column], row, column
                piece.Left:Set(function()
                    local width = self.Width()
                    return self.Left() + (c == 1 and 0 or c == 2 and corner(width) or width - corner(width))
                end)
                piece.Top:Set(function()
                    local height = self.Height()
                    return self.Top() + (r == 1 and 0 or r == 2 and corner(height) or height - corner(height))
                end)
                piece.Width:Set(function()
                    local width = self.Width()
                    return c == 2 and width - 2 * corner(width) or corner(width)
                end)
                piece.Height:Set(function()
                    local height = self.Height()
                    return r == 2 and height - 2 * corner(height) or corner(height)
                end)
                piece.Depth:Set(function() return self.Depth() end)
            end
        end
    end,

    --- Shows another look, which has to have the same corners.
    ---@param self UICustomLobbyBox
    ---@param look string
    SetLook = function(self, look)
        if look == self.Look then
            return
        end
        self.Look = look
        local size = self.Corner * 2 + Middle
        -- the middle stretches, so it stays half a texel away from the corners
        local from = { 0, self.Corner + 0.5, size - self.Corner }
        local to = { self.Corner, size - self.Corner - 0.5, size }
        for row = 1, 3 do
            for column = 1, 3 do
                local piece = self.Pieces[row][column]
                -- without a border of 0 the engine leaves out the outermost texels, which are the box's outline
                piece:SetTexture(UIUtil.SkinnableFile('/client/' .. look .. '.dds'), 0)
                piece:SetUV(from[column] / size, from[row] / size, to[column] / size, to[row] / size)
            end
        end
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
---@return UICustomLobbyBox
function Surround(control, look, side)
    side = -(side or 8)
    local box = Box(control, look or 'card')
    Layouter(box):AtLeftIn(control, side):AtRightIn(control, side):AtTopIn(control, -8):AtBottomIn(control, -8):End()
    -- under the control itself, but over whatever that stands on
    box.Depth:Set(function() return control.Depth() - 0.5 end)
    return box
end
