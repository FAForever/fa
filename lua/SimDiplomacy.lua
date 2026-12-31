
local ignoredList = {}
local offers = {}

function DiplomacyHandler(action)
    -- The engine rounds army indices down, so a request from army 1.5 would pass the check below and break the
    -- interface of the player who receives it
    if not (ArmyBrains[action.From] and ArmyBrains[action.To]) then
        return
    end

    -- prevent abuse: nobody can act for another army. Requests with locked teams are allowed on purpose,
    -- the Phantom mods use them
    if not OkayToMessWithArmy(action.From) then
        return
    end

    if action.Action == 'offer' then
        if not offers[action.From] then offers[action.From] = {} end
        if table.find(offers[action.From], action.To) then
            return
        else
            table.insert(offers[action.From], action.To)
        end
    elseif action.Action == 'accept' then
        if table.find(offers[action.To], action.From) then
            SetAlliance(action.To, action.From, 'Ally')
            table.remove(offers[action.To], table.find(offers[action.To], action.From))
        end
    elseif action.Action == 'reject' then
        if offers[action.To] then
            table.remove(offers[action.To], table.find(offers[action.To], action.From))
        end
    elseif action.Action == 'break' then
        if IsAlly(action.To, action.From) then
            SetAlliance(action.To, action.From, 'Enemy')
        end
    elseif action.Action == 'never' then
        if not ignoredList[action.From] then ignoredList[action.From] = {} end
        if not table.find(ignoredList[action.From], action.To) then
            table.insert(ignoredList[action.From], action.To)
        end
    end
    
    if GetFocusArmy() == action.To then
        if action == 'offer' and table.find(ignoredList[action.To], action.From) then
            return
        end
        SyncAction(action)
    elseif GetFocusArmy() != action.From then
        if action.Action == 'accept' or action.Action == 'break' then
            SyncAnnouncement(action)
        end
    end
end

function SyncAction(action)
    if not Sync.DiplomacyAction then Sync.DiplomacyAction = {} end
    table.insert(Sync.DiplomacyAction, action)
end

function SyncAnnouncement(announcement)
    if not Sync.DiplomacyAnnouncement then Sync.DiplomacyAnnouncement = {} end
    table.insert(Sync.DiplomacyAnnouncement, announcement)
end