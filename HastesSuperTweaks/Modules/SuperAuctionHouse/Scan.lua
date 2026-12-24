-- The Prices tab's Scan view, and scans. Every browse result the auction house sends is saved, whoever asked for it.
-- A full scan asks for everything: either page by page, or the game's replicate list, which is faster but only allowed
-- every 15 minutes. A quick scan searches only for what you care about: your lists, auctions, bag items or watchlist.
-- When a scan ends, the view says what it found. The tab's other views (the market, the watchlist) add themselves:
-- see S.AddView.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local Scan = {}
S.Scan = Scan

local HST = ns.HST
local N = S.Net
local K = S.Kit

local max, min, abs = math.max, math.min, math.abs
local match, lower, byte = string.match, string.lower, string.byte

S.defaults.profile.scanFound = true

local AH = C_AuctionHouse
local REPLICATE_GAP = 15 * 60
local READ_MS = 3 -- how long a frame reads the replicate list for, so the frame rate holds however big the list is
local READ_CHECK = 16 -- rows between looks at the clock
local REFRESH_GAP = 0.2 -- seconds between updates of the progress text and bar target
local SORTS = { { sortOrder = Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0, reverseSort = false } }
local F = Enum.AuctionHouseFilter
local ALL_QUALITIES = F and { F.PoorQuality, F.CommonQuality, F.UncommonQuality, F.RareQuality, F.EpicQuality,
    F.LegendaryQuality, F.ArtifactQuality } or {}

local MIN_EXPECTED = 500
-- How long the game gets to answer a replicate scan before the scan falls back to asking page by page (WoW Forever
-- sometimes drops ReplicateItems without firing REPLICATE_ITEM_LIST_UPDATE). Long enough for a busy realm to answer;
-- a snapshot that arrives after the fallback started still takes over (REPLICATE_ITEM_LIST_UPDATE).
local REPLICATE_FALLBACK = 30
-- How long a page-by-page scan waits for its next page before it gives up.
local BROWSE_WAIT = 60
local BROWSE_ALL = { searchString = "", sorts = SORTS, filters = ALL_QUALITIES, itemClassFilters = {} }

-- Set once the game has been asked for a snapshot and cleared when one arrives. It outlives the scan that asked: the
-- fifteen minutes are spent at the asking, so an answer that comes after the stand-in gave up is still worth reading.
local awaitingReplicate
-- What to run once a search or the Sniper gives the browse list back, so the wait costs no timer of its own.
local whenFree
-- What a scan is doing: "idle"; "replicateAsked" once the game's list is asked for, "replicateReading" while it's read;
-- "browse" while pages are asked for; "quick" while a quick scan's searches run. scan is the running scan's token: a
-- timer or a queued ask from an earlier scan finds it isn't its own, and it owns the scan's browse results.
local phase, scan = "idle", nil
local seen, replicateAt, expected
local savedBefore -- how many items had a saved price when the full scan started
local lowest, totals, units, classOf -- what a replicate scan has read so far (units: each key's prices), and each item's class
local nextRefresh = 0
local browseAsk -- what a browse scan last asked of the game, to ask again if that was dropped
local browseDeadline = 0
local PET_CLASS = 17
local GEAR_CLASSES = { [2] = true, [4] = true }
local QUICK_PAGES = 8 -- pages of one search's results a quick scan reads at most
-- The quick scan under way: its searches (parsed terms), the one it's on (at) and whether that one has gone out (sent
-- is then the same number), how many of its pages have come, the items seen so far (known) and how many of them had
-- no saved price (fresh).
local quick
-- True while a scan's last prices have only just been queued: they're written over the next frames.
local writing = false
local Summarize

local function Forget()
    lowest, totals, units, classOf = nil, nil, nil, nil
end

-- How many items have a saved price: every key but an item's per-level ones ("g:...").
local function CountSaved()
    local r = S.Prices.Realm()
    local n = 0
    if r then
        for key in pairs(r.p) do
            if type(key) == "number" or byte(key) ~= 103 then n = n + 1 end
        end
    end
    return n
end

local function Say(text)
    if S.db.profile.scanChat then HST:Print(text) end
end

local function Refresh()
    if S.Window.frame then S.Window.UpdateScanLine() end
    if not S.Desk then return end
    -- While a scan runs only its own line changes, and this runs for every page it reads: the Desk's full reading
    -- (every bag slot, the whole ledger, the watchlist) waits for the scan to end.
    if phase ~= "idle" and S.Desk.RefreshScanLine then
        S.Desk.RefreshScanLine()
    elseif S.Desk.Refresh then
        S.Desk.Refresh()
    end
end

function Scan.IsRunning() return phase ~= "idle" end

-- Every way a scan ends: it goes back to idle and drops what it read.
local function End()
    phase, scan = "idle", nil
    browseAsk, quick, whenFree = nil, nil, nil
    Forget()
end

-- A search or the Sniper has finished with the browse list. Anything that was waiting for it goes next frame:
-- a search often ends because another is starting (the radar stops one to start its own), and the one starting
-- hasn't said so yet.
function Scan.SearchFreed()
    local fn = whenFree
    if not fn then return end
    whenFree = nil
    C_Timer.After(0, fn)
end

local function Fail()
    End()
    Say("Scan failed. Try again in a moment.")
    Refresh()
end

local function AskBrowse(ask)
    browseAsk = ask
    local token = scan
    N.WhenIdle(function() if (phase == "browse" or phase == "quick") and scan == token then ask() end end, "scan")
end

local function SendQuery() N.SendBrowse(scan, BROWSE_ALL) end
local function AskMore() N.MoreBrowse(scan) end

-- A scan that reads pages gives up when none has come for a while.
local function GiveUpLater(token)
    local function check()
        if scan ~= token or (phase ~= "browse" and phase ~= "quick") then return end
        local left = browseDeadline - GetTime()
        if left > 0 then return C_Timer.After(left, check) end
        Fail()
    end
    C_Timer.After(BROWSE_WAIT, check)
end

function Scan.ProgressText()
    if phase == "replicateAsked" then
        return "Asking for every auction..."
    end
    if phase == "replicateReading" then
        return "Scanning, " .. replicateAt .. " of " .. AH.GetNumReplicateItems()
    end
    if phase == "quick" then return "Quick scan, " .. min(quick.at, #quick.terms) .. " of " .. #quick.terms end
    return "Scanning, " .. (seen or 0) .. K.Plural(seen or 0, " item", " items")
end

-- How far along the scan is, from 0 to 1. A browse scan has no total to go on, so it's judged against the last scan's
-- size or the saved prices, and with neither it creeps towards the end.
function Scan.Fraction()
    if phase == "replicateAsked" then return 0.02 end
    if phase == "replicateReading" then
        local count = AH.GetNumReplicateItems()
        return count > 0 and replicateAt / count or 0.02
    end
    if phase == "quick" then return max(0.02, min(0.98, (quick.at - 1) / #quick.terms)) end
    local done = seen or 0
    local fraction = expected and done / expected or 1 - 1 / (1 + done / 3000)
    return math.max(0.02, math.min(0.98, fraction))
end

local function Finish()
    local replicate = phase == "replicateReading"
    End()
    S.Prices.SetLastScan(replicate, seen)
    Say("Scan finished: " .. (seen or 0) .. K.Plural(seen or 0, " item", " items") .. ".")
    if S.Window.frame then S.Window.FinishScanBar() end
    Summarize("full")
    Refresh()
end

function Scan.Stop()
    if phase == "idle" then return end
    -- You stopped it, so the snapshot isn't wanted either: one that turns up later is left alone. A quick scan is
    -- a different scan from the full one that asked for it, so stopping that leaves the snapshot owed.
    if phase ~= "quick" then awaitingReplicate = nil end
    End()
    Say("Scan stopped.")
    Refresh()
end

-- A search wants the browse list that the page-by-page stand-in is holding. It lets go, but a snapshot already asked
-- for has already cost the fifteen minutes: it is still owed, and is still read when it arrives.
function Scan.Yield()
    if phase == "idle" then return end
    End()
    Say(awaitingReplicate and "Scan stopped for your search. If the game still sends every auction, they're read then."
        or "Scan stopped for your search.")
    Refresh()
end

function Scan.CanReplicate()
    return time() - S.Prices.LastReplicate() >= REPLICATE_GAP
end

-- Whether a scan that reads pages has the game's one browse list: a search can't run beside that.
function Scan.HoldsBrowse() return phase == "browse" or phase == "quick" end

-- Starts a full scan: the way asked for, or the one in the settings.
function Scan.Start(mode)
    if phase ~= "idle" or S.Window.mode == "saved" then return end
    mode = mode or S.db.profile.scanMode
    local replicate = mode == "replicate" and AH.ReplicateItems
    if replicate and not Scan.CanReplicate() then
        local wait = REPLICATE_GAP - (time() - S.Prices.LastReplicate())
        local minutes = math.ceil(wait / 60)
        local text = "The game sends every auction at once only once in 15 minutes. Next one in " .. minutes
            .. K.Plural(minutes, " minute.", " minutes.")
        HST:Print(text)
        if S.Window.frame then S.Window.Status(text) end
        return
    end
    seen = 0
    S.Prices.ForgetPlain()
    savedBefore = CountSaved()
    expected = S.Prices.LastScanSize()
    if expected < MIN_EXPECTED then expected = savedBefore end
    if expected < MIN_EXPECTED then expected = nil end
    local function StartBrowse()
        S.Search.Stop()
        local token = { lost = function(t)
            -- A search sent elsewhere has the browse list now.
            if scan == t and phase == "browse" then Scan.Yield() end
        end }
        phase, scan = "browse", token
        browseDeadline = GetTime() + BROWSE_WAIT
        browseAsk = SendQuery
        -- Send first browse page immediately on N.Send so manual scans start with zero idle delay; later pages use WhenIdle.
        N.Send(function()
            if phase == "browse" and scan == token then SendQuery() end
        end, "scan")
        GiveUpLater(token)
        Refresh()
    end

    if replicate then
        local token = {}
        phase, scan, replicateAt = "replicateAsked", token, nil
        Say("Scanning the auction house.")
        N.Send(function()
            if scan ~= token or token.asked then return end
            token.asked = true
            S.Prices.MarkReplicate()
            awaitingReplicate = true
            AH.ReplicateItems()
            local function Fallback()
                if scan ~= token or phase ~= "replicateAsked" then return end
                -- The snapshot didn't answer. Asking page by page takes the browse list, which is what a search or
                -- the Sniper is using: waiting costs nothing and holds nothing, so the scan waits for them
                -- rather than stopping theirs. A snapshot that turns up meanwhile is still taken.
                if S.Search.IsRunning() or S.Sniper.IsRunning() then
                    if not token.waited then
                        token.waited = true
                        Say("The game didn't answer. Scanning page by page once your search is done.")
                    end
                    whenFree = Fallback
                    -- A search ending wakes this, but one whose list was taken by the game's own window or another
                    -- addon says nothing: it looks again by itself as well.
                    C_Timer.After(REPLICATE_FALLBACK, Fallback)
                    return
                end
                Say("The game didn't answer. Scanning page by page instead.")
                StartBrowse()
            end
            C_Timer.After(REPLICATE_FALLBACK, Fallback)
        end)
    else
        Say("Scanning the auction house.")
        StartBrowse()
    end
    Refresh()
end

function Scan.OnOpen()
    local p = S.db.profile
    -- In TSM mode prices come from TSM: the auction house is scanned only when you ask.
    if not p.autoScan or S.Compat.TSMFirst() or time() - S.Prices.LastScan() < p.autoScanMinutes * 60 then return end
    -- One request and you can search during it. Page by page, a whole auction house would be in the way of what you do.
    if not AH.ReplicateItems then
        Scan.Start("browse")
    elseif Scan.CanReplicate() then
        Scan.Start("replicate")
    end
end

function Scan.OnClose()
    if phase ~= "idle" then Say("Scan stopped: the auction house closed.") end
    -- The game only answers a snapshot at an open auction house, and nothing is owed across a visit: a list that
    -- turns up on the next one is some other addon's, not this scan's.
    awaitingReplicate = nil
    End()
end

---------------------------------------------------------------------------
-- Quick scans: only the searches named, one browse query each, through the same queue as a full scan's pages. Their
-- results are saved as every browse result is.
---------------------------------------------------------------------------
local BAG_LAST = NUM_BAG_SLOTS or 4
local QUICK_KINDS = { { "lists", "Your shopping lists" }, { "auctions", "Your auctions" }, { "bags", "Your bag items" },
    { "watch", "Your watchlist" }, { "all", "All of them" } }
local NOTHING = { lists = "Your shopping lists are empty.", auctions = "You have no auctions up.",
    bags = "Nothing in your bags can be auctioned.", watch = "Your watchlist is empty.", all = "Nothing to scan." }

-- The game's query for a search term: its text, category and levels. Every quality: the more prices the better.
local function QuickQuery(term)
    local classFilters
    if term.category then
        local _, lookup = S.Terms.Categories()
        classFilters = lookup[term.category]
    end
    return { searchString = term.query, sorts = SORTS, minLevel = term.minLevel, maxLevel = term.maxLevel,
        filters = ALL_QUALITIES, itemClassFilters = classFilters or {} }
end

local function FinishQuick()
    local q = quick
    End()
    Say("Quick scan finished: " .. seen .. K.Plural(seen, " item", " items") .. ".")
    if S.Window.frame then S.Window.FinishScanBar() end
    Summarize("quick", q)
    Refresh()
end

-- The next search goes out, or the scan is over.
local function NextQuick()
    local q = quick
    q.at = q.at + 1
    local term = q.terms[q.at]
    if not term then return FinishQuick() end
    q.pages = 0
    local token, at, query = scan, q.at, QuickQuery(term)
    browseDeadline = GetTime() + BROWSE_WAIT
    AskBrowse(function()
        if quick == q and q.at == at then
            q.sent = at
            N.SendBrowse(token, query)
        end
    end)
    Refresh()
end

-- Scans only these searches: item names, or search terms as shopping lists hold them. Returns whether it started.
function Scan.QuickNames(names)
    if phase ~= "idle" then return false end
    if not S.Window.IsLive() then
        if S.Window.frame then S.Window.Status("A quick scan needs an auction house.") end
        return false
    end
    local terms, known = {}, {}
    for i = 1, #names do
        local term = S.Terms.Parse(names[i])
        local id = lower(term.query) .. ";" .. (term.category or "")
        if id ~= ";" and not known[id] then
            known[id] = true
            terms[#terms + 1] = term
        end
    end
    if #terms == 0 then
        S.Window.Status(NOTHING.all)
        return false
    end
    S.Search.Stop()
    S.Prices.ForgetPlain()
    local token = { lost = function(token)
        -- A search sent elsewhere has the browse list now.
        if scan == token and phase == "quick" then Scan.Stop() end
    end }
    phase, scan, seen = "quick", token, 0
    quick = { terms = terms, at = 0, pages = 0, known = {}, fresh = 0 }
    Say("Quick scan: " .. #terms .. K.Plural(#terms, " search.", " searches."))
    NextQuick()
    GiveUpLater(token)
    return true
end

local function Named(names, name)
    if type(name) == "string" and name ~= "" then names[#names + 1] = '"' .. name .. '"' end
end

-- What one kind of thing you care about comes to as searches: list terms as they are, items by their whole names.
local function QuickNamesFor(kind)
    local names = {}
    local all = kind == "all"
    if all or kind == "lists" then
        for _, list in ipairs(S.Lists.All()) do
            for _, text in ipairs(list.terms) do names[#names + 1] = text end
        end
    end
    if all or kind == "auctions" then
        local rows = S.Owned.Rows()
        if type(rows) == "table" then
            for _, row in ipairs(rows) do
                if not row.sold then Named(names, row.name or S.Prices.NameOf(row.key or row.itemID)) end
            end
        end
    end
    if all or kind == "bags" then
        for bag = 0, BAG_LAST + ((Enum.BagIndex and Enum.BagIndex.ReagentBag) and 1 or 0) do
            for slot = 1, C_Container.GetContainerNumSlots(bag) do
                local info = C_Container.GetContainerItemInfo(bag, slot)
                if info and not info.isBound then
                    local location = ItemLocation:CreateFromBagAndSlot(bag, slot)
                    if location:IsValid() and AH.IsSellItemValid(location, false) then
                        Named(names, info.itemName or (info.hyperlink or ""):match("%[(.-)%]"))
                    end
                end
            end
        end
    end
    if all or kind == "watch" then
        local watch = S.Watch.All()
        if watch then
            for key, entry in pairs(watch) do Named(names, S.Prices.NameOf(key) or entry.n) end
        end
    end
    return names
end

-- Scans one kind of thing you care about: "lists", "auctions", "bags" or "watch", or "all" of them. Returns whether
-- it started.
function Scan.Quick(kind)
    if not NOTHING[kind] then kind = "all" end
    if phase ~= "idle" then return false end
    if not S.Window.IsLive() then return Scan.QuickNames({}) end
    local names = QuickNamesFor(kind)
    if #names == 0 then
        S.Window.Status(NOTHING[kind])
        K.Toast(NOTHING[kind])
        return false
    end
    return Scan.QuickNames(names)
end

---------------------------------------------------------------------------
-- Results
---------------------------------------------------------------------------
local function Record(results, event)
    -- Only the quick scan's own answers count as what it found.
    local q = quick and phase == "quick" and N.OwnsBrowse(scan, event) and quick or nil
    for i = 1, #results do
        local r = results[i]
        -- For what a quick scan found: an item it hasn't seen yet that has no saved price is new.
        if q then
            local itemKey = r.itemKey
            local id = itemKey.itemID
            if not q.known[id] then
                q.known[id] = true
                -- New to this auction house's own history: what TSM's snapshot knows isn't something the scan found.
                if (itemKey.battlePetSpeciesID or 0) == 0 and S.Prices.LocalGet(id) == nil then q.fresh = q.fresh + 1 end
            end
        end
        S.Prices.RecordItemKey(r.itemKey, r.minPrice, r.totalQuantity)
        S.Prices.LearnItemKey(r.itemKey)
    end
    -- Only the scan's own query counts towards it: a search's late page or one from the game's window doesn't.
    if (phase == "browse" or phase == "quick") and N.OwnsBrowse(scan, event) then
        -- A quick scan counts the answers to the search that's out: one more to the search before would skip a search.
        if phase == "quick" and q.sent ~= q.at then return end
        seen = seen + #results
        browseDeadline = GetTime() + BROWSE_WAIT
        writing = #results > 0 and S.db.profile.record
        if phase == "quick" then
            q.pages = q.pages + 1
            if AH.HasFullBrowseResults() or q.pages >= QUICK_PAGES then NextQuick() else AskBrowse(AskMore) end
        elseif AH.HasFullBrowseResults() then
            Finish()
        else
            AskBrowse(AskMore)
            Refresh()
        end
        writing = false
    end
end

N.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function(event) Record(AH.GetBrowseResults(), event) end)
N.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function(event, added) Record(added, event) end)
N.On("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", function()
    if (phase == "browse" or phase == "quick") and browseAsk and N.WasDropped("scan") then AskBrowse(browseAsk) end
end)
N.On("AUCTION_HOUSE_BROWSE_FAILURE", function(event)
    if not N.OwnsBrowse(scan, event) then return end
    -- A quick scan goes on to its next search.
    if phase == "browse" then
        Fail()
    elseif phase == "quick" and quick.sent == quick.at then
        NextQuick()
    end
end)

local function Take(key, unit, quantity)
    local was = lowest[key]
    if not was or unit < was then lowest[key] = unit end
    totals[key] = (totals[key] or 0) + quantity
    local list = units[key]
    if not list then list = {}; units[key] = list end
    list[#list + 1] = unit
    return was == nil
end

-- The end of a replicate read: saves each key's lowest and middle price, for a moment each frame like the reading. An
-- item's plain key is the lowest of all its levels, which have keys of their own.
local saving, savedAt = false, nil -- whether the list has been read, and the key last saved
local function SaveRead()
    local P = S.Prices
    local deadline, done = debugprofilestop() + READ_MS, 0
    for key, unit in next, lowest, savedAt do
        local middle = P.Middle(units[key], #units[key])
        local itemID, level
        if type(key) == "string" then itemID, level = match(key, "^g:(%d+):(%d+)$") end
        if level then
            P.RecordLevel(tonumber(itemID), tonumber(level), unit, totals[key], middle)
        else
            P.Record(key, unit, totals[key], middle)
            seen = seen + 1
        end
        savedAt, done = key, done + 1
        if done % READ_CHECK == 0 and debugprofilestop() > deadline then return false end
    end
    Forget()
    writing = seen > 0 and S.db.profile.record
    Finish()
    writing = false
    return true
end

-- The replicate list: one row per auction. Reads for a moment each frame, and saves the lowest unit price of each item
-- at the end (SaveRead). Battle pets are priced by species and gear also by item level, as browse results are, which
-- takes the row's link; nothing else asks for one. One frame's batch is queued at a time.
local batchQueued = false
local function ReplicateBatch()
    batchQueued = false
    if phase ~= "replicateReading" then return end
    if saving then
        if SaveRead() then return end
        batchQueued = true
        return C_Timer.After(0, ReplicateBatch)
    end
    local count = AH.GetNumReplicateItems()
    local deadline = debugprofilestop() + READ_MS
    local i = replicateAt
    local P = S.Prices
    while i < count do
        local name, _, quantity, quality, _, _, _, _, _, buyout, _, _, _, _, _, _, itemID = AH.GetReplicateItemInfo(i)
        if itemID and quantity and quantity > 0 and buyout and buyout > 0 then
            local class = classOf[itemID]
            if class == nil then
                class = select(6, C_Item.GetItemInfoInstant(itemID)) or false
                classOf[itemID] = class
            end
            local key = itemID
            local unit = math.floor(buyout / quantity)
            if class == PET_CLASS or GEAR_CLASSES[class] then
                local link = AH.GetReplicateItemLink(i)
                if link then
                    local species = class == PET_CLASS and P.PetSpecies(link)
                    if species then
                        key = "p:" .. species
                        name = link:match("%[(.-)%]") -- the pet's, not the cage's
                    elseif GEAR_CLASSES[class] then
                        local suffix = P.SuffixOfLink(link)
                        if suffix then
                            -- Its own item, with the suffix in its name; the plain key is named by the game.
                            local suffixKey = P.SuffixKey(itemID, suffix)
                            if Take(suffixKey, unit, quantity) and name and name ~= "" then P.LearnName(suffixKey, name, quality) end
                            name = nil
                        else
                            local level = C_Item.GetDetailedItemLevelInfo(link)
                            if level and level >= P.GEAR_LEVEL then Take("g:" .. itemID .. ":" .. level, unit, quantity) end
                        end
                    end
                end
            end
            -- What a search of saved prices finds an item by.
            if Take(key, unit, quantity) and name and name ~= "" then P.LearnName(key, name, quality) end
        end
        i = i + 1
        if i % READ_CHECK == 0 and debugprofilestop() > deadline then break end
    end
    replicateAt = i
    if replicateAt >= count then
        saving, savedAt, batchQueued = true, nil, true
        C_Timer.After(0, ReplicateBatch)
    else
        local now = GetTime()
        if now >= nextRefresh then
            nextRefresh = now + REFRESH_GAP
            Refresh()
        end
        batchQueued = true
        C_Timer.After(0, ReplicateBatch)
    end
end

N.On("REPLICATE_ITEM_LIST_UPDATE", function()
    -- A snapshot that answers late, after the scan gave up on it, is still the whole auction house: it takes over from
    -- the page-by-page scan that stood in for it, or starts a read of its own if that stand-in had to let the browse
    -- list go to a search.
    if phase == "replicateAsked" then
        awaitingReplicate = nil
    elseif awaitingReplicate then
        awaitingReplicate = nil
        -- A quick scan is a few searches; the snapshot is the whole auction house and only comes once, so it goes
        -- first. The quick scan's own summary goes with it, which is the lesser loss.
        local instead = phase == "quick"
        if instead then End() end
        -- Whatever the bar was following is over: this read is counted from nothing.
        if S.Window.ResetScanBar then S.Window.ResetScanBar() end
        -- The snapshot is the whole auction house, so it is counted on its own: what the stand-in scan read is in it.
        seen = 0
        if phase == "idle" then
            scan, savedBefore = {}, CountSaved()
            S.Prices.ForgetPlain()
        end
        Say(instead and "Every auction arrived, so the quick scan stops to read them."
            or "Every auction arrived. Reading them.")
    else
        return
    end
    phase, replicateAt, saving = "replicateReading", 0, false
    lowest, totals, units, classOf = {}, {}, {}, {}
    if not batchQueued then ReplicateBatch() end
end)

---------------------------------------------------------------------------
-- A table of what a price did over the days, shared with the Selling tab and the Shopping tab's right-click.
---------------------------------------------------------------------------
local function DayText(day)
    return date("!%b %d", (day + 18262) * 86400)
end

function Scan.HistoryColumns()
    return {
        { key = "day", title = "Date", width = 90, text = function(e) return DayText(e.day) end },
        { key = "low", title = "Lowest", fill = 1, justify = "RIGHT", money = function(e) return e.low end },
        { key = "typical", title = "Typical", fill = 1, justify = "RIGHT", money = function(e) return e.typical end },
        { key = "available", title = "On sale", width = 74, justify = "RIGHT",
          text = function(e) return FormatLargeNumber(e.available) end },
    }
end

---------------------------------------------------------------------------
-- What a scan found: how many items it saw, how many are new, how many are deals, and which of the items you watch or
-- have on a list moved the most. Worked out once the scan's prices are written, and only when something shows it:
-- the line in chat, or the Scan view.
---------------------------------------------------------------------------
local MOVE = 0.05 -- a watched or listed item that moved less than this isn't news
local MOVERS = 12 -- how many of them the view lists
local SAID = 3 -- and how many the line in chat names
local SUMMARY_WAIT = 30 -- seconds a scan's prices get to be written
-- The last scan's, this session: kind ("full" or "quick"), seen, at (when it ended), fresh (items with their first
-- saved price), a quick scan's searches, and until it's ready that scan's terms and the item IDs it saw (known); then
-- deals and movers.
local summary
local summaryWaits -- what works it out, while the scan's prices are still being written

-- The keys of what you watch and what your lists name, and of what a quick scan searched for by name.
local function YourKeys(s)
    local names, set = {}, {}
    for _, list in ipairs(S.Lists.All()) do
        for _, text in ipairs(list.terms) do
            local term = S.Terms.Parse(text)
            if term.exact and term.query ~= "" then names[#names + 1] = term.query end
        end
    end
    for _, term in ipairs(s.terms or {}) do
        if term.exact and term.query ~= "" then names[#names + 1] = term.query end
    end
    if #names > 0 then
        local found = S.Prices.KeysByName(names)
        for i = 1, #names do
            local key = found[names[i]]
            if key then set[key] = true end
        end
    end
    local watch = S.Watch.All()
    if watch then
        for key in pairs(watch) do set[key] = true end
    end
    return set
end

local function ByMove(a, b) return abs(a.change) > abs(b.change) end

-- The item a price key is of; nil for a battle pet's.
local function ItemOfKey(key)
    if type(key) == "number" then return key end
    return tonumber(match(key, "^[sg]:(%d+)"))
end

-- Of those, the ones seen today (by this scan, when it says which items it saw) that moved, the furthest first, and
-- how many are deals.
local function Movers(set, known)
    local Prices = S.Prices
    local today = Prices.Today()
    local movers, deals = {}, 0
    for key in pairs(set) do
        if (not known or known[ItemOfKey(key) or 0]) and Prices.LastDay(key) == today then
            local price, usual = Prices.Get(key), Prices.Usual(key)
            if price and usual and usual > 0 then
                local change = (price - usual) / usual
                if S.Market.IsDeal(price, usual) then deals = deals + 1 end
                if abs(change) >= MOVE then
                    local name, quality = Prices.NameOf(key)
                    name = name or ("Item " .. tostring(key))
                    movers[#movers + 1] = { key = key, name = name, label = K.QualityCode(quality or 1) .. name .. "|r",
                        price = price, usual = usual, change = change, changeText = K.Percent(change),
                        changeColor = S.Market.ChangeColor(change) }
                end
            end
        end
    end
    table.sort(movers, ByMove)
    for i = #movers, MOVERS + 1, -1 do movers[i] = nil end
    return movers, deals
end

local function SayFound(s)
    local parts = {}
    if (s.fresh or 0) > 0 then parts[#parts + 1] = s.fresh .. K.Plural(s.fresh, " new item", " new items") end
    if (s.deals or 0) > 0 then parts[#parts + 1] = s.deals .. K.Plural(s.deals, " deal", " deals") end
    for i = 1, min(SAID, #s.movers) do
        local mover = s.movers[i]
        parts[#parts + 1] = mover.name .. " " .. K.ColorCode(mover.change < 0 and K.GAIN or K.LOSS) .. mover.changeText .. "|r"
    end
    if #parts > 0 then HST:Print("Scan found: " .. table.concat(parts, ", ") .. ".") end
end

local function SummaryReady(s)
    s.ready, s.building = true, false
    s.terms, s.known, s.job = nil, nil, nil
    if summary ~= s then return end
    if S.db.profile.scanFound and not s.said then
        s.said = true
        SayFound(s)
    end
end

local function BuildSummary(s)
    if s.ready or s.building then return end
    s.building = true
    local movers, yours = Movers(YourKeys(s), s.known)
    s.movers = movers
    -- A quick scan saw little: its new items were counted as they came, and its deals are among your items.
    if s.kind == "quick" then
        s.deals = yours
        return SummaryReady(s)
    end
    -- A full scan: every price seen today, for the deals.
    S.Market.Ensure(function()
        if summary ~= s then return end
        local keys, usual, _, days, count = S.Market.Index()
        local realm = S.Prices.Realm()
        local prices, today = realm and realm.p, S.Prices.Today()
        local IsDeal = S.Market.IsDeal
        local deals = 0
        s.job = S.Market.Each(count, function(i)
            if days[i] == today then
                local usualPrice = usual[i]
                if usualPrice > 0 and IsDeal(prices[keys[i]], usualPrice) then deals = deals + 1 end
            end
        end, function()
            s.deals = deals
            SummaryReady(s)
        end)
    end)
end

-- A scan ended. q: the quick scan it was.
Summarize = function(kind, q)
    local s = { kind = kind, seen = seen or 0, at = time(), searches = q and #q.terms or nil, terms = q and q.terms or nil,
        known = q and q.known or nil, fresh = q and q.fresh or nil }
    summary = s
    -- A quick scan counted its new items as they came; a full scan's are the items saved since it started.
    local before = not q and savedBefore or nil
    local function wanted()
        if summary ~= s or s.ready then return end
        if before then
            s.fresh = max(0, CountSaved() - before)
            before = nil
        end
        if S.db.profile.scanFound then BuildSummary(s) end
    end
    if writing then
        -- The prices say when they're written (see the listener at the end); the wait is for when they never do.
        summaryWaits = wanted
        C_Timer.After(SUMMARY_WAIT, function()
            if summaryWaits == wanted then
                summaryWaits = nil
                wanted()
            end
        end)
    else
        summaryWaits = nil
        wanted()
    end
end

---------------------------------------------------------------------------
-- The export: current prices as CSV, in name order, a part at a time: the game's text box is slow with a long text.
---------------------------------------------------------------------------
local EXPORT_PART = 5000 -- rows in one part
local exportJob
local exportSerial = 0 -- the export asked for last: an earlier one still getting ready gives way

local function ExportPart(order, from)
    local Prices = S.Prices
    local Quoted, Gold = S.CSVQuote, S.CSVGold
    local total = #order
    local to = min(total, from + EXPORT_PART - 1)
    local lines, dates = {}, {}
    if from == 1 then lines[1] = "Item,Price (gold),Usual price (gold),On sale,Last seen" end
    for i = from, to do
        local key = order[i]
        local price = Prices.Get(key)
        if price then
            local usual, day = Prices.Usual(key), Prices.LastDay(key)
            local seenOn = day and dates[day] or ""
            if day and seenOn == "" then
                seenOn = date("!%Y-%m-%d", (day + 18262) * 86400)
                dates[day] = seenOn
            end
            lines[#lines + 1] = Quoted(Prices.NameOf(key) or ("Item " .. tostring(key))) .. "," .. Gold(price) .. ","
                .. (usual and Gold(usual) or "") .. "," .. (Prices.Available(key) or "") .. "," .. seenOn
        end
    end
    local more = to < total
    K.Dialog({ title = total > EXPORT_PART and ("Copy this text (" .. from .. " to " .. to .. " of " .. total .. ")")
        or "Copy this text", multiline = true, inputText = table.concat(lines, "\n"), focus = true, wide = true,
        confirm = "Close", hideCancel = true, extra = more and "Next part" or nil,
        onExtra = more and function() ExportPart(order, to + 1) end or nil })
end

-- Shows this realm's prices as CSV to copy: item, price, usual price, how many are on sale and when it was last seen.
function Scan.Export()
    local realm = S.Prices.Realm()
    if not realm or next(realm.p) == nil then return S.Window.Status("No prices to export.") end
    S.Market.Stop(exportJob)
    exportSerial = exportSerial + 1
    local serial = exportSerial
    S.Window.Status("Getting the prices ready.")
    -- Named items in name order, then the ones whose names the game hasn't given yet.
    local order, covered = {}, {}
    S.Market.Ensure(function()
        if serial ~= exportSerial then return end
        local keys, _, _, _, count = S.Market.Index()
        local prices = realm.p
        local named = S.Prices.FindNames("", math.huge)
        exportJob = S.Market.Each(#named, function(i)
            local key = named[i]
            if prices[key] then
                order[#order + 1] = key
                covered[key] = true
            end
        end, function()
            exportJob = S.Market.Each(count, function(i)
                local key = keys[i]
                if not covered[key] then order[#order + 1] = key end
            end, function()
                exportJob = nil
                S.Window.Status("")
                ExportPart(order, 1)
            end)
        end)
    end)
end

function Scan.QuickKinds() return QUICK_KINDS end

-- Prices were written: run any pending scan summary for chat.
S.WhenOn(function()
    S.Prices.Listen("scan", function()
        local wanted = summaryWaits
        if wanted then
            summaryWaits = nil
            C_Timer.After(0, wanted)
        end
    end)
end)

S.WhenOff(function()
    summary, summaryWaits = nil, nil
    S.Market.Stop(exportJob)
    exportJob = nil
    exportSerial = exportSerial + 1
end)

S.Extend(function(args, option)
    args.general.args.prices.args.scanFound = option("toggle", "scanFound", "Scan Results in Chat", 5.2,
        { desc = "Items seen, prices saved and what changed, when a scan finishes." })
end)
