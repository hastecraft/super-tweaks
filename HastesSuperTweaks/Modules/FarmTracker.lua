-- Farm Tracker: a panel with your farming session: how long it's run, the mobs killed and items looted, the gold from
-- quests and looted coin, what the loot is worth (in all and by quality), gold an hour and in all, and (with Instance
-- Tracker on) the instances entered today and this hour. Each character keeps its session through reloads and logouts,
-- and its stats by day, by zone and in all, which the panel's menu shows and can say in group or guild chat.
-- A session's clock counts time logged in and not paused; logging in after a while away, entering another zone (when
-- chosen), the menu or the settings start a new one.
-- Kills: the game says when you or your group kill something (PARTY_KILL). Until a character first hears that, a kill
-- is also a mob you tagged that is dead when its nameplate goes, or when your target's health changes; after it, those
-- events stop. Looted coin is read from the game's money loot messages, quest gold from the turn-in.
-- Loot is read from the game's "You receive loot" messages and valued by its quality, at what a vendor pays or its
-- auction price at that moment when that's more (from Super Auction House, or TradeSkillMaster without it), or what
-- disenchanting it brings when that's more and chosen, except items listed to count at vendor price or not at all.
-- Loot of a chosen quality or value can say so in chat, with a sound.
-- While on this costs the loot, money, quest and kill events (and the nameplate-removed, target and target health
-- events until a kill is heard), and a one-second tick that writes the time.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret = ns.IsSecret
local Widgets = ns.Widgets
local floor, max, min = math.floor, math.max, math.min

local F = HST:NewFeature("FarmTracker", {
    name = "Farm Tracker", category = "loot", order = 9, command = "farm", enabledByDefault = false,
    summary = "Shows the gold, loot and kills of your farming session on screen.",
    examples = { "price2", "alertQuality", "showQuality" },
    description = "Shows a panel with your farming session: time, mobs killed, items looted, gold and gold an hour. "
        .. "Right-click it out of combat for your stats, to pause or to start a new session. /hft shows or hides "
        .. "it. Move it in Edit Mode.",
})
ns.FarmTracker = F

F.PRICES = { vendor = "Vendor price", auction = "Auction price", none = "Don't count" }
F.PRICE_ORDER = { "vendor", "auction", "none" }
F.QUALITIES = { [-1] = "Off", [0] = "Poor", "Common", "Uncommon", "Rare", "Epic", "Legendary" }
F.QUALITY_ORDER = { -1, 0, 1, 2, 3, 4, 5 }
F.DEFAULT_X, F.DEFAULT_Y = -420, 120
F.defaults = { profile = {
    price0 = "vendor", price1 = "auction", price2 = "auction", price3 = "auction", price4 = "auction", price5 = "auction",
    disenchant = false, vendorItems = {}, ignoreItems = {},
    alertQuality = -1, alertValue = 0, alertSound = false,
    newAfter = 30, newZone = false, keepDays = 60, menu = true, hidden = false,
    showInstances = true, showKills = true, showItems = true, showQuests = true, showCoin = true, showLoot = true,
    showQuality = false, showRate = true, showTotal = true,
    x = F.DEFAULT_X, y = F.DEFAULT_Y, font = "Inter Semi Bold", fontSize = 12, outline = "OUTLINE", background = 0.6,
}, char = { history = { days = {}, zones = {} } }, global = {} }

function F:OnInitialize()
    self.db = HST.db:RegisterNamespace(self:GetName(), self.defaults)
    ns.OnProfile(self, "Apply")
end

local Number, Text = ns.Number, ns.Text

---------------------------------------------------------------------------
-- Stats. A session, a day, a zone and all time each keep the same counts: d (seconds counted), kills, items, quests
-- and coin (copper), loot (the loot's value in copper), q (the loot's value by quality), mobs (kills by name), and n
-- and v (count and value looted, by item ID). A session also has t (started, time()), s (last seen, time()), zone (the
-- zone it started in) and paused. Every count goes to the session, today, the zone you're in and all time at once.
---------------------------------------------------------------------------
local function NewStats()
    return { d = 0, kills = 0, items = 0, quests = 0, coin = 0, loot = 0, q = {}, mobs = {}, n = {}, v = {} }
end

local buckets = {} -- the stats every count goes to: the session, today, all time and (when known) the zone

local function Add(key, amount)
    for i = 1, #buckets do
        local b = buckets[i]
        b[key] = b[key] + amount
    end
end

local function AddTo(map, key, amount)
    for i = 1, #buckets do
        local t = buckets[i][map]
        t[key] = (t[key] or 0) + amount
    end
end

function F:Buckets()
    local h, s = self.db.char.history, self.session
    if not (h and s) then return end
    h.total = h.total or NewStats()
    local day = h.days[self.day]
    if not day then day = NewStats(); h.days[self.day] = day end
    buckets[1], buckets[2], buckets[3] = s, day, h.total
    local zone = self.zone
    if zone and zone ~= "" then
        local z = h.zones[zone]
        if not z then z = NewStats(); h.zones[zone] = z end
        buckets[4] = z
    else
        buckets[4] = nil
    end
end

-- Today's key, and when it ends.
function F:NewDay()
    self.day = date("%Y-%m-%d")
    local t = date("*t")
    self.dayEnds = time({ year = t.year, month = t.month, day = t.day + 1, hour = 0 })
    self:Buckets()
end

-- Forgets the days kept longer than chosen.
function F:Prune()
    local cutoff = date("%Y-%m-%d", time() - self.db.profile.keepDays * 86400)
    local days = self.db.char.history.days
    for key in pairs(days) do
        if key < cutoff then days[key] = nil end
    end
end

function F:ClearHistory()
    local h = self.db.char.history
    wipe(h.days)
    wipe(h.zones)
    h.total = NewStats()
    self:Buckets()
    if self.frame then self:Paint() end
end

---------------------------------------------------------------------------
-- The session
---------------------------------------------------------------------------
local ITEM_LOADED = "GET_ITEM_INFO_RECEIVED" -- heard only while a looted item's price is waited for
local pending = {} -- [item ID] = how many looted wait for the game to load the item

function F:NewSession()
    self:Save()
    local s = NewStats()
    s.t, s.s, s.zone = time(), time(), self.zone ~= "" and self.zone or nil
    self.db.char.session = s
    self.session, self.since = s, GetTime()
    self:DropPending()
    self:Buckets()
    if self.frame then self:Paint() end
end

-- Adds the time since the last look to the session and the stats with it, so a reload or a crash loses little.
function F:Save()
    local s = self.session
    if not s then return end
    local now = GetTime()
    if not s.paused then Add("d", now - self.since) end
    self.since = now
    s.s = time()
end

function F:Seconds()
    local s = self.session
    if not s then return 0 end
    return s.paused and s.d or s.d + (GetTime() - self.since)
end

function F:SetPaused(paused)
    local s = self.session
    if not s or (s.paused or false) == paused then return end
    self:Save()
    s.paused = paused or nil
    if self.frame then self:Paint() end
end

function F:Counting()
    local s = self.session
    return s and not s.paused
end

---------------------------------------------------------------------------
-- Kills
---------------------------------------------------------------------------
local function Kill(name)
    Add("kills", 1)
    if name then AddTo("mobs", name, 1) end
end

-- You or your group killed something. Players aren't counted; in dungeons and raids the game hides who died, and it
-- counts (in battlegrounds and arenas, the hidden ones are players).
function F:PartyKill(guid)
    if not self.db.global.partyKill then
        self.db.global.partyKill = true
        self:StopGuessing()
    end
    if not self:Counting() then return end
    if IsSecret(guid) then
        local _, kind = IsInInstance()
        if kind == "pvp" or kind == "arena" then return end
        return Kill(nil)
    end
    if type(guid) ~= "string" or guid:find("^Player%-") then return end
    Kill(Text(UnitNameFromGUID(guid)))
end

-- Until the game's kill event is heard: a mob you or your group tagged (or nobody did) that is dead.
local function Killed(unit)
    local dead = UnitIsDead(unit)
    if IsSecret(dead) or not dead then return false end
    local player = UnitIsPlayer(unit)
    if IsSecret(player) or player then return false end
    local denied = UnitIsTapDenied(unit)
    if IsSecret(denied) or denied then return false end
    local enemy = UnitCanAttack("player", unit)
    return not IsSecret(enemy) and enemy and true or false
end

-- A nameplate went: a dead mob's does when it dies. Your target's death counts once, by this or by its health.
function F:PlateGone(unit)
    if not (self:Counting() and Killed(unit)) then return end
    local target = UnitIsUnit(unit, "target")
    if not IsSecret(target) and target then
        if self.targetDone then return end
        self.targetDone = true
    end
    Kill(Text(UnitName(unit)))
end

-- A new target that's dead already (a corpse to loot) isn't a kill.
function F:TargetChanged()
    local dead = UnitIsDead("target")
    self.targetDone = IsSecret(dead) or dead and true or false
end

function F:TargetHealth()
    if self.targetDone or not (self:Counting() and Killed("target")) then return end
    self.targetDone = true
    Kill(Text(UnitName("target")))
end

local GUESS_EVENTS = { "NAME_PLATE_UNIT_REMOVED", "PLAYER_TARGET_CHANGED", "UNIT_HEALTH" }
function F:StopGuessing()
    local events = self.events
    if not events then return end
    for _, event in ipairs(GUESS_EVENTS) do events:UnregisterEvent(event) end
end

---------------------------------------------------------------------------
-- Loot
---------------------------------------------------------------------------
local LOOT = (LOOT_ITEM_SELF or "You receive loot: %s."):match("^(.-)%%s")
local LootCount = ns.InstanceTracker.LootCount

-- TradeSkillMaster's market value in copper, when that addon is loaded: nil without it or without a price. Its item
-- keys ("i:2589") are kept, so a loot builds no string.
local tsmKeys = {}
local function TSMValue(id, link)
    local api = TSM_API
    if type(api) ~= "table" or not api.GetCustomPriceValue then return nil end
    local key = tsmKeys[id]
    if not key then
        key = "i:" .. id
        tsmKeys[id] = key
    end
    -- Gear with a suffix has its own key, by its link.
    if link and api.ToItemString then
        local ok, own = pcall(api.ToItemString, link)
        if ok and type(own) == "string" then key = own end
    end
    local ok, value = pcall(api.GetCustomPriceValue, "dbmarket", key)
    if ok and type(value) == "number" and value > 0 then return value end
    return nil
end

-- What an item counts for, by its quality's price or its list: nil while the game hasn't loaded the item.
function F:Value(id, link)
    local name, _, quality, _, _, _, _, _, _, _, price = C_Item.GetItemInfo(id)
    if name == nil then return nil end
    quality = Number(quality) or 1
    local p = self.db.profile
    if p.ignoreItems[id] then return 0, quality end
    local vendor = Number(price) or 0
    local source = p.vendorItems[id] and "vendor" or p["price" .. quality] or "vendor"
    if source == "none" then return 0, quality end
    local value = vendor
    if source == "auction" then
        -- Gear with a suffix has its own price, by its link. Counts only when it's more than a vendor pays.
        local market = link and ns.AuctionValue(link) or ns.AuctionValue(id) or TSMValue(id, link)
        if market and market > vendor then value = market end
    end
    -- Gear that brings more disenchanted counts at that, unless it's listed to count at vendor price.
    if p.disenchant and quality >= 2 and not p.vendorItems[id] then
        local disenchant = ns.DisenchantValue(link or ("item:" .. id))
        if disenchant and disenchant > value then value = disenchant end
    end
    return value, quality
end

-- Counts what the loot is worth, and says so when it's of the quality or value chosen.
function F:Worth(id, link, count, value, quality)
    value = value * count
    if value > 0 then
        Add("loot", value)
        AddTo("q", quality, value)
        AddTo("v", id, value)
    end
    local p = self.db.profile
    if (p.alertQuality >= 0 and quality >= p.alertQuality) or (p.alertValue > 0 and value >= p.alertValue * 10000) then
        link = link or select(2, C_Item.GetItemInfo(id)) or ("item:" .. id)
        HST:Print(link .. (count > 1 and " x" .. count or "") .. (value > 0 and "  " .. ns.Money(value) or ""))
        if p.alertSound then ns.RaidWarningSound() end
    end
end

function F:Loot(message)
    if not self:Counting() or message:find(LOOT, 1, true) ~= 1 then return end
    local id = tonumber(message:match("item:(%d+)"))
    if not id then return end
    local count = LootCount(message)
    Add("items", count)
    AddTo("n", id, count)
    local link = message:match("(|c.-|Hitem:.-|h|r)")
    local value, quality = self:Value(id, link)
    if value then return self:Worth(id, link, count, value, quality) end
    -- Asking made the game load it, and it says when it has.
    if not next(pending) then self.events:RegisterEvent(ITEM_LOADED) end
    pending[id] = (pending[id] or 0) + count
end

-- success false: the game couldn't load it, and it's counted at nothing.
function F:ItemLoaded(id, success)
    local count = pending[id]
    if not count then return end
    local value, quality = self:Value(id)
    if value == nil and success ~= false then return end
    pending[id] = nil
    if not next(pending) then self.events:UnregisterEvent(ITEM_LOADED) end
    if value then self:Worth(id, nil, count, value, quality) end
end

function F:DropPending()
    if not next(pending) then return end
    wipe(pending)
    if self.events then self.events:UnregisterEvent(ITEM_LOADED) end
end

---------------------------------------------------------------------------
-- Gold: the game's money loot messages ("You loot 3 Silver", "Your share of the loot is ..."), and quests' money.
---------------------------------------------------------------------------
local function AmountPattern(text, fallback) return "(%d+)" .. (text or fallback):gsub("^%%d", ""):gsub("%%", "%%%%") end
local GOLD = AmountPattern(GOLD_AMOUNT, "%d Gold")
local SILVER = AmountPattern(SILVER_AMOUNT, "%d Silver")
local COPPER = AmountPattern(COPPER_AMOUNT, "%d Copper")
local function Prefix(text, fallback) return ((text or fallback):match("^(.-)%%s")) end
local YOU_LOOT = Prefix(YOU_LOOT_MONEY, "You loot %s")
local YOUR_SHARE = Prefix(LOOT_MONEY_SPLIT, "Your share of the loot is %s.")

function F:Coin(message)
    if not self:Counting() then return end
    -- Yours only: the game says other players' coin loot too ("Thrall loots 3 Silver.").
    if message:find(YOU_LOOT, 1, true) ~= 1 and message:find(YOUR_SHARE, 1, true) ~= 1 then return end
    -- A guild's cut is said after the share, in brackets.
    local cut = message:find("(", 1, true)
    if cut then message = message:sub(1, cut - 1) end
    local copper = (tonumber(message:match(GOLD)) or 0) * 10000 + (tonumber(message:match(SILVER)) or 0) * 100
        + (tonumber(message:match(COPPER)) or 0)
    if copper > 0 then Add("coin", copper) end
end

function F:Quest(money)
    money = Number(money)
    if not money or money <= 0 or not self:Counting() then return end
    Add("quests", money)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local EVENTS = { "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_LOGOUT", "CHAT_MSG_LOOT", "CHAT_MSG_MONEY",
    "QUEST_TURNED_IN", "PARTY_KILL", "NAME_PLATE_UNIT_REMOVED", "PLAYER_TARGET_CHANGED" }

ns.Listen(F, EVENTS, function(self, event, a, b, c)
    if event == "CHAT_MSG_LOOT" then
        if not IsSecret(a) and type(a) == "string" then self:Loot(a) end
        return
    end
    if event == "PARTY_KILL" then return self:PartyKill(b) end
    if event == "NAME_PLATE_UNIT_REMOVED" then return self:PlateGone(a) end
    if event == "UNIT_HEALTH" then return self:TargetHealth() end
    if event == "PLAYER_TARGET_CHANGED" then return self:TargetChanged() end
    if event == "CHAT_MSG_MONEY" then
        if not IsSecret(a) and type(a) == "string" then self:Coin(a) end
        return
    end
    if event == "QUEST_TURNED_IN" then return self:Quest(c) end
    if event == ITEM_LOADED then
        if not IsSecret(a) then self:ItemLoaded(a, not IsSecret(b) and b) end
        return
    end
    if event == "PLAYER_REGEN_DISABLED" then return self:Mouse(true) end
    if event == "PLAYER_REGEN_ENABLED" then return self:Mouse(false) end
    if event == "PLAYER_LOGOUT" then return self:Save() end
    if event == "PLAYER_ENTERING_WORLD" then
        -- The game may not have known your name at login: the session and stats read then weren't this character's.
        HST:EnsureCharacterKey()
        if self.session ~= self.db.char.session then self:Resume() end
    end
    -- Entering the world or a zone.
    self:Zone()
end)

-- Goes on with this character's session, or starts one: a session left as long ago as the setting says is over (at 0,
-- even one left this very second).
function F:Resume()
    self.session = nil
    self:NewDay()
    self:Prune()
    self:Zone(true)
    local s, now = self.db.char.session, time()
    if not s or not s.q or now - (s.s or 0) >= self.db.profile.newAfter * 60 then
        self:NewSession()
    else
        self.session, self.since = s, GetTime()
        self:Buckets()
    end
end

function F:OnListen()
    self:Resume()
    if self.db.global.partyKill then
        self:StopGuessing()
    else
        self.events:RegisterUnitEvent("UNIT_HEALTH", "target")
        self:TargetChanged()
    end
    if not self.onTick then self.onTick = function() self:Tick() end end
    if not self.ticker then self.ticker = C_Timer.NewTicker(1, self.onTick) end
    self:Apply()
end

function F:OnUnlisten()
    self:Save()
    if self.ticker then self.ticker:Cancel(); self.ticker = nil end
    self:DropPending()
    self.clickable = false
    self:Apply()
end

-- The zone you're in. Entering another starts a new session, when chosen (not while just logging in).
function F:Zone(login)
    local name = GetRealZoneText()
    if IsSecret(name) or type(name) ~= "string" then name = "" end
    if name == self.zone then return end
    -- The time so far goes to the zone you were in.
    if not login then self:Save() end
    local known = self.zone and self.zone ~= ""
    self.zone = name
    local s = self.session
    if name ~= "" and s and not login then
        if not s.zone then
            s.zone = name
        elseif s.zone ~= name and known and self.db.profile.newZone then
            return self:NewSession()
        end
    end
    self:Buckets()
end

---------------------------------------------------------------------------
-- Instances, from Instance Tracker while it's on: entered today, this hour, and the seconds until the hour's count
-- next drops. Counted again every few seconds and when a place frees.
---------------------------------------------------------------------------
local RECOUNT = 5
local hourTimes = {}
function F:Instances(now)
    local tracker = ns.InstanceTracker
    if not (tracker and tracker.db and tracker:Recording()) then
        self.hour = nil
        return
    end
    local wait = self.freeAt and self.freeAt - now
    if self.hour and self.counted and now - self.counted < RECOUNT and not (wait and wait < 0) then return end
    self.counted = now
    self.dayCount = tracker:Entries(86400)
    local hour = tracker:Entries(3600, hourTimes)
    self.hour, self.limit = hour, tracker.db.profile.limitHour
    self.freeAt = hour > 0 and hourTimes[1] + 3600 or nil
end

---------------------------------------------------------------------------
-- The panel: the zone and the session's clock, then a row for each number chosen, its name on the left and its value
-- on the right. Text is set only when it changed.
---------------------------------------------------------------------------
local PAD, GAP = 6, 2
local GREEN, ORANGE, GREY = "|cff40e040", "|cffff9933", "|cff9d9d9d"
-- key, name, setting, quality (rows of the loot's value by quality show only when it has some)
local ROWS = {
    { "instances", "Instances", "showInstances" },
    { "kills", "Mobs killed", "showKills" },
    { "items", "Items looted", "showItems" },
    { "quests", "Quest gold", "showQuests" },
    { "coin", "Looted gold", "showCoin" },
    { "loot", "Loot value", "showLoot" },
    { "q0", F.QUALITIES[0], "showQuality", 0 },
    { "q1", F.QUALITIES[1], "showQuality", 1 },
    { "q2", F.QUALITIES[2], "showQuality", 2 },
    { "q3", F.QUALITIES[3], "showQuality", 3 },
    { "q4", F.QUALITIES[4], "showQuality", 4 },
    { "q5", F.QUALITIES[5], "showQuality", 5 },
    { "rate", "Gold an hour", "showRate" },
    { "total", "Total gold", "showTotal" },
}
local MONEY_ROWS = { quests = true, coin = true, loot = true, rate = true, total = true, q0 = true, q1 = true, q2 = true,
    q3 = true, q4 = true, q5 = true }
-- Goes up when money changes between coins and letters, so every panel writes its money again.
local moneyStyle = 0

local function Set(text, value)
    if text.hstText == value then return end
    text.hstText = value
    text:SetText(value)
end

local function Clock(seconds) return ns.Clock(floor(seconds), true) end

local function NewText(v, justify)
    -- A font from the start: the game refuses text on a font string without one, and names are set before Style runs.
    local text = v:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetJustifyH(justify)
    text:SetWordWrap(false)
    v.texts[#v.texts + 1] = text
    return text
end

local function NewPanel(parent, name)
    local v = CreateFrame("Frame", name, parent)
    v.bg = v:CreateTexture(nil, "BACKGROUND")
    v.bg:SetAllPoints()
    v.texts, v.rows = {}, {}
    v.clock = NewText(v, "RIGHT")
    v.zone = NewText(v, "LEFT")
    v.zone:SetTextColor(0.25, 0.88, 0.25)
    v.clock:SetTextColor(0.25, 0.88, 0.25)
    for i, def in ipairs(ROWS) do
        local row = { key = def[1], setting = def[3], quality = def[4], bit = 2 ^ (i - 1), name = NewText(v, "LEFT"),
            value = NewText(v, "RIGHT") }
        row.name:SetText(def[2])
        local color = ns.QualityColor(row.quality)
        if color then row.name:SetTextColor(color.r, color.g, color.b) end
        v.rows[i] = row
    end
    return v
end

-- The panel's font, background and width: wide enough for the longest name beside a large sum of gold.
local function Style(v, p)
    local font, flags = ns.Media("font", p.font), ns.OutlineFlags(p.outline)
    for _, text in ipairs(v.texts) do
        ns.SetFontShadow(text, flags == "")
        ns.SetFont(text, font, p.fontSize, flags)
    end
    v.bg:SetColorTexture(0, 0, 0, p.background)
    local nameWidth = 0
    for _, row in ipairs(v.rows) do nameWidth = max(nameWidth, row.name:GetStringWidth()) end
    -- The width is measured in a row's own text, which leaves the widest money sitting in it: the row that lent
    -- it has to forget what it shows, or its own line is never put back (see Paint's caches).
    local lender = v.rows[1]
    local probe = lender.value
    probe:SetText(ns.Money(99999999, p.fontSize))
    local valueWidth = probe:GetStringWidth()
    probe.hstText = nil
    lender.day, lender.hour, lender.limit, lender.wait, lender.number = nil, nil, nil, nil, nil
    v.fontSize, v.rowHeight = p.fontSize, floor(p.fontSize + GAP + 0.5)
    v:SetWidth(floor(PAD * 2 + nameWidth + 16 + valueWidth + 0.5))
    v.layout = nil
    for _, row in ipairs(v.rows) do row.shown = nil end
    v.moneyStyle = nil
end

-- Places the rows shown (a mask of them) under the zone and clock.
local function Layout(v, mask)
    if v.layout == mask then return end
    v.layout = mask
    local h = v.rowHeight
    v.clock:ClearAllPoints()
    v.clock:SetPoint("TOPRIGHT", -PAD, -PAD)
    v.zone:ClearAllPoints()
    v.zone:SetPoint("TOPLEFT", PAD, -PAD)
    v.zone:SetPoint("RIGHT", v.clock, "LEFT", -8, 0)
    local y = -PAD - h
    for _, row in ipairs(v.rows) do
        local shown = mask % (row.bit * 2) >= row.bit
        if shown then
            row.value:ClearAllPoints()
            row.value:SetPoint("TOPRIGHT", -PAD, y)
            row.name:ClearAllPoints()
            row.name:SetPoint("TOPLEFT", PAD, y)
            y = y - h
        end
        if shown ~= row.shown then
            -- A row that comes in while the panel is up (loot of a quality not seen yet) fades in.
            local arriving = shown and row.shown == false
            row.shown = shown
            row.name:SetShown(shown)
            row.value:SetShown(shown)
            if arriving then
                Widgets.Arrive(row.name)
                Widgets.Arrive(row.value)
            end
        end
    end
    v:SetHeight(-y + PAD - GAP)
end

-- What the panel shows (live, or a sample): d.zone, d.seconds, d.paused, d.day, d.hour, d.limit, d.wait (or no d.hour
-- without Instance Tracker), d.kills, d.items, d.quests, d.coin, d.loot, d.q0 to d.q5, d.rate, d.total.
local function Paint(v, p, d)
    if v.moneyStyle ~= moneyStyle then
        v.moneyStyle = moneyStyle
        for _, row in ipairs(v.rows) do row.number = nil end
    end
    Set(v.zone, d.zone)
    local seconds = floor(d.seconds)
    if v.seconds ~= seconds then
        v.seconds = seconds
        v.clock:SetText(Clock(seconds))
    end
    local paused = d.paused or false
    if v.paused ~= paused then
        v.paused = paused
        if paused then v.clock:SetTextColor(0.62, 0.62, 0.62) else v.clock:SetTextColor(0.25, 0.88, 0.25) end
    end
    local mask = 0
    for _, row in ipairs(v.rows) do
        local key = row.key
        if p[row.setting] and (key ~= "instances" or d.hour) and (not row.quality or d[key] > 0) then
            mask = mask + row.bit
            if key == "instances" then
                -- Repainted every second while the panel shows, and almost always the same line: built only when
                -- one of the numbers in it moved.
                local wait = d.wait or false
                if row.day ~= d.day or row.hour ~= d.hour or row.limit ~= d.limit or row.wait ~= wait then
                    row.day, row.hour, row.limit, row.wait = d.day, d.hour, d.limit, wait
                    local full = d.hour >= d.limit
                    local waitText = wait and ("  " .. (full and ORANGE or GREY)
                        .. ("%d:%02d"):format(floor(wait / 60), wait % 60) .. "|r") or ""
                    Set(row.value, ("%d today, %s%d/%d|r%s"):format(d.day, full and ORANGE or GREEN,
                        d.hour, d.limit, waitText))
                end
            else
                local number = d[key]
                -- Written at once, not rolled: loot comes in every few seconds while farming, and a roll each
                -- time would run a frame handler for most of every second the panel shows.
                if row.number ~= number then
                    row.number = number
                    Set(row.value, MONEY_ROWS[key] and ns.Money(number, v.fontSize) or tostring(number))
                end
            end
        end
    end
    Layout(v, mask)
end

ns.OnMoneyStyle(function()
    moneyStyle = moneyStyle + 1
    if F.frame and F.frame:IsShown() then F:Paint() end
end)

local live = {}
function F:Paint()
    local f, s = self.frame, self.session
    if not (f and s) then return end
    local now = time()
    local seconds = self:Seconds()
    self:Instances(now)
    live.zone, live.seconds, live.paused = self.zone or "", seconds, s.paused
    live.day, live.hour, live.limit = self.dayCount, self.hour, self.limit
    live.wait = self.hour and self.freeAt and max(0, self.freeAt - now) or nil
    live.kills, live.items, live.quests, live.coin, live.loot = s.kills, s.items, s.quests, s.coin, s.loot
    local q = s.q
    live.q0, live.q1, live.q2, live.q3, live.q4, live.q5 = q[0] or 0, q[1] or 0, q[2] or 0, q[3] or 0, q[4] or 0, q[5] or 0
    live.total = s.quests + s.coin + s.loot
    -- An hour's rate once the session has run a minute.
    live.rate = seconds >= 60 and floor(live.total * 3600 / seconds) or 0
    Paint(f, self.db.profile, live)
end

function F:Tick()
    self:Save()
    if self.dayEnds and time() >= self.dayEnds then
        self:NewDay()
        self:Prune()
    end
    if self.frame and self.frame:IsShown() then self:Paint() end
end

function F:CreateFrame()
    local f = NewPanel(UIParent, "HastesSuperTweaksFarmTracker")
    f:SetFrameStrata("LOW")
    f:SetClampedToScreen(true)
    f:Hide()
    self.frame = f
    return f
end

local function Place(f, p)
    f:ClearAllPoints()
    f:SetPoint("CENTER", UIParent, "CENTER", p.x, p.y)
end

---------------------------------------------------------------------------
-- The menu: a right-click on the panel, out of combat. Stats for the session, today, this zone, all time, and each day
-- and zone kept, with the mobs killed and items looted most, and a line to say in group or guild chat.
---------------------------------------------------------------------------
local LIST_MOST = 20

-- Money as plain text, for chat.
local function Plain(copper)
    copper = floor(copper)
    local g, s, c = floor(copper / 10000), floor(copper / 100) % 100, copper % 100
    if g > 0 then return ("%dg %ds %dc"):format(g, s, c) end
    if s > 0 then return ("%ds %dc"):format(s, c) end
    return c .. "c"
end

local function Total(b) return b.quests + b.coin + b.loot end
local function Rate(b) return b.d >= 60 and floor(Total(b) * 3600 / b.d) or 0 end

local function Report(label, b, channel)
    C_ChatInfo.SendChatMessage(("Farm Tracker, %s: %s, %d mobs killed, %d items looted, %s in all, %s an hour"):format(
        label, Clock(b.d), b.kills, b.items, Plain(Total(b)), Plain(Rate(b))), channel)
end

-- Keys of a count table, most first.
local function Most(counts)
    local keys = {}
    for key in pairs(counts) do keys[#keys + 1] = key end
    table.sort(keys, function(x, y) return counts[x] > counts[y] end)
    return keys
end

local function Title(menu, text)
    if menu.CreateTitle then return menu:CreateTitle(text) end
    return menu:CreateButton(text)
end

-- What a set of stats' menu lists under its time.
local function FillStats(menu, label, b)
    Title(menu, ("Mobs killed: %d"):format(b.kills))
    Title(menu, ("Items looted: %d"):format(b.items))
    Title(menu, "Quest gold: " .. ns.Money(b.quests))
    Title(menu, "Looted gold: " .. ns.Money(b.coin))
    Title(menu, "Loot value: " .. ns.Money(b.loot))
    for quality = 0, 5 do
        local value = b.q[quality]
        if value and value > 0 then Title(menu, F.QUALITIES[quality] .. ": " .. ns.Money(value)) end
    end
    Title(menu, "Gold an hour: " .. ns.Money(Rate(b)))
    Title(menu, "Total gold: " .. ns.Money(Total(b)))
    if next(b.mobs) then
        local mobs = menu:CreateButton("Mobs killed")
        for i, mob in ipairs(Most(b.mobs)) do
            if i > LIST_MOST then break end
            Title(mobs, ("%s: %d"):format(mob, b.mobs[mob]))
        end
    end
    if next(b.n) then
        local items = menu:CreateButton("Items looted")
        local worth = {}
        for id in pairs(b.n) do worth[id] = b.v[id] or 0 end
        for i, id in ipairs(Most(worth)) do
            if i > LIST_MOST then break end
            -- Asking makes the game load an item it hasn't yet; it has by the time this list opens, so the line takes
            -- its name then.
            local link = select(2, C_Item.GetItemInfo(id))
            local tail = (" x%d  %s"):format(b.n[id], ns.Money(worth[id]))
            local title = Title(items, (link or ("item:" .. id)) .. tail)
            if not link and title and title.AddInitializer then
                title:AddInitializer(function(frame)
                    local loaded = select(2, C_Item.GetItemInfo(id))
                    if loaded and frame.fontString then frame.fontString:SetTextToFit(loaded .. tail) end
                end)
            end
        end
    end
    local say = menu:CreateButton("Say in chat")
    local function channel(text, chat, allowed)
        local button = say:CreateButton(text, function() Report(label, b, chat) end)
        if not allowed and button.SetEnabled then button:SetEnabled(false) end
    end
    channel("Party", "PARTY", IsInGroup())
    channel("Raid", "RAID", IsInRaid())
    channel("Guild", "GUILD", IsInGuild())
end

-- One set of stats: its numbers, its mobs and items, and where to say it. There's one for every day and zone kept, so
-- the time alone is there from the start (the game draws a submenu's arrow only for one with a line), and the rest is
-- listed when it's first pointed at, before the game opens it.
local function StatsMenu(root, name, label, b)
    local menu = root:CreateButton(name)
    Title(menu, Clock(b == F.session and F:Seconds() or b.d))
    local filled = false
    menu:SetOnEnter(function()
        if filled then return end
        filled = true
        FillStats(menu, label, b)
    end)
end

function F:OpenMenu()
    if InCombatLockdown() or not (MenuUtil and MenuUtil.CreateContextMenu) or not self.session then return end
    self:Save()
    MenuUtil.CreateContextMenu(self.frame, function(_, root)
        Title(root, self.info.name)
        root:CreateButton("New session", function() if not InCombatLockdown() then self:NewSession() end end)
        local s = self.session
        root:CreateButton(s.paused and "Resume" or "Pause", function() self:SetPaused(not s.paused) end)
        local h = self.db.char.history
        StatsMenu(root, "This session", "this session", s)
        if h.days[self.day] then StatsMenu(root, "Today", "today", h.days[self.day]) end
        if self.zone ~= "" and h.zones[self.zone] then StatsMenu(root, "This zone", self.zone, h.zones[self.zone]) end
        if h.total then StatsMenu(root, "All time", "all time", h.total) end
        if next(h.days) then
            local days = root:CreateButton("Days")
            local keys = {}
            for key in pairs(h.days) do keys[#keys + 1] = key end
            table.sort(keys, function(x, y) return x > y end)
            for _, key in ipairs(keys) do StatsMenu(days, key, key, h.days[key]) end
        end
        if next(h.zones) then
            local zones = root:CreateButton("Zones")
            local gold = {}
            for zone, b in pairs(h.zones) do gold[zone] = Total(b) end
            for _, zone in ipairs(Most(gold)) do StatsMenu(zones, zone, zone, h.zones[zone]) end
        end
    end)
end

local function OnMouseUp(_, button)
    if button == "RightButton" and not F.editMode then F:OpenMenu() end
end

-- The panel takes right-clicks while that's chosen and you're out of combat; the rest of the time, and for every other
-- button, clicks reach the world behind it. `combat`: entering (true) or leaving (false) a fight, when an event says so.
function F:Mouse(combat)
    local wanted = self:IsEnabled() and self.db.profile.menu or false
    local events = self.events
    if events and wanted ~= (self.clickable or false) then
        self.clickable = wanted
        if wanted then
            events:RegisterEvent("PLAYER_REGEN_DISABLED")
            events:RegisterEvent("PLAYER_REGEN_ENABLED")
        else
            events:UnregisterEvent("PLAYER_REGEN_DISABLED")
            events:UnregisterEvent("PLAYER_REGEN_ENABLED")
        end
    end
    local f = self.frame
    if not f then return end
    if combat == nil then combat = InCombatLockdown() end
    local clicks = wanted and not combat or false
    if clicks == (f.clicks or false) then return end
    f.clicks = clicks
    if clicks and not f.clicked then
        f.clicked = true
        f:SetScript("OnMouseUp", OnMouseUp)
        if f.SetPassThroughButtons then f:SetPassThroughButtons("LeftButton", "MiddleButton", "Button4", "Button5") end
    end
    f:SetMouseClickEnabled(clicks)
end

-- Settings changed, the profile did, or this was turned on or off.
function F:Apply()
    local on = self:IsEnabled()
    if on and not self.UpdateEditMode then ns.EditMode.Add(self) end
    local f = self.frame
    if on then
        f = f or self:CreateFrame()
        local p = self.db.profile
        Style(f, p)
        Place(f, p)
        self.counted = nil
        -- Hidden, the session still counts; only the panel goes.
        if p.hidden then
            f:Hide()
        else
            f:Show()
            self:Paint()
        end
    elseif f then
        f:Hide()
    end
    self:Mouse()
    if self.UpdateEditMode then self:UpdateEditMode(on and nil) end
end

-- /hft shows or hides the panel ("show" and "hide" choose which); with "settings", the settings. /hst farm takes the
-- same words, and on its own opens the settings.
local function Command(rest)
    rest = ns.Trim((rest or ""):lower())
    if rest == "settings" then return HST:OpenSettings("FarmTracker") end
    if not F:IsEnabled() then return HST:Print("Farm Tracker is off.") end
    local p = F.db.profile
    if rest == "show" then p.hidden = false elseif rest == "hide" then p.hidden = true else p.hidden = not p.hidden end
    F:Apply()
    HST:RefreshSettings()
end
HST.commands.farm = function(rest)
    if (rest or ""):match("^%s*$") then return HST:OpenSettings("FarmTracker") end
    Command(rest)
end
SLASH_HSTFARM1 = "/hft"
SlashCmdList.HSTFARM = Command

function F:EditFrame() return self:IsEnabled() and not self.db.profile.hidden and self.frame or nil end
function F:GetPosition() local p = self.db.profile; return p.x, p.y end
function F:SetPosition(x, y) local p = self.db.profile; p.x, p.y = floor(x + 0.5), floor(y + 0.5) end
function F:EditSize() local f = self.frame; return f:GetWidth(), f:GetHeight() end
function F:EditPlace(x, y)
    local f = self.frame
    f:ClearAllPoints()
    f:SetPoint("CENTER", UIParent, "CENTER", x, y)
end
function F:ApplyEditMode()
    if self.frame then Place(self.frame, self.db.profile) end
end

ns.LazyOptions(F, function(m)
    local function apply() m:Apply() end
    local profile, option = ns.OptionsFor(m, apply)
    local function off() return not m:IsEnabled() end
    local function items(list, name, order)
        return { type = "items", name = name, order = order,
            get = function() return profile()[list] end,
            add = function(_, id) local p = profile(); p.vendorItems[id], p.ignoreItems[id] = nil, nil; p[list][id] = true end,
            remove = function(_, id) profile()[list][id] = nil end }
    end
    local prices = {}
    for quality = 0, 5 do
        prices["price" .. quality] = option("select", "price" .. quality, m.QUALITIES[quality], quality + 1,
            { values = m.PRICES, sorting = m.PRICE_ORDER, desc = quality == 1
                and "Auction prices come from Super Auction House or TradeSkillMaster. An item counts at its vendor "
                    .. "price when that's higher."
                or nil })
    end
    prices.disenchant = option("toggle", "disenchant", "Use disenchant value", 7,
        { desc = "Counts an item's disenchant value when it's higher than its auction or vendor price. Needs Super Auction House on, for the materials' prices." })
    prices.vendorItems = items("vendorItems", "Vendor-Price Items", 8)
    prices.ignoreItems = items("ignoreItems", "Ignored Items", 9)
    return { name = m.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            session = ns.Section("Session", 1, {
                new = { type = "execute", name = "New Session", order = 1, func = function() m:NewSession() end,
                    disabled = off },
                paused = { type = "toggle", name = "Pause Session", order = 2, disabled = off,
                    get = function() return m.session and m.session.paused or false end,
                    set = function(_, value) m:SetPaused(value) end },
                menu = option("toggle", "menu", "Right-Click Menu", 3,
                    { desc = "Right-click the panel out of combat to open its menu." }),
                newAfter = ns.Option(profile, "range", "newAfter", "Logout Split (min)", 4,
                    { min = 0, max = 720, step = 5,
                        desc = "Starts a new session after being logged out this many minutes. 0: every login and reload starts one." }),
                newZone = ns.Option(profile, "toggle", "newZone", "Split on Zone Change", 5,
                    { desc = "Entering another zone starts a new session." }),
                hidden = option("toggle", "hidden", "Hide Panel", 6,
                    { desc = "The session keeps counting. /hft shows or hides the panel too." }),
            }),
            rows = ns.Section("Rows", 2, {
                showInstances = option("toggle", "showInstances", "Instance Counts", 1,
                    { desc = "Shows instances entered today and this hour. Needs Instance Tracker on." }),
                showKills = option("toggle", "showKills", "Mobs killed", 2),
                showItems = option("toggle", "showItems", "Items looted", 3),
                showQuests = option("toggle", "showQuests", "Quest gold", 4),
                showCoin = option("toggle", "showCoin", "Looted gold", 5),
                showLoot = option("toggle", "showLoot", "Loot value", 6),
                showQuality = option("toggle", "showQuality", "Value by Quality", 7),
                showRate = option("toggle", "showRate", "Gold per Hour", 8),
                showTotal = option("toggle", "showTotal", "Total gold", 9),
            }),
            prices = ns.Section("Prices", 3, prices),
            alerts = ns.Section("Alerts", 4, {
                alertQuality = ns.Option(profile, "select", "alertQuality", "Loot Chat Quality", 1,
                    { values = m.QUALITIES, sorting = m.QUALITY_ORDER,
                        desc = "Items of this quality or better are named in chat as you loot them." }),
                alertValue = ns.Option(profile, "range", "alertValue", "Loot Chat Min (gold)", 2,
                    { min = 0, max = 500, step = 1,
                        desc = "Items worth at least this much are named in chat too, whatever their quality. 0: off." }),
                alertSound = ns.Option(profile, "toggle", "alertSound", "Raid Warning Sound", 3,
                    { desc = "When an item is named in chat." }),
            }),
            history = ns.Section("History", 5, {
                keepDays = ns.Option(profile, "range", "keepDays", "Days to keep", 1,
                    { min = 7, max = 365, step = 1 }),
                clear = { type = "execute", name = "Clear history", order = 2, confirm = true, disabled = off,
                    func = function() m:ClearHistory() end },
            }),
            look = ns.Section("Text", 6, {
                font = ns.MediaOption(profile, "font", "font", "Font", 1, nil, apply),
                fontSize = option("range", "fontSize", "Size", 2, { min = 8, max = 24, step = 1 }),
                outline = option("select", "outline", "Outline", 3, ns.With({ desc = ns.OutlineDesc() },
                    ns.OutlineChoices("Drop shadow"))),
                background = option("range", "background", "Background opacity", 4,
                    { min = 0, max = 1, step = 0.05, isPercent = true }),
                reset = ns.ResetPositionOption(5, function()
                    local p = m.db.profile
                    p.x, p.y = m.DEFAULT_X, m.DEFAULT_Y
                    apply()
                end),
            }),
        } },
    } }
end)

---------------------------------------------------------------------------
-- Settings preview: the panel, with a sample session.
---------------------------------------------------------------------------
local SAMPLE = { zone = "Zul'Farrak", seconds = 2680, day = 12, hour = 4, limit = 5, wait = 1847, kills = 186,
    items = 94, quests = 0, coin = 10482, loot = 19649, q0 = 4211, q1 = 1320, q2 = 14118, q3 = 0, q4 = 0, q5 = 0 }
SAMPLE.total = SAMPLE.quests + SAMPLE.coin + SAMPLE.loot
SAMPLE.rate = floor(SAMPLE.total * 3600 / SAMPLE.seconds)
function F.info.preview(frame)
    local W = ns.Widgets
    local v = frame.hstFarm
    if not v then
        v = NewPanel(frame)
        frame.hstFarm = v
        v.parts = { v }
    end
    local p = F.db.profile
    Style(v, p)
    Paint(v, p, SAMPLE)
    v:SetScale(min(1, (W.PREVIEW_HEIGHT - 8) / v:GetHeight(), (W.PREVIEW_WIDTH - 8) / v:GetWidth()))
    W.Column(frame, v.parts)
end
