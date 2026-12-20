-- The Desk: the window's first page, read from saved data only, so it asks the auction house nothing. It shows:
--   1. Four totals in columns: your gold, what you have on sale, gold in the mail, and the last 30 days' takings
--      with a line of how they went.
--   2. Next actions: three rows (Cancel Scan, Post Scan with its preset pills, Market Scan and Deal Radar), the most
--      useful of them drawn as the primary button.
--   3. Your watched and favourite items beside your recent sales, with how close the usual prices came.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local D = {}
S.Desk = D

local W = ns.Widgets
local K = S.Kit
local R = S.Rules
local P

local floor, max, abs = math.floor, math.max, math.abs
local DAY = 86400
local EXPIRING = 2 * 3600

local frame
local kpis = {}
local launch = {}
local moverTable, salesTable, accLine

---------------------------------------------------------------------------
-- What the Desk shows, read from saved data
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
        if sold then
            if ends > now then
                pendingCount = pendingCount + 1
                pendingGold = pendingGold + floor(price * qty * S.AH_NET + 0.5)
            end
        elseif ends == 0 or ends > now then
            activeCount = activeCount + 1
            listedAsk = listedAsk + price * qty
            if row.undercut then undercut = undercut + 1 end
            if ends > now and (ends - now) < EXPIRING then expiring = expiring + 1 end
        end
    end
    return activeCount, listedAsk, pendingGold, pendingCount, undercut, expiring
end

local SALE_LOOKBACK = 200
local function Ledger30d()
    local realm = S.Prices.RealmName()
    local book = realm and S.db.global.ledger[realm]
    if not book or #book == 0 then return 0, 0, 0, nil, {} end
    local now = GetServerTime()
    local cutoff = now - 30 * DAY
    local earned, spent, fees, soldCount = 0, 0, 0, 0
    local buckets = {}
    for i = 1, 14 do buckets[i] = 0 end
    local recent = {}
    -- The book has no end, and a character that mostly buys may have few sales in it: past the 30 days, the walk for
    -- older sales stops once a stretch of records has gone by without one.
    local misses = 0
    for i = #book, 1, -1 do
        local rec = book[i]
        local t = rec.t or 0
        if t < cutoff then
            if #recent >= 18 or misses >= SALE_LOOKBACK then break end
            misses = rec.k == "sold" and 0 or misses + 1
        end
        if rec.k == "sold" and #recent < 18 then
            -- A row saved before the name was known: the item's own name, rather than a word that searches for
            -- nothing when the row is clicked.
            local known = (rec.n ~= nil and rec.n ~= "" and rec.n) or (rec.i and S.Prices.NameOf(rec.i)) or nil
            recent[#recent + 1] = {
                name = known or "Unknown item",
                known = known ~= nil,
                itemID = rec.i,
                qty = rec.q or 1,
                gold = rec.g or 0,
                who = rec.w or "",
                ago = max(0, now - t),
            }
        end
        if t >= cutoff then
            local g, back = rec.g or 0, rec.d or 0
            local delta = 0
            if rec.k == "sold" then
                earned, soldCount = earned + g, soldCount + (rec.q or 1)
                fees = fees - back
                delta = g + back
            elseif rec.k == "bought" then
                spent = spent + g
                delta = -g
            elseif rec.k == "posted" or rec.k == "cancelled" then
                fees = fees + g
                delta = -g
            end
            local daysAgo = floor((now - t) / DAY)
            if daysAgo >= 0 and daysAgo < 14 then
                local idx = 14 - daysAgo
                buckets[idx] = buckets[idx] + delta
            end
        end
    end
    -- Build cumulative 14d sparkline
    local spark, acc, any = {}, 0, false
    for i = 1, 14 do
        acc = acc + buckets[i]
        spark[i] = acc
        if buckets[i] ~= 0 then any = true end
    end
    local net = earned - spent - fees
    return net, earned, soldCount, any and spark or nil, recent
end

local function WatchAndMovers()
    local out = {}
    local seen = {}
    local watch = S.Watch.All()
    if watch then
        for key, entry in pairs(watch) do
            seen[key] = true
            -- Nothing is known of an item the game hasn't loaded yet: it reads as "Unknown item" and isn't
            -- searched for by that word.
            local known = (entry.n and entry.n ~= "" and entry.n) or S.Prices.NameOf(key) or nil
            local name = known or "Unknown item"
            local m = S.Prices.Metrics(key)
            local price = S.Prices.Get(key)
            local ref = m and m.valid and m.fmv or (m and m.usual)
            local diff = (price and ref and ref > 0) and ((price - ref) / ref) or nil
            local hit = (entry.below and price and price <= entry.below) or (entry.above and price and price >= entry.above)
            out[#out + 1] = {
                key = key, name = name, known = known ~= nil, icon = S.Prices.IconOf(key),
                price = price, fmv = ref, change = diff,
                age = m and m.age, watched = true, hit = hit,
                series = S.Prices.Series(key),
                tag = hit and "ALERT" or "WATCH",
            }
        end
    end
    -- Supplement with recent favourites if watchlist is small. Favourites are kept under the item's key string
    -- (Selling saves them), not in a list, and each holds what the Selling tab knew of the item.
    for _, saved in pairs(S.db.global.favourites or {}) do
        if #out >= 16 then break end
        local key = type(saved) == "table" and (S.Prices.KeyForLink(saved.link) or saved.itemID) or nil
        if key and not seen[key] then
            seen[key] = true
            local name = S.Prices.NameOf(key) or (type(saved) == "table" and saved.name)
            if name then
                local m = S.Prices.Metrics(key)
                local price = S.Prices.Get(key)
                local ref = m and m.valid and m.fmv or (m and m.usual)
                local diff = (price and ref and ref > 0) and ((price - ref) / ref) or nil
                out[#out + 1] = {
                    key = key, name = name, known = true, icon = S.Prices.IconOf(key),
                    price = price, fmv = ref, change = diff,
                    age = m and m.age, series = S.Prices.Series(key),
                    tag = "FAV",
                }
            end
        end
    end
    table.sort(out, function(a, b)
        -- `hit` is true, false or missing: compared as written, false and nil would be neither equal nor ordered,
        -- which leaves the rest of the sort undefined.
        if (a.hit == true) ~= (b.hit == true) then return a.hit == true end
        local xa, xb = abs(a.change or 0), abs(b.change or 0)
        if xa ~= xb then return xa > xb end
        return a.name < b.name
    end)
    return out
end

---------------------------------------------------------------------------
-- Refresh
---------------------------------------------------------------------------
-- A running scan's progress, which is all of the Desk that changes while one runs (see Scan.lua's Refresh).
function D.RefreshScanLine()
    if not (frame and frame:IsVisible() and launch.scanTitle) then return end
    -- Once per page of a scan, and five times a second while a snapshot is read: only what changed is written.
    local text = S.Scan.ProgressText()
    if launch.scanText ~= text then
        launch.scanText = text
        launch.scanTitle:SetText(text)
    end
    if not launch.scanRunning then
        launch.scanRunning = true
        W.Paint(launch.scanTitle, P.accent)
        launch.scanBtn:SetText("Stop Scan")
    end
end

function D.Refresh()
    if not (frame and frame:IsVisible()) then return end
    local live = S.Window.IsLive()

    -- 1. The totals.
    S.Anim.RollMoney(kpis.gold.value, GetMoney(), S.Anim.COMPACT)
    kpis.gold:SetNote(live and "Live auction house" or "Saved offline view", live and K.GAIN or P.muted)

    local activeCount, listedAsk, pendingGold, pendingCount, undercut, expiring = OwnedSummary()
    S.Anim.RollMoney(kpis.listed.value, listedAsk, S.Anim.COMPACT)
    local listNote = activeCount .. " active"
    if undercut > 0 then listNote = listNote .. " · " .. undercut .. " undercut" end
    kpis.listed:SetNote(listNote, undercut > 0 and P.warning or P.muted)

    S.Anim.RollMoney(kpis.pending.value, pendingGold, S.Anim.COMPACT)
    kpis.pending:SetNote(
        pendingCount > 0 and (pendingCount .. K.Plural(pendingCount, " sale in transit", " sales in transit")) or "No gold in transit",
        pendingGold > 0 and K.GAIN or P.muted)

    local flow30, earned30, soldCount, spark, recentSales = Ledger30d()
    S.Anim.RollMoney(kpis.flow.value, flow30, S.Anim.SIGNED)
    W.Paint(kpis.flow.value, flow30 > 0 and K.GAIN or flow30 < 0 and K.LOSS or P.bright)
    kpis.flow:SetNote(
        soldCount > 0 and (FormatLargeNumber(soldCount) .. " sold · " .. K.ShortMoney(earned30) .. " earned")
            or "No sales in 30 days",
        P.muted)
    kpis.flow.spark:SetValues(spark, flow30 < 0 and K.LOSS or K.GAIN)

    -- 2. Next actions.
    -- Row 1: Cancel Scan
    if undercut > 0 then
        local txt = undercut .. K.Plural(undercut, " auction undercut", " auctions undercut")
        if expiring > 0 then txt = txt .. " · " .. expiring .. " expiring" end
        launch.cancelTitle:SetText(txt)
        W.Paint(launch.cancelTitle, P.warning)
    elseif expiring > 0 then
        launch.cancelTitle:SetText(activeCount .. " active · " .. expiring .. " expiring")
        W.Paint(launch.cancelTitle, P.text)
    else
        launch.cancelTitle:SetText(activeCount .. " active · none undercut")
        W.Paint(launch.cancelTitle, P.text)
    end
    launch.cancelMetric:SetText(listedAsk > 0 and (K.Money(listedAsk, "hero") .. " on sale") or "No active listings")
    launch.cancelBtn:SetDisabled(not live)

    -- Row 2: Post Scan
    local bagEst, bagPriced, bagTotal = S.PostScan.AppraiseBags()
    if bagTotal > 0 then
        launch.postTitle:SetText(bagPriced .. " of " .. bagTotal .. " bag items priced")
        W.Paint(launch.postTitle, P.text)
        S.Anim.RollMoney(launch.postVal, bagEst, S.Anim.COMPACT)
    else
        launch.postTitle:SetText("No sellable items in bags")
        W.Paint(launch.postTitle, P.muted)
        S.Anim.ClearNumber(launch.postVal)
        launch.postVal:SetText("")
    end
    launch.postPresets:Choose(S.db.profile.sellPreset or "fair")
    launch.postBtn:SetDisabled(not live)

    -- Row 3: Market & Radar. The scan line is also written on its own while a scan runs (RefreshScanLine), which
    -- keeps what it last wrote: this is that writing too, so it keeps the same record.
    launch.scanRunning = S.Scan.IsRunning() or nil
    if launch.scanRunning then
        launch.scanText = S.Scan.ProgressText()
        launch.scanTitle:SetText(launch.scanText)
        W.Paint(launch.scanTitle, P.accent)
    else
        launch.scanText = nil
        local lastScan = S.Prices.LastScan()
        local savedCount = S.Prices.SavedCount()
        local tsmOn = S.Compat.TSMEnabled()
        if S.Compat.TSMFirst() then
            -- TSM mode: TSM's prices stand, and nothing here asks for a scan.
            launch.scanTitle:SetText("Prices from TSM · " .. FormatLargeNumber(savedCount or 0) .. " saved here")
            W.Paint(launch.scanTitle, K.GAIN)
        elseif (savedCount or 0) == 0 and tsmOn then
            launch.scanTitle:SetText("Prices from the TSM App · Scan for this realm's own")
            W.Paint(launch.scanTitle, K.GAIN)
        else
            local ageTxt = lastScan > 0 and (K.Time(max(0, time() - lastScan)) .. " ago") or "Never scanned"
            local tsmSuffix = tsmOn and " · +TSM App" or ""
            launch.scanTitle:SetText(FormatLargeNumber(savedCount or 0) .. " prices · " .. ageTxt .. tsmSuffix)
            W.Paint(launch.scanTitle, P.text)
        end
    end
    launch.scanBtn:SetText(S.Scan.IsRunning() and "Stop Scan" or "Market Scan")

    -- One primary button, the most useful action now. SetDisabled comes after SetStyle, so a disabled button looks it.
    local primary = (live and undercut > 0) and "cancel"
        or (live and bagTotal > 0) and "post"
        or not S.Compat.TSMFirst() and "scan"
    launch.cancelBtn:SetStyle(primary == "cancel" and "primary" or nil)
    launch.postBtn:SetStyle(primary == "post" and "primary" or nil)
    launch.scanBtn:SetStyle(primary == "scan" and "primary" or nil)
    launch.radarBtn:SetStyle(nil)
    launch.scanBtn:SetDisabled(not live)
    launch.radarBtn:SetDisabled(not live)

    -- 3. Watched items and recent sales.
    moverTable:SetEntries(WatchAndMovers(), true)
    salesTable:SetEntries(recentSales, true)

    local acc = S.Prices.Accuracy()
    local mae = (acc and acc.n >= 1) and floor((acc.mae or 0) * 1000 + 0.5) or -1
    local grades = R.Grades()
    local totalG = grades and ((grades.sold or 0) + (grades.expired or 0)) or 0
    local rate = totalG > 0 and floor(grades.sold * 100 / totalG + 0.5) or -1
    if accLine.lastMae ~= mae or accLine.lastRate ~= rate then
        accLine.lastMae, accLine.lastRate = mae, rate
        if mae >= 0 and rate >= 0 then
            accLine:SetText(string.format("Usual prices off by %.1f%%  ·  %d%% of posts sold", mae / 10, rate))
        elseif mae >= 0 then
            accLine:SetText(string.format("Usual prices off by %.1f%%", mae / 10))
        elseif rate >= 0 then
            accLine:SetText(string.format("%d%% of posts sold", rate))
        else
            accLine:SetText("Learns as posts sell or expire")
        end
    end
end

---------------------------------------------------------------------------
-- Layout & Build
---------------------------------------------------------------------------
local function BuildMetricCol(parent, title, role, padL, padR, onClick, hasSpark)
    local c = CreateFrame(onClick and "Button" or "Frame", nil, parent)
    c:SetHeight(86)
    c.title = K.Text(c, "micro", P.muted, "LEFT")
    c.title:SetPoint("TOPLEFT", padL, -8)
    c.title:SetText(title)

    local valY = role == "hero" and -26 or -30
    c.value = K.Text(c, role, P.bright, "LEFT")
    c.value:SetPoint("TOPLEFT", padL, valY)
    c.value:SetWordWrap(false)

    c.note = K.Text(c, "note", P.muted, "LEFT")
    c.note:SetPoint("BOTTOMLEFT", padL, 8)
    c.note:SetPoint("BOTTOMRIGHT", -padR, 8)
    c.note:SetWordWrap(false)

    if hasSpark then
        c.spark = K.Spark(c, 68, 26)
        c.spark:SetPoint("TOPRIGHT", -padR, -26)
        c.value:SetPoint("TOPRIGHT", c.spark, "TOPLEFT", -8, -4)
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

local function BuildActionRow(parent)
    local r = CreateFrame("Frame", nil, parent)
    r:SetHeight(40)
    r:EnableMouse(true)
    local hover = W.Fill(r, P.hoverRow, "BACKGROUND")
    hover:SetAllPoints()
    hover:Hide()
    local function Enter() hover:Show() end
    local function Leave() if not r:IsMouseOver() then hover:Hide() end end
    r:SetScript("OnEnter", Enter)
    r:SetScript("OnLeave", Leave)
    function r:TrackChild(child)
        child:HookScript("OnEnter", Enter)
        child:HookScript("OnLeave", Leave)
    end
    return r
end

function D.Build(parent)
    P = K.Palette()
    frame = parent
    D.frame = parent

    -- 1. The totals, in four columns.
    local metricStrip = CreateFrame("Frame", nil, parent)
    metricStrip:SetPoint("TOPLEFT", 20, -16)
    metricStrip:SetPoint("TOPRIGHT", -20, -16)
    metricStrip:SetHeight(86)

    kpis.gold = BuildMetricCol(metricStrip, "GOLD", "hero", 0, 16)
    kpis.listed = BuildMetricCol(metricStrip, "ON SALE", "kpi", 16, 16, function() S.Window.Select("auctions") end)
    kpis.pending = BuildMetricCol(metricStrip, "IN MAIL", "kpi", 16, 16, function() S.Window.Select("auctions") end)
    kpis.flow = BuildMetricCol(metricStrip, "LAST 30 DAYS", "kpi", 16, 0, function() S.Window.Select("history") end, true)

    local metricDivs = {}
    for i = 1, 3 do
        local d = K.Hairline(metricStrip, true)
        d:SetHeight(48)
        metricDivs[i] = d
    end

    -- 2. A rule under the totals.
    local div1 = K.Hairline(parent)
    div1:SetPoint("TOPLEFT", metricStrip, "BOTTOMLEFT", 0, -16)
    div1:SetPoint("TOPRIGHT", metricStrip, "BOTTOMRIGHT", 0, -16)

    -- 3. Next actions.
    local actHead = K.SectionHead(parent, "NEXT ACTIONS", "One click to run")
    actHead:SetPoint("TOPLEFT", div1, "BOTTOMLEFT", 0, -16)
    actHead:SetPoint("TOPRIGHT", div1, "BOTTOMRIGHT", 0, -16)

    -- Row 1: Cancel Scan
    local rCancel = BuildActionRow(parent)
    rCancel:SetPoint("TOPLEFT", actHead, "BOTTOMLEFT", 0, -8)
    rCancel:SetPoint("TOPRIGHT", actHead, "BOTTOMRIGHT", 0, -8)
    launch.cancelBtn = K.Button(rCancel, "Cancel Scan")
    launch.cancelBtn:Fit(116)
    launch.cancelBtn:SetPoint("RIGHT", 0, 0)
    launch.cancelBtn:SetScript("OnClick", function()
        S.Window.Select("auctions")
        S.Auctions.StartScan()
    end)
    rCancel:TrackChild(launch.cancelBtn)
    launch.cancelMetric = K.Text(rCancel, "note", P.muted, "RIGHT")
    launch.cancelMetric:SetPoint("RIGHT", launch.cancelBtn, "LEFT", -16, 0)
    launch.cancelTitle = K.Text(rCancel, "body", P.text, "LEFT")
    launch.cancelTitle:SetPoint("LEFT", 0, 0)
    launch.cancelTitle:SetPoint("RIGHT", launch.cancelMetric, "LEFT", -12, 0)
    launch.cancelTitle:SetWordWrap(false)

    local rowSep1 = K.Hairline(parent)
    rowSep1:SetPoint("TOPLEFT", rCancel, "BOTTOMLEFT")
    rowSep1:SetPoint("TOPRIGHT", rCancel, "BOTTOMRIGHT")

    -- Row 2: Post Scan
    local rPost = BuildActionRow(parent)
    rPost:SetPoint("TOPLEFT", rowSep1, "BOTTOMLEFT")
    rPost:SetPoint("TOPRIGHT", rowSep1, "BOTTOMRIGHT")
    launch.postBtn = K.Button(rPost, "Post Scan")
    launch.postBtn:Fit(116)
    launch.postBtn:SetPoint("RIGHT", 0, 0)
    launch.postBtn:SetScript("OnClick", function()
        S.Window.Select("selling")
        S.Selling.OpenPostScan(true)
    end)
    rPost:TrackChild(launch.postBtn)
    launch.postVal = K.Text(rPost, "body", P.bright, "RIGHT")
    launch.postVal:SetPoint("RIGHT", launch.postBtn, "LEFT", -16, 0)
    local presetItems = {}
    for i, k in ipairs(R.PRESET_ORDER) do presetItems[i] = { k, R.PRESETS[k].name } end
    launch.postPresets = K.Pills(rPost, presetItems, function(k)
        if k == S.db.profile.sellPreset then return end
        S.db.profile.sellPreset = k
        -- Rows already priced were priced under the preset you just left: posting them would post that preset's
        -- prices under this one's name. They wait for a scan instead.
        S.PostScan.RulesChanged()
    end, K.CONTROL_H, false)
    launch.postPresets:SetPoint("RIGHT", launch.postVal, "LEFT", -16, 0)
    for _, b in ipairs(launch.postPresets.buttons) do rPost:TrackChild(b) end
    launch.postTitle = K.Text(rPost, "body", P.text, "LEFT")
    launch.postTitle:SetPoint("LEFT", 0, 0)
    launch.postTitle:SetPoint("RIGHT", launch.postPresets, "LEFT", -12, 0)
    launch.postTitle:SetWordWrap(false)

    local rowSep2 = K.Hairline(parent)
    rowSep2:SetPoint("TOPLEFT", rPost, "BOTTOMLEFT")
    rowSep2:SetPoint("TOPRIGHT", rPost, "BOTTOMRIGHT")

    -- Row 3: Market & Radar
    local rScan = BuildActionRow(parent)
    rScan:SetPoint("TOPLEFT", rowSep2, "BOTTOMLEFT")
    rScan:SetPoint("TOPRIGHT", rowSep2, "BOTTOMRIGHT")
    launch.radarBtn = K.Button(rScan, "Deal Radar")
    launch.radarBtn:Fit(104)
    launch.radarBtn:SetPoint("RIGHT", 0, 0)
    launch.radarBtn:SetScript("OnClick", function()
        S.Window.Select("shopping")
        S.Shopping.OpenSniper()
    end)
    rScan:TrackChild(launch.radarBtn)
    launch.scanBtn = K.Button(rScan, "Market Scan")
    launch.scanBtn:Fit(116)
    launch.scanBtn:SetPoint("RIGHT", launch.radarBtn, "LEFT", -8, 0)
    launch.scanBtn:SetScript("OnClick", function()
        if S.Scan.IsRunning() then S.Scan.Stop() else S.Scan.Start() end
    end)
    rScan:TrackChild(launch.scanBtn)
    launch.scanTitle = K.Text(rScan, "body", P.text, "LEFT")
    launch.scanTitle:SetPoint("LEFT", 0, 0)
    launch.scanTitle:SetPoint("RIGHT", launch.scanBtn, "LEFT", -12, 0)
    launch.scanTitle:SetWordWrap(false)

    -- 4. A rule under the actions.
    local div2 = K.Hairline(parent)
    div2:SetPoint("TOPLEFT", rScan, "BOTTOMLEFT", 0, -16)
    div2:SetPoint("TOPRIGHT", rScan, "BOTTOMRIGHT", 0, -16)

    -- 5. Watched items beside recent sales, filling the rest.
    local feed = CreateFrame("Frame", nil, parent)
    feed:SetPoint("TOPLEFT", div2, "BOTTOMLEFT", 0, -16)
    feed:SetPoint("BOTTOMRIGHT", -20, 12)

    local leftPane = CreateFrame("Frame", nil, feed)
    leftPane:SetPoint("TOPLEFT")
    leftPane:SetPoint("BOTTOMLEFT")
    local leftHead = K.SectionHead(leftPane, "WATCHLIST & MOVERS", "Right-click an item to watch it")
    leftHead:SetPoint("TOPLEFT")
    leftHead:SetPoint("TOPRIGHT")

    moverTable = K.Table(leftPane, {
        id = "deskMovers",
        empty = "Watch items or star favourites to track price moves here.",
        columns = {
            { key = "name", title = "Item", fill = 2,
              icon = function(e) return e.icon end,
              text = function(e) return e.name end },
            { key = "spark", title = "Trend", width = 54, noSort = true,
              spark = function(e) return e.series end,
              sparkColor = function(e) return e.change and (e.change <= -0.05 and K.GAIN or e.change >= 0.05 and K.LOSS) or P.accent end },
            { key = "price", title = "Price", width = 92, justify = "RIGHT",
              money = function(e) return e.price end },
            { key = "change", title = "vs usual", width = 62, justify = "RIGHT",
              text = function(e) return e.change and K.Percent(e.change) or "" end,
              color = function(e)
                  if not e.change then return P.muted end
                  return e.change <= -0.05 and K.GAIN or e.change >= 0.05 and K.LOSS or P.muted
              end },
            { key = "age", title = "Age", width = 46, justify = "RIGHT",
              text = function(e) return e.age and (e.age == 0 and "now" or (e.age .. "d")) or "" end,
              color = function(e) return (e.age and e.age > 3) and P.warning or P.muted end },
        },
        dim = function(e) return e.age and e.age > 3 end,
        onClick = function(e, button, row)
            if button == "RightButton" then
                K.ItemMenu(row, { name = e.known and e.name or nil, key = e.key })
            elseif S.Window.IsLive() and e.known then
                S.Window.Select("shopping")
                S.Shopping.SearchExact(e.name)
            else
                -- Not the placeholder: the page would keep it over the game's own name, and watching the item
                -- would save it as the item's name for good.
                S.ItemPage.Open({ key = e.key, name = e.known and e.name or nil })
            end
        end,
    })
    moverTable:SetPoint("TOPLEFT", 0, -24)
    moverTable:SetPoint("BOTTOMRIGHT", 0, 0)

    local feedDiv = K.Hairline(feed, true)
    feedDiv:SetPoint("TOP", leftPane, "TOPRIGHT", 16, 0)
    feedDiv:SetPoint("BOTTOM", leftPane, "BOTTOMRIGHT", 16, 0)

    local rightPane = CreateFrame("Frame", nil, feed)
    rightPane:SetPoint("TOPRIGHT")
    rightPane:SetPoint("BOTTOMRIGHT")
    local rightHead = K.SectionHead(rightPane, "RECENT SALES", "")
    rightHead:SetPoint("TOPLEFT")
    rightHead:SetPoint("TOPRIGHT")
    accLine = rightHead.right
    accLine:SetPoint("LEFT", rightHead.label, "RIGHT", 12, 0)
    accLine:SetWordWrap(false)

    salesTable = K.Table(rightPane, {
        id = "deskSales",
        empty = "Confirmed sales appear here once you collect auction mail.",
        columns = {
            { key = "name", title = "Item", fill = 2, field = "name" },
            { key = "qty", title = "Qty", width = 40, justify = "RIGHT", field = "qty" },
            { key = "gold", title = "Received", width = 100, justify = "RIGHT",
              money = function(e) return e.gold end,
              color = function() return K.GAIN end },
            { key = "ago", title = "When", width = 52, justify = "RIGHT",
              text = function(e) return K.Time(e.ago) end,
              color = function() return P.muted end },
        },
        onClick = function(e, button, row)
            local name = e.known and e.name or nil
            if button == "RightButton" then
                K.ItemMenu(row, { name = name, key = e.itemID, itemID = e.itemID })
            else
                S.ItemPage.Open({ key = e.itemID, name = name, itemID = e.itemID })
            end
        end,
    })
    salesTable:SetPoint("TOPLEFT", 0, -24)
    salesTable:SetPoint("BOTTOMRIGHT", 0, 0)

    local function Layout()
        local w = metricStrip:GetWidth() or 0
        if w <= 1 then return end

        local w1 = floor(w * 0.28)
        local w2 = floor(w * 0.24)
        local w3 = floor(w * 0.24)
        local w4 = w - w1 - w2 - w3

        kpis.gold:ClearAllPoints()
        kpis.gold:SetPoint("TOPLEFT", 0, 0)
        kpis.gold:SetWidth(w1)

        kpis.listed:ClearAllPoints()
        kpis.listed:SetPoint("TOPLEFT", w1, 0)
        kpis.listed:SetWidth(w2)

        kpis.pending:ClearAllPoints()
        kpis.pending:SetPoint("TOPLEFT", w1 + w2, 0)
        kpis.pending:SetWidth(w3)

        kpis.flow:ClearAllPoints()
        kpis.flow:SetPoint("TOPLEFT", w1 + w2 + w3, 0)
        kpis.flow:SetWidth(w4)

        metricDivs[1]:ClearAllPoints()
        metricDivs[1]:SetPoint("LEFT", metricStrip, "LEFT", w1, 0)
        metricDivs[2]:ClearAllPoints()
        metricDivs[2]:SetPoint("LEFT", metricStrip, "LEFT", w1 + w2, 0)
        metricDivs[3]:ClearAllPoints()
        metricDivs[3]:SetPoint("LEFT", metricStrip, "LEFT", w1 + w2 + w3, 0)

        local gutter = 32
        local lw = floor((w - gutter) * 0.56)
        leftPane:SetWidth(lw)
        rightPane:SetWidth(max(1, w - lw - gutter))
    end
    parent:SetScript("OnSizeChanged", Layout)
    Layout()

    S.Watch.Listen("desk", D.Refresh)
    S.Owned.Listen("desk", D.Refresh)
    -- Prices land a page at a time while a scan runs, and the whole Desk is read again for each: the bags appraised,
    -- the ledger walked, every watched item's history. The scan's own end refreshes it once instead, and the writes
    -- that drain over the frames after it are read together, next frame.
    local queued
    S.Prices.Listen("desk", function()
        if queued or S.Scan.IsRunning() or not (frame and frame:IsVisible()) then return end
        queued = true
        C_Timer.After(0, function()
            queued = nil
            D.Refresh()
        end)
    end)
end

-- The bags may have changed while the Desk was away, which nothing tells the Post Scan appraisal away from the
-- auction house.
function D.OnShow()
    S.PostScan.ForgetAppraisal()
    D.Refresh()
end
function D.OnHide() end
function D.Find() S.Palette.Open() end
