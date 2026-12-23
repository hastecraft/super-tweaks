-- The Selling tab: your bag items on the left, as icons in groups or as a list by value, the item being posted at the
-- top right, and what it sells for below that. Picking an item prices it from the saved price at once, then from the
-- live listing when that arrives.
-- Posting has to run inside a click or a key press, which is why Post, Skip and Previous are named buttons a key can click.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local Se = {}
S.Selling = Se

local HST = ns.HST
local W = ns.Widgets
local N = S.Net
local K = S.Kit
local AH = C_AuctionHouse
local IsSecret = ns.IsSecret
local P

local floor, max, min = math.floor, math.max, math.min

-- Sizes. list: the bag items' panel as icons, from listLeast to listWidest wide; byValue: as the list by value, which can
-- take half the tab, leaving saleRoom for the rest. listTop: where the bag items start, under the filter box. sale: the
-- sale panel's height; formTop: where its columns start, under the item's line; rail: its right column's width (how long,
-- what it comes to, Post); queue: the width of "Posting 3 of 12". chart: the price history chart's height, and chartRoom:
-- the least height of its pane that it shows in.
local SIZE = { list = 268, listLeast = 220, listWidest = 380, byValue = 420, listTop = 88, saleRoom = 560, sale = 280,
    formTop = 84, rail = 188, queue = 104, chart = 96, chartRoom = 190 }
local AH_CUT = S.AH_NET
-- Seconds. post: a post waits for the game's next word before it's given up on. popup: the game's warning popup is
-- waited on. outside: a post sent outside this window waits for the game to say it was made. load: items the game
-- hasn't loaded are waited for. reread: from an item arriving to the next reading, so a burst of them is one reading.
-- empty: between the readings more (EMPTY_TRIES of them) when bags with items had none to sell.
local WAIT = { post = 15, popup = 60, outside = 60, load = 5, reread = 0.1, empty = 0.5 }
local EXPIRED_DAYS = 3 -- an item whose auction expired within this many days sits under Expired
-- Bait: a few priced far below the rest, there to be undercut. It's priced at `gap` of the next price or less, and is
-- no more than `share` of everything listed (or `few` of them, while that's under `small` of everything). With a usual
-- price known, bait is also under `usual` of it, and the next price isn't over `rest` of it.
local BAIT = { gap = 0.7, share = 0.05, few = 5, small = 0.2, usual = 0.8, rest = 1.5 }
local CLASS_ORDER = { 0, 7, 3, 8, 9, 2, 4, 1, 15, 17, 5, 6, 12 }

local cur, listing, listingFinal, request, duration
local priceTouched, bidTouched, thresholdUnit
local order = {}
-- The post on its way, with the item it's for. Its state: "awaitingGamePopup" while the game's own warning asks you,
-- "posting" once it's sent, "multi" while the game posts a stack in parts. nil when there's none.
local post
local popupWatched
local buttons, headers = {}, {}
-- An item the game hasn't loaded yet reads as not sellable, so bags you haven't opened since logging in could leave
-- the list empty. Those items are asked for, and the list is read again as they arrive (ITEM_DATA_LOAD_RESULT, heard
-- only meanwhile, and for a few seconds at most). awaited: their item IDs, and awaiting: how many of them; gaveUp: the
-- ones that didn't come this visit; held: bag slots with an item at the last reading; emptyTries: the readings more
-- made when bags with items had none to sell (EMPTY_TRIES at most). The functions that listen and read again are here too.
local EMPTY_TRIES = 3
local bags = { awaited = {}, gaveUp = {}, awaiting = 0, held = 0, hearing = false, rereading = false, waitToken = 0,
    emptyTries = 0 }
-- What the price suggestion did, said under the price: low (the cheapest auction that counts), bait (how many were
-- passed over) at baitPrice, none (nothing's listed, so it's from the average), raised (lifted to "Never post below").
local hint = {}
local filter = "" -- what's typed over the bag items, in lower case
local listed = {} -- the rows of the list by value
local stats = {} -- your sales and expired auctions by item ID, read once each time the tab shows; false for none
-- By item ID: how many are on sale counting this visit's posts, until your auctions list has them. at: when the last
-- of those posts landed (server time).
local upNow = {}
local done = 0 -- posts landed since the tab last showed, for "Posting 3 of 12"
-- Dragging a bag item onto a group's header. item: the one being dragged; over: the header under the pointer; and the
-- functions that start, follow and end it.
local drag = {}
-- Posts made outside this window. sent: one on its way, until the game says it was made; on: the tweak is on;
-- hooked: the game's posting functions are watched.
local outside = {}
local MARKS -- what the bag items are marked with: a word for the list, a color for both (see Se.Build)
local NONE = {} -- no rows, for a table to show
-- Helpers kept by what they're for, so the file stays under Lua's 200 local variables. build: the tab's parts, each
-- made once; tip: the tooltips of the sale panel's own parts; paint: what fills that panel's parts as the item and its
-- price change; auction: what a row of Current Prices does.
local build, tip, paint, auction = {}, {}, {}, {}
local RuleChanged

local function Global() return S.db.global end
local function Profile() return S.db.profile end
local function Status(text) S.Window.Status(text) end

---------------------------------------------------------------------------
-- Saved for the realm by the item's price key: the least it's posted for ("Never post below"), how many to keep on
-- sale, and its last post { p = price each, b = starting bid, d = duration, q = quantity, t = time }.
---------------------------------------------------------------------------
S.defaults.global.floors = {}
S.defaults.global.keepOnSale = {}
S.defaults.global.lastPost = {}
S.defaults.profile.skipBait = true
S.defaults.profile.emptyPercent = 100
S.defaults.profile.bidPercent = 0
S.defaults.profile.sellView = "grid"
S.defaults.profile.sellOpens = "batch"   -- what the Sell tab opens on: "batch" (Post Scan) or "single"
S.defaults.profile.autoPostScan = false  -- a Post Scan starts by itself when the tab opens on it, once a visit

local SELL_OPENS = { batch = "Post Scan", single = "Single Item" }
local SELL_OPENS_ORDER = { "batch", "single" }

S.Extend(function(args, option, profile)
    local flow = args.selling.args.flow.args
    flow.sellOpens = option("select", "sellOpens", "Sell tab opens on", 0.1,
        { values = SELL_OPENS, sorting = SELL_OPENS_ORDER,
          desc = "Post Scan prices all your bags at once. Single Item posts one item at a time." })
    flow.autoPostScan = option("toggle", "autoPostScan", "Auto Post Scan", 0.2,
        { desc = "Scans your bags when the Sell tab opens on Post Scan, once per auction house visit. Also the"
            .. " switch inside the Post Scan button." })
    local price = args.selling.args.price.args
    price.skipBait = option("toggle", "skipBait", "Skip far under the rest", 3.5,
        { desc = "Works out your price without a few auctions priced far under the rest." })
    price.emptyPercent = option("range", "emptyPercent", "Price with no others (%)", 4.5,
        { min = 50, max = 300, step = 5,
          desc = "Share of the average price to post at when nobody else is selling the item." })
    price.bidPercent = option("range", "bidPercent", "Starting Bid (%)", 7.5,
        { min = 0, max = 95, step = 5,
          desc = "Share of the buyout price. 0: start empty.",
          disabled = function() return not profile().showBid end })
end)

-- The item ID in a price key that has a level or suffix in it ("g:2140:18"), or nil.
local function BaseID(key)
    if type(key) ~= "string" then return nil end
    return tonumber(key) or tonumber(key:match("^[sg]:(%d+):"))
end

-- What's saved for a price key. An item that has since got a price of its own per level or suffix still finds what
-- was saved under its item ID.
local function Saved(name, key)
    local mine = key and S.RealmStore(name)
    if not mine then return nil end
    local value = mine[key]
    if value == nil then
        local id = BaseID(key)
        if id then value = mine[id] end
    end
    return value
end

local function Save(name, key, value)
    local mine = S.RealmStore(name, value ~= nil)
    if not mine then return end
    mine[key] = value
    -- Cleared: what was saved under the item's ID goes too.
    local id = value == nil and BaseID(key)
    if id then mine[id] = nil end
end

-- For the tooltip: an item's last post by its price key, or nil.
function Se.LastPost(key)
    if not S.db then return nil end
    return Saved("lastPost", key)
end

-- For Mail Helper: the names of your groups, and whether an item is in one.
function Se.GroupNames()
    local names = {}
    if not S.db then return names end
    for i, group in ipairs(Global().groups) do names[i] = group.name end
    return names
end

-- Who a group's rules mail it to (Rules.lua), or nil.
function Se.MailTo(name)
    if not (S.db and name) then return nil end
    for _, group in ipairs(Global().groups) do
        if group.name == name then return group.rule and group.rule.mail or nil end
    end
    return nil
end

-- A group holds item keys ("2589:0:0:0"): their item IDs are read once, and again after a group changes.
local groupStamp, groupIDs = 0, setmetatable({}, { __mode = "k" })
function Se.InGroup(name, itemID)
    if not (S.db and name and itemID) then return false end
    for _, group in ipairs(Global().groups) do
        if group.name == name then
            local ids = groupIDs[group]
            if not ids or ids.stamp ~= groupStamp then
                ids = { stamp = groupStamp }
                for key in pairs(group.items) do
                    local id = tonumber(key:match("^(%d+):"))
                    if id then ids[id] = true end
                end
                groupIDs[group] = ids
            end
            if ids[itemID] then return true end
        end
    end
    return false
end

local function GroupsChanged()
    groupStamp = groupStamp + 1
    Se.Refresh()
end

---------------------------------------------------------------------------
-- Your bags
---------------------------------------------------------------------------
local BAG_LAST = NUM_BAG_SLOTS or 4
local function ForEachBagSlot(fn)
    for bag = 0, BAG_LAST + ((Enum.BagIndex and Enum.BagIndex.ReagentBag) and 1 or 0) do
        for slot = 1, C_Container.GetContainerNumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info then fn(bag, slot, info) end
        end
    end
end

-- Whether the gear in a bag slot has lost durability: the auction house refuses it until it's repaired.
local function Damaged(bag, slot)
    if not C_Container.GetContainerItemDurability then return false end
    local now, most = C_Container.GetContainerItemDurability(bag, slot)
    if IsSecret(now) or IsSecret(most) or type(now) ~= "number" or type(most) ~= "number" then return false end
    return most > 0 and now < most
end

local function PriceKey(item)
    if item.itemKey.battlePetSpeciesID and item.itemKey.battlePetSpeciesID ~= 0 then
        return "p:" .. item.itemKey.battlePetSpeciesID
    end
    return S.Prices.KeyForLink(item.link) or item.itemID
end

-- How many of an item you have on sale: what your auctions list knows, or more once this visit's posts are counted.
local function OnSale(itemID)
    if not itemID then return 0 end
    local up = S.Owned.Count(itemID)
    local posted = upNow[itemID]
    return posted and posted > up and posted or up
end

-- Your sales and expired auctions of an item, from your history. Read once each time the tab shows, and kept apart
-- from the history's own table: { sold, expired, soldQuantity, expiredAt, lastGold, lastQuantity, lastTime }.
local function StatsOf(item)
    local id = item.itemID
    if not id then return nil end
    -- By the item's own key: gear with an enchant of its own has a name, and a history, of its own.
    local known = stats[item.key or id]
    if known == nil then
        known = false
        local read = S.History.ItemStats(id, item.name)
        if read then
            local last = read.lastSold
            known = { sold = read.sold or 0, expired = read.expired or 0, soldQuantity = read.soldQuantity or 0,
                expiredAt = read.expiredAt, lastGold = last and last.g, lastQuantity = last and last.q,
                lastTime = last and last.t, expiredSince = read.expiredSince }
        end
        stats[item.key or id] = known
    end
    return known or nil
end

-- One entry per kind of item you could post, and damaged gear, which can't be posted until it's repaired.
local function ScanBags()
    local items, byKey = {}, {}
    local awaited, gaveUp = bags.awaited, bags.gaveUp
    wipe(awaited)
    bags.awaiting, bags.held = 0, 0
    ForEachBagSlot(function(bag, slot, info)
        local location = ItemLocation:CreateFromBagAndSlot(bag, slot)
        bags.held = bags.held + 1
        local id = info.itemID
        if id and not awaited[id] and not gaveUp[id] and location:IsValid() and not C_Item.IsItemDataCached(location) then
            awaited[id] = true
            bags.awaiting = bags.awaiting + 1
            C_Item.RequestLoadItemData(location)
        end
        -- The item being posted is locked, which can read as not sellable.
        local isCurrent = cur ~= nil and cur.bag == bag and cur.slot == slot
        local valid = location:IsValid() and (isCurrent or AH.IsSellItemValid(location, false))
        local damaged = false
        if not valid and location:IsValid() then damaged = not info.isBound and Damaged(bag, slot) end
        if valid or damaged then
            local itemKey = AH.GetItemKeyFromItem(location)
            local key = itemKey and N.KeyString(itemKey)
            if key then
                local item = byKey[key]
                if item then
                    if not damaged then
                        -- Post the sound one.
                        if item.damaged then
                            item.damaged, item.location, item.bag, item.slot, item.count = false, location, bag, slot, 0
                        end
                        item.count = item.count + (info.stackCount or 1)
                    end
                else
                    local _, _, _, _, _, _, _, _, _, _, vendor, classID = C_Item.GetItemInfo(info.hyperlink or info.itemID)
                    item = { key = key, itemKey = itemKey, itemID = info.itemID, link = info.hyperlink, icon = info.iconFileID,
                        quality = info.quality, count = info.stackCount or 1, location = location, classID = classID,
                        name = info.itemName or (info.hyperlink or ""):match("%[(.-)%]") or "", level = itemKey.itemLevel,
                        bag = bag, slot = slot, damaged = damaged, vendor = vendor }
                    byKey[key] = item
                    items[#items + 1] = item
                end
            end
        end
    end)
    return items, byKey
end

-- What's known of each item beyond its bag slot: its price key and saved price, what you have of it is worth, your
-- rules for it, and what the list marks it with (the most telling of its marks). Run again on the same items when a
-- rule or what's on sale changes.
local function Describe(items)
    local now = GetServerTime()
    for _, item in ipairs(items) do
        local key = item.priceKey or PriceKey(item)
        local price = S.Prices.Get(key)
        item.priceKey = key
        -- The list by value keeps each row's texts until what they say changes.
        item.saved = price
        local value = price and price * item.count or nil
        if item.value ~= value then item.value, item.valueText = value, nil end
        item.floor, item.keep = Saved("floors", key), Saved("keepOnSale", key)
        local up = OnSale(item.itemID)
        item.onSale = up
        -- An auction of it expired lately and none is up again: it's back in your bags to post.
        local record = StatsOf(item)
        S.Rules.Read(item, record)
        local expiredAt = record and record.expiredAt
        item.expiredAt = expiredAt and up == 0 and now - expiredAt <= EXPIRED_DAYS * 86400 and expiredAt or nil
        local vendor = item.vendor
        item.vendorMore = price ~= nil and vendor ~= nil and vendor > floor(price * AH_CUT)
        item.mark = item.expiredAt and "expired" or item.vendorMore and "vendor" or up > 0 and "onSale"
            or item.floor and not item.floorIsRule and "floor" or not price and "noPrice" or nil
    end
end

local function ByQualityThenName(a, b)
    if (a.quality or 0) ~= (b.quality or 0) then return (a.quality or 0) > (b.quality or 0) end
    return (a.name or "") < (b.name or "")
end

-- Whether the list shows an item: not hidden, and matching what's typed in the filter.
local function Shows(item, g)
    if g.hidden[item.key] then return false end
    return filter == "" or (item.name or ""):lower():find(filter, 1, true) ~= nil
end

-- The sections of the list, each { name, items, kind, group }.
local function BuildSections(items)
    local g = Global()
    local sections, placed = {}, {}
    local expired = { name = "Expired", kind = "expired", items = {} }
    local favourites = { name = "Favorites", kind = "favourites", items = {} }
    sections[1], sections[2] = expired, favourites
    local have = {}
    for _, item in ipairs(items) do
        have[item.key] = item
        if Shows(item, g) then
            if item.expiredAt then
                expired.items[#expired.items + 1] = item
                placed[item.key] = true
            elseif g.favourites[item.key] then
                favourites.items[#favourites.items + 1] = item
                placed[item.key] = true
            end
        end
    end
    table.sort(expired.items, ByQualityThenName)
    table.sort(favourites.items, ByQualityThenName)
    if Profile().missingFavourites then
        for key, saved in pairs(g.favourites) do
            if not have[key] and (filter == "" or (saved.name or ""):lower():find(filter, 1, true)) then
                favourites.items[#favourites.items + 1] = { key = key, missing = true, name = saved.name, icon = saved.icon,
                    quality = saved.quality, itemID = saved.itemID, count = 0, link = saved.link }
            end
        end
    end
    for _, group in ipairs(g.groups) do
        local section = { name = group.name, kind = "custom", group = group, items = {} }
        for _, item in ipairs(items) do
            if group.items[item.key] and not placed[item.key] and Shows(item, g) then
                section.items[#section.items + 1] = item
                placed[item.key] = true
            end
        end
        table.sort(section.items, ByQualityThenName)
        sections[#sections + 1] = section
    end
    local byClass = {}
    for _, item in ipairs(items) do
        if not placed[item.key] and Shows(item, g) then
            local classID = item.classID or 15
            local section = byClass[classID]
            if not section then
                section = { name = C_Item.GetItemClassInfo(classID) or "Other", kind = "class", items = {} }
                byClass[classID] = section
            end
            section.items[#section.items + 1] = item
        end
    end
    for _, classID in ipairs(CLASS_ORDER) do
        local section = byClass[classID]
        if section then
            table.sort(section.items, ByQualityThenName)
            sections[#sections + 1] = section
            byClass[classID] = nil
        end
    end
    for _, section in pairs(byClass) do
        table.sort(section.items, ByQualityThenName)
        sections[#sections + 1] = section
    end
    return sections
end

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------
-- How long ago, in days.
local function Ago(when, now)
    local days = floor(((now or GetServerTime()) - when) / 86400)
    if days <= 0 then return "today" end
    if days == 1 then return "yesterday" end
    return days .. " days ago"
end

-- Money as it's typed: "12g 50s 3c".
local function MoneyWords(copper)
    local gold, silver, rest = floor(copper / 10000), floor(copper / 100) % 100, copper % 100
    local text = gold > 0 and (gold .. "g") or nil
    if silver > 0 then text = (text and text .. " " or "") .. silver .. "s" end
    if rest > 0 or not text then text = (text and text .. " " or "") .. rest .. "c" end
    return text
end

-- Copper from what was typed: gold, silver and copper by their letters, or a plain number of gold. Nil for neither.
local function ReadMoney(text)
    -- "1,500g": thousands are written with separators.
    text = (text or ""):lower():gsub("[,']", "")
    local gold, silver, copper = text:match("([%d%.]+)%s*g"), text:match("(%d+)%s*s"), text:match("(%d+)%s*c")
    if gold or silver or copper then
        return floor((tonumber(gold) or 0) * 10000 + 0.5) + (tonumber(silver) or 0) * 100 + (tonumber(copper) or 0)
    end
    local plain = tonumber(text:match("^%s*([%d%.]+)%s*$"))
    return plain and floor(plain * 10000 + 0.5) or nil
end

-- "Never post below": the least an item is posted for, each.
local function AskFloor(item)
    local key = item.priceKey
    if not key then return end
    local least = Saved("floors", key)
    K.Dialog({ title = "Never post below",
        text = "A price each for " .. (item.name or "this item") .. ", such as 12g 50s. Empty: no limit.",
        input = true, inputText = least and MoneyWords(least) or "", confirm = "Save",
        onInput = function(text, dialog) dialog.ok:SetDisabled(text:match("%S") ~= nil and not ReadMoney(text)) end,
        onConfirm = function(_, text)
            local copper = ReadMoney(text)
            Save("floors", key, copper and copper > 0 and copper or nil)
            RuleChanged(key)
        end })
end

-- "Keep on sale": how many of an item to have up. The quantity to post fills up to it.
local function AskKeep(item)
    local key = item.priceKey
    if not key then return end
    K.Dialog({ title = "Keep on sale", text = "How many " .. (item.name or "of this item") .. " to keep on sale. 0: no limit.",
        input = true, inputNumeric = true, inputText = Saved("keepOnSale", key) or "", confirm = "Save",
        onConfirm = function(_, text)
            local count = tonumber(text)
            Save("keepOnSale", key, count and count >= 1 and floor(count) or nil)
            RuleChanged(key)
        end })
end

-- A right-click on a bag item: its place in the list and your rules for it, over what every item's menu has.
local function BagMenu(owner, item)
    K.ItemMenu(owner, { name = item.name, key = item.priceKey, link = item.link, itemKey = item.itemKey, itemID = item.itemID },
        function(root)
            local g = Global()
            if g.favourites[item.key] then
                root:CreateButton("Remove from favorites", function()
                    g.favourites[item.key] = nil
                    Se.Refresh()
                end)
            else
                root:CreateButton("Add to favorites", function()
                    g.favourites[item.key] = { name = item.name, icon = item.icon, quality = item.quality,
                        itemID = item.itemID, link = item.link }
                    Se.Refresh()
                end)
            end
            if item.missing then return end
            local groups = root:CreateButton("Group")
            for _, group in ipairs(g.groups) do
                local inGroup = group.items[item.key]
                groups:CreateButton((inGroup and "Remove from " or "Add to ") .. group.name, function()
                    group.items[item.key] = not inGroup or nil
                    GroupsChanged()
                end)
            end
            groups:CreateButton("New group", function()
                K.Dialog({ title = "New group", input = true, confirm = "Save", onConfirm = function(_, text)
                    text = strtrim(text or "")
                    if text == "" then return end
                    table.insert(g.groups, { name = text, items = { [item.key] = true } })
                    GroupsChanged()
                end })
            end)
            root:CreateButton("Never post below", function() AskFloor(item) end)
            root:CreateButton("Keep on sale", function() AskKeep(item) end)
            root:CreateButton("Rules", function() S.Rules.EditItem(item) end)
            root:CreateButton("Hide", function()
                g.hidden[item.key] = true
                Se.Refresh()
            end)
            root:CreateButton("Show hidden items", function()
                K.Dialog({ title = "Show every hidden item?", confirm = "Show", onConfirm = function()
                    wipe(g.hidden)
                    Se.Refresh()
                end })
            end)
        end)
end

local function HeaderMenu(owner, section)
    if section.kind ~= "custom" then return end
    local g = Global()
    K.Menu(owner, function(root)
        root:CreateButton("Rules", function() S.Rules.EditGroup(section.group) end)
        root:CreateButton("Rename", function()
            K.Dialog({ title = "Rename group", input = true, inputText = section.group.name, confirm = "Save",
                onConfirm = function(_, text)
                    text = strtrim(text or "")
                    if text ~= "" then section.group.name = text; Se.Refresh() end
                end })
        end)
        for i, group in ipairs(g.groups) do
            if group == section.group then
                if i > 1 then
                    root:CreateButton("Move up", function()
                        g.groups[i], g.groups[i - 1] = g.groups[i - 1], g.groups[i]
                        Se.Refresh()
                    end)
                end
                if i < #g.groups then
                    root:CreateButton("Move down", function()
                        g.groups[i], g.groups[i + 1] = g.groups[i + 1], g.groups[i]
                        Se.Refresh()
                    end)
                end
                root:CreateButton("Delete", function()
                    K.Dialog({ title = "Delete " .. group.name .. "?", confirm = "Delete", onConfirm = function()
                        table.remove(g.groups, i)
                        GroupsChanged()
                    end })
                end)
                break
            end
        end
    end)
end

-- A bag item's tooltip: the game's, then what its marks mean.
local function BagTip(owner, item)
    local tip = GameTooltip
    tip:SetOwner(owner, "ANCHOR_RIGHT")
    if item.bag then
        tip:SetBagItem(item.bag, item.slot)
    elseif item.link then
        tip:SetHyperlink(item.link)
    elseif item.itemID then
        tip:SetItemByID(item.itemID)
    end
    if not item.missing then
        local c = K.LOSS
        if item.expiredAt then tip:AddLine("Your auction expired " .. Ago(item.expiredAt), c[1], c[2], c[3]) end
        c = P.warning
        if item.vendorMore then tip:AddLine("A vendor pays more: " .. K.Money(item.vendor) .. " each", c[1], c[2], c[3]) end
        c = K.GAIN
        if item.onSale > 0 then tip:AddLine("On sale: " .. item.onSale, c[1], c[2], c[3]) end
        c = P.accent
        if item.floor then
            -- A minimum from the item's rules is named as the rules name it.
            tip:AddLine((item.floorIsRule and "Minimum price " or "Never post below ") .. K.Money(item.floor), c[1], c[2], c[3])
        end
        if item.keep then tip:AddLine("Keep " .. item.keep .. " on sale", c[1], c[2], c[3]) end
        c = P.muted
        if not item.saved then tip:AddLine("No saved price", c[1], c[2], c[3]) end
    end
    tip:Show()
end

local function BagClick(owner, item, button)
    if button == "RightButton" then return BagMenu(owner, item) end
    if IsModifiedClick("CHATLINK") and item.link and HandleModifiedItemClick(item.link) then return end
    if item.missing then
        if item.name then S.Shopping.SearchExact(item.name) end
        return
    end
    Se.Select(item)
end

-- Dragging a bag item's icon onto a group's header moves it there. The icon follows the pointer only meanwhile.
function drag.Target()
    for i = 1, #headers do
        local h = headers[i]
        if h:IsShown() and h:IsMouseOver() then return h end
    end
end

function drag.Follow(ghost)
    local x, y = GetCursorPosition()
    local scale = ghost:GetEffectiveScale()
    ghost:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / scale, y / scale)
    local over = drag.Target()
    if over ~= drag.over then
        if drag.over then W.Paint(drag.over.label, P.header or P.text) end
        if over then W.Paint(over.label, P.accent) end
        drag.over = over
    end
end

-- drop: let go over the list, so the item lands on the header under the pointer.
function drag.Stop(drop)
    local item = drag.item
    if not item then return end
    local over = drop and drag.Target() or nil
    if drag.over then W.Paint(drag.over.label, P.header or P.text) end
    drag.item, drag.over = nil, nil
    Se.ghost:SetScript("OnUpdate", nil)
    Se.ghost:Hide()
    local section = over and over.section
    if not section then return end
    local g = Global()
    if section.kind == "favourites" then
        g.favourites[item.key] = { name = item.name, icon = item.icon, quality = item.quality, itemID = item.itemID,
            link = item.link }
    elseif section.kind == "custom" or section.kind == "class" then
        -- Into one of your groups and out of the others, or onto a kind of item and out of them all.
        g.favourites[item.key] = nil
        for _, group in ipairs(g.groups) do group.items[item.key] = (group == section.group) or nil end
    else
        return
    end
    GroupsChanged()
end

function drag.Start(button)
    local item = button.item
    if not item or item.missing then return end
    local ghost = Se.ghost
    if not ghost then
        ghost = CreateFrame("Frame", nil, UIParent)
        ghost:SetFrameStrata("TOOLTIP")
        ghost:SetAlpha(0.8)
        ghost.icon = ghost:CreateTexture(nil, "ARTWORK")
        ghost.icon:SetAllPoints()
        ghost.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        Se.ghost = ghost
    end
    drag.item, drag.over = item, nil
    ghost:SetScale(button:GetEffectiveScale() / UIParent:GetEffectiveScale())
    ghost:SetSize(button:GetWidth(), button:GetHeight())
    ghost.icon:SetTexture(item.icon)
    ghost:Show()
    ghost:SetScript("OnUpdate", drag.Follow)
    drag.Follow(ghost)
end

function build.ItemButton(parent)
    local b = CreateFrame("Button", nil, parent)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    b.back = W.Fill(b, P.well, "BACKGROUND")
    b.back:SetAllPoints()
    b.rim = W.Border(b, P.hairline, "OVERLAY")
    b.icon = b:CreateTexture(nil, "ARTWORK")
    W.Inside(b.icon, b)
    b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    b.hover = W.Fill(b, P.hoverRow, "OVERLAY", 1)
    b.hover:SetAllPoints()
    b.hover:Hide()
    b.count = K.Text(b, "NumberFontNormalSmall", nil, "RIGHT")
    b.count:SetPoint("BOTTOMRIGHT", -2, 2)
    -- The item's mark, in its corner.
    b.dot = W.Dot(b, 8, P.accent, nil, "OVERLAY", 2)
    b.dot:SetPoint("TOPLEFT", 2, -2)
    b.dot:Hide()
    b:SetScript("OnClick", function(self, button)
        if self.item then BagClick(self, self.item, button) end
    end)
    b:SetScript("OnEnter", function(self)
        self.hover:Show()
        if self.item then BagTip(self, self.item) end
    end)
    b:SetScript("OnLeave", function(self)
        self.hover:Hide()
        K.HideItemTip()
    end)
    b:SetScript("OnDragStart", drag.Start)
    b:SetScript("OnDragStop", function() drag.Stop(true) end)
    return b
end

function build.Header(parent)
    local h = CreateFrame("Button", nil, parent)
    h:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    h:SetHeight(24)
    h.hover = W.Fill(h, P.hoverRow, "BACKGROUND")
    h.hover:SetAllPoints()
    h.hover:Hide()
    h.chevron = W.Chevron(h, 10, P.muted)
    h.chevron:SetPoint("LEFT", 4, 0)
    h.label = K.Text(h, "micro", P.muted)
    h.label:SetPoint("LEFT", 18, 0)
    h.amount = K.Text(h, "micro", P.muted, "RIGHT")
    h.amount:SetPoint("RIGHT", -4, 0)
    h:SetScript("OnEnter", function(self) self.hover:Show() end)
    h:SetScript("OnLeave", function(self) self.hover:Hide() end)
    h:SetScript("OnClick", function(self, button)
        if button == "RightButton" then return HeaderMenu(self, self.section) end
        local collapsed = Profile().collapsed
        collapsed[self.section.name] = not collapsed[self.section.name] or nil
        Se.Layout()
    end)
    return h
end

-- Whether Skip and the next item after a post stop at it: it can be posted, and isn't already kept on sale in full.
local function Queued(item)
    return not item.missing and not item.damaged and not (item.keep and item.onSale >= item.keep)
end

-- An icon's border, by the item's quality: one color table each.
local rims = {}
local function RimColor(quality)
    local rim = rims[quality]
    if rim == nil then
        local color = ns.QualityColor(quality)
        rim = color and { color.r, color.g, color.b, 0.7 } or false
        rims[quality] = rim
    end
    return rim or nil
end

-- The icons, in their sections. Returns whether there was anything to show; nil before the list has a width.
local function LayoutGrid()
    local area = Se.listArea
    local width = area:GetWidth() or 0
    if width <= 1 then return nil end
    local p = Profile()
    local size, gap = p.iconSize, 3
    local perRow = math.max(1, math.floor((width + gap) / (size + gap)))
    local y, usedButtons, usedHeaders = 0, 0, 0
    wipe(order)
    for _, section in ipairs(Se.sections) do
        -- A group of yours shows empty too, to drag items onto; not while the filter narrows the list.
        if #section.items > 0 or (section.kind == "custom" and filter == "") then
            usedHeaders = usedHeaders + 1
            local h = headers[usedHeaders]
            if not h then h = build.Header(area.child); headers[usedHeaders] = h end
            h.section = section
            h.label:SetText(section.name)
            h.amount:SetText(#section.items)
            h:ClearAllPoints()
            h:SetPoint("TOPLEFT", 0, -y)
            h:SetWidth(width)
            local collapsed = p.collapsed[section.name]
            h.chevron:Point(collapsed and "RIGHT" or "DOWN")
            h:Show()
            y = y + 24
            for i, item in ipairs(section.items) do
                if Queued(item) then order[#order + 1] = item end
                if not collapsed then
                    usedButtons = usedButtons + 1
                    local b = buttons[usedButtons]
                    if not b then b = build.ItemButton(area.child); buttons[usedButtons] = b end
                    b.item = item
                    b:SetSize(size, size)
                    b.icon:SetTexture(item.icon)
                    local dim = item.missing or item.damaged
                    b.icon:SetDesaturated(dim and true or false)
                    b:SetAlpha(dim and 0.5 or 1)
                    b.count:SetText(item.count and item.count > 1 and item.count or "")
                    b.rim((cur and cur.key == item.key) and P.accent or (item.quality and RimColor(item.quality)) or P.hairline)
                    local mark = item.mark and MARKS[item.mark]
                    if mark and b.markColor ~= mark.color then
                        b.markColor = mark.color
                        W.Paint(b.dot, mark.color)
                    end
                    b.dot:SetShown(mark ~= nil)
                    b:ClearAllPoints()
                    local column = (i - 1) % perRow
                    b:SetPoint("TOPLEFT", column * (size + gap), -(y + math.floor((i - 1) / perRow) * (size + gap)))
                    b:Show()
                end
            end
            if not collapsed and #section.items > 0 then
                y = y + math.ceil(#section.items / perRow) * (size + gap) + 4
            end
        end
    end
    for i = usedButtons + 1, #buttons do buttons[i].item = nil; buttons[i]:Hide() end
    for i = usedHeaders + 1, #headers do headers[i]:Hide() end
    area:SetContentHeight(y)
    return usedHeaders > 0
end

-- The posting order follows what the list shows: the icons top to bottom, or the rows of the list by value as
-- they're sorted. A click on a column sorts them again, so the rows are read when the order is needed.
local function SyncOrder()
    local t = Se.bagTable
    if not (t and Profile().sellView == "list") then return end
    wipe(order)
    for _, item in ipairs(t.entries) do
        if Queued(item) then order[#order + 1] = item end
    end
end

-- What's typed over the bag items narrows them, in either view.
local function Refilter(text)
    filter = strtrim(text or ""):lower()
    if not Se.items then return end
    Se.sections = BuildSections(Se.items)
    Se.Layout()
end

local function ClearFilter()
    Se.filter:SetText("")
    Refilter("")
end

function Se.Layout()
    if not (Se.sections and Se.listArea) then return end
    local some
    if Profile().sellView == "list" and Se.bagTable then
        wipe(listed)
        local g = Global()
        for _, item in ipairs(Se.items) do
            if Shows(item, g) then listed[#listed + 1] = item end
        end
        Se.bagTable:SetEntries(listed, true)
        SyncOrder()
        some = #listed > 0
    else
        some = LayoutGrid()
        if some == nil then return end
    end
    if Se.queue then Se.PaintQueue() end
    -- Nothing to show: the loader while more is on its way, or else why.
    local loading = not some and (bags.awaiting > 0 or bags.rereading)
    if loading and not Se.loader then
        Se.loader = K.Loader(Se.listPanel)
        Se.loader:SetPoint("CENTER")
    end
    if Se.loader then Se.loader:SetShown(loading) end
    local none = Se.none
    if some or loading then
        if none then none:Hide() end
        return
    end
    if not none then
        none = K.Empty(Se.listPanel)
        none:SetWidth(max(180, (Se.listWidth or SIZE.list) - 32))
        none.text:SetWidth(max(160, (Se.listWidth or SIZE.list) - 48))
        none:SetPoint("TOP", 0, -(SIZE.listTop + 32))
        Se.none = none
    end
    if filter ~= "" then
        none:Set("No item matches", nil, "Clear filter", ClearFilter)
    else
        none:Set("Nothing to post", "What's in your bags and can be auctioned shows here.")
    end
    none:Show()
end

-- The list by value: one row an item, the most valuable first. Built the first time it's chosen.
function build.BagColumns()
    -- Narrow, it leaves out the notes, then the line of past prices, then the price each, so names keep their room.
    local function under(width) return function() return (Se.listPanel:GetWidth() or 0) < width end end
    local function mark(e) return e.mark and MARKS[e.mark] end
    return {
        { key = "name", title = "Item", fill = 1, icon = function(e) return e.icon end, text = function(e)
            local label = e.label
            if not label then
                label = K.QualityCode(e.quality) .. (e.name or "") .. "|r"
                e.label = label
            end
            return label
        end },
        { key = "count", title = "Qty", width = 36, justify = "RIGHT" },
        { key = "saved", title = "Each", width = 70, justify = "RIGHT", hide = under(320),
          money = function(e) return e.saved end },
        { key = "value", title = "Value", width = 76, justify = "RIGHT",
          money = function(e) return e.value end },
        { key = "past", title = "", width = 44, noSort = true, hide = under(430),
          spark = function(e) return S.Prices.Series(e.priceKey) end },
        { key = "mark", title = "Note", width = 54, hide = under(500),
          text = function(e)
              local m = mark(e)
              return m and m.word or ""
          end,
          color = function(e)
              local m = mark(e)
              return m and m.color or nil
          end },
    }
end

function build.BagTable()
    local t = K.Table(Se.listPanel, { id = "sellingBags", columns = build.BagColumns(),
        rowHeight = 28, accentRail = true,
        onClick = function(item, button, row) BagClick(row, item, button) end,
        onEnter = function(item, row) BagTip(row, item) end,
        isSelected = function(item) return cur ~= nil and cur.key == item.key end,
        dim = function(item) return item.damaged end,
        -- Items whose auction expired stay on top, whichever column sorts the rest.
        group = function(item) return item.expiredAt and 0 or 1 end })
    t:SetPoint("TOPLEFT", 0, -SIZE.listTop)
    t:SetPoint("BOTTOMRIGHT", -1, 8)
    t:SortBy("value", true)
    Se.bagTable = t
end

-- Reads the bags again, unless the tab's hidden or a post is on its way (which reads them when it lands).
function bags.Reread()
    bags.rereading = false
    if Se.frame and Se.frame:IsVisible() and not (post and post.state ~= "awaitingGamePopup") then Se.Refresh() end
end

function bags.RereadSoon(after)
    if bags.rereading then return end
    bags.rereading = true
    C_Timer.After(after, bags.Reread)
end

function bags.StopHearing()
    if not bags.hearing then return end
    bags.hearing = false
    Se.listPanel:UnregisterEvent("ITEM_DATA_LOAD_RESULT")
end

-- Listens for the awaited items while there are any and the tab shows.
function bags.Hear()
    if not (bags.awaiting > 0 and Se.frame:IsVisible()) then return bags.StopHearing() end
    if bags.hearing then return end
    bags.hearing = true
    Se.listPanel:RegisterEvent("ITEM_DATA_LOAD_RESULT")
    bags.waitToken = bags.waitToken + 1
    local token = bags.waitToken
    C_Timer.After(WAIT.load, function()
        if token ~= bags.waitToken or not bags.hearing then return end
        for id in pairs(bags.awaited) do bags.gaveUp[id] = true end
        bags.Reread()
    end)
end

function bags.Arrived(_, _, itemID, success)
    local awaited = bags.awaited
    if not awaited[itemID] then return end
    awaited[itemID] = nil
    bags.awaiting = bags.awaiting - 1
    if not success then bags.gaveUp[itemID] = true end
    bags.RereadSoon(WAIT.reread)
end

function Se.Refresh()
    if not Se.frame then return end
    local items, byKey = ScanBags()
    Describe(items)
    Se.items, Se.byKey = items, byKey
    Se.sections = BuildSections(items)
    bags.Hear()
    -- Bags with items in them and nothing to sell: read a few times more, should the game not be ready to say.
    if #items == 0 and bags.held > 0 and bags.awaiting == 0 and bags.emptyTries < EMPTY_TRIES and Se.frame:IsVisible() then
        bags.emptyTries = bags.emptyTries + 1
        bags.RereadSoon(WAIT.empty)
    end
    Se.Layout()
end

-- The list again from the bags as last read: a rule changed, or what's on sale.
local function Redescribe()
    if not Se.items then return end
    Describe(Se.items)
    Se.sections = BuildSections(Se.items)
    Se.Layout()
end

-- Your auctions list was read again. Once that's after this visit's last post it knows what's on sale, and the items'
-- marks follow it.
S.Owned.Listen("selling", function()
    local at, seen = upNow.at, S.Owned.Seen()
    if at and seen and seen > at then wipe(upNow) end
    if Se.sellMode == "batch" then return end
    if Se.frame and Se.frame:IsVisible() and not post then Redescribe() end
end)

---------------------------------------------------------------------------
-- The item being posted
---------------------------------------------------------------------------
-- The item the game's popup asks about stays locked until it's answered, whatever is picked meanwhile.
local function Unlock(item)
    item = item or cur
    if not (item and item.locked) then return end
    if post and post.state == "awaitingGamePopup" and post.item == item then return end
    item.locked = false
    if item.location:IsValid() and C_Item.DoesItemExist(item.location) then C_Item.UnlockItem(item.location) end
end

local function Lock()
    if cur and not cur.locked and cur.location:IsValid() and C_Item.DoesItemExist(cur.location) then
        C_Item.LockItem(cur.location)
        cur.locked = true
    end
end

-- A price the auction house takes for the item being posted. Materials and other goods sold by the unit (commodities)
-- go for any whole number of copper. Gear and other single items go in whole silver: with copper in the price the post
-- is refused ("Internal auction error"), though the client says it supports copper.
local function RoundForGame(copper)
    if cur and cur.commodity then return math.max(1, math.floor(copper)) end
    return math.max(100, math.floor(copper / 100) * 100)
end

-- What undercutting a price comes to. A set amount that would take half the price or more (1s off a 60c herb) is
-- meant for dearer things: the price is undercut by the least the game takes instead, 1c for materials and 1s for gear.
local function Undercut(price)
    local p = Profile()
    if p.undercutMode == "static" then
        local cut = p.undercutStatic * 100
        if cut > 0 and cut * 2 >= price then cut = cur and cur.commodity and 1 or 100 end
        return RoundForGame(price - cut)
    end
    return RoundForGame(price * (100 - p.undercutPercent) / 100)
end
Se.Undercut = Undercut

local function SameItem(entry)
    if not cur or cur.commodity then return true end
    local mode = Profile().matchMode
    if mode == "id" or mode == "name" then return true end
    local level = entry.level or (entry.itemKey and entry.itemKey.itemLevel)
    return level == nil or level == 0 or cur.level == nil or cur.level == 0 or level == cur.level
end

local function Deposit()
    if not cur then return nil end
    local quantity = Se.quantity:GetNumber()
    if quantity <= 0 then return nil end
    if cur.commodity then return AH.CalculateCommodityDeposit(cur.itemID, duration, quantity) end
    -- The slot can have emptied since the item was picked (its last one posted, or moved): the game takes only an
    -- item that's there, and a listing still arriving asks again.
    local location = cur.location
    if not (location and location:IsValid() and C_Item.DoesItemExist(location)) then return nil end
    return AH.CalculateItemDeposit(location, duration, quantity)
end

-- Your "Never post below" for the item being posted, as the game takes prices: gear in whole silver, rounded up.
local function Least()
    local least = cur and cur.floor
    if not least or cur.commodity then return least end
    return math.ceil(least / 100) * 100
end

local function KeepLine(keep, up)
    return "Keeping " .. keep .. " on sale: " .. up .. K.Plural(up, " is", " are") .. " up."
end

-- Whether this pane has a post waiting on the game (Post Scan reads it, so two posts are never in flight at once:
-- the game's own events can't say which job they belong to, and one sell frame holds one pending post).
function Se.IsPosting() return post ~= nil end

-- Why the post can't go: nil when it can, a line to show, or "" when the boxes say it themselves.
local function Blocked()
    paint.floorBlocked = false
    if not cur or post then return "" end
    -- A batch post is still landing: the game would settle both on the same event.
    if S.PostScan.IsPosting() then return "Posting a batch item." end
    -- The item's rules say not to post it, until you set a price yourself.
    if not priceTouched then
        local stop = cur.ruleStop or hint.stop
        if stop then return stop end
    end
    local quantity = Se.quantity:GetNumber()
    if quantity <= 0 then
        local keep = cur.keep
        local up = keep and OnSale(cur.itemID)
        if up and up >= keep then return KeepLine(keep, up) end
        return ""
    end
    if quantity > (cur.max or 0) then return "You have " .. (cur.max or 0) .. " to post." end
    local price = Se.price:GetValue()
    local bid = (Se.bid:IsShown() and Se.bid:GetValue()) or 0
    if price <= 0 and bid <= 0 then return "" end
    -- As in the game's own window, a buyout has to be more than the starting bid.
    if bid > 0 and price > 0 and bid >= price then return "The buyout has to be more than the starting bid." end
    local least = Least()
    -- With a buyout the floor is for the buyout; a starting bid alone has to keep to it.
    if least and ((price > 0 and price < least) or (price <= 0 and bid > 0 and bid < least)) then
        -- The notice offers to raise the price to it (paint.Reason).
        paint.floorBlocked = true
        return cur.floorIsRule and "Under your minimum." or "Under your Never post below."
    end
    local deposit = Deposit()
    if deposit and deposit > GetMoney() then return "Not enough money for the deposit." end
    return nil
end

-- Sell Clutter, while that tweak is on and can take an item on its Always sell list.
local function Clutter()
    local clutter = ns.SellClutter
    if clutter and clutter.AddToList and clutter.db and clutter.IsEnabled and clutter:IsEnabled() then return clutter end
    return nil
end

local function CanAlwaysSell(itemID)
    local clutter = itemID and Clutter()
    if not clutter then return false end
    local selling = clutter.db.profile.sell
    return not (selling and selling[itemID])
end

-- The price's context along one line, each part after the last one shown: what's left off is what doesn't fit, the
-- last parts first. Run when a part's words change and when the column's width does, never per refresh.
local CONTEXT_GAP = 14
function paint.ContextFit()
    local parts = Se.context
    if not parts then return end
    local room, x = Se.contextLine:GetWidth() or 0, 0
    for i = 1, #parts do
        local part = parts[i]
        local show = part.want
        if show then
            local width = part.GetUnboundedStringWidth and part:GetUnboundedStringWidth() or part:GetWidth()
            show = x + width <= room
            if show then
                part:ClearAllPoints()
                part:SetPoint("LEFT", Se.contextLine, "LEFT", x, 0)
                x = x + width + (part.gap or CONTEXT_GAP)
            end
        end
        part:SetShown(show)
    end
end

-- Under the price, what it's measured against: the cheapest auction, the usual price (with the saved days as a line),
-- what a vendor pays and your minimum. Beside the price's label, how far your price is from the usual one (or from the
-- cheapest auction while there's no usual one). Words are made again only when a figure in them moved.
function paint.Context(price)
    local low, usual, vendor, least = hint.low, cur.usual, cur.vendor, Least()
    if vendor and vendor <= 0 then vendor = nil end
    if Se.ctxLow ~= low or Se.ctxUsual ~= usual or Se.ctxVendor ~= vendor or Se.ctxLeast ~= least then
        Se.ctxLow, Se.ctxUsual, Se.ctxVendor, Se.ctxLeast = low, usual, vendor, least
        local t = Se.lowText
        t.want = low ~= nil
        t:SetText(low and ("Lowest " .. K.Money(low)) or "")
        t = Se.usualText
        t.want = usual ~= nil
        t:SetText(usual and ("Usual " .. K.Money(usual)) or "")
        Se.spark.want = usual ~= nil
        t = Se.vendorText
        t.want = vendor ~= nil
        t:SetText(vendor and ("Vendor " .. K.Money(vendor)) or "")
        t = Se.leastText
        t.want = least ~= nil
        t:SetText(least and ("Min " .. K.Money(least)) or "")
        paint.ContextFit()
    end
    local base, against = usual, "usual"
    if not base then base, against = low, "lowest" end
    local percent = (base and base > 0 and price > 0) and floor((price - base) * 100 / base + 0.5) or nil
    if Se.deltaPercent ~= percent or Se.deltaAgainst ~= against then
        Se.deltaPercent, Se.deltaAgainst = percent, against
        Se.delta:SetText(percent and ((percent > 0 and "+" or "") .. percent .. "% vs " .. against) or "")
    end
end

-- The notice's words as wide as they need, up to what leaves room for its button right after them.
function paint.NoticeFit()
    local reason, fix = Se.reason, Se.fix
    if not fix then return end
    local room = (Se.notice:GetWidth() or 0) - 10 - (fix:IsShown() and (fix:GetWidth() + 8) or 0)
    local width = reason.GetUnboundedStringWidth and reason:GetUnboundedStringWidth() or reason:GetStringWidth() or 0
    reason:SetWidth(max(1, min(math.ceil(width), room)))
end

-- The notice under the price: why the post can't go, that a vendor pays more, or what the suggested price did. A
-- warning has a mark beside it and, where one thing fixes it, a button for that.
function paint.Reason(blocked, price)
    local text, warn, fix = "", false, nil
    if blocked and blocked ~= "" then
        text, warn = blocked, true
        if paint.floorBlocked then fix = "floor" end
    elseif cur then
        local asked = price > 0 and price or (Se.bid:IsShown() and Se.bid:GetValue() or 0)
        local pays = cur.vendor
        if pays and asked > 0 and pays > floor(asked * AH_CUT) then
            text, warn = "A vendor pays more: " .. K.Money(pays) .. " each.", true
            -- The item can go on Sell Clutter's Always sell list instead.
            if CanAlwaysSell(cur.itemID) then fix = "vendor" end
        elseif priceTouched then
            text = cur.keep and KeepLine(cur.keep, OnSale(cur.itemID)) or ""
        elseif hint.rule then
            text = hint.rule
        elseif hint.raised then
            text = cur.floorIsRule and "Raised to your minimum." or "Raised to your Never post below."
        elseif hint.bait then
            text = "Skipped " .. hint.bait .. " at " .. K.Money(hint.baitPrice) .. ", far under the rest."
        elseif hint.none then
            local percent = Profile().emptyPercent
            text = percent == 100 and "No auctions. Priced at the average."
                or ("No auctions. Priced at " .. percent .. "% of the average.")
        elseif cur.keep then
            text = KeepLine(cur.keep, OnSale(cur.itemID))
        end
    end
    local fit = false
    if Se.reasonText ~= text then
        Se.reasonText = text
        Se.reason:SetText(text)
        fit = true
    end
    if Se.reasonWarn ~= warn then
        Se.reasonWarn = warn
        W.Paint(Se.reason, warn and P.warning or P.muted)
        Se.noticeMark:SetShown(warn)
    end
    if Se.fixKind ~= fix then
        Se.fixKind = fix
        local b = Se.fix
        if fix == "vendor" then
            b:SetText("Add to Always sell")
            b.tipText = "On Sell Clutter's Always sell list, it's sold at vendors."
        elseif fix == "floor" then
            b:SetText("Raise to minimum")
            b.tipText = "Prices it at the least you post it for."
        end
        if fix then b:Fit(60, 22) end
        b:SetShown(fix ~= nil)
        fit = true
    end
    if fit then paint.NoticeFit() end
end

-- A batch post ended, so what this pane says about it is out of date (Blocked names it while one is in flight).
-- FillSummary is declared here so BatchDone can call it; it is filled in below.
local FillSummary
function Se.BatchDone()
    if Se.frame and Se.frame:IsShown() and cur then FillSummary() end
end

-- A line of the summary, written again only when its sum changed, with the coins in their colors as everywhere else
-- money shows.
function paint.Money(field, copper, sign)
    if field.copper == copper then return end
    field.copper = copper
    if not copper then return field.value:SetText("") end
    field.value:SetText((sign or "") .. K.Money(copper))
end

function FillSummary()
    local quantity = Se.quantity:GetNumber()
    local price = Se.price:GetValue()
    paint.Money(Se.deposit, Deposit())
    local total = (cur and price > 0 and quantity > 0) and price * quantity or nil
    local cut = total and (total - floor(total * AH_CUT)) or nil
    paint.Money(Se.total, cut, "-")
    -- What a sale leaves after the auction house's cut. The deposit comes back with it.
    paint.Money(Se.youGet, total and floor(total * AH_CUT) or nil)
    local blocked = Blocked()
    Se.post:SetDisabled(blocked ~= nil)
    if cur then paint.Context(price) end
    paint.Reason(blocked, price)
end

local function BidShown()
    if cur == nil or cur.commodity then return false end
    return Profile().showBid or (cur.rule ~= nil and cur.rule.bid ~= nil)
end

-- The starting bid beside the price while the column has room for both boxes; else under it, with the rows below
-- moved down and the panel made taller by as much, so the box never reaches the column's divider. Run as the bid shows
-- or hides and as the column's width changes.
local BID_X, BID_DROP = 184, 56
function paint.BidRow()
    local col = Se.priceColumn
    if not col then return end
    local shown = BidShown()
    Se.bid:SetShown(shown)
    Se.bidLabel:SetShown(shown)
    local stacked = shown and (col:GetWidth() or 0) < BID_X + Se.bid:GetWidth()
    if stacked == Se.bidStacked then return end
    Se.bidStacked = stacked
    local drop = stacked and BID_DROP or 0
    Se.bidLabel:ClearAllPoints()
    Se.bidLabel:SetPoint("TOPLEFT", stacked and 0 or BID_X, stacked and -58 or -2)
    Se.bid:ClearAllPoints()
    Se.bid:SetPoint("TOPLEFT", stacked and 0 or BID_X, stacked and -76 or -20)
    local rows = Se.priceRows
    for i = 1, #rows do
        local row = rows[i]
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, row.y - drop)
        if row.wide then row:SetPoint("TOPRIGHT", 0, row.y - drop) end
    end
    Se.sale:SetHeight(SIZE.sale + drop)
end

-- The starting bid that goes with a price, by "Starting bid (% of buyout)", until you type one. It stays under the
-- buyout, as the game asks.
local function FillBid(price)
    if bidTouched or not BidShown() then return end
    local percent = cur.rule and cur.rule.bid or Profile().bidPercent
    if percent <= 0 then return end
    local bid = price > 0 and RoundForGame(price * percent / 100) or 0
    Se.bid:SetValue(bid < price and bid or 0)
end

local function SetPrice(copper, byPlayer)
    if not byPlayer then Se.price:SetValue(copper) end
    FillBid(copper)
    FillSummary()
end

-- The price with no listing to go on: the saved price, or for gear the vendor multiple if that's set.
local function StartingPrice()
    if not cur then return 0 end
    local saved = cur.priceKey and S.Prices.Get(cur.priceKey)
    if saved then return saved end
    local p = Profile()
    if p.gearMultiplier > 0 and (cur.classID == 2 or cur.classID == 4) then
        local vendor = select(11, C_Item.GetItemInfo(cur.link or cur.itemID))
        if vendor and vendor > 0 then
            local deposit = Deposit() or 0
            return RoundForGame(vendor * p.gearMultiplier + deposit)
        end
    end
    return 0
end

-- A suggested price, lifted to your "Never post below" when it's under it.
local function Lifted(price)
    local least = Least()
    hint.raised = least ~= nil and price < least or nil
    return hint.raised and least or price
end

local function DefaultQuantity(item)
    -- What the item's rules keep in your bags isn't posted.
    local most = item.max or 1
    local held = item.rule and item.rule.keep
    if held then most = max(0, most - held) end
    -- "Keep on sale" fills up to its number.
    if item.keep then return max(0, min(most, item.keep - OnSale(item.itemID))) end
    for _, c in ipairs(S.QUANTITY_CLASSES) do
        if c.class == item.classID then
            local wanted = Profile()[c.key]
            if wanted and wanted > 0 then return math.min(wanted, item.max and most or wanted) end
        end
    end
    return most
end

-- The price for one row's click, or for the best row.
local function PriceFromRow(entry)
    if not entry or not entry.price or entry.price <= 0 then return nil end
    if entry.owned then return entry.price end
    return Undercut(entry.price)
end

-- The row the price is taken from: the cheapest that counts, past any bait (see BAIT). Notes the cheapest and what
-- was passed over in `hint`.
local function PricingRow()
    hint.low, hint.bait, hint.baitPrice = nil, nil, nil
    local rows = listing
    if not rows then return nil end
    local first, total, count = nil, 0, 0
    for _, e in ipairs(rows) do
        if e.price and e.price > 0 and SameItem(e) then
            first = first or e
            total, count = total + (e.quantity or 1), count + 1
        end
    end
    if not first then return nil end
    hint.low = first.price
    if count < 2 or first.owned or not Profile().skipBait then return first end
    local usual = cur.usual
    local allowed = max(floor(total * BAIT.share), min(BAIT.few, floor(total * BAIT.small)))
    if usual and allowed < 1 then allowed = 1 end
    local best, passed, last = first, 0, nil
    for _, e in ipairs(rows) do
        if e.price and e.price > 0 and SameItem(e) then
            -- `passed` is how many are cheaper than this row. Your own auction is never bait, nor what's past it.
            if last then
                if passed > allowed or last.owned then break end
                if last.price <= e.price * BAIT.gap
                    and (not usual or (last.price < usual * BAIT.usual and e.price <= usual * BAIT.rest)) then
                    best, hint.bait, hint.baitPrice = e, passed, last.price
                end
            end
            passed = passed + (e.quantity or 1)
            last = e
        end
    end
    return best
end

-- A price at the depth most sellers undercut from: how the low-price warning judges materials.
local function FindThreshold()
    thresholdUnit = nil
    if not (cur and cur.commodity and listing and #listing > 0) then return end
    local total = 0
    for _, e in ipairs(listing) do total = total + e.quantity end
    local depth = math.min(total * 0.2, 5000)
    local seen = 0
    for _, e in ipairs(listing) do
        seen = seen + e.quantity
        if seen >= depth then
            thresholdUnit = math.floor(e.price * 0.5)
            return
        end
    end
end

-- The average of the saved days, for when nothing's listed to price from. In TSM mode, TSM's market value.
local function AveragePrice()
    local key = cur.priceKey
    return S.Prices.TSMValue(key) or S.Prices.Mean(key, S.Prices.HistoryDays()) or S.Prices.Usual(key)
        or S.Prices.Get(key)
end

local function FillListing(entries, isCommodity, final)
    listing, listingFinal = entries, final and true or false
    if not cur then return end
    if final then
        Se.progress:SetProgress(nil)
        Se.current:SetLoading(false)
    end
    local maxQ = 1
    if entries then
        for i = 1, #entries do
            local q = entries[i].quantity or 0
            if q > maxQ then maxQ = q end
        end
    end
    Se.listingMaxQty = maxQ
    Se.current:SetEntries(entries, true)
    FindThreshold()
    -- The cheapest come first, so the first page has the price: the rest of a long list needn't be waited for.
    local row = PricingRow()
    hint.none, hint.rule, hint.stop = nil, nil, nil
    if not priceTouched then
        -- The item's rules price it when it has any; else the cheapest auction that counts is undercut.
        local ruled, price, why, stop = S.Rules.Price(cur, entries, final, SameItem, Undercut)
        if ruled then
            hint.rule, hint.stop, hint.bait = why, stop, nil
        else
            price = PriceFromRow(row)
            if not price and final then
                -- Nothing to undercut: the average, times "With no auctions, post at (% of average)".
                local average = AveragePrice()
                if average then
                    price = RoundForGame(average * Profile().emptyPercent / 100)
                    hint.none = #entries == 0 or nil
                end
            end
        end
        if price then
            price = Lifted(price)
            if price ~= Se.price:GetValue() then
                Se.price:SetValue(price)
                FillBid(price)
            end
        end
    end
    FillSummary()
end

local function QueryListing()
    N.CancelListings(request)
    listing, listingFinal = nil, false
    if not cur then return end
    Se.progress:SetProgress(0.25)
    Se.current:SetLoading(true)
    request = N.Listings(cur.itemKey, { sell = true }, function(entries, isCommodity, final, failed)
        if failed and #entries == 0 then
            Se.progress:SetProgress(nil)
            Se.current:SetLoading(false)
            return Status("The auction house didn't answer. Click the item again.")
        end
        FillListing(entries, isCommodity, final)
    end)
end

-- Your rules for an item: the least it's posted for, and how many to keep on sale. Post Scan reads them the same way,
-- so a batch posts by the same rules as a single item (Se.ReadRules).
local function ReadRules(item)
    item.floor, item.keep = Saved("floors", item.priceKey), Saved("keepOnSale", item.priceKey)
    S.Rules.Read(item, StatsOf(item))
end
Se.ReadRules = ReadRules

-- The item's last post, for "Like last time", in the words its menu entry shows.
local function LastPostWords(last)
    local length = last.d and S.DurationNames()[last.d]
    return (last.q or 1) .. " at " .. K.Money(last.p or last.b or 0) .. " each"
        .. (length and (", " .. length) or "") .. (last.t and (", " .. Ago(last.t, time())) or "")
end

-- The Price rules button: what's set for the item, on its tooltip; the menu itself is made as it opens
-- (build.RulesMenu). Run as the item is picked and as its rules change.
function paint.Rules()
    local key = cur.priceKey
    local least, keep = Saved("floors", key), Saved("keepOnSale", key)
    local last = Saved("lastPost", key)
    cur.last = last
    local text = "Never post below: " .. (least and K.Money(least) or "not set")
        .. "\nKeep on sale: " .. (keep or "not set")
        .. (cur.ruleFrom and ("\nFrom the group " .. cur.ruleFrom .. ".") or "")
        .. "\nLike last time: " .. (last and LastPostWords(last) or "not posted yet")
    Se.rulesButton.tipText = text
end

-- The parts of the panel that follow the item, whatever its price.
function paint.Item()
    -- Sold against expired, from your history.
    local record = StatsOf(cur)
    local sales = Se.stats
    if record and (record.sold > 0 or record.expired > 0) then
        sales.label:SetText("Sold " .. record.sold .. ", expired " .. record.expired)
        sales:SetWidth(floor((sales.label:GetStringWidth() or 60) + 4))
        sales:Show()
    else
        sales:Hide()
    end
    -- The saved days as a line, beside the usual price.
    Se.spark:SetValues(S.Prices.Series(cur.priceKey))
    paint.Rules()
end

-- The price history's table and chart, from the saved days (the newest first). The chart reads them oldest first, from
-- one list that's filled again for each item; it's made when its pane first has room for it (see FitHistory).
local function SetHistory(saved)
    Se.history:SetEntries(saved)
    local days = Se.days
    wipe(days)
    for i = #saved, 1, -1 do days[#days + 1] = saved[i] end
    if Se.chart then Se.chart:SetData(days) end
end

local function ClearPanel()
    Se.slot:SetTexture(nil)
    Se.form:Hide()
    Se.emptyState:Show()
    Se.quantity:SetText("")
    Se.quantities:SetMost(0)
    Se.price:SetValue(0)
    Se.bid:SetValue(0)
    Se.post:SetDisabled(true)
    Se.refresh:SetDisabled(true)
    Se.progress:SetProgress(nil)
    Se.current:SetLoading(false)
    Se.current:SetEntries(NONE)
    SetHistory(NONE)
    Se.yours:SetEntries(NONE)
end

function Se.Clear()
    Unlock()
    N.CancelListings(request)
    request = nil
    cur, listing, listingFinal, thresholdUnit = nil, nil, false, nil
    wipe(hint)
    if Se.frame and Se.quantity then ClearPanel() end
    if Se.BindKeys then Se.BindKeys() end
    Se.Layout()
end

-- Starts posting this item, an entry from the bag list.
function Se.Select(item)
    if not Se.quantity then return end
    if item.damaged then return Status("Damaged. Repair it to sell it.") end
    N.CancelListings(request)
    request = nil
    Se.current:SetLoading(false)
    Unlock()
    if not item.location:IsValid() or not C_Item.DoesItemExist(item.location) then return Se.Refresh() end
    -- A post still on its way stays: its answer records it.
    cur = item
    priceTouched, bidTouched = false, false
    listing, listingFinal = nil, false
    thresholdUnit = nil -- the last item's, until this one's listing arrives (see FindThreshold)
    wipe(hint)
    local key = PriceKey(item)
    cur.priceKey = key
    local status = AH.GetItemCommodityStatus(item.location)
    local commodity = Enum.ItemCommodityStatus and Enum.ItemCommodityStatus.Commodity or 2
    cur.commodity = status == commodity
    cur.max = AH.GetAvailablePostCount(item.location) or item.count
    ReadRules(cur)
    -- What the saved days say of its price: the usual one, and the lowest and highest.
    cur.usual = S.Prices.Usual(key)
    local series, lo, hi = S.Prices.Series(key), nil, nil
    for i = 1, series and #series or 0 do
        local low = series[i]
        if not lo or low < lo then lo = low end
        if not hi or low > hi then hi = low end
    end
    cur.rangeLow, cur.rangeHigh = lo, hi
    -- A duration from the item's rules is this item's alone: it isn't remembered as the last one you picked.
    if cur.rule and cur.rule.duration then
        duration, Se.ruleDuration = cur.rule.duration, true
    elseif not duration or Se.ruleDuration or not Profile().saveDuration then
        duration, Se.ruleDuration = Profile().duration, nil
    end
    Lock()
    Se.emptyState:Hide()
    Se.form:Show()
    Se.slot:SetTexture(item.icon)
    Se.name:SetText(K.QualityCode(item.quality) .. item.name .. "|r")
    -- Under the name: its level, and how many of it you could post.
    local have = cur.max or item.count or 0
    Se.level:SetText((item.level and item.level > 0) and ("Item level " .. item.level .. ", you have " .. have)
        or ("You have " .. have))
    Se.refresh:SetDisabled(false)
    Se.durations:Choose(duration)
    Se.quantity:SetText(DefaultQuantity(item))
    Se.quantities:SetMost(cur.max or 0)
    Se.bid:SetValue(0)
    paint.BidRow()
    Se.current:SetEntries(NONE)
    SetHistory(S.Prices.ReadHistory(key))
    Se.yours:SetEntries(Global().posting[tostring(key)] or NONE)
    paint.Item()
    SetPrice(Lifted(StartingPrice()))
    Se.BindKeys()
    Se.Layout()
    QueryListing()
end

-- Starts posting whatever sits at a bag location.
function Se.SelectLocation(location)
    if not (Se.frame and location and location:IsValid() and C_Item.DoesItemExist(location)) then return end
    if not AH.IsSellItemValid(location, true) then return end
    -- SetSellMode reads the bags itself, so the pane is refreshed here only when it was already in single mode.
    if Se.sellMode ~= "single" then Se.SetSellMode("single") else Se.Refresh() end
    local itemKey = AH.GetItemKeyFromItem(location)
    local item = itemKey and Se.byKey and Se.byKey[N.KeyString(itemKey)]
    if item then
        item.location = location
        if location.GetBagAndSlot then item.bag, item.slot = location:GetBagAndSlot() end
        Se.Select(item)
    end
end

-- A rule of an item's changed ("Never post below", "Keep on sale"): the list's marks follow, and for the item being
-- posted its Price rules, its quantity and the suggested price.
RuleChanged = function(key)
    Redescribe()
    -- A batch row priced under the old rule is no longer ready: Space would post it under the floor just set.
    S.PostScan.RulesChanged(key)
    if not (cur and cur.priceKey == key) then return end
    ReadRules(cur)
    paint.Rules()
    -- The rules can set the duration and a starting bid.
    local ruled = cur.rule and cur.rule.duration
    if ruled or Se.ruleDuration then
        duration, Se.ruleDuration = ruled or Profile().duration, ruled and true or nil
        Se.durations:Choose(duration)
    end
    paint.BidRow()
    Se.quantity:SetText(DefaultQuantity(cur))
    if priceTouched then return FillSummary() end
    SetPrice(Lifted(StartingPrice()))
    if listing then FillListing(listing, cur.commodity, listingFinal) end
end

-- Rules.lua changed a group's rules (no key) or an item's.
function Se.RulesChanged(key)
    if Se.frame then RuleChanged(key or (cur and cur.priceKey)) end
end

-- Fills the panel as the item was last posted: price, starting bid, duration and quantity.
local function LikeLastTime()
    local last = cur and cur.last
    if not last then return end
    priceTouched, bidTouched = true, true
    if last.d and last.d >= 1 and last.d <= 3 then
        duration = last.d
        Se.durations:Choose(duration)
        if Profile().saveDuration then Profile().duration = duration end
    end
    Se.quantity:SetText(min(last.q or 1, cur.max or 1))
    if BidShown() then Se.bid:SetValue(last.b or 0) end
    Se.price:SetValue(last.p or 0)
    FillSummary()
end

-- Puts the item being posted on Sell Clutter's Always sell list: a vendor pays more for it than the auction would.
local function AlwaysSell()
    local clutter = cur and Clutter()
    if not clutter then return end
    clutter:AddToList("sell", cur.itemID)
    K.Toast("Added to your Always sell list")
    FillSummary()
end

-- The Price rules menu: "Never post below" (the price in the box, a typed one, or none), "Keep on sale", the item's
-- rules, and filling the panel as the item was last posted. Each entry says what's set now.
function build.RulesMenu(owner)
    local item = cur
    if not item then return end
    K.Menu(owner, function(root)
        local key = item.priceKey
        local least = Saved("floors", key)
        local floorMenu = root:CreateButton(least and ("Never post below: " .. K.Money(least)) or "Never post below")
        local price = Se.price:GetValue()
        if price > 0 then
            floorMenu:CreateButton("Set to " .. K.Money(price), function()
                Save("floors", key, price)
                RuleChanged(key)
            end)
        end
        floorMenu:CreateButton("Type a price", function() AskFloor(item) end)
        if least then
            floorMenu:CreateButton("Clear", function()
                Save("floors", key, nil)
                RuleChanged(key)
            end)
        end
        local keep = Saved("keepOnSale", key)
        root:CreateButton(keep and ("Keep " .. keep .. " on sale") or "Keep on sale", function() AskKeep(item) end)
        root:CreateButton(item.ruleFrom and ("Rules (group " .. item.ruleFrom .. ")") or "Rules",
            function() S.Rules.EditItem(item) end)
        if root.CreateDivider then root:CreateDivider() end
        local last = item.last
        local like = root:CreateButton(last and ("Like last time: " .. LastPostWords(last)) or "Like last time",
            function() if cur == item then LikeLastTime() end end)
        if not last and like.SetEnabled then like:SetEnabled(false) end
    end)
end

---------------------------------------------------------------------------
-- Posting
---------------------------------------------------------------------------
local function RememberPost(job)
    local g = Global()
    local key = tostring(job.priceKey)
    local history = g.posting[key]
    if not history then history = {}; g.posting[key] = history end
    table.insert(history, 1, { price = job.price, quantity = job.quantity, bid = job.bid ~= 0 and job.bid or nil, time = time() })
    local limit = Profile().historyLength
    while #history > limit do history[#history] = nil end
    if job.price > 0 then S.Prices.RecordPosted(job.priceKey, job.price) end
    -- For "Like last time", and the tooltip's "You posted at".
    Save("lastPost", job.priceKey, { p = job.price > 0 and job.price or nil, b = job.bid ~= 0 and job.bid or nil,
        d = job.duration, q = job.quantity, t = time() })
    S.Tooltip.Forget()
end

local function SayPosted(job)
    if not Profile().postChat then return end
    local text = "Posted " .. (job.link or "") .. " x" .. job.quantity
    if job.price > 0 then
        text = text .. ": " .. ns.Money(job.price)
        if job.quantity > 1 then text = text .. " each, " .. ns.Money(job.price * job.quantity) .. " in all" end
    end
    HST:Print(text)
end

-- Every way a post ends. A failed one leaves its item as it was before Post.
local function EndPost(job, failed)
    if post ~= job then return end
    post = nil
    if job.item ~= cur then Unlock(job.item) elseif failed then Lock() end
    Se.progressBar:SetProgress(nil)
    -- A batch took over while this was in flight: the hidden pane lets the item go rather than keeping it picked
    -- and locked, which would hide it from the batch and keep re-querying it.
    if Se.sellMode == "batch" then return Se.Clear() end
    if cur then FillSummary() end
end

-- A post the game stops answering doesn't leave the button off for good. Each word from the game gives it longer.
local function Watch(job)
    job.deadline = GetTime() + WAIT.post
    if job.watched then return end
    job.watched = true
    local function check()
        if post ~= job or job.state == "awaitingGamePopup" then job.watched = false; return end
        local left = job.deadline - GetTime()
        if left > 0 then return C_Timer.After(left, check) end
        EndPost(job, true)
    end
    C_Timer.After(WAIT.post, check)
end

local function Posting(job)
    job.state = "posting"
    Watch(job)
    Se.post:SetDisabled(true)
    Status("Posting.")
end

-- The game's popup closed. A yes has posted, and the game's sell frame let go of the post; a no posted nothing, and
-- no event says so.
local function PopupClosed()
    local job = post
    if not (job and job.state == "awaitingGamePopup" and job.popupShown) then return end
    local game = AuctionHouseFrame
    local sellFrame = game and (job.commodity and game.CommoditiesSellFrame or game.ItemSellFrame)
    if sellFrame and sellFrame.pendingPost then
        -- You said no, but the game keeps the post it was asking about: the next warning you say yes to confirms
        -- the materials pane first, so a batch post's yes would put this one up at the price you turned down.
        if sellFrame.ClearPost then sellFrame:ClearPost() end
        EndPost(job)
    else
        Posting(job)
    end
end

-- Takes the game's post warning down, and the post it was asking about with it. The game holds on to that post
-- otherwise, and the next warning you say yes to, for anything, would put it up at its old price.
function Se.DropWarning()
    StaticPopup_Hide("AUCTION_HOUSE_POST_WARNING")
    local game = AuctionHouseFrame
    local materials, items = game and game.CommoditiesSellFrame, game and game.ItemSellFrame
    if materials and materials.pendingPost then materials.pendingPost = nil end
    if items and items.pendingPost then items.pendingPost = nil end
end

local function WatchPopup()
    local game = AuctionHouseFrame
    if popupWatched or not (game and game.SetDialogOverlayShown) then return end
    popupWatched = true
    hooksecurefunc(game, "SetDialogOverlayShown", function(_, shown)
        if not post then return end
        if shown then post.popupShown = true else PopupClosed() end
    end)
end

local function DoPost()
    if not cur or Blocked() ~= nil then return end
    local quantity = Se.quantity:GetNumber()
    local price = Se.price:GetValue()
    local bid = Se.bid:IsShown() and Se.bid:GetValue() or 0
    local location = cur.location
    if not (location:IsValid() and C_Item.DoesItemExist(location)) then return Se.Refresh() end
    -- Bags can have changed since the item was picked: another item in its slot isn't posted at this one's price.
    local held = AH.GetItemKeyFromItem(location)
    if not held or N.KeyString(held) ~= cur.key then return Se.Refresh() end
    local deposit = Deposit()
    Unlock()
    local game = AuctionHouseFrame
    if Profile().saveDuration and not Se.ruleDuration then Profile().duration = duration end
    local job = { key = cur.key, item = cur, commodity = cur.commodity, at = Se.OrderIndex(), link = cur.link,
        priceKey = cur.priceKey, price = price, bid = bid, quantity = quantity, asked = quantity, name = cur.name,
        itemID = cur.itemID, deposit = deposit, duration = duration, upBefore = OnSale(cur.itemID), state = "posting" }
    -- Set first: the game's popup can show as the post is sent, and the watch on posts made outside this window
    -- (see SentOutside) leaves this one alone.
    post = job
    outside.sent = nil
    Watch(job)
    WatchPopup()
    local needsConfirm
    -- A warning from the game shows its own popup, which reads what's about to be posted from the game's sell frames.
    if cur.commodity then
        needsConfirm = AH.PostCommodity(location, duration, quantity, price)
        if needsConfirm and game and game.CommoditiesSellFrame then
            game.CommoditiesSellFrame:CachePendingPost(location, duration, quantity, price)
        end
    else
        local buyout = price > 0 and price or nil
        local start = bid > 0 and bid or nil
        needsConfirm = AH.PostItem(location, duration, quantity, start, buyout)
        if needsConfirm and game and game.ItemSellFrame then
            game.ItemSellFrame:CachePendingPost(location, duration, quantity, start, buyout)
        end
    end
    if post ~= job then return end
    if needsConfirm then
        job.state = "awaitingGamePopup"
        Lock()
        Se.post:SetDisabled(true)
        -- Unanswered for long, it's let go and the question goes with it.
        C_Timer.After(WAIT.popup, function()
            if not (post == job and job.state == "awaitingGamePopup") then return end
            EndPost(job)
            Se.DropWarning()
        end)
    else
        Posting(job)
    end
end

-- Why a price is low enough to ask about, and whether that's because a vendor pays more.
local function LowPriceReason(price, quantity)
    if not Profile().confirmLow or not cur then return nil end
    local vendor = select(11, C_Item.GetItemInfo(cur.link or cur.itemID))
    if vendor and vendor > 0 and vendor * quantity > math.floor(price * quantity * AH_CUT) then
        return "A vendor pays more than this after the 5% cut.", true
    end
    if thresholdUnit and price > 0 and price <= thresholdUnit then
        return "This is half or less of what's listed."
    end
end

local function Post()
    if Blocked() ~= nil then return end
    local quantity, price = Se.quantity:GetNumber(), Se.price:GetValue()
    -- Copper typed for gear goes, and the boxes show what's posted.
    if price > 0 and price ~= RoundForGame(price) then price = RoundForGame(price); Se.price:SetValue(price) end
    if Se.bid:IsShown() then
        local bid = Se.bid:GetValue()
        if bid > 0 and bid ~= RoundForGame(bid) then Se.bid:SetValue(RoundForGame(bid)) end
    end
    -- Rounding can make a bid and buyout that differed only in copper the same.
    if Blocked() ~= nil then return FillSummary() end
    -- With no buyout, the starting bid is what's asked.
    local asked = price
    if asked <= 0 and Se.bid:IsShown() then asked = Se.bid:GetValue() end
    local reason, vendor = LowPriceReason(asked, quantity)
    if reason then
        -- The keys still pick another item while the question is up, and a box may still take typing: yes posts only
        -- what was asked about.
        local key = cur.key
        local bid = Se.bid:IsShown() and Se.bid:GetValue() or 0
        -- With a vendor paying more, the item can go on Sell Clutter's Always sell list instead.
        local offer = vendor and CanAlwaysSell(cur.itemID)
        K.Dialog({ title = "Post at " .. K.Money(asked) .. "?", text = reason, confirm = "Post", onConfirm = function()
            if cur and cur.key == key and Se.price:GetValue() == price and Se.quantity:GetNumber() == quantity
                and (Se.bid:IsShown() and Se.bid:GetValue() or 0) == bid then DoPost() end
        end, extra = offer and "Add to Always sell" or nil, onExtra = function()
            K.CloseDialog()
            if cur and cur.key == key then AlwaysSell() end
        end })
    else
        DoPost()
    end
end

function Se.OrderIndex()
    if not cur then return nil end
    SyncOrder()
    for i, item in ipairs(order) do if item.key == cur.key then return i end end
end

-- "Posting 3 of 12": how far through the items left to post you are, counting the posts made since the tab showed.
function Se.PaintQueue()
    local at = Se.OrderIndex()
    local total = at and (done + #order - at + 1) or 0
    if total < 2 then
        Se.queue:Hide()
        return Se.queueBar:SetProgress(nil)
    end
    Se.queue.label:SetText("Posting " .. (done + 1) .. " of " .. total)
    Se.queue:Show()
    Se.queueBar:SetProgress(done / total)
end

local function Step(direction)
    SyncOrder()
    if #order == 0 then return end
    local at = Se.OrderIndex() or (direction > 0 and 0 or 1)
    local nextItem = order[at + direction]
    if nextItem then Se.Select(nextItem) else Se.Clear() end
end

-- The post landed. Rescan the bags and move on.
-- stopped: the game gave up partway, and only what it said it created counts.
local function PostLanded(stopped)
    local job = post
    if job and job.state ~= "awaitingGamePopup" then EndPost(job) else job = nil end
    Se.progressBar:SetProgress(nil)
    if job then
        if stopped then job.quantity = job.created or 0 end
        if job.quantity > 0 then
            -- Before the bags are read again: what's on sale now marks the item, and counts for "Keep on sale".
            if job.itemID then upNow[job.itemID], upNow.at = (job.upBefore or 0) + job.quantity, GetServerTime() end
            done = done + 1
        end
    end
    if Se.sellMode == "batch" then Se.Clear() else Se.Refresh() end
    if not job then return end
    if job.quantity > 0 then
        RememberPost(job)
        SayPosted(job)
        K.Toast("Posted " .. job.quantity .. " " .. (job.name or ""))
        -- The deposit is the whole post's: a post the game stopped partway paid for what it made.
        local deposit = job.deposit and math.floor(job.deposit * job.quantity / math.max(job.asked, 1)) or nil
        S.History.AddPosted(job.name, job.itemID, job.quantity, deposit)
    end
    Status(stopped and "Posting stopped." or "Posted.")
    -- Switched to a batch while this post was on its way: the single pane stops here rather than picking the next
    -- item, which would lock that item out of the batch and take the live search back from Post Scan.
    if Se.sellMode == "batch" then return end
    -- Another item picked while this posted stays picked.
    if cur and cur.key ~= job.key then return end
    local p = Profile()
    SyncOrder()
    if p.autoNext then
        -- Part of a stack posted leaves it in the same place, and the next item is the one after it.
        local at = job.at or 1
        if order[at] and order[at].key == job.key then at = at + 1 end
        local nextItem = order[at]
        if nextItem then Se.Select(nextItem) else Se.Clear() end
    elseif p.reselect and Se.byKey[job.key] and not Se.byKey[job.key].damaged then
        Se.Select(Se.byKey[job.key])
    else
        Se.Clear()
    end
end

---------------------------------------------------------------------------
-- Posts made outside this window: in the game's own auction window, or by another addon. Each is noted as it's sent
-- and recorded when the game says an auction was made, as this window's are: in your history, in the item's "Your
-- history", and as its last post.
---------------------------------------------------------------------------
-- price: the buyout, or a material's price each.
local function SentOutside(location, length, quantity, price, bid, commodity)
    -- This window's own post is set before it's sent (see DoPost), and so is Post Scan's: a batch's posts are its own
    -- to record, and writing them here as well would put every one in the history twice.
    if post or not outside.on then return end
    if S.PostScan.IsPosting() then return end
    if IsSecret(quantity) or IsSecret(price) or IsSecret(bid) or type(quantity) ~= "number" then return end
    if type(location) ~= "table" or not location.IsValid or not location:IsValid() or not C_Item.DoesItemExist(location) then
        return
    end
    local itemID, link = C_Item.GetItemID(location), C_Item.GetItemLink(location)
    if not itemID then return end
    local deposit
    if commodity then
        deposit = AH.CalculateCommodityDeposit(itemID, length, quantity)
    else
        deposit = AH.CalculateItemDeposit(location, length, quantity)
    end
    outside.sent = { name = C_Item.GetItemName(location) or (link or ""):match("%[(.-)%]") or "", itemID = itemID,
        priceKey = (link and S.Prices.KeyForLink(link)) or itemID, price = type(price) == "number" and price or 0,
        bid = type(bid) == "number" and bid or 0, quantity = quantity, duration = length, deposit = deposit,
        upBefore = OnSale(itemID), at = GetTime() }
end

N.On("AUCTION_HOUSE_AUCTION_CREATED", function()
    local sent = outside.sent
    if not sent or post then return end
    outside.sent = nil
    -- One the game asked about and you turned down made nothing: what's created much later isn't it.
    if GetTime() - sent.at > WAIT.outside then return end
    upNow[sent.itemID], upNow.at = sent.upBefore + sent.quantity, GetServerTime()
    RememberPost(sent)
    S.History.AddPosted(sent.name, sent.itemID, sent.quantity, sent.deposit)
end)

S.WhenOn(function()
    outside.on = true
    if outside.hooked or not (AH and AH.PostItem and AH.PostCommodity) then return end
    outside.hooked = true
    local function item(location, length, quantity, bid, buyout) SentOutside(location, length, quantity, buyout, bid, false) end
    local function commodity(location, length, quantity, price) SentOutside(location, length, quantity, price, nil, true) end
    hooksecurefunc(AH, "PostItem", item)
    hooksecurefunc(AH, "PostCommodity", commodity)
    -- A yes to the game's own warning posts through these.
    if AH.ConfirmPostItem then hooksecurefunc(AH, "ConfirmPostItem", item) end
    if AH.ConfirmPostCommodity then hooksecurefunc(AH, "ConfirmPostCommodity", commodity) end
end)
S.WhenOff(function() outside.on, outside.sent = false, nil end)

---------------------------------------------------------------------------
-- Rows in Current Prices: clicks price from them, a right-click opens their menu, and shortcuts cancel or buy
---------------------------------------------------------------------------
-- Asked as Shopping asks: with what the price went up by, and the quantity typed when "Type the quantity to confirm
-- buying materials" is on.
function auction.BuyPrice(job, unit, total)
    if job.total == total then return end
    -- A price that moves while the question is up changes the question: confirming buys at the newest price.
    job.total = total
    local text = K.Money(unit) .. " each"
    if job.expected and total > job.expected then
        text = text .. "\nThe price went up by " .. K.Money(total - job.expected) .. "."
    end
    local must = Profile().confirmQuantity
    K.Dialog({ title = "Buy " .. job.quantity .. " for " .. K.Money(total) .. "?", text = text, confirm = "Buy",
        confirmDisabled = must, input = must and true or nil, inputNumeric = must, replaces = job.asked,
        onInput = must and function(value, dialog) dialog.ok:SetDisabled(tonumber(value) ~= job.quantity) end or nil,
        onConfirm = function() N.ConfirmPurchase(job) end,
        onCancel = function() N.CancelPurchase(job) end })
    job.asked = true
end

function auction.BuyGone(job)
    if job.asked then K.CloseDialog() end
end

function auction.Buy(e)
    if e.isCommodity then
        -- One at a time: the game's answer doesn't say which quantity it prices.
        local job = N.StartPurchase(e.itemID, e.quantity, auction.BuyPrice, auction.BuyGone)
        if job then job.expected = e.price and e.price * e.quantity or nil end
        return
    end
    if not e.price or e.price <= 0 then return end
    K.Dialog({ title = "Buy " .. (e.link or cur and cur.name or "") .. "?", text = K.Money(e.price), confirm = "Buy",
        confirmDisabled = e.price > GetMoney(), onConfirm = function() N.PlaceBid(e.auctionID, e.price) end })
end

function auction.Cancel(e)
    if not AH.CanCancelAuction(e.auctionID) then return Status("You can't cancel that auction.") end
    local cost = AH.GetCancelCost(e.auctionID)
    if cost and cost > GetMoney() then return Status("Not enough money to cancel.") end
    local name = cur and cur.name
    K.Dialog({ title = "Cancel your auction?", text = (cost and cost > 0) and ("It costs " .. K.Money(cost) .. " to cancel.") or nil,
        confirm = "Cancel auction", cancel = "Keep it", onConfirm = function()
            if N.Cancel(e.auctionID) then S.History.CancelSent(e.auctionID, name, e.itemID, e.quantity, cost) end
        end })
end

-- A price put in the box as if typed, so the listing arriving later leaves it alone. item: the one it was meant for,
-- when another may have been picked since.
local function UsePrice(price, item)
    if not cur or (item and item ~= cur) or not price or price <= 0 then return end
    priceTouched = true
    SetPrice(price)
end

-- A right-click on a row: its price for yours, and buying or cancelling it, over what every item's menu has.
function auction.Menu(row, e)
    local item = cur
    if not item then return end
    local priced = e.price ~= nil and e.price > 0
    K.ItemMenu(row, { name = item.name, key = item.priceKey, link = e.link or item.link, itemKey = item.itemKey,
        itemID = item.itemID }, function(root)
        if priced then
            if not e.owned then
                root:CreateButton("Undercut this price", function() UsePrice(Undercut(e.price), item) end)
            end
            root:CreateButton("Match this price", function() UsePrice(RoundForGame(e.price), item) end)
        end
        if e.owned then
            root:CreateButton("Cancel auction", function() auction.Cancel(e) end)
        elseif priced then
            root:CreateButton(e.isCommodity and ("Buy " .. (e.quantity or 1)) or "Buy", function() auction.Buy(e) end)
        end
    end)
end

function auction.Click(e, button, row)
    if button == "LeftButton" then
        if e.link and IsModifiedClick() and HandleModifiedItemClick(e.link) then return end
        return UsePrice(PriceFromRow(e))
    end
    -- The shortcuts first: Alt-right-click buys, and a right-click on your own auction cancels it.
    if IsAltKeyDown() then
        if Profile().buyClick and not e.owned then return auction.Buy(e) end
    elseif e.owned and Profile().cancelClick then
        return auction.Cancel(e)
    end
    auction.Menu(row, e)
end

---------------------------------------------------------------------------
-- Keys
---------------------------------------------------------------------------
function Se.BindKeys()
    if not Se.keyOwner or InCombatLockdown() then return end
    ClearOverrideBindings(Se.keyOwner)
    if not (Se.frame and Se.frame:IsVisible()) then return end
    if Se.sellMode == "batch" then return S.PostScan.BindKeys() end
    local p = Profile()
    if cur then
        if p.keyPost ~= "" then SetOverrideBinding(Se.keyOwner, true, p.keyPost, "CLICK HSTSuperAHPost:LeftButton") end
        if p.keySkip ~= "" then SetOverrideBinding(Se.keyOwner, true, p.keySkip, "CLICK HSTSuperAHSkip:LeftButton") end
    end
    if p.keyPrev ~= "" then SetOverrideBinding(Se.keyOwner, true, p.keyPrev, "CLICK HSTSuperAHPrev:LeftButton") end
    Se.post:SetKey(p.keyPost)
    Se.skip:SetKey(p.keySkip)
    Se.prev:SetKey(p.keyPrev)
end

-- Also called by the window when the interface is hidden with this tab open.
function Se.UnbindKeys()
    if Se.keyOwner and not InCombatLockdown() then ClearOverrideBindings(Se.keyOwner) end
    S.PostScan.UnbindKeys()
end
local UnbindKeys = Se.UnbindKeys

---------------------------------------------------------------------------
-- Bag shortcut
---------------------------------------------------------------------------
function Se.InstallBagShortcut()
    if Se.shortcut then return end
    Se.shortcut = true
    hooksecurefunc("HandleModifiedItemClick", function(link, location)
        if S.Window.mode ~= "liveOurs" then return end
        local mode = Profile().bagSelect
        local pressed = (mode == "alt" and IsAltKeyDown()) or (mode == "shift" and IsShiftKeyDown())
            or (mode == "ctrl" and IsControlKeyDown())
        if not pressed or not location or not location.IsBagAndSlot or not location:IsBagAndSlot() then return end
        S.Window.Select("selling")
        Se.SelectLocation(location)
    end)
end

---------------------------------------------------------------------------
-- The tab
---------------------------------------------------------------------------
function build.PricePane(parent, id, columns, spec)
    spec = spec or {}
    spec.id, spec.columns = id, columns
    spec.rowHeight = spec.rowHeight or 24
    return K.Table(parent, spec)
end

function build.CurrentColumns()
    return {
        { key = "price", title = "Price", fill = 1.2, justify = "RIGHT", money = function(e)
            return (e.price and e.price > 0) and e.price or "None"
        end },
        { key = "bid", title = "Bid", fill = 1, justify = "RIGHT", sort = function(e) return e.bid or e.minBid or 0 end,
          money = function(e) return e.bid or e.minBid end },
        { key = "quantity", title = "Qty", width = 58, justify = "RIGHT",
          text = function(e) return FormatLargeNumber(e.quantity or 0) end },
        { key = "level", title = "iLvl", width = 56, justify = "RIGHT" },
        { key = "seconds", title = "Time left", width = 70, justify = "RIGHT", sort = function(e) return e.seconds or e.band or 0 end,
          text = function(e) return e.seconds and K.Time(e.seconds) or K.Band(e.band) end },
        { key = "owned", title = "Yours", width = 58, justify = "CENTER", sort = function(e) return e.owned and 1 or 0 end,
          text = function(e) return e.owned and (e.ownedCount or "Yes") or "" end },
    }
end

function build.YoursColumns()
    return {
        { key = "time", title = "Date", width = 110, text = function(e) return date("%b %d %H:%M", e.time) end },
        { key = "price", title = "Price", fill = 1, justify = "RIGHT", money = function(e) return e.price end },
        { key = "quantity", title = "Qty", width = 58, justify = "RIGHT" },
    }
end

-- The price history's chart sits over its table while the pane is tall enough for both. It's made the first time the
-- pane shows with that room.
local function FitHistory()
    local pane = Se.historyPane
    local room = (pane:GetHeight() or 0) >= SIZE.chartRoom
    local chart = Se.chart
    if room and not chart and pane:IsShown() then
        chart = K.Chart(pane, {
            series = {
                { key = "available", kind = "bars", axis = "right", name = "On sale", format = FormatLargeNumber,
                  color = K.Faded(P.accent, 0.28) },
                { lo = "low", hi = "high", kind = "band", name = "Ask range", color = P.accent, alpha = 0.14 },
                { key = "typical", kind = "line", name = "Typical", color = P.accent, thick = 1.6 },
                { key = "low", kind = "line", name = "Lowest", color = K.GAIN, thick = 1.2 },
            },
            label = function(point)
                local ago = S.Prices.Today() - point.day
                if ago <= 0 then return "Today" end
                return ago .. K.Plural(ago, " day ago", " days ago")
            end,
            empty = "No saved prices yet",
        })
        chart:SetPoint("TOPLEFT")
        chart:SetPoint("TOPRIGHT")
        chart:SetHeight(SIZE.chart)
        chart:SetData(Se.days)
        Se.chart = chart
    end
    local shown = room and chart ~= nil
    if shown == Se.chartShown then return end
    Se.chartShown = shown
    if chart then chart:SetShown(shown) end
    Se.history:SetPoint("TOPLEFT", 0, shown and -(SIZE.chart + 6) or 0)
end

local function ShowPane(key)
    Se.pane = key
    local split = Profile().splitPanels
    Se.current:SetShown(split or key == "current")
    Se.historyPane:SetShown(key == "history" or (split and key ~= "yours"))
    Se.yours:SetShown(key == "yours")
    FitHistory()
end

-- The widest the bag items go: half the tab as the list, less as icons, and always leaving the sale its room.
local function ListWidest()
    local frameW = Se.frame and Se.frame:GetWidth() or 0
    if frameW <= 0 then return SIZE.listWidest end
    local most = Profile().sellView == "list" and floor(frameW / 2) or SIZE.listWidest
    return max(SIZE.listLeast, min(most, floor(frameW - SIZE.saleRoom)))
end

-- Respects the user's K.Splitter width, clamped when the window is narrow.
local function FitList()
    local width = Se.splitter and Se.splitter.GetWidthValue() or SIZE.list
    if width == Se.listWidth then return end
    Se.listWidth = width
    Se.listPanel:SetWidth(width)
end

function Se.Apply()
    if not Se.quantity then return end
    local p = Profile()
    local split = p.splitPanels
    local body = Se.paneBody
    local current, history, yours = Se.current, Se.historyPane, Se.yours
    current:ClearAllPoints()
    history:ClearAllPoints()
    yours:ClearAllPoints()
    if split then
        current:SetPoint("TOPLEFT", body, "TOPLEFT")
        current:SetPoint("BOTTOMRIGHT", body, "BOTTOM", -5, 0)
        history:SetPoint("TOPLEFT", body, "TOP", 5, 0)
        history:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT")
        yours:SetPoint("TOPLEFT", body, "TOP", 5, 0)
        yours:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT")
    else
        current:SetAllPoints(body)
        history:SetAllPoints(body)
        yours:SetAllPoints(body)
    end
    if split and Se.pane == "current" then Se.pane = "history"; Se.paneTabs:Choose("history") end
    ShowPane(Se.pane or "current")
    -- The bag items as icons, or as the list by value, which is built the first time it's chosen.
    local byValue = p.sellView == "list"
    if byValue and not Se.bagTable then build.BagTable() end
    Se.views:Choose(byValue and "list" or "grid")
    Se.listArea:SetShown(not byValue)
    if Se.bagTable then Se.bagTable:SetShown(byValue) end
    FitList()
    Se.listPanel:SetShown(p.showBag)
    if Se.splitter then Se.splitter:SetShown(p.showBag) end
    Se.mainPanel:ClearAllPoints()
    if p.showBag then
        Se.mainPanel:SetPoint("TOPLEFT", Se.listPanel, "TOPRIGHT", 16, -16)
    else
        Se.mainPanel:SetPoint("TOPLEFT", Se.singlePane, "TOPLEFT", 16, -16)
    end
    Se.mainPanel:SetPoint("BOTTOMRIGHT", Se.singlePane, "BOTTOMRIGHT", -16, 16)
    if cur then
        paint.BidRow()
        -- A setting for the suggested price may have changed: it's worked out again from the auctions already here.
        if listing then FillListing(listing, cur.commodity, listingFinal) else FillSummary() end
    end
    Se.BindKeys()
    -- The list again from the bags last read: "Show favorites you have none of" may have changed.
    if Se.items then Se.sections = BuildSections(Se.items) end
    Se.Layout()
end

-- The sales line: what it counts, and the last of each.
function tip.Stats(owner)
    local record = cur and StatsOf(cur)
    if not record then return end
    local t, c = GameTooltip, P.body
    t:SetOwner(owner, "ANCHOR_RIGHT")
    t:SetText(cur.name or "", 1, 1, 1)
    t:AddDoubleLine("Auctions sold", record.sold, c[1], c[2], c[3], 1, 1, 1)
    if record.soldQuantity > record.sold then t:AddDoubleLine("Items sold", record.soldQuantity, c[1], c[2], c[3], 1, 1, 1) end
    t:AddDoubleLine("Auctions expired", record.expired, c[1], c[2], c[3], 1, 1, 1)
    if record.lastTime then
        local sale = Ago(record.lastTime)
        if record.lastGold and record.lastGold > 0 then
            sale = (record.lastQuantity or 1) .. " for " .. K.Money(record.lastGold) .. ", " .. sale
        end
        t:AddDoubleLine("Last sale", sale, c[1], c[2], c[3], 1, 1, 1)
    end
    if record.expiredAt then t:AddDoubleLine("Last expired", Ago(record.expiredAt), c[1], c[2], c[3], 1, 1, 1) end
    t:Show()
end

-- The price's context in full: yours against the cheapest auction, the usual price and the saved days' range, how
-- the saved price stands against the usual one, what a vendor pays and your minimum.
function tip.Price(owner)
    if not cur then return end
    local t, c = GameTooltip, P.body
    t:SetOwner(owner, "ANCHOR_RIGHT")
    t:SetText("Price each", 1, 1, 1)
    local price = Se.price:GetValue()
    if price > 0 then t:AddDoubleLine("Yours", K.Money(price), c[1], c[2], c[3], 1, 1, 1) end
    if hint.low then t:AddDoubleLine("Lowest auction", K.Money(hint.low), c[1], c[2], c[3], 1, 1, 1) end
    if cur.usual then t:AddDoubleLine("Usual", K.Money(cur.usual), c[1], c[2], c[3], 1, 1, 1) end
    if cur.rangeLow then
        t:AddDoubleLine("Saved days", K.Money(cur.rangeLow) .. " to " .. K.Money(cur.rangeHigh), c[1], c[2], c[3], 1, 1, 1)
    end
    local change = S.Prices.Change(cur.priceKey)
    if change then t:AddDoubleLine("Saved price vs usual", K.Percent(change), c[1], c[2], c[3], 1, 1, 1) end
    if cur.vendor and cur.vendor > 0 then
        t:AddDoubleLine("A vendor pays", K.Money(cur.vendor), c[1], c[2], c[3], 1, 1, 1)
    end
    local least = Least()
    if least then
        t:AddDoubleLine(cur.floorIsRule and "Minimum" or "Never post below", K.Money(least), c[1], c[2], c[3], 1, 1, 1)
    end
    c = P.muted
    if owner == Se.info then t:AddLine("Click for how this price was worked out.", c[1], c[2], c[3], true) end
    t:Show()
end

-- Why a deposit can be 1c on something worth hundreds of gold.
function tip.Deposit(owner)
    if not (cur and Se.deposit.copper) then return end
    local t, c = GameTooltip, P.body
    t:SetOwner(owner, "ANCHOR_RIGHT")
    t:SetText("Deposit", 1, 1, 1)
    t:AddLine("Goes by what a vendor pays for the item, not by your price, and grows with the duration.", c[1], c[2], c[3], true)
    t:Show()
end

function tip.YouGet(owner)
    local total = cur and Se.price:GetValue() * Se.quantity:GetNumber() or 0
    if total <= 0 then return end
    local t, c = GameTooltip, P.body
    t:SetOwner(owner, "ANCHOR_RIGHT")
    t:SetText("You get", 1, 1, 1)
    t:AddDoubleLine("Total", K.Money(total), c[1], c[2], c[3], 1, 1, 1)
    t:AddDoubleLine("The auction house's 5% cut", "-" .. K.Money(total - floor(total * AH_CUT)), c[1], c[2], c[3], 1, 1, 1)
    t:AddLine("The deposit comes back with the sale. Unsold, it's lost.", c[1], c[2], c[3], true)
    t:Show()
end

-- "Posting 3 of 12": what's left after this one, and what it's worth at saved prices.
function tip.Queue(owner)
    local at = Se.OrderIndex()
    if not at then return end
    local t, c = GameTooltip, P.body
    t:SetOwner(owner, "ANCHOR_RIGHT")
    local left, worth, named = #order - at, 0, 0
    t:SetText(left > 0 and ("Left after this one: " .. left) or "The last one", 1, 1, 1)
    for i = at + 1, #order do
        local item = order[i]
        worth = worth + (item.value or 0)
        if named < 8 then
            named = named + 1
            t:AddDoubleLine(item.name or "", item.count or 1, c[1], c[2], c[3], 1, 1, 1)
        end
    end
    if left > named then t:AddLine("And " .. (left - named) .. " more", c[1], c[2], c[3]) end
    if worth > 0 then t:AddDoubleLine("At saved prices", K.Money(worth), c[1], c[2], c[3], 1, 1, 1) end
    t:Show()
end

-- The bag items: a resizable sidebar on the window's chrome color, with the filter and the Icons/List switch.
function build.List(frame)
    local list = CreateFrame("Frame", nil, frame)
    list:SetPoint("TOPLEFT", 0, 0)
    list:SetPoint("BOTTOMLEFT", 0, 0)
    K.Surface(list, P.chrome)
    local rightLine = K.Hairline(list, true)
    rightLine:SetPoint("TOPRIGHT", 0, 0)
    rightLine:SetPoint("BOTTOMRIGHT", 0, 0)

    -- Icons and the list each keep a width of their own.
    local function byValue() return Profile().sellView == "list" end
    local splitter = K.Splitter(frame, function() return byValue() and "sellingList" or "sellingBags" end,
        function() return byValue() and SIZE.byValue or SIZE.list end, SIZE.listLeast, ListWidest, function(w)
        Se.listWidth = w
        list:SetWidth(w)
        if Se.bagTable and Se.bagTable:IsShown() then Se.bagTable:Layout() end
        Se.Layout()
    end)
    -- Centered on the list's edge line, so its hover line lands on that same pixel.
    splitter:SetPoint("TOP", rightLine, "TOP")
    splitter:SetPoint("BOTTOM", rightLine, "BOTTOM")
    splitter:SetFrameLevel(list:GetFrameLevel() + 4)
    Se.splitter = splitter

    local initW = splitter.GetWidthValue()
    list:SetWidth(initW)
    Se.listPanel, Se.listWidth = list, initW
    list:SetScript("OnEvent", bags.Arrived)

    Se.filter = K.Input(list, { placeholder = "Filter bags...", clear = true, onChange = Refilter })
    Se.filter:SetPoint("TOPLEFT", 10, -10)
    Se.filter:SetPoint("TOPRIGHT", -10, -10)

    Se.views = K.Pills(list, { { "grid", "Icons" }, { "list", "List" } }, function(key)
        Profile().sellView = key
        Se.Apply()
    end, K.CONTROL_H, true)
    Se.views:SetPoint("TOPLEFT", Se.filter, "BOTTOMLEFT", 0, -8)
    Se.views:SetPoint("TOPRIGHT", Se.filter, "BOTTOMRIGHT", 0, -8)

    local listSep = K.Hairline(list)
    listSep:SetPoint("TOPLEFT", 0, -82)
    listSep:SetPoint("TOPRIGHT", 0, -82)

    local area = W.ScrollArea(list)
    area:SetPoint("TOPLEFT", 8, -SIZE.listTop)
    area:SetPoint("BOTTOMRIGHT", -10, 8)
    area.child:SetWidth(initW - 18)
    local sized = area:GetScript("OnSizeChanged")
    area:SetScript("OnSizeChanged", function(self, ...)
        if sized then sized(self, ...) end
        Se.Layout()
    end)
    Se.listArea = area
end

-- The price's info mark: pointed at, the price's context in full (tip.Price); clicked, how the price was worked out.
function build.Info(parent)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(16, 16)
    b.ring = W.Ring(b, 14, P.muted)
    b.ring:SetPoint("CENTER")
    b.glyph = K.Text(b, "micro", P.muted, "CENTER")
    b.glyph:SetPoint("CENTER")
    b.glyph:SetText("i")
    b:SetScript("OnEnter", function(self)
        W.Paint(self.ring, P.bright)
        W.Paint(self.glyph, P.bright)
        tip.Price(self)
    end)
    b:SetScript("OnLeave", function(self)
        W.Paint(self.ring, P.muted)
        W.Paint(self.glyph, P.muted)
        K.HideItemTip()
    end)
    b:SetScript("OnClick", function(self)
        if not cur then return end
        local book = listing and S.Prices.AnalyzeBook(listing, S.Prices.Metrics(cur.priceKey), Deposit() or 0)
        K.ShowProvenance(self, cur.priceKey, cur.name, {
            price = Se.price:GetValue(),
            source = cur.ruleFrom and ("Group: " .. cur.ruleFrom) or (cur.rule and "Item rule") or "Auctions on sale now",
            book = book,
            reason = hint.rule or hint.stop
                or (hint.bait and ("Skipped " .. hint.bait .. " priced far under the rest") or "Priced from the lowest auctions"),
        })
    end)
    return b
end

-- Where the item sits in the items left to post ("Posting 3 of 12" over a line of how far you are), with Previous and
-- Skip beside it, at the right of the item's line. The two buttons stay while no item is picked: Previous goes back
-- to the last one.
function build.Queue(form, sale)
    local skip = K.Button(sale, "Skip", nil, "HSTSuperAHSkip")
    skip:Fit(60)
    skip:SetPoint("TOPRIGHT", -16, -24)
    skip:SetScript("OnClick", function() Step(1) end)
    skip.tipText = "Leaves this item for now and picks the next."
    local prev = K.Button(sale, "Previous", nil, "HSTSuperAHPrev")
    prev:Fit(60)
    prev:SetPoint("RIGHT", skip, "LEFT", -6, 0)
    prev:SetScript("OnClick", function() Step(-1) end)
    prev.tipText = "Picks the item before this one."
    Se.skip, Se.prev = skip, prev
    local queue = CreateFrame("Frame", nil, form)
    queue:SetSize(SIZE.queue, K.CONTROL_H)
    queue:SetPoint("RIGHT", prev, "LEFT", -12, 0)
    queue:EnableMouse(true)
    queue.label = K.Text(queue, "note", P.muted, "RIGHT")
    queue.label:SetPoint("TOPRIGHT", 0, -4)
    local track = K.Hairline(queue)
    track:SetPoint("BOTTOMLEFT", 0, 6)
    track:SetPoint("BOTTOMRIGHT", 0, 6)
    Se.queueBar = K.Progress(queue)
    Se.queueBar:SetPoint("BOTTOMLEFT", 0, 5)
    Se.queueBar:SetPoint("BOTTOMRIGHT", 0, 5)
    queue:SetScript("OnEnter", tip.Queue)
    queue:SetScript("OnLeave", K.HideItemTip)
    queue:Hide()
    Se.queue = queue
end

-- The item's line: its name, and under it its level, how many you have and your sales of it.
function build.Item(form, slotFrame)
    Se.name = K.Text(form, "title", P.bright)
    Se.name:SetPoint("TOPLEFT", slotFrame, "TOPRIGHT", 12, -4)
    Se.name:SetPoint("RIGHT", Se.prev, "LEFT", -(SIZE.queue + 24), 0)
    Se.name:SetWordWrap(false)
    Se.level = K.Text(form, "note", P.muted)
    Se.level:SetPoint("TOPLEFT", Se.name, "BOTTOMLEFT", 0, -6)
    -- Sold against expired, from your history.
    local sales = CreateFrame("Frame", nil, form)
    sales:SetSize(60, 14)
    sales:SetPoint("LEFT", Se.level, "RIGHT", 16, 0)
    sales:EnableMouse(true)
    sales.label = K.Text(sales, "note", P.muted)
    sales.label:SetPoint("LEFT")
    sales:SetScript("OnEnter", tip.Stats)
    sales:SetScript("OnLeave", K.HideItemTip)
    sales:Hide()
    Se.stats = sales
end

-- Under the item's line, read left to right: the price with what it's measured against and a notice of anything wrong
-- with it, then how many, on the left; how long, what the post comes to, and Post on the right.
function build.Inputs(form)
    local top = -SIZE.formTop
    local rule = K.Hairline(form)
    rule:SetPoint("TOPLEFT", 16, top + 12)
    rule:SetPoint("TOPRIGHT", -16, top + 12)
    local rail = CreateFrame("Frame", nil, form)
    rail:SetPoint("TOPRIGHT", -16, top)
    rail:SetPoint("BOTTOMRIGHT", -16, 16)
    rail:SetWidth(SIZE.rail)
    local railLine = K.Hairline(form, true)
    railLine:SetPoint("TOPRIGHT", rail, "TOPLEFT", -16, 0)
    railLine:SetPoint("BOTTOMRIGHT", rail, "BOTTOMLEFT", -16, 0)
    local col = CreateFrame("Frame", nil, form)
    col:SetPoint("TOPLEFT", 16, top)
    col:SetPoint("BOTTOMRIGHT", railLine, "BOTTOMLEFT", -16, 0)
    col:SetScript("OnSizeChanged", paint.BidRow)
    Se.priceColumn = col
    local function label(parent, text, x, y)
        local l = K.Text(parent, "micro", P.muted)
        l:SetPoint("TOPLEFT", x, y)
        l:SetText(text)
        return l
    end
    local function enter() Post() end

    -- The price: its label with the info mark and how far it is from the usual price, and the Price rules menu.
    local priceLabel = label(col, "Price each", 0, -2)
    Se.info = build.Info(col)
    Se.info:SetPoint("LEFT", priceLabel, "RIGHT", 6, 0)
    local rules = K.Button(col, "Price rules", "ghost")
    K.ButtonFont(rules, "note")
    rules:SetHeight(22)
    rules:Fit(60, 36)
    rules:SetPoint("RIGHT", col, "TOPRIGHT", 0, -7)
    rules.chevron = W.Chevron(rules, 10, P.muted)
    rules.chevron:Point("DOWN")
    rules.chevron:SetPoint("RIGHT", -10, 0)
    rules.tipTitle = "Price rules"
    rules:SetScript("OnClick", build.RulesMenu)
    Se.rulesButton = rules
    Se.delta = K.Text(col, "note", P.muted)
    Se.delta:SetPoint("LEFT", Se.info, "RIGHT", 8, 0)
    Se.delta:SetPoint("RIGHT", rules, "LEFT", -8, 0)
    Se.delta:SetWordWrap(false)
    Se.price = K.MoneyInput(col, function(copper)
        priceTouched = true
        SetPrice(copper, true)
    end, enter)
    Se.price:SetPoint("TOPLEFT", 0, -20)
    Se.bidLabel = label(col, "Starting bid", 184, -2)
    Se.bid = K.MoneyInput(col, function()
        bidTouched = true
        FillSummary()
    end, enter)
    Se.bid:SetPoint("TOPLEFT", 184, -20)
    Se.bid:Hide()
    Se.bidLabel:Hide()

    -- What the price is measured against (paint.Context), pointed at for all of it.
    local line = CreateFrame("Frame", nil, col)
    line:SetPoint("TOPLEFT", 0, -58)
    line:SetPoint("TOPRIGHT", 0, -58)
    line.y, line.wide = -58, true
    line:SetHeight(14)
    line:EnableMouse(true)
    line:SetScript("OnEnter", tip.Price)
    line:SetScript("OnLeave", K.HideItemTip)
    line:SetScript("OnSizeChanged", paint.ContextFit)
    Se.contextLine = line
    local function part()
        local t = K.Text(line, "note", P.text)
        t:SetWordWrap(false)
        t:Hide()
        return t
    end
    Se.lowText, Se.usualText = part(), part()
    Se.usualText.gap = 6
    Se.spark = K.Spark(line, 44, 14)
    Se.spark:Hide()
    Se.vendorText, Se.leastText = part(), part()
    Se.context = { Se.lowText, Se.usualText, Se.spark, Se.vendorText, Se.leastText }

    -- The notice (paint.Reason): a warning's mark, its words, and the one button that fixes it.
    local notice = CreateFrame("Frame", nil, col)
    notice:SetPoint("TOPLEFT", 0, -78)
    notice:SetPoint("TOPRIGHT", 0, -78)
    notice.y, notice.wide = -78, true
    notice:SetHeight(22)
    notice:SetScript("OnSizeChanged", paint.NoticeFit)
    Se.notice = notice
    local mark = W.Fill(notice, P.warning, "ARTWORK")
    mark:SetSize(2, 14)
    mark:SetPoint("LEFT")
    mark:Hide()
    Se.noticeMark = mark
    Se.reason = K.Text(notice, "note", P.muted)
    Se.reason:SetPoint("LEFT", 10, 0)
    Se.reason:SetWordWrap(false)
    local fix = K.Button(notice, "")
    K.ButtonFont(fix, "note")
    fix:SetHeight(22)
    fix:SetPoint("LEFT", Se.reason, "RIGHT", 8, 0)
    fix:SetScript("OnClick", function()
        if Se.fixKind == "vendor" then return AlwaysSell() end
        local least = Least()
        if Se.fixKind == "floor" and least then
            priceTouched = true
            SetPrice(least)
        end
    end)
    fix:Hide()
    Se.fix = fix

    local quantityLabel = label(col, "Quantity", 0, -116)
    quantityLabel.y = -116
    Se.quantity = K.Input(col, { numeric = true, width = 64, onChange = FillSummary, onEnter = enter })
    Se.quantity:SetPoint("TOPLEFT", 0, -132)
    Se.quantity.y = -132
    -- The rows under the price, moved down while the starting bid sits under it (paint.BidRow).
    Se.priceRows = { line, notice, quantityLabel, Se.quantity }
    Se.quantities = K.QuantityRow(col, { 1, 5, 10, 20, "Max" }, function(amount)
        if cur then
            Se.quantity:SetText(amount == "Max" and (cur.max or 1) or amount)
            FillSummary()
        end
    end)
    Se.quantities:SetPoint("LEFT", Se.quantity, "RIGHT", 8, 0)
    Se.quantities:SetMost(0)

    -- How long, then what the post comes to: the deposit and the cut, and what a sale leaves you.
    label(rail, "Duration", 0, -2)
    -- Short labels ("2H", "8H", "24H") that always fit the rail; the game's own name is on each pill's tooltip.
    local names = S.DurationNames()
    local SHORT = { "2H", "8H", "24H" }
    Se.durations = K.Pills(rail, { { 1, SHORT[1] }, { 2, SHORT[2] }, { 3, SHORT[3] } }, function(key)
        duration, Se.ruleDuration = key, nil
        if Profile().saveDuration then Profile().duration = key end
        FillSummary()
    end, nil, true)
    Se.durations:SetPoint("TOPLEFT", 0, -20)
    Se.durations:SetPoint("TOPRIGHT", 0, -20)
    Se.durations:Choose(Profile().duration)
    local pills = Se.durations.buttons
    for i = 1, #pills do
        local b = pills[i]
        b.full = names[b.key]
        b:HookScript("OnEnter", function(self) W.ShowTooltip(self, self.full) end)
        b:HookScript("OnLeave", function(self) W.HideTooltip(self) end)
    end
    Se.deposit = K.Field(rail, "Deposit", SIZE.rail)
    Se.deposit:SetPoint("TOPLEFT", 0, -60)
    W.Paint(Se.deposit.value, P.text)
    Se.deposit:EnableMouse(true)
    Se.deposit:SetScript("OnEnter", tip.Deposit)
    Se.deposit:SetScript("OnLeave", K.HideItemTip)
    Se.total = K.Field(rail, "Auction house cut", SIZE.rail)
    Se.total:SetPoint("TOPLEFT", Se.deposit, "BOTTOMLEFT", 0, 0)
    W.Paint(Se.total.value, P.text)
    local sum = K.Hairline(rail)
    sum:SetPoint("TOPLEFT", Se.total, "BOTTOMLEFT", 0, -5)
    sum:SetPoint("TOPRIGHT", Se.total, "BOTTOMRIGHT", 0, -5)
    Se.youGet = K.Field(rail, "You get", SIZE.rail)
    Se.youGet:SetHeight(24)
    Se.youGet:SetPoint("TOPLEFT", Se.total, "BOTTOMLEFT", 0, -10)
    W.Paint(Se.youGet.label, P.text)
    K.UseFont(Se.youGet.value, "title")
    W.Paint(Se.youGet.value, P.bright)
    Se.youGet:EnableMouse(true)
    Se.youGet:SetScript("OnEnter", tip.YouGet)
    Se.youGet:SetScript("OnLeave", K.HideItemTip)
end

-- The panel for the item being posted: its slot, Previous and Skip, and Post, and between them the item's form, or what
-- to do while none is picked.
function build.Sale(main)
    local sale = CreateFrame("Frame", nil, main)
    sale:SetPoint("TOPLEFT")
    sale:SetPoint("TOPRIGHT")
    sale:SetHeight(SIZE.sale)
    Se.sale = sale
    K.Box(sale, P.raised, P.clear, { radius = 6 })
    Se.progressBar = K.Progress(sale)
    Se.progressBar:SetPoint("TOPLEFT", 1, -1)
    Se.progressBar:SetPoint("TOPRIGHT", -1, -1)

    local slotFrame = CreateFrame("Button", nil, sale)
    slotFrame:SetSize(44, 44)
    slotFrame:SetPoint("TOPLEFT", 16, -16)
    slotFrame:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    K.Box(slotFrame, P.well, P.btnRim, { radius = 6 })
    Se.slot = slotFrame:CreateTexture(nil, "ARTWORK")
    Se.slot:SetPoint("TOPLEFT", 3, -3)
    Se.slot:SetPoint("BOTTOMRIGHT", -3, 3)
    Se.slot:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    local function dropped()
        local location = C_Cursor.GetCursorItem()
        if not location then return false end
        ClearCursor()
        Se.SelectLocation(location)
        return true
    end
    slotFrame:SetScript("OnReceiveDrag", dropped)
    slotFrame:SetScript("OnClick", function(self, button)
        if dropped() or not cur then return end
        if button == "RightButton" then return BagMenu(self, cur) end
        S.Shopping.SearchExact(cur.name)
    end)
    slotFrame:SetScript("OnEnter", function(self)
        if cur and cur.link then K.ItemTip(self, cur.link) end
    end)
    slotFrame:SetScript("OnLeave", K.HideItemTip)

    local empty = K.Empty(sale)
    empty:SetPoint("CENTER", 0, 4)
    empty:Set("Pick an item to post", "Click one on the left, right-click one in your bags, or drop one on the slot.")
    Se.emptyState = empty
    local form = CreateFrame("Frame", nil, sale)
    form:SetAllPoints()
    Se.form = form
    build.Queue(form, sale)
    build.Item(form, slotFrame)
    build.Inputs(form)

    -- At the foot of the right column, under what the post comes to.
    Se.post = K.Button(sale, "Post", "primary", "HSTSuperAHPost")
    Se.post:SetSize(SIZE.rail, 34)
    Se.post:SetPoint("BOTTOMRIGHT", -16, 16)
    Se.post:SetScript("OnClick", Post)
    return sale
end

-- What it sells for: the auctions up now, the saved days, and your own posts of it.
function build.Panes(main, sale)
    Se.paneTabs = K.Pills(main, { { "current", "Current prices" }, { "history", "Price history" }, { "yours", "Your history" } },
        function(key) ShowPane(key) end)
    Se.paneTabs:SetPoint("TOPLEFT", sale, "BOTTOMLEFT", 0, -16)
    Se.paneTabs:Choose("current")
    -- Beside the panes it fills: the auctions for the item, read again.
    local refresh = K.Button(main, "Refresh")
    refresh:Fit(64)
    refresh:SetPoint("TOPRIGHT", sale, "BOTTOMRIGHT", 0, -16)
    refresh.tipText = "Reads the auctions for this item again."
    refresh:SetScript("OnClick", function() if cur then QueryListing() end end)
    Se.refresh = refresh
    Se.progress = K.Progress(main)
    Se.progress:SetPoint("TOPLEFT", Se.paneTabs, "BOTTOMLEFT", 0, -4)
    Se.progress:SetPoint("RIGHT", main, "RIGHT")
    local body = CreateFrame("Frame", nil, main)
    body:SetPoint("TOPLEFT", Se.paneTabs, "BOTTOMLEFT", 0, -12)
    body:SetPoint("BOTTOMRIGHT")
    Se.paneBody = body
    Se.current = build.PricePane(body, "sellingCurrent", build.CurrentColumns(), {
        empty = "No auctions.", isSelected = nil,
        accentRail = true,
        depthBar = function(e)
            local mq = Se.listingMaxQty or 1
            return (e.quantity and mq > 0) and (e.quantity / mq) or 0
        end,
        depthColor = function(e) return e.owned and P.wash or P.depthNeutral end,
        onClick = auction.Click,
        onEnter = function(e, row)
            local link = e.link or cur and cur.link
            if link then K.ItemTip(row, link, nil, true) end
        end,
    })
    Se.current:SortBy("price")
    -- The saved days: a table, under a chart when there's room for both (see FitHistory).
    local pane = CreateFrame("Frame", nil, body)
    pane:SetScript("OnSizeChanged", FitHistory)
    Se.historyPane, Se.days = pane, {}
    Se.history = build.PricePane(pane, "sellingHistory", S.Scan.HistoryColumns(), { empty = "No saved prices.",
        onEnter = function() end, onLeave = function() end })
    Se.history:SetPoint("TOPLEFT")
    Se.history:SetPoint("BOTTOMRIGHT")
    -- A click on one of your posts prices this one the same.
    Se.yours = build.PricePane(body, "sellingYours", build.YoursColumns(), { empty = "Nothing posted yet.",
        onClick = function(e) UsePrice(e.price) end, onEnter = function() end, onLeave = function() end })
end

function build.Events(frame)
    -- Without the popup to watch, the game's next post is taken for the yes.
    local function confirmed()
        if post and post.state == "awaitingGamePopup" and not popupWatched then Posting(post) end
    end
    N.On("AUCTION_HOUSE_AUCTION_CREATED", function(_, auctionID)
        confirmed()
        if post and post.state == "posting" then
            -- Nothing is recorded for a preset here: a single sell's price comes from undercutting, the average or
            -- what you typed, never from a preset, so counting it would grade the preset for someone else's work.
            PostLanded()
        elseif cur and not post then
            QueryListing()
        end
    end)
    N.On("AUCTION_MULTISELL_START", function()
        confirmed()
        if post and post.state == "posting" then
            post.state = "multi"
            Watch(post)
            Se.progressBar:SetProgress(0.01)
        end
    end)
    N.On("AUCTION_MULTISELL_UPDATE", function(_, created, total)
        local job = post
        if not job or job.state == "awaitingGamePopup" then return end
        job.created = created
        Watch(job)
        Se.progressBar:SetProgress(created / math.max(total, 1))
        Status("Posting, " .. created .. " of " .. total)
        if created >= total then PostLanded() end
    end)
    N.On("AUCTION_MULTISELL_FAILURE", function()
        Status("Posting stopped.")
        PostLanded(true)
    end)
    N.On("BAG_UPDATE_DELAYED", function()
        -- The single-item pane is hidden behind a batch: reading the bags for it would be work for nothing, on an
        -- event that fires throughout a Post Scan.
        if Se.sellMode == "batch" then return end
        if frame:IsVisible() and not (post and post.state ~= "awaitingGamePopup") then Se.Refresh() end
    end)
    N.On("PLAYER_REGEN_DISABLED", UnbindKeys)
    N.On("PLAYER_REGEN_ENABLED", function() Se.BindKeys() end)
    -- Errors from bidding and buying aren't a post's.
    local E = Enum.AuctionHouseError
    local notPost = E and { [E.HigherBid or -1] = true, [E.BidIncrement or -1] = true, [E.BidOwn or -1] = true,
        [E.DoubleBid or -1] = true, [E.ItemHasQuote or -1] = true } or {}
    local function refused(job)
        if post ~= job then return end
        EndPost(job, true)
        Status("The auction house refused the post.")
    end
    local function failed(event, err)
        if event == "AUCTION_HOUSE_SHOW_ERROR" and err ~= nil and notPost[err] then return end
        local job = post
        if not job then return end
        if event ~= "AUCTION_HOUSE_SHOW_ERROR" then return refused(job) end
        -- This error can be about something else (a buy from the prices list): the post is only given up when it
        -- hasn't moved on a moment later.
        local state, created = job.state, job.created
        C_Timer.After(1.5, function()
            if job.state == state and job.created == created then refused(job) end
        end)
    end
    N.On("AUCTION_HOUSE_POST_ERROR", failed)
    N.On("AUCTION_HOUSE_SHOW_ERROR", failed)
    local function reloadListing() if frame:IsVisible() and cur then QueryListing() end end
    N.On("AUCTION_CANCELED", reloadListing)
    N.On("ITEM_PURCHASED", reloadListing)
    N.On("COMMODITY_PURCHASE_SUCCEEDED", reloadListing)
end

function Se.SetSellMode(mode)
    mode = mode == "batch" and "batch" or "single"
    Se.sellMode = mode
    if Se.modePills then Se.modePills:Choose(mode) end
    if Se.batchPane then Se.batchPane:SetShown(mode == "batch") end
    if Se.singlePane then Se.singlePane:SetShown(mode == "single") end
    if mode == "batch" then
        UnbindKeys()
        -- The item picked by hand is let go: left picked it stays locked, so a Post Scan skips it, and its hidden
        -- pane would go on reading the bags and taking over the live search on every bag change and every post.
        if not post then Se.Clear() end
        if Se.batchPane then S.PostScan.Show(Se.batchPane) end
    else
        S.PostScan.Hide()
        Se.Refresh()
        Se.BindKeys()
    end
end

function Se.OpenPostScan(autoStart)
    if not Se.frame then return end
    Se.SetSellMode("batch")
    -- Auto Post Scan may have started one as the tab showed.
    if autoStart and S.PostScan and not S.PostScan.IsScanning() then S.PostScan.Start() end
end

function Se.ShowSingle(item)
    if not Se.frame then return end
    Se.SetSellMode("single")
    if item and item.location then Se.SelectLocation(item.location) end
end

function Se.Build(frame)
    P = K.Palette()
    Se.keyOwner = frame
    MARKS = {
        expired = { word = "Expired", color = K.LOSS },
        vendor = { word = "Vendor", color = P.warning },
        onSale = { word = "On sale", color = K.GAIN },
        floor = { word = "Limit", color = P.accent },
        noPrice = { word = "No price", color = P.muted },
    }
    -- Top mode bar: Post Scan or the Single Item workbench.
    Se.modePills = K.Pills(frame, { { "batch", "Post Scan" }, { "single", "Single Item" } }, function(mode)
        Se.SetSellMode(mode)
    end)
    -- Centered up and down in the bar, between the window's head and the rule under the bar.
    local MODE_BAR = 45
    Se.modePills:SetPoint("LEFT", frame, "TOPLEFT", 16, -floor(MODE_BAR / 2))

    local modeSep = K.Hairline(frame)
    modeSep:SetPoint("TOPLEFT", 0, -MODE_BAR)
    modeSep:SetPoint("TOPRIGHT", 0, -MODE_BAR)

    Se.batchPane = CreateFrame("Frame", nil, frame)
    Se.batchPane:SetPoint("TOPLEFT", 0, -46)
    Se.batchPane:SetPoint("BOTTOMRIGHT")
    Se.batchPane:Hide()

    Se.singlePane = CreateFrame("Frame", nil, frame)
    Se.singlePane:SetPoint("TOPLEFT", 0, -46)
    Se.singlePane:SetPoint("BOTTOMRIGHT")

    build.List(Se.singlePane)
    local main = CreateFrame("Frame", nil, Se.singlePane)
    main:SetPoint("TOPLEFT", Se.listPanel, "TOPRIGHT", 16, -16)
    main:SetPoint("BOTTOMRIGHT", -16, 16)
    Se.mainPanel = main
    build.Panes(main, build.Sale(main))
    Se.pane = "current"
    Se.sellMode = "single"
    Se.modePills:Choose("single")
    ClearPanel()
    Se.Apply()
    -- The list by value takes what room the tab's width leaves it.
    frame:HookScript("OnSizeChanged", FitList)
    build.Events(frame)
end

function Se.OnShow()
    if not Se.frame then return end
    bags.emptyTries = 0
    -- Your history may have sales and expired auctions it didn't when the tab last showed.
    wipe(stats)
    done = 0
    -- The first time the tab opens at an auction house visit, it starts on the mode the settings choose (SetSellMode
    -- shows that mode's pane). Not after that: back from an item's page, or a bag click choosing an item, the tab is
    -- left as it was.
    if not Se.modeChosen then
        Se.modeChosen = true
        local opens = S.db.profile.sellOpens == "single" and "single" or "batch"
        if Se.sellMode ~= opens then return Se.SetSellMode(opens) end
    end
    if Se.sellMode == "batch" then
        if Se.batchPane then S.PostScan.Show(Se.batchPane) end
    else
        Se.Refresh()
        Se.BindKeys()
    end
end

function Se.OnHide()
    UnbindKeys()
    if S.PostScan then S.PostScan.Hide() end
    bags.StopHearing()
    drag.Stop()
end

function Se.OnClosed()
    Se.modeChosen = nil
    local job = post
    post = nil
    Se.DropWarning()
    if job then Unlock(job.item) end
    Unlock()
    UnbindKeys()
    N.CancelListings(request)
    request = nil
    cur, listing, listingFinal, thresholdUnit = nil, nil, false, nil
    wipe(hint)
    outside.sent = nil
    done = 0
    drag.Stop()
    if Se.quantity then ClearPanel() end
    bags.StopHearing()
    wipe(bags.gaveUp)
end

-- The window's Find key: the filter over the bag items.
function Se.Find()
    if Se.filter and Se.listPanel:IsVisible() then Se.filter:Focus() end
end
