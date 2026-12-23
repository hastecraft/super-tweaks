-- Post Scan, the Selling tab's batch view:
-- Looks up every sellable bag item (highest estimated value first) through Net.lua's queue, prices each with
-- Rules.Evaluate (item rule, then group rule, then the preset), and lists the rows as they are priced, so the post
-- key works from the first ready row.
--
-- Posting:
--   * The post key calls PostCommodity / PostItem inside the button's click handler, never from a timer.
--   * While a post waits for the server's answer (AUCTION_HOUSE_AUCTION_CREATED / POST_ERROR / MULTISELL), the
--     button shows "Posting..." and ignores further presses.
--   * A failed row stays in the queue with the reason the server or the checks gave.
--   * Between posts, the next ready row is looked at again when its price is a minute old.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local PS = {}
S.PostScan = PS

local W = ns.Widgets
local K = S.Kit
local N = S.Net
local R = S.Rules
local AH = C_AuctionHouse
local IsSecret = ns.IsSecret

local floor, max, min = math.floor, math.max, math.min
local AH_NET = S.AH_NET
local POST_TIMEOUT = 15
-- A post the game asks you to confirm waits on you, not on the server; this only catches a popup that never answers.
local CONFIRM_TIMEOUT = 120
local STALE_AFTER = 60
-- Past this, a row's price is too old to post without looking again: the book has had time to move.
local PRICE_OLD = 300

local P
local view = {}
local rows = {}           -- all bag items discovered for this scan
local scanQueue = {}      -- items still waiting for their live order book
local scanIdx = 0         -- current index in scanQueue
local activeReq           -- active N.Listings request
local scanning = false
-- A Post Scan ran to its end at this auction house visit: showing the view again doesn't start another by itself.
local scannedVisit = false
local scanDoneCount = 0
local scanToken = 0       -- increments on each Start/Stop to invalidate stale timers/callbacks
local ITEM_TIMEOUT = 6    -- seconds before an unanswered item is given up on
local inFlight            -- currently posting row { row, deadline, state }
local postedCount = 0
local postedTotal = 0
local filterAction = "all"
local selectedRow
local presetKey
-- An item the game hasn't loaded yet reads as not sellable, as gear and recipes do soon after you log in. Those are
-- asked for, and the bags read once they're here or LOAD_WAIT seconds have passed, looking every LOAD_STEP. unread:
-- how many never came; excludedKeys: the items kept out of the queue, held over from the last scan's rows.
local LOAD_WAIT, LOAD_STEP = 4, 0.2
local unread = 0
local excludedKeys

local ACTION_ORDER = { SNIPE_BAIT = 1, POST = 2, HOLD = 3, VENDOR = 4, DISENCHANT = 5, CAPPED = 6, SKIP = 7, SCANNING = 8, DONE = 9 }
local ACTION_LABEL = {
    POST = "Post",
    SNIPE_BAIT = "Buy, then post",
    HOLD = "Don't post",
    VENDOR = "Vendor",
    DISENCHANT = "Disenchant",
    CAPPED = "At your limit",
    SKIP = "Skip",
    SCANNING = "Scanning",
    DONE = "Posted",
}
local PILLS = {
    { "all", "All" },
    { "ready", "Ready to post" },
    { "hold", "Not posting" },
    { "done", "Posted" },
}

local function Status(text) S.Window.Status(text) end

---------------------------------------------------------------------------
-- The bag items to post, highest estimated value first so the most valuable are ready first.
---------------------------------------------------------------------------
-- The bags walked: the backpack to the last bag, and the reagent bag where the game has one.
local LAST_BAG = (NUM_BAG_SLOTS or 4) + ((Enum.BagIndex and Enum.BagIndex.ReagentBag) and 1 or 0)

local function IsDamaged(bag, slot)
    local now, most = C_Container.GetContainerItemDurability(bag, slot)
    if IsSecret(now) or IsSecret(most) or type(now) ~= "number" or type(most) ~= "number" then return false end
    return most > 0 and now < most
end

local function PriceKeyOf(link, itemKey, itemID)
    if itemKey and itemKey.battlePetSpeciesID and itemKey.battlePetSpeciesID ~= 0 then
        return "p:" .. itemKey.battlePetSpeciesID
    end
    return (link and S.Prices.KeyForLink(link)) or itemID
end

-- One location, moved from slot to slot, so a walk of the bags makes no table per slot.
local slotLoc

-- Calls each(bag, slot, info, location) for every item in the bags that can go up for auction, until it returns
-- true. skip(info, bag, slot) leaves an item out before the game is asked about it. location is the same table for
-- every slot: an item that keeps its place takes one of its own (ItemLocation:CreateFromBagAndSlot).
local function EachSellable(skip, each)
    slotLoc = slotLoc or ItemLocation:CreateEmpty()
    for bag = 0, LAST_BAG do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and info.hyperlink and not skip(info, bag, slot) then
                slotLoc:SetBagAndSlot(bag, slot)
                if C_Item.DoesItemExist(slotLoc) and AH.IsSellItemValid(slotLoc, false)
                    and each(bag, slot, info, slotLoc) then
                    return
                end
            end
        end
    end
end

-- How many of the items in the bags the game hasn't loaded; ask: request them too.
local function CountUnloaded(ask)
    slotLoc = slotLoc or ItemLocation:CreateEmpty()
    local count = 0
    for bag = 0, LAST_BAG do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            if C_Container.GetContainerItemInfo(bag, slot) then
                slotLoc:SetBagAndSlot(bag, slot)
                if C_Item.DoesItemExist(slotLoc) and not C_Item.IsItemDataCached(slotLoc) then
                    count = count + 1
                    if ask then C_Item.RequestLoadItemData(slotLoc) end
                end
            end
        end
    end
    return count
end

local function BoundOrDamaged(info, bag, slot) return info.isBound or IsDamaged(bag, slot) end
local function Never() return false end

local function GatherBagItems()
    local byKey, list = {}, {}
    local commodityEnum = Enum.ItemCommodityStatus and Enum.ItemCommodityStatus.Commodity or 2
    local unknownEnum = Enum.ItemCommodityStatus and Enum.ItemCommodityStatus.Unknown or 0
    local function Add(bag, slot, info, loc, damaged)
        local itemKey = AH.GetItemKeyFromItem(loc)
        if not itemKey then return end
        local ks = N.KeyString(itemKey)
        local existing = byKey[ks]
        if existing then
            -- A damaged one beside a sound one says nothing: the row is for what can be posted.
            if existing.damaged or not damaged then existing.count = existing.count + (info.stackCount or 1) end
            return
        end
        local name, _, quality, ilvl, _, _, _, _, _, icon, vendor, classID = C_Item.GetItemInfo(info.hyperlink)
        local pKey = PriceKeyOf(info.hyperlink, itemKey, info.itemID)
        local est = S.Prices.FMV(pKey) or S.Prices.Get(pKey) or vendor or 0
        local status = AH.GetItemCommodityStatus(loc)
        local entry = {
            key = ks,
            itemKey = itemKey,
            itemID = info.itemID,
            priceKey = pKey,
            link = info.hyperlink,
            name = name or ("Item " .. tostring(info.itemID)),
            quality = quality or info.quality or 1,
            level = ilvl or itemKey.itemLevel or 0,
            icon = icon or info.iconFileID,
            classID = classID,
            bag = bag,
            slot = slot,
            location = ItemLocation:CreateFromBagAndSlot(bag, slot),
            count = info.stackCount or 1,
            commodity = status == commodityEnum,
            -- Kept so a status the game hasn't worked out yet isn't passed on as "not a material", which would
            -- search for it the wrong way (see ScanNext).
            commodityKnown = status ~= nil and status ~= unknownEnum,
            estUnit = est,
            action = "SCANNING",
            reason = "Waiting...",
            enabled = true,
            damaged = damaged,
        }
        byKey[ks] = entry
        list[#list + 1] = entry
    end
    -- Locked items are on their way somewhere. Damaged gear can't be sold until it's repaired: it's listed after the
    -- rest, saying so.
    local worn
    EachSellable(function(info, bag, slot)
        if info.isLocked then return true end
        if not IsDamaged(bag, slot) then return false end
        if not info.isBound then
            worn = worn or {}
            worn[#worn + 1] = { bag = bag, slot = slot, info = info }
        end
        return true
    end, Add)
    for i = 1, worn and #worn or 0 do
        local w = worn[i]
        Add(w.bag, w.slot, w.info, ItemLocation:CreateFromBagAndSlot(w.bag, w.slot), true)
    end

    -- Compute post quantities (respecting keep-in-bags and keep-on-sale caps) and sort highest value first.
    for i = 1, #list do
        local item = list[i]
        local maxAvail = not item.damaged and AH.GetAvailablePostCount(item.location) or item.count
        item.max = maxAvail
        -- The item's own rules, read the way the Selling tab reads them: its floor, and the number to keep on sale.
        S.Selling.ReadRules(item)
        local ownRule = R.For(item)
        local keepBags = ownRule and ownRule.keep or 0
        local postQty = max(0, maxAvail - keepBags)
        local onSale = S.Owned.Count(item.itemID)
        local cap = ownRule and ownRule.cap
        if cap then
            postQty = max(0, min(postQty, cap - onSale))
        end
        -- "Keep on sale", set for this item on the Selling tab, holds a batch to the same number it would.
        if item.keep then
            postQty = max(0, min(postQty, item.keep - onSale))
        end
        if postQty <= 0 then
            item.action = "CAPPED"
            -- Which limit actually took it to nothing, rather than whichever is set.
            if keepBags > 0 and maxAvail - keepBags <= 0 then
                item.reason = "Kept in bags (" .. keepBags .. ")"
            elseif cap and onSale >= cap then
                item.reason = "Already " .. onSale .. "/" .. cap .. " on sale"
            elseif item.keep and onSale >= item.keep then
                item.reason = "Already " .. onSale .. "/" .. item.keep .. " on sale"
            else
                item.reason = "Nothing left to post"
            end
            item.enabled = false
        elseif item.damaged then
            item.action, item.enabled, item.reason = "HOLD", false, "Damaged. Repair it to sell it."
        end
        item.postQty = postQty
        item.estTotal = item.estUnit * max(1, postQty)
    end

    table.sort(list, function(a, b)
        if a.estTotal ~= b.estTotal then return a.estTotal > b.estTotal end
        return a.name < b.name
    end)
    return list
end

-- The Desk's appraisal of the bags, kept until the bags or the saved prices change.
local appraised, appraisedEst, appraisedPriced, appraisedTotal = false, 0, 0, 0
local appraisedSeen = {}

local function Appraise(_, _, info)
    local id = info.itemID
    if not id then return end
    local first = not appraisedSeen[id]
    if first then
        appraisedSeen[id] = true
        appraisedTotal = appraisedTotal + 1
    end
    local pKey = S.Prices.KeyForLink(info.hyperlink) or id
    local unit = S.Prices.FMV(pKey) or S.Prices.Get(pKey)
    if unit and unit > 0 then
        if first then appraisedPriced = appraisedPriced + 1 end
        appraisedEst = appraisedEst + unit * (info.stackCount or 1)
    end
end

-- What the bags would fetch, for the Desk, from saved prices only: no auction house queries.
function PS.AppraiseBags()
    if not appraised then
        appraised = true
        appraisedEst, appraisedPriced, appraisedTotal = 0, 0, 0
        wipe(appraisedSeen)
        EachSellable(BoundOrDamaged, Appraise)
    end
    return appraisedEst, appraisedPriced, appraisedTotal
end

-- The bags changed, or the prices did, or the Desk is shown again after the bags may have changed away from it.
function PS.ForgetAppraisal() appraised = false end
N.On("BAG_UPDATE_DELAYED", PS.ForgetAppraisal)
S.Prices.Listen("postScan", PS.ForgetAppraisal)

---------------------------------------------------------------------------
-- Queue Helpers & UI Refresh
---------------------------------------------------------------------------
-- A row the game refused, or whose answer never came, waits for you: posting it again on the next press could put up
-- a second auction for one the server did take (Post Scan can't tell those apart).
local function IsReady(r)
    return r and r.enabled and not r.posted and not r.failed
        and (r.action == "POST" or r.action == "SNIPE_BAIT") and r.price and r.price > 0 and r.postQty > 0
end

local function NextReady()
    for i = 1, #rows do
        if IsReady(rows[i]) then return rows[i] end
    end
    return nil
end

local function FilteredRows()
    local out = {}
    for i = 1, #rows do
        local r = rows[i]
        local include = filterAction == "all"
            or (filterAction == "ready" and IsReady(r))
            or (filterAction == "hold" and (r.action == "HOLD" or r.action == "VENDOR" or r.action == "DISENCHANT" or r.action == "CAPPED" or r.action == "SKIP"))
            or (filterAction == "done" and r.posted)
        if include then out[#out + 1] = r end
    end
    return out
end

local function RefreshUI(keepScroll)
    if not (view.frame and view.frame:IsVisible()) then return end
    local readyCount, holdCount, projectedNet, projectedDep = 0, 0, 0, 0
    for i = 1, #rows do
        local r = rows[i]
        if IsReady(r) then
            readyCount = readyCount + 1
            projectedNet = projectedNet + floor((r.price or 0) * r.postQty * AH_NET)
            projectedDep = projectedDep + (r.deposit or 0)
        elseif r.action == "HOLD" or r.action == "VENDOR" or r.action == "DISENCHANT" or r.action == "CAPPED" or r.action == "SKIP" then
            holdCount = holdCount + 1
        end
    end

    if view.table then
        view.table:SetEntries(FilteredRows(), keepScroll)
    end
    if view.scanBtn then
        view.scanBtn:SetText(scanning and "Stop" or "Post Scan")
        view.scanBtn:SetStyle(nil)
        view.scanBtn:SetDisabled(not S.Window.IsLive())
    end
    local nxt = NextReady()
    if view.postBtn then
        if inFlight then
            view.postBtn:SetText("Posting...")
            view.postBtn:SetDisabled(true)
        elseif nxt then
            view.postBtn:SetText("Post Next (" .. readyCount .. ")")
            view.postBtn:SetKey(S.db.profile.keyPost)
            view.postBtn:Fit(130)
            view.postBtn:SetDisabled(not S.Window.IsLive())
        else
            view.postBtn:SetText(scanning and "Scanning..." or "Post Next")
            view.postBtn:SetKey(S.db.profile.keyPost)
            view.postBtn:Fit(115)
            view.postBtn:SetDisabled(true)
        end
    end
    if view.skipBtn then
        view.skipBtn:SetKey(S.db.profile.keySkip)
        view.skipBtn:SetDisabled(inFlight ~= nil or nxt == nil)
    end
    if view.progress then
        if scanning and #scanQueue > 0 then
            view.progress:SetProgress(max(0.04, scanDoneCount / #scanQueue))
        else
            view.progress:SetProgress(nil)
        end
    end
    if view.kpiReady then
        view.kpiReady:SetAccent(P.accent)
        S.Anim.RollInt(view.kpiReady.value, readyCount)
        view.kpiReady:SetNote(scanning and ("Scanned " .. scanDoneCount .. " of " .. #scanQueue)
            or holdCount > 0 and (holdCount .. " not posting") or "")
    end
    if view.kpiProjected then
        view.kpiProjected:SetAccent(projectedNet > 0 and K.GAIN or nil)
        S.Anim.RollMoney(view.kpiProjected.value, projectedNet)
        view.kpiProjected:SetNote(projectedDep > 0 and ("Deposit " .. K.Money(projectedDep)) or "After the 5% cut")
    end
    if view.kpiPosted then
        view.kpiPosted:SetAccent(postedTotal > 0 and K.GAIN or nil)
        S.Anim.RollMoney(view.kpiPosted.value, postedTotal)
        view.kpiPosted:SetNote(postedCount .. K.Plural(postedCount, " auction posted", " auctions posted"))
    end
    PS.BindKeys()
end

---------------------------------------------------------------------------
-- The scan: one item at a time through Net.Listings, each row ready as soon as it is priced.
---------------------------------------------------------------------------
local ScanNext

-- Which of the listings are the same item as yours. A listing of something that isn't equipment carries no item
-- level (the Selling tab reads 0 as "any level" too), so comparing it with the item's own level would throw away
-- every listing and price the item as if nobody were selling it.
local function Matches(item, row)
    if item.commodity then return true end
    local mode = S.db.profile.matchMode or "nameLevel"
    if mode == "idLevel" or mode == "nameLevel" then
        if row.level and row.level > 0 and item.level and item.level > 0 and row.level ~= item.level then
            return false
        end
    end
    return true
end

local function SameItem(item)
    return function(row) return Matches(item, row) end
end

-- The game couldn't say yet whether an item is a material when the bags were read: its listings do.
local function LearnKind(item, isCommodity, failed)
    if item.commodityKnown or failed then return end
    item.commodity, item.commodityKnown = isCommodity, true
end

-- The row a look is out for, so a stop can tell it nothing is coming.
local rechecking

local function EvaluateRow(item, entries, final)
    -- The same rules the Selling tab posts one item by: the least you'll post it for, how many stay on sale, and when
    -- to stop after expiries. Without this a batch would post under your own floor.
    S.Selling.ReadRules(item)
    -- The length the post will really use, taken before the price is worked out so the deposit shown, the one the
    -- bait profit is worked out against and the one saved to your history are all the length that gets paid for.
    local length = R.Duration(item, presetKey)
    local dep = 0
    if item.location and item.location:IsValid() and C_Item.DoesItemExist(item.location) then
        if item.commodity then
            dep = AH.CalculateCommodityDeposit(item.itemID, length, item.postQty) or 0
        else
            dep = AH.CalculateItemDeposit(item.location, length, item.postQty) or 0
        end
    end
    item.deposit = dep
    local dec = R.Evaluate(item, entries, final, SameItem(item), presetKey, dep)
    item.decision = dec
    item.action = dec.action
    item.price = dec.price
    item.duration = dec.duration or S.db.profile.duration or 2
    item.reason = dec.reason
    item.source = dec.source
    item.book = dec.book
    item.metrics = dec.metrics
    item.bucket = dec.bucket
    item.preset = dec.preset
    item.scannedAt = GetTime()
    -- Not one you took out of the queue yourself: its price is worked out like any other, but it stays out until
    -- you put it back (a row can be excluded while it is still being scanned).
    if (dec.action == "POST" or dec.action == "SNIPE_BAIT") and not item.excluded then
        item.enabled = true
    end
end

-- A row whose look never came back with prices: it holds no price, so it says why rather than sitting at
-- "Checking the auction house again..." until a whole rescan.
local function Unanswered(row, why)
    if not row or row.action ~= "SCANNING" then return end
    row.action, row.enabled, row.reason = "SKIP", false, why
    RefreshUI(true)
end

-- Prices the row off the live book again. Used between posts, and before a press on a price old enough that the
-- market has moved under it.
local function Recheck(row)
    if not row or scanning or activeReq or inFlight then return false end
    rechecking = row
    local known = row.commodityKnown and (row.commodity and true or false) or nil
    activeReq = N.Listings(row.itemKey, known ~= nil and { commodity = known } or nil, function(entries, isCommodity, final, failed)
        if not final then return end
        activeReq, rechecking = nil, nil
        LearnKind(row, isCommodity, failed)
        -- A re-check that found nothing says nothing: pricing the row as if the item were unlisted would drop it
        -- to the usual price. One that answers after the row was posted must not make it ready again either.
        if failed then return Unanswered(row, "No reply. Put it back in the queue to look again.") end
        -- A post of this very row, not of any row: another row posting while this look came back says nothing
        -- about this one, and throwing the answer away would skip a row that is fine.
        if row.posted or row.failed or (inFlight and inFlight.item == row) or not row.enabled then
            return Unanswered(row, "Changed while its price was checked. Put it back in the queue to look again.")
        end
        EvaluateRow(row, entries, true)
        RefreshUI(true)
    end)
    return true
end

ScanNext = function()
    if not scanning then return end
    scanIdx = scanIdx + 1
    if scanIdx > #scanQueue then
        scanning = false
        scannedVisit = true
        activeReq = nil
        Status("Post Scan finished: " .. scanDoneCount .. K.Plural(scanDoneCount, " item priced.", " items priced.")
            .. (unread > 0 and (" " .. unread .. " didn't load: scan again for those.") or ""))
        RefreshUI(true)
        -- A row the press refused for being old was promised another look once the scan was done. This is done.
        local waiting = NextReady()
        if waiting and waiting.scannedAt and (GetTime() - waiting.scannedAt) > PRICE_OLD then Recheck(waiting) end
        return
    end
    local item = scanQueue[scanIdx]
    local myToken = scanToken
    local myIdx = scanIdx
    item.reason = "Reading the listings..."
    Status("Post Scan (" .. scanIdx .. "/" .. #scanQueue .. "): " .. item.name)
    RefreshUI(true)

    local settled = false
    local req
    local spoke = GetTime()
    local function advance(entries, final, failed)
        if settled or not scanning or scanToken ~= myToken or scanIdx ~= myIdx then return end
        settled = true
        -- Also when the watchdog gave up on it: a request left behind goes back in line and is sent again, which
        -- holds up every item after it.
        if (not final or failed) and req then N.CancelListings(req) end
        if activeReq == req then activeReq = nil end
        if failed and (not entries or #entries == 0) then
            -- Nothing came back, so nothing is known about what the item is going for. Pricing the row now would
            -- price it as if nobody were selling it, and the batch would post at your usual price into a market
            -- it never saw: the row waits for a scan that answers instead.
            EvaluateRow(item, {}, true)
            item.action, item.enabled = "SKIP", false
            item.reason = "No reply. Scan again to price it."
        else
            EvaluateRow(item, entries or {}, true)
        end
        scanDoneCount = scanDoneCount + 1
        RefreshUI(true)
        C_Timer.After(0, ScanNext)
    end

    -- Ask with the bag item's exact itemKey (the same query Auctions uses) rather than a level-0 sell search, which
    -- can miss gear listings on WoW Forever.
    local known
    if item.commodityKnown then known = item.commodity and true or false end
    req = N.Listings(item.itemKey, known ~= nil and { commodity = known } or nil, function(entries, isCommodity, final, failed)
        if settled or not scanning or scanToken ~= myToken then return end
        spoke = GetTime()
        LearnKind(item, isCommodity, failed)
        -- First page is sorted cheapest-first: enough to compute shelf, bait, floor, vendor, and DE immediately.
        if final or failed then
            advance(entries, final, failed)
        elseif entries and #entries > 0 then
            -- A page with none of your item on it says nothing about its price: for gear the search answers with
            -- every item level, so the cheapest page can be all of someone else's. Wait for one that has it, and that
            -- your rules don't pass over.
            local rule = item.rule
            for i = 1, #entries do
                if Matches(item, entries[i]) and not (rule and R.PassesOver(rule, entries[i], item.floor)) then
                    return advance(entries, final, failed)
                end
            end
        end
    end)
    activeReq = req

    -- Per-item watchdog so a silent empty server reply never freezes the scan for 20s. It measures silence, not the
    -- whole wait: a gear search answers with every item level of it, page after page, and giving up on one that is
    -- still arriving would leave the row unpriced for no reason. Net's own deadline still bounds the lot.
    local function Silent()
        if settled or not scanning or scanToken ~= myToken or scanIdx ~= myIdx then return end
        local quiet = GetTime() - spoke
        if quiet < ITEM_TIMEOUT then return C_Timer.After(ITEM_TIMEOUT - quiet, Silent) end
        advance({}, true, true)
    end
    C_Timer.After(ITEM_TIMEOUT, Silent)
end

function PS.Stop()
    scanning = false
    scanToken = scanToken + 1
    if activeReq then N.CancelListings(activeReq); activeReq = nil end
    -- The look a row was waiting on is cancelled with it: nothing will answer, and the row says so.
    if rechecking then
        Unanswered(rechecking, "Stopped. Put it back in the queue to look again.")
        rechecking = nil
    end
    RefreshUI(true)
end

-- The bags read into rows and the scan of them begun, once what they hold has loaded (see LOAD_WAIT). Bags with items
-- in them and none to sell are looked at again too: the game may not be ready to say.
local function Begin(token, giveUp)
    if not scanning or token ~= scanToken then return end
    unread = CountUnloaded()
    local found = unread == 0 and GatherBagItems()
    if GetTime() < giveUp and not (found and #found > 0) then
        return C_Timer.After(LOAD_STEP, function() Begin(token, giveUp) end)
    end
    rows = found or GatherBagItems()
    for i = 1, excludedKeys and #rows or 0 do
        if excludedKeys[rows[i].key] then rows[i].excluded, rows[i].enabled = true, false end
    end
    excludedKeys = nil
    for i = 1, #rows do
        if rows[i].action == "SCANNING" and rows[i].postQty > 0 then
            scanQueue[#scanQueue + 1] = rows[i]
        end
    end
    if #scanQueue == 0 then
        scanning = false
        Status(#rows == 0 and "No sellable items found in bags." or "Nothing to scan: every item is at your limit or needs repair.")
        return RefreshUI(false)
    end
    Status("Post Scan started: " .. #scanQueue .. " items, highest value first.")
    RefreshUI(false)
    ScanNext()
end

function PS.Start(preset)
    if not S.Window.IsLive() then
        return Status("Open the auction house to run a Post Scan.")
    end
    -- Rebuilding the rows under a post still landing would finish it on an item no longer listed, and offer that
    -- item again at a quantity worked out without the auctions on their way.
    if inFlight then return Status("Wait for the post to finish.") end
    PS.Stop()
    scanToken = scanToken + 1
    presetKey = preset or S.db.profile.sellPreset or "fair"
    S.db.profile.sellPreset = presetKey
    -- The pill shows what the scan is really using: a profile switch changes the setting under both of them.
    if view.presets then view.presets:Choose(presetKey) end
    postedCount, postedTotal = 0, 0
    -- Items you took out of the queue stay out across a rescan: a new preset is no reason to offer them again.
    for i = 1, #rows do
        if rows[i].excluded then
            excludedKeys = excludedKeys or {}
            excludedKeys[rows[i].key] = true
        end
    end
    rows = {}
    wipe(scanQueue)
    scanIdx, scanDoneCount = 0, 0
    scanning = true
    CountUnloaded(true)
    Status("Reading your bags...")
    RefreshUI(false)
    Begin(scanToken, GetTime() + LOAD_WAIT)
end

---------------------------------------------------------------------------
-- Posting: one press of the post key, one post, sent inside the press.
---------------------------------------------------------------------------
-- What this batch has posted of an item since the game last told us what is on sale. The game's own count lags a
-- post by a second or more, so the cap would be read as if nothing had gone up yet.
local postedSince, postedSeen = {}, nil
local function PostedSince(itemID)
    local seen = S.Owned.Seen()
    if seen ~= postedSeen then
        wipe(postedSince)
        postedSeen = seen
    end
    return postedSince[itemID] or 0
end

local function FinishInFlight(ok, errMsg)
    local job = inFlight
    if not job then return end
    inFlight = nil
    -- The Selling tab refuses to post while this one is, and says so: that line is stale the moment this ends.
    S.Selling.BatchDone()
    local item = job.item
    if ok then
        item.posted = true
        item.action = "DONE"
        item.reason = "Posted at " .. K.Money(job.price)
        postedCount = postedCount + 1
        postedTotal = postedTotal + floor(job.price * job.qty * AH_NET)
        S.Prices.RecordPosted(item.priceKey, job.price)
        -- The deposit was worked out for the whole post: one the game only partly made paid its share of it.
        local deposit = job.deposit or 0
        if job.asked and job.asked > 0 and job.qty < job.asked then
            deposit = floor(deposit * job.qty / job.asked)
        end
        S.History.AddPosted(item.name, item.itemID, job.qty, deposit)
        if view.kpiPosted then S.Anim.Flash(view.kpiPosted, K.GAIN, 0.20, 0.22) end
        postedSince[item.itemID] = PostedSince(item.itemID) + (job.qty or 0)
        Status("Posted " .. item.name .. " x" .. job.qty .. " @ " .. K.Money(job.price))
    else
        -- Failure stays in queue with explicit reason; never silently dropped.
        item.reason = errMsg or "Post failed. Scan again to retry."
        item.failed = true
        Status(item.reason)
    end
    RefreshUI(true)
    -- Lookahead: if next ready row is stale (>60s) and idle, silently re-verify it.
    local nxt = NextReady()
    if nxt and nxt.scannedAt and (GetTime() - nxt.scannedAt > STALE_AFTER) then Recheck(nxt) end
end

local function RefreshLocation(item)
    if item.location and item.location:IsValid() and C_Item.DoesItemExist(item.location) then
        local k = AH.GetItemKeyFromItem(item.location)
        if k and N.KeyString(k) == item.key then return item.location end
    end
    local found
    EachSellable(Never, function(bag, slot, _, loc)
        local k = AH.GetItemKeyFromItem(loc)
        if k and N.KeyString(k) == item.key then
            found = ItemLocation:CreateFromBagAndSlot(bag, slot)
            item.bag, item.slot, item.location = bag, slot, found
            return true
        end
    end)
    return found
end

-- The game's own warning puts a dialog over its window. Saying yes to it posts and clears the pane's pending post
-- (Blizzard's ConfirmPost calls ClearPost before the dialog hides), so the job is left to the auction it creates.
-- Saying no leaves the pending post where it is: nothing was sent, and the row is let go (the Selling tab reads the
-- same two cases, PopupClosed).
local popupWatched
local function WatchPopup()
    local game = AuctionHouseFrame
    if popupWatched or not (game and game.SetDialogOverlayShown) then return end
    popupWatched = true
    hooksecurefunc(game, "SetDialogOverlayShown", function(_, shown)
        local job = inFlight
        if not job then return end
        -- The warning can show while the post is still being sent, before the job knows it is waiting on one, so the
        -- dialog is noted whatever the job's state (the Selling tab does the same).
        if shown then job.popupShown = true; return end
        if not (job.popupShown and job.confirming) then return end
        local sell = job.item and job.item.commodity and game.CommoditiesSellFrame or game.ItemSellFrame
        if sell and sell.pendingPost then
            -- The game keeps a declined post waiting, and its own warning answers the commodities pane first: a later
            -- yes for some other item would send this one at the price you turned down.
            if sell.ClearPost then sell:ClearPost() end
            FinishInFlight(false, "Post not confirmed")
        else
            -- Confirmed: the auction is on its way, so the job waits for the server like any other post, from now
            -- rather than from when the question went up (the watch above measures from job.started).
            job.confirming, job.started = nil, GetTime()
        end
    end)
end

-- A post in flight anywhere in the window: two at once would have the game's own events settle the wrong one, and
-- two materials waiting on its warning would leave only the second cached on the sell frame.
local function AnyPosting()
    return inFlight ~= nil or S.Selling.IsPosting()
end

-- Runs inside the click on HSTSuperAHBatchPost, or the post key bound to it.
function PS.PostNext()
    if inFlight or not S.Window.IsLive() then return end
    if AnyPosting() then return Status("Single Item is posting. Wait for it to finish.") end
    local item = NextReady()
    if not item then return end
    -- A price from long enough ago that the market has moved under it is never posted: the press checks instead, and
    -- the next one posts what came back. When the check can't start (a scan is on, or one is already out), the press
    -- still refuses: posting the old price is the thing this is here to stop.
    if item.scannedAt and (GetTime() - item.scannedAt) > PRICE_OLD then
        if Recheck(item) then return Status("That price is a few minutes old. Checking it again.") end
        return Status(scanning and "That price is a few minutes old. Checking it when the scan is done."
            or "That price is a few minutes old, and one look is already out. Press again in a moment.")
    end
    local loc = RefreshLocation(item)
    if not loc then
        item.action = "SKIP"
        item.enabled = false
        item.reason = "Item moved or missing from bags"
        RefreshUI(true)
        return
    end
    local price = item.price
    -- What to keep is worked out again from what is in the bags and on sale now, not from the scan: selling or
    -- using some in between would otherwise post the ones you said to keep, and two rows of one item would each
    -- post up to the cap.
    local ownRule = R.For(item)
    local keepBags = (ownRule and ownRule.keep) or 0
    local qty = min(item.postQty, max(0, (AH.GetAvailablePostCount(loc) or item.postQty) - keepBags))
    local cap = ownRule and ownRule.cap
    if item.keep and (not cap or item.keep < cap) then cap = item.keep end
    local capped, onSale = false, 0
    if cap then
        -- What the game has told us is on sale, plus what this batch has put up since: the game's list is read a
        -- second or more after a post, so without this two rows of one item each fill the cap on their own.
        onSale = S.Owned.Count(item.itemID) + PostedSince(item.itemID)
        capped = cap - onSale < qty
        qty = max(0, min(qty, cap - onSale))
    end
    if not price or price <= 0 or qty <= 0 then
        item.action = "SKIP"
        item.enabled = false
        item.reason = (not price or price <= 0) and "Invalid price or quantity"
            or capped and ("Already " .. onSale .. "/" .. cap .. " on sale")
            or keepBags > 0 and ("Kept in bags (" .. keepBags .. ")")
            or "None of it left in your bags"
        RefreshUI(true)
        return
    end
    -- Re-verify commodity status at post time (guards against Enum.ItemCommodityStatus.Unknown at scan time).
    local status = AH.GetItemCommodityStatus(loc)
    local unknownStatus = Enum.ItemCommodityStatus and Enum.ItemCommodityStatus.Unknown or 0
    local commodityStatus = Enum.ItemCommodityStatus and Enum.ItemCommodityStatus.Commodity or 2
    if status == unknownStatus then
        -- Nothing was sent, so the row stays ready: pressing again once the game has the item posts it.
        item.reason = "Item data still loading. Press Space again."
        RefreshUI(true)
        return
    end
    item.commodity = status == commodityStatus

    local dur = item.duration or S.db.profile.duration or 2
    -- The deposit was worked out for item.postQty, so that is what a partial is measured against.
    local job = { item = item, price = price, qty = qty, asked = item.postQty or qty,
        deposit = item.deposit or 0, started = GetTime() }
    -- Set before the post is sent, so the Selling tab's hook on the game's own PostItem knows this one is ours and
    -- doesn't write it to the history a second time (Selling.lua's SentOutside).
    inFlight = job
    -- The game can show its warning while the post is still being sent, so the watch is in place first.
    WatchPopup()
    RefreshUI(true)

    -- Armed before the post is sent, so a call that raises still lets the row go. It re-arms itself: waiting on the
    -- game's warning takes longer than waiting on the server, and several auctions take as long as they take.
    local function Expire()
        if inFlight ~= job then return end
        -- Several auctions take as long as they take, but only while the game keeps saying so: each update pushes
        -- the deadline out, and silence for a whole timeout ends the job like any other.
        local limit = job.multi and POST_TIMEOUT or (job.confirming and CONFIRM_TIMEOUT or POST_TIMEOUT)
        local left = limit - (GetTime() - job.started)
        if left > 0 then return C_Timer.After(left, Expire) end
        if job.confirming then
            -- The warning is still up after two minutes: it goes away with the row, so a much later answer can't
            -- post at a price this view has already given up on. Hiding it runs the hook above, which lets the row
            -- go; the check after it only covers a dialog that was never there.
            StaticPopup_Hide("AUCTION_HOUSE_POST_WARNING")
            -- The game is still holding the post it was waiting on a yes for. Left there, the next warning you
            -- accept anywhere posts this one at this price instead of the one you were looking at.
            local game = AuctionHouseFrame
            local commodity = job.item and job.item.commodity
            local sellFrame = game and (commodity and game.CommoditiesSellFrame or game.ItemSellFrame)
            if sellFrame and sellFrame.pendingPost and sellFrame.ClearPost then sellFrame:ClearPost() end
            if inFlight == job then FinishInFlight(false, "Post not confirmed") end
        else
            job.qty = job.created or job.qty
            local made = (job.created or 0) > 0
            FinishInFlight(made, not made and "The server didn't answer. Scan again." or nil)
        end
    end
    C_Timer.After(POST_TIMEOUT, Expire)

    local needsConfirm
    if item.commodity then
        needsConfirm = AH.PostCommodity(loc, dur, qty, price)
        if needsConfirm and AuctionHouseFrame and AuctionHouseFrame.CommoditiesSellFrame then
            AuctionHouseFrame.CommoditiesSellFrame:CachePendingPost(loc, dur, qty, price)
        end
    else
        needsConfirm = AH.PostItem(loc, dur, qty, nil, price)
        if needsConfirm and AuctionHouseFrame and AuctionHouseFrame.ItemSellFrame then
            AuctionHouseFrame.ItemSellFrame:CachePendingPost(loc, dur, qty, nil, price)
        end
    end

    -- The game asked you to confirm: nothing is posted until you answer, so the row waits for the popup rather than
    -- for the server (the watch above ends it either way).
    job.confirming = needsConfirm and true or nil
end

-- Whether a post this view sent is still waiting for the game's answer (Selling.lua reads it, so a batch's posts
-- aren't written to the history twice).
function PS.IsPosting() return inFlight ~= nil end
function PS.IsScanning() return scanning end

function PS.SkipNext()
    if inFlight then return end
    local item = NextReady()
    if not item then return end
    item.enabled = false
    item.action = "SKIP"
    item.reason = "Skipped by user"
    RefreshUI(true)
end

N.On("AUCTION_HOUSE_AUCTION_CREATED", function(_, auctionID)
    if not inFlight then return end
    -- Only a post the preset priced is graded for it: a rule of your own carries no preset (Rules.Evaluate).
    if auctionID and inFlight.item and inFlight.item.preset then
        R.RecordOpenPost(auctionID, inFlight.item.preset, inFlight.item.bucket or 1)
    end
    -- Several copies of a piece of gear go up as one auction each: the job isn't done until the game says they all
    -- are (AUCTION_MULTISELL_UPDATE). Ending here would unlock the button while the rest were still being made.
    if inFlight.multi then return end
    FinishInFlight(true)
end)
N.On("AUCTION_MULTISELL_START", function()
    if inFlight then
        inFlight.multi, inFlight.created = true, 0
        inFlight.confirming, inFlight.started = nil, GetTime()
    end
end)
N.On("AUCTION_MULTISELL_UPDATE", function(_, created, total)
    local job = inFlight
    if not (job and job.multi) then return end
    -- Each one the game makes is a word from it, so the deadline is measured from the last one.
    job.created, job.started = created, GetTime()
    Status("Posting " .. (job.item and job.item.name or "") .. ", " .. created .. " of " .. total)
    if created >= (total or 0) then
        job.qty = created
        FinishInFlight(true)
    end
end)
N.On("AUCTION_HOUSE_POST_ERROR", function()
    if inFlight then FinishInFlight(false, "Auction house rejected post") end
end)
N.On("AUCTION_MULTISELL_FAILURE", function()
    if not inFlight then return end
    -- Some of them may have gone up: what the game made is what the history records.
    inFlight.qty = inFlight.created or 0
    local made = inFlight.qty > 0
    FinishInFlight(made, not made and "Multi-post failed" or nil)
end)
-- This error is also raised by bidding and buying, which say nothing about the post in flight (the Selling tab reads
-- it the same way). A post that really failed is still in flight a moment later.
local NOT_POST_ERRORS
do
    local E = Enum.AuctionHouseError
    NOT_POST_ERRORS = E and { [E.HigherBid or -1] = true, [E.BidIncrement or -1] = true, [E.BidOwn or -1] = true,
        [E.DoubleBid or -1] = true, [E.ItemHasQuote or -1] = true } or {}
end
N.On("AUCTION_HOUSE_SHOW_ERROR", function(_, err)
    local job = inFlight
    -- While the confirm popup is up nothing has been posted yet: an error now is about something else, and the
    -- confirm timeout already covers a popup that never resolves.
    if not job or job.confirming or (err ~= nil and NOT_POST_ERRORS[err]) then return end
    local madeBefore = job.created
    C_Timer.After(1.5, function()
        if inFlight ~= job or job.confirming then return end
        -- Several auctions take longer than a second and a half: one that is still being made hasn't failed.
        if job.multi and (job.created or 0) > (madeBefore or 0) then return end
        FinishInFlight(false, "Auction house error")
    end)
end)

---------------------------------------------------------------------------
-- Keybind Ownership (while Post Scan view is visible & live)
---------------------------------------------------------------------------
-- Keys can't be bound or cleared in combat: a view hidden during a fight, or by the auction house closing then, would
-- keep the post key bound. The bindings are put right once the fight ends.
local regenWait
local function AfterCombat()
    if not regenWait then
        regenWait = CreateFrame("Frame")
        regenWait:SetScript("OnEvent", function(self)
            self:UnregisterEvent("PLAYER_REGEN_ENABLED")
            PS.BindKeys()
        end)
    end
    regenWait:RegisterEvent("PLAYER_REGEN_ENABLED")
end

function PS.BindKeys()
    if not view.frame then return end
    if InCombatLockdown() then return AfterCombat() end
    ClearOverrideBindings(view.frame)
    if not (view.frame:IsVisible() and S.Window.IsLive()) then return end
    local keyPost = S.db.profile.keyPost
    if keyPost and keyPost ~= "" and NextReady() then
        SetOverrideBinding(view.frame, true, keyPost, "CLICK HSTSuperAHBatchPost:LeftButton")
    end
    local keySkip = S.db.profile.keySkip
    if keySkip and keySkip ~= "" and NextReady() then
        SetOverrideBinding(view.frame, true, keySkip, "CLICK HSTSuperAHBatchSkip:LeftButton")
    end
end

function PS.UnbindKeys()
    if not view.frame then return end
    if InCombatLockdown() then return AfterCombat() end
    ClearOverrideBindings(view.frame)
end

---------------------------------------------------------------------------
-- UI View
---------------------------------------------------------------------------
local function ActionColor(e)
    if e.failed then return K.LOSS end
    if e.action == "POST" then return K.GAIN end
    if e.action == "SNIPE_BAIT" then return P.accent end
    if e.action == "DONE" then return P.muted end
    if e.action == "VENDOR" or e.action == "DISENCHANT" then return P.warning end
    return P.muted
end

local function Build(parent)
    P = K.Palette()
    presetKey = S.db.profile.sellPreset or "fair"
    view.frame = parent

    -- Top toolbar: Preset selector, Post Scan, Skip and Post Next (Space), all at the 28-unit control height.
    local bar = CreateFrame("Frame", nil, parent)
    bar:SetPoint("TOPLEFT", 16, -12)
    bar:SetPoint("TOPRIGHT", -16, -12)
    bar:SetHeight(K.CONTROL_H)

    local presetItems = {}
    for i, key in ipairs(R.PRESET_ORDER) do
        presetItems[i] = { key, R.PRESETS[key].name }
    end
    view.presets = K.Pills(bar, presetItems, function(key)
        if key == presetKey then return end
        presetKey = key
        S.db.profile.sellPreset = key
        -- Rows priced under the preset you just left can't be posted under this one's name. A rescan prices them
        -- all again; while a post is in flight nothing can be rebuilt, so they wait for one instead.
        if #rows == 0 then return end
        if inFlight then PS.RulesChanged() else PS.Start(key) end
    end)
    view.presets:SetPoint("LEFT")
    view.presets:Choose(presetKey)
    for _, b in ipairs(view.presets.buttons) do
        local info = R.PRESETS[b.key]
        if info then
            b:HookScript("OnEnter", function(self) W.ShowTooltip(self, info.name .. ": " .. info.tag, info.desc) end)
            b:HookScript("OnLeave", function(self) W.HideTooltip(self) end)
        end
    end

    view.postBtn = K.Button(bar, "Post Next", "primary", "HSTSuperAHBatchPost")
    view.postBtn:SetHeight(K.CONTROL_H)
    view.postBtn:SetKey(S.db.profile.keyPost)
    view.postBtn:Fit(124)
    view.postBtn:SetPoint("RIGHT")
    view.postBtn:SetScript("OnClick", PS.PostNext)

    view.skipBtn = K.Button(bar, "Skip", nil, "HSTSuperAHBatchSkip")
    view.skipBtn:SetHeight(28)
    view.skipBtn:SetKey(S.db.profile.keySkip)
    view.skipBtn:Fit(60)
    view.skipBtn:SetPoint("RIGHT", view.postBtn, "LEFT", -8, 0)
    view.skipBtn:SetScript("OnClick", PS.SkipNext)

    view.scanBtn = K.Button(bar, "Post Scan", nil)
    view.scanBtn:SetHeight(28)
    K.ButtonAuto(view.scanBtn, {
        tipTitle = "Auto Post Scan",
        get = function() return S.db.profile.autoPostScan end,
        set = function(on)
            S.db.profile.autoPostScan = on
            ns.HST:RefreshSettings()
            if on then PS.AutoStart() end
        end,
        tip = function(on)
            return (on and "On" or "Off") .. ": scans your bags when the Sell tab opens on Post Scan, once a visit."
                .. " Click to turn it " .. (on and "off." or "on.")
        end,
    })
    view.scanBtn:Fit(96)
    S.Window.OnApply(function() view.scanBtn.auto:Refresh() end)
    view.scanBtn:SetPoint("RIGHT", view.skipBtn, "LEFT", -8, 0)
    view.scanBtn:SetScript("OnClick", function()
        -- No preset named: whatever the profile says, which is what the pill shows (a profile switch changes both).
        if scanning then PS.Stop() else PS.Start() end
    end)

    -- The totals: rows ready to post, what they'd fetch, and what this scan has posted.
    local kpiRow = CreateFrame("Frame", nil, parent)
    kpiRow:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -12)
    kpiRow:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -12)
    kpiRow:SetHeight(76)

    view.kpiReady = K.Card(kpiRow, "Ready to post", 180, 76)
    view.kpiReady:SetAccent(P.accent)
    view.kpiProjected = K.Card(kpiRow, "You get if they all sell", 180, 76)
    view.kpiPosted = K.Card(kpiRow, "Posted this scan", 180, 76)
    local kpis = { view.kpiReady, view.kpiProjected, view.kpiPosted }
    local function layoutKPIs(w)
        w = w or kpiRow:GetWidth() or 900
        if w <= 1 then w = 900 end
        local gap = 12
        local each = floor((w - gap * 2) / 3)
        for i, c in ipairs(kpis) do
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", (i - 1) * (each + gap), 0)
            c:SetSize(each, 76)
        end
    end
    kpiRow:SetScript("OnSizeChanged", function(_, w) layoutKPIs(w) end)
    layoutKPIs()

    -- A rule between the totals and the queue.
    local sep = K.Hairline(parent)
    sep:SetPoint("TOPLEFT", kpiRow, "BOTTOMLEFT", 0, -16)
    sep:SetPoint("TOPRIGHT", kpiRow, "BOTTOMRIGHT", 0, -16)

    -- The filter pills, the hint beside them and the progress bar.
    view.pills = K.Pills(parent, PILLS, function(k)
        filterAction = k
        RefreshUI(false)
    end)
    view.pills:SetPoint("TOPLEFT", sep, "BOTTOMLEFT", 0, -12)

    local hintLbl = K.Text(parent, "note", P.muted, "RIGHT")
    hintLbl:SetPoint("TOPLEFT", view.pills, "TOPRIGHT", 12, -7)
    hintLbl:SetPoint("TOPRIGHT", sep, "BOTTOMRIGHT", 0, -19)
    hintLbl:SetWordWrap(false)
    hintLbl:SetText("Click a row to see how its price was worked out")

    view.progress = K.Progress(parent)
    view.progress:SetPoint("TOPLEFT", sep, "BOTTOMLEFT", 0, -44)
    view.progress:SetPoint("TOPRIGHT", sep, "BOTTOMRIGHT", 0, -44)

    -- Action Queue Table
    view.table = K.Table(parent, {
        id = "postScan",
        accentRail = true,
        rollAt = function(e) return e.scannedAt end,
        empty = "Click Post Scan to price every item you can sell from your bags.",
        columns = {
            { key = "status", title = "Action", width = 104,
              text = function(e) return ACTION_LABEL[e.action] or e.action end,
              sort = function(e) return ACTION_ORDER[e.action] or 99 end,
              color = ActionColor },
            { key = "name", title = "Item", fill = 2,
              icon = function(e) return e.icon end,
              text = function(e)
                  if not e._coloredName then e._coloredName = K.QualityCode(e.quality) .. e.name .. "|r" end
                  return e._coloredName
              end,
              sort = function(e) return e.name end },
            { key = "qty", title = "Qty", width = 46, justify = "RIGHT", roll = "int",
              value = function(e) return e.action == "SCANNING" and 0 or e.postQty end,
              sort = function(e) return e.postQty or 0 end },
            { key = "price", title = "Price each", width = 120, justify = "RIGHT", roll = "money",
              money = function(e) return e.price end,
              sort = function(e) return e.price or 0 end,
              color = function(e) return IsReady(e) and P.bright or P.muted end },
            { key = "total", title = "You get", width = 124, justify = "RIGHT", roll = "money",
              money = function(e) return e.price and floor(e.price * e.postQty * AH_NET) or nil end,
              sort = function(e) return e.price and e.price * e.postQty or 0 end,
              color = function(e) return IsReady(e) and K.GAIN or P.muted end },
            { key = "vsFmv", title = "vs usual", width = 66, justify = "RIGHT", roll = "percent",
              percent = function(e)
                  local m = e.metrics
                  if not (m and m.valid and m.fmv and m.fmv > 0 and e.price) then return nil end
                  return (e.price - m.fmv) / m.fmv
              end,
              text = function(e)
                  local m = e.metrics
                  return (m and m.n and m.n > 0) and "Few sales" or ""
              end,
              sort = function(e)
                  local m = e.metrics
                  if not (m and m.valid and m.fmv and m.fmv > 0 and e.price) then return -999 end
                  return (e.price - m.fmv) / m.fmv
              end,
              color = function(e)
                  local m = e.metrics
                  if not (m and m.valid and m.fmv and m.fmv > 0 and e.price) then return P.muted end
                  local diff = (e.price - m.fmv) / m.fmv
                  return diff >= 0.05 and K.GAIN or diff <= -0.10 and K.LOSS or P.text
              end },
            { key = "reason", title = "Why", fill = 2.2,
              text = function(e) return e.reason or "" end,
              color = function(e) return e.failed and K.LOSS or P.muted end },
        },
        isSelected = function(e) return e == selectedRow or e == NextReady() end,
        dim = function(e) return e.posted or not e.enabled end,
        onEnter = function(e, row)
            if e.link then K.ItemTip(row, e.link, e.itemKey) end
        end,
        onClick = function(e, button, row)
            selectedRow = e
            if button == "RightButton" then
                K.ItemMenu(row, { name = e.name, key = e.priceKey, link = e.link, itemKey = e.itemKey, itemID = e.itemID, quality = e.quality }, function(root)
                    root:CreateButton("Why this price?", function()
                        K.ShowProvenance(row, e.priceKey, e.name, e.decision)
                    end)
                    if e.action == "SNIPE_BAIT" then
                        root:CreateButton("Buy the cheap ones", function()
                            S.Window.Select("shopping")
                            S.Shopping.SearchExact(e.name)
                        end)
                    end
                    root:CreateButton("Open in Single Item", function() S.Selling.ShowSingle(e) end)
                    root:CreateButton(e.enabled and "Take out of the queue" or "Put back in the queue", function()
                        e.enabled = not e.enabled
                        -- Taken out by hand stays out, even when its scan finishes later and prices it.
                        e.excluded = not e.enabled or nil
                        -- A row put back after it was refused or skipped has no price to post: it is looked at
                        -- again rather than sitting there needing a whole rescan.
                        if e.enabled and not e.posted
                            and (e.failed or (e.action ~= "POST" and e.action ~= "SNIPE_BAIT")) then
                            -- Only once a look is really on its way, and the row holds no price until that look
                            -- answers: a row the game refused must not be postable at the price it refused.
                            if Recheck(e) then
                                e.failed, e.action = nil, "SCANNING"
                                e.reason = "Checking the auction house again..."
                            end
                        end
                        RefreshUI(true)
                    end)
                    root:CreateButton("Edit rules for this item", function() R.EditItem(e) end)
                end)
            elseif e.decision then
                K.ShowProvenance(row, e.priceKey, e.name, e.decision)
            end
        end,
    })
    view.table:SetPoint("TOPLEFT", view.pills, "BOTTOMLEFT", 0, -12)
    view.table:SetPoint("BOTTOMRIGHT", -16, 16)
    view.table.sortKey, view.table.sortReverse = "status", false
    view.pills:Choose(filterAction)
end

-- "Auto Post Scan": the bags are scanned when the view shows at an auction house, unless a scan is running, a post
-- is landing, or one already ran to its end this visit.
function PS.AutoStart()
    if not (S.db.profile.autoPostScan and view.frame and view.frame:IsVisible() and S.Window.IsLive()) then return end
    if scanning or inFlight or scannedVisit then return end
    PS.Start()
end

function PS.Show(parent)
    if not view.frame then Build(parent) end
    -- The Desk has a preset picker of its own: whatever it last set is what this tab scans and prices with.
    presetKey = S.db.profile.sellPreset or "fair"
    view.presets:Choose(presetKey)
    view.scanBtn.auto:Refresh()
    RefreshUI(true)
    PS.BindKeys()
    -- A frame later: a bag click that opened the tab picks Single Item right after, and the batch then isn't showing.
    C_Timer.After(0, PS.AutoStart)
end

-- Put away: the scan stops, but a post already sent is still waiting for the game's answer. Dropping it here would
-- leave the row unposted in the list while the auction is up, and the next Space would post it a second time.
function PS.Hide()
    PS.UnbindKeys()
    PS.Stop()
end

function PS.OnClose()
    PS.Stop()
    scannedVisit = false
    excludedKeys = nil
    -- The prices were right when the auction house was open. Next visit is a new market, so nothing is ready until
    -- it has been scanned again. Emptied first, so settling a post below has no next row to look at again.
    wipe(rows)
    -- A post still waiting for its answer won't hear it now: it is settled here, so the Selling tab can post again.
    FinishInFlight(false, "The auction house closed before the post was confirmed.")
    S.Selling.DropWarning()
    RefreshUI(true)
end

-- A rule of yours changed: a row priced under the old one is no longer ready, or Space would post it below the
-- floor just set. Rows are dropped rather than re-priced, since pricing them needs the live book again.
function PS.RulesChanged(priceKey)
    local hit = false
    for i = 1, #rows do
        local row = rows[i]
        if not priceKey or row.priceKey == priceKey or row.key == priceKey then
            if not row.posted then
                row.enabled, row.action, row.reason = false, "SKIP", "Rules changed. Scan again."
                hit = true
            end
        end
    end
    if hit then RefreshUI(true) end
end

S.Window.OnClose(PS.OnClose)
