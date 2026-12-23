-- Death Recap: keeps the last seconds of the hits, heals and fading defensives on you in a ring buffer written in
-- place. On death it explains what killed you (burst or heal gap, overkill, defensives that faded or were ready),
-- keeps the session's deaths, shares a one-line summary, and can stand in for the game's death dialog.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret = ns.IsSecret
local W = ns.Widgets

local M = HST:NewFeature("DeathRecap", {
    name = "Death Recap", category = "combat", order = 9, command = "death", enabledByDefault = false,
    summary = "Explains what killed you, with the hits and heals before it.",
    examples = { "autoShow", "windowSeconds", "chatSummary" },
    description = "When you die, shows what killed you, the hits and heals before it and the defensives you had "
        .. "ready. Its panel can replace the game's death dialog, with the recap under the Release button.",
})
ns.DeathRecap = M

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local format = string.format

ns.Configure(M, {
    deathPanel = true,
    panelRecap = true,
    resGlow = true,
    resSound = true,
    autoShow = true,
    showAfterEncounter = true,
    chatSummary = false,
    windowSeconds = 10,
    maxHistory = 10,
}, function(m)
    local profile, option = ns.OptionsFor(m)
    return { name = m.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            settings = ns.Section("Recap behavior", 1, {
                deathPanel = ns.Option(profile, "toggle", "deathPanel", "Replace death dialog", 0, {
                    desc = "Shows the game's Release Spirit, soulstone and resurrection buttons in one panel with "
                        .. "the recap under it, in place of the game's death dialog.",
                }, function() m:SyncPanel() end),
                autoShow = option("toggle", "autoShow", "Open on death", 1,
                    { desc = "Opens the Death Recap window when you die. With the death panel on, the recap shows "
                        .. "under it instead whenever the game offers you a release." }),
                showAfterEncounter = option("toggle", "showAfterEncounter", "Wait for boss to end", 2, {
                    desc = "Holds your recap back until the boss fight ends, so it doesn't cover the fight. The death "
                        .. "panel's Release, soulstone and resurrection buttons still show the moment you die.",
                    disabled = function() return not profile().autoShow end,
                }),
                chatSummary = option("toggle", "chatSummary", "Cause of death in chat", 3),
                windowSeconds = option("range", "windowSeconds", "Timeline length (sec)", 4,
                    { min = 5, max = 20, step = 1 }),
                testPanel = { type = "execute", name = "Test death panel", order = 0.5,
                    desc = "Shows the death panel as if you had just died, so you can see it and drag it where you "
                        .. "want it. Click any of its buttons to put it away. Also /hst death test.",
                    disabled = function() return not profile().deathPanel end,
                    func = function() m:TestPanel() end },
                resetPanel = ns.ResetPositionOption(0.6, function() m:ResetPanelPosition() end,
                    "Puts the death panel back at the top of the screen.", { name = "Reset panel position",
                    disabled = function() return not profile().deathPanel end }),
                resGlow = option("toggle", "resGlow", "Resurrection glow", 0.7, {
                    desc = "The death panel and its Accept button glow while someone offers you a resurrection.",
                    disabled = function() return not profile().deathPanel end,
                }),
                resSound = option("toggle", "resSound", "Resurrection alert", 0.8,
                    { desc = "Plays a sound and flashes the taskbar when someone offers you a resurrection, and again "
                        .. "in the death panel when it's about to run out." }),
                testRes = { type = "execute", name = "Test resurrection", order = 0.9,
                    desc = "Shows the death panel as if someone offered you a resurrection. Click any of its buttons to "
                        .. "put it away. Also /hst death res.",
                    disabled = function() return not profile().deathPanel end,
                    func = function() m:TestPanel(true) end },
                open = { type = "execute", name = "Open Death Recap", order = 5,
                    desc = "Also opens with /hst death.",
                    func = function() m:ToggleWindow(true) end },
            }),
        } },
    } }
end, function(m) if m:IsEnabled() then m:SyncPanel() end end)
M.defaults.char = { history = {} }

---------------------------------------------------------------------------
-- Settings preview
---------------------------------------------------------------------------
function M.info.preview(frame)
    local v = frame.hstDeath
    if not v then
        v = {}
        frame.hstDeath = v
        local panel = W.Panel(frame, 204, 96)
        local hdr = W.Text(panel, "GameFontNormalSmall", { 1, 0.38, 0.38 })
        hdr:SetPoint("TOPLEFT", 8, -7)
        hdr:SetText("Killed by Shadow Flame (4,820)")
        local sub = W.Text(panel, "GameFontHighlightSmall", W.C.warning)
        sub:SetPoint("TOPLEFT", 8, -22)
        sub:SetText("Ready: Shield Wall, Health Pot")
        local lines = {
            { "-2.1s  +1,420  Flash Heal", { 0.30, 0.95, 0.45 } },
            { "-0.9s  -2,150  Melee (crushing)", { 1.00, 0.45, 0.45 } },
            { " 0.0s  -4,820  Shadow Flame", { 1.00, 0.25, 0.25 } },
        }
        for i, l in ipairs(lines) do
            local t = W.Text(panel, "GameFontHighlightSmall", l[2])
            t:SetPoint("TOPLEFT", 8, -40 - (i - 1) * 16)
            t:SetText(l[1])
        end
        W.Column(frame, { panel })
    end
end

---------------------------------------------------------------------------
-- Class survival cooldowns & emergency consumables checked at death
---------------------------------------------------------------------------
local DEFENSIVES = {
    WARRIOR = { { id = 871, name = "Shield Wall" }, { id = 12975, name = "Last Stand" }, { id = 20230, name = "Retaliation" }, { id = 5246, name = "Intimidating Shout" } },
    PALADIN = { { id = 642, name = "Divine Shield" }, { id = 498, name = "Divine Protection" }, { id = 1022, name = "Blessing of Protection" }, { id = 633, name = "Lay on Hands" } },
    MAGE    = { { id = 11958, name = "Ice Block" }, { id = 11426, name = "Ice Barrier" }, { id = 12472, name = "Cold Snap" }, { id = 1463, name = "Mana Shield" } },
    ROGUE   = { { id = 1856, name = "Vanish" }, { id = 5277, name = "Evasion" }, { id = 2094, name = "Blind" }, { id = 2983, name = "Sprint" } },
    HUNTER  = { { id = 5384, name = "Feign Death" }, { id = 19263, name = "Deterrence" } },
    PRIEST  = { { id = 586, name = "Fade" }, { id = 19236, name = "Desperate Prayer" }, { id = 17, name = "Power Word: Shield" }, { id = 8122, name = "Psychic Scream" } },
    DRUID   = { { id = 22812, name = "Barkskin" }, { id = 22842, name = "Frenzied Regeneration" }, { id = 17116, name = "Nature's Swiftness" } },
    SHAMAN  = { { id = 16188, name = "Nature's Swiftness" } },
    WARLOCK = { { id = 6789, name = "Death Coil" }, { id = 7812, name = "Sacrifice" } },
}

-- Your class's, by the names the game gives them in the player's language: a fading buff is told apart by its name.
-- One the game won't name yet keeps its English name and is asked for again.
local function ClassDefensives()
    local list = DEFENSIVES[select(2, UnitClass("player"))]
    if not list then return nil end
    for i = 1, #list do
        local sp = list[i]
        if not sp.named then
            local name = ns.SpellName(sp.id)
            if name then sp.name, sp.named = name, true end
        end
    end
    return list
end

local EMERGENCY_ITEMS = {
    { id = 13446, name = "Major Healing Potion" },
    { id = 3928,  name = "Superior Healing Potion" },
    { id = 1710,  name = "Greater Healing Potion" },
    { id = 929,   name = "Healing Potion" },
    { id = 858,   name = "Lesser Healing Potion" },
    { id = 11951, name = "Whipper Root Tuber" },
    { id = 19013, name = "Major Healthstone" },
    { id = 19012, name = "Major Healthstone" },
    { id = 9421,  name = "Major Healthstone" },
    { id = 5510,  name = "Greater Healthstone" },
    { id = 5509,  name = "Healthstone" },
    { id = 5512,  name = "Healthstone" },
    { id = 13462, name = "Limited Invulnerability Potion" },
    { id = 5634,  name = "Free Action Potion" },
}

local SCHOOL_NAMES = {
    [1] = "Physical", [2] = "Holy", [4] = "Fire", [8] = "Nature",
    [16] = "Frost", [32] = "Shadow", [64] = "Arcane",
}

local function SchoolName(mask)
    if not mask then return "" end
    if SCHOOL_NAMES[mask] then return SCHOOL_NAMES[mask] end
    return "Magic"
end

local function FormatNum(n) return BreakUpLargeNumbers(floor((n or 0) + 0.5)) end

---------------------------------------------------------------------------
-- Ring buffer: 48 slots, each made on first use and then written in place.
---------------------------------------------------------------------------
local BUF_SIZE = 48
local ring = {}
local head = 0
local totalRecorded = 0

local function PushSlot()
    head = (head % BUF_SIZE) + 1
    totalRecorded = totalRecorded + 1
    -- Made the first time this slot is used, so the tweak costs nothing while it is off (the ring fills once and
    -- is then written in place for ever).
    local s = ring[head]
    if not s then s = {}; ring[head] = s end
    s.t = 0; s.kind = nil; s.amount = 0; s.over = 0; s.spell = nil; s.spellID = nil
    s.source = nil; s.school = nil; s.flags = nil; s.hp = nil; s.hpMax = nil
    return s
end

local function FormatFlags(crit, crush, glance, resisted, blocked, absorbed, avoidable, deadly)
    local parts
    local function add(txt) parts = parts or {}; parts[#parts + 1] = txt end
    if avoidable then add("avoidable") end
    if deadly then add("deadly") end
    if crit then add("critical") end
    if crush then add("crushing") end
    if glance then add("glancing") end
    if blocked and blocked > 0 then add(FormatNum(blocked) .. " blocked") end
    if absorbed and absorbed > 0 then add(FormatNum(absorbed) .. " absorbed") end
    if resisted and resisted > 0 then add(FormatNum(resisted) .. " resisted") end
    return parts and table.concat(parts, ", ") or nil
end

local sawSecretCombat = false
local inEncounter = false
local encounterName = nil
local pendingShow = false

local function IsInEncounter()
    return inEncounter or (IsEncounterInProgress and IsEncounterInProgress()) or false
end

local function IsRestrictedInstance()
    local inInst, instType = IsInInstance()
    return inInst and (instType == "raid" or instType == "party" or instType == "pvp" or instType == "arena") or false
end

-- Health is secret under a raid's or a dungeon's restrictions, and even testing such a value errors: nothing may look
-- at either reading before IsSecret has.
local function SafeHealth()
    local hp, hpMax = UnitHealth("player"), UnitHealthMax("player")
    -- Nothing stands in for a reading the game hid: nought out of one would be shown as "0% HP", and a burst
    -- measured against it as some hundred thousand per cent of your health.
    if IsSecret(hp) or type(hp) ~= "number" then hp = nil end
    if IsSecret(hpMax) or type(hpMax) ~= "number" or hpMax <= 0 then hpMax = nil end
    return hp, hpMax
end

local function DefensiveByName(name)
    if IsSecret(name) or type(name) ~= "string" or name == "" then return nil end
    local list = ClassDefensives()
    if not list then return nil end
    for i = 1, #list do
        if list[i].name == name then return list[i] end
    end
    return nil
end

local UNIT_COMBAT_FLAG = { CRITICAL = "critical", CRUSHING = "crushing", GLANCING = "glancing" }
local SCHOOL_HIT_NAME = {
    [1] = "Physical Hit", [2] = "Holy Hit", [4] = "Fire Hit", [8] = "Nature Hit",
    [16] = "Frost Hit", [32] = "Shadow Hit", [64] = "Arcane Hit",
}

-- When the last death was read, so the next recap starts from there rather than from whatever is still in the ring.
local lastDeathAt = 0

-- Records hits and heals on you from UNIT_COMBAT (the combat log is closed to addons). A hot path: it makes nothing.
local function RecordUnitCombat(action, flags, amount, school, now)
    if IsSecret(action) or IsSecret(amount) then sawSecretCombat = true; return end
    if type(action) ~= "string" or type(amount) ~= "number" or amount <= 0 then return end
    if IsSecret(flags) then flags = nil end
    if IsSecret(school) or type(school) ~= "number" then school = 1 end
    if action ~= "WOUND" and action ~= "HEAL" then return end
    -- Only now, once this is something that gets recorded: every other action on this event would pay for two
    -- API calls and a secrecy test for nothing.
    local hp, hpMax = SafeHealth()
    local t = now or GetTime()
    if action == "WOUND" then
        local s = PushSlot()
        s.t = t; s.kind = "dmg"; s.amount = amount; s.over = 0
        s.spell = SCHOOL_HIT_NAME[school] or "Magic Hit"
        s.source = "Enemy"; s.school = school
        s.flags = flags and UNIT_COMBAT_FLAG[flags] or nil
        s.hp = hp; s.hpMax = hpMax
    elseif action == "HEAL" then
        local s = PushSlot()
        s.t = t; s.kind = "heal"; s.amount = amount; s.over = 0
        s.spell = "Heal"; s.source = "Healer"
        s.flags = (flags == "CRITICAL") and "critical" or nil
        s.hp = hp; s.hpMax = hpMax
    end
end

-- Legal COMBAT_TEXT_UPDATE recorder: captures healer names for heals and faded defensive buff names.
local HEAL_CT = {
    HEAL = false, PERIODIC_HEAL = false, HEAL_ABSORB = false, PERIODIC_HEAL_ABSORB = false,
    HEAL_CRIT = true, PERIODIC_HEAL_CRIT = true, HEAL_CRIT_ABSORB = true,
}
local function RecordCombatText(kind, a1, a2, now)
    if IsSecret(kind) then sawSecretCombat = true; return end
    if type(kind) ~= "string" then return end
    local t = now or GetTime()
    local crit = HEAL_CT[kind]
    if crit ~= nil then
        if IsSecret(a1) or IsSecret(a2) then sawSecretCombat = true; return end
        local amt = tonumber(a2)
        if not amt or amt <= 0 then return end
        local src = (not IsSecret(a1) and type(a1) == "string" and a1 ~= "") and a1 or "Healer"
        local hp, hpMax = SafeHealth()
        -- If UNIT_COMBAT just recorded this exact heal amount within 0.05s, enrich it with the healer name instead of duplicating.
        local prev = head > 0 and ring[head]
        if prev and prev.kind == "heal" and prev.amount == amt and abs(t - prev.t) < 0.05 then
            prev.source = src
            if crit then prev.flags = "critical" end
            return
        end
        local s = PushSlot()
        s.t = t; s.kind = "heal"; s.amount = amt; s.over = 0
        s.spell = (kind == "PERIODIC_HEAL" or kind == "PERIODIC_HEAL_CRIT" or kind == "PERIODIC_HEAL_ABSORB") and "HoT" or "Heal"
        s.source = src; s.flags = crit and "critical" or nil
        s.hp = hp; s.hpMax = hpMax
    elseif kind == "SPELL_AURA_END" or kind == "AURA_END" then
        if IsSecret(a1) then sawSecretCombat = true; return end
        local def = DefensiveByName(a1)
        if def then
            local hp, hpMax = SafeHealth()
            local s = PushSlot()
            s.t = t; s.kind = "fade"; s.spellID = def.id; s.spell = def.name
            s.source = ""; s.hp = hp; s.hpMax = hpMax
        end
    end
end

local function CheckReadyDefensives()
    local ready = {}
    local sawSecretCD = false
    local uptime = GetTime()
    for _, sp in ipairs(ClassDefensives() or {}) do
        if C_SpellBook.IsSpellKnown(sp.id) then
            -- Hidden where the game hides cooldowns, which is where people die.
            local start, dur, hidden = ns.SpellCooldown(sp.id)
            if hidden then
                sawSecretCD = true
            elseif not start or start == 0 or not dur or dur <= 1.5 or (start + dur - uptime) <= 0 then
                ready[#ready + 1] = sp.name
            end
        end
    end
    local seenName = {}
    for _, it in ipairs(EMERGENCY_ITEMS) do
        local cnt = not seenName[it.name] and C_Item.GetItemCount(it.id) or 0
        if not IsSecret(cnt) and type(cnt) == "number" and cnt > 0 then
            local start, dur = C_Container.GetItemCooldown(it.id)
            if IsSecret(start) or IsSecret(dur) then
                sawSecretCD = true
            elseif not start or start == 0 or not dur or dur <= 1.5 or (start + dur - uptime) <= 0 then
                seenName[it.name] = true
                ready[#ready + 1] = ns.Text(C_Item.GetItemNameByID(it.id)) or it.name
            end
        end
    end
    return ready, sawSecretCD
end

---------------------------------------------------------------------------
-- Snapshot & Raid Diagnosis
---------------------------------------------------------------------------
local history = {}
local selectedIndex = 1

local function CollectGameRecap(window)
    -- A client without the game's own death recap: the ring buffer alone tells the story there.
    if not C_DeathRecap then return nil end
    local okHas, has = pcall(C_DeathRecap.HasRecapEvents)
    if not okHas or IsSecret(has) or not has then return nil end
    local okEv, list = pcall(C_DeathRecap.GetRecapEvents)
    if not okEv or type(list) ~= "table" or #list == 0 then return nil end
    local okMax, recapMax = pcall(C_DeathRecap.GetRecapMaxHealth)
    local defaultMax = (okMax and not IsSecret(recapMax) and type(recapMax) == "number" and recapMax > 0)
        and recapMax or select(2, SafeHealth())

    local out = {}
    local killer
    local newestTs
    for i = 1, #list do
        local d = list[i]
        if type(d) == "table" and not IsSecret(d.amount) and type(d.amount) == "number" and d.amount > 0 then
            local ts = (not IsSecret(d.timestamp) and type(d.timestamp) == "number") and d.timestamp or 0
            if not newestTs or ts > newestTs then newestTs = ts end
        end
    end
    newestTs = newestTs or 0
    for i = 1, #list do
        local d = list[i]
        if type(d) == "table" and not IsSecret(d.amount) and type(d.amount) == "number" and d.amount > 0 then
            local ts = (not IsSecret(d.timestamp) and type(d.timestamp) == "number") and d.timestamp or newestTs
            local dt = (not IsSecret(d.timeBeforeDeath) and type(d.timeBeforeDeath) == "number")
                and -d.timeBeforeDeath or (ts - newestTs)
            if -dt <= window then
                local spell = (not IsSecret(d.spellName) and type(d.spellName) == "string" and d.spellName ~= "") and d.spellName or nil
                if not spell then
                    local ev = (not IsSecret(d.event)) and d.event or nil
                    if ev == "SWING_DAMAGE" then spell = "Melee"
                    elseif ev == "ENVIRONMENTAL_DAMAGE" then
                        local env = (not IsSecret(d.environmentalType) and d.environmentalType) or "Environment"
                        spell = tostring(env)
                    else spell = "Hit" end
                end
                local src = (not IsSecret(d.sourceName) and type(d.sourceName) == "string" and d.sourceName ~= "") and d.sourceName or "Unknown"
                local over = (not IsSecret(d.overkill) and type(d.overkill) == "number" and d.overkill > 0) and d.overkill or 0
                local blk = (not IsSecret(d.blocked) and type(d.blocked) == "number" and d.blocked > 0) and d.blocked or 0
                local absb = (not IsSecret(d.absorbed) and type(d.absorbed) == "number" and d.absorbed > 0) and d.absorbed or 0
                local res = (not IsSecret(d.resisted) and type(d.resisted) == "number" and d.resisted > 0) and d.resisted or 0
                local sch = (not IsSecret(d.school) and type(d.school) == "number") and d.school or 1
                local hp = (not IsSecret(d.currentHP) and type(d.currentHP) == "number") and d.currentHP or nil
                local hpM = (not IsSecret(d.maxHealth) and type(d.maxHealth) == "number" and d.maxHealth > 0) and d.maxHealth or defaultMax
                local isCrit = (not IsSecret(d.critical)) and d.critical == true
                local isCrush = (not IsSecret(d.crushing)) and d.crushing == true
                local isAvoid = (not IsSecret(d.avoidable)) and d.avoidable == true
                local isDeadly = (not IsSecret(d.deadly)) and d.deadly == true
                local caused = (not IsSecret(d.causedDeath) and d.causedDeath == true) or (i == 1)
                local entry = {
                    t = ts, dt = dt, kind = "dmg", amount = d.amount, over = over,
                    spell = spell, spellID = (not IsSecret(d.spellId)) and d.spellId or nil,
                    source = src, school = sch,
                    avoidable = isAvoid, deadly = isDeadly,
                    flags = FormatFlags(isCrit, isCrush, false, res, blk, absb, isAvoid, isDeadly),
                    hp = hp, hpMax = hpM,
                }
                out[#out + 1] = entry
                if caused then killer = entry elseif not killer or entry.dt > killer.dt then killer = entry end
            end
        end
    end
    if #out == 0 then return nil end
    return out, killer
end

local function BuildRecap(deathTime)
    local window = M.db.profile.windowSeconds or 10
    local now = deathTime or GetTime()
    local gameEvents, killer = CollectGameRecap(window)
    local events = {}
    local haveGameDmg = gameEvents ~= nil

    if gameEvents then
        for i = 1, #gameEvents do events[#events + 1] = gameEvents[i] end
    end

    -- Walk ring buffer for heals & faded defensives (and damage fallback when C_DeathRecap is empty)
    local count = min(totalRecorded, BUF_SIZE)
    for offset = 0, count - 1 do
        local idx = ((head - 1 - offset) % BUF_SIZE) + 1
        local s = ring[idx]
        -- Nothing from before the last death: resurrected and killed again inside the window, the two deaths would
        -- otherwise be read as one, with both their damage counted.
        if s.kind and s.t > lastDeathAt and (not haveGameDmg or s.kind ~= "dmg") then
            local dt = s.t - now
            if dt <= 0.5 and -dt <= window then
                local copy = {
                    t = s.t, dt = min(0, dt), kind = s.kind, amount = s.amount, over = s.over,
                    spell = s.spell, spellID = s.spellID, source = s.source, school = s.school,
                    flags = s.flags, hp = s.hp, hpMax = s.hpMax,
                }
                events[#events + 1] = copy
                if not killer and s.kind == "dmg" then killer = copy end
            end
        end
    end
    table.sort(events, function(a, b) return a.dt < b.dt end)

    local _, liveMax = SafeHealth()
    local hpMax = (killer and killer.hpMax) or liveMax
    local burstDmg, totalDmg, totalHeal, avoidDmg = 0, 0, 0, 0
    local lastHealDt, fadedDef
    local bySpell = {}
    for _, e in ipairs(events) do
        if e.kind == "dmg" then
            totalDmg = totalDmg + e.amount
            if e.avoidable then avoidDmg = avoidDmg + e.amount end
            if e.dt >= -2.5 then burstDmg = burstDmg + e.amount end
            local sk = e.spell or "Unknown"
            bySpell[sk] = bySpell[sk] or { hits = 0, dmg = 0 }
            bySpell[sk].hits = bySpell[sk].hits + 1
            bySpell[sk].dmg = bySpell[sk].dmg + e.amount
        elseif e.kind == "heal" then
            totalHeal = totalHeal + e.amount
            lastHealDt = -e.dt
        elseif e.kind == "fade" then
            fadedDef = { name = e.spell, ago = -e.dt }
        end
    end

    -- Plain-English headline & raid diagnosis bullets
    local headline
    if killer then
        local overTxt = killer.over > 0 and format(", %s overkill", FormatNum(killer.over)) or ""
        local sch = SchoolName(killer.school)
        local flagTxt = killer.flags and (", " .. killer.flags) or ""
        headline = format("Killed by %s's %s (%s%s%s%s)", killer.source or "Unknown", killer.spell or "Hit",
            FormatNum(killer.amount), sch ~= "" and (" " .. sch) or "", overTxt, flagTxt)
    else
        headline = "Died, with no damage recorded"
    end

    local healsRestricted = (totalHeal == 0) and (sawSecretCombat or IsRestrictedInstance())
    local notes = {}
    if killer and killer.avoidable then
        notes[#notes + 1] = format("%s can be avoided", killer.spell or "Hit")
    elseif avoidDmg > 0 and totalDmg > 0 and avoidDmg >= totalDmg * 0.50 then
        notes[#notes + 1] = format("%s of the damage could be avoided (%.0f%%)", FormatNum(avoidDmg), avoidDmg / totalDmg * 100)
    end
    if hpMax and burstDmg >= hpMax * 0.70 then
        notes[#notes + 1] = format("Took %s damage in the last 2.5 sec (%.0f%% of max health)", FormatNum(burstDmg), burstDmg / hpMax * 100)
    elseif totalDmg > 0 then
        if healsRestricted then
            notes[#notes + 1] = format("Took %s damage in the last %d sec", FormatNum(totalDmg), window)
        else
            notes[#notes + 1] = format("Took %s damage and %s healing in the last %d sec", FormatNum(totalDmg), FormatNum(totalHeal), window)
        end
    end
    if not healsRestricted then
        if not lastHealDt then
            notes[#notes + 1] = format("No heals in the last %d sec", window)
        elseif lastHealDt >= 3.5 then
            notes[#notes + 1] = format("Last heal was %.1f sec before death", lastHealDt)
        end
    end
    if fadedDef and fadedDef.ago <= 3.0 then
        notes[#notes + 1] = format("%s faded %.1f sec before death", fadedDef.name, fadedDef.ago)
    end
    -- Top repeated damage source if >= 3 hits
    local topSpell, topInfo
    for sk, info in pairs(bySpell) do
        if info.hits >= 3 and (not topInfo or info.dmg > topInfo.dmg) then
            topSpell, topInfo = sk, info
        end
    end
    if topSpell then
        notes[#notes + 1] = format("%s hit %d times for %s damage", topSpell, topInfo.hits, FormatNum(topInfo.dmg))
    end

    local ready, cdRestricted = CheckReadyDefensives()

    -- Top damage sources breakdown (e.g. "Shadow Flame 68%, Melee 32%").
    local breakdown
    if totalDmg > 0 then
        local list = {}
        for sk, info in pairs(bySpell) do list[#list + 1] = { name = sk, dmg = info.dmg } end
        table.sort(list, function(a, b) return a.dmg > b.dmg end)
        local parts = {}
        for i = 1, min(3, #list) do
            parts[i] = format("%s %.0f%%", list[i].name, list[i].dmg / totalDmg * 100)
        end
        breakdown = table.concat(parts, ", ")
    end

    -- Store killerIndex instead of a shared table reference so SavedVariables persists cleanly across /reload.
    local killerIndex
    for i, e in ipairs(events) do
        if e == killer then killerIndex = i; break end
    end

    return {
        at = date("%H:%M:%S"),
        ts = time(),
        encounter = encounterName,
        headline = headline,
        breakdown = breakdown,
        notes = notes,
        ready = ready,
        cdRestricted = cdRestricted,
        events = events,
        killerIndex = killerIndex,
    }
end

function M:LastHeadline()
    local r = history[1]
    if r and r.ts and (time() - r.ts) <= 10 then return r.headline end
end

function M:OpenAtTime(ts)
    if not ts then return false end
    local best, bestDiff
    for i, r in ipairs(history) do
        if r.ts then
            local diff = math.abs(r.ts - ts)
            if diff <= 15 and (not bestDiff or diff < bestDiff) then best, bestDiff = i, diff end
        end
    end
    if not best then return false end
    selectedIndex = best
    self:ToggleWindow(true)
    return true
end

function M:ShareRecap(channel, recap)
    recap = recap or history[selectedIndex]
    if not recap then return end
    if channel == "RAID" and not IsInRaid() then
        return HST:Print("Not in a raid group.")
    elseif channel == "PARTY" and not IsInGroup() then
        return HST:Print("Not in a party.")
    end
    local msg = "[Death Recap] " .. recap.headline
    if recap.notes[1] then msg = msg .. ". " .. recap.notes[1] end
    if recap.notes[2] then msg = msg .. ". " .. recap.notes[2] end
    -- Cut on a letter, not inside one: an accented letter in a name is two bytes, and half of it is not a message the
    -- game will take.
    if #msg > 250 then
        local cut = 247
        while cut > 1 and msg:byte(cut + 1) and msg:byte(cut + 1) >= 128 and msg:byte(cut + 1) < 192 do
            cut = cut - 1
        end
        msg = msg:sub(1, cut) .. "..."
    end
    -- Forever's own chat goes through C_ChatInfo; the old global isn't kept.
    C_ChatInfo.SendChatMessage(msg, channel)
end

---------------------------------------------------------------------------
-- UI Window (lazy)
---------------------------------------------------------------------------
local win
-- The window, the space around its parts (under W.Frame's 40-unit title bar), the summary card and the timeline's
-- rows, and the row of share buttons along the bottom.
local WIN_W, WIN_H, PAD, TOP = 620, 456, 12, 52
local CARD_H, ROW_H, BAR_H = 84, 24, W.CONTROL_H
-- What W.ScrollArea keeps at its right for its bar.
local SCROLL_GUTTER = 9
-- The killing blow's row: red whatever the theme, as the numbers that say what a hit cost are.
local KILL_BG = { 0.45, 0.08, 0.08, 0.35 }
local FALLBACK_ICONS = {
    dmg = "Interface\\Icons\\INV_Sword_04",
    heal = "Interface\\Icons\\Spell_Holy_FlashHeal",
    fade = "Interface\\Icons\\Spell_Holy_PowerWordShield",
}

local function EventIcon(e)
    if e.spellID and C_Spell and C_Spell.GetSpellTexture then
        local tex = C_Spell.GetSpellTexture(e.spellID)
        if tex then return tex end
    end
    return FALLBACK_ICONS[e.kind] or FALLBACK_ICONS.dmg
end

local function RowEnter(self)
    if self.hover then self.hover:Show() end
    local e = self.eventData
    if not e then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    if e.spellID and GameTooltip.SetSpellByID then
        GameTooltip:SetSpellByID(e.spellID)
        GameTooltip:AddLine(" ")
    else
        GameTooltip:SetText(e.spell or "Event", 1, 1, 1)
    end
    if e.source and e.source ~= "" then GameTooltip:AddDoubleLine("Source", e.source, 0.7, 0.7, 0.7, 1, 1, 1) end
    if e.kind == "dmg" then
        local sch = SchoolName(e.school)
        GameTooltip:AddDoubleLine("Damage", format("-%s%s", FormatNum(e.amount), sch ~= "" and (" " .. sch) or ""),
            0.7, 0.7, 0.7, 1, 0.35, 0.35)
        if e.over and e.over > 0 then
            GameTooltip:AddDoubleLine("Overkill", FormatNum(e.over), 0.7, 0.7, 0.7, 1, 0.25, 0.25)
        end
    elseif e.kind == "heal" then
        GameTooltip:AddDoubleLine("Healing", "+" .. FormatNum(e.amount), 0.7, 0.7, 0.7, 0.3, 0.95, 0.45)
    end
    if e.flags then GameTooltip:AddDoubleLine("Hit", e.flags, 0.7, 0.7, 0.7, 1, 0.82, 0.35) end
    if e.hp and e.hpMax and e.hpMax > 0 then
        GameTooltip:AddDoubleLine("Health", format("%s / %s (%.0f%%)", FormatNum(e.hp), FormatNum(e.hpMax),
            e.hp / e.hpMax * 100), 0.7, 0.7, 0.7, 1, 1, 1)
    end
    GameTooltip:Show()
end

local function RowLeave(self)
    if self.hover then self.hover:Hide() end
    if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
end

local function CreateRow(parent, index)
    local row = W.ListRow(parent, index, ROW_H)
    row.hover = W.Fill(row, W.C.rowHover, "BACKGROUND", 1)
    row.hover:SetAllPoints()
    row.hover:Hide()

    row.dt = W.Text(row, "GameFontHighlightSmall", W.C.muted, "RIGHT")
    row.dt:SetPoint("LEFT", 6, 0)
    row.dt:SetWidth(40)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(16, 16)
    row.icon:SetPoint("LEFT", row.dt, "RIGHT", 6, 0)
    row.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)

    row.amt = W.Text(row, "GameFontHighlightSmall", W.C.bright, "RIGHT")
    row.amt:SetPoint("LEFT", row.icon, "RIGHT", 4, 0)
    row.amt:SetWidth(66)

    row.hpTrack = W.Fill(row, W.C.field, "BACKGROUND", 3)
    row.hpTrack:SetSize(60, 14)
    row.hpTrack:SetPoint("RIGHT", -6, 0)
    row.hpFill = row:CreateTexture(nil, "ARTWORK")
    row.hpFill:SetPoint("TOPLEFT", row.hpTrack, "TOPLEFT", 1, -1)
    row.hpFill:SetPoint("BOTTOMLEFT", row.hpTrack, "BOTTOMLEFT", 1, 1)
    row.hpFill:SetWidth(1)

    row.hp = W.Text(row, "GameFontHighlightSmall", W.C.muted, "CENTER")
    row.hp:SetAllPoints(row.hpTrack)

    row.desc = W.Text(row, "GameFontHighlightSmall", W.C.text)
    row.desc:SetPoint("LEFT", row.amt, "RIGHT", 8, 0)
    row.desc:SetPoint("RIGHT", row.hpTrack, "LEFT", -8, 0)
    row.desc:SetWordWrap(false)

    row:EnableMouse(true)
    row:SetScript("OnEnter", RowEnter)
    row:SetScript("OnLeave", RowLeave)
    return row
end

-- A title bar button as W.HeadButton draws them (its size, its round tint while pointed at), holding a chevron:
-- these step through the session's deaths, and dim at either end of them.
local function PaintNav(b)
    local on = b:IsEnabled()
    b.hover:SetShown(b.lit == true and on)
    W.Paint(b.chevron, not on and W.C.disabled or b.lit and W.C.bright or W.C.header)
end

local function NavButton(head, size, direction, tip, onClick)
    local b = CreateFrame("Button", nil, head)
    b:SetSize(size, size)
    b.hover = W.Dot(b, size, W.C.hover)
    b.hover:SetDrawLayer("BACKGROUND")
    b.hover:SetPoint("CENTER")
    b.hover:Hide()
    b.chevron = W.Chevron(b, 12, W.C.header)
    b.chevron:SetPoint("CENTER")
    b.chevron:Point(direction)
    b:SetMotionScriptsWhileDisabled(true)
    b:SetScript("OnEnter", function(self)
        self.lit = true
        PaintNav(self)
        W.ShowTooltip(self, tip, nil, "ANCHOR_BOTTOM")
    end)
    b:SetScript("OnLeave", function(self)
        self.lit = false
        PaintNav(self)
        W.HideTooltip(self)
    end)
    b:SetScript("OnClick", onClick)
    function b:SetDisabled(off)
        self:SetEnabled(not off)
        PaintNav(self)
    end
    return b
end

-- The line under a recap's notes: what was ready when you died, or why that can't be told.
local function ReadyText(recap)
    if recap.ready and #recap.ready > 0 then
        return "|cffffaa33Ready at death:|r " .. table.concat(recap.ready, ", ")
    elseif recap.cdRestricted then
        return "|cff999999Defensive cooldowns are hidden by the game during boss encounters.|r"
    end
    return "|cff66dd77No defensive ability or potion was ready.|r"
end

-- Writes a recap's timeline into `rows` (made as they're needed, on `scroll`'s child). A recap shown for the first
-- time (`arriving`) has its lines come in one after another, down to the killing blow; one already shown is only
-- written again.
local function WriteRows(rows, scroll, recap, arriving)
    local events = recap.events or {}
    local killer = recap.killer or (recap.killerIndex and events[recap.killerIndex])
    for i, e in ipairs(events) do
        local row = rows[i]
        if not row then
            row = CreateRow(scroll.child, i)
            rows[i] = row
        end
        row.eventData = e
        -- The killing blow's wash is made for the first row that needs one.
        local isKill = (e == killer)
        if isKill and not row.kill then
            row.kill = W.Fill(row, KILL_BG, "BACKGROUND", 2)
            row.kill:SetAllPoints()
        end
        if row.kill then row.kill:SetShown(isKill) end
        row.dt:SetText(format("%.1fs", e.dt or 0))
        row.icon:SetTexture(EventIcon(e))
        if e.kind == "dmg" then
            row.amt:SetText("|cffff5555-" .. FormatNum(e.amount) .. "|r")
            local extra = e.flags and (" |cffffcc66" .. e.flags .. "|r") or ""
            local over = e.over and e.over > 0 and (" |cffff3333(" .. FormatNum(e.over) .. " over)|r") or ""
            row.desc:SetText(format("%s (%s)%s%s", e.spell or "Hit", e.source or "Unknown", extra, over))
        elseif e.kind == "heal" then
            row.amt:SetText("|cff44ee66+" .. FormatNum(e.amount) .. "|r")
            local extra = e.flags and " |cff88ff99critical|r" or ""
            row.desc:SetText(format("%s (%s)%s", e.spell or "Heal", e.source or "Unknown", extra))
        else
            row.amt:SetText("|cffffaa33Faded|r")
            row.desc:SetText(e.spell or "Buff")
        end
        -- Blank where the game hid your health: a row that says "0% HP" for every hit reads like you were dead
        -- the whole time.
        local pct = e.hp and e.hpMax and e.hpMax > 0 and max(0, min(100, floor(e.hp / e.hpMax * 100 + 0.5))) or nil
        if isKill then
            row.hpTrack:Show()
            row.hpFill:Hide()
            row.hp:SetText("|cffff4444Dead|r")
        elseif pct then
            row.hpTrack:Show()
            row.hpFill:Show()
            row.hpFill:SetWidth(max(1, floor(58 * pct / 100 + 0.5)))
            if pct >= 60 then row.hpFill:SetColorTexture(0.20, 0.70, 0.30, 0.45)
            elseif pct >= 30 then row.hpFill:SetColorTexture(0.90, 0.70, 0.15, 0.45)
            else row.hpFill:SetColorTexture(0.90, 0.25, 0.20, 0.55) end
            row.hp:SetText(format("%d%%", pct))
        else
            row.hpTrack:Hide()
            row.hpFill:Hide()
            row.hp:SetText("")
        end
        row:Show()
        if arriving then W.Arrive(row, min(i - 1, 12) * 0.025) end
    end
    for i = #events + 1, #rows do rows[i]:Hide() end
    scroll:SetContentHeight(max(1, #events * ROW_H))
    return #events
end

function M:RefreshUI()
    if not win then return end
    local recap = history[selectedIndex]
    local hasRecap = recap ~= nil
    if win.raidBtn then win.raidBtn:SetDisabled(not hasRecap) end
    if win.partyBtn then win.partyBtn:SetDisabled(not hasRecap) end
    if win.sayBtn then win.sayBtn:SetDisabled(not hasRecap) end
    win.older:SetDisabled(selectedIndex >= #history)
    win.newer:SetDisabled(selectedIndex <= 1)
    if not recap then
        win.headline:SetText("No deaths recorded yet.")
        win.breakdown:SetText("")
        win.notes:SetText("")
        win.ready:SetText("")
        win.counter:SetText("")
        for _, r in ipairs(win.rows) do r:Hide() end
        return
    end
    local enc = recap.encounter and (", " .. recap.encounter) or ""
    win.counter:SetText(format("%d of %d%s, %s", selectedIndex, #history, enc, recap.at or ""))
    win.headline:SetText("|cffff5555" .. recap.headline .. "|r")
    win.breakdown:SetText(recap.breakdown and ("|cffaaaaaaDamage sources:|r " .. recap.breakdown) or "")
    win.notes:SetText(table.concat(recap.notes, ". "))
    win.ready:SetText(ReadyText(recap))
    local arriving = win.shownRecap ~= recap
    win.shownRecap = recap
    WriteRows(win.rows, win.scroll, recap, arriving)
end

local function BuildWindow()
    if win then return win end
    local f = W.Frame("HST_DeathRecapFrame", "Death Recap", WIN_W, WIN_H, "DeathRecap")

    -- Stepping through the session's deaths: two chevrons as the title bar's other buttons are drawn, set off from
    -- the window's own by a short rule. The death shown is named beside the title.
    local size = f.closeBtn:GetWidth()
    local sep = W.Fill(f.head, W.C.divider, "ARTWORK")
    sep:SetHeight(14)
    sep:SetPoint("RIGHT", f.headRightAnchor, "LEFT", -6, 0)
    W.Line(sep, true)
    f.newer = NavButton(f.head, size, "RIGHT", "Newer death", function()
        if selectedIndex > 1 then selectedIndex = selectedIndex - 1; M:RefreshUI() end
    end)
    f.newer:SetPoint("RIGHT", sep, "LEFT", -4, 0)
    f.older = NavButton(f.head, size, "LEFT", "Older death", function()
        if selectedIndex < #history then selectedIndex = selectedIndex + 1; M:RefreshUI() end
    end)
    f.older:SetPoint("RIGHT", f.newer, "LEFT", -2, 0)

    f.counter = W.Text(f.head, "GameFontHighlightSmall", W.C.muted)
    f.counter:SetPoint("LEFT", f.title, "RIGHT", 12, 0)
    f.counter:SetPoint("RIGHT", f.older, "LEFT", -8, 0)
    f.counter:SetWordWrap(false)

    -- Summary diagnosis card
    local card = CreateFrame("Frame", nil, f)
    card:SetPoint("TOPLEFT", PAD, -TOP)
    card:SetPoint("TOPRIGHT", -PAD, -TOP)
    card:SetHeight(CARD_H)
    W.Box(card, W.C.card, W.C.border)

    f.headline = W.Text(card, "GameFontNormal", W.C.bright)
    f.headline:SetPoint("TOPLEFT", 12, -8)
    f.headline:SetPoint("TOPRIGHT", -12, -8)
    f.headline:SetWordWrap(false)

    f.breakdown = W.Text(card, "GameFontHighlightSmall", W.C.muted)
    f.breakdown:SetPoint("TOPLEFT", 12, -26)
    f.breakdown:SetPoint("TOPRIGHT", -12, -26)
    f.breakdown:SetWordWrap(false)

    f.notes = W.Text(card, "GameFontHighlightSmall", W.C.text)
    f.notes:SetPoint("TOPLEFT", 12, -44)
    f.notes:SetPoint("TOPRIGHT", -12, -44)
    f.notes:SetWordWrap(false)

    f.ready = W.Text(card, "GameFontHighlightSmall", W.C.warning)
    f.ready:SetPoint("TOPLEFT", 12, -62)
    f.ready:SetPoint("TOPRIGHT", -12, -62)
    f.ready:SetWordWrap(false)

    -- Event timeline: a card as the settings window's sections are, round-cornered in a round theme.
    local listFrame = CreateFrame("Frame", nil, f)
    listFrame:SetPoint("TOPLEFT", PAD, -(TOP + CARD_H + 8))
    listFrame:SetPoint("BOTTOMRIGHT", -PAD, PAD + BAR_H + 10)
    W.Box(listFrame, W.C.card, W.C.border)

    f.scroll = W.ScrollArea(listFrame)
    -- The rows keep clear of a round card's corners and meet a square one's rim, as the settings window's rows do.
    local function PlaceList()
        local inset = W.theme.round and 4 or 1
        f.scroll:SetPoint("TOPLEFT", inset, -inset)
        f.scroll:SetPoint("BOTTOMRIGHT", -(inset + SCROLL_GUTTER), inset)
        f.scroll.child:SetWidth(WIN_W - 2 * PAD - 2 * inset - SCROLL_GUTTER)
    end
    PlaceList()
    W.OnTheme(PlaceList)

    -- Footer share buttons, centered on one line
    local shareLbl = W.Text(f, "GameFontHighlightSmall", W.C.muted)
    shareLbl:SetPoint("LEFT", f, "BOTTOMLEFT", PAD, PAD + BAR_H / 2)
    shareLbl:SetText("Share summary")

    local raidBtn = W.ActionButton(f, "Raid")
    raidBtn:SetHeight(BAR_H)
    raidBtn:Fit(64, 24)
    raidBtn:SetPoint("LEFT", shareLbl, "RIGHT", 10, 0)
    raidBtn:SetScript("OnClick", function() M:ShareRecap("RAID") end)
    f.raidBtn = raidBtn

    local partyBtn = W.ActionButton(f, "Party")
    partyBtn:SetHeight(BAR_H)
    partyBtn:Fit(64, 24)
    partyBtn:SetPoint("LEFT", raidBtn, "RIGHT", 6, 0)
    partyBtn:SetScript("OnClick", function() M:ShareRecap("PARTY") end)
    f.partyBtn = partyBtn

    local sayBtn = W.ActionButton(f, "Say")
    sayBtn:SetHeight(BAR_H)
    sayBtn:Fit(58, 24)
    sayBtn:SetPoint("LEFT", partyBtn, "RIGHT", 6, 0)
    sayBtn:SetScript("OnClick", function() M:ShareRecap("SAY") end)
    f.sayBtn = sayBtn

    f.rows = {}
    win = f
    return f
end

local function OnShow() M:RefreshUI() end

function M:ToggleWindow(forceShow)
    W.ToggleFrame(BuildWindow(), OnShow, forceShow)
end

---------------------------------------------------------------------------
-- Death panel: the game's death dialog and its resurrection offers, in one panel with the recap under it
---------------------------------------------------------------------------
-- The panel takes over only a dialog the game has decided to show (StaticPopup_Show), so when you may release stays
-- the game's call: battlegrounds, arenas, game rules, arriving dead after a reload. What its buttons call (RepopMe,
-- C_DeathInfo.UseSelfResurrectOption, AcceptResurrect, DeclineResurrect, TimeoutResurrect) is open to addons. The
-- game's dialog is hidden, not answered, so hiding it tells the server nothing.
local OFFERS = { RESURRECT = true, RESURRECT_NO_SICKNESS = true, RESURRECT_NO_TIMER = true }
local MakeDraggable
local PANEL_W, PANEL_Y, PANEL_PAD, HERO_H, PANEL_ROWS, PANEL_GAP = 460, -110, 16, 150, 5, 8
local BAR_Y, BUTTONS_Y = 88, 106
-- A line of the recap card's diagnosis.
local NOTE_H = 18
-- Dying is red whatever the theme, as the killing blow's row is.
local DEATH_RED = { 0.95, 0.36, 0.36, 1 }
-- And a resurrection is gold, so the panel changing from one to the other can't be missed. ENDING: the seconds left on
-- an offer when it's announced again.
local RES_GOLD = { 1, 0.82, 0.30, 1 }
local ENDING = 10
-- How often the panel looks at what the game lets you do (the game's own dialog looks every frame), and how often at
-- your soulstone and the like, which the game no longer announces once its dialog is hidden.
local TICK, OPTION_TICK = 0.1, 1
-- After an offer is accepted, how long the panel waits to be brought back to life before showing your death again.
local RISING_WAIT = 3

local panel, panelState, panelRecap, panelTest
local hooked, hidingPopup = false, false
local releaseEnds, releaseTotal = 0, 0
local offerSick, offerWarned, acceptAt, declineAt, offerEnds, offerTotal = false, false, 0, 0, 0, 0
local resOptions = {}

local function PanelOn() return M:IsEnabled() and M.db.profile.deathPanel end

-- What the game counts down to your release: seconds, or -1 when there's no limit.
local function ReleaseLeft()
    local left = GetReleaseTimeRemaining()
    if IsSecret(left) or type(left) ~= "number" then return -1 end
    return left
end

-- Whether the game would show its death dialog now (as it decides on PLAYER_DEAD).
local function DeathDialogDue()
    if not UnitIsDead("player") or UnitIsGhost("player") then return false end
    local left = ReleaseLeft()
    return left > 0 or left == -1
end

local function InArena()
    return IsActiveBattlefieldArena and IsActiveBattlefieldArena() and not C_PvP.IsInBrawl() or false
end

-- Why you can't release right now, as the game's dialog decides it: "falling", "encounter", or "aura" with the
-- seconds left on the effect when it has an end.
local function ReleaseHeld()
    if IsFalling and IsFalling() and not (IsOutOfBounds and IsOutOfBounds()) then return "falling" end
    if C_InstanceEncounter.IsEncounterSuppressingRelease() then return "encounter" end
    local held, seconds, endless = HasNoReleaseAura()
    if held then return "aura", (not endless and type(seconds) == "number") and seconds or nil end
end

-- Your ways back without releasing (a soulstone, Reincarnation): the best one, and a second where an encounter limits
-- them, sorted as the game's dialog sorts them.
local function ReadOptions()
    resOptions[1], resOptions[2] = nil, nil
    local Options = GameDialogDefsUtil and GameDialogDefsUtil.GetSelfResurrectDialogOptions
    if Options then
        resOptions[1], resOptions[2] = Options()
    else
        local list = C_DeathInfo.GetSelfResurrectOptions()
        resOptions[1] = list and list[1]
    end
end

-- Uses a way back if the game still offers it, as the game's dialog does when its button is clicked.
local function UseOption(index)
    local chosen = resOptions[index]
    if not chosen then return end
    for _, option in ipairs(C_DeathInfo.GetSelfResurrectOptions() or {}) do
        if option.optionType == chosen.optionType and option.id == chosen.id and option.canUse then
            return C_DeathInfo.UseSelfResurrectOption(option.optionType, option.id)
        end
    end
end

-- Shown as the game counts down: whole seconds, rounded up.
local function Clock(seconds) return ns.Clock(max(0, math.ceil(seconds))) end

-- A button's state, written only on a change.
local function Enable(b, on)
    if b.on == on then return end
    b.on = on
    b:SetDisabled(not on)
end

local function Label(b, text)
    if b.label:GetText() == text then return false end
    b:SetLabel(text)
    return true
end

local function Status(text)
    if panel.statusText ~= text then
        panel.statusText = text
        panel.status:SetText(text)
    end
end

-- The bar under the status: how much of the wait is left, grown in from nothing as the panel arrives.
local BAR_W = PANEL_W - 2 * PANEL_PAD
local function SetBar(fraction)
    local width = floor(BAR_W * max(0, min(1, fraction)) * (panel.intro or 1) + 0.5)
    if width == panel.barWidth then return end
    panel.barWidth = width
    panel.fill:SetShown(width > 0)
    panel.fill:SetWidth(max(1, width))
end

-- The buttons shown, side by side from the left.
local function PlaceButtons()
    local x = PANEL_PAD
    for _, b in ipairs(panel.buttons) do
        if b:IsShown() then
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", x, -BUTTONS_Y)
            x = x + b:GetWidth() + 8
        end
    end
end

local function Show(b, on)
    if b:IsShown() == on then return false end
    b:SetShown(on)
    return true
end

-- Someone offers you a resurrection: the game's own dialog for it is silent.
local function AlertRes()
    if not M.db.profile.resSound then return end
    if FlashClientIcon then FlashClientIcon() end
    if SOUNDKIT and SOUNDKIT.READY_CHECK then PlaySound(SOUNDKIT.READY_CHECK, "Master") end
end

-- A glow round a frame: three outlines, fainter outward, breathing together. The game's own animation, so it runs no
-- Lua, and only while it shows.
local function Halo(parent, radius)
    local halo = CreateFrame("Frame", nil, parent)
    halo:SetAllPoints()
    halo:SetFrameLevel(parent:GetFrameLevel() + 8)
    halo:Hide()
    for i, alpha in ipairs({ 1, 0.5, 0.22 }) do
        local out = (i - 1) * 2
        local ring = CreateFrame("Frame", nil, halo)
        ring:SetPoint("TOPLEFT", -out, out)
        ring:SetPoint("BOTTOMRIGHT", out, -out)
        W.Box(ring, nil, { RES_GOLD[1], RES_GOLD[2], RES_GOLD[3], alpha }, { radius = radius + out })
    end
    local pulse = halo:CreateAnimationGroup()
    pulse:SetLooping("BOUNCE")
    local fade = pulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.25)
    fade:SetDuration(0.5)
    fade:SetSmoothing("IN_OUT")
    -- Also when the interface comes back after being hidden (Alt+Z).
    halo:SetScript("OnShow", function() if W.Animates() then pulse:Play() end end)
    return halo
end

local function Glow(halo, on) if halo:IsShown() ~= on then halo:SetShown(on) end end

-- The glow on the panel, and on Accept once it can be pressed.
local function GlowOffer(on, accept)
    on = on and M.db.profile.resGlow == true
    Glow(panel.halo, on)
    Glow(panel.buttons[1].halo, on and accept == true)
end

-- Every tick while you're dead: what the game lets you do now, and the time left.
local function TickDead(now, force)
    -- A test shows the panel as a death with nothing holding you back and no soulstone, whatever you're doing.
    local held, auraLeft
    if not panelTest then held, auraLeft = ReleaseHeld() end
    local buttons = panel.buttons
    local release = buttons[1]
    local moved = Label(release, auraLeft and tostring(floor(auraLeft)) or "Release Spirit")
    Enable(release, held == nil)
    local refresh = force or now >= (panel.optionsAt or 0)
    if refresh then
        panel.optionsAt = now + OPTION_TICK
        if panelTest then resOptions[1], resOptions[2] = nil, nil else ReadOptions() end
    end
    local falling = held == "falling"
    for i = 1, 2 do
        local b, option = buttons[i + 1], resOptions[i]
        if refresh then
            moved = Show(b, option ~= nil) or moved
            if option then
                moved = Label(b, type(option.name) == "string" and option.name or "Resurrect") or moved
            end
        end
        if option then Enable(b, option.canUse == true and not falling) end
    end
    if moved then PlaceButtons() end

    local left = releaseEnds > 0 and releaseEnds - now or nil
    if InArena() then
        Status("Release to watch the rest of the match")
    elseif held == "encounter" then
        Status("You can't release during this fight")
    elseif held == "aura" then
        Status("You can't release right now")
    elseif left then
        Status(left > 0 and "You release automatically in" or "Releasing")
    else
        Status("No time limit on releasing")
    end
    local whole = left and floor(left) or -1
    if whole ~= panel.clockSecond then
        panel.clockSecond = whole
        panel.clock:SetText(left and Clock(left) or "")
    end
    SetBar(left and releaseTotal > 0 and left / releaseTotal or 1)
end

local AfterOffer

-- Every tick while a resurrection is offered: Accept opens after the corpse recovery delay, Decline after a moment
-- (both as the game's dialog does), and the offer lapses after a minute.
local function TickOffer(now)
    local accept, decline = panel.buttons[1], panel.buttons[2]
    if panelState == "rising" then
        if now >= offerEnds then AfterOffer() end
        return
    end
    if now >= offerEnds then
        if not panelTest then TimeoutResurrect() end
        return AfterOffer()
    end
    local wait = acceptAt - now
    local moved = Label(accept, wait > 0 and format("Accept (%d)", math.ceil(wait)) or "Accept")
    Enable(accept, wait <= 0)
    Enable(decline, now >= declineAt)
    GlowOffer(true, wait <= 0)
    if moved then PlaceButtons() end
    Status(offerSick and "You'll have resurrection sickness" or "The offer ends in")
    local left = offerEnds - now
    if left <= ENDING and not offerWarned then
        offerWarned = true
        AlertRes()
    end
    local second = floor(left)
    if second ~= panel.clockSecond then
        panel.clockSecond = second
        panel.clock:SetText(Clock(left))
    end
    SetBar(offerTotal > 0 and left / offerTotal or 1)
end

local function PanelTick(self, elapsed)
    self.wait = (self.wait or 0) - elapsed
    if self.wait > 0 then return end
    self.wait = TICK
    local now = GetTime()
    if panelState == "dead" then TickDead(now) elseif panelState then TickOffer(now) end
end

local function IntroStep(_, value)
    panel.intro = value
    panel.barWidth = nil
    local now = GetTime()
    if panelState == "dead" then
        SetBar(releaseEnds > 0 and releaseTotal > 0 and (releaseEnds - now) / releaseTotal or 1)
    elseif panelState == "offer" then
        SetBar(offerTotal > 0 and (offerEnds - now) / offerTotal or 1)
    end
end

local function PanelAlpha(frame, alpha) frame:SetAlpha(alpha) end
local function PanelGone(frame)
    if not panelState then frame:Hide() end
end

-- The recap card under the death: the diagnosis, the last moments (the killing blow at the bottom) and sharing.
local function FillRecapCard(recap)
    local card = panel.recap
    local inner = PANEL_W - 2 * PANEL_PAD
    -- What went wrong, a line each, each behind a dot.
    local y = 14
    for i, note in ipairs(recap.notes) do
        local line = card.noteLines[i]
        if not line then
            line = W.Text(card, "GameFontHighlightSmall", W.C.text)
            line:SetWordWrap(false)
            line.dot = W.Dot(card, 5, DEATH_RED)
            line.dot:SetPoint("RIGHT", line, "LEFT", -8, 0)
            card.noteLines[i] = line
        end
        line:ClearAllPoints()
        line:SetPoint("TOPLEFT", PANEL_PAD + 13, -y)
        line:SetWidth(inner - 13)
        line:SetText(note)
        line:Show()
        line.dot:Show()
        y = y + NOTE_H
    end
    for i = #recap.notes + 1, #card.noteLines do
        card.noteLines[i]:Hide()
        card.noteLines[i].dot:Hide()
    end
    -- What you had ready: a label, then the names.
    if recap.notes[1] then y = y + 4 end
    card.readyRule:ClearAllPoints()
    card.readyRule:SetPoint("TOPLEFT", PANEL_PAD, -y)
    card.readyRule:SetPoint("TOPRIGHT", -PANEL_PAD, -y)
    y = y + 10
    card.readyLabel:ClearAllPoints()
    card.readyLabel:SetPoint("TOPLEFT", PANEL_PAD, -(y + 1))
    local ready = recap.ready and #recap.ready > 0
    card.ready:SetText(ready and table.concat(recap.ready, ", ")
        or recap.cdRestricted and "Hidden during boss fights" or "Nothing, all on cooldown")
    W.Paint(card.ready, ready and W.C.warning or W.C.muted)
    y = y + NOTE_H + 10
    local count = #(recap.events or {})
    local listH = max(1, min(count, PANEL_ROWS)) * ROW_H
    card.list:ClearAllPoints()
    card.list:SetPoint("TOPLEFT", PANEL_PAD - 4, -y)
    card.list:SetPoint("TOPRIGHT", -(PANEL_PAD - 4), -y)
    card.list:SetHeight(listH)
    y = y + listH + 12
    card.footer:ClearAllPoints()
    card.footer:SetPoint("TOPLEFT", PANEL_PAD, -y)
    card.footer:SetPoint("TOPRIGHT", -PANEL_PAD, -y)
    card.full = y + BAR_H + 14
end

-- Shows the recap card and has its lines come in; `delay` lets the panel above it arrive first.
local function OpenRecapCard(delay)
    local card, recap = panel.recap, panelRecap
    if not recap then return end
    FillRecapCard(recap)
    card:SetHeight(card.full)
    card:SetAlpha(0)
    card:Show()
    card.token = (card.token or 0) + 1
    local token = card.token
    local function Arrive()
        if card.token ~= token or not card:IsShown() or panelRecap ~= recap then return end
        card:SetAlpha(1)
        W.Unroll(card, card.full, 0.26)
        WriteRows(card.rows, card.scroll, recap, true)
        card.scroll:ScrollTo(card.scroll:GetVerticalScrollRange())
    end
    if delay and delay > 0 and W.Animates() then C_Timer.After(delay, Arrive) else Arrive() end
end

local function SyncRecapToggle()
    local open = panel.recap:IsShown()
    panel.toggle:SetShown(panelRecap ~= nil)
    panel.toggle.chevron:Point(open and "UP" or "DOWN")
end

-- Puts a recap under the panel: its headline into the panel, and the card itself unless it's folded away or waits
-- for the boss fight to end (`wait`).
local function AttachRecap(recap, wait)
    if not panel or not panelState then return end
    panelRecap = recap
    if panelState == "dead" then panel.headline:SetText(recap.headline) end
    if not wait and M.db.profile.panelRecap ~= false then OpenRecapCard(panel.arriving and 0.24 or 0) end
    SyncRecapToggle()
end

-- Where you put the panel: its top center, in screen units (so a new scale keeps it in place), kept with the addon's
-- other window positions.
local PANEL_NAME = "HST_DeathPanel"
local function PanelPositions()
    local g = HST.db.global
    g.windowPos = g.windowPos or {}
    return g.windowPos
end

local function SavePanelPosition(f)
    local x, top, s = f:GetCenter(), f:GetTop(), f:GetScale() or 1
    if x and top then PanelPositions()[PANEL_NAME] = { x = x * s, top = top * s } end
end

local function PlacePanel(f)
    local pos = PanelPositions()[PANEL_NAME]
    local s = f:GetScale() or 1
    f:ClearAllPoints()
    if pos and pos.x and pos.top then
        f:SetPoint("TOP", UIParent, "BOTTOMLEFT", pos.x / s, pos.top / s)
    else
        f:SetPoint("TOP", 0, PANEL_Y)
    end
end

-- Dragging either card moves the whole panel.
local function PanelDragStart(self) self.hstPanel:StartMoving() end
local function PanelDragStop(self)
    local f = self.hstPanel
    f:StopMovingOrSizing()
    f:SetUserPlaced(false)
    SavePanelPosition(f)
end
function MakeDraggable(region, f)
    region.hstPanel = f
    region:RegisterForDrag("LeftButton")
    region:SetScript("OnDragStart", PanelDragStart)
    region:SetScript("OnDragStop", PanelDragStop)
end

local function BuildPanel()
    if panel then return panel end
    local f = CreateFrame("Frame", "HST_DeathPanel", UIParent)
    f:SetSize(PANEL_W, HERO_H)
    f:SetPoint("TOP", 0, PANEL_Y)
    f:SetMovable(true)
    f:SetClampedToScreen(true)
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:Hide()
    f:SetScript("OnUpdate", PanelTick)

    local hero = CreateFrame("Frame", nil, f)
    hero:SetPoint("TOPLEFT")
    hero:SetPoint("TOPRIGHT")
    hero:SetHeight(HERO_H)
    hero:EnableMouse(true)
    MakeDraggable(hero, f)
    W.Box(hero, W.C.window, W.C.border)
    f.hero = hero

    f.title = W.Text(hero, "GameFontNormalLarge", DEATH_RED)
    f.title:SetPoint("TOPLEFT", PANEL_PAD, -PANEL_PAD)

    local size = 28
    f.toggle = NavButton(hero, size, "UP", "Recap", function()
        local open = not f.recap:IsShown()
        M.db.profile.panelRecap = open
        if open then OpenRecapCard(0) else f.recap:Hide() end
        SyncRecapToggle()
    end)
    f.toggle:SetPoint("TOPRIGHT", -8, -10)

    f.meta = W.Text(hero, "GameFontHighlightSmall", W.C.muted, "RIGHT")
    f.meta:SetPoint("RIGHT", f.toggle, "LEFT", -6, 0)
    f.meta:SetPoint("LEFT", f.title, "RIGHT", 12, 0)
    f.meta:SetWordWrap(false)

    f.headline = W.Text(hero, "GameFontHighlight", W.C.bright)
    f.headline:SetPoint("TOPLEFT", PANEL_PAD, -44)
    f.headline:SetPoint("TOPRIGHT", -PANEL_PAD, -44)
    f.headline:SetWordWrap(false)

    f.status = W.Text(hero, "GameFontHighlightSmall", W.C.muted)
    f.status:SetPoint("TOPLEFT", PANEL_PAD, -68)
    f.clock = W.Text(hero, "GameFontHighlight", W.C.bright, "RIGHT")
    f.clock:SetPoint("TOPRIGHT", -PANEL_PAD, -66)
    f.status:SetPoint("RIGHT", f.clock, "LEFT", -8, 0)
    f.status:SetWordWrap(false)

    local track = W.Fill(hero, W.C.divider, "ARTWORK")
    track:SetPoint("TOPLEFT", PANEL_PAD, -BAR_Y)
    track:SetPoint("TOPRIGHT", -PANEL_PAD, -BAR_Y)
    track:SetHeight(4)
    f.fill = W.Fill(hero, DEATH_RED, "ARTWORK", 1)
    f.fill:SetPoint("TOPLEFT", track, "TOPLEFT")
    f.fill:SetHeight(4)

    f.buttons = {}
    for i = 1, 3 do
        local b = W.ActionButton(hero, "", i == 1 and "primary" or nil)
        b:Fit(i == 1 and 132 or 100)
        b:SetScript("OnClick", function(self)
            if not self:IsEnabled() then return end
            M:PanelButton(i)
        end)
        b:Hide()
        f.buttons[i] = b
    end
    f.halo = Halo(hero, 8)
    f.buttons[1].halo = Halo(f.buttons[1], 5)

    -- The recap card, under the panel.
    local card = CreateFrame("Frame", nil, f)
    card:SetPoint("TOPLEFT", hero, "BOTTOMLEFT", 0, -PANEL_GAP)
    card:SetPoint("TOPRIGHT", hero, "BOTTOMRIGHT", 0, -PANEL_GAP)
    card:EnableMouse(true)
    MakeDraggable(card, f)
    card:Hide()
    W.Box(card, W.C.window, W.C.border)
    f.recap = card

    card.noteLines = {}
    card.readyRule = W.Fill(card, W.C.rowDivider, "ARTWORK")
    W.Line(card.readyRule)
    card.readyLabel = W.Text(card, "GameFontNormalSmall", W.C.header)
    card.readyLabel:SetText("Ready at death")
    card.ready = W.Text(card, "GameFontHighlightSmall", W.C.warning)
    card.ready:SetPoint("LEFT", card.readyLabel, "RIGHT", 10, 0)
    card.ready:SetPoint("RIGHT", card, "RIGHT", -PANEL_PAD, 0)
    card.ready:SetWordWrap(false)

    card.list = CreateFrame("Frame", nil, card)
    card.scroll = W.ScrollArea(card.list)
    card.scroll:SetPoint("TOPLEFT")
    card.scroll:SetPoint("BOTTOMRIGHT", -SCROLL_GUTTER, 0)
    card.scroll.child:SetWidth(PANEL_W - 2 * (PANEL_PAD - 4) - SCROLL_GUTTER)
    card.rows = {}

    local footer = CreateFrame("Frame", nil, card)
    footer:SetHeight(BAR_H)
    card.footer = footer
    local share = W.Text(footer, "GameFontHighlightSmall", W.C.muted)
    share:SetPoint("LEFT")
    share:SetText("Share")
    local anchor, gap = share, 10
    for _, spec in ipairs({ { "Raid", "RAID" }, { "Party", "PARTY" }, { "Say", "SAY" } }) do
        local b = W.ActionButton(footer, spec[1])
        b:Fit(56, 24)
        b:SetPoint("LEFT", anchor, "RIGHT", gap, 0)
        b:SetScript("OnClick", function() M:ShareRecap(spec[2], panelRecap) end)
        anchor, gap = b, 6
    end
    local full = W.ActionButton(footer, "Full recap")
    full:Fit(88, 24)
    full:SetPoint("RIGHT")
    full:SetScript("OnClick", function()
        selectedIndex = 1
        M:ToggleWindow(true)
    end)

    panel = f
    return f
end

-- Shows the panel, arriving if it was away. Returns whether it was.
local function OpenPanel()
    local f = panel
    W.CancelTween(f, "fade", false)
    f:SetAlpha(1)
    f.clockSecond, f.statusText, f.wait = nil, nil, 0
    if f:IsShown() then
        f.arriving = false
        return false
    end
    f:SetScale(W.MainScale())
    PlacePanel(f)
    f.recap:Hide()
    f.arriving = true
    f:Show()
    W.Unroll(f.hero, HERO_H, 0.22)
    f.intro = 0
    W.Tween(f, "deathIntro", 0, 1, 0.6, IntroStep, function() f.arriving = false end)
    return true
end

local function ClosePanel()
    if not panel or not panelState then return end
    panelState, panelRecap, panelTest = nil, nil, false
    GlowOffer(false)
    W.CancelTween(panel, "deathIntro", false)
    if W.Animates() and panel:IsVisible() then
        W.Tween(panel, "fade", panel:GetAlpha(), 0, 0.18, PanelAlpha, PanelGone)
    else
        panel:Hide()
    end
end

-- A real death or offer takes over a test's panel: the recap the test put under it goes.
local function DropTestRecap()
    if not panelTest then return end
    panelRecap = nil
    panel.recap:Hide()
end

local function PanelMeta()
    local zone = GetRealZoneText()
    if IsSecret(zone) then zone = "" end
    local at = panelTest and "Test" or date("%H:%M")
    panel.meta:SetText(zone ~= "" and (at .. ", " .. zone) or at)
end

-- How long a test counts down, as the game's release timer does in the open world.
local TEST_RELEASE = 360

-- Your death, as the game's death dialog shows it; `test` shows it without dying.
local function ShowDead(test)
    BuildPanel()
    local was = panelState
    if test or panelTest then was = nil end
    DropTestRecap()
    panelTest = test == true
    panelState = "dead"
    local left = test and TEST_RELEASE or ReleaseLeft()
    if left > 0 then
        -- Shown again for the same death (an offer turned down), the bar keeps measuring from the start.
        if was == nil or releaseTotal <= 0 then releaseTotal = left end
        releaseEnds = GetTime() + left
    else
        releaseEnds, releaseTotal = 0, 0
    end
    panel.title:SetText("You died")
    W.Paint(panel.title, DEATH_RED)
    W.Paint(panel.fill, DEATH_RED)
    panel.headline:SetText(panelRecap and panelRecap.headline or "")
    GlowOffer(false)
    for _, b in ipairs(panel.buttons) do b.on = nil end
    Show(panel.buttons[1], true)
    panel.buttons[1]:SetLabel("Release Spirit")
    panel.buttons[1]:Fit(132)
    PanelMeta()
    local fresh = OpenPanel()
    if not fresh and was ~= "dead" then W.FadeIn(panel.hero, 0.14, 0.4) end
    TickDead(GetTime(), true)
    PlaceButtons()
    SyncRecapToggle()
end

-- A resurrection offered by `name`, as the game's offer dialogs (`which`) show it; `test` shows it without one.
local function ShowOffer(which, name, test)
    BuildPanel()
    local was = panelState
    DropTestRecap()
    panelTest = test == true
    panelState, offerWarned = "offer", false
    local now = GetTime()
    local delay = test and 0 or GetCorpseRecoveryDelay()
    if IsSecret(delay) or type(delay) ~= "number" then delay = 0 end
    offerSick = which == "RESURRECT"
    acceptAt = which == "RESURRECT_NO_TIMER" and now or now + delay
    local lock = 0.5
    if which == "RESURRECT_NO_TIMER" then
        local options = C_DeathInfo.GetSelfResurrectOptions()
        lock = (options and #options > 0) and 1 or 5
    end
    declineAt = now + lock
    offerTotal = delay + 60
    offerEnds = now + offerTotal
    if IsSecret(name) or type(name) ~= "string" or name == "" then name = "Someone" end
    panel.title:SetText("Resurrection offered")
    W.Paint(panel.title, RES_GOLD)
    W.Paint(panel.fill, RES_GOLD)
    panel.headline:SetText(name .. " wants to bring you back")
    local accept, decline = panel.buttons[1], panel.buttons[2]
    for _, b in ipairs(panel.buttons) do b.on = nil end
    accept:SetLabel("Accept")
    accept:Fit(220)
    decline:SetLabel("Decline")
    Show(accept, true)
    Show(decline, true)
    Show(panel.buttons[3], false)
    PanelMeta()
    local fresh = OpenPanel()
    if not fresh and was ~= "offer" then W.FadeIn(panel.hero, 0.14, 0.4) end
    TickOffer(now)
    PlaceButtons()
    SyncRecapToggle()
end

-- The offer is taken (here or by another tweak): the panel waits for the game to bring you back.
local function Rising()
    panelState = "rising"
    offerEnds = GetTime() + RISING_WAIT
    Status("Coming back to life")
    GlowOffer(false)
    for _, b in ipairs(panel.buttons) do Enable(b, false) end
end

-- After an offer: your death again if you're still lying there (as the game's offer dialogs do), else nothing.
function AfterOffer()
    if DeathDialogDue() and not panelTest then
        ShowDead()
    else
        ClosePanel()
    end
end

function M:PanelButton(index)
    if panelTest then
        ClosePanel()
    elseif panelState == "dead" then
        if index == 1 then
            if InArena() and ARENA_SPECTATOR and DEFAULT_CHAT_FRAME then
                local info = ChatTypeInfo and ChatTypeInfo.SYSTEM
                DEFAULT_CHAT_FRAME:AddMessage(ARENA_SPECTATOR, info and info.r, info and info.g, info and info.b)
            end
            RepopMe()
        else
            UseOption(index - 1)
        end
    elseif panelState == "offer" then
        if index == 1 then
            AcceptResurrect()
            Rising()
        elseif index == 2 then
            DeclineResurrect()
            AfterOffer()
        end
    end
end

local function HidePopup(which)
    hidingPopup = true
    StaticPopup_Hide(which)
    hidingPopup = false
end

-- The game showed one of its dialogs: the death dialog and the offers become the panel.
local function OnPopupShown(which, arg1)
    if IsSecret(which) or not (which == "DEATH" or OFFERS[which]) or not PanelOn() then return end
    -- StaticPopup_Show returns without showing when its conditions fail, and then cancels an offer itself: only a
    -- dialog that's up is taken over.
    if not StaticPopup_Visible(which) then return end
    HidePopup(which)
    if which == "DEATH" then ShowDead() else ShowOffer(which, arg1) end
end

-- The game took its dialog away (you came back to life, or another tweak accepted the offer).
local function OnPopupHidden(which)
    if hidingPopup or not panelState or IsSecret(which) then return end
    if which == "DEATH" and panelState == "dead" then
        if not ResurrectGetOfferer() then ClosePanel() end
    elseif OFFERS[which] and panelState == "offer" then
        Rising()
    end
end

local function HookPopups()
    if hooked or not (hooksecurefunc and StaticPopup_Show and StaticPopup_Hide) then return end
    hooked = true
    hooksecurefunc("StaticPopup_Show", OnPopupShown)
    hooksecurefunc("StaticPopup_Hide", OnPopupHidden)
end

-- The panel turned off while it was standing in for the game's dialog: the game's dialog comes back.
function M:SyncPanel(off)
    if not off and PanelOn() then
        HookPopups()
        return
    end
    local state = panelState
    if not state then return end
    ClosePanel()
    if state == "dead" and DeathDialogDue() then
        StaticPopup_Show("DEATH")
    elseif state == "offer" then
        local name = ResurrectGetOfferer()
        if not IsSecret(name) and type(name) == "string" and name ~= "" then
            StaticPopup_Show(ResurrectHasSickness() and "RESURRECT"
                or ResurrectHasTimer() and "RESURRECT_NO_SICKNESS" or "RESURRECT_NO_TIMER", name)
        end
    end
end

-- What a test shows under the panel when you haven't died this session.
local function SampleRecap()
    local killer = { dt = 0, kind = "dmg", amount = 4820, over = 1210, spell = "Shadow Flame", source = "Nefarian",
        school = 32, hp = 0, hpMax = 5200 }
    return {
        headline = "Killed by Nefarian's Shadow Flame (4,820 Shadow, 1,210 overkill)",
        notes = { "Took 6,970 damage in the last 2.5 sec (134% of max health)", "Last heal was 4.2 sec before death" },
        ready = { "Shield Wall" },
        events = {
            { dt = -4.2, kind = "heal", amount = 1420, spell = "Flash Heal", source = "Elunara", hp = 3900, hpMax = 5200 },
            { dt = -2.1, kind = "dmg", amount = 2150, spell = "Melee", source = "Nefarian", flags = "crushing",
                hp = 2700, hpMax = 5200 },
            { dt = -0.6, kind = "fade", spell = "Last Stand", hp = 2700, hpMax = 5200 },
            killer,
        },
        killer = killer,
    }
end

-- Shows the death panel as if you had just died, with your last death's recap (or a made-up one) under it. The
-- buttons only put it away. Nothing happens while the real panel is up. res: as if you were offered a resurrection.
function M:TestPanel(res)
    if panelState and not panelTest then return end
    if panelTest then return ClosePanel() end
    if res then
        AlertRes()
        return ShowOffer("RESURRECT_NO_SICKNESS", "Elunara", true)
    end
    ShowDead(true)
    AttachRecap(history[1] or SampleRecap(), false)
end

-- Puts the death panel back where it first appears.
function M:ResetPanelPosition()
    PanelPositions()[PANEL_NAME] = nil
    if panel then PlacePanel(panel) end
end

function M:OnCommand(msg)
    local cmd = ns.Trim(msg or ""):lower()
    if cmd == "settings" or cmd == "config" or not self:IsEnabled() then
        return HST:OpenSettings("DeathRecap")
    end
    if cmd == "test" or cmd == "res" then return self:TestPanel(cmd == "res") end
    self:ToggleWindow()
end

HST.commands.death = function(rest) M:OnCommand(rest) end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
local panelPending
local ShowRecap, PlaceRecap
local function OnDeath(deathTime)
    local recap = BuildRecap(deathTime)
    -- Everything up to here belongs to this death.
    lastDeathAt = max(lastDeathAt, deathTime or GetTime())
    table.insert(history, 1, recap)
    local limit = M.db.profile.maxHistory or 10
    while #history > limit do table.remove(history) end
    selectedIndex = 1
    if M.db.profile.chatSummary then
        local extra = recap.notes[1] and (" " .. recap.notes[1] .. ".") or ""
        HST:Print("|cffff5555" .. recap.headline .. ".|r" .. extra .. " (/hst death)")
    end
    -- The game shows its death dialog (and so the panel) on this same event, maybe after this handler: the next frame
    -- tells whether the recap goes under the panel or into its window.
    if PanelOn() then
        panelPending = recap
        C_Timer.After(0, PlaceRecap)
    else
        ShowRecap(recap)
    end
end

-- The recap of a death goes under the death panel when that's up, else into the window (Open on death).
function ShowRecap(recap)
    local wait = M.db.profile.showAfterEncounter and IsInEncounter()
    if panelState then
        pendingShow = wait
        AttachRecap(recap, wait)
    elseif M.db.profile.autoShow then
        if wait then
            pendingShow = true
            if win and win:IsShown() then M:RefreshUI() end
        else
            pendingShow = false
            M:ToggleWindow(true)
        end
    elseif win and win:IsShown() then
        M:RefreshUI()
    end
end

function PlaceRecap()
    local recap = panelPending
    panelPending = nil
    if recap and recap == history[1] then ShowRecap(recap) end
end

-- The boss fight a recap waited for is over: it opens under the death panel when that's still up, else in its window.
local function ShowPending()
    if not pendingShow then return end
    pendingShow = false
    if panelState and panelRecap then
        if M.db.profile.panelRecap ~= false then OpenRecapCard(0) end
        SyncRecapToggle()
    elseif M.db.profile.autoShow then
        M:ToggleWindow(true)
    end
end

local unitFrame
local function SetUnitCombat(on)
    if on then
        if not unitFrame then
            unitFrame = CreateFrame("Frame")
            unitFrame:SetScript("OnEvent", function(_, _, _, action, flags, amount, school)
                RecordUnitCombat(action, flags, amount, school)
            end)
        end
        pcall(unitFrame.RegisterUnitEvent, unitFrame, "UNIT_COMBAT", "player")
    elseif unitFrame then
        unitFrame:UnregisterAllEvents()
    end
end

-- This character's saved deaths. Read again once the game knows your name: before that they're another table
-- (see HST:FixCharacterKey).
local function ReadHistory()
    local char = M.db.char
    char.history = char.history or {}
    history = char.history
    if selectedIndex > #history then selectedIndex = 1 end
end

ns.Listen(M, { "COMBAT_TEXT_UPDATE", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST", "ENCOUNTER_START", "ENCOUNTER_END",
    "PLAYER_ENTERING_WORLD", "RESURRECT_REQUEST" }, function(_, event, a1, a2)
    if event == "COMBAT_TEXT_UPDATE" then
        -- Every hit, miss and energize comes through here; only heals and a buff going carry anything worth
        -- asking the game for, so the lookup waits until the kind says so.
        if not IsSecret(a1) and (HEAL_CT[a1] ~= nil or a1 == "SPELL_AURA_END" or a1 == "AURA_END") then
            local v1, v2 = C_CombatText.GetCurrentEventInfo()
            RecordCombatText(a1, v1, v2)
        else
            RecordCombatText(a1)
        end
    elseif event == "PLAYER_DEAD" then
        OnDeath()
    elseif event == "RESURRECT_REQUEST" then
        AlertRes()
    elseif event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST" then
        -- Released (a ghost now) or brought back: the panel has nothing left to offer.
        if panelState and not panelTest and not UnitIsDead("player") then ClosePanel() end
    elseif event == "ENCOUNTER_START" then
        inEncounter = true
        encounterName = (not IsSecret(a2) and type(a2) == "string" and a2 ~= "") and a2 or nil
    elseif event == "ENCOUNTER_END" then
        inEncounter = false
        encounterName = nil
        ShowPending()
    elseif event == "PLAYER_ENTERING_WORLD" then
        HST:EnsureCharacterKey()
        ReadHistory()
        sawSecretCombat = false
        inEncounter = (IsEncounterInProgress and IsEncounterInProgress()) or false
        -- Released to a graveyard before the boss ended: the recap that was waiting for the fight to finish is
        -- shown now rather than dropped, since nothing else will say the fight is over for you.
        if not inEncounter then
            encounterName = nil
            ShowPending()
        end
    end
end)

function M:OnListen()
    ReadHistory()
    SetUnitCombat(true)
    inEncounter = (IsEncounterInProgress and IsEncounterInProgress()) or false
    self:SyncPanel()
end

function M:OnUnlisten()
    SetUnitCombat(false)
    pendingShow = false
    inEncounter = false
    encounterName = nil
    if win then win:Hide() end
    self:SyncPanel(true)
end

