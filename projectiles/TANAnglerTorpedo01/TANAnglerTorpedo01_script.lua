local TTorpedoShipProjectile = import("/lua/terranprojectiles.lua").TTorpedoShipProjectile

--- Terran Anti Air Missile
---@class TANAnglerTorpedo01: TTorpedoShipProjectile
TANAnglerTorpedo01 = ClassProjectile(TTorpedoShipProjectile) {

    ---@param self TANAnglerTorpedo01
    OnEnterWater = function(self)
        TTorpedoShipProjectile.OnEnterWater(self)

        -- A torpedo launched away from its target turns around in the vertical plane. Take out the
        -- speed that it has from falling, or else it strikes the bottom of shallow water
        local vx, _, vz = self:GetVelocity()
        self:SetVelocity(10 * vx, 0, 10 * vz) -- from per tick to per second
    end,
}
TypeClass = TANAnglerTorpedo01