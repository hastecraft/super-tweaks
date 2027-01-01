-- What your characters have: each one's bags, bank and mailbox counted by item and saved for the realm, so a tooltip,
-- a shopping list and the crafting queue can count what your other characters hold.
--   alts[realm][character] = { bags = { [itemID] = count }, bank = { ... }, mail = { ... } }
-- Bags are counted as you log out and as a bank, a mailbox or the auction house closes. Only while at the bank do
-- we hear bag changes, to snapshot each changed bank container before it becomes unreadable.
-- The settings library clears empty tables out of the saved data as you log out, and may do so before the bags are
-- counted: this character's record is made as the tweak turns on, so there's always something for it to keep.
-- What the others have is added up once a session, the first time something asks (their numbers can't change while
-- you're on this character), and each ask after that is one read of a table.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local A = {}
S.Alts = A

local IsSecret = ns.IsSecret
local BANK = BANK_CONTAINER or -1
local BAG_LAST = NUM_BAG_SLOTS or 4
local ATTACHMENTS = ATTACHMENTS_MAX_RECEIVE or 16

S.defaults.global.alts = {}
S.defaults.profile.tipAlts = false
S.defaults.profile.altStock = false

-- The answer while the game can't name the realm or this character: nothing of anyone's, kept nowhere.
local NONE = {}

local function Realm(make) return S.RealmStore("alts", make) end

-- This character's record, made when there's something to put in it. Nil until the game can name this character: a
-- record under "" or "Unknown" would be another character's.
local function Mine() return S.CharStore("alts", true) end

---------------------------------------------------------------------------
-- Counting
---------------------------------------------------------------------------
local function CountBag(into, bag, replace)
    local slots = C_Container.GetContainerNumSlots(bag) or 0
    -- An inaccessible bank tab reports no slots, unlike an empty one.
    if slots == 0 then return end
    if replace then wipe(into) end
    for slot = 1, slots do
        local info = C_Container.GetContainerItemInfo(bag, slot)
        if info then
            local id, count = info.itemID, info.stackCount
            if not IsSecret(id) and not IsSecret(count) and id then into[id] = (into[id] or 0) + (count or 1) end
        end
    end
end

local function AddUp(into, counts)
    if not counts then return end
    for id, count in pairs(counts) do into[id] = (into[id] or 0) + count end
end

local bankBags -- per-container counts while at the bank; only their sum is saved

local function CountBags()
    local record = Mine()
    if not record then return end
    local bags = {}
    for bag = 0, BAG_LAST + ((Enum.BagIndex and Enum.BagIndex.ReagentBag) and 1 or 0) do CountBag(bags, bag) end
    if bankBags then
        local bank = record.bank or {}
        wipe(bank)
        for _, counts in pairs(bankBags) do AddUp(bank, counts) end
        record.bank = bank
    end
    -- When this character was last counted: two copies of one character can then be told apart (Prices.Adopt).
    record.bags, record.t = bags, GetServerTime()
end

-- The bank: WoW Forever's character tabs, or Classic Era's bank and its bag slots. The account's bank is every
-- character's, and the game's own count of an item already has it. Only while you're at the bank.
local function BankBag(bag)
    local counts = {}
    bankBags[bag] = counts
    CountBag(counts, bag)
end

local function CountBank()
    local kind = Enum.BankType and Enum.BankType.Character
    if kind and C_Bank and C_Bank.CanViewBank and not C_Bank.CanViewBank(kind) then return end
    bankBags = {}
    local tabs = kind and C_Bank and C_Bank.FetchPurchasedBankTabIDs and C_Bank.FetchPurchasedBankTabIDs(kind)
    if tabs then
        for i = 1, #tabs do BankBag(tabs[i]) end
    else
        BankBag(BANK)
        for i = 1, NUM_BANKBAGSLOTS or 6 do BankBag(BAG_LAST + i) end
    end
end

-- What's attached to the letters the mailbox shows. A letter you'd have to pay for isn't yours yet.
local function CountMail()
    local record = Mine()
    if not (record and GetInboxNumItems) then return end
    local mail = record.mail or {}
    wipe(mail)
    for index = 1, GetInboxNumItems() or 0 do
        local _, _, _, _, _, cod, _, items = GetInboxHeaderInfo(index)
        if items and items > 0 and (cod or 0) == 0 then
            for slot = 1, ATTACHMENTS do
                local _, id, _, count = GetInboxItem(index, slot)
                if id then
                    mail[id] = (mail[id] or 0) + (count or 1)
                    items = items - 1
                    if items == 0 then break end
                end
            end
        end
    end
    record.mail, record.t = mail, GetServerTime()
end

-- A delayed recount can miss the last withdrawal. Read just the changed container while it's still accessible.
local watcher, mailOpen, mailPending
local function FlushMail()
    if not mailPending then return end
    mailPending = false
    CountMail()
end

local function Changed(_, event, bag)
    if event == "MAIL_INBOX_UPDATE" then
        if not mailPending then
            mailPending = true
            C_Timer.After(0.5, FlushMail)
        end
        return
    end
    if event == "BANK_TABS_CHANGED" then
        if bag == Enum.BankType.Character then CountBank() end
        return
    end
    if event == "PLAYERBANKSLOTS_CHANGED" then bag = BANK end
    local counts = bankBags[bag]
    if counts then CountBag(counts, bag, true) end
end

local function Watcher()
    if not watcher then
        watcher = CreateFrame("Frame")
        watcher:SetScript("OnEvent", Changed)
    end
    return watcher
end

S.On("BANKFRAME_OPENED", function()
    CountBank()
    if not bankBags then return end
    local w = Watcher()
    w:RegisterEvent("BAG_UPDATE")
    w:RegisterEvent(bankBags[BANK] and "PLAYERBANKSLOTS_CHANGED" or "BANK_TABS_CHANGED")
end)
S.On("BANKFRAME_CLOSED", function()
    if not bankBags then return end
    watcher:UnregisterEvent("BAG_UPDATE")
    watcher:UnregisterEvent(bankBags[BANK] and "PLAYERBANKSLOTS_CHANGED" or "BANK_TABS_CHANGED")
    CountBags()
    bankBags = nil
end)
S.On("MAIL_SHOW", function()
    mailOpen = true
    Watcher():RegisterEvent("MAIL_INBOX_UPDATE")
    -- A first look can be empty until the server sends the inbox.
    if GetInboxNumItems and (GetInboxNumItems() or 0) > 0 then CountMail() end
end)
S.On("MAIL_CLOSED", function()
    if not mailOpen then return end
    mailOpen = false
    watcher:UnregisterEvent("MAIL_INBOX_UPDATE")
    FlushMail()
    CountBags()
end)
S.On("AUCTION_HOUSE_CLOSED", CountBags)
S.On("PLAYER_LOGOUT", CountBags)

S.WhenOn(Mine)
S.WhenOff(function()
    FlushMail()
    if bankBags then CountBags() end
    bankBags, mailOpen = nil, false
    if watcher then watcher:UnregisterAllEvents() end
end)

---------------------------------------------------------------------------
-- Reading
---------------------------------------------------------------------------
local others, names -- what your other characters have by item, and their names in order; both made at the first ask

local function Others()
    if others then return others end
    local realm, me = Realm(), ns.PlayerName()
    -- Asked before the game can name the realm or this character: answered for now, and asked again next time
    -- rather than kept, or every alt count would read as nothing for the rest of the session.
    if not (realm and me) then return NONE end
    others, names = {}, {}
    for name, record in pairs(realm) do
        if name ~= me then
            names[#names + 1] = name
            AddUp(others, record.bags)
            AddUp(others, record.bank)
            AddUp(others, record.mail)
        end
    end
    table.sort(names)
    return others
end

-- How many of an item your other characters on this realm have: bags, bank and mailbox.
function A.Others(itemID)
    return (others or Others())[itemID] or 0
end

-- How many of an item is in this character's mailbox, as last counted there.
function A.InMail(itemID)
    local realm, me = Realm(), ns.PlayerName()
    local record = realm and me and realm[me]
    local mail = record and record.mail
    return mail and mail[itemID] or 0
end

-- Adds a line per other character that has the item to a tooltip's lines (label and text in pairs): how many, and
-- how many of those are in its bank and its mailbox.
function A.AddLines(lines, itemID)
    if (others or Others())[itemID] == nil then return end
    local realm = Realm()
    for i = 1, #names do
        local name = names[i]
        local record = realm[name]
        local bags = record.bags and record.bags[itemID] or 0
        local bank = record.bank and record.bank[itemID] or 0
        local mail = record.mail and record.mail[itemID] or 0
        local total = bags + bank + mail
        if total > 0 then
            local text = tostring(total)
            if bank > 0 and mail > 0 then
                text = text .. " (bank " .. bank .. ", mail " .. mail .. ")"
            elseif bank > 0 and bags > 0 then
                text = text .. " (bank " .. bank .. ")"
            elseif mail > 0 and bags > 0 then
                text = text .. " (mail " .. mail .. ")"
            elseif bank > 0 then
                text = text .. " in the bank"
            elseif mail > 0 then
                text = text .. " in the mail"
            end
            lines[#lines + 1] = name
            lines[#lines + 1] = text
        end
    end
end

-- Each other character's count of an item, for a list: calls each(name, total) in name order.
function A.Each(itemID, each)
    if (others or Others())[itemID] == nil then return end
    local realm = Realm()
    for i = 1, #names do
        local record = realm[names[i]]
        local total = (record.bags and record.bags[itemID] or 0) + (record.bank and record.bank[itemID] or 0)
            + (record.mail and record.mail[itemID] or 0)
        if total > 0 then each(names[i], total) end
    end
end

-- Forgets what every other character on this realm has: for characters that are gone.
function A.Forget()
    local realm, me = Realm(), ns.PlayerName()
    if not realm then return end
    for name in pairs(realm) do
        if name ~= me then realm[name] = nil end
    end
    others, names = nil, nil
    S.Tooltip.Forget()
end

S.WhenOff(function() others, names = nil, nil end)

S.Extend(function(args, option)
    args.tooltips.args.lines.args.tipAlts = option("toggle", "tipAlts", "Alt stock count", 6.8,
        { desc = "How many your other characters on this realm have, and where." })
    local shopping = args.shopping.args.shopping.args
    shopping.altStock = option("toggle", "altStock", "Include alt stock", 5.2,
        { desc = "What your other characters have counts towards your lists." })
    args.general.args.history.args.forgetAlts = { type = "execute", name = "Clear alt inventory", order = 4,
        desc = "Each character is counted again when you log in on it.",
        confirm = true, confirmText = "Forget what your other characters on this realm have?",
        func = function() S.Alts.Forget() end }
end)
