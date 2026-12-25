--**********************************************************************************
--** Copyright (c) 2023 FAForever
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
--**********************************************************************************

local LandFactoryUnit = import("/lua/sim/units/landfactoryunit.lua").LandFactoryUnit
local LandFactoryUnitOnStopBeingBuilt = LandFactoryUnit.OnStopBeingBuilt
local LandFactoryUnitOnStopBuild = LandFactoryUnit.OnStopBuild

-- upvalue scope for performance
local WaitFor = WaitFor
local CreateSlider = CreateSlider
local CreateAnimator = CreateAnimator
local IssueBuildFactory = IssueBuildFactory

--- An egg that builds its unit at its own build rate, then opens, sinks, and disappears.
--- The blueprint needs `Economy.BuildUnit`, a `BuildableCategory` that includes it, and a `BuildRate`
---@class CConstructionEggFactoryUnit : LandFactoryUnit
---@field Hatched? boolean
---@field OpenAnimManip? moho.AnimationManipulator
---@field EggSlider? moho.SlideManipulator
CConstructionEggFactoryUnit = ClassUnit(LandFactoryUnit) {

    ---@param self CConstructionEggFactoryUnit
    ---@param builder Unit
    ---@param layer Layer
    OnStopBeingBuilt = function(self, builder, layer)
        LandFactoryUnitOnStopBeingBuilt(self, builder, layer)

        -- A new owner gets a new egg, which would start building its unit again
        self.CanBeGiven = false
        self:SetCapturable(false)

        IssueBuildFactory({ self }, self.Blueprint.Economy.BuildUnit, 1)
    end,

    --- Also runs when the order is cancelled, which leaves an empty egg
    ---@param self CConstructionEggFactoryUnit
    ---@param unitBeingBuilt Unit
    ---@param order string
    OnStopBuild = function(self, unitBeingBuilt, order)
        LandFactoryUnitOnStopBuild(self, unitBeingBuilt, order)

        if self.Hatched then
            return
        end
        self.Hatched = true

        self:SetReclaimable(false)
        self:SetUnSelectable(true)
        self.CanTakeDamage = false
        self:SetCollisionShape('None')

        self:ForkThread(self.HatchThread)
    end,

    ---@param self CConstructionEggFactoryUnit
    HatchThread = function(self)
        local blueprint = self.Blueprint

        local openAnimator = self.Trash:Add(CreateAnimator(self))
        self.OpenAnimManip = openAnimator
        openAnimator:PlayAnim(blueprint.Display.AnimationOpen, false):SetRate(0.1)
        self:PlaySound(blueprint.Audio.EggOpen)
        WaitFor(openAnimator)

        local eggSlider = self.Trash:Add(CreateSlider(self, 0, 0, -20, 0, 5))
        self.EggSlider = eggSlider
        self:PlaySound(blueprint.Audio.EggSink)
        WaitFor(eggSlider)

        self:Destroy()
    end,
}
