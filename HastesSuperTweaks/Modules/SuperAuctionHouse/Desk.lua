-- The Desk: your gold, your sales and the market's prices at a glance, read from saved and app-synced data with no
-- auction house queries. It's made of blocks the player can hide, move and resize (DeskEdit.lua):
--   figures      your gold, what's on sale, profit over 30 days, how today's prices compare
--   the scan bar Post Scan with its presets, Cancel Scan, Market Scan, Sniper
--   big blocks   in two columns: prices by category (click one to filter the deals), the deals (with spikes, the
--                busiest items and the watched ones), the profit or gold chart, and sales, buys and top items
-- A block is built the first time it shows, and a hidden one isn't filled.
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
local shown = {} -- the blocks showing now, by key (see Layout)
local kpis = {}
local launch = {}
local heatmapFrame, heatmapEmpty, comparePick, compareLabel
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
    { key = "gear",    name = "Gear" },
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
            -- Only a row a list still has room for starts the count again.
            misses = (rec.k == "sold" and #sales < 30 or rec.k == "bought" and #buys < 30) and 0 or misses + 1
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
        -- This character's gold stands for the days before it too, as any other's first number does.
        if not hasMe then
            for d = 1, 29 do dayTotals[d] = dayTotals[d] + myMoney end
        end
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
-- What prices are compared with: the compareDays setting, 1, 3, 7 or 14 days. An item's price now is held against its
-- average daily low over that many days before it (S.Prices.Past), and against the last 7 days in a column of its own.
-- With TSM's data 14 days is TSM's market value; fewer days are the player's own scans, and while those are old or
-- have no earlier day yet, TSM's 14 days stand in and the picker says so.
---------------------------------------------------------------------------
local WEEK, TSM_DAYS, OLD_SCAN = 7, 14, 3 * DAY
local VS = { [1] = "vs 1 day ago", [3] = "vs the last 3 days", [7] = "vs the last 7 days", [14] = "vs the last 14 days" }
local VS_TITLE = { [1] = "vs 1 day", [3] = "vs 3 days", [7] = "vs 7 days", [14] = "vs 14 days" }
local VS_TSM = "vs TSM's last 14 days"
local STAND_IN = "Last 14 days (TSM)"
local OWN_LEAST = 0.05 -- the least share of the items the player's own scans must know an earlier price of

local function CompareDays()
    local days = S.db.profile.compareDays
    return S.COMPARE_DAYS[days] and days or 1
end

-- Whether the last scan is too old to say what prices were a few days ago.
local function OldScan() return time() - (S.Prices.LastScan() or 0) > OLD_SCAN end

local function VsText(days, byTSM) return byTSM and VS_TSM or VS[days] end

---------------------------------------------------------------------------
-- Market model: sectors (for the category tiles) + the lists of deals, spikes and busiest items.
-- Read a moment each frame (S.Market.Each) when the market snapshot or the saved scan changes, then kept in memory.
-- A price write marks it stale; it's read again once writes have been quiet for MODEL_SETTLE seconds, and a read
-- under way is never restarted. Until the first one is ready the panels it feeds show a loader.
---------------------------------------------------------------------------
local TOP_N = 120
local MODEL_SETTLE = 1
local marketModel
local sigSnap, sigCount, sigScan, sigDays -- what the model (or the read under way) was read from
local modelJob, modelSerial, modelDirty = nil, 0, false
local lastPriceWrite, settleQueued = 0, false

local function SameSource(snap)
    if sigDays ~= CompareDays() then return false end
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

local function NewEntry(id, secKey, minP, ref, change, week, avail, spd, rate, age, score)
    return {
        key = id, sector = secKey, price = minP, ref = ref, change = change, week = week,
        avail = avail, spd = spd, rate = rate, age = age, score = score,
    }
end

-- How far a price is from another: -0.3 is 30% under. Nil without one.
local function ChangeFrom(price, ref) return ref and ref > 0 and (price - ref) / ref or nil end

-- days, byTSM: what its prices are compared with. compared: how many items had something to compare with.
local function NewModelState(snap, days, byTSM)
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
        snap = snap, secMap = secMap, days = days, byTSM = byTSM, compared = 0,
        deals = {}, spikes = {}, active = {},
        totalItems = 0, totalDeals = 0, pulseWSum = 0, pulseWChg = 0,
    }
end

-- ref: the item's price over the days compared with; weekRef: over the last 7.
local function Ingest(st, id, minP, ref, weekRef, avail, spd, rate, age)
    if not (minP and minP > 0) then return end
    local snap = st.snap
    st.totalItems = st.totalItems + 1
    local secKey = ClassifyItem(id)
    local sec = st.secMap[secKey]
    sec.count = sec.count + 1

    local change, week = ChangeFrom(minP, ref), ChangeFrom(minP, weekRef)
    local vol = spd or avail or 0
    local turnover = vol * (ref or minP)
    sec.turnover = sec.turnover + turnover

    if change then
        st.compared = st.compared + 1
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
                local entry = NewEntry(id, secKey, minP, ref, change, week, avail, spd, rate, age, score)
                if inAll then HeapPush(st.deals, TOP_N, entry) end
                if inSec then HeapPush(sec.dips, 3, entry) end
            end
        elseif change >= 0.15 and minP >= 500 and liquid then
            local score = min(change, 2.0) * log(1 + max(1, turnover / 1000))
            local inAll, inSec = Admits(st.spikes, TOP_N, score), Admits(sec.surges, 2, score)
            if inAll or inSec then
                local entry = NewEntry(id, secKey, minP, ref, change, week, avail, spd, rate, age, score)
                if inAll then HeapPush(st.spikes, TOP_N, entry) end
                if inSec then HeapPush(sec.surges, 2, entry) end
            end
        end
    end

    if turnover > 0 and minP >= 100 and Admits(st.active, TOP_N, turnover) then
        HeapPush(st.active, TOP_N, NewEntry(id, secKey, minP, ref, change, week, avail, spd, rate, age, turnover))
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
        days = st.days, byTSM = st.byTSM, compared = st.compared > 0,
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

-- Starts reading the model. finished(model) runs when it's ready, possibly before this returns. standIn: compare with
-- TSM's 14 days whatever the setting says.
local function StartModel(snap, finished, standIn)
    modelSerial = modelSerial + 1
    local serial = modelSerial
    modelDirty = false
    sigSnap = snap or false
    sigCount, sigScan = S.Prices.SavedCount() or 0, S.Prices.LastScan() or 0
    local days = CompareDays()
    sigDays = days
    local byTSM = snap ~= nil and (standIn or days == TSM_DAYS or OldScan())
    if byTSM then days = TSM_DAYS end
    local Past, today = S.Prices.Past, S.Prices.Today()
    local st = NewModelState(snap, days, byTSM)
    local function Done()
        if serial ~= modelSerial then return end
        modelJob = nil
        -- The player's own scans know too few of the items' earlier prices to go by.
        if snap and not byTSM and st.compared < st.totalItems * OWN_LEAST then return StartModel(snap, finished, true) end
        marketModel = ModelOf(st)
        finished(marketModel)
    end
    if snap then
        local list = snap.list
        modelJob = Over(#list, function(i)
            local r = list[i]
            local ref, weekRef = Past(r.id, today, days, WEEK)
            if byTSM then ref = r.mkt or r.hist or r.rMkt end
            Ingest(st, r.id, r.min, ref, weekRef, r.avail, r.spd, r.rate, 0)
        end, Done)
        return
    end
    -- Saved scan: the market index (Market.lua) already holds each item's count on sale and day.
    modelJob = true
    S.Market.Ensure(function()
        if serial ~= modelSerial then return end
        local realm = S.Prices.Realm()
        local prices = realm and realm.p
        if not prices then return Done() end
        local keys, _, avail, seen, count = S.Market.Index()
        modelJob = Over(count, function(i)
            local key = keys[i]
            if type(key) == "number" then
                local price, day = prices[key], seen[i]
                if price and price > 0 then
                    local ref, weekRef, age
                    if day > 0 then
                        ref, weekRef = Past(key, day, days, WEEK)
                        age = max(0, today - day)
                    end
                    Ingest(st, key, price, ref, weekRef, avail[i], nil, nil, age)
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
    -- Another choice of days doesn't wait for the prices to settle.
    if marketModel and sigDays == CompareDays()
        and (lastPriceWrite + MODEL_SETTLE > GetTime() or modelDirty and S.Scan.IsRunning()) then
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

-- A row for a watched item, its price compared as the model does the market's: TSM's price is today's, a saved one is
-- from the day it was last seen.
local function WatchRow(key, name, quality, icon, days, byTSM)
    local price, tsm = S.Prices.Get(key), S.Compat.TSMData(key)
    local ref, weekRef
    local now = S.Compat.TSMFirst() and S.Compat.TSMPrice(key) and S.Prices.Today() or S.Prices.LastDay(key)
    if now then ref, weekRef = S.Prices.Past(key, now, days, WEEK) end
    if byTSM then ref = S.Compat.TSMValue(key) end
    return {
        key = key, name = name or UNKNOWN, known = name ~= nil, quality = quality, icon = icon, price = price, ref = ref,
        change = price and ChangeFrom(price, ref), week = price and ChangeFrom(price, weekRef),
        spd = tsm and tsm.soldPerDay, rate = tsm and tsm.saleRate, age = S.Prices.Age(key),
    }
end

-- The list's rows, and what they're compared with: how many days, and whether that's TSM's market value.
local function ScreenerRows(model)
    if screenerMode == "watch" then
        local days = CompareDays()
        local byTSM = S.Compat.TSMFirst()
            and (days == TSM_DAYS or OldScan() or marketModel ~= nil and marketModel.byTSM) or false
        if byTSM then days = TSM_DAYS end
        local out, seen = {}, {}
        local watch = S.Watch.All()
        if watch then
            for key, entry in pairs(watch) do
                seen[key] = true
                local name, quality, icon = ItemNameAndIcon(key)
                if entry.n and entry.n ~= "" then name = entry.n end
                local row = WatchRow(key, name, quality, icon, days, byTSM)
                local price = row.price
                row.hit = (entry.below and price and price <= entry.below) or (entry.above and price and price >= entry.above)
                out[#out + 1] = row
            end
        end
        for _, saved in pairs(S.db.global.favourites or {}) do
            if #out >= 40 then break end
            local key = type(saved) == "table" and (S.Prices.KeyForLink(saved.link) or saved.itemID) or nil
            if key and not seen[key] then
                seen[key] = true
                local name, quality, icon = ItemNameAndIcon(key)
                name = name or saved.name
                if name then out[#out + 1] = WatchRow(key, name, quality, icon, days, byTSM) end
            end
        end
        table.sort(out, function(a, b)
            if (a.hit == true) ~= (b.hit == true) then return a.hit == true end
            local xa, xb = abs(a.change or 0), abs(b.change or 0)
            if xa ~= xb then return xa > xb end
            return a.name < b.name
        end)
        return out, days, byTSM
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
                price = src.price, ref = src.ref, change = src.change, week = src.week,
                avail = src.avail, spd = src.spd, rate = src.rate, age = src.age,
            }
            if #out >= 60 then break end
        end
    end
    return out, model.days, model.byTSM
end

---------------------------------------------------------------------------
-- The category tiles, in two rows (one when the block is short), each as wide as its share of the market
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

-- With TSM's data the deals list shows how many sell a day and how often they do; without it, how many were on sale and
-- how long ago that was. Its columns' titles follow (SyncColumns).
local tsmRows = false

local function FormatVol(e)
    if tsmRows then
        local v = e.spd
        if not v or v < 0.05 then return "" end
        if v >= 1000 then return string.format("%.1fk", v / 1000) end
        if v >= 10 then return tostring(floor(v + 0.5)) end
        return string.format("%.1f", v)
    end
    return e.avail and e.avail > 0 and tostring(e.avail) or ""
end

local function FormatRate(e)
    if tsmRows then return e.rate and floor(e.rate * 100 + 0.5) .. "%" or "" end
    return e.age and (e.age == 0 and "today" or e.age .. "d ago") or ""
end

local function ShowSectorTooltip(tile)
    local sec = tile.sector
    if not sec then return end
    GameTooltip:SetOwner(tile, "ANCHOR_RIGHT")
    GameTooltip:SetText(sec.name, 1, 1, 1)
    GameTooltip:AddDoubleLine("Prices " .. VsText(marketModel.days, marketModel.byTSM),
        K.ColorCode(HeatInk(sec.change)) .. K.Percent(sec.change) .. "|r", P.muted[1], P.muted[2], P.muted[3], 1, 1, 1)
    GameTooltip:AddDoubleLine("Items with a price", FormatLargeNumber(sec.count),
        P.muted[1], P.muted[2], P.muted[3], P.bright[1], P.bright[2], P.bright[3])
    if #sec.dips > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Best deals", K.GAIN[1], K.GAIN[2], K.GAIN[3])
        for i = 1, #sec.dips do
            local d = sec.dips[i]
            local name = ItemNameAndIcon(d.key) or ("Item " .. tostring(d.key))
            GameTooltip:AddDoubleLine(name, K.Money(d.price) .. "  " .. K.ColorCode(K.GAIN) .. K.Percent(d.change) .. "|r",
                P.text[1], P.text[2], P.text[3], 1, 1, 1)
        end
    end
    if #sec.surges > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Biggest spikes", K.LOSS[1], K.LOSS[2], K.LOSS[3])
        for i = 1, #sec.surges do
            local s = sec.surges[i]
            local name = ItemNameAndIcon(s.key) or ("Item " .. tostring(s.key))
            GameTooltip:AddDoubleLine(name, K.Money(s.price) .. "  " .. K.ColorCode(K.LOSS) .. K.Percent(s.change) .. "|r",
                P.text[1], P.text[2], P.text[3], 1, 1, 1)
        end
    end
    if shown.deals then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(selectedSector == sec.key and "Click to list every category."
            or "Click to list only this category.", P.muted[1], P.muted[2], P.muted[3])
    end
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
        -- A tile filters the deals list: with that hidden there's nothing to filter.
        if not (self.sector and shown.deals) then return end
        W.Play("IG_MAINMENU_OPTION_CHECKBOX_ON")
        if selectedSector == self.sector.key then
            selectedSector = nil
        else
            selectedSector = self.sector.key
        end
        if screenerMode == "watch" and selectedSector then screenerMode = "deals" end
        D.Refresh()
    end)
    tiles[idx] = t
    return t
end

-- w, h: the room for the tiles.
local TILE_W, TILE_H = 48, 36 -- the least of a tile that fits its name over its change
local function LayoutHeatmap(sectors, w, h)
    if w <= 10 or h <= 10 then return end
    local GAP = 4
    local n = sectors and #sectors or 0
    heatmapEmpty:SetShown(n == 0)
    -- One row in a block too short for two: the biggest categories, as many as fit.
    local oneRow = h < TILE_H * 2 + GAP
    if oneRow then n = min(n, floor((w + GAP) / (TILE_W + GAP))) end
    for i = n + 1, #tiles do tiles[i]:Hide() end
    if n == 0 then return end

    local topN = (n <= 4 or oneRow) and n or ceil(n / 2)
    local botN = n - topN

    local topArea, botArea = 0, 0
    for i = 1, topN do topArea = topArea + sectors[i].area end
    for i = topN + 1, n do botArea = botArea + sectors[i].area end

    local topH = botN == 0 and h or min(h - GAP - TILE_H,
        floor(max(h * 0.48, min(h * 0.60, (h - GAP) * topArea / max(1, topArea + botArea)))))
    local botH = botN > 0 and max(1, h - GAP - topH) or 0

    local function PlaceRow(from, to, yOff, rowH, rowArea)
        local count = to - from + 1
        local availW = w - GAP * (count - 1)
        local x = 0
        for i = from, to do
            local sec = sectors[i]
            local tw = w - x
            if i < to then
                tw = min(max(TILE_W, floor(availW * sec.area / max(1, rowArea))), tw - (to - i) * (TILE_W + GAP))
            end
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
                tile.sub:SetText(sec.deals > 0 and sec.deals .. K.Plural(sec.deals, " deal", " deals")
                    or sec.count .. K.Plural(sec.count, " item", " items"))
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
-- The blocks: name (what edit mode calls it) and kind ("figure", "bar" or "big"). A big one has the least height it
-- takes, and the least once its column can't hold even that (four of them in the smallest window). One with a head
-- stands as tall as that and its panel in the standard layout; the others share what's left of their column.
---------------------------------------------------------------------------
local BLOCKS = {
    gold = { name = "Your gold", kind = "figure" },
    sale = { name = "On sale", kind = "figure" },
    profit = { name = "Profit, 30 days", kind = "figure" },
    prices = { name = "Prices today", kind = "figure" },
    bar = { name = "Scan buttons", kind = "bar" },
    tiles = { name = "Prices by category", kind = "big", least = 102, tight = 66, head = 26 },
    deals = { name = "Deals", kind = "big", least = 91, tight = 88 },
    chart = { name = "Chart", kind = "big", least = 104, tight = 76, head = 34 },
    sales = { name = "Sales", kind = "big", least = 91, tight = 88 },
}
D.BLOCKS, D.shown = BLOCKS, shown

---------------------------------------------------------------------------
-- Refresh: each showing block is filled, and only what those need is read.
---------------------------------------------------------------------------
-- A scan running: its progress is in the bar along the window's foot, so here only the button changes.
function D.RefreshScanLine()
    if not (shown.bar and frame:IsVisible()) or launch.scanRunning then return end
    launch.scanRunning = true
    launch.scanBtn:SetText("Stop Scan")
end

-- The chart's series, tips and marks: made once, as the palette's colors are the theme's own tables.
local NO_POINTS = {}
local chartSpecs
local goldTipLabel = "Gold on all characters"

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
    tip:AddDoubleLine("Profit", ((pt.net or 0) >= 0 and "+" or "-") .. K.Money(abs(pt.net or 0)),
        P.muted[1], P.muted[2], P.muted[3], nc[1], nc[2], nc[3])
    tip:AddDoubleLine("All 30 days so far", ((pt.cum or 0) >= 0 and "+" or "-") .. K.Money(abs(pt.cum or 0)),
        P.muted[1], P.muted[2], P.muted[3], P.bright[1], P.bright[2], P.bright[3])
    return true
end

local function ChartSpecs()
    if chartSpecs then return chartSpecs end
    chartSpecs = {
        gold = {
            { key = "gold", kind = "area", color = P.accent, alpha = 0.16 },
            { key = "gold", kind = "line", color = P.accent, name = "Gold on all characters", thick = 2 },
        },
        worth = {
            { key = "gold", kind = "area", color = P.accent, alpha = 0.16 },
            { key = "gold", kind = "line", color = P.accent, name = "Net worth", thick = 2 },
        },
        pnl = {
            { key = "net", kind = "bars", name = "Profit", colorOf = NetColor },
            { key = "cum", kind = "line", axis = "right", color = P.accent, name = "All 30 days so far", thick = 1.75 },
        },
        zeroMarks = { { y = 0, color = P.line } },
    }
    return chartSpecs
end

local function SoldText(ledger) return FormatLargeNumber(ledger.soldCount) .. " sold for " .. K.Money(ledger.earned) end

local function FillChart(ledger, acct)
    if not chartMode then
        chartMode = ledger.daily and "pnl" or (acct.series and "gold" or "pnl")
    end
    -- Without TSM's gold log the series is HST's saved net worth, so the pill and labels say so.
    local isWorth = acct.worth == true
    if chartPills.worthLabel ~= isWorth then
        chartPills.worthLabel = isWorth
        chartPills:SetLabel("gold", isWorth and "Net worth" or "Gold")
    end
    chartPills:Choose(chartMode)
    local specs, spec = ChartSpecs(), equityChart.spec
    local note, color = "", P.muted

    if chartMode == "gold" then
        spec.series = isWorth and specs.worth or specs.gold
        spec.zero = false
        goldTipLabel = isWorth and "Net worth" or "Gold on all characters"
        spec.tip = GoldTip
        equityChart.none:SetText("Your gold is noted once a day and shows here.")
        equityChart:SetMarks(nil)
        equityChart:SetData(acct.series or NO_POINTS)
        if acct.series and #acct.series >= 2 then
            local delta = (acct.series[#acct.series].gold or 0) - (acct.series[1].gold or 0)
            note = (delta >= 0 and "+" or "-") .. K.Money(abs(delta)) .. " in 30 days"
            color = delta > 0 and K.GAIN or delta < 0 and K.LOSS or P.muted
        end
    else
        spec.series = specs.pnl
        spec.zero = true
        spec.tip = PnlTip
        equityChart.none:SetText("What you sell and buy shows here once you open your mail.")
        equityChart:SetMarks(specs.zeroMarks)
        equityChart:SetData(ledger.daily or NO_POINTS)
        -- Said under the profit figure while that shows.
        if ledger.soldCount > 0 and not shown.profit then note = SoldText(ledger) end
    end
    chartNote:SetText(note)
    W.Paint(chartNote, color)
end

local function FillGold(acct, live)
    local c, myGold = kpis.gold, GetMoney() or 0
    S.Anim.RollMoney(c.value, myGold)
    if acct.charCount > 1 and acct.totalGold > myGold then
        c:SetNote((acct.worth and "Net worth " or "") .. K.Money(acct.totalGold) .. " on " .. acct.charCount .. " characters",
            live and K.GAIN or P.muted)
    else
        c:SetNote("On this character")
    end
end

local function FillSale(activeCount, listedAsk, pendingGold, pendingCount, undercut, expiring)
    local c = kpis.sale
    S.Anim.RollMoney(c.value, listedAsk + pendingGold)
    local inMail = pendingCount .. K.Plural(pendingCount, " sale", " sales") .. " in mail"
    if undercut > 0 then
        c:SetNote(undercut .. (pendingCount > 0 and " undercut, " .. inMail or " of " .. activeCount .. " undercut"), P.warning)
    elseif pendingGold > 0 then
        c:SetNote(inMail .. ", " .. activeCount .. " on sale", K.GAIN)
    elseif activeCount > 0 then
        c:SetNote(activeCount .. K.Plural(activeCount, " auction", " auctions")
            .. (expiring > 0 and ", " .. expiring .. " ending soon" or ""))
    else
        c:SetNote("No auctions or sales in mail")
    end
end

local function FillProfit(ledger)
    local c = kpis.profit
    S.Anim.RollMoney(c.value, ledger.net, S.Anim.SIGNED)
    W.Paint(c.value, ledger.net > 0 and K.GAIN or ledger.net < 0 and K.LOSS or P.bright)
    c:SetNote(ledger.soldCount > 0 and SoldText(ledger)
        or ledger.buyCount > 0 and FormatLargeNumber(ledger.buyCount) .. " bought"
        or "Nothing sold or bought")
    c.spark:SetValues(ledger.spark, ledger.net < 0 and K.LOSS or K.GAIN)
end

-- model: nil while the first one is still being read.
local function FillPrices(model)
    local c = kpis.prices
    if not (model and model.totalItems > 0) then
        c.value:SetText("--")
        W.Paint(c.value, P.muted)
        c:SetNote(model and "Run a Market Scan to see prices" or "Reading prices")
        return
    end
    if model.pulseChange then
        c.value:SetText(K.Percent(model.pulseChange))
        W.Paint(c.value, HeatInk(model.pulseChange))
    else
        c.value:SetText(FormatLargeNumber(model.totalItems))
        W.Paint(c.value, P.bright)
    end
    local note = model.totalDeals .. K.Plural(model.totalDeals, " deal", " deals")
    if not model.pulseChange then
        note = K.Plural(model.totalItems, "item", "items") .. " with a price"
    elseif model.source == "tsm" and model.updatedAt > 0 then
        -- The window's foot says how old your own scan is.
        note = note .. ", TSM prices " .. K.Time(max(0, time() - model.updatedAt)) .. " old"
    else
        note = note .. " in " .. FormatLargeNumber(model.totalItems) .. K.Plural(model.totalItems, " item", " items")
    end
    c:SetNote(note, model.totalDeals > 0 and K.GAIN or P.muted)
end

local function FillBar(live, undercut, noPrices)
    local worth, priced, total = S.PostScan.AppraiseBags()
    launch.bagsPriced, launch.bagsTotal = priced, total
    launch.bags.label:SetText(total > 0 and "Bags worth " .. K.Money(worth) or "Nothing to sell in your bags")
    W.Paint(launch.bags.label, total > 0 and P.text or P.muted)
    launch.postPresets:Choose(S.db.profile.sellPreset or "fair")
    launch.scanRunning = S.Scan.IsRunning() or nil
    launch.scanBtn:SetText(launch.scanRunning and "Stop Scan" or "Market Scan")

    local primary = live and undercut > 0 and "cancel" or live and total > 0 and "post"
        or noPrices and not S.Compat.TSMFirst() and "scan"
    launch.cancelBtn:SetStyle(primary == "cancel" and "primary" or nil)
    launch.postBtn:SetStyle(primary == "post" and "primary" or nil)
    launch.scanBtn:SetStyle(primary == "scan" and "primary" or nil)
    launch.cancelBtn:SetDisabled(not live)
    launch.postBtn:SetDisabled(not live)
    launch.scanBtn:SetDisabled(not live)
    launch.sniperBtn:SetDisabled(not live)
end

-- The tiles, in the room their block leaves under its head.
local function DrawTiles()
    local block = BLOCKS.tiles
    LayoutHeatmap(marketModel.sectors, block.w, block.h - block.head)
end

local function StandsIn(model) return model ~= nil and model.byTSM and CompareDays() ~= TSM_DAYS end

local function FillTiles(model)
    local text = StandsIn(model) and STAND_IN or S.COMPARE_DAYS[CompareDays()]
    if comparePick.label:GetText() ~= text then comparePick:SetText(text) end
    SetHeatmapLoading(not model)
    if model then DrawTiles() end
end

-- Gives a column another title: K.Table writes them as the table is made. Returns whether it changed; the caller lays
-- the table out again.
local function Retitle(t, column, title)
    if column.title == title then return false end
    column.title = title
    t.headerOf[column].label:SetText(title)
    return true
end

-- The deals list's titles for what its rows show, and its last-7-days column while a row has one to show.
local weekOn, listDays, listByTSM = false, 1, false
local WEEK_ROOM = 540 -- the narrowest list with room for both comparisons
local function SyncColumns(rows, days, byTSM)
    if not days then return end
    listDays, listByTSM = days, byTSM
    local week = false
    if days ~= WEEK then
        for i = 1, #rows do if rows[i].week then week = true; break end end
    end
    local columns = screenerTable.byKey
    local changed = Retitle(screenerTable, columns.change, VS_TITLE[days])
    changed = Retitle(screenerTable, columns.vol, tsmRows and "Sold a day" or "On sale") or changed
    changed = Retitle(screenerTable, columns.rate, tsmRows and "Sells" or "Seen") or changed
    if week ~= weekOn then weekOn, changed = week, true end
    if changed then screenerTable:Layout() end
end

local function EmptyText(model)
    if screenerMode == "watch" then return "Right-click an item and pick Watch to see it here." end
    if model and model.totalItems == 0 then return "Run a Market Scan to see items here." end
    if model and not model.compared and screenerMode ~= "active" then
        return "This needs prices from two different days: scan again tomorrow."
    end
    return "Nothing right now."
end

-- The category the list is filtered to, cut short where the pills leave too little room.
local function FitFilterTag()
    local tag = screenerFilterTag
    tag:SetWidth(max(24, min(ceil(K.TextWidth(tag.label)) + 16, BLOCKS.deals.w - screenerPills:GetWidth() - 10)))
end

local function FillDeals(model)
    screenerPills:Choose(screenerMode)
    local filter = screenerMode ~= "watch" and selectedSector or nil
    if filter then
        screenerFilterTag.label:SetText(SECTOR_NAME[filter] or filter)
        FitFilterTag()
    end
    screenerFilterTag:SetShown(filter ~= nil)
    -- The watch list reads saved prices directly; the other lists wait for the model.
    local waits = not model and screenerMode ~= "watch"
    if screenerTable.loading ~= waits then screenerTable:SetLoading(waits) end
    if waits then return screenerTable:SetEntries(NO_POINTS, true) end
    if screenerMode == "watch" then tsmRows = S.Compat.TSMEnabled() else tsmRows = model.source == "tsm" end
    local rows, days, byTSM = ScreenerRows(model)
    SyncColumns(rows, days, byTSM)
    local empty = EmptyText(model)
    if screenerTable.empty ~= empty then screenerTable:SetEmpty(empty) end
    screenerTable:SetEntries(rows, true)
end

local function FillSales(ledger)
    tapePills:Choose(tapeMode)
    if Retitle(tapeTable, tapeTable.byKey.meta, tapeMode == "top" and "Sales" or "Ago") then tapeTable:Layout() end
    tapeTable:SetEntries(tapeMode == "buys" and ledger.buys or tapeMode == "top" and ledger.topItems or ledger.sales, true)

    local grades = R.Grades()
    local ended = grades and ((grades.sold or 0) + (grades.expired or 0)) or 0
    local rate = ended > 0 and floor(grades.sold * 100 / ended + 0.5) or -1
    if accLine.rate ~= rate then
        accLine.rate = rate
        accLine.label:SetText(rate >= 0 and rate .. "% of auctions sold" or "")
    end
end

function D.Refresh()
    if not (frame and frame:IsVisible()) or next(shown) == nil then return end
    local live = S.Window.IsLive()
    if not shown.deals then selectedSector = nil end

    local acct = (shown.gold or shown.chart) and AccountGold() or nil
    local ledger = (shown.profit or shown.chart or shown.sales) and LedgerAnalytics() or nil
    local model, noPrices
    if shown.prices or shown.tiles or shown.deals and screenerMode ~= "watch" then
        model = MarketModel()
        noPrices = model ~= nil and model.totalItems == 0
    else
        StopModel()
        noPrices = shown.bar and S.Prices.SavedCount() == 0
    end

    local undercut = 0
    if shown.sale or shown.bar then
        local active, ask, gold, sold, expiring
        active, ask, gold, sold, undercut, expiring = OwnedSummary()
        if shown.sale then FillSale(active, ask, gold, sold, undercut, expiring) end
    end
    if shown.gold then FillGold(acct, live) end
    if shown.profit then FillProfit(ledger) end
    if shown.prices then FillPrices(model) end
    if shown.bar then FillBar(live, undercut, noPrices) end
    if shown.tiles then FillTiles(model) end
    if shown.deals then FillDeals(model) end
    if shown.chart then FillChart(ledger, acct) end
    if shown.sales then FillSales(ledger) end
end

-- Another number of days to compare with: a read under way is for the old one.
local comparedDays
local function CompareChanged()
    comparedDays = CompareDays()
    StopModel()
    D.Refresh()
end

---------------------------------------------------------------------------
-- Building the blocks: BUILD[key](parent) returns the block's frame, placed and sized by the layout.
---------------------------------------------------------------------------
local BUILD = {}

-- tip: the tooltip's text, or a function returning it.
local function BuildFigure(parent, key, role, tip, onClick, hasSpark)
    local c = CreateFrame(onClick and "Button" or "Frame", nil, parent)
    kpis[key] = c
    c.title = K.Text(c, "micro", P.muted, "LEFT")
    c.title:SetText(BLOCKS[key].name)
    c.value = K.Text(c, role, P.bright, "LEFT")
    c.value:SetWordWrap(false)
    c.note = K.Text(c, "note", P.muted, "LEFT")
    c.note:SetWordWrap(false)
    if hasSpark then c.spark = K.Spark(c, 58, 22) end

    if onClick then
        local hover = W.Fill(c, P.hoverRow, "BACKGROUND")
        hover:SetAllPoints()
        hover:Hide()
        c:SetScript("OnClick", onClick)
        c:SetScript("OnEnter", function(self)
            hover:Show()
            W.Paint(self.title, P.text)
            W.ShowTooltip(self, BLOCKS[key].name, type(tip) == "function" and tip() or tip, "ANCHOR_BOTTOM")
        end)
        c:SetScript("OnLeave", function(self)
            hover:Hide()
            W.Paint(self.title, P.muted)
            W.HideTooltip(self)
        end)
    end

    -- How far its text stays from its sides: the row's first figure starts at the row's edge and the last ends at it.
    local valY = role == "hero" and -18 or -21
    function c:SetPads(left, right)
        if left == self.padL and right == self.padR then return end
        self.padL, self.padR = left, right
        self.title:SetPoint("TOPLEFT", left, -4)
        self.value:SetPoint("TOPLEFT", left, valY)
        self.note:SetPoint("BOTTOMLEFT", left, 4)
        self.note:SetPoint("BOTTOMRIGHT", -right, 4)
        if self.spark then
            self.spark:SetPoint("TOPRIGHT", -right, -18)
            self.value:SetPoint("TOPRIGHT", self.spark, "TOPLEFT", -6, -3)
        else
            self.value:SetPoint("TOPRIGHT", -right, valY)
        end
    end

    function c:SetNote(text, color)
        self.note:SetText(text or "")
        W.Paint(self.note, color or P.muted)
    end
    return c
end

function BUILD.gold(parent) return BuildFigure(parent, "gold", "hero") end

function BUILD.sale(parent)
    return BuildFigure(parent, "sale", "kpi", "What your auctions ask, and the gold from sales waiting in your mail. "
        .. "Click to see your auctions.", function() S.Window.Select("auctions") end)
end

function BUILD.profit(parent)
    return BuildFigure(parent, "profit", "kpi", "What you sold, minus what you bought and the deposits you lost. "
        .. "Click to see every sale.", function() S.Window.Select("history") end, true)
end

function BUILD.prices(parent)
    return BuildFigure(parent, "prices", "kpi", function()
        local model = marketModel
        return (model and model.pulseChange and "How prices across the market have moved "
            .. VsText(model.days, model.byTSM) .. ". " or "") .. "Click to list every deal."
    end, function()
        selectedSector = nil
        screenerMode = "deals"
        D.Refresh()
    end)
end

-- One line of text with a tooltip: tip() returns its text, nil for none.
local function HoverText(parent, role, justify, tip)
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(20)
    f:EnableMouse(true)
    f.label = K.Text(f, role, P.muted, justify)
    f.label:SetAllPoints()
    f.label:SetWordWrap(false)
    f:SetScript("OnEnter", function(self) W.ShowTooltip(self, nil, tip()) end)
    f:SetScript("OnLeave", W.HideTooltip)
    return f
end

function BUILD.bar(parent)
    local bar = CreateFrame("Frame", nil, parent)

    local post = K.Button(bar, "Post Scan")
    post:Fit(92)
    post:SetPoint("LEFT", 0, 0)
    post.tipText = "Prices what's in your bags and posts it one by one."
    post:SetScript("OnClick", function()
        S.Window.Select("selling")
        S.Selling.OpenPostScan(true)
    end)

    local presetItems = {}
    for i, k in ipairs(R.PRESET_ORDER) do presetItems[i] = { k, R.PRESETS[k].name } end
    local presets = K.Pills(bar, presetItems, function(k)
        if k == S.db.profile.sellPreset then return end
        S.db.profile.sellPreset = k
        S.PostScan.RulesChanged()
    end, K.CONTROL_H, false)
    presets:SetPoint("LEFT", post, "RIGHT", 8, 0)

    local sniper = K.Button(bar, "Sniper")
    sniper:Fit(88)
    sniper:SetPoint("RIGHT", 0, 0)
    sniper.tipText = "Watches for items listed under your price."
    sniper:SetScript("OnClick", function()
        S.Window.Select("shopping")
        S.Shopping.OpenSniper()
    end)

    local scan = K.Button(bar, "Market Scan")
    scan:Fit(96)
    scan:SetPoint("RIGHT", sniper, "LEFT", -6, 0)
    scan.tipText = "Saves the price of everything at the auction house."
    scan:SetScript("OnClick", function()
        if S.Scan.IsRunning() then S.Scan.Stop() else S.Scan.Start() end
    end)

    local cancel = K.Button(bar, "Cancel Scan")
    cancel:Fit(96)
    cancel:SetPoint("RIGHT", scan, "LEFT", -6, 0)
    cancel.tipText = "Finds which of your auctions are undercut, to cancel them."
    cancel:SetScript("OnClick", function()
        S.Window.Select("auctions")
        S.Auctions.StartScan()
    end)

    local bags = HoverText(bar, "note", "LEFT", function()
        if (launch.bagsTotal or 0) == 0 then return nil end
        return launch.bagsPriced .. " of the " .. launch.bagsTotal .. " items you can sell have a saved price."
    end)
    bags:SetPoint("LEFT", presets, "RIGHT", 10, 0)
    bags:SetPoint("RIGHT", cancel, "LEFT", -10, 0)

    launch.postBtn, launch.postPresets, launch.bags = post, presets, bags
    launch.cancelBtn, launch.scanBtn, launch.sniperBtn = cancel, scan, sniper
    return bar
end

function BUILD.tiles(parent)
    local f = CreateFrame("Frame", nil, parent)
    local head = K.SectionHead(f, BLOCKS.tiles.name)
    head:SetPoint("TOPLEFT")
    head:SetPoint("TOPRIGHT")

    comparePick = K.Select(head, function() return S.COMPARE_DAYS, S.COMPARE_DAYS_ORDER end, CompareDays, function(days)
        if days == CompareDays() then return end
        S.db.profile.compareDays = days
        ns.HST:RefreshSettings()
        CompareChanged()
    end)
    comparePick:SetSize(162, 22)
    comparePick:SetPoint("RIGHT")
    comparePick:HookScript("OnEnter", function(self)
        W.ShowTooltip(self, "Compared with", StandsIn(marketModel)
            and "Your own scans are over 3 days old or don't go back far enough, so TSM's last 14 days are used until you scan again."
            or "What prices, deals and changes on the Desk are measured against.")
    end)
    comparePick:HookScript("OnLeave", W.HideTooltip)
    compareLabel = K.Text(head, "note", P.muted, "RIGHT")
    compareLabel:SetPoint("RIGHT", comparePick, "LEFT", -8, 0)
    compareLabel:SetText("Compared with")

    heatmapFrame = CreateFrame("Frame", nil, f)
    heatmapFrame:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -6)
    heatmapFrame:SetPoint("BOTTOMRIGHT")
    heatmapEmpty = K.Text(heatmapFrame, "note", P.muted, "CENTER")
    heatmapEmpty:SetPoint("CENTER")
    heatmapEmpty:SetText("Run a Market Scan, or use the TSM Desktop App, to see prices here.")
    heatmapEmpty:Hide()
    return f
end

local function ByKey(columns)
    local byKey = {}
    for i = 1, #columns do byKey[columns[i].key] = columns[i] end
    return byKey
end

-- A tooltip for a table's header: tip() returns its text.
local function HeaderTip(t, key, tip)
    local column = t.byKey[key]
    local head = t.headerOf[column]
    head:HookScript("OnEnter", function(self) W.ShowTooltip(self, column.title, tip(), "ANCHOR_TOP") end)
    head:HookScript("OnLeave", W.HideTooltip)
end

local function ChangeText(change) return change and K.Percent(change) or "" end
local function ChangeColor(change)
    if not change then return P.muted end
    return change <= -0.05 and K.GAIN or change >= 0.05 and K.LOSS or P.muted
end

local function DealTip(e, row)
    if not e.key then return end
    S.Market.Tip(row, e.key, e.known and e.name or nil)
    if not (e.change or e.week) then return end
    local c = P.muted
    if e.change then
        local ink = ChangeColor(e.change)
        GameTooltip:AddDoubleLine(VsText(listDays, listByTSM), K.Percent(e.change), c[1], c[2], c[3], ink[1], ink[2], ink[3])
    end
    if e.week and listDays ~= WEEK then
        local ink = ChangeColor(e.week)
        GameTooltip:AddDoubleLine(VS[WEEK], K.Percent(e.week), c[1], c[2], c[3], ink[1], ink[2], ink[3])
    end
    GameTooltip:Show()
end

function BUILD.deals(parent)
    local f = CreateFrame("Frame", nil, parent)
    local head = CreateFrame("Frame", nil, f)
    head:SetPoint("TOPLEFT")
    head:SetPoint("TOPRIGHT")
    head:SetHeight(K.CONTROL_H)

    screenerPills = K.Pills(head, {
        { "deals", "Deals" },
        { "spikes", "Spikes" },
        { "active", "Busiest" },
        { "watch", "Watch" },
    }, function(k)
        screenerMode = k
        D.Refresh()
    end, K.CONTROL_H, false)
    screenerPills:SetPoint("LEFT")

    local tag = CreateFrame("Button", nil, head)
    screenerFilterTag = tag
    tag:SetHeight(K.CONTROL_H)
    tag:SetPoint("RIGHT")
    local cross = W.CloseIcon(tag, 8, P.accent)
    cross:SetPoint("RIGHT", -1, 0)
    tag.label = K.Text(tag, "micro", P.accent, "RIGHT")
    tag.label:SetPoint("LEFT")
    tag.label:SetPoint("RIGHT", cross, "LEFT", -5, 0)
    tag.label:SetWordWrap(false)
    tag:SetScript("OnClick", function()
        W.Play("IG_MAINMENU_OPTION_CHECKBOX_OFF")
        selectedSector = nil
        D.Refresh()
    end)
    tag:SetScript("OnEnter", function(self)
        W.Paint(self.label, P.bright)
        W.Paint(cross, P.bright)
        W.ShowTooltip(self, nil, "Click to list every category.")
    end)
    tag:SetScript("OnLeave", function(self)
        W.Paint(self.label, P.accent)
        W.Paint(cross, P.accent)
        W.HideTooltip(self)
    end)
    tag:Hide()

    local columns = {
        { key = "name", title = "Item", fill = 2,
          icon = function(e) return e.icon end,
          text = function(e) return K.QualityCode(e.quality) .. e.name .. "|r" end,
          sort = function(e) return e.name end },
        { key = "price", title = "Price", width = 88, justify = "RIGHT",
          money = function(e) return e.price end },
        { key = "change", title = VS_TITLE[1], width = 56, justify = "RIGHT",
          text = function(e) return ChangeText(e.change) end,
          sort = function(e) return e.change or 0 end,
          color = function(e) return ChangeColor(e.change) end },
        { key = "week", title = VS_TITLE[WEEK], width = 56, justify = "RIGHT",
          hide = function() return not weekOn or (screenerTable.area:GetWidth() or 0) < WEEK_ROOM end,
          text = function(e) return ChangeText(e.week) end,
          sort = function(e) return e.week or 0 end,
          color = function(e) return ChangeColor(e.week) end },
        { key = "vol", title = "On sale", width = 52, justify = "RIGHT",
          text = FormatVol,
          sort = function(e) return tsmRows and e.spd or not tsmRows and e.avail or 0 end,
          color = function() return P.muted end },
        { key = "rate", title = "Seen", width = 52, justify = "RIGHT",
          text = FormatRate,
          sort = function(e) return tsmRows and (e.rate or -1) or -(e.age or 999) end,
          color = function(e)
              if tsmRows then
                  if not e.rate then return P.muted end
                  return e.rate >= 0.25 and K.GAIN or e.rate < 0.08 and P.warning or P.text
              end
              return (e.age and e.age > 3) and P.warning or P.muted
          end },
    }
    screenerTable = K.Table(f, {
        id = "deskScreener",
        empty = "",
        columns = columns,
        onEnter = DealTip,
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
    screenerTable.byKey = ByKey(columns)
    HeaderTip(screenerTable, "change", function()
        return "How far the price is from " .. (listByTSM and "TSM's market value, from the last 14 days."
            or listDays == 1 and "its lowest price 1 day before."
            or "its average lowest price over the last " .. listDays .. " days.")
    end)
    HeaderTip(screenerTable, "week", function()
        return "How far the price is from its average lowest price over the last 7 days."
    end)
    HeaderTip(screenerTable, "vol", function()
        return tsmRows and "How many sell a day in your region, from TSM." or "How many were on sale when last seen."
    end)
    HeaderTip(screenerTable, "rate", function()
        return tsmRows and "How many of its auctions sell in your region, from TSM." or "How long ago it was last seen."
    end)
    screenerTable:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -6)
    screenerTable:SetPoint("BOTTOMRIGHT")
    return f
end

function BUILD.chart(parent)
    local f = CreateFrame("Frame", nil, parent)
    local head = CreateFrame("Frame", nil, f)
    head:SetPoint("TOPLEFT")
    head:SetPoint("TOPRIGHT")
    head:SetHeight(K.CONTROL_H)

    chartPills = K.Pills(head, {
        { "pnl", "Profit" },
        { "gold", "Gold" },
    }, function(k)
        chartMode = k
        D.Refresh()
    end, K.CONTROL_H, false)
    chartPills:SetPoint("LEFT")

    chartNote = K.Text(head, "note", P.muted, "RIGHT")
    chartNote:SetPoint("RIGHT")
    chartNote:SetPoint("LEFT", chartPills, "RIGHT", 8, 0)
    chartNote:SetWordWrap(false)

    local card = CreateFrame("Frame", nil, f)
    card:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -6)
    card:SetPoint("BOTTOMRIGHT")
    K.Box(card, P.raised, P.hairline, { radius = 6 })
    equityChart = K.Chart(card, {
        series = ChartSpecs().pnl,
        zero = true,
        grid = 3,
        label = function(pt) return pt.label or "" end,
    })
    equityChart:SetPoint("TOPLEFT", 6, -6)
    equityChart:SetPoint("BOTTOMRIGHT", -6, 6)
    return f
end

function BUILD.sales(parent)
    local f = CreateFrame("Frame", nil, parent)
    local head = CreateFrame("Frame", nil, f)
    head:SetPoint("TOPLEFT")
    head:SetPoint("TOPRIGHT")
    head:SetHeight(K.CONTROL_H)

    tapePills = K.Pills(head, {
        { "sales", "Sales" },
        { "buys", "Buys" },
        { "top", "Top items" },
    }, function(k)
        tapeMode = k
        D.Refresh()
    end, K.CONTROL_H, false)
    tapePills:SetPoint("LEFT")

    accLine = HoverText(head, "micro", "RIGHT", function()
        if not accLine.rate or accLine.rate < 0 then return nil end
        local acc = S.Prices.Accuracy()
        return "Of the auctions you posted from here that have ended."
            .. (acc and string.format(" Items' usual prices were off by %.1f%% on average.", (acc.mae or 0) * 100) or "")
    end)
    accLine:SetPoint("RIGHT")
    accLine:SetPoint("LEFT", tapePills, "RIGHT", 8, 0)

    local columns = {
        { key = "name", title = "Item", fill = 2,
          icon = function(e) return e.icon end,
          text = function(e) return e.name end },
        { key = "qty", title = "Qty", width = 38, justify = "RIGHT", field = "qty" },
        { key = "gold", title = "Gold", width = 92, justify = "RIGHT",
          money = function(e) return e.gold end,
          color = function() return tapeMode == "buys" and K.LOSS or K.GAIN end },
        { key = "meta", title = "Ago", width = 56, justify = "RIGHT",
          text = function(e)
              if tapeMode == "top" then return tostring(e.sales or 1) end
              return K.Time(e.ago or 0)
          end,
          sort = function(e) return tapeMode == "top" and (e.sales or 0) or (e.ago or 0) end,
          color = function() return P.muted end },
    }
    tapeTable = K.Table(f, {
        id = "deskTape",
        empty = "What you sell and buy shows here once you open your mail.",
        columns = columns,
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
    tapeTable.byKey = ByKey(columns)
    tapeTable:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -6)
    tapeTable:SetPoint("BOTTOMRIGHT")
    return f
end

---------------------------------------------------------------------------
-- The layout: which blocks show, where, and how big. The profile's `desk` table holds what the player changed, and is
-- empty while the layout is the standard one:
--   figures = { key, ... }        the figures, left to right
--   left, right = { key, ... }    each column's blocks, top to bottom
--   bar = "top", "middle" or "bottom"   the scan bar: over the figures, under them, or under the columns
--   hidden = { [key] = true }     hidden blocks, which keep their place in the lists
--   split                         the left column's share of the width
--   heights = { [key] = share }   the blocks' shares of their column's height, once one was resized
-- plan is that in full: every block is in it once, whatever the profile holds.
---------------------------------------------------------------------------
local STANDARD = {
    figures = { "gold", "sale", "profit", "prices" }, left = { "tiles", "deals" }, right = { "chart", "sales" },
    bar = "middle", split = 0.56,
}
local BAR_PLACES = { top = true, middle = true, bottom = true }
local FIGURE_SHARE = { gold = 28, sale = 22, profit = 25, prices = 25 }
-- The room at the sides, over the first row and under the last, around a rule, between blocks and between columns.
local PAD, TOP, RULE_GAP, GAP, GUTTER = 18, 10, 8, 10, 28
local FIGURE_H, COLUMN_LEAST = 64, 320

local plan = { figures = {}, left = {}, right = {}, hidden = {}, heights = {} }
local planOf -- the profile's table the plan was read from
-- What's on screen: the showing blocks' keys, in order, and the columns' place (x, y, w, h, and leftW beside two).
local view = { figures = {}, left = {}, right = {} }
D.plan, D.view, D.GAP, D.GUTTER, D.COLUMN_LEAST, D.FIGURE_H = plan, view, GAP, GUTTER, COLUMN_LEAST, FIGURE_H

local taken = {}
-- Adds the blocks of this kind a list names to the plan's, but those the plan already has.
local function Take(into, list, kind)
    if type(list) ~= "table" then return end
    for i = 1, #list do
        local key = list[i]
        local block = BLOCKS[key]
        if block and block.kind == kind and not taken[key] then
            taken[key] = true
            into[#into + 1] = key
        end
    end
end

local function ReadPlan()
    local saved = S.db.profile.desk
    planOf = saved
    wipe(taken); wipe(plan.figures); wipe(plan.left); wipe(plan.right); wipe(plan.hidden); wipe(plan.heights)
    Take(plan.figures, saved.figures, "figure")
    Take(plan.figures, STANDARD.figures, "figure")
    Take(plan.left, saved.left, "big")
    Take(plan.right, saved.right, "big")
    Take(plan.left, STANDARD.left, "big")
    Take(plan.right, STANDARD.right, "big")
    plan.bar = BAR_PLACES[saved.bar] and saved.bar or STANDARD.bar
    local split, hidden, heights = saved.split, saved.hidden, saved.heights
    plan.split = type(split) == "number" and split > 0 and split < 1 and split or STANDARD.split
    for key in pairs(BLOCKS) do
        plan.hidden[key] = type(hidden) == "table" and hidden[key] and true or nil
        local share = type(heights) == "table" and heights[key]
        plan.heights[key] = type(share) == "number" and share > 0 and min(share, 1) or nil
    end
end

function D.SavePlan()
    local saved = planOf
    for key, value in pairs(plan) do saved[key] = type(value) == "table" and CopyTable(value) or value end
end

function D.IsStandard() return next(planOf) == nil end

function D.ResetPlan()
    wipe(planOf)
    ReadPlan()
    D.Relayout()
end

function D.StandardSplit() plan.split = STANDARD.split end

local function Visible(into, list)
    wipe(into)
    for i = 1, #list do
        if not plan.hidden[list[i]] then into[#into + 1] = list[i] end
    end
    return #into
end

-- Puts a block at x, y (down from the Desk's top left), w by h, built and shown first. Returns whether its size changed.
local function Place(key, x, y, w, h)
    local block = BLOCKS[key]
    local f = block.frame
    if not f then
        f = BUILD[key](frame)
        block.frame = f
        shown[key] = true
    end
    if block.x ~= x or block.y ~= y then
        block.x, block.y = x, y
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", x, -y)
    end
    local sized = block.w ~= w or block.h ~= h
    if sized then
        block.w, block.h = w, h
        f:SetSize(w, h)
    end
    if not shown[key] then
        shown[key] = true
        f:Show()
    end
    return sized
end

-- The rules: across between rows, and upright between figures and between the columns.
local rowRules, figureRules, columnRule = {}, {}, nil
local function RowRule(i, y, w)
    local rule = rowRules[i]
    if not rule then rule = K.Hairline(frame); rowRules[i] = rule end
    rule:SetPoint("TOPLEFT", PAD, -y)
    rule:SetWidth(w)
    rule:Show()
end
local function HideRest(rules, used) for i = used + 1, #rules do rules[i]:Hide() end end

local function LayoutFigures(y, w)
    local list = view.figures
    local n, total = #list, 0
    for i = 1, n do total = total + FIGURE_SHARE[list[i]] end
    local x = 0
    for i = 1, n do
        local key = list[i]
        local width = i == n and w - x or floor(w * FIGURE_SHARE[key] / total)
        Place(key, PAD + x, y, width, FIGURE_H)
        kpis[key]:SetPads(i == 1 and 0 or 12, i == n and 0 or 12)
        x = x + width
        if i < n then
            local rule = figureRules[i]
            if not rule then
                rule = K.Hairline(frame, true)
                rule:SetHeight(42)
                figureRules[i] = rule
            end
            rule:SetPoint("TOPLEFT", PAD + x, -y - 11)
            rule:Show()
        end
    end
end

-- How tall each block of a column is, into heights: resized ones by their share, the others as the standard layout has
-- them, all fitted to the column and none under its least while they fit.
local heights = {}
local function FitHeights(list, columnH)
    local n = #list
    local room = max(n, columnH - GAP * (n - 1))
    local panel = max(124, min(200, floor(columnH * 0.40)))
    local resized, least, tight = false, 0, 0
    for i = 1, n do
        local block = BLOCKS[list[i]]
        resized = resized or plan.heights[list[i]] ~= nil
        least, tight = least + block.least, tight + block.tight
    end
    local total, open = 0, 0
    for i = 1, n do
        local key = list[i]
        local block, share = BLOCKS[key], plan.heights[key]
        local h = share and share * room or block.head and block.head + panel or resized and room / n or 0
        if h == 0 then open = open + 1 end
        heights[i], total = h, total + h
    end
    if open > 0 then
        local each = max(0, room - total) / open
        for i = 1, n do if heights[i] == 0 then heights[i] = each end end
        total = total + each * open
    end
    -- Too many for the column at their least: down to the tight one, and under that only all alike.
    local field = least <= room and "least" or "tight"
    local squeeze = min(1, room / (field == "least" and least or tight))
    local scale, leastSum = room / total, 0
    total = 0
    for i = 1, n do
        local lowest = BLOCKS[list[i]][field] * squeeze
        heights[i] = max(heights[i] * scale, lowest)
        total, leastSum = total + heights[i], leastSum + lowest
    end
    local over = total > leastSum and max(0, total - room) / (total - leastSum) or 0
    local used = 0
    for i = 1, n do
        local h = heights[i] - over * (heights[i] - BLOCKS[list[i]][field] * squeeze)
        h = i == n and room - used or floor(h + 0.5)
        heights[i], used = h, used + h
    end
end

local function LayoutColumn(list, x, y, w, columnH)
    FitHeights(list, columnH)
    for i = 1, #list do
        local key = list[i]
        local sized = Place(key, x, y, w, heights[i])
        y = y + heights[i] + GAP
        if sized and key == "tiles" then
            compareLabel:SetShown(w >= 400)
            if marketModel then DrawTiles() end
        elseif sized and key == "deals" and screenerFilterTag:IsShown() then
            FitFilterTag()
        end
    end
end

local function LayoutColumns(y, w, h)
    local two = #view.left > 0 and #view.right > 0
    local leftW = two and max(COLUMN_LEAST, min(w - GUTTER - COLUMN_LEAST, floor((w - GUTTER) * plan.split))) or nil
    view.x, view.y, view.w, view.h, view.leftW = PAD, y, w, h, leftW
    if two then
        LayoutColumn(view.left, PAD, y, leftW, h)
        LayoutColumn(view.right, PAD + leftW + GUTTER, y, w - GUTTER - leftW, h)
        columnRule = columnRule or K.Hairline(frame, true)
        columnRule:SetPoint("TOPLEFT", PAD + leftW + GUTTER / 2, -y)
        columnRule:SetHeight(h)
        columnRule:Show()
    else
        LayoutColumn(#view.left > 0 and view.left or view.right, PAD, y, w, h)
    end
end

-- With everything hidden, the Desk says so.
local emptyCard
function D.SyncEmpty()
    if next(shown) ~= nil then
        if emptyCard then emptyCard:Hide() end
        return
    end
    if not emptyCard then
        emptyCard = K.Empty(frame)
        emptyCard:SetPoint("CENTER")
    end
    if S.DeskEdit.On() then
        emptyCard:Set("Your Desk is empty", "Click a block below to put it back.")
    else
        emptyCard:Set("Your Desk is empty", "Everything on it is hidden.", "Edit Desk", function() S.DeskEdit.Start() end)
    end
    emptyCard:Show()
end

local rows = {}
function D.Layout()
    local w, h = (frame:GetWidth() or 0) - PAD * 2, frame:GetHeight() or 0
    if w <= 1 or h <= 1 then return end
    for key in pairs(plan.hidden) do
        if shown[key] then
            shown[key] = nil
            BLOCKS[key].frame:Hide()
        end
    end
    local figures = Visible(view.figures, plan.figures)
    local columns = Visible(view.left, plan.left) + Visible(view.right, plan.right) > 0
    local bar = not plan.hidden.bar and plan.bar or nil

    -- The rows over the columns, then the columns down to the window's foot or the scan bar's place there.
    wipe(rows)
    if bar == "top" then rows[1] = "bar" end
    if figures > 0 then rows[#rows + 1] = "figures" end
    if bar == "middle" or bar == "bottom" and not columns then rows[#rows + 1] = "bar" end
    local y, rules = TOP, 0
    view.figuresY = nil
    for i = 1, #rows do
        if i > 1 then
            rules = rules + 1
            RowRule(rules, y + RULE_GAP, w)
            y = y + RULE_GAP * 2 + 1
        end
        if rows[i] == "bar" then
            Place("bar", PAD, y, w, K.CONTROL_H)
            y = y + K.CONTROL_H
        else
            view.figuresY = y
            LayoutFigures(y, w)
            y = y + FIGURE_H
        end
    end
    view.h = nil
    if columns then
        if rules < #rows then
            rules = rules + 1
            RowRule(rules, y + RULE_GAP, w)
            y = y + RULE_GAP + 1 + GAP
        end
        local bottom = floor(h) - GAP
        if bar == "bottom" then
            bottom = bottom - K.CONTROL_H
            Place("bar", PAD, bottom, w, K.CONTROL_H)
            rules = rules + 1
            RowRule(rules, bottom - RULE_GAP - 1, w)
            bottom = bottom - RULE_GAP - 1 - GAP
        end
        LayoutColumns(y, w, max(1, bottom - y))
    end
    HideRest(rowRules, rules)
    HideRest(figureRules, max(0, figures - 1))
    if columnRule and not (view.h and view.leftW) then columnRule:Hide() end
    D.SyncEmpty()
    S.DeskEdit.Sync()
end

function D.Relayout()
    D.Layout()
    D.Refresh()
end

-- The way into edit mode: a button in the window's foot, left of Scan, where edit mode's own bar then opens. It
-- belongs to the Desk's frame, so it shows on this tab only; the scan's note makes room for it meanwhile.
local function BuildEditButton()
    local Win = S.Window
    local b = K.Button(frame, "Edit Desk")
    b:SetHeight(22)
    b:SetFrameLevel(Win.foot:GetFrameLevel() + 2)
    b:Fit(58, 20)
    b:SetPoint("RIGHT", Win.scanButton, "LEFT", -6, 0)
    b.tipTitle = "Edit Desk"
    b.tipText = "Hide, move and resize what's on it."
    b:SetScript("OnClick", function(self)
        W.HideTooltip(self)
        S.DeskEdit.Start()
    end)
    local function MakeRoom(self) Win.scanLine:SetPoint("RIGHT", self, "LEFT", -12, 0) end
    b:SetScript("OnShow", MakeRoom)
    b:SetScript("OnHide", function() Win.scanLine:SetPoint("RIGHT", Win.scanButton, "LEFT", -12, 0) end)
    MakeRoom(b)
end

function D.Build(parent)
    P = K.Palette()
    frame = parent
    D.frame = parent
    comparedDays = CompareDays()
    BuildEditButton()
    ReadPlan()
    parent:SetScript("OnSizeChanged", function()
        local blank = next(shown) == nil
        D.Layout()
        if blank then D.Refresh() end -- it had no size until now
    end)
    D.Layout()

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
    -- A setting or the profile changed.
    local useTSM, tsmFirst = S.Compat.TSMEnabled(), S.Compat.TSMFirst()
    S.Window.OnApply(function()
        local moved = planOf ~= S.db.profile.desk
        if moved then
            ReadPlan()
            D.Layout()
        end
        local nowTSM, nowFirst = S.Compat.TSMEnabled(), S.Compat.TSMFirst()
        local source = nowTSM ~= useTSM or nowFirst ~= tsmFirst
        if source then
            useTSM, tsmFirst = nowTSM, nowFirst
            S.PostScan.ForgetAppraisal()
            StopModel()
        end
        if comparedDays ~= CompareDays() then CompareChanged() elseif moved or source then D.Refresh() end
    end)
    W.OnTheme(function()
        if frame:IsVisible() and shown.tiles and marketModel then DrawTiles() end
    end)
end

function D.OnShow()
    S.PostScan.ForgetAppraisal()
    if S.History and S.History.ImportTSM then S.History.ImportTSM() end
    D.Refresh()
end

function D.OnHide()
    S.DeskEdit.Stop()
    StopNameWaiter()
    StopModel()
end

-- Turning Super Auction House off drops the market index's and the snapshot's waiters: drop the read waiting on them.
S.WhenOff(StopModel)

function D.Find() S.Palette.Open() end
