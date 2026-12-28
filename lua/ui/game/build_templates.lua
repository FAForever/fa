----------------------------------------------------------------------------
-- File: lua/modules/ui/game/build_templates.lua
-- Author: Ted Snook
-- Summary: Build Templates UI
-- Copyright � 2007 Gas Powered Games, Inc.  All rights reserved.
----------------------------------------------------------------------------

local Prefs = import("/lua/user/prefs.lua")
local UIUtil = import("/lua/ui/uiutil.lua")
local TemplateUtils = import('/lua/ui/templateutils.lua')

---@type UIBuildTemplateData[]
local templates = Prefs.GetFromCurrentProfile('build_templates') or {}

---@param template UIBuildTemplate
---@return string
function GetInitialName(template)
    for _, entry in template do
        if type(entry) ~= 'table' then continue end
        return (string.gsub(__blueprints[entry[1]].Description, '^<[^>]*>', '')) -- removes <LOC xyz_desc> from name
    end
end

---@param template UIBuildTemplate
---@return 'default' | UnitId
function GetInitialIcon(template)
    for _, entry in template do
        if type(entry) == 'table' and UIUtil.UIFile('/icons/units/' .. entry[1] .. '_icon.dds' --[[@as FileName]], true) then
            return entry[1] -- Original or modded unit found
        end
    end
    return 'default' -- If we don't find a valid IconName; return string 'default'
end

---@param newTemplate UIBuildTemplate
function AddTemplate(newTemplate)
    table.insert(templates, {templateData = newTemplate, name = GetInitialName(newTemplate), icon = GetInitialIcon(newTemplate)})
    Prefs.SetToCurrentProfile('build_templates', templates)
end

--#region Template Module functions
-- These functions must have the same name as the ones in build_templates.lua
-- due to the implementation of construction.lua.

--- Creates a new build template and saves it.
function CreateBuildTemplate()
    GenerateBuildTemplateFromSelection()
    local template = GetActiveBuildTemplate()
    ClearBuildTemplates()
    if next(template) then
        TemplateUtils.OffsetTemplateForBuildModeBp(template)
        AddTemplate(template)
    end
end

--- Returns build templates from prefs.
---@return UIBuildTemplateData[]
function GetTemplates()
    return Prefs.GetFromCurrentProfile('build_templates')
end

--- Removes the build template with the given ID (an array index).
---@param templateID integer
function RemoveTemplate(templateID)
    table.remove(templates, templateID)
    Prefs.SetToCurrentProfile('build_templates', templates)
end

--- Renames the build template with the given ID (an array index).
---@param templateID integer
---@param name string
function RenameTemplate(templateID, name)
    templates[templateID].name = name
    Prefs.SetToCurrentProfile('build_templates', templates)
end

--- Removes the build template with the given ID (an array index).
---@param templateID integer
---@param iconPath FileName
function SetTemplateIcon(templateID, iconPath)
    templates[templateID].icon = iconPath
    Prefs.SetToCurrentProfile('build_templates', templates)
end

--- Shares to another army the build template with the given ID (an array index).
---@param templateID integer
---@param armyIndex integer
function SendTemplate(templateID, armyIndex)
    armyIndex = armyIndex
    if table.getn(templates[templateID].templateData) > 22 then
        UIUtil.QuickDialog(GetFrame(0), "<LOC build_templates_0000>You may only send build templates with 20 or less buildings.",
            "<LOC _Ok>", nil, nil, nil, nil, nil, true,  {worldCover = true, enterButton = 1, escapeButton = 1})
        return
    end

    -- messages are sent to clients, which are numbered differently as soon as there are AIs
    local armiesOfClients = import("/lua/ui/game/clientutils.lua").GetArmiesOfClients()
    local client = table.find(armiesOfClients, armyIndex)
    if client then
        SessionSendChatMessage(client, {Template = true, data = templates[templateID].templateData})
    end
end

--- Sets a hotkey for the build template with the given ID (an array index).
--- 
--- Returns false if the hotkey is already in use by another build template.
---@param templateID integer
---@param key Keycode
function SetTemplateKey(templateID, key)
    for i, template in templates do
        if i ~= templateID and template.key == key then
            return false
        end
    end
    templates[templateID].key = key
    Prefs.SetToCurrentProfile('build_templates', templates)
    return true
end

--- Removes the hotkey for the build template with the given ID (an array index).
---@param templateID integer
function ClearTemplateKey(templateID)
    templates[templateID].key = nil
    Prefs.SetToCurrentProfile('build_templates', templates)
end
--#endregion

--- Registered chat function for receiving templates from SendTemplate
---@param sender string
---@param msg table
function ReceiveTemplate(sender, msg)
    if Prefs.GetOption('accept_build_templates') ~= 'yes' then return end
    local tab = import("/lua/ui/game/construction.lua").GetTabByID('templates')
    if tab then
        import("/lua/ui/game/announcement.lua").CreateAnnouncement(LOC('<LOC template_0000>Build Template Received'), tab, LOCF('<LOC template_0001>From %s', sender))
    end
    AddTemplate(msg.data)
end

--- Called in `gamemain.lua` `CreateUI`
function Init()
    import("/lua/ui/game/gamemain.lua").RegisterChatFunc(ReceiveTemplate, 'Template')
end


--#region Backwards compatibility
local TemplateAxisOffset = TemplateUtils.GetTemplateAlignmentAxisOffsetForBp
--#endregion
