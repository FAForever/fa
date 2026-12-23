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

-- The slot subsystem's entry point: the "Players" header over the active *layout body*, plus the
-- shared drag coordinator. The composition root mounts this and fills its area with it.
--
-- One layout is alive at a time, picked by the AutoTeams mode: the one-column layout
-- ([onecolumn/CustomLobbyOneColumnSlots](onecolumn/CustomLobbyOneColumnSlots.lua)) for the non-team
-- modes, and the two-column team layout for the binary modes (left/right, top/bottom, even/odd).
-- (The two-column layout + the AutoTeams-driven swap land in the next step; for now it is always
-- one-column.)
--
-- This selector is the rows' **drag coordinator** (`UICustomLobbySlotCoordinator`) for *every*
-- layout, because it alone needs to hit-test across the rows and float the drag ghost — so the
-- layout bodies stay pure "build + place + reveal" and never duplicate the drag logic. Each body is
-- handed this selector as its rows' coordinator and exposes its `Rows` for the hit-test.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyRules = import("/lua/ui/lobby/customlobby/customlobbyrules.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local CustomLobbyOneColumnSlots = import("/lua/ui/lobby/customlobby/slots/onecolumn/customlobbyonecolumnslots.lua")
local CustomLobbyTwoColumnSlots = import("/lua/ui/lobby/customlobby/slots/twocolumn/customlobbytwocolumnslots.lua")

local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

local InspectIcon = '/dialogs/zoom_btn/zoom_btn_up.dds' -- /debug-only: toggle the "show control under mouse" overlay
local NoticeHeight = 20           -- as high as the heading row of either layout, which it lies over

---@alias UICustomLobbySlotsBody UICustomLobbyOneColumnSlots | UICustomLobbyTwoColumnSlots

---@class UICustomLobbySlotsInterface : Group, UICustomLobbySlotCoordinator
---@field Trash TrashBag
---@field PinCheck Checkbox                       # the host's switch for pinned seats
---@field LockLabel Text                          # "Locked" notice, visible to everyone while pinned
---@field DebugButton? UICustomLobbyToolButton      # /debug-only host UI-inspection toggle
---@field Body UICustomLobbySlotsBody | false   # the active layout body
---@field LayoutKind "one" | "two" | false      # which layout Body currently is
---@field Mounted boolean                        # true once __post_init has laid us out
---@field GameOptionsObserver LazyVar
---@field IsHostObserver LazyVar
---@field SlotsPinnedObserver LazyVar
---@field HighlightedSlot number | false         # slot currently shown as a drop target
---@field DragGhost Group | false                # floating label following the cursor mid-drag
local CustomLobbySlotsInterface = Class(Group) {

    ---@param self UICustomLobbySlotsInterface
    ---@param parent Control
    __init = function(self, parent)
        Group.__init(self, parent, "CustomLobbySlotsInterface")

        self.Trash = TrashBag()
        self.HighlightedSlot = false
        self.DragGhost = false
        self.Mounted = false
        self.Body = false
        self.LayoutKind = false

        -- lock notice in the heading row: shown to everyone while seating is pinned, so a client can see
        -- seating is host-controlled before it clicks an open slot to no effect
        self.LockLabel = UIUtil.CreateText(self, "<LOC lobui_0098>Locked", Style.Size.Small, Style.Font.Body)
        self.LockLabel:SetColor(Style.Color.Gold)
        self.LockLabel:DisableHitTest()
        self.LockLabel:Hide()
        -- the host has the switch itself in that place
        self.PinCheck = UIUtil.CreateCheckbox(self, '/CHECKBOX/', "<LOC customlobby_0017>Pin seats", true, 11)
        self.PinCheck.OnCheck = function(_, pinned) CustomLobbyController.RequestSetSlotsPinned(pinned) end
        Tooltip.AddControlTooltipManual(self.PinCheck, "<LOC customlobby_0017>Pin seats",
            "While the seats are pinned, only you can move players between them.")

        -- a UI-inspection toggle for the host, created only when the game was launched with /debug:
        -- lights the "show control under mouse" overlay so any control can be inspected by hovering it
        -- (the overlay + dump-key wiring lives in the controller, see ToggleUiInspectOverlay)
        if HasCommandLineArg('/debug') then
            self.DebugButton = Controls.CreateToolButton(self, {
                Texture = InspectIcon,
                Title = "Inspect controls",
                Body = "Toggle the 'show control under mouse' overlay, then hover any UI control to inspect it. (/debug only)",
            })
            self.DebugButton:SetActive(CustomLobbyController.IsUiInspectOverlayEnabled())
            self.DebugButton.OnPress = function()
                self.DebugButton:SetActive(CustomLobbyController.ToggleUiInspectOverlay())
            end
        end

        self.IsHostObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyLocalModel.GetSingleton().IsHost, function(isHostLazy)
                local isHost = isHostLazy()
                self:RefreshPinned()
                if self.DebugButton then
                    if isHost then
                        self.DebugButton:Show()
                    else
                        self.DebugButton:Hide()
                    end
                end
            end))

        self.SlotsPinnedObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbySessionModel.GetSingleton().SlotsPinned, function(pinnedLazy)
                pinnedLazy()
                self:RefreshPinned()
            end))

        -- the active layout body, picked by the AutoTeams mode (created now, laid out on mount)
        self:RebuildBody()

        -- a binary AutoTeams mode (left/right, top/bottom, even/odd) swaps in the two-column layout;
        -- everything else uses one column
        self.GameOptionsObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyLaunchModel.GetSingleton().GameOptions, function(lazy)
                lazy()
                self:OnAutoTeamsChanged()
            end))
    end,

    ---@param self UICustomLobbySlotsInterface
    __post_init = function(self)
        if self.DebugButton then
            Layouter(self.DebugButton):AtLeftIn(self, 240):AtTopIn(self):Width(NoticeHeight):Height(NoticeHeight):End()
        end

        self.Mounted = true
        self:LayoutBody()
    end,

    --- Shows whether the seats are pinned: the host's switch, and the notice for everyone else.
    ---@param self UICustomLobbySlotsInterface
    RefreshPinned = function(self)
        local isHost = CustomLobbyLocalModel.GetSingleton().IsHost()
        local pinned = CustomLobbySessionModel.GetSingleton().SlotsPinned()
        self.PinCheck:SetCheck(pinned and true or false, true)
        if isHost then
            self.PinCheck:Show()
        else
            self.PinCheck:Hide()
        end
        if pinned and not isHost then
            self.LockLabel:Show()
        else
            self.LockLabel:Hide()
        end
    end,

    --- The layout kind the current AutoTeams mode calls for: "two" for a binary team mode, else "one".
    ---@param self UICustomLobbySlotsInterface
    ---@return "one" | "two"
    KindForMode = function(self)
        return CustomLobbyRules.AutoTeamMode(CustomLobbyLaunchModel.GetSingleton().GameOptions()) and "two" or "one"
    end,

    --- (Re)creates the layout body for the current mode, destroying the previous one. Lays it out
    --- immediately when already mounted (a live mode switch); otherwise __post_init lays it out.
    ---@param self UICustomLobbySlotsInterface
    RebuildBody = function(self)
        local kind = self:KindForMode()
        self.LayoutKind = kind
        if self.Body then
            self.Body:Destroy()
        end
        -- the selector is the rows' coordinator regardless of layout (passed as `self`)
        if kind == "two" then
            self.Body = CustomLobbyTwoColumnSlots.Create(self, self)
        else
            self.Body = CustomLobbyOneColumnSlots.Create(self, self)
        end
        if self.Mounted then
            self:LayoutBody()
        end
    end,

    --- Fills the area with the active body.
    ---@param self UICustomLobbySlotsInterface
    LayoutBody = function(self)
        -- over the one column the right end belongs to its headings, over two the middle to the ratings
        Layouter(self.LockLabel):AtRightIn(self, self.LayoutKind == 'one' and 345 or 2):AtTopIn(self, 3):End()
        Layouter(self.PinCheck):AtRightIn(self, self.LayoutKind == 'one' and 345 or 2):AtTopIn(self, 2):Over(self, 20):End()
        if not self.Body then
            return
        end
        Layouter(self.Body):Fill(self):End()
    end,

    --- The mode changed: swap the layout body if the kind (one vs two column) flipped. A change
    --- within the same kind (e.g. lvsr→tvsb) is handled by the body's own re-layout.
    ---@param self UICustomLobbySlotsInterface
    OnAutoTeamsChanged = function(self)
        if self:KindForMode() ~= self.LayoutKind then
            self:RebuildBody()
        end
    end,

    ---------------------------------------------------------------------------
    --#region Slot drag coordination (UICustomLobbySlotCoordinator)
    --
    -- A drop resolves to the RequestSwapSlots intent, host-authoritative; the state here is purely
    -- visual. Rows belong to the active layout body, reached via `self.Body.Rows`.

    --- Only the host can drag, and only a slot that holds a player (you grab a token).
    ---@param self UICustomLobbySlotsInterface
    ---@param slot number
    ---@return boolean
    CanDrag = function(self, slot)
        if not CustomLobbyLocalModel.GetSingleton().IsHost() then
            return false
        end
        return CustomLobbyLaunchModel.GetSingleton().Players[slot]() ~= false
    end,

    --- The active slot whose row contains the screen point, or nil.
    ---@param self UICustomLobbySlotsInterface
    ---@param x number
    ---@param y number
    ---@return number | nil
    SlotIndexAt = function(self, x, y)
        local count = CustomLobbySessionModel.GetSingleton().SlotCount()
        for slot = 1, count do
            local row = self.Body.Rows[slot]
            if row and x >= row.Left() and x <= row.Right() and y >= row.Top() and y <= row.Bottom() then
                return slot
            end
        end
        return nil
    end,

    --- Mid-drag: follow the cursor with the ghost and highlight the row under it.
    ---@param self UICustomLobbySlotsInterface
    ---@param source number
    ---@param x number
    ---@param y number
    OnSlotDragMove = function(self, source, x, y)
        if not self.DragGhost then
            self.DragGhost = self:CreateDragGhost(source)
        end
        self.DragGhost.Left:Set(x + LayoutHelpers.ScaleNumber(12))
        self.DragGhost.Top:Set(y + LayoutHelpers.ScaleNumber(8))
        self:HighlightSlot(self:SlotIndexAt(x, y))
    end,

    --- Drop: swap the source slot with whatever row the cursor is over (a move if it's
    --- empty). Dropping outside any row is a no-op.
    ---@param self UICustomLobbySlotsInterface
    ---@param source number
    ---@param x number
    ---@param y number
    OnSlotDrop = function(self, source, x, y)
        local target = self:SlotIndexAt(x, y)
        if target and target ~= source then
            CustomLobbyController.RequestSwapSlots(source, target)
        end
    end,

    --- Clears the transient drag visuals.
    ---@param self UICustomLobbySlotsInterface
    OnSlotDragEnd = function(self)
        self:HighlightSlot(nil)
        if self.DragGhost then
            self.DragGhost:Destroy()
            self.DragGhost = false
        end
    end,

    --- Moves the drop-target highlight to `slot` (nil clears it).
    ---@param self UICustomLobbySlotsInterface
    ---@param slot number | nil
    HighlightSlot = function(self, slot)
        slot = slot or false
        if self.HighlightedSlot == slot then
            return
        end
        if self.HighlightedSlot and self.Body.Rows[self.HighlightedSlot] then
            self.Body.Rows[self.HighlightedSlot]:SetDropHighlight(false)
        end
        self.HighlightedSlot = slot
        if slot and self.Body.Rows[slot] then
            self.Body.Rows[slot]:SetDropHighlight(true)
        end
    end,

    --- Builds the floating drag label (the grabbed player's name) so it draws above the rows.
    --- Destroyed in OnSlotDragEnd.
    ---@param self UICustomLobbySlotsInterface
    ---@param source number
    ---@return Group
    CreateDragGhost = function(self, source)
        local player = CustomLobbyLaunchModel.GetSingleton().Players[source]()
        local name = (player and player.PlayerName) or ("Slot " .. tostring(source))

        local ghost = Group(self, "CustomLobbyDragGhost")
        ghost:DisableHitTest()

        local bg = Bitmap(ghost)
        bg:SetSolidColor(Style.Color.Scrim)
        bg:DisableHitTest()

        local label = UIUtil.CreateText(ghost, name, Style.Size.Label, Style.Font.Body)
        label:DisableHitTest()

        Layouter(label):AtLeftTopIn(ghost, 6, 3):End()
        Layouter(bg):Fill(ghost):End()
        ghost.Width:Set(function() return label.Width() + LayoutHelpers.ScaleNumber(12) end)
        ghost.Height:Set(function() return label.Height() + LayoutHelpers.ScaleNumber(6) end)
        return ghost
    end,

    --#endregion

    ---@param self UICustomLobbySlotsInterface
    OnDestroy = function(self)
        -- if the inspect overlay was left on, turn it off so it doesn't outlive the lobby
        -- (idempotent in the controller, so it's safe even when the button never existed)
        if self.DebugButton then
            CustomLobbyController.SetUiInspectOverlay(false)
        end
        self.Trash:Destroy()
    end,
}

---@param parent Control
---@return UICustomLobbySlotsInterface
Create = function(parent)
    return CustomLobbySlotsInterface(parent)
end
