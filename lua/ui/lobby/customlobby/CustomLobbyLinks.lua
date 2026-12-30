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

-- The web pages the lobby opens in a browser (a map's or a mod's `url`). Only http(s) links to the
-- allowed hosts below (exact, or a subdomain of one) are offered: a map or mod file is anyone's
-- text, so an arbitrary link would let it send players anywhere. The same list as the map and mod
-- dialogs; add a line to extend.

local AllowedDomains = {
    "github.com",
    "githubusercontent.com",
    "gitlab.com",
    "github.io",
    "faforever.com",
}

--- The lowercased host of a URL (between the scheme and the first `/` or `:`), or "".
---@param url string
---@return string
local function Host(url)
    local rest = string.gsub(string.lower(url), "^https?://", "")
    return (string.gsub(rest, "[/:].*$", ""))
end

--- Whether `url` is an http(s) link to an allowed host (or a subdomain of one).
---@param url any
---@return boolean
function IsAllowed(url)
    if type(url) ~= 'string' or not string.find(string.lower(url), "^https?://") then
        return false
    end
    local host = Host(url)
    for _, domain in AllowedDomains do
        local escaped = string.gsub(domain, "%.", "%%.")
        if host == domain or string.find(host, "%." .. escaped .. "$") then
            return true
        end
    end
    return false
end

--- Opens an allowed `url` in the player's browser; does nothing for any other link. The engine's
--- `OpenURL` only handles `http://`, so an `https://` link is downgraded (the site redirects back).
---@param url any
---@return boolean opened
function Open(url)
    if not IsAllowed(url) then
        return false
    end
    OpenURL((string.gsub(url, "^https://", "http://")))
    return true
end
