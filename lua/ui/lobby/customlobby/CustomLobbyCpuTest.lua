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

-- The CPU rating of the local machine, as in the FAF lobby: how long it takes for some busy work, in
-- hundredths of a second. 0 is the fastest and 450 the slowest that is shown. It belongs to the machine and
-- is kept in the same preference, so the test runs once and then only when the player asks for it.

local Preference = 'CPUBenchmark'
local Runs = 3

--- The slowest rating that is shown.
MaxRating = 450

--- The busy work. It yields now and then so the lobby stays usable. The numbers must not change: they make
--- ratings comparable with everyone's from before.
---@param isAborted fun(): boolean
---@return number | nil     # nil when aborted
local function Work(isAborted)
    local TableInsert = table.insert
    local totalTime, countTime = 0, 0
    local j, k, l, m
    local n = {}
    for h = 1, 24 do
        if isAborted() then
            return nil
        end

        local lastTime = GetSystemTimeSeconds()
        for i = 1.0, 30.4, 0.0008 do
            j = i + i
            k = i * i
            l = k / j
            m = j - i
            j = math.pow(i, 4)
            l = -i
            m = { '1234567890', 'ABCDEFGHIJKLMNOPQRSTUVWXYZ', true }
            TableInsert(m, '1234567890')
            k = i < j
            k = i == j
            k = i <= j
            k = not k
            n[tostring(i)] = m
        end
        totalTime = totalTime + GetSystemTimeSeconds() - lastTime

        if totalTime > countTime then
            countTime = totalTime + .125
            WaitFrames(1)
        end
    end
    return math.ceil(totalTime * 100)
end

--- The rating of an earlier test, if there was one.
---@return number | nil
function GetSaved()
    return GetPreference(Preference)
end

--- Tests the machine and keeps the best of a few runs. Call it from a thread.
---@param isAborted fun(): boolean     # whether the lobby is gone
---@return number | nil                # nil when aborted
function Run(isAborted)
    local best
    for run = 1, Runs do
        local rating = Work(isAborted)
        if not rating then
            return nil
        end
        best = math.min(best or rating, rating)
    end
    SetPreference(Preference, best)
    return best
end
