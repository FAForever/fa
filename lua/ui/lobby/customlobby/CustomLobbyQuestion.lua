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

-- The lobby's short questions: `Ask` for a yes or no, `Prompt` for a line of text. Both look like the client's
-- dialogs: the text on the left, the buttons on the right under it with the way forward last. `Tell` only says something:
-- a large title with lines under it, all centred.

local UIUtil = import("/lua/ui/uiutil.lua")
local LayoutHelpers = import("/lua/maui/layouthelpers.lua")
local EscapeHandler = import("/lua/ui/dialogs/eschandler.lua")
local WrapText = import("/lua/maui/text.lua").WrapText

local Group = import("/lua/maui/group.lua").Group

local Controls = import("/lua/ui/lobby/customlobby/customlobbycontrols.lua")
local CustomLobbyDialog = import("/lua/ui/lobby/customlobby/customlobbydialog.lua")
local Style = import("/lua/ui/lobby/customlobby/customlobbystyle.lua")

local Layouter = LayoutHelpers.ReusedLayoutFor

--- Unscaled measures. The popup's frame needs a height of 128, which these reach with a single line.
local QuestionWidth = 420
local Inset = 24
local ButtonGap = 32
local LineHeight = 20
local TitleHeight = 40          -- with the gap under it
local ButtonWidth = 110
local MaxInputLength = 200
local TitleSize = Style.Size.Hero + 4

---@class UICustomLobbyQuestionOptions
---@field Title? UnlocalizedString         # large, over the text; everything is centred then
---@field Text UnlocalizedString
---@field Detail? string                    # on lines of its own under the text, brighter than it
---@field Input? string                     # asks for a line of text, starting from this one
---@field OkText UnlocalizedString
---@field OnOk fun()
---@field CancelText? UnlocalizedString
---@field OnCancel fun()

---@class UICustomLobbyQuestion : UICustomLobbyDialogContent
---@field Options UICustomLobbyQuestionOptions
---@field Title Text | false
---@field Lines Text[]
---@field Input Edit | false
---@field Ok UICustomLobbyPlateButton
---@field Cancel UICustomLobbyPlateButton | false
local Question = Class(Group) {

    ---@param self UICustomLobbyQuestion
    ---@param parent Control
    ---@param options UICustomLobbyQuestionOptions
    __init = function(self, parent, options)
        Group.__init(self, parent, "CustomLobbyQuestion")
        self.Options = options

        self.Title = false
        if options.Title then
            self.Title = UIUtil.CreateText(self, options.Title, TitleSize, Style.Font.Title)
            self.Title:SetColor(Style.Color.TextBright)
            self.Title:DisableHitTest()
        end

        self.Lines = {}
        self:AddLines(LOC(options.Text), options.Detail and Style.Color.TextSecondary or Style.Color.TextBright)
        if options.Detail then
            self:AddLines(options.Detail, Style.Color.TextBright)
        end

        self.Input = false
        if options.Input then
            self.Input = Controls.CreateSearchBox(self, options.Input, "", function() end, options.OnOk, options.Text)
            self.Input:SetMaxChars(MaxInputLength)
            self.Input.OnEscPressed = function()
                EscapeHandler.HandleEsc(false)
                return true
            end
        end

        self.Ok = Controls.CreatePlateButton(self, { Label = options.OkText, Primary = true, OnClick = options.OnOk })
        self.Cancel = options.CancelText
            and Controls.CreatePlateButton(self, { Label = options.CancelText, OnClick = options.OnCancel }) or false
    end,

    --- Adds a text under those before it, on as many lines as it needs.
    ---@param self UICustomLobbyQuestion
    ---@param text string
    ---@param color Color
    AddLines = function(self, text, color)
        -- a line to measure with, which becomes the first
        local first = UIUtil.CreateText(self, "", Style.Size.Label, Style.Font.Body)
        local wrapped = WrapText(text, LayoutHelpers.ScaleNumber(QuestionWidth - 2 * Inset), function(part)
            return first:GetStringAdvance(part)
        end)
        for index, part in wrapped do
            local line = index == 1 and first or UIUtil.CreateText(self, "", Style.Size.Label, Style.Font.Body)
            line:SetText(part)
            line:SetColor(color)
            line:DisableHitTest()
            table.insert(self.Lines, line)
        end
    end,

    ---@param self UICustomLobbyQuestion
    __post_init = function(self)
        local below = Inset
        if self.Title then
            Layouter(self.Title):AtHorizontalCenterIn(self):AtTopIn(self, below):End()
            below = below + TitleHeight
        end
        for _, line in ipairs(self.Lines) do
            Layouter(line):AtTopIn(self, below):End()
            if self.Title then
                LayoutHelpers.AtHorizontalCenterIn(line, self)
            else
                LayoutHelpers.AtLeftIn(line, self, Inset)
            end
            below = below + LineHeight
        end
        if self.Input then
            local top = below + Style.Space.Lg + Controls.SearchMargin
            Layouter(self.Input):AtLeftIn(self, Inset + 8):AtRightIn(self, Inset):AtTopIn(self, top)
                :Height(Controls.SearchHeight):ResetWidth():End()
            below = top + Controls.SearchHeight + Controls.SearchMargin
        end
        below = below + ButtonGap

        Layouter(self.Ok):AtTopIn(self, below):Width(ButtonWidth):Height(Controls.PlateHeight):End()
        if self.Title and not self.Cancel then
            LayoutHelpers.AtHorizontalCenterIn(self.Ok, self)
        else
            LayoutHelpers.AtRightIn(self.Ok, self, Inset)
        end
        if self.Cancel then
            Layouter(self.Cancel):AnchorToLeft(self.Ok, Style.Space.Lg):AtTopIn(self, below)
                :Width(ButtonWidth):Height(Controls.PlateHeight):End()
        end
        Layouter(self):Width(QuestionWidth):Height(below + Controls.PlateHeight + Inset):End()
    end,

    --- The text box takes the keyboard, if there is one.
    ---@param self UICustomLobbyQuestion
    ---@return boolean
    TakeFocus = function(self)
        if self.Input then
            self.Input:AcquireFocus()
        end
        return self.Input and true or false
    end,

    --- Enter is the way forward.
    ---@param self UICustomLobbyQuestion
    ---@param keyCode number
    ---@param event KeyEvent
    OnDialogKey = function(self, keyCode, event)
        if event.KeyCode == UIUtil.VK_ENTER then
            self.Options.OnOk()
        end
    end,
}

--- Asks for one line of text. `onInput` gets it on Enter or OK; returning true keeps the prompt open.
--- Esc, Cancel and a click outside dismiss it.
---@param title UnlocalizedString
---@param text? string        # the text to start from
---@param onInput fun(text: string): boolean | nil
---@return Popup
function Prompt(title, text, onInput)
    local popup, question
    local function close()
        if not IsDestroyed(popup) then
            popup:Close()
        end
    end
    popup = CustomLobbyDialog.CreateHandle():Open(GetFrame(0), function(parent)
        question = Question(parent, {
            Text = title,
            Input = text or "",
            OkText = "<LOC _Ok>OK",
            OnOk = function()
                if not onInput(question.Input:GetText() or "") then
                    close()
                end
            end,
            CancelText = "<LOC _Cancel>Cancel",
            OnCancel = close,
        })
        return question
    end)
    return popup
end

--- Opens a question that only its buttons and keys close, which it does before their callback runs.
---@param options UICustomLobbyQuestionOptions      # its callbacks may be missing
---@return Popup
local function Show(options)
    local popup
    local answered = false

    local function answer(callback)
        return function()
            if answered then
                return
            end
            answered = true
            popup:Close()
            if callback then
                callback()
            end
        end
    end
    options.OnOk = answer(options.OnOk)
    options.OnCancel = options.CancelText and answer(options.OnCancel) or options.OnOk

    popup = CustomLobbyDialog.CreateHandle():Open(GetFrame(0), function(parent)
        return Question(parent, options)
    end)
    popup.OnEscapePressed = options.OnCancel
    popup.OnShadowClicked = function() end
    return popup
end

--- Asks a question with one or two buttons. Enter presses the first; Esc the second, or the only one.
--- The dialog closes before the button's callback runs.
---@param text UnlocalizedString
---@param okText UnlocalizedString
---@param onOk? fun()
---@param cancelText? UnlocalizedString
---@param onCancel? fun()
---@return Popup
function Ask(text, okText, onOk, cancelText, onCancel)
    return Show({ Text = text, OkText = okText, OnOk = onOk, CancelText = cancelText, OnCancel = onCancel })
end

--- Tells the player something, with one button. Enter and Esc press it.
---@param title UnlocalizedString
---@param text UnlocalizedString
---@param detail? string      # under the text, as it is
---@param onOk? fun()
---@return Popup
function Tell(title, text, detail, onOk)
    return Show({ Title = title, Text = text, Detail = detail, OkText = "<LOC _Ok>OK", OnOk = onOk })
end
