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

-- A ping on a pill whose colour says how someone is connected: green to everyone, amber while a connection is being made
-- or is slow, red when one can't be made. Hovering names the players between whom. The seats, the observers and the
-- cells of the connections dialog use it; the owner sizes it.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local CustomLobbyBox = import("/lua/ui/lobby/customlobby/customlobbybox.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

--- The height that goes with a line of text.
Height = 16

---@type table<UICustomLobbyLinkState, string>
local Looks = { good = 'pill_good', slow = 'pill_warn', connecting = 'pill_warn', failed = 'pill_bad' }

--- The colour of a state, also for signs that aren't pills.
---@type table<UICustomLobbyLinkState, LazyVar<Color>>
Colors = { good = Style.Color.Positive, slow = Style.Color.Warning, connecting = Style.Color.Warning, failed = Style.Color.Negative }

---@class UICustomLobbyPingPill : Group
---@field Box UICustomLobbyBox
---@field Label Text
---@field Hit Bitmap
---@field Shown boolean
---@field Describe? fun(): string, string       # title and text of the tooltip
---@field OnPress? fun(event: KeyEvent)         # a press goes through to what the pill stands on
local PingPill = Class(Group) {

    ---@param self UICustomLobbyPingPill
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbyPingPill")
        self.Shown = false
        self.Box = CustomLobbyBox.Create(self, Looks.good)
        self.Label = UIUtil.CreateText(self, "", Style.Size.Small, Style.Font.Body)
        self.Label:DisableHitTest()
        self.Hit = Bitmap(self)
        self.Hit:SetSolidColor(Style.Color.Transparent)
        self.Hit.HandleEvent = function(_, event)
            if event.Type == 'MouseEnter' then
                if self.Shown and self.Describe then
                    local title, body = self.Describe()
                    Tooltip.CreateMouseoverDisplay(self, { text = title, body = body }, 0, true)
                end
                return true
            elseif event.Type == 'MouseExit' then
                Tooltip.DestroyMouseoverDisplay()
                return true
            elseif event.Type == 'ButtonPress' and self.OnPress then
                self.OnPress(event)
                return true
            end
            return false
        end
    end,

    ---@param self UICustomLobbyPingPill
    __post_init = function(self)
        Layouter(self.Box):Fill(self):End()
        Layouter(self.Label):AtHorizontalCenterIn(self):AtVerticalCenterIn(self, Style.TextDrop):Over(self, 2):End()
        Layouter(self.Hit):Fill(self):Over(self, 3):End()
        self:Clear()
    end,

    --- Through the opacity: a grid or row shows all of its parts again when it is laid out.
    ---@param self UICustomLobbyPingPill
    ---@param shown boolean
    SetShown = function(self, shown)
        self.Shown = shown
        self.Box:SetAlpha(shown and 1.0 or 0.0, true)
        self.Label:SetAlpha(shown and 1.0 or 0.0)
    end,

    ---@param self UICustomLobbyPingPill
    Clear = function(self)
        self:SetShown(false)
    end,

    ---@param self UICustomLobbyPingPill
    ---@param state UICustomLobbyLinkState
    ---@param ping number | false
    Render = function(self, state, ping)
        self.Box:SetLook(Looks[state])
        self.Label:SetText(ping and tostring(ping) or state == 'connecting' and "..." or "-")
        self.Label:SetColor(Colors[state])
        self:SetShown(true)
    end,
}

---@param parent Control
---@return UICustomLobbyPingPill
Create = function(parent)
    return PingPill(parent)
end

-------------------------------------------------------------------------------
--#region Debugging

function __moduleinfo.OnDirty()
    ForkThread(
        function()
            WaitFrames(2)
            import(__moduleinfo.name)
        end
    )
end

--#endregion
