-- Rules for groups of items, and for one item on its own: what to post it for and how, and where else it goes (mailed
-- to another character, sold to a vendor). A group's rules are saved with the group (group.rule); an item's own take
-- their place for that item, saved for the realm by its price key (itemRules[realm][key]).
--   { min = , normal = , max = ,   prices: copper, or a formula's text (Formula.lua)
--     below = "min" | "normal" | "max" | "none",   what to do when the lowest price is under your minimum
--     alone = "normal" | "max" | "min",            what to post for when nobody else is selling
--     short = 1 | 2 | 3,       pass over auctions about to end: under 30 minutes, 2 hours, 8 hours
--     ignoreLow = true,        pass over auctions under your minimum
--     expiries = n,            stop posting once this many have expired since the last sale
--     bid = percent,           the starting bid, as a share of the buyout
--     cap = n,                 the most to have on sale
--     keep = n,                how many stay in your bags
--     duration = 1 | 2 | 3,
--     snipe = ,                the Sniper lists the item at or under this price: copper or a formula
--     mail = "Name",           a group's only: Mail Helper sends the group's items to this character
--     vendor = true }          a group's only: its items are sold at vendors
-- The Selling tab reads an item's rules as it's picked (R.Read) and prices it by them as its listing arrives (R.Price).
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local R = {}
S.Rules = R

local W = ns.Widgets
local K = S.Kit
local floor, ceil, max = math.floor, math.ceil, math.max

S.defaults.global.itemRules = {}
S.defaults.global.grades = {}
S.defaults.profile.sellPreset = "fair"

---------------------------------------------------------------------------
-- Built-in zero-config presets (implemented as first-class operations in the
-- single rule engine: one pricing model for both noobs and power users).
---------------------------------------------------------------------------
R.PRESET_ORDER = { "quick", "fair", "patient", "protected" }
-- duration: 1, 2 or 3 for 2, 8 or 24 hours, the only lengths the game has.
R.PRESETS = {
    quick = {
        key = "quick", name = "Quick", tag = "sells soonest",
        desc = "Matches the lowest price (gear goes 1% under it), above what a vendor pays. Skips auctions cheap enough to buy and sell again. Posts for 8 hours.",
        min = "vendorsell * 1.1",
        normal = "first(fmv, usual)",
        max = "first(fmv, usual) * 200%",
        below = "min", alone = "normal", duration = 2,
        lifoMatch = true, gearCut = 0.01, skipBait = false,
    },
    fair = {
        key = "fair", name = "Fair", tag = "right for most items",
        desc = "Skips auctions far under the rest and matches the lowest of the others, never under 70% of the usual price. Posts for 24 hours.",
        min = "max(vendorsell * 1.15, first(bandlo, fmv * 70%, usual * 70%))",
        normal = "first(fmv, usual)",
        max = "first(bandhi * 1.35, fmv * 160%, usual * 160%)",
        below = "min", alone = "normal", duration = 3,
        lifoMatch = true, gearCut = 0, skipBait = true,
    },
    patient = {
        key = "patient", name = "Patient", tag = "waits for a better price",
        desc = "Posts at 105% of the usual price when the lowest drops under 85% of it. Posts for 24 hours.",
        min = "max(vendorsell * 1.2, first(fmv * 85%, usual * 85%))",
        normal = "first(fmv * 105%, usual * 105%)",
        max = "first(fmv * 180%, usual * 180%)",
        below = "normal", alone = "normal", duration = 3,
        lifoMatch = true, gearCut = 0, skipBait = true,
    },
    protected = {
        key = "protected", name = "Protected", tag = "never sells cheap",
        desc = "Doesn't post while the lowest price is under 85% of the usual price. Posts for 24 hours.",
        min = "max(vendorsell * 1.2, first(fmv * 85%, usual * 85%))",
        normal = "first(fmv, usual)",
        max = "first(fmv * 150%, usual * 150%)",
        below = "none", alone = "normal", duration = 3,
        lifoMatch = true, gearCut = 0, skipBait = true,
    },
}

function R.ActivePreset()
    local key = S.db.profile.sellPreset or "fair"
    return R.PRESETS[key] or R.PRESETS.fair
end

---------------------------------------------------------------------------
-- Self-grading sell-through ledger (ultra-compact: open posts deleted on
-- resolution; 4 presets x 4 book-position buckets = max 32 integer counters).
---------------------------------------------------------------------------
-- The realm's name is asked for once: the Selling tab reads every bag item's rules on each bag change.
local function GradeStore(create)
    local mine = S.RealmStore("grades", create)
    if mine and not mine.open then mine.open, mine.grid = {}, {} end
    return mine
end

-- Position bucket: 1 = #1 (0 ahead), 2 = <=5% of book, 3 = <=20%, 4 = >20%.
function R.PositionBucket(ahead, totalQ)
    if not ahead or ahead <= 0 then return 1 end
    if not totalQ or totalQ <= 0 then return 2 end
    local share = ahead / totalQ
    if share <= 0.05 then return 2 end
    if share <= 0.20 then return 3 end
    return 4
end

-- The longest an auction can run (24 hours) and a day for its gold to arrive: after that nothing is coming, so an
-- open post nothing ever answered for is dropped rather than kept for good.
local OPEN_KEEP = 48 * 3600
local tidiedOpen = false

local function TidyOpen(store)
    if tidiedOpen or not store.open then return end
    tidiedOpen = true
    local now = GetServerTime()
    local cutoff = now - OPEN_KEEP
    for id, tag in pairs(store.open) do
        -- "preset:bucket" is one saved before posts recorded their time: it is given one now, rather than read as
        -- a post from 1970 and dropped. "preset:bucket:when" carries it.
        local _, _, when = tag:match("^([^:]+):([^:]+):(%d+)$")
        local at = when and tonumber(when)
        if not at then
            store.open[id] = (tag:match("^([^:]+:[^:]+)") or tag) .. ":" .. now
        elseif at < cutoff then
            store.open[id] = nil
        end
    end
end

function R.RecordOpenPost(auctionID, presetKey, bucket)
    if not auctionID then return end
    local store = GradeStore(true)
    if not store then return end
    TidyOpen(store)
    store.open[auctionID] = (presetKey or "fair") .. ":" .. (bucket or 1) .. ":" .. GetServerTime()
end

-- outcome: "sold" or "expired" counts; anything else ("cancelled", "unknown") only forgets the open post, which is
-- how an auction that ended out of sight leaves the ledger without being guessed at.
function R.ResolvePost(auctionID, outcome)
    if not auctionID then return end
    local store = GradeStore(false)
    if not (store and store.open) then return end
    local tag = store.open[auctionID]
    if not tag then return end
    store.open[auctionID] = nil
    if outcome ~= "sold" and outcome ~= "expired" then return end
    -- The grid counts preset and bucket; when the post was made isn't part of a cell.
    tag = tag:match("^([^:]+:[^:]+)") or tag
    local cell = store.grid[tag]
    if not cell then
        cell = { s = 0, e = 0 }
        store.grid[tag] = cell
    end
    if outcome == "sold" then cell.s = cell.s + 1 else cell.e = cell.e + 1 end
end

-- Returns per-preset totals and overall sell-through rate: { totalSold, totalExpired, byPreset = { [k] = { s, e } } }.
function R.Grades()
    local store = GradeStore(false)
    if not (store and store.grid) then return nil end
    local totalS, totalE = 0, 0
    local byPreset = {}
    for tag, cell in pairs(store.grid) do
        local preset = tag:match("^([^:]+):")
        if preset then
            local p = byPreset[preset]
            if not p then p = { s = 0, e = 0 }; byPreset[preset] = p end
            p.s = p.s + (cell.s or 0)
            p.e = p.e + (cell.e or 0)
            totalS = totalS + (cell.s or 0)
            totalE = totalE + (cell.e or 0)
        end
    end
    if totalS + totalE == 0 then return nil end
    return { sold = totalS, expired = totalE, byPreset = byPreset }
end

---------------------------------------------------------------------------
-- Saved rules
---------------------------------------------------------------------------
local function ItemRules(make) return S.RealmStore("itemRules", make) end

-- An item's own rules, by its price key; one that has since got a price per level or suffix still finds what was
-- saved under its item ID.
function R.OfItem(priceKey)
    local mine = priceKey and ItemRules()
    if not mine then return nil end
    local rule = mine[priceKey]
    if rule == nil and type(priceKey) == "string" then
        local id = tonumber(priceKey:match("^[sg]:(%d+):"))
        if id then rule = mine[id] end
    end
    return rule
end

function R.SetItem(priceKey, rule)
    local mine = ItemRules(rule ~= nil)
    if mine then mine[priceKey] = rule end
end

-- The first group with rules that holds an item, by the item's key in the groups ("2589:0:0:0").
function R.GroupOf(keyString)
    if not keyString then return nil end
    local groups = S.db.global.groups
    for i = 1, #groups do
        local group = groups[i]
        if group.rule and group.items[keyString] then return group end
    end
    return nil
end

-- The rules that apply to an item (its own, else its group's) and the group's name when they're a group's.
function R.For(item)
    local own = R.OfItem(item.priceKey)
    if own then return own, nil end
    local group = R.GroupOf(item.key)
    if group then return group.rule, group.name end
    return nil
end

---------------------------------------------------------------------------
-- Reading and pricing
---------------------------------------------------------------------------
-- Reads an item's rules into numbers for the item as it is now: item.rule (prices worked out from their formulas),
-- item.ruleFrom (its group's name) and item.ruleStop (why it isn't to be posted, when the rules say so). A minimum
-- price counts as the item's "Never post below", and the most to have on sale as its "Keep on sale", where the item
-- has none of its own. record: the item's figures from your history.
function R.Read(item, record)
    item.floorIsRule, item.ruleStop = nil, nil
    local raw, from = R.For(item)
    if not raw then
        item.rule, item.ruleFrom = nil, nil
        return
    end
    local rule = item.rule or {}
    local key = item.priceKey
    local Price = S.Formula.Price
    rule.min, rule.normal, rule.max = Price(raw.min, key), Price(raw.normal, key), Price(raw.max, key)
    rule.below, rule.alone, rule.short, rule.ignoreLow = raw.below, raw.alone, raw.short, raw.ignoreLow
    rule.bid, rule.keep, rule.duration, rule.cap = raw.bid, raw.keep, raw.duration, raw.cap
    item.rule, item.ruleFrom = rule, from
    if rule.min and (not item.floor or rule.min > item.floor) then item.floor, item.floorIsRule = rule.min, true end
    if raw.cap and not item.keep then item.keep = raw.cap end
    local expired = raw.expiries and record and record.expiredSince or 0
    if raw.expiries and expired >= raw.expiries then
        item.ruleStop = expired .. K.Plural(expired, " auction has", " auctions have") .. " expired since it last sold."
    end
end

local BELOW = {
    min = "The lowest is under your minimum. Priced at your minimum.",
    normal = "The lowest is under your minimum. Priced at your normal price.",
    max = "The lowest is under your minimum. Priced at your maximum.",
}
local ALONE = {
    normal = "No auctions. Priced at your normal price.",
    max = "No auctions. Priced at your maximum.",
    min = "No auctions. Priced at your minimum.",
}

-- Prices as the game takes them: materials in copper, the rest in whole silver. up: rounded up, for a minimum.
local function Round(copper, commodity, up)
    if commodity then return max(1, floor(copper)) end
    return max(100, (up and ceil(copper / 100) or floor(copper / 100)) * 100)
end

-- Whether an auction ends sooner than a rule's "short" choice lets count. Gear's rows carry the game's band of time
-- left, materials' rows the seconds.
local SHORT_SECONDS = { 1800, 7200, 28800 }
local function EndsSoon(row, short)
    if type(short) ~= "number" then return false end
    if row.band then return row.band < short end
    local limit = SHORT_SECONDS[short]
    return limit ~= nil and row.seconds ~= nil and row.seconds < limit
end

-- Whether rules pass over a listing that isn't yours: one about to end, or one under the minimum (least).
local function PassesOver(rule, row, least)
    return not row.owned and (EndsSoon(row, rule.short) or (rule.ignoreLow and least and row.price and row.price < least)) or false
end
R.PassesOver = PassesOver

-- The price an item's rules give it against what's listed. rows: its auctions, cheapest first; final: all of them have
-- come; same(row): whether a row is the same item as yours; undercut(price): what undercutting a price comes to.
-- Returns whether the rules priced it (false: the caller prices it its own way), the price (nil: leave it as it is),
-- a line saying what the rules did, and why it isn't to be posted when they say so.
function R.Price(item, rows, final, same, undercut)
    local rule = item.rule
    if not (rule and (rule.min or rule.normal or rule.max or rule.short)) then return false end
    local least, commodity = rule.min, item.commodity
    local lowest, mine
    for i = 1, #rows do
        local row = rows[i]
        local price = row.price
        if price and price > 0 and same(row) then
            -- Your own auction is matched, and nothing past it counts.
            if row.owned then
                lowest, mine = price, true
                break
            end
            if not PassesOver(rule, row, least) then
                lowest = price
                break
            end
        end
    end
    if not lowest then
        if not final then return true end
        local which = rule.alone or "normal"
        local price = rule[which]
        if not price then return false end
        return true, Round(price, commodity, which == "min"), ALONE[which]
    end
    local price = mine and lowest or undercut(lowest)
    if least and price < least then
        local below = rule.below or "min"
        if below == "none" then return true, nil, nil, "The lowest price is under your minimum." end
        local to = rule[below] or least
        return true, Round(max(to, least), commodity, true), BELOW[below]
    end
    if rule.max and price > rule.max then return true, Round(rule.max, commodity), "Lowered to your maximum." end
    return true, price
end

-- What undercutting a price comes to by the Selling settings, away from the Selling tab's own item (Selling.lua's
-- Undercut is the same sum for the item being posted).
function R.Undercut(price, commodity)
    local p = S.db.profile
    local cut
    if p.undercutMode == "static" then
        cut = p.undercutStatic * 100
        if cut > 0 and cut * 2 >= price then cut = commodity and 1 or 100 end
    else
        cut = price * p.undercutPercent / 100
    end
    return Round(price - cut, commodity)
end

-- Whether one of your auctions is priced well under what it could go for now: more than `percent` under what the
-- cheapest auction that isn't yours would be undercut to (or under what its rules post it for with nobody else
-- selling), so cancelling it and posting again earns more. Returns the price it would go up for, or nil.
-- item: { priceKey = , key = } of the auction; price: yours, each; nextPrice: the cheapest that isn't yours, or nil.
-- read: the item's rules were read into it by the call before (the same item's next auction), so they aren't again.
function R.RepostPrice(item, price, nextPrice, percent, commodity, read)
    if not read then
        item.floor, item.keep = nil, nil
        R.Read(item)
    end
    local rule = item.rule
    local target
    if nextPrice then
        target = R.Undercut(nextPrice, commodity)
    elseif rule then
        target = rule[rule.alone or "normal"]
    end
    if target and rule and rule.max and target > rule.max then target = rule.max end
    -- As it would be posted: gear in whole silver.
    if target then target = Round(target, commodity) end
    if not target or target <= price then return nil end
    if price >= target * (100 - percent) / 100 then return nil end
    return target
end

-- A rule's price in words, for the reasons below.
local PRICE_WORDS = { min = "the minimum", normal = "the normal price", max = "the maximum" }

---------------------------------------------------------------------------
-- Unified book-aware evaluation for both Post Scan and Single Item.
-- Uses custom item/group rule if present, else the chosen built-in preset.
-- Commodities match the lowest price by default (no undercut).
---------------------------------------------------------------------------
-- How long a post of this item runs: the item's own rule first (even one that only says where to mail), then
-- whatever prices it, then your setting. Post Scan works the deposit out before the price, and a deposit for a
-- different length than the post would be wrong in both the batch and your history, so both ask here.
function R.Duration(item, presetKey)
    local ruleRaw = R.For(item)
    local raw = ruleRaw
    if raw and not (raw.min or raw.normal or raw.max or raw.short) then raw = nil end
    raw = raw or R.PRESETS[presetKey] or R.ActivePreset()
    local length = (ruleRaw and ruleRaw.duration) or (raw and raw.duration) or S.db.profile.duration or 2
    -- The game takes 1, 2 or 3. A rule that somehow says otherwise would make every post of that item fail.
    return (length == 1 or length == 2 or length == 3) and length or 2
end

function R.Evaluate(item, rows, final, same, presetKey, deposit)
    local key = item.priceKey or item.itemID
    local metrics = S.Prices.Metrics(key)
    local ruleRaw, groupName = R.For(item)
    local customRaw = ruleRaw
    local preset = R.PRESETS[presetKey] or R.ActivePreset()
    -- A rule that names no price (one that only says where to mail, or a Sniper price) says nothing about pricing:
    -- the preset prices the item, as R.Price does for the same case. How long it posts for is still the rule's.
    if customRaw and not (customRaw.min or customRaw.normal or customRaw.max or customRaw.short) then
        customRaw, groupName = nil, nil
    end
    local raw = customRaw or preset
    local source = customRaw and (groupName and ("Group: " .. groupName) or "Item rule") or ("Preset: " .. preset.name)

    local Price = S.Formula.Price
    local minP = raw.min and Price(raw.min, key) or nil
    local normP = raw.normal and Price(raw.normal, key) or nil
    local maxP = raw.max and Price(raw.max, key) or nil
    if item.floor and (not minP or item.floor > minP) then minP = item.floor end

    -- Expiry cap or auction-cap check
    if item.ruleStop then
        return { action = "HOLD", price = nil, reason = item.ruleStop, source = source, metrics = metrics, preset = preset.key }
    end

    -- Filter matching rows into a compact view for book analysis
    local matched = {}
    if rows then
        for i = 1, #rows do
            local row = rows[i]
            if row.price and row.price > 0 and (not same or same(row)) then
                matched[#matched + 1] = row
            end
        end
    end

    local book = S.Prices.AnalyzeBook(matched, metrics, deposit)
    -- What it's priced against: the auctions your own rules don't pass over.
    local counted, priced = matched, book
    if customRaw and (raw.short or raw.ignoreLow) then
        counted = {}
        for i = 1, #matched do
            if not PassesOver(raw, matched[i], minP) then counted[#counted + 1] = matched[i] end
        end
        if #counted < #matched then priced = S.Prices.AnalyzeBook(counted, metrics, deposit) end
    end
    local commodity = item.commodity and true or false
    local suggested, reason, baitSkipped

    -- Check if our own auction is already cheapest on the book
    local ownLowest = counted[1] and counted[1].owned and counted[1].price

    if ownLowest then
        suggested = ownLowest
        reason = "Same as your own lowest auction"
    elseif priced then
        -- Only jump to the depth shelf when real bait listings (>20% under the shelf) exist; on a normal sloped book
        -- with no bait, match/undercut the actual lowest listing instead of landing behind 5% of total supply.
        -- Listings cheap enough to buy and resell are never matched, whatever the preset: the row says to buy them.
        local useShelf = (raw.skipBait ~= false or priced.snipeBait) and priced.baitQty > 0
        local basePrice = useShelf and priced.shelf or priced.lowest
        if useShelf then
            baitSkipped = priced.baitQty
        end
        -- LIFO commodities: match the shelf directly (0 undercut) unless user configured non-zero undercut.
        if commodity and raw.lifoMatch and (S.db.profile.undercutPercent or 0) == 0 and (S.db.profile.undercutStatic or 0) == 0 then
            suggested = Round(basePrice, true)
            reason = baitSkipped and ("Skipped " .. baitSkipped .. " far under the rest and matched the next lowest")
                or "Matched the lowest price"
        elseif not commodity and raw.gearCut and raw.gearCut > 0 and not customRaw then
            suggested = Round(basePrice * (1 - raw.gearCut), false)
            reason = "1% under the lowest price"
        else
            suggested = R.Undercut(basePrice, commodity)
            reason = baitSkipped and ("Skipped " .. baitSkipped .. " far under the rest and undercut the next lowest")
                or #counted < #matched and "Undercut the lowest price your rules count" or "Undercut the lowest price"
        end
    elseif final then
        local alone = raw.alone or "normal"
        local fallback = (alone == "max" and maxP) or (alone == "min" and minP) or normP or (metrics and metrics.valid and metrics.fmv)
        if fallback then
            suggested = Round(fallback, commodity, alone == "min")
            reason = (book and "Your rules pass over every auction, so it's at " or "Nobody else is selling, so it's at ")
                .. (metrics and metrics.valid and "the usual price"
                or PRICE_WORDS[alone] or PRICE_WORDS.normal)
        else
            local last = S.Selling.LastPost(key)
            if last and last.p and last.p > 0 then
                suggested = Round(last.p, commodity)
                reason = "Few sales, so it's the price you last posted at"
            else
                return { action = "SKIP", price = nil, reason = "No prices and nobody else is selling", source = source, book = book, metrics = metrics, preset = preset.key }
            end
        end
    else
        return { action = "SCANNING", price = nil, reason = "Reading the listings...", source = source, book = book, metrics = metrics, preset = preset.key }
    end

    -- Apply min / max guardrails
    if minP and suggested < minP then
        local below = raw.below or "min"
        if below == "none" then
            return {
                action = "HOLD", price = suggested, minPrice = minP,
                reason = "The lowest price is under the minimum (" .. K.Money(minP) .. ")",
                source = source, book = book, metrics = metrics, preset = preset.key,
            }
        end
        local lift = (below == "normal" and normP) or (below == "max" and maxP) or minP
        suggested = Round(max(lift, minP), commodity, true)
        reason = "Raised to " .. (PRICE_WORDS[below] or PRICE_WORDS.min) .. " (" .. K.Money(suggested) .. ")"
    elseif maxP and suggested > maxP then
        -- "Never post below" outranks a maximum: a floor above the cap holds the price up rather than being cut away.
        suggested = Round(maxP, commodity)
        if minP and suggested < minP then
            suggested = Round(minP, commodity, true)
            reason = "Kept at the minimum (" .. K.Money(suggested) .. ")"
        else
            reason = "Lowered to the maximum (" .. K.Money(maxP) .. ")"
        end
    end

    -- Compare against Vendor & Disenchant alternatives (never burn gold posting below vendor,
    -- nor lift an unsellable preset price over a live shelf that is already below vendor!)
    local itemID = item.itemID
    local vendor = itemID and select(11, C_Item.GetItemInfo(item.link or itemID)) or 0
    local netUnit = floor(suggested * S.AH_NET)
    local liveShelfNet = (book and book.shelf) and floor(book.shelf * S.AH_NET) or nil
    if vendor and vendor > 0 and (vendor >= netUnit or (not customRaw and liveShelfNet and vendor >= liveShelfNet)) then
        local betterBy = vendor - (liveShelfNet and liveShelfNet < netUnit and liveShelfNet or netUnit)
        return {
            action = "VENDOR", price = suggested, vendorPrice = vendor,
            reason = "A vendor pays " .. K.Money(max(0, betterBy)) .. " more than the auction after the cut",
            source = source, book = book, metrics = metrics, preset = preset.key,
        }
    end
    if item.link and (item.classID == 2 or item.classID == 4) then
        local deVal = S.Tooltip.DisenchantValue(item.link)
        if deVal and deVal > netUnit * 1.15 then
            return {
                action = "DISENCHANT", price = suggested, deValue = deVal,
                reason = "Disenchanting is worth about " .. K.Money(deVal) .. ", the auction " .. K.Money(netUnit)
                    .. " after the cut",
                source = source, book = book, metrics = metrics, preset = preset.key,
            }
        end
    end

    if netUnit < 1 then
        return {
            action = "HOLD", price = suggested,
            reason = "At " .. K.Money(suggested) .. " you'd get nothing after the cut",
            source = source, book = book, metrics = metrics, preset = preset.key,
        }
    end

    -- Compute honest book position bucket for self-grading ledger
    local ahead = 0
    if book and matched then
        for i = 1, #matched do
            local row = matched[i]
            if not row.owned and not row.account and row.price < suggested then
                ahead = ahead + max(0, (row.quantity or 1) - (row.ownedCount or 0))
            end
        end
    end
    local bucket = R.PositionBucket(ahead, book and book.totalQ or 0)

    -- A few far under the rest, cheap enough to buy and post again: the row says to.
    local action = (book and book.snipeBait) and "SNIPE_BAIT" or "POST"
    if action == "SNIPE_BAIT" then
        reason = "Buy the " .. book.baitQty .. " far under the rest for " .. K.Money(book.baitCost)
            .. " (about " .. K.Money(book.baitProfit) .. " profit), then post at " .. K.Money(suggested)
    end

    return {
        action = action,
        price = suggested,
        netUnit = netUnit,
        minPrice = minP,
        duration = R.Duration(item, presetKey),
        reason = reason,
        source = source,
        book = book,
        metrics = metrics,
        ahead = ahead,
        bucket = bucket,
        -- What priced it, which is what its sale grades: a rule of your own isn't a preset's doing.
        preset = not customRaw and preset.key or nil,
    }
end

---------------------------------------------------------------------------
-- Selling to vendors: the items of a group whose rules say so are sold at vendors, in the one sale Sell Junk and Sell
-- Clutter share (Automation.lua). That sale keeps what a Never sell list names, quest items and the bags you've told
-- the game not to sell from, and Shift skips it. This tweak already has its own events, so the seller is added by
-- hand instead of with the sale's Listen.
---------------------------------------------------------------------------
local Sale = ns.VendorSale
local Seller = { db = { profile = {} } }

S.defaults.profile.vendorChat = true

function Seller:IsEnabled()
    if not (S:IsEnabled() and S.db) then return false end
    local groups = S.db.global.groups
    for i = 1, #groups do
        local rule = groups[i].rule
        if rule and rule.vendor then return true end
    end
    return false
end

-- Once a scan: the item IDs with something to sell.
function Seller:PrepareSale()
    local ids = {}
    for _, group in ipairs(S.db.global.groups) do
        if group.rule and group.rule.vendor then
            for key in pairs(group.items) do
                local id = tonumber(key:match("^(%d+):"))
                if id then ids[id] = true end
            end
        end
    end
    return true, ids
end

-- The name of the vendor group a bag slot's item is in, by its whole key: gear of one ID comes in levels and suffixes
-- worth very different amounts, and only the one you put in the group goes. Groups are made of what can be auctioned,
-- so a soulbound one is never it.
local function VendorGroup(info, bag, slot)
    if info.isBound then return nil end
    local itemKey = C_AuctionHouse.GetItemKeyFromItem(ItemLocation:CreateFromBagAndSlot(bag, slot))
    if not itemKey then return nil end
    local key = S.Net.KeyString(itemKey)
    local groups = S.db.global.groups
    for i = 1, #groups do
        local group = groups[i]
        if group.rule and group.rule.vendor and group.items[key] then return group.name end
    end
    return nil
end

function Seller:SalePrice(info, bag, slot, ids)
    local itemID = info.itemID
    if ids and not ids[itemID] then return nil end
    local from = VendorGroup(info, bag, slot)
    if not from then return nil end
    local name, _, _, _, _, _, _, _, _, _, price = C_Item.GetItemInfo(itemID)
    if not name or (price or 0) <= 0 then return nil end
    return price, from
end

function Seller:Sold(sold)
    if not S.db.profile.vendorChat then return end
    local total = 0
    for _, sale in ipairs(sold) do total = total + sale.total end
    ns.HST:Print(string.format("Sold %d %s from your groups for %s.", #sold, #sold == 1 and "item" or "items",
        ns.Money(total)))
end

if Sale then
    Sale.sellers[#Sale.sellers + 1] = Seller
    S.On("MERCHANT_SHOW", function()
        if not IsShiftKeyDown() and Sale:Leads(Seller) then Sale:Open() end
    end)
    S.On("MERCHANT_CLOSED", function() Sale:Close() end)
    S.WhenOff(function() Sale:Left() end)
end

S.Extend(function(args, option)
    args.selling.args.flow.args.vendorChat = option("toggle", "vendorChat", "Vendor Chat Summary", 10,
        { desc = "What a visit sold from your groups set to sell to vendors, and for how much." })
end)

---------------------------------------------------------------------------
-- The editor: a card over the window for one group's rules or one item's.
---------------------------------------------------------------------------
local LEFT, ROW, WIDTH = 290, 34, 760
local BELOW_NAMES = { min = "Post at your minimum", normal = "Post at your normal price", max = "Post at your maximum",
    none = "Don't post" }
local BELOW_ORDER = { "min", "normal", "max", "none" }
local ALONE_NAMES = { normal = "Your normal price", max = "Your maximum", min = "Your minimum" }
local ALONE_ORDER = { "normal", "max", "min" }
local SHORT_NAMES = { [0] = "None", [1] = "30 minutes", [2] = "2 hours", [3] = "8 hours" }
local SHORT_ORDER = { 0, 1, 2, 3 }
local DURATION_ORDER = { 0, 1, 2, 3 }

local editor

local function Build()
    local P = K.Palette()
    local v = CreateFrame("Frame", nil, S.Window.frame)
    v:SetAllPoints()
    v:SetFrameLevel(S.Window.frame:GetFrameLevel() + 50)
    v:EnableMouse(true)
    W.Fill(v, P.veil, "BACKGROUND"):SetAllPoints()
    local card = CreateFrame("Frame", nil, v)
    card:SetPoint("CENTER")
    card:EnableMouse(true)
    K.Box(card, P.window, P.line)
    v.title = K.Text(card, "GameFontNormal", P.title)
    v.title:SetPoint("TOPLEFT", 16, -14)
    v.from = K.Text(card, "GameFontHighlightSmall", P.muted, "RIGHT")
    v.from:SetPoint("TOPRIGHT", -16, -16)
    v.fields = {}
    local add = { y = -44 }
    function add.caption(text)
        local c = K.Text(card, "GameFontHighlightSmall", P.text)
        c:SetPoint("TOPLEFT", 16, add.y - 5)
        c:SetWidth(LEFT - 24)
        c:SetText(text)
        return c
    end
    function add.next() add.y = add.y - ROW end
    function add.field(read, write) v.fields[#v.fields + 1] = { read = read, write = write } end
    function add.heading(text)
        add.y = add.y - 4
        local h = K.Text(card, "GameFontNormalSmall", P.accent)
        h:SetPoint("TOPLEFT", 16, add.y - 4)
        h:SetText(text)
        add.y = add.y - 22
        return h
    end
    v.prices = {}
    local function price(key, text)
        add.caption(text)
        local box = K.PriceInput(card, nil, WIDTH - LEFT - 252 - 8 - 16)
        box:SetPoint("TOPLEFT", LEFT, add.y)
        v.prices[#v.prices + 1] = box
        add.field(function(rule) box:SetSpec(rule[key]) end, function(rule) rule[key] = box:GetSpec() end)
        add.next()
    end
    local function choice(key, text, names, order, none)
        add.caption(text)
        local value
        local s = K.Select(card, function() return names, order end, function() return value end,
            function(picked) value = picked end)
        s:SetPoint("TOPLEFT", LEFT, add.y)
        s:SetWidth(252)
        add.field(function(rule)
            value = rule[key] or none
            s:Refresh()
        end, function(rule) if value ~= none then rule[key] = value else rule[key] = nil end end)
        add.next()
    end
    local function number(key, text, placeholder)
        add.caption(text)
        local box = K.Input(card, { numeric = true, width = 100, placeholder = placeholder })
        box:SetPoint("TOPLEFT", LEFT, add.y)
        add.field(function(rule) box:SetText(rule[key] or "") end, function(rule)
            local n = tonumber(box:GetText())
            rule[key] = n and n > 0 and floor(n) or nil
        end)
        add.next()
    end
    local function switch(key, text)
        add.caption(text)
        local s = W.Switch(card)
        s:SetPoint("TOPLEFT", LEFT, add.y - 1)
        local on = false
        s.onClick = function(now)
            on = now
            s:SetOn(now, true)
        end
        add.field(function(rule)
            on = rule[key] and true or false
            s:SetOn(on)
        end, function(rule) rule[key] = on or nil end)
        add.next()
    end

    add.heading("Price")
    price("min", "Minimum price")
    price("normal", "Normal price")
    price("max", "Maximum price")
    choice("below", "When the lowest price is under your minimum", BELOW_NAMES, BELOW_ORDER, "min")
    choice("alone", "With no auctions, post at", ALONE_NAMES, ALONE_ORDER, "normal")
    choice("short", "Ignore auctions with less time left than", SHORT_NAMES, SHORT_ORDER, 0)
    switch("ignoreLow", "Ignore auctions under your minimum")
    add.heading("Posting")
    local durations = S.DurationNames()
    durations[0] = "As in the settings"
    choice("duration", "Duration", durations, DURATION_ORDER, 0)
    number("bid", "Starting bid (% of buyout)")
    number("cap", "Most to have on sale", "No limit")
    number("keep", "Keep in your bags")
    number("expiries", "Stop posting after (expired auctions)", "Never")
    v.last = add.heading("Buying")
    price("snipe", "Sniper: buy at or under")
    -- The last two rows are a group's only: an item's own rules don't mail or sell it.
    v.short = -add.y + 56
    v.groupOnly = {}
    local mailCaption = add.caption("Mail to")
    local mail = K.Input(card, { width = 252, placeholder = "Character" })
    mail:SetPoint("TOPLEFT", LEFT, add.y)
    add.field(function(rule) mail:SetText(rule.mail or "") end, function(rule)
        local name = strtrim(mail:GetText())
        rule.mail = v.forGroup and name ~= "" and name or nil
    end)
    add.next()
    local vendorCaption = add.caption("Sell to vendors")
    local vendor, selling = W.Switch(card), false
    vendor:SetPoint("TOPLEFT", LEFT, add.y - 1)
    vendor.onClick = function(now)
        selling = now
        vendor:SetOn(now, true)
    end
    add.field(function(rule)
        selling = rule.vendor and true or false
        vendor:SetOn(selling)
    end, function(rule) rule.vendor = v.forGroup and selling or nil end)
    add.next()
    v.groupOnly[1], v.groupOnly[2], v.groupOnly[3], v.groupOnly[4] = mailCaption, mail, vendorCaption, vendor
    v.tall = -add.y + 56
    card:SetSize(WIDTH, v.tall)
    v.card = card

    local function close() v:Hide() end
    local save = K.Button(card, "Save", "primary")
    save:Fit(90)
    save:SetPoint("BOTTOMRIGHT", -16, 14)
    save:SetScript("OnClick", function()
        for _, box in ipairs(v.prices) do
            if box:HasProblem() then return S.Window.Status("One of the formulas can't be read.") end
        end
        local rule = {}
        for _, field in ipairs(v.fields) do field.write(rule) end
        if next(rule) == nil then rule = nil end
        v.save(rule)
        close()
    end)
    local cancel = K.Button(card, "Cancel")
    cancel:Fit(80)
    cancel:SetPoint("RIGHT", save, "LEFT", -6, 0)
    cancel:SetScript("OnClick", close)
    v.clear = K.Button(card, "")
    v.clear:SetPoint("BOTTOMLEFT", 16, 14)
    v.clear:SetScript("OnClick", function()
        v.save(nil)
        close()
    end)
    v.exportBtn = K.Button(card, "Export")
    v.exportBtn:Fit(64)
    v.exportBtn:SetPoint("RIGHT", cancel, "LEFT", -6, 0)
    v.exportBtn:SetScript("OnClick", function()
        local rule = {}
        for _, field in ipairs(v.fields) do field.write(rule) end
        local str = R.ExportRule(rule)
        K.Dialog({ title = "Export rules", text = "Copy this text to share or back up these rules:",
            input = true, inputText = str, confirm = "Close", onConfirm = function() end })
    end)
    v.importBtn = K.Button(card, "Import")
    v.importBtn:Fit(64)
    v.importBtn:SetPoint("RIGHT", v.exportBtn, "LEFT", -6, 0)
    v.importBtn:SetScript("OnClick", function()
        K.Dialog({ title = "Import rules", text = "Paste exported rules below. They start with HST-RULE1:",
            input = true, inputText = "", confirm = "Apply",
            onConfirm = function(_, text)
                local imported, err = R.ImportRule(text)
                if not imported then return S.Window.Status(err or "Those aren't exported rules.") end
                for _, field in ipairs(v.fields) do field.read(imported) end
                S.Window.Status("Rules imported. Click Save to keep them.")
            end })
    end)
    v:Hide()
    K.BackLayer(v, close)
    editor = v
end

-- Compact, safe, human-readable rule serialization (strict field allowlist, zero loadstring).
local EXPORT_KEYS = { "min", "normal", "max", "below", "alone", "short", "ignoreLow", "duration", "bid", "cap", "keep", "expiries", "snipe", "mail", "vendor" }
local BOOL_KEYS = { ignoreLow = true, vendor = true }
local NUM_KEYS = { short = true, duration = true, bid = true, cap = true, keep = true, expiries = true }
local PRICE_KEYS = { min = true, normal = true, max = true, snipe = true }
-- What the editor itself offers (BELOW_ORDER, ALONE_ORDER), and the largest each number can be: an imported rule can
-- only hold what you could have chosen yourself, so a shared string can't post an item at a price or a length the
-- game would refuse.
local ALLOWED_BELOW = { min = true, normal = true, max = true, none = true }
local ALLOWED_ALONE = { normal = true, max = true, min = true }
local NUM_MOST = { short = 3, duration = 3, bid = 100, cap = 10000, keep = 10000, expiries = 100 }
-- A shared rule saying nought for these means something no editor here can set and the game can't post: a length of
-- nought fails every post of that item, and a cap of nought holds it forever. Keeping nought of something is real.
local NUM_LEAST = { short = 1, duration = 1, bid = 0, cap = 1, keep = 0, expiries = 0 }

local function EscapeVal(s)
    return (tostring(s):gsub("%%", "%%25"):gsub(";", "%%3B"):gsub("=", "%%3D"):gsub("\n", ""))
end
local function UnescapeVal(s)
    return (s:gsub("%%3D", "="):gsub("%%3B", ";"):gsub("%%25", "%%"))
end

function R.ExportRule(rule)
    local parts = {}
    if type(rule) == "table" then
        for _, k in ipairs(EXPORT_KEYS) do
            local val = rule[k]
            if val ~= nil then
                if type(val) == "boolean" then
                    if val then parts[#parts + 1] = k .. "=1" end
                elseif type(val) == "number" or (type(val) == "string" and val ~= "") then
                    parts[#parts + 1] = k .. "=" .. EscapeVal(val)
                end
            end
        end
    end
    return "HST-RULE1:" .. table.concat(parts, ";")
end

function R.ImportRule(text)
    text = ns.Trim(text or "")
    local body = text:match("^HST%-RULE1:(.*)$")
    if not body then return nil, "Those aren't exported rules: they start with HST-RULE1:" end
    local rule = {}
    for pair in body:gmatch("[^;]+") do
        local k, raw = pair:match("^([A-Za-z]+)=(.*)$")
        if k and raw then
            local val = UnescapeVal(raw)
            if BOOL_KEYS[k] then
                rule[k] = (val == "1" or val == "true") or nil
            elseif NUM_KEYS[k] then
                local n = tonumber(val)
                -- n ~= n is a not-a-number, which no comparison catches.
                if n and n == n and n >= NUM_LEAST[k] and n <= NUM_MOST[k] then rule[k] = floor(n + 0.5) end
            elseif PRICE_KEYS[k] then
                local n = tonumber(val)
                if n then
                    -- A plain number out of range is refused outright: it also reads as a formula, which would let it
                    -- back in as text.
                    if n == n and n > 0 and n <= S.PRICE_MOST then rule[k] = floor(n + 0.5) end
                elseif val ~= "" and S.Formula.Compile(val) then
                    rule[k] = val
                end
            elseif k == "below" and ALLOWED_BELOW[val] then
                rule[k] = val
            elseif k == "alone" and ALLOWED_ALONE[val] then
                rule[k] = val
            elseif k == "mail" and val ~= "" then
                rule[k] = val
            end
        end
    end
    return rule
end

local EMPTY = {}

local function Open(title, from, rule, priceKey, clearText, save, forGroup)
    if not S.Window.frame then return end
    if not editor then Build() end
    local v = editor
    v.title:SetText(title)
    v.from:SetText(from or "")
    v.save = save
    v.forGroup = forGroup
    for _, part in ipairs(v.groupOnly) do part:SetShown(forGroup == true) end
    v.card:SetHeight(forGroup and v.tall or v.short)
    v.last:SetText(forGroup and "Buying, mail and vendors" or "Buying")
    for _, box in ipairs(v.prices) do box:SetKey(priceKey) end
    for _, field in ipairs(v.fields) do field.read(rule or EMPTY) end
    -- A window too short for the card shows it smaller.
    local room = S.Window.frame:GetHeight() - 16
    v.card:SetScale(math.min(1, room / v.card:GetHeight()))
    W.FitIcons(v.card)
    v.clear:SetShown(clearText ~= nil)
    if clearText then
        v.clear:SetText(clearText)
        v.clear:Fit(90)
    end
    v:Show()
end

local function Changed(priceKey)
    S.Selling.RulesChanged(priceKey)
    S.Auctions.RulesChanged()
    S.PostScan.RulesChanged(priceKey)
end

-- Opens the editor on a group's rules.
function R.EditGroup(group)
    Open("Rules for " .. group.name, nil, group.rule, nil, group.rule and "Remove rules" or nil, function(rule)
        group.rule = rule
        Changed()
    end, true)
end

-- Opens the editor on an item's own rules. An item in a group with rules starts from the group's.
function R.EditItem(item)
    local key = item.priceKey
    if not key then return end
    local own = R.OfItem(key)
    local group = R.GroupOf(item.key)
    Open("Rules for " .. (item.name or "this item"),
        not own and group and ("From the group " .. group.name) or nil,
        own or group and group.rule, key,
        own and (group and "Use the group's rules" or "Remove rules") or nil,
        function(rule)
            R.SetItem(key, rule)
            Changed(key)
        end)
end
