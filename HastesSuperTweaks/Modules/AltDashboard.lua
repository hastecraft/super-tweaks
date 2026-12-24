-- Alt Dashboard: lightweight account-wide ledger tracking per-alt gold, live projected rested XP % (with 150% cap
-- highlights), profession cooldowns, mail expiry warnings, and active raid lockouts. Zero heavy item-database bloat.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret = ns.IsSecret
local W = ns.Widgets

local M = HST:NewFeature("AltDashboard", {
    name = "Alt Dashboard", category = "interface", order = 11, command = "alts", enabledByDefault = false,
    summary = "Shows every character's gold, rested XP, cooldowns, mail and lockouts.",
    examples = { "mailWarnDays", "loginWarn", "sortBy" },
    description = "Opens a window with every character's gold, rested XP, profession cooldowns, expiring mail and "
        .. "raid lockouts. Rested XP counts up while you're logged out. /hst alts opens it.",
})
ns.AltDashboard = M

local floor, min, max = math.floor, math.min, math.max
local format = string.format

local SORT_VALUES = { gold = "Gold", level = "Level", rested = "Rested %", mail = "Mail", name = "Name" }
local SORT_ORDER = { "gold", "level", "rested", "mail", "name" }

ns.Configure(M, {
    mailWarnDays = 5,
    loginWarn = true,
    thisRealmOnly = true,
    sortBy = "gold",
    sortAsc = false,
}, function(m)
    local _, option = ns.OptionsFor(m, function() m:RefreshUI() end)
    return { name = m.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            settings = ns.Section("Dashboard", 1, {
                sortBy = option("select", "sortBy", "Sort alts by", 1, { values = SORT_VALUES, sorting = SORT_ORDER }),
                thisRealmOnly = option("toggle", "thisRealmOnly", "Current realm only", 2),
                mailWarnDays = option("range", "mailWarnDays", "Mail warning (days)", 3,
                    { min = 1, max = 14, step = 1,
                        desc = "Mail that expires within this many days is flagged in the dashboard and at login." }),
                loginWarn = option("toggle", "loginWarn", "Login mail warning", 4,
                    { desc = "Says in chat at login which characters have mail about to expire." }),
                open = { type = "execute", name = "Open Alt Dashboard", order = 5,
                    desc = "Also opens with /hst alts.",
                    func = function() m:ToggleWindow(true) end },
            }),
        } },
    } }
end, "RefreshUI")
M.defaults.global = { chars = {} }

---------------------------------------------------------------------------
-- Settings preview
---------------------------------------------------------------------------
local PREVIEW_ALTS = {
    { name = "Haste",   color = { 0.78, 0.61, 0.43 }, gold = "412g", rest = "150%" },
    { name = "Haste-S", color = { 0.58, 0.51, 0.79 }, gold = "84g",  rest = "92%" },
    { name = "Bank",    color = { 1.00, 0.96, 0.41 }, gold = "1,240g", rest = "Mail 2d!" },
}
function M.info.preview(frame)
    local v = frame.hstAlts
    if not v then
        v = { rows = {} }
        frame.hstAlts = v
        local panel = W.Panel(frame, 204, 92)
        local hdr = W.Text(panel, "GameFontNormalSmall", W.C.title)
        hdr:SetPoint("TOPLEFT", 8, -7)
        hdr:SetText("3 characters, 1,736g in all")
        for i, a in ipairs(PREVIEW_ALTS) do
            local row = CreateFrame("Frame", nil, panel)
            row:SetPoint("TOPLEFT", 7, -25 - (i - 1) * 20)
            row:SetSize(190, 18)
            if i % 2 == 1 then W.Fill(row, W.C.hover):SetAllPoints() end
            local nm = W.Text(row, "GameFontHighlightSmall", a.color)
            nm:SetPoint("LEFT", 5, 0)
            nm:SetText(a.name)
            local g = W.Text(row, "GameFontHighlightSmall", W.C.text, "RIGHT")
            g:SetPoint("RIGHT", -56, 0)
            g:SetText(a.gold)
            local r = W.Text(row, "GameFontHighlightSmall", i == 3 and W.C.warning or { 0.35, 0.75, 1 }, "RIGHT")
            r:SetPoint("RIGHT", -5, 0)
            r:SetText(a.rest)
            v.rows[i] = row
        end
        W.Column(frame, { panel })
    end
end

---------------------------------------------------------------------------
-- Tracked Classic / WoW Forever long profession cooldowns
---------------------------------------------------------------------------
-- Shared-CD Alchemy transmutes: check every known Classic/Forever transmute spell and stop at the first known one.
local TRANSMUTE_SPELLS = {
    17187, -- Transmute: Arcanite
    11479, -- Transmute: Iron to Gold
    11480, -- Transmute: Mithril to Truesilver
    17559, -- Transmute: Air to Fire
    17560, -- Transmute: Fire to Earth
    17561, -- Transmute: Earth to Water
    17562, -- Transmute: Water to Air
    17563, -- Transmute: Undeath to Water
    17564, -- Transmute: Water to Undeath
    17565, -- Transmute: Life to Earth
    17566, -- Transmute: Earth to Life
}
local PROF_SPELLS = {
    { id = 25146, name = "Transmute: Fire" },  -- Elemental Fire (10m CD, separate from 24h/48h transmutes)
    { id = 18560, name = "Mooncloth" },        -- Tailoring: Mooncloth
}
local PROF_ITEMS = {
    { id = 15846, name = "Salt Shaker" },      -- Leatherworking: Salt Shaker
    { id = 17716, name = "Snowmaster" },       -- Engineering: Snowmaster 9000
}

local MAX_LEVEL = GetMaxPlayerLevel()
local REST_PER_SEC_INN = 0.05 / (8 * 3600)     -- 5% of a level per 8 hours in inn/city
local REST_PER_SEC_OUT = 0.05 / (32 * 3600)    -- 5% of a level per 32 hours outdoors

local cachedEntry

-- Where this character is: on WoW Forever its ruleset (ns.RealmName), since the realm the game names there changes
-- with the shard and is often empty; elsewhere the realm as the game shows it. Nil while the game can't say. The
-- second answer says the realm is a ruleset: one that isn't (no ruleset known yet, so the shard's name) changes.
local rulesFor, rulesWere -- the realm last asked about, and whether it was a ruleset: worked out once per realm
local function Realm()
    local realm
    local regional = ns.RegionalNames()
    if regional then realm = ns.RealmName() else realm = GetRealmName() end
    if IsSecret(realm) or type(realm) ~= "string" or realm == "" then return nil end
    if not regional then return realm, false end
    if realm ~= rulesFor then
        -- The shard's own name, which ns.RealmName gives while the game can't name the ruleset; empty is none.
        local shard = GetNormalizedRealmName()
        rulesFor, rulesWere = realm, IsSecret(shard) or type(shard) ~= "string" or shard == "" or realm ~= shard
    end
    return realm, rulesWere
end

-- This character, by realm and name ("First Surname" on WoW Forever, as the game shows it). Both are unknown for a
-- moment after login: a record saved then would be a second one for the same character, under a key nothing looks
-- up again (see Adopt).
local function CharKey()
    local realm, rules = Realm()
    local name = ns.PlayerName()
    if not (realm and name) then return nil end
    return realm .. "-" .. name, realm, name, rules
end

-- The name a record is shown by: the one it keeps, or the one after the realm in its key (a realm's own name can hold
-- a hyphen, so the last one splits them).
local function RecordName(key, c)
    return c.name or key:match("^.*%-(.+)$") or key
end

-- Whether another character of yours, known here or to Mail Expiry & Alt List, could be the one a record saved under
-- the first name alone stands for: the same first name and class, at the record's level or higher.
local function Rival(list, record, name, first)
    for _, other in pairs(list) do
        local whole = other ~= record and other.name
        if whole and whole ~= name and whole:sub(1, #first + 1) == first .. " " and other.class == record.class
            and (other.level or 0) >= (record.level or 0) then
            return true
        end
    end
    return false
end

-- Records of this character from before: saved before the game could name the realm, under the shard's realm name
-- (WoW Forever), or before this addon read surnames. They're taken under the key it uses now, once a session: where
-- it already has one, that one is newer and the old ones go; else the newest of them is kept. A record under the
-- first name alone is this character's when it has the same class at no higher a level, and only while no other
-- character of yours could be it.
local function Adopt(chars, key, realm, name, first)
    local regional = ns.RegionalNames()
    local _, class = UnitClass("player")
    local level = UnitLevel("player") or 0
    local mail = ns.MailHelper
    local mailChars = mail and mail.db and mail.db.global.characters
    local olds = {}
    for old, record in pairs(chars) do
        if old ~= key and type(record) == "table" then
            local who = RecordName(old, record)
            if who == name then
                -- Whole names are unique across the region on WoW Forever; elsewhere only within a realm.
                if regional or not record.realm or record.realm == "" or record.realm == realm then olds[#olds + 1] = old end
            elseif regional and first and first ~= name and who == first and record.class == class
                and (record.level or 0) <= level and not Rival(chars, record, name, first)
                and not (mailChars and Rival(mailChars, record, name, first)) then
                olds[#olds + 1] = old
            end
        end
    end
    local newest
    for _, old in ipairs(olds) do
        local record = chars[old]
        if not newest or (record.seenAt or 0) > (newest.seenAt or 0) then newest = record end
        chars[old] = nil
    end
    if newest and not chars[key] then chars[key] = newest end
end

-- Live projected rested XP percent (0..150) accounting for offline time since last seen.
local function ProjectedRestedPct(c, now)
    if not c or (c.level or 0) >= MAX_LEVEL then return 0 end
    local xpMax = c.xpMax or 0
    if xpMax <= 0 then return 0 end
    local basePct = (c.rested or 0) / xpMax * 100
    local dt = max(0, (now or time()) - (c.seenAt or 0))
    local rate = c.resting and REST_PER_SEC_INN or REST_PER_SEC_OUT
    return min(150, basePct + dt * rate * 100)
end

-- Every caller says itself what no time left reads as.
local Duration = ns.Duration

-- Which character's old keys have already been taken over this session.
local adopted

local function GetRecord()
    local key, realm, name, rules = CharKey()
    if not key then return nil end
    local chars = M.db.global.chars
    -- Once: nothing writes the old keys again, and this runs on every money, experience and zone change.
    if adopted ~= key then
        adopted = key
        local first = (UnitNameUnmodified or UnitName)("player")
        Adopt(chars, key, realm, name, not IsSecret(first) and first or nil)
    end
    local c = chars[key]
    if not c then
        c = { key = key, realm = realm, name = name, cds = {}, lockouts = {} }
        chars[key] = c
    end
    -- rules: the realm is a WoW Forever ruleset; a record without it was saved under a shard's name.
    c.key, c.realm, c.name, c.rules = key, realm, name, rules or nil
    return c
end

function M:RecordBasics()
    local c = GetRecord()
    if not c then return end
    c.class = select(2, UnitClass("player")) or c.class or "WARRIOR"
    local race = UnitRace("player")
    if not IsSecret(race) and race then c.race = race end
    c.level, c.faction, c.money = UnitLevel("player"), UnitFactionGroup("player") or c.faction, GetMoney()
    c.xp, c.xpMax, c.rested = UnitXP("player"), UnitXPMax("player"), GetXPExhaustion() or 0
    c.resting = IsResting() == true
    local z = GetRealZoneText()
    if z and z ~= "" then c.zone = z end
    c.seenAt = time()
    return c
end

-- Looks up the matching MailHelper character record so Alt Dashboard and Mail share mail counts and expiry cleanly.
local function MailEntryFor(c)
    local mail = ns.MailHelper
    local chars = mail and mail.db and mail.db.global and mail.db.global.characters
    if not chars or not c.name then return nil end
    -- On WoW Forever whole names are unique across the region, and the realm Mail Expiry & Alt List saved may be a
    -- shard's.
    local regional = ns.RegionalNames()
    for _, entry in pairs(chars) do
        if entry.name == c.name and (regional or not c.realm or not entry.realm or entry.realm == c.realm) then
            return entry
        end
    end
end

local function CharMail(c)
    local m = MailEntryFor(c)
    if m and (m.mailUpdated or 0) >= (c.mailUpdated or 0) and m.mailCount ~= nil then
        return m.mailCount, m.soonest
    end
    return c.mailCount or 0, c.mailExpiry
end

function M:RecordMail()
    local c = GetRecord()
    if not c or not (GetInboxNumItems and GetInboxHeaderInfo) then return end
    -- The inbox lists at most 50 letters; the rest are only counted.
    local shown, total = GetInboxNumItems()
    c.mailCount = total or shown or 0
    local soonest
    for i = 1, shown or 0 do
        local _, _, _, _, _, _, daysLeft = GetInboxHeaderInfo(i)
        if type(daysLeft) == "number" and (not soonest or daysLeft < soonest) then
            soonest = daysLeft
        end
    end
    local now = time()
    c.mailExpiry = soonest and (now + floor(soonest * 86400)) or nil
    c.mailUpdated = now
    c.seenAt = now
end

function M:RecordCooldowns()
    local c = GetRecord()
    if not c then return end
    c.cds = c.cds or {}
    local now, uptime = time(), GetTime()

    -- Shared-CD Alchemy transmutes: stop after the first known recipe.
    for _, id in ipairs(TRANSMUTE_SPELLS) do
        if C_SpellBook.IsSpellKnown(id) then
            local start, dur, hidden = ns.SpellCooldown(id)
            if not hidden then
                if start and dur and dur > 60 then
                    local rem = (start + dur) - uptime
                    c.cds.Transmute = rem > 0 and (now + floor(rem)) or 0
                else
                    c.cds.Transmute = 0
                end
            end
            break
        end
    end

    for _, sp in ipairs(PROF_SPELLS) do
        -- A recipe's spell isn't in the spellbook: the old IsSpellKnown (which only reads the book) never finds it.
        if C_SpellBook.IsSpellKnown(sp.id) then
            local start, dur, hidden = ns.SpellCooldown(sp.id)
            if not hidden then
                if start and dur and dur > 60 then
                    local rem = (start + dur) - uptime
                    if rem > 0 then c.cds[sp.name] = now + floor(rem) else c.cds[sp.name] = 0 end
                else
                    c.cds[sp.name] = 0
                end
            end
        end
    end

    -- The cooldown items, asked for by ID: only the ones you carry.
    for _, it in ipairs(PROF_ITEMS) do
        local count = C_Item.GetItemCount(it.id)
        if not IsSecret(count) and type(count) == "number" and count > 0 then
            local start, dur = C_Container.GetItemCooldown(it.id)
            if not IsSecret(start) and not IsSecret(dur) then
                if start and dur and dur > 60 then
                    local rem = (start + dur) - uptime
                    c.cds[it.name] = rem > 0 and (now + floor(rem)) or 0
                else
                    c.cds[it.name] = 0
                end
            end
        end
    end
end

function M:RecordLockouts()
    local c = GetRecord()
    if not c or not (GetNumSavedInstances and GetSavedInstanceInfo) then return end
    local now = time()
    local list = {}
    for i = 1, (GetNumSavedInstances() or 0) do
        local name, _, reset, _, locked, extended = GetSavedInstanceInfo(i)
        if name and (locked or extended) and reset and reset > 0 then
            list[#list + 1] = { name = name, resetAt = now + reset }
        end
    end
    c.lockouts = list
end

function M:CheckMailWarnings()
    if not self.db.profile.loginWarn then return end
    -- Mail Expiry & Alt List warns about the same mail at login: one warning is enough.
    local mail = ns.MailHelper
    if mail and mail:IsEnabled() and mail.db.profile.warnLogin then return end
    local now = time()
    local limit = (self.db.profile.mailWarnDays or 5) * 86400
    local warns = {}
    for _, c in pairs(self.db.global.chars) do
        local count, expiry = CharMail(c)
        if expiry and count > 0 then
            local rem = expiry - now
            if rem <= limit then
                warns[#warns + 1] = format("%s (%s)", c.name, rem <= 0 and "expired" or Duration(rem))
            end
        end
    end
    if #warns > 0 then
        HST:Print("|cffff9933Expiring mail:|r " .. table.concat(warns, ", "))
    end
end

-- Removes a character here, and from Mail Expiry & Alt List's list too, so neither keeps one the other forgot.
function M:Forget(key, fromMail)
    local record = self.db.global.chars[key]
    self.db.global.chars[key] = nil
    if cachedEntry and cachedEntry.key == key then cachedEntry = nil end
    local mail = ns.MailHelper
    if record and not fromMail and mail and mail.db then
        local regional = ns.RegionalNames()
        for other, entry in pairs(mail.db.global.characters) do
            if entry.name == record.name and (regional or entry.realm == record.realm) then
                mail.db.global.characters[other] = nil
            end
        end
    end
    self:RefreshUI()
end

-- Mail Expiry & Alt List forgot a character: it goes from here too. On WoW Forever the name alone says who.
function M:ForgetNamed(name, realm)
    local regional = ns.RegionalNames()
    for key, record in pairs(self.db.global.chars) do
        if record.name == name and (regional or record.realm == realm) then self:Forget(key, true) end
    end
end

---------------------------------------------------------------------------
-- UI Window (lazy)
---------------------------------------------------------------------------
local win
-- The window, the space around its table (under W.Frame's 40-unit title bar), and the table's title and row heights.
local WIN_W, WIN_H, PAD, TOP = 790, 444, 12, 52
local HEADER_H, ROW_H, FOOT_H = 28, 28, W.CONTROL_H + 8
-- What W.ScrollArea keeps at its right for its bar.
local SCROLL_GUTTER = 9
-- The table's columns, left to right: a row's cell and the title over it are laid from this one list, so they share
-- their edges. The last column takes what's left, short of the row's delete button (ROW_TAIL).
local CELL_PAD, CELL_GAP, ROW_TAIL = 10, 8, 30
local COLUMNS = {
    -- Wide enough for a WoW Forever "First Surname" and the level after it.
    { key = "name", title = "Character", width = 180, color = "bright", sort = "name" },
    { key = "zone", title = "Zone", width = 112, color = "muted" },
    { key = "gold", title = "Gold", width = 94, color = "text", justify = "RIGHT", sort = "gold" },
    { key = "rest", title = "Rested", width = 66, color = "muted", justify = "RIGHT", sort = "rested" },
    { key = "mail", title = "Mail", width = 76, color = "muted", justify = "RIGHT", sort = "mail" },
    { key = "extra", title = "Lockouts and cooldowns", color = "muted", justify = "RIGHT" },
}

-- One line of text per column in `frame` (a row, or the titles over the rows), each kept as frame[column.key].
-- color: one for every column, in place of the columns' own.
local function LayColumns(frame, color)
    local x = CELL_PAD
    for _, column in ipairs(COLUMNS) do
        local text = W.Text(frame, "GameFontHighlightSmall", color or W.C[column.color], column.justify)
        text:SetPoint("LEFT", x, 0)
        if column.width then
            text:SetWidth(column.width)
            x = x + column.width + CELL_GAP
        else
            text:SetPoint("RIGHT", -ROW_TAIL, 0)
        end
        text:SetWordWrap(false)
        frame[column.key] = text
    end
end

local function ActiveLockouts(c, now)
    local out = {}
    for _, l in ipairs(c.lockouts or {}) do
        if l.resetAt and l.resetAt > now then out[#out + 1] = l end
    end
    return out
end

local function CreateRow(parent, index)
    local row = W.ListRow(parent, index, ROW_H)
    row.hover = W.Fill(row, W.C.rowHover, "BACKGROUND", 2)
    row.hover:SetAllPoints()
    row.hover:Hide()
    LayColumns(row)

    local del = CreateFrame("Button", nil, row)
    del:SetSize(18, 18)
    del:SetPoint("RIGHT", -6, 0)
    local delIcon = W.CloseIcon(del, 8, W.C.muted)
    del:SetScript("OnEnter", function() W.Paint(delIcon, W.C.bright) end)
    del:SetScript("OnLeave", function() W.Paint(delIcon, W.C.muted) end)
    del:SetScript("OnClick", function()
        if row.charKey then M:Forget(row.charKey) end
    end)
    row.del = del

    row:EnableMouse(true)
    row:SetScript("OnEnter", function(self)
        self.hover:Show()
        local c = self.data
        if not c then return end
        local now = time()
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        -- Only what's known: a record from before race was kept has none, and a class token the game can't name
        -- is left out.
        local class = c.class and LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[c.class]
        local who = c.race and class and (c.race .. " " .. class) or c.race or class
        local level = format("Lv %d", c.level or 0)
        GameTooltip:SetText(format("%s (%s)", c.name or "?", who and (who .. ", " .. level) or level))
        if c.realm and c.realm ~= "" then GameTooltip:AddLine("Realm: " .. c.realm, 0.8, 0.8, 0.8) end
        if c.zone then GameTooltip:AddLine("Zone: " .. c.zone, 0.8, 0.8, 0.8) end
        GameTooltip:AddLine("Gold: " .. ns.Money(c.money or 0), 1, 1, 1)
        if (c.level or 0) < MAX_LEVEL then
            local xpPct = (c.xpMax and c.xpMax > 0) and floor((c.xp or 0) / c.xpMax * 100 + 0.5) or 0
            GameTooltip:AddLine(format("XP: %d%%", xpPct), 0.4, 0.8, 1)
            GameTooltip:AddLine(format("Rested: %.0f%% (%s)", ProjectedRestedPct(c, now),
                c.resting and "resting" or "not resting"), 0.4, 0.8, 1)
        end
        local mailCount, mailExpiry = CharMail(c)
        if mailCount > 0 then
            local rem = mailExpiry and (mailExpiry - now) or nil
            local when = rem and (rem <= 0 and " (the earliest has expired)"
                or (" (earliest expires in " .. Duration(rem) .. ")")) or ""
            GameTooltip:AddLine(format("Mail: %d%s", mailCount, when), 1, 0.8, 0.4)
        end
        if c.seenAt and now > c.seenAt then
            GameTooltip:AddLine("Last seen: " .. Duration(now - c.seenAt) .. " ago", 0.65, 0.65, 0.65)
        end
        local sah = ns.SuperAuctionHouse
        local sahAlts = sah and sah.db and sah.db.global and sah.db.global.alts
        local sahChar = sahAlts and c.realm and sahAlts[c.realm] and sahAlts[c.realm][c.name]
        if sahChar then
            local function sum(t)
                local n = 0
                for _, v in pairs(t or {}) do n = n + (tonumber(v) or 0) end
                return n
            end
            local bagsN, bankN, mailN = sum(sahChar.bags), sum(sahChar.bank), sum(sahChar.mail)
            if bagsN + bankN + mailN > 0 then
                GameTooltip:AddLine(format("Tracked items: %d in bags, %d in the bank, %d in the mail", bagsN, bankN, mailN),
                    0.7, 0.85, 1)
            end
        end
        local locks = ActiveLockouts(c, now)
        if #locks > 0 then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Raid lockouts:", 1, 0.82, 0)
            for _, l in ipairs(locks) do
                GameTooltip:AddLine(format("  %s, resets in %s", l.name, Duration(l.resetAt - now)), 0.9, 0.9, 0.9)
            end
        end
        local hasCD = false
        for name, readyAt in pairs(c.cds or {}) do
            if not hasCD then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("Profession cooldowns:", 1, 0.82, 0)
                hasCD = true
            end
            local rem = readyAt - now
            if rem <= 0 then
                GameTooltip:AddLine("  " .. name .. ": ready", 0.25, 1, 0.25)
            else
                GameTooltip:AddLine("  " .. name .. ": " .. Duration(rem), 0.9, 0.9, 0.9)
            end
        end
        GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function(self)
        self.hover:Hide()
        GameTooltip:Hide()
    end)
    return row
end

-- The title bar's count and gold, for each amount the gold rolls through.
local function TotalText(copper, count)
    return format("%d %s, %s in all", count, count == 1 and "character" or "characters", ns.Money(copper))
end

function M:RefreshUI()
    if not win then return end
    -- Just opened, the gold is written as it is; while it's up, gold that changes rolls to its new sum.
    local instant = win.rollInstant
    win.rollInstant = nil
    local now = time()
    -- Nil until the game can name the realm: everything is shown rather than nothing, since nothing would match "".
    local myRealm = Realm()
    local regional = ns.RegionalNames()
    local p = self.db.profile
    -- A record saved under a first name alone (before this addon read surnames) is one of your characters with
    -- that first name, until it logs in again (see Adopt). While a character with a whole name could be it (the same
    -- first name and class, at its level or higher), the old one would be a second row with the same gold counted
    -- again: it is left out.
    local chars = self.db.global.chars
    local replaced = {}
    if regional then
        for key, c in pairs(chars) do
            local name = RecordName(key, c)
            if not name:find(" ", 1, true) and Rival(chars, c, nil, name) then replaced[c] = true end
        end
    end
    local list, totalGold = {}, 0
    for _, c in pairs(chars) do
        -- A record from before the realm was known has none: it shows on every realm. On WoW Forever, so does one
        -- saved under a shard's name (no `rules`), until that character logs in and takes its ruleset.
        if not replaced[c] and (not p.thisRealmOnly or not myRealm or not c.realm or c.realm == "" or c.realm == myRealm
            or (regional and not c.rules)) then
            list[#list + 1] = c
            totalGold = totalGold + (c.money or 0)
        end
    end
    local sortBy, sortAsc = p.sortBy or "gold", p.sortAsc == true
    table.sort(list, function(a, b)
        local va, vb
        if sortBy == "level" then
            va, vb = a.level or 0, b.level or 0
        elseif sortBy == "rested" then
            va, vb = ProjectedRestedPct(a, now), ProjectedRestedPct(b, now)
        elseif sortBy == "mail" then
            va, vb = CharMail(a), CharMail(b)
        elseif sortBy == "name" then
            va, vb = a.name or "", b.name or ""
            if va ~= vb then return sortAsc and (va > vb) or (va < vb) end
            return false
        else
            va, vb = a.money or 0, b.money or 0
        end
        if va ~= vb then
            if sortAsc then return va < vb else return va > vb end
        end
        return (a.name or "") < (b.name or "")
    end)

    -- Update clickable column sort indicators.
    if win.headerBtns then
        for _, col in ipairs(COLUMNS) do
            local lbl = win.header[col.key]
            local active = col.sort and col.sort == sortBy
            local arrow = active and (sortAsc and " ^" or " v") or ""
            lbl:SetText(col.title .. arrow)
            W.Paint(lbl, active and W.C.accent or W.C.muted)
        end
    end

    W.Roll(win.total, totalGold, TotalText, #list, instant)
    local warnSec = (p.mailWarnDays or 5) * 86400
    local totalReadyCDs, totalWarnMail, totalLocks = 0, 0, 0

    for i, c in ipairs(list) do
        local row = win.rows[i]
        if not row then
            row = CreateRow(win.scroll.child, i)
            win.rows[i] = row
        end
        row.data = c
        -- A row now showing another character (the order changed) writes its gold as it is.
        local same = row.charKey == c.key
        row.charKey = c.key

        row.name:SetText(format("%s%s|r  |cff888888Lv %d|r", ns.ClassCode(c.class), c.name or "?", c.level or 0))
        row.zone:SetText(c.zone or "")
        W.Roll(row.gold, c.money or 0, ns.Money, nil, instant or not same)

        if (c.level or 0) >= MAX_LEVEL then
            row.rest:SetText("|cff666666Max|r")
        else
            local pct = ProjectedRestedPct(c, now)
            if pct >= 149.5 then
                row.rest:SetText("|cff44ff66150%|r")
            else
                row.rest:SetText(format("|cff66bbff%.0f%%|r", pct))
            end
        end

        local mailCount, mailExpiry = CharMail(c)
        if mailCount > 0 then
            local rem = mailExpiry and (mailExpiry - now) or nil
            if rem and rem <= warnSec then
                totalWarnMail = totalWarnMail + 1
                row.mail:SetText(format("|cffff6644%d (%s)|r", mailCount, rem <= 0 and "expired" or Duration(rem)))
            else
                row.mail:SetText(format("%d mail", mailCount))
            end
        else
            row.mail:SetText("")
        end

        local locks = ActiveLockouts(c, now)
        totalLocks = totalLocks + #locks
        local readyCDs, waitCDs = 0, 0
        for _, readyAt in pairs(c.cds or {}) do
            if readyAt <= now then readyCDs = readyCDs + 1 else waitCDs = waitCDs + 1 end
        end
        totalReadyCDs = totalReadyCDs + readyCDs
        local parts = {}
        if #locks > 0 then parts[#parts + 1] = format("%d raid%s", #locks, #locks == 1 and "" or "s") end
        if readyCDs > 0 then parts[#parts + 1] = format("|cff44ff66%d ready|r", readyCDs)
        elseif waitCDs > 0 then parts[#parts + 1] = format("%d on cooldown", waitCDs) end
        row.extra:SetText(table.concat(parts, ", "))
        row:Show()
    end
    for i = #list + 1, #win.rows do win.rows[i]:Hide() end
    win.scroll:SetContentHeight(max(1, #list * ROW_H))

    if win.summary then
        local bits = {}
        if totalReadyCDs > 0 then bits[#bits + 1] = format("|cff44ff66%d cooldown%s ready|r", totalReadyCDs, totalReadyCDs == 1 and "" or "s") end
        if totalWarnMail > 0 then bits[#bits + 1] = format("|cffff6644%d expiring mail|r", totalWarnMail) end
        if totalLocks > 0 then bits[#bits + 1] = format("%d lockout%s", totalLocks, totalLocks == 1 and "" or "s") end
        local it = ns.InstanceTracker
        if it and it:Recording() then
            win.hourTimes = win.hourTimes or {}
            local hour = it:Entries(3600, win.hourTimes)
            local limit = it.db and it.db.profile and it.db.profile.limitHour or 5
            if hour > 0 then
                local frees = win.hourTimes[1] and (win.hourTimes[1] + 3600 - now) or nil
                local freesText = frees and frees > 0 and (" (" .. Duration(frees) .. ")") or ""
                local color = hour >= limit and "|cffff6644" or "|cffcccccc"
                bits[#bits + 1] = format("%s%d of %d instances this hour%s|r", color, hour, limit, freesText)
            end
        end
        win.summary:SetText(#bits > 0 and table.concat(bits, ", ") or "No alerts or cooldowns")
    end
    if win.realmBtn then
        win.realmBtn:SetLabel(p.thisRealmOnly and "This Realm" or "All Realms")
        win.realmBtn:Fit(84, 24)
    end
end

local function BuildWindow()
    if win then return win end
    local f = W.Frame("HST_AltDashboardFrame", "Alt Dashboard", WIN_W, WIN_H, "AltDashboard")

    -- How many characters and their gold, beside the title: the right of the title bar is its buttons'.
    f.total = W.Text(f.head, "GameFontHighlightSmall", W.C.muted)
    f.total:SetPoint("LEFT", f.title, "RIGHT", 12, 0)
    f.total:SetPoint("RIGHT", f.headRightAnchor, "LEFT", -10, 0)
    f.total:SetWordWrap(false)

    -- The table: a card as the settings window's sections are, round-cornered in a round theme, holding the titles
    -- over the scrolling rows.
    local panel = CreateFrame("Frame", nil, f)
    panel:SetPoint("TOPLEFT", PAD, -TOP)
    panel:SetPoint("BOTTOMRIGHT", -PAD, PAD + FOOT_H)
    W.Box(panel, W.C.card, W.C.border)
    f.scroll = W.ScrollArea(panel)
    -- The titles sit over the rows, between the same edges, with clickable sort buttons on sortable columns.
    local header = CreateFrame("Frame", nil, panel)
    header:SetHeight(HEADER_H)
    header:SetPoint("BOTTOMLEFT", f.scroll, "TOPLEFT", 0, 1)
    header:SetPoint("BOTTOMRIGHT", f.scroll, "TOPRIGHT", 0, 1)
    LayColumns(header, W.C.muted)
    f.header = header
    f.headerBtns = {}
    for _, column in ipairs(COLUMNS) do
        local lbl = header[column.key]
        lbl:SetText(column.title)
        if column.sort then
            local btn = CreateFrame("Button", nil, header)
            btn:SetAllPoints(lbl)
            btn:SetScript("OnClick", function()
                local p = M.db.profile
                if p.sortBy == column.sort then
                    p.sortAsc = not p.sortAsc
                else
                    p.sortBy, p.sortAsc = column.sort, false
                end
                M:RefreshUI()
            end)
            btn:SetScript("OnEnter", function() W.Paint(lbl, W.C.bright) end)
            btn:SetScript("OnLeave", function()
                W.Paint(lbl, M.db.profile.sortBy == column.sort and W.C.accent or W.C.muted)
            end)
            f.headerBtns[column.key] = btn
        end
    end
    local rule = W.Fill(panel, W.C.rowDivider, "ARTWORK")
    rule:SetPoint("TOPLEFT", 1, -(HEADER_H + 1))
    rule:SetPoint("TOPRIGHT", -1, -(HEADER_H + 1))
    W.Line(rule)
    -- The rows keep clear of a round card's corners and meet a square one's rim, as the settings window's rows do.
    local function PlaceList()
        local inset = W.theme.round and 4 or 1
        f.scroll:SetPoint("TOPLEFT", inset, -(HEADER_H + 2))
        f.scroll:SetPoint("BOTTOMRIGHT", -(inset + SCROLL_GUTTER), inset)
        f.scroll.child:SetWidth(WIN_W - 2 * PAD - 2 * inset - SCROLL_GUTTER)
    end
    PlaceList()
    W.OnTheme(PlaceList)

    -- Summary footer bar: alerts/cooldowns summary left, realm filter toggle right.
    f.summary = W.Text(f, "GameFontHighlightSmall", W.C.muted)
    f.summary:SetPoint("LEFT", f, "BOTTOMLEFT", PAD, PAD + W.CONTROL_H / 2)
    f.summary:SetWordWrap(false)

    local realmBtn = W.ActionButton(f, "This Realm")
    realmBtn:SetHeight(W.CONTROL_H)
    realmBtn:Fit(84, 24)
    realmBtn:SetPoint("RIGHT", f, "BOTTOMRIGHT", -PAD, PAD + W.CONTROL_H / 2)
    realmBtn:SetScript("OnClick", function()
        M.db.profile.thisRealmOnly = not M.db.profile.thisRealmOnly
        M:RefreshUI()
        HST:RefreshSettings()
    end)
    f.realmBtn = realmBtn
    f.summary:SetPoint("RIGHT", realmBtn, "LEFT", -12, 0)

    f.rows = {}
    win = f
    return f
end

ns.OnMoneyStyle(function()
    if win and win:IsShown() then M:RefreshUI() end
end)

local function OnShow(f)
    M:RecordBasics()
    M:RecordCooldowns()
    M:RecordLockouts()
    M:RefreshUI()
end

function M:ToggleWindow(forceShow)
    local f = BuildWindow()
    -- Just opened, the gold is written as it is.
    f.rollInstant = not f:IsShown()
    W.ToggleFrame(f, OnShow, forceShow)
end

function M:OnCommand(msg)
    local cmd = ns.Trim(msg or ""):lower()
    if cmd == "settings" or cmd == "config" or not self:IsEnabled() then
        return HST:OpenSettings("AltDashboard")
    end
    self:ToggleWindow()
end

HST.commands.alts = function(rest) M:OnCommand(rest) end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
local EVENTS = {
    "PLAYER_ENTERING_WORLD", "PLAYER_MONEY", "PLAYER_XP_UPDATE", "UPDATE_EXHAUSTION",
    "PLAYER_UPDATE_RESTING", "ZONE_CHANGED_NEW_AREA", "MAIL_INBOX_UPDATE", "MAIL_CLOSED",
    "UPDATE_INSTANCE_INFO", "PLAYER_LOGOUT",
}

-- The inbox is read once after a burst of its updates (taking every letter sends one for each), or as the mailbox
-- closes. Not as it opens: the game has no letters to give until its first update.
local SCAN_AFTER = 0.3 -- seconds
local mailQueued = false
local function RecordQueued()
    if not mailQueued then return end
    mailQueued = false
    if not M:IsEnabled() then return end
    M:RecordMail()
    if win and win:IsShown() then M:RefreshUI() end
end

ns.Listen(M, EVENTS, function(self, event, initial)
    local c = cachedEntry
    if event == "PLAYER_MONEY" and c then
        c.money = GetMoney()
    elseif (event == "PLAYER_XP_UPDATE" or event == "UPDATE_EXHAUSTION") and c then
        c.level, c.xp, c.xpMax = UnitLevel("player"), UnitXP("player"), UnitXPMax("player")
        c.rested, c.seenAt = GetXPExhaustion() or 0, time()
    elseif event == "PLAYER_UPDATE_RESTING" and c then
        c.resting, c.seenAt = IsResting() == true, time()
    elseif event == "ZONE_CHANGED_NEW_AREA" and c then
        local z = GetRealZoneText()
        if z and z ~= "" then c.zone = z end
    elseif event == "MAIL_INBOX_UPDATE" then
        if not mailQueued then
            mailQueued = true
            C_Timer.After(SCAN_AFTER, RecordQueued)
        end
        return
    elseif event == "MAIL_CLOSED" then
        return RecordQueued()
    elseif event == "UPDATE_INSTANCE_INFO" then
        self:RecordLockouts()
    elseif event == "PLAYER_ENTERING_WORLD" then
        cachedEntry = self:RecordBasics()
        self:RecordCooldowns()
        if RequestRaidInfo then RequestRaidInfo() end
        if initial then C_Timer.After(4, function() if M:IsEnabled() then M:CheckMailWarnings() end end) end
    elseif event == "PLAYER_LOGOUT" then
        -- The last chance to note a cooldown started since the loading screen, which is most of them.
        cachedEntry = self:RecordBasics()
        self:RecordCooldowns()
        return
    else
        cachedEntry = self:RecordBasics()
    end
    if win and win:IsShown() then self:RefreshUI() end
end)

function M:OnListen()
    cachedEntry = self:RecordBasics()
    self:RecordCooldowns()
    self:RecordLockouts()
    if RequestRaidInfo then RequestRaidInfo() end
end

function M:OnUnlisten()
    if win then win:Hide() end
end
