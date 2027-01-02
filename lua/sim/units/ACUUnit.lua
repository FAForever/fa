local CommandUnit = import("/lua/sim/units/commandunit.lua").CommandUnit

---@class ACUUnit : CommandUnit
---@field LastTickDamaged? number
---@field WeaponEnabled table<string, boolean> # Tracks enabled state of weapons so that it is restored correctly after stopping engineering actions
ACUUnit = ClassUnit(CommandUnit) {
    -- The "commander under attack" warnings.
    ---@param self ACUUnit
    ---@param bpShield UnitBlueprintDefenseShield
    CreateShield = function(self, bpShield)
        CommandUnit.CreateShield(self, bpShield)

        local aiBrain = self:GetAIBrain()

        -- Mutate the OnDamage function for this one very special shield.
        local oldApplyDamage = self.MyShield.ApplyDamage
        self.MyShield.ApplyDamage = function(...)
            ---@diagnostic disable-next-line: param-type-mismatch
            oldApplyDamage(unpack(arg))
            aiBrain:OnPlayCommanderUnderAttackVO()
        end
    end,

    ---@param self ACUUnit
    ---@param enh Enhancement
    CreateEnhancement = function(self, enh)
        CommandUnit.CreateEnhancement(self, enh)

        -- Enhancements recreated after a transfer (see `TransferUnitsOwnership`) were not just completed
        local recreateThread = self.OnStopBeingBuiltEnhancementsThread
        if not recreateThread or CurrentThread() ~= recreateThread then
            self:SendNotifyMessage('completed', enh)
        end
        self:SetImmobile(false)
    end,

    ---@param self ACUUnit
    ---@param work Enhancement
    ---@return boolean
    OnWorkBegin = function(self, work)
        local legalWork = CommandUnit.OnWorkBegin(self, work)
        if not legalWork then return false end

        self:SendNotifyMessage('started', work)

        -- No need to do it for AI
        self:SetImmobile(true)
        return true
    end,

    ---@param self ACUUnit
    ---@param work Enhancement
    OnWorkFail = function(self, work)
        self:SendNotifyMessage('cancelled', work)
        self:SetImmobile(false)

        CommandUnit.OnWorkFail(self, work)
    end,

    ---@param self ACUUnit
    ---@param builder Unit
    ---@param layer Layer
    OnStopBeingBuilt = function(self, builder, layer)
        CommandUnit.OnStopBeingBuilt(self, builder, layer)
        ArmyBrains[self.Army]:SetUnitStat(self.UnitId, "lowest_health", self:GetHealth())
        self.WeaponEnabled = {}
    end,

    ---@param self ACUUnit
    ---@param instigator Unit
    ---@param amount number
    ---@param vector Vector
    ---@param damageType DamageType
    OnDamage = function(self, instigator, amount, vector, damageType)
        if self.CanTakeDamage and damageType ~= "TreeForce" and damageType ~= "TreeFire" then
            self.LastTickDamaged = GetGameTick()
        end

        CommandUnit.OnDamage(self, instigator, amount, vector, damageType)
    end,

    ---@param self ACUUnit
    ---@param instigator Unit
    ---@param amount number
    ---@param vector Vector
    ---@param damageType DamageType
    DoTakeDamage = function(self, instigator, amount, vector, damageType)
        -- Handle incoming OC damage
        if damageType == 'Overcharge' then
            local wep = instigator:GetWeaponByLabel('OverCharge')
            amount = wep.Blueprint.Overcharge.commandDamage
        end

        CommandUnit.DoTakeDamage(self, instigator, amount, vector, damageType)
        local aiBrain = self:GetAIBrain()
        if aiBrain then
            aiBrain:OnPlayCommanderUnderAttackVO()
        end

        if self:GetHealth() < ArmyBrains[self.Army]:GetUnitStat(self.UnitId, "lowest_health") then
            ArmyBrains[self.Army]:SetUnitStat(self.UnitId, "lowest_health", self:GetHealth())
        end
    end,

    ---@param self ACUUnit
    ---@param instigator Unit | Projectile
    ---@param type DamageType
    ---@param overkillRatio number
    OnKilled = function(self, instigator, type, overkillRatio)
        CommandUnit.OnKilled(self, instigator, type, overkillRatio)

        -- If there is a killer, and it's not me
        if instigator and instigator.Army ~= self.Army then
            Sync.EnforceRating = true
            WARN("ACU kill detected. Time requirement for rating games will now be removed.")

            -- If we are teamkilled, filter out death explostions of allied units that were not coused by player's self destruct order
            -- Damage types:
            --     'DeathExplosion' - when normal unit is killed
            --     'Nuke' - when Paragon is killed
            --     'Deathnuke' - when ACU is killed
            if IsAlly(self.Army, instigator.Army)
                and not (type == 'DeathExplosion' or type == 'Nuke' or type == 'Deathnuke')
            then
                WARN('Teamkill detected')
                Sync.Teamkill = { killTime = GetGameTimeSeconds(), instigator = instigator.Army, victim = self.Army }
            end

            -- Provides ACU kill info to UI mods (ex: Supreme Score Board)
            ---@class Sync.Event.ACUDestroyed
            local acuDestroyedEvent = {
                Timestamp = GetGameTimeSeconds(),
                InstigatorArmy = instigator.Army,
                KilledArmy = self.Army
            }

            local sync = Sync
            local events = sync.Events
            if not events then
                sync.Events = { ACUDestroyed = { acuDestroyedEvent } }
            else
                local acuDestroyed = events.ACUDestroyed
                if not acuDestroyed then
                    events.ACUDestroyed = { acuDestroyedEvent }
                else
                    table.insert(acuDestroyed, acuDestroyedEvent)
                end
            end
        end
        self.Brain.CommanderKilledBy = (instigator or self).Army
        self.Brain.CommanderKilledTick = GetGameTick()
    end,

    ---@param self ACUUnit
    ResetRightArm = function(self)
        CommandUnit.ResetRightArm(self)

        self:SetWeaponEnabledByLabel('OverCharge', false)
        self:SetWeaponEnabledByLabel('AutoOverCharge', false)

        -- Ugly hack to re-initialise auto-OC once a task finishes
        local wep = self:GetWeaponByLabel('AutoOverCharge') --[[@as OverchargeWeapon]]
        wep:SetAutoOvercharge(wep.AutoMode)
    end,

    ---@param self ACUUnit
    OnPrepareArmToBuild = function(self)
        CommandUnit.OnPrepareArmToBuild(self)
        self:SetWeaponEnabledByLabel('OverCharge', false)
        self:SetWeaponEnabledByLabel('AutoOverCharge', false)
    end,

    ---@param self ACUUnit
    GiveInitialResources = function(self)
        WaitTicks(1)
        local bp = self.Blueprint
        local aiBrain = self:GetAIBrain()
        aiBrain:GiveResource('ENERGY', bp.Economy.StorageEnergy)
        aiBrain:GiveResource('MASS', bp.Economy.StorageMass)
    end,

    --- Turns the installed upgrade weapons off or back on, without changing what `self.WeaponEnabled` records.
    --- Manually fired weapons such as missile launchers are left alone: they only fire when ordered to, and an
    --- order that stops a build looks for an enabled weapon in the same tick
    ---@param self ACUUnit
    ---@param enable boolean
    SetUpgradeWeaponsEnabled = function(self, enable)
        for label, enabled in self.WeaponEnabled do
            if enabled and not self.WeaponInstances[label].Blueprint.ManualFire then
                self:SetWeaponEnabledByLabel(label, enable, true)
            end
        end
    end,

    --- Store weapon status on upgrade. Ignore default and OC, which are dealt with elsewhere
    ---
    --- Unless lockOut specified, updates the 'Permanent record' of whether a weapon is enabled. With it specified,
    --- the changing of the weapon on/off state is more... temporary. For example, when building something.
    ---@param self ACUUnit
    ---@param label string
    ---@param enable boolean
    ---@param lockOut? boolean # If enabled, weapon's state won't be remembered for later restoration in `self.WeaponEnabled`
    SetWeaponEnabledByLabel = function(self, label, enable, lockOut)
        CommandUnit.SetWeaponEnabledByLabel(self, label, enable)

        if label ~= self.rightGunLabel and label ~= 'OverCharge' and label ~= 'AutoOverCharge' and not lockOut then
            self.WeaponEnabled[label] = enable
        end
    end,

    ---@param self ACUUnit
    ---@param unitBeingBuilt Unit
    ---@param order string
    OnStartBuild = function(self, unitBeingBuilt, order)
        CommandUnit.OnStartBuild(self, unitBeingBuilt, order)

        -- Upgrade weapons don't fire while building
        self:SetUpgradeWeaponsEnabled(false)
    end,

    --- The engine runs this whenever a build or repair that started ends, whether it finished, was
    --- cancelled, or lost its target, unless the unit died
    ---@param self ACUUnit
    ---@param unitBeingBuilt Unit
    ---@param order string
    OnStopBuild = function(self, unitBeingBuilt, order)
        CommandUnit.OnStopBuild(self, unitBeingBuilt, order)
        self:SetUpgradeWeaponsEnabled(true)
    end,
}
