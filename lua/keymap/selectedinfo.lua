---@alias RolloverUnitInfo RolloverInfo | RolloverInfoSpotted | RolloverInfoUnspotted

--- Fields of every rollover table
---@class RolloverInfoBase
---@field armyIndex number # 0-based
---@field teamColor string # hex color with alpha

--- Rollover of a focus army unit
---@class RolloverInfo : RolloverInfoBase, EconData, MissileInfo
---@field blueprintId BlueprintId
---@field customName? string
---@field entityId string
---@field fuelRatio number | -1
---@field health number
---@field kills number
---@field maxHealth number
---@field shieldRatio number
---@field userUnit UserUnit
---@field workProgress number
---@field focus?
---| RolloverUnitInfo # Building/repairing a unit in our army
---| RolloverFocusTargetInfo # Attacking a unit
---@field focusProp? RolloverFocusPropInfo # Reclaiming a prop
---@field focusUpgrade? RolloverUnitInfo # Unit we're upgrading to
---@field guarded? RolloverUnitInfo # Unit in our army that we're guarding, set while not doing anything else

--- Rollover of another army's unit the focus army has spotted
---@class RolloverInfoSpotted : RolloverInfoBase
---@field blueprintId BlueprintId
---@field customName? string
---@field energyConsumed -1
---@field energyProduced -1
---@field energyRequested 0
---@field fuelRatio -1
---@field health? number # nil when the unit isn't in line of sight now
---@field kills 0
---@field massConsumed -1
---@field massProduced -1
---@field massRequested 0
---@field maxHealth? number # nil when the unit isn't in line of sight now
---@field nukeSiloBuildCount 0
---@field nukeSiloMaxStorageCount 0
---@field nukeSiloStorageCount 0
---@field shieldRatio -1
---@field tacticalSiloBuildCount 0
---@field tacticalSiloMaxStorageCount 0
---@field tacticalSiloStorageCount 0
---@field workProgress -1

--- Rollover of another army's unit focus army has never spotted (radar blip)
---@class RolloverInfoUnspotted : RolloverInfoBase
---@field blueprintId "unknown"

---@class RolloverFocusTargetInfo
---@field blueprintId BlueprintId | "unknown" # "unknown" until spotted
---@field health? number # nil until spotted
---@field maxHealth? number # nil until spotted

---@class RolloverFocusPropInfo
---@field blueprintId BlueprintId | "unknown" # "unknown" when the prop has no blueprint
---@field fractionComplete number

--- Gets rollover information for the given unit. 
--- This replicates `GetRolloverInfo` but for any unit.
---@param unit UserUnit
---@param skipFocus boolean # Skips recursively gathering information for unit's focused unit
---@return RolloverInfo
function GetUnitRolloverInfo(unit, skipFocus)
    local info = {}

    info.blueprintId = unit:GetBlueprint().BlueprintId

    local econData = unit:GetEconData()

    info.energyConsumed = econData["energyConsumed"]
    info.energyProduced = econData["energyProduced"]
    info.energyRequested = econData["energyRequested"]
    info.massConsumed = econData["massConsumed"]
    info.massProduced = econData["massProduced"]
    info.massRequested = econData["massRequested"]

    info.entityId = unit:GetEntityId()

    info.maxHealth = unit:GetMaxHealth()
    info.health = unit:GetHealth()
    info.fuelRatio = unit:GetFuelRatio()
    info.shieldRatio = unit:GetShieldRatio()
    info.workProgress = unit:GetWorkProgress()

    local focus = unit:GetFocus()
    if focus and not skipFocus then
        local visited = { [unit:GetEntityId()] = true }
        local focusingInfo = info
        while focus do
            local id = focus:GetEntityId()
            if visited[id] then
                info.focus.focus = nil
                break
            end
            visited[id] = true
            local focusInfo = GetUnitRolloverInfo(focus, true)
            focusingInfo.focus = focusInfo
            focusingInfo = focusInfo
            focus = focus:GetFocus()
        end
    end

    local killStat = unit:GetStat('KILLS')
    info.kills = killStat.Value

    local missileInfo = unit:GetMissileInfo()
    info.nukeSiloBuildCount = missileInfo.nukeSiloBuildCount
    info.nukeSiloMaxStorageCount = missileInfo.nukeSiloMaxStorageCount
    info.nukeSiloStorageCount = missileInfo.nukeSiloStorageCount
    info.tacticalSiloBuildCount = missileInfo.tacticalSiloBuildCount
    info.tacticalSiloMaxStorageCount = missileInfo.tacticalSiloMaxStorageCount
    info.tacticalSiloStorageCount = missileInfo.tacticalSiloStorageCount

    info.customName = unit:GetCustomName(unit)
    info.userUnit = unit
    info.armyIndex = unit:GetArmy() - 1

    return info
end

--#region Backwards compatibility
local Prefs = import("/lua/user/prefs.lua")
local options = Prefs.GetFromCurrentProfile('options')

local selectionOverlay = {
    key = 'selection',
    Label = "<LOC map_options_0006>Selection",
    Pref = 'range_RenderSelected',
    Type = 3,
    Tooltip = "overlay_selection",
}
--#endregion
