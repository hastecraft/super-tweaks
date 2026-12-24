-- Instance Tracker: a history of your dungeon and raid runs, and how many instances you've entered against the game's
-- limits. Each run records the instance, how long you were inside, the XP, gold, kills, deaths, reputation and loot it
-- gave, and who came along. Runs are saved per character, account-wide, so the window (InstanceTrackerWindow.lua) can
-- show every character's and count entries across the realm, as the game's limits do.
-- Each time you enter an instance alive is a new instance, as the game counts it, a login inside too: only a /reload
-- or coming back as a ghost (a corpse run) continues the run. The copy of the instance shows in the GUID of your own
-- spells' casts (and of mobs, where the game doesn't hide them): a new run in the same copy as the run before it is
-- merged back into that run, so it isn't counted twice.
-- Away from instances this costs two events (entering the world, a new zone). Inside one it listens to the XP, loot,
-- money, death and group events, and to your casts until one names the copy.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret = ns.IsSecret
local floor, max, min = math.floor, math.max, math.min
local UNKNOWN_NAME = UNKNOWNOBJECT or "Unknown"

local I = HST:NewFeature("InstanceTracker", {
    name = "Instance Tracker", category = "pvp", order = 1,
    summary = "Records your dungeon and raid runs, hourly limits, and an optional live boss timer.",
    examples = { "sayEnter", "sayLeave", "limitHour" },
    essentials = { "open", "limitHour", "sayEnter", "sayLeave", "sayFree", "sayReset", { "enabled", "Enable Dungeon Timer" } },
    description = "Records each dungeon and raid run (time, XP, gold, kills, loot, group), tracks your hourly "
        .. "instance limit, and includes an optional Dungeon Timer that shows each boss kill against your best time. "
        .. "/hit opens the history window.",
})
ns.InstanceTracker = I

I.QUALITIES = { [1] = "Common and better", [2] = "Uncommon and better", [3] = "Rare and better", [4] = "Epic and better" }
I.QUALITY_ORDER = { 1, 2, 3, 4 }
I.PERIODS = { today = "Today", week = "Last 7 days", month = "Last 30 days", all = "All time" }
I.PERIOD_ORDER = { "today", "week", "month", "all" }

I.defaults = { profile = {
    -- Window
    -- scaleKnown: see ns.OwnWindowScale; a default so a shared profile string carries it.
    scale = 1, scaleOverride = false, scaleKnown = false, posX = nil, posY = nil, view = "runs", scope = "char", period = "all",
    columns = {},
    -- Limits
    limitHour = 5,
    -- Tracking
    record = true, lootQuality = 2, keep = 300, auction = false,
    -- Chat
    sayEnter = true, sayLeave = true, sayLeaveGroup = false, sayFree = true, sayReset = true,
}, char = {}, global = { chars = {}, best = {} } }

function I:OnInitialize()
    self.db = HST.db:RegisterNamespace(self:GetName(), self.defaults)
    if self.Timer and self.Timer.AdoptSaved then self.Timer:AdoptSaved() end
    ns.OnProfile(self, "Apply")
end

ns.LazyOptions(I, function(m)
    local function profile() return m.db.profile end
    local function apply() m:Apply() end
    return { name = m.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            window = ns.Section("Window", 1, {
                open = { type = "execute", name = "Open Window", order = 1, func = function() m:Toggle() end },
                reset = { type = "execute", name = "Reset position", order = 2, func = function() m:ResetPosition() end },
                scale = { type = "range", name = "Scale", order = 3, min = 0.6, max = 1.5, step = 0.05, isPercent = true,
                    desc = "Follows the main settings window's scale until you set one here or in the window's title "
                        .. "bar. Click the percentage in that title bar to follow it again.",
                    get = function()
                        return ns.OwnWindowScale(profile()) or ns.Widgets.MainScale()
                    end,
                    set = function(_, v)
                        local p = profile()
                        p.scale = v
                        p.scaleOverride = true
                        apply()
                    end },
            }),
            limits = ns.Section("Limits", 2, {
                limitHour = ns.Option(profile, "range", "limitHour", "Hourly Limit", 1, { min = 1, max = 20, step = 1,
                    desc = "The game's limit is 5 instances an hour, counted across your characters on the realm." }, apply),
            }),
            tracking = ns.Section("Tracking", 3, {
                record = ns.Option(profile, "toggle", "record", "Record Runs", 1,
                    { desc = "Off, runs aren't recorded or counted and nothing is said in chat, for using the Dungeon "
                        .. "Timer alone. Runs already recorded stay." }, apply),
                lootQuality = ns.Option(profile, "select", "lootQuality", "Lowest loot quality", 2,
                    { values = m.QUALITIES, sorting = m.QUALITY_ORDER, desc = "Worse items aren't kept in a run's loot." }),
                keep = ns.Option(profile, "range", "keep", "Runs per Character", 3,
                    { min = 50, max = 1000, step = 50, desc = "Past this many, a character's oldest runs are dropped." }),
                auction = ns.Option(profile, "toggle", "auction", "Loot Auction Value", 4,
                    { desc = "Needs Super Auction House on.", disabled = ns.AuctionPricesOff }),
            }),
            chat = ns.Section("Chat", 4, {
                sayEnter = ns.Option(profile, "toggle", "sayEnter", "Announce on Enter", 1,
                    { desc = "Names the instance and how many you've entered this hour." }),
                sayLeave = ns.Option(profile, "toggle", "sayLeave", "Run Summary (Chat)", 2,
                    { desc = "Prints what the run gave in chat when you leave." }),
                sayLeaveGroup = ns.Option(profile, "toggle", "sayLeaveGroup", "Run Summary (Party)", 3,
                    { desc = "Posts the run summary to party chat when you leave.",
                        disabled = function() return not m.db.profile.sayLeave end }),
                sayFree = ns.Option(profile, "toggle", "sayFree", "Hourly Slot Free", 4,
                    { desc = "Says in chat when an instance slot frees up again, after the hourly limit was full." }),
                sayReset = ns.Option(profile, "toggle", "sayReset", "Announce Reset", 5,
                    { desc = "Tells your group when you reset instances as the group's leader." }),
            }),
        } },
        timer = m.Timer and m.Timer:BuildOptionsGroup() or nil,
    } }
end)

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------
local Date = date or (os and os.date)
I.Date = Date

-- "1h 02m", "42m", "30s".
function I.Duration(seconds)
    seconds = max(0, floor(seconds or 0))
    if seconds >= 3600 then return string.format("%dh %02dm", floor(seconds / 3600), floor(seconds / 60) % 60) end
    if seconds >= 60 then return floor(seconds / 60) .. "m" end
    return seconds .. "s"
end

-- "1h 02m 15s", for a run's details.
function I.LongDuration(seconds)
    seconds = max(0, floor(seconds or 0))
    if seconds >= 3600 then return string.format("%dh %02dm %02ds", floor(seconds / 3600), floor(seconds / 60) % 60, seconds % 60) end
    return string.format("%dm %02ds", floor(seconds / 60), seconds % 60)
end

-- 12,345
function I.Commas(value)
    local text = tostring(floor((value or 0) + 0.5))
    local sign, digits = text:match("^(%-?)(%d+)$")
    if not digits then return text end
    digits = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse()
    return sign .. digits:gsub("^,", "")
end

-- XP an hour for a run, or nil in its first minute.
function I.Rate(xp, seconds)
    if (seconds or 0) < 60 then return nil end
    return xp / seconds * 3600
end

function I.Plural(n, one, many) return n .. " " .. (n == 1 and one or many) end

-- "Deadmines: 42m, 12.3k XP (17.6k an hour, 3.2 more runs to level 31), 2g 14s, loot worth 5g 20s at auction,
-- 48 kills (256 XP each), 1 death." `toLevel` is the XP left to the next level, for a run you just left.
function I.Summary(run, seconds, toLevel)
    seconds = seconds or run.d
    local parts = { I.Duration(seconds) }
    if run.xp > 0 then
        local rate = I.Rate(run.xp, seconds)
        local extra = rate and (ns.ShortNumber(rate) .. " an hour") or nil
        if toLevel and toLevel > 0 then
            local more = string.format("%.1f", toLevel / run.xp):gsub("%.0$", "")
            local runs = more .. (more == "1" and " more run" or " more runs") .. " to level " .. (run.lv2 or run.lv) + 1
            extra = extra and (extra .. ", " .. runs) or runs
        end
        parts[#parts + 1] = ns.ShortNumber(run.xp) .. " XP" .. (extra and (" (" .. extra .. ")") or "")
    end
    if run.g > 0 then parts[#parts + 1] = ns.Money(run.g, 12) end
    if run.av then parts[#parts + 1] = "loot worth " .. ns.Money(run.av, 12) .. " at auction" end
    if run.k > 0 then
        parts[#parts + 1] = I.Plural(run.k, "kill", "kills")
            .. (run.xp > 0 and (" (" .. I.Commas(run.xp / run.k) .. " XP each)") or "")
    end
    if run.dt > 0 then parts[#parts + 1] = I.Plural(run.dt, "death", "deaths") end
    return run.n .. ": " .. table.concat(parts, ", ") .. "."
end

---------------------------------------------------------------------------
-- Saved runs
-- A run: t entered, e left (nil while inside), s last seen, d seconds inside, n name, map instance map ID, ty "party"
-- or "raid", df difficulty (when the game names one), cp the copy of the instance once a cast or a mob told it, re
-- times re-entered (the same copy, merged), lv level entered, lv2 level left (when
-- it changed), xp, k kills, dt deaths, g gold gained, sp gold spent (copper), rep { faction = change },
-- items { { id, count } }, av what its loot sold for at auction when it was looted (copper; only with Super Auction
-- House's prices), grp { { n = name, c = class } }, maps the maps it was seen on, gh when you left it as a ghost (until
-- you're back).
-- A character: runs, oldest first, and cleared, when the deleted runs of the last day count from (in no order): the
-- game still counts those against its limits.
---------------------------------------------------------------------------
local DAY, HOUR = 86400, 3600
-- Raids the hourly limit doesn't count: Onyxia's Lair, Molten Core, Blackwing Lair, the Temple of Ahn'Qiraj and
-- Naxxramas (Zul'Gurub and the Ruins of Ahn'Qiraj count).
local NO_LIMIT = { [249] = true, [409] = true, [469] = true, [531] = true, [533] = true }
-- Whether the hourly limit counts a run: nc is set on one you said wasn't a new instance.
local function Counted(run) return not (run.nc or NO_LIMIT[run.map]) end
I.Counted = Counted
-- The realm the hourly limit is counted on: on WoW Forever the ruleset (ns.RealmName), since the realm the game names
-- there changes with the shard.
local function Realm() return ns.RegionalNames() and ns.RealmName() or HST.db.keys.realm end
-- This character's entry in the saved data (made at first use), and its key; nil while the game doesn't know the name.
function I:Character()
    HST:EnsureCharacterKey()
    local key = HST.charKey
    if not key then return nil end
    local chars = self.db.global.chars
    local char = chars[key]
    if not char then
        char = { runs = {} }
        chars[key] = char
    end
    char.realm = Realm()
    local _, class = UnitClass("player")
    if not IsSecret(class) and type(class) == "string" then char.class = class end
    local level = UnitLevel("player")
    if not IsSecret(level) and type(level) == "number" then char.level = level end
    return char, key
end

-- Runs past the limit go, oldest first; a run still inside is kept.
function I:Prune(char)
    local runs, keep = char.runs, self.db.profile.keep
    while #runs > keep do
        if runs[1] == self.run then break end
        table.remove(runs, 1)
    end
end

-- Forgets the deleted runs left more than an hour ago: the limit no longer counts them.
local function ExpireCleared(char, now)
    local cleared = char.cleared
    if not cleared then return end
    for i = #cleared, 1, -1 do
        if cleared[i] < now - HOUR then table.remove(cleared, i) end
    end
    if #cleared == 0 then char.cleared = nil end
end

-- A run about to be deleted that the limits still count stays counted.
local function KeepCounted(char, run, now)
    if not Counted(run) or (run.e or run.t) < now - HOUR then return end
    local cleared = char.cleared
    if not cleared then cleared = {}; char.cleared = cleared end
    cleared[#cleared + 1] = run.e or run.t
end

-- Deletes a run; the one you're inside can't go.
function I:DeleteRun(char, run)
    if run == self.run then return false end
    for i, r in ipairs(char.runs) do
        if r == run then
            local now = time()
            ExpireCleared(char, now)
            KeepCounted(char, run, now)
            table.remove(char.runs, i)
            break
        end
    end
    self:WatchFree()
    self:Refresh()
    return true
end

-- Deletes this character's runs (all is every character's); a run still inside is kept.
function I:ClearHistory(all)
    local now = time()
    for key, char in pairs(self.db.global.chars) do
        if all or key == HST.charKey then
            local live = key == HST.charKey and self.run or nil
            ExpireCleared(char, now)
            for _, run in ipairs(char.runs) do
                if run ~= live then KeepCounted(char, run, now) end
            end
            wipe(char.runs)
            if live then char.runs[1] = live end
        end
    end
    self:WatchFree()
    self:Refresh()
end

-- How many instances were entered on this realm, by every character here, in the last `seconds`, filling `out` (when
-- given) with when each counts from, oldest first. An instance counts from when you left it (from when you entered,
-- while you're inside).
function I:Entries(seconds, out)
    if out then wipe(out) end
    -- A character saved under a shard's name still counts by it, until it logs in again.
    local cutoff, realm, shard, count = time() - seconds, Realm(), HST.db.keys.realm, 0
    for _, char in pairs(self.db.global.chars) do
        if char.realm == realm or char.realm == shard then
            local runs = char.runs
            for i = #runs, 1, -1 do
                local run = runs[i]
                -- No run lasts a day: those entered before that can't count.
                if run.t < cutoff - DAY then break end
                local e = run.e
                local at = Counted(run) and (e and e >= cutoff and e or run.t >= cutoff and run.t) or nil
                if at then
                    count = count + 1
                    if out then out[count] = at end
                end
            end
            local cleared = char.cleared
            if cleared then
                for i = 1, #cleared do
                    local t = cleared[i]
                    if t >= cutoff then
                        count = count + 1
                        if out then out[count] = t end
                    end
                end
            end
        end
    end
    if out then table.sort(out) end
    return count
end

---------------------------------------------------------------------------
-- Tracking
---------------------------------------------------------------------------
-- Whether runs are recorded: Record Runs can be off, for the Dungeon Timer alone.
function I:Recording() return self:IsEnabled() and self.db.profile.record end

local TRACKED = { party = true, raid = true }
local LIVE_EVENTS = { "PLAYER_LEVEL_UP", "CHAT_MSG_COMBAT_XP_GAIN", "CHAT_MSG_COMBAT_FACTION_CHANGE", "CHAT_MSG_LOOT",
    "PLAYER_MONEY", "PLAYER_DEAD", "GROUP_ROSTER_UPDATE", "PLAYER_LOGOUT", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS" }
local TOUCH_EVERY = 60 -- seconds between looks at a quiet run, so a crash or reload loses little of it
local ROSTER_LOOKS = 5 -- looks, one at each of those, for a member's name the game hasn't sent
local ID_EVENTS = { "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT" }
local CAST_EVENTS = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED" }
local ID_UNITS = { PLAYER_TARGET_CHANGED = "target", UPDATE_MOUSEOVER_UNIT = "mouseover" }
local PARTY, RAID = {}, {}
for i = 1, 4 do PARTY[i] = "party" .. i end
for i = 1, 40 do RAID[i] = "raid" .. i end

-- Builds a Lua pattern from a message format such as "%s dies, you gain %d experience."
local function Pattern(format)
    local escaped = format:gsub("[%%%(%)%.%+%-%*%?%[%]%^%$]", "%%%0")
    return "^" .. escaped:gsub("%%%%s", "(.-)"):gsub("%%%%d", "(%%d+)")
end
-- What a message starts with before its first value.
local function Prefix(format) return format:match("^(.-)%%s") or format end
local KILL = Pattern((COMBATLOG_XPGAIN_FIRSTPERSON or "%s dies, you gain %d experience."):gsub("%.$", ""))
local REP_UP = Pattern((FACTION_STANDING_INCREASED or "Reputation with %s increased by %d."):gsub("%.$", ""))
local REP_DOWN = Pattern((FACTION_STANDING_DECREASED or "Reputation with %s decreased by %d."):gsub("%.$", ""))
local LOOT_PREFIXES = { Prefix(LOOT_ITEM_SELF or "You receive loot: %s."), Prefix(LOOT_ITEM_PUSHED_SELF or "You receive item: %s."),
    Prefix(LOOT_ITEM_CREATED_SELF or "You create: %s.") }
I.LOOT_PREFIXES = LOOT_PREFIXES -- Dungeon Timer reads loot the same way

-- Adds the time since the last look to the run, and notes it was seen now, so a crash loses little.
function I:Touch()
    local run = self.run
    if not run then return end
    local now = GetTime()
    run.d = run.d + (now - self.since)
    self.since = now
    run.s = time()
end

-- The run you're inside and how long you've been in it, with this visit.
function I:Live()
    local run = self.run
    if not run then return nil end
    return run, run.d + (GetTime() - self.since)
end

local Number, Text = ns.Number, ns.Text

-- Runs the game closed inside (a crash, a logout in the instance) never saw you leave: they end where they were last
-- seen, unless this login is back inside one (Enter continues it).
function I:CloseStale()
    local char = self:Character()
    if not char then return end
    for _, run in ipairs(char.runs) do
        if run.e == nil and run ~= self.run then run.e = run.s end
    end
end

-- Where you are: inside a dungeon or raid, a run begins or continues; anywhere else ends one. `reload` is a /reload.
function I:CheckZone(login, reload)
    local inInstance, kind = IsInInstance()
    if IsSecret(inInstance) or IsSecret(kind) then return end
    if inInstance and TRACKED[kind] then
        local name, _, _, difficulty, _, _, _, mapID = GetInstanceInfo()
        name, difficulty, mapID = Text(name), Text(difficulty), Number(mapID)
        if name and mapID then
            self:Enter(name, kind, difficulty, mapID, login, reload)
            if login then self:CloseStale() end
            return
        end
        -- Still inside, though the game wouldn't say which instance just now: the run goes on.
        if self.run then return end
    end
    self:Leave()
    -- Outside: the game's lines for a full hour and for resets.
    self.events:RegisterEvent("CHAT_MSG_SYSTEM")
    if login then self:CloseStale(); self:WatchFree() end
end

-- Who stood in each group slot at the last roster look (I:Roster), by GUID.
local rosterNames = {}

-- The map you're on inside: wings of one instance (Scarlet Monastery's, Dire Maul's) share a name and an instance map
-- but have maps of their own, so a run remembers the maps it was seen on.
local function MapHere()
    return Number(C_Map.GetBestMapForUnit("player"))
end

local function Seen(run, map)
    local maps = run.maps
    if not maps then return false end
    for i = 1, #maps do if maps[i] == map then return true end end
    return false
end

local function SeeMap(run, map)
    if not map or Seen(run, map) then return end
    local maps = run.maps
    if not maps then maps = {}; run.maps = maps end
    maps[#maps + 1] = map
end

local function Ghost()
    local ghost = UnitIsGhost("player")
    return not IsSecret(ghost) and ghost == true
end

-- What's said in chat of the hour's count.
function I:HourText()
    return self:Entries(3600) .. " of " .. self.db.profile.limitHour .. " instances this hour."
end

-- When each of the hour's entries frees its place, oldest first (I:Entries).
local hourTimes = {}

-- While the hour is full, a timer waits for the first place to free, to say you can go in again. `watch` makes stale
-- timers do nothing.
local watch = 0
function I:WatchFree()
    watch = watch + 1
    if not (self.db.profile.sayFree and self:Recording()) then return end
    local limit = self.db.profile.limitHour
    local count = self:Entries(3600, hourTimes)
    if count < limit then return end
    local mine = watch
    local wait = hourTimes[count - limit + 1] + 3600 - time()
    C_Timer.After(max(wait, 0) + 1, function()
        if mine ~= watch or not self:IsEnabled() then return end
        if self:Entries(3600) < limit then HST:Print("You can enter another instance now. " .. self:HourText()) end
        self:WatchFree()
    end)
end

-- A clickable link in your own chat: Instance Tracker's, with its action and a run's entry time.
local LINK = "addon:" .. ADDON .. ":hit:"
local function NotNewLink(run)
    return " |cff71d5ff|H" .. LINK .. "notnew:" .. run.t .. "|h[Not a new instance]|h|r"
end

local function SendGroup(text)
    local channel = IsInRaid() and "RAID" or IsInGroup() and "PARTY" or nil
    if not channel then return end
    pcall(C_ChatInfo.SendChatMessage, (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")), channel)
end

local TOO_MANY = TRANSFER_ABORT_TOO_MANY_INSTANCES or "You have entered too many instances recently."
local RESET = Pattern(INSTANCE_RESET_SUCCESS or "%s has been reset.") .. "$"
local RESET_INSIDE = Pattern(INSTANCE_RESET_FAILED or "Cannot reset %s.  There are players still inside the instance.") .. "$"

-- The game's own lines outside instances: you can't enter another instance, or an instance was reset.
function I:SystemMessage(message)
    if message == TOO_MANY then
        local limit = self.db.profile.limitHour
        local count = self:Entries(3600, hourTimes)
        local oldest = count > 0 and I.Duration(max(hourTimes[1] + 3600 - time(), 60)) or nil
        if count >= limit then
            local frees = I.Duration(max(hourTimes[count - limit + 1] + 3600 - time(), 60))
            HST:Print(count .. " of " .. limit .. " instances this hour. A place frees in " .. frees .. ".")
        else
            HST:Print("The game counts more instances than the " .. count .. " of " .. limit .. " seen here this hour."
                .. (oldest and (" The oldest here frees in " .. oldest .. ".") or ""))
        end
        return
    end
    if not self.db.profile.sayReset then return end
    local name, inside = message:match(RESET), false
    -- Not reset for those still inside; it is for everyone outside, and anyone who leaves.
    if not name then name, inside = message:match(RESET_INSIDE), true end
    if not (name and IsInGroup() and UnitIsGroupLeader("player")) then return end
    SendGroup(name .. " has been reset." .. (inside and " Anyone still inside gets the new one once they leave." or ""))
end

-- While the run's copy of the instance isn't known, your casts (and the mobs you target) are watched until one says.
function I:WatchCopy(on)
    local events = self.events
    for _, event in ipairs(CAST_EVENTS) do
        if on then events:RegisterUnitEvent(event, "player") else events:UnregisterEvent(event) end
    end
    for _, event in ipairs(ID_EVENTS) do
        if on then pcall(events.RegisterEvent, events, event) else events:UnregisterEvent(event) end
    end
end

function I:Enter(name, kind, difficulty, mapID, login, reload)
    local run = self.run
    if run and run.map == mapID then SeeMap(run, MapHere()); return end -- a zone change inside the same instance
    if run then self:Leave() end
    local char = self:Character()
    if not char then
        -- The game doesn't know your name yet (logging in): once more in a moment.
        if not self.retry then
            self.retry = true
            C_Timer.After(2, function()
                self.retry = false
                if self:Recording() and not self.run then self:CheckZone(login, reload) end
            end)
        end
        return
    end
    local p = self.db.profile
    local runs, now, entered = char.runs, time(), false
    local last = runs[#runs]
    local level = Number(UnitLevel("player")) or 0
    -- A /reload inside goes on with the run; so does coming back as a ghost (left as one, or entering as one). Any
    -- other way in is a new instance, until a cast says it's the copy the run before was in (I:LearnCopy).
    if last and last.map == mapID and ((reload and last.e == nil) or (last.e and (last.gh or Ghost()))) then
        run = last
        if run.e then run.re = (run.re or 0) + 1 end
        run.e, run.gh = nil, nil
    else
        run = { t = now, s = now, d = 0, n = name, map = mapID, ty = kind, lv = level, xp = 0, k = 0, dt = 0, g = 0, sp = 0 }
        if difficulty then run.df = difficulty end
        runs[#runs + 1] = run
        self:Prune(char)
        entered = true
    end
    SeeMap(run, MapHere())
    self.run, self.since = run, GetTime()
    self.lastXP, self.lastMax, self.lastLevel = UnitXP("player") or 0, UnitXPMax("player") or 0, level
    self.money = GetMoney() or 0
    wipe(rosterNames)
    if not self.ticker then
        self.ticker = C_Timer.NewTicker(TOUCH_EVERY, function()
            if self.run then
                self:Touch()
                SeeMap(self.run, MapHere())
                if self.rosterOpen then self:Roster(true) end
            end
        end)
    end
    local events = self.events
    events:UnregisterEvent("CHAT_MSG_SYSTEM")
    events:RegisterUnitEvent("PLAYER_XP_UPDATE", "player")
    for _, event in ipairs(LIVE_EVENTS) do pcall(events.RegisterEvent, events, event) end
    if not run.cp then self:WatchCopy(true) end
    self:Roster()
    if entered then
        self:WatchFree()
        if p.sayEnter then
            HST:Print((login and "Logged in inside " or "Entered ") .. name .. ". " .. self:HourText() .. NotNewLink(run))
        end
    end
    self:Refresh()
end

function I:Leave(turnedOff)
    local run = self.run
    if not run then return end
    self:Touch()
    run.e = time()
    self.run, self.rosterOpen = nil, nil
    if self.ticker then self.ticker:Cancel(); self.ticker = nil end
    local events = self.events
    events:UnregisterEvent("PLAYER_XP_UPDATE")
    for _, event in ipairs(LIVE_EVENTS) do events:UnregisterEvent(event) end
    self:WatchCopy(false)
    -- A corpse run leaves and comes back: the summary waits until you leave alive.
    local ghost = UnitIsDeadOrGhost("player")
    if IsSecret(ghost) then ghost = false end
    -- Left as a ghost (or with the tweak turned off inside): coming back is the same run.
    run.gh = (ghost or turnedOff) and true or nil
    local p = self.db.profile
    if p.sayLeave and not turnedOff and not ghost then
        local xp, cap = Number(UnitXP("player")), Number(UnitXPMax("player"))
        local summary = I.Summary(run, nil, xp and cap and cap > 0 and run.xp > 0 and (cap - xp) or nil)
        HST:Print(summary)
        if p.sayLeaveGroup and IsInGroup() and not IsInRaid() then SendGroup(summary) end
    end
    self:WatchFree()
    self:Refresh()
end

-- Your XP since the last look, as the XP bar counts it; a level-up adds the rest of the old level.
function I:SampleXP()
    local run = self.run
    local xp, cap, level = UnitXP("player") or 0, UnitXPMax("player") or 0, Number(UnitLevel("player")) or self.lastLevel
    -- The level never goes back: a look that still reads the old one after a level-up keeps the new one, or the next
    -- look would count the whole bar as gained.
    if level < self.lastLevel then level = self.lastLevel end
    local gain = 0
    if self.lastMax <= 0 then
        gain = 0 -- the bar wasn't known at the last look (or there's no XP to gain): this look only notes it
    elseif level == self.lastLevel and xp < self.lastXP then
        -- The bar reset before the level caught up: a level-up all the same.
        level = level + 1
        gain = max(0, self.lastMax - self.lastXP) + xp
    elseif level == self.lastLevel then
        gain = xp - self.lastXP
    elseif level == self.lastLevel + 1 then
        -- The level can arrive before its bar: the bar's own event counts it.
        if cap == self.lastMax and xp >= self.lastXP then return end
        gain = max(0, self.lastMax - self.lastXP) + xp
    end
    if level ~= run.lv then run.lv2 = level elseif run.lv2 then run.lv2 = nil end
    self.lastXP, self.lastMax, self.lastLevel = xp, cap, level
    if gain > 0 then run.xp = run.xp + gain end
end

-- Adds a member to the run's group the first time they're seen, and their level (l) as it goes up.
local function AddMember(run, name, class, level)
    local grp = run.grp
    if grp then
        for i = 1, #grp do
            local m = grp[i]
            if m.n == name then
                if level and level > (m.l or 0) then m.l = level end
                return
            end
        end
    else
        grp = {}
        run.grp = grp
    end
    grp[#grp + 1] = { n = name, c = class, l = level }
end

-- A party or raid member. Returns whether their name was known.
local function Member(run, unit, me)
    local name, surname = UnitName(unit)
    name = Text(name)
    if not name or name == UNKNOWN_NAME then return false end
    if IsSecret(surname) then surname = nil end
    name = ns.FullName(name, surname)
    if name == me then return true end
    local _, class = UnitClass(unit)
    if IsSecret(class) or type(class) ~= "string" then class = nil end
    local level = Number(UnitLevel(unit))
    AddMember(run, name, class, level and level > 0 and level or nil)
    return true
end

-- Who stood in each slot at the last look, by GUID (two members can share a first name on WoW Forever): a roster
-- event with the same members costs nothing. A member whose GUID the game doesn't give is looked at every time.
-- Returns whether the member's name was known.
local function Slot(run, index, unit, me)
    local guid = UnitGUID(unit)
    if IsSecret(guid) then guid = nil end
    if guid and rosterNames[index] == guid then return true end
    local known = Member(run, unit, me)
    rosterNames[index] = known and guid or nil
    return known
end

-- Adds the group's members to the run. A name that hasn't arrived yet (rosterOpen) is asked for again at the next
-- roster event, and each minute until then (`again`) a few times: a name that never comes (a member who stays
-- offline, names the game hides inside) isn't asked for all run long.
function I:Roster(again)
    local run = self.run
    if not run then return end
    local count = Number(GetNumGroupMembers()) or 0
    local open = false
    if count > 1 then
        local me = ns.PlayerName()
        if IsInRaid() then
            for i = 1, min(count, 40) do if not Slot(run, i, RAID[i], me) then open = true end end
        else
            for i = 1, min(count - 1, 4) do if not Slot(run, i, PARTY[i], me) then open = true end end
        end
    end
    local looks = again and open and (self.rosterLooks or 0) + 1 or 0
    self.rosterLooks = looks
    self.rosterOpen = open and looks < ROSTER_LOOKS
end

-- The copy of the instance a GUID names: a mob's (Creature-0-server-map-copy-npc-spawn) or a cast's
-- (Cast-type-server-map-copy-spell-cast), not hidden. The map is the same for every copy.
local function CopyOf(guid)
    if type(guid) ~= "string" then return nil end
    local kind, copy = guid:match("^(%a+)%-%d+%-%d+%-%d+%-(%d+)%-")
    if kind ~= "Creature" and kind ~= "Cast" then return nil end
    copy = tonumber(copy)
    return copy and copy > 0 and copy or nil
end

-- Adds `from`'s numbers to `into`.
local function Merge(into, from)
    into.d, into.xp, into.k, into.dt = into.d + from.d, into.xp + from.xp, into.k + from.k, into.dt + from.dt
    into.g, into.sp = into.g + from.g, into.sp + from.sp
    if from.lv2 then into.lv2 = from.lv2 end
    if from.av then into.av = (into.av or 0) + from.av end
    if from.rep then
        into.rep = into.rep or {}
        for faction, amount in pairs(from.rep) do into.rep[faction] = (into.rep[faction] or 0) + amount end
    end
    if from.items then
        into.items = into.items or {}
        for _, item in ipairs(from.items) do
            local found = false
            for _, have in ipairs(into.items) do
                if have[1] == item[1] then have[2] = have[2] + item[2]; found = true; break end
            end
            if not found then into.items[#into.items + 1] = { item[1], item[2] } end
        end
    end
    if from.grp then for _, m in ipairs(from.grp) do AddMember(into, m.n, m.c, m.l) end end
    if from.maps then for _, map in ipairs(from.maps) do SeeMap(into, map) end end
    if from.dl then
        into.dl = into.dl or {}
        for _, d in ipairs(from.dl) do
            if #into.dl < 20 then into.dl[#into.dl + 1] = d end
        end
    end
end

-- A cast (or a mob: `mob`) may name the copy of the instance you're in. A new run in the copy the run before it was
-- in is that run again: it's merged back, and isn't counted as another instance.
function I:LearnCopy(guid, mob)
    if IsSecret(guid) then
        -- Hidden here: a mob's always is (WoW Forever's instances), so only casts can tell.
        if mob then for _, event in ipairs(ID_EVENTS) do self.events:UnregisterEvent(event) end end
        return
    end
    local run = self.run
    local copy = run and CopyOf(guid)
    if not copy then return end
    self:WatchCopy(false)
    if run.cp then return end
    run.cp = copy
    local char = self:Character()
    if not char then return end
    local runs = char.runs
    local n = #runs
    local before = runs[n] == run and runs[n - 1]
    if not (before and before.e and before.map == run.map and before.cp == copy) then return end
    self:MergeBack(runs, n)
    if self.db.profile.sayEnter then
        HST:Print("Same " .. run.n .. " as your last run, so it isn't counted. " .. self:HourText())
    end
end

-- Folds this character's run at `i` into the run before it, which goes on: the one you're inside, or one that's over.
function I:MergeBack(runs, i)
    local run, before = runs[i], runs[i - 1]
    local live = run == self.run
    if live then self:Touch() end
    Merge(before, run)
    table.remove(runs, i)
    before.re, before.s = (before.re or 0) + 1, run.s
    before.cp = before.cp or run.cp
    if live then
        before.e, before.gh = nil, nil
        self.run = before
        wipe(rosterNames)
    else
        before.e = run.e
    end
    self:WatchFree()
    self:Refresh()
end

-- "Not a new instance": the run entered at `t` is the instance of your run before it (merged back), or, with none
-- of that instance just before, isn't counted.
function I:NotNew(t)
    local char = self:Character()
    if not char then return end
    local runs = char.runs
    for i = #runs, 1, -1 do
        local run = runs[i]
        if run.t == t then
            local before = runs[i - 1]
            if before and before.map == run.map and before.e then
                self:MergeBack(runs, i)
                HST:Print("Added to your " .. run.n .. " run before it. " .. self:HourText())
            elseif not run.nc then
                run.nc = true
                self:WatchFree()
                self:Refresh()
                HST:Print(run.n .. " isn't counted. " .. self:HourText())
            end
            return
        end
    end
end

-- Clicks on Instance Tracker's chat links.
if EventRegistry then
    EventRegistry:RegisterCallback("SetItemRef", function(_, link)
        if type(link) ~= "string" or link:sub(1, #LINK) ~= LINK then return end
        local t = tonumber(link:match("^notnew:(%d+)$", #LINK + 1))
        if t and I:IsEnabled() then I:NotNew(t) end
    end, I)
end

-- How many of its item a loot message names.
local function LootCount(message)
    return tonumber(message:match("|h|rx(%d+)")) or tonumber(message:match("|hx(%d+)")) or 1
end
I.LootCount = LootCount

-- An item you looted, by the link in the game's message, kept from the chosen quality up (and while its quality isn't
-- known yet). Whatever its quality, what it sells for at auction right now is added to the run's auction value, when
-- Super Auction House has a price for it (prices change, so it's counted as it's looted).
function I:Loot(message)
    local run = self.run
    local id = tonumber(message:match("item:(%d+)"))
    if not id then return end
    -- Asked whether it's hidden before anything else: a hidden value can't even be compared with nil.
    local quality = C_Item.GetItemQualityByID(id)
    local hidden = IsSecret(quality)
    if not hidden and quality == nil then
        quality = select(3, C_Item.GetItemInfo(id))
        hidden = IsSecret(quality)
    end
    local count
    local value = self.db.profile.auction and ns.AuctionValue(id)
    if value then
        count = LootCount(message)
        -- Gear with a suffix or a level of its own has its own price, by its link.
        if hidden or quality == nil or quality >= 2 then
            local link = message:match("|H(item:[%-%d:]+)|h")
            value = link and ns.AuctionValue(link) or value
        end
        run.av = (run.av or 0) + value * count
    end
    if hidden or (quality ~= nil and quality < self.db.profile.lootQuality) then return end
    count = count or LootCount(message)
    local items = run.items
    if items then
        for i = 1, #items do
            local item = items[i]
            if item[1] == id then item[2] = item[2] + count; return end
        end
    else
        items = {}
        run.items = items
    end
    items[#items + 1] = { id, count }
end

function I:Reputation(message)
    local run = self.run
    local faction, amount = message:match(REP_UP)
    local sign = 1
    if not faction then faction, amount = message:match(REP_DOWN); sign = -1 end
    if not faction then return end
    amount = tonumber(amount)
    if not amount then return end
    local rep = run.rep
    if not rep then rep = {}; run.rep = rep end
    rep[faction] = (rep[faction] or 0) + sign * amount
end

local ZONE_EVENTS = { "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }
ns.Listen(I, ZONE_EVENTS, function(self, event, a, b)
    local run = self.run
    if event == "CHAT_MSG_SYSTEM" then
        if not IsSecret(a) and type(a) == "string" then self:SystemMessage(a) end
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- Logging in or reloading closes runs the game ended inside; a reload inside goes on with the run.
        self:CheckZone(a or b, b)
    elseif event == "ZONE_CHANGED_NEW_AREA" then
        self:CheckZone()
    elseif not run then
        return
    elseif event == "PLAYER_LOGOUT" then
        self:Touch()
    elseif event == "ZONE_CHANGED" or event == "ZONE_CHANGED_INDOORS" then
        SeeMap(run, MapHere()) -- another floor of the same instance
    elseif event == "PLAYER_XP_UPDATE" or event == "PLAYER_LEVEL_UP" then
        self:Touch()
        self:SampleXP()
        self:Refresh(true)
    elseif event == "CHAT_MSG_COMBAT_XP_GAIN" then
        -- Text the game hides can't be read for what gave the XP: inside an instance that's a kill, nearly always.
        if IsSecret(a) or (type(a) == "string" and a:match(KILL)) then
            self:Touch()
            run.k = run.k + 1
            self:Refresh(true)
        end
    elseif event == "PLAYER_MONEY" then
        local money = GetMoney() or 0
        local change = money - self.money
        self.money = money
        if change > 0 then run.g = run.g + change elseif change < 0 then run.sp = run.sp - change end
        self:Touch()
        self:Refresh(true)
    elseif event == "CHAT_MSG_LOOT" then
        if IsSecret(a) or type(a) ~= "string" then return end
        for i = 1, #LOOT_PREFIXES do
            if a:find(LOOT_PREFIXES[i], 1, true) == 1 then
                self:Loot(a)
                self:Refresh(true)
                return
            end
        end
    elseif event == "CHAT_MSG_COMBAT_FACTION_CHANGE" then
        if not IsSecret(a) and type(a) == "string" then self:Reputation(a); self:Refresh(true) end
    elseif event == "PLAYER_DEAD" then
        self:Touch()
        run.dt = run.dt + 1
        run.dl = run.dl or {}
        if #run.dl < 20 then
            local entry = { t = time() }
            run.dl[#run.dl + 1] = entry
            local dr = ns.DeathRecap
            if dr and dr:IsEnabled() and dr.LastHeadline then
                C_Timer.After(0.05, function()
                    local h = dr:LastHeadline()
                    if h then entry.s = h end
                end)
            end
        end
        self:Refresh(true)
    elseif event == "GROUP_ROSTER_UPDATE" then
        self:Roster()
        self:Refresh(true)
    elseif event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_SUCCEEDED" then
        self:LearnCopy(b)
    elseif ID_UNITS[event] then
        self:LearnCopy(UnitGUID(ID_UNITS[event]), true)
    end
end)

function I:OnListen()
    self.recording = self.db.profile.record
    if not self.recording then
        self.events:UnregisterAllEvents()
    elseif HST.worldEntry then
        self:CheckZone() -- turned on after logging in: there's no entering the world to hear
    end
    if self.Timer then self.Timer:SyncEnabled() end
end

-- Record Runs switched on or off, or another profile's: nothing is listened to while it's off.
function I:SyncRecording()
    local record = self.db.profile.record
    if not self:IsEnabled() or not self.events or record == self.recording then return end
    self.recording = record
    if record then
        for _, event in ipairs(ZONE_EVENTS) do self.events:RegisterEvent(event) end
        if HST.worldEntry then self:CheckZone() end
    else
        self:Leave(true)
        self.events:UnregisterAllEvents()
    end
end

function I:OnUnlisten()
    self:Leave(true)
    if self.Window then self.Window.Close() end
    if self.Timer then self.Timer:SyncEnabled() end
end

---------------------------------------------------------------------------
-- The window (InstanceTrackerWindow.lua builds it the first time it opens)
---------------------------------------------------------------------------
function I:Toggle()
    if self.info.unavailable then return HST:Print(self.info.unavailable) end
    if not self:IsEnabled() then return HST:Print("Turn on Instance Tracker to open its window.") end
    self.Window.Toggle()
end

function I:ResetPosition()
    local p = self.db.profile
    p.posX, p.posY = nil, nil
    if self.Window and self.Window.frame then self.Window.Place() end
end

-- Settings changed, or the profile did: the window and timer follow.
function I:Apply()
    self:SyncRecording()
    if self:IsEnabled() then self:WatchFree() end
    if self.Window and self.Window.frame then self.Window.Apply() end
    if self.Timer then
        self.Timer:SyncEnabled()
        self.Timer:Apply()
    end
end

-- Something a shown window reads changed. A run's own events (`live`) come several to a kill: the window notes them
-- and repaints once, at its next look (it looks every second).
function I:Refresh(live)
    local window = self.Window
    if not (window and window.frame and window.frame:IsShown()) then return end
    if live then window.dirty = true else window.Refresh() end
end

-- /hit and /hst instances open or close the window; with "settings", the settings.
local function Command(rest)
    rest = ns.Trim((rest or ""):lower())
    if rest == "settings" then return HST:OpenSettings("InstanceTracker") end
    I:Toggle()
end
HST.commands.instances = Command
SLASH_HSTINSTANCES1 = "/hit"
SlashCmdList.HSTINSTANCES = Command

---------------------------------------------------------------------------
-- Settings preview: the hour's entries as pips filling against the limit, with what's said in chat.
---------------------------------------------------------------------------
local PIP, PIP_GAP, PREVIEW_PIPS = 10, 6, 6
function I.info.preview(frame)
    local W = ns.Widgets
    local v = frame.hstInstances
    if not v then
        v = { pips = {} }
        frame.hstInstances = v
        v.card = CreateFrame("Frame", nil, frame)
        v.card:SetSize(200, 54)
        W.Box(v.card, W.C.card, W.C.border)
        v.title = W.Text(v.card, "GameFontNormalSmall", W.C.header)
        v.title:SetPoint("TOPLEFT", 12, -10)
        v.title:SetText("Instances this hour")
        v.count = W.Text(v.card, "GameFontHighlightSmall", W.C.bright, "RIGHT")
        v.count:SetPoint("TOPRIGHT", -12, -10)
        v.line = W.Text(v.card, "GameFontHighlightSmall", W.C.muted)
        v.line:SetPoint("BOTTOMLEFT", 12, 9)
        v.chat = W.ChatLine(frame, "")
        W.Column(frame, { v.card, 12, v.chat })
    end
    local p = I.db.profile
    local limit = p.limitHour
    local pips = min(limit, PREVIEW_PIPS) -- the card is narrow
    for i = 1, max(pips, #v.pips) do
        local pip = v.pips[i]
        if not pip and i <= pips then
            pip = W.Dot(v.card, PIP, W.C.trackOff)
            v.pips[i] = pip
        end
        if pip then
            pip:ClearAllPoints()
            pip:SetPoint("BOTTOMLEFT", 12 + (i - 1) * (PIP + PIP_GAP), 9)
            pip:SetShown(i <= pips)
        end
    end
    v.line:ClearAllPoints()
    v.line:SetPoint("BOTTOMLEFT", 12 + pips * (PIP + PIP_GAP) + 4, 9)
    local filled = min(3, pips)
    local chat = p.sayEnter and ("Entered Deadmines. " .. filled .. " of " .. limit .. " instances this hour.")
        or p.sayLeave and "Deadmines: 42m, 12.3k XP (17.6k an hour), " .. ns.Money(21400, 12) .. ", 48 kills." or nil
    v.chat:SetShown(chat ~= nil)
    if chat and v.chatText ~= chat then v.chatText = chat; v.chat:SetText(W.Chat(chat)) end
    v.line:SetText("next frees in 23m")
    W.Loop(frame, 6, function(t)
        local shown = 0
        for i = 1, filled do
            local on = W.Ease(t, 0.6 + (i - 1) * 0.9, 1.0 + (i - 1) * 0.9)
            W.Paint(v.pips[i], on > 0.5 and W.C.accent or W.C.trackOff)
            if on > 0.5 then shown = i end
        end
        for i = filled + 1, pips do W.Paint(v.pips[i], W.C.trackOff) end
        v.count:SetText(shown .. " of " .. limit)
        v.chat:SetAlpha(W.Window(t, 0.6 + filled * 0.9, 5.6, 0.3))
    end, 3.5)
end
