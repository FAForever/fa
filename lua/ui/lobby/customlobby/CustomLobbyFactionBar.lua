--******************************************************************************************************
--** Copyright (c) 2026 FAForever
--**
--** Permission is hereby granted, free of charge, to any person obtaining a copy
--** of this software and associated documentation files (the "Software"), to deal
--** in the Software without restriction, including without limitation the rights
--** to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
--** copies of the Software, and to permit persons to whom the Software is
--** furnished to do so, subject to the following conditions:
--**
--** The above copyright notice and this permission notice shall be included in all
--** copies or substantial portions of the Software.
--**
--** THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
--** IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
--** FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
--** AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
--** LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
--** OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
--** SOFTWARE.
--******************************************************************************************************

-- The row of faction emblems in the header: the picked ones are large and lit. A click adds or
-- removes a faction, a right-click picks it alone. With several picked one of them is drawn at launch,
-- so all four together are plain random; the last one can't be removed. Greyed while we are ready or
-- have no seat, since the pick can't change then.
--
-- This is the only place to pick them; the seats just show the pick (the host picks an AI's at its seat).
-- A faction that the map doesn't allow at our start position is faint and can't be picked.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Factions = import("/lua/factions.lua").Factions
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyOwnSeat = import("/lua/ui/lobby/customlobby/customlobbyownseat.lua")
local CustomLobbyRules = import("/lua/ui/lobby/customlobby/customlobbyrules.lua")
local CustomLobbyScenarioDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyscenarioderivedmodel.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor

--- The unscaled size of the bar and of its emblems. The art of a picked emblem has a wide margin.
Width = 4 * 56
Height = 48
local CellWidth = 56
local IdleSize = 24
local PickedSize = 48
local IdleAlpha = 0.5
local ForbiddenAlpha = 0.15

---@class UICustomLobbyFactionEmblem : Group
---@field Icon Bitmap
---@field Hit Bitmap
---@field Key string
---@field Picked boolean
---@field Allowed boolean      # whether the map allows it at our start position
---@field Hovered boolean

---@class UICustomLobbyFactionBar : Group
---@field Trash TrashBag
---@field Emblems UICustomLobbyFactionEmblem[]    # one per faction
---@field Editable boolean
---@field Seat LazyVar
---@field SeatObserver LazyVar
local CustomLobbyFactionBar = Class(Group) {

    ---@param self UICustomLobbyFactionBar
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyFactionBar")
        self.Trash = TrashBag()
        self.Editable = false

        self.Emblems = {}
        for index = 1, CustomLobbyLaunchModel.RealFactionCount do
            self.Emblems[index] = self:CreateEmblem(Factions[index].Key, index)
        end

        -- reads our seat and the readiness, both model LazyVars
        self.Seat = self.Trash:Add(LazyVarCreate(false))
        self.Seat:Set(function()
            local slot, player = CustomLobbyOwnSeat.Get()
            local scenario = CustomLobbyScenarioDerivedModel.GetScenarioVar()()
            return {
                Player = player or false,
                Allowed = player and CustomLobbyRules.AllowedFactions(scenario and scenario.Info, player.StartSpot or slot) or false,
            }
        end)
    end,

    ---@param self UICustomLobbyFactionBar
    __post_init = function(self)
        for index, emblem in ipairs(self.Emblems) do
            Layouter(emblem):AtLeftIn(self, (index - 1) * CellWidth):AtTopIn(self):Width(CellWidth):Height(Height):End()
            Layouter(emblem.Hit):Fill(emblem):End()
        end
        self.SeatObserver = self.Trash:Add(LazyVarDerive(self.Seat, function(seatLazy)
            local seat = seatLazy()
            self:Render(seat.Player, seat.Allowed)
        end))
    end,

    --- Builds the emblem of the faction with this index.
    ---@param self UICustomLobbyFactionBar
    ---@param key string
    ---@param faction number
    ---@return UICustomLobbyFactionEmblem
    CreateEmblem = function(self, key, faction)
        local emblem = Group(self, "CustomLobbyFactionEmblem") --[[@as UICustomLobbyFactionEmblem]]
        emblem.Key = key
        emblem.Picked = false
        emblem.Allowed = true
        emblem.Hovered = false
        emblem.Icon = Bitmap(emblem)
        emblem.Icon:DisableHitTest()
        emblem.Hit = Bitmap(emblem)
        emblem.Hit:SetSolidColor('00000000')
        emblem.Hit.HandleEvent = function(_, event)
            if event.Type == 'MouseEnter' or event.Type == 'MouseExit' then
                emblem.Hovered = event.Type == 'MouseEnter'
                self:RenderEmblem(emblem)
            elseif event.Type == 'ButtonPress' or event.Type == 'ButtonDClick' then
                if not emblem.Allowed then
                    return true
                elseif event.Modifiers.Right then
                    self:PickOnly(faction)
                else
                    self:Toggle(faction)
                end
                return true
            end
            return false
        end
        Tooltip.AddControlTooltipManual(emblem.Hit, Factions[faction].DisplayName,
            "<LOC customlobby_0001>Click to add or remove this faction. With several, one of them is drawn at launch. Right-click to play only this one.")
        return emblem
    end,

    --- Whether this pick contains the faction. No pick at all counts as all of them.
    ---@param self UICustomLobbyFactionBar
    ---@param player UICustomLobbyPlayer
    ---@param faction number
    ---@return boolean
    IsPicked = function(self, player, faction)
        local picked = player.Factions
        return not picked or table.empty(picked) or table.find(picked, faction) ~= nil
    end,

    --- Adds the faction to our pick or removes it. The last one stays.
    ---@param self UICustomLobbyFactionBar
    ---@param faction number
    Toggle = function(self, faction)
        local slot, player = CustomLobbyOwnSeat.Get()
        if not (slot and self.Editable) then
            return
        end
        local factions = {}
        for index = 1, CustomLobbyLaunchModel.RealFactionCount do
            local picked = self:IsPicked(player, index)
            if index == faction then
                picked = not picked
            end
            if picked and self.Emblems[index].Allowed then
                table.insert(factions, index)
            end
        end
        if not table.empty(factions) then
            CustomLobbyController.RequestSetFactions(slot, factions)
        end
    end,

    --- Makes the faction our only pick.
    ---@param self UICustomLobbyFactionBar
    ---@param faction number
    PickOnly = function(self, faction)
        local slot = CustomLobbyOwnSeat.Get()
        if slot and self.Editable then
            CustomLobbyController.RequestSetFactions(slot, { faction })
        end
    end,

    ---@param self UICustomLobbyFactionBar
    ---@param player UICustomLobbyPlayer | false
    ---@param allowed number[] | false     # false when the map allows every faction
    Render = function(self, player, allowed)
        self.Editable = player and not player.Ready or false
        for index, emblem in ipairs(self.Emblems) do
            emblem.Allowed = not allowed or table.find(allowed, index) ~= nil
            emblem.Picked = player and emblem.Allowed and self:IsPicked(player, index) or false
            self:RenderEmblem(emblem)
        end
    end,

    ---@param self UICustomLobbyFactionBar
    ---@param emblem UICustomLobbyFactionEmblem
    RenderEmblem = function(self, emblem)
        local look = emblem.Hovered and 'over' or 'up'
        if not (self.Editable and emblem.Allowed) then
            look = 'dis'
        end
        emblem.Icon:SetTexture(UIUtil.UIFile('/factionselector/' .. emblem.Key .. (emblem.Picked and '/s_' or '/d_') .. look .. '.dds'))
        local alpha = (emblem.Picked or emblem.Hovered) and 1.0 or IdleAlpha
        emblem.Icon:SetAlpha(emblem.Allowed and alpha or ForbiddenAlpha)
        local size = emblem.Picked and PickedSize or IdleSize
        Layouter(emblem.Icon):Width(size):Height(size):AtCenterIn(emblem):End()
    end,

    ---@param self UICustomLobbyFactionBar
    OnDestroy = function(self)
        self.Trash:Destroy()
    end,
}

---@param parent Control
---@return UICustomLobbyFactionBar
Create = function(parent)
    return CustomLobbyFactionBar(parent)
end
