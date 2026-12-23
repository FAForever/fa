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

-- The Chat tab of the lobby's bottom-left tabbed panel: a scrollable feed of chat lines (fed by
-- CustomLobbyChatModel) over an edit box. Built to the same shape as the Logs tab
-- (../social/CustomLobbyLogsPanel.lua): a `Grid` of fixed-height rows + a vertical scrollbar that
-- sticks to the newest line unless you've scrolled up. The grid is built in `Initialize` because its
-- cell width needs the panel's concrete (post-mount) width.
--
-- The edit box's Enter routes through CustomLobbyChatController.Send — which dispatches a '/'-command or
-- echoes a chat/whisper line optimistically (Pending) and asks the host to relay it. The host's echo
-- reconciles the line to Confirmed (see CustomLobbyChatModel). A line's Status / Kind tints it: Pending
-- dim, Rejected greyed, whispers in their own colour, an observer's public line greyed, system lines
-- muted.
--
-- The feed is interactive: clicking another player's line makes them your whisper target (the input bar
-- shows it; Esc or /all clears it). Up/Down in the box walk the command history. A "new messages" pill
-- appears when lines arrive while you've scrolled up. See ../chat-design.md.
--
-- Long messages **wrap**: each entry's label is word-wrapped to the message-column width (BuildLines +
-- WrapLine, via /lua/maui/text.lua WrapText measured by a hidden font-matched text), and each wrapped
-- line becomes one fixed-height grid row — the time stamp rides only the entry's first line.
--
-- A bottom-left tab content component: created when its tab is selected and destroyed on switch (see
-- ../CustomLobbyTabs.lua), so it's the live panel for its whole lifetime — the model observer just
-- rebuilds it (Refresh is Ready-gated).

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")

local Group = import("/lua/maui/group.lua").Group
local Edit = import("/lua/maui/edit.lua").Edit
local AddUnicodeCharToEditText = import("/lua/utf.lua").AddUnicodeCharToEditText
local EscapeHandler = import("/lua/ui/dialogs/eschandler.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local Grid = import("/lua/maui/grid.lua").Grid
local Bitmap = import("/lua/maui/bitmap.lua").Bitmap


local CustomLobbyChatModel = import("/lua/ui/lobby/customlobby/social/customlobbychatmodel.lua")
local CustomLobbyChatController = import("/lua/ui/lobby/customlobby/social/customlobbychatcontroller.lua")
local CustomLobbyController = import("/lua/ui/lobby/customlobby/customlobbycontroller.lua")
local CustomLobbyLocalModel = import("/lua/ui/lobby/customlobby/models/customlobbylocalmodel.lua")
local CustomLobbyLaunchModel = import("/lua/ui/lobby/customlobby/models/customlobbylaunchmodel.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local WrapText = import("/lua/maui/text.lua").WrapText
local LazyVarDerive = import("/lua/lazyvar.lua").Derive
local Layouter = LayoutHelpers.ReusedLayoutFor

-- the standard scrollbar gutter (matches the Logs panel / ModSelect): the grid reserves these 32px on
-- its right by being that much narrower, and CreateVertScrollbarFor(grid) hangs the bar on grid.Right
-- (offset 0), so it lands in the strip. Reservation lives in the content width, NOT the scrollbar call.
-- layout constants (component-specific; the shared scale is Style.Space)
local ScrollGap = 32
local Pad = Style.Space.Sm
local EditHeight = 20
local EditGap = Style.Space.Md

-- the feed's font size is the player's lobby setting (Story 152); a row is that plus this much
local CustomLobbySettings = import("/lua/ui/lobby/customlobby/customlobbysettings.lua")
local RowLeading = 5
local RowFont = Style.Size.Body   -- the input field and its prompt keep the standard size

-- the input field: a bordered, filled box at the bottom so it's clear where to type
local FieldHeight = 24
local FieldInset = 5                               -- horizontal text padding inside the field
local FieldColor = Style.Color.SurfaceSunken       -- field fill
local FieldBorderColor = Style.Color.BorderSubtle  -- field 1px border
local WhisperBorderColor = Style.Color.WhisperBorder              -- field border tinted while whispering (one-off tint)
local PromptColor = Style.Color.TextFaint          -- the dim "type a message" placeholder

-- the time column (a relative mm:ss stamp at the left of each row, like the Logs tab)
local TimeFont = Style.Size.Tiny
local TimeWidth = 30             -- fits "mm:ss"
local TimeGap = Style.Space.Sm
local TimeColor = Style.Color.TextMuted
local TimeLeft = Pad
local NameLeft = TimeLeft + TimeWidth + TimeGap   -- the message text starts after the time column

-- line colours by status / kind (shared roles → Style.Color; the greyed-red "rejected" is a one-off)
local ChatColor = Style.Color.TextBody         -- a confirmed public chat line
local WhisperColor = Style.Color.Whisper       -- a whisper (to or from)
local ObserverColor = Style.Color.TextSecondary -- a public line from an observer (greyed)
local PendingColor = Style.Color.TextMuted     -- our own line, awaiting the host's echo (dimmed)
local RejectedColor = Style.Color.Rejected               -- the host dropped it (greyed-red, sender only — one-off)
local SystemColor = Style.Color.TextSecondary  -- a local system notice

--- `mm:ss` from a seconds offset (Lua 5.0 — no `%`, use `math.mod`). Mirrors the Logs tab.
---@param seconds number
---@return string
local function FormatClock(seconds)
    local whole = math.floor(seconds)
    return string.format("%02d:%02d", math.floor(whole / 60), math.mod(whole, 60))
end

--- The rendered label + colour for an entry, by kind and status, plus the data a clickable sender name
--- needs. `ctx` carries the viewer's own peer id (to tell an outgoing whisper from an incoming one) and
--- the set of observer owner ids (to grey their public lines). `ClickId` is the peer to whisper when the
--- line is clicked — set only for another real peer's line, false for our own / system lines.
---@param entry UICustomLobbyChatEntry
---@param ctx { LocalId: UILobbyPeerId, Observers: table<UILobbyPeerId, boolean>, PlayerColors: table<UILobbyPeerId, string> }
---@return { Label: string, Color: string, ClickId: UILobbyPeerId | false }
local function RenderEntry(entry, ctx)
    if entry.Kind == 'system' then
        return { Label = entry.Text, Color = SystemColor, ClickId = false }
    end

    local outgoing = entry.SenderId == ctx.LocalId
    local clickId = (not outgoing and entry.SenderId) or false

    if entry.Kind == 'whisper' then
        local label
        if outgoing then
            label = "To " .. (entry.Recipient or "?") .. ": " .. entry.Text
        else
            label = "From " .. (entry.SenderName or "?") .. ": " .. entry.Text
        end
        local color = (entry.Status == 'Pending') and PendingColor or WhisperColor
        return { Label = label, Color = color, ClickId = clickId }
    end

    -- a public chat line
    local label = (entry.SenderName or "?") .. ": " .. entry.Text
    local color = ChatColor
    if entry.Status == 'Pending' then
        color = PendingColor
    elseif entry.Status == 'Rejected' then
        color = RejectedColor
    elseif entry.SenderId and ctx.Observers[entry.SenderId] then
        color = ObserverColor
    elseif entry.SenderId and ctx.PlayerColors[entry.SenderId] then
        -- the "player colour in chat" setting: a seated sender's line in its army colour
        color = ctx.PlayerColors[entry.SenderId]
    end
    return { Label = label, Color = color, ClickId = clickId }
end

---@class UICustomLobbyChatPanel : Group
---@field Trash TrashBag
---@field Ready boolean
---@field Grid Grid | false
---@field RowWidth number          # unscaled row width (recomputed each Refresh from the panel width)
---@field Scrollbar Scrollbar | false
---@field EditFrame Bitmap         # input-field border
---@field EditField Bitmap         # input-field fill (inset 1px inside the border)
---@field EditBox Edit
---@field Prompt Text              # dim placeholder, shown while the box is empty (reflects the whisper target)
---@field Empty Text
---@field Measure Text             # hidden, font-matched text used only to measure widths for wrapping
---@field NewPill Group | false    # "new messages" jump button, shown when lines arrive while scrolled up
---@field PrevTotal number         # entry count at the last Refresh (to detect arrivals while scrolled up)
---@field HistoryCursor number | nil  # index into the model's send history while walking it with Up/Down
---@field Draft string             # the in-progress line saved when history recall starts
---@field EntriesObserver LazyVar
---@field RecipientObserver LazyVar
---@field FeedFont number           # the feed's font size (lobby setting ChatFontSize)
---@field RowHeight number          # one feed row: FeedFont + RowLeading
---@field FontObserver LazyVar
---@field PlayerColorObserver LazyVar
---@diagnostic disable-next-line
local CustomLobbyChatPanel = ClassUI(Bitmap) {

    ---@param self UICustomLobbyChatPanel
    ---@param parent Control
    __init = function(self, parent)
        ---@diagnostic disable-next-line: param-type-mismatch
        Bitmap.__init(self, parent)
        self:SetSolidColor(Style.Color.Transparent)
        self:DisableHitTest()

        self.Trash = TrashBag()
        self.Ready = false
        self.Grid = false
        self.Scrollbar = false
        self.NewPill = false
        self.PrevTotal = 0
        self.HistoryCursor = nil
        self.Draft = ''
        -- the feed's font size and row height, from the lobby setting (re-read when it changes)
        self.FeedFont = CustomLobbySettings.Get('ChatFontSize')()
        self.RowHeight = self.FeedFont + RowLeading

        self.Empty = UIUtil.CreateText(self, "No messages yet", Style.Size.Body, Style.Font.Body)
        self.Empty:SetColor(Style.Color.TextFaint)
        self.Empty:DisableHitTest()
        self.Empty:Hide()

        -- a hidden, font-matched text whose :GetStringAdvance measures wrap widths (same font/size as a
        -- row's message text, so the measurement matches what's rendered)
        self.Measure = UIUtil.CreateText(self, "", self.FeedFont, Style.Font.Body)
        self.Measure:DisableHitTest()
        self.Measure:Hide()

        -- a bordered, filled input field at the bottom so it's clear where to type. Created before the
        -- edit box (and prompt) so they render on top of it (sibling depth follows creation order).
        self.EditFrame = Bitmap(self)
        self.EditFrame:SetSolidColor(FieldBorderColor)
        self.EditFrame:DisableHitTest()
        self.EditField = Bitmap(self)
        self.EditField:SetSolidColor(FieldColor)
        self.EditField:DisableHitTest()

        self.EditBox = Edit(self)
        -- `SetupEditStd` reads the control's bounds before `__post_init` runs; seed placeholder values
        -- so it doesn't trip the default circular Left/Right/Width chain (see /lua/ui/CLAUDE.md § 1).
        Layouter(self.EditBox):Left(0):Top(0):Width(200):Height(EditHeight):End()
        UIUtil.SetupEditStd(self.EditBox,
            UIUtil.fontColor, nil, UIUtil.highlightColor,
            UIUtil.highlightColor, Style.Font.Body, Style.Size.Label, 200)
        self.EditBox:ShowBackground(false)
        self.EditBox:SetText('')

        -- a dim placeholder shown while the box is empty (hidden as soon as there's text)
        self.Prompt = UIUtil.CreateText(self, "<LOC customlobby_0046>Type a message...", RowFont, Style.Font.Body)
        self.Prompt:SetColor(PromptColor)
        self.Prompt:DisableHitTest()

        self.EditBox.OnEnterPressed = function(_, text)
            if text and text ~= '' then
                CustomLobbyChatController.Send(text)
            end
            self.EditBox:SetText('')
            self.Prompt:Show()
            self.HistoryCursor = nil   -- a fresh send leaves history recall
        end
        self.EditBox.OnTextChanged = function(_, newText)
            if newText and newText ~= '' then
                self.Prompt:Hide()
            else
                self.Prompt:Show()
            end
        end
        -- a typed character leaves history recall (programmatic SetText during recall doesn't reach here)
        self.EditBox.OnCharPressed = function(_, charcode)
            self.HistoryCursor = nil
            return false
        end
        -- Up/Down walk the send history. AddUnicodeCharToEditText first keeps umlauts that arrive via the
        -- non-text path (mirrors the in-game ChatEditInterface).
        self.EditBox.OnNonTextKeyPressed = function(editbox, keycode, event)
            AddUnicodeCharToEditText(editbox, keycode)
            if keycode == UIUtil.VK_UP then
                self:RecallHistory(-1)
            elseif keycode == UIUtil.VK_DOWN then
                self:RecallHistory(1)
            end
        end
        -- Esc cancels a whisper target (back to public), then clears the box, then asks to leave
        self.EditBox.OnEscPressed = function(control, text)
            if CustomLobbyChatModel.GetSingleton().Recipient() ~= 'all' then
                CustomLobbyChatController.SetRecipient('all')
            elseif text ~= '' then
                control:SetText('')
            else
                EscapeHandler.HandleEsc(false)
            end
            return true
        end
        -- the chat box holds the keyboard while no dialog does, so a player can just type
        self.EditBox.OnLoseKeyboardFocus = function()
            CustomLobbyDialog.RestoreFocus()
        end

        -- created/destroyed with its tab, so always the live panel while it exists — the observer just
        -- rebuilds (Refresh is Ready-gated until Initialize builds the grid)
        self.EntriesObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyChatModel.GetSingleton().Entries, function(entriesLazy)
                entriesLazy()
                self:Refresh()
            end))
        -- the input bar reflects the current whisper target
        self.RecipientObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbyChatModel.GetSingleton().Recipient, function(recipientLazy)
                self:RefreshRecipient(recipientLazy())
            end))
        -- the lobby settings: a new font size rebuilds the grid (its row height is fixed at creation);
        -- the player-colour switch just re-renders the lines
        self.FontObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbySettings.Get('ChatFontSize'), function(sizeLazy)
                self:OnFontSizeChanged(sizeLazy())
            end))
        self.PlayerColorObserver = self.Trash:Add(
            LazyVarDerive(CustomLobbySettings.Get('ChatPlayerColor'), function(colorLazy)
                colorLazy()
                self:Refresh()
            end))
    end,

    --- Applies a new feed font size: re-fonts the measuring text and, once built, rebuilds the grid
    --- with the new row height and re-renders.
    ---@param self UICustomLobbyChatPanel
    ---@param size number
    OnFontSizeChanged = function(self, size)
        if size == self.FeedFont then
            return
        end
        self.FeedFont = size
        self.RowHeight = size + RowLeading
        self.Measure:SetFont(Style.Font.Body, size)
        if not self.Grid then
            return
        end
        -- the "new messages" pill is anchored to the grid, so it is rebuilt with it
        if self.NewPill then
            self.NewPill:Destroy()
            self.NewPill = false
        end
        self.Scrollbar:Destroy()
        self.Grid:Destroy()
        self:BuildGrid()
        self:CreateNewPill()
        self:Refresh()
    end,

    ---@param self UICustomLobbyChatPanel
    __post_init = function(self, parent)
        Layouter(self):Fill(parent):End()
        -- the input field (border + inset fill) pinned to the bottom
        Layouter(self.EditFrame)
            :AtLeftIn(self, Pad):AtRightIn(self, Pad)
            :AtBottomIn(self, Pad):Height(FieldHeight)
            :End()
        Layouter(self.EditField)
            :AtLeftIn(self.EditFrame, 1):AtRightIn(self.EditFrame, 1)
            :AtTopIn(self.EditFrame, 1):AtBottomIn(self.EditFrame, 1)
            :End()

        -- The `__init` placeholder pinned Left/Top/Width/Height (so SetupEditStd could read bounds).
        -- Override every one here, and ResetWidth to drop the placeholder's concrete Width(200);
        -- AtVerticalCenterIn re-sets Top (off the placeholder's 0), centring the box in the field.
        Layouter(self.EditBox)
            :AtLeftIn(self.EditField, FieldInset):AtRightIn(self.EditField, FieldInset):ResetWidth()
            :Height(EditHeight):AtTopIn(self.EditField, Pad)
            :End()
        Layouter(self.Prompt):AtLeftIn(self.EditField, FieldInset):AtTopIn(self.EditField, Pad):End()

        Layouter(self.Empty):AtLeftIn(self, Style.Space.Md):AtTopIn(self, Pad):End()
        Layouter(self.Measure):AtLeftTopIn(self, 0):End()   -- hidden; only its font metrics are used
    end,

    --- Builds the scrollable grid (its cell width needs the panel's concrete width) + scrollbar + the
    --- "new messages" pill, and does the first render. Three-phase init (/lua/ui/CLAUDE.md § 1).
    ---@param self UICustomLobbyChatPanel
    Initialize = function(self)
        self.Ready = true

        -- Chat is the default tab, so this can run during the initial mount before the panel's width
        -- has settled. So anchor the grid's edges **reactively** into the panel (left+right insets,
        -- reserving the scrollbar gutter) rather than baking a fixed width from a possibly-stale
        -- `self.Width()` — the scrollbar attaches to `grid.Right`, so a stale right edge throws the bar
        -- way off.
        --
        -- The Grid hides any item outside its visible window; the visible **column** count is
        -- `floor(gridWidth / itemWidth)`, so if itemWidth ever exceeds the grid's content width the count
        -- is 0 and EVERY row is hidden (rows present, nothing drawn). This is a single-column list, so the
        -- column stride is irrelevant — pass itemWidth = 1 to guarantee ≥ 1 visible column regardless of
        -- width/timing; the rows are sized from the real content width in Refresh.
        self.RowWidth = self:ComputeRowWidth()
        self:BuildGrid()

        self:CreateNewPill()
        self:Refresh()

        CustomLobbyDialog.AddHome(self.EditBox, function() self.EditBox:AcquireFocus() end)
    end,

    --- Creates the feed grid (rows of the current `RowHeight`) and its scrollbar. Also called again by
    --- `OnFontSizeChanged`, after the old pair is destroyed, since a Grid's item height is fixed.
    ---@param self UICustomLobbyChatPanel
    BuildGrid = function(self)
        self.Grid = Grid(self, 1, self.RowHeight)
        Layouter(self.Grid)
            :AtLeftIn(self, Pad):AtRightIn(self, ScrollGap)
            :AtTopIn(self, Pad):AnchorToTop(self.EditFrame, EditGap)
            :End()
        self.Scrollbar = UIUtil.CreateVertScrollbarFor(self.Grid)
        self.Scrollbar:Hide()   -- shown by UpdateScrollbar only when the feed overflows
        -- let the wheel scroll the grid when the cursor is over the rows, not just over the scrollbar
        UIUtil.ForwardWheelToScroll(self.Grid, self.Grid)
    end,

    --- The grid's content width (panel width minus the left pad and the scrollbar gutter), unscaled,
    --- for row sizing. Matches the grid's `:AtLeftIn(self, Pad):AtRightIn(self, ScrollGap)` insets so a
    --- row spans exactly the visible feed. Clamped so an early/unsettled read can't go negative.
    ---@param self UICustomLobbyChatPanel
    ---@return number
    ComputeRowWidth = function(self)
        local scale = LayoutHelpers.GetPixelScaleFactor()
        return math.max(32, math.floor((self.Right() - self.Left()) / scale) - Pad - ScrollGap)
    end,

    --- Updates the input bar for the current send target: a tinted border + a "whisper to X" prompt when
    --- a target is set, the plain look when public. Driven by the Recipient observer.
    ---@param self UICustomLobbyChatPanel
    ---@param recipient string
    RefreshRecipient = function(self, recipient)
        if recipient and recipient ~= 'all' then
            local name = CustomLobbyController.FindNameForOwner(recipient)
            self.Prompt:SetText("Whisper to " .. name .. "…  (Esc to cancel)")
            self.EditFrame:SetSolidColor(WhisperBorderColor)
        else
            self.Prompt:SetText(LOC("<LOC customlobby_0046>Type a message..."))
            self.EditFrame:SetSolidColor(FieldBorderColor)
        end
    end,

    --- Walks the send history with Up (dir -1, older) / Down (dir +1, newer). The first Up saves the
    --- in-progress line; stepping past the newest restores it and leaves recall.
    ---@param self UICustomLobbyChatPanel
    ---@param dir number
    RecallHistory = function(self, dir)
        local history = CustomLobbyChatModel.GetSingleton().History
        local count = table.getn(history)
        if count == 0 then
            return
        end
        if self.HistoryCursor == nil then
            if dir > 0 then
                return   -- Down with no active recall: nothing to do
            end
            self.Draft = self.EditBox:GetText() or ''
            self.HistoryCursor = count
        else
            self.HistoryCursor = self.HistoryCursor + dir
        end

        if self.HistoryCursor < 1 then
            self.HistoryCursor = 1
        elseif self.HistoryCursor > count then
            self.HistoryCursor = nil
            self.EditBox:SetText(self.Draft or '')
            return
        end
        self.EditBox:SetText(history[self.HistoryCursor])
    end,

    --- Rebuilds the list from the current entries, keeping the view pinned to the newest line unless the
    --- user has scrolled up (in which case the "new messages" pill appears instead).
    ---@param self UICustomLobbyChatPanel
    Refresh = function(self)
        if not self.Ready or not self.Grid then
            return
        end

        -- the panel only exists while the Chat tab is open, so a render means the feed is being viewed:
        -- clear the unread count (the badge in CustomLobbyInterface reads TotalCount - SeenTotal)
        CustomLobbyChatModel.MarkSeen(CustomLobbyChatModel.GetSingleton())

        -- recompute the row width from the (now-settled) panel width so rows size correctly even if the
        -- first Initialize ran before the layout settled
        self.RowWidth = self:ComputeRowWidth()

        -- flatten entries into visual lines (one per wrapped line); a long message spans several rows
        local lines = self:BuildLines(CustomLobbyChatModel.GetSingleton().Entries())
        local total = table.getn(lines)

        -- Bottom-align the feed (chat grows upward from the input box). A Grid renders rows top-down, so
        -- a few lines would otherwise float at the top of the tall area, far from the edit box. Pin the
        -- grid's bottom to the edit box (done in Initialize) and float its top so the grid is only as
        -- tall as its rows — capped at the available height, beyond which it fills and scrolls.
        local rowsHeight = total * LayoutHelpers.ScaleNumber(self.RowHeight)
        local availableHeight = self.EditFrame.Top() - self.Top() - LayoutHelpers.ScaleNumber(Pad + EditGap)
        LayoutHelpers.SetHeight(self.Grid, math.max(0, math.min(rowsHeight, availableHeight)))

        -- were we at (or near) the bottom before the rebuild? if so, stick to the bottom after
        local _, rangeMax, _, visibleMax = self.Grid:GetScrollValues("Vert")
        local stick = visibleMax >= rangeMax - 1

        self.Grid:DeleteAndDestroyAll(true)
        if total == 0 then
            self.Empty:Show()
            self.Grid:EndBatch()
            self:UpdateScrollbar()
            self:ShowNewPill(false)
            self.PrevTotal = 0
            return
        end
        self.Empty:Hide()

        self.Grid:AppendCols(1, true)
        self.Grid:AppendRows(total, true)
        for index, line in lines do
            self.Grid:SetItem(self:CreateRow(line), 1, index, true)
        end
        self.Grid:EndBatch()

        if stick then
            self.Grid:ScrollSetTop("Vert", total)
            self:ShowNewPill(false)
        elseif total > self.PrevTotal then
            -- new lines arrived while the user was reading older ones: nudge without yanking the view
            self:ShowNewPill(true)
        end
        self.PrevTotal = total
        self:UpdateScrollbar()
    end,

    --- Flattens the entries into renderable lines: each entry's label is wrapped to the message-column
    --- width, yielding one descriptor per wrapped line. The time stamp and the whisper click-target ride
    --- the entry's first line; continuation lines align under the message column with no stamp.
    ---@param self UICustomLobbyChatPanel
    ---@param entries UICustomLobbyChatEntry[]
    ---@return { Stamp: string | false, Text: string, Color: string, ClickId: UILobbyPeerId | false }[]
    BuildLines = function(self, entries)
        local width = LayoutHelpers.ScaleNumber(self.RowWidth - NameLeft - Pad)
        local start = CustomLobbyChatModel.GetStartTime()
        local ctx = {
            LocalId = CustomLobbyLocalModel.GetSingleton().LocalPeerId(),
            Observers = self:ObserverSet(),
            PlayerColors = self:PlayerColorMap(),
        }
        local lines = {}
        for _, entry in entries do
            local rendered = RenderEntry(entry, ctx)
            local stamp = FormatClock(entry.Time - start)
            local wrapped = self:WrapLine(rendered.Label, width)
            for i, text in wrapped do
                table.insert(lines, {
                    Stamp = (i == 1) and stamp or false,
                    Text = text,
                    Color = rendered.Color,
                    -- clickable to whisper the sender, only on the entry's first line
                    ClickId = (i == 1) and rendered.ClickId or false,
                })
            end
        end
        return lines
    end,

    --- The set (owner id -> true) of observer peers, so their public lines render greyed.
    ---@param self UICustomLobbyChatPanel
    ---@return table<UILobbyPeerId, boolean>
    ObserverSet = function(self)
        local set = {}
        for _, observer in CustomLobbyLaunchModel.GetSingleton().Observers() do
            if observer.OwnerID then
                set[observer.OwnerID] = true
            end
        end
        return set
    end,

    --- The army colour (hex) of each seated human, by owner id — empty while the "player colour in
    --- chat" setting is off, so every line keeps the plain chat colour.
    ---@param self UICustomLobbyChatPanel
    ---@return table<UILobbyPeerId, string>
    PlayerColorMap = function(self)
        local map = {}
        if not CustomLobbySettings.Get('ChatPlayerColor')() then
            return map
        end
        local colors = import("/lua/gamecolors.lua").GameColors.PlayerColors
        local launch = CustomLobbyLaunchModel.GetSingleton()
        for slot = 1, CustomLobbyLaunchModel.MaxSlots do
            local player = launch.Players[slot]()
            if player and player.Human and player.OwnerID and colors[player.PlayerColor] then
                map[player.OwnerID] = colors[player.PlayerColor]
            end
        end
        return map
    end,

    --- Wraps `label` to `width` (actual pixels) via the hidden measuring text. Never returns empty.
    ---@param self UICustomLobbyChatPanel
    ---@param label string
    ---@param width number
    ---@return string[]
    WrapLine = function(self, label, width)
        if width < 1 then
            return { label }
        end
        local measure = self.Measure
        local lines = WrapText(label, width, function(chunk) return measure:GetStringAdvance(chunk) end)
        if table.empty(lines) then
            lines = { label }
        end
        return lines
    end,

    --- Shows the scrollbar only when the list overflows.
    ---@param self UICustomLobbyChatPanel
    UpdateScrollbar = function(self)
        if not self.Scrollbar then
            return
        end
        if self.Grid and self.Grid:IsScrollable("Vert") then
            self.Scrollbar:Show()
        else
            self.Scrollbar:Hide()
        end
    end,

    --- Builds one rendered row: the wrapped text in the message column, tinted by status/kind, with the
    --- mm:ss stamp at the left only on an entry's first line. A line that can be whispered (another
    --- player's, first line) gets a hover highlight and a click that targets that player. Private.
    ---@param self UICustomLobbyChatPanel
    ---@param line { Stamp: string | false, Text: string, Color: string, ClickId: UILobbyPeerId | false }
    ---@return Group
    CreateRow = function(self, line)
        local row = Group(self.Grid, "CustomLobbyChatRow")
        LayoutHelpers.SetDimensions(row, self.RowWidth, self.RowHeight)

        -- a faint highlight + click target for a whisperable line (created first so the text draws atop it)
        if line.ClickId then
            local highlight = Style.HoverOverlay(row)
            Layouter(highlight):Fill(row):End()

            row:EnableHitTest()
            row.HandleEvent = function(_, event)
                if event.Type == 'MouseEnter' then
                    highlight:SetHovered(true)
                elseif event.Type == 'MouseExit' then
                    highlight:SetHovered(false)
                elseif event.Type == 'ButtonPress' and event.Modifiers.Left then
                    CustomLobbyChatController.SetRecipient(line.ClickId)
                    self.EditBox:AcquireFocus()
                    return true
                end
                return false
            end
        end

        if line.Stamp then
            local time = UIUtil.CreateText(row, line.Stamp, TimeFont, Style.Font.Body)
            time:SetColor(TimeColor)
            time:DisableHitTest()
            Layouter(time):AtLeftIn(row, TimeLeft):AtVerticalCenterIn(row):End()
        end

        local text = UIUtil.CreateText(row, line.Text, self.FeedFont, Style.Font.Body)
        text:SetColor(line.Color)
        text:DisableHitTest()
        Layouter(text):AtLeftIn(row, NameLeft):AtRightIn(row, Pad):AtVerticalCenterIn(row):End()

        return row
    end,

    --- Builds the "new messages" pill — a small centred button near the input box that jumps the feed to
    --- the newest line. Hidden until lines arrive while the user has scrolled up.
    ---@param self UICustomLobbyChatPanel
    CreateNewPill = function(self)
        -- parented to the panel (not the grid) so the grid's per-refresh DeleteAndDestroyAll can't take
        -- it with the rows; anchored over the grid's bottom. Created after the grid, so it draws on top.
        local pill = Group(self, "CustomLobbyChatNewPill")
        local back = Style.Surface(pill, 'scrim')
        Layouter(back):Fill(pill):End()
        local label = UIUtil.CreateText(pill, "↓ New messages", Style.Size.Small, Style.Font.Body)
        label:SetColor(Style.Color.TextBright)
        label:DisableHitTest()
        Layouter(label):AtHorizontalCenterIn(pill):AtVerticalCenterIn(pill):End()
        -- a fixed pill size (reading label.Width() here can be 0 before the text lays out)
        LayoutHelpers.SetDimensions(pill, 132, self.RowHeight + 6)
        Layouter(pill)
            :AtHorizontalCenterIn(self.Grid)
            :AtBottomIn(self.Grid, 2)
            :End()
        pill:EnableHitTest()
        back:DisableHitTest()
        pill.HandleEvent = function(_, event)
            if event.Type == 'ButtonPress' and event.Modifiers.Left then
                if self.Grid then
                    self.Grid:ScrollSetTop("Vert", self.PrevTotal)
                end
                self:ShowNewPill(false)
                return true
            end
            return false
        end
        pill:Hide()
        self.NewPill = pill
    end,

    --- Shows or hides the "new messages" pill.
    ---@param self UICustomLobbyChatPanel
    ---@param show boolean
    ShowNewPill = function(self, show)
        if not self.NewPill then
            return
        end
        if show then
            self.NewPill:Show()
        else
            self.NewPill:Hide()
        end
    end,

    ---@param self UICustomLobbyChatPanel
    OnDestroy = function(self)
        self.Trash:Destroy()
        CustomLobbyDialog.RestoreFocus()
    end,
}

---@param parent Control
---@return UICustomLobbyChatPanel
Create = function(parent)
    return CustomLobbyChatPanel(parent)
end
