-- Super Auction House: a window of its own over the game's auction house, with shopping lists, a selling screen, your
-- auctions with an undercut check, a local price database and auction prices on item tooltips.
-- Nothing is built until the auction house first opens. While it's closed this tweak costs five events and one tooltip
-- hook that stops at its first line once the tweak is off. Other files in this folder hang their parts off this module:
-- S.Prices, S.Tooltip, S.Net, S.Kit, S.Terms, S.Search, S.Window, S.Shopping, S.Buy, S.Selling, S.Auctions, S.History,
-- S.Scan, S.Crafting, S.CraftTab, S.Upgrades and S.Compat.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST

local S = HST:NewFeature("SuperAuctionHouse", {
    name = "Super Auction House", category = "loot", order = 8, command = "ah", enabledByDefault = false,
    summary = "Replaces the auction house window and puts prices on item tooltips.",
    examples = { "openOn", "tipAuction", "undercutPercent", "autoScan" },
    essentials = { "openOn", "autoScan", "scanMode", "tipAuction", "tipVendor", "tipMean", "record" },
    description = "Opens its own window at the auction house for buying, selling, sniping and crafting, with shopping "
        .. "lists and rules for groups of items. Scan the auction house to put prices on item tooltips anywhere "
        .. "in the game.",
})
ns.SuperAuctionHouse = S

-- Classic Era has the old auction house, a different window with a different API.
if QueryAuctionItems ~= nil or C_AuctionHouse == nil or C_AuctionHouse.SendBrowseQuery == nil then
    S.info.unavailable = "Only WoW Forever has this auction house."
end

-- What a seller keeps after the auction house's cut.
S.AH_NET = 0.95
-- The largest price the game accepts, in copper (Blizzard_AuctionData's MAXIMUM_BID_PRICE).
S.PRICE_MOST = 99999999999

-- S.db.global[name][realm], the realm's part of a store shared between characters. With create it's made when
-- missing; without, nil until something is saved. Nil too while the game doesn't know the realm yet.
local realmName
function S.RealmStore(name, create)
    realmName = realmName or S.Prices.RealmName()
    if not realmName then return nil end
    local all = S.db.global[name]
    if not all then
        if not create then return nil end
        all = {}
        S.db.global[name] = all
    end
    local store = all[realmName]
    if not store and create then
        store = {}
        all[realmName] = store
    end
    return store
end

-- S.RealmStore(name)[character]: this character's part of it, or nil while the game doesn't know your name yet.
function S.CharStore(name, create)
    local me = ns.PlayerName()
    if not me then return nil end
    local realm = S.RealmStore(name, create)
    if not realm then return nil end
    local store = realm[me]
    if not store and create then
        store = {}
        realm[me] = store
    end
    return store
end

S.SCAN_MODE = { browse = "Browse every result", replicate = "Replicate (faster, once in 15 minutes)" }
S.SCAN_MODE_ORDER = { "replicate", "browse" }

-- Which item classes get their own default quantity on the Selling tab. 0 is all you have.
S.QUANTITY_CLASSES = {
    { key = "qtyWeapon", class = 2, name = "Weapons" }, { key = "qtyArmor", class = 4, name = "Armor" },
    { key = "qtyContainer", class = 1, name = "Bags" }, { key = "qtyConsumable", class = 0, name = "Consumables" },
    { key = "qtyGem", class = 3, name = "Gems" }, { key = "qtyEnhancement", class = 8, name = "Item enhancements" },
    { key = "qtyTrade", class = 7, name = "Trade goods" }, { key = "qtyRecipe", class = 9, name = "Recipes" },
    { key = "qtyMisc", class = 15, name = "Miscellaneous" }, { key = "qtyPet", class = 17, name = "Battle pets" },
}

local defaults = {
    -- Window
    -- scaleKnown: see ns.OwnWindowScale; a default so a shared profile string carries it.
    openOn = "desk", width = 1080, height = 680, scale = 1, scaleOverride = false, scaleKnown = false, lastTab = "desk", locked = false,
    keyNextTab = "CTRL-TAB", keyPrevTab = "CTRL-SHIFT-TAB", keyFind = "CTRL-F", keyPalette = "CTRL-K",
    -- Tooltips
    tipAuction = true, tipVendor = false, tipMean = false, tipMeanDays = 21, tipAge = false, tipDisenchant = false,
    tipStack = "shift", tipMail = true, tipMerchant = true, tipListings = true, tipPets = true, tipMaterials = true,
    -- Prices and scans
    record = true, useTSM = true, tsmMode = true, scanMode = "replicate", autoScan = false, autoScanMinutes = 15,
    scanChat = true,
    keepHistory = true, historyDays = 21,
    -- Selling
    undercutMode = "percent", undercutPercent = 0, undercutStatic = 0, duration = 2, saveDuration = false,
    matchMode = "nameLevel", gearMultiplier = 0, confirmLow = true, showBid = false, autoNext = true, reselect = true,
    postChat = true, bagSelect = "alt", missingFavourites = true, iconSize = 36, showBag = true, splitPanels = false,
    collapsed = {}, historyLength = 10, keyPost = "SPACE", keySkip = "TAB", keyPrev = "BACKSPACE",
    cancelClick = true, buyClick = true,
    -- Shopping
    autoListSearch = true, missingTerms = false, confirmQuantity = false, defaultList = "", shoppingView = "lists",
    buyWarn = true, openSingle = true, buyCharts = true, buyChart = "depth", keyBuy = "SPACE",
    -- Auctions
    undercutAhead = 0, undercutGear = true, keyCancel = "SPACE",
    columns = {},
}
for _, c in ipairs(S.QUANTITY_CLASSES) do defaults[c.key] = 0 end

ns.Configure(S, defaults, function(m) return m:BuildOptions() end, "Apply")
-- Everything shared between characters: prices and sales by realm, shopping lists, selling groups and posting history. AceDB
-- only ever walks these defaults, so the amount of data here adds nothing to its work at logout.
S.defaults.global = {
    realms = {}, lists = {}, recents = {}, favourites = {}, groups = {}, hidden = {}, posting = {}, vendor = {}, names = {},
    ledger = {}, ledgerFrom = {}, habits = {},
}
-- What this character bought and hasn't taken from the mail yet (Shopping.lua).
S.defaults.char = { bought = {} }

-- The game's own words for its three auction lengths.
function S.DurationNames()
    return { [1] = AUCTION_DURATION_ONE or "Short", [2] = AUCTION_DURATION_TWO or "Medium", [3] = AUCTION_DURATION_THREE or "Long" }
end

local function Word(rest) return (rest or ""):lower():match("^%s*(%S*)") end

-- How many of an item you have: bags, bank and the account's bank, and with "Count your other characters' items as
-- yours" what they have too (Alts.lua).
function S.Have(itemID)
    local have = C_Item.GetItemCount(itemID, true, false, true, true) or 0
    if S.db.profile.altStock then have = have + S.Alts.Others(itemID) end
    return have
end

---------------------------------------------------------------------------
-- Lifecycle. Whether a visit is open is the window's mode (S.Window.IsLive).
-- The files after this one add their own parts as they load: S.On(event, fn) runs fn(event, ...) on a game event while
-- the tweak is on (rare events only: these are heard anywhere in the game), S.WhenOn(fn) and S.WhenOff(fn) run as the
-- tweak turns on and off, and S.Extend(fn) adds settings (see S:BuildOptions).
---------------------------------------------------------------------------
local EVENTS = { "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED", "MERCHANT_SHOW", "MAIL_SHOW", "MAIL_CLOSED" }
local heard, whenOn, whenOff, extenders = {}, {}, {}, {}

function S.On(event, fn)
    local list = heard[event]
    if not list then
        list = {}
        heard[event] = list
        local listed = false
        for _, name in ipairs(EVENTS) do listed = listed or name == event end
        if not listed then EVENTS[#EVENTS + 1] = event end
    end
    list[#list + 1] = fn
end
function S.WhenOn(fn) whenOn[#whenOn + 1] = fn end
function S.WhenOff(fn) whenOff[#whenOff + 1] = fn end
function S.Extend(fn) extenders[#extenders + 1] = fn end

-- More views of a tab, picked with pills along its top (K.Views draws them): S.AddView("prices", { key = "market",
-- name = "Market", order = 2, build = function(frame) end, show = function() end, hide = function() end }).
local views = {}
local function ByOrder(a, b) return (a.order or 99) < (b.order or 99) end
function S.AddView(tab, view)
    local list = views[tab]
    if not list then
        list = {}
        views[tab] = list
    end
    list[#list + 1] = view
    table.sort(list, ByOrder)
end
function S.Views(tab) return views[tab] end

-- For other tweaks: an item's lowest auction price in copper, by item ID or link. Nil when it has none, or while this
-- tweak is off. One read of a saved table.
-- For other tweaks' settings: whether their auction prices can't be had, so the setting is greyed out.
function ns.AuctionPricesOff()
    return not (S.db and S:IsEnabled()) or S.info.unavailable ~= nil
end

-- For other tweaks: whether TSM mode is on (Compat.TSMFirst), so they leave auction house scans to the player too.
function ns.AuctionTSMMode()
    return S.db ~= nil and S:IsEnabled() and S.info.unavailable == nil and S.Compat.TSMFirst()
end

function ns.AuctionValue(item)
    if not (S.db and S:IsEnabled()) or S.info.unavailable then return nil end
    if type(item) == "number" then return S.Prices.Get(item) end
    return (S.Prices.PriceForLink(item))
end

-- For other tweaks: what disenchanting an item (by link) is worth at the materials' auction prices. Nil when it can't
-- be disenchanted, a material has no price, or while this tweak is off.
function ns.DisenchantValue(link)
    if not (S.db and S:IsEnabled()) or S.info.unavailable then return nil end
    return S.Tooltip.DisenchantValue(link)
end

ns.Listen(S, EVENTS, function(self, event, ...)
    if self.info.unavailable then return end
    -- Opening runs on its own: should it fail, the parts below still hear that the auction house opened.
    if event == "AUCTION_HOUSE_SHOW" then securecallfunction(self.AuctionHouseOpened, self)
    elseif event == "AUCTION_HOUSE_CLOSED" then self:AuctionHouseClosed()
    elseif event == "MERCHANT_SHOW" then self.Prices.ReadMerchant()
    elseif event == "MAIL_SHOW" then self.History.MailOpened()
    elseif event == "MAIL_CLOSED" then self.History.MailClosed() end
    local list = heard[event]
    -- One part's error shows, and the others still hear the event.
    if list then for i = 1, #list do securecallfunction(list[i], event, ...) end end
end)

function S:OnListen()
    if self.info.unavailable then return end
    -- Opens this realm's prices (and takes back anything a session saved before the game could name the realm,
    -- see Prices.Adopt). Nothing is read from them here; the first tooltip would do it anyway.
    self.Prices.Activate()
    self.Tooltip.Install()
    self.Compat.Install()
    self.Crafting.Install()
    for i = 1, #whenOn do securecallfunction(whenOn[i]) end
    -- Turned on at an open auction house or mailbox.
    if AuctionHouseFrame and AuctionHouseFrame:IsShown() then self:AuctionHouseOpened() end
    if MailFrame and MailFrame:IsShown() then self.History.MailOpened() end
end

function S:OnUnlisten()
    if self.info.unavailable then return end
    self.enabledTips = false
    self.Tooltip.Forget()
    self.Compat.Remove()
    self.Crafting.Remove()
    self.History.MailClosed()
    for i = 1, #whenOff do securecallfunction(whenOff[i]) end
    if self.Window.IsLive() then self:AuctionHouseClosed(true) end
    if self.Window.frame then self.Window.frame:Hide() end
end

-- TradeSkillMaster opens a window of its own at the auction house, which would sit behind this one. While this tweak
-- is on, TSM is told to open the game's window instead (its own "show the default UI" setting, the one its Switch
-- button sets), which this window then takes over; the TSM tab on the game's window still opens TSM. Written as TSM's
-- saved settings arrive, before TSM reads them, so nothing of TSM's runs to do it. TSM's own value is kept
-- (global.tsmShowDefaultWas) and written back the first time TSM loads with this tweak off. One listener, gone once
-- TSM loads.
do
    local TSM_SHOW_DEFAULT = "g@ @auctionUIContext@showDefault"
    local watcher = CreateFrame("Frame")
    watcher:RegisterEvent("ADDON_LOADED")
    watcher:RegisterEvent("PLAYER_LOGIN") -- every addon has loaded by then: without TSM, nothing is left listening
    watcher:SetScript("OnEvent", function(self, event, name)
        if event == "PLAYER_LOGIN" then return self:UnregisterAllEvents() end
        if name ~= "TradeSkillMaster" then return end
        self:UnregisterAllEvents()
        local db, global = _G.TradeSkillMasterDB, HST.db and HST.db.global
        if type(db) ~= "table" or not (global and global.modules) then return end
        local saved = S.db and S.db.global
        if not saved then return end
        if global.modules.SuperAuctionHouse then
            if type(_G.TSM_APPHELPER_LOAD_DATA) == "function" then
                hooksecurefunc("TSM_APPHELPER_LOAD_DATA", function(tag, realmOrRegion, data)
                    if S.Compat and S.Compat.CaptureAppData then
                        S.Compat.CaptureAppData(tag, realmOrRegion, data)
                    end
                end)
            end
            if db[TSM_SHOW_DEFAULT] ~= true and saved.tsmShowDefaultWas == nil then
                -- false stands for "unset" too: TSM treats a missing value as its own window.
                saved.tsmShowDefaultWas = db[TSM_SHOW_DEFAULT] or false
                HST:Print("Super Auction House set TradeSkillMaster to open the game's auction house window. "
                    .. "Turning Super Auction House off puts TradeSkillMaster's setting back.")
            end
            db[TSM_SHOW_DEFAULT] = true
        elseif saved.tsmShowDefaultWas ~= nil then
            db[TSM_SHOW_DEFAULT] = saved.tsmShowDefaultWas or nil
            saved.tsmShowDefaultWas = nil
        end
    end)
end

-- Frames the game's window gets to appear in, after the auction house opens.
local FRAME_TRIES = 10
local waitingForFrame -- the try under way, while the auction house is open and its window isn't there yet

function S:AuctionHouseOpened(tries)
    -- The game loads its window in its own handler for this event, which runs first; another addon can't get ahead of
    -- it, but a slow load would.
    if not AuctionHouseFrame then
        tries = (tries or 0) + 1
        if tries > FRAME_TRIES then waitingForFrame = nil; return end
        waitingForFrame = tries
        return C_Timer.After(0, function()
            if waitingForFrame == tries and self:IsEnabled() then self:AuctionHouseOpened(tries) end
        end)
    end
    waitingForFrame = nil
    if self.Window.IsLive() then return end
    self.Prices.Activate()
    self.Prices.ForgetPlain()
    self.Prices.TrimOld()
    self.Prices.PackOtherRealm()
    self.Net.Start()
    self.Window.Open()
    self.Prices.FillNames()
    self.Scan.OnOpen()
end

-- Opens the window anywhere, on saved prices. At an auction house it's the live window; pressed again it closes.
function S:ViewSaved()
    if self.info.unavailable then return end
    if not self:IsEnabled() then return HST:Print("Super Auction House is off.") end
    if self.Window.IsLive() then return self.Window.Select(self.Window.current or "shopping") end
    self.Window.ToggleSaved()
end

-- turnedOff: the tweak went off with the auction house still open.
function S:AuctionHouseClosed(turnedOff)
    waitingForFrame = nil
    if not self.Window.IsLive() then return end
    self.Scan.OnClose()
    self.Net.Stop()
    self.Window.Close(turnedOff)
end

-- Settings changed, or the profile did.
function S:Apply()
    if self.info.unavailable then return end
    self.Compat.ClearTSMCache()
    self.Prices.ClearMetricsCache()
    self.Tooltip.Forget()
    self.Upgrades.Apply()
    if self.Window.frame then self.Window.Apply() end
end

---------------------------------------------------------------------------
-- /hst ah <word>
---------------------------------------------------------------------------
local function NeedOpen()
    if S.Window.IsLive() then return true end
    HST:Print("Open the auction house first.")
    return false
end

SLASH_HSTSUPERAH1 = "/ah"
SlashCmdList.HSTSUPERAH = function() S:ViewSaved() end
_G.BINDING_NAME_HASTESSUPERTWEAKS_SUPERAH = "Open Super Auction House"
function HastesSuperTweaks_OpenSuperAuctionHouse() S:ViewSaved() end

HST.commands.ahpost = function()
    if S:IsEnabled() and NeedOpen() then
        S.Window.Select("selling")
        if S.Selling.OpenPostScan then S.Selling.OpenPostScan(true) end
    end
end
HST.commands.ahcancel = function()
    if S:IsEnabled() and NeedOpen() then S.Window.Select("auctions"); S.Auctions.StartScan() end
end
HST.commands.ahscan = function(rest)
    if not S:IsEnabled() then return HST:Print("Super Auction House is off.") end
    if Word(rest) == "reset" then
        S.Prices.ResetScanTimer()
        return HST:Print("Scan timer reset.")
    end
    if NeedOpen() then S.Scan.Start() end
end
HST.commands.ahprices = function(rest)
    if not S:IsEnabled() then return HST:Print("Super Auction House is off.") end
    if Word(rest) == "reset" then
        S.Prices.ResetRealm()
        HST:Print("Prices for this realm deleted.")
    else
        HST:Print((S.Prices.Summary()))
    end
end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------
local OPEN_ON = { desk = "Desk", shopping = "Buy", selling = "Sell", auctions = "Auctions",
    crafting = "Craft", history = "Ledger", last = "The last tab you used", game = "The game's window" }
local OPEN_ON_ORDER = { "desk", "shopping", "selling", "auctions", "crafting", "history", "last", "game" }
local STACK = { always = "Always", shift = "While holding Shift", invert = "Unless holding Shift", off = "Never" }
local STACK_ORDER = { "always", "shift", "invert", "off" }
local UNDERCUT = { percent = "A percentage", static = "A set amount" }
local UNDERCUT_ORDER = { "percent", "static" }
local DURATION_ORDER = { 1, 2, 3 }
local MATCH = { nameLevel = "Name and item level", idLevel = "Item and item level", id = "Item", name = "Name" }
local MATCH_ORDER = { "nameLevel", "idLevel", "id", "name" }
local BAG_SELECT = { alt = "Alt-click", shift = "Shift-click", ctrl = "Ctrl-click", off = "Off" }
local BAG_SELECT_ORDER = { "alt", "shift", "ctrl", "off" }

function S:BuildOptions()
    local function apply() self:Apply() end
    local profile, option = ns.OptionsFor(self, apply)
    local function listNames()
        local values, order = { [""] = "None" }, { "" }
        for _, list in ipairs(self.db.global.lists) do
            values[list.name] = list.name
            order[#order + 1] = list.name
        end
        return values, order
    end
    local quantities = {}
    for i, c in ipairs(self.QUANTITY_CLASSES) do
        quantities[c.key] = option("range", c.key, c.name, i, { min = 0, max = 1000, step = 1,
            desc = i == 1 and "0: everything you have." or nil })
    end
    local tree = { name = self.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            window = ns.Section("Window", 1, {
                openOn = option("select", "openOn", "Open on", 1, { values = OPEN_ON, sorting = OPEN_ON_ORDER }),
                width = option("range", "width", "Width", 2, { min = 900, max = 1600, step = 10 }),
                height = option("range", "height", "Height", 3, { min = 570, max = 1100, step = 10 }),
                scale = { type = "range", name = "Scale", order = 4, min = 0.7, max = 1.3, step = 0.05,
                    get = function()
                        return ns.OwnWindowScale(self.db.profile)
                            or math.max(0.7, math.min(1.3, ns.Widgets.MainScale()))
                    end,
                    set = function(_, v)
                        self.db.profile.scale = v
                        self.db.profile.scaleOverride = true
                        apply()
                    end },
                locked = option("toggle", "locked", "Lock position", 5),
                reset = ns.ResetPositionOption(6, function() self.Window.ResetPosition() end),
            }),
            keys = ns.Section("Keys", 1.5, {
                keyNextTab = option("input", "keyNextTab", "Next tab", 1,
                    { desc = "Key names as the game writes them: CTRL-TAB, F5. Empty: no key." }),
                keyPrevTab = option("input", "keyPrevTab", "Previous tab", 2),
                keyFind = option("input", "keyFind", "Search box", 3),
                keyPalette = option("input", "keyPalette", "Command palette", 4),
            }),
            prices = ns.Section("Prices", 2, {
                record = option("toggle", "record", "Save prices", 1,
                    { desc = "Saves the lowest price of everything you search for or scan." }),
                useTSM = option("toggle", "useTSM", "TSM Desktop Prices", 1.5, {
                    desc = function()
                        local detected = self.Compat.TSMAvailable()
                        local state = detected and "TradeSkillMaster detected." or "TradeSkillMaster is not loaded."
                        return state .. " Uses its lowest buyout, market value and region sale rates where your own "
                            .. "scans have no price, and beside them."
                    end }),
                tsmMode = option("toggle", "tsmMode", "TSM mode", 1.6, {
                    desc = function()
                        local state = self.Compat.TSMAvailable() and "TradeSkillMaster detected."
                            or "TradeSkillMaster is not loaded: this does nothing until it is."
                        return state .. " Prices come from TSM first: lowest prices from DBMinBuyout and values from"
                            .. " DBMarket, with your own saved prices only for items TSM doesn't know. Market scans aren't"
                            .. " started or suggested (scans you start still run), and TSM's auction sales, purchases,"
                            .. " expired and cancelled auctions are added to the Ledger at login. Off: your own prices"
                            .. " come first and TSM only fills the gaps."
                    end,
                    disabled = function() return not profile().useTSM end }),
                scanMode = option("select", "scanMode", "Scan mode", 2, { values = self.SCAN_MODE, sorting = self.SCAN_MODE_ORDER }),
                autoScan = option("toggle", "autoScan", "Auto-scan on open", 3,
                    { desc = "Runs a market scan automatically when you open the auction house. Not in TSM mode.",
                      disabled = function() return self.Compat.TSMFirst() end }),
                autoScanMinutes = option("range", "autoScanMinutes", "Auto-Scan (min)", 4,
                    { min = 15, max = 720, step = 5,
                      desc = "Minimum minutes between automatic market scans when opening the auction house.",
                      disabled = function() return not profile().autoScan end }),
                scanChat = option("toggle", "scanChat", "Scan Chat Summary", 5,
                    { desc = "Prints chat messages when a market scan starts and finishes." }),
                historyDays = option("range", "historyDays", "History Days", 5.5,
                    { min = 7, max = 90, step = 1, desc = "Number of days of price history to keep." }),
                resetTimer = { type = "execute", name = "Allow scan now", order = 6,
                    func = function() self.Prices.ResetScanTimer() end },
                exportPrices = { type = "execute", name = "Export prices (CSV)", order = 6.5,
                    desc = "Copies this realm's saved auction prices as CSV text.",
                    -- The export shows in the window: it opens first, on saved prices away from an auction house.
                    func = function()
                        local Win = self.Window
                        if Win.mode == "closed" then Win.ToggleSaved()
                        elseif Win.mode == "liveGame" and Win.back then Win.back:Click() end
                        if Win.frame and Win.frame:IsShown() then self.Scan.Export() end
                    end },
                resetRealm = { type = "execute", name = "Clear realm prices", order = 7,
                    desc = "Deletes every saved auction price for this realm.",
                    confirm = true, confirmText = "Delete every saved price for this realm?",
                    func = function() self.Prices.ResetRealm() end },
            }),
            history = ns.Section("History", 3, {
                keepHistory = option("toggle", "keepHistory", "Track Trade History", 1,
                    { desc = "Sales, purchases and expired auctions are recorded when you open a mailbox." }),
                resetHistory = { type = "execute", name = "Clear realm history", order = 2,
                    desc = "Deletes your saved auction sales and purchase history for this realm.",
                    confirm = true, confirmText = "Delete your whole auction house history for this realm?",
                    func = function() self.History.ResetRealm() end },
            }),
        } },
        tooltips = { type = "group", name = "Tooltips", order = 2, args = {
            lines = ns.Section("Lines", 1, {
                tipAuction = option("toggle", "tipAuction", "Auction price", 1),
                tipVendor = option("toggle", "tipVendor", "Vendor price", 2),
                tipMean = option("toggle", "tipMean", "Average price", 3),
                tipMeanDays = option("range", "tipMeanDays", "Average window (days)", 4,
                    { min = 1, max = 90, step = 1, disabled = function() return not profile().tipMean end }),
                tipAge = option("toggle", "tipAge", "Price age", 5,
                    { desc = "Shows how long ago the saved auction price was last seen." }),
                tipDisenchant = option("toggle", "tipDisenchant", "Disenchant value", 6,
                    { desc = "An estimate from the usual materials for the item's level and quality, at saved prices." }),
                tipMaterials = option("toggle", "tipMaterials", "Recipe material cost", 6.5),
                tipSaleRate = option("toggle", "tipSaleRate", "TSM region sale rate", 6.75,
                    { desc = "Shows TSM Desktop App region sale rate and average daily sold when TradeSkillMaster is loaded." }),
                tipStack = option("select", "tipStack", "Stack pricing", 7,
                    { values = STACK, sorting = STACK_ORDER, desc = "When to multiply tooltip prices by stack size." }),
            }),
            where = ns.Section("Where", 2, {
                tipMail = option("toggle", "tipMail", "Mailbox", 1, { desc = "Adds up every attachment in a letter." }),
                tipMerchant = option("toggle", "tipMerchant", "Vendors", 2),
                tipListings = option("toggle", "tipListings", "Auction listings", 3),
                tipPets = option("toggle", "tipPets", "Battle pets", 4),
            }),
        } },
        selling = { type = "group", name = "Selling", order = 3, args = {
            price = ns.Section("Price", 1, {
                undercutMode = option("select", "undercutMode", "Undercut mode", 1,
                    { values = UNDERCUT, sorting = UNDERCUT_ORDER,
                      desc = "Your price matches the lowest auction when that auction is yours." }),
                undercutPercent = option("range", "undercutPercent", "Undercut (%)", 2, { min = 0, max = 100, step = 1,
                    disabled = function() return profile().undercutMode ~= "percent" end }),
                undercutStatic = option("range", "undercutStatic", "Undercut (silver)", 3, { min = 0, max = 10000, step = 1,
                    desc = "An item listed for less than twice this is undercut by 1 copper instead, or 1 silver for gear.",
                    disabled = function() return profile().undercutMode ~= "static" end }),
                gearMultiplier = option("range", "gearMultiplier", "Unpriced Gear Mult.", 4,
                    { min = 0, max = 100, step = 1, desc = "Multiplier on vendor sell price for gear with no saved price (adds deposit). 0 starts empty." }),
                matchMode = option("select", "matchMode", "Match auctions by", 5, { values = MATCH, sorting = MATCH_ORDER,
                    desc = "What an auction has to share with your item for its price to count." }),
                confirmLow = option("toggle", "confirmLow", "Confirm low prices", 6,
                    { desc = "Asks before posting below vendor value after the 5% cut, or far below active listings." }),
                showBid = option("toggle", "showBid", "Show starting bid", 7),
            }),
            flow = ns.Section("Posting", 2, {
                duration = option("select", "duration", "Duration", 1, { values = self.DurationNames(), sorting = DURATION_ORDER }),
                saveDuration = option("toggle", "saveDuration", "Remember duration", 2),
                autoNext = option("toggle", "autoNext", "Auto-Advance", 3,
                    { desc = "Selects the next sellable item in your bags after posting." }),
                reselect = option("toggle", "reselect", "Keep Selection", 4,
                    { desc = "Re-selects the same item after posting when Auto-Advance is off.",
                      disabled = function() return profile().autoNext end }),
                postChat = option("toggle", "postChat", "Post Chat Summary", 5,
                    { desc = "Prints a chat message when you post an auction." }),
                historyLength = option("range", "historyLength", "Saved posts per item", 6, { min = 1, max = 50, step = 1 }),
                bagSelect = option("select", "bagSelect", "Bag click shortcut", 7,
                    { values = BAG_SELECT, sorting = BAG_SELECT_ORDER }),
                cancelClick = option("toggle", "cancelClick", "Right-Click Cancel", 8,
                    { desc = "Right-click one of your own auctions in the price table to cancel it." }),
                buyClick = option("toggle", "buyClick", "Alt-Right-Click Buy", 9,
                    { desc = "Alt-right-click an auction in the price table to buy it." }),
            }),
            bag = ns.Section("Item list", 3, {
                showBag = option("toggle", "showBag", "Show bag list", 1),
                missingFavourites = option("toggle", "missingFavourites", "Show missing favorites", 2),
                iconSize = option("range", "iconSize", "Icon size", 3, { min = 24, max = 50, step = 1 }),
                splitPanels = option("toggle", "splitPanels", "Split history panel", 4,
                    { desc = "Shows price history beside current prices instead of switching tabs." }),
                unhide = { type = "execute", name = "Show hidden items", order = 5, func = function()
                    wipe(self.db.global.hidden)
                    if self.Selling.frame then self.Selling.Refresh() end
                end },
            }),
            keys = ns.Section("Keys", 4, {
                keyPost = option("input", "keyPost", "Post key", 1, { desc = "Key names as the game writes them: SPACE, SHIFT-SPACE, F5." }),
                keySkip = option("input", "keySkip", "Skip key", 2),
                keyPrev = option("input", "keyPrev", "Previous key", 3),
            }),
            quantity = ns.Section("Default quantity", 5, quantities),
        } },
        shopping = { type = "group", name = "Shopping", order = 4, args = {
            shopping = ns.Section("Settings", 1, {
                autoListSearch = option("toggle", "autoListSearch", "Auto-Search List", 1,
                    { desc = "Automatically searches the selected shopping list when you pick it." }),
                defaultList = option("select", "defaultList", "Default list", 2,
                    { values = function() return (listNames()) end,
                      sorting = function() local _, order = listNames(); return order end }),
                missingTerms = option("toggle", "missingTerms", "Show empty results", 3,
                    { desc = "Keep list items with no listings visible in search results." }),
                openSingle = option("toggle", "openSingle", "Auto-open single match", 3.5,
                    { desc = "Opens an item's auctions automatically when an exact search returns one match." }),
                buyWarn = option("toggle", "buyWarn", "Warn on price spike", 4,
                    { desc = "Warns when later units in a bulk buy cost sharply more than the first." }),
                confirmQuantity = option("toggle", "confirmQuantity", "Confirm bulk buys", 5,
                    { desc = "Requires typing the quantity to confirm buying materials." }),
                buyCharts = option("toggle", "buyCharts", "Show buy charts", 5.5),
                keyBuy = option("input", "keyBuy", "Buy Next key", 8,
                    { desc = "Opens the next item a list still needs, and buys it when pressed again." }),
            }),
        } },
        auctions = { type = "group", name = "Auctions", order = 5, args = {
            auctions = ns.Section("Settings", 1, {
                undercutAhead = option("range", "undercutAhead", "Undercut threshold", 1,
                    { min = 0, max = 1000, step = 1, desc = "Count an auction as undercut once at least this many units are ahead. 0: any cheaper item counts." }),
                undercutGear = option("toggle", "undercutGear", "Check gear & pets", 2),
                keyCancel = option("input", "keyCancel", "Cancel Next key", 3),
            }),
        } },
    } }
    -- The other files' settings: each extender gets the pages (args.selling.args.price.args and so on), the option
    -- builder used above and the function that returns the profile.
    for _, extend in ipairs(extenders) do extend(tree.args, option, profile) end
    return tree
end

---------------------------------------------------------------------------
-- Settings preview: the window with a shopping list open.
---------------------------------------------------------------------------
function S.info.preview(frame)
    local W = ns.Widgets
    local K = S.Kit
    local P = K.Palette()
    local v = frame.hstSuperAH
    if not v then
        v = W.Panel(frame, 242, 122)
        frame.hstSuperAH = v
        local x = 8
        for i, name in ipairs({ "Shopping", "Selling", "Auctions" }) do
            local tab = W.Text(v, "GameFontNormalSmall", i == 1 and W.C.accent or W.C.muted)
            tab:SetPoint("TOPLEFT", x, -7)
            tab:SetText(name)
            x = x + 54
        end
        local money = K.Text(v, "note", P.bright, "RIGHT")
        money:SetPoint("TOPRIGHT", -8, -7)
        money:SetText(K.Money(1234500))
        local rows = { { "Interface\\Icons\\INV_Misc_Herb_10", "Peacebloom", 2550, "1,204" },
            { "Interface\\Icons\\INV_Ingot_03", "Copper Bar", 11300, "388" },
            { "Interface\\Icons\\INV_Potion_51", "Healing Potion", 48000, "72" },
            { "Interface\\Icons\\INV_Fabric_Linen_01", "Linen Cloth", 900, "2,911" } }
        for i, row in ipairs(rows) do
            local y = -8 - i * 20
            local icon = W.Icon(v, row[1], 16)
            icon:SetPoint("TOPLEFT", 8, y)
            local name = W.Text(v, "GameFontHighlightSmall")
            name:SetPoint("LEFT", icon, "RIGHT", 5, 0)
            name:SetText(row[2])
            local price = K.Text(v, "note", P.text, "RIGHT")
            price:SetPoint("TOPRIGHT", v, "TOPRIGHT", -44, y - 2)
            price:SetText(K.Money(row[3]))
            local count = W.Text(v, "GameFontDisableSmall", nil, "RIGHT")
            count:SetPoint("TOPRIGHT", v, "TOPRIGHT", -8, y - 2)
            count:SetText(row[4])
        end
    end
    W.Column(frame, { v })
end
