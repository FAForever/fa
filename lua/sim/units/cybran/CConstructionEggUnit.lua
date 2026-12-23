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

local CStructureUnit = import('/lua/cybranunits.lua').CStructureUnit
local LandFactoryUnit = import('/lua/defaultunits.lua').LandFactoryUnit

---@class CConstructionEggUnit : CStructureUnit
CConstructionEggUnit = ClassUnit(CStructureUnit) {

    ---@param self CConstructionEggUnit
    ---@param builder Unit
    ---@param layer Layer
    OnStopBeingBuilt = function(self, builder, layer)
        LandFactoryUnit.OnStopBeingBuilt(self, builder, layer)

        -- Instantly clear the build area, since unit `Destroy` doesn't do so.
        self:SetCollisionShape('None')

        local bp = self.Blueprint
        local army = self.Army
        local pos = self:GetPosition()

        CreateUnitHPR(bp.Economy.BuildUnit, army, pos[1], pos[2], pos[3], 0, 0, 0)

        -- The hatch animation is played by a dummy unit. The egg itself has to go right away as its icon, life bar
        -- and selection box would otherwise get in the way of the unit that hatched.
        local shell = CreateUnitHPR('ZXA0004', army, pos[1], pos[2], pos[3], 0, 0, 0) --[[@as ZXA0004]]
        shell:Hatch(bp)

        self:Destroy()
    end,
}
