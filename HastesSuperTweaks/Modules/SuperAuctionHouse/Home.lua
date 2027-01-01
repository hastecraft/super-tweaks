-- The Buy tab's first page, before any search:
--   1. Category chips that search at a click (Trade Goods, Consumables, Recipes, Armor, Weapons, Containers).
--   2. Three cards: recent searches, your lists with how much of each you have, and watched items against their
--      usual price.
--   3. Deals from the last saved scan, read without asking the auction house anything: the biggest drops under the
--      usual price, items under their vendor price, items worth more disenchanted, and items few are selling.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local M = {}
S.Home = M

local K = S.Kit
local W = ns.Widgets
local P

local floor, min, max = math.floor, math.min, math.max

local ROWS, ROW_H, GAP, TOP = 5, 22, 12, 32
local CARD_H = TOP + ROWS * ROW_H + 8
local SMALL_CHANGE = 0.05

-- The chips search by category, and a category is found by the game's own name for it, in the player's language.
-- A client without one of these simply has one chip fewer. Each has an icon from the game's own art.
local QUICK_CHIPS = {
    { "AUCTION_CATEGORY_TRADE_GOODS", "Interface\\Icons\\INV_Fabric_Linen_01" },
    { "AUCTION_CATEGORY_CONSUMABLES", "Interface\\Icons\\INV_Potion_51" },
    { "AUCTION_CATEGORY_RECIPES", "Interface\\Icons\\INV_Scroll_03" },
    { "AUCTION_CATEGORY_ARMOR", "Interface\\Icons\\INV_Chest_Plate06" },
    { "AUCTION_CATEGORY_WEAPONS", "Interface\\Icons\\INV_Sword_04" },
    { "AUCTION_CATEGORY_CONTAINERS", "Interface\\Icons\\INV_Misc_Bag_08" },
}
-- Where the cards start, under the chip row.
local CARDS_Y = 44

local OPP_PILLS = {
    { "down", "Price drops" },
    { "vendor", "Below vendor" },
    { "disenchant", "Disenchant" },
    { "scarce", "Scarce" },
}

local frame
local cards = {}
local oppTable, oppPills, oppLiquidBtn, oppAge, oppEmpty
local oppMode = "down"
local oppLiquidOnly = false
local oppRows = {}
local oppSerial = 0
local oppWait, oppJob -- waiting for the market's index, then reading it

local function SaleRateColor(rate)
    if not rate then return P.muted end
    if rate >= 0.25 then return K.GAIN end
    if rate >= 0.08 then return P.text end
    return P.warning
end

local function FormatRate(rate)
    if not rate or rate <= 0 then return "" end
    local pct = floor(rate * 100 + 0.5)
    return pct >= 1 and (pct .. "%") or "<1%"
end

---------------------------------------------------------------------------
-- The cards along the top (five rows each)
---------------------------------------------------------------------------
local function RowClicked(row)
    if row.run then row.run(row.data) end
end

local function Row(card, i)
    local row = card.rows[i]
    if row then return row end
    row = CreateFrame("Button", nil, card)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", 8, -TOP - (i - 1) * ROW_H)
    row:SetPoint("TOPRIGHT", -8, -TOP - (i - 1) * ROW_H)
    row.tint = W.Fill(row, P.hoverRow, "BACKGROUND")
    row.tint:SetAllPoints()
    row.tint:Hide()
    row.rail = W.Fill(row, P.accent, "OVERLAY")
    row.rail:SetPoint("TOPLEFT", 0, -2)
    row.rail:SetPoint("BOTTOMLEFT", 0, 2)
    row.rail:SetWidth(2)
    row.rail:Hide()
    row.value = K.Text(row, "note", P.muted, "RIGHT")
    row.value:SetPoint("RIGHT", -8, 0)
    row.label = K.Text(row, "note", P.text)
    row.label:SetPoint("LEFT", 8, 0)
    row.label:SetPoint("RIGHT", -76, 0)
    row.label:SetWordWrap(false)
    row:SetScript("OnEnter", function(self)
        self.tint:SetShown(true)
        self.rail:SetShown(true)
    end)
    row:SetScript("OnLeave", function(self)
        self.tint:SetShown(false)
        self.rail:SetShown(false)
    end)
    row:SetScript("OnClick", RowClicked)
    card.rows[i] = row
    return row
end

local function NewCard(parent, title, none, run)
    local card = CreateFrame("Frame", nil, parent)
    card:SetHeight(CARD_H)
    K.Box(card, P.raised, P.clear, { radius = 6 })
    local label = K.Text(card, "micro", P.muted)
    label:SetPoint("TOPLEFT", 12, -10)
    label:SetText(title)
    local sep = K.Hairline(card)
    sep:SetPoint("TOPLEFT", 12, -26)
    sep:SetPoint("TOPRIGHT", -12, -26)
    card.none = K.Text(card, "note", P.muted)
    card.none:SetPoint("TOPLEFT", 12, -TOP - 4)
    card.none:SetPoint("RIGHT", -12, 0)
    card.none:SetText(none)
    card.rows, card.run = {}, run
    cards[#cards + 1] = card
    return card
end

local function Fill(card, items)
    local count = min(#items, ROWS)
    for i = 1, count do
        local item = items[i]
        local row = Row(card, i)
        row.data, row.run = item.data, card.run
        row.label:SetText(item.label)
        row.value:SetText(item.value or "")
        W.Paint(row.value, item.color or P.muted)
        local right = item.wide and -118 or -64
        if row.labelRight ~= right then
            row.labelRight = right
            row.label:SetPoint("RIGHT", row, "RIGHT", right, 0)
        end
        row:Show()
    end
    for i = count + 1, #card.rows do card.rows[i]:Hide() end
    card.none:SetShown(count == 0)
end

---------------------------------------------------------------------------
-- What the cards list
---------------------------------------------------------------------------
local function RecentItems()
    local items, seen = {}, {}
    for _, text in ipairs(S.db.global.recents) do
        if #items >= ROWS then break end
        local pretty = S.Terms.Pretty(text)
        -- Skip generic bare "Everything (...)" category sweeps and deduplicate by label.
        if pretty and pretty ~= "" and not pretty:match("^Everything %(") and not seen[pretty] then
            seen[pretty] = true
            items[#items + 1] = { label = pretty, data = text }
        end
    end
    return items
end

local function ListItems()
    local items = {}
    S.Lists.FindKeys(S.db.global.lists)
    for _, list in ipairs(S.db.global.lists) do
        if #items >= ROWS then break end
        if not list.temporary then
            local have, wanted = S.Lists.Progress(list)
            items[#items + 1] = {
                label = list.name, data = list,
                value = wanted > 0 and (have .. "/" .. wanted) or (#list.terms .. " items"),
                color = wanted > 0 and have >= wanted and K.GAIN or nil,
            }
        end
    end
    return items
end

local function WatchItems()
    local items = {}
    local watch = S.Watch.All()
    if not watch then return items end
    for key, entry in pairs(watch) do
        local name = (entry.n and entry.n ~= "") and entry.n or S.Prices.NameOf(key) or "Item"
        local price = S.Prices.Get(key)
        local ref = S.Prices.FMV(key) or S.Prices.Usual(key)
        local change = (price and ref and ref > 0) and ((price - ref) / ref) or nil
        items[#items + 1] = { label = name, data = { key = key, name = name }, price = price, change = change, wide = true }
    end
    table.sort(items, function(a, b)
        local x, y = a.change or 0, b.change or 0
        if x ~= y then return x < y end
        return a.label < b.label
    end)
    for i = 1, min(#items, ROWS) do
        local item = items[i]
        local change = item.change
        local color = change and (change <= -SMALL_CHANGE and K.GAIN or change >= SMALL_CHANGE and K.LOSS) or nil
        if item.price then
            item.value = K.Money(item.price)
            if change then
                item.value = item.value .. " " .. (color and K.ColorCode(color) or "") .. K.Percent(change) .. (color and "|r" or "")
            end
            item.color = P.text
        else
            item.value = "No scan"
        end
    end
    return items
end

---------------------------------------------------------------------------
-- Deals, read from the saved scan through Market.Ensure: nothing is asked of the auction house
---------------------------------------------------------------------------
local OPP_LIMIT = 60

-- Puts a deal in its place among the best so far, best first; the last of OPP_LIMIT makes room for it.
local function Keep(best, deal)
    local n = min(#best, OPP_LIMIT - 1)
    while n > 0 and best[n].score < deal.score do
        best[n + 1] = best[n]
        n = n - 1
    end
    best[n + 1] = deal
end

local function PaintOppAge()
    if not oppAge then return end
    local last = S.Prices.LastScan()
    -- In TSM mode a scan's age is only what it is: nothing here is waiting on one.
    local tsmMode = S.Compat.TSMFirst()
    if not last or last <= 0 then
        oppAge:SetText(tsmMode and "Prices from TSM" or "No scan yet")
        W.Paint(oppAge, tsmMode and P.muted or P.warning)
        return
    end
    local mins = floor(max(0, time() - last) / 60)
    local txt = mins < 1 and "Scanned just now" or mins < 60 and ("Scanned " .. mins .. "m ago")
        or ("Scanned " .. floor(mins / 60) .. "h ago")
    oppAge:SetText(txt)
    W.Paint(oppAge, mins > 360 and not tsmMode and P.warning or P.muted)
end

local function StopOpportunities()
    oppSerial = oppSerial + 1
    S.Market.Unwait(oppWait)
    S.Market.Stop(oppJob)
    oppWait, oppJob = nil, nil
    S.Smart.Stop(M)
end

local function FillOpportunities()
    if not (oppTable and frame and frame:IsVisible()) then return end
    PaintOppAge()
    StopOpportunities()
    local serial = oppSerial
    local realm = S.Prices.Realm()
    if not realm or next(realm.p) == nil then
        wipe(oppRows)
        oppTable:SetEntries(oppRows)
        oppTable:Hide()
        oppEmpty:Show()
        if S.Compat.TSMFirst() then
            oppEmpty:Set("No market scan yet", "Deals are found in market scans. In TSM mode none starts by itself:"
                .. " click Scan below.")
        else
            oppEmpty:Set("No market scan yet", "Scan the auction house to see items under their usual price, or worth more to a vendor or disenchanted.",
                S.Window.IsLive() and "Scan now" or nil, function() S.Scan.Start() end)
        end
        return
    end
    oppEmpty:Hide()
    oppTable:Show()

    if oppMode == "vendor" or oppMode == "disenchant" then
        oppTable:SetLoading(true)
        S.Smart.Run(oppMode, function(list, done)
            if serial ~= oppSerial or not (frame and frame:IsVisible()) then return end
            wipe(oppRows)
            local useTSM = S.Compat.TSMEnabled()
            for i = 1, #list do
                if #oppRows >= OPP_LIMIT then break end
                local r = list[i]
                local rate = useTSM and S.Compat.TSMSaleRate(r.key) or nil
                if not (useTSM and oppLiquidOnly) or (rate and rate >= 0.05) then
                    oppRows[#oppRows + 1] = {
                        key = r.key, name = r.name, quality = r.quality, icon = r.icon, link = r.link,
                        price = r.price, fmv = r.usual, change = r.change,
                        available = r.available, age = r.age, note = r.note or "",
                        saleRate = rate,
                    }
                end
            end
            if done then oppTable:SetLoading(false) end
            oppTable:SetEntries(oppRows, true)
        end, M)
        return
    end

    oppTable:SetLoading(true)
    oppWait = S.Market.Ensure(function()
        if serial ~= oppSerial or not (frame and frame:IsVisible()) then return end
        oppWait = nil
        local keys, usual, avail, days, count, latest = S.Market.Index()
        local prices = realm.p
        local today = S.Prices.Today()
        local useTSM = S.Compat.TSMEnabled()
        if oppLiquidBtn then oppLiquidBtn:SetShown(useTSM == true) end
        local best = {}
        oppJob = S.Market.Each(count, function(i)
            local key = keys[i]
            local price = prices[key]
            if not (price and price > 0 and days[i] >= latest - 2) then return end
            local u, av = usual[i], avail[i]
            local change, score
            if oppMode == "down" and u >= 100 then
                change = (price - u) / u
                if change <= -0.15 then score = -change * math.log(u + 10) end
            elseif oppMode == "scarce" and av > 0 and av <= 5 and u >= 500 then
                change, score = (price - u) / u, u / av
            end
            if not score then return end
            local rate = useTSM and S.Compat.TSMSaleRate(key) or nil
            if useTSM and oppLiquidOnly and not (rate and rate >= 0.05) then return end
            -- With TSM's sale rate, items that sell often rank above ones that hardly sell.
            if rate then score = score * max(0.15, min(2.0, rate * 4)) end
            if #best < OPP_LIMIT or score > best[OPP_LIMIT].score then
                Keep(best, { pos = i, key = key, price = price, fmv = u, change = change, available = av, saleRate = rate,
                    score = score })
            end
        end, function()
            oppJob = nil
            wipe(oppRows)
            for i = 1, #best do
                local deal = best[i]
                local name, quality = S.Prices.NameOf(deal.key)
                deal.name, deal.quality = name or ("Item " .. tostring(deal.key)), quality or 1
                deal.icon, deal.link = S.Prices.IconOf(deal.key), S.Market.LinkOf(deal.key)
                deal.age = max(0, today - days[deal.pos])
                deal.note = oppMode == "scarce" and ("Only " .. deal.available .. " listed")
                    or ("Save " .. K.Money(max(0, deal.fmv - deal.price)))
                oppRows[i] = deal
            end
            oppTable:SetLoading(false)
            oppTable:SetEntries(oppRows, false)
        end)
    end)
end

-- The three cards alone: what the sidebar and the watchlist change. The opportunities are read from the whole saved
-- scan, so only the view opening, a pill and saved prices read them again.
function M.RefreshCards()
    if not (frame and frame:IsVisible()) then return end
    Fill(cards[1], RecentItems())
    Fill(cards[2], ListItems())
    Fill(cards[3], WatchItems())
end

function M.Refresh()
    if not (frame and frame:IsVisible()) then return end
    M.RefreshCards()
    FillOpportunities()
end

-- Prices land a page at a time while a scan runs, and each batch would walk the whole market index again (or restart
-- the Smart run). A batch during a scan only marks the view stale: the scan's end reads it once. Batches after that
-- drain over several frames and are read together, next frame.
local queued, stale
local function RefreshNextFrame()
    queued = nil
    M.Refresh()
end
local function PricesChanged()
    if queued or not (frame and frame:IsVisible()) then return end
    if S.Scan.IsRunning() then stale = true; return end
    stale = nil
    queued = true
    C_Timer.After(0, RefreshNextFrame)
end

---------------------------------------------------------------------------
-- Layout & Build
---------------------------------------------------------------------------
local function Layout()
    local width = frame:GetWidth() or 0
    if width <= 1 then return end
    local room = width - GAP * 2
    local last = floor(room * 0.36)
    local each = floor((room - last) / 2)
    for i, card in ipairs(cards) do
        card:ClearAllPoints()
        card:SetPoint("TOPLEFT", (i - 1) * (each + GAP), -CARDS_Y)
        card:SetWidth(i == 3 and last or each)
    end
end

local function Build(parent)
    P = K.Palette()
    frame = CreateFrame("Frame", nil, parent)
    frame:SetAllPoints()

    -- Row 1: the category chips, as buttons with the category's icon, one control tall.
    local chipBar = CreateFrame("Frame", nil, frame)
    chipBar:SetPoint("TOPLEFT", 0, -4)
    chipBar:SetPoint("TOPRIGHT", 0, -4)
    chipBar:SetHeight(K.CONTROL_H)
    local chipTitle = K.Text(chipBar, "micro", P.muted)
    chipTitle:SetPoint("LEFT")
    chipTitle:SetText("Browse")
    local prev, gap = chipTitle, 14
    for _, chip in ipairs(QUICK_CHIPS) do
        local name = _G[chip[1]]
        if type(name) == "string" and name ~= "" then
            local term = ";" .. name
            local b = K.Button(chipBar, name)
            b:SetIcon(chip[2])
            b:Fit(60, 42)
            b:SetPoint("LEFT", prev, "RIGHT", gap, 0)
            b.tipTitle = "Search " .. name
            b:SetScript("OnClick", function() S.Shopping.RunTerm(term) end)
            prev, gap = b, 6
        end
    end

    -- Row 2: the three cards.
    NewCard(frame, "Recent searches", "Type an item above to search.", function(text) S.Shopping.RunTerm(text) end)
    NewCard(frame, "Your lists", "Click + New list on the left.", function(list) S.Shopping.SearchList(list) end)
    NewCard(frame, "Watching", "Right-click an item to watch it.", function(item)
        if S.Window.IsLive() then return S.Shopping.SearchExact(item.name) end
        S.ItemPage.Open(item)
    end)

    -- A rule under the cards.
    local splitY = -(CARDS_Y + CARD_H + 16)
    local split = K.Hairline(frame)
    split:SetPoint("TOPLEFT", 0, splitY)
    split:SetPoint("TOPRIGHT", 0, splitY)

    -- Row 3: the deals, filling the rest.
    local oppPanel = CreateFrame("Frame", nil, frame)
    oppPanel:SetPoint("TOPLEFT", 0, splitY - 16)
    oppPanel:SetPoint("BOTTOMRIGHT", 0, 0)

    local oppHead = K.Text(oppPanel, "micro", P.bright)
    oppHead:SetPoint("TOPLEFT", 0, -8)
    oppHead:SetText("Deals from the last scan")

    oppPills = K.Pills(oppPanel, OPP_PILLS, function(mode)
        oppMode = mode
        FillOpportunities()
    end, K.CONTROL_H)
    oppPills:SetPoint("LEFT", oppHead, "RIGHT", 16, 0)
    oppPills:Choose(oppMode)

    oppLiquidBtn = K.Toggle(oppPanel, "Sells often", function() return oppLiquidOnly end, function(on)
        oppLiquidOnly = on
        FillOpportunities()
    end)
    oppLiquidBtn:SetPoint("LEFT", oppPills, "RIGHT", 8, 0)
    oppLiquidBtn:SetShown(S.Compat.TSMEnabled() == true)

    oppAge = K.Text(oppPanel, "note", P.muted, "RIGHT")
    oppAge:SetPoint("TOPRIGHT", 0, -8)

    oppEmpty = K.Empty(oppPanel)
    oppEmpty:SetPoint("CENTER", 0, -6)
    oppEmpty:Hide()

    oppTable = K.Table(oppPanel, {
        id = "homeOpps", rowHeight = 26,
        empty = "None in the last scan. Scan again or pick another filter.",
        columns = {
            { key = "name", title = "Item", fill = 1.8,
              icon = function(e) return e.icon end,
              text = function(e) return K.QualityCode(e.quality) .. e.name .. "|r" end,
              sort = function(e) return e.name end },
            { key = "price", title = "Price", width = 108, justify = "RIGHT",
              money = function(e) return e.price end },
            { key = "fmv", title = "Usual", width = 108, justify = "RIGHT",
              money = function(e) return e.fmv end,
              color = function() return P.muted end },
            { key = "change", title = "vs usual", width = 68, justify = "RIGHT",
              text = function(e) return e.change and K.Percent(e.change) or "" end,
              color = function(e)
                  if not e.change then return P.muted end
                  return e.change <= -0.05 and K.GAIN or e.change >= 0.05 and K.LOSS or P.muted
              end },
            { key = "available", title = "On sale", width = 56, justify = "RIGHT",
              text = function(e) return e.available and FormatLargeNumber(e.available) or "" end,
              color = function() return P.muted end },
            { key = "saleRate", title = "Sale rate", width = 76, justify = "RIGHT",
              hide = function() return not S.Compat.TSMEnabled() end,
              sort = function(e) return e.saleRate or -1 end,
              text = function(e) return FormatRate(e.saleRate) end,
              color = function(e) return SaleRateColor(e.saleRate) end },
            { key = "note", title = "Why", fill = 1.1, noSort = true,
              text = function(e) return e.note or "" end,
              color = function() return K.GAIN end },
        },
        dim = function(e) return e.age and e.age > 3 end,
        onEnter = function(e, row)
            if e.link then K.ItemTip(row, e.link) end
        end,
        onClick = function(e, button, row)
            if button == "RightButton" then
                K.ItemMenu(row, { name = e.name, key = e.key, link = e.link })
            elseif S.Window.IsLive() then
                S.Shopping.SearchExact(e.name)
            else
                S.ItemPage.Open({ key = e.key, name = e.name, quality = e.quality })
            end
        end,
    })
    oppTable:SetPoint("TOPLEFT", 0, -38)
    oppTable:SetPoint("BOTTOMRIGHT", 0, 0)

    frame:SetScript("OnSizeChanged", Layout)
    frame:SetScript("OnShow", function() stale = nil; M.Refresh() end)
    frame:SetScript("OnHide", StopOpportunities)
    S.Watch.Listen("home", M.RefreshCards)
    S.Prices.Listen("home", PricesChanged)
    -- The scan line is redrawn on every way a scan ends, and only a batch skipped during the scan needs it.
    hooksecurefunc(S.Window, "UpdateScanLine", function()
        if stale and not S.Scan.IsRunning() then PricesChanged() end
    end)
    Layout()
end

function M.Show(parent)
    if not frame then Build(parent) end
    local shown = frame:IsShown()
    frame:Show()
    if shown then stale = nil; M.Refresh() end
end

function M.Hide()
    if frame then frame:Hide() end
end
