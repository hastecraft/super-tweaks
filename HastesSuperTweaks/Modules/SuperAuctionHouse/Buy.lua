-- The buy screen the Shopping tab opens on a result: every auction of one item. Materials (commodities) are bought by
-- quantity across auctions, and everything else auction by auction. Buying has to run inside a click or a key press, so
-- one starts it and the dialog's button, or the key again, finishes it. Under the auctions are two charts: how the
-- price climbs with the quantity, and the item's saved price history.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local B = {}
S.Buy = B

local N = S.Net
local K = S.Kit
local AH = C_AuctionHouse
local P

local W = ns.Widgets
local floor, min, max = math.floor, math.min, math.max

local CHART_H = 150
local SIDE_W = 328
local FIELD_W = SIDE_W - 32
local SMALL_CHANGE = 0.05

local entry, listing, request, onBack
local priceKey, usual -- the item's price key, and its usual price when it has one
local boughtSome, byKey -- whether something was bought since the screen opened, and whether Buy Next opened it
local filled -- whether this item's quantity has been set from its auctions
local maxTierQty = 1 -- largest visible tier quantity for order-book depth bar scaling
local totalListedQty = 0 -- total buyable commodity units listed
local hoverRow, hoverIndex -- the material row pointed at, and its place, for the line under the auctions
local capOpen = false -- whether the "Max price cap" box is unrolled
local selectedItem -- the picked auction of an item that isn't a material, for the panel beside the auctions
local lowestItemPrice -- cheapest buyout among non-commodity listings (for spread column)
local anyItemBid, anyItemSeller = false, false

local function Status(text) S.Window.Status(text) end

local function OwnersText(e)
    local text = e.owners and table.concat(e.owners, ", ") or ""
    if e.totalOwners and e.owners and #e.owners > 0 and #e.owners < e.totalOwners then
        text = text .. " +" .. (e.totalOwners - #e.owners)
    end
    return text
end

local function TimeText(e)
    if e.seconds then return K.Time(e.seconds) end
    return K.Band(e.band)
end

-- A change from the usual price as colored text: green under it, red over it.
local function ChangeText(change)
    local color = change <= -SMALL_CHANGE and K.GAIN or change >= SMALL_CHANGE and K.LOSS or nil
    if not color then return K.Percent(change) end
    return K.ColorCode(color) .. K.Percent(change) .. "|r"
end

---------------------------------------------------------------------------
-- Materials: what a quantity comes to
---------------------------------------------------------------------------
-- The auctions a quantity buys, cheapest first: total cost, lowest and highest unit price, and how many can be bought.
-- mark: each auction is told whether the quantity takes from it, for the table to light.
local function Quote(quantity, mark)
    local left, total, lowest, highest = quantity, 0, nil, nil
    for _, e in ipairs(listing) do
        local taken = false
        if left > 0 and not e.account then
            local free = e.quantity - (e.ownedCount or 0)
            if free > 0 then
                local take = min(free, left)
                total = total + take * e.price
                left = left - take
                lowest = lowest or e.price
                highest = e.price
                taken = true
            end
        end
        if mark then e.taken = taken elseif left <= 0 then break end
    end
    return total, lowest, highest, quantity - left
end

-- How many can be bought at or under a price for each.
local function CountUpTo(limit)
    local count = 0
    for _, e in ipairs(listing) do
        if e.price > limit then break end
        if not e.account then count = count + max(0, e.quantity - (e.ownedCount or 0)) end
    end
    return count
end

---------------------------------------------------------------------------
-- The charts under the auctions
---------------------------------------------------------------------------
-- How the price climbs with the quantity: a point per price, at how many can be bought at or under it. Prices far
-- over the lowest are left off: a few silly ones would flatten the rest.
local DEPTH_LEVELS, DEPTH_SPAN = 80, 3
local depthPoints, depthPool = {}, {}
-- Lines on that chart: up at your quantity, across at the usual price.
local depthMarks = { {}, { text = "Usual" } }

local function DepthPoint(n, count, price)
    local point = depthPool[n]
    if not point then
        point = {}
        depthPool[n] = point
    end
    point.count, point.price = count, price
    depthPoints[n] = point
end

local function FillDepth()
    wipe(depthPoints)
    local lowest, count, n = nil, 0, 0
    for _, e in ipairs(listing) do
        local free = e.account and 0 or e.quantity - (e.ownedCount or 0)
        if free > 0 then
            lowest = lowest or e.price
            if e.price > lowest * DEPTH_SPAN or n >= DEPTH_LEVELS then break end
            if n == 0 then
                n = 1
                DepthPoint(1, 0, e.price)
            end
            count = count + free
            n = n + 1
            DepthPoint(n, count, e.price)
        end
    end
    B.depth:SetData(depthPoints)
end

local historyPoints = {}
local function FillHistory()
    wipe(historyPoints)
    local days = priceKey and S.Prices.ReadHistory(priceKey)
    if days then
        for i = #days, 1, -1 do historyPoints[#historyPoints + 1] = days[i] end
    end
    B.history:SetData(historyPoints)
end

local function DayText(point)
    local ago = S.Prices.Today() - point.day
    if ago <= 0 then return "Today" end
    return ago .. K.Plural(ago, " day ago", " days ago")
end

-- Shows the chart the item has, and fits the auctions above it.
local function ShowCharts()
    local on = S.db.profile.buyCharts and entry ~= nil
    B.chartBox:SetShown(on)
    local lift = on and (CHART_H + 12) or 0
    if B.lift ~= lift then
        B.lift = lift
        B.ladderBox:SetPoint("BOTTOMRIGHT", B.side, "BOTTOMLEFT", -12, lift)
        B.itemLadderBox:SetPoint("BOTTOMRIGHT", B.itemSide, "BOTTOMLEFT", -12, lift)
    end
    if not on then return end
    -- Both commodities and gear keep their right-hand execution panel clear beside the bottom chart.
    local commodity = B.isCommodity
    if B.chartWide ~= false then
        B.chartWide = false
        B.chartBox:SetPoint("BOTTOMRIGHT", B.body, "BOTTOMRIGHT", -(SIDE_W + 12), 0)
    end
    B.chartPills:SetShown(commodity)
    B.chartTitle:SetShown(not commodity)
    local depth = commodity and S.db.profile.buyChart == "depth"
    B.depth:SetShown(depth)
    B.history:SetShown(not depth)
    if depth then FillDepth() else FillHistory() end
end

---------------------------------------------------------------------------
-- The quantity and what it costs
---------------------------------------------------------------------------
-- Whether the high bid on an auction is already yours: bidding again only raises your own locked gold, so every
-- route that could place one asks here first.
local function Leading(e)
    local me = UnitGUID("player")
    return me ~= nil and not ns.IsSecret(e.bidder) and e.bidder ~= nil and e.bidder == me
end

local function MaxAffordable()
    local money, qty, total = GetMoney(), 0, 0
    for i = 1, #listing do
        local e = listing[i]
        if not e.account then
            local free = max(0, (e.quantity or 1) - (e.ownedCount or 0))
            local p = e.price or 0
            if free > 0 then
                if p <= 0 then
                    qty = qty + free
                elseif total + free * p <= money then
                    total = total + free * p
                    qty = qty + free
                else
                    local afford = floor((money - total) / p)
                    if afford > 0 then qty = qty + afford end
                    break
                end
            end
        end
    end
    return qty
end

-- The line under the material auctions: what buying everything up to the row pointed at would cost. Only a click
-- changes the quantity and the total beside it.
local function PaintSweepPreview(e)
    if not B.sweepText then return end
    if not (e and e.cumQty and e.cumQty > 0) then
        B.sweepText:SetText("Point at a price to see what buying up to it costs  ·  Click to buy that many")
        W.Paint(B.sweepText, P.muted)
        return
    end
    local total, _, _, buyable = Quote(e.cumQty, false)
    if buyable <= 0 then
        B.sweepText:SetText("None you can buy at this price")
        W.Paint(B.sweepText, P.muted)
        return
    end
    local avg = floor(total / buyable)
    B.sweepText:SetText("Click to buy " .. FormatLargeNumber(buyable) .. " for " .. K.Money(total, "hero")
        .. " (" .. K.Money(avg, "exact") .. " each)")
    W.Paint(B.sweepText, P.bright)
end

local function LayoutCap()
    if not (B.capBox and B.sep1) then return end
    B.capBox:SetShown(capOpen)
    B.capChevron:Point(capOpen and "DOWN" or "RIGHT")
    B.sep1:ClearAllPoints()
    local anchor = capOpen and B.capBox or B.capToggle
    B.sep1:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -12)
    B.sep1:SetWidth(FIELD_W)
end

local function FillQuote()
    local quantity = B.quantity:GetNumber()
    local total, lowest, highest, buyable = Quote(quantity, true)
    S.Anim.RollMoney(B.totalHero, total, S.Anim.COMPACT)
    local each = buyable > 0 and floor(total / buyable) or nil
    B.unit:SetMoney(each, "exact")
    B.buyable.value:SetText(FormatLargeNumber(buyable))
    local fmv = priceKey and S.Prices.FMV(priceKey) or usual
    B.versus.value:SetText((each and fmv and fmv > 0) and ChangeText((each - fmv) / fmv) or "Few sales")
    if B.quantities then B.quantities:SetMost(totalListedQty) end
    -- What the auctions say: a few priced far under the rest, how many of a quantity you'd have to sell again to
    -- get your gold back, or the price most are listed at.
    if B.bookNote then
        local book = S.Prices.AnalyzeBook(listing, priceKey and S.Prices.Metrics(priceKey))
        if book and book.snipeBait then
            B.bookNote:SetText(book.baitQty .. " priced far under the rest (" .. K.ShortMoney(book.shelf)
                .. "), about +" .. K.ShortMoney(book.baitProfit) .. " to buy and sell again")
            W.Paint(B.bookNote, K.GAIN)
        elseif highest and lowest and highest > lowest and buyable > 1 then
            local sim = S.Prices.ResetSim(listing, highest)
            if sim and sim.qty > 0 then
                B.bookNote:SetText("Buying up to " .. K.ShortMoney(highest) .. ": sell " .. FormatLargeNumber(sim.breakEven)
                    .. " of " .. FormatLargeNumber(sim.qty) .. " again to get your gold back")
                W.Paint(B.bookNote, sim.profit > 0 and K.GAIN or P.muted)
            else
                B.bookNote:SetText("")
            end
        elseif book and book.shelf then
            B.bookNote:SetText("Most listed at " .. K.ShortMoney(book.shelf) .. " · " .. FormatLargeNumber(book.totalQ)
                .. " in all")
            W.Paint(B.bookNote, P.muted)
        else
            B.bookNote:SetText("")
        end
    end
    local gold = GetMoney()
    if B.balanceNote then
        if total > gold then
            B.balanceNote:SetText("Need " .. K.Money(total - gold, "hero") .. " more")
            W.Paint(B.balanceNote, K.LOSS)
        else
            B.balanceNote:SetText("Balance " .. K.Money(gold, "hero"))
            W.Paint(B.balanceNote, P.muted)
        end
    end
    local wide = S.db.profile.buyWarn and lowest and highest and highest >= lowest * 1.5
    B.warning:SetShown(wide and true or false)
    if B.bookNote then
        B.bookNote:ClearAllPoints()
        local anchor = wide and B.warning or B.totalCard
        B.bookNote:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", 0, 8)
        B.bookNote:SetPoint("BOTTOMRIGHT", anchor, "TOPRIGHT", 0, 8)
    end
    B.buy:SetDisabled(buyable <= 0 or buyable < quantity or total > gold)
    -- The price box follows the quantity, unless it's the one being typed in.
    if not B.limit:HasFocus() then B.limit:SetValue(highest or 0) end
    B.commodities:Redraw()
    depthMarks[1].x = buyable > 0 and buyable or nil
    B.depth:SetMarks(depthMarks)
end

-- The rule under the verdict sits under the meter while it shows.
local function AnchorItemSep(showMeter)
    B.itemSep:ClearAllPoints()
    B.itemSep:SetPoint("TOPLEFT", showMeter and B.itemMeter or B.itemVerdict, "BOTTOMLEFT", 0, -16)
    B.itemSep:SetWidth(FIELD_W)
end

-- The usual range of an item's price, "X to Y".
local function RangeText(m)
    return K.ShortMoney(m.bandLo) .. " to " .. K.ShortMoney(m.bandHi)
end

-- The panel beside an item's auctions (not a material's): the picked auction against the usual price, and its buttons.
local function PaintItemPanel()
    if not B.itemSide then return end
    local e = selectedItem
    local m = priceKey and S.Prices.Metrics(priceKey)
    local fmv = (m and m.valid and m.fmv) or usual
    if not e then
        S.Anim.ClearNumber(B.itemHeroPrice)
        B.itemHeroPrice:SetText("")
        B.itemVerdict:SetText("Select a listing")
        W.Paint(B.itemVerdict, P.muted)
        B.itemMeter:Hide()
        AnchorItemSep(false)
        B.itemBand.value:SetText(m and m.valid and RangeText(m) or "")
        B.itemSeller.value:SetText("")
        B.itemVendor.value:SetText("")
        B.itemDisenchant.value:SetText("")
        B.itemBuyBtn:SetText("Buy")
        B.itemBuyBtn:SetDisabled(true)
        B.itemBidBtn:Hide()
        return
    end
    local buyout, bid = e.price, e.bid or e.minBid
    local ask = (buyout and buyout > 0) and buyout or bid or 0
    S.Anim.RollMoney(B.itemHeroPrice, ask, S.Anim.EXACT)
    local showMeter = false
    if fmv and fmv > 0 and ask > 0 then
        local diff = (ask - fmv) / fmv
        local verdictColor = diff <= -SMALL_CHANGE and K.GAIN or diff >= SMALL_CHANGE and K.LOSS or P.text
        B.itemVerdict:SetText(K.Percent(diff) .. " vs usual")
        W.Paint(B.itemVerdict, verdictColor)
        local lo = min(ask, (m and m.low) or (m and m.bandLo) or floor(fmv * 0.6))
        local hi = max(ask, (m and m.high) or (m and m.bandHi) or floor(fmv * 1.6))
        showMeter = true
        B.itemMeter:Show()
        B.itemMeter:Set(lo, hi, m and m.valid and m.bandLo or nil, m and m.valid and m.bandHi or nil)
        B.itemMeter:Mark(1, fmv, P.muted)
        B.itemMeter:Mark(2, ask, verdictColor)
        B.itemMeter:Mark(3, nil)
    else
        B.itemVerdict:SetText("Few sales, no usual price")
        W.Paint(B.itemVerdict, P.muted)
        B.itemMeter:Hide()
    end
    AnchorItemSep(showMeter)
    B.itemBand.value:SetText(m and m.valid and RangeText(m) or (fmv and K.Money(fmv) or ""))
    B.itemSeller.value:SetText(e.owned and "You" or OwnersText(e))
    local link = e.link or entry and entry.link
    local vendor = link and select(11, C_Item.GetItemInfo(link)) or 0
    local deVal = link and S.Tooltip.DisenchantValue(link) or nil
    if vendor and vendor > 0 then B.itemVendor:SetMoney(vendor, "exact") else B.itemVendor.value:SetText("") end
    if deVal and deVal > 0 then B.itemDisenchant:SetMoney(deVal, "exact") else B.itemDisenchant.value:SetText("") end
    local canBuy = buyout and buyout > 0 and not e.owned and not e.account
    B.itemBuyBtn:SetText(e.owned and "Cancel Yours" or (canBuy and ("Buy  " .. K.PlainMoney(buyout, "short")) or "No Buyout"))
    B.itemBuyBtn:SetDisabled((not canBuy and not e.owned) or (canBuy and buyout > GetMoney()))
    -- What a bid would cost is the game's own next bid, which is what the button places. Bidding against yourself
    -- only raises your own locked gold, so the button goes while you lead (the game's own bid frame hides it too).
    local nextBid = e.minBid
    local canBid = nextBid and nextBid > 0 and not e.owned and not e.account and not Leading(e)
        and (not buyout or nextBid < buyout)
    B.itemBidBtn:SetShown(canBid)
    if canBid then
        B.itemBidBtn:SetText("Bid  " .. K.PlainMoney(nextBid, "short"))
        B.itemBidBtn:SetDisabled(nextBid > GetMoney())
    end
end

-- Everything at or under a price for each.
local function SetLimit(copper)
    if not copper or copper <= 0 then return end
    B.quantity:SetText(CountUpTo(copper))
    FillQuote()
end

-- The first quantity an item opens with: what the list still needs, kept to what's at or under the most you'd pay.
-- final: every auction has come; until then only enough at the price settles it.
local function FirstQuantity(final)
    local most = entry.most
    if not most then filled = true return end
    local want = entry.need or entry.purchase or 1
    local under = CountUpTo(most)
    if under >= want then filled = true return end
    if not final then return end
    filled = true
    B.quantity:SetText(under)
    Status(under > 0 and ("Only " .. FormatLargeNumber(under) .. " at or under the most you'd pay.")
        or "None at or under the most you'd pay.")
end

-- The cheapest of other players' auctions, and how many they have for sale.
local function Lowest()
    local lowest, total = nil, 0
    for _, e in ipairs(listing) do
        local free = (e.quantity or 1) - (e.ownedCount or 0)
        if free > 0 and not e.account and not e.owned then
            total = total + free
            if e.price and e.price > 0 and (not lowest or e.price < lowest) then lowest = e.price end
        end
    end
    return lowest, total
end

-- The result this screen came from learns what's for sale now: its row shows it, and Buy Next goes by it.
local function TellResult()
    local lowest, total = Lowest()
    entry.available = total
    if lowest or total == 0 then entry.price = lowest end
end

-- What was just bought leaves the auctions it came from, cheapest first. Buy Next reads the result's row before the
-- game has been asked again.
local function TakeBought(quantity)
    for _, e in ipairs(listing) do
        if quantity <= 0 then break end
        if not e.account then
            local take = min(max(0, e.quantity - (e.ownedCount or 0)), quantity)
            e.quantity, quantity = e.quantity - take, quantity - take
        end
    end
    TellResult()
end

local function PaintContext()
    if not (usual and usual > 0) then return B.context:SetText("") end
    local lowest = Lowest()
    local text = "Usual " .. K.ShortMoney(usual)
    if lowest then text = text .. "   " .. ChangeText((lowest - usual) / usual) end
    B.context:SetText(text)
end

---------------------------------------------------------------------------
-- Buying materials
---------------------------------------------------------------------------
local Load

-- How long the game holds the price it gave, as a line for the question.
local function HoldLine()
    local left = AH.GetQuoteDurationRemaining and floor((AH.GetQuoteDurationRemaining() or 0) + 0.5) or 0
    if left <= 0 then return "" end
    return "\nThe price holds for " .. left .. K.Plural(left, " second.", " seconds.")
end

local function FinishPurchase(job, unit, total)
    if job.total == total then return end
    -- A price that moves while the question is up changes the question: confirming buys at the newest price.
    job.total = total
    local raised = job.expected and total > job.expected
    local text = "Buy " .. job.quantity .. " for " .. K.Money(total, "exact") .. " (" .. K.Money(unit, "exact") .. " each)?"
    if raised then text = text .. "\nThe price went up by " .. K.Money(total - job.expected, "exact") .. "." end
    local must = S.db.profile.confirmQuantity
    local dialog = K.Dialog({
        title = job.name, text = text .. HoldLine(), confirm = "Buy", confirmDisabled = must,
        input = must and true or nil, inputNumeric = must, replaces = job.asked,
        -- The key for Buy Next answers it, unless the price went up: that takes a click.
        kind = "buy", byHand = raised or nil, job = job,
        onInput = must and function(value, d) d.ok:SetDisabled(tonumber(value) ~= job.quantity) end or nil,
        onConfirm = function()
            if N.ConfirmPurchase(job) then
                B.last = job
                Status("Buying " .. job.quantity .. ".")
            end
        end,
        onCancel = function() N.CancelPurchase(job) end,
    })
    job.asked = true
    -- The seconds left count down while the question is up.
    if job.ticker then job.ticker:Cancel() end
    job.ticker = C_Timer.NewTicker(1, function(ticker)
        local spec = dialog.spec
        if not (spec and spec.job == job and job.state == "asking" and job.total == total) then return ticker:Cancel() end
        -- Once the game stops holding the price, confirming would pay whatever it is now: the question goes with it,
        -- and closing it cancels the purchase (the game's own dialog does the same).
        local left = AH.GetQuoteDurationRemaining and (AH.GetQuoteDurationRemaining() or 0) or 1
        if left <= 0 then
            ticker:Cancel()
            return K.CloseDialog()
        end
        dialog.text:SetText(text .. HoldLine())
    end)
end

-- The price went, or never came.
local function PurchaseGone(job, timedOut)
    if timedOut then return Status("") end
    if job.asked then K.CloseDialog() end
    Status("That price is gone. Refreshing.")
    Load()
end

local function StartPurchase()
    local quantity = B.quantity:GetNumber()
    if quantity <= 0 or not entry then return end
    -- One at a time: the game's answer doesn't say which quantity it prices.
    local job = N.StartPurchase(entry.itemKey.itemID, quantity, FinishPurchase, PurchaseGone)
    if not job then return end
    job.expected, job.name, B.job = Quote(quantity), entry.name or "", job
    Status("Checking the price.")
end

---------------------------------------------------------------------------
-- Loading
---------------------------------------------------------------------------
Load = function()
    if not entry then return end
    N.CancelListings(request)
    B.title:SetText(K.QualityCode(entry.quality) .. entry.name .. "|r")
    B.icon:SetTexture(entry.icon)
    B.progress:SetProgress(0.25)
    request = N.Listings(entry.itemKey, nil, function(entries, isCommodity, final, failed)
        if failed and #entries == 0 then
            B.loader:Hide()
            B.progress:SetProgress(nil)
            return Status("The auction house didn't answer. Go back and pick it again.")
        end
        listing = entries
        B.isCommodity = isCommodity
        local waiting = #entries == 0 and not final
        B.loader:SetShown(waiting)
        B.commodityView:SetShown(isCommodity and not waiting)
        B.itemView:SetShown(not isCommodity and not waiting)
        if isCommodity then
            maxTierQty = 1
            local cum = 0
            for i = 1, #listing do
                local row = listing[i]
                local free = row.account and 0 or max(0, (row.quantity or 1) - (row.ownedCount or 0))
                cum = cum + free
                row.cumQty = cum
                row.tierIndex = i
                if (row.quantity or 0) > maxTierQty then maxTierQty = row.quantity end
            end
            totalListedQty = cum
            if not waiting and not filled then FirstQuantity(final) end
            B.commodities:SetEntries(listing, true)
            FillQuote()
        else
            lowestItemPrice, anyItemBid, anyItemSeller = nil, false, false
            local firstBuyable
            for i = 1, #listing do
                local row = listing[i]
                if row.price and row.price > 0 and (not lowestItemPrice or row.price < lowestItemPrice) then
                    lowestItemPrice = row.price
                end
                if (row.bid and row.bid > 0) or (row.minBid and row.minBid > 0) then anyItemBid = true end
                if row.owned or (row.owners and #row.owners > 0) then anyItemSeller = true end
                if not firstBuyable and not row.owned and not row.account and row.price and row.price > 0 then
                    firstBuyable = row
                end
            end
            -- The list is rebuilt from scratch on every reload, so the auction that was picked is found again by its
            -- id; one that has gone (bought, cancelled, run out) gives the pick back to the cheapest that can be had.
            if selectedItem and selectedItem.auctionID then
                local again
                for i = 1, #listing do
                    if listing[i].auctionID == selectedItem.auctionID then again = listing[i]; break end
                end
                selectedItem = again
            end
            selectedItem = selectedItem or firstBuyable or listing[1]
            B.items:Layout()
            B.items:SetEntries(listing, true)
            PaintItemPanel()
        end
        if not waiting then
            PaintContext()
            ShowCharts()
        end
        if final then
            B.progress:SetProgress(nil)
            TellResult()
        end
    end)
end

function B.Refresh() Load() end

---------------------------------------------------------------------------
-- Items
---------------------------------------------------------------------------
-- A bid on its own. The buyout question can't stand in for it: that one answers to the Buy key, so pressing it after
-- clicking Bid would pay the whole buyout.
local AskBidItem
local function AskBuyItem(e)
    if not e then return end
    local buyout, bid = e.price, e.minBid
    -- Bidding again while you lead only raises your own locked gold, so that is never offered. An auction with no
    -- buyout then has nothing to ask about.
    if Leading(e) then
        if not (buyout and buyout > 0) then return Status("You're the high bidder.") end
        bid = nil
    end
    local name = e.link or (entry and entry.name) or ""
    if e.owned then
        return K.Dialog({ title = "Cancel your auction?", text = name, confirm = "Cancel auction", cancel = "Keep it",
            onConfirm = function()
                local cost = AH.GetCancelCost(e.auctionID)
                if cost and cost > 0 and cost > GetMoney() then return Status("Not enough money to cancel.") end
                if N.Cancel(e.auctionID) then
                    S.History.CancelSent(e.auctionID, entry and entry.name, e.itemID, e.quantity, cost)
                end
            end })
    end
    -- An auction with neither a buyout nor a bid the game names can't be bought here.
    local buying = buyout and buyout > 0
    local amount = buying and buyout or bid or 0
    local plain = entry and entry.name or ""
    K.Dialog({
        title = e.quantity > 1 and (name .. " x" .. e.quantity) or name,
        text = buying and ("Buy it for " .. K.Money(buyout, "exact") .. "?") or ("Bid " .. K.Money(bid or 0, "exact") .. "?"),
        confirm = buying and "Buy" or "Bid",
        confirmDisabled = amount <= 0 or amount > GetMoney(),
        extra = (buying and bid and bid > 0) and ("Bid " .. K.Money(bid, "exact")) or nil,
        kind = buying and "buy" or nil,
        onExtra = function(dialog)
            N.PlaceBid(e.auctionID, bid)
            dialog:Close()
        end,
        onConfirm = function()
            if amount <= 0 then return end
            -- A buyout is yours once the game says so, by the auction's id (as the game's own window waits for it).
            if buying then
                B.lastItem = { auctionID = e.auctionID, itemID = e.itemID or (entry and entry.itemKey.itemID),
                    quantity = e.quantity or 1, name = plain }
            end
            N.PlaceBid(e.auctionID, amount)
        end,
    })
end

-- A bid, and nothing else: no `kind`, so the Buy key doesn't answer it, and the amount is the bid the game asks for.
AskBidItem = function(e)
    if not e or e.owned then return end
    local bid = e.minBid
    if not (bid and bid > 0) then return end
    K.Dialog({
        title = e.quantity > 1 and ((e.link or "") .. " x" .. e.quantity) or (e.link or ""),
        text = "Bid " .. K.Money(bid, "exact") .. "?",
        confirm = "Bid",
        confirmDisabled = bid > GetMoney(),
        onConfirm = function() N.PlaceBid(e.auctionID, bid) end,
    })
end

-- What the right-click menu and the More button know of the item.
local function MenuItem(e)
    return { name = entry.name, key = priceKey, link = (e and e.link) or entry.link, itemKey = entry.itemKey,
        itemID = entry.itemKey.itemID, quality = entry.quality, searched = true }
end

---------------------------------------------------------------------------
-- The key for Buy Next, with the screen open: presses Buy. It stops where a click would have had a warning to read.
---------------------------------------------------------------------------
function B.Press()
    if not entry or B.loader:IsShown() then return end
    if B.isCommodity then
        if not B.commodityView:IsShown() then return end
        local quantity = B.quantity:GetNumber()
        if quantity <= 0 then
            -- None at the price the list names: Buy Next goes on to the next item.
            if byKey then B.Close() end
            return
        end
        local total, _, highest, buyable = Quote(quantity)
        if buyable < quantity then return Status("Not that many for sale.") end
        if total > GetMoney() then return Status("Not enough money.") end
        if B.warning:IsShown() then return Status("Prices rise sharply within this quantity. Click Buy to go on.") end
        if entry.most and highest and highest > entry.most then
            return Status("Some of these cost more than the most you'd pay. Click Buy to go on.")
        end
        return StartPurchase()
    end
    if not B.itemView:IsShown() then return end
    local best
    for _, e in ipairs(listing) do
        if not e.owned and not e.account and e.price and e.price > 0 and (not best or e.price < best.price) then best = e end
    end
    if not best then
        if byKey then B.Close() end
        return Status("None with a buyout.")
    end
    if entry.most and best.price > entry.most then
        if byKey then B.Close() end
        return Status("The cheapest costs more than the most you'd pay.")
    end
    AskBuyItem(best)
end

---------------------------------------------------------------------------
-- The screen
---------------------------------------------------------------------------
-- The panel down the right of a view, on the raised surface with a rule along its left edge.
local function BuildSide(v)
    local side = CreateFrame("Frame", nil, v)
    side:SetPoint("TOPRIGHT")
    side:SetPoint("BOTTOMRIGHT")
    side:SetWidth(SIDE_W)
    K.Surface(side, P.raised)
    local sideEdge = K.Hairline(side, true)
    sideEdge:SetPoint("TOPLEFT")
    sideEdge:SetPoint("BOTTOMLEFT")
    return side
end

local function BuildCommodities(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()

    -- The quantity, what it costs and Buy, beside the auctions.
    local side = BuildSide(v)
    B.side = side

    local label = K.Text(side, "micro", P.muted)
    label:SetPoint("TOPLEFT", 16, -16)
    label:SetText("QUANTITY")

    B.quantity = K.Input(side, { numeric = true, height = 30, width = FIELD_W, onChange = FillQuote, onEnter = function() FillQuote() end })
    B.quantity:SetPoint("TOPLEFT", label, "BOTTOMLEFT", 0, -6)

    B.quantities = K.QuantityRow(side, { 1, 5, 10, 20, 100, "Max" }, function(amount)
        local qty = amount == "Max" and MaxAffordable() or amount
        B.quantity:SetText(qty)
        FillQuote()
    end, FIELD_W)
    B.quantities:SetPoint("TOPLEFT", B.quantity, "BOTTOMLEFT", 0, -8)

    -- "Max price cap", rolled up until clicked.
    B.capToggle = K.Button(side, "Max price cap", "ghost")
    K.ButtonFont(B.capToggle, "note")
    B.capToggle.label:SetJustifyH("LEFT")
    B.capToggle.label:SetWordWrap(false)
    B.capToggle:SetSize(FIELD_W, 24)
    B.capChevron = W.Chevron(B.capToggle, 10, P.muted)
    B.capChevron:SetPoint("RIGHT", -10, 0)
    B.capToggle:SetPoint("TOPLEFT", B.quantities, "BOTTOMLEFT", 0, -8)
    B.capToggle:SetScript("OnClick", function()
        capOpen = not capOpen
        LayoutCap()
    end)

    local capBox = CreateFrame("Frame", nil, side)
    capBox:SetSize(FIELD_W, 58)
    capBox:SetPoint("TOPLEFT", B.capToggle, "BOTTOMLEFT", 0, -6)
    capBox:Hide()
    B.capBox = capBox

    B.limit = K.MoneyInput(capBox, SetLimit, function() FillQuote() end)
    B.limit:SetPoint("TOPLEFT", 0, 0)
    local clearCap = K.Button(capBox, "Clear")
    K.ButtonFont(clearCap, "note")
    clearCap:SetHeight(26)
    clearCap:Fit(56, 20)
    clearCap:SetPoint("LEFT", B.limit, "RIGHT", 6, 0)
    clearCap:SetScript("OnClick", function()
        B.limit:SetValue(0)
        FillQuote()
    end)

    local lowest = K.Button(capBox, "Lowest")
    K.ButtonFont(lowest, "note")
    lowest:SetHeight(22)
    lowest:Fit(54, 18)
    lowest:SetPoint("TOPLEFT", B.limit, "BOTTOMLEFT", 0, -6)
    lowest:SetScript("OnClick", function()
        local first = listing[1]
        if first then SetLimit(first.price) end
    end)
    B.usualButton = K.Button(capBox, "Usual")
    K.ButtonFont(B.usualButton, "note")
    B.usualButton:SetHeight(22)
    B.usualButton:Fit(54, 18)
    B.usualButton:SetPoint("LEFT", lowest, "RIGHT", 6, 0)
    B.usualButton:SetScript("OnClick", function() SetLimit(usual) end)

    B.sep1 = K.Hairline(side)
    LayoutCap()

    local sumHead = K.Text(side, "micro", P.muted)
    sumHead:SetPoint("TOPLEFT", B.sep1, "BOTTOMLEFT", 0, -14)
    sumHead:SetText("ORDER SUMMARY")

    B.unit = K.Field(side, "Average each", FIELD_W)
    B.unit:SetPoint("TOPLEFT", sumHead, "BOTTOMLEFT", 0, -10)
    B.versus = K.Field(side, "vs usual (click: why)", FIELD_W)
    B.versus:SetPoint("TOPLEFT", B.unit, "BOTTOMLEFT", 0, -8)
    local whyHit = CreateFrame("Button", nil, B.versus)
    whyHit:SetAllPoints()
    whyHit:SetScript("OnClick", function(self)
        if not entry then return end
        local book = S.Prices.AnalyzeBook(listing, priceKey and S.Prices.Metrics(priceKey))
        K.ShowProvenance(self, priceKey, entry.name, { source = "Auctions on sale now", book = book })
    end)
    B.buyable = K.Field(side, "Can buy", FIELD_W)
    B.buyable:SetPoint("TOPLEFT", B.versus, "BOTTOMLEFT", 0, -8)

    -- Along the bottom: Buy, the total over it, and notes over that.
    B.buy = K.Button(side, "Buy", "primary")
    B.buy:SetPoint("BOTTOMLEFT", 16, 16)
    B.buy:SetPoint("BOTTOMRIGHT", -16, 16)
    B.buy:SetHeight(38)
    B.buy:SetScript("OnClick", StartPurchase)

    local totalCard = CreateFrame("Frame", nil, side)
    totalCard:SetHeight(72)
    totalCard:SetPoint("BOTTOMLEFT", B.buy, "TOPLEFT", 0, 10)
    totalCard:SetPoint("BOTTOMRIGHT", B.buy, "TOPRIGHT", 0, 10)
    K.Box(totalCard, P.well, P.hairline, { radius = 6 })
    B.totalCard = totalCard

    local totalLbl = K.Text(totalCard, "micro", P.muted)
    totalLbl:SetPoint("TOPLEFT", 12, -11)
    totalLbl:SetText("TOTAL")

    B.balanceNote = K.Text(totalCard, "note", P.muted, "RIGHT")
    B.balanceNote:SetPoint("TOPRIGHT", -12, -10)

    B.totalHero = K.Text(totalCard, "hero", P.bright, "LEFT")
    B.totalHero:SetPoint("BOTTOMLEFT", 12, 10)
    B.totalHero:SetPoint("BOTTOMRIGHT", -12, 10)
    B.totalHero:SetText(K.Money(0, "hero"))

    B.warning = K.Text(side, "note", P.warning)
    B.warning:SetPoint("BOTTOMLEFT", totalCard, "TOPLEFT", 0, 10)
    B.warning:SetPoint("BOTTOMRIGHT", totalCard, "TOPRIGHT", 0, 10)
    B.warning:SetWordWrap(true)
    B.warning:SetText("The last ones cost at least 50% more than the first.")
    B.warning:Hide()

    B.bookNote = K.Text(side, "note", P.muted)
    B.bookNote:SetPoint("BOTTOMLEFT", totalCard, "TOPLEFT", 0, 10)
    B.bookNote:SetPoint("BOTTOMRIGHT", totalCard, "TOPRIGHT", 0, 10)
    B.bookNote:SetWordWrap(true)

    -- The auctions, cheapest first, with the line under them for the row pointed at.
    local ladderBox = CreateFrame("Frame", nil, v)
    ladderBox:SetPoint("TOPLEFT")
    ladderBox:SetPoint("BOTTOMRIGHT", side, "BOTTOMLEFT", -12, 0)
    K.Surface(ladderBox, P.well)
    B.ladderBox = ladderBox

    local sweepBar = CreateFrame("Frame", nil, ladderBox)
    sweepBar:SetHeight(26)
    sweepBar:SetPoint("BOTTOMLEFT")
    sweepBar:SetPoint("BOTTOMRIGHT")
    K.Surface(sweepBar, P.chrome)
    local sweepLine = K.Hairline(sweepBar)
    sweepLine:SetPoint("TOPLEFT")
    sweepLine:SetPoint("TOPRIGHT")
    B.sweepText = K.Text(sweepBar, "note", P.muted, "LEFT")
    B.sweepText:SetPoint("LEFT", 12, 0)
    B.sweepText:SetPoint("RIGHT", -12, 0)
    B.sweepText:SetWordWrap(false)
    PaintSweepPreview(nil)

    B.commodities = K.Table(ladderBox, {
        id = "buyCommodities", rowHeight = 24, empty = "None listed.",
        depthBar = function(e)
            return maxTierQty > 0 and ((e.quantity or 0) / maxTierQty) * 0.55 or 0
        end,
        columns = {
            { key = "price", title = "Unit Price", fill = 1.2, justify = "RIGHT", exact = true,
              money = function(e) return e.price end },
            { key = "quantity", title = "Qty", width = 82, justify = "RIGHT",
              text = function(e) return FormatLargeNumber(e.quantity) end },
            { key = "cumQty", title = "Up to here", width = 78, justify = "RIGHT",
              text = function(e) return e.cumQty and FormatLargeNumber(e.cumQty) or "" end,
              color = function() return P.muted end },
            { key = "owned", title = "Yours", width = 54, justify = "CENTER", sort = function(e) return e.owned and 1 or 0 end,
              text = function(e) return e.owned and (e.ownedCount or "Yes") or "" end,
              color = function() return P.accent end },
            { key = "seconds", title = "Time", width = 64, justify = "RIGHT", text = TimeText,
              color = function() return P.muted end },
        },
        dim = function(e) return e.account end,
        -- Lights every row up to the one pointed at, without changing the quantity; at rest, the rows it takes.
        isSelected = function(e)
            if hoverIndex then return e.tierIndex ~= nil and e.tierIndex <= hoverIndex and not e.account end
            return e.taken
        end,
        -- A click sets the quantity to everything up to and including that row.
        onClick = function(e, button, row)
            if button == "RightButton" then return K.ItemMenu(row, MenuItem()) end
            hoverRow, hoverIndex = nil, nil
            PaintSweepPreview(nil)
            local quantity = e.cumQty or 0
            if quantity > 0 then
                B.quantity:SetText(quantity)
                FillQuote()
            end
        end,
        onEnter = function(e, row)
            K.ItemTip(row, entry.link, entry.itemKey, true)
            if e and e.tierIndex and hoverRow ~= e then
                hoverRow, hoverIndex = e, e.tierIndex
                PaintSweepPreview(e)
                B.commodities:Redraw()
            end
        end,
        onLeave = function()
            K.HideItemTip()
            if hoverRow then
                hoverRow, hoverIndex = nil, nil
                PaintSweepPreview(nil)
                B.commodities:Redraw()
            end
        end,
    })
    B.commodities:SetPoint("TOPLEFT")
    B.commodities:SetPoint("BOTTOMRIGHT", 0, 26)
    return v
end

local function BuildItems(parent)
    local v = CreateFrame("Frame", nil, parent)
    v:SetAllPoints()

    -- The picked auction against the usual price, and Buy and Bid, beside the auctions.
    local side = BuildSide(v)
    B.itemSide = side

    local heroLbl = K.Text(side, "micro", P.muted)
    heroLbl:SetPoint("TOPLEFT", 16, -16)
    heroLbl:SetText("SELECTED PRICE")

    local whyBtn = K.Button(side, "Why?", "ghost")
    whyBtn:SetHeight(22)
    whyBtn:Fit(46, 12)
    whyBtn:SetPoint("TOPRIGHT", -12, -10)
    whyBtn:SetScript("OnClick", function(self)
        if not entry then return end
        local book = S.Prices.AnalyzeBook(listing, priceKey and S.Prices.Metrics(priceKey))
        K.ShowProvenance(self, priceKey, entry.name, { source = "Auctions on sale now", book = book })
    end)

    B.itemHeroPrice = K.Text(side, "hero", P.bright, "LEFT")
    B.itemHeroPrice:SetPoint("TOPLEFT", heroLbl, "BOTTOMLEFT", 0, -6)
    B.itemHeroPrice:SetWidth(FIELD_W)

    B.itemVerdict = K.Text(side, "note", P.muted, "LEFT")
    B.itemVerdict:SetPoint("TOPLEFT", B.itemHeroPrice, "BOTTOMLEFT", 0, -4)
    B.itemVerdict:SetWidth(FIELD_W)
    B.itemVerdict:SetText("")

    B.itemMeter = K.Meter(side, FIELD_W)
    B.itemMeter:SetPoint("TOPLEFT", B.itemVerdict, "BOTTOMLEFT", 0, -10)
    B.itemMeter:Hide()

    -- Placed again by PaintItemPanel, under the meter or the verdict (AnchorItemSep).
    B.itemSep = K.Hairline(side)
    B.itemSep:SetPoint("TOPLEFT", B.itemVerdict, "BOTTOMLEFT", 0, -16)
    B.itemSep:SetWidth(FIELD_W)

    B.itemBand = K.Field(side, "Usual range", FIELD_W)
    B.itemBand:SetPoint("TOPLEFT", B.itemSep, "BOTTOMLEFT", 0, -16)
    B.itemSeller = K.Field(side, "Seller", FIELD_W)
    B.itemSeller:SetPoint("TOPLEFT", B.itemBand, "BOTTOMLEFT", 0, -8)
    B.itemVendor = K.Field(side, "Vendor", FIELD_W)
    B.itemVendor:SetPoint("TOPLEFT", B.itemSeller, "BOTTOMLEFT", 0, -8)
    B.itemDisenchant = K.Field(side, "Disenchant", FIELD_W)
    B.itemDisenchant:SetPoint("TOPLEFT", B.itemVendor, "BOTTOMLEFT", 0, -8)

    B.itemBuyBtn = K.Button(side, "Buy", "primary")
    B.itemBuyBtn:SetHeight(38)
    B.itemBuyBtn:SetPoint("BOTTOMLEFT", 16, 16)
    B.itemBuyBtn:SetPoint("BOTTOMRIGHT", -16, 16)
    B.itemBuyBtn:SetScript("OnClick", function()
        if selectedItem then AskBuyItem(selectedItem) end
    end)

    B.itemBidBtn = K.Button(side, "Bid")
    B.itemBidBtn:SetHeight(30)
    B.itemBidBtn:SetPoint("BOTTOMLEFT", B.itemBuyBtn, "TOPLEFT", 0, 8)
    B.itemBidBtn:SetPoint("BOTTOMRIGHT", B.itemBuyBtn, "TOPRIGHT", 0, 8)
    B.itemBidBtn:SetScript("OnClick", function()
        local e = selectedItem
        if e then AskBidItem(e) end
    end)
    B.itemBidBtn:Hide()

    local itemLadderBox = CreateFrame("Frame", nil, v)
    itemLadderBox:SetPoint("TOPLEFT")
    itemLadderBox:SetPoint("BOTTOMRIGHT", side, "BOTTOMLEFT", -12, 0)
    K.Surface(itemLadderBox, P.well)
    B.itemLadderBox = itemLadderBox

    B.items = K.Table(itemLadderBox, {
        id = "buyItems", rowHeight = 26, empty = "None listed.",
        columns = {
            { key = "price", title = "Price", fill = 1.2, justify = "RIGHT", exact = true,
              money = function(e) return (e.price and e.price > 0) and e.price or "Bid only" end },
            { key = "spread", title = "vs Best", width = 68, justify = "RIGHT",
              sort = function(e) return e.price or 0 end,
              text = function(e)
                  if not (lowestItemPrice and lowestItemPrice > 0 and e.price and e.price > 0) then return "" end
                  if e.price <= lowestItemPrice then return "Best" end
                  return K.Percent((e.price - lowestItemPrice) / lowestItemPrice)
              end,
              color = function(e)
                  if not (lowestItemPrice and e.price and e.price > 0) then return P.muted end
                  return e.price <= lowestItemPrice and K.GAIN or P.muted
              end },
            { key = "owners", title = "Seller", fill = 0.9, noSort = true,
              hide = function() return not anyItemSeller end,
              text = function(e)
                  if e.owned then return "You" end
                  return OwnersText(e)
              end },
            { key = "bid", title = "Bid", fill = 0.9, justify = "RIGHT", exact = true,
              hide = function() return not anyItemBid end,
              sort = function(e) return e.bid or e.minBid or 0 end,
              money = function(e) return e.bid or e.minBid end },
            { key = "quantity", title = "Qty", width = 48, justify = "RIGHT" },
            { key = "level", title = "iLvl", width = 54, justify = "RIGHT" },
            { key = "seconds", title = "Time", width = 74, justify = "RIGHT", sort = function(e) return e.seconds or e.band or 0 end,
              text = TimeText, color = function() return P.muted end },
        },
        isSelected = function(e) return e == selectedItem end,
        dim = function(e) return e.account end,
        onClick = function(e, button, row)
            if e.link and IsModifiedClick() and HandleModifiedItemClick(e.link) then return end
            if button == "RightButton" then return K.ItemMenu(row, MenuItem(e)) end
            if selectedItem == e or e.owned then return AskBuyItem(e) end
            selectedItem = e
            B.items:Redraw()
            PaintItemPanel()
        end,
        onEnter = function(e, row) K.ItemTip(row, e.link, e.itemKey, true) end,
    })
    B.items:SetAllPoints()
    return v
end

local function BuildCharts(body)
    local box = CreateFrame("Frame", nil, body)
    box:SetHeight(CHART_H)
    box:SetPoint("BOTTOMLEFT")
    box:SetPoint("BOTTOMRIGHT")
    K.Surface(box, P.well)
    local topLine = K.Hairline(box)
    topLine:SetPoint("TOPLEFT")
    topLine:SetPoint("TOPRIGHT")
    box:Hide()
    B.chartBox = box
    B.chartPills = K.Pills(box, { { "depth", "By quantity" }, { "history", "Over time" } }, function(key)
        S.db.profile.buyChart = key
        ShowCharts()
    end, 20)
    B.chartPills:SetPoint("TOPLEFT", 8, -6)
    B.chartPills:Choose(S.db.profile.buyChart)
    B.chartTitle = K.Text(box, "micro", P.muted)
    B.chartTitle:SetPoint("TOPLEFT", 12, -10)
    B.chartTitle:SetText("PRICE OVER TIME")
    B.depth = K.Chart(box, {
        series = { { key = "price", kind = "steps" } }, xKey = "count", xMin = 0, empty = "None listed",
        label = function(point) return FormatLargeNumber(point.count) end,
        tip = function(point, _, tip)
            tip:SetText(FormatLargeNumber(point.count) .. " at " .. K.ShortMoney(point.price) .. " or less each", 1, 1, 1)
            return true
        end,
        -- A click sets the quantity to everything up to that price.
        onClick = function(point)
            if point.count <= 0 then return end
            B.quantity:SetText(point.count)
            FillQuote()
        end,
    })
    B.depth:SetPoint("TOPLEFT", 8, -30)
    B.depth:SetPoint("BOTTOMRIGHT", -8, 4)
    B.history = K.Chart(box, {
        series = {
            { key = "available", kind = "bars", axis = "right", name = "Available", format = FormatLargeNumber,
              color = K.Faded(P.accent, 0.28) },
            { lo = "low", hi = "high", kind = "band", name = "Ask range", color = P.accent, alpha = 0.14 },
            { key = "typical", kind = "line", name = "Typical", color = P.accent, thick = 1.6 },
            { key = "low", kind = "line", name = "Lowest", color = K.GAIN, thick = 1.2 },
        },
        label = DayText, empty = "No saved prices yet",
    })
    B.history:SetPoint("TOPLEFT", 8, -30)
    B.history:SetPoint("BOTTOMRIGHT", -8, 4)
    B.history:Hide()
end

function B.Build(frame)
    P = K.Palette()
    local back = K.Button(frame, "Back")
    back:Fit(72)
    back:SetPoint("TOPLEFT")
    back:SetScript("OnClick", function() B.Close() end)
    local refresh = K.Button(frame, "Refresh")
    refresh:SetHeight(28)
    refresh:Fit(72)
    refresh:SetPoint("TOPRIGHT")
    refresh:SetScript("OnClick", function() Load() end)
    local more = K.Button(frame, "More", "ghost")
    more:SetHeight(28)
    more:Fit(56)
    more:SetPoint("RIGHT", refresh, "LEFT", -6, 0)
    more:SetScript("OnClick", function(self)
        if entry then K.ItemMenu(self, MenuItem()) end
    end)
    B.icon = frame:CreateTexture(nil, "ARTWORK")
    B.icon:SetSize(24, 24)
    B.icon:SetPoint("LEFT", back, "RIGHT", 12, 0)
    B.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    -- Where the price stands: the usual one, and how far the lowest auction is from it.
    B.context = K.Text(frame, "note", P.muted, "RIGHT")
    B.context:SetPoint("RIGHT", more, "LEFT", -12, 0)
    B.title = K.Text(frame, "title", P.bright)
    B.title:SetPoint("LEFT", B.icon, "RIGHT", 10, 0)
    B.title:SetPoint("RIGHT", B.context, "LEFT", -12, 0)
    B.title:SetWordWrap(false)
    local headLine = K.Hairline(frame)
    headLine:SetPoint("TOPLEFT", 0, -36)
    headLine:SetPoint("TOPRIGHT", 0, -36)
    B.progress = K.Progress(frame)
    B.progress:SetPoint("TOPLEFT", 0, -35)
    B.progress:SetPoint("TOPRIGHT", 0, -35)
    local body = CreateFrame("Frame", nil, frame)
    body:SetPoint("TOPLEFT", 0, -44)
    body:SetPoint("BOTTOMRIGHT")
    B.body = body
    B.commodityView = BuildCommodities(body)
    B.itemView = BuildItems(body)
    B.commodityView:Hide()
    B.itemView:Hide()
    BuildCharts(body)
    B.loader = K.Loader(body)
    B.loader:SetPoint("CENTER")

    N.On("COMMODITY_PURCHASE_FAILED", function()
        B.last = nil
        Status("The purchase failed.")
        if frame:IsVisible() then Load() end
    end)
    N.On("COMMODITY_PURCHASE_SUCCEEDED", function()
        Status("Bought.")
        local job = B.last
        B.last = nil
        if job then
            boughtSome = true
            S.Shopping.NoteBought(job.itemID, job.quantity)
            K.Toast("Bought " .. FormatLargeNumber(job.quantity) .. " " .. job.name)
        end
        if not frame:IsVisible() then return end
        if job and entry and entry.itemKey.itemID == job.itemID then TakeBought(job.quantity) end
        -- Opened by Buy Next: back to the list for the next one.
        if job and byKey then return B.Close() end
        Load()
    end)
    local function reload() if frame:IsVisible() and entry then Load() end end
    N.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID)
        local last = B.lastItem
        if not (last and last.auctionID == auctionID) then return end
        B.lastItem = nil
        boughtSome = true
        if last.itemID then S.Shopping.NoteBought(last.itemID, last.quantity) end
        K.Toast("Bought " .. last.name)
        if byKey and frame:IsVisible() then return B.Close() end
        reload()
    end)
    N.On("ITEM_PURCHASED", reload)
    N.On("BID_ADDED", function()
        K.Toast("Bid placed")
        reload()
    end)
    N.On("AUCTION_CANCELED", reload)
    -- A new price can be today's point on the history chart.
    S.Prices.Listen("buy", function()
        if entry and frame:IsVisible() and B.history:IsShown() then FillHistory() end
    end)
    frame:Hide()
end

-- A price still being checked is for the item being left: it's dropped (see N.CancelPurchase).
local function DropPurchase()
    local job = B.job
    if job and job.ticker then job.ticker:Cancel() end
    N.CancelPurchase(job)
    B.job = nil
end

-- Opens the screen on a search result. back(boughtSome) runs when the player leaves it. key: Buy Next opened it, so
-- it closes again once something's been bought.
function B.Open(result, back, key)
    DropPurchase()
    entry, onBack, byKey = result, back, key
    B.buy:SetKey(S.db.profile.keyBuy)
    boughtSome, filled = false, false
    hoverRow, hoverIndex, selectedItem, lowestItemPrice = nil, nil, nil, nil
    totalListedQty, capOpen = 0, false
    LayoutCap()
    PaintSweepPreview(nil)
    listing = {}
    priceKey = S.ItemPage.KeyOf(result)
    usual = priceKey and (S.Prices.FMV(priceKey) or S.Prices.Usual(priceKey)) or nil
    depthMarks[1].x, depthMarks[2].y = nil, usual
    depthMarks[2].text = "Usual"
    B.isCommodity = result.isCommodity and true or false
    Status("")
    B.quantity:SetText(result.need or result.purchase or 1)
    B.limit:SetValue(0)
    B.context:SetText("")
    B.usualButton:SetDisabled(not usual)
    -- The last item's rows stay out of sight until this one's come.
    B.commodityView:Hide()
    B.itemView:Hide()
    B.chartBox:Hide()
    B.loader:Show()
    B.frame:Show()
    Load()
end

function B.Close()
    DropPurchase()
    N.CancelListings(request)
    request = nil
    entry = nil
    B.frame:Hide()
    local back, some = onBack, boughtSome
    onBack = nil
    if back then back(some) end
end

function B.IsOpen() return B.frame ~= nil and B.frame:IsShown() end

-- Settings changed: the charts come and go.
function B.Apply()
    if entry and B.chartBox then ShowCharts() end
end

-- The auction house closed: the next visit starts on the Shopping tab's results, not this item.
function B.OnClosed()
    DropPurchase()
    N.CancelListings(request)
    request = nil
    entry, listing, onBack = nil, {}, nil
    hoverRow, hoverIndex, selectedItem, lowestItemPrice = nil, nil, nil, nil
    B.last, B.lastItem = nil, nil
    B.loader:Hide()
    B.progress:SetProgress(nil)
    B.frame:Hide()
    if S.Shopping.searchPane then S.Shopping.searchPane:Show() end
end
