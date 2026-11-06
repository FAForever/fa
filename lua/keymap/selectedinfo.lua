--- The UI sees an enemy unit through a recon blip (entity id 0x3xxxxxxx), and its table depends on the focus army's intel:
--- - never seen (`RECON_LOSEver` unset): only `blueprintId = "unknown"`, `armyIndex` and `teamColor`
--- - seen: no `userUnit` or `entityId`. `kills` and the silo counts are 0, `energyRequested` and `massRequested` are 0,
---   the other economy values and the three ratios are -1
--- - `health` and `maxHealth` only while in line of sight (`RECON_LOSNow`)
---@class RolloverInfo : EconData, MissileInfo
---@field armyIndex number # 0-based
---@field blueprintId string
---@field customName? string
---@field entityId? string
---@field focus? RolloverInfo | RolloverFocusTargetInfo # The attack target as `RolloverFocusTargetInfo`, otherwise the focus unit
---@field focusProp? RolloverFocusPropInfo # Set when the focus is a prop, such as a reclaim target
---@field focusUpgrade? RolloverInfo # The focus unit while the unit upgrades
---@field fuelRatio number
---@field guarded? RolloverInfo # Set when there is no attack target or focus
---@field health? number
---@field kills number
---@field maxHealth? number
---@field shieldRatio number
---@field teamColor string
---@field userUnit? UserUnit
---@field workProgress number

--- `blueprintId` is "unknown" when the focus army hasn't identified the target: line of sight now for mobile units, ever for others
---@class RolloverFocusTargetInfo
---@field blueprintId string
---@field health? number
---@field maxHealth? number

---@class RolloverFocusPropInfo
---@field blueprintId string # "unknown" when the prop has no blueprint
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
