-- Other addons read auction prices through a well-known global price API: some loot feeds and junk sellers do. With
-- nothing else providing it, this answers from this tweak's prices while the tweak is on.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local Compat = {}
S.Compat = Compat

local GLOBAL_NAME = "Auctionator"
local shim

local function ItemIDOf(link) return tonumber((link or ""):match("item:(%d+)")) end

local function Build()
    local P = S.Prices
    local T = S.Terms
    local api = {}

    function api.GetAuctionPriceByItemID(_, itemID) return P.Get(itemID) end
    function api.GetAuctionPriceByItemLink(_, link) return (P.PriceForLink(link)) end
    function api.GetVendorPriceByItemID(_, itemID)
        return S.db.global.vendor[itemID] or select(11, C_Item.GetItemInfo(itemID))
    end
    function api.GetVendorPriceByItemLink(_, link)
        local itemID = ItemIDOf(link)
        return (itemID and S.db.global.vendor[itemID]) or select(11, C_Item.GetItemInfo(link))
    end
    function api.GetAuctionAgeByItemID(_, itemID) return P.Age(itemID) end
    function api.GetAuctionAgeByItemLink(_, link)
        local key = P.KeyForLink(link)
        return key and P.Age(key) or nil
    end
    -- Exact means seen at this auction house, as GetAuctionAge* answers for the same item; TSM's own snapshot isn't.
    function api.IsAuctionDataExactByItemID(_, itemID) return P.LocalGet(itemID) ~= nil end
    function api.IsAuctionDataExactByItemLink(_, link)
        local key = P.KeyForLink(link)
        return key ~= nil and P.LocalGet(key) ~= nil
    end
    function api.GetDisenchantPriceByItemID(_, itemID)
        local link = select(2, C_Item.GetItemInfo(itemID))
        return link and S.Tooltip.DisenchantValue(link) or nil
    end
    function api.GetDisenchantPriceByItemLink(_, link) return S.Tooltip.DisenchantValue(link) end
    function api.RegisterForDBUpdate(caller, callback) P.Listen("api:" .. tostring(caller), callback) end

    local function Run(caller, terms)
        if S.Window.IsLive() then S.Shopping.External(tostring(caller), terms) end
    end
    function api.MultiSearch(caller, names) Run(caller, names) end
    function api.MultiSearchExact(caller, names)
        local terms = {}
        for i, name in ipairs(names) do terms[i] = '"' .. name .. '"' end
        Run(caller, terms)
    end
    local FIELD_NAMES = { searchString = "query", isExact = "exact", categoryKey = "category", minLevel = "minLevel",
        maxLevel = "maxLevel", minItemLevel = "minItemLevel", maxItemLevel = "maxItemLevel", minCraftedLevel = "minCrafted",
        maxCraftedLevel = "maxCrafted", minPrice = "minGold", maxPrice = "maxGold", quality = "quality", tier = "tier",
        expansion = "expansion", quantity = "quantity" }
    local function FromFields(fields)
        local term = {}
        for from, to in pairs(FIELD_NAMES) do term[to] = fields[from] end
        return term
    end
    local function ToFields(term)
        local fields = {}
        for from, to in pairs(FIELD_NAMES) do fields[from] = term[to] end
        return fields
    end
    function api.MultiSearchAdvanced(caller, list)
        local terms = {}
        for i, fields in ipairs(list) do terms[i] = T.Compose(FromFields(fields)) end
        Run(caller, terms)
    end
    function api.ConvertToSearchString(_, fields) return T.Compose(FromFields(fields)) end
    function api.ConvertFromSearchString(_, text) return ToFields(T.Parse(text)) end

    local function Refresh()
        if S.Shopping.frame then S.Shopping.RefreshSide() end
    end
    local function ListNamed(name)
        local list = S.Shopping.FindList(name)
        if not list then error("Unknown list: " .. tostring(name)) end
        return list
    end
    function api.GetShoppingListItems(_, name) return CopyTable(ListNamed(name).terms) end
    function api.CreateShoppingList(_, name, items)
        S.Shopping.CreateList(name, CopyTable(items or {}))
        Refresh()
    end
    function api.DeleteShoppingListItem(_, name, text)
        local list = ListNamed(name)
        for i = #list.terms, 1, -1 do if list.terms[i] == text then table.remove(list.terms, i) end end
        Refresh()
    end
    function api.AlterShoppingListItem(_, name, old, new)
        local list = ListNamed(name)
        for i, term in ipairs(list.terms) do if term == old then list.terms[i] = new end end
        Refresh()
    end
    return { API = { v1 = api } }
end

function Compat.Install()
    if _G[GLOBAL_NAME] ~= nil then return end
    shim = shim or Build()
    _G[GLOBAL_NAME] = shim
end

function Compat.Remove()
    if shim and _G[GLOBAL_NAME] == shim then _G[GLOBAL_NAME] = nil end
end

---------------------------------------------------------------------------
-- TradeSkillMaster Desktop App price bridge (via public TSM_API).
-- Zero cost when TradeSkillMaster isn't loaded: one global nil check.
-- Results are cached per SAH key in a bounded cache so tooltips, tables,
-- formulas and scans never repeatedly query TSM_API on hot paths.
---------------------------------------------------------------------------
local match = string.match
local tsmCache, tsmCount = {}, 0
local TSM_CACHE_LIMIT = 800

-- TSM's price API while TradeSkillMaster is loaded, else nil.
local function Loaded()
    local api = _G.TSM_API
    if api ~= nil and type(api.GetCustomPriceValue) == "function" then return api end
    return nil
end

-- The same, while "TSM Desktop Prices" is on too.
local function TSMApi()
    if S.db.profile.useTSM == false then return nil end
    return Loaded()
end

function Compat.TSMAvailable() return Loaded() ~= nil end
function Compat.TSMEnabled() return TSMApi() ~= nil end

-- TSM mode: with TradeSkillMaster loaded, its prices come before this tweak's own, and market scans are left to the
-- player. Off, TSM only fills in what this tweak's own prices don't have.
function Compat.TSMFirst() return S.db.profile.tsmMode ~= false and TSMApi() ~= nil end

-- Just the region sale rate, which the Market view asks for once per saved price: the whole metrics table would be
-- eight calls to TSM and a table of its own for every item. Numbers are small, so this holds many more of them.
local rateCache, rateCount = {}, 0
local RATE_CACHE_LIMIT = 20000

function Compat.ClearTSMCache()
    if tsmCount > 0 then tsmCache, tsmCount = {}, 0 end
    if rateCount > 0 then rateCache, rateCount = {}, 0 end
end

---------------------------------------------------------------------------
-- Passive capture of TSM AppHelper's realm + region market datasets and
-- TSM's account gold log. Nothing is parsed at login: CaptureAppData only
-- stores the incoming strings, and MarketSnapshot (a moment each frame) /
-- TSMGoldSummary parse lazily on first Desk view.
---------------------------------------------------------------------------
local CAPTURE_TAGS = {
    AUCTIONDB_NON_COMMODITY_DATA = true,
    AUCTIONDB_NON_COMMODITY_SCAN_STAT = true,
    AUCTIONDB_NON_COMMODITY_HISTORICAL = true,
    AUCTIONDB_REGION_SALE = true,
    AUCTIONDB_REGION_STAT = true,
    APP_INFO = true,
}
local rawAppData
local marketSnap, marketSnapBuilt
local snapJob, snapWaiting = nil, {}
local goldCache, goldCacheTime
local StartSnapshot

function Compat.CaptureAppData(tag, realmOrRegion, data)
    if not (CAPTURE_TAGS[tag] and type(realmOrRegion) == "string" and type(data) == "string") then return end
    rawAppData = rawAppData or {}
    local byRealm = rawAppData[tag]
    if not byRealm then
        byRealm = {}
        rawAppData[tag] = byRealm
    end
    byRealm[realmOrRegion] = data
    marketSnap, marketSnapBuilt = nil, nil
    -- New data while the snapshot is being read: read it again from the start, for whoever is waiting on it.
    if snapJob then
        snapJob = nil
        StartSnapshot()
    end
end

S.WhenOff(function()
    rawAppData, marketSnap, marketSnapBuilt = nil, nil, nil
    snapJob, snapWaiting = nil, {}
    goldCache, goldCacheTime = nil, nil
end)

local tonumber, floor = tonumber, math.floor
local gmatch, find, sub = string.gmatch, string.find, string.sub

local function Decode32(s)
    if not s or s == "" then return nil end
    local v = tonumber(s, 32)
    if v and v > 0 and v <= S.PRICE_MOST then return v end
    return nil
end

-- The data captured under a tag for a realm and faction; with no realm (a region's data), the only one there is. On
-- WoW Forever realms are named by ruleset, and one's name can be part of another's ("PvP" of "Roleplay PvP"), so there
-- the whole name has to match: another ruleset's prices are worse than none.
local function Letters(text) return (text:lower():gsub("%A", "")) end
local function PickTag(tag, realm, faction)
    local byRealm = rawAppData and rawAppData[tag]
    if not byRealm then return nil end
    if realm and faction then
        local direct = byRealm[realm .. "-" .. faction] or byRealm[faction .. "-" .. realm]
        if direct then return direct end
        if ns.RegionalNames() then
            local want, turned = Letters(realm .. faction), Letters(faction .. realm)
            for k, v in pairs(byRealm) do
                local name = Letters(k)
                if name == want or name == turned then return v end
            end
            return nil
        end
        local lowR, lowF = realm:lower(), faction:lower()
        for k, v in pairs(byRealm) do
            local lk = k:lower()
            if lk:find(lowR, 1, true) and lk:find(lowF, 1, true) then return v end
        end
    end
    local only, count = nil, 0
    for _, v in pairs(byRealm) do only, count = v, count + 1 end
    return count == 1 and only or nil
end

local function DataBody(raw)
    if not raw then return nil, nil end
    local ts = tonumber(match(raw, "downloadTime=(%d+)"))
    local start = raw:find("data={", 1, true)
    if not start then return nil, ts end
    return raw:sub(start + 6), ts
end

-- The snapshot is read a moment each frame: one pass per dataset, each record handed to its reader.
local SNAP_MS = 2 -- how long a frame reads for
local SNAP_CHECK = 64 -- records between looks at the clock
local QUAD = "{(%d+),([^,}]+),([^,}]+),([^,}]+)}"
local PAIR = "{(%d+),([^,}]+)}"

local function ReadLive(job, idStr, a, b, c)
    local id = tonumber(idStr)
    local minP = Decode32(a)
    if id and minP then
        local row = {
            id = id,
            min = minP,
            avail = tonumber(b, 32) or 1,
            recent = Decode32(c),
        }
        job.items[id] = row
        job.list[#job.list + 1] = row
    end
end

local function ReadStat(job, idStr, a)
    local id = tonumber(idStr)
    local mkt = Decode32(a)
    if id and mkt then
        local row = job.items[id]
        if row then
            row.mkt = mkt
        elseif not job.hasLive then
            row = { id = id, min = mkt, mkt = mkt, avail = 0 }
            job.items[id] = row
            job.list[#job.list + 1] = row
        end
    end
end

local function ReadHist(job, idStr, a)
    local row = job.items[tonumber(idStr)]
    if row then row.hist = Decode32(a) end
end

local function ReadRegionSale(job, idStr, a, b, c)
    local row = job.items[tonumber(idStr)]
    if row then
        row.rSale = Decode32(a)
        local spd = tonumber(b, 32)
        if spd and spd > 0 then row.spd = spd / 100 end
        local rate = tonumber(c, 32)
        if rate and rate > 0 then row.rate = rate / 1000 end
    end
end

local function ReadRegionStat(job, idStr, a)
    local row = job.items[tonumber(idStr)]
    if row then row.rMkt = Decode32(a) end
end

-- In order: the field of the job holding the dataset's body, its record pattern and its reader.
local PASSES = {
    { "live", QUAD, ReadLive },
    { "stat", PAIR, ReadStat },
    { "hist", PAIR, ReadHist },
    { "regSale", QUAD, ReadRegionSale },
    { "regStat", PAIR, ReadRegionStat },
}

local function AnswerSnapshot()
    local list = snapWaiting
    snapWaiting = {}
    for i = 1, #list do securecallfunction(list[i], marketSnap) end
end

local function FinishSnapshot(job)
    snapJob = nil
    marketSnapBuilt = true
    -- Release the raw captured strings once parsed.
    rawAppData = nil
    local list = job.list
    marketSnap = #list > 0 and { items = job.items, list = list, count = #list, updatedAt = job.updatedAt } or nil
    AnswerSnapshot()
end

local function RunSnapshot(job)
    if snapJob ~= job then return end
    local deadline = debugprofilestop() + SNAP_MS
    local reads = 0
    while job.pass <= #PASSES do
        local pass = PASSES[job.pass]
        local iter = job.iter
        if not iter and job[pass[1]] then
            iter = gmatch(job[pass[1]], pass[2])
            job.iter = iter
        end
        if not iter then
            job.pass = job.pass + 1
        else
            local idStr, a, b, c = iter()
            if idStr == nil then
                job.iter, job[pass[1]] = nil, nil
                job.pass = job.pass + 1
            else
                pass[3](job, idStr, a, b, c)
                reads = reads + 1
                if reads % SNAP_CHECK == 0 and debugprofilestop() > deadline then
                    C_Timer.After(0, job.run)
                    return
                end
            end
        end
    end
    FinishSnapshot(job)
end

-- Starts reading the snapshot over frames. False when there's nothing to read (anyone waiting is told now).
function StartSnapshot()
    local realm = S.Prices.RealmName()
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    local liveRaw = PickTag("AUCTIONDB_NON_COMMODITY_DATA", realm, faction)
    local statRaw = PickTag("AUCTIONDB_NON_COMMODITY_SCAN_STAT", realm, faction)
    if not (liveRaw or statRaw) then
        marketSnapBuilt = true
        AnswerSnapshot()
        return false
    end

    local updatedAt = 0
    local liveBody, liveTs = DataBody(liveRaw)
    if liveTs and liveTs > updatedAt then updatedAt = liveTs end
    local statBody, statTs = DataBody(statRaw)
    if statTs and statTs > updatedAt then updatedAt = statTs end
    if updatedAt == 0 then
        local infoRaw = PickTag("APP_INFO")
        updatedAt = infoRaw and tonumber(match(infoRaw, "lastSync=(%d+)")) or 0
    end

    local job = {
        items = {}, list = {}, updatedAt = updatedAt, hasLive = liveBody ~= nil, pass = 1,
        live = liveBody,
        stat = statBody,
        hist = DataBody(PickTag("AUCTIONDB_NON_COMMODITY_HISTORICAL", realm, faction)),
        regSale = DataBody(PickTag("AUCTIONDB_REGION_SALE")),
        regStat = DataBody(PickTag("AUCTIONDB_REGION_STAT")),
    }
    job.run = function() RunSnapshot(job) end
    snapJob = job
    C_Timer.After(0, job.run)
    return true
end

-- A lazy, session-cached snapshot of all realm AH items from TSM AppHelper:
--   { items = { [itemID] = { id, min, avail, recent, mkt, hist, rSale, rMkt, spd, rate } },
--     list = { ... }, count = n, updatedAt = unixTime }
-- Returns it (nil when TSM prices are off or AppHelper data wasn't loaded) once it's read. Until then it returns
-- nil, true, reads it a moment each frame, and calls done(snapshot) when it's ready.
function Compat.MarketSnapshot(done)
    if S.db.profile.useTSM == false then return nil end
    if marketSnapBuilt then return marketSnap end
    if not rawAppData then return nil end
    if not snapJob and not StartSnapshot() then return nil end
    if done then snapWaiting[#snapWaiting + 1] = done end
    return nil, true
end

-- The end of a gold log, from a row old enough to say what the first day started with. Its rows are "minute,copper",
-- oldest first, and can go back years: the end is tried in longer and longer pieces.
local LOG_TAIL = 4096
local function LogTail(log, startDay)
    local size = LOG_TAIL
    while size < #log do
        local at, _, minute = find(log, "(%d+),%d+", find(log, "[^%d,]", #log - size) or #log)
        if at and tonumber(minute) * 60 < startDay * 86400 then return sub(log, at) end
        size = size * 2
    end
    return log
end

-- Account-wide gold total and 30-day daily balance curve read from TSM's SavedVariables (goldLog & money) for the
-- current faction/realm. Live GetMoney() stands in for the current character so today's total is exact.
function Compat.TSMGoldSummary()
    local db = _G.TradeSkillMasterDB
    if type(db) ~= "table" or S.db.profile.useTSM == false then return nil end
    local now = GetServerTime()
    local myMoney = GetMoney() or 0
    if goldCache and (now - (goldCacheTime or 0)) < 120 then
        local diff = myMoney - (goldCache.myMoney or 0)
        if diff ~= 0 then
            goldCache.myMoney = myMoney
            goldCache.totalGold = math.max(0, goldCache.totalGold + diff)
            local pts = goldCache.series
            if pts and #pts > 0 then pts[#pts].gold = goldCache.totalGold end
        end
        return goldCache
    end

    local realm = S.Prices.RealmName()
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    if not (realm and faction) then return nil end
    local me = ns.PlayerName() or UnitName("player")
    local suffix = " - " .. faction .. " - " .. realm .. "@internalData@"
    local suffixMoney = suffix .. "money"
    local suffixLog = suffix .. "goldLog"

    local chars = {}
    for k, v in pairs(db) do
        if type(k) == "string" and k:sub(1, 2) == "s@" then
            if type(v) == "number" and k:sub(-#suffixMoney) == suffixMoney then
                local who = k:sub(3, #k - #suffixMoney)
                local c = chars[who] or {}
                c.money = v
                chars[who] = c
            elseif type(v) == "string" and k:sub(-#suffixLog) == suffixLog then
                local who = k:sub(3, #k - #suffixLog)
                local c = chars[who] or {}
                c.log = v
                chars[who] = c
            end
        end
    end

    local DAY = 86400
    local today = floor(now / DAY)
    local startDay = today - 29
    local totalGold, charCount = 0, 0
    local hasMe = false
    local dayTotals = {}
    for d = 1, 30 do dayTotals[d] = 0 end
    local anyLog = false

    for who, info in pairs(chars) do
        charCount = charCount + 1
        local isMe = me and (who == me or who == UnitName("player"))
        if isMe then hasMe = true end
        local bal = isMe and myMoney or (info.money or 0)
        totalGold = totalGold + bal

        if info.log then
            local byDay, earliestBefore = {}, nil
            for minStr, copStr in gmatch(LogTail(info.log, startDay), "(%d+),(%d+)") do
                local m, cop = tonumber(minStr), tonumber(copStr)
                if m and cop then
                    local day = floor((m * 60) / DAY)
                    if day < startDay then
                        earliestBefore = cop
                    elseif day <= today then
                        byDay[day - startDay + 1] = cop
                    end
                end
            end
            local running = earliestBefore
            if running == nil then
                for d = 1, 30 do
                    if byDay[d] ~= nil then running = byDay[d]; break end
                end
            end
            if running ~= nil then
                anyLog = true
                for d = 1, 30 do
                    if byDay[d] ~= nil then running = byDay[d] end
                    dayTotals[d] = dayTotals[d] + running
                end
            end
        end
    end

    if not hasMe then
        charCount = charCount + 1
        totalGold = totalGold + myMoney
    end
    if anyLog then dayTotals[30] = totalGold end

    local series
    if anyLog then
        series = {}
        for d = 1, 30 do
            local ts = (startDay + d - 1) * DAY
            series[d] = {
                day = startDay + d - 1,
                label = date("!%b %d", ts),
                gold = dayTotals[d],
            }
        end
    end

    goldCacheTime = now
    goldCache = {
        totalGold = totalGold,
        myMoney = myMoney,
        charCount = charCount,
        series = series,
    }
    return goldCache
end

-- Converts an SAH price key (itemID, "g:id:lvl", "s:id:suffix", "p:species") to a TSM itemString.
local function KeyToTSM(key)
    local t = type(key)
    if t == "number" then return "i:" .. key end
    if t ~= "string" then return nil end
    if match(key, "^p:%d+$") then return key end
    local id, suffix = match(key, "^s:(%d+):(%-?%d+)$")
    if id then return "i:" .. id .. ":" .. suffix end
    local gid = match(key, "^g:(%d+):")
    if gid then return "i:" .. gid end
    local plain = match(key, "^(%d+)$")
    if plain then return "i:" .. plain end
    return nil
end

-- Another addon's value has to fit in the game's largest price like one of our own, or it reaches money arithmetic as
-- an infinity that walks through every `>` guard (F.Eval turns the same values away).
local function QueryTSM(api, source, itemString)
    local ok, value = pcall(api.GetCustomPriceValue, source, itemString)
    if ok and type(value) == "number" and value > 0 and value <= S.PRICE_MOST then return value end
    return nil
end

-- Returns a cached table of TSM Desktop App metrics for `key`, or nil when unavailable / unknown:
--   { minBuyout, market, recent, historical, regionMarket, regionSale, saleRate, soldPerDay }
-- saleRate is 0..1 (e.g. 0.24 = 24%), soldPerDay is a float (e.g. 18.5).
function Compat.TSMData(key)
    if key == nil then return nil end
    local api = TSMApi()
    if not api then return nil end

    local cached = tsmCache[key]
    if cached ~= nil then return cached or nil end

    local itemString = KeyToTSM(key)
    if not itemString then
        if tsmCount >= TSM_CACHE_LIMIT then tsmCache, tsmCount = {}, 0 end
        tsmCache[key], tsmCount = false, tsmCount + 1
        return nil
    end

    local minBuyout = QueryTSM(api, "DBMinBuyout", itemString)
    local market = QueryTSM(api, "DBMarket", itemString)
    local recent = QueryTSM(api, "DBRecent", itemString)
    local historical = QueryTSM(api, "DBHistorical", itemString)
    local regionMarket = QueryTSM(api, "DBRegionMarketAvg", itemString)
    local regionSale = QueryTSM(api, "DBRegionSaleAvg", itemString)
    -- The rate comes from TSMSaleRate, which caches it on its own, so a column reading this table and a filter
    -- reading the rate can never disagree and TSM is asked for it once.
    local rate = Compat.TSMSaleRate(key)
    local soldX = QueryTSM(api, "DBRegionSoldPerDay * 1000", itemString)

    -- Suffix keys ("i:id:suffix") may not have realm data; fall back to the base item for the rest. The rate is left
    -- out of the test: TSMSaleRate already falls back on its own, so a rate alone would hide the missing prices.
    if not (minBuyout or market or recent or historical or regionMarket or regionSale or soldX) then
        local baseID = type(key) == "string" and match(key, "^s:(%d+):")
        if baseID then
            local baseStr = "i:" .. baseID
            minBuyout = QueryTSM(api, "DBMinBuyout", baseStr)
            market = QueryTSM(api, "DBMarket", baseStr)
            recent = QueryTSM(api, "DBRecent", baseStr)
            historical = QueryTSM(api, "DBHistorical", baseStr)
            regionMarket = QueryTSM(api, "DBRegionMarketAvg", baseStr)
            regionSale = QueryTSM(api, "DBRegionSaleAvg", baseStr)
            soldX = QueryTSM(api, "DBRegionSoldPerDay * 1000", baseStr)
        end
    end

    local data = false
    if minBuyout or market or recent or historical or regionMarket or regionSale or rate or soldX then
        data = {
            minBuyout = minBuyout,
            market = market,
            recent = recent,
            historical = historical,
            regionMarket = regionMarket,
            regionSale = regionSale,
            saleRate = rate,
            soldPerDay = soldX and (soldX / 1000) or nil,
        }
    end
    if tsmCount >= TSM_CACHE_LIMIT then tsmCache, tsmCount = {}, 0 end
    tsmCache[key], tsmCount = data, tsmCount + 1
    return data or nil
end

function Compat.TSMSaleRate(key)
    if key == nil then return nil end
    local api = TSMApi()
    if not api then return nil end
    local cached = rateCache[key]
    if cached ~= nil then return cached or nil end
    local itemString = KeyToTSM(key)
    local rateX = itemString and QueryTSM(api, "DBRegionSaleRate * 1000", itemString) or nil
    -- A suffix key may have no data of its own; the plain item's rate stands for it, as TSMData does.
    if not rateX then
        local baseID = type(key) == "string" and match(key, "^s:(%d+):")
        if baseID then rateX = QueryTSM(api, "DBRegionSaleRate * 1000", "i:" .. baseID) end
    end
    if rateCount >= RATE_CACHE_LIMIT then rateCache, rateCount = {}, 0 end
    local rate = rateX and (rateX / 1000) or false
    rateCache[key], rateCount = rate, rateCount + 1
    return rate or nil
end

function Compat.TSMPrice(key)
    local d = Compat.TSMData(key)
    return d and (d.minBuyout or d.market or d.recent or d.historical or d.regionMarket) or nil
end

-- What an item is worth by TSM's reckoning, rather than what it's listed for now: its market value first.
function Compat.TSMValue(key)
    local d = Compat.TSMData(key)
    return d and (d.market or d.historical or d.regionMarket) or nil
end

function Compat.FormatSaleRate(tsm)
    if not tsm or (not tsm.saleRate and not tsm.soldPerDay) then return nil end
    local parts = {}
    if tsm.saleRate then
        local pct = math.floor(tsm.saleRate * 100 + 0.5)
        local K, P = S.Kit, S.Kit.Palette()
        local color = tsm.saleRate >= 0.20 and K.GAIN or tsm.saleRate < 0.05 and P.warning or P.bright
        parts[#parts + 1] = ns.ColorCode(color) .. pct .. "%|r"
    end
    if tsm.soldPerDay then
        local spd = tsm.soldPerDay
        local rounded = math.floor(spd + 0.5)
        local spdText = spd >= 100 and FormatLargeNumber(rounded)
            or spd >= 10 and string.format("%.0f", spd)
            or string.format("%.1f", spd)
        parts[#parts + 1] = spdText .. " a day"
    end
    return table.concat(parts, ", ")
end
