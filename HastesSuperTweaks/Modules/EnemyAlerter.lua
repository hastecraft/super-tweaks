-- Enemy Alerter: a list of the enemy players near you, with a sound and a message when one shows up, when one on your
-- Kill on sight list does, and when one goes into stealth. An enemy is a player of the other faction whose nameplate
-- shows, whom you target or mouse over, or whom a unit in sight (a nameplate's, your target, someone in your group) targets. The game's
-- combat log is closed to addons on WoW Forever, so players who are near but in none of those places aren't seen.
-- A player stays listed while their nameplate shows and for a number of seconds after they were last seen. A row dims
-- once the player is out of sight, turns red while they target you, and says "Stealth" after they hide. Clicking a row
-- targets the player: the rows' buttons are the game's secure buttons, which can only be changed out of combat, so
-- during a fight a row keeps its player (one who leaves is blanked, one who arrives goes below) and the list is put
-- in order again when the fight ends.
-- Players are kept per realm for all your characters, with your wins and losses against them: a win is your killing
-- blow (PARTY_KILL), a loss a death while exactly one listed enemy had you targeted.
-- Out in the world this costs the nameplate, target, mouseover and target-change events (for a nameplate: one game
-- call for a mob, two for a player of your faction, three for an enemy already listed), every spell cast seen while
-- stealth alerts are on (two table lookups for a unit that isn't a listed enemy), and a two-second tick while anyone
-- is listed. In instances, and in cities and inns when chosen, only the zone and resting events are listened to.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret = ns.IsSecret
local floor, max, min = math.floor, math.max, math.min
local GetTime = GetTime

local E = HST:NewFeature("EnemyAlerter", {
    name = "Enemy Alerter", category = "pvp", order = 4.5, command = "enemies", enabledByDefault = false,
    summary = "Lists the enemy players near you and alerts you when one shows up.",
    examples = { "sound", "kosSound", "stealth" },
    description = "Lists the enemy players near you and alerts you when one shows up, goes into stealth or is on your "
        .. "Kill on sight list. Click a row to target the player, or right-click it for more. Move it in Edit "
        .. "Mode.",
})
ns.EnemyAlerter = E

local SOUND_DIR = [[Interface\AddOns\HastesSuperTweaks\Sounds\]]
local CUSTOM_FILES = {
    ["Enemy: Radar Ping"] = SOUND_DIR .. "EnemyDetected.ogg",
    ["Enemy: Stealth"] = SOUND_DIR .. "EnemyStealth.ogg",
    ["Enemy: Kill on Sight"] = SOUND_DIR .. "EnemyKOS.ogg",
    ["Enemy: Group"] = SOUND_DIR .. "EnemyCrowd.ogg",
}
local KITS = { raidwarning = 8959, readycheck = 8960, queue = 8459, alarm = 12867 }
local soundCache = { count = -1 }
local SOUND_OPTS = { first = {
    { "none", "None" },
    { "Enemy: Radar Ping", "Enemy: Radar Ping" },
    { "Enemy: Kill on Sight", "Enemy: Kill on Sight" },
    { "Enemy: Stealth", "Enemy: Stealth" },
    { "Enemy: Group", "Enemy: Group" },
    { "queue", "Battleground queue" },
    { "raidwarning", "Raid warning" },
    { "readycheck", "Ready check" },
    { "alarm", "Alarm clock" },
} }
local function SoundChoices() return ns.SoundMenu(soundCache, SOUND_OPTS) end
E.DEFAULT_X, E.DEFAULT_Y = -380, -60
-- realm.players[key] = { n = name, c = class, l = level (-1: too high to tell), r = race, g = guild, t = last seen,
-- z = zone seen in, w = wins, d = losses, kos = true }, keyed by ns.NameKey. realm.ignore[key] = name.
E.defaults = { profile = {
    sound = "Enemy: Radar Ping", kosSound = "Enemy: Kill on Sight", stealth = true, stealthSound = "Enemy: Stealth",
    screen = true, chat = false, crowd = 0, crowdSound = "Enemy: Group",
    flagged = false, resting = true, keep = 60, days = 60,
    rows = 10, width = 170, x = E.DEFAULT_X, y = E.DEFAULT_Y, font = "Inter Semi Bold", fontSize = 12,
    outline = "OUTLINE", background = 0.6, hidden = false,
}, realm = { players = {}, ignore = {} } }

function E:OnInitialize()
    self.db = HST.db:RegisterNamespace(self:GetName(), self.defaults)
    ns.OnProfile(self, "Apply")
    -- slots[i]: the enemy on the list's row i (false: a row blanked during a fight). byKey[key]: a listed enemy.
    -- guids[guid]: a player's key once read, false for an ignored one. plate[unit]: the listed enemy a nameplate shows.
    -- gone[unit], goneAt[unit]: the enemy a nameplate last showed, and when it went.
    self.slots, self.byKey, self.guids, self.plate, self.gone, self.goneAt = {}, {}, {}, {}, {}, {}
end

local SIDES = { Alliance = true, Horde = true }
local UNKNOWN = UNKNOWNOBJECT
local RED = { 0.9, 0.28, 0.23 }
local WATCHED = { "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "UPDATE_MOUSEOVER_UNIT", "PLAYER_TARGET_CHANGED",
    "UNIT_TARGET", "PARTY_KILL", "PLAYER_DEAD" }
local DIM_AFTER, STEALTH_SHOWN, GONE_WINDOW, AIMED_WINDOW = 5, 10, 1.5, 6
-- TARGET_OF[unit]: the token of a unit's target, for nameplates, your target and your group; false for the rest.
local TARGET_OF = setmetatable({ target = "targettarget" }, { __index = function(t, unit)
    local token = (unit:find("^nameplate%d") or unit:find("^party%d") or unit:find("^raid%d")) and unit .. "target" or false
    t[unit] = token
    return token
end })

-- Whether a spell hides its caster, by ID once asked. The names are the game's, so every rank and language matches.
local STEALTH, stealthNames = {}, nil
local function Hides(spellID)
    local hides = STEALTH[spellID]
    if hides ~= nil then return hides end
    if not stealthNames then
        stealthNames = {}
        -- Stealth, Prowl, Vanish, Shadowmeld.
        for _, id in ipairs({ 1784, 5215, 1856, 20580 }) do
            local name = ns.SpellName(id)
            if name then stealthNames[name] = true end
        end
    end
    local name = ns.SpellName(spellID)
    hides = name ~= nil and stealthNames[name] or false
    STEALTH[spellID] = hides
    return hides
end

-- "Name, 34 Rogue", with what's known of the player.
local function Describe(rec)
    local class = rec.c and (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[rec.c] or rec.c)
    local level = rec.l and (rec.l > 0 and tostring(rec.l) or "??")
    if level and class then return ("%s, %s %s"):format(rec.n, level, class) end
    return class and (rec.n .. ", " .. class) or rec.n
end

---------------------------------------------------------------------------
-- Alerts
---------------------------------------------------------------------------
-- One sound at a time: a group riding past is one alert, not ten.
local function Play(self, choice, sample)
    if not choice or choice == "none" then return end
    local file, kit = CUSTOM_FILES[choice], KITS[choice]
    if not (file or kit) then
        local sound, isKit = ns.SoundFile(choice)
        if isKit then kit = sound else file = sound end
        if not sound then return end
    end
    if not sample then
        local now = GetTime()
        if now - (self.played or 0) < 1.5 then return end
        self.played = now
    end
    if file then PlaySoundFile(file, "Master") else PlaySound(kit, "Master") end
end

local function Notice(self, text)
    local p = self.db.profile
    if p.screen then
        local color = ChatTypeInfo and ChatTypeInfo.RAID_WARNING
        if RaidWarningUtil and RaidWarningUtil.AddMessage then RaidWarningUtil.AddMessage(text, color)
        elseif RaidNotice_AddMessage and RaidWarningFrame then RaidNotice_AddMessage(RaidWarningFrame, text, color) end
    end
    if p.chat then HST:Print(text) end
end

function E:Alert(entry)
    local rec, p = entry.rec, self.db.profile
    if rec.kos then
        Play(self, p.kosSound)
        Notice(self, "Kill on sight: " .. Describe(rec) .. (rec.note and (" (" .. rec.note .. ")") or ""))
    else
        Play(self, p.sound)
        Notice(self, "Enemy: " .. Describe(rec))
    end
end

---------------------------------------------------------------------------
-- The list
---------------------------------------------------------------------------
-- Kill on sight players first, then in the order they showed up.
local function Before(a, b)
    local x, y = a.rec.kos and 1 or 0, b.rec.kos and 1 or 0
    if x ~= y then return x > y end
    return a.first < b.first
end

-- The list changed. In a fight the rows' buttons can't follow, so they do once it ends.
function E:Changed()
    if InCombatLockdown() then
        self.stale = true
        self:Paint()
    else
        self:Sync()
    end
end

-- Takes the enemy on row i off the list.
local function Drop(self, i)
    local slots = self.slots
    local entry = slots[i]
    entry.rec.t = time()
    self.byKey[entry.key] = nil
    if entry.plates > 0 then
        for unit, shown in pairs(self.plate) do
            if shown == entry then self.plate[unit] = nil end
        end
    end
    if InCombatLockdown() then
        slots[i] = false
        self.stale = true
    else
        table.remove(slots, i)
    end
end

function E:Remove(key)
    local slots = self.slots
    for i = 1, #slots do
        if slots[i] and slots[i].key == key then
            Drop(self, i)
            return self:Changed()
        end
    end
end

function E:Clear()
    local slots = self.slots
    if #slots == 0 then return end
    for i = #slots, 1, -1 do
        if slots[i] then Drop(self, i) end
    end
    self:Changed()
end

-- A player of the other faction not yet listed: read, listed and announced. `key` is theirs when read before.
function E:Meet(unit, guid, key)
    local realm = self.db.realm
    if not key then
        local name, surname = UnitName(unit)
        if IsSecret(name) or type(name) ~= "string" or name == "" or name == UNKNOWN then return end
        if IsSecret(surname) or type(surname) ~= "string" then surname = nil end
        name = ns.FullName(name, surname)
        key = ns.NameKey(name)
        if realm.ignore[key] then
            self.guids[guid] = false
            return
        end
        self.guids[guid] = key
        -- Listed already: the players read before were forgotten since.
        local listed = self.byKey[key]
        if listed then
            listed.seen = GetTime()
            return listed
        end
        local known = realm.players[key]
        if known then known.n = name else realm.players[key] = { n = name } end
    end
    local rec = realm.players[key]
    if not rec then
        self.guids[guid] = nil
        return
    end
    local _, class = UnitClass(unit)
    if not IsSecret(class) and type(class) == "string" then rec.c = class end
    local level = UnitLevel(unit)
    if not IsSecret(level) and type(level) == "number" then rec.l = level end
    local race = UnitRace(unit)
    if not IsSecret(race) and type(race) == "string" then rec.r = race end
    local guild = GetGuildInfo(unit)
    if not IsSecret(guild) then rec.g = type(guild) == "string" and guild or nil end
    rec.t, rec.z = time(), self.zoneName
    local now = GetTime()
    local entry = { key = key, rec = rec, first = now, seen = now, plates = 0 }
    self.byKey[key] = entry
    local slots = self.slots
    slots[#slots + 1] = entry
    if not self.ticker then
        if not self.onTick then self.onTick = function() self:Tick() end end
        self.ticker = C_Timer.NewTicker(2, self.onTick)
    end
    -- Met some other way while their nameplate shows (taken off the list by hand, say): it still counts as showing.
    -- The game raises an error for party<n>/raid<n> and for compound tokens (party1target, boss1targetpet), and the
    -- units reached through TARGET_OF are exactly those, so only a token it accepts is ever asked about.
    local safePlateUnit = ns.PlateUnit(unit)
    local shown = safePlateUnit and C_NamePlate.GetNamePlateForUnit(safePlateUnit)
    local token = shown and (shown.unitToken or shown.namePlateUnitToken)
    if not IsSecret(token) and token and type(token) == "string" and token ~= unit then
        local was = self.plate[token]
        if was and was ~= entry then was.plates = was.plates - 1 end
        self.plate[token] = entry
        entry.plates = 1
    end
    self:Alert(entry)
    local crowd = self.db.profile.crowd
    if crowd > 0 and not self.crowded then
        local count = 0
        for i = 1, #slots do
            if slots[i] then count = count + 1 end
        end
        if count >= crowd then
            self.crowded = true
            Play(self, self.db.profile.crowdSound)
            Notice(self, count .. " enemies nearby")
        end
    end
    self:Changed()
    return entry
end

-- The listed enemy a unit is, listing them when they're new; nil for everyone and everything else.
local function See(self, unit)
    local player = UnitIsPlayer(unit)
    if IsSecret(player) or not player then return end
    local faction = UnitFactionGroup(unit)
    if IsSecret(faction) or faction == self.faction or not SIDES[faction] then return end
    local guid = UnitGUID(unit)
    if IsSecret(guid) or not guid then return end
    local key = self.guids[guid]
    if key == false then return end
    local entry = key and self.byKey[key]
    if entry then
        entry.seen = GetTime()
        return entry
    end
    if self.db.profile.flagged then
        local flagged = UnitIsPVP(unit)
        if IsSecret(flagged) or not flagged then return end
    end
    return self:Meet(unit, guid, key)
end

-- Whether the enemy a unit is has you targeted.
local function Aim(self, unit, entry)
    local me = UnitIsUnit(TARGET_OF[unit], "player")
    if IsSecret(me) then return end
    me = me and true or false
    if me == (entry.onMe or false) then return end
    entry.onMe = me
    if not me then entry.aimed = GetTime() end
    self:Paint()
end

-- Every two seconds while anyone is listed: players not seen for the time set go, and rows dim.
function E:Tick()
    local slots, now, keep = self.slots, GetTime(), self.db.profile.keep
    -- A target has no event that says it's still there.
    if self.watching then See(self, "target") end
    local dropped
    for i = #slots, 1, -1 do
        local entry = slots[i]
        if entry and entry.plates == 0 and now - entry.seen > keep then
            Drop(self, i)
            dropped = true
        end
    end
    if dropped then self:Changed() else self:Paint() end
end

---------------------------------------------------------------------------
-- Wins and losses
---------------------------------------------------------------------------
function E:Killed(attacker, victim)
    if IsSecret(attacker) or IsSecret(victim) or not victim then return end
    local key = self.guids[victim]
    local rec = key and self.db.realm.players[key]
    if not rec then return end
    if attacker ~= self.me then
        local pet = UnitGUID("pet")
        if IsSecret(pet) or not pet or attacker ~= pet then return end
    end
    rec.w = (rec.w or 0) + 1
end

-- You died. With one listed enemy targeting you, or one who was a moment ago, the loss is theirs; with more, nobody's.
function E:Died()
    if UnitIsFeignDeath then
        local feigning = UnitIsFeignDeath("player")
        if IsSecret(feigning) or feigning then return end
    end
    local slots, now, killer = self.slots, GetTime(), nil
    for i = 1, #slots do
        local entry = slots[i]
        if entry and (entry.onMe or entry.aimed and now - entry.aimed < AIMED_WINDOW) then
            if killer then return end
            killer = entry
        end
    end
    if killer then killer.rec.d = (killer.rec.d or 0) + 1 end
end

---------------------------------------------------------------------------
-- Your lists
---------------------------------------------------------------------------
function E:SetKos(key, on, name)
    local players = self.db.realm.players
    local rec = players[key]
    if not rec then
        if not on then return end
        rec = { n = name or key }
        players[key] = rec
    end
    rec.kos = on or nil
    if self.byKey[key] then self:Changed() end
    HST:RefreshSettings()
end

-- A note on a player, shown with them: in their tooltip, in the Kill on sight alert and list.
function E:SetNote(rec, text)
    text = ns.Trim(text or "")
    rec.note = text ~= "" and text or nil
    HST:RefreshSettings()
end

-- "Wins: 3  Losses: 1" against everyone remembered.
function E:Totals()
    local wins, losses = 0, 0
    for _, rec in pairs(self.db.realm.players) do
        wins, losses = wins + (rec.w or 0), losses + (rec.d or 0)
    end
    return ("Wins: %d  Losses: %d"):format(wins, losses)
end

function E:SetIgnored(key, on, name)
    local realm = self.db.realm
    local rec = realm.players[key]
    realm.ignore[key] = on and (rec and rec.n or name or key) or nil
    -- Players read before are read again, to be passed over or listed.
    wipe(self.guids)
    if on then self:Remove(key) end
    HST:RefreshSettings()
end

-- The names on a list, in order, a line; `kos` for Kill on sight, else Ignored.
function E:Names(kos)
    local names = {}
    if kos then
        for _, rec in pairs(self.db.realm.players) do
            if rec.kos then names[#names + 1] = rec.note and (rec.n .. " (" .. rec.note .. ")") or rec.n end
        end
    else
        for _, name in pairs(self.db.realm.ignore) do names[#names + 1] = name end
    end
    if #names == 0 then return "Nobody." end
    table.sort(names)
    return table.concat(names, ", ")
end

-- Forgets players not seen for the days set, once a day (or now, with `now`). Kill on sight players are kept.
function E:Forget(now)
    local realm, today = self.db.realm, floor(time() / 86400)
    if realm.pruned == today and not now then return end
    realm.pruned = today
    local cutoff, byKey = time() - self.db.profile.days * 86400, self.byKey
    for key, rec in pairs(realm.players) do
        if not (rec.kos or rec.note) and not byKey[key] and (rec.t or 0) < cutoff then realm.players[key] = nil end
    end
    wipe(self.guids)
end

function E:Reset()
    self:Clear()
    wipe(self.db.realm.players)
    wipe(self.guids)
    HST:RefreshSettings()
end

-- The enemies of the last hour, a line each, the latest first.
function E:PrintRecent()
    local now, list = time(), {}
    for _, rec in pairs(self.db.realm.players) do
        if rec.t and now - rec.t < 3600 then list[#list + 1] = rec end
    end
    if #list == 0 then return HST:Print("No enemies in the last hour.") end
    table.sort(list, function(a, b) return a.t > b.t end)
    for _, rec in ipairs(list) do
        local minutes = floor((now - rec.t) / 60)
        HST:Print(("%s: %s%s"):format(Describe(rec), minutes < 1 and "just now" or (minutes .. " min ago"),
            rec.z and (", " .. rec.z) or ""))
    end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
-- The nameplates showing, your target and the mouseover, read as when each showed up.
function E:Scan()
    for _, plate in ipairs(C_NamePlate.GetNamePlates()) do
        local unit = plate.unitToken or plate.namePlateUnitToken
        if type(unit) == "string" then self:Plate(unit) end
    end
    local entry = See(self, "target")
    if entry then Aim(self, "target", entry) end
    See(self, "mouseover")
end

function E:Plate(unit)
    local entry = See(self, unit)
    if entry then
        local was = self.plate[unit]
        if was ~= entry then
            if was then was.plates = was.plates - 1 end
            self.plate[unit] = entry
            entry.plates = entry.plates + 1
            if entry.plates == 1 then self:Paint() end
        end
        Aim(self, unit, entry)
    end
    See(self, TARGET_OF[unit])
end

-- Neutral towns and sanctuaries where IsResting() is false outside the inn, and the zones that hold them (so
-- ZONE_CHANGED is only listened to while in a zone with a neutral town). By area ID: the game names places in the
-- player's language, so the names to look for are read from the game (C_Map.GetAreaInfo) the first time they're needed.
-- A place this client doesn't have (Outland and Northrend on Classic Era) has no name and is left out.
local NEUTRAL_TOWNS = {
    35,   -- Booty Bay
    976,  -- Gadgetzan
    392,  -- Ratchet
    2255, -- Everlook
    977,  -- Steamwheedle Port
    2361, -- Nighthaven
    3425, -- Cenarion Hold
    2268, -- Light's Hope Chapel
    1446, -- Thorium Point
    541,  -- Marshal's Refuge
    2479, -- Emerald Sanctuary
    1769, -- Timbermaw Hold
    3712, -- Area 52
    3565, -- Cenarion Refuge
    3703, -- Shattrath City
    4395, -- Dalaran (Northrend; the ruins in Alterac Mountains are another area)
}

local NEUTRAL_ZONES = {
    33,   -- Stranglethorn Vale
    440,  -- Tanaris
    17,   -- The Barrens
    618,  -- Winterspring
    493,  -- Moonglade
    1377, -- Silithus
    139,  -- Eastern Plaguelands
    51,   -- Searing Gorge
    490,  -- Un'Goro Crater
    361,  -- Felwood
    3523, -- Netherstorm
    3521, -- Zangarmarsh
}

-- The names of the places above in the game's language, by name; made once.
local townNames, zoneNames
local function Names(ids)
    local names = {}
    for i = 1, #ids do
        local name = C_Map.GetAreaInfo(ids[i])
        if not IsSecret(name) and type(name) == "string" and name ~= "" then names[name] = true end
    end
    return names
end

local function InNeutralSubzone()
    local sub = GetSubZoneText()
    return not IsSecret(sub) and type(sub) == "string" and townNames[sub] == true
end

local function InSafeZone(zone)
    local resting = IsResting()
    if not IsSecret(resting) and resting then return true end
    local pvp = C_PvP.GetZonePVPInfo()
    if not IsSecret(pvp) and pvp == "sanctuary" then return true end
    if zone and townNames[zone] then return true end
    return InNeutralSubzone()
end

-- Where you are changed, or a setting did. Enemies are watched for out in the world, and outside cities and inns when
-- that's chosen; the rest of the time the list is empty and hidden.
function E:Arrive()
    local p, events = self.db.profile, self.events
    local on = self:IsEnabled()
    local restful = on and p.resting or false
    if events and restful ~= (self.restful or false) then
        self.restful = restful
        if restful then events:RegisterEvent("PLAYER_UPDATE_RESTING") else events:UnregisterEvent("PLAYER_UPDATE_RESTING") end
    end
    local zone = GetRealZoneText()
    self.zoneName = not IsSecret(zone) and type(zone) == "string" and zone ~= "" and zone or nil
    if restful and not townNames then townNames, zoneNames = Names(NEUTRAL_TOWNS), Names(NEUTRAL_ZONES) end
    local subWatch = restful and self.zoneName ~= nil and zoneNames[self.zoneName] == true
    if events and subWatch ~= (self.subWatch or false) then
        self.subWatch = subWatch
        if subWatch then events:RegisterEvent("ZONE_CHANGED") else events:UnregisterEvent("ZONE_CHANGED") end
    end
    self.inTown = subWatch and InNeutralSubzone() or false
    local inside = IsInInstance()
    local resting = restful and (self.inTown or InSafeZone(self.zoneName)) or false
    local watch = on and self.faction and not (IsSecret(inside) or inside or resting) or false
    local casts = watch and p.stealth or false
    if events and casts ~= (self.casts or false) then
        self.casts = casts
        if casts then events:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED") else events:UnregisterEvent("UNIT_SPELLCAST_SUCCEEDED") end
    end
    if watch ~= (self.watching or false) then
        self.watching = watch
        if events then
            for i = 1, #WATCHED do
                -- Classic Era may lack one of them.
                if watch then pcall(events.RegisterEvent, events, WATCHED[i]) else events:UnregisterEvent(WATCHED[i]) end
            end
        end
        if watch then
            self:Scan()
        else
            self:Clear()
            wipe(self.plate)
            wipe(self.gone)
        end
    end
    self:Paint()
end

ns.Listen(E, { "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_REGEN_ENABLED" }, function(self, event, unit, second, spellID)
    if event == "NAME_PLATE_UNIT_ADDED" then return self:Plate(unit) end
    if event == "NAME_PLATE_UNIT_REMOVED" then
        local entry = self.plate[unit]
        if not entry then return end
        local now = GetTime()
        self.plate[unit] = nil
        self.gone[unit], self.goneAt[unit] = entry, now
        entry.plates = entry.plates - 1
        entry.seen = now
        if entry.plates == 0 and entry.onMe then entry.onMe, entry.aimed = false, now end
        return
    end
    if event == "UNIT_SPELLCAST_SUCCEEDED" then
        -- A rogue who hides loses their nameplate first: the cast then comes on a token that shows nobody, and is put
        -- down to the enemy it showed a moment ago.
        local entry = self.plate[unit]
        if not entry then
            if unit == "target" then
                entry = See(self, unit)
            else
                entry = self.gone[unit]
                if entry and (GetTime() - self.goneAt[unit] > GONE_WINDOW or self.byKey[entry.key] ~= entry) then entry = nil end
            end
            if not entry then return end
        end
        if IsSecret(spellID) or type(spellID) ~= "number" or not Hides(spellID) then return end
        local now = GetTime()
        -- The same cast comes once for each token the caster has.
        if entry.stealth and now - entry.stealth < 1 then return end
        entry.stealth = now
        Play(self, self.db.profile.stealthSound)
        Notice(self, entry.rec.n .. " went into stealth")
        return self:Paint()
    end
    if event == "UNIT_TARGET" then
        local entry = self.plate[unit]
        if not entry and unit == "target" then entry = See(self, unit) end
        if entry then Aim(self, unit, entry) end
        local target = TARGET_OF[unit]
        if target then See(self, target) end
        return
    end
    if event == "PLAYER_TARGET_CHANGED" then
        local entry = See(self, "target")
        if entry then Aim(self, "target", entry) end
        See(self, "targettarget")
        -- Whoever you stopped targeting can't be read any more, unless their nameplate shows.
        local slots, repaint = self.slots, false
        for i = 1, #slots do
            local other = slots[i]
            if other and other ~= entry and other.onMe and other.plates == 0 then
                other.onMe, other.aimed, repaint = false, GetTime(), true
            end
        end
        if repaint then self:Paint() end
        return
    end
    if event == "UPDATE_MOUSEOVER_UNIT" then return See(self, "mouseover") end
    if event == "PARTY_KILL" then return self:Killed(unit, second) end
    if event == "PLAYER_DEAD" then return self:Died() end
    if event == "PLAYER_REGEN_ENABLED" then
        if self.stale then self:Sync() end
        -- Turned off during a fight: this was the last thing waited for.
        if not self:IsEnabled() then self.events:UnregisterEvent(event) end
        return
    end
    if event == "ZONE_CHANGED" then
        local town = InNeutralSubzone()
        if town == (self.inTown or false) then return end
        return self:Arrive()
    end
    if event == "PLAYER_ENTERING_WORLD" and self.watching then
        -- Nameplates don't all say they went across a loading screen.
        local slots = self.slots
        wipe(self.plate)
        wipe(self.gone)
        for i = 1, #slots do
            if slots[i] then slots[i].plates = 0 end
        end
        self:Arrive()
        if self.watching then return self:Scan() end
        return
    end
    self:Arrive()
end)

function E:OnListen()
    local guid, faction = UnitGUID("player"), UnitFactionGroup("player")
    self.me = not IsSecret(guid) and guid or nil
    self.faction = not IsSecret(faction) and faction or nil
    self:Forget()
    self:Apply()
end

function E:OnUnlisten()
    self.restful, self.subWatch, self.inTown, self.casts = false, false, false, false
    self:Apply()
    if self.ticker then self.ticker:Cancel(); self.ticker = nil end
    -- The rows' buttons can't be hidden in a fight: they are when it ends.
    if self.stale then self.events:RegisterEvent("PLAYER_REGEN_ENABLED") end
end

---------------------------------------------------------------------------
-- On screen: a panel with a title, a count and a row for each enemy. The settings preview draws the same panel.
---------------------------------------------------------------------------
local PAD, STRIP, SKULL = 6, 3, "Interface\\TargetingFrame\\UI-TargetingFrame-Skull"

local function StyleText(v, text)
    ns.SetFontShadow(text, v.flags == "")
    ns.SetFont(text, v.font, v.size, v.flags)
end

local function PlaceRow(v, row, i)
    local h = v.rowHeight
    row.frame:ClearAllPoints()
    row.frame:SetPoint("TOPLEFT", 0, -(v.head + (i - 1) * h))
    row.frame:SetPoint("RIGHT")
    row.frame:SetHeight(h)
    row.skull:SetSize(h - 4, h - 4)
    StyleText(v, row.name)
    StyleText(v, row.level)
    row.kos = nil
end

local function NewRow(v, i)
    local frame = CreateFrame("Frame", nil, v)
    local row = { frame = frame }
    row.back = frame:CreateTexture(nil, "BACKGROUND")
    row.back:SetAllPoints()
    row.back:SetColorTexture(RED[1], RED[2], RED[3], 0.35)
    row.back:Hide()
    row.strip = frame:CreateTexture(nil, "ARTWORK")
    row.strip:SetPoint("TOPLEFT", 0, -1)
    row.strip:SetPoint("BOTTOMLEFT", 0, 1)
    row.strip:SetWidth(STRIP)
    row.skull = frame:CreateTexture(nil, "ARTWORK")
    row.skull:SetTexture(SKULL)
    row.skull:SetPoint("LEFT", STRIP + 3, 0)
    row.skull:Hide()
    -- A font from the start: the game refuses text on a font string without one.
    row.level = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.level:SetPoint("RIGHT", -PAD, 0)
    row.level:SetJustifyH("RIGHT")
    row.name = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.name:SetJustifyH("LEFT")
    row.name:SetWordWrap(false)
    v.rows[i] = row
    PlaceRow(v, row, i)
    return row
end

local function NewPanel(parent, name)
    local v = CreateFrame("Frame", name, parent)
    v.bg = v:CreateTexture(nil, "BACKGROUND")
    v.bg:SetAllPoints()
    v.line = v:CreateTexture(nil, "BORDER")
    v.line:SetColorTexture(RED[1], RED[2], RED[3], 0.8)
    v.line:SetHeight(1)
    v.title = v:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    v.title:SetTextColor(RED[1], RED[2], RED[3])
    v.title:SetText("Enemies")
    v.count = v:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    v.count:SetTextColor(RED[1], RED[2], RED[3])
    -- Empties the list.
    v.close = CreateFrame("Button", nil, v)
    v.close.text = v.close:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    v.close.text:SetPoint("CENTER")
    v.close.text:SetText("x")
    v.close.text:SetTextColor(0.6, 0.6, 0.6)
    v.close:SetScript("OnEnter", function(b) b.text:SetTextColor(1, 1, 1) end)
    v.close:SetScript("OnLeave", function(b) b.text:SetTextColor(0.6, 0.6, 0.6) end)
    v.rows = {}
    return v
end

-- The panel's font, background and sizes.
local function Style(v, p)
    v.font, v.flags, v.size = ns.Media("font", p.font), ns.OutlineFlags(p.outline), p.fontSize
    v.rowHeight, v.head = p.fontSize + 6, p.fontSize + 10
    v.bg:SetColorTexture(0, 0, 0, p.background)
    v:SetWidth(p.width)
    StyleText(v, v.title)
    StyleText(v, v.count)
    v.title:ClearAllPoints()
    v.title:SetPoint("TOPLEFT", PAD, -4)
    v.count:ClearAllPoints()
    StyleText(v, v.close.text)
    v.close:SetSize(v.head, v.head - 3)
    v.close:ClearAllPoints()
    v.close:SetPoint("TOPRIGHT")
    v.count:SetPoint("RIGHT", v.close, "LEFT", 0, 0)
    v.line:ClearAllPoints()
    v.line:SetPoint("TOPLEFT", 0, -(v.head - 3))
    v.line:SetPoint("RIGHT")
    for i, row in ipairs(v.rows) do PlaceRow(v, row, i) end
    v.tall = nil
end

-- Row i shows an enemy (a listed one, or a sample: its rec, plates, seen, onMe and stealth), or nothing.
local function PaintRow(v, i, entry, now)
    local row = v.rows[i]
    if not entry then
        if row and row.shown then
            row.shown = false
            row.frame:Hide()
        end
        return
    end
    row = row or NewRow(v, i)
    if not row.shown then
        row.shown = true
        row.frame:Show()
    end
    local rec = entry.rec
    local name, class = rec.n, rec.c or ""
    if row.text ~= name then
        row.text = name
        row.name:SetText(name)
    end
    if row.class ~= class then
        row.class = class
        local color = RAID_CLASS_COLORS[class]
        local r, g, b = 0.8, 0.8, 0.8
        if color then r, g, b = color.r, color.g, color.b end
        row.name:SetTextColor(r, g, b)
        row.strip:SetColorTexture(r, g, b)
    end
    -- What the right side says: the level, -1 for one too high to tell, -2 for a player who just hid.
    local state = entry.stealth and now - entry.stealth < STEALTH_SHOWN and -2 or rec.l or -1
    if row.state ~= state then
        row.state = state
        if state == -2 then
            row.level:SetText("Stealth")
            row.level:SetTextColor(0.72, 0.52, 1)
        else
            row.level:SetText(state > 0 and state or "??")
            row.level:SetTextColor(1, 1, 1)
        end
    end
    local kos = rec.kos and true or false
    if row.kos ~= kos then
        row.kos = kos
        row.skull:SetShown(kos)
        row.name:ClearAllPoints()
        row.name:SetPoint("LEFT", kos and (STRIP + 3 + v.rowHeight - 2) or (STRIP + 5), 0)
        row.name:SetPoint("RIGHT", row.level, "LEFT", -6, 0)
    end
    local onMe = entry.onMe or false
    if row.onMe ~= onMe then
        row.onMe = onMe
        row.back:SetShown(onMe)
    end
    local dim = entry.plates == 0 and now - entry.seen > DIM_AFTER
    if row.dim ~= dim then
        row.dim = dim
        row.frame:SetAlpha(dim and 0.45 or 1)
    end
end

-- The panel shows a list's first `rows` entries, and how many there are in all.
local function PaintPanel(v, list, rows, count, now)
    for i = 1, max(rows, v.painted or 0) do PaintRow(v, i, i <= rows and list[i] or nil, now) end
    v.painted = rows
    if v.n ~= count then
        v.n = count
        v.count:SetText(count)
    end
    if v.tall ~= rows then
        v.tall = rows
        v:SetHeight(v.head + rows * v.rowHeight + 2)
    end
end

-- Shown in Edit Mode with nobody around, and in the settings.
local SAMPLE = {
    { rec = { n = "Grommash", c = "WARRIOR", l = 60, kos = true }, plates = 1, seen = 0, onMe = true },
    { rec = { n = "Zulrokh", c = "ROGUE", l = 58 }, plates = 0, seen = math.huge, stealth = math.huge },
    { rec = { n = "Sen'jira", c = "MAGE", l = -1 }, plates = 1, seen = 0 },
    { rec = { n = "Tharg", c = "SHAMAN", l = 54 }, plates = 0, seen = 0 },
}

-- The panel hangs from its top edge, so it grows downward; its place is the middle of the panel at its tallest.
local function Top(self, v, x, y)
    local p = self.db.profile
    return x or p.x, (y or p.y) + (v.head + p.rows * v.rowHeight + 2) / 2
end

local function Place(self, f, x, y)
    x, y = Top(self, f, x, y)
    f:ClearAllPoints()
    f:SetPoint("TOP", UIParent, "CENTER", x, y)
end

function E:CreateFrame()
    local f = NewPanel(UIParent, "HastesSuperTweaksEnemyAlerter")
    f:SetFrameStrata("LOW")
    f:SetFrameLevel(5)
    -- Not clamped: the rows' buttons are placed apart from the panel, and it must not shift away from them.
    f:Hide()
    f.buttons = {}
    f.close:SetScript("OnClick", function() self:Clear() end)
    self.frame = f
    Style(f, self.db.profile)
    Place(self, f)
    return f
end

function E:Paint()
    local f, slots = self.frame, self.slots
    local list, count = slots, 0
    for i = 1, #slots do
        if slots[i] then count = count + 1 end
    end
    if count == 0 and self.editMode then list, count = SAMPLE, #SAMPLE end
    if count == 0 or self.db.profile.hidden then
        if f and f.shown then
            f.shown = false
            f:Hide()
        end
        return
    end
    f = f or self:CreateFrame()
    PaintPanel(f, list, min(#list, self.db.profile.rows), count, GetTime())
    if not f.shown then
        f.shown = true
        f:Show()
    end
end

---------------------------------------------------------------------------
-- The rows' buttons: a click targets the row's player, a right-click opens its menu, the pointer shows what's known.
---------------------------------------------------------------------------
-- WoW Forever names are "First Surname"; /targetexact takes that, or "First-Surname".
local function Macro(name)
    if not name:find(" ", 1, true) then return "/targetexact " .. name end
    return "/cleartarget\n/targetexact " .. name .. "\n/targetexact [noexists] " .. (name:gsub(" ", "-"))
end

local function Title(menu, text)
    if menu.CreateTitle then return menu:CreateTitle(text) end
    return menu:CreateButton(text)
end

function E:OpenMenu(entry, owner)
    if InCombatLockdown() or not (MenuUtil and MenuUtil.CreateContextMenu) then return end
    local rec, key = entry.rec, entry.key
    MenuUtil.CreateContextMenu(owner, function(_, root)
        Title(root, Describe(rec))
        if root.CreateCheckbox then
            root:CreateCheckbox("Kill on sight", function() return rec.kos == true end,
                function() self:SetKos(key, not rec.kos) end)
        else
            root:CreateButton(rec.kos and "Take off Kill on sight" or "Kill on sight", function() self:SetKos(key, not rec.kos) end)
        end
        root:CreateButton(rec.note and "Change note" or "Add a note", function()
            StaticPopupDialogs.HASTES_SUPER_TWEAKS_ENEMY_NOTE = StaticPopupDialogs.HASTES_SUPER_TWEAKS_ENEMY_NOTE or {
                text = "Note for %s:", button1 = ACCEPT, button2 = CANCEL,
                hasEditBox = true, maxLetters = 60,
                OnShow = function(popup, data)
                    local box = popup.editBox or popup.EditBox
                    box:SetText(data.note or ""); box:HighlightText(); box:SetFocus()
                end,
                OnAccept = function(popup, data) E:SetNote(data, (popup.editBox or popup.EditBox):GetText()) end,
                EditBoxOnEnterPressed = function(box, data)
                    E:SetNote(data, box:GetText())
                    box:GetParent():Hide()
                end,
                EditBoxOnEscapePressed = function(box) box:GetParent():Hide() end,
                timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
            }
            StaticPopup_Show("HASTES_SUPER_TWEAKS_ENEMY_NOTE", rec.n, nil, rec)
        end)
        root:CreateButton("Ignore", function() self:SetIgnored(key, true) end)
        root:CreateButton("Remove from the list", function() self:Remove(key) end)
        local say = root:CreateButton("Say in chat")
        local function channel(text, chat, allowed)
            local button = say:CreateButton(text, function()
                C_ChatInfo.SendChatMessage(("Enemy player: %s%s"):format(Describe(rec), rec.z and (", in " .. rec.z) or ""),
                    chat)
            end)
            if not allowed and button.SetEnabled then button:SetEnabled(false) end
        end
        channel("Party", "PARTY", IsInGroup())
        channel("Raid", "RAID", IsInRaid())
        channel("Guild", "GUILD", IsInGuild())
    end)
end

local function RowClick(button, mouse, down)
    if mouse ~= "RightButton" or down or E.editMode then return end
    local entry = E.slots[button.index]
    if entry then E:OpenMenu(entry, button) end
end

local function RowEnter(button)
    local entry = E.slots[button.index]
    if not entry then return end
    local rec = entry.rec
    GameTooltip:SetOwner(button, "ANCHOR_RIGHT")
    local color = RAID_CLASS_COLORS[rec.c or ""]
    if color then GameTooltip:SetText(rec.n, color.r, color.g, color.b) else GameTooltip:SetText(rec.n) end
    local class = rec.c and (LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[rec.c] or rec.c)
    local level = rec.l and (rec.l > 0 and ("Level " .. rec.l) or "Level ??")
    local line = (level or "") .. (rec.r and (" " .. rec.r) or "") .. (class and (" " .. class) or "")
    if line ~= "" then GameTooltip:AddLine(line:match("^%s*(.-)$"), 1, 1, 1) end
    if rec.g then GameTooltip:AddLine("<" .. rec.g .. ">", 1, 1, 1) end
    if rec.kos then GameTooltip:AddLine("Kill on sight", RED[1], RED[2], RED[3]) end
    if rec.note then GameTooltip:AddLine(rec.note, 1, 0.82, 0, true) end
    if rec.w or rec.d then GameTooltip:AddLine(("Wins: %d  Losses: %d"):format(rec.w or 0, rec.d or 0)) end
    GameTooltip:Show()
end

local function RowLeave(button)
    if GameTooltip:IsOwned(button) then GameTooltip:Hide() end
end

local function NewButton(f, i)
    local button = CreateFrame("Button", "HastesSuperTweaksEnemyAlerterRow" .. i, UIParent, "SecureActionButtonTemplate")
    button.index = i
    button:SetFrameStrata("LOW")
    button:SetFrameLevel(2)
    -- Both, so the click works whichever of them the game's "cast on key down" setting acts on.
    button:RegisterForClicks("AnyDown", "AnyUp")
    button:SetAttribute("type1", "macro")
    button:SetScript("PostClick", RowClick)
    button:SetScript("OnEnter", RowEnter)
    button:SetScript("OnLeave", RowLeave)
    button:Hide()
    f.buttons[i] = button
    return button
end

-- Out of combat only: the list is closed up and put in order, and each row's button gets its player and its place.
function E:Sync()
    self.stale = false
    local slots = self.slots
    local n = 0
    for i = 1, #slots do
        local entry = slots[i]
        if entry then
            n = n + 1
            slots[n] = entry
        end
    end
    for i = #slots, n + 1, -1 do slots[i] = nil end
    if n > 1 then table.sort(slots, Before) end
    if n < self.db.profile.crowd then self.crowded = false end
    if n == 0 and self.ticker then
        self.ticker:Cancel()
        self.ticker = nil
    end
    local f = self.frame
    if n > 0 and not f then f = self:CreateFrame() end
    if f then
        local p, buttons = self.db.profile, f.buttons
        local rows = p.hidden and 0 or min(n, p.rows)
        local x, y = Top(self, f)
        local left, h = x - p.width / 2, f.rowHeight
        for i = 1, max(rows, #buttons) do
            local button = buttons[i]
            if i <= rows then
                button = button or NewButton(f, i)
                -- Each enemy coming and going runs this, so the five numbers are compared as they are rather
                -- than built into a string to compare.
                if button.left ~= left or button.y ~= y or button.width ~= p.width
                    or button.h ~= h or button.head ~= f.head then
                    button.left, button.y, button.width, button.h, button.head = left, y, p.width, h, f.head
                    button:ClearAllPoints()
                    button:SetPoint("TOPLEFT", UIParent, "CENTER", left, y - f.head - (i - 1) * h)
                    button:SetSize(p.width, h)
                end
                local key = slots[i].key
                if button.key ~= key then
                    button.key = key
                    button:SetAttribute("macrotext1", Macro(slots[i].rec.n))
                end
                if not button.on then
                    button.on = true
                    button:Show()
                end
            elseif button and button.on then
                button.on = false
                button:Hide()
            end
        end
    end
    self:Paint()
end

---------------------------------------------------------------------------
-- Settings and Edit Mode
---------------------------------------------------------------------------
-- Settings changed, the profile did, or this was turned on or off.
function E:Apply()
    local on = self:IsEnabled()
    if on and not self.UpdateEditMode then ns.EditMode.Add(self) end
    local f = self.frame
    if f then
        Style(f, self.db.profile)
        Place(self, f)
    end
    self:Arrive()
    if self.UpdateEditMode then self:UpdateEditMode(on and nil) end
    self:Changed()
end

function E:EditFrame()
    return self:IsEnabled() and not self.db.profile.hidden and (self.frame or self:CreateFrame()) or nil
end
function E:GetPosition() local p = self.db.profile; return p.x, p.y end
function E:SetPosition(x, y) local p = self.db.profile; p.x, p.y = floor(x + 0.5), floor(y + 0.5) end
function E:EditSize()
    local f, p = self.frame, self.db.profile
    return p.width, f.head + p.rows * f.rowHeight + 2
end
function E:EditPlace(x, y) Place(self, self.frame, x, y) end
function E:ApplyEditMode()
    if self.frame then Place(self, self.frame) end
    self:Changed()
end

-- A name typed in the settings or after a command, as the lists keep it.
local function Typed(text)
    text = ns.Trim(text or "")
    if text == "" then return nil end
    return ns.NameKey(text), text
end

-- Shows or hides the panel; alerts go on either way.
local function ShowPanel(show)
    if not E:IsEnabled() then return HST:Print("Enemy Alerter is off.") end
    local p = E.db.profile
    if show == nil then show = p.hidden end
    p.hidden = not show
    E:Apply()
    HST:RefreshSettings()
end

-- /hea shows or hides the panel ("show" and "hide" choose which), and takes the words of /hst enemies: kos <name>,
-- ignore <name>, list, clear. /hst enemies on its own opens the settings.
local function Command(rest, short)
    local word, name = (rest or ""):match("^%s*(%S*)%s*(.-)%s*$")
    word = word:lower()
    if word == "show" or word == "hide" then return ShowPanel(word == "show") end
    if word == "" and short then return ShowPanel() end
    if word == "list" then return E:PrintRecent() end
    if word == "clear" then return E:Clear() end
    if word == "kos" or word == "ignore" then
        local key, typed = Typed(name)
        if not key then return HST:Print(("Usage: /hst enemies %s <name>. Typing it again takes the player off."):format(word)) end
        local realm = E.db.realm
        if word == "kos" then
            local on = not (realm.players[key] and realm.players[key].kos)
            E:SetKos(key, on, typed)
            return HST:Print((on and "%s is on your Kill on sight list." or "%s is off your Kill on sight list."):format(realm.players[key].n))
        end
        local on = not realm.ignore[key]
        E:SetIgnored(key, on, typed)
        return HST:Print((on and "%s is ignored." or "%s is no longer ignored."):format(typed))
    end
    HST:OpenSettings("EnemyAlerter")
end
HST.commands.enemies = Command
SLASH_HSTENEMIES1 = "/hea"
SlashCmdList.HSTENEMIES = function(rest) Command(rest, true) end

ns.LazyOptions(E, function(m)
    local function apply() m:Apply() end
    local profile, option = ns.OptionsFor(m, apply)
    local function sound(key, name, order, extra)
        return ns.Option(profile, "select", key, name, order, ns.With({
            values = function() return (SoundChoices()) end,
            sorting = function() return select(2, SoundChoices()) end,
        }, extra), function() Play(m, m.db.profile[key], true) end)
    end
    local function names(kos, order)
        return { type = "description", order = order, fontSize = "medium", name = function() return m:Names(kos) end }
    end
    return { name = m.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            alerts = ns.Section("Alerts", 1, {
                sound = sound("sound", "Enemy Sound", 1,
                    { desc = "Sound played when an enemy player is detected." }),
                kosSound = sound("kosSound", "KoS Sound", 2,
                    { desc = "Sound played for a Kill on Sight player." }),
                stealth = option("toggle", "stealth", "Stealth Alert", 3,
                    { desc = "Alerts when a nearby enemy enters stealth." }),
                stealthSound = sound("stealthSound", "Stealth Sound", 4,
                    { disabled = function() return not m.db.profile.stealth end }),
                crowd = ns.Option(profile, "range", "crowd", "Crowd Threshold", 4.2,
                    { min = 0, max = 15, step = 1, desc = "Warns when at least this many enemies are nearby. 0: never." }),
                crowdSound = sound("crowdSound", "Crowd Sound", 4.4,
                    { desc = "Sound played for the nearby-enemies crowd warning.",
                        disabled = function() return m.db.profile.crowd == 0 end }),
                screen = ns.Option(profile, "toggle", "screen", "Screen Alerts", 5,
                    { desc = "Shows enemy alerts on screen." }),
                chat = ns.Option(profile, "toggle", "chat", "Chat Alert", 6,
                    { desc = "Prints enemy alerts in chat." }),
            }),
            who = ns.Section("Enemies", 2, {
                flagged = option("toggle", "flagged", "PvP-Flagged Only", 1,
                    { desc = "Only tracks enemy players who are flagged for PvP." }),
                resting = option("toggle", "resting", "Off in Rested Areas", 2,
                    { desc = "Disables alerts and tracking in cities and inns." }),
                keep = ns.Option(profile, "range", "keep", "List Timeout (sec)", 3,
                    { min = 10, max = 300, step = 5, desc = "Seconds to keep a player listed after they were last seen." }),
            }),
            kos = ns.Section("Kill on sight", 3, {
                add = { type = "input", name = "Add / Remove Player", order = 1, get = function() return "" end,
                    set = function(_, text)
                        local key, typed = Typed(text)
                        if not key then return end
                        local rec = m.db.realm.players[key]
                        m:SetKos(key, not (rec and rec.kos), typed)
                    end },
                list = names(true, 2),
            }),
            ignored = ns.Section("Ignored", 4, {
                add = { type = "input", name = "Add / Remove Player", order = 1, get = function() return "" end,
                    set = function(_, text)
                        local key, typed = Typed(text)
                        if key then m:SetIgnored(key, not m.db.realm.ignore[key], typed) end
                    end },
                list = names(false, 2),
            }),
            look = ns.Section("List", 5, {
                hidden = option("toggle", "hidden", "Hide Panel", 0.5, { desc = "Alerts still play. /hea shows or hides the panel too." }),
                rows = option("range", "rows", "Rows", 1, { min = 3, max = 20, step = 1 }),
                width = option("range", "width", "Width", 2, { min = 120, max = 320, step = 5 }),
                font = ns.MediaOption(profile, "font", "font", "Font", 3, nil, apply),
                fontSize = option("range", "fontSize", "Size", 4, { min = 8, max = 24, step = 1 }),
                outline = option("select", "outline", "Outline", 5, ns.With({ desc = ns.OutlineDesc() },
                    ns.OutlineChoices("Drop shadow"))),
                background = option("range", "background", "Background opacity", 6,
                    { min = 0, max = 1, step = 0.05, isPercent = true }),
                reset = ns.ResetPositionOption(7, function()
                    local p = m.db.profile
                    p.x, p.y = m.DEFAULT_X, m.DEFAULT_Y
                    apply()
                end),
            }),
            history = ns.Section("History", 6, {
                totals = { type = "description", order = 0.5, fontSize = "medium", name = function() return m:Totals() end },
                days = ns.Option(profile, "range", "days", "Expire After (days)", 1,
                    { min = 1, max = 365, step = 1,
                        desc = "Forgets seen players after this many days. Kill on sight players and players with a note are kept." },
                    function() m:Forget(true) end),
                reset = { type = "execute", name = "Clear History", order = 2, confirm = true,
                    desc = "Clears all recorded enemy players.",
                    func = function() m:Reset() end },
            }),
        } },
    } }
end)

---------------------------------------------------------------------------
-- Settings preview: the list with four sample enemies, and what an alert says in chat.
---------------------------------------------------------------------------
function E.info.preview(frame)
    local W = ns.Widgets
    local v = frame.hstEnemies
    if not v then
        v = { panel = NewPanel(frame), parts = {} }
        frame.hstEnemies = v
        v.chat = W.ChatLine(frame, "Kill on sight: " .. Describe(SAMPLE[1].rec))
    end
    local p, parts = E.db.profile, v.parts
    Style(v.panel, p)
    PaintPanel(v.panel, SAMPLE, #SAMPLE, #SAMPLE, 100)
    v.chat:SetShown(p.chat)
    wipe(parts)
    parts[1] = v.panel
    if p.chat then parts[2], parts[3] = 10, v.chat end
    W.Column(frame, parts)
end
