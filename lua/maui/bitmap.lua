-- Class methods:
-- SetTexture(filename(s), border=1)
-- SetSolidColor(color)
-- SetUV(float u0, float v0, float u1, float v1)
-- SetTiled(bool)
-- UseAlphaHitTest(bool)
-- Loop(bool)
-- Play()
-- Stop()
-- SetFrame(int)
-- int GetFrame()
-- int GetNumFrames()
-- SetFrameRate(float fps)
-- SetFramePattern(pattern)
    -- pattern is an array of integers reflecting texture indicies
-- SetForwardPattern()
-- SetBackwardPattern()
-- SetPingPongPattern()
-- SetLoopPingPongPattern()
-- ShareTextures(bitmap) -- allows two bitmaps to share the same textures

-- Frame patterns are arrays that indicate what texture to play at a particular frame index
-- Textures are indexed by the order you pass them in to SetTexture. Note that frames are
-- 0 based, not 1 based.

-- related global function (returns nil if file not found)
-- width, height GetTextureDimensions(filename)


local Control = import("/lua/maui/control.lua").Control
local ScaleNumber = import("/lua/maui/layouthelpers.lua").ScaleNumber
local LazyVarCreate = import("/lua/lazyvar.lua").Create

---@class BitmapTexture
---@field _texture LazyVar<FileName>
---@field _border number

---@class Bitmap : moho.bitmap_methods, Control, InternalObject
---@field _filename BitmapTexture
---@field _color LazyVar<Color>
---@field _shows? 'texture' | 'color' # which of the texture and the solid colour was applied last
---@field _request? Lazy<FileName> | Lazy<Color> # what it was given, to tell a binding to a LazyVar from a copy of its value
---@overload fun(parent: Control, filename: Lazy<FileName>?, debugname: string?): Bitmap
Bitmap = ClassUI(moho.bitmap_methods, Control) {
    ---@param self Bitmap
    ---@param parent Control
    ---@param filename? Lazy<FileName>
    ---@param debugname? string
    __init = function(self, parent, filename, debugname)
        InternalCreateBitmap(self, parent)
        if debugname then
            self:SetName(debugname)
        end

        self._filename = {_texture = LazyVarCreate(), _border = 1}
        self._color = LazyVarCreate()
        -- either one may still be bound to a LazyVar (a skin colour or file) that changes later: what the bitmap
        -- shows is whichever was applied last
        self._color.OnDirty = function(var)
            self._shows = 'color'
            self:InternalSetSolidColor(self._color())
        end
        self._filename._texture.OnDirty = function(var)
            self._shows = 'texture'
            self:SetNewTexture(self._filename._texture(), self._filename._border)
        end

        if filename then
            self:SetTexture(filename)
        end
    end,

    --- Sets the texture. Setting the texture the bitmap already shows does nothing: setting a LazyVar to the value it
    --- holds still marks everything that depends on it, and the engine sets the texture again.
    ---@param self Bitmap
    ---@param texture Lazy<FileName>
    ---@param border? number defaults to 1
    SetTexture = function(self, texture, border)
        local filename = self._filename
        if filename then
            border = border or 1
            -- only a file name is compared: a skinnable file is bound again, and the frames of an animation are a
            -- new table each time
            if self._shows == 'texture' and type(texture) == 'string' and self._request == texture and
                filename._border == border and filename._texture() == texture then
                return
            end
            self._shows = 'texture'
            self._request = texture
            filename._border = border
            filename._texture:Set(texture)
        end
    end,

    --- Sets a solid colour in place of the texture. Setting the colour the bitmap already shows does nothing, as with
    --- `SetTexture`.
    ---@param self Bitmap
    ---@param color Lazy<Color>
    SetSolidColor = function(self, color)
        if self._shows == 'color' and type(color) == 'string' and self._request == color and self._color() == color then
            return
        end
        self._shows = 'color'
        self._request = color
        self._color:Set(color)
    end,

    ---@param self Bitmap
    ResetLayout = function(self)
        Control.ResetLayout(self)
        self.Width:SetFunction(function() return ScaleNumber(self.BitmapWidth()) end)
        self.Height:SetFunction(function() return ScaleNumber(self.BitmapHeight()) end)
    end,

    ---@param self Bitmap
    OnDestroy = function(self)
        if self._filename and self._filename._texture then
            self._filename._texture:Destroy()
        end
        self._filename = nil
        if self._color then
            self._color:Destroy()
        end
    end,

    -- callback scripts
    ---@param self Bitmap
    OnAnimationFinished = function(self) end,
    ---@param self Bitmap
    OnAnimationStopped = function(self) end,
    ---@param self Bitmap
    ---@param frameNumber number
    OnAnimationFrame = function(self, frameNumber) end,
}

