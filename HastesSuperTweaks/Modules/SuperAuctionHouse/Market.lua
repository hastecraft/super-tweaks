-- The market index: every saved price as flat lists, for what's worked out across all prices (smart lists, what a
-- scan found, CSV export, and shared tooltips). Read a moment at a time over frames, kept while something uses it and
-- dropped a minute after the last use. Nothing runs while the window is closed.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local M = {}
S.Market = M

local K = S.Kit
local P

local floor = math.floor
local match, gmatch, find, byte = string.match, string.gmatch, string.find, string.byte
local tonumber, type, next, pairs = tonumber, type, next, pairs

---------------------------------------------------------------------------
-- Long work, a moment each frame. M.Each(n, step, done) runs step(i) for i = 1 to n over as many frames as that
-- takes, then done(). It returns the job; M.Stop(job) ends one without its done().
---------------------------------------------------------------------------
local STEP_MS = 2
local STEP_CHECK = 32
local jobs = setmetatable({}, { __mode = "k" })

function M.Stop(job)
    if not job then return end
    job.stopped = true
    jobs[job] = nil
end

function M.Each(n, step, done)
    local job = {}
    local at = 1
    jobs[job] = true
    local function run()
        if job.stopped then return end
        local deadline = debugprofilestop() + STEP_MS
        while at <= n do
            step(at)
            at = at + 1
            if job.stopped then return end
            if at % STEP_CHECK == 0 and debugprofilestop() > deadline then break end
        end
        if at > n then
            M.Stop(job)
            if done then done() end
        else
            C_Timer.After(0, run)
        end
    end
    C_Timer.After(0, run)
    return job
end

---------------------------------------------------------------------------
-- The index: one place per saved price. An item's per-level prices are left out: its own key holds the lowest of them.
---------------------------------------------------------------------------
local RECENT = 2
local DEAL = -0.3
local DEAL_FLOOR = 100
local DROP_AFTER = 60

local keys, posOf, texts, usual, avail, days = {}, {}, {}, {}, {}, {}
local count, latest = 0, 0
local indexRealm
local stale = true
local building
local waiting = {}
local lastUse, dropQueued = 0, false

-- Only the index's own read stops: the other jobs are their callers', who'd wait for their done() for good.
local function Reset()
    M.Stop(building)
    building = nil
    keys, posOf, texts, usual, avail, days = {}, {}, {}, {}, {}, {}
    count, latest, indexRealm, stale = 0, 0, nil, true
end

local function CheckDrop()
    dropQueued = false
    if not indexRealm then return end
    local idle = GetTime() - lastUse
    if next(jobs) then idle = 0 end
    if idle < DROP_AFTER - 0.5 then
        dropQueued = true
        C_Timer.After(DROP_AFTER - idle, CheckDrop)
    else
        Reset()
    end
end

function M.Touch()
    lastUse = GetTime()
    if not dropQueued then
        dropQueued = true
        C_Timer.After(DROP_AFTER, CheckDrop)
    end
end

local function Read(i, text)
    texts[i] = text
    local day, onSale = match(text, "^(%d+):%d+:%d+:(%d+)")
    day, onSale = tonumber(day) or 0, tonumber(onSale) or 0
    local usualPrice = 0
    if find(text, ";", 1, true) then
        local total, earlier = 0, -1
        for low in gmatch(text, "%d+:%d+:(%d+):%d+") do
            earlier = earlier + 1
            if earlier > 0 then total = total + tonumber(low) end
        end
        if earlier > 0 then usualPrice = floor(total / earlier) end
    end
    usual[i], avail[i], days[i] = usualPrice, onSale, day
    if day > latest then latest = day end
end

local function Answer()
    local list = waiting
    waiting = {}
    for i = 1, #list do securecallfunction(list[i]) end
end

-- An asynchronous Ensure returns its callback as a cancellation handle. The shared index is still
-- needed if, for example, the Desk or a scan is waiting for it too.
function M.Unwait(done)
    if not done or not building then return end
    for i = 1, #waiting do
        if waiting[i] == done then
            table.remove(waiting, i)
            if not waiting[1] then
                M.Stop(building)
                building, stale = nil, true
            end
            return
        end
    end
end

function M.Ensure(done)
    M.Touch()
    if done then waiting[#waiting + 1] = done end
    local r = S.Prices.Realm()
    -- Also in the middle of a read: the realm's prices were cleared.
    if r ~= indexRealm then
        Reset()
        indexRealm = r
    end
    if building then return done end
    if not r or not stale then return Answer() end
    stale = false
    for key in pairs(r.p) do
        if not posOf[key] and (type(key) == "number" or byte(key) ~= 103) then
            count = count + 1
            keys[count], posOf[key] = key, count
            usual[count], avail[count], days[count] = 0, 0, 0
        end
    end
    local h = r.h
    building = M.Each(count, function(i)
        local text = h[keys[i]]
        if text and text ~= texts[i] then Read(i, text) end
    end, function()
        building = nil
        Answer()
    end)
    return done
end

function M.Index() return keys, usual, avail, days, count, latest end

function M.Recent(pos) return days[pos] >= latest - RECENT end

function M.IsDeal(price, usualPrice)
    return usualPrice >= DEAL_FLOOR and (price - usualPrice) / usualPrice <= DEAL
end

function M.LinkOf(key)
    if type(key) == "number" then return "item:" .. key end
    local itemID, suffix = match(key, "^s:(%d+):(%-?%d+)$")
    if itemID then return "item:" .. itemID .. "::::::" .. suffix end
end

local AGE = setmetatable({ [0] = "Today", [1] = "Yesterday" }, { __index = function(t, age)
    local text = age .. " days ago"
    t[age] = text
    return text
end })

function M.AgeText(age) return age and AGE[age] or "" end

local SMALL_CHANGE = 0.05
function M.ChangeColor(change)
    if not change then return nil end
    P = P or K.Palette()
    return change <= -SMALL_CHANGE and K.GAIN or change >= SMALL_CHANGE and K.LOSS or P.muted
end

function M.Describe(e, pos, today)
    local key = keys[pos]
    local name, quality = S.Prices.NameOf(key)
    local price, usualPrice = indexRealm.p[key], usual[pos]
    local age = today - days[pos]
    e.key, e.name, e.quality = key, name or ("Item " .. tostring(key)), quality or 1
    e.price, e.usual = price, usualPrice > 0 and usualPrice or nil
    e.change = usualPrice > 0 and (price - usualPrice) / usualPrice or nil
    e.available, e.age = avail[pos], age > 0 and age or 0
    return e
end

local LABEL_R, LABEL_G, LABEL_B = 0.62, 0.74, 0.86
function M.Tip(owner, key, name)
    local link = M.LinkOf(key)
    if link then
        K.ItemTip(owner, link)
    else
        GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
        GameTooltip:SetText(name or "")
    end
    local series = S.Prices.Series(key)
    if not series then return end
    local low, high = series[1], series[1]
    for i = 2, #series do
        local value = series[i]
        if value < low then low = value elseif value > high then high = value end
    end
    GameTooltip:AddDoubleLine("Lowest saved", K.Money(low), LABEL_R, LABEL_G, LABEL_B, 1, 1, 1)
    GameTooltip:AddDoubleLine("Highest saved", K.Money(high), LABEL_R, LABEL_G, LABEL_B, 1, 1, 1)
    GameTooltip:Show()
end

S.WhenOn(function()
    S.Prices.Listen("market", function()
        stale = true
    end)
end)

S.WhenOff(function()
    for job in pairs(jobs) do M.Stop(job) end
    Reset()
    waiting = {}
end)
