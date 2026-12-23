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

-- How the lobby opens a dialog, in one place: the popup, the "one of each at a time" rule, and who has
-- the keyboard.
--
-- The keyboard matters because the engine runs the player's in-game key bindings for any key no control
-- takes — also in the lobby, where those actions have no game to act on and only raise errors, and where
-- a player who rebound Esc couldn't close anything. So something always holds the keyboard:
--   * the dialog on top: Esc closes it, and its content may take other keys (`OnDialogKey`);
--   * with no dialog open, the newest "home" control (`AddHome`): the chat box, or the lobby itself
--     while the chat tab is closed.
-- `RestoreFocus` hands the keyboard back to whichever of these is due, after a dialog closed or a text
-- box lost it.
--
-- Usage, in a dialog's module:
--     local Handle = CustomLobbyDialog.CreateHandle()
--     function Open(parent)
--         Handle:Open(parent, function(parent, close) return Content(parent, close) end)
--     end
--     function Close() Handle:Close() end

local UIUtil = import("/lua/ui/uiutil.lua")
local Tooltip = import("/lua/ui/game/tooltip.lua")
local EscapeHandler = import("/lua/ui/dialogs/eschandler.lua")
local Popup = import("/lua/ui/controls/popups/popup.lua").Popup

-------------------------------------------------------------------------------
--#region Keyboard focus

--- The open dialogs, the topmost last.
---@type { Popup: Popup, TakeFocus: fun(), OnKey?: fun(keyCode: number, event: KeyEvent), Closed?: boolean }[]
local Stack = {}

--- The controls that hold the keyboard while no dialog is open, the preferred one last.
---@type { Owner: Control, TakeFocus: fun() }[]
local Homes = {}

--- Hands the keyboard to the topmost dialog, or to the home control. A frame later, since the engine
--- finishes its own focus handling for a click after the callbacks that lead here.
function RestoreFocus()
    ForkThread(function()
        WaitFrames(1)
        local top = Stack[table.getn(Stack)]
        if top then
            if not IsDestroyed(top.Popup) then
                top.TakeFocus()
            end
            return
        end
        while Homes[1] do
            local home = Homes[table.getn(Homes)]
            if not IsDestroyed(home.Owner) then
                home.TakeFocus()
                return
            end
            table.remove(Homes)
        end
    end)
end

--- Adds a control that holds the keyboard while no dialog is open. The newest one that still exists
--- gets it.
---@param owner Control
---@param takeFocus fun()
function AddHome(owner, takeFocus)
    table.insert(Homes, { Owner = owner, TakeFocus = takeFocus })
    RestoreFocus()
end

--- Makes `control` hold the keyboard: Esc runs the current escape handler, any other key goes to
--- `onKey`. Keys nobody handles stop here instead of reaching the in-game key bindings.
---@param control Control
---@param onKey? fun(keyCode: number, event: KeyEvent)
---@return fun() takeFocus
function CatchKeys(control, onKey)
    local base = control.HandleEvent
    control.HandleEvent = function(self, event)
        if event.Type == 'KeyDown' then
            if event.KeyCode == UIUtil.VK_ESCAPE then
                EscapeHandler.HandleEsc(false)
            elseif onKey then
                -- `KeyCode` is a wx code, which differs from UIUtil's VK_* for the arrow keys
                onKey(event.RawKeyCode or event.KeyCode, event)
            end
            return true
        end
        return base and base(self, event) or false
    end
    return function()
        control:AcquireKeyboardFocus(true)
    end
end

--- Passes a key that a text box has no use for on to the topmost dialog's content, so its list can be
--- walked while the box keeps the cursor.
---@param keyCode number
---@param event KeyEvent
function ForwardKey(keyCode, event)
    local top = Stack[table.getn(Stack)]
    if top and top.OnKey then
        top.OnKey(keyCode, event)
    end
end

--- Tracks an open dialog until it closes, and gives it the keyboard.
---@param popup Popup
---@param takeFocus fun()
---@param onClosed? fun()
---@param onKey? fun(keyCode: number, event: KeyEvent)
local function Track(popup, takeFocus, onClosed, onKey)
    local entry = { Popup = popup, TakeFocus = takeFocus, OnKey = onKey }
    table.insert(Stack, entry)
    -- the button that opened the dialog lies under it now and no longer clears its tooltip
    Tooltip.DestroyMouseoverDisplay()
    local baseOnClosed = popup.OnClosed
    popup.OnClosed = function(self)
        -- `IsDestroyed` still says no right after a dialog closed itself from its own key or button, so a
        -- second close can come through; it would take the escape handler of whatever lies below
        if entry.Closed then
            return
        end
        entry.Closed = true
        baseOnClosed(self)
        table.removeByValue(Stack, entry)
        if onClosed then
            onClosed()
        end
        RestoreFocus()
    end
    takeFocus()
end

--#endregion

-------------------------------------------------------------------------------
--#region Dialogs

--- A dialog's content. Both methods are optional.
---@class UICustomLobbyDialogContent : Control
---@field Initialize? fun(self: UICustomLobbyDialogContent)                    # runs once it is mounted and centred, so it may read geometry
---@field OnDialogKey? fun(self: UICustomLobbyDialogContent, keyCode: number, event: KeyEvent)

--- Holds the one open instance of a dialog.
---@class UICustomLobbyDialogHandle
---@field Popup Popup | false
local Handle = ClassSimple {

    ---@param self UICustomLobbyDialogHandle
    __init = function(self)
        self.Popup = false
    end,

    --- Opens the dialog over `parent`, closing the one already open. `build` creates the content; the
    --- `close` it gets closes this dialog.
    ---@param self UICustomLobbyDialogHandle
    ---@param parent Control | nil
    ---@param build fun(parent: Control, close: fun()): UICustomLobbyDialogContent
    ---@param onClosed? fun()
    Open = function(self, parent, build, onClosed)
        self:Close()
        parent = parent or GetFrame(0)

        local popup
        local content = build(parent, function()
            if popup and not IsDestroyed(popup) then
                popup:Close()
            end
        end)
        popup = Popup(parent, content)
        self.Popup = popup

        local function onKey(keyCode, event)
            if content.OnDialogKey then
                content:OnDialogKey(keyCode, event)
            end
        end
        Track(popup, CatchKeys(popup, onKey), function()
            if self.Popup == popup then
                self.Popup = false
            end
            if onClosed then
                onClosed()
            end
        end, onKey)

        if content.Initialize then
            content:Initialize()
        end
    end,

    --- Closes the dialog if it is open.
    ---@param self UICustomLobbyDialogHandle
    Close = function(self)
        local popup = self.Popup
        self.Popup = false
        if popup and not IsDestroyed(popup) then
            popup:Close()
        end
    end,
}

---@return UICustomLobbyDialogHandle
function CreateHandle()
    return Handle()
end

--- Asks for one line of text. `onInput` gets it on Enter or OK; returning true keeps the prompt open.
--- Esc, Cancel and a click outside dismiss it.
---@param title string
---@param text? string        # the text to start from
---@param onInput fun(text: string): boolean | nil
---@return InputDialog
function Prompt(title, text, onInput)
    local dialog = UIUtil.CreateInputDialog(GetFrame(0), title, function(_, input)
        return onInput(input or "")
    end, nil, text)
    dialog.inputBox:SetFont(UIUtil.bodyFont, 12)
    -- the text box would only clear itself on Esc
    dialog.inputBox.OnEscPressed = function()
        EscapeHandler.HandleEsc(false)
        return true
    end
    Track(dialog, function() dialog.inputBox:AcquireFocus() end)
    return dialog
end

--- Asks a question with one or two buttons. Enter presses the first; Esc the second, or the only one.
--- The dialog closes before the button's callback runs.
---@param text string
---@param okText string
---@param onOk? fun()
---@param cancelText? string
---@param onCancel? fun()
---@return Popup
function Ask(text, okText, onOk, cancelText, onCancel)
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
    local ok = answer(onOk)
    local cancel = cancelText and answer(onCancel) or ok

    popup = UIUtil.QuickDialog(GetFrame(0), text, okText, ok, cancelText, cancelText and cancel or nil, nil, nil, false)
    popup.OnEscapePressed = cancel
    Track(popup, CatchKeys(popup, function(_, event)
        if event.KeyCode == UIUtil.VK_ENTER then
            ok()
        end
    end))
    return popup
end

--#endregion
