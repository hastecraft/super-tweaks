-- Other addons read auction prices through a well-known global price API: some loot feeds and junk sellers do. With
-- nothing else providing it, this answers from this tweak's prices while the tweak is on.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local Compat = {}
S.Compat = Compat

local GLOBAL_NAME = "Auctionator"
local shim

local function ItemIDOf(link) return tonumber((link or ""):match("item:(%d+)")) end

local function Build()
    local P = S.Prices
    local T = S.Terms
    local api = {}

    function api.GetAuctionPriceByItemID(_, itemID) return P.Get(itemID) end
    function api.GetAuctionPriceByItemLink(_, link) return (P.PriceForLink(link)) end
    function api.GetVendorPriceByItemID(_, itemID)
        return S.db.global.vendor[itemID] or select(11, C_Item.GetItemInfo(itemID))
    end
    function api.GetVendorPriceByItemLink(_, link)
        local itemID = ItemIDOf(link)
        return (itemID and S.db.global.vendor[itemID]) or select(11, C_Item.GetItemInfo(link))
    end
    function api.GetAuctionAgeByItemID(_, itemID) return P.Age(itemID) end
    function api.GetAuctionAgeByItemLink(_, link)
        local key = P.KeyForLink(link)
        return key and P.Age(key) or nil
    end
    -- Exact means seen at this auction house, as GetAuctionAge* answers for the same item; TSM's own snapshot isn't.
    function api.IsAuctionDataExactByItemID(_, itemID) return P.LocalGet(itemID) ~= nil end
    function api.IsAuctionDataExactByItemLink(_, link)
        local key = P.KeyForLink(link)
        return key ~= nil and P.LocalGet(key) ~= nil
    end
    function api.GetDisenchantPriceByItemID(_, itemID)
        local link = select(2, C_Item.GetItemInfo(itemID))
        return link and S.Tooltip.DisenchantValue(link) or nil
    end
    function api.GetDisenchantPriceByItemLink(_, link) return S.Tooltip.DisenchantValue(link) end
    function api.RegisterForDBUpdate(caller, callback) P.Listen("api:" .. tostring(caller), callback) end

    local function Run(caller, terms)
        if S.Window.IsLive() then S.Shopping.External(tostring(caller), terms) end
    end
    function api.MultiSearch(caller, names) Run(caller, names) end
    function api.MultiSearchExact(caller, names)
        local terms = {}
        for i, name in ipairs(names) do terms[i] = '"' .. name .. '"' end
        Run(caller, terms)
    end
    local FIELD_NAMES = { searchString = "query", isExact = "exact", categoryKey = "category", minLevel = "minLevel",
        maxLevel = "maxLevel", minItemLevel = "minItemLevel", maxItemLevel = "maxItemLevel", minCraftedLevel = "minCrafted",
        maxCraftedLevel = "maxCrafted", minPrice = "minGold", maxPrice = "maxGold", quality = "quality", tier = "tier",
        expansion = "expansion", quantity = "quantity" }
    local function FromFields(fields)
        local term = {}
        for from, to in pairs(FIELD_NAMES) do term[to] = fields[from] end
        return term
    end
    local function ToFields(term)
        local fields = {}
        for from, to in pairs(FIELD_NAMES) do fields[from] = term[to] end
        return fields
    end
    function api.MultiSearchAdvanced(caller, list)
        local terms = {}
        for i, fields in ipairs(list) do terms[i] = T.Compose(FromFields(fields)) end
        Run(caller, terms)
    end
    function api.ConvertToSearchString(_, fields) return T.Compose(FromFields(fields)) end
    function api.ConvertFromSearchString(_, text) return ToFields(T.Parse(text)) end

    local function Refresh()
        if S.Shopping.frame then S.Shopping.RefreshSide() end
    end
    local function ListNamed(name)
        local list = S.Shopping.FindList(name)
        if not list then error("Unknown list: " .. tostring(name)) end
        return list
    end
    function api.GetShoppingListItems(_, name) return CopyTable(ListNamed(name).terms) end
    function api.CreateShoppingList(_, name, items)
        S.Shopping.CreateList(name, CopyTable(items or {}))
        Refresh()
    end
    function api.DeleteShoppingListItem(_, name, text)
        local list = ListNamed(name)
        for i = #list.terms, 1, -1 do if list.terms[i] == text then table.remove(list.terms, i) end end
        Refresh()
    end
    function api.AlterShoppingListItem(_, name, old, new)
        local list = ListNamed(name)
        for i, term in ipairs(list.terms) do if term == old then list.terms[i] = new end end
        Refresh()
    end
    return { API = { v1 = api } }
end

function Compat.Install()
    if _G[GLOBAL_NAME] ~= nil then return end
    shim = shim or Build()
    _G[GLOBAL_NAME] = shim
end

function Compat.Remove()
    if shim and _G[GLOBAL_NAME] == shim then _G[GLOBAL_NAME] = nil end
end

---------------------------------------------------------------------------
-- TradeSkillMaster Desktop App price bridge (via public TSM_API).
-- Zero cost when TradeSkillMaster isn't loaded: one global nil check.
-- Results are cached per SAH key in a bounded cache so tooltips, tables,
-- formulas and scans never repeatedly query TSM_API on hot paths.
---------------------------------------------------------------------------
local match = string.match
local tsmCache, tsmCount = {}, 0
local TSM_CACHE_LIMIT = 800

-- TSM's price API while TradeSkillMaster is loaded, else nil.
local function Loaded()
    local api = _G.TSM_API
    if api ~= nil and type(api.GetCustomPriceValue) == "function" then return api end
    return nil
end

-- The same, while "TSM Desktop Prices" is on too.
local function TSMApi()
    if S.db.profile.useTSM == false then return nil end
    return Loaded()
end

function Compat.TSMAvailable() return Loaded() ~= nil end
function Compat.TSMEnabled() return TSMApi() ~= nil end

-- TSM mode: with TradeSkillMaster loaded, its prices come before this tweak's own, and market scans are left to the
-- player. Off, TSM only fills in what this tweak's own prices don't have.
function Compat.TSMFirst() return S.db.profile.tsmMode ~= false and TSMApi() ~= nil end

-- Just the region sale rate, which the Market view asks for once per saved price: the whole metrics table would be
-- eight calls to TSM and a table of its own for every item. Numbers are small, so this holds many more of them.
local rateCache, rateCount = {}, 0
local RATE_CACHE_LIMIT = 20000

function Compat.ClearTSMCache()
    if tsmCount > 0 then tsmCache, tsmCount = {}, 0 end
    if rateCount > 0 then rateCache, rateCount = {}, 0 end
end

-- Converts an SAH price key (itemID, "g:id:lvl", "s:id:suffix", "p:species") to a TSM itemString.
local function KeyToTSM(key)
    local t = type(key)
    if t == "number" then return "i:" .. key end
    if t ~= "string" then return nil end
    if match(key, "^p:%d+$") then return key end
    local id, suffix = match(key, "^s:(%d+):(%-?%d+)$")
    if id then return "i:" .. id .. ":" .. suffix end
    local gid = match(key, "^g:(%d+):")
    if gid then return "i:" .. gid end
    local plain = match(key, "^(%d+)$")
    if plain then return "i:" .. plain end
    return nil
end

-- Another addon's value has to fit in the game's largest price like one of our own, or it reaches money arithmetic as
-- an infinity that walks through every `>` guard (F.Eval turns the same values away).
local function QueryTSM(api, source, itemString)
    local ok, value = pcall(api.GetCustomPriceValue, source, itemString)
    if ok and type(value) == "number" and value > 0 and value <= S.PRICE_MOST then return value end
    return nil
end

-- Returns a cached table of TSM Desktop App metrics for `key`, or nil when unavailable / unknown:
--   { minBuyout, market, recent, historical, regionMarket, regionSale, saleRate, soldPerDay }
-- saleRate is 0..1 (e.g. 0.24 = 24%), soldPerDay is a float (e.g. 18.5).
function Compat.TSMData(key)
    if key == nil then return nil end
    local api = TSMApi()
    if not api then return nil end

    local cached = tsmCache[key]
    if cached ~= nil then return cached or nil end

    local itemString = KeyToTSM(key)
    if not itemString then
        if tsmCount >= TSM_CACHE_LIMIT then tsmCache, tsmCount = {}, 0 end
        tsmCache[key], tsmCount = false, tsmCount + 1
        return nil
    end

    local minBuyout = QueryTSM(api, "DBMinBuyout", itemString)
    local market = QueryTSM(api, "DBMarket", itemString)
    local recent = QueryTSM(api, "DBRecent", itemString)
    local historical = QueryTSM(api, "DBHistorical", itemString)
    local regionMarket = QueryTSM(api, "DBRegionMarketAvg", itemString)
    local regionSale = QueryTSM(api, "DBRegionSaleAvg", itemString)
    -- The rate comes from TSMSaleRate, which caches it on its own, so a column reading this table and a filter
    -- reading the rate can never disagree and TSM is asked for it once.
    local rate = Compat.TSMSaleRate(key)
    local soldX = QueryTSM(api, "DBRegionSoldPerDay * 1000", itemString)

    -- Suffix keys ("i:id:suffix") may not have realm data; fall back to the base item for the rest. The rate is left
    -- out of the test: TSMSaleRate already falls back on its own, so a rate alone would hide the missing prices.
    if not (minBuyout or market or recent or historical or regionMarket or regionSale or soldX) then
        local baseID = type(key) == "string" and match(key, "^s:(%d+):")
        if baseID then
            local baseStr = "i:" .. baseID
            minBuyout = QueryTSM(api, "DBMinBuyout", baseStr)
            market = QueryTSM(api, "DBMarket", baseStr)
            recent = QueryTSM(api, "DBRecent", baseStr)
            historical = QueryTSM(api, "DBHistorical", baseStr)
            regionMarket = QueryTSM(api, "DBRegionMarketAvg", baseStr)
            regionSale = QueryTSM(api, "DBRegionSaleAvg", baseStr)
            soldX = QueryTSM(api, "DBRegionSoldPerDay * 1000", baseStr)
        end
    end

    local data = false
    if minBuyout or market or recent or historical or regionMarket or regionSale or rate or soldX then
        data = {
            minBuyout = minBuyout,
            market = market,
            recent = recent,
            historical = historical,
            regionMarket = regionMarket,
            regionSale = regionSale,
            saleRate = rate,
            soldPerDay = soldX and (soldX / 1000) or nil,
        }
    end
    if tsmCount >= TSM_CACHE_LIMIT then tsmCache, tsmCount = {}, 0 end
    tsmCache[key], tsmCount = data, tsmCount + 1
    return data or nil
end

function Compat.TSMSaleRate(key)
    if key == nil then return nil end
    local api = TSMApi()
    if not api then return nil end
    local cached = rateCache[key]
    if cached ~= nil then return cached or nil end
    local itemString = KeyToTSM(key)
    local rateX = itemString and QueryTSM(api, "DBRegionSaleRate * 1000", itemString) or nil
    -- A suffix key may have no data of its own; the plain item's rate stands for it, as TSMData does.
    if not rateX then
        local baseID = type(key) == "string" and match(key, "^s:(%d+):")
        if baseID then rateX = QueryTSM(api, "DBRegionSaleRate * 1000", "i:" .. baseID) end
    end
    if rateCount >= RATE_CACHE_LIMIT then rateCache, rateCount = {}, 0 end
    local rate = rateX and (rateX / 1000) or false
    rateCache[key], rateCount = rate, rateCount + 1
    return rate or nil
end

function Compat.TSMPrice(key)
    local d = Compat.TSMData(key)
    return d and (d.minBuyout or d.market or d.recent or d.historical or d.regionMarket) or nil
end

-- What an item is worth by TSM's reckoning, rather than what it's listed for now: its market value first.
function Compat.TSMValue(key)
    local d = Compat.TSMData(key)
    return d and (d.market or d.historical or d.regionMarket) or nil
end

function Compat.FormatSaleRate(tsm)
    if not tsm or (not tsm.saleRate and not tsm.soldPerDay) then return nil end
    local parts = {}
    if tsm.saleRate then
        local pct = math.floor(tsm.saleRate * 100 + 0.5)
        local K, P = S.Kit, S.Kit.Palette()
        local color = tsm.saleRate >= 0.20 and K.GAIN or tsm.saleRate < 0.05 and P.warning or P.bright
        parts[#parts + 1] = ns.ColorCode(color) .. pct .. "%|r"
    end
    if tsm.soldPerDay then
        local spd = tsm.soldPerDay
        local rounded = math.floor(spd + 0.5)
        local spdText = spd >= 100 and FormatLargeNumber(rounded)
            or spd >= 10 and string.format("%.0f", spd)
            or string.format("%.1f", spd)
        parts[#parts + 1] = spdText .. "/day"
    end
    return table.concat(parts, " · ")
end
