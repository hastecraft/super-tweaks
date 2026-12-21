-- The Desk: market terminal and account overview, read from saved and app-synced data with zero auction house queries.
--   1. Top portfolio & market pulse strip: liquid/account gold, active exposure & mail, 30-day P&L with sparkline, and
--      realm market pulse (tracked items, weighted move vs 14-day market, active deals, data freshness).
--   2. Compact execution bar: bag appraisal with sell preset pills + Post Scan, Cancel Scan, Market Scan, Deal Radar.
--   3. Main 2-column split:
--        Left:  Interactive market sector heatmap (click a tile to filter) over an opportunity screener (Deals, Spikes,
--               Active, Watch).
--        Right: Interactive 30-day P&L / Account Gold chart over recent executions and top-earning items (Sales, Buys,
--               Top Items).
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local D = {}
S.Desk = D

local W = ns.Widgets
local K = S.Kit
local R = S.Rules
local P

local floor, ceil, max, min, abs, log, sqrt = math.floor, math.ceil, math.max, math.min, math.abs, math.log, math.sqrt
local DAY = 86400
local EXPIRING = 2 * 3600
local UNKNOWN = "Unknown item"

local frame
local kpis = {}
local launch = {}
local heatmapFrame, heatmapNote, heatmapEmpty
local tiles = {}
local screenerPills, screenerFilterTag, screenerTable
local chartPills, equityChart, chartNote
local tapePills, tapeTable, accLine

local screenerMode = "deals" -- "deals" | "spikes" | "active" | "watch"
local selectedSector = nil -- sector key or nil for all
local chartMode = nil -- "pnl" | "gold" (auto-picked on first refresh)
local tapeMode = "sales" -- "sales" | "buys" | "top"

---------------------------------------------------------------------------
-- Market sectors (classified synchronously via GetItemInfoInstant)
---------------------------------------------------------------------------
local SECTORS = {
    { key = "herbs",   name = "Herbs" },
    { key = "alchemy", name = "Alchemy" },
    { key = "ore",     name = "Ore & Stone" },
    { key = "enchant", name = "Enchanting" },
    { key = "cloth",   name = "Cloth & Leather" },
    { key = "cooking", name = "Food & Cooking" },
    { key = "recipes", name = "Recipes" },
    { key = "gear",    name = "Gear & BoEs" },
    { key = "trade",   name = "Materials" },
}
local SECTOR_NAME = {}
for i = 1, #SECTORS do SECTOR_NAME[SECTORS[i].key] = SECTORS[i].name end

local function ClassifyItem(itemID)
    if type(itemID) ~= "number" then return "trade" end
    local _, _, _, _, _, classID, subID = C_Item.GetItemInfoInstant(itemID)
    if not classID then return "trade" end
    if classID == 7 then
        if subID == 9 then return "herbs" end
        if subID == 7 or subID == 4 then return "ore" end
        if subID == 12 then return "enchant" end
        if subID == 5 or subID == 6 then return "cloth" end
        if subID == 8 then return "cooking" end
        return "trade"
    elseif classID == 0 then
        if subID == 1 or subID == 2 or subID == 3 then return "alchemy" end
        if subID == 5 then return "cooking" end
        if subID == 6 then return "enchant" end
        return "alchemy"
    elseif classID == 9 then
        return "recipes"
    elseif classID == 2 or classID == 4 then
        return "gear"
    end
    return "trade"
end

-- Item-name resolution listener: active only while visible Desk rows are waiting on the client's item cache.
-- asked[itemID] is true while its data is on the way and false once answered (or failed), so an item the game can't
-- load is asked for once per Desk view, not on every refresh.
local nameWaiter, nameRefreshQueued
local asked, pendingNames = {}, 0

local function NameRefresh()
    nameRefreshQueued = nil
    if frame and frame:IsVisible() then D.Refresh() end
end

local function OnItemInfo(_, _, itemID, success)
    if asked[itemID] ~= true then return end
    asked[itemID] = false
    pendingNames = pendingNames - 1
    if pendingNames <= 0 then
        pendingNames = 0
        nameWaiter:UnregisterEvent("GET_ITEM_INFO_RECEIVED")
    end
    if success and not nameRefreshQueued and frame and frame:IsVisible() then
        nameRefreshQueued = true
        C_Timer.After(0.25, NameRefresh)
    end
end

local function NeedItemName(itemID)
    if type(itemID) ~= "number" or asked[itemID] ~= nil then return end
    asked[itemID] = true
    pendingNames = pendingNames + 1
    if not nameWaiter then
        nameWaiter = CreateFrame("Frame")
        nameWaiter:SetScript("OnEvent", OnItemInfo)
    end
    if pendingNames == 1 then nameWaiter:RegisterEvent("GET_ITEM_INFO_RECEIVED") end
    if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(itemID) end
end

local function StopNameWaiter()
    if nameWaiter then nameWaiter:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
    wipe(asked)
    pendingNames = 0
end

local function ItemNameAndIcon(key)
    local name, quality = S.Prices.NameOf(key)
    local icon = S.Prices.IconOf(key)
    if (not name or name == "") and type(key) == "number" then
        local n, _, q, _, _, _, _, _, _, tex = C_Item.GetItemInfo(key)
        if n and n ~= "" then name, quality = n, q end
        if not icon then icon = tex or select(5, C_Item.GetItemInfoInstant(key)) end
        if not name or name == "" then NeedItemName(key) end
    end
    return name, quality or 1, icon
end

---------------------------------------------------------------------------
-- Owned auctions & mail exposure
---------------------------------------------------------------------------
local function OwnedSummary()
    local rows = S.Window.IsLive() and S.Owned.Live() or S.Owned.Rows()
    local now = GetServerTime()
    local activeCount, listedAsk, pendingGold, pendingCount, undercut, expiring = 0, 0, 0, 0, 0, 0
    for i = 1, #rows do
        local e = rows[i]
        local row = e.row or e
        local ends = e.ends or row.ends or 0
        local sold = e.sold or row.sold
        local qty = e.quantity or row.quantity or 1
        local price = e.buyout or row.buyout or e.bid or row.bid or 0
        local total = (sold and (e.total or row.total)) or (price * qty)
        if sold then
            if ends > now then
                pendingCount = pendingCount + 1
                pendingGold = pendingGold + floor(total * S.AH_NET + 0.5)
            end
        elseif ends == 0 or ends > now then
            activeCount = activeCount + 1
            listedAsk = listedAsk + total
            if row.undercut then undercut = undercut + 1 end
            if ends > now and (ends - now) < EXPIRING then expiring = expiring + 1 end
        end
    end
    return activeCount, listedAsk, pendingGold, pendingCount, undercut, expiring
end

---------------------------------------------------------------------------
-- 30-day ledger analytics: P&L, daily chart series, recent sales/buys, top items
---------------------------------------------------------------------------
local SALE_LOOKBACK = 400
local function LedgerAnalytics()
    local book = S.History.Book()
    local now = GetServerTime()
    local today = floor(now / DAY)
    local startDay = today - 29
    local daily = {}
    for d = 1, 30 do
        local ts = (startDay + d - 1) * DAY
        daily[d] = { day = startDay + d - 1, label = date("!%b %d", ts), earned = 0, spent = 0, fees = 0, net = 0, cum = 0 }
    end
    if not book or #book == 0 then
        return { net = 0, earned = 0, spent = 0, soldCount = 0, buyCount = 0, spark = nil,
            daily = nil, sales = {}, buys = {}, topItems = {} }
    end

    local cutoff = startDay * DAY
    local earned, spent, fees, soldCount, buyCount = 0, 0, 0, 0, 0
    local sales, buys = {}, {}
    local topMap = {}
    local misses = 0

    for i = #book, 1, -1 do
        local rec = book[i]
        local t = rec.t or 0
        if t < cutoff then
            if #sales >= 30 and #buys >= 30 then break end
            if misses >= SALE_LOOKBACK then break end
            misses = (rec.k == "sold" or rec.k == "bought") and 0 or misses + 1
        end
        if rec.k == "sold" and #sales < 30 then
            local known = (rec.n ~= nil and rec.n ~= "" and rec.n) or (rec.i and S.Prices.NameOf(rec.i)) or nil
            local icon = rec.i and S.Prices.IconOf(rec.i) or nil
            if not known and rec.i then NeedItemName(rec.i) end
            sales[#sales + 1] = {
                name = known or UNKNOWN, known = known ~= nil, itemID = rec.i, icon = icon,
                qty = rec.q or 1, gold = rec.g or 0, who = rec.w or "", ago = max(0, now - t),
            }
        elseif rec.k == "bought" and #buys < 30 then
            local known = (rec.n ~= nil and rec.n ~= "" and rec.n) or (rec.i and S.Prices.NameOf(rec.i)) or nil
            local icon = rec.i and S.Prices.IconOf(rec.i) or nil
            if not known and rec.i then NeedItemName(rec.i) end
            buys[#buys + 1] = {
                name = known or UNKNOWN, known = known ~= nil, itemID = rec.i, icon = icon,
                qty = rec.q or 1, gold = rec.g or 0, who = rec.w or "", ago = max(0, now - t),
            }
        end
        if t >= cutoff then
            local g, back = rec.g or 0, rec.d or 0
            local idx = floor(t / DAY) - startDay + 1
            local slot = (idx >= 1 and idx <= 30) and daily[idx] or nil
            if rec.k == "sold" then
                earned = earned + g
                soldCount = soldCount + (rec.q or 1)
                fees = fees - back
                if slot then slot.earned = slot.earned + g; slot.fees = slot.fees - back end
                local tkey = rec.i or rec.n
                if tkey then
                    local row = topMap[tkey]
                    if not row then
                        local known = (rec.n ~= nil and rec.n ~= "" and rec.n) or (rec.i and S.Prices.NameOf(rec.i)) or nil
                        row = {
                            itemID = rec.i, name = known or UNKNOWN, known = known ~= nil,
                            icon = rec.i and S.Prices.IconOf(rec.i) or nil,
                            qty = 0, gold = 0, sales = 0,
                        }
                        topMap[tkey] = row
                    end
                    row.qty = row.qty + (rec.q or 1)
                    row.gold = row.gold + g
                    row.sales = row.sales + 1
                end
            elseif rec.k == "bought" then
                spent = spent + g
                buyCount = buyCount + (rec.q or 1)
                if slot then slot.spent = slot.spent + g end
            elseif rec.k == "posted" or rec.k == "cancelled" then
                fees = fees + g
                if slot then slot.fees = slot.fees + g end
            end
        end
    end

    local acc, anyDaily = 0, false
    local spark = {}
    for d = 1, 30 do
        local slot = daily[d]
        slot.net = slot.earned - slot.spent - slot.fees
        acc = acc + slot.net
        slot.cum = acc
        if slot.net ~= 0 then anyDaily = true end
        if d >= 17 then spark[#spark + 1] = acc end
    end

    local topItems = {}
    for _, row in pairs(topMap) do
        row.avg = row.qty > 0 and floor(row.gold / row.qty + 0.5) or row.gold
        topItems[#topItems + 1] = row
    end
    table.sort(topItems, function(a, b)
        if a.gold ~= b.gold then return a.gold > b.gold end
        return a.qty > b.qty
    end)
    while #topItems > 30 do topItems[#topItems] = nil end

    return {
        net = earned - spent - fees,
        earned = earned,
        spent = spent,
        soldCount = soldCount,
        buyCount = buyCount,
        spark = anyDaily and spark or nil,
        daily = anyDaily and daily or nil,
        sales = sales,
        buys = buys,
        topItems = topItems,
    }
end

-- Fallback account series from HST's own saved net worth (gold, bags and auctions) when TSM's goldLog isn't
-- available: History.lua keeps worth[realm][character][day], with days counted as S.Prices.Today() counts them (from
-- 2020-01-01), so totals here are net worth, not gold.
local EPOCH_DAYS = 18262
local function LocalWorthSummary()
    local realm = S.Prices.RealmName()
    local worth = realm and S.db.global.worth and S.db.global.worth[realm]
    local myMoney = GetMoney() or 0
    if not worth then return { totalGold = myMoney, charCount = 1, series = nil, worth = true } end
    local today = S.Prices.Today()
    local startDay = today - 29
    local me = ns.PlayerName() or UnitName("player")
    local dayTotals = {}
    for d = 1, 30 do dayTotals[d] = 0 end
    local charCount, totalGold, hasMe, any = 0, 0, false, false
    for who, days in pairs(worth) do
        if type(days) == "table" then
            charCount = charCount + 1
            local isMe = me and (who == me or who == UnitName("player"))
            if isMe then hasMe = true end
            -- latest: the newest number kept; before: the newest one from before the window, which stands at its start.
            local latestDay, latestVal, beforeDay, beforeVal = -1, 0, -1, nil
            local byDay = {}
            for dKey, val in pairs(days) do
                local dNum = tonumber(dKey)
                if dNum and type(val) == "number" then
                    if dNum > latestDay then latestDay, latestVal = dNum, val end
                    if dNum < startDay then
                        if dNum > beforeDay then beforeDay, beforeVal = dNum, val end
                    elseif dNum <= today then
                        byDay[dNum - startDay + 1] = val
                    end
                end
            end
            totalGold = totalGold + latestVal
            local running = beforeVal
            if running == nil then
                for d = 1, 30 do if byDay[d] ~= nil then running = byDay[d]; break end end
            end
            if running ~= nil then
                any = true
                for d = 1, 30 do
                    if byDay[d] ~= nil then running = byDay[d] end
                    dayTotals[d] = dayTotals[d] + running
                end
            end
        end
    end
    if not hasMe then charCount = charCount + 1; totalGold = totalGold + myMoney end
    local series
    if any then
        dayTotals[30] = totalGold
        series = {}
        for d = 1, 30 do
            local day = startDay + d - 1
            series[d] = { day = day, label = date("!%b %d", (day + EPOCH_DAYS) * DAY), gold = dayTotals[d] }
        end
    end
    return { totalGold = totalGold, charCount = charCount, series = series, worth = true }
end

local function AccountGold()
    return S.Compat.TSMGoldSummary() or LocalWorthSummary()
end

---------------------------------------------------------------------------
-- Market model: sectors (for the heatmap) + opportunity lists (for the screener).
-- Read a moment each frame (S.Market.Each) when the market snapshot or the saved scan changes, then kept in memory.
-- A price write marks it stale; it's read again once writes have been quiet for MODEL_SETTLE seconds, and a read
-- under way is never restarted. Until the first one is ready the panels it feeds show a loader.
---------------------------------------------------------------------------
local TOP_N = 120
local MODEL_SETTLE = 1
local marketModel
local sigSnap, sigCount, sigScan -- what the model (or the read under way) was read from
local modelJob, modelSerial, modelDirty = nil, 0, false
local lastPriceWrite, settleQueued = 0, false

local function SameSource(snap)
    if snap then return sigSnap == snap end
    return sigSnap == false and sigCount == (S.Prices.SavedCount() or 0) and sigScan == (S.Prices.LastScan() or 0)
end

-- A bounded min-heap on score: it keeps the `limit` best entries, the weakest of them at heap[1]. Admits says whether
-- a score would be kept, so an entry is only made once it will be.
local function Admits(heap, limit, score)
    return #heap < limit or score > heap[1].score
end

local function HeapPush(heap, limit, entry)
    local n = #heap
    local score = entry.score
    if n < limit then
        local i = n + 1
        while i > 1 do
            local up = floor(i / 2)
            local parent = heap[up]
            if parent.score <= score then break end
            heap[i] = parent
            i = up
        end
        heap[i] = entry
        return
    end
    local i = 1
    while true do
        local c = i * 2
        if c > n then break end
        if c < n and heap[c + 1].score < heap[c].score then c = c + 1 end
        local child = heap[c]
        if child.score >= score then break end
        heap[i] = child
        i = c
    end
    heap[i] = entry
end

local function ByScore(a, b) return a.score > b.score end

local function NewEntry(id, secKey, minP, ref, change, avail, spd, rate, age, score)
    return {
        key = id, sector = secKey, price = minP, ref = ref, change = change,
        avail = avail, spd = spd, rate = rate, age = age, score = score,
    }
end

local function NewModelState(snap)
    local secMap = {}
    for i = 1, #SECTORS do
        local s = SECTORS[i]
        secMap[s.key] = {
            key = s.key, name = s.name,
            count = 0, deals = 0,
            wSum = 0, wChg = 0, turnover = 0,
            dips = {}, surges = {},
        }
    end
    return {
        snap = snap, secMap = secMap,
        deals = {}, spikes = {}, active = {},
        totalItems = 0, totalDeals = 0, pulseWSum = 0, pulseWChg = 0,
    }
end

local function Ingest(st, id, minP, ref, avail, spd, rate, age)
    if not (minP and minP > 0) then return end
    local snap = st.snap
    st.totalItems = st.totalItems + 1
    local secKey = ClassifyItem(id)
    local sec = st.secMap[secKey]
    sec.count = sec.count + 1

    local change = (ref and ref > 0) and ((minP - ref) / ref) or nil
    local vol = spd or avail or 0
    local turnover = vol * (ref or minP)
    sec.turnover = sec.turnover + turnover

    if change then
        -- Clamp per-item swing so a single outlier listing never distorts a sector average.
        local clamped = max(-0.60, min(0.60, change))
        local w = log(1 + max(1, turnover / 10000))
        if (spd and spd >= 0.2) or (avail and avail >= 2) or not snap then
            sec.wSum = sec.wSum + w
            sec.wChg = sec.wChg + clamped * w
            st.pulseWSum = st.pulseWSum + w
            st.pulseWChg = st.pulseWChg + clamped * w
        end

        local liquid = (not snap) or (rate and rate >= 0.08) or (spd and spd >= 1.0) or ((avail or 0) >= 5 and (ref or 0) >= 5000)
        if change <= -0.15 and ref >= 500 and liquid then
            st.totalDeals = st.totalDeals + 1
            sec.deals = sec.deals + 1
            local spread = ref - minP
            local score = abs(change) * min(spread, 5000000) * min(15, max(0.5, spd or avail or 1))
            local inAll, inSec = Admits(st.deals, TOP_N, score), Admits(sec.dips, 3, score)
            if inAll or inSec then
                local entry = NewEntry(id, secKey, minP, ref, change, avail, spd, rate, age, score)
                if inAll then HeapPush(st.deals, TOP_N, entry) end
                if inSec then HeapPush(sec.dips, 3, entry) end
            end
        elseif change >= 0.15 and minP >= 500 and liquid then
            local score = min(change, 2.0) * log(1 + max(1, turnover / 1000))
            local inAll, inSec = Admits(st.spikes, TOP_N, score), Admits(sec.surges, 2, score)
            if inAll or inSec then
                local entry = NewEntry(id, secKey, minP, ref, change, avail, spd, rate, age, score)
                if inAll then HeapPush(st.spikes, TOP_N, entry) end
                if inSec then HeapPush(sec.surges, 2, entry) end
            end
        end
    end

    if turnover > 0 and minP >= 100 and Admits(st.active, TOP_N, turnover) then
        HeapPush(st.active, TOP_N, NewEntry(id, secKey, minP, ref, change, avail, spd, rate, age, turnover))
    end
end

local function ModelOf(st)
    local snap = st.snap
    table.sort(st.deals, ByScore)
    table.sort(st.spikes, ByScore)
    table.sort(st.active, ByScore)

    local sectors = {}
    for i = 1, #SECTORS do
        local s = st.secMap[SECTORS[i].key]
        if s.count > 0 then
            s.change = s.wSum > 0 and (s.wChg / s.wSum) or 0
            -- Compressed area weight so every active sector stays readable on the treemap.
            s.area = max(1, sqrt(max(1, s.turnover / 100000)) + sqrt(s.count) * 1.5)
            table.sort(s.dips, ByScore)
            table.sort(s.surges, ByScore)
            sectors[#sectors + 1] = s
        end
    end
    table.sort(sectors, function(a, b)
        if a.area ~= b.area then return a.area > b.area end
        return a.count > b.count
    end)

    return {
        source = snap and "tsm" or "local",
        updatedAt = snap and snap.updatedAt or (S.Prices.LastScan() or 0),
        totalItems = st.totalItems,
        totalDeals = st.totalDeals,
        pulseChange = st.pulseWSum > 0 and (st.pulseWChg / st.pulseWSum) or nil,
        sectors = sectors,
        deals = st.deals,
        spikes = st.spikes,
        active = st.active,
    }
end

-- Runs step(i) for i = 1 to n over frames and then done(); with nothing to read, done() runs at once.
local function Over(n, step, done)
    if n == 0 then
        done()
        return nil
    end
    return S.Market.Each(n, step, done)
end

-- Starts reading the model. finished(model) runs when it's ready, possibly before this returns.
local function StartModel(snap, finished)
    modelSerial = modelSerial + 1
    local serial = modelSerial
    modelDirty = false
    sigSnap = snap or false
    sigCount, sigScan = S.Prices.SavedCount() or 0, S.Prices.LastScan() or 0
    local st = NewModelState(snap)
    local function Done()
        if serial ~= modelSerial then return end
        modelJob = nil
        marketModel = ModelOf(st)
        finished(marketModel)
    end
    if snap then
        local list = snap.list
        modelJob = Over(#list, function(i)
            local r = list[i]
            Ingest(st, r.id, r.min, r.mkt or r.hist or r.rMkt, r.avail, r.spd, r.rate, 0)
        end, Done)
        return
    end
    -- Saved scan: the market index (Market.lua) already holds each item's usual price, count on sale and day.
    modelJob = true
    S.Market.Ensure(function()
        if serial ~= modelSerial then return end
        local realm = S.Prices.Realm()
        local prices = realm and realm.p
        if not prices then return Done() end
        local keys, usual, avail, days, count = S.Market.Index()
        local today = S.Prices.Today()
        modelJob = Over(count, function(i)
            local key = keys[i]
            if type(key) == "number" then
                local price = prices[key]
                if price and price > 0 then
                    local u, d = usual[i], days[i]
                    Ingest(st, key, price, u > 0 and u or nil, avail[i], nil, nil, d > 0 and max(0, today - d) or nil)
                end
            end
        end, Done)
    end)
end

local function StopModel()
    if not modelJob then return end
    if modelJob ~= true then S.Market.Stop(modelJob) end
    modelJob = nil
    modelSerial = modelSerial + 1
    sigSnap = nil -- read again on the next view
end

-- A read that ends after the refresh that started it draws the Desk again.
local starting = false
local function ModelReady()
    if not starting and frame and frame:IsVisible() then D.Refresh() end
end

local function Settle()
    settleQueued = false
    if not (frame and frame:IsVisible()) or modelJob then return end
    -- A running scan writes prices in bursts: the model is read again once it ends, as the refresh it fires waits too.
    local wait = S.Scan.IsRunning() and MODEL_SETTLE or lastPriceWrite + MODEL_SETTLE - GetTime()
    if wait > 0 then
        settleQueued = true
        C_Timer.After(wait, Settle)
        return
    end
    D.Refresh()
end

-- TSM AppHelper's snapshot is read over frames too (Compat.MarketSnapshot): the model waits for it.
local snapSerial
local function SnapshotReady()
    if snapSerial ~= modelSerial or modelJob ~= true then return end
    modelJob = nil
    ModelReady()
end

-- The model to draw: the last one read (nil until the first is ready). Starts a read when the data changed.
local function MarketModel()
    if modelJob then return marketModel end
    local snap, pending = S.Compat.MarketSnapshot(SnapshotReady)
    if pending then
        modelSerial = modelSerial + 1
        snapSerial = modelSerial
        modelJob = true
        return marketModel
    end
    if marketModel and not modelDirty and SameSource(snap) then return marketModel end
    if marketModel and (lastPriceWrite + MODEL_SETTLE > GetTime() or modelDirty and S.Scan.IsRunning()) then
        if not settleQueued then
            settleQueued = true
            C_Timer.After(MODEL_SETTLE, Settle)
        end
        return marketModel
    end
    starting = true
    StartModel(snap, ModelReady)
    starting = false
    return marketModel
end

local function ScreenerRows(model)
    if screenerMode == "watch" then
        local out, seen = {}, {}
        local watch = S.Watch.All()
        if watch then
            for key, entry in pairs(watch) do
                seen[key] = true
                local known = (entry.n and entry.n ~= "" and entry.n) or nil
                local name, quality, icon = ItemNameAndIcon(key)
                name = known or name
                local m = S.Prices.Metrics(key)
                local price = S.Prices.Get(key)
                local ref = m and m.valid and m.fmv or (m and m.usual)
                local diff = (price and ref and ref > 0) and ((price - ref) / ref) or nil
                local tsm = S.Compat.TSMData(key)
                local hit = (entry.below and price and price <= entry.below) or (entry.above and price and price >= entry.above)
                out[#out + 1] = {
                    key = key, name = name or UNKNOWN, known = name ~= nil, quality = quality, icon = icon,
                    price = price, ref = ref, change = diff,
                    spd = tsm and tsm.soldPerDay, rate = tsm and tsm.saleRate,
                    age = m and m.age, hit = hit,
                }
            end
        end
        for _, saved in pairs(S.db.global.favourites or {}) do
            if #out >= 40 then break end
            local key = type(saved) == "table" and (S.Prices.KeyForLink(saved.link) or saved.itemID) or nil
            if key and not seen[key] then
                seen[key] = true
                local name, quality, icon = ItemNameAndIcon(key)
                name = name or (type(saved) == "table" and saved.name)
                if name then
                    local m = S.Prices.Metrics(key)
                    local price = S.Prices.Get(key)
                    local ref = m and m.valid and m.fmv or (m and m.usual)
                    local diff = (price and ref and ref > 0) and ((price - ref) / ref) or nil
                    local tsm = S.Compat.TSMData(key)
                    out[#out + 1] = {
                        key = key, name = name, known = true, quality = quality, icon = icon,
                        price = price, ref = ref, change = diff,
                        spd = tsm and tsm.soldPerDay, rate = tsm and tsm.saleRate, age = m and m.age,
                    }
                end
            end
        end
        table.sort(out, function(a, b)
            if (a.hit == true) ~= (b.hit == true) then return a.hit == true end
            local xa, xb = abs(a.change or 0), abs(b.change or 0)
            if xa ~= xb then return xa > xb end
            return a.name < b.name
        end)
        return out
    end

    local pool = screenerMode == "spikes" and model.spikes
        or screenerMode == "active" and model.active
        or model.deals
    local out = {}
    for i = 1, #pool do
        local src = pool[i]
        if not selectedSector or src.sector == selectedSector then
            local name, quality, icon = ItemNameAndIcon(src.key)
            out[#out + 1] = {
                key = src.key, name = name or UNKNOWN, known = name ~= nil, quality = quality, icon = icon,
                price = src.price, ref = src.ref, change = src.change,
                avail = src.avail, spd = src.spd, rate = src.rate, age = src.age,
            }
            if #out >= 60 then break end
        end
    end
    return out
end

---------------------------------------------------------------------------
-- Heatmap rendering (2-row proportional treemap)
---------------------------------------------------------------------------
local function HeatWash(change)
    if not change then return P.clear end
    if change >= 0.15 then return K.Faded(K.GAIN, 0.34) end
    if change >= 0.05 then return K.Faded(K.GAIN, 0.22) end
    if change >= 0.015 then return K.Faded(K.GAIN, 0.12) end
    if change <= -0.15 then return K.Faded(K.LOSS, 0.34) end
    if change <= -0.05 then return K.Faded(K.LOSS, 0.22) end
    if change <= -0.015 then return K.Faded(K.LOSS, 0.12) end
    return P.clear
end

local function HeatInk(change)
    if not change then return P.muted end
    if change >= 0.015 then return K.GAIN end
    if change <= -0.015 then return K.LOSS end
    return P.muted
end

local function HeatRim(change, bright)
    if not change then return P.btnRim end
    if change >= 0.015 then
        if bright then return K.GAIN end
        if change >= 0.15 then return K.Faded(K.GAIN, 0.75) end
        if change >= 0.05 then return K.Faded(K.GAIN, 0.58) end
        return K.Faded(K.GAIN, 0.42)
    end
    if change <= -0.015 then
        if bright then return K.LOSS end
        if change <= -0.15 then return K.Faded(K.LOSS, 0.75) end
        if change <= -0.05 then return K.Faded(K.LOSS, 0.58) end
        return K.Faded(K.LOSS, 0.42)
    end
    return bright and P.accent or P.btnRim
end

local function TileRim(sec, hovered)
    if not sec then return P.btnRim end
    if selectedSector == sec.key then return P.accent end
    return HeatRim(sec.change, hovered)
end

local function FormatVol(e)
    if e.spd and e.spd >= 0.05 then
        local v = e.spd
        if v >= 1000 then return string.format("%.1fk/d", v / 1000) end
        if v >= 10 then return string.format("%d/d", floor(v + 0.5)) end
        return string.format("%.1f/d", v)
    end
    if e.avail and e.avail > 0 then return tostring(e.avail) end
    return ""
end

local function ShowSectorTooltip(tile)
    local sec = tile.sector
    if not sec then return end
    GameTooltip:SetOwner(tile, "ANCHOR_RIGHT")
    GameTooltip:SetText(sec.name, 1, 1, 1)
    local pctText = K.ColorCode(HeatInk(sec.change)) .. K.Percent(sec.change) .. "|r vs 14d market"
    GameTooltip:AddDoubleLine("Sector move", pctText, P.muted[1], P.muted[2], P.muted[3], 1, 1, 1)
    GameTooltip:AddDoubleLine("Tracked items", FormatLargeNumber(sec.count) .. " (" .. sec.deals .. " deals)",
        P.muted[1], P.muted[2], P.muted[3], P.bright[1], P.bright[2], P.bright[3])
    if #sec.dips > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Top Deals (below 14d avg)", K.GAIN[1], K.GAIN[2], K.GAIN[3])
        for i = 1, #sec.dips do
            local d = sec.dips[i]
            local name = ItemNameAndIcon(d.key) or ("Item " .. tostring(d.key))
            GameTooltip:AddDoubleLine(name, K.Money(d.price) .. "  " .. K.ColorCode(K.GAIN) .. K.Percent(d.change) .. "|r",
                P.text[1], P.text[2], P.text[3], 1, 1, 1)
        end
    end
    if #sec.surges > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Top Spikes (above 14d avg)", K.LOSS[1], K.LOSS[2], K.LOSS[3])
        for i = 1, #sec.surges do
            local s = sec.surges[i]
            local name = ItemNameAndIcon(s.key) or ("Item " .. tostring(s.key))
            GameTooltip:AddDoubleLine(name, K.Money(s.price) .. "  " .. K.ColorCode(K.LOSS) .. K.Percent(s.change) .. "|r",
                P.text[1], P.text[2], P.text[3], 1, 1, 1)
        end
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(selectedSector == sec.key and "Click to show all sectors." or "Click to filter screener to this sector.",
        P.muted[1], P.muted[2], P.muted[3])
    GameTooltip:Show()
end

local TILE_WASH_ROUND = { radius = 4, x = 1, top = 1, bottom = 1 }
local TILE_WASH_SQ = { x = 1, top = 1, bottom = 1 }

local function AcquireTile(idx)
    local t = tiles[idx]
    if t then return t end
    t = CreateFrame("Button", nil, heatmapFrame)
    t.box = K.Box(t, P.raised, P.btnRim, { radius = 5 })
    t.wash = W.Box(t, P.clear, nil, TILE_WASH_ROUND, TILE_WASH_SQ, 2)
    t.hover = W.Tint(t, P.hoverRow, TILE_WASH_ROUND, TILE_WASH_SQ)

    t.name = K.Text(t, "note", P.bright, "LEFT")
    t.name:SetPoint("TOPLEFT", 8, -7)
    t.name:SetPoint("TOPRIGHT", -6, -7)
    t.name:SetWordWrap(false)

    t.pct = K.Text(t, "kpi", P.bright, "LEFT")
    t.pct:SetPoint("BOTTOMLEFT", 8, 18)
    t.pct:SetWordWrap(false)

    t.sub = K.Text(t, "micro", P.muted, "LEFT")
    t.sub:SetPoint("BOTTOMLEFT", 8, 6)
    t.sub:SetPoint("BOTTOMRIGHT", -6, 6)
    t.sub:SetWordWrap(false)

    t:SetScript("OnEnter", function(self)
        self.hover:Show()
        self.box:SetRim(TileRim(self.sector, true))
        ShowSectorTooltip(self)
    end)
    t:SetScript("OnLeave", function(self)
        self.hover:Hide()
        self.box:SetRim(TileRim(self.sector, false))
        if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
    end)
    t:SetScript("OnClick", function(self)
        if not self.sector then return end
        W.Play("IG_MAINMENU_OPTION_CHECKBOX_ON")
        if selectedSector == self.sector.key then
            selectedSector = nil
        else
            selectedSector = self.sector.key
        end
        if screenerMode == "watch" and selectedSector then
            screenerMode = "deals"
            screenerPills:Choose(screenerMode)
        end
        D.Refresh()
    end)
    tiles[idx] = t
    return t
end

local function LayoutHeatmap(sectors)
    local w = heatmapFrame:GetWidth() or 0
    local h = heatmapFrame:GetHeight() or 0
    if w <= 10 or h <= 10 then return end
    local n = sectors and #sectors or 0
    heatmapEmpty:SetShown(n == 0)
    for i = n + 1, #tiles do tiles[i]:Hide() end
    if n == 0 then return end

    local GAP = 4
    local topN = n <= 4 and n or ceil(n / 2)
    local botN = n - topN

    local topArea, botArea = 0, 0
    for i = 1, topN do topArea = topArea + sectors[i].area end
    for i = topN + 1, n do botArea = botArea + sectors[i].area end

    local topH = botN == 0 and h or floor(max(h * 0.48, min(h * 0.60, (h - GAP) * topArea / max(1, topArea + botArea))))
    local botH = botN > 0 and max(1, h - GAP - topH) or 0

    local function PlaceRow(from, to, yOff, rowH, rowArea)
        local count = to - from + 1
        local availW = w - GAP * (count - 1)
        local x = 0
        for i = from, to do
            local sec = sectors[i]
            local tw = (i == to) and max(1, w - x) or max(48, floor(availW * sec.area / max(1, rowArea)))
            local tile = AcquireTile(i)
            tile.sector = sec
            tile:ClearAllPoints()
            tile:SetPoint("TOPLEFT", x, -yOff)
            tile:SetSize(tw, rowH)
            tile:Show()

            tile.box:SetRim(TileRim(sec, tile:IsMouseOver()))
            tile.wash:SetFill(HeatWash(sec.change))
            tile.name:SetText(sec.name)
            tile.pct:SetText(K.Percent(sec.change))
            K.UseFont(tile.pct, (tw >= 115 and rowH >= 64) and "kpi" or "body")
            W.Paint(tile.pct, HeatInk(sec.change))
            if rowH >= 52 then
                tile.sub:Show()
                tile.sub:SetText(sec.deals > 0
                    and (sec.deals .. K.Plural(sec.deals, " deal", " deals") .. " · " .. sec.count)
                    or (sec.count .. " items"))
                tile.pct:ClearAllPoints()
                tile.pct:SetPoint("BOTTOMLEFT", 8, 19)
            else
                tile.sub:Hide()
                tile.pct:ClearAllPoints()
                tile.pct:SetPoint("BOTTOMLEFT", 8, 6)
            end
            x = x + tw + GAP
        end
    end

    PlaceRow(1, topN, 0, topH, topArea)
    if botN > 0 then PlaceRow(topN + 1, n, topH + GAP, botH, botArea) end
end

-- The heatmap's loader, made the first time the model is read.
local heatmapLoader
local function SetHeatmapLoading(on)
    if on then
        if not heatmapLoader then
            heatmapLoader = K.Loader(heatmapFrame)
            heatmapLoader:SetPoint("CENTER")
        end
        heatmapEmpty:Hide()
        for i = 1, #tiles do tiles[i]:Hide() end
    end
    if heatmapLoader and heatmapLoader:IsShown() ~= on then heatmapLoader:SetShown(on) end
end

---------------------------------------------------------------------------
-- Refresh
---------------------------------------------------------------------------
function D.RefreshScanLine()
    if not (frame and frame:IsVisible() and launch.scanBtn) then return end
    local text = S.Scan.ProgressText()
    if launch.scanText ~= text then
        launch.scanText = text
        kpis.pulse:SetNote(text, P.accent)
    end
    if not launch.scanRunning then
        launch.scanRunning = true
        launch.scanBtn:SetText("Stop Scan")
    end
end

-- The chart's series, tips and marks: made once, as the palette's colors are the theme's own tables.
local NO_POINTS = {}
local chartSpecs
local goldTipLabel = "Account gold"

local function NetColor(pt) return (pt.net or 0) >= 0 and K.GAIN or K.LOSS end

local function GoldTip(pt, _, tip)
    tip:SetText(pt.label or "", 1, 1, 1)
    tip:AddDoubleLine(goldTipLabel, K.Money(pt.gold or 0), P.muted[1], P.muted[2], P.muted[3], 1, 1, 1)
    return true
end

local function PnlTip(pt, _, tip)
    tip:SetText(pt.label or "", 1, 1, 1)
    if (pt.earned or 0) > 0 then
        tip:AddDoubleLine("Earned", K.Money(pt.earned), P.muted[1], P.muted[2], P.muted[3], K.GAIN[1], K.GAIN[2], K.GAIN[3])
    end
    if (pt.spent or 0) > 0 then
        tip:AddDoubleLine("Spent", K.Money(pt.spent), P.muted[1], P.muted[2], P.muted[3], K.LOSS[1], K.LOSS[2], K.LOSS[3])
    end
    local nc = (pt.net or 0) >= 0 and K.GAIN or K.LOSS
    tip:AddDoubleLine("Net", ((pt.net or 0) >= 0 and "+" or "-") .. K.Money(abs(pt.net or 0)),
        P.muted[1], P.muted[2], P.muted[3], nc[1], nc[2], nc[3])
    tip:AddDoubleLine("30d Cumulative", ((pt.cum or 0) >= 0 and "+" or "-") .. K.Money(abs(pt.cum or 0)),
        P.muted[1], P.muted[2], P.muted[3], P.bright[1], P.bright[2], P.bright[3])
    return true
end

local function ChartSpecs()
    if chartSpecs then return chartSpecs end
    chartSpecs = {
        gold = {
            { key = "gold", kind = "area", color = P.accent, alpha = 0.16 },
            { key = "gold", kind = "line", color = P.accent, name = "Account Gold", thick = 2 },
        },
        worth = {
            { key = "gold", kind = "area", color = P.accent, alpha = 0.16 },
            { key = "gold", kind = "line", color = P.accent, name = "Net Worth", thick = 2 },
        },
        pnl = {
            { key = "net", kind = "bars", name = "Daily Net", colorOf = NetColor },
            { key = "cum", kind = "line", axis = "right", color = P.accent, name = "Cumulative", thick = 1.75 },
        },
        zeroMarks = { { y = 0, color = P.line } },
    }
    return chartSpecs
end

local function ApplyChart(ledger, acct)
    if not chartMode then
        chartMode = ledger.daily and "pnl" or (acct.series and "gold" or "pnl")
    end
    -- Without TSM's gold log the series is HST's saved net worth, so the pill and labels say so.
    local isWorth = acct.worth == true
    if chartPills.worthLabel ~= isWorth then
        chartPills.worthLabel = isWorth
        chartPills:SetLabel("gold", isWorth and "Worth" or "Gold")
    end
    chartPills:Choose(chartMode)
    local specs = ChartSpecs()

    if chartMode == "gold" then
        equityChart.spec.series = isWorth and specs.worth or specs.gold
        equityChart.spec.zero = false
        goldTipLabel = isWorth and "Net worth" or "Account gold"
        equityChart.spec.tip = GoldTip
        equityChart:SetMarks(nil)
        equityChart:SetData(acct.series or NO_POINTS)
        if acct.series and #acct.series >= 2 then
            local delta = (acct.series[#acct.series].gold or 0) - (acct.series[1].gold or 0)
            local sign = delta >= 0 and "+" or "-"
            chartNote:SetText("30d: " .. sign .. K.Money(delta))
            W.Paint(chartNote, delta > 0 and K.GAIN or delta < 0 and K.LOSS or P.muted)
        else
            chartNote:SetText(isWorth and "Tracks worth across alts" or "Tracks gold across alts")
            W.Paint(chartNote, P.muted)
        end
    else
        equityChart.spec.series = specs.pnl
        equityChart.spec.zero = true
        equityChart.spec.tip = PnlTip
        equityChart:SetMarks(specs.zeroMarks)
        equityChart:SetData(ledger.daily or NO_POINTS)
        if ledger.daily then
            chartNote:SetText(FormatLargeNumber(ledger.soldCount) .. " sold · " .. K.Money(ledger.earned))
            W.Paint(chartNote, P.muted)
        else
            chartNote:SetText("No trades in 30 days")
            W.Paint(chartNote, P.muted)
        end
    end
end

function D.Refresh()
    if not (frame and frame:IsVisible()) then return end
    local live = S.Window.IsLive()

    -- 1. Top portfolio & market pulse strip.
    local myGold = GetMoney() or 0
    local acct = AccountGold()
    S.Anim.RollMoney(kpis.gold.value, myGold)
    if acct and acct.charCount > 1 and acct.totalGold > myGold then
        kpis.gold:SetNote((acct.worth and "Net worth " or "Account ") .. K.Money(acct.totalGold)
            .. " (" .. acct.charCount .. " chars)", live and K.GAIN or P.muted)
    else
        kpis.gold:SetNote(live and "Live auction house" or "Offline saved view", live and K.GAIN or P.muted)
    end

    local activeCount, listedAsk, pendingGold, pendingCount, undercut, expiring = OwnedSummary()
    local exposure = listedAsk + pendingGold
    S.Anim.RollMoney(kpis.exposure.value, exposure)
    if undercut > 0 then
        local tail = pendingCount > 0
            and (" · " .. pendingCount .. " in mail")
            or (" · " .. activeCount .. " active")
        kpis.exposure:SetNote(undercut .. " undercut" .. tail, P.warning)
    elseif pendingGold > 0 then
        kpis.exposure:SetNote(pendingCount .. K.Plural(pendingCount, " sale", " sales") .. " in mail · " .. activeCount .. " active", K.GAIN)
    elseif activeCount > 0 then
        local expTxt = expiring > 0 and (" · " .. expiring .. " expiring") or ""
        kpis.exposure:SetNote(activeCount .. " active" .. expTxt, P.muted)
    else
        kpis.exposure:SetNote("No listings or mail", P.muted)
    end

    local ledger = LedgerAnalytics()
    S.Anim.RollMoney(kpis.flow.value, ledger.net, S.Anim.SIGNED)
    W.Paint(kpis.flow.value, ledger.net > 0 and K.GAIN or ledger.net < 0 and K.LOSS or P.bright)
    kpis.flow:SetNote(
        ledger.soldCount > 0 and (FormatLargeNumber(ledger.soldCount) .. " sold · " .. K.Money(ledger.earned))
            or (ledger.buyCount > 0 and (FormatLargeNumber(ledger.buyCount) .. " bought") or "No trades in 30 days"),
        P.muted)
    kpis.flow.spark:SetValues(ledger.spark, ledger.net < 0 and K.LOSS or K.GAIN)

    -- nil while the first model is still being read.
    local model = MarketModel()
    launch.scanRunning = S.Scan.IsRunning() or nil
    if model and model.totalItems > 0 then
        if model.pulseChange then
            kpis.pulse.value:SetText(K.Percent(model.pulseChange))
            W.Paint(kpis.pulse.value, HeatInk(model.pulseChange))
        else
            kpis.pulse.value:SetText(FormatLargeNumber(model.totalItems))
            W.Paint(kpis.pulse.value, P.bright)
        end
        if launch.scanRunning then
            launch.scanText = S.Scan.ProgressText()
            kpis.pulse:SetNote(launch.scanText, P.accent)
        else
            launch.scanText = nil
            local age = model.updatedAt and model.updatedAt > 0 and (K.Time(max(0, time() - model.updatedAt)) .. " ago") or ""
            local src = model.source == "tsm" and "TSM App" or "Scan"
            local note = FormatLargeNumber(model.totalItems) .. " items · " .. model.totalDeals .. " deals"
            if age ~= "" then note = src .. " " .. age .. " · " .. model.totalDeals .. " deals" end
            kpis.pulse:SetNote(note, model.totalDeals > 0 and K.GAIN or P.muted)
        end
    else
        kpis.pulse.value:SetText("--")
        W.Paint(kpis.pulse.value, P.muted)
        kpis.pulse:SetNote(model and "Run a Market Scan to populate" or "Reading market data", P.muted)
    end

    -- 2. Single-row execution strip.
    local bagEst, bagPriced, bagTotal = S.PostScan.AppraiseBags()
    if bagTotal > 0 then
        launch.postInfo:SetText(bagPriced .. "/" .. bagTotal .. " bags  ·  " .. K.Money(bagEst))
        W.Paint(launch.postInfo, P.text)
    else
        launch.postInfo:SetText("Bags empty")
        W.Paint(launch.postInfo, P.muted)
    end
    launch.postPresets:Choose(S.db.profile.sellPreset or "fair")
    launch.cancelBtn:SetText(undercut > 0 and ("Cancel (" .. undercut .. ")") or "Cancel Scan")
    launch.scanBtn:SetText(launch.scanRunning and "Stop Scan" or "Market Scan")

    local primary = (live and undercut > 0) and "cancel"
        or (live and bagTotal > 0) and "post"
        or (not S.Compat.TSMFirst() and model and model.totalItems == 0) and "scan"
    launch.cancelBtn:SetStyle(primary == "cancel" and "primary" or nil)
    launch.postBtn:SetStyle(primary == "post" and "primary" or nil)
    launch.scanBtn:SetStyle(primary == "scan" and "primary" or nil)
    launch.radarBtn:SetStyle(nil)
    launch.cancelBtn:SetDisabled(not live)
    launch.postBtn:SetDisabled(not live)
    launch.scanBtn:SetDisabled(not live)
    launch.radarBtn:SetDisabled(not live)

    -- 3. Heatmap + Screener (left column).
    if not model then
        heatmapNote:SetText("Reading market data")
    elseif model.totalItems > 0 then
        heatmapNote:SetText(FormatLargeNumber(model.totalItems) .. " items · vs 14d avg")
    else
        heatmapNote:SetText("No market data yet")
    end
    SetHeatmapLoading(not model)
    if model then LayoutHeatmap(model.sectors) end

    screenerPills:Choose(screenerMode)
    if selectedSector and screenerMode ~= "watch" then
        screenerFilterTag:SetText((SECTOR_NAME[selectedSector] or selectedSector) .. "  ×")
        screenerFilterTag:Show()
    else
        screenerFilterTag:Hide()
    end
    -- The watch list reads saved prices directly; the other lists wait for the model.
    local screenerWaits = not model and screenerMode ~= "watch"
    if screenerTable.loading ~= screenerWaits then screenerTable:SetLoading(screenerWaits) end
    screenerTable:SetEntries(screenerWaits and NO_POINTS or ScreenerRows(model), true)

    -- 4. Equity chart + Trade tape (right column).
    ApplyChart(ledger, acct)
    tapePills:Choose(tapeMode)
    local tapeEntries = tapeMode == "buys" and ledger.buys
        or tapeMode == "top" and ledger.topItems
        or ledger.sales
    tapeTable:SetEntries(tapeEntries, true)

    local acc = S.Prices.Accuracy()
    local mae = (acc and acc.n >= 1) and floor((acc.mae or 0) * 1000 + 0.5) or -1
    local grades = R.Grades()
    local totalG = grades and ((grades.sold or 0) + (grades.expired or 0)) or 0
    local rate = totalG > 0 and floor(grades.sold * 100 / totalG + 0.5) or -1
    if accLine.lastMae ~= mae or accLine.lastRate ~= rate then
        accLine.lastMae, accLine.lastRate = mae, rate
        if mae >= 0 and rate >= 0 then
            accLine:SetText(string.format("±%.1f%% est · %d%% sold", mae / 10, rate))
        elseif rate >= 0 then
            accLine:SetText(string.format("%d%% sold", rate))
        elseif mae >= 0 then
            accLine:SetText(string.format("±%.1f%% est", mae / 10))
        else
            accLine:SetText("")
        end
    end
end

---------------------------------------------------------------------------
-- Build & Layout
---------------------------------------------------------------------------
local function BuildMetricCol(parent, title, role, padL, padR, onClick, hasSpark)
    local c = CreateFrame(onClick and "Button" or "Frame", nil, parent)
    c:SetHeight(64)
    c.title = K.Text(c, "micro", P.muted, "LEFT")
    c.title:SetPoint("TOPLEFT", padL, -4)
    c.title:SetText(title)

    local valY = role == "hero" and -18 or -21
    c.value = K.Text(c, role, P.bright, "LEFT")
    c.value:SetPoint("TOPLEFT", padL, valY)
    c.value:SetWordWrap(false)

    c.note = K.Text(c, "note", P.muted, "LEFT")
    c.note:SetPoint("BOTTOMLEFT", padL, 4)
    c.note:SetPoint("BOTTOMRIGHT", -padR, 4)
    c.note:SetWordWrap(false)

    if hasSpark then
        c.spark = K.Spark(c, 58, 22)
        c.spark:SetPoint("TOPRIGHT", -padR, -18)
        c.value:SetPoint("TOPRIGHT", c.spark, "TOPLEFT", -6, -3)
    else
        c.value:SetPoint("TOPRIGHT", -padR, valY)
    end

    if onClick then
        local hover = W.Fill(c, P.hoverRow, "BACKGROUND")
        hover:SetAllPoints()
        hover:Hide()
        c:SetScript("OnClick", onClick)
        c:SetScript("OnEnter", function()
            hover:Show()
            W.Paint(c.title, P.text)
        end)
        c:SetScript("OnLeave", function()
            hover:Hide()
            W.Paint(c.title, P.muted)
        end)
    end

    function c:SetNote(text, color)
        self.note:SetText(text or "")
        W.Paint(self.note, color or P.muted)
    end
    return c
end

function D.Build(parent)
    P = K.Palette()
    frame = parent
    D.frame = parent

    -- 1. Top portfolio & market pulse strip.
    local metricStrip = CreateFrame("Frame", nil, parent)
    metricStrip:SetPoint("TOPLEFT", 18, -10)
    metricStrip:SetPoint("TOPRIGHT", -18, -10)
    metricStrip:SetHeight(64)

    kpis.gold = BuildMetricCol(metricStrip, "LIQUID GOLD", "hero", 0, 12)
    kpis.exposure = BuildMetricCol(metricStrip, "EXPOSURE", "kpi", 12, 12, function() S.Window.Select("auctions") end)
    kpis.flow = BuildMetricCol(metricStrip, "30D P&L", "kpi", 12, 12, function() S.Window.Select("history") end, true)
    kpis.pulse = BuildMetricCol(metricStrip, "MARKET PULSE", "kpi", 12, 0, function()
        selectedSector = nil
        screenerMode = "deals"
        D.Refresh()
    end)

    local metricDivs = {}
    for i = 1, 3 do
        local d = K.Hairline(metricStrip, true)
        d:SetHeight(42)
        metricDivs[i] = d
    end

    local div1 = K.Hairline(parent)
    div1:SetPoint("TOPLEFT", metricStrip, "BOTTOMLEFT", 0, -8)
    div1:SetPoint("TOPRIGHT", metricStrip, "BOTTOMRIGHT", 0, -8)

    -- 2. Compact single-row execution bar.
    local bar = CreateFrame("Frame", nil, parent)
    bar:SetPoint("TOPLEFT", div1, "BOTTOMLEFT", 0, -8)
    bar:SetPoint("TOPRIGHT", div1, "BOTTOMRIGHT", 0, -8)
    bar:SetHeight(K.CONTROL_H)

    launch.postBtn = K.Button(bar, "Post Scan")
    launch.postBtn:Fit(92)
    launch.postBtn:SetPoint("LEFT", 0, 0)
    launch.postBtn:SetScript("OnClick", function()
        S.Window.Select("selling")
        S.Selling.OpenPostScan(true)
    end)

    local presetItems = {}
    for i, k in ipairs(R.PRESET_ORDER) do presetItems[i] = { k, R.PRESETS[k].name } end
    launch.postPresets = K.Pills(bar, presetItems, function(k)
        if k == S.db.profile.sellPreset then return end
        S.db.profile.sellPreset = k
        S.PostScan.RulesChanged()
    end, K.CONTROL_H, false)
    launch.postPresets:SetPoint("LEFT", launch.postBtn, "RIGHT", 8, 0)

    launch.postInfo = K.Text(bar, "note", P.text, "LEFT")
    launch.postInfo:SetPoint("LEFT", launch.postPresets, "RIGHT", 10, 0)
    launch.postInfo:SetWordWrap(false)

    launch.radarBtn = K.Button(bar, "Deal Radar")
    launch.radarBtn:Fit(88)
    launch.radarBtn:SetPoint("RIGHT", 0, 0)
    launch.radarBtn:SetScript("OnClick", function()
        S.Window.Select("shopping")
        S.Shopping.OpenSniper()
    end)

    launch.scanBtn = K.Button(bar, "Market Scan")
    launch.scanBtn:Fit(96)
    launch.scanBtn:SetPoint("RIGHT", launch.radarBtn, "LEFT", -6, 0)
    launch.scanBtn:SetScript("OnClick", function()
        if S.Scan.IsRunning() then S.Scan.Stop() else S.Scan.Start() end
    end)

    launch.cancelBtn = K.Button(bar, "Cancel Scan")
    launch.cancelBtn:Fit(96)
    launch.cancelBtn:SetPoint("RIGHT", launch.scanBtn, "LEFT", -6, 0)
    launch.cancelBtn:SetScript("OnClick", function()
        S.Window.Select("auctions")
        S.Auctions.StartScan()
    end)

    launch.postInfo:SetPoint("RIGHT", launch.cancelBtn, "LEFT", -10, 0)

    local div2 = K.Hairline(parent)
    div2:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -8)
    div2:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -8)

    -- 3. Main terminal body (2-column split).
    local body = CreateFrame("Frame", nil, parent)
    body:SetPoint("TOPLEFT", div2, "BOTTOMLEFT", 0, -10)
    body:SetPoint("BOTTOMRIGHT", -18, 10)

    -- Left column: Market Heatmap (top) + Opportunity Screener (bottom).
    local leftCol = CreateFrame("Frame", nil, body)
    leftCol:SetPoint("TOPLEFT")
    leftCol:SetPoint("BOTTOMLEFT")

    local heatHead = K.SectionHead(leftCol, "MARKET HEATMAP", "")
    heatHead:SetPoint("TOPLEFT")
    heatHead:SetPoint("TOPRIGHT")
    heatmapNote = heatHead.right

    heatmapFrame = CreateFrame("Frame", nil, leftCol)
    heatmapFrame:SetPoint("TOPLEFT", heatHead, "BOTTOMLEFT", 0, -6)
    heatmapFrame:SetPoint("TOPRIGHT", heatHead, "BOTTOMRIGHT", 0, -6)
    heatmapFrame:SetHeight(160)

    heatmapEmpty = K.Text(heatmapFrame, "note", P.muted, "CENTER")
    heatmapEmpty:SetPoint("CENTER")
    heatmapEmpty:SetText("Run a Market Scan or load TSM AppHelper to see sector moves.")
    heatmapEmpty:Hide()

    local scrHead = CreateFrame("Frame", nil, leftCol)
    scrHead:SetPoint("TOPLEFT", heatmapFrame, "BOTTOMLEFT", 0, -10)
    scrHead:SetPoint("TOPRIGHT", heatmapFrame, "BOTTOMRIGHT", 0, -10)
    scrHead:SetHeight(K.CONTROL_H)

    local scrLabel = K.Text(scrHead, "micro", P.muted, "LEFT")
    scrLabel:SetPoint("LEFT")
    scrLabel:SetText("SCREENER")

    screenerPills = K.Pills(scrHead, {
        { "deals", "Deals" },
        { "spikes", "Spikes" },
        { "active", "Active" },
        { "watch", "Watch" },
    }, function(k)
        screenerMode = k
        D.Refresh()
    end, K.CONTROL_H, false)
    screenerPills:SetPoint("LEFT", scrLabel, "RIGHT", 10, 0)

    screenerFilterTag = CreateFrame("Button", nil, scrHead)
    screenerFilterTag:SetHeight(K.CONTROL_H)
    screenerFilterTag:SetPoint("RIGHT", 0, 0)
    screenerFilterTag.label = K.Text(screenerFilterTag, "micro", P.accent, "RIGHT")
    screenerFilterTag.label:SetPoint("RIGHT")
    function screenerFilterTag:SetText(txt)
        self.label:SetText(txt)
        self:SetWidth(max(40, ceil(self.label:GetStringWidth()) + 8))
    end
    screenerFilterTag:SetScript("OnClick", function()
        W.Play("IG_MAINMENU_OPTION_CHECKBOX_OFF")
        selectedSector = nil
        D.Refresh()
    end)
    screenerFilterTag:SetScript("OnEnter", function(self) W.Paint(self.label, P.bright) end)
    screenerFilterTag:SetScript("OnLeave", function(self) W.Paint(self.label, P.accent) end)
    screenerFilterTag:Hide()

    screenerTable = K.Table(leftCol, {
        id = "deskScreener",
        empty = "No matching items yet.",
        columns = {
            { key = "name", title = "Item", fill = 2,
              icon = function(e) return e.icon end,
              text = function(e) return K.QualityCode(e.quality) .. e.name .. "|r" end,
              sort = function(e) return e.name end },
            { key = "price", title = "Price", width = 88, justify = "RIGHT",
              money = function(e) return e.price end },
            { key = "change", title = "vs 14d", width = 56, justify = "RIGHT",
              text = function(e) return e.change and K.Percent(e.change) or "" end,
              sort = function(e) return e.change or 0 end,
              color = function(e)
                  if not e.change then return P.muted end
                  return e.change <= -0.05 and K.GAIN or e.change >= 0.05 and K.LOSS or P.muted
              end },
            { key = "vol", title = "Vol", width = 52, justify = "RIGHT",
              text = FormatVol,
              sort = function(e) return e.spd or e.avail or 0 end,
              color = function() return P.muted end },
            { key = "rate", title = "Rate", width = 44, justify = "RIGHT",
              text = function(e)
                  if e.rate then return floor(e.rate * 100 + 0.5) .. "%" end
                  if e.age then return e.age == 0 and "now" or (e.age .. "d") end
                  return ""
              end,
              sort = function(e) return e.rate or -(e.age or 999) end,
              color = function(e)
                  if e.rate then return e.rate >= 0.25 and K.GAIN or e.rate < 0.08 and P.warning or P.text end
                  return (e.age and e.age > 3) and P.warning or P.muted
              end },
        },
        onEnter = function(e, row)
            if e.key then S.Market.Tip(row, e.key, e.known and e.name or nil) end
        end,
        onClick = function(e, button, row)
            if button == "RightButton" then
                K.ItemMenu(row, { name = e.known and e.name or nil, key = e.key })
            elseif S.Window.IsLive() and e.known then
                S.Window.Select("shopping")
                S.Shopping.SearchExact(e.name)
            else
                S.ItemPage.Open({ key = e.key, name = e.known and e.name or nil })
            end
        end,
    })
    screenerTable:SetPoint("TOPLEFT", scrHead, "BOTTOMLEFT", 0, -6)
    screenerTable:SetPoint("BOTTOMRIGHT", 0, 0)

    local colDiv = K.Hairline(body, true)
    colDiv:SetPoint("TOP", leftCol, "TOPRIGHT", 14, 0)
    colDiv:SetPoint("BOTTOM", leftCol, "BOTTOMRIGHT", 14, 0)

    -- Right column: Equity / P&L Chart (top) + Trade Tape & Top Items (bottom).
    local rightCol = CreateFrame("Frame", nil, body)
    rightCol:SetPoint("TOPRIGHT")
    rightCol:SetPoint("BOTTOMRIGHT")

    local chartHead = CreateFrame("Frame", nil, rightCol)
    chartHead:SetPoint("TOPLEFT")
    chartHead:SetPoint("TOPRIGHT")
    chartHead:SetHeight(K.CONTROL_H)

    chartPills = K.Pills(chartHead, {
        { "pnl", "30D P&L" },
        { "gold", "Gold" },
    }, function(k)
        chartMode = k
        D.Refresh()
    end, K.CONTROL_H, false)
    chartPills:SetPoint("LEFT")

    chartNote = K.Text(chartHead, "note", P.muted, "RIGHT")
    chartNote:SetPoint("RIGHT")
    chartNote:SetPoint("LEFT", chartPills, "RIGHT", 8, 0)
    chartNote:SetWordWrap(false)

    local chartCard = CreateFrame("Frame", nil, rightCol)
    chartCard:SetPoint("TOPLEFT", chartHead, "BOTTOMLEFT", 0, -6)
    chartCard:SetPoint("TOPRIGHT", chartHead, "BOTTOMRIGHT", 0, -6)
    chartCard:SetHeight(160)
    K.Box(chartCard, P.raised, P.hairline, { radius = 6 })

    equityChart = K.Chart(chartCard, {
        series = {
            { key = "net", kind = "bars", color = K.GAIN, name = "Daily Net" },
            { key = "cum", kind = "line", axis = "right", color = P.accent, name = "Cumulative" },
        },
        zero = true,
        grid = 3,
        empty = "Trade history and account gold appear here.",
        format = function(v) return K.Money(v) end,
        label = function(pt) return pt.label or "" end,
    })
    equityChart:SetPoint("TOPLEFT", 6, -6)
    equityChart:SetPoint("BOTTOMRIGHT", -6, 6)

    local tapeHead = CreateFrame("Frame", nil, rightCol)
    tapeHead:SetPoint("TOPLEFT", chartCard, "BOTTOMLEFT", 0, -10)
    tapeHead:SetPoint("TOPRIGHT", chartCard, "BOTTOMRIGHT", 0, -10)
    tapeHead:SetHeight(K.CONTROL_H)

    tapePills = K.Pills(tapeHead, {
        { "sales", "Sales" },
        { "buys", "Buys" },
        { "top", "Top Items" },
    }, function(k)
        tapeMode = k
        D.Refresh()
    end, K.CONTROL_H, false)
    tapePills:SetPoint("LEFT")

    accLine = K.Text(tapeHead, "micro", P.muted, "RIGHT")
    accLine:SetPoint("RIGHT")
    accLine:SetPoint("LEFT", tapePills, "RIGHT", 8, 0)
    accLine:SetWordWrap(false)

    tapeTable = K.Table(rightCol, {
        id = "deskTape",
        empty = "Sales and purchases appear here from your ledger.",
        columns = {
            { key = "name", title = "Item", fill = 2,
              icon = function(e) return e.icon end,
              text = function(e) return e.name end },
            { key = "qty", title = "Qty", width = 38, justify = "RIGHT", field = "qty" },
            { key = "gold", title = "Gold", width = 92, justify = "RIGHT",
              money = function(e) return e.gold end,
              color = function() return tapeMode == "buys" and K.LOSS or K.GAIN end },
            { key = "meta", title = "Info", width = 56, justify = "RIGHT",
              text = function(e)
                  if tapeMode == "top" then return (e.sales or 1) .. "x" end
                  return K.Time(e.ago or 0)
              end,
              sort = function(e) return tapeMode == "top" and (e.sales or 0) or (e.ago or 0) end,
              color = function() return P.muted end },
        },
        onEnter = function(e, row)
            if e.itemID then S.Market.Tip(row, e.itemID, e.known and e.name or nil) end
        end,
        onClick = function(e, button, row)
            local name = e.known and e.name or nil
            if button == "RightButton" then
                K.ItemMenu(row, { name = name, key = e.itemID, itemID = e.itemID })
            else
                S.ItemPage.Open({ key = e.itemID, name = name, itemID = e.itemID })
            end
        end,
    })
    tapeTable:SetPoint("TOPLEFT", tapeHead, "BOTTOMLEFT", 0, -6)
    tapeTable:SetPoint("BOTTOMRIGHT", 0, 0)

    local function Layout()
        local w = metricStrip:GetWidth() or 0
        if w <= 1 then return end

        local w1 = floor(w * 0.28)
        local w2 = floor(w * 0.22)
        local w3 = floor(w * 0.25)
        local w4 = w - w1 - w2 - w3

        kpis.gold:ClearAllPoints()
        kpis.gold:SetPoint("TOPLEFT", 0, 0)
        kpis.gold:SetWidth(w1)

        kpis.exposure:ClearAllPoints()
        kpis.exposure:SetPoint("TOPLEFT", w1, 0)
        kpis.exposure:SetWidth(w2)

        kpis.flow:ClearAllPoints()
        kpis.flow:SetPoint("TOPLEFT", w1 + w2, 0)
        kpis.flow:SetWidth(w3)

        kpis.pulse:ClearAllPoints()
        kpis.pulse:SetPoint("TOPLEFT", w1 + w2 + w3, 0)
        kpis.pulse:SetWidth(w4)

        metricDivs[1]:ClearAllPoints()
        metricDivs[1]:SetPoint("LEFT", metricStrip, "LEFT", w1, 0)
        metricDivs[2]:ClearAllPoints()
        metricDivs[2]:SetPoint("LEFT", metricStrip, "LEFT", w1 + w2, 0)
        metricDivs[3]:ClearAllPoints()
        metricDivs[3]:SetPoint("LEFT", metricStrip, "LEFT", w1 + w2 + w3, 0)

        local gutter = 28
        local lw = floor((w - gutter) * 0.56)
        leftCol:SetWidth(lw)
        rightCol:SetWidth(max(1, w - lw - gutter))

        local bh = body:GetHeight() or 0
        if bh > 120 then
            local topPanelH = max(124, min(200, floor(bh * 0.40)))
            heatmapFrame:SetHeight(topPanelH)
            chartCard:SetHeight(topPanelH)
        end
        if marketModel then LayoutHeatmap(marketModel.sectors) end
    end
    parent:SetScript("OnSizeChanged", Layout)
    Layout()

    S.Watch.Listen("desk", D.Refresh)
    S.Owned.Listen("desk", D.Refresh)
    local queued
    local function QueuedRefresh()
        queued = nil
        D.Refresh()
    end
    S.Prices.Listen("desk", function()
        modelDirty = true
        lastPriceWrite = GetTime()
        if queued or S.Scan.IsRunning() or not (frame and frame:IsVisible()) then return end
        queued = true
        C_Timer.After(0, QueuedRefresh)
    end)
    W.OnTheme(function()
        if frame and frame:IsVisible() and marketModel then LayoutHeatmap(marketModel.sectors) end
    end)
end

function D.OnShow()
    S.PostScan.ForgetAppraisal()
    if S.History and S.History.ImportTSM then S.History.ImportTSM() end
    D.Refresh()
end

function D.OnHide()
    StopNameWaiter()
    StopModel()
end

-- Turning Super Auction House off drops the market index's and the snapshot's waiters: drop the read waiting on them.
S.WhenOff(StopModel)

function D.Find() S.Palette.Open() end
