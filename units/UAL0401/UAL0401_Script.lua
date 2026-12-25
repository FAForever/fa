-----------------------------------------------------------------
-- File     :  /cdimage/units/UAL0401/UAL0401_script.lua
-- Author(s):  John Comes, Gordon Duclos
-- Summary  :  Aeon Galactic Colossus Script
-- Copyright © 2005 Gas Powered Games, Inc.  All rights reserved.
-----------------------------------------------------------------

local AWalkingLandUnit = import("/lua/aeonunits.lua").AWalkingLandUnit
local WeaponsFile = import("/lua/aeonweapons.lua")
local ADFPhasonLaser = WeaponsFile.ADFPhasonLaser
local ADFTractorClaw = WeaponsFile.ADFTractorClaw
local explosion = import("/lua/defaultexplosions.lua")
local CreateAeonColossusBuildingEffects = import("/lua/effectutilities.lua").CreateAeonColossusBuildingEffects
local Utilities = import("/lua/utilities.lua")

local SetTargetingPriorities = moho.weapon_methods.SetTargetingPriorities

---@class UAL0401 : AWalkingLandUnit
UAL0401 = ClassUnit(AWalkingLandUnit) {
    Weapons = {
        EyeWeapon = ClassWeapon(ADFPhasonLaser) {
            --- Keeps the priorities, so we can compare targets with them. The dummy weapon always gets the same ones
            ---@param priorities EntityCategory[]
            SetTargetingPriorities = function(self, priorities)
                -- `Weapon.SetWeaponPriorities` clears its table after the call
                self.StoredPriorities = table.copy(priorities)
                SetTargetingPriorities(self, priorities)
            end,

            CreateProjectileAtMuzzle = function(self, muzzle)
                local projectile = ADFPhasonLaser.CreateProjectileAtMuzzle(self, muzzle)

                local target = self:GetCurrentTarget()
                if target then
                    local unit = (IsUnit(target) and target) or target:GetSource()
                    -- if possible, try not to fire on units that we're tractoring
                    if unit and unit.Tractored then
                        self:ResetTarget()
                    else
                        self:TurnBodyToTarget(target)
                    end
                else
                    -- no entity, so we fire at the ground: the engine ends the order once the first weapon has fired enough
                    local dummy = self.unit:GetWeaponByLabel('DummyWeapon')
                    if dummy then
                        dummy:FireWeapon()
                    end
                end

                return projectile
            end,

            --- The body turns toward the target of the dummy weapon, which can pick a different one than this
            --- weapon of the same priority. Points it at our target unless its own has a higher priority.
            ---@param target Unit | Blip
            TurnBodyToTarget = function(self, target)
                local dummy = self.unit:GetWeaponByLabel('DummyWeapon')
                local dummyTarget = dummy and dummy:GetCurrentTarget()
                -- an attack order decides where the body turns
                if dummyTarget and dummyTarget ~= target and not self.unit:IsUnitState('Attacking')
                    and self:GetPriorityRank(target) <= self:GetPriorityRank(dummyTarget)
                then
                    -- unlike `SetTargetEntity`, this also accepts blips
                    self:TransferTarget(dummy)
                end
            end,

            ---@param target Unit | Blip
            ---@return number # lower is a higher priority
            GetPriorityRank = function(self, target)
                local unit = (IsUnit(target) and target) or target:GetSource()
                if unit then
                    for rank, category in self.StoredPriorities do
                        if EntityCategoryContains(category, unit) then
                            return rank
                        end
                    end
                end
                return table.getn(self.StoredPriorities) + 1
            end,
        },
        RightArmTractor = ClassWeapon(ADFTractorClaw) {
            DisabledFiringBones = {
                'Right_Arm_B02',
            },
        },
        LeftArmTractor = ClassWeapon(ADFTractorClaw) {
            DisabledFiringBones = {
                'Left_Arm_B02',
            },
        },
    },

    OnGotTarget = function(self, weapon)
        AWalkingLandUnit.OnGotTarget(self, weapon)

        -- the laser may not fire for a while if the body is turning away, so don't wait for its first shot
        if weapon.TurnBodyToTarget then
            local target = weapon:GetCurrentTarget()
            if target then
                weapon:TurnBodyToTarget(target)
            end
        end
    end,

    StartBeingBuiltEffects = function(self, builder, layer)
        AWalkingLandUnit.StartBeingBuiltEffects(self, builder, layer)
        CreateAeonColossusBuildingEffects(self)
        -- adjust collision box due to build animation
        self:SetCollisionShape('Box',0.3,3.25,-0.65,self.Blueprint.SizeX * 0.5, self.Blueprint.SizeY * 0.5, (self.Blueprint.SizeZ * 0.7))
    end,

    OnStopBeingBuilt = function(self,builder,layer)
        AWalkingLandUnit.OnStopBeingBuilt(self,builder,layer)
        -- adjust collision box due to build animation
        self:RevertCollisionShape()
    end,

    OnKilled = function(self, instigator, type, overkillRatio)
        AWalkingLandUnit.OnKilled(self, instigator, type, overkillRatio)

        local wep = self:GetWeaponByLabel('EyeWeapon')
        local bp = wep.Blueprint
        if bp.Audio.BeamStop then
            wep:PlaySound(bp.Audio.BeamStop)
        end

        if bp.Audio.BeamLoop and wep.Beams[1].Beam then
            wep.Beams[1].Beam:SetAmbientSound(nil, nil)
        end

        for k, v in wep.Beams do
            v.Beam:Disable()
        end
    end,

    DeathThread = function(self, overkillRatio, instigator)
        local bp = self.Blueprint
        self:PlayUnitSound('Destroyed')
        explosion.CreateDefaultHitExplosionAtBone(self, 'Torso', 4.0)
        explosion.CreateDebrisProjectiles(self, explosion.GetAverageBoundingXYZRadius(self),
            {bp.SizeX, bp.SizeY, bp.SizeZ})
        WaitTicks(1)

        explosion.CreateDefaultHitExplosionAtBone(self, 'Right_Leg_B02', 1.0)
        WaitTicks(1)

        explosion.CreateDefaultHitExplosionAtBone(self, 'Right_Leg_B01', 1.0)
        WaitTicks(1)

        explosion.CreateDefaultHitExplosionAtBone(self, 'Left_Arm_B02', 1.0)
        WaitTicks(3)

        explosion.CreateDefaultHitExplosionAtBone(self, 'Right_Arm_B01', 1.0)
        explosion.CreateDefaultHitExplosionAtBone(self, 'Right_Leg_B01', 1.0)
        WaitTicks(15)

        explosion.CreateDefaultHitExplosionAtBone(self, 'Right_Leg_B01', 1.0)
        explosion.CreateDefaultHitExplosionAtBone(self, 'Right_Leg_B02', 1.0)
        explosion.CreateDefaultHitExplosionAtBone(self, 'Left_Leg_B01', 1.0)
        explosion.CreateDefaultHitExplosionAtBone(self, 'Left_Leg_B02', 1.0)
        WaitTicks(38)

        explosion.CreateDefaultHitExplosionAtBone(self, 'Torso', 5.0)
        explosion.CreateDefaultHitExplosionAtBone(self, 'Left_Arm_B02', 1.0)
        explosion.CreateDefaultHitExplosionAtBone(self, 'Right_Arm_B01', 1.0)
        if self.DeathAnimManip then
            WaitFor(self.DeathAnimManip)
        end

        -- only apply death damage when the unit is sufficiently build
        local FractionThreshold = bp.General.FractionThreshold or 0.5
        if self:GetFractionComplete() >= FractionThreshold then
            for _, weapon in bp.Weapon do
                if weapon.Label == 'CollossusDeath' then
                    -- move the death damage away from its feet towards where the colossus will fall
                    local position = Utilities.TranslateInXZDirection(self:GetPosition(), self:GetOrientation(), 5)
                    DamageArea(self, position, weapon.DamageRadius, weapon.Damage,
                            weapon.DamageType, weapon.DamageFriendly)
                    break
                end
            end
        end

        self:DestroyAllDamageEffects()
        self:CreateWreckage(overkillRatio)

        -- CURRENTLY DISABLED UNTIL DESTRUCTION
        -- Create destruction debris out of the mesh, currently these projectiles look like crap,
        -- since projectile rotation and terrain collision doesn't work that great. These are left in
        -- hopes that this will look better in the future.. =)
        if self.ShowUnitDestructionDebris and overkillRatio then
            if overkillRatio <= 1 then
                self:CreateUnitDestructionDebris(true, true, false)
            elseif overkillRatio <= 2 then
                self:CreateUnitDestructionDebris(true, true, false)
            elseif overkillRatio <= 3 then
                self:CreateUnitDestructionDebris(true, true, true)
                self:CreateUnitDestructionDebris(true, true, true)
            else
                self:CreateUnitDestructionDebris(true, true, true)
            end
        end
        self:Destroy()
    end,
}
TypeClass = UAL0401
