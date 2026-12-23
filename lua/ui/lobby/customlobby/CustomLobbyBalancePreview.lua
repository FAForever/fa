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

-- The auto-balance **preview**: a host-only modal that proposes a two-team split (and its match
-- quality) BEFORE anything is re-seated, with Apply / Cancel — so the host commits a balance on
-- purpose (USER_STORIES § R). It is also where the host *tunes* the balance with a few clicks.
--
-- While it is open the lobby is **pinned** (`SlotsPinned`), so the roster can't shift under the
-- proposal and leave it stale. The prior pin state is remembered: Cancel restores it, while Apply
-- leaves the lobby pinned so the balanced seating holds until the host unpins.
--
-- It owns a **working state** that nothing synced ever sees until Apply:
--   * `Arrangement` — the proposed seating (slot -> ownerId).
--   * `Locks`       — a working lock set (ownerId -> true), SEEDED from the lobby's real locks.
--                     Cancel discards everything; Apply commits the seating and the locks, and without
--                     auto teams the teams of the seats.
--
-- The host first **browses the candidate balances** — the kernel returns the top-N distinct splits
-- (`BuildCandidates`), shown one at a time with a "< i / N >" browser; stepping through adopts each.
--
-- The body renders as **mirror positions** (row k = the k-th seat on each side, who face off; the
-- right column is mirrored so the teams face each other): each row puts the name on the outer edge and
-- the **mean** rating in a column hugging the centre (with the deviation muted as "(±N)" beside it) +
-- the pair's mean gap in the centre, a "<" / ">" arrow pointing to the higher-rated side. The header is
-- a two-line summary on the same columns: TOP — team label (outer) + each team's predicted win % (column)
-- + the match quality in the centre; BOTTOM — total mean (column, "(±N)" summed deviation muted) + the
-- gap total (direction arrow) in the centre. Three gestures tune the shown candidate:
--   * **Drag a row** onto another → swap those two positions' pairs (both players move together),
--     so the host arranges which pair spawns where ("D -> A").
--   * **Click a player, then another** → swap just those two (`ScoreArrangement` re-scores, no solve).
--   * **Click a player's lock** → pin / unpin them, which **regenerates** the candidates around that
--     constraint (the locked player held at its seat, the rest re-balanced).
-- Moved players are gold, locked players blue. The status line carries only situational notes (the odd
-- one left in place, or why it can't balance). Every value / control has a hover tooltip (see `Help`).
--
-- Built to the preset dialog's shape (areas layout, three-phase init, Popup singleton).

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap
local Dragger = import("/lua/maui/dragger.lua").Dragger
local Tooltip = import("/lua/ui/game/tooltip.lua")

local CustomLobbySlotsDerivedModel = import("/lua/ui/lobby/customlobby/models/derived/customlobbyslotsderivedmodel.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local CustomLobbySessionModel = import("/lua/ui/lobby/customlobby/models/customlobbysessionmodel.lua")
local CustomLobbyBalancer = import("/lua/ui/lobby/customlobby/customlobbybalancer.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor


local DialogWidth = 540
local DialogHeight = 470
local Pad = 12
local TitleHeight = 28
local HintHeight = 16
local HeaderHeight = 40     -- two lines: total (+dev) / win% per team, gap / quality in the centre
local StatusHeight = 24
local ActionHeight = 52
local RowHeight = 24
local MaxRows = 8           -- binary AutoTeams on a 16-spawn map is at most 8 per side
local LockSize = 18
local PosLabelWidth = 16
local CenterWidth = 60     -- fixed centre band (the gap number + direction arrow) so the rating columns line up across rows
local NavSize = 22
local ButtonGap = 8
local DragThreshold = 5     -- cursor travel (screen px) before a press becomes a drag, not a click

local LabelColor = Style.Color.TextBody  -- a player that stays where it is
local MoveColor = Style.Color.Gold   -- a player the balance moves (gold)
local LockColor = Style.Color.Accent   -- a host-locked player, pinned in place (blue)
local HeaderColor = Style.Color.Gold
local MutedColor = Style.Color.TextSecondary
local SelectColor = Style.Color.White -- swap-selection + drop-target highlight (low alpha)

local GapLowColor = Style.Color.Positive   -- a close pair
local GapMidColor = Style.Color.Gold   -- a noticeable gap
local GapHighColor = Style.Color.NegativeSoft  -- a lopsided pair

-- hover tooltips explaining each value / control { title, body }
local Help = {
    Win = { "Win chance",
        "The chance this team wins. It comes from the player ratings. The two teams add up to 100%." },
    Quality = { "Match quality",
        "How even the two teams are. A higher number means a closer match." },
    Gap = { "Rating gap",
        "How far apart the two teams are in rating. The arrow points to the stronger team. A smaller number is more balanced." },
    Total = { "Team rating",
        "The team's total rating. It is the sum of the players' ratings." },
    Deviation = { "Rating uncertainty",
        "How unsure we are about the team's rating. It is the sum of the players' deviations. A higher number means the ratings are less certain." },
    Player = { "Player rating",
        "The player's rating. The number in brackets is the deviation, which is how unsure we are about that rating. Click two players to swap them. Drag the row to move the pair to another spot." },
    Lock = { "<LOC customlobby_0076>Freeze in place",
        "<LOC customlobby_0079>Auto-balance leaves a frozen player on their seat and team and only moves the others. Freeze friends who are on the same team to keep them together." },
    Candidate = { "Other balances",
        "Step through the other balanced line-ups. The best one is shown first." },
}

--- Attaches an explanatory hover tooltip to a control (re-enabling hit testing, since the value texts
--- are hit-disabled so the row's click / drag passes through to the catcher beneath them).
---@param control Control
---@param help string[]   # { title, body }
local function AddHelp(control, help)
    control:EnableHitTest()
    Tooltip.AddControlTooltipManual(control, help[1], help[2])
end

--- The current lobby snapshot the kernel reads: the slots with their side, the teams aggregate and, without auto
--- teams, the team of each seat.
---@return UICustomLobbySlot[] slots
---@return UICustomLobbyTeams teams
---@return table<number, number> | nil seatTeams
local function CurrentSnapshot()
    local slots, teams = CustomLobbySlotsDerivedModel.GetSlots(), CustomLobbySlotsDerivedModel.GetTeams()
    local autoTeams = CustomLobbyLaunchModel.GetSingleton().GameOptions().AutoTeams
    local sided, sides, seatTeams = CustomLobbyBalancer.ResolveSides(slots, teams, autoTeams)
    if not sided then
        return slots, teams, nil      -- the kernel says why it can't
    end
    return sided, sides, seatTeams
end

--- Whether there are two sides to balance right now, for the button that opens this.
---@return boolean
function CanBalance()
    return CustomLobbyBalancer.ResolveSides(CustomLobbySlotsDerivedModel.GetSlots(), CustomLobbySlotsDerivedModel.GetTeams(),
        CustomLobbyLaunchModel.GetSingleton().GameOptions().AutoTeams) ~= nil
end

--- The display colour for a player: blue = host-locked (pinned), gold = moved by the balance, grey =
--- unchanged. Locked wins (a locked player never moves, so it can't also read as a mover).
---@param player UICustomLobbyBalancePlayer
---@return string
local function PlayerColor(player)
    if player.locked then
        return LockColor
    elseif player.moved then
        return MoveColor
    end
    return LabelColor
end

--- Colour for a pair's rating gap: green close, amber noticeable, red lopsided.
---@param gap number
---@return string
local function GapColor(gap)
    if gap < 100 then
        return GapLowColor
    elseif gap < 250 then
        return GapMidColor
    end
    return GapHighColor
end

---@class UICustomLobbyBalanceRow
---@field Group         Group
---@field DropHighlight Bitmap          # full-row tint while it's a drag drop-target
---@field LeftSelect    Bitmap          # left half: swap-click / drag target + selection highlight
---@field RightSelect   Bitmap
---@field PosLabel      Text            # the position index (1..N)
---@field LeftName      Text            # outer edge
---@field LeftDev       Text            # muted deviation "(±N)", just outside the rating
---@field LeftRating    Text            # mean rating, aligned in a column beside the centre
---@field CenterArea    Group           # fixed-width centre band (holds the gap number)
---@field Center        Text            # the pair's rating gap (magnitude, centred)
---@field CenterArrowL  Text            # "<" shown when the left player is higher-rated
---@field CenterArrowR  Text            # ">" shown when the right player is higher-rated
---@field RightRating   Text
---@field RightDev      Text
---@field RightName     Text
---@field LeftLock      Bitmap          # left player's lock toggle
---@field RightLock     Bitmap
---@field LeftOwner     UILobbyPeerId | nil   # who is on each half right now (set by Render)
---@field LeftSlot      number | nil
---@field RightOwner    UILobbyPeerId | nil
---@field RightSlot     number | nil

---@class UICustomLobbyBalancePreview : Group
---@field Trash TrashBag
---@field OnCloseCb fun()
---@field Result UICustomLobbyBalancePlan
---@field Candidates UICustomLobbyBalancePlan[]           # the browsable top-N balances (best-first)
---@field CandidateIndex number                           # which candidate is shown (1-based)
---@field Arrangement table<number, UILobbyPeerId>        # working seating (slot -> ownerId)
---@field Locks table<UILobbyPeerId, boolean>             # working lock set (preview-local)
---@field SelectedSlot number | nil                       # first half clicked for a swap
---@field SelectedOwner UILobbyPeerId | nil
---@field DragGhost Group | false                         # floating pair label following the cursor mid-drag
---@field TitleArea Group
---@field HintArea Group
---@field HeaderArea Group
---@field HeaderTop Group        # top line of the header (win % + quality) — vertical reference
---@field HeaderBottom Group     # bottom line of the header (totals + gap) — vertical reference
---@field RowsArea Group
---@field StatusArea Group
---@field ActionArea Group
---@field Title Text
---@field Hint Text
---@field TeamLabelA Text        # team label, outer edge (like a player name)
---@field TeamLabelB Text
---@field TeamTotalA Text        # team total (sum of means), centre column (aligned above the player ratings)
---@field TeamTotalB Text
---@field TeamDevA Text          # team total deviation "(±N)", muted, just outside the total
---@field TeamDevB Text
---@field TeamWinA Text          # team A predicted win %, top line of its column
---@field TeamWinB Text
---@field HeaderCenterArea Group # centre band (holds the gap total + quality), aligned above the rows' centre band
---@field HeaderGap Text         # the total rating gap between the teams (magnitude, centred, bottom line)
---@field HeaderArrowL Text      # "<" shown when the left team has the higher total
---@field HeaderArrowR Text      # ">" shown when the right team has the higher total
---@field HeaderQuality Text     # match quality %, centred on the top line (above the gap)
---@field Rows UICustomLobbyBalanceRow[]
---@field Status Text
---@field NavPrev Bitmap          # browse to the previous candidate ("<")
---@field NavNext Bitmap          # browse to the next candidate (">")
---@field NavLabel Text           # "i / N"
---@field ApplyButton Button
---@field CancelButton Button
---@field Ready boolean
---@field Applied boolean         # Apply committed — closing then leaves the lobby pinned
---@field PriorPinned boolean     # SlotsPinned before the preview pinned it (restored on cancel)
local CustomLobbyBalancePreview = ClassUI(Group) {

    ---@param self UICustomLobbyBalancePreview
    ---@param parent Control
    ---@param options { onClose: fun() }
    __init = function(self, parent, options)
        Group.__init(self, parent, "CustomLobbyBalancePreview")

        self.Trash = TrashBag()
        self.OnCloseCb = options.onClose
        self.Ready = false
        self.SelectedSlot = nil
        self.SelectedOwner = nil
        self.DragGhost = false

        -- pin the lobby for as long as the preview is open, so the roster can't shift under the proposal
        -- (a client slot-take while balancing would make the arrangement stale). Remember the prior pin
        -- state: cancelling restores it, while Apply leaves the lobby pinned so the balance holds.
        self.Applied = false
        self.PriorPinned = CustomLobbySessionModel.GetSingleton().SlotsPinned() and true or false
        CustomLobbyController.RequestSetSlotsPinned(true)

        -- seed the working state from the lobby: the candidate balances honouring the lobby's existing
        -- locks (locks nil -> the kernel reads each seat's own Locked flag), then keep those locks local
        local slots, teams = CurrentSnapshot()
        local candidates = CustomLobbyBalancer.BuildPlan(slots, teams)
        self.Candidates = candidates
        self.CandidateIndex = 1
        self.Result = candidates[1]
        self.Arrangement = self.Result.arrangement
        self.Locks = table.copy(self.Result.lockedOwners)

        self.TitleArea = Group(self, "TitleArea")
        self.HintArea = Group(self, "HintArea")
        self.HeaderArea = Group(self, "HeaderArea")
        self.RowsArea = Group(self, "RowsArea")
        self.StatusArea = Group(self, "StatusArea")
        self.ActionArea = Group(self, "ActionArea")

        self.Title = UIUtil.CreateText(self.TitleArea, "Balance preview", Style.Size.Hero, Style.Font.Title)
        self.Title:DisableHitTest()

        self.Hint = UIUtil.CreateText(self.HintArea,
            "Drag a row to move a pair  ·  click two players to swap  ·  click a lock to freeze a player", Style.Size.Tiny, Style.Font.Body)
        self.Hint:SetColor(MutedColor)
        self.Hint:DisableHitTest()

        -- the team summary mirrors a player row: label (outer) + total (centre column, above the player
        -- ratings), and the gap total in the centre band above the per-row gaps
        local labels = self.Result.labels or { "Team 1", "Team 2" }
        self.TeamLabelA = UIUtil.CreateText(self.HeaderArea, labels[1], Style.Size.Label, Style.Font.Title)
        self.TeamLabelA:SetColor(HeaderColor)
        self.TeamLabelA:DisableHitTest()
        self.TeamLabelB = UIUtil.CreateText(self.HeaderArea, labels[2], Style.Size.Label, Style.Font.Title)
        self.TeamLabelB:SetColor(HeaderColor)
        self.TeamLabelB:DisableHitTest()

        self.TeamTotalA = UIUtil.CreateText(self.HeaderArea, "", Style.Size.Label, Style.Font.Title)
        self.TeamTotalA:SetColor(HeaderColor)
        self.TeamTotalA:DisableHitTest()
        self.TeamTotalB = UIUtil.CreateText(self.HeaderArea, "", Style.Size.Label, Style.Font.Title)
        self.TeamTotalB:SetColor(HeaderColor)
        self.TeamTotalB:DisableHitTest()

        self.TeamDevA = UIUtil.CreateText(self.HeaderArea, "", Style.Size.Tiny, Style.Font.Body)
        self.TeamDevA:SetColor(MutedColor)
        self.TeamDevA:DisableHitTest()
        self.TeamDevB = UIUtil.CreateText(self.HeaderArea, "", Style.Size.Tiny, Style.Font.Body)
        self.TeamDevB:SetColor(MutedColor)
        self.TeamDevB:DisableHitTest()

        self.HeaderCenterArea = Group(self.HeaderArea, "BalanceHeaderCenter")
        self.HeaderGap = UIUtil.CreateText(self.HeaderCenterArea, "", Style.Size.Small, Style.Font.Body)
        self.HeaderGap:SetColor(HeaderColor)
        self.HeaderGap:DisableHitTest()
        self.HeaderArrowL = UIUtil.CreateText(self.HeaderCenterArea, "", Style.Size.Small, Style.Font.Body)
        self.HeaderArrowL:SetColor(HeaderColor)
        self.HeaderArrowL:DisableHitTest()
        self.HeaderArrowR = UIUtil.CreateText(self.HeaderCenterArea, "", Style.Size.Small, Style.Font.Body)
        self.HeaderArrowR:SetColor(HeaderColor)
        self.HeaderArrowR:DisableHitTest()

        -- the bottom line of the header: each team's predicted win % (under its total) + the match
        -- quality (under the gap). HeaderTop / HeaderBottom are vertical-reference bands only.
        self.HeaderTop = Group(self.HeaderArea, "BalanceHeaderTop")
        self.HeaderTop:DisableHitTest()
        self.HeaderBottom = Group(self.HeaderArea, "BalanceHeaderBottom")
        self.HeaderBottom:DisableHitTest()
        self.TeamWinA = UIUtil.CreateText(self.HeaderArea, "", Style.Size.Label, Style.Font.Title)
        self.TeamWinA:SetColor(HeaderColor)
        self.TeamWinA:DisableHitTest()
        self.TeamWinB = UIUtil.CreateText(self.HeaderArea, "", Style.Size.Label, Style.Font.Title)
        self.TeamWinB:SetColor(HeaderColor)
        self.TeamWinB:DisableHitTest()
        self.HeaderQuality = UIUtil.CreateText(self.HeaderCenterArea, "", Style.Size.Small, Style.Font.Body)
        self.HeaderQuality:SetColor(HeaderColor)
        self.HeaderQuality:DisableHitTest()

        -- explanatory hover tooltips on the header values
        AddHelp(self.TeamWinA, Help.Win)
        AddHelp(self.TeamWinB, Help.Win)
        AddHelp(self.HeaderQuality, Help.Quality)
        AddHelp(self.HeaderGap, Help.Gap)
        AddHelp(self.TeamTotalA, Help.Total)
        AddHelp(self.TeamTotalB, Help.Total)
        AddHelp(self.TeamDevA, Help.Deviation)
        AddHelp(self.TeamDevB, Help.Deviation)

        -- a fixed pool of interactive position rows; Render shows/hides + fills them from the proposal
        self.Rows = {}
        for i = 1, MaxRows do
            self.Rows[i] = self:CreateRow(self.RowsArea, i)
        end

        self.Status = UIUtil.CreateText(self.StatusArea, "", Style.Size.Label, Style.Font.Body)
        self.Status:SetColor(LabelColor)
        self.Status:DisableHitTest()

        -- candidate browser (left of the action buttons): "<  i / N  >" to step through the top balances
        self.NavPrev = self:CreateNavArrow("<", function() self:ShowCandidate(self.CandidateIndex - 1) end)
        self.NavLabel = UIUtil.CreateText(self.ActionArea, "", Style.Size.Body, Style.Font.Body)
        self.NavLabel:SetColor(LabelColor)
        self.NavLabel:DisableHitTest()
        self.NavNext = self:CreateNavArrow(">", function() self:ShowCandidate(self.CandidateIndex + 1) end)

        self.ApplyButton = Controls.CreateDialogButton(self.ActionArea, "<LOC _Apply>Apply",
            function(modifiers) self:ApplyAndClose() end)

        self.CancelButton = Controls.CreateDialogButton(self.ActionArea, "<LOC _Cancel>Cancel",
            function(modifiers) self.OnCloseCb() end)
    end,

    --- Builds one interactive position row: a drop-target tint, two clickable halves (swap-select /
    --- drag start + selection highlight), the position label, the two player texts + the centre gap,
    --- and a lock toggle per side. Handlers read the row's current owner/slot (set by Render), so the
    --- closures stay valid across re-renders.
    ---@param self UICustomLobbyBalancePreview
    ---@param parent Control
    ---@param index number
    ---@return UICustomLobbyBalanceRow
    CreateRow = function(self, parent, index)
        local row = {}
        row.Group = Group(parent, "BalanceRow" .. tostring(index))

        row.DropHighlight = Bitmap(row.Group)
        row.DropHighlight:SetSolidColor(SelectColor)
        row.DropHighlight:SetAlpha(0.0)
        row.DropHighlight:DisableHitTest()

        row.LeftSelect = Bitmap(row.Group)
        row.LeftSelect:SetSolidColor(SelectColor)
        row.LeftSelect:SetAlpha(0.0)
        row.LeftSelect.HandleEvent = function(control, event)
            if event.Type == 'ButtonPress' and not event.Modifiers.Right then
                self:BeginRowGesture(index, row.LeftSlot, row.LeftOwner, event)
                return true
            end
            return false
        end

        row.RightSelect = Bitmap(row.Group)
        row.RightSelect:SetSolidColor(SelectColor)
        row.RightSelect:SetAlpha(0.0)
        row.RightSelect.HandleEvent = function(control, event)
            if event.Type == 'ButtonPress' and not event.Modifiers.Right then
                self:BeginRowGesture(index, row.RightSlot, row.RightOwner, event)
                return true
            end
            return false
        end

        row.PosLabel = UIUtil.CreateText(row.Group, "", Style.Size.Tiny, Style.Font.Body)
        row.PosLabel:SetColor(MutedColor)
        row.PosLabel:DisableHitTest()

        -- per half: the name on the outer edge, then the muted mean, then the rating in a fixed column
        -- beside the centre band; the gap number lives in the centre band so the rating columns line up
        row.LeftName = UIUtil.CreateText(row.Group, "", Style.Size.Label, Style.Font.Body)
        row.LeftName:DisableHitTest()
        row.LeftDev = UIUtil.CreateText(row.Group, "", Style.Size.Tiny, Style.Font.Body)
        row.LeftDev:SetColor(MutedColor)
        row.LeftDev:DisableHitTest()
        row.LeftRating = UIUtil.CreateText(row.Group, "", Style.Size.Label, Style.Font.Body)
        row.LeftRating:DisableHitTest()

        row.CenterArea = Group(row.Group, "BalanceRowCenter")
        row.Center = UIUtil.CreateText(row.CenterArea, "", Style.Size.Small, Style.Font.Body)
        row.Center:SetColor(MutedColor)
        row.Center:DisableHitTest()
        row.CenterArrowL = UIUtil.CreateText(row.CenterArea, "", Style.Size.Small, Style.Font.Body)
        row.CenterArrowL:DisableHitTest()
        row.CenterArrowR = UIUtil.CreateText(row.CenterArea, "", Style.Size.Small, Style.Font.Body)
        row.CenterArrowR:DisableHitTest()

        row.RightRating = UIUtil.CreateText(row.Group, "", Style.Size.Label, Style.Font.Body)
        row.RightRating:DisableHitTest()
        row.RightDev = UIUtil.CreateText(row.Group, "", Style.Size.Tiny, Style.Font.Body)
        row.RightDev:SetColor(MutedColor)
        row.RightDev:DisableHitTest()
        row.RightName = UIUtil.CreateText(row.Group, "", Style.Size.Label, Style.Font.Body)
        row.RightName:DisableHitTest()

        row.LeftLock = Bitmap(row.Group)
        row.LeftLock:SetAlpha(0.0)
        row.LeftLock.HandleEvent = function(control, event)
            if event.Type == 'ButtonPress' and not event.Modifiers.Right then
                self:OnLockToggled(row.LeftOwner)
                return true
            end
            return false
        end

        row.RightLock = Bitmap(row.Group)
        row.RightLock:SetAlpha(0.0)
        row.RightLock.HandleEvent = function(control, event)
            if event.Type == 'ButtonPress' and not event.Modifiers.Right then
                self:OnLockToggled(row.RightOwner)
                return true
            end
            return false
        end

        -- hover tooltips: the click/drag halves explain the player values + interaction, the dots the lock
        -- (AddControlTooltipManual chains the existing handlers, so click / drag / toggle still fire)
        AddHelp(row.LeftSelect, Help.Player)
        AddHelp(row.RightSelect, Help.Player)
        AddHelp(row.LeftLock, Help.Lock)
        AddHelp(row.RightLock, Help.Lock)

        return row
    end,

    --- Builds a candidate-browser arrow ("<" / ">") — a faint clickable chip with a centred glyph.
    --- `SetNavArrow` lights/dims it; clicking runs `onClick`.
    ---@param self UICustomLobbyBalancePreview
    ---@param glyph string
    ---@param onClick fun()
    ---@return Bitmap
    CreateNavArrow = function(self, glyph, onClick)
        local arrow = Bitmap(self.ActionArea)
        arrow:SetSolidColor(SelectColor)
        arrow:SetAlpha(0.0)
        arrow.HandleEvent = function(control, event)
            if event.Type == 'ButtonPress' and not event.Modifiers.Right then
                onClick()
                return true
            end
            return false
        end
        local label = UIUtil.CreateText(arrow, glyph, Style.Size.Subtitle, Style.Font.Body)
        label:SetColor(LabelColor)
        label:DisableHitTest()
        Layouter(label):AtHorizontalCenterIn(arrow):AtVerticalCenterIn(arrow):End()
        arrow.Label = label
        AddHelp(arrow, Help.Candidate)
        return arrow
    end,

    ---@param self UICustomLobbyBalancePreview
    __post_init = function(self)
        self.Width:Set(LayoutHelpers.ScaleNumber(DialogWidth))
        self.Height:Set(LayoutHelpers.ScaleNumber(DialogHeight))

        Layouter(self.TitleArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AtTopIn(self, Pad):Height(TitleHeight):End()
        Layouter(self.HintArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AnchorToBottom(self.TitleArea, 2):Height(HintHeight):End()
        Layouter(self.HeaderArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AnchorToBottom(self.HintArea, Pad):Height(HeaderHeight):End()
        Layouter(self.ActionArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AtBottomIn(self, Pad):Height(ActionHeight):End()
        Layouter(self.StatusArea):AtLeftIn(self, Pad):AtRightIn(self, Pad):AnchorToTop(self.ActionArea, Pad):Height(StatusHeight):End()
        Layouter(self.RowsArea)
            :AtLeftIn(self, Pad):AtRightIn(self, Pad)
            :AnchorToBottom(self.HeaderArea, Pad):AnchorToTop(self.StatusArea, Pad)
            :End()

        Layouter(self.Title):AtHorizontalCenterIn(self.TitleArea):AtVerticalCenterIn(self.TitleArea):End()
        Layouter(self.Hint):AtHorizontalCenterIn(self.HintArea):AtVerticalCenterIn(self.HintArea):End()

        -- team summary, on the same columns as the player rows: two stacked lines (HeaderTop = totals +
        -- gap, HeaderBottom = win % + quality). The centre band spans both lines.
        Layouter(self.HeaderTop):AtLeftIn(self.HeaderArea):AtRightIn(self.HeaderArea)
            :AtTopIn(self.HeaderArea):Height(HeaderHeight / 2):End()
        Layouter(self.HeaderBottom):AtLeftIn(self.HeaderArea):AtRightIn(self.HeaderArea)
            :AnchorToBottom(self.HeaderTop, 0):AtBottomIn(self.HeaderArea):End()
        Layouter(self.HeaderCenterArea):AtHorizontalCenterIn(self.HeaderArea):AtTopIn(self.HeaderArea)
            :AtBottomIn(self.HeaderArea):Width(CenterWidth):End()

        -- top line: team label (outer) + per-team win % (column) and the match quality in the centre
        Layouter(self.HeaderQuality):AtHorizontalCenterIn(self.HeaderCenterArea):AtVerticalCenterIn(self.HeaderTop):End()
        Layouter(self.TeamLabelA):AtLeftIn(self.HeaderArea):AtVerticalCenterIn(self.HeaderTop):End()
        Layouter(self.TeamWinA):AnchorToLeft(self.HeaderCenterArea, 8):AtVerticalCenterIn(self.HeaderTop):End()
        Layouter(self.TeamLabelB):AtRightIn(self.HeaderArea):AtVerticalCenterIn(self.HeaderTop):End()
        Layouter(self.TeamWinB):AnchorToRight(self.HeaderCenterArea, 8):AtVerticalCenterIn(self.HeaderTop):End()

        -- bottom line: per-team total (+dev, under the win %) and the gap total in the centre
        Layouter(self.HeaderGap):AtHorizontalCenterIn(self.HeaderCenterArea):AtVerticalCenterIn(self.HeaderBottom):End()
        Layouter(self.HeaderArrowL):AnchorToLeft(self.HeaderGap, 3):AtVerticalCenterIn(self.HeaderBottom):End()
        Layouter(self.HeaderArrowR):AnchorToRight(self.HeaderGap, 3):AtVerticalCenterIn(self.HeaderBottom):End()
        Layouter(self.TeamTotalA):AnchorToLeft(self.HeaderCenterArea, 8):AtVerticalCenterIn(self.HeaderBottom):End()
        Layouter(self.TeamDevA):AnchorToLeft(self.TeamTotalA, 5):AtVerticalCenterIn(self.HeaderBottom):End()
        Layouter(self.TeamTotalB):AnchorToRight(self.HeaderCenterArea, 8):AtVerticalCenterIn(self.HeaderBottom):End()
        Layouter(self.TeamDevB):AnchorToRight(self.TeamTotalB, 5):AtVerticalCenterIn(self.HeaderBottom):End()

        -- stack the position rows from the top of the rows area
        for i = 1, MaxRows do
            local row = self.Rows[i]
            Layouter(row.Group):AtLeftIn(self.RowsArea):AtRightIn(self.RowsArea):Height(RowHeight):End()
            if i == 1 then
                Layouter(row.Group):AtTopIn(self.RowsArea):End()
            else
                Layouter(row.Group):AnchorToBottom(self.Rows[i - 1].Group, 0):End()
            end

            Layouter(row.DropHighlight):Fill(row.Group):End()

            Layouter(row.PosLabel):AtLeftIn(row.Group):AtVerticalCenterIn(row.Group):Width(PosLabelWidth):End()
            Layouter(row.LeftLock):AnchorToRight(row.PosLabel, 2):AtVerticalCenterIn(row.Group)
                :Width(LockSize):Height(LockSize):Over(row.Group, 10):End()
            Layouter(row.RightLock):AtRightIn(row.Group):AtVerticalCenterIn(row.Group)
                :Width(LockSize):Height(LockSize):Over(row.Group, 10):End()

            -- fixed-width centre band (so the rating columns either side line up across every row)
            Layouter(row.CenterArea):AtHorizontalCenterIn(row.Group):AtTopIn(row.Group):AtBottomIn(row.Group)
                :Width(CenterWidth):End()
            Layouter(row.Center):AtHorizontalCenterIn(row.CenterArea):AtVerticalCenterIn(row.CenterArea):End()
            Layouter(row.CenterArrowL):AnchorToLeft(row.Center, 3):AtVerticalCenterIn(row.CenterArea):End()
            Layouter(row.CenterArrowR):AnchorToRight(row.Center, 3):AtVerticalCenterIn(row.CenterArea):End()

            -- ratings: a column hugging the centre band (left right-aligned, right left-aligned); the
            -- muted mean sits just outside each rating; names run from the outer edge
            Layouter(row.LeftRating):AnchorToLeft(row.CenterArea, 8):AtVerticalCenterIn(row.Group):End()
            Layouter(row.LeftDev):AnchorToLeft(row.LeftRating, 5):AtVerticalCenterIn(row.Group):End()
            Layouter(row.LeftName):AnchorToRight(row.LeftLock, 6):AtVerticalCenterIn(row.Group):End()
            Layouter(row.RightRating):AnchorToRight(row.CenterArea, 8):AtVerticalCenterIn(row.Group):End()
            Layouter(row.RightDev):AnchorToRight(row.RightRating, 5):AtVerticalCenterIn(row.Group):End()
            Layouter(row.RightName):AnchorToLeft(row.RightLock, 6):AtVerticalCenterIn(row.Group):End()

            -- the swap-click / drag halves sit above the drop tint but below the texts (which ignore
            -- hits) and stop short of the centre band; the lock bitmaps sit above them (Over)
            Layouter(row.LeftSelect):AtTopIn(row.Group):AtBottomIn(row.Group)
                :AtLeftIn(row.Group):AnchorToLeft(row.CenterArea, 2):End()
            Layouter(row.RightSelect):AtTopIn(row.Group):AtBottomIn(row.Group)
                :AtRightIn(row.Group):AnchorToRight(row.CenterArea, 2):End()
        end

        Layouter(self.Status):AtLeftIn(self.StatusArea):AtVerticalCenterIn(self.StatusArea):End()

        -- candidate browser on the left of the action row
        Layouter(self.NavPrev):AtLeftIn(self.ActionArea):AtVerticalCenterIn(self.ActionArea)
            :Width(NavSize):Height(NavSize):End()
        Layouter(self.NavLabel):AnchorToRight(self.NavPrev, 6):AtVerticalCenterIn(self.ActionArea):End()
        Layouter(self.NavNext):AnchorToRight(self.NavLabel, 6):AtVerticalCenterIn(self.ActionArea)
            :Width(NavSize):Height(NavSize):End()

        Layouter(self.ApplyButton):AtRightIn(self.ActionArea):AtVerticalCenterIn(self.ActionArea):End()
        Layouter(self.CancelButton):AnchorToLeft(self.ApplyButton, ButtonGap):AtVerticalCenterIn(self.ActionArea):End()
    end,

    --- Post-mount render (the opener calls this after Popup centres the dialog, so the rows read
    --- concrete geometry).
    ---@param self UICustomLobbyBalancePreview
    Initialize = function(self)
        self.Ready = true
        self:Render()
    end,

    ---------------------------------------------------------------------------
    --#region Interaction

    --- A press on a row half: it becomes a **drag** (move this whole pair to another position) once the
    --- cursor travels past the threshold, otherwise the release is a **click** (select this player for a
    --- swap). Mirrors the lobby slot rows' press-vs-drag handling.
    ---@param self UICustomLobbyBalancePreview
    ---@param rowIndex number
    ---@param slot number | nil
    ---@param ownerId UILobbyPeerId | nil
    ---@param event KeyEvent
    BeginRowGesture = function(self, rowIndex, slot, ownerId, event)
        local startX, startY = event.MouseX, event.MouseY
        local moved = false

        local drag = Dragger()
        drag.OnMove = function(dragSelf, x, y)
            if not moved and (math.abs(x - startX) > DragThreshold or math.abs(y - startY) > DragThreshold) then
                moved = true
            end
            if moved then
                -- float the pair ghost beside the cursor + highlight the row under it (lobby feel)
                if not self.DragGhost then
                    self.DragGhost = self:CreateDragGhost(rowIndex)
                end
                self.DragGhost.Left:Set(x + LayoutHelpers.ScaleNumber(12))
                self.DragGhost.Top:Set(y + LayoutHelpers.ScaleNumber(8))
                self:SetDropTarget(self:RowIndexAt(y), rowIndex)
            end
        end
        drag.OnRelease = function(dragSelf, x, y)
            if moved then
                local target = self:RowIndexAt(y)
                if target and target ~= rowIndex then
                    self:SwapPositions(rowIndex, target)
                end
            else
                self:OnPlayerClicked(slot, ownerId)
            end
            self:EndDrag()
            drag:Destroy()
        end
        drag.OnCancel = function(dragSelf)
            self:EndDrag()
            drag:Destroy()
        end
        PostDragger(self:GetRootFrame(), event.KeyCode, drag)
    end,

    --- Clears the transient drag visuals (drop highlight + floating ghost).
    ---@param self UICustomLobbyBalancePreview
    EndDrag = function(self)
        self:ClearDropHighlight()
        if self.DragGhost then
            self.DragGhost:Destroy()
            self.DragGhost = false
        end
    end,

    --- Builds the floating drag ghost for a position's pair (both names, the lobby's dark chip), drawn
    --- above the rows and offset from the cursor. Destroyed in EndDrag.
    ---@param self UICustomLobbyBalancePreview
    ---@param index number
    ---@return Group
    CreateDragGhost = function(self, index)
        local position = (self.Result.positions or {})[index]
        local a = position and position.a
        local b = position and position.b
        local name
        if a and b then
            name = a.name .. "   ·   " .. b.name
        elseif a then
            name = a.name
        elseif b then
            name = b.name
        else
            name = "Position " .. tostring(index)
        end

        local ghost = Group(self, "CustomLobbyBalanceDragGhost")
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

    --- A player half was clicked: select it for a swap, deselect it if it was the selection, or — if
    --- another player is already selected — swap their seats and re-score. Empty halves and locked
    --- players are inert (a locked player is pinned; unlock it first to move it).
    ---@param self UICustomLobbyBalancePreview
    ---@param slot number | nil
    ---@param ownerId UILobbyPeerId | nil
    OnPlayerClicked = function(self, slot, ownerId)
        if not (slot and ownerId) or self.Locks[ownerId] then
            return
        end
        if self.SelectedSlot == slot then
            self.SelectedSlot = nil
            self.SelectedOwner = nil
            self:Render()
        elseif self.SelectedSlot then
            local arrangement = table.copy(self.Arrangement)
            local other = self.SelectedSlot
            arrangement[other], arrangement[slot] = arrangement[slot], arrangement[other]
            self.Arrangement = arrangement
            self.SelectedSlot = nil
            self.SelectedOwner = nil
            self:Rescore()
        else
            self.SelectedSlot = slot
            self.SelectedOwner = ownerId
            self:Render()
        end
    end,

    --- True if either player at position `index` is locked (so that whole row is pinned — it can't be
    --- the source or target of a pair drag; unlock first to move it).
    ---@param self UICustomLobbyBalancePreview
    ---@param index number
    ---@return boolean
    PositionLocked = function(self, index)
        local position = (self.Result.positions or {})[index]
        if not position then
            return false
        end
        return (position.a and position.a.locked or position.b and position.b.locked) and true or false
    end,

    --- Swaps two positions' pairs in the working arrangement: both players of position `i` move to
    --- position `j` and vice versa (sides preserved, so each pair stays together). Refuses if either
    --- row holds a locked player. Re-scores.
    ---@param self UICustomLobbyBalancePreview
    ---@param i number
    ---@param j number
    SwapPositions = function(self, i, j)
        local positions = self.Result.positions
        local pi, pj = positions[i], positions[j]
        if not (pi and pj) or self:PositionLocked(i) or self:PositionLocked(j) then
            return
        end
        local arrangement = table.copy(self.Arrangement)
        if pi.slotA and pj.slotA then
            arrangement[pi.slotA], arrangement[pj.slotA] = arrangement[pj.slotA], arrangement[pi.slotA]
        end
        if pi.slotB and pj.slotB then
            arrangement[pi.slotB], arrangement[pj.slotB] = arrangement[pj.slotB], arrangement[pi.slotB]
        end
        self.Arrangement = arrangement
        self.SelectedSlot = nil
        self.SelectedOwner = nil
        self:Rescore()
    end,

    --- A player's lock was clicked: toggle it in the working set and regenerate the candidates around
    --- the new constraint (the locked player is pinned at its current seat; the rest re-balance). Blue
    --- marks a locked player.
    ---@param self UICustomLobbyBalancePreview
    ---@param ownerId UILobbyPeerId | nil
    OnLockToggled = function(self, ownerId)
        if not ownerId then
            return
        end
        local locks = table.copy(self.Locks)
        locks[ownerId] = (not locks[ownerId]) or nil
        self.Locks = locks
        self:Regenerate(self.Arrangement)
    end,

    --- Regenerates the candidate balances around the current locks, pinning locked players at their
    --- seats in `arrangement`, and shows the best one. Used by open / Retry / a lock toggle.
    ---@param self UICustomLobbyBalancePreview
    ---@param arrangement table<number, UILobbyPeerId>
    Regenerate = function(self, arrangement)
        local slots, teams = CurrentSnapshot()
        self.Candidates = CustomLobbyBalancer.BuildCandidates(slots, teams, arrangement, self.Locks)
        self.CandidateIndex = 1
        self:Adopt(self.Candidates[1])
    end,

    --- Browses to candidate `index` (clamped), discarding any unsaved manual swap on the shown one.
    ---@param self UICustomLobbyBalancePreview
    ---@param index number
    ShowCandidate = function(self, index)
        local count = table.getn(self.Candidates)
        if index < 1 then
            index = 1
        elseif index > count then
            index = count
        end
        self.CandidateIndex = index
        self:Adopt(self.Candidates[index])
    end,

    --- Re-scores the current working arrangement in place (after a swap / drag / lock toggle) — no
    --- re-solve, so the hand-made arrangement is preserved; only the metrics and colours refresh.
    ---@param self UICustomLobbyBalancePreview
    Rescore = function(self)
        local slots, teams = CurrentSnapshot()
        self.Result = CustomLobbyBalancer.ScoreArrangement(slots, teams, self.Arrangement, self.Locks)
        if self.Ready then
            self:Render()
        end
    end,

    --- Adopts a freshly-solved plan as the new working state (clears the swap selection).
    ---@param self UICustomLobbyBalancePreview
    ---@param plan UICustomLobbyBalancePlan
    Adopt = function(self, plan)
        self.Result = plan
        self.Arrangement = plan.arrangement
        self.SelectedSlot = nil
        self.SelectedOwner = nil
        if self.Ready then
            self:Render()
        end
    end,

    --#endregion

    ---------------------------------------------------------------------------
    --#region Drag drop-target

    --- The visible row whose vertical bounds contain screen-y `y`, or nil.
    ---@param self UICustomLobbyBalancePreview
    ---@param y number
    ---@return number | nil
    RowIndexAt = function(self, y)
        local count = table.getn(self.Result.positions or {})
        for i = 1, math.min(count, MaxRows) do
            local group = self.Rows[i].Group
            if y >= group.Top() and y <= group.Bottom() then
                return i
            end
        end
        return nil
    end,

    --- Highlights `target` as the drop row during a drag — nothing if it's the source, invalid, or
    --- either the source or target row is locked (a pinned pair can't move).
    ---@param self UICustomLobbyBalancePreview
    ---@param target number | nil
    ---@param source number
    SetDropTarget = function(self, target, source)
        local droppable = target and target ~= source
            and not self:PositionLocked(source) and not self:PositionLocked(target)
        for i = 1, MaxRows do
            self.Rows[i].DropHighlight:SetAlpha((droppable and target == i) and 0.15 or 0.0)
        end
    end,

    ---@param self UICustomLobbyBalancePreview
    ClearDropHighlight = function(self)
        for i = 1, MaxRows do
            self.Rows[i].DropHighlight:SetAlpha(0.0)
        end
    end,

    --#endregion

    ---------------------------------------------------------------------------
    --#region Rendering

    --- Fills one position row from a `UICustomLobbyBalancePosition` (either player may be absent on an
    --- uneven split), and records its slots/owners for the click + drag handlers.
    ---@param self UICustomLobbyBalancePreview
    ---@param row UICustomLobbyBalanceRow
    ---@param position UICustomLobbyBalancePosition
    ---@param index number
    FillRow = function(self, row, position, index)
        row.Group:Show()
        row.PosLabel:SetText(tostring(index))
        local a, b = position.a, position.b
        self:FillHalf(row.LeftName, row.LeftRating, row.LeftDev, row.LeftLock, row.LeftSelect, a, position.slotA)
        self:FillHalf(row.RightName, row.RightRating, row.RightDev, row.RightLock, row.RightSelect, b, position.slotB)
        row.LeftOwner = a and a.ownerId or nil
        row.LeftSlot = position.slotA
        row.RightOwner = b and b.ownerId or nil
        row.RightSlot = position.slotB

        -- the pair's mean gap, only when both players are rated — the magnitude is centred and a
        -- "<" / ">" arrow points to the higher-rated side
        if a and b and a.pl > 0 and b.pl > 0 then
            local meanA = math.floor(a.mean + 0.5)
            local meanB = math.floor(b.mean + 0.5)
            self:SetDirectionalGap(row.Center, row.CenterArrowL, row.CenterArrowR, meanA, meanB,
                GapColor(math.abs(meanA - meanB)))
        else
            row.Center:SetText("")
            row.CenterArrowL:SetText("")
            row.CenterArrowR:SetText("")
        end
    end,

    --- Shows a directional rating gap: the magnitude on `numberText` (coloured `color`) with `arrowL`
    --- ("<") or `arrowR` (">") lit to point at the higher of `valueA` (left) / `valueB` (right). Equal
    --- values show no arrow.
    ---@param self UICustomLobbyBalancePreview
    ---@param numberText Text
    ---@param arrowL Text
    ---@param arrowR Text
    ---@param valueA number
    ---@param valueB number
    ---@param color string
    SetDirectionalGap = function(self, numberText, arrowL, arrowR, valueA, valueB, color)
        local diff = valueA - valueB
        numberText:SetText(tostring(math.abs(diff)))
        numberText:SetColor(color)
        arrowL:SetText(diff > 0 and "<" or "")
        arrowL:SetColor(color)
        arrowR:SetText(diff < 0 and ">" or "")
        arrowR:SetColor(color)
    end,

    --- Paints one half of a row — name (outer), mean rating (centre column) + muted deviation "(±N)",
    --- the lock dot and the selection highlight — for a player, or clears it when the half is empty.
    ---@param self UICustomLobbyBalancePreview
    ---@param name Text
    ---@param rating Text
    ---@param dev Text
    ---@param lock Bitmap
    ---@param select Bitmap
    ---@param player UICustomLobbyBalancePlayer | nil
    ---@param slot number | nil
    FillHalf = function(self, name, rating, dev, lock, select, player, slot)
        if not player then
            name:SetText("")
            rating:SetText("")
            dev:SetText("")
            lock:SetAlpha(0.0)
            select:SetAlpha(0.0)
            return
        end
        local color = PlayerColor(player)
        name:SetText(player.name)
        name:SetColor(color)
        -- mean + deviation only for rated players (an unrated / AI player's mean is a placeholder)
        if player.pl > 0 then
            rating:SetText(tostring(math.floor(player.mean + 0.5)))
            rating:SetColor(color)
            dev:SetText("(±" .. tostring(math.floor(player.dev + 0.5)) .. ")")
        else
            rating:SetText("")
            dev:SetText("")
        end
        -- closed while frozen, open when not (a click toggles it)
        lock:SetTexture(UIUtil.SkinnableFile('/client/lock_' .. (player.locked and 'on' or 'off') .. '.dds'))
        lock:SetAlpha(1.0)
        -- highlight the half that is the pending swap selection
        select:SetAlpha(slot == self.SelectedSlot and 0.12 or 0.0)
    end,

    --- Paints the position rows + the summary line from the working plan, and enables Apply only when
    --- there is something to apply.
    ---@param self UICustomLobbyBalancePreview
    Render = function(self)
        local result = self.Result

        self.TeamTotalA:SetText(tostring(math.floor(result.totals[1] + 0.5)))
        self.TeamTotalB:SetText(tostring(math.floor(result.totals[2] + 0.5)))
        self.TeamDevA:SetText("(±" .. tostring(math.floor(result.devTotals[1] + 0.5)) .. ")")
        self.TeamDevB:SetText("(±" .. tostring(math.floor(result.devTotals[2] + 0.5)) .. ")")
        self:SetDirectionalGap(self.HeaderGap, self.HeaderArrowL, self.HeaderArrowR,
            math.floor(result.totals[1] + 0.5), math.floor(result.totals[2] + 0.5), HeaderColor)

        -- bottom line: each team's predicted win % (under its total) + the match quality (under the gap)
        if result.winChance then
            self.TeamWinA:SetText(tostring(result.winChance[1]) .. "%")
            self.TeamWinB:SetText(tostring(result.winChance[2]) .. "%")
        else
            self.TeamWinA:SetText("")
            self.TeamWinB:SetText("")
        end
        self.HeaderQuality:SetText(result.quality and (tostring(math.floor(result.quality + 0.5)) .. "%") or "n/a")

        local positions = result.positions or {}
        local rowCount = table.getn(positions)
        for i = 1, MaxRows do
            local row = self.Rows[i]
            if i <= rowCount then
                self:FillRow(row, positions[i], i)
            else
                row.Group:Hide()
            end
        end

        self.Status:SetText(self:StatusLine())
        self:UpdateNav()

        if result.feasible then
            self.ApplyButton:Enable()
        else
            self.ApplyButton:Disable()
        end
    end,

    --- Lights or dims a nav arrow (a dim arrow reads as unavailable — at the first / last candidate).
    ---@param self UICustomLobbyBalancePreview
    ---@param arrow Bitmap
    ---@param enabled boolean
    SetNavArrow = function(self, arrow, enabled)
        arrow:SetAlpha(enabled and 0.12 or 0.0)
        arrow.Label:SetColor(enabled and LabelColor or Style.Color.Transparent)
    end,

    --- Updates the candidate browser: "i / N" + arrow availability. Hidden entirely with one candidate.
    ---@param self UICustomLobbyBalancePreview
    UpdateNav = function(self)
        local count = table.getn(self.Candidates)
        local multiple = count > 1
        self.NavLabel:SetText(multiple and (tostring(self.CandidateIndex) .. " / " .. tostring(count)) or "")
        self:SetNavArrow(self.NavPrev, multiple and self.CandidateIndex > 1)
        self:SetNavArrow(self.NavNext, multiple and self.CandidateIndex < count)
    end,

    --- The status line now carries only situational notes — why it can't balance, the odd one left in
    --- place, and the parties it keeps together. Quality / win / totals live in the header.
    ---@param self UICustomLobbyBalancePreview
    ---@return string
    StatusLine = function(self)
        local result = self.Result
        if result.reason then
            return result.reason
        end
        local notes = {}
        if result.unassigned then
            table.insert(notes, result.unassigned.name .. " stays put (odd count)")
        end
        local parties = {}
        for side = 1, 2 do
            for _, player in ipairs(result.sides[side]) do
                if player.party then
                    parties[player.party] = (parties[player.party] and parties[player.party] .. " + " or "") .. player.name
                end
            end
        end
        for _, names in ipairs(parties) do
            table.insert(notes, "Party: " .. names)
        end
        return table.concat(notes, "  ·  ")
    end,

    --#endregion

    --- Commits the working arrangement (host-authoritative) and closes. The players frozen
    --- here stay frozen in the lobby, so the next balance keeps them too. The lobby stays pinned
    --- (see OnDestroy) so the applied balance holds until the host unpins.
    ---@param self UICustomLobbyBalancePreview
    ApplyAndClose = function(self)
        if self.Result.feasible then
            local _, _, seatTeams = CurrentSnapshot()
            CustomLobbyController.RequestApplyBalance(self.Arrangement, self.Locks, seatTeams)
            self.Applied = true
        end
        self.OnCloseCb()
    end,

    ---@param self UICustomLobbyBalancePreview
    OnDestroy = function(self)
        -- restore the pin state on cancel (anything but a committed Apply); Apply leaves it pinned
        if not self.Applied then
            CustomLobbyController.RequestSetSlotsPinned(self.PriorPinned)
        end
        self.Trash:Destroy()
    end,
}

-------------------------------------------------------------------------------
--#region Singleton + open / close

local Handle = CustomLobbyDialog.CreateHandle()

--- Opens the balance preview over `parent` (host-only entry point — the slots header's balance button).
---@param parent? Control
function Open(parent)
    Handle:Open(parent, function(frame, close)
        return CustomLobbyBalancePreview(frame, { onClose = close })
    end)
end

--- Closes the dialog if open.
function Close()
    Handle:Close()
end

--#endregion

-------------------------------------------------------------------------------
--#region Debugging

function __moduleinfo.OnDirty()
    Close()
end

--#endregion
