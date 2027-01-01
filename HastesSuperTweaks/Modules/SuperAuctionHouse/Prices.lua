-- The price database. Every realm keeps two flat tables, read without any work on tooltips:
--   p[key] = lowest price last seen, in copper
--   h[key] = "day:high:low:available:typical;..." newest day first, decoded only when someone asks. high and low are
--            the highest and lowest of the day's lowest prices, typical the middle price of the day's last full look
--            at its auctions (empty until one is seen; older days don't have it)
-- A key is an item ID (a number), "g:itemID:itemLevel" for gear priced by level, "s:itemID:suffix" for gear with a
-- suffix ("Cobalt Ring of Spirit", its own item at the auction house), or "p:speciesID" for a battle pet. An item's plain
-- key holds the lowest of its levels and suffixes.
-- g[itemID] marks items that have per-level keys, so tooltips only read an item's level when it can matter.
-- Realms you aren't on are packed into one string, so they cost little when the saved variables load.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local P = {}
S.Prices = P

local tonumber, floor, ceil, abs = tonumber, math.floor, math.ceil, math.abs
local log, exp, max, min = math.log, math.exp, math.max, math.min
local match, gmatch = string.match, string.gmatch
local find, byte, lower, sub = string.find, string.byte, string.lower, string.sub
-- How many days of prices are kept: the "Days of price history" setting.
local function HistoryDays() return S.db.profile.historyDays or 21 end
P.HistoryDays = HistoryDays
-- Gear at or above this level gets its own price per level; below it, levels don't change what an item sells for.
local GEAR_LEVEL = 168
P.GEAR_LEVEL = GEAR_LEVEL -- gear from this item level up is priced by level too
local BATCH = 400
local WRITE_MS = 2 -- how long a frame writes prices for
local WRITE_CHECK = 16 -- writes between looks at the clock
-- 2020-01-01, so a day number takes fewer characters.
local EPOCH_DAYS = 18262
local Encoding = C_EncodingUtil

local realm, realmName
local listeners = {}

local function Today() return floor(GetServerTime() / 86400) - EPOCH_DAYS end
P.Today = Today

-- Auction houses are shared across connected realms; the first name in order stands for all of them.
-- The game answers with an empty name until it knows the realm, which is no name at all: everything saved under
-- one went to a store of its own, away from this realm's (see Adopt).
-- WoW Forever's ruleset realms (ns.RealmName) are one auction house each and already stable: folding in the connected
-- realms' names would trade the ruleset back for a shard's name.
local RULESETS = { Normal = true, PvP = true, Roleplay = true, ["Roleplay PvP"] = true, Hardcore = true }

local function RealmName()
    local name = ns.RealmName()
    if not name then return nil end
    if RULESETS[name] and ns.RegionalNames() then return name end
    local connected = GetAutoCompleteRealms and GetAutoCompleteRealms()
    if connected and connected[1] then
        local first = name
        for _, other in ipairs(connected) do if other < first then first = other end end
        return first
    end
    return name
end

local function NewRealm() return { p = {}, h = {}, g = {} } end

-- A packed realm's tables, or nil if they can't be read.
local function Unpack(stored)
    if not (Encoding and Encoding.DecodeBase64 and Encoding.DeserializeCBOR) then return nil end
    local ok, value = pcall(function() return Encoding.DeserializeCBOR(Encoding.DecodeBase64(stored)) end)
    if not ok or type(value) ~= "table" then return nil end
    value.p, value.h, value.g = value.p or {}, value.h or {}, value.g or {}
    return value
end

local function Same(a, b)
    for key, value in pairs(a) do
        if b[key] ~= value then return false end
    end
    return true
end

P.RealmName = RealmName

-- Before the game knew the realm it answered with an empty name, and everything that session saw was saved under
-- it: prices, the ledger, this realm's rules and floors, and what each character owns and is worth. All of it is
-- this realm's, so it is taken back and the nameless store goes. Nothing of either side is thrown away.

-- A day of a key's history, by day number, from "day:high:low:available:typical;...".
local function ReadSeries(text, into)
    for segment in gmatch(text, "[^;]+") do
        local day, high, low, available, typical = match(segment, "^(%d+):(%d+):(%d+):(%d+):?(%d*)$")
        day = day and tonumber(day)
        if day then
            into[day] = { tonumber(high), tonumber(low), tonumber(available), tonumber(typical) }
        end
    end
    return into
end

-- Two histories of the same key, as one: a day both saw keeps the highest high and the lowest low, and the rest
-- from whichever store looked later. Days older than the history lasts are dropped, as the daily trim would.
local function MergeSeries(here, there, newer, today)
    local days, union = {}, {}
    ReadSeries(here, union)
    local theirs = ReadSeries(there, {})
    for day, one in pairs(theirs) do
        local mine = union[day]
        if not mine then
            union[day] = one
        else
            local late = newer and one or mine
            -- The most ever seen on sale that day, as a day's own writes keep it, and the typical price from
            -- whichever store looked later (a post writes no typical, so the other side's stands in).
            union[day] = { max(mine[1], one[1]), min(mine[2], one[2]), max(mine[3], one[3]),
                late[4] or mine[4] or one[4] }
        end
    end
    for day in pairs(union) do days[#days + 1] = day end
    table.sort(days, function(a, b) return a > b end)
    local cutoff, parts = today - HistoryDays(), {}
    for i = 1, #days do
        local day, one = days[i], union[days[i]]
        if day > cutoff or i == 1 then -- the newest day stays, as the trim keeps it for "last seen"
            parts[#parts + 1] = day .. ":" .. one[1] .. ":" .. one[2] .. ":" .. one[3]
                .. (one[4] and (":" .. one[4]) or "")
        end
    end
    -- Neither side could be read: this realm keeps the text it had rather than losing it to an empty one.
    return #parts > 0 and table.concat(parts, ";") or here
end

-- The newest day a key was seen on, from its history, or -1 while it has none.
local function NewestDay(text)
    local day = text and match(text, "^(%d+):")
    return day and tonumber(day) or -1
end

-- The counters the Grades card adds up: both stores' sold and expired counts are this realm's, so they are summed
-- rather than one kept and the other dropped.
local function AddGrades(into, from)
    for tag, cell in pairs(from) do
        local mine = into[tag]
        if type(mine) ~= "table" then
            into[tag] = cell
        elseif type(cell) == "table" then
            mine.s, mine.e = (mine.s or 0) + (cell.s or 0), (mine.e or 0) + (cell.e or 0)
        end
    end
end

-- Fills in what `into` has no record of. `deep` is how many levels of tables may be followed: a store of settings
-- is one level, since a field a record doesn't have means "not set" and filling it in would bring back a rule or
-- an alert the player cleared. A store of counts by day or by tag is deeper.
local function Fold(into, from, deep, depth)
    for key, value in pairs(from) do
        local there = into[key]
        if there == nil then
            into[key] = value
        elseif type(there) == "table" and type(value) == "table" and (depth or 0) + 1 < (deep or 1) then
            Fold(there, value, deep, (depth or 0) + 1)
        end
    end
end

-- A snapshot of one character (its auctions, its bags, its gold) is true at a moment: mixing two of them would
-- give rows another look had already finished with. The later one stands for the character.
local function Counted(record)
    local n = 0
    for _, part in pairs(record) do
        if type(part) == "table" then for _ in pairs(part) do n = n + 1 end end
    end
    return n
end

local function TakeNewer(all, name, nameless, stamp)
    for who, theirs in pairs(nameless) do
        local mine = all[name][who]
        if type(mine) ~= "table" or type(theirs) ~= "table" then
            all[name][who] = theirs
        else
            local at, was = tonumber(theirs[stamp]) or 0, tonumber(mine[stamp]) or 0
            -- Records from before this addon stamped them have no time to go by: the fuller one is the later one.
            local later = at > was or (at == 0 and was == 0 and Counted(theirs) > Counted(mine))
            local kept, dropped = later and theirs or mine, later and mine or theirs
            -- A record is counted in parts, each counted where that part is (bags at a bank aren't): a part the
            -- later look never saw is the earlier one's, and goes with it rather than being lost.
            for part, counts in pairs(dropped) do
                if type(counts) == "table" and kept[part] == nil then kept[part] = counts end
            end
            all[name][who] = kept
        end
    end
end

-- Two rows for one sale, read the way the History tab reads them: the kind, the item's name, the money and the
-- character, by first name when either has no surname (one arrived later for some rows, and only this realm's book was
-- rewritten). Then the letter decides, since its expiry is the letter's own; it can seem to move a little between
-- looks, so an hour is allowed, as History allows. A row with no letter matches only at the same second: two real sales
-- of one item for one price can't be told apart otherwise.
local SAME_LETTER = 3600
local function FirstName(who)
    if type(who) ~= "string" then return who end
    return who:match("^(%S+)") or who
end

local function SameCharacter(a, b)
    if a == b then return true end
    if type(a) ~= "string" or type(b) ~= "string" or (find(a, " ", 1, true) and find(b, " ", 1, true)) then return false end
    return FirstName(a) == FirstName(b)
end

local function SameRow(a, b)
    if not (a.k == b.k and a.g == b.g and a.n == b.n and SameCharacter(a.c, b.c)) then return false end
    -- Two letters naming different buyers are two sales, however alike the rest is, as History keeps them.
    if a.w and b.w and a.w ~= b.w then return false end
    local mine, theirs = tonumber(a.m), tonumber(b.m)
    if mine and theirs then
        return mine - theirs < SAME_LETTER and theirs - mine < SAME_LETTER
    end
    return a.t == b.t
end

-- How far apart two rows' letters are, for picking the nearest when several could be the same sale.
local function LetterGap(a, b)
    local mine, theirs = tonumber(a.m), tonumber(b.m)
    if not (mine and theirs) then return 0 end
    return mine > theirs and mine - theirs or theirs - mine
end

-- Each row of one store stands for one of the other's, never for several: a buyer who took three stacks at once
-- leaves three letters alike, and matching them all to one would throw two real sales away. The nearest letter is
-- taken, so three in a row pair off with their own.
local function FoldLedger(into, from)
    local had, taken = #into, nil
    for i = 1, #from do
        local row, at, gap = from[i], nil, nil
        for j = 1, had do
            if not (taken and taken[j]) and SameRow(into[j], row) then
                local apart = LetterGap(into[j], row)
                if not at or apart < gap then at, gap = j, apart end
            end
        end
        if at then
            taken = taken or {}
            taken[at] = true
            -- What each row knows of the sale: one noted when it happened has no buyer, and the letter's row says
            -- whether it was taken. Losing either makes History's own merge pass delete a real sale later.
            local mine = into[at]
            mine.w, mine.x, mine.m = mine.w or row.w, mine.x or row.x, mine.m or row.m
            mine.i, mine.q = mine.i or row.i, mine.q or row.q
        else
            into[#into + 1] = row
        end
    end
    table.sort(into, function(a, b) return (a.t or 0) < (b.t or 0) end)
end

-- Whether the nameless store is this realm's. Any realm's sessions could write to it, and prices from another one
-- would be wrong here and could never be told apart again: a character this realm already knows is the proof. A
-- realm with no characters of its own saved yet has nothing to be told apart from, so it takes it.
local function OursToTake(g, name)
    local named, me = false, ns.PlayerName()
    local ours, theirs = false, false
    for _, key in ipairs({ "owned", "worth", "alts" }) do
        local all = g[key]
        local nameless = type(all) == "table" and all[""]
        if type(nameless) == "table" then
            for who in pairs(nameless) do
                named = true
                if who == me or (type(all[name]) == "table" and all[name][who] ~= nil) then
                    ours = true
                else
                    -- Names are unique across the region here, so a character another realm has saved is that
                    -- realm's. A store holding both realms' sessions can't be split, so neither realm takes it:
                    -- it stays where it is, wrong for nobody, until there is a way to tell them apart.
                    for realm, records in pairs(all) do
                        if realm ~= "" and realm ~= name and type(records) == "table" and records[who] ~= nil then
                            theirs = true
                        end
                    end
                end
            end
        end
    end
    if theirs then return false end
    if ours then return true end
    -- It names nobody at all: there is nothing to say it isn't this realm's, and leaving it would lose it.
    return not named
end

local STORE_KEYS = { "realms", "owned", "alts", "watch", "worth", "itemRules", "grades", "floors",
    "keepOnSale", "lastPost", "ledger", "ledgerFrom", "ledgerMerged", "ledgerSoldFixed", "ledgerTwice", "tsmLedger" }

-- Whether anything at all was saved under a given realm key.
local function HasStore(g, src)
    for _, key in ipairs(STORE_KEYS) do
        local all = g[key]
        if type(all) == "table" and all[src] ~= nil then return true end
    end
    return false
end

-- Folds everything saved under `src` (either the nameless "" store or a legacy WoW Forever shard key like
-- "CAMWOWUS2Realm6PvP") into `name` / `here`, clearing `src` once merged.
local function AdoptKey(g, name, here, src)
    if src == name then return end
    local realms = g.realms
    local orphan = realms and realms[src]
    -- A store packed away by a later session is unpacked first. One this client can't read is kept aside, as
    -- Activate keeps a realm it can't read, and everything else saved under it is still taken back below.
    if type(orphan) == "string" then
        local packed = orphan
        orphan = Unpack(packed)
        if not orphan then
            local unread = g.unreadRealms or {}
            g.unreadRealms = unread
            unread[src] = unread[src] or packed
            realms[src] = nil
        end
    end
    if type(orphan) == "table" and type(here) == "table" then
        local today = Today()
        for key, text in pairs(orphan.h or {}) do
            local mine = here.h[key]
            -- Which store saw this item later decides what counts as current for it: a full scan is not the only
            -- way a price is written, so the stores' own scan times say nothing about one item.
            local later = NewestDay(text) > NewestDay(mine)
            local same = NewestDay(text) == NewestDay(mine)
            here.h[key] = mine and MergeSeries(mine, text, later, today) or text
            local price = orphan.p and orphan.p[key]
            if price then
                local hereP = here.p[key]
                if not hereP or later then here.p[key] = price
                elseif same then here.p[key] = min(hereP, price) end
            end
        end
        for key, price in pairs(orphan.p or {}) do
            if here.p[key] == nil then here.p[key] = price end
        end
        Fold(here.g, orphan.g or {})
        for _, key in ipairs({ "acc", "lastScanSize" }) do
            if here[key] == nil and orphan[key] ~= nil then here[key] = orphan[key] end
        end
        here.lastScan = max(here.lastScan or 0, orphan.lastScan or 0)
        realms[src] = nil
    end
    -- Settings and rules: a key either side has is kept; this realm's wins where both have one. A record of
    -- settings is taken whole or not at all (DEEP), since a field it doesn't have means the player cleared it.
    local DEEP = { worth = 3, grades = 3 }
    for _, key in ipairs({ "watch", "worth", "itemRules", "grades", "floors", "keepOnSale", "lastPost" }) do
        local all = g[key]
        local nameless = type(all) == "table" and all[src]
        if type(nameless) == "table" then
            if key == "lastPost" and type(all[name]) == "table" then
                for item, post in pairs(nameless) do
                    local mine = all[name][item]
                    if type(mine) ~= "table" or (tonumber(post.t) or 0) > (tonumber(mine.t) or 0) then
                        all[name][item] = post
                    end
                end
                nameless = {}
            end
            if type(all[name]) == "table" then
                if key == "grades" and type(all[name].grid) == "table" and type(nameless.grid) == "table" then
                    AddGrades(all[name].grid, nameless.grid)
                    nameless.grid = nil
                end
                Fold(all[name], nameless, DEEP[key] or 1)
            else
                all[name] = nameless
            end
            all[src] = nil
        end
    end
    -- Snapshots, taken whole (see TakeNewer).
    for _, pair in ipairs({ { "owned", "t" }, { "alts", "t" } }) do
        local all, stamp = g[pair[1]], pair[2]
        local nameless = type(all) == "table" and all[src]
        if type(nameless) == "table" then
            if type(all[name]) == "table" then TakeNewer(all, name, nameless, stamp) else all[name] = nameless end
            all[src] = nil
        end
    end
    -- Where the book starts (a reset): the later of the two, so letters the player cleared out don't come back.
    local from = g.ledgerFrom
    if type(from) == "table" and from[src] ~= nil then
        if type(from[name]) == "number" and type(from[src]) == "number" then
            from[name] = max(from[name], from[src])
        else
            from[name] = from[name] or from[src]
        end
        from[src] = nil
    end
    local ledger = g.ledger
    if type(ledger) == "table" and type(ledger[src]) == "table" then
        local merged = type(g.ledgerMerged) == "table" and g.ledgerMerged
        local fixed = type(g.ledgerSoldFixed) == "table" and g.ledgerSoldFixed
        local dropped = type(g.ledgerTwice) == "table" and g.ledgerTwice
        if type(ledger[name]) == "table" then
            FoldLedger(ledger[name], ledger[src])
            if merged and merged[src] ~= merged[name] then merged[name] = nil end
            -- The sold-totals repair runs again over the joined book when one side never had it; rows it already
            -- repaired are marked, so none is repaired twice.
            if fixed and fixed[src] ~= fixed[name] then fixed[name] = nil end
            if dropped and dropped[src] ~= dropped[name] then dropped[name] = nil end
        else
            ledger[name] = ledger[src]
            if merged then merged[name] = merged[src] end
            if fixed then fixed[name] = fixed[src] end
            if dropped then dropped[name] = dropped[src] end
        end
        ledger[src] = nil
    end
    if type(g.ledgerMerged) == "table" then g.ledgerMerged[src] = nil end
    if type(g.ledgerSoldFixed) == "table" then g.ledgerSoldFixed[src] = nil end
    if type(g.ledgerTwice) == "table" then g.ledgerTwice[src] = nil end
    -- How far TSM's accounting was read, by kind of row: the earlier of the two marks, so nothing either book is
    -- missing is skipped (rows read twice are recognised and not added again).
    local tsm = g.tsmLedger
    if type(tsm) == "table" and type(tsm[src]) == "table" then
        local mine = tsm[name]
        if type(mine) == "table" then
            for tag, mark in pairs(tsm[src]) do
                local have = mine[tag]
                if type(have) ~= "number" or (type(mark) == "number" and mark < have) then mine[tag] = mark end
            end
        else
            tsm[name] = tsm[src]
        end
    end
    if type(tsm) == "table" then tsm[src] = nil end
end

local function Adopt(name, here)
    local g = S.db.global
    if not (g and type(name) == "string" and name ~= "") then return end
    -- On WoW Forever, earlier builds keyed by shard name ("CAMWOWUS2Realm6PvP"). Fold any matching shard store into
    -- the stable ruleset key ("PvP") so existing prices and trade history carry over seamlessly.
    if ns.RegionalNames() then
        local suffix = name:gsub("%A", "")
        local legacy, seen = {}, {}
        for _, key in ipairs(STORE_KEYS) do
            local all = g[key]
            if type(all) == "table" then
                for k in pairs(all) do
                    if type(k) == "string" and k ~= name and not seen[k] then
                        -- The ruleset is the whole tail after the shard's number ("...Realm6PvP"), so a "PvP"
                        -- character doesn't take a Roleplay PvP shard's store ("...Realm6RoleplayPvP").
                        local tail = match(k, "^CAMWOW.*%d(%D*)$") or match(k, "^CAMWOW(%D*)$")
                        if tail and tail:gsub("%A", "") == suffix then
                            seen[k] = true
                            legacy[#legacy + 1] = k
                        end
                    end
                end
            end
        end
        for i = 1, #legacy do AdoptKey(g, name, here, legacy[i]) end
    end
    if HasStore(g, "") and OursToTake(g, name) then
        AdoptKey(g, name, here, "")
    end
end

-- This realm's tables. Cheap after the first call. Nil before the realm's name is known.
function P.Activate()
    if realm then return realm end
    realmName = RealmName()
    if not realmName then return nil end
    local realms = S.db.global.realms
    local stored = realms[realmName]
    if type(stored) == "string" then
        local packed = stored
        stored = Unpack(packed)
        if not stored then
            -- Starting over mustn't lose them: this realm's prices stay in the saved variables.
            local unread = S.db.global.unreadRealms or {}
            S.db.global.unreadRealms = unread
            unread[realmName] = unread[realmName] or packed
        end
    end
    realm = stored or NewRealm()
    realms[realmName] = realm
    Adopt(realmName, realm)
    return realm
end

-- Packs one realm you aren't on, each time the auction house opens, so a realm you've left stops costing load time.
function P.PackOtherRealm()
    if not (realmName and Encoding and Encoding.SerializeCBOR and Encoding.EncodeBase64) then return end
    for name, stored in pairs(S.db.global.realms) do
        if name ~= realmName and type(stored) == "table" and not stored.staysUnpacked then
            local ok, packed = pcall(function() return Encoding.EncodeBase64(Encoding.SerializeCBOR(stored)) end)
            -- Only what reads back the same replaces the tables.
            local back = ok and type(packed) == "string" and Unpack(packed)
            if back and Same(stored.p, back.p) and Same(stored.h, back.h) and Same(stored.g, back.g) then
                S.db.global.realms[name] = packed
            else
                stored.staysUnpacked = true
            end
            return
        end
    end
end

---------------------------------------------------------------------------
-- Reading
---------------------------------------------------------------------------
-- Local scan price only (ignores TSM Desktop App fallback).
function P.LocalGet(key)
    local r = realm or P.Activate()
    return r and r.p[key] or nil
end

-- The lowest price. In TSM mode TSM's lowest (DBMinBuyout) comes first and this realm's saved price fills in the
-- items TSM doesn't know; otherwise the saved price comes first and TSM fills in.
function P.Get(key)
    local C = S.Compat
    if C.TSMFirst() then
        local tsm = C.TSMPrice(key)
        if tsm then return tsm end
    end
    local r = realm or P.Activate()
    local localPrice = r and r.p[key]
    if localPrice then return localPrice end
    return C.TSMPrice(key)
end

-- TSM's market value for a key while TSM mode is on, else nil: what "usual" and "average" read first then.
function P.TSMValue(key)
    local C = S.Compat
    return C.TSMFirst() and C.TSMValue(key) or nil
end

-- A link's suffix ("of Spirit"), or nil.
local function SuffixOfLink(link)
    local suffix = tonumber(match(link, "item:%-?%d+:%-?%d*:%-?%d*:%-?%d*:%-?%d*:%-?%d*:(%-?%d+)"))
    return suffix ~= 0 and suffix or nil
end
P.SuffixOfLink = SuffixOfLink

function P.SuffixKey(itemID, suffix) return "s:" .. itemID .. ":" .. suffix end

-- The key for an item ID and, for an item that has per-level or per-suffix prices, its link.
local function ItemKey(r, itemID, link)
    local suffix = link and SuffixOfLink(link)
    if suffix then
        local key = "s:" .. itemID .. ":" .. suffix
        if r.p[key] then return key end
    end
    if link and r.g[itemID] then
        local level = C_Item.GetDetailedItemLevelInfo(link)
        if level then
            local key = "g:" .. itemID .. ":" .. level
            if r.p[key] then return key end
        end
    end
    return itemID
end

local function PetSpecies(link) return link and tonumber(match(link, "battlepet:(%d+)")) end
P.PetSpecies = PetSpecies

-- The key for a link: item or battle pet.
function P.KeyForLink(link)
    local r = realm or P.Activate()
    if not (r and link) then return nil end
    local species = PetSpecies(link)
    if species then return "p:" .. species end
    local itemID = tonumber(match(link, "item:(%d+)"))
    if not itemID then return nil end
    return ItemKey(r, itemID, link)
end

function P.PriceForLink(link)
    local key = P.KeyForLink(link)
    return key and P.Get(key) or nil, key
end

-- An item's history as it's saved: the same text means nothing about it changed.
function P.HistoryText(key)
    local r = realm or P.Activate()
    return r and r.h[key]
end

function P.ReadHistory(key)
    local r = realm or P.Activate()
    local text = r and r.h[key]
    local days = {}
    if not text then return days end
    for segment in gmatch(text, "[^;]+") do
        local day, high, low, available, typical = match(segment, "^(%d+):(%d+):(%d+):(%d+):?(%d*)")
        if day then
            days[#days + 1] = { day = tonumber(day), high = tonumber(high), low = tonumber(low),
                available = tonumber(available), typical = tonumber(typical) }
        end
    end
    return days
end

-- How many days ago the key was last seen, or nil.
function P.Age(key)
    local r = realm or P.Activate()
    local text = r and r.h[key]
    local day = text and match(text, "^(%d+):")
    return day and Today() - tonumber(day) or nil
end

-- The average of the daily lows over the last `days` days.
function P.Mean(key, days)
    local r = realm or P.Activate()
    local text = r and r.h[key]
    if not text then return nil end
    local since, total, count = Today() - days, 0, 0
    for segment in gmatch(text, "[^;]+") do
        local day, low = match(segment, "^(%d+):%d+:(%d+)")
        if day and tonumber(day) > since then
            total, count = total + tonumber(low), count + 1
        end
    end
    return count > 0 and floor(total / count) or nil
end

-- What a price is compared with: the average daily low over the a days before day `from`, and over the b days before
-- it (b can be left out). With no saved day among them, the nearest older one stands in, up to PAST_MOST days back;
-- nil with none. `from` is the day the price now is from: the item's newest saved day (P.LastDay) for a scanned price.
local PAST_MOST = 14
function P.Past(key, from, a, b)
    local r = realm or P.Activate()
    local text = r and r.h[key]
    if not text then return nil end
    b = b or a
    local far = max(a, b)
    local sumA, countA, sumB, countB = 0, 0, 0, 0
    local at = 1
    while true do
        local _, stop, day, low = find(text, "(%d+):%d+:(%d+):[^;]*", at)
        if not day then break end
        local age = from - tonumber(day)
        -- Newest day first: nothing past here counts.
        if age > far and (age > PAST_MOST or countA > 0 and countB > 0) then break end
        if age >= 1 then
            low = tonumber(low)
            if age <= a or countA == 0 and age <= PAST_MOST then sumA, countA = sumA + low, countA + 1 end
            if age <= b or countB == 0 and age <= PAST_MOST then sumB, countB = sumB + low, countB + 1 end
        end
        at = stop + 1
    end
    return countA > 0 and floor(sumA / countA) or nil, countB > 0 and floor(sumB / countB) or nil
end

-- The usual price: the average of the daily lows before the newest day, so a price that just moved is measured
-- against where it was. Falls back to TSM Desktop App DBMarket/DBHistorical when local history is thin; in TSM mode
-- TSM's market value comes first.
function P.Usual(key)
    local first = P.TSMValue(key)
    if first then return first end
    local r = realm or P.Activate()
    local text = r and r.h[key]
    if text then
        local total, count, index = 0, 0, 0
        for low in gmatch(text, "%d+:%d+:(%d+):") do
            index = index + 1
            if index > 1 then total, count = total + tonumber(low), count + 1 end
        end
        if count > 0 then return floor(total / count) end
    end
    local tsm = S.Compat.TSMData(key)
    return tsm and (tsm.market or tsm.historical or tsm.regionMarket) or nil
end

-- How far the price is from its usual one: -0.3 is 30% under. Nil without a usual price.
function P.Change(key)
    local price, usual = P.Get(key), P.Usual(key)
    if not (price and usual and usual > 0) then return nil end
    return (price - usual) / usual
end

-- 1 when the price is well over its usual one, -1 when well under, 0 otherwise.
local TREND = 0.1
function P.Trend(key)
    local change = P.Change(key)
    if not change then return 0 end
    return change >= TREND and 1 or change <= -TREND and -1 or 0
end

---------------------------------------------------------------------------
-- An item's usual price (FMV): the median of its last 14 days of prices, on a log scale with newer days counting
-- more, after dropping prices far from the rest (by their median absolute deviation, MAD). Also what the listings up
-- now say (how many there are, and the few priced far under the rest) and how far past estimates were off. Kept per
-- key until prices change, so rows and tooltips don't work it out again.
---------------------------------------------------------------------------
local FMV_MAX_AGE = 14         -- days included in FMV window
local FMV_HALF_LIFE = 3        -- recency decay half-life in days: w = 2^(-age/3)
local FMV_MIN_SIGMA = log(1.05) -- floor dispersion (5%) so flat markets don't reject 1% moves
local FMV_MAD_SCALE = 1.4826   -- Gaussian-consistent MAD multiplier
local FMV_KEEP_SIGMA = 3       -- outlier rejection cutoff: |x - m| <= 3s
local FMV_MIN_NEFF = 2.5       -- minimum effective sample size (sumW^2 / sumW2)
local FMV_MAX_FRESH = 3        -- newest sample must be <= 3 days old for valid FMV

local metricsCache, metricsCount = {}, 0
local METRICS_LIMIT = 800

-- Scratch arrays reused inside ComputeMetrics to avoid garbage allocation.
local scratchX, scratchW, scratchIdx, scratchDev = {}, {}, {}, {}

local function SortByScratchX(a, b) return scratchX[a] < scratchX[b] end
local function SortByScratchDev(a, b) return scratchDev[a] < scratchDev[b] end

-- Weighted median over indices[1..n] using values[idx] and weights[idx].
local function WeightedMedian(indices, values, weights, n, totalW, cmp)
    if n == 1 then return values[indices[1]] end
    table.sort(indices, cmp)
    local half = totalW * 0.5
    local acc = 0
    for i = 1, n do
        local idx = indices[i]
        acc = acc + weights[idx]
        if acc >= half then return values[idx] end
    end
    return values[indices[n]]
end

function P.ClearMetricsCache()
    if metricsCount > 0 then metricsCache, metricsCount = {}, 0 end
end

local function ApplyTSMMetrics(result, tsm, localPrice)
    if not tsm then return result end
    local fmv = tsm.market or tsm.regionMarket or tsm.historical
    if not fmv or fmv <= 0 then
        if result then result.tsm = tsm end
        return result
    end
    local ref = tsm.historical or tsm.regionMarket or tsm.minBuyout
    local spread = 0.15
    if ref and ref > 0 and ref ~= fmv then
        local diff = abs(ref - fmv) / fmv
        if diff > 0.10 then spread = diff < 0.45 and diff or 0.45 end
    end
    local bandLo = max(1, floor(fmv * (1 - spread) + 0.5))
    local bandHi = max(1, ceil(fmv * (1 + spread)))
    if result then
        result.tsm = tsm
        if not result.valid then
            result.fmv = fmv
            result.bandLo = bandLo
            result.bandHi = bandHi
            result.volatility = spread
            result.valid = true
            result.usual = result.usual or tsm.historical or tsm.market
            result.price = localPrice or tsm.minBuyout or fmv
            result.source = tsm.market and "TSM DBMarket" or "TSM Region"
            result.fromTSM = true
        end
        return result
    end
    return {
        fmv = fmv,
        bandLo = bandLo,
        bandHi = bandHi,
        volatility = spread,
        nEff = 0,
        n = 0,
        kept = 0,
        age = 0,
        valid = true,
        usual = tsm.historical or tsm.market,
        high = max(fmv, tsm.historical or fmv, tsm.minBuyout or fmv),
        low = min(fmv, tsm.minBuyout or fmv, tsm.historical or fmv),
        avail = 0,
        price = localPrice or tsm.minBuyout or fmv,
        source = tsm.market and "TSM DBMarket" or "TSM Region",
        fromTSM = true,
        tsm = tsm,
    }
end

-- Computes and caches full price metrics for a key:
--   { fmv, bandLo, bandHi, volatility, nEff, n, kept, age, valid, usual, high, low, avail, price, source, fromTSM, tsm }
-- Falls back to TSM Desktop App DBMarket/DBRegionMarketAvg when local history is missing or thin.
function P.Metrics(key)
    if key == nil then return nil end
    local cached = metricsCache[key]
    if cached ~= nil then return cached or nil end
    local r = realm or P.Activate()
    local localPrice = r and r.p[key]
    local text = r and r.h[key]
    local tsm = S.Compat.TSMData(key)
    -- In TSM mode TSM's figures stand for the item whenever it has a market value, its lowest price included; the
    -- saved history is read only for items TSM doesn't value.
    if tsm and (tsm.market or tsm.regionMarket or tsm.historical) and S.Compat.TSMFirst() then
        text = nil
        localPrice = tsm.minBuyout or localPrice
    end
    if not text then
        local result = ApplyTSMMetrics(nil, tsm, localPrice)
        if metricsCount >= METRICS_LIMIT then metricsCache, metricsCount = {}, 0 end
        metricsCache[key], metricsCount = result or false, metricsCount + 1
        return result
    end

    local today = Today()
    local n, totalW = 0, 0
    local minAge, latestAvail, usualSum, usualCount, segIdx = nil, 0, 0, 0, 0
    local allHigh, allLow = nil, nil
    local usedTypical = false

    for segment in gmatch(text, "[^;]+") do
        local dayStr, hiStr, loStr, avStr, typStr = match(segment, "^(%d+):(%d+):(%d+):(%d+):?(%d*)")
        if dayStr then
            segIdx = segIdx + 1
            local day = tonumber(dayStr)
            local hi = tonumber(hiStr)
            local lo = tonumber(loStr)
            local av = tonumber(avStr) or 0
            local typ = tonumber(typStr)
            if segIdx == 1 then latestAvail = av end
            if segIdx > 1 and lo and lo > 0 then
                usualSum, usualCount = usualSum + lo, usualCount + 1
            end
            if hi and (not allHigh or hi > allHigh) then allHigh = hi end
            if lo and lo > 0 and (not allLow or lo < allLow) then allLow = lo end

            local age = max(0, today - day)
            if not minAge or age < minAge then minAge = age end
            if age <= FMV_MAX_AGE then
                local obs = (typ and typ > 0) and typ or lo
                if typ and typ > 0 then usedTypical = true end
                if obs and obs > 0 then
                    n = n + 1
                    local w = 2 ^ (-age / FMV_HALF_LIFE)
                    scratchX[n], scratchW[n], scratchIdx[n] = log(obs), w, n
                    totalW = totalW + w
                end
            end
        end
    end
    for i = #scratchIdx, n + 1, -1 do scratchIdx[i] = nil end

    local fmv, bandLo, bandHi, volatility, nEff, kept = nil, nil, nil, nil, 0, 0
    local valid = false
    if n > 0 and totalW > 0 then
        local m = WeightedMedian(scratchIdx, scratchX, scratchW, n, totalW, SortByScratchX)
        for i = 1, n do
            scratchDev[i] = abs(scratchX[i] - m)
            scratchIdx[i] = i
        end
        local mad = WeightedMedian(scratchIdx, scratchDev, scratchW, n, totalW, SortByScratchDev)
        local s = max(FMV_MAD_SCALE * mad, FMV_MIN_SIGMA)
        local cutoff = FMV_KEEP_SIGMA * s

        local sumW, sumW2, sumWX = 0, 0, 0
        for i = 1, n do
            if scratchDev[i] <= cutoff then
                local w = scratchW[i]
                sumW = sumW + w
                sumW2 = sumW2 + w * w
                sumWX = sumWX + w * scratchX[i]
                kept = kept + 1
            end
        end
        if sumW > 0 and sumW2 > 0 then
            local meanLog = sumWX / sumW
            fmv = max(1, floor(exp(meanLog) + 0.5))
            bandLo = max(1, floor(exp(meanLog - s) + 0.5))
            bandHi = max(1, floor(exp(meanLog + s) + 0.5))
            volatility = exp(s) - 1
            nEff = (sumW * sumW) / sumW2
            valid = (nEff >= FMV_MIN_NEFF) and (minAge ~= nil and minAge <= FMV_MAX_FRESH)
        end
    end

    local result = {
        fmv = fmv,
        bandLo = bandLo,
        bandHi = bandHi,
        volatility = volatility,
        nEff = nEff,
        n = n,
        kept = kept,
        age = minAge,
        valid = valid,
        usual = usualCount > 0 and floor(usualSum / usualCount) or nil,
        high = allHigh,
        low = allLow,
        avail = latestAvail,
        price = localPrice,
        source = usedTypical and "typical" or "low",
    }
    result = ApplyTSMMetrics(result, tsm, localPrice)
    if metricsCount >= METRICS_LIMIT then metricsCache, metricsCount = {}, 0 end
    metricsCache[key], metricsCount = result, metricsCount + 1
    return result
end

-- Robust Fair Market Value in copper, or nil when thin/stale ("no market" is always nil).
function P.FMV(key)
    local m = P.Metrics(key)
    return m and m.valid and m.fmv or nil
end

-- Confidence band [FMV * e^-s, FMV * e^s], or nil when thin/stale.
function P.Band(key)
    local m = P.Metrics(key)
    if m and m.valid then return m.bandLo, m.bandHi end
    return nil
end

-- Self-grading FMV accuracy summary for this realm: { bias, mae, n } or nil.
function P.Accuracy()
    local r = realm or P.Activate()
    local acc = r and r.acc
    return acc and acc.n and acc.n > 0 and acc or nil
end

-- Order-Book Depth & Bait Analyzer (tiers ascending, excluding own/account auctions):
--   D = ceil(0.05 * Q) or dailyUnits when >= 5 ledger sales exist
--   Shelf P* = first tier with cumulative units C_k > D
--   Bait = tiers with price < 0.8 * P*
--   Snipe-Bait = profitable after 5% cut + deposit AND P* <= FMV * e^s (guards against post-crash stale walls)
-- Also identifies the largest supply wall and computes VWAP/reset cost to any target price.
-- Units listed by other sellers on one order-book row (a commodity tier can mix own + others).
local function OtherUnits(e)
    if e.account then return 0 end
    local qty = e.quantity or 1
    if e.owned then return max(0, qty - (e.ownedCount or qty)) end
    return max(0, qty - (e.ownedCount or 0))
end

function P.AnalyzeBook(rows, fmvMetrics, deposit, dailyUnits)
    if not rows or #rows == 0 then return nil end
    local totalQ, lowestPrice, tierCount = 0, nil, 0
    local wallPrice, wallQty = nil, 0
    for i = 1, #rows do
        local e = rows[i]
        local free = OtherUnits(e)
        if free > 0 and e.price and e.price > 0 then
            totalQ = totalQ + free
            tierCount = tierCount + 1
            if not lowestPrice or e.price < lowestPrice then lowestPrice = e.price end
            if free > wallQty then wallQty, wallPrice = free, e.price end
        end
    end
    if totalQ == 0 or not lowestPrice then return nil end

    local depthD = dailyUnits and dailyUnits > 0 and ceil(dailyUnits) or max(1, ceil(totalQ * 0.05))
    local cum, shelfPrice, thin = 0, nil, false
    for i = 1, #rows do
        local e = rows[i]
        local free = OtherUnits(e)
        if free > 0 and e.price and e.price > 0 then
            cum = cum + free
            if cum > depthD then
                shelfPrice = e.price
                break
            end
        end
    end
    if not shelfPrice then
        shelfPrice = lowestPrice
        thin = true
    end

    local baitCutoff = shelfPrice * 0.8
    local baitQty, baitCost, baitProfit = 0, 0, 0
    local netShelf = shelfPrice * S.AH_NET
    for i = 1, #rows do
        local e = rows[i]
        local free = OtherUnits(e)
        if free > 0 and e.price and e.price > 0 then
            if e.price < baitCutoff then
                baitQty = baitQty + free
                baitCost = baitCost + free * e.price
                baitProfit = baitProfit + free * (netShelf - e.price)
            else
                break
            end
        end
    end
    baitProfit = floor(baitProfit - (deposit or 0))
    local fmvSafe = fmvMetrics and fmvMetrics.valid and fmvMetrics.bandHi and shelfPrice <= fmvMetrics.bandHi or false
    local snipeBait = baitQty > 0 and baitProfit > 0 and fmvSafe

    return {
        totalQ = totalQ,
        tierCount = tierCount,
        lowest = lowestPrice,
        shelf = shelfPrice,
        depthD = depthD,
        thin = thin,
        baitQty = baitQty,
        baitCost = baitCost,
        baitProfit = baitProfit,
        snipeBait = snipeBait,
        wallPrice = wallPrice,
        wallQty = wallQty,
        wallShare = totalQ > 0 and (wallQty / totalQ) or 0,
    }
end

-- Computes exact cost and break-even units to buy out every tier strictly below targetPrice.
function P.ResetSim(rows, targetPrice)
    if not rows or not targetPrice or targetPrice <= 0 then return nil end
    local qty, cost = 0, 0
    for i = 1, #rows do
        local e = rows[i]
        local free = OtherUnits(e)
        if free > 0 and e.price and e.price > 0 then
            if e.price >= targetPrice then break end
            qty = qty + free
            cost = cost + free * e.price
        end
    end
    if qty == 0 then return nil end
    local netEach = floor(targetPrice * S.AH_NET)
    local grossNet = qty * netEach
    local profit = grossNet - cost
    local breakEven = netEach > 0 and ceil(cost / netEach) or qty
    return {
        qty = qty,
        cost = cost,
        avgCost = floor(cost / qty + 0.5),
        target = targetPrice,
        netEach = netEach,
        profit = profit,
        breakEven = breakEven,
    }
end

-- The daily lows, oldest first, for a sparkline; nil for an item seen on one day only. The list is shared and kept
-- until prices change: read it, don't change it.
local series, seriesCount = {}, 0
local SERIES_LIMIT = 600
function P.Series(key)
    local known = series[key]
    if known ~= nil then return known or nil end
    local r = realm or P.Activate()
    local text = r and r.h[key]
    local list = false
    if text and find(text, ";", 1, true) then
        list = {}
        for low in gmatch(text, "%d+:%d+:(%d+):") do list[#list + 1] = tonumber(low) end
        local n = #list
        for i = 1, floor(n / 2) do list[i], list[n + 1 - i] = list[n + 1 - i], list[i] end
    end
    if seriesCount >= SERIES_LIMIT then series, seriesCount = {}, 0 end
    series[key], seriesCount = list, seriesCount + 1
    return list or nil
end

-- The day a key was last seen on, as a day number (P.Today), or nil.
function P.LastDay(key)
    local r = realm or P.Activate()
    local text = r and r.h[key]
    local day = text and match(text, "^(%d+):")
    return day and tonumber(day) or nil
end

-- How many were available the last time the key was seen, or nil.
function P.Available(key)
    local r = realm or P.Activate()
    local text = r and r.h[key]
    local available = text and match(text, "^%d+:%d+:%d+:(%d+)")
    return available and tonumber(available) or nil
end

-- This realm's tables, for walking every price a batch at a time: p (lowest prices) and h (histories), by key.
function P.Realm() return realm or P.Activate() end

-- How many prices are saved for this realm. Counted once and kept until something writes a price: the Desk asks on
-- every refresh, and a full scan's store holds tens of thousands of keys.
local savedCount
function P.SavedCount()
    if savedCount then return savedCount end
    local r = P.Activate()
    -- Before the game can name the realm there is no store to count: nothing is kept, or the window would say no
    -- prices are saved for the rest of the session.
    if not r then return 0 end
    local count = 0
    for _ in pairs(r.p) do count = count + 1 end
    savedCount = count
    return count
end

function P.Summary()
    local count = P.SavedCount()
    return string.format("%s %s saved for %s.", FormatLargeNumber(count),
        count == 1 and "price" or "prices", realmName or "this realm"), count
end

function P.LastScan() local r = P.Activate(); return r and r.lastScan or 0 end
function P.LastReplicate() local r = P.Activate(); return r and r.lastReplicate or 0 end
-- How many items the last full scan found, for judging how far along the next one is.
function P.LastScanSize() local r = P.Activate(); return r and r.lastScanSize or 0 end
function P.SetLastScan(replicate, size)
    local r = P.Activate()
    if not r then return end
    r.lastScan = time()
    r.lastScanSize = size
    if replicate then r.lastReplicate = r.lastScan end
end
function P.MarkReplicate()
    local r = P.Activate()
    if r then r.lastReplicate = time() end
end
function P.ResetScanTimer()
    local r = P.Activate()
    if r then r.lastScan, r.lastReplicate = 0, 0 end
end
local pending, pendingAt, pendingEnd, running = {}, 1, 0, false
local plainSeen, plainFrom, plainQty = {}, {}, {}

function P.ResetRealm()
    if not P.Activate() then return end
    savedCount = nil
    -- Writes still waiting were for the old tables.
    wipe(pending)
    pendingAt, pendingEnd = 1, 0
    P.ForgetPlain()
    realm = NewRealm()
    S.db.global.realms[realmName] = realm
    if metricsCount > 0 then metricsCache, metricsCount = {}, 0 end
    -- The copy kept of prices that couldn't be read (see P.Activate) is this realm's too.
    local unread = S.db.global.unreadRealms
    if unread then unread[realmName] = nil end
    S.Tooltip.Forget()
    P.Fire()
end

---------------------------------------------------------------------------
-- Writing
---------------------------------------------------------------------------
-- Drops days past the history's length. Called only when a new day starts, so a key is trimmed once a day at most.
local function Trim(text, today)
    local kept, cutoff = nil, today - HistoryDays()
    for segment in gmatch(text, "[^;]+") do
        local day = tonumber(match(segment, "^%d+"))
        if day and day > cutoff then kept = kept and (kept .. ";" .. segment) or segment end
    end
    return kept
end

local trimRealm, trimKey
local trimAgain = false -- a new item was saved: the trim starts over, once the writes stop

local function Day(today, high, low, available, typical)
    return today .. ":" .. high .. ":" .. low .. ":" .. available .. (typical and (":" .. typical) or "")
end

-- How many of a day's first prices are graded against the FMV that stood for them (see Write). An estimate of the
-- bias and the error only needs a sample: grading every key would read every history, and ask TSM once per item,
-- on the one scan that sees the whole auction house.
-- GRADE_TRIES bounds the reading as well as the grading: with no valid FMV yet (a first scan, or a history older than
-- FMV_MAX_FRESH days) every key would otherwise be read in full for a grade it can't give.
local GRADE_SAMPLE, GRADE_TRIES = 32, 200
local gradeDay, gradeLeft, gradeTries = nil, 0, 0

-- typical: 0 when this sighting has none.
local function Write(r, key, price, available, today, typical)
    r.p[key] = price
    typical = typical > 0 and typical or nil
    local text = r.h[key]
    if not text then
        r.h[key] = Day(today, price, price, available, typical)
        -- A new key can move the others in the table, so a trim walking it starts over.
        if trimRealm == r then trimKey, trimAgain = nil, true end
        return
    end
    local day, high, low, seen, was, rest = match(text, "^(%d+):(%d+):(%d+):(%d+):?(%d*)(.*)$")
    if tonumber(day) == today then
        high, low, seen, was = tonumber(high), tonumber(low), tonumber(seen), tonumber(was)
        if price > high or price < low or available > seen or (typical and typical ~= was) then
            r.h[key] = Day(today, price > high and price or high, price < low and price or low,
                available > seen and available or seen, typical or was) .. rest
        end
    else
        -- Self-grading FMV accuracy: when a new day starts with a typical price, compare against prior valid FMV.
        if typical and typical > 0 then
            if gradeDay ~= today then
                gradeDay, gradeLeft, gradeTries = today, GRADE_SAMPLE, GRADE_TRIES
            end
        end
        if typical and typical > 0 and gradeLeft > 0 and gradeTries > 0 then
            gradeTries = gradeTries - 1
            local prev = P.Metrics(key)
            if prev and prev.valid and prev.fmv and prev.fmv > 0 then
                -- Only a key that could be graded spends the day's sample; new and thin items would use it all up.
                gradeLeft = gradeLeft - 1
                local e = log(typical / prev.fmv)
                local acc = r.acc
                if not acc then
                    r.acc = { bias = e, mae = abs(e), n = 1 }
                else
                    local alpha = acc.n < 16 and (1 / (acc.n + 1)) or 0.0625
                    acc.bias = acc.bias + alpha * (e - acc.bias)
                    acc.mae = acc.mae + alpha * (abs(e) - acc.mae)
                    acc.n = acc.n + 1
                end
            end
        end
        local older = Trim(text, today)
        local head = Day(today, price, price, available, typical)
        r.h[key] = older and (head .. ";" .. older) or head
    end
end

-- What's waiting to be written, four values per price (declared above, for ResetRealm). Turned off, the writing
-- stops, and what's left waits for the next price saved.
local function Flush()
    local r = S:IsEnabled() and P.Activate()
    if not r then running = false; return end
    local today, deadline, written = Today(), debugprofilestop() + WRITE_MS, 0
    local at = pendingAt
    while at <= pendingEnd do
        Write(r, pending[at], pending[at + 1], pending[at + 2], today, pending[at + 3])
        at = at + 4
        written = written + 1
        if written % WRITE_CHECK == 0 and debugprofilestop() > deadline then break end
    end
    pendingAt = at
    if pendingAt > pendingEnd then
        pendingAt, pendingEnd, running = 1, 0, false
        wipe(pending)
        S.Tooltip.Forget()
        S.Tooltip.RefreshShown()
        P.Fire()
    else
        C_Timer.After(0, Flush)
    end
end

-- The middle of the first n prices in a list, which it sorts: the typical price of a look at all of an item's auctions.
function P.Middle(list, n)
    if n == 0 then return nil end
    for i = #list, n + 1, -1 do list[i] = nil end
    table.sort(list)
    return n % 2 == 1 and list[(n + 1) / 2] or floor((list[n / 2] + list[n / 2 + 1]) / 2)
end

-- Saves a price for a key, and the middle price of its auctions when they were all seen. Writes wait for the next frame
-- and take a moment of each, so a whole scan's worth doesn't hitch.
function P.Record(key, price, available, typical)
    if not S.db.profile.record or not key or not price or price <= 0 then return end
    pending[pendingEnd + 1], pending[pendingEnd + 2], pending[pendingEnd + 3] = key, price, available or 0
    pending[pendingEnd + 4] = typical or 0
    pendingEnd = pendingEnd + 4
    if not running then
        running = true
        C_Timer.After(0, Flush)
    end
end

-- The lowest of an item's levels and suffixes seen since the auction house opened or a scan began, for its plain key,
-- and which of them it was (a level, or a suffix and a half, so the two can't be mistaken): when that one is seen
-- again at another price, the plain key follows it up as well as down.
function P.ForgetPlain()
    wipe(plainSeen)
    wipe(plainFrom)
    wipe(plainQty)
end

-- Keep single-variant items flat. Only a second variant needs tables, and only a rise in the
-- cheapest one's price needs a walk through the others to find the new winner and its quantity.
local function RecordPlain(itemID, variant, price, available)
    local winner, prices, quantities = plainFrom[itemID], plainSeen[itemID], plainQty[itemID]
    if type(prices) ~= "table" then
        if not winner or winner == variant then
            plainFrom[itemID], plainSeen[itemID], plainQty[itemID] = variant, price, available
            return P.Record(itemID, price, available)
        end
        prices, quantities = { [winner] = prices }, { [winner] = quantities }
        plainSeen[itemID], plainQty[itemID] = prices, quantities
    end
    local lowest = prices[winner]
    prices[variant], quantities[variant] = price, available
    if variant ~= winner then
        if price >= lowest then return end
        winner = variant
    elseif price > lowest then
        for other, cost in pairs(prices) do
            if cost < price then winner, price = other, cost end
        end
    end
    plainFrom[itemID] = winner
    P.Record(itemID, price, quantities[winner])
end

-- Saves a price for one item level of gear, leaving the item's plain key alone.
function P.RecordLevel(itemID, level, price, available, typical)
    local r = P.Activate()
    if r then r.g[itemID] = true end
    P.Record("g:" .. itemID .. ":" .. level, price, available, typical)
end

-- Saves what an auction listing or browse result says of an item key.
function P.RecordItemKey(itemKey, price, available, typical)
    if not S.db.profile.record or not price or price <= 0 then return end
    if itemKey.battlePetSpeciesID and itemKey.battlePetSpeciesID ~= 0 then
        return P.Record("p:" .. itemKey.battlePetSpeciesID, price, available, typical)
    end
    local level = itemKey.itemLevel
    local suffix = itemKey.itemSuffix
    if suffix and suffix ~= 0 then
        P.Record("s:" .. itemKey.itemID .. ":" .. suffix, price, available, typical)
        return RecordPlain(itemKey.itemID, suffix + 0.5, price, available)
    elseif level and level >= GEAR_LEVEL then
        P.RecordLevel(itemKey.itemID, level, price, available, typical)
        return RecordPlain(itemKey.itemID, level, price, available)
    end
    P.Record(itemKey.itemID, price, available, typical)
end

-- Your own new lowest price counts at once. Only a price seen at this auction house counts as the one to beat:
-- TSM's snapshot is someone else's reading, and would keep your own post out of the history.
function P.RecordPosted(key, price)
    local known = P.LocalGet(key)
    if not known or price < known then P.Record(key, price, 0) end
end

-- Items not seen for longer than the history lasts keep only their last day, for "Last seen". Once a day, a batch a
-- frame, while the tweak is on.
local function TrimStep()
    local r = trimRealm
    if r ~= realm or not S:IsEnabled() then trimRealm, trimKey = nil, nil; return end
    if trimAgain then
        trimAgain = false
        return C_Timer.After(1, TrimStep)
    end
    local h, key, today = r.h, trimKey, Today()
    local cutoff = today - HistoryDays()
    for _ = 1, BATCH do
        local text
        key, text = next(h, key)
        if key == nil then
            trimRealm, trimKey, r.trimmedOn = nil, nil, today
            return
        end
        local last, rest = match(text, "^([^;]+);(.*)$")
        -- A segment whose day won't read is left alone: comparing it would stop the trim for the whole realm.
        local day = rest and tonumber(match(last, "^%d+"))
        if day and day <= cutoff then h[key] = last end
    end
    trimKey = key
    C_Timer.After(0, TrimStep)
end

function P.TrimOld()
    local r = P.Activate()
    if not r or trimRealm or r.trimmedOn == Today() then return end
    trimRealm, trimKey = r, nil
    C_Timer.After(0, TrimStep)
end

function P.Listen(id, fn) listeners[id] = fn end
function P.Fire()
    if seriesCount > 0 then series, seriesCount = {}, 0 end
    if metricsCount > 0 then metricsCache, metricsCount = {}, 0 end
    savedCount = nil
    -- One listener's error shows, and the others still hear the change.
    for _, fn in pairs(listeners) do securecallfunction(fn) end
end

---------------------------------------------------------------------------
-- Vendors: what they charge, for working out crafting costs. Read once per visit.
---------------------------------------------------------------------------
function P.ReadMerchant()
    local count = GetMerchantNumItems and GetMerchantNumItems() or 0
    local info = C_MerchantFrame and C_MerchantFrame.GetItemInfo
    local vendor = S.db.global.vendor
    for i = 1, count do
        local itemID = GetMerchantItemID and GetMerchantItemID(i)
        local price, quantity, available, extended
        if info then
            local item = info(i)
            if item then price, quantity, available, extended = item.price, item.stackCount, item.numAvailable, item.hasExtendedCost end
        elseif GetMerchantItemInfo then
            local _
            _, _, price, quantity, available, _, _, extended = GetMerchantItemInfo(i)
        end
        -- Limited stock doesn't price a recipe, and neither do tokens.
        if itemID and price and price > 0 and quantity and quantity > 0 and available == -1 and not extended then
            vendor[itemID] = floor(price / quantity + 0.5)
        end
    end
end

function P.VendorCost(itemID) return S.db.global.vendor[itemID] end

---------------------------------------------------------------------------
-- Names: finding an item with nothing but what's saved, for suggestions while typing and for browsing away from an
-- auction house. names[key] is the item's quality digit and name ("2Frilled Lichen"), for an item ID or "p:speciesID",
-- shared by all realms. The lowercase index is made the first time someone searches.
---------------------------------------------------------------------------
local NAME_BATCH, NAME_GAP, NAME_RETRY, NAME_PASSES = 40, 0.1, 2, 3
-- The index: every key, in name order, and its name in lowercase at the same place. learned: the keys named since, which
-- go in at the next search.
local lowers, indexKeys
local learned = {}
-- Keys found by exact name (false: no item has it), until a new name is learned.
local keyOfName, wantedNames, oneName = {}, {}, {}

function P.LearnName(key, name, quality)
    local names = S.db.global.names
    if names[key] or not name or name == "" then return end
    names[key] = (quality or 1) .. name
    -- An answer for this name changes only if this is the item's own key, or the first key the name has.
    local answer = keyOfName[name]
    if answer == false or (answer ~= nil and type(key) == "number" and type(answer) ~= "number") then
        keyOfName[name] = key
    end
    if lowers then learned[#learned + 1] = key end
end

-- What a browse result says of its item, when the game already knows.
function P.LearnItemKey(itemKey)
    local species, suffix = itemKey.battlePetSpeciesID, itemKey.itemSuffix
    local key = (species and species ~= 0) and ("p:" .. species)
        or (suffix and suffix ~= 0) and ("s:" .. itemKey.itemID .. ":" .. suffix) or itemKey.itemID
    if S.db.global.names[key] then return end
    local info = C_AuctionHouse.GetItemKeyInfo(itemKey)
    if info then P.LearnName(key, info.itemName, info.quality) end
end

-- A key's name and quality.
function P.NameOf(key)
    local text = S.db.global.names[key]
    if not text then return nil end
    return sub(text, 2), tonumber(sub(text, 1, 1))
end

-- The keys of the items with exactly these names, from the names learned at the auction house: found[name] is the
-- key, or false. One pass over the saved names finds all of them, and each answer is kept until a new name is learned.
-- An item's own key wins over one of its suffixes'.
function P.KeysByName(list)
    local missing = false
    for i = 1, #list do
        local name = list[i]
        if keyOfName[name] == nil then
            missing = true
            keyOfName[name] = false
            for quality = 0, 7 do wantedNames[quality .. name] = name end
        end
    end
    if missing then
        for key, value in pairs(S.db.global.names) do
            local name = wantedNames[value]
            if name and (type(key) == "number" or not keyOfName[name]) then keyOfName[name] = key end
        end
        wipe(wantedNames)
    end
    return keyOfName
end

function P.KeyByName(name)
    oneName[1] = name
    return P.KeysByName(oneName)[name] or nil
end

function P.IconOf(key)
    if type(key) == "number" then return C_Item.GetItemIconByID(key) end
    local itemID = tonumber(match(key, "^[sg]:(%d+)"))
    if itemID then return C_Item.GetItemIconByID(itemID) end
    local species = tonumber(match(key, "^p:(%d+)"))
    if species and C_PetJournal then return select(2, C_PetJournal.GetPetInfoBySpeciesID(species)) end
end

-- These keys' names in lowercase, in order, and the keys in that order. The names are sorted on their own, which takes a
-- fraction of the time it takes to sort keys by them.
local function InOrder(keys)
    local saved, names, keysOf = S.db.global.names, {}, {}
    for i = 1, #keys do
        local key = keys[i]
        local name = lower(sub(saved[key], 2))
        names[i] = name
        local same = keysOf[name]
        if same == nil then
            keysOf[name] = key
        elseif type(same) == "table" then
            same[#same + 1] = key
        else
            keysOf[name] = { same, key }
        end
    end
    table.sort(names)
    local ordered = {}
    for i = 1, #names do
        local same = keysOf[names[i]]
        ordered[i] = type(same) == "table" and table.remove(same) or same
    end
    return names, ordered
end

-- Puts the keys learned since the last search in their places, from the end of the index back.
local function IndexLearned()
    local names, keys = InOrder(learned)
    wipe(learned)
    local from, new = #lowers, #names
    local at = from + new
    while new > 0 do
        if from > 0 and lowers[from] > names[new] then
            lowers[at], indexKeys[at] = lowers[from], indexKeys[from]
            from = from - 1
        else
            lowers[at], indexKeys[at] = names[new], keys[new]
            new = new - 1
        end
        at = at - 1
    end
end

-- The keys whose names hold this text, up to limit, each part by name: names with a word starting with it, then the rest.
function P.FindNames(text, limit)
    if not lowers then
        local keys = {}
        for key in pairs(S.db.global.names) do keys[#keys + 1] = key end
        lowers, indexKeys = InOrder(keys)
    elseif learned[1] then
        IndexLearned()
    end
    local query = lower(text)
    local spaced = " " .. query
    local words, rest, wordCount, restCount = {}, {}, 0, 0
    for i = 1, #lowers do
        local name = lowers[i]
        local at = find(name, query, 1, true)
        if at then
            if at == 1 or byte(name, at - 1) == 32 or find(name, spaced, at, true) then
                wordCount = wordCount + 1
                words[wordCount] = indexKeys[i]
                if wordCount >= limit then return words end
            elseif restCount < limit then
                restCount = restCount + 1
                rest[restCount] = indexKeys[i]
            end
        end
    end
    for i = 1, restCount do
        if wordCount >= limit then break end
        wordCount = wordCount + 1
        words[wordCount] = rest[i]
    end
    return words
end

local function NameFromGame(key)
    if type(key) == "number" then
        local name, _, quality = C_Item.GetItemInfo(key)
        return name, quality
    end
    local species = tonumber(match(key, "^p:(%d+)"))
    if species and C_PetJournal then return (C_PetJournal.GetPetInfoBySpeciesID(species)), 1 end
end

local nameTodo, nameAgain, nameAt, namePass

local function WindowUp() return S.Window.mode ~= "closed" end

-- Prices saved before their names were: asks the game, a few at a time and only while the window is up. An item the
-- game doesn't have yet comes back on a later pass.
local function FillStep()
    if not WindowUp() then nameTodo = nil; return end
    local stop = math.min(#nameTodo, nameAt + NAME_BATCH - 1)
    for i = nameAt, stop do
        local key = nameTodo[i]
        local name, quality = NameFromGame(key)
        if name then P.LearnName(key, name, quality) else nameAgain[#nameAgain + 1] = key end
    end
    nameAt = stop + 1
    if nameAt <= #nameTodo then return C_Timer.After(NAME_GAP, FillStep) end
    namePass = namePass + 1
    if #nameAgain == 0 or namePass >= NAME_PASSES then nameTodo = nil; return end
    nameTodo, nameAgain, nameAt = nameAgain, {}, 1
    C_Timer.After(NAME_RETRY, FillStep)
end

function P.FillNames()
    local r = P.Activate()
    if nameTodo or not r then return end
    local names, todo = S.db.global.names, {}
    for key in pairs(r.p) do
        if not names[key] and (type(key) == "number" or sub(key, 1, 2) == "p:") then todo[#todo + 1] = key end
    end
    if #todo == 0 then return end
    nameTodo, nameAgain, nameAt, namePass = todo, {}, 1, 0
    FillStep()
end
