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

-- The lobby's full-window background surface: a single Bitmap that paints the selected background
-- image (CustomLobbyBackgrounds) so it **covers** the whole parent while keeping the texture's
-- aspect ratio — scaled to the larger of the two axis ratios, centred, with the overflow cropped by
-- the screen edge. Falls back to a solid backdrop when no image is selected or the file can't be
-- read.
--
-- It subscribes to the reactive selection itself (the controller never touches it — it's a local
-- cosmetic choice) and re-covers automatically when the window resizes, because Width/Height are
-- bound as functions of the parent rect.

local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local MapPreview = import("/lua/ui/controls/mappreview.lua").MapPreview
local CustomLobbyOwnSeat = import("/lua/ui/lobby/customlobby/customlobbyownseat.lua")
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")
local Backgrounds = import("/lua/ui/lobby/customlobby/customlobbybackgrounds.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor

--- The painting of our faction.
---@return FileName
local function FactionPainting()
    return '/textures/ui/common/BACKGROUND/faction/faction-background-paint_' .. CustomLobbyOwnSeat.FactionKey() .. '_bmp.dds'
end

--- The backdrop shown when no image is selected, or a selected file can't be read.
local FallbackColor = Style.Color.Bar

--- The images that are dark already.
local Unshaded = { [Backgrounds.FactionBackground] = true, [Backgrounds.FafBackground] = true }

--- What lies over an image that may be bright.
local ShadeColor = 'a0000000'

---@class UICustomLobbyBackground : Bitmap
---@field Trash TrashBag
---@field AspectLazy LazyVar           # { Width, Height } of the current texture in pixels (0 when none)
---@field ImageLazy LazyVar<FileName | UICustomLobbyScenario | false>   # an image file, or the map to show
---@field ImageObserver LazyVar
---@field Image FileName | UICustomLobbyScenario | false | nil           # what is shown now
---@field MapPreview MapPreview       # paints the map when that is the choice
---@field Mark Bitmap                 # paints the FAF image, over black
---@field Shade Bitmap                # darkens a bright image, so the title and the buttons stay readable
local CustomLobbyBackground = ClassUI(Bitmap) {

    ---@param self UICustomLobbyBackground
    ---@param parent Control
    __init = function(self, parent)
        Bitmap.__init(self, parent)
        self:DisableHitTest()
        self:SetSolidColor(FallbackColor)

        -- these lie in our own layer, below the panels, in the order they are made
        self.MapPreview = MapPreview(self)
        self.MapPreview:DisableHitTest()
        self.MapPreview:Hide()
        self.Mark = Bitmap(self)
        self.Mark:DisableHitTest()
        self.Mark:Hide()
        self.Shade = Bitmap(self)
        self.Shade:DisableHitTest()
        self.Shade:SetSolidColor(ShadeColor)

        self.Trash = TrashBag()
        -- texture pixel size drives the cover math; 0 means "no texture -> solid fallback"
        self.AspectLazy = self.Trash:Add(LazyVarCreate({ Width = 0, Height = 0 }))

        -- the image to show: the choice, or what it stands for right now (our faction, the map)
        local selected = Backgrounds.GetSelectedLazy()
        local scenario = CustomLobbyScenarioDerivedModel.GetScenarioVar()
        self.ImageLazy = self.Trash:Add(LazyVarCreate(false))
        self.ImageLazy:Set(function()
            local choice = selected()
            if choice == Backgrounds.FactionBackground then
                return FactionPainting()
            elseif choice == Backgrounds.MapBackground then
                return scenario() or false
            end
            return choice
        end)
        self.ImageObserver = self.Trash:Add(LazyVarDerive(self.ImageLazy, function(imageLazy)
            local image = imageLazy()
            if image ~= self.Image then
                self.Image = image
                -- the plain colour is the theme's
                self.Shade:SetAlpha((not image or Unshaded[selected()]) and 0 or 1)
                self:SetBackground(image)
            end
        end))
    end,

    ---@param self UICustomLobbyBackground
    ---@param parent Control
    __post_init = function(self, parent)
        -- Cover the parent while keeping the texture's aspect ratio: scale to the LARGER of the two
        -- axis ratios so the image fills the window and overflows (is cropped) on the other axis,
        -- then centre it. Raw pixels throughout — we fill the physical frame, so no ui_scale here.
        -- Both edges are bound as functions of the parent rect, so a window resize re-covers for
        -- free.
        -- the lobby setting "Stretch background" (Story 152) fills the window exactly instead,
        -- distorting the image; it is a LazyVar, so flipping it re-lays the image at once
        local stretch = import("/lua/ui/lobby/customlobby/customlobbysettings.lua").Get('BackgroundStretch')
        self.Width:Set(function()
            local aspect = self.AspectLazy()
            local parentWidth, parentHeight = parent.Width(), parent.Height()
            if stretch() or aspect.Width <= 0 or aspect.Height <= 0 then
                return parentWidth
            end
            local scale = math.max(parentWidth / aspect.Width, parentHeight / aspect.Height)
            return aspect.Width * scale
        end)
        self.Height:Set(function()
            local aspect = self.AspectLazy()
            local parentWidth, parentHeight = parent.Width(), parent.Height()
            if stretch() or aspect.Width <= 0 or aspect.Height <= 0 then
                return parentHeight
            end
            local scale = math.max(parentWidth / aspect.Width, parentHeight / aspect.Height)
            return aspect.Height * scale
        end)
        -- AtCenterIn only sets Left/Top (reading the Width/Height bound above) — no conflict.
        Layouter(self):AtCenterIn(parent):End()
        for _, control in { self.MapPreview, self.Mark, self.Shade } do
            LayoutHelpers.FillParent(control, self)
            control.Depth:Set(self.Depth)
        end
    end,

    --- Shows the preview image of a map instead of a texture of our own.
    ---@param self UICustomLobbyBackground
    ---@param info UIScenarioInfoFile
    SetMapBackground = function(self, info)
        if not (info.preview and self.MapPreview:SetTexture(info.preview)) then
            self.MapPreview:SetTextureFromMap(info.map)
        end
        self.MapPreview:Show()
        self:SetSolidColor(Style.Color.Transparent)
        self.AspectLazy:Set({ Width = 1, Height = 1 })
    end,

    --- Paints `path` as a cover-fit background. Falls back to the solid backdrop when `path` is
    --- false or the file can't be read (a stale prefs entry pointing at a deleted image).
    ---@param self UICustomLobbyBackground
    ---@param path FileName | UICustomLobbyScenario | false
    SetBackground = function(self, path)
        self.Mark:Hide()
        if type(path) == 'table' then
            self:SetMapBackground(path.Info)
            return
        end
        self.MapPreview:Hide()
        if path then
            local width, height = GetTextureDimensions(path)
            if width and height and width > 0 and height > 0 then
                -- off the theme's colour first, which would paint over the image when it changes
                if path == Backgrounds.FafBackground then
                    self:SetSolidColor('ff000000')
                    self.Mark:SetTexture(path)
                    self.Mark:Show()
                else
                    self:SetSolidColor('00000000')
                    self:SetTexture(path)
                end
                self.AspectLazy:Set({ Width = width, Height = height })
                return
            end
            WARN("CustomLobby: background image could not be read: " .. tostring(path))
        end
        self:SetSolidColor(FallbackColor)
        self.AspectLazy:Set({ Width = 0, Height = 0 })
    end,

    ---@param self UICustomLobbyBackground
    OnDestroy = function(self)
        -- lets go of the colours, which outlive it
        Bitmap.OnDestroy(self)
        self.Trash:Destroy()
    end,
}

---@param parent Control
---@return UICustomLobbyBackground
Create = function(parent)
    return CustomLobbyBackground(parent)
end
