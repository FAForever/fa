-----------------------------------
-- Author(s):  Mikko Tyster
-- Summary  :  Cybran T3 Mobile AA
-- Copyright © 2008 Blade Braver!
-----------------------------------
local CWalkingLandUnit = import("/lua/cybranunits.lua").CWalkingLandUnit
local CybranWeaponsFile = import("/lua/cybranweapons.lua")
local CAANanoDartWeapon = CybranWeaponsFile.CAANanoDartWeapon
local TargetingLaser = import("/lua/kirvesweapons.lua").TargetingLaser
local Effects = import("/lua/effecttemplates.lua")

--- Hands over from the AA gun to the ground gun, which is disabled while the AA gun has a target
---@param unit DRLK001
local function EnableGroundGun(unit)
    if unit.Dead or unit:GetWeaponByLabel('GroundGun').AimControlEnabled ~= false then
        return
    end

    -- copy over heading / pitch from aa gun to ground gun
    local aa = unit:GetWeaponManipulatorByLabel('AAGun') --[[@as moho.AimManipulator]]
    local ground = unit:GetWeaponManipulatorByLabel('GroundGun') --[[@as moho.AimManipulator]]
    ground:SetHeadingPitch(aa:GetHeadingPitch())

    -- reset heading / pitch of aa gun to prevent twitching
    aa:SetHeadingPitch(0, 0)

    unit:SetWeaponEnabledByLabel('GroundGun', true)
end

---@class DRLK001 : CWalkingLandUnit
DRLK001 = ClassUnit(CWalkingLandUnit) {
    Weapons = {
        TargetPainter = ClassWeapon(TargetingLaser) {
            FxMuzzleFlash = {'/effects/emitters/particle_cannon_muzzle_02_emit.bp'}, 
        },

	    AAGun = ClassWeapon(CAANanoDartWeapon) {
            IdleState = State (CAANanoDartWeapon.IdleState) {
                Main = function(self)
                    -- `OnLostTarget` below is not called when the target is lost during the reload
                    EnableGroundGun(self.unit)
                    CAANanoDartWeapon.IdleState.Main(self)
                end,

                OnGotTarget = function(self)
                    CAANanoDartWeapon.IdleState.OnGotTarget(self)

                    -- copy over heading / pitch from ground gun to aa gun
                    local unit = self.unit
                    local aa = unit:GetWeaponManipulatorByLabel('AAGun') --[[@as moho.AimManipulator]]
                    local ground = unit:GetWeaponManipulatorByLabel('GroundGun') --[[@as moho.AimManipulator]]
                    aa:SetHeadingPitch(ground:GetHeadingPitch())

                    unit:SetWeaponEnabledByLabel('GroundGun', false)
                end,
            },

            OnLostTarget = function(self)
                CAANanoDartWeapon.OnLostTarget(self)
                EnableGroundGun(self.unit)
            end,
        },
        GroundGun = ClassWeapon(CAANanoDartWeapon) {},
    },
}
TypeClass = DRLK001