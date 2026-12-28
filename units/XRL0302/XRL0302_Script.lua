----------------------------------------------------------------
-- File     :  /data/units/XRL0302/XRL0302_script.lua
-- Author(s):  Jessica St. Croix, Gordon Duclos
-- Summary  :  Cybran Mobile Bomb Script
-- Copyright © 2007 Gas Powered Games, Inc.  All rights reserved.
-----------------------------------------------------------------
local CWalkingLandUnit = import("/lua/cybranunits.lua").CWalkingLandUnit
local EffectTemplate = import("/lua/effecttemplates.lua")
local Weapon = import("/lua/sim/weapon.lua").Weapon

-- upvalue scope for performance
local WaitTicks = WaitTicks
local ForkThread = ForkThread
local DamageArea = DamageArea
local CreateEmitterAtBone = CreateEmitterAtBone
local CreateDecal = CreateDecal
local CreateLightParticle = CreateLightParticle
local IsDestroyed = IsDestroyed

local SetTargetingPriorities = moho.weapon_methods.SetTargetingPriorities

---@class XRL0302_Suicide : Weapon
---@field OrderedTargetOnly boolean
---@field StoredPriorities EntityCategory[] # applied again when `OrderedTargetOnly` is cleared
local DeathWeaponKamikaze = ClassWeapon(Weapon) {
    OrderedTargetOnly = false,

    --- Stores the priorities, and applies them unless `OrderedTargetOnly` is set
    ---@param self XRL0302_Suicide
    ---@param priorities EntityCategory[]
    SetTargetingPriorities = function(self, priorities)
        -- `Weapon.SetWeaponPriorities` clears its table after the call
        self.StoredPriorities = table.copy(priorities)
        if not self.OrderedTargetOnly then
            SetTargetingPriorities(self, priorities)
        end
    end,

    --- Empties the targeting priorities, so the weapon only fires at the target of an attack order
    ---@param self XRL0302_Suicide
    ---@param orderedTargetOnly boolean
    SetOrderedTargetOnly = function(self, orderedTargetOnly)
        if orderedTargetOnly == self.OrderedTargetOnly then
            return
        end
        self.OrderedTargetOnly = orderedTargetOnly
        SetTargetingPriorities(self, orderedTargetOnly and EmptyTable or self.StoredPriorities)
        -- the engine keeps a target from before the switch while it is in range
        self:ResetTarget()
    end,

    ---@param self XRL0302_Suicide
    OnFire = function(self)
        -- the tracking thread polls every 6 ticks, so it can lag behind a new attack order
        if not self.OrderedTargetOnly and self.unit:GetCommandQueue()[1].commandType == 10 then
            self:SetOrderedTargetOnly(true)
            return
        end
        self:Detonate()
    end,

    ---@param self XRL0302_Suicide
    Detonate = function(self)
        local unit = self.unit
        if not unit.Dead then
            unit:Kill()
        end
    end,
}

---@class DeathWeaponEMP : Weapon
local DeathWeaponEMP = ClassWeapon(Weapon) {
    FxDeath = EffectTemplate.CMobileBeetleExplosion,

    DebrisBlueprints = {
        '/effects/Entities/BeetleDebris01/BeetleDebris01_proj.bp',
    },

    ---@param self DeathWeaponEMP
    OnCreate = function(self)
        Weapon.OnCreate(self)
        self:SetWeaponEnabled(false)
        self:ChangeMaxRadius(self:GetDamageTable().DamageRadius)
    end,

    AddDamageRadiusMod = function(self, dmgRadMod)
        Weapon.AddDamageRadiusMod(self, dmgRadMod)
        -- use max radius to show damage radius, since it isn't used for target checking
        self:ChangeMaxRadius(self:GetDamageTable().DamageRadius)
    end,

    ---@param self DeathWeaponEMP
    Fire = function(self)
        local blueprint = self.Blueprint
        local unit = self.unit --[[@as MobileUnit]]
        local position = unit:GetPosition()

        -- do the damage
        local damageTable = self:GetDamageTable()
        local damageRadius = damageTable.DamageRadius
        DamageArea(unit, position, damageRadius, damageTable.DamageAmount
            , damageTable.DamageType or 'Normal'
            , damageTable.DamageFriendly or false
        )

        -- create explosion effect
        local army = unit.Army
        for k, v in self.FxDeath do
            local effect = CreateEmitterAtBone(unit, -2, army, v)
            effect:ScaleEmitter(0.85)
        end

        -- create a decal
        if not unit.transportDrop then
            local rotation = 6.28 * Random()
            DamageArea(unit, position, damageRadius, 1, 'TreeForce', true)
            DamageArea(unit, position, damageRadius, 1, 'TreeForce', true)
            local decalRadius = damageRadius * 1.83 -- 11/6
            CreateDecal(position, rotation, 'scorch_010_albedo', '', 'Albedo', decalRadius, decalRadius, 250, 120, army)
        end

        -- create light flash
        local lightParticleSize = damageRadius * 1.17 -- * 7/6
        CreateLightParticle(unit, -1, army, lightParticleSize, 12, 'glow_03', 'ramp_red_06')
        CreateLightParticle(unit, -1, army, lightParticleSize, 22, 'glow_03', 'ramp_antimatter_02')

        -- create flying and burning debris
        local vx, _, vz = unit:GetVelocity()
        for k = 1, 5 do
            local blueprint = table.random(self.DebrisBlueprints)
            local pvx = (vx + Random() - 0.5)
            local pvz = (vz + Random() - 0.5)
            unit:CreateProjectile(blueprint, 0, 0.2, 0, pvx, 1, pvz)
        end

        -- destroy the unit
        unit:PlayUnitSound('Destroyed')
        unit:Destroy()
    end,
}

---@class XRL0302 : CWalkingLandUnit
XRL0302 = ClassUnit(CWalkingLandUnit) {
    Weapons = {
        Suicide = ClassWeapon(DeathWeaponKamikaze) {},
        DeathWeapon = ClassWeapon(DeathWeaponEMP) {},
    },

    ---@param self XRL0302
    OnCreate = function(self)
        CWalkingLandUnit.OnCreate(self)
        self.EffectsBagXRL = TrashBag()
        self.AmbientExhaustEffectsBagXRL = TrashBag()

        self:StartTrackTargetThread()
    end,

    --- Starts thread that makes detonation only trigger when trying to attack
    --- or being captured/reclaimed, and only on the ordered target of an attack
    --- order, and makes the navigator better track moving targets, when we have one.
    ---@param self XRL0302
    ---@return thread?
    StartTrackTargetThread = function(self)
        local navigator = self:GetNavigator()
        if not navigator then return end
        local weapon = self:GetWeaponByLabel('Suicide')
        if not weapon then return end

        return self.Trash:Add(
            ForkThread(self.TrackTargetThread, self, navigator, weapon)
        )
    end,

    ---@param self XRL0302
    ---@param navigator Navigator
    ---@param weapon XRL0302_Suicide
    TrackTargetThread = function(self, navigator, weapon)
        local lastTarget
        while not IsDestroyed(self) and not IsDestroyed(weapon) do
            local command = self:GetCommandQueue()[1]
            local isAttackOrder = command.commandType == 10
            weapon:SetOrderedTargetOnly(isAttackOrder)

            -- only let weapon fire when it makes sense
            if -- we're trying to attack
                self:IsUnitState('Attacking')
                or self:IsUnitState('Patrolling')
                -- engineer trying to take us
                or self:IsUnitState('BeingCaptured')
                or self:IsUnitState('BeingReclaimed')
            then
                weapon:SetEnabled(true)
            else
                weapon:SetEnabled(false)
            end

            -- adjust behavior of tracking a target so that we speed through the target instead of bump into it
            local target
            if isAttackOrder then
                target = command.target
            end
            if not target then
                lastTarget = nil
                navigator:SetSpeedThroughGoal(false)
            elseif target ~= lastTarget then
                lastTarget = target
                navigator:SetSpeedThroughGoal(true)
            end

            WaitTicks(6)
        end
    end,

    ---@param self XRL0302
    ---@param builder Unit
    ---@param layer Layer
    OnStopBeingBuilt = function(self, builder, layer)
        CWalkingLandUnit.OnStopBeingBuilt(self, builder, layer)
    end,

    ---@param self XRL0302
    OnProductionPaused = function(self)
        -- `OnFire` can skip a shot on an attack order, which the Detonate toggle must not
        self:GetWeaponByLabel('Suicide'):Detonate()
    end,

    ---@param self XRL0302
    DoDeathWeapon = function(self)
        if self:IsBeingBuilt() then return end
        CWalkingLandUnit.DoDeathWeapon(self)
        local bp
        for k, v in self.Blueprint.Buffs do
            if v.Add.OnDeath then
                bp = v
            end
        end

        if bp ~= nil then
            self:AddBuff(bp)
        end
    end,
}

TypeClass = XRL0302

-- Kept for mod support
local CMobileKamikazeBombWeapon = import("/lua/cybranweapons.lua").CMobileKamikazeBombWeapon
local EffectUtil = import("/lua/effectutilities.lua")
