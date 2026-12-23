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

-- The row of faction emblems in the header: the picked ones are lit, a click picks that faction, a
-- Ctrl-click adds or removes it (several mean random among them), the last emblem stands for all of
-- them. Greyed while we are ready or have no seat, since the pick can't change then.
--
-- The slot's faction picker does the same for any seat; this is the shortcut for the own one.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Factions = import("/lua/factions.lua").Factions
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbyOwnSeat = import("/lua/ui/lobby/customlobby/customlobbyownseat.lua")

local LazyVarCreate = import("/lua/lazyvar.lua").Create
local LazyVarDerive = import("/lua/lazyvar.lua").Derive

local Layouter = LayoutHelpers.ReusedLayoutFor

--- The unscaled size of the bar and of its emblems. The art of a picked emblem has a wide margin.
Width = 5 * 48
Height = 48
local CellWidth = 48
local IdleSize = 24
local PickedSize = 60

---@class UICustomLobbyFactionEmblem : Group
---@field Icon Bitmap
---@field Hit Bitmap
---@field Key string
---@field Picked boolean
---@field Hovered boolean

---@class UICustomLobbyFactionBar : Group
---@field Trash TrashBag
---@field Emblems UICustomLobbyFactionEmblem[]    # one per faction, then the one for random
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
        table.insert(self.Emblems, self:CreateEmblem('random', false))

        -- reads our seat and the readiness, both model LazyVars
        self.Seat = self.Trash:Add(LazyVarCreate(false))
        self.Seat:Set(function()
            local _, player = CustomLobbyOwnSeat.Get()
            return player or false
        end)
    end,

    ---@param self UICustomLobbyFactionBar
    __post_init = function(self)
        for index, emblem in ipairs(self.Emblems) do
            Layouter(emblem):AtLeftIn(self, (index - 1) * CellWidth):AtTopIn(self):Width(CellWidth):Height(Height):End()
            Layouter(emblem.Hit):Fill(emblem):End()
        end
        self.SeatObserver = self.Trash:Add(LazyVarDerive(self.Seat, function(seatLazy)
            self:Render(seatLazy())
        end))
    end,

    --- Builds one emblem. `faction` is its index, or false for random.
    ---@param self UICustomLobbyFactionBar
    ---@param key string
    ---@param faction number | false
    ---@return UICustomLobbyFactionEmblem
    CreateEmblem = function(self, key, faction)
        local emblem = Group(self, "CustomLobbyFactionEmblem") --[[@as UICustomLobbyFactionEmblem]]
        emblem.Key = key
        emblem.Picked = false
        emblem.Hovered = false
        emblem.Icon = Bitmap(emblem)
        emblem.Icon:DisableHitTest()
        emblem.Hit = Bitmap(emblem)
        emblem.Hit:SetSolidColor('00000000')
        emblem.Hit.HandleEvent = function(_, event)
            if event.Type == 'MouseEnter' or event.Type == 'MouseExit' then
                emblem.Hovered = event.Type == 'MouseEnter'
                self:RenderEmblem(emblem)
            elseif event.Type == 'ButtonPress' and event.Modifiers.Left then
                self:Pick(faction, event.Modifiers.Ctrl)
                return true
            end
            return false
        end
        Tooltip.AddControlTooltipManual(emblem.Hit, faction and Factions[faction].DisplayName or "<LOC lobui_0090>Random",
            faction and "Click to play this faction. Ctrl-click to add or remove it: with several, one of them is drawn at launch."
            or "Any faction, drawn at launch.")
        return emblem
    end,

    --- Picks a faction (false = all of them); with `add` it joins or leaves the current pick.
    ---@param self UICustomLobbyFactionBar
    ---@param faction number | false
    ---@param add boolean | nil
    Pick = function(self, faction, add)
        local slot, player = CustomLobbyOwnSeat.Get()
        if not (slot and self.Editable) then
            return
        end
        local factions = {}
        if not faction then
            for index = 1, CustomLobbyLaunchModel.RealFactionCount do
                table.insert(factions, index)
            end
        elseif add then
            for _, index in player.Factions or {} do
                if index ~= faction then
                    table.insert(factions, index)
                end
            end
            if table.getn(factions) == table.getn(player.Factions or {}) then
                table.insert(factions, faction)
            end
            if table.empty(factions) then
                return
            end
            table.sort(factions)
        else
            factions[1] = faction
        end
        CustomLobbyController.RequestSetFactions(slot, factions)
    end,

    ---@param self UICustomLobbyFactionBar
    ---@param player UICustomLobbyPlayer | false
    Render = function(self, player)
        self.Editable = player and not player.Ready or false
        local picked = player and player.Factions or {}
        local all = table.getn(picked) == 0 or table.getn(picked) >= CustomLobbyLaunchModel.RealFactionCount
        for index, emblem in ipairs(self.Emblems) do
            if index > CustomLobbyLaunchModel.RealFactionCount then
                emblem.Picked = player and all or false
            else
                emblem.Picked = not all and table.find(picked, index) and true or false
            end
            self:RenderEmblem(emblem)
        end
    end,

    ---@param self UICustomLobbyFactionBar
    ---@param emblem UICustomLobbyFactionEmblem
    RenderEmblem = function(self, emblem)
        local look = emblem.Hovered and 'over' or 'up'
        if not self.Editable then
            look = 'dis'
        end
        emblem.Icon:SetTexture(UIUtil.UIFile('/factionselector/' .. emblem.Key .. (emblem.Picked and '/s_' or '/d_') .. look .. '.dds'))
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
