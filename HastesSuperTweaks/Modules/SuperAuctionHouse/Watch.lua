-- The watchlist: items you keep an eye on, by price key, each with the prices you want to hear about. Kept per realm,
-- since prices are.
--   watch[realm][key] = { n = name, below = copper or nil, above = copper or nil, t = when it was added,
--                         s = the alert its price is at (1: at or under, 2: at or over), so each is said once }
-- After prices change, an item whose price has reached an alert it wasn't at gets a line in chat. Alert thresholds
-- are edited on the item's page (ItemPage.lua), and watched items appear in the Desk's Watch screener.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local Wa = {}
S.Watch = Wa

local HST = ns.HST
local K = S.Kit

S.defaults.global.watch = {}
S.defaults.profile.watchChat = true
S.defaults.profile.watchSound = false

local listeners = {}
local alerts -- how many watched items have an alert price; nil until counted

-- This realm's watched items, by key. Nil before the realm's name is known.
function Wa.All()
    local realm = S.Prices.RealmName()
    if not realm then return nil end
    local watch = S.db.global.watch
    local list = watch[realm]
    if not list then
        list = {}
        watch[realm] = list
    end
    return list
end

function Wa.Get(key)
    local list = Wa.All()
    return list and list[key] or nil
end

function Wa.Has(key) return Wa.Get(key) ~= nil end

function Wa.Listen(tag, fn) listeners[tag] = fn end

local function Notify()
    alerts = nil
    for _, fn in pairs(listeners) do securecallfunction(fn) end
end

local function StateOf(entry, price)
    if not price then return nil end
    if entry.below and price <= entry.below then return 1 end
    if entry.above and price >= entry.above then return 2 end
    return nil
end

function Wa.Add(key, name)
    local list = Wa.All()
    if not (list and key) then return false end
    if list[key] then return false end
    list[key] = { n = name or (S.Prices.NameOf(key)) or "", t = GetServerTime() }
    Notify()
    return true
end

function Wa.Remove(key)
    local list = Wa.All()
    if not (list and key and list[key]) then return false end
    list[key] = nil
    Notify()
    return true
end

function Wa.Toggle(key, name)
    if Wa.Has(key) then Wa.Remove(key); return false end
    Wa.Add(key, name)
    return true
end

-- Sets the alert prices for a watched item (0 or nil clears one). Its state is updated from the current price so an
-- alert already true isn't announced right away.
function Wa.SetAlert(key, below, above)
    local entry = Wa.Get(key)
    if not entry then return end
    entry.below = below and below > 0 and below or nil
    entry.above = above and above > 0 and above or nil
    entry.s = StateOf(entry, S.Prices.LocalGet(key))
    Notify()
end

local function NameFor(key, entry)
    local name, quality = S.Prices.NameOf(key)
    if not name then name = (entry.n and entry.n ~= "") and entry.n or ("Item " .. tostring(key)) end
    return name, quality or 1
end

---------------------------------------------------------------------------
-- Alerts. Checked a moment after prices change, and only while an item has an alert price.
---------------------------------------------------------------------------
local CHECK_AFTER = 2 -- seconds after the first price change: a scan changes thousands
local checking = false

local function HasAlerts()
    if alerts == nil then
        alerts = 0
        local list = Wa.All()
        if list then
            for _, entry in pairs(list) do
                if entry.below or entry.above then alerts = alerts + 1 end
            end
        end
    end
    return alerts > 0
end

local function Check()
    checking = false
    if not S:IsEnabled() then return end
    local list = Wa.All()
    if not list then return end
    local p = S.db.profile
    local told, last = 0, nil
    for key, entry in pairs(list) do
        if entry.below or entry.above then
            -- Only a price this auction house was seen at: an alert says the item "is at" it, so it has to be real.
            local price = S.Prices.LocalGet(key)
            local state = StateOf(entry, price)
            if state ~= entry.s then
                entry.s = state
                if state then
                    told = told + 1
                    last = NameFor(key, entry)
                    if p.watchChat then
                        HST:Print(last .. " is at " .. ns.Money(price)
                            .. (state == 1 and ", at or under your " or ", at or over your ")
                            .. ns.Money(state == 1 and entry.below or entry.above) .. ".")
                    end
                end
            end
        end
    end
    if told == 0 then return end
    if p.watchSound then ns.RaidWarningSound() end
    K.Toast(told == 1 and (last .. " reached your alert price") or (told .. " watched prices reached your alerts"))
end

S.WhenOn(function()
    S.Prices.Listen("watch", function()
        if checking or not HasAlerts() then return end
        checking = true
        C_Timer.After(CHECK_AFTER, Check)
    end)
end)

S.Extend(function(args, option)
    args.general.args.watch = ns.Section("Watchlist alerts", 2.5, {
        watchChat = option("toggle", "watchChat", "Chat Alert", 1,
            { desc = "Print a message in chat when a watched item hits its target price." }),
        watchSound = option("toggle", "watchSound", "Sound Alert", 2,
            { desc = "Play the raid warning sound when a watched item hits its target price." }),
    })
end)
