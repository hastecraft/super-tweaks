-- Talking to the auction house. The game answers a limited number of messages at a time, so every query goes through
-- a queue that runs when the game says it's ready; only cancels, posts and bids skip it, since those have to run inside
-- a click. What you're waiting on goes first: a search's later pages only go when nothing else is queued, and a scan's
-- pages wait until you've left the auction house alone for a moment. Everything here runs on events, and those are
-- registered only while the auction house is open.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local N = {}
S.Net = N

local AH = C_AuctionHouse
local EVENTS = {
    "AUCTION_CANCELED", "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_BROWSE_FAILURE", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED",
    "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_POST_ERROR", "AUCTION_HOUSE_PURCHASE_COMPLETED", "AUCTION_HOUSE_SHOW_ERROR",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
    "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED", "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_MULTISELL_FAILURE",
    "AUCTION_MULTISELL_START", "AUCTION_MULTISELL_UPDATE", "BIDS_UPDATED", "BID_ADDED", "COMMODITY_PRICE_UNAVAILABLE",
    "COMMODITY_PRICE_UPDATED", "COMMODITY_PURCHASE_FAILED", "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_SEARCH_RESULTS_ADDED",
    "COMMODITY_SEARCH_RESULTS_RECEIVED", "COMMODITY_SEARCH_RESULTS_UPDATED", "ITEM_KEY_ITEM_INFO_RECEIVED", "ITEM_PURCHASED",
    "ITEM_SEARCH_RESULTS_ADDED", "ITEM_SEARCH_RESULTS_UPDATED", "OWNED_AUCTIONS_UPDATED", "PLAYER_MONEY", "BAG_UPDATE_DELAYED",
    "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "REPLICATE_ITEM_LIST_UPDATE",
}

local frame
local subscribers = {}
-- Between Start and Stop: the auction house is open. Only then is anything queued or asked of the game.
local started = false
local queue, head, tail = {}, 1, 0
local later, laterHead, laterTail = {}, 1, 0
local idle, idleHead, idleTail = {}, 1, 0
-- Who queued each one ("listing", "search", "scan", or nobody that asks again), at the same places. lastOwner is
-- whose message the game took last, false for nobody's, until the game answers it; dropped is what that was when
-- the game last dropped a message.
local queueOwner, laterOwner, idleOwner = {}, {}, {}
local lastOwner, dropped
local PUMP_CHECK = 0.5 -- seconds: a look at the game's readiness while something's queued, should its event not come
local QUIET = 1.5 -- seconds after you last asked for something before a scan asks for more
local IDLE_MOST = 8 -- seconds a scan's page waits at most, however busy you keep the auction house
local WAIT_SHOW = 1.5 -- seconds something you asked for waits on the game before the window says so
local quietUntil, idleSince = 0, 0
local pumpChecking = false
local waitingSince, waitingShown -- when what you asked for began to wait, and whether the window says so
local keyWaiters = {}
local requests, current = {}, nil -- listings not yet over, oldest first, and the one whose search is out
local purchase -- the material purchase that's out, whoever started it
local buyouts = {} -- the game confirms each item by auction ID, not necessarily in click order
local browseOwner, browseAnswered, sendingFor, browseHooked
local BrowseSent

-- Runs fn(event, ...) on an event while the auction house is open.
function N.On(event, fn)
    local list = subscribers[event]
    if not list then list = {}; subscribers[event] = list end
    list[#list + 1] = fn
end

local function Dispatch(_, event, ...)
    local list = subscribers[event]
    if not list then return end
    -- One part's error shows, and the rest of the window still hears the event.
    for i = 1, #list do securecallfunction(list[i], event, ...) end
end

function N.Start()
    if not frame then
        frame = CreateFrame("Frame")
        frame:SetScript("OnEvent", Dispatch)
    end
    -- Browse queries sent anywhere, so their results aren't taken for one of this window's.
    if not browseHooked then
        browseHooked = true
        hooksecurefunc(AH, "SendBrowseQuery", BrowseSent)
        if AH.SearchForFavorites then hooksecurefunc(AH, "SearchForFavorites", BrowseSent) end
    end
    started = true
    for _, event in ipairs(EVENTS) do pcall(frame.RegisterEvent, frame, event) end
    N.Pump()
end

function N.Stop()
    started = false
    if frame then frame:UnregisterAllEvents() end
    wipe(queue); head, tail = 1, 0
    wipe(later); laterHead, laterTail = 1, 0
    wipe(idle); idleHead, idleTail = 1, 0
    wipe(queueOwner); wipe(laterOwner); wipe(idleOwner)
    lastOwner, dropped = nil, nil
    -- Whoever waited on a name asks again next visit: the Auctions tab looks its names up each time it fills.
    wipe(keyWaiters)
    for _, request in ipairs(requests) do request.state = "cancelled" end
    wipe(requests)
    current = nil
    if purchase then purchase.state = nil; purchase = nil end
    wipe(buyouts)
    browseOwner, browseAnswered, sendingFor = nil, false, nil
    waitingSince, waitingShown = nil, false
end

function N.IsStarted() return started end

---------------------------------------------------------------------------
-- The queue
---------------------------------------------------------------------------
local function PumpCheck()
    pumpChecking = false
    N.Pump()
end

function N.Pump()
    if not started then return end
    while started and AH.IsThrottledMessageSystemReady() do
        local run, owner
        if head <= tail then
            run, owner = queue[head], queueOwner[head]
            queue[head], queueOwner[head] = nil, nil
            head = head + 1
        elseif laterHead <= laterTail then
            run, owner = later[laterHead], laterOwner[laterHead]
            later[laterHead], laterOwner[laterHead] = nil, nil
            laterHead = laterHead + 1
        elseif idleHead <= idleTail and (GetTime() >= quietUntil or GetTime() - idleSince >= IDLE_MOST) then
            run, owner = idle[idleHead], idleOwner[idleHead]
            idle[idleHead], idleOwner[idleHead] = nil, nil
            idleHead = idleHead + 1
        else
            break
        end
        lastOwner = owner or false
        -- One that errors shows its error through the game's error handler, and the queue keeps going.
        securecallfunction(run)
    end
    if head > tail then head, tail = 1, 0 end
    if laterHead > laterTail then laterHead, laterTail = 1, 0 end
    if idleHead > idleTail then idleHead, idleTail = 1, 0 end
    if (head <= tail or laterHead <= laterTail or idleHead <= idleTail) and not pumpChecking then
        pumpChecking = true
        C_Timer.After(PUMP_CHECK, PumpCheck)
    end
    -- What you asked for is still waiting on the game: the window says so once that's been a moment.
    if head <= tail then
        waitingSince = waitingSince or GetTime()
        if not waitingShown and GetTime() - waitingSince >= WAIT_SHOW then
            waitingShown = true
            S.Window.Waiting(true)
        end
    elseif waitingSince then
        waitingSince = nil
        if waitingShown then
            waitingShown = false
            S.Window.Waiting(false)
        end
    end
end

-- Runs fn as soon as the game can take another message. While the auction house is closed nothing is queued.
-- owner: who asks again should the game drop it (see N.WasDropped), for the three kinds of queueing alike.
function N.Send(fn, owner)
    if not started then return end
    tail = tail + 1
    queue[tail], queueOwner[tail] = fn, owner
    quietUntil = GetTime() + QUIET
    N.Pump()
end

-- The same, for what nobody's waiting on: it goes once nothing sent with N.Send is queued.
function N.Later(fn, owner)
    if not started then return end
    laterTail = laterTail + 1
    later[laterTail], laterOwner[laterTail] = fn, owner
    N.Pump()
end

-- For a scan's pages: it goes once nothing else is queued and you've stopped asking for things.
function N.WhenIdle(fn, owner)
    if not started then return end
    if idleHead > idleTail then idleSince = GetTime() end
    idleTail = idleTail + 1
    idle[idleTail], idleOwner[idleTail] = fn, owner
    N.Pump()
end

N.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function() N.Pump() end)
N.On("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED", function()
    lastOwner = nil
    N.Pump()
end)
-- The game doesn't say which message it dropped: it's the last it took. This hears of it before the parts that ask
-- again do, and each of them asks N.WasDropped whether the message was theirs, so only one does. With no message
-- known to be out (one sent outside the queue, say) each asks again, as nothing says whose it was.
N.On("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", function()
    dropped, lastOwner = lastOwner, nil
end)
function N.WasDropped(owner) return dropped == nil or dropped == owner end

---------------------------------------------------------------------------
-- Browse results. The game doesn't say whose query they answer, so they're the last query's: a query sent from here
-- names its owner, and one sent anywhere else (the game's window, another addon) has none. The owner takes the first
-- answer, then the pages it asks for; a page added before that answer is the last query's. Each owner is a table, and
-- its lost(owner), if it has one, runs a frame after another query takes the results.
---------------------------------------------------------------------------
local lostOwner
local function TellLost()
    local owner = lostOwner
    lostOwner = nil
    if owner and owner ~= browseOwner and owner.lost then owner.lost(owner) end
end

BrowseSent = function()
    local old = browseOwner
    browseOwner, browseAnswered, sendingFor = sendingFor, false, nil
    if started and old and old ~= browseOwner and old.lost then
        lostOwner = old
        C_Timer.After(0, TellLost)
    end
end

-- Sends a browse query for owner. Runs inside a queued function.
function N.SendBrowse(owner, query)
    sendingFor = owner
    AH.SendBrowseQuery(query)
    -- The hook has seen it go, unless it isn't there.
    if sendingFor then BrowseSent() end
end

-- Whether owner's query is the one these results answer. event: the results' or the failure's.
function N.OwnsBrowse(owner, event)
    if owner == nil or owner ~= browseOwner then return false end
    if event == "AUCTION_HOUSE_BROWSE_RESULTS_ADDED" then return browseAnswered end
    browseAnswered = true
    return true
end

-- Asks for the next page of owner's query, if it's still the last one sent.
function N.MoreBrowse(owner)
    if owner ~= nil and owner == browseOwner then AH.RequestMoreBrowseResults() end
end

---------------------------------------------------------------------------
-- Item keys
---------------------------------------------------------------------------
function N.KeyString(key)
    return key.itemID .. ":" .. (key.itemLevel or 0) .. ":" .. (key.itemSuffix or 0) .. ":" .. (key.battlePetSpeciesID or 0)
end

-- Runs cb(info) with the name, icon and kind of an item key, as soon as the game has them.
function N.KeyInfo(itemKey, cb)
    local info = AH.GetItemKeyInfo(itemKey)
    if info then return cb(info) end
    if not started then return end
    local waiting = keyWaiters[itemKey.itemID]
    if not waiting then waiting = {}; keyWaiters[itemKey.itemID] = waiting end
    for _, w in ipairs(waiting) do if w[2] == cb then return end end
    waiting[#waiting + 1] = { itemKey, cb }
end

N.On("ITEM_KEY_ITEM_INFO_RECEIVED", function(_, itemID)
    local waiting = keyWaiters[itemID]
    if not waiting then return end
    keyWaiters[itemID] = nil
    for _, w in ipairs(waiting) do N.KeyInfo(w[1], w[2]) end
end)

---------------------------------------------------------------------------
-- Listings: every auction of one item
---------------------------------------------------------------------------
local COMMODITY_SORTS = { { sortOrder = Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0, reverseSort = false } }
local ITEM_SORTS = { { sortOrder = Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Buyout or 4, reverseSort = false } }
local GEAR_WEAPON = Enum.ItemClass and Enum.ItemClass.Weapon or 2
local GEAR_ARMOR = Enum.ItemClass and Enum.ItemClass.Armor or 4

-- Whether a row is all your own account's. One price holds every seller's, and the game only says that a character of
-- yours is among them: with others there too, the row counts as theirs, or one alt's stack would hide all of it.
local function AllYours(r)
    if not r.containsAccountItem then return false end
    local sellers = r.totalNumberOfOwners or r.owners and #r.owners or 1
    return sellers <= (r.containsOwnerItem and 2 or 1)
end

-- Adds what's new to a request's rows: a popular material has thousands, and each page only adds to the end.
local function ReadCommodities(request, itemID, fresh)
    local count = AH.GetNumCommoditySearchResults(itemID)
    if fresh or not request.entries or count < request.read then request.entries, request.read = {}, 0 end
    local entries = request.entries
    for i = request.read + 1, count do
        local r = AH.GetCommoditySearchResultInfo(itemID, i)
        if r then
            entries[#entries + 1] = {
                auctionID = r.auctionID, price = r.unitPrice, quantity = r.quantity, owners = r.owners,
                totalOwners = r.totalNumberOfOwners, seconds = r.timeLeftSeconds, owned = r.containsOwnerItem,
                account = AllYours(r), ownedCount = r.numOwnerItems, itemID = itemID, isCommodity = true,
            }
        end
    end
    request.read = count
    return entries
end

-- The same for an item's auctions: a page adds to the end, so only what's new is read. They're read from the start
-- when the game says the list changed (fresh), when it's shorter than what was read, or when it's read under another
-- key than last time (a sell search is read under the fuller of two). One the game can't describe yet ends the
-- reading there, and the next answer takes it up again.
local function ReadItems(request, itemKey, fresh)
    local count = AH.GetNumItemSearchResults(itemKey)
    local level, suffix = itemKey.itemLevel or 0, itemKey.itemSuffix or 0
    if fresh or not request.entries or count < request.read or level ~= request.readLevel or suffix ~= request.readSuffix then
        request.entries, request.read = {}, 0
    end
    request.readLevel, request.readSuffix = level, suffix
    local entries = request.entries
    for i = request.read + 1, count do
        local r = AH.GetItemSearchResultInfo(itemKey, i)
        if not r then
            count = i - 1
            break
        end
        local key = r.itemKey or itemKey
        entries[#entries + 1] = {
            auctionID = r.auctionID, price = r.buyoutAmount, bid = r.bidAmount, minBid = r.minBid, quantity = r.quantity,
            owners = r.owners, totalOwners = r.totalNumberOfOwners, seconds = r.timeLeftSeconds, band = r.timeLeft,
            owned = r.containsOwnerItem, account = AllYours(r), bidder = r.bidder, link = r.itemLink,
            itemKey = key, level = key.itemLevel, itemID = key.itemID,
            socketed = r.containsSocketedItem,
        }
    end
    request.read = count
    return entries
end

-- Saves what a finished listing says the item costs.
local prices = {}
local function RecordListing(itemKey, entries, isCommodity)
    local lowest, total, n = nil, nil, 0
    for _, e in ipairs(entries) do
        total = (total or 0) + (e.quantity or 0)
        if e.price and e.price > 0 then
            if not lowest or e.price < lowest then lowest = e.price end
            n = n + 1
            prices[n] = e.price
        end
    end
    if lowest then
        S.Prices.RecordItemKey(isCommodity and { itemID = itemKey.itemID } or itemKey, lowest, total, S.Prices.Middle(prices, n))
    end
end

-- A sell search finds every level of an item, so its prices are saved under each auction's own key.
local groups = {}
local function RecordLevels(entries)
    wipe(groups)
    for _, e in ipairs(entries) do
        local key = e.itemKey
        if key then
            local id = (key.itemLevel or 0) .. ":" .. (key.itemSuffix or 0)
            local group = groups[id]
            if not group then group = {}; groups[id] = group end
            group[#group + 1] = e
        end
    end
    for _, group in pairs(groups) do RecordListing(group[1].itemKey, group) end
end

-- A request's state: "key" while the game looks up what the item is, "queued" while it waits its turn, "asking" once
-- its search is on its way, "paging" once the game has answered and more is asked for, then "done" or "cancelled".
-- The game's answers name the item, not who asked, so one request at a time owns the live search: a newer one takes it
-- over, and the one it took it from goes back in line to be asked again from the start. One that hears nothing for
-- REQUEST_WAIT seconds is given up on, so nothing waits on the game forever.
local REQUEST_WAIT = 20
local REQUEST_CHECK = 5 -- seconds between looks for requests to give up on, while there are any
local checking = false
local Check, Finish

local function Watch()
    if checking then return end
    checking = true
    C_Timer.After(REQUEST_CHECK, Check)
end

-- Asks for a request through the queue, and remembers what it asked in case that's dropped. request.go is the queued
-- part: by the game's turn the request may have been taken over or given up on.
local function Ask(request, ask, again)
    request.ask = ask
    -- Asking again for what the game dropped doesn't wait longer, or a busy auction house keeps a listing loading.
    if not again then request.deadline = GetTime() + REQUEST_WAIT end
    N.Send(request.go, "listing")
end

-- The request takes over the live search.
local function SendQuery(request)
    local was = current
    if was and was ~= request then was.state, was.sent = "queued", false end
    current = request
    request.state, request.sent, request.entries, request.read = "asking", false, nil, 0
    Ask(request, request.query)
    Watch()
end

local function Over(request, state)
    request.state = state
    for i = #requests, 1, -1 do if requests[i] == request then table.remove(requests, i) end end
    if current == request then current = nil end
end

-- With the search free, the newest request waiting for it goes: the one most likely on screen.
local function NextInLine()
    if current or not started then return end
    for i = #requests, 1, -1 do
        if requests[i].state == "queued" then return SendQuery(requests[i]) end
    end
end

-- Asks for every auction of an item key. Runs cb(entries, isCommodity, final, failed) as results arrive, then with
-- final set; failed means the game stopped answering, and entries are what came. Options: sell (asks as the sell screen
-- does, which for gear finds every level of it). Returns the request, for N.CancelListings.
function N.Listings(itemKey, options, cb)
    local request = { key = itemKey, own = itemKey, itemID = itemKey.itemID, sell = options and options.sell, cb = cb,
        state = "key" }
    if not started then
        request.state = "cancelled"
        return request
    end
    request.query = function()
        request.sent, request.sentAt = true, GetTime()
        if request.bySell then
            AH.SendSellSearchQuery(request.key, request.commodity and COMMODITY_SORTS or ITEM_SORTS, true)
        else
            AH.SendSearchQuery(request.key, request.commodity and COMMODITY_SORTS or ITEM_SORTS, true)
        end
    end
    request.more = function()
        local full
        if request.commodity then
            full = AH.RequestMoreCommoditySearchResults(request.itemID)
        else
            full = AH.RequestMoreItemSearchResults(request.moreKey)
        end
        -- The game says so when it already has everything, and then nothing more comes to end the request.
        if full == true and request.state == "paging" then Finish(request) end
    end
    request.go = function()
        if current == request and (request.state == "asking" or request.state == "paging") then request.ask() end
    end
    request.deadline = GetTime() + REQUEST_WAIT
    requests[#requests + 1] = request
    Watch()
    -- Gear is never a material, and the game's own sell screen looks for it without a level or suffix, which finds
    -- every level of it. Knowing that here skips N.KeyInfo, which an unbrowsed bag item can keep waiting 20s for.
    local class = request.sell and select(6, C_Item.GetItemInfoInstant(itemKey.itemID))
    if class == GEAR_WEAPON or class == GEAR_ARMOR then
        request.commodity = false
        -- Gear with a suffix ("of Spirit") is its own item at the auction house, found only by its whole key.
        if (itemKey.itemSuffix or 0) == 0 then
            request.bySell = true
            request.key = AH.MakeItemKey(itemKey.itemID, 0, 0, itemKey.battlePetSpeciesID)
        end
        SendQuery(request)
        return request
    end
    -- The caller already knows whether it is a material (Post Scan asks the game with GetItemCommodityStatus): the
    -- same saving, without the wait.
    if options and options.commodity ~= nil then
        request.commodity = options.commodity and true or false
        if request.commodity and AH.MakeItemKey then
            request.key = AH.MakeItemKey(itemKey.itemID, 0, 0, 0)
        end
        SendQuery(request)
        return request
    end
    N.KeyInfo(itemKey, function(info)
        if request.state ~= "key" then return end
        request.commodity = info.isCommodity
        -- Asked as the game's sell screen asks: gear without its level or suffix, which finds every level of it, and
        -- the rest by its own key.
        if request.sell and info.isEquipment then
            local key = request.key
            request.key = AH.MakeItemKey(key.itemID, 0, 0, key.battlePetSpeciesID)
            request.bySell = true
        end
        SendQuery(request)
    end)
    return request
end

function N.CancelListings(request)
    if not request or request.state == "done" or request.state == "cancelled" then return end
    Over(request, "cancelled")
    NextInLine()
end

-- An answer for the request that owns the search. A request made in its callback gets the search next. An empty
-- answer is the last: the game never asks for more of an empty list, and more doesn't come.
local function Answered(request, entries, full, itemKey)
    request.entries = entries
    request.recordKey = itemKey
    if #entries == 0 then full = true end
    if full then
        Over(request, "done")
        if request.bySell then
            RecordLevels(entries)
        else
            RecordListing(itemKey or request.key, entries, request.commodity)
        end
    else
        request.state = "paging"
        Ask(request, request.more)
        -- Asked at once, and the game already had everything: the request ended there, with its own last answer.
        if request.state ~= "paging" then return end
    end
    -- An error in the part that asked shows, and the searches waiting still get their turn.
    securecallfunction(request.cb, entries, request.commodity and true or false, full)
    if full then NextInLine() end
end

-- Ends a request that's asking for more with what it has: the game has said that's everything.
Finish = function(request)
    Answered(request, request.entries or {}, true, request.recordKey)
end

Check = function()
    checking = false
    if not started then return end
    local now = GetTime()
    for i = #requests, 1, -1 do
        local request = requests[i]
        if request and request.state ~= "queued" and now >= request.deadline then
            Over(request, "done")
            securecallfunction(request.cb, request.entries or {}, request.commodity and true or false, true, true)
        end
    end
    NextInLine()
    if #requests > 0 then Watch() end
end

local function CommodityResults(event, itemID)
    local request = current
    if not (request and request.sent and request.commodity and request.itemID == itemID) then return end
    local full = AH.HasFullCommoditySearchResults(itemID)
    Answered(request, ReadCommodities(request, itemID, event == "COMMODITY_SEARCH_RESULTS_UPDATED"), full)
end
N.On("COMMODITY_SEARCH_RESULTS_UPDATED", CommodityResults)
N.On("COMMODITY_SEARCH_RESULTS_ADDED", CommodityResults)
-- What the game's own lists take as a material's search having loaded: for one with no auctions, the only answer.
N.On("COMMODITY_SEARCH_RESULTS_RECEIVED", function()
    local request = current
    if not (request and request.state == "asking" and request.sent and request.commodity) then return end
    -- An earlier search's, unless the game holds results for this one.
    if not AH.HasSearchResults(AH.MakeItemKey(request.itemID)) then return end
    CommodityResults("COMMODITY_SEARCH_RESULTS_UPDATED", request.itemID)
end)

-- The key a request's results are read under. The game's own sell screen reads a sell search under the key it asked
-- with (no level or suffix) whatever key the event names, so that key is tried too, and the fuller of the two is taken.
local function ResultsKey(request, eventKey)
    if not request.bySell then return eventKey end
    local key = request.key
    return AH.GetNumItemSearchResults(key) >= AH.GetNumItemSearchResults(eventKey) and key or eventKey
end

local function ItemResults(event, itemKey)
    local request = current
    -- A sell query asks with item level 0 and may hear back with the levels it found, so only the item has to match.
    if not (request and request.sent and not request.commodity and request.itemID == itemKey.itemID
        and (request.key.battlePetSpeciesID or 0) == (itemKey.battlePetSpeciesID or 0)) then return end
    -- Another suffix of the same item isn't this one.
    if not request.bySell and (request.key.itemSuffix or 0) ~= (itemKey.itemSuffix or 0) then return end
    local key = ResultsKey(request, itemKey)
    request.moreKey = key
    Answered(request, ReadItems(request, key, event == "ITEM_SEARCH_RESULTS_UPDATED"), AH.HasFullItemSearchResults(key), itemKey)
end
N.On("ITEM_SEARCH_RESULTS_UPDATED", ItemResults)
N.On("ITEM_SEARCH_RESULTS_ADDED", ItemResults)
-- A search may get no results event (one for an item with no auctions doesn't): the game's reply alone says it has
-- loaded. The reply that frees the queue for this query arrives in the same frame the query is sent, so only a later
-- one counts, and a results event that comes with the reply gets a moment to arrive first. What the game then holds
-- for the search is the answer, read as its own sell screen reads it.
local HELD_WAIT = 0.2
local heldFor
local function HeldKey(request)
    if not AH.HasSearchResults then return nil end
    local key = request.key
    if AH.HasSearchResults(key) then
        -- Outside a sell search, only an empty answer is taken without its event.
        if request.bySell or (AH.HasFullItemSearchResults(key) and AH.GetNumItemSearchResults(key) == 0) then return key end
        return nil
    end
    if request.bySell and request.own ~= key and AH.HasSearchResults(request.own) then return request.own end
end
local function AnswerHeld()
    local request = current
    if request ~= heldFor or request.state ~= "asking" then return end
    local key = HeldKey(request)
    if not key then return end
    request.moreKey = key
    Answered(request, ReadItems(request, key, true), AH.HasFullItemSearchResults(key), request.own)
end
N.On("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED", function()
    local request = current
    if not (request and request.state == "asking" and request.sent and request.commodity == false
        and request.sentAt ~= GetTime()) then return end
    if not HeldKey(request) then return end
    heldFor = request
    C_Timer.After(HELD_WAIT, AnswerHeld)
end)

-- The game dropped a message under load: ask again for what the live search last asked.
N.On("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", function()
    local request = current
    if request and request.ask and N.WasDropped("listing") then Ask(request, request.ask, true) end
end)

---------------------------------------------------------------------------
-- Buying materials. The game prices one purchase at a time and its answers don't say which, so one is out at most,
-- whoever started it. Its state: "quoting" while the game works out the price, "asking" while the price is up for you
-- to answer, "confirming" once you've bought and the game hasn't said how it went. It's over at nil.
---------------------------------------------------------------------------
local QUOTE_WAIT = 15

local function EndPurchase(job)
    if purchase == job then purchase = nil end
    job.state = nil
end

-- Starts pricing a purchase. onPrice(job, unit, total) runs each time the game prices it, onGone(job, timedOut) when
-- the price is gone or never came. Returns the job, or nil while another purchase is out.
function N.StartPurchase(itemID, quantity, onPrice, onGone)
    if purchase or not started then return nil end
    local job = { state = "quoting", itemID = itemID, quantity = quantity, onPrice = onPrice, onGone = onGone }
    purchase = job
    AH.StartCommoditiesPurchase(itemID, quantity)
    C_Timer.After(QUOTE_WAIT, function()
        if purchase ~= job or job.state ~= "quoting" then return end
        EndPurchase(job)
        AH.CancelCommoditiesPurchase()
        job.onGone(job, true)
    end)
    return job
end

-- Buys at the price the game gave. Runs inside a click.
function N.ConfirmPurchase(job)
    if purchase ~= job or job.state ~= "asking" then return false end
    job.state = "confirming"
    AH.ConfirmCommoditiesPurchase(job.itemID, job.quantity)
    -- A purchase the game never answers doesn't hold up the next one.
    C_Timer.After(QUOTE_WAIT, function()
        if purchase == job and job.state == "confirming" then EndPurchase(job) end
    end)
    return true
end

function N.CancelPurchase(job)
    if not job or purchase ~= job or job.state == "confirming" then return end
    EndPurchase(job)
    AH.CancelCommoditiesPurchase()
end

N.On("COMMODITY_PRICE_UPDATED", function(_, unit, total)
    local job = purchase
    if not job or job.state == "confirming" then return end
    job.state = "asking"
    job.onPrice(job, unit, total)
end)
N.On("COMMODITY_PRICE_UNAVAILABLE", function()
    local job = purchase
    if not job then return end
    EndPurchase(job)
    job.onGone(job)
end)
local function PurchaseAnswered(event)
    local job = purchase
    if not job or job.state ~= "confirming" then return end
    EndPurchase(job)
    if event == "COMMODITY_PURCHASE_SUCCEEDED" then
        S.Shopping.NoteBought(job.itemID, job.quantity)
        if job.onBought then job.onBought(job) end
    end
end
N.On("COMMODITY_PURCHASE_SUCCEEDED", PurchaseAnswered)
N.On("COMMODITY_PURCHASE_FAILED", PurchaseAnswered)

---------------------------------------------------------------------------
-- Actions that can't wait in the queue: these must run inside a click.
---------------------------------------------------------------------------
function N.Cancel(auctionID)
    if AH.CanCancelAuction(auctionID) then
        AH.CancelAuction(auctionID)
        return true
    end
    return false
end

function N.PlaceBid(auctionID, amount) AH.PlaceBid(auctionID, amount) end

-- Only a buyout is on its way to the mailbox. A bid can still be outbid.
function N.Buyout(listing, amount, onBought)
    local id = listing.auctionID
    buyouts[id] = { itemID = listing.itemKey.itemID, quantity = listing.quantity or 1, onBought = onBought,
        expires = GetTime() + QUOTE_WAIT }
    AH.PlaceBid(id, amount)
end

-- Errors don't identify the auction. Give other pending buyouts time to complete before dropping unanswered ones.
local function ExpireBuyouts()
    local now = GetTime()
    for id, job in pairs(buyouts) do if job.expires <= now then buyouts[id] = nil end end
end
N.On("AUCTION_HOUSE_SHOW_ERROR", function()
    if next(buyouts) then C_Timer.After(QUOTE_WAIT, ExpireBuyouts) end
end)

N.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID)
    local bought = buyouts[auctionID]
    if not bought then return end
    buyouts[auctionID] = nil
    S.Shopping.NoteBought(bought.itemID, bought.quantity)
    if bought.onBought then bought.onBought() end
end)
