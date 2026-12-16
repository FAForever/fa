------------------------------------------------------------------------------
-- File :  /cdimage/units/DAA0206/DAA0206_script.lua
-- Author(s): Dru Staltman, Eric Williamson, Gordon Duclos, Greg Kohne
-- Summary : Aeon Guided Missile Script
-- Copyright © 2007 Gas Powered Games, Inc.  All rights reserved.
------------------------------------------------------------------------------

local AAirUnit = import("/lua/aeonunits.lua").AAirUnit
local DefaultProjectileWeapon = import("/lua/sim/defaultweapons.lua").DefaultProjectileWeapon

---@class DAA0206SuicideWeapon : DefaultProjectileWeapon
---@field CanFireOnOrder boolean # set by `DAA0206.DisableWeaponThread` from the Mercy's current order
local SuicideWeapon = ClassWeapon(DefaultProjectileWeapon) {
    CanFireOnOrder = false,

    --- Keeps the weapon disabled while the Mercy's order doesn't allow it to fire, whichever
    --- code tries to enable it, such as undocking from air staging or a unit transfer
    ---@param self DAA0206SuicideWeapon
    ---@param enable boolean
    SetEnabled = function(self, enable)
        if enable and not self.CanFireOnOrder then
            return
        end
        DefaultProjectileWeapon.SetEnabled(self, enable)
    end,
}

---@class DAA0206 : AAirUnit
DAA0206 = ClassUnit(AAirUnit) {
    Weapons = {
        Suicide = SuicideWeapon,
    },

    ---@param self DAA0206
    OnCreate = function(self)
        AAirUnit.OnCreate(self)
        self:StartDisableWeaponThread()
    end,
    
    --- Starts a thread to make us only attack targets when on patrol/attack-move
    --- or attack orders
    --- @param self DAA0206
    StartDisableWeaponThread = function(self)
        local weapon = self:GetWeaponByLabel('Suicide')
        if weapon then
            -- weapons start enabled, and the thread only calls `SetEnabled` when the order changes
            weapon:SetEnabled(false)
            self.Trash:Add(ForkThread(self.DisableWeaponThread, self, weapon))
        end
    end,

    ---@param self DAA0206
    ---@param weapon DAA0206SuicideWeapon
    DisableWeaponThread = function(self, weapon)
        while not self.Dead do
            -- only let weapon fire when it makes sense
            local enable =
                -- we're trying to attack
                self:IsUnitState('Attacking')
                or self:IsUnitState('Patrolling')
                or self:IsUnitState('Guarding')
                -- engineer trying to take us
                or self:IsUnitState('BeingCaptured')
                or self:IsUnitState('BeingReclaimed')

            -- `SetEnabled(true)` wakes the fire task at once, so only call it when the order changes
            if enable ~= weapon.CanFireOnOrder then
                weapon.CanFireOnOrder = enable
                weapon:SetEnabled(enable)
            end

            -- check every tick: an attack order given close to the target must enable the
            -- weapon before the Mercy flies past it
            WaitTicks(1)
        end
    end,

    ---@param self DAA0206
    OnRunOutOfFuel = function(self)
        self:Kill()
    end,

    ---@param self DAA0206
    ProjectileFired = function(self)
        self:PlayUnitSound('Killed')
        self:PlayUnitSound('Destroyed')
        self:Destroy()
    end,
}
TypeClass = DAA0206

-- Kept for Mod Backwards Compatablity
local EffectTemplate = import('/lua/effecttemplates.lua')
local EffectUtils = import('/lua/effectutilities.lua')
local VisionMarker = import("/lua/sim/vizmarker.lua").VisionMarkerOpti
