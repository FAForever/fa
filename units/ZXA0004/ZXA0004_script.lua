local DummyUnit = import("/lua/sim/unit.lua").DummyUnit
local DummyUnitOnCreate = DummyUnit.OnCreate

--- The shell of a hatched crab egg. Only units can be animated, therefore this is a dummy unit without an icon,
--- life bar or selection box so that it does not get in the way of the unit that hatched.
---@class ZXA0004 : DummyUnit
---@field Trash TrashBag
ZXA0004 = ClassDummyUnit(DummyUnit) {

    ---@param self ZXA0004
    OnCreate = function(self)
        DummyUnitOnCreate(self)
        self.Trash = TrashBag()
        self:SetCollisionShape('None')
        self:SetUnSelectable(true)
        self:SetDoNotTarget(true)
    end,

    ---@param self ZXA0004
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,

    --- Takes on the appearance of the egg, plays the hatch animation and then removes itself
    ---@param self ZXA0004
    ---@param eggBlueprint UnitBlueprint
    Hatch = function(self, eggBlueprint)
        self:SetMesh(eggBlueprint.Display.MeshBlueprint)
        self.Trash:Add(ForkThread(self.HatchThread, self, eggBlueprint))
    end,

    ---@param self ZXA0004
    ---@param eggBlueprint UnitBlueprint
    HatchThread = function(self, eggBlueprint)
        local audio = eggBlueprint.Audio

        local openAnimator = CreateAnimator(self)
        self.Trash:Add(openAnimator)
        openAnimator:PlayAnim(eggBlueprint.Display.AnimationOpen, false):SetRate(0.1)
        self:PlaySound(audio.EggOpen)
        WaitFor(openAnimator)

        local sinkSlider = CreateSlider(self, 0, 0, -20, 0, 5)
        self.Trash:Add(sinkSlider)
        self:PlaySound(audio.EggSink)
        WaitFor(sinkSlider)

        self:Destroy()
    end,
}

TypeClass = ZXA0004
