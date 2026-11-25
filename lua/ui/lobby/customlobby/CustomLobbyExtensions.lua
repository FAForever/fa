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

-- The custom lobby's **public mod-extension surface** (Story L184 — a moddable lobby UI).
--
-- A UI mod extends the lobby by calling the named `Add*` points here, *not* by reaching into the
-- lobby's internals or monkey-patching globals (the fragility the rebuild set out to kill). Each
-- point appends to a declarative list the lobby already builds, so there is no new rendering path and
-- a mod can never corrupt the synced state — it composes at a defined seam, nothing more.
--
-- This is deliberately a **small, stable facade**: it is the single import a mod needs, and it
-- forwards to whichever internal registry owns that seam. Keeping the surface here (rather than
-- having mods import the internal registries directly) means the internals can move without breaking
-- mods, and the set of supported extension points is discoverable in one place.
--
-- **Scope today.** Only the chat-command point is live — it reuses the existing
-- `social/commands/CustomLobbyChatCommandRegistry`, which already has a public `Register`, so this is
-- a safe, self-contained first delivery that proves the pattern without touching synced state. The
-- further points (a bottom-left tab, a slot context-menu item, a preview/header tool) are designed
-- but **not yet exposed** — each is a public API the project would have to keep stable for modders, a
-- maintenance commitment that is the maintainer's call. See
-- `design/moddable-lobby-and-mod-dependencies.md` (the item-58 design note) for the full shape and
-- the stubs below marking what comes next.
--
-- **When to call.** From a UI mod's load (the lobby UI imports run when the lobby opens). The
-- chat-command registry installs its builtins lazily and never clears earlier registrations, so a
-- command added here is available for the rest of the session.

local CustomLobbyChatCommandRegistry = import("/lua/ui/lobby/customlobby/social/commands/customlobbychatcommandregistry.lua")

--- Registers a chat slash-command with the lobby (Story L184). `command` is a
--- `UICustomLobbyChatCommand` (see `social/commands/CustomLobbyChatCommandRegistry`): a `Name` (no
--- leading slash), optional `Aliases`, an optional `Accept(context)` gate, and an `Execute` that runs
--- the command locally — it is never broadcast. Replacing an existing name is allowed (last wins), so
--- a mod can override a builtin if it means to.
---@param command UICustomLobbyChatCommand
function AddChatCommand(command)
    CustomLobbyChatCommandRegistry.EnsureInstalled()
    CustomLobbyChatCommandRegistry.Register(command)
end

-- --- (designed, not yet exposed — awaits the maintainer's sign-off on the stable API; see the design
-- --- note) a bottom-left tab, a slot context-menu item, a preview/header tool. Each would forward to
-- --- the list its owning component already reads (CustomLobbyTabs / CustomLobbyMenus / the tool strips).
-- function AddSocialTab(tab) ... end
-- function AddSlotMenuItem(item) ... end
