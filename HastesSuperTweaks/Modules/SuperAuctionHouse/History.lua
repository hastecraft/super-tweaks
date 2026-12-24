-- The History tab: everything you've sold, bought, posted and lost at the auction house, with what it came to in gold.
-- Sales, purchases and expired auctions are read from the mail the game sends, so they're exact and come in however the
-- auction was made, once you open a mailbox. Posting and cancelling are noted as they happen. Kept per realm, for good.
-- From the same records: what flips made, an item's figures for the Selling tab and the item's page, and with your
-- gold and bags, what you're worth.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local H = {}
S.History = H

local W = ns.Widgets
local K = S.Kit
local P

local abs, floor, max, min = math.abs, math.floor, math.max, math.min

-- What you're worth, a number a day: worth[realm][character][day] = copper (see Worth, below).
S.defaults.global.worth = {}
-- How far TSM's accounting has been brought in, by realm and kind of row: tsmLedger[realm][kind] = the save time
-- TSM stamped on the newest rows read (see ImportTSM, below).
S.defaults.global.tsmLedger = {}

local DAY = 86400
local MAIL_DAYS = 30 -- how long the game keeps auction mail, which says how long ago a letter came
local SAME_LETTER = 30 -- seconds a letter's date can seem to move between two lists of the mailbox
local OLD_LETTER = 3600 -- and one whose date isn't exact: read before 7.2.3, or from a list of unknown age
local SAME_ROW = 120 -- seconds apart an imported row and one already here can be and still be the same
local QUESTION_MARK = 134400
local SEARCH_WAIT = 0.25 -- seconds after the last key before the history is searched

---------------------------------------------------------------------------
-- The record: { k = kind, t = time, n = item name, i = item ID, q = quantity, g = gold, f = auction house cut,
-- d = deposit returned, w = the other player, c = your character, a = its auction, if noted as it happened }, and:
--   m: when its letter expires. x: its letter was taken, so no letter in the mailbox is that one any more. y: it was
--     being taken when last seen. o: its date isn't exact (OLD_LETTER). u: it hadn't named the other player yet
--     (without u and w they're several).
--   p: a sale noted as it happened whose letter hasn't been read yet; its gold is worked out until then. e: when its
--     gold is due. l: what its letter is dated by (LetterDates): true the mailbox, false the sale.
--   s: the save time of the TradeSkillMaster row it answered.
--
-- One sale is one record, and what tells of it (the game's word, its letter, TradeSkillMaster's row) goes to one record
-- once. The game gives a letter no ID, but its date is exact, and the letters and rows of a look are matched together,
-- so that two sales alike stay two and one stays one.
---------------------------------------------------------------------------
local function Keeping() return S.db.profile.keepHistory end

-- Counts every change to the ledger: what's worked out from all of it (an item's figures, flips) is kept until then.
local changes = 0
local function Changed() changes = changes + 1 end

local MergeTwice, RepairSoldTotals, DropImportedTwice, MarkOld, Rename

local function Book()
    -- Opening the realm's prices joins books saved under its older names into this one, which has to come first.
    if not S.Prices.Activate() then return nil end
    local realm = S.Prices.RealmName()
    local ledger = S.db.global.ledger
    local book = ledger[realm]
    if not book then
        book = {}
        ledger[realm] = book
    end
    MergeTwice(book, realm)
    RepairSoldTotals(book, realm)
    DropImportedTwice(book, realm)
    MarkOld(book, realm)
    Rename(book, realm)
    return book
end
H.Book = Book

local function Refill()
    if H.frame and H.frame:IsVisible() then H.Fill() end
end

-- Item IDs by name, for sale letters, which carry no item: built from the book once a session, then kept up.
local idByName
local function LearnID(record)
    if idByName and record.i and record.n then idByName[record.n] = record.i end
end
local function IDByName(book)
    if not idByName then
        idByName = {}
        for _, record in ipairs(book) do LearnID(record) end
    end
    return idByName
end

-- Your character as records name it: "First Surname" on WoW Forever, where first names aren't unique.
local function Me() return ns.PlayerName() or UnitName("player") end

local function Add(book, record)
    record.c = Me()
    book[#book + 1] = record
    LearnID(record)
    Changed()
end

local function Note(kind, name, itemID, quantity, gold)
    if not Keeping() then return end
    local book = Book()
    if not book then return end
    Add(book, { k = kind, t = GetServerTime(), n = name or "", i = itemID, q = quantity or 1, g = gold or 0 })
    Refill()
end

function H.AddPosted(name, itemID, quantity, deposit) Note("posted", name, itemID, quantity, deposit) end

-- A cancel is noted once the game says it went through: it can refuse one, for one that just sold. One it hasn't
-- answered in CANCEL_KEEP seconds was refused, and is dropped the next time you cancel.
local cancels = {}
local CANCEL_KEEP = 300
function H.CancelSent(auctionID, name, itemID, quantity, cost)
    if not auctionID then return end
    local now = GetTime()
    for id, sent in pairs(cancels) do
        if now - sent.at > CANCEL_KEEP then cancels[id] = nil end
    end
    cancels[auctionID] = { name = name, itemID = itemID, quantity = quantity, cost = cost, at = now }
end
S.Net.On("AUCTION_CANCELED", function(_, auctionID)
    local sent = auctionID and cancels[auctionID]
    if not sent then return end
    cancels[auctionID] = nil
    Note("cancelled", sent.name, sent.itemID, sent.quantity, sent.cost)
end)

---------------------------------------------------------------------------
-- The mailbox
---------------------------------------------------------------------------
local letters -- while a mailbox is open: the book's records whose letters may be in it, by what they say
local rowOf = {} -- the History tab's rows by record, emptied when the history is deleted
local listener, queued, again
local visit = 0 -- which mailbox visit a queued read is for
-- Sales noted as they happened (H.NoteSold) that still wait for their letters, while a mailbox is open.
local waiting = {}
local CUT = 0.05 -- the auction house's share of a sale, until its letter says what it was
local SALE_DELAY = 3600 -- seconds after a sale that its gold comes
local SLACK = 600 -- seconds a letter's date can be off from when its sale says

-- Not the other player: the game can name a sale's buyer only on a later look at its letter.
-- Records saved before surnames were kept name a character by first name only, so letters (and imports) are matched by
-- first name.
local firstNames = {}
local function FirstName(character)
    if not character then return "" end
    local first = firstNames[character]
    if not first then
        first = character:match("^[^%s%-]+") or character
        firstNames[character] = first
    end
    return first
end
local function LetterKey(kind, name, quantity, gold, character)
    return kind .. "|" .. name .. "|" .. (quantity or 1) .. "|" .. gold .. "|" .. FirstName(character)
end

-- Whether two records can be the same character's: a whole name against a whole name, or against a first name from before
-- surnames were kept.
local function MaybeSameCharacter(a, b)
    if a == nil or b == nil or a == b then return true end
    if a:find(" ", 1, true) and b:find(" ", 1, true) then return false end
    return FirstName(a) == FirstName(b)
end

-- A sale or purchase read before its letter named the other player was saved again once it did, as two. Each realm's
-- book is gone through once: the one with no name goes. Until 3.5.1 a letter that didn't name them yet was saved with
-- an empty name, which the first pass took for a name: MERGE_PASS goes through every book again.
local MERGE_PASS = 2
local mergedThisSession = {}
MergeTwice = function(book, realm)
    if mergedThisSession[realm] then return end
    mergedThisSession[realm] = true
    local merged = S.db.global.ledgerMerged or {}
    S.db.global.ledgerMerged = merged
    if merged[realm] == MERGE_PASS then return end
    merged[realm] = MERGE_PASS
    for _, record in ipairs(book) do
        if record.w == "" then record.w = nil end
    end
    local named = {}
    for _, record in ipairs(book) do
        if record.w and record.m and (record.k == "sold" or record.k == "bought") then
            local key = LetterKey(record.k, record.n, record.q, record.g, record.c)
            named[key] = named[key] or {}
            table.insert(named[key], record)
        end
    end
    for i = #book, 1, -1 do
        local record = book[i]
        if not record.w and record.m and (record.k == "sold" or record.k == "bought") then
            local list = named[LetterKey(record.k, record.n, record.q, record.g, record.c)]
            for j = #(list or {}), 1, -1 do
                local other = list[j]
                if abs(other.m - record.m) < OLD_LETTER and MaybeSameCharacter(other.c, record.c) then
                    other.x = other.x or record.x
                    table.remove(list, j)
                    table.remove(book, i)
                    Changed()
                    break
                end
            end
        end
    end
end

-- One-time repair for sold commodity records noted before Owned.lua divided the game's total buyoutAmount by quantity:
-- 1) Fix a pre-fix NoteSold record (a ~= nil, m == nil, q > 1) whose gross (g + f) was multiplied by q twice. A sale
--    noted the moment it sold was right, and looks the same, so it takes proof: the gross divides by q twice, and the
--    item's lowest price saved for this realm is nearer the price each that gives (gross / q²) than the one it says
--    (gross / q). Without a saved price it's left for its letter, which brings the exact figures. A repaired record
--    is marked (r), so a book joined from another realm's key (Prices.lua) can run this again without repairing it twice.
-- 2) Drop orphan pending (p == 1) records whose confirmed sale letter or import already landed within 48 hours.
local SOLD_FIX_PASS = 1
local soldFixedThisSession = {}
RepairSoldTotals = function(book, realm)
    if soldFixedThisSession[realm] then return end
    soldFixedThisSession[realm] = true
    local fixed = S.db.global.ledgerSoldFixed or {}
    S.db.global.ledgerSoldFixed = fixed
    if fixed[realm] == SOLD_FIX_PASS then return end
    fixed[realm] = SOLD_FIX_PASS
    -- This realm's saved prices, read as they are: nothing here may open them (Prices.Activate would join stores into
    -- this very book).
    local stored = S.db.global.realms and S.db.global.realms[realm]
    local lowest = type(stored) == "table" and type(stored.p) == "table" and stored.p or nil
    local confirmed = {}
    for i = 1, #book do
        local record = book[i]
        if record.k == "sold" then
            if record.a and not record.m and (record.q or 1) > 1 then
                local q = record.q
                local gross = (record.g or 0) + (record.f or 0)
                local seen = lowest and record.i and tonumber(lowest[record.i])
                if not record.r and seen and seen > 0 and gross >= q * q and gross % (q * q) == 0
                    and seen * seen * q * q * q < gross * gross then
                    local realGross = gross / q
                    local cut = floor(realGross * CUT + 0.5)
                    record.g = realGross - cut
                    record.f = cut
                    record.r = 1
                    rowOf[record] = nil
                    Changed()
                end
            elseif not record.p and record.n then
                local key = record.n .. "|" .. FirstName(record.c)
                local list = confirmed[key]
                if not list then
                    list = {}
                    confirmed[key] = list
                end
                list[#list + 1] = record
            end
        end
    end
    local claimed = {}
    for i = #book, 1, -1 do
        local record = book[i]
        if record.p and record.k == "sold" and record.a and not record.m and record.n then
            local list = confirmed[record.n .. "|" .. FirstName(record.c)]
            if list then
                local rq, rg, rt = record.q or 1, record.g or 0, record.t or 0
                local best
                for j = 1, #list do
                    local other = list[j]
                    if not claimed[other] and MaybeSameCharacter(other.c, record.c) then
                        local dt = (other.t or 0) - rt
                        if dt >= -OLD_LETTER and dt <= 48 * 3600 then
                            local oq, og = other.q or 1, other.g or 0
                            local sameQty = oq == rq and abs(og - rg) <= max(2, floor(rg * 0.02))
                            local mergedQty = oq > rq and abs(og * rq - rg * oq) <= max(2 * oq, floor(rg * oq * 0.02))
                            if sameQty or mergedQty then
                                best = other
                                if sameQty then break end
                            end
                        end
                    end
                end
                if best then
                    claimed[best] = true
                    rowOf[record] = nil
                    table.remove(book, i)
                    Changed()
                end
            end
        end
    end
end

-- The dates the letter of a sale noted as it happened can have, from and to, and the likeliest. Its gold comes an hour
-- after the sale. Gear's letter is dated by the sale. A material's is dated by the first time the mailbox lists it with
-- its gold due, which can be days later. A sale made while you were away is noted once an auction house lists it, up to
-- that hour late: when its gold is due (e) tells when it was. Without knowing which of the two it is (l is nil), it can
-- be either.
local function LetterDates(record)
    local noted = record.t or 0
    if record.l then
        local due = max(noted, record.e or 0)
        return due - SLACK, math.huge, due
    end
    local sold = record.e and min(record.e - SALE_DELAY, noted) or noted - SALE_DELAY
    return sold - SLACK, record.l == false and noted + SLACK or math.huge, record.e and sold or noted
end

local TSM_SAME = 600 -- TSM groups a character's like rows within five minutes into one, dated by the first of them
-- Whether a record's gold is a TSM row's, which rounds the price each.
local function SameGold(record, gold, quantity)
    return abs((record.g or 0) - gold) <= quantity + floor((record.g or 0) / 200)
end

-- The import used to look for a sale only by the time it sold, so one whose letter came more than TSM_SAME later was
-- added again from TSM. Each realm's book is gone through once: TSM's copy goes (it has no letter, auction or cut), one
-- for each sale noted as it happened that has its letter. A copy is dated by that letter, away from the time it sold,
-- and says the same item, character and buyer; anything else is a sale of its own.
-- The first pass (7.2.0) was looser and could take such a sale for a copy. TSM still has those, so its sales are all
-- read again after it: the ones here are recognized, and what's missing comes back.
local TWICE_PASS = 2
local twiceThisSession = {}
local function IsCopy(record, copy)
    local when = copy.t or 0
    return (record.q or 1) == (copy.q or 1) and record.n == copy.n and MaybeSameCharacter(record.c, copy.c)
        and (not record.w or not copy.w or record.w == copy.w) and SameGold(record, copy.g or 0, copy.q or 1)
        and abs(record.m - MAIL_DAYS * DAY - when) <= TSM_SAME and abs((record.t or 0) - when) > TSM_SAME
end
DropImportedTwice = function(book, realm)
    if twiceThisSession[realm] then return end
    twiceThisSession[realm] = true
    local dropped = S.db.global.ledgerTwice or {}
    S.db.global.ledgerTwice = dropped
    if dropped[realm] == TWICE_PASS then return end
    local read = dropped[realm] and S.db.global.tsmLedger[realm]
    if read then read.sale = nil end
    dropped[realm] = TWICE_PASS
    local letters = {}
    for i = 1, #book do
        local record = book[i]
        if record.k == "sold" and record.a and record.m and record.i then
            local list = letters[record.i]
            if not list then
                list = {}
                letters[record.i] = list
            end
            list[#list + 1] = record
        end
    end
    if next(letters) == nil then return end
    for i = #book, 1, -1 do
        local copy = book[i]
        local list = copy.k == "sold" and not (copy.a or copy.m or copy.f or copy.p) and letters[copy.i]
        for j = 1, list and #list or 0 do
            if IsCopy(list[j], copy) then
                table.remove(list, j)
                table.remove(book, i)
                rowOf[copy] = nil
                Changed()
                break
            end
        end
    end
end

-- Once: the letters that may still be in a mailbox were dated less exactly before 7.2.3.
MarkOld = function(book, realm)
    local marked = S.db.global.ledgerExact or {}
    S.db.global.ledgerExact = marked
    if marked[realm] then return end
    marked[realm] = true
    for _, record in ipairs(book) do
        if record.m and not record.x then record.o = true end
    end
end

-- Records saved before surnames were kept name your character by first name. Once a session they're given its whole
-- name, unless another character of yours shares that first name: then they can't be told apart, and keep it.
local renamedThisSession = {}
Rename = function(book, realm)
    if renamedThisSession[realm] then return end
    local me, mine = ns.PlayerName(), ns.HST.charKey
    if not (me and mine) then return end
    renamedThisSession[realm] = true
    local first = UnitName("player")
    if not first or me == first then return end
    -- Other characters' keys are "First Surname"; "First - Realm" is the entry they all shared before.
    local prefix = first .. " "
    for key in pairs(ns.HST.db.sv.char or {}) do
        if key ~= mine and key:sub(1, #prefix) == prefix and key:sub(#prefix + 1, #prefix + 1) ~= "-" then return end
    end
    for _, record in ipairs(book) do
        if record.c == first then record.c = me end
    end
end

-- The item named in a subject the game writes with this format, such as "Auction expired: %s".
local patterns = {}
local function SubjectName(format, subject)
    if not format or not subject then return nil end
    local pattern = patterns[format]
    if not pattern then
        -- Some clients number their arguments ("%1$s").
        pattern = "^" .. format:gsub("%%%d+%$s", "%%s"):gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%%%?s", "(.+)") .. "$"
        patterns[format] = pattern
    end
    return subject:match(pattern)
end
local function ExpiredName(subject) return SubjectName(AUCTION_EXPIRED_MAIL_SUBJECT, subject) end
local function IsSaleOrPurchase(subject)
    return SubjectName(AUCTION_SOLD_MAIL_SUBJECT, subject) ~= nil or SubjectName(AUCTION_WON_MAIL_SUBJECT, subject) ~= nil
end

-- Before this time (by realm), letters are left out: history deleted with mail still in the mailbox stays deleted.
local function From()
    local realm = S.Prices.RealmName()
    return realm and S.db.global.ledgerFrom[realm] or 0
end

-- A sale, noted the moment the game says an auction sold (the alerts do this). Its letter comes later with the exact
-- figures and fills them in when a mailbox is next read; until then the gold is the price less the usual cut.
-- price: what the auction sold for in all; due: when its gold comes, if the game said; material: whether it's sold as a
-- material, or nil for not known. One auction is noted once: a part of it that sells later comes with its own letter.
local notedIDs -- the auctions noted, made from the book once a session, then kept up
function H.NoteSold(name, itemID, quantity, price, auctionID, due, material)
    if not Keeping() or not name or name == "" then return end
    local book = Book()
    if not book then return end
    if auctionID then
        if not notedIDs then
            notedIDs = {}
            for _, record in ipairs(book) do
                if record.a then notedIDs[record.a] = true end
            end
        end
        if notedIDs[auctionID] then return end
        notedIDs[auctionID] = true
    end
    price = max(0, floor(price or 0))
    local cut = floor(price * CUT + 0.5)
    local record = { k = "sold", t = GetServerTime(), n = name, i = itemID or IDByName(book)[name], q = quantity or 1,
        g = price - cut, f = cut, p = 1, a = auctionID, e = due, l = material }
    Add(book, record)
    if letters then waiting[#waiting + 1] = record end
    Refill()
end

-- The records whose letters are being taken, with how many letters in the mailbox said the same (same) and had its date
-- (dated) as it was, and when (at, GetTime): once it's taken, no letter is that record's any more.
local taking = {}

do
    -- The noted sale a letter is for: the same item sold by this character, whose letter can have this date (LetterDates),
    -- the likeliest of them. exact: only one of the same quantity and price; every letter is offered those before any is
    -- offered the rest (a bid's price, or an auction that sold in parts, can be noted otherwise). It leaves the list.
    local function TakeWaiting(letter, exact)
        local best, bestGap
        for i = 1, #waiting do
            local record = waiting[i]
            if record.p and record.n == letter.name and MaybeSameCharacter(record.c, letter.character)
                and (not exact or (record.q or 1) == letter.quantity
                    and (record.g or 0) + (record.f or 0) == letter.gold + (letter.cut or 0)) then
                local from, to, likely = LetterDates(record)
                local gap = abs(letter.dated - likely)
                if letter.dated >= from and letter.dated <= to and (not best or gap < bestGap) then
                    best, bestGap = i, gap
                end
            end
        end
        if not best then return nil end
        local record = waiting[best]
        waiting[best] = waiting[#waiting]
        waiting[#waiting] = nil
        return record
    end

    -- The letters in the mailbox as last read, by their place in it (tables kept for the next read), and how many.
    local inbox, inboxCount = {}, 0
    local TAKE_TIME = 2 -- seconds after which the mailbox no longer lists a letter that was taken
    local failHeard = false -- whether MAIL_FAILED is listened to: only once a letter is being taken
    local used, held = {}, {}
    local unknownList -- a list the mailbox opened with that this never saw arrive: its first letter to expire
    local RELOAD_TIME = 120 -- seconds a reload of the UI takes at most
    local loadedAt, reloaded -- when the UI loaded, and whether what was saved then is looked at

    local function ForgetList(store)
        if store then store.left, store.at = nil, nil end
    end
    S.On("PLAYER_LOGOUT", function()
        local store = S.CharStore("inbox")
        if store then store.out = GetServerTime() end
    end)
    S.WhenOn(function() loadedAt = loadedAt or GetServerTime() end)
    -- Turned off, the lists the game gets aren't seen.
    S.WhenOff(function() ForgetList(S.CharStore("inbox")) end)

    -- What a letter in a list is known by: how long it had left, and its subject.
    local function ListKey(left, subject) return left .. " " .. (subject or "") end

    -- When the game sent the list it has of the mailbox, for each letter in it. It says how long each letter has left as of
    -- then, and keeps saying so until the next list, a minute or more later, even after the mailbox is closed or the UI
    -- reloaded: what it said last is saved, and a list that says the same is still that one. A new list has less left for
    -- every letter, the one that expires first too. A mailbox can open with a list from while this was off, of any age:
    -- the next one is waited for, unless a letter is taken from it (then its dates aren't exact).
    -- why: "opening", "taking" or nil. Returns the saved list, or nil when the letters can't be dated, and whether it's new.
    local function DateLetters(count, why)
        local store = S.CharStore("inbox", true)
        if not store then return nil end
        local now = GetServerTime()
        -- A saved list is of use for a reload only: after anything longer the game may have had others since.
        if not reloaded and abs((loadedAt or now) - (store.out or 0)) > RELOAD_TIME then ForgetList(store) end
        reloaded = true
        local lefts, times = store.left or {}, store.at or {}
        store.left, store.at = lefts, times
        wipe(held)
        for i = 1, #lefts do held[lefts[i]] = times[i] end
        local first, new
        for i = 1, count do
            local letter = inbox[i]
            if not letter then
                letter = {}
                inbox[i] = letter
            end
            local _, _, _, subject, _, _, days, _, _, _, _, _, _, quantity, link = GetInboxHeaderInfo(i)
            local left = days and floor(days * DAY + 0.5) or false
            letter.left, letter.listed = left, left and ListKey(left, subject)
            letter.subject, letter.quantity, letter.link = subject, quantity, link
            if left and (not first or left < first.left) then first = letter end
        end
        first = first and first.listed
        if first and not held[first] then
            if why == "opening" then unknownList = first end
            if unknownList == first and why ~= "taking" then return nil end
            store.unsure = unknownList == first or nil
            unknownList = nil
            wipe(held)
            new = true
        end
        wipe(lefts)
        wipe(times)
        for i = 1, count do
            local letter = inbox[i]
            if letter.left then
                letter.at = held[letter.listed] or now
                lefts[#lefts + 1], times[#times + 1] = letter.listed, letter.at
            end
        end
        return store, new
    end

    -- Reads what a letter (dated by DateLetters) says of a sale, a purchase or an expired auction: its kind, or nil for any
    -- other letter. Returns true for a sale or purchase the game hasn't loaded yet.
    local function ReadLetter(letter, i, now, character, from)
        letter.kind, letter.record, letter.unnamed = nil, nil, nil
        if not letter.left then return false end
        local kind, name, who, gold, cut, back, count
        local invoice, itemName, player, bid, _, deposit, consignment, _, _, _, sold = GetInboxInvoiceInfo(i)
        if invoice == "buyer" then
            kind, name, who, gold, count = "bought", itemName, player, bid, sold
        elseif invoice == "seller" then
            kind, name, who, gold, cut, back, count = "sold", itemName, player, bid - consignment, consignment, deposit, sold
        elseif not invoice then
            name = ExpiredName(letter.subject)
            if name then kind, gold = "expired", 0
            elseif IsSaleOrPurchase(letter.subject) then return true end
        end
        if not (kind and name) then return kind ~= nil end
        local expires = letter.at + letter.left
        local dated = min(now, expires - MAIL_DAYS * DAY)
        if dated < from - SAME_LETTER then return false end
        letter.kind, letter.name, letter.gold, letter.cut, letter.back = kind, name, gold, cut, back
        -- Until the letter's text loads, the game names the other player as "".
        letter.unnamed = who == "" or nil
        letter.who = who ~= "" and who or nil
        letter.quantity = count or letter.quantity or 1
        letter.expires, letter.dated, letter.character = expires, dated, character
        letter.key = LetterKey(kind, name, letter.quantity, gold, character)
        return false
    end

    -- Whether a letter's other player is a record's, the surest first: 1 when both say the same, 2 when the letter names
    -- one the record didn't yet, 3 when the letter doesn't yet, 4 for the rest that can be.
    local WHO_PASSES = 4
    local function SameWho(letter, record, pass)
        if pass == 1 then return letter.who == record.w and letter.unnamed == record.u and not letter.unnamed end
        if pass == 2 then return letter.who ~= nil and record.u end
        if pass == 3 then return letter.unnamed and (record.u or record.w ~= nil) end
        return letter.who == nil or record.w == nil or letter.who == record.w
    end

    -- How far off a letter's date can be from its record's, the surest first; the last is for dates that aren't exact, the
    -- record's or this list's.
    local WITHIN = { 5, SAME_LETTER, OLD_LETTER }

    -- Finds the record of a letter read before: it says the same, and its date is nearest.
    local function FindRecord(letter, within, pass, unsure)
        local same = letters[letter.key]
        local best, bestGap
        for i = 1, same and #same or 0 do
            local record = same[i]
            if not used[record] and (within < OLD_LETTER or unsure or record.o)
                and SameWho(letter, record, pass) and MaybeSameCharacter(record.c, letter.character) then
                local gap = abs(record.m - letter.expires)
                if gap <= within and (not best or gap < bestGap) then best, bestGap = record, gap end
            end
        end
        return best
    end

    local function Keep(letter, record)
        letter.record = record
        used[record] = true
    end

    -- How many letters in the mailbox say the same as a record of this date, and how many have the date at all.
    local function CountLetters(key, expires)
        local same, dated = 0, 0
        for i = 1, inboxCount do
            local letter = inbox[i]
            if letter.left and abs(letter.at + letter.left - expires) <= SAME_LETTER then
                dated = dated + 1
                if letter.kind and letter.key == key then same = same + 1 end
            end
        end
        return same, dated
    end

    local function RecordKey(record) return LetterKey(record.k, record.n, record.q, record.g, record.c) end

    -- A letter was taken: no letter is this record's any more, however alike.
    local function Taken(record)
        record.x, record.y = true, nil
        taking[record] = nil
        local same = letters[RecordKey(record)]
        for i = #(same or {}), 1, -1 do
            if same[i] == record then table.remove(same, i) end
        end
    end

    -- Which of the letters being taken are gone, before the ones that are left are matched: a letter just like it can have
    -- loaded since. The same list with fewer of them, or fewer of that date, has lost it. In a new list one like it may have
    -- moved up (it holds only so many): a sale's gold always comes along, so that one is gone.
    local function DropTaken(new)
        for pass = 1, 2 do
            for record, was in pairs(taking) do
                local same, dated = CountLetters(RecordKey(record), record.m)
                local gone
                if new then gone = record.k == "sold" and GetTime() - was.at >= TAKE_TIME
                else gone = pass == 1 and same < was.same or pass == 2 and dated < was.dated end
                if gone then
                    Taken(record)
                    -- It's what is missing for the others as well.
                    for other, its in pairs(taking) do
                        if abs(other.m - record.m) <= SAME_LETTER then
                            its.dated = its.dated - 1
                            if RecordKey(other) == RecordKey(record) then its.same = its.same - 1 end
                        end
                    end
                end
            end
        end
    end

    -- Reads the mailbox into the book. The whole of it is matched at once, the surest first, so each letter answers for one
    -- record and each record for one letter: letters read before by their dates, then sales noted as they happened. What's
    -- left is new.
    local function ReadMail(why)
        if not letters then return end
        if not Keeping() then return ForgetList(S.CharStore("inbox")) end
        local book = Book()
        if not book then return end
        local count = GetInboxNumItems()
        local list, new = DateLetters(count, why)
        if not list then return end
        inboxCount = count
        if count == 0 and why == "opening" then return end -- the list may not have come yet
        local unsure = list.unsure
        local now, character, from = GetServerTime(), Me(), From()
        local changed, unread, left = false, false, 0
        wipe(used)
        for i = 1, count do
            if ReadLetter(inbox[i], i, now, character, from) then unread = true end
            if inbox[i].kind then left = left + 1 end
        end
        if next(taking) then DropTaken(new) end
        for pass = 0, #WITHIN * WHO_PASSES - 1 do
            local within = WITHIN[floor(pass / WHO_PASSES) + 1]
            for i = 1, left > 0 and count or 0 do
                local letter = inbox[i]
                local record = letter.kind and not letter.record and FindRecord(letter, within, pass % WHO_PASSES + 1, unsure)
                if record then
                    Keep(letter, record)
                    left = left - 1
                    if record.o and not unsure then record.m, record.o = floor(letter.expires), nil end
                    -- The buyer, now that the letter names them.
                    if letter.who and not record.w then
                        record.w, record.u = letter.who, nil
                        rowOf[record] = nil
                        changed = true
                    end
                end
            end
        end
        for pass = 1, 3 do
            for i = 1, left > 0 and count or 0 do
                local letter = inbox[i]
                local record
                if letter.kind and not letter.record then
                    if pass < 3 then
                        record = letter.kind == "sold" and #waiting > 0 and TakeWaiting(letter, pass == 1)
                        if record then
                            -- Noted when it sold: its letter has the exact figures, and gear's the time.
                            record.q, record.g, record.f, record.d, record.w = letter.quantity, letter.gold, letter.cut, letter.back, letter.who
                            record.t = min(record.t, floor(letter.dated))
                            record.m, record.o, record.u = floor(letter.expires), unsure, letter.unnamed
                            record.p, record.e, record.l = nil, nil, nil
                            rowOf[record] = nil
                            Changed()
                        end
                    else
                        local itemID = letter.link and tonumber(letter.link:match("item:(%d+)"))
                            or IDByName(book)[letter.name] or C_Item.GetItemInfoInstant(letter.name)
                        record = { k = letter.kind, t = floor(letter.dated), n = letter.name, i = itemID, q = letter.quantity,
                            g = letter.gold, f = letter.cut, d = letter.back, w = letter.who, m = floor(letter.expires),
                            o = unsure, u = letter.unnamed }
                        Add(book, record)
                    end
                end
                if record then
                    Keep(letter, record)
                    left = left - 1
                    local same = letters[letter.key]
                    if not same then
                        same = {}
                        letters[letter.key] = same
                    end
                    same[#same + 1] = record
                    changed = true
                end
            end
        end
        -- One being taken that isn't in it was taken, and one that still is after a while couldn't be. One that's missing
        -- otherwise (it holds only so many) may be back. With a letter that hasn't loaded, it can be that one.
        for record, was in pairs(taking) do
            if used[record] then
                if GetTime() - was.at >= TAKE_TIME then record.y, taking[record] = nil, nil end
            elseif not unread and MaybeSameCharacter(record.c, character) then
                Taken(record)
            end
        end
        if changed then Refill() end
    end

    -- The game says the inbox changed many times in a row while mail is being taken.
    local InboxChanged
    local queuedFor
    local function InboxSettled()
        if queuedFor ~= visit then return end -- a closed mailbox's
        queued = false
        if again then
            again = false
            InboxChanged()
        end
    end
    InboxChanged = function(why)
        if queued then
            again = true
            return
        end
        ReadMail(why)
        queued, queuedFor = true, visit
        C_Timer.After(0.2, InboxSettled)
    end

    -- A letter's invoice may need its text, which the game loads when a letter is read: so a letter you take is read
    -- then, as it goes, and one you read is too. Letters left in the mailbox keep their unread marks.
    local function TakingLetter(i)
        if not letters or type(i) ~= "number" then return end
        local letter = inbox[i]
        local _, _, _, subject, _, _, days = GetInboxHeaderInfo(i)
        -- Read in full already, unless the list changed since, or its invoice or other player was missing.
        if not (letter and letter.record and not letter.unnamed and inboxCount == GetInboxNumItems()
            and days and letter.left == floor(days * DAY + 0.5)) then
            local trade = IsSaleOrPurchase(subject)
            if not trade and not ExpiredName(subject) then return end
            if trade and not GetInboxInvoiceInfo(i) then GetInboxText(i) end
            ReadMail("taking")
            letter = inbox[i]
        end
        local record = letter and letter.record
        if record then
            local same, dated = CountLetters(letter.key, record.m)
            taking[record] = { same = same, dated = dated, at = GetTime() }
            record.y = true
            if not failHeard then
                failHeard = true
                listener:RegisterEvent("MAIL_FAILED")
            end
        end
    end
    local takeHooked = false

    -- Records are added in the order they're read, and a letter's record is dated up to MAIL_DAYS before that (imports
    -- sort the book by date). Either way, past twice that nothing is from a letter still in the mailbox.
    function H.MailOpened()
        if letters then return end
        letters, inboxCount = {}, 0
        if not takeHooked then
            takeHooked = true
            for _, name in ipairs({ "TakeInboxMoney", "TakeInboxItem", "AutoLootMailItem" }) do
                if type(_G[name]) == "function" then hooksecurefunc(name, TakingLetter) end
            end
        end
        local now = GetServerTime()
        local book = Book() or {}
        local oldest = now - (2 * MAIL_DAYS + 1) * DAY
        for i = #waiting, 1, -1 do waiting[i] = nil end
        for at = #book, 1, -1 do
            local record = book[at]
            if (record.t or 0) < oldest then break end
            if record.p then
                -- A letter is kept MAIL_DAYS: past that none is coming, and the figures noted stay.
                if record.t + (MAIL_DAYS + 1) * DAY < now then
                    record.p = nil
                else
                    waiting[#waiting + 1] = record
                end
            elseif record.m and not record.x and record.m + OLD_LETTER > now then
                local key = LetterKey(record.k, record.n, record.q, record.g, record.c)
                local same = letters[key]
                if not same then
                    same = {}
                    letters[key] = same
                end
                same[#same + 1] = record
                -- Closed, or logged out, before the mailbox said so: a sale's gold always comes along.
                if record.y and not taking[record] then
                    local gone = record.k == "sold" and math.huge or 0
                    taking[record] = { same = gone, dated = gone, at = 0 }
                end
            end
        end
        if not listener then
            listener = CreateFrame("Frame")
            listener:SetScript("OnEvent", function(_, event)
                if event ~= "MAIL_FAILED" then return InboxChanged() end
                for record in pairs(taking) do record.y = nil end
                wipe(taking)
            end)
        end
        listener:RegisterEvent("MAIL_INBOX_UPDATE")
        InboxChanged("opening")
    end

    function H.MailClosed()
        if not letters then return end
        if again then ReadMail() end
        letters = nil
        queued, again, visit = false, false, visit + 1
        listener:UnregisterEvent("MAIL_INBOX_UPDATE")
        -- Whether the last one could be taken may not have been said yet.
        if failHeard and not next(taking) then
            failHeard = false
            listener:UnregisterEvent("MAIL_FAILED")
        end
    end
end

function H.ResetRealm()
    local realm = S.Prices.RealmName()
    if realm then
        S.db.global.ledger[realm] = nil
        S.db.global.ledgerFrom[realm] = GetServerTime()
    end
    idByName = nil
    wipe(taking)
    wipe(rowOf)
    Changed()
    if letters then
        H.MailClosed()
        H.MailOpened()
    end
    Refill()
end

---------------------------------------------------------------------------
-- An item's figures, for the Selling tab and the item's page
---------------------------------------------------------------------------
local NONE = {} -- for where there's no history to read: never written to
local EVERYONE = "" -- the character filter's value for all of them
local statsByName, statsByID, statsAt

local function Count(map, key, record)
    local stats = map[key]
    if not stats then
        stats = { sold = 0, expired = 0, soldQuantity = 0 }
        map[key] = stats
    end
    if record.k == "sold" then
        stats.sold, stats.soldQuantity = stats.sold + 1, stats.soldQuantity + (record.q or 1)
        local last = stats.lastSold
        if not last or (record.t or 0) >= (last.t or 0) then stats.lastSold = record end
    else
        stats.expired = stats.expired + 1
        if (record.t or 0) > (stats.expiredAt or 0) then stats.expiredAt = record.t end
    end
end

-- What this realm's history says of an item you sell, or nil with none of it sold or expired:
--   { sold = auctions sold, soldQuantity = how many that was, expired = auctions that expired, expiredAt = when the
--     last one did, lastSold = the last sale (g = its gold after the cut, q = how many, t = when) }
-- By name when the history has that name (gear of one item ID sells under many names), else by item ID. One pass
-- over the history, kept until it changes. lastSold is the sale's own record: read it, don't change it.
function H.ItemStats(itemID, name)
    local book = Book()
    if not book then return nil end
    if statsAt ~= changes then
        statsByName, statsByID = {}, {}
        for i = 1, #book do
            local record = book[i]
            if record.k == "sold" or record.k == "expired" then
                Count(statsByName, record.n, record)
                if record.i then Count(statsByID, record.i, record) end
            end
        end
        -- How many have expired since the last one sold (expiredSince), which the posting rules stop at.
        for i = 1, #book do
            local record = book[i]
            if record.k == "expired" then
                local when = record.t or 0
                local stats = statsByName[record.n]
                if when > (stats.lastSold and stats.lastSold.t or 0) then stats.expiredSince = (stats.expiredSince or 0) + 1 end
                stats = record.i and statsByID[record.i]
                if stats and when > (stats.lastSold and stats.lastSold.t or 0) then
                    stats.expiredSince = (stats.expiredSince or 0) + 1
                end
            end
        end
        statsAt = changes
    end
    return name and statsByName[name] or itemID and statsByID[itemID] or nil
end

-- What you've paid for an item and what you've sold it for, each, averaged over this realm's history: the first is
-- nil with none bought, the second with none sold. A sale counts at its price before the cut. One pass over the
-- history, kept until it changes.
local pricesByID, pricesAt
function H.ItemPrices(itemID)
    local book = Book()
    if not book then return nil end
    if pricesAt ~= changes then
        pricesByID = {}
        for i = 1, #book do
            local record = book[i]
            local id, kind = record.i, record.k
            if id and (kind == "sold" or kind == "bought") then
                local sums = pricesByID[id]
                if not sums then
                    sums = { 0, 0, 0, 0 }
                    pricesByID[id] = sums
                end
                local quantity = record.q or 1
                if kind == "bought" then
                    sums[1], sums[2] = sums[1] + (record.g or 0), sums[2] + quantity
                else
                    sums[3], sums[4] = sums[3] + (record.g or 0) + (record.f or 0), sums[4] + quantity
                end
            end
        end
        pricesAt = changes
    end
    local sums = pricesByID[itemID]
    if not sums then return nil end
    return sums[2] > 0 and floor(sums[1] / sums[2]) or nil, sums[4] > 0 and floor(sums[3] / sums[4]) or nil
end

-- An item's records in the order they were written, for its page: by name when given, else by item ID.
function H.ItemRecords(itemID, name)
    local list = {}
    local book = Book() or NONE
    for i = 1, #book do
        local record = book[i]
        if name and record.n == name or not name and itemID and record.i == itemID then list[#list + 1] = record end
    end
    return list
end

---------------------------------------------------------------------------
-- Flips: what you bought at the auction house and sold again. A sale takes from the item's purchases before it,
-- oldest first, as many as it sold; what those cost is what the flip cost. Worked out over this realm's whole
-- history the first time a view asks, and kept until the history changes.
---------------------------------------------------------------------------
local flips, flipsAt
local place = {}

-- Oldest first; at the same moment a purchase before a sale, then as they were written.
local function ByTime(a, b)
    local ta, tb = a.t or 0, b.t or 0
    if ta ~= tb then return ta < tb end
    if a.k ~= b.k then return a.k == "bought" end
    return place[a] < place[b]
end

-- Every flip, oldest first: { record = the sale, name, lower, quantity = how many of the sale were bought, cost,
-- revenue = the sale's gold for that many, profit, margin = profit over cost }.
local function Flips()
    local book = Book()
    if not book then return NONE end
    if flips and flipsAt == changes then return flips end
    local trades = {}
    for i = 1, #book do
        local record = book[i]
        if record.k == "bought" or record.k == "sold" then
            trades[#trades + 1] = record
            place[record] = i
        end
    end
    table.sort(trades, ByTime)
    wipe(place)
    -- By item name: what each purchase still has unsold and what one of it cost, from `first` on.
    local list, lots = {}, {}
    for i = 1, #trades do
        local record = trades[i]
        local name, quantity = record.n, max(1, record.q or 1)
        local lot = lots[name]
        if record.k == "bought" then
            if not lot then
                lot = { each = {}, left = {}, first = 1, last = 0 }
                lots[name] = lot
            end
            lot.last = lot.last + 1
            lot.each[lot.last], lot.left[lot.last] = (record.g or 0) / quantity, quantity
        elseif lot then
            local wanted, cost = quantity, 0
            while wanted > 0 and lot.first <= lot.last do
                local at = lot.first
                local took = min(wanted, lot.left[at])
                cost, wanted = cost + took * lot.each[at], wanted - took
                lot.left[at] = lot.left[at] - took
                if lot.left[at] <= 0 then lot.first = at + 1 end
            end
            local matched = quantity - wanted
            if matched > 0 then
                cost = floor(cost + 0.5)
                local revenue = floor((record.g or 0) * matched / quantity + 0.5)
                list[#list + 1] = { record = record, name = name, lower = name:lower(), quantity = matched, cost = cost,
                    revenue = revenue, profit = revenue - cost, margin = cost > 0 and (revenue - cost) / cost or 0 }
            end
        end
    end
    flips, flipsAt = list, changes
    return list
end

-- What an item's flips came to: how many of it, what they cost and what they sold for.
function H.ItemFlips(name)
    local quantity, cost, revenue = 0, 0, 0
    local all = Flips()
    for i = 1, #all do
        local flip = all[i]
        if flip.name == name then
            quantity, cost, revenue = quantity + flip.quantity, cost + flip.cost, revenue + flip.revenue
        end
    end
    return quantity, cost, revenue
end

---------------------------------------------------------------------------
-- Net worth: your gold, what's in your bags at auction prices, and your auctions. Worked out when its card is drawn,
-- at most once in WORTH_KEEP seconds while the tab stays up, and kept as one number a day for each character
-- (S.db.global.worth[realm][character][day]) for the card's line and for what it was a while ago.
---------------------------------------------------------------------------
local WORTH_KEEP = 30
local WORTH_DAYS = 120 -- how many days of numbers a character keeps
local worth = {}

local function BagsValue()
    local total = 0
    for bag = 0, NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4 do
        for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and not info.isBound then
                local price = ns.AuctionValue(info.hyperlink or info.itemID)
                if price then total = total + price * (info.stackCount or 1) end
            end
        end
    end
    return total
end

-- Your auctions as last seen (Owned.lua): what's still up at its price, and what sold with its gold still on the
-- way, less the cut. One that ran out is in the mail, and one whose gold came is in your gold.
local function AuctionsValue()
    local owned = S.Owned
    local rows = owned and owned.Rows and owned.Rows()
    if not rows then return 0 end
    local now, total = GetServerTime(), 0
    for i = 1, #rows do
        local row = rows[i]
        if not row.ends or row.ends > now then
            local value = (row.sold and row.total) or (row.buyout or row.bid or 0) * (row.quantity or 1)
            total = total + (row.sold and value - floor(value * CUT + 0.5) or value)
        end
    end
    return total
end

-- This character's figures now: gold, bags, auctions and total. Today's number is written as they're worked out.
local function Worth()
    local now = GetTime()
    if worth.at and now - worth.at < WORTH_KEEP then return worth end
    worth.at = now
    worth.gold, worth.bags, worth.auctions = GetMoney() or 0, BagsValue(), AuctionsValue()
    worth.total = worth.gold + worth.bags + worth.auctions
    local realm, me = S.Prices.RealmName(), Me()
    if realm and me then
        local all = S.db.global.worth
        local byCharacter = all[realm]
        if not byCharacter then
            byCharacter = {}
            all[realm] = byCharacter
        end
        local numbers = byCharacter[me]
        if not numbers then
            numbers = {}
            byCharacter[me] = numbers
        end
        local today = S.Prices.Today()
        if numbers[today] == nil then
            -- The first of a new day: the oldest go.
            for day in pairs(numbers) do
                if day < today - WORTH_DAYS then numbers[day] = nil end
            end
        end
        numbers[today] = worth.total
    end
    return worth
end

-- The numbers kept, by day, oldest first: one character's, or (EVERYONE) all of them added up, each one's number
-- standing until its next and its first standing for the days before it. Also the number that stood `back` days
-- ago if one was kept by then, the last day with a number, and how many characters went into it.
local function WorthSeries(byCharacter, who, back)
    local values = {}
    if not byCharacter then return values, nil, nil, 0 end
    local days, seen, firstOf, standing = {}, {}, {}, {}
    local count = 0
    for character, numbers in pairs(byCharacter) do
        if who == EVERYONE or character == who then
            local earliest
            for day in pairs(numbers) do
                if not seen[day] then
                    seen[day] = true
                    days[#days + 1] = day
                end
                if not earliest or day < earliest then earliest = day end
            end
            if earliest then
                firstOf[character] = numbers[earliest]
                count = count + 1
            end
        end
    end
    table.sort(days)
    local today = S.Prices.Today()
    local before
    for i = 1, #days do
        local day = days[i]
        local total = 0
        for character, first in pairs(firstOf) do
            local number = byCharacter[character][day]
            if number then standing[character] = number end
            total = total + (standing[character] or first)
        end
        values[i] = total
        if back and day <= today - back then before = total end
    end
    return values, before, days[#days], count
end

---------------------------------------------------------------------------
-- What the tab shows
---------------------------------------------------------------------------
local GAIN, LOSS = K.GAIN, K.LOSS
local KIND_NAMES = { sold = "Sold", bought = "Bought", posted = "Posted", expired = "Expired", cancelled = "Cancelled" }
-- Gold in or out for each kind of row.
local KIND_SIGN = { sold = 1, bought = -1, posted = -1, cancelled = -1, expired = 0 }
local PERIODS = { { "today", "Today" }, { "week", "7 days" }, { "month", "30 days" }, { "all", "All time" } }
local KINDS = { { "all", "All" }, { "sold", "Sold" }, { "bought", "Bought" }, { "posted", "Posted" },
    { "expired", "Expired" }, { "cancelled", "Cancelled" }, { "flips", "Flips" } }
-- The lists beside the chart: what earned the most, what expired the most, and what flips made.
local SIDES = { { "earned", "Earned" }, { "expired", "Expired" }, { "flips", "Flips" } }
local SPANS = { today = 1, week = 7, month = 30 }
-- What a period's figures are measured against: as many days before it. All time has nothing before it.
local BEFORE = { today = "Yesterday", week = "The 7 days before", month = "The 30 days before" }
local AGO = { today = "Yesterday", week = "7 days ago", month = "30 days ago" }
-- The chart: how many bars, and how many days each one covers.
local CHART = { today = { 7, 1 }, week = { 7, 1 }, month = { 30, 1 }, all = { 26, 7 } }
local MOST_BARS = 30
local SIDE_ROWS = 6
local MOST_CHANGE = 9.99 -- a change past this shows as this: +999%
local CARD_GAP = 8
local NO_HISTORY = "Open a mailbox to bring in your sales and purchases."
local NO_MATCH = "Nothing here."
local NO_FLIPS = "A flip is something you bought at the auction house and sold again."
local NO_CHART = "Nothing earned or spent."
local PENDING = "Waiting for its letter"

local period, kindShown, searchText = "all", "all", ""
local sideShown, characterShown = "earned", EVERYONE
-- The bar of the chart the list is held to: its first and last day, and what it's called.
local dayFrom, dayTo, dayLabel
local manyCharacters = false
-- The chart's bars, the ones it's drawing, and the line through the bar the list is held to.
local bars, points, dayMark = {}, {}, { index = 0 }

-- The characters the history names, for the filter: names by name (and EVERYONE), and their order. Kept until the
-- history changes.
local characterNames, characterOrder, charactersAt
local function Characters(book)
    if charactersAt ~= changes then
        characterNames, characterOrder = { [EVERYONE] = "All characters" }, { EVERYONE }
        for i = 1, #book do
            local name = book[i].c
            if name and not characterNames[name] then
                characterNames[name] = name
                characterOrder[#characterOrder + 1] = name
            end
        end
        table.sort(characterOrder)
        -- With no realm yet there's no history to have read.
        charactersAt = book ~= NONE and changes or nil
    end
    return characterNames, characterOrder
end

-- Rows wrap records with what the table shows and sorts by, worked out once (rowOf, above).
local function RowOf(record)
    local row = rowOf[record]
    if not row then
        row = { record = record, lower = record.n:lower(), who = record.w or "", kind = KIND_NAMES[record.k] or "" }
        row.change = (KIND_SIGN[record.k] or 0) * (record.g or 0)
        row.each = (record.q or 1) > 1 and (record.k == "sold" or record.k == "bought") and floor((record.g or 0) / record.q) or nil
        rowOf[record] = row
    end
    return row
end

-- The day a time falls on, on this computer's clock.
local function DayOf(when, offset) return floor((when + offset) / DAY) end

-- Money with its sign, for a tooltip and a card's note.
local function SignedMoney(copper)
    return (copper < 0 and "-" or copper > 0 and "+" or "") .. K.Money(copper)
end
local function SignColor(amount) return amount > 0 and GAIN or amount < 0 and LOSS or P.text end

local function ItemIcon(record)
    return record.i and C_Item.GetItemIconByID(record.i) or QUESTION_MARK
end

-- Both tables' rows hold the record they're about: a row of the history, or a flip's sale.
local function ItemName(e)
    local id = e.record.i
    local quality = id and C_Item.GetItemQualityByID(id)
    return K.QualityCode(quality) .. e.record.n .. "|r"
end
local function TimeOf(e) return e.record.t end
local function TimeText(e) return date("%b %d, %H:%M", e.record.t) end
local function CharacterOf(e) return e.record.c or "" end
local function Muted() return P.muted end
local function OneCharacter() return not manyCharacters end

local function Columns()
    return {
        { key = "time", title = "Date", width = 104, sort = TimeOf, text = TimeText },
        { key = "kind", title = "Type", width = 72,
          color = function(e)
              if e.change > 0 then return GAIN elseif e.change < 0 and e.record.k == "bought" then return LOSS end
              return P.muted
          end },
        { key = "name", title = "Item", fill = 1.5, sort = function(e) return e.lower end,
          icon = function(e) return ItemIcon(e.record) end, text = ItemName },
        { key = "quantity", title = "Qty", width = 56, justify = "RIGHT", sort = function(e) return e.record.q end,
          text = function(e) return e.record.q end },
        { key = "each", title = "Each", width = 104, justify = "RIGHT", money = function(e) return e.each end },
        { key = "change", title = "Gold", width = 118, justify = "RIGHT", signed = true,
          money = function(e) return e.change ~= 0 and e.change or nil end,
          color = function(e) return SignColor(e.change) end },
        -- A sale noted as it happened has no buyer until its letter is read.
        { key = "who", title = "Buyer or seller", fill = 0.7, color = Muted,
          text = function(e) return e.record.p and PENDING or e.who end },
        { key = "character", title = "Character", width = 90, sort = CharacterOf, text = CharacterOf, color = Muted,
          hide = OneCharacter },
    }
end

local function FlipColumns()
    local function color(e) return SignColor(e.profit) end
    return {
        { key = "time", title = "Sold", width = 104, sort = TimeOf, text = TimeText },
        { key = "name", title = "Item", fill = 1.5, sort = function(e) return e.lower end,
          icon = function(e) return ItemIcon(e.record) end, text = ItemName },
        { key = "quantity", title = "Qty", width = 56, justify = "RIGHT" },
        { key = "cost", title = "Bought for", width = 112, justify = "RIGHT", money = function(e) return e.cost end },
        { key = "revenue", title = "Sold for", width = 112, justify = "RIGHT", money = function(e) return e.revenue end },
        { key = "profit", title = "Profit", width = 118, justify = "RIGHT", signed = true, color = color,
          money = function(e) return e.profit end },
        { key = "margin", title = "Margin", width = 66, justify = "RIGHT", color = color,
          text = function(e) return K.Percent(max(-MOST_CHANGE, min(MOST_CHANGE, e.margin))) end },
        { key = "character", title = "Character", width = 90, sort = CharacterOf, text = CharacterOf, color = Muted,
          hide = OneCharacter },
    }
end

---------------------------------------------------------------------------
-- The cards
---------------------------------------------------------------------------
-- How the cards' figures roll to a new amount.
local ROLL_SIGNED = { signed = true }

-- A card's tag: how far its figure is from the one before it, as a percentage. costly: more of it is worse.
local function Compare(card, value, before, costly)
    card.before = before
    if not (value and before) or before == 0 then return card.tag:Set("") end
    local change = max(-MOST_CHANGE, min(MOST_CHANGE, (value - before) / abs(before)))
    local text = K.Percent(change)
    card.tag:Set(text, text == "0%" and P.muted or (change > 0) ~= costly and GAIN or LOSS)
end

-- Pointing at a card shows the figure its tag measures against.
local function ShowBefore(card)
    local title, before = BEFORE[period], card.before
    if not (title and before) then return end
    local text
    if card.signed then
        text = SignedMoney(before)
    elseif before < 0 then
        text = "+" .. K.Money(-before) -- more deposits came back than were paid
    else
        text = K.Money(before)
    end
    local body = P.body
    GameTooltip:SetOwner(card, "ANCHOR_RIGHT")
    GameTooltip:SetText(title, 1, 1, 1)
    GameTooltip:AddDoubleLine(card.name, text, body[1], body[2], body[3], 1, 1, 1)
    GameTooltip:Show()
end

local function HideCardTip(card) W.HideTooltip(card) end

-- Net worth's card: what it's made of, or with several characters, what each has.
local function ShowWorth(card)
    local live, who = card.live, card.who
    if not live then return end
    local realm, me = S.Prices.RealmName(), Me()
    local byCharacter = realm and S.db.global.worth[realm]
    local each = who == EVERYONE and card.characters > 1 and byCharacter
    local mine = who == EVERYONE or who == me
    local before = AGO[period] and card.before
    -- Another character's number has nothing under it but what it was.
    if not (each or mine or before) then return end
    local body = P.body
    GameTooltip:SetOwner(card, "ANCHOR_RIGHT")
    GameTooltip:SetText(card.name, 1, 1, 1)
    if each then
        local names = {}
        for character in pairs(byCharacter) do names[#names + 1] = character end
        table.sort(names)
        for _, character in ipairs(names) do
            local latest
            for day in pairs(byCharacter[character]) do
                if not latest or day > latest then latest = day end
            end
            if latest then
                GameTooltip:AddDoubleLine(character, K.Money(byCharacter[character][latest]), body[1], body[2], body[3], 1, 1, 1)
            end
        end
    elseif mine then
        GameTooltip:AddDoubleLine("Gold", K.Money(live.gold), body[1], body[2], body[3], 1, 1, 1)
        GameTooltip:AddDoubleLine("Bags, at auction prices", K.Money(live.bags), body[1], body[2], body[3], 1, 1, 1)
        GameTooltip:AddDoubleLine("Your auctions", K.Money(live.auctions), body[1], body[2], body[3], 1, 1, 1)
    end
    if before then
        GameTooltip:AddDoubleLine(AGO[period], K.Money(before), body[1], body[2], body[3], 1, 1, 1)
    end
    GameTooltip:Show()
end

-- Net worth's note stops before the card's line. A note too long for that has the card's whole width, and the line
-- gives way: a narrow card has room for one of the two.
local function FitWorthNote()
    local card = H.worth
    local sparkWidth = card and card.sparkWidth
    local width = sparkWidth and card:GetWidth() or 0
    if width <= 0 then return end
    local note = card.note
    local needed = note.GetUnboundedStringWidth and note:GetUnboundedStringWidth() or note:GetStringWidth()
    local beside = card.lined == true and needed <= width - 16 - (sparkWidth + 22)
    card.spark:SetShown(beside)
    local right = beside and -(sparkWidth + 22) or -16
    if card.noteRight ~= right then
        card.noteRight = right
        note:SetPoint("BOTTOMRIGHT", right, 10)
    end
end

local function FillWorth()
    local card = H.worth
    local live = Worth()
    local realm, me = S.Prices.RealmName(), Me()
    local who = characterShown
    local values, before, lastDay, count = WorthSeries(realm and S.db.global.worth[realm], who, SPANS[period])
    local mine = who == EVERYONE or who == me
    local total = values[#values] or mine and live.total or nil
    card.live, card.who, card.characters = live, who, count
    if total then card:SetMoney(total) else card:SetText("Not known yet") end
    card.lined = #values > 1
    card:SetSpark(card.lined and values or nil)
    Compare(card, total, before, false)
    if not mine then
        -- Another character's, as it stood the last time this tab was open on them.
        local ago = lastDay and S.Prices.Today() - lastDay
        card:SetNote(ago and ("As of " .. date("%b %d", GetServerTime() - ago * DAY)) or "Open the Ledger on that character")
    elseif who == EVERYONE and count > 1 then
        card:SetNote(count .. " characters")
    else
        card:SetNote("Gold, bags and auctions")
    end
    FitWorthNote()
end

---------------------------------------------------------------------------
-- The chart: what each day earned and spent as bars, and the profit they add up to as a line.
---------------------------------------------------------------------------
local function BarTip(bar, _, tooltip)
    local body, muted = P.body, P.muted
    tooltip:SetText(bar.label, 1, 1, 1)
    tooltip:AddDoubleLine("Earned", K.Money(bar.earned), body[1], body[2], body[3], 1, 1, 1)
    tooltip:AddDoubleLine("Spent", K.Money(bar.out), body[1], body[2], body[3], 1, 1, 1)
    local fees = bar.fees
    if fees ~= 0 then
        tooltip:AddDoubleLine("Deposits and fees", (fees < 0 and "+" or "") .. K.Money(abs(fees)), body[1], body[2], body[3], 1, 1, 1)
    end
    local color = bar.net > 0 and GAIN or bar.net < 0 and LOSS or P.bright
    tooltip:AddDoubleLine("Profit", SignedMoney(bar.net), body[1], body[2], body[3], color[1], color[2], color[3])
    tooltip:AddDoubleLine("Profit so far", SignedMoney(bar.sum), body[1], body[2], body[3], 1, 1, 1)
    local hint
    if bar.from == dayFrom and bar.to == dayTo then
        hint = "Click to show all days."
    elseif bar.from == bar.to then
        hint = "Click to show only this day."
    else
        hint = "Click to show only this week."
    end
    tooltip:AddLine(hint, muted[1], muted[2], muted[3])
    return true
end

-- A click holds the list to the bar's days; a click on the same bar lets go.
local function BarClicked(bar)
    if bar.from == dayFrom and bar.to == dayTo then
        dayFrom, dayTo, dayLabel = nil, nil, nil
    else
        dayFrom, dayTo, dayLabel = bar.from, bar.to, bar.label
    end
    H.Fill()
end

---------------------------------------------------------------------------
-- Filling it in
---------------------------------------------------------------------------
-- Adds to an item's line in the list beside the chart.
local function Tally(totals, list, record, amount)
    local total = totals[record.n]
    if not total then
        total = { name = record.n, record = record, amount = 0 }
        totals[record.n] = total
        list[#list + 1] = total
    end
    total.amount = total.amount + amount
end

local function ByAmount(a, b)
    if a.amount ~= b.amount then return a.amount > b.amount end
    return a.name < b.name
end

local function PlaceSearch()
    local search = H.search
    search:ClearAllPoints()
    search:SetPoint("LEFT", manyCharacters and H.who or H.periods, "RIGHT", 10, 0)
    search:SetPoint("RIGHT", H.more, "LEFT", -8, 0)
end

local BuildFlipTable

function H.Fill()
    if not H.table then return end
    local book = Book() or NONE
    local now = GetServerTime()
    -- How far local time is from the server's clock, summer time included.
    local utc = date("!*t", now)
    utc.isdst = date("*t", now).isdst
    local offset = now - time(utc)
    local today = DayOf(now, offset)
    local span = SPANS[period]
    local from = span and today - span + 1 or nil
    local before = from and from - span or nil
    local search = searchText:lower()
    H.filled = searchText

    -- The character filter shows once the history names two.
    local names, order = Characters(book)
    local many = #order > 2
    if characterShown ~= EVERYONE and not (many and names[characterShown]) then
        characterShown = EVERYONE
        H.who:Refresh()
    end
    if many ~= manyCharacters then
        manyCharacters = many
        H.who:SetShown(many)
        PlaceSearch()
        H.table:Layout()
        if H.flipTable then H.flipTable:Layout() end
    end
    local who = characterShown

    local barCount, barDays = CHART[period][1], CHART[period][2]
    for i = 1, MOST_BARS do
        local bar = bars[i]
        bar.earned, bar.out, bar.fees = 0, 0, 0
        if i <= barCount then
            local ago = (barCount - i) * barDays
            bar.to = today - ago
            bar.from = bar.to - barDays + 1
            if barDays == 1 then
                bar.label = date("%b %d", now - ago * DAY)
            else
                bar.label = "Week of " .. date("%b %d", now - (ago + barDays - 1) * DAY)
            end
        end
    end

    local side, showFlips, picked = sideShown, kindShown == "flips", dayFrom ~= nil
    local rows, sideList, totals = {}, {}, {}
    local earned, spent, fees, sold, bought, posted, expired, cut = 0, 0, 0, 0, 0, 0, 0, 0
    local earnedBefore, spentBefore, feesBefore = 0, 0, 0
    local first
    for i = 1, #book do
        local record = book[i]
        if who == EVERYONE or record.c == who then
            local row = RowOf(record)
            if search == "" or row.lower:find(search, 1, true) or row.who:lower():find(search, 1, true) then
                local day = DayOf(record.t, offset)
                local kind, gold, back = record.k, record.g or 0, record.d or 0
                -- The chart reaches back past Today, so it's worked out before the period's asked about.
                local bar = day <= today and bars[barCount - floor((today - day) / barDays)]
                if bar then
                    if kind == "sold" then
                        bar.earned, bar.fees = bar.earned + gold, bar.fees - back
                    elseif kind == "bought" then
                        bar.out = bar.out + gold
                    elseif kind ~= "expired" then
                        bar.fees = bar.fees + gold
                    end
                end
                local inPeriod = not from or day >= from
                if inPeriod then
                    if not first or record.t < first then first = record.t end
                    if kind == "sold" then
                        earned, sold, cut = earned + gold, sold + (record.q or 1), cut + (record.f or 0)
                        fees = fees - back
                        if side == "earned" then Tally(totals, sideList, record, gold) end
                    elseif kind == "bought" then
                        spent, bought = spent + gold, bought + (record.q or 1)
                    elseif kind == "posted" then
                        fees, posted = fees + gold, posted + 1
                    elseif kind == "cancelled" then
                        fees = fees + gold
                    elseif kind == "expired" then
                        expired = expired + 1
                        if side == "expired" then Tally(totals, sideList, record, 1) end
                    end
                elseif before and day >= before then
                    -- The same number of days before the period, for what the cards' tags measure against.
                    if kind == "sold" then
                        earnedBefore, feesBefore = earnedBefore + gold, feesBefore - back
                    elseif kind == "bought" then
                        spentBefore = spentBefore + gold
                    elseif kind == "posted" or kind == "cancelled" then
                        feesBefore = feesBefore + gold
                    end
                end
                -- A bar of the chart, once clicked, decides the list's days whatever the period.
                if not showFlips and (kindShown == "all" or kindShown == kind) then
                    if picked then
                        if day >= dayFrom and day <= dayTo then rows[#rows + 1] = row end
                    elseif inPeriod then
                        rows[#rows + 1] = row
                    end
                end
            end
        end
    end

    -- Flips are worked out only while something shows them.
    local flipRows, flipProfit = {}, 0
    if showFlips or side == "flips" then
        local all = Flips()
        for i = 1, #all do
            local flip = all[i]
            local sale = flip.record
            if (who == EVERYONE or sale.c == who) and (search == "" or flip.lower:find(search, 1, true)) then
                local soldOn = DayOf(sale.t, offset)
                local counted = not from or soldOn >= from
                if counted then
                    flipProfit = flipProfit + flip.profit
                    if side == "flips" then Tally(totals, sideList, sale, flip.profit) end
                end
                if picked then
                    if soldOn >= dayFrom and soldOn <= dayTo then flipRows[#flipRows + 1] = flip end
                elseif counted then
                    flipRows[#flipRows + 1] = flip
                end
            end
        end
    end

    local profit = earned - spent - fees
    local days = span or max(1, first and today - DayOf(first, offset) + 1 or 1)
    S.Anim.RollMoney(H.profit.value, profit, ROLL_SIGNED)
    W.Paint(H.profit.value, profit > 0 and GAIN or profit < 0 and LOSS or P.bright)
    S.Anim.RollMoney(H.earned.value, earned)
    S.Anim.RollMoney(H.spent.value, spent)
    S.Anim.RollMoney(H.fees.value, fees < 0 and -fees or fees, fees < 0 and ROLL_SIGNED or nil)
    W.Paint(H.fees.value, fees < 0 and GAIN or P.bright)
    H.profit:SetNote(SignedMoney(floor(profit / days)) .. " a day")
    H.earned:SetNote(FormatLargeNumber(sold) .. " sold, " .. K.Money(cut) .. " cut")
    H.spent:SetNote(FormatLargeNumber(bought) .. " bought")
    H.fees:SetNote(posted .. " posted, " .. expired .. " expired")
    Compare(H.profit, profit, before and earnedBefore - spentBefore - feesBefore, false)
    Compare(H.earned, earned, before and earnedBefore, false)
    Compare(H.spent, spent, before and spentBefore, true)
    Compare(H.fees, fees, before and feesBefore, true)
    FillWorth()

    local running, any = 0, false
    local sums = {}
    for i = 1, barCount do
        local bar = bars[i]
        bar.net = bar.earned - bar.out - bar.fees
        running = running + bar.net
        -- What was spent hangs under the line.
        bar.sum, bar.spent = running, -bar.out
        sums[i] = running
        any = any or bar.earned ~= 0 or bar.out ~= 0 or bar.fees ~= 0
    end
    for i = 1, MOST_BARS do points[i] = any and i <= barCount and bars[i] or nil end
    dayMark.index = 0
    if picked then
        for i = 1, barCount do
            if bars[i].from == dayFrom and bars[i].to == dayTo then dayMark.index = i end
        end
    end
    H.chart:SetData(points)
    H.chartNote:SetText(barDays == 1 and "By day" or "By week")
    H.profit:SetSpark(any and sums or nil, running < 0 and LOSS or GAIN)

    table.sort(sideList, ByAmount)
    for i = #sideList, SIDE_ROWS + 1, -1 do sideList[i] = nil end
    local top = 0
    for i = 1, #sideList do top = max(top, abs(sideList[i].amount)) end
    for i = 1, #sideList do
        local entry = sideList[i]
        local amount = entry.amount
        entry.share = top > 0 and abs(amount) / top or 0
        if side == "expired" then
            entry.text, entry.barColor = FormatLargeNumber(amount), LOSS
        elseif side == "flips" then
            entry.color, entry.barColor = SignColor(amount), amount < 0 and LOSS or GAIN
        else
            entry.barColor = GAIN
        end
    end
    local none = #book == 0
    H.sideValue.signed = side == "flips"
    H.side:SetEmpty(none and "" or NO_MATCH)
    H.side:SetEntries(sideList)
    if side == "flips" and #sideList > 0 then
        local sign = flipProfit < 0 and "-" or flipProfit > 0 and "+" or ""
        H.sideTotal:SetText("Total: " .. sign .. K.Money(abs(flipProfit)))
        W.Paint(H.sideTotal, flipProfit > 0 and GAIN or flipProfit < 0 and LOSS or P.bright)
        H.sideTotal:Show()
        H.side:SetPoint("TOPLEFT", 8, -58)
    else
        H.sideTotal:SetText("")
        H.sideTotal:Hide()
        H.side:SetPoint("TOPLEFT", 8, -40)
    end

    if showFlips then
        if not H.flipTable then BuildFlipTable() end
        H.flipTable:SetEmpty(none and "" or #Flips() == 0 and NO_FLIPS or NO_MATCH)
        H.flipTable:SetEntries(flipRows, true)
    else
        H.table:SetEmpty(none and "" or NO_MATCH)
        H.table:SetEntries(rows, true)
    end
    H.table:SetShown(not showFlips)
    if H.flipTable then H.flipTable:SetShown(showFlips) end
    H.empty:SetShown(none)
    H.dayText:SetText(picked and dayLabel or "")
    H.dayClear:SetShown(picked)
end

-- Shows what the history has of one item (or player): searched for over all time, unless `keep` leaves the period,
-- the kind and the day as they are.
function H.Search(text, keep)
    searchText = text or ""
    if not keep then
        period, kindShown = "all", "all"
        dayFrom, dayTo, dayLabel = nil, nil, nil
    end
    if not H.table then return end
    H.search:SetText(searchText)
    H.periods:Choose(period)
    H.kinds:Choose(kindShown)
    Refill()
end

---------------------------------------------------------------------------
-- Export and import
---------------------------------------------------------------------------
-- A CSV field in quotes; Scan.lua's price export uses these two as well.
local function Quoted(text) return '"' .. text:gsub('"', '""') .. '"' end
-- Gold as a number a spreadsheet can add up, down to the copper.
local function Gold(copper) return string.format("%.4f", (copper or 0) / 10000) end
S.CSVQuote, S.CSVGold = Quoted, Gold

-- What's in the list, in its order, as CSV. Flips have columns of their own, which an import doesn't read.
function H.Export()
    if not H.table then return end
    -- What's typed counts even before the search has run.
    if H.filled ~= searchText then H.Fill() end
    local lines
    if kindShown == "flips" then
        lines = { "Date,Item,Item ID,Quantity,Bought for,Sold for,Profit,Character" }
        for _, flip in ipairs(H.flipTable and H.flipTable.entries or NONE) do
            local sale = flip.record
            lines[#lines + 1] = table.concat({ date("%Y-%m-%d %H:%M", sale.t), Quoted(flip.name), sale.i or "", flip.quantity,
                Gold(flip.cost), Gold(flip.revenue), Gold(flip.profit), Quoted(sale.c or "") }, ",")
        end
    else
        lines = { "Date,Type,Item,Item ID,Quantity,Gold,Auction house cut,Deposit returned,Buyer or seller,Character,Mail expires" }
        for _, row in ipairs(H.table.entries) do
            local record = row.record
            -- A sale still waiting for its letter stays out: the letter brings it, with the exact figures.
            if not record.p then
                lines[#lines + 1] = table.concat({ date("%Y-%m-%d %H:%M", record.t), row.kind, Quoted(record.n), record.i or "",
                    record.q or 1, Gold(row.change), Gold(record.f), Gold(record.d), Quoted(row.who), Quoted(record.c or ""),
                    record.m or "" }, ",")
            end
        end
    end
    local count = #lines - 1
    if count == 0 then return K.Toast("Nothing to export.") end
    local text = table.concat(lines, "\n")
    K.Dialog({ title = "Copy this text", multiline = true, inputText = text, focus = true, wide = true,
        confirm = "Close", hideCancel = true })
    K.Toast(count .. K.Plural(count, " row", " rows") .. " to copy")
    return text
end

local KIND_OF = {}
for kind, name in pairs(KIND_NAMES) do KIND_OF[name] = kind end

-- A row's fields, split on commas outside quotes, with doubled quotes inside them. nil if the quotes don't add up.
local function Fields(line)
    local fields, at = {}, 1
    while true do
        if line:sub(at, at) == '"' then
            local parts, from = {}, at + 1
            while true do
                local close = line:find('"', from, true)
                if not close then return nil end
                parts[#parts + 1] = line:sub(from, close - 1)
                if line:sub(close + 1, close + 1) ~= '"' then
                    at = close + 1
                    break
                end
                parts[#parts + 1] = '"'
                from = close + 2
            end
            fields[#fields + 1] = table.concat(parts)
            if at > #line then return fields end
            if line:sub(at, at) ~= "," then return nil end
            at = at + 1
        else
            local comma = line:find(",", at, true)
            if not comma then
                fields[#fields + 1] = line:sub(at)
                return fields
            end
            fields[#fields + 1] = line:sub(at, comma - 1)
            at = comma + 1
        end
    end
end

local function Copper(gold) return floor(abs(tonumber(gold) or 0) * 10000 + 0.5) end
-- Pasted text goes on to be drawn: no links, colors or pictures from it.
local function Plain(text) return (text:gsub("|", "")) end

local function ParseRow(line)
    local f = Fields(line)
    if not f or #f < 10 then return nil end
    local kind, name = KIND_OF[f[2]], Plain(f[3])
    local quantity, gold = tonumber(f[5]), tonumber(f[6])
    local year, month, day, hour, minute = f[1]:match("^(%d%d%d%d)%-(%d%d)%-(%d%d) (%d%d):(%d%d)$")
    if not (kind and year and quantity and gold) or name == "" then return nil end
    local when = time({ year = tonumber(year), month = tonumber(month), day = tonumber(day), hour = tonumber(hour),
        min = tonumber(minute) })
    if not when then return nil end
    local who, character = Plain(f[9]), Plain(f[10])
    local record = { k = kind, t = when, n = name, i = tonumber(f[4]), q = max(1, floor(quantity)), g = Copper(gold),
        w = who ~= "" and who or nil, c = character ~= "" and character or nil, m = tonumber(f[11] or "") }
    if kind == "sold" then record.f, record.d = Copper(f[7]), Copper(f[8]) end
    return record
end

local function RowKey(record) return record.k .. "|" .. record.n .. "|" .. record.q .. "|" .. FirstName(record.c) end
-- Whether a record is an exported row. A sale's gold and buyer can be from before its letter in one of them.
local function IsRow(record, row)
    return MaybeSameCharacter(record.c, row.c) and (not record.w or not row.w or record.w == row.w)
        and (record.g == row.g or (record.a ~= nil and row.m == nil)) and abs(record.t - row.t) < SAME_ROW
        and (not record.m or not row.m or abs(record.m - row.m) < SAME_ROW)
end

-- Adds a pasted export to this realm's history. What's already here stays one: the times in an export are to the
-- minute, so a row matches one that says the same within a moment of it. Returns how many were added, known and unread.
function H.Import(text)
    local book = Book()
    if not book then return 0, 0, 0 end
    local here = {}
    for _, record in ipairs(book) do
        local key = RowKey(record)
        here[key] = here[key] or {}
        table.insert(here[key], record)
    end
    local added, known, unread = 0, 0, 0
    for line in text:gmatch("[^\r\n]+") do
        if line:find("%S") and not line:find("^Date,") then
            local record = ParseRow(line)
            if not record then
                unread = unread + 1
            else
                local same, best = here[RowKey(record)] or {}, nil
                for i = 1, #same do
                    if IsRow(same[i], record) and (not best or abs(same[i].t - record.t) < abs(same[best].t - record.t)) then
                        best = i
                    end
                end
                if best then
                    table.remove(same, best)
                    known = known + 1
                else
                    book[#book + 1] = record
                    added = added + 1
                end
            end
        end
    end
    if added > 0 then
        table.sort(book, function(a, b) return (a.t or 0) < (b.t or 0) end)
        idByName = nil
        Changed()
    end
    -- An imported letter may still be in an open mailbox.
    if letters and added > 0 then
        H.MailClosed()
        H.MailOpened()
    end
    Refill()
    local say = "Imported " .. added .. "."
    if known > 0 then say = say .. " " .. known .. " already here." end
    if unread > 0 then say = say .. " " .. unread .. K.Plural(unread, " line", " lines") .. " couldn't be read." end
    S.Window.Status(say)
    K.Toast(say)
    return added, known, unread
end

local function ShowImport()
    K.Dialog({ title = "Paste an export to import", multiline = true, inputText = "", focus = true, wide = true,
        confirm = "Import", onConfirm = function(_, text) H.Import(text or "") end })
end

---------------------------------------------------------------------------
-- TSM's accounting. In TSM mode, once a session and a little after login, what TradeSkillMaster saved of your auction
-- sales, purchases and expired and cancelled auctions is added to this realm's history. TSM writes it as CSV text per
-- realm ("r@<realm>@internalData@csvSales" and so on) when you log out, and stamps each row with the time it was
-- first saved, in a list beside it: rows stamped after the newest one read last time are new, so nothing is read
-- twice. A row this history already has, from a letter it read itself, is the same sale: same kind, item, character,
-- quantity and price, and dated as its letter. All rows read are matched together, each to a record of its own (s), so
-- one alike that TSM reads later is looked for elsewhere. Its vendor, trade and COD rows, its other income and expenses
-- and its gold log aren't auction house rows, and stay where they are.
---------------------------------------------------------------------------
do
    local TSM_BATCH = 100 -- rows read a frame
    local TSM_WAIT = 2 -- seconds after login before reading starts
    local TSM_NAME_TRIES = 3 -- passes over rows whose item the game hadn't loaded yet
    local TSM_NEAR = 60 -- seconds a row's date is off from its letter's here, but for those TSM_SAME is for
    local TSM_SOURCES = {
        { kind = "sold", csv = "csvSales", times = "saveTimeSales", tag = "sale", priced = true },
        { kind = "bought", csv = "csvBuys", times = "saveTimeBuys", tag = "buy", priced = true },
        { kind = "expired", csv = "csvExpired", times = "saveTimeExpires", tag = "expire" },
        { kind = "cancelled", csv = "csvCancelled", times = "saveTimeCancels", tag = "cancel" },
    }
    local PRICED_ROW = "^([^,]*),(%d+),(%d+),(%d+),([^,]*),([^,]*),([%d%.]+),([^,]*)$"
    local PLAIN_ROW = "^([^,]*),(%d+),(%d+),([^,]*),([%d%.]+)$"

    -- The realm TSM keeps this character's accounting under: on WoW Forever that's the realm's rules ("PvP", "Normal"),
    -- not its name. Its own list of characters says, as "First Surname - Realm".
    local function TSMRealm(db, me, realmName)
        local scopes = type(db._scopeKeys) == "table" and db._scopeKeys or nil
        local chars = scopes and scopes.char
        if type(chars) == "table" then
            local prefix = me .. " - "
            for _, entry in ipairs(chars) do
                if type(entry) == "string" and entry:sub(1, #prefix) == prefix then return entry:sub(#prefix + 1) end
            end
        end
        if realmName and type(db["r@" .. realmName .. "@internalData@csvSales"]) == "string" then return realmName end
        local realms = scopes and scopes.realm
        if type(realms) == "table" and #realms == 1 then return realms[1] end
        return nil
    end

    -- An item's ID and its name from TSM's item string ("i:6563::1:12719": item, suffix, then bonus IDs), as its letter
    -- would name it. The name is nil while the game hasn't loaded the item; asking loads it. A plain item's name can also
    -- come from the names saved at the auction house.
    local function TSMItem(itemString)
        local id, suffix, bonus = itemString:match("^i:(%d+):?([^:]*):?(.*)$")
        id = tonumber(id)
        if not id then return nil end
        if suffix == "" and bonus == "" then return id, C_Item.GetItemInfo(id) or (S.Prices.NameOf(id)) end
        return id, (C_Item.GetItemInfo("item:" .. id .. "::::::" .. suffix .. "::::::" .. bonus))
    end

    -- A record of the history written by this character, or by its first name before surnames were kept.
    local function SameCharacter(record, character)
        local c = record.c
        return c == nil or c == character or (not c:find(" ", 1, true) and c == FirstName(character))
    end

    -- Whether a record's item can be a TSM row's: gear of one item ID sells under many names. One name inside the other is
    -- the same item, named with its suffix in one place and without it in the other.
    local function MaybeSameItem(record, name)
        local n = record.n
        return not (n and name) or n == name or n:find(name, 1, true) ~= nil or name:find(n, 1, true) ~= nil
    end

    -- How surely a record's other player is a TSM row's: 1 when both say the same (a row says "?" or the game's words for
    -- several), 2 when the record's letter hadn't named them, 3 when only one of them names one, nil for two players.
    local function SamePlayer(record, who)
        local several = who == nil or who == "" or who == "?" or who == AUCTION_HOUSE_MAIL_MULTIPLE_BUYERS
            or who == AUCTION_HOUSE_MAIL_MULTIPLE_SELLERS
        if record.u or (record.a and not record.m) then return 2 end
        if several or record.w == nil then return several and record.w == nil and 1 or 3 end
        return MaybeSameCharacter(record.w, who) and 1 or nil
    end

    -- When a record's letter came, or nil when that's further than this from a TSM row's time; and whether its letter was
    -- read, rather than only the sale noted as it happened.
    local function TSMDate(record, when, within)
        local dated = record.m and record.m - MAIL_DAYS * DAY or not record.a and record.t
        if dated then return abs(dated - when) <= within and dated or nil, true end
        local from, to, likely = LetterDates(record)
        if within < TSM_SAME then return abs(likely - when) <= within and likely or nil, false end
        return when >= from and when <= to and likely or nil, false
    end

    -- Whether a record can be a part of a TSM row: its date (TSMDate), or nil. One that answered a row of an earlier import
    -- isn't free. sure: only by a player this sure (SamePlayer), or false for whoever sold it to whoever.
    local function Fits(record, row, quantity, within, sure)
        if record.q ~= quantity or (record.s and record.s <= row.since)
            or (row.source.priced and not SameGold(record, row.price * quantity, quantity))
            or not MaybeSameItem(record, row.name) then return nil end
        if sure ~= false then
            local player = SamePlayer(record, row.who)
            if not player or (sure and player ~= sure) or not SameCharacter(record, row.character) then return nil end
        end
        return TSMDate(record, row.when, within)
    end

    -- Takes the record already here that is this part of a TSM row, so it answers for one part only: those with a letter
    -- first, and the earliest of them.
    local function TakeKnown(run, row, quantity, within, sure)
        local bucket, used = run.index[row.source.kind .. row.itemID], run.used
        local best, bestDate, bestRead
        for i = 1, bucket and #bucket or 0 do
            local record = bucket[i]
            if not used[record] then
                local date, read = Fits(record, row, quantity, within, sure)
                local better = date and not best
                if date and best then
                    if read ~= bestRead then better = read
                    elseif read then better = date < bestDate
                    else better = abs(date - row.when) < abs(bestDate - row.when) end
                end
                if better then best, bestDate, bestRead = record, date, read end
            end
        end
        if best then used[best] = row end
        return best ~= nil
    end

    -- With none free, takes one from a row that can have another instead, however many have to move over: a part is left
    -- without a record only when there's none for it. tried: the records asked for already.
    local function MoveOver(run, row, quantity, tried)
        local bucket, used = run.index[row.source.kind .. row.itemID], run.used
        tried = tried or {}
        for i = 1, bucket and #bucket or 0 do
            local record = bucket[i]
            if not tried[record] and Fits(record, row, quantity, TSM_SAME) then
                tried[record] = true
                if not used[record] or MoveOver(run, used[record], quantity, tried) then
                    used[record] = row
                    return true
                end
            end
        end
        return false
    end

    local tsmRun -- the import under way
    local tsmDone = false -- it's run, or can't, this session

    -- The history, by kind and item: what TSM's rows are looked for in.
    local function IndexBook(run)
        local index, ids = {}, IDByName(run.book)
        for _, record in ipairs(run.book) do
            local itemID = record.i or ids[record.n]
            if itemID then
                local key = record.k .. itemID
                local bucket = index[key]
                if not bucket then
                    bucket = {}
                    index[key] = bucket
                end
                bucket[#bucket + 1] = record
            end
        end
        run.index = index
    end

    local function TSMFinish(run, keepMarks)
        tsmRun, tsmDone = nil, true
        if keepMarks then
            for tag, mark in pairs(run.marks) do run.from[tag] = mark end
        end
        if run.added > 0 then
            table.sort(run.book, function(a, b) return (a.t or 0) < (b.t or 0) end)
            idByName = nil
            Changed()
            Refill()
            if S.Desk and S.Desk.Refresh then S.Desk.Refresh() end
            ns.HST:Print("Ledger: " .. run.added .. K.Plural(run.added, " row", " rows") .. " added from TradeSkillMaster.")
        end
    end

    -- Looks for a row's parts that haven't been found (missing: their quantities). TSM adds like rows together, so a row of
    -- quantity 6 in stacks of 2 is three auctions, as three letters would be.
    local function Look(run, row, take, ...)
        local missing = row.missing
        for i = missing and #missing or 0, 1, -1 do
            if take(run, row, missing[i], ...) then table.remove(missing, i) end
        end
    end

    -- What's done with the rows once all are read, for each row in turn; the next begins when the one before is through:
    -- the surest are found first, and what isn't found is added.
    local TSM_STEPS = {
        -- The item, asked for if the game hasn't loaded it. Again a second later, a few times, while any hasn't.
        function(run, row)
            if row.name then return end
            row.itemID, row.name = TSMItem(row.itemString)
            if row.itemID and not row.name then run.unnamed = run.unnamed + 1 end
        end,
        function(run, row)
            if row.itemID then
                local missing, stack = {}, max(1, row.stack)
                for left = row.quantity, 1, -stack do missing[#missing + 1] = min(left, stack) end
                row.missing = missing
                Look(run, row, TakeKnown, TSM_NEAR, 1)
            else
                run.skipped = run.skipped + 1
            end
        end,
        function(run, row) Look(run, row, TakeKnown, TSM_NEAR, 2) end,
        function(run, row) Look(run, row, TakeKnown, TSM_NEAR, 3) end,
        function(run, row) Look(run, row, TakeKnown, TSM_SAME) end,
        function(run, row) Look(run, row, MoveOver) end,
        -- What's left on both sides is the same sale under another name: a character renamed since is written under its new
        -- name there and under its old one here. With every row of TSM's read together, the date can be off as well.
        function(run, row) Look(run, row, TakeKnown, row.since == 0 and TSM_SAME or TSM_NEAR, false) end,
        -- An item still not loaded is left for the next session, by keeping the mark of its kind before it.
        function(run, row)
            if not (row.missing and row.missing[1]) then return end
            local tag = row.source.tag
            if not row.name then
                run.marks[tag] = min(run.marks[tag], row.saved - 1)
                return
            end
            for i = 1, #row.missing do
                local quantity = row.missing[i]
                local record = { k = row.source.kind, t = row.when, n = row.name, i = row.itemID, q = quantity,
                    g = row.price * quantity, c = row.character, s = row.saved }
                if row.who and row.who ~= "" then record.w = row.who end
                run.book[#run.book + 1] = record
                run.added = run.added + 1
            end
        end,
    }

    -- Takes up to TSM_BATCH rows through the step under way.
    local function MatchRows(run)
        local rows, step = run.rows, TSM_STEPS[run.step]
        local last = min(#rows, run.row + TSM_BATCH - 1)
        for i = run.row, last do step(run, rows[i]) end
        run.row = last + 1
        if run.row <= #rows then return end
        run.row = 1
        if run.step == 1 and run.unnamed > 0 and run.tries < TSM_NAME_TRIES then
            run.tries, run.unnamed, run.delay = run.tries + 1, 0, 1
            return
        end
        run.step = run.step + 1
        if run.step == 2 then
            table.sort(rows, function(a, b) return a.when < b.when end)
            IndexBook(run)
        elseif run.step > #TSM_STEPS then
            for record, row in pairs(run.used) do
                record.s = row.saved
                -- TSM writes a row as its letter is taken: a noted sale waits for that letter no longer.
                if record.p then
                    record.m, record.x = row.when + MAIL_DAYS * DAY, true
                    record.p, record.e, record.l = nil, nil, nil
                end
            end
            TSMFinish(run, true)
        end
    end

    -- Starts reading the next kind of row. After the last, the rows are matched.
    local function TSMNextSource(run)
        run.at = run.at + 1
        local source = TSM_SOURCES[run.at]
        if source then
            local prefix = "r@" .. run.realm .. "@internalData@"
            local csv, times = run.data[prefix .. source.csv], run.data[prefix .. source.times]
            if type(csv) ~= "string" or type(times) ~= "string" then return TSMNextSource(run) end
            run.source, run.csv, run.times = source, csv, times
            -- The first line names the columns.
            local header = csv:find("\n", 1, true)
            run.pos, run.timePos = header and header + 1 or #csv + 1, 1
            run.since = run.from[source.tag] or 0
            run.marks[source.tag] = run.marks[source.tag] or run.since
            return
        end
        if #run.rows == 0 then return TSMFinish(run, true) end
        run.step, run.row = 1, 1
    end

    -- The next save time from the list beside a kind's rows.
    local function NextSaved(run)
        local times = run.times
        if run.timePos > #times then return nil end
        local comma = times:find(",", run.timePos, true)
        local value = tonumber(times:sub(run.timePos, (comma or #times + 1) - 1))
        run.timePos = comma and comma + 1 or #times + 1
        return value
    end

    -- Reads up to TSM_BATCH lines of the kind under way.
    local function ReadLines(run)
        local source, csv = run.source, run.csv
        for _ = 1, TSM_BATCH do
            if run.pos > #csv then break end
            local stop = csv:find("\n", run.pos, true)
            local line = csv:sub(run.pos, (stop or #csv + 1) - 1)
            run.pos = stop and stop + 1 or #csv + 1
            local itemString, stack, quantity, price, who, character, when, origin
            if source.priced then
                itemString, stack, quantity, price, who, character, when, origin = line:match(PRICED_ROW)
                origin = origin or line:match(",([^,]*)$")
            else
                itemString, stack, quantity, character, when = line:match(PLAIN_ROW)
                price, origin = 0, "Auction"
            end
            -- Only TSM's auction house rows have a save time; its vendor, trade and COD rows aren't this history's.
            local saved = origin == "Auction" and NextSaved(run) or nil
            if origin ~= "Auction" then
                run.other = run.other + 1
            elseif not (itemString and saved) then
                run.skipped = run.skipped + 1
            elseif saved > run.since then
                if saved > run.marks[source.tag] then run.marks[source.tag] = saved end
                when = floor(tonumber(when))
                -- Deleting the history leaves out what came before.
                if when < run.ledgerFrom then
                    run.skipped = run.skipped + 1
                else
                    run.rows[#run.rows + 1] = { source = source, itemString = itemString, stack = tonumber(stack),
                        quantity = tonumber(quantity), price = tonumber(price), who = who, character = character,
                        when = when, saved = saved, since = run.since }
                end
            end
        end
        if run.pos > #csv then TSMNextSource(run) end
    end

    local function TSMStep()
        local run = tsmRun
        if not run then return end
        run.delay = nil
        if S.db.global.ledger[run.realmName] ~= run.book then
            -- The history was deleted: nothing read goes in, and the mark stays.
            tsmRun, tsmDone = nil, true
            return
        end
        if not (S:IsEnabled() and Keeping() and S.Compat.TSMEnabled()) then
            -- Turned off: what's added so far stays, and the mark stays, so all of it is read and matched next time.
            return TSMFinish(run, false)
        end
        if run.at == 0 then
            TSMNextSource(run)
        elseif run.step then
            MatchRows(run)
        else
            ReadLines(run)
        end
        if tsmRun then C_Timer.After(run.delay or 0, TSMStep) end
    end

    -- Starts the import, unless it's run this session or can't: TSM prices off, the history not kept, no TSM data, or the
    -- game not knowing this character or realm yet (it's tried again later then).
    function H.ImportTSM()
        if tsmDone or tsmRun or not (Keeping() and S.Compat.TSMEnabled()) then return end
        local data = _G.TradeSkillMasterDB
        if type(data) ~= "table" then
            tsmDone = true
            return
        end
        local me, realmName = Me(), S.Prices.RealmName()
        local book = realmName and me and Book()
        if not book then return C_Timer.After(TSM_WAIT, H.ImportTSM) end
        local realm = TSMRealm(data, me, realmName)
        if not realm then
            tsmDone = true
            return
        end
        local all = S.db.global.tsmLedger
        local from = all[realmName]
        if not from then
            from = {}
            all[realmName] = from
        end
        tsmRun = { data = data, realm = realm, realmName = realmName, book = book, from = from, marks = {}, used = {},
            rows = {}, at = 0, tries = 0, added = 0, skipped = 0, other = 0, unnamed = 0,
            ledgerFrom = From() }
        C_Timer.After(0, TSMStep)
    end

    S.WhenOn(function() C_Timer.After(TSM_WAIT, H.ImportTSM) end)
end

---------------------------------------------------------------------------
-- Building it
---------------------------------------------------------------------------
-- A card with a tag for how its figure compares, and what pointing at it shows. spark: it draws a line too.
local function Card(parent, title, onEnter, spark)
    local card = K.Card(parent, title, nil, 72)
    card.name = title
    -- The line under the figure, along the card's bottom (aligned to K.Card's 16px inset).
    card.note:ClearAllPoints()
    card.note:SetPoint("BOTTOMLEFT", 16, 10)
    card.note:SetPoint("BOTTOMRIGHT", -16, 10)
    card.tag = K.Tag(card)
    card.tag:SetPoint("TOPRIGHT", -12, -10)
    if spark then
        -- At the bottom right, where a long figure doesn't reach.
        card:SetSpark(nil)
        card.spark:ClearAllPoints()
        card.spark:SetPoint("BOTTOMRIGHT", -16, 10)
    end
    card:EnableMouse(true)
    card:SetScript("OnEnter", onEnter)
    card:SetScript("OnLeave", HideCardTip)
    return card
end

-- A card's note stops before its line.
local function FitNote(card, sparkWidth)
    card.sparkWidth = sparkWidth
    FitWorthNote()
end

-- A row's item, for its right-click menu.
local function RowMenu(row, record)
    local name = record.n
    K.ItemMenu(row, { name = name, itemID = record.i, key = S.Prices.KeyByName(name) or record.i }, function(root)
        root:CreateButton("Show only this item", function() H.Search(name, true) end)
    end)
end

local function RowClicked(e, button, row)
    if button == "RightButton" then RowMenu(row, e.record) end
end

local function RowEntered(e, row)
    local id = e.record.i
    if id then K.ItemTip(row, "item:" .. id) end
end

-- A click on a line beside the chart shows that item's rows of the kind the list is about.
local function SideClicked(e, button, row)
    if button == "RightButton" then return RowMenu(row, e.record) end
    if sideShown ~= "earned" then
        kindShown = sideShown
        H.kinds:Choose(kindShown)
    end
    H.Search(e.name, true)
end

BuildFlipTable = function()
    H.flipTable = K.Table(H.frame, { id = "historyFlips", rowHeight = 24, empty = NO_MATCH, columns = FlipColumns(),
        onClick = RowClicked, onEnter = RowEntered, onLeave = K.HideItemTip })
    H.flipTable:SetPoint("TOPLEFT", H.kinds, "BOTTOMLEFT", 0, -8)
    H.flipTable:SetPoint("BOTTOMRIGHT", -16, 16)
    H.flipTable:SortBy("time", true)
end

function H.Build(frame)
    P = K.Palette()
    dayMark.color = P.accent
    for i = 1, MOST_BARS do bars[i] = { earned = 0, out = 0, fees = 0, spent = 0, net = 0, sum = 0 } end

    -- Along the top, what everything under it is about: the period, the character and what's searched for.
    H.periods = K.Pills(frame, PERIODS, function(key)
        period = key
        dayFrom, dayTo, dayLabel = nil, nil, nil
        H.Fill()
    end)
    H.periods:SetPoint("TOPLEFT", 16, -16)
    H.periods:Choose(period)
    H.who = K.Select(frame, function() return Characters(Book() or NONE) end, function() return characterShown end,
        function(key)
            characterShown = key
            H.Fill()
        end)
    H.who:SetWidth(160)
    H.who:SetPoint("LEFT", H.periods, "RIGHT", 12, 0)
    H.who:Hide()
    H.more = K.Button(frame, "More")
    H.more:Fit(64)
    H.more:SetPoint("TOPRIGHT", -16, -16)
    H.more:SetScript("OnClick", function(self)
        K.Menu(self, function(root)
            root:CreateButton("Export", function() H.Export() end)
            root:CreateButton("Import", ShowImport)
        end)
    end)
    -- A long history is searched once typing pauses.
    local typed = 0
    H.search = K.Input(frame, { placeholder = "Search by item or player", clear = true, onChange = function(text)
        searchText = text
        typed = typed + 1
        local this = typed
        C_Timer.After(SEARCH_WAIT, function() if this == typed then Refill() end end)
    end })
    -- An item can be searched for from its page before this tab has ever shown.
    if searchText ~= "" then H.search:SetText(searchText) end
    PlaceSearch()

    local cards = CreateFrame("Frame", nil, frame)
    cards:SetPoint("TOPLEFT", H.periods, "BOTTOMLEFT", 0, -12)
    cards:SetPoint("RIGHT", -16, 0)
    cards:SetHeight(72)
    H.profit = Card(cards, "Profit", ShowBefore, true)
    H.profit.signed = true
    H.earned = Card(cards, "Earned", ShowBefore)
    H.spent = Card(cards, "Spent", ShowBefore)
    H.fees = Card(cards, "Deposits and fees", ShowBefore)
    H.worth = Card(cards, "Net worth", ShowWorth, true)
    cards.cards = { H.profit, H.earned, H.spent, H.fees, H.worth }
    cards.gap, cards.onSpark = CARD_GAP, FitNote
    cards:SetScript("OnSizeChanged", S.ItemPage.PlaceCards)

    -- Beside the chart: the items that earned the most, expired the most, or flipped for the most.
    local sidePanel = CreateFrame("Frame", nil, frame)
    sidePanel:SetPoint("TOPRIGHT", cards, "BOTTOMRIGHT", 0, -12)
    sidePanel:SetSize(340, 184)
    K.Box(sidePanel, P.raised, P.clear, { radius = 6 })
    H.sides = K.Pills(sidePanel, SIDES, function(key)
        sideShown = key
        H.Fill()
    end, 24)
    H.sides:SetPoint("TOPLEFT", 12, -10)
    H.sides:Choose(sideShown)
    -- What the flips listed made in all, on its own dedicated line below the pills so it never overlaps.
    H.sideTotal = K.Text(sidePanel, "body", P.bright, "RIGHT")
    H.sideTotal:SetPoint("TOPRIGHT", sidePanel, "TOPRIGHT", -12, -40)
    H.sideTotal:SetPoint("LEFT", sidePanel, "LEFT", 12, 0)
    H.sideTotal:Hide()
    H.sideValue = { key = "amount", title = "Gold", width = 110, justify = "RIGHT",
        money = function(e) return e.text or e.amount end, color = function(e) return e.color end }
    H.side = K.Table(sidePanel, { rowHeight = 24, noHeader = true, empty = NO_MATCH,
        columns = {
            { key = "name", title = "Item", fill = 1, icon = function(e) return ItemIcon(e.record) end,
              bar = function(e) return e.share end, barColor = function(e) return e.barColor end },
            H.sideValue,
        },
        onClick = SideClicked })
    H.side:SetPoint("TOPLEFT", 8, -40)
    H.side:SetPoint("BOTTOMRIGHT", -8, 8)

    local panel = CreateFrame("Frame", nil, frame)
    panel:SetPoint("TOPLEFT", cards, "BOTTOMLEFT", 0, -12)
    panel:SetPoint("BOTTOMRIGHT", sidePanel, "BOTTOMLEFT", -12, 0)
    K.Box(panel, P.raised, P.clear, { radius = 6 })
    H.chart = K.Chart(panel, {
        series = {
            { key = "earned", kind = "bars", color = GAIN, name = "Earned" },
            { key = "spent", kind = "bars", color = LOSS, name = "Spent" },
            { key = "sum", kind = "line", axis = "right", color = P.accent, name = "Profit so far" },
        },
        legend = true, empty = NO_CHART, label = function(bar) return bar.label end, tip = BarTip,
        onClick = BarClicked,
    })
    H.chart:SetPoint("TOPLEFT", 8, -8)
    H.chart:SetPoint("BOTTOMRIGHT", -8, 8)
    -- A line where nothing was earned or spent, and one through the bar the list is held to.
    H.chart:SetMarks({ { y = 0, color = P.line }, dayMark })
    H.chartNote = K.Text(panel, "note", P.muted, "RIGHT")
    H.chartNote:SetPoint("TOPRIGHT", -12, -10)

    -- Over the list, what it's held to: a kind of row, and a bar of the chart once one is clicked.
    H.kinds = K.Pills(frame, KINDS, function(key)
        kindShown = key
        H.Fill()
    end)
    H.kinds:SetPoint("TOPLEFT", panel, "BOTTOMLEFT", 0, -12)
    H.kinds:Choose(kindShown)
    H.dayClear = K.Button(frame, "Show all days")
    H.dayClear:Fit(90)
    H.dayClear:SetPoint("TOP", H.kinds, "TOP")
    H.dayClear:SetPoint("RIGHT", -16, 0)
    H.dayClear:SetScript("OnClick", function()
        dayFrom, dayTo, dayLabel = nil, nil, nil
        H.Fill()
    end)
    H.dayClear:Hide()
    H.dayText = K.Text(frame, "note", P.accent, "RIGHT")
    H.dayText:SetPoint("RIGHT", H.dayClear, "LEFT", -8, 0)

    H.table = K.Table(frame, { id = "history", rowHeight = 24, empty = NO_MATCH, columns = Columns(),
        onClick = RowClicked, onEnter = RowEntered, onLeave = K.HideItemTip })
    H.table:SetPoint("TOPLEFT", H.kinds, "BOTTOMLEFT", 0, -8)
    H.table:SetPoint("BOTTOMRIGHT", -16, 16)
    H.table:SortBy("time", true)
    -- With no history at all: what brings it in.
    H.empty = K.Empty(frame)
    H.empty:SetPoint("CENTER", H.table, "CENTER", 0, -10)
    H.empty:SetFrameLevel(H.table:GetFrameLevel() + 10)
    H.empty:Set("No history yet", NO_HISTORY, "Import", ShowImport)
    H.empty:Hide()
end

function H.OnShow()
    if not H.table then return end
    -- Net worth is worked out again each time the tab shows.
    worth.at = nil
    H.Fill()
end

-- The key for the search box.
function H.Find()
    if H.search then H.search:Focus() end
end
