--****************************************************************************
--**
--**  File     :  /data/units/XAA0305/XAA0305_script.lua
--**  Author(s):  Jessica St. Croix
--**
--**  Summary  :  Aeon AA Gunship Script
--**
--**  Copyright © 2007 Gas Powered Games, Inc.  All rights reserved.
--****************************************************************************

local AAirUnit = import("/lua/aeonunits.lua").AAirUnit
local ADFQuadLaserLightWeapon = import("/lua/aeonweapons.lua").ADFQuadLaserLightWeapon
local AAAZealot02MissileWeapon = import("/lua/aeonweapons.lua").AAAZealot02MissileWeapon

---@class XAA0305 : AAirUnit
XAA0305 = ClassUnit(AAirUnit) {
    Weapons = {
        Turret = ClassWeapon(ADFQuadLaserLightWeapon) {},
        AAGun01 = ClassWeapon(AAAZealot02MissileWeapon) {},
        AAGun02 = ClassWeapon(AAAZealot02MissileWeapon) {
            -- During an attack order the engine finds no targets for `AAGun01`, as that weapon has
            -- `AutoInitiateAttackCommand` set. Give it our target, so that both launchers fire
            ---@param self AAAZealot02MissileWeapon
            OnWeaponFired = function(self)
                AAAZealot02MissileWeapon.OnWeaponFired(self)

                local unit = self.unit
                if unit:IsUnitState('Attacking') then
                    self:TransferTarget(unit.WeaponInstances['AAGun01'])
                end
            end,
        },
    },
}

TypeClass = XAA0305