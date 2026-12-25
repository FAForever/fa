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
local LandFactoryUnitOnKilled = LandFactoryUnit.OnKilled

-- upvalue scope for performance
local WaitFor = WaitFor
local CreateSlider = CreateSlider
local CreateAnimator = CreateAnimator
local IssueBuildFactory = IssueBuildFactory

local CategoriesAllUnits = categories.ALLUNITS

--- An egg that builds its unit at its own build rate, then opens, sinks, and disappears.
--- The blueprint needs `Economy.BuildUnit`, a `BuildableCategory` that includes it, and a `BuildRate`
---@class CConstructionEggFactoryUnit : LandFactoryUnit
---@field Hatched? boolean
CConstructionEggFactoryUnit = ClassUnit(LandFactoryUnit) {

    ---@param self CConstructionEggFactoryUnit
    ---@param builder Unit
    ---@param layer Layer
    OnStopBeingBuilt = function(self, builder, layer)
        LandFactoryUnitOnStopBeingBuilt(self, builder, layer)

        -- A new owner gets a new egg, which would start building its unit again
        self.CanBeGiven = false
        self:SetCapturable(false)

        local buildUnit = self.Blueprint.Economy.BuildUnit
        if self:CanBuild(buildUnit) then
            IssueBuildFactory({ self }, buildUnit, 1)
        else
            -- The engine drops the order for a restricted unit without calling `OnStopBuild`
            self:Hatch()
        end
    end,

    --- Also runs when the order is cancelled, which leaves an empty egg
    ---@param self CConstructionEggFactoryUnit
    ---@param unitBeingBuilt Unit
    ---@param order string
    OnStopBuild = function(self, unitBeingBuilt, order)
        LandFactoryUnitOnStopBuild(self, unitBeingBuilt, order)
        self:Hatch()
    end,

    ---@param self CConstructionEggFactoryUnit
    ---@param instigator Unit
    ---@param type DamageType
    ---@param overkillRatio number
    OnKilled = function(self, instigator, type, overkillRatio)
        -- An opened egg leaves no wreck
        if self.Hatched then
            overkillRatio = 1.1
        end

        LandFactoryUnitOnKilled(self, instigator, type, overkillRatio)
    end,

    ---@param self CConstructionEggFactoryUnit
    Hatch = function(self)
        if self.Hatched then
            return
        end
        self.Hatched = true

        -- Queued orders and repeat build would start another unit in the sinking egg
        self:AddBuildRestriction(CategoriesAllUnits)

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
        openAnimator:PlayAnim(blueprint.Display.AnimationOpen, false):SetRate(0.1)
        self:PlaySound(blueprint.Audio.EggOpen)
        WaitFor(openAnimator)

        local eggSlider = self.Trash:Add(CreateSlider(self, 0, 0, -20, 0, 5))
        self:PlaySound(blueprint.Audio.EggSink)
        WaitFor(eggSlider)

        self:Destroy()
    end,
}
