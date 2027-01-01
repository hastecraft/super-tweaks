-- Gear Upgrades: how much better or worse an item is than what you wear in its slot, scored with stat weights for your
-- talent tree (GearUpgradesScales.lua, or scales of your own), as a line on item tooltips, a green arrow on upgrades in
-- your bags and on the best quest reward to pick. Hit, expertise and defense are worth what they're worth to you:
-- each has a weight under its cap and another past it, measured against your character's own hit, expertise and
-- defense without the item that would come off.
--
-- An item's stats are read from its tooltip, as the game words them (English clients), so equip effects that give a
-- stat count too; other languages use the game's stat table. Effects no scale can count (Use, Chance on hit, and
-- other Equip lines) aren't scored. Enchants are left out: items are compared as they drop. Each item is read once,
-- and each comparison worked out once until your gear, talents or scale change, so a tooltip redrawing five times a
-- second costs a table lookup.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret = ns.IsSecret

local U = HST:NewFeature("GearUpgrades", {
    name = "Gear Upgrades", category = "gear", order = 1, enabledByDefault = false,
    summary = "Shows how much an item would improve on the gear you wear.",
    examples = { "tooltip", "bags", "quests", "statless" },
    essentials = { "tooltip", "bags", "quests", "markFrom", "statless", "allScales" },
    description = "Item tooltips show how much better or worse an item is than what you wear, scored with stat weights "
        .. "for your talents. Upgrades in your bags and the best quest reward get a green arrow.",
})
ns.GearUpgrades = U

local SCALES, LEVELING = ns.GearUpgradeScales, ns.GearUpgradeLeveling
local ItemInfoInstant = C_Item.GetItemInfoInstant
local ItemInfo = C_Item.GetItemInfo
local format, lower, match, gsub, tonumber = string.format, string.lower, string.match, string.gsub, tonumber
local max, abs, huge = math.max, math.abs, math.huge

---------------------------------------------------------------------------
-- Stats. Rating stats are kept in rating points: tooltips give them in percent, at Forever's fixed rate per 1%.
---------------------------------------------------------------------------
local PER_PERCENT = { HitRating = 10, CritRating = 14, HasteRating = 10, ExpertiseRating = 10, DodgeRating = 12,
    ParryRating = 15, BlockRating = 5 }

-- What each stat is called in the weights editor, in the order it lists them.
local STAT_ORDER = {
    "MainHandDps", "OffHandDps", "MeleeDps", "RangedDps", "MainHandDamage", "OffHandDamage", "RangedDamage",
    "Strength", "Agility", "Stamina", "Intellect", "Spirit", "HitRating", "CritRating", "HasteRating",
    "ExpertiseRating", "ArmorPenetration", "Ap", "Rap", "FeralAp", "SpellDamage", "Healing", "ArcaneSpellDamage",
    "FireSpellDamage", "FrostSpellDamage", "HolySpellDamage", "NatureSpellDamage", "ShadowSpellDamage",
    "SpellPenetration", "Mp5", "Hp5", "Armor", "DefenseRating", "DodgeRating", "ParryRating", "BlockRating",
    "BlockValue", "ArcaneResist", "FireResist", "FrostResist", "NatureResist", "ShadowResist",
}
local STAT_NAMES = {
    MainHandDps = "Main hand DPS", OffHandDps = "Off hand DPS", MeleeDps = "Melee weapon DPS",
    RangedDps = "Ranged weapon DPS", MainHandDamage = "MH Swing Damage",
    OffHandDamage = "OH Swing Damage", RangedDamage = "Ranged Shot Damage", Strength = "Strength",
    Agility = "Agility", Stamina = "Stamina", Intellect = "Intellect", Spirit = "Spirit", HitRating = "Hit",
    CritRating = "Crit", HasteRating = "Haste", ExpertiseRating = "Expertise", ArmorPenetration = "Armor piercing",
    Ap = "Attack power", Rap = "Ranged attack power", FeralAp = "Feral Attack Power", SpellDamage = "Spell damage",
    Healing = "Healing", ArcaneSpellDamage = "Arcane damage", FireSpellDamage = "Fire damage",
    FrostSpellDamage = "Frost damage", HolySpellDamage = "Holy damage", NatureSpellDamage = "Nature damage",
    ShadowSpellDamage = "Shadow damage", SpellPenetration = "Spell piercing", Mp5 = "Mana per 5 sec",
    Hp5 = "Health per 5 sec", Armor = "Armor", DefenseRating = "Defense", DodgeRating = "Dodge",
    ParryRating = "Parry", BlockRating = "Block", BlockValue = "Block value", ArcaneResist = "Arcane resistance",
    FireResist = "Fire resistance", FrostResist = "Frost resistance", NatureResist = "Nature resistance",
    ShadowResist = "Shadow resistance",
}
-- Caps: the stat each measures, how many of it make one unit of the cap (1% or 1 defense), and its name.
local CAPS = {
    MeleeHitCap = { stat = "HitRating", per = 10, name = "Melee Hit", unit = "%" },
    RangedHitCap = { stat = "HitRating", per = 10, name = "Ranged Hit", unit = "%" },
    SpellHitCap = { stat = "HitRating", per = 10, name = "Spell Hit", unit = "%" },
    ExpertiseCap = { stat = "ExpertiseRating", per = 10, name = "Expertise", unit = "%" },
    DefenseCap = { stat = "DefenseRating", per = 1, name = "Defense", unit = "" },
}
-- The keys a cap's stat is kept under: the plain one, and those for only some attacks.
local CAP_STATS = {
    MeleeHitCap = { "HitRating", "HitRatingMelee", "HitRatingAttack" },
    RangedHitCap = { "HitRating", "HitRatingRanged", "HitRatingAttack" },
    SpellHitCap = { "HitRating", "HitRatingSpell" },
    ExpertiseCap = { "ExpertiseRating" }, DefenseCap = { "DefenseRating" },
}
local CAP_KEYS = { MeleeHitCap = { "HitRatingMelee", "HitRatingAttack" },
    RangedHitCap = { "HitRatingRanged", "HitRatingAttack" }, SpellHitCap = { "HitRatingSpell" } }
-- Stats that come for only some attacks.
local TYPED = { "HitRating", "CritRating", "HasteRating" }
local CAP_ORDER = { "MeleeHitCap", "RangedHitCap", "SpellHitCap", "ExpertiseCap", "DefenseCap" }

-- Tooltip lines, lowercased with "Equip: " taken off. # is a number, with a % when the tooltip gives one; a stat in
-- percent is turned into rating points. School lines name their school.
local SCHOOL = { arcane = "ArcaneSpellDamage", fire = "FireSpellDamage", frost = "FrostSpellDamage",
    holy = "HolySpellDamage", nature = "NatureSpellDamage", shadow = "ShadowSpellDamage" }
local RESIST = { arcane = "ArcaneResist", fire = "FireResist", frost = "FrostResist", nature = "NatureResist",
    shadow = "ShadowResist" }
local LINES = {
    { "^%+?# strength%.?$", "Strength" }, { "^%+?# agility%.?$", "Agility" }, { "^%+?# stamina%.?$", "Stamina" },
    { "^%+?# intellect%.?$", "Intellect" }, { "^%+?# spirit%.?$", "Spirit" },
    { "^%+?# armor$", "Armor" }, { "^increases your armor by #%.?$", "Armor" },
    { "^%+?# to all resistances$", "AllResist" }, { "^increases all resistances by #%.?$", "AllResist" }, { "^%+?# (%a+) resistance$", "Resist" },
    -- Hit, crit and haste: one rating each for melee, ranged and spells on WoW Forever. A line for only some of them
    -- keeps its amount under its own key (a third field): only scales that use those attacks count it.
    { "^increases your hit by #%.?$", "HitRating" }, { "^improves your chance to hit by #%.?$", "HitRating" },
    { "^improves your chance to hit with all spells and attacks by #%.?$", "HitRating" },
    { "^improves your chance to hit with spells by #%.?$", "HitRating", "HitRatingSpell" },
    { "^improves your chance to hit with all spells by #%.?$", "HitRating", "HitRatingSpell" },
    { "^improves your chance to hit with melee attacks by #%.?$", "HitRating", "HitRatingMelee" },
    { "^improves your chance to hit with ranged weapons by #%.?$", "HitRating", "HitRatingRanged" },
    { "^improves your chance to hit with attacks by #%.?$", "HitRating", "HitRatingAttack" },
    { "^improves your chance to hit with melee and ranged attacks by #%.?$", "HitRating", "HitRatingAttack" },
    { "^improves spell hit by #%.?$", "HitRating", "HitRatingSpell" },
    { "^improves melee hit by #%.?$", "HitRating", "HitRatingMelee" },
    { "^improves ranged hit by #%.?$", "HitRating", "HitRatingRanged" }, { "^%+?# hit$", "HitRating" },
    { "^increases your critical strike by #%.?$", "CritRating" },
    { "^improves your chance to get a critical strike by #%.?$", "CritRating" },
    { "^improves your chance to get a critical strike with all spells and attacks by #%.?$", "CritRating" },
    { "^improves your chance to get a critical strike with spells by #%.?$", "CritRating", "CritRatingSpell" },
    { "^improves your chance to get a critical strike with melee attacks by #%.?$", "CritRating", "CritRatingMelee" },
    { "^improves your chance to get a critical strike with ranged weapons by #%.?$", "CritRating", "CritRatingRanged" },
    { "^improves your chance to get a critical strike with melee and ranged attacks by #%.?$", "CritRating", "CritRatingAttack" },
    { "^improves spell critical strike by #%.?$", "CritRating", "CritRatingSpell" },
    { "^improves melee critical strike by #%.?$", "CritRating", "CritRatingMelee" },
    { "^improves ranged critical strike by #%.?$", "CritRating", "CritRatingRanged" },
    { "^%+?# critical strike$", "CritRating" },
    { "^increases your haste by #%.?$", "HasteRating" }, { "^increases your attack speed by #%.?$", "HasteRating", "HasteRatingAttack" },
    { "^increases your casting speed by #%.?$", "HasteRating", "HasteRatingSpell" },
    { "^increases your attack speed and casting speed by #%.?$", "HasteRating" }, { "^%+?# haste$", "HasteRating" },
    { "^increases your expertise by #%.?$", "ExpertiseRating" },
    { "^reduces chance to be dodged or parried by #%.?$", "ExpertiseRating" },
    { "^reduces the chance for your attacks to be dodged or parried by #%.?$", "ExpertiseRating" },
    { "^%+?# expertise$", "ExpertiseRating" },
    { "^increases your dodge by #%.?$", "DodgeRating" }, { "^increases your chance to dodge an attack by #%.?$", "DodgeRating" },
    { "^%+?# dodge$", "DodgeRating" }, { "^%+?# parry$", "ParryRating" },
    { "^increases your parry by #%.?$", "ParryRating" }, { "^increases your chance to parry an attack by #%.?$", "ParryRating" },
    { "^increases your shield block by #%.?$", "BlockRating" },
    { "^increases your chance to block attacks with a shield by #%.?$", "BlockRating" },
    { "^increases defense skill by #%.?$", "DefenseRating" }, { "^increased defense %+#%.?$", "DefenseRating" },
    { "^%+?# defense$", "DefenseRating" },
    { "^increases the block value of your shield by #%.?$", "BlockValue" }, { "^%+?# block value$", "BlockValue" }, { "^# block$", "BlockValue" },
    { "^increases attack power by # in cat, bear, dire bear, and moonkin forms only%.?$", "FeralAp" },
    { "^%+# attack power in cat, bear, and dire bear forms only%.?$", "FeralAp" },
    { "^increases ranged attack power by #%.?$", "Rap" }, { "^%+?# ranged attack power%.?$", "Rap" },
    { "^increases attack power by #%.?$", "Ap" }, { "^%+?# attack power%.?$", "Ap" },
    { "^increases damage and healing done by magical spells and effects by up to #%.?$", "SpellPower" },
    { "^increases damage and healing done by up to # for all magical spells and effects%.?$", "SpellPower" },
    { "^increases spell power by #%.?$", "SpellPower" }, { "^%+# spell power$", "SpellPower" },
    { "^%+# damage and healing spells$", "SpellPower" },
    { "^increases healing done by magical spells and effects by up to #%.?$", "Healing" },
    { "^increases healing done by spells and effects by up to #%.?$", "Healing" }, { "^%+# healing spells$", "Healing" },
    { "^increases damage done by magical spells and effects by up to #%.?$", "SpellDamage" },
    { "^%+# spell damage$", "SpellDamage" },
    { "^increases damage done by (%a+) spells and effects by up to #%.?$", "School" },
    { "^increases the damage done by (%a+) spells and effects by up to #%.?$", "School" },
    { "^increases (%a+) damage done by up to #%.?$", "School" }, { "^%+# (%a+) damage$", "School" }, { "^%+# (%a+) spell damage$", "School" },
    { "^restores # mana per 5 sec%.?$", "Mp5" }, { "^%+?# mana per 5 sec%.?$", "Mp5" },
    { "^%+?# mana every 5 sec%.?$", "Mp5" },
    { "^restores # health per 5 sec%.?$", "Hp5" }, { "^restores # health every 5 sec%.?$", "Hp5" },
    { "^%+?# health per 5 sec%.?$", "Hp5" }, { "^%+?# health every 5 sec%.?$", "Hp5" },
    { "^increases spell piercing by #%.?$", "SpellPenetration" },
    { "^your spells pierce # magical resistances?%.?$", "SpellPenetration" },
    { "^decreases the magical resistances of your spell targets by #%.?$", "SpellPenetration" },
    { "^increases your armor piercing by #%.?$", "ArmorPenetration" },
    { "^your attacks ignore # of your opponent's armor%.?$", "ArmorPenetration" },
    { "^your attacks pierce up to # armor%.?$", "ArmorPenetration" },
}
for _, line in ipairs(LINES) do line[1] = gsub(line[1], "#", "(%%-?[%%d%%.,]+)(%%%%?)") end

-- Lines that are never stats. Use and Chance on hit lines are effects, read below.
local SKIP = { "^set:", "^%(%d+%) set:", "^requires", "^durability", "^sell price",
    "^\"", "^unique", "^soulbound", "^binds", "^item level", "^classes:", "^races:" }

-- The game's own stat table, for clients whose tooltips aren't in English: keys and their stat (rating amounts).
local ITEM_MODS = {
    ITEM_MOD_STRENGTH_SHORT = "Strength", ITEM_MOD_AGILITY_SHORT = "Agility", ITEM_MOD_STAMINA_SHORT = "Stamina",
    ITEM_MOD_INTELLECT_SHORT = "Intellect", ITEM_MOD_SPIRIT_SHORT = "Spirit", ITEM_MOD_HIT_RATING_SHORT = "HitRating",
    ITEM_MOD_CRIT_RATING_SHORT = "CritRating", ITEM_MOD_HASTE_RATING_SHORT = "HasteRating",
    ITEM_MOD_HIT_MELEE_RATING_SHORT = "HitRatingMelee", ITEM_MOD_HIT_RANGED_RATING_SHORT = "HitRatingRanged",
    ITEM_MOD_HIT_SPELL_RATING_SHORT = "HitRatingSpell", ITEM_MOD_CRIT_MELEE_RATING_SHORT = "CritRatingMelee",
    ITEM_MOD_CRIT_RANGED_RATING_SHORT = "CritRatingRanged", ITEM_MOD_CRIT_SPELL_RATING_SHORT = "CritRatingSpell",
    ITEM_MOD_EXPERTISE_RATING_SHORT = "ExpertiseRating", ITEM_MOD_DODGE_RATING_SHORT = "DodgeRating",
    ITEM_MOD_PARRY_RATING_SHORT = "ParryRating", ITEM_MOD_BLOCK_RATING_SHORT = "BlockRating",
    ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = "DefenseRating", ITEM_MOD_ATTACK_POWER_SHORT = "Ap",
    ITEM_MOD_RANGED_ATTACK_POWER_SHORT = "Rap", ITEM_MOD_FERAL_ATTACK_POWER_SHORT = "FeralAp",
    ITEM_MOD_SPELL_POWER_SHORT = "SpellPower", ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = "SpellDamage",
    ITEM_MOD_SPELL_HEALING_DONE_SHORT = "Healing", ITEM_MOD_MANA_REGENERATION_SHORT = "Mp5",
    ITEM_MOD_POWER_REGEN0_SHORT = "Mp5", ITEM_MOD_HEALTH_REGEN_SHORT = "Hp5", ITEM_MOD_HEALTH_REGENERATION_SHORT = "Hp5",
    ITEM_MOD_SPELL_PENETRATION_SHORT = "SpellPenetration", ITEM_MOD_BLOCK_VALUE_SHORT = "BlockValue",
    ITEM_MOD_EXTRA_ARMOR_SHORT = "Armor", RESISTANCE0_NAME = "Armor",
    ITEM_MOD_ARMOR_PENETRATION_RATING_SHORT = "ArmorPenetration",
    ITEM_MOD_FIRE_DAMAGE_DONE_SHORT = "FireSpellDamage", ITEM_MOD_FROST_DAMAGE_DONE_SHORT = "FrostSpellDamage",
    ITEM_MOD_ARCANE_DAMAGE_DONE_SHORT = "ArcaneSpellDamage", ITEM_MOD_SHADOW_DAMAGE_DONE_SHORT = "ShadowSpellDamage",
    ITEM_MOD_NATURE_DAMAGE_DONE_SHORT = "NatureSpellDamage", ITEM_MOD_HOLY_DAMAGE_DONE_SHORT = "HolySpellDamage",
}
-- Whether tooltips are in English, read the first time an item is.
local english

local function Number(text)
    if IsSecret(text) or not text then return nil end
    return tonumber((gsub(text, ",", "")))
end

local function Add(stats, stat, amount)
    if not amount or amount == 0 then return end
    if stat == "SpellPower" then
        Add(stats, "SpellDamage", amount)
        Add(stats, "Healing", amount)
    elseif stat == "AllResist" then
        for _, resist in pairs(RESIST) do Add(stats, resist, amount) end
    else
        stats[stat] = (stats[stat] or 0) + amount
    end
end

local function IsRed(color)
    return color and not IsSecret(color.r) and color.r and color.r > 0.9 and color.g < 0.3 and color.b < 0.3
end

-- WoW Forever gives separate healing and damage amounts on a single line.
local COMBINED = "^increases healing done by up to ([%d.,]+) and damage done by up to ([%d.,]+) "
    .. "for all magical spells and effects%.?$"
-- Reads one stat sentence into stats. Returns true when it was one.
local function ReadStat(stats, text)
    for i = 1, #LINES do
        local line = LINES[i]
        local a, b, c = match(text, line[1])
        if a then
            local stat, number, percent = line[2], a, b
            if stat == "School" or stat == "Resist" then
                local map = stat == "School" and SCHOOL or RESIST
                if map[a] then stat, number, percent = map[a], b, c else stat, number, percent = map[c], a, b end
                if not stat then return false end
            end
            local amount = Number(number)
            if amount and percent == "%" then amount = amount * (PER_PERCENT[stat] or 1) end
            Add(stats, line[3] or stat, amount)
            return true
        end
    end
    local healing, damage = match(text, COMBINED)
    if healing then
        Add(stats, "Healing", Number(healing))
        Add(stats, "SpellDamage", Number(damage))
        return true
    end
    return false
end

-- What the scales can't put a number on: Use and Chance on hit lines, and Equip lines that aren't a stat, kept as
-- one string (one line each) for /hst upgrade.
local function Effect(stats, text)
    stats.fx = stats.fx and (stats.fx .. "\n" .. text) or text
end

-- Reads one lowercased line into stats. Returns true for a line that ends the reading.
local function ReadLine(stats, text)
    text = gsub(gsub(gsub(text, "^|c%x%x%x%x%x%x%x%x", ""), "|r$", ""), "%s+$", "")
    for i = 1, #SKIP do if match(text, SKIP[i]) then return false end end
    if match(text, "^.+ %(%d+/%d+%)$") then return true end
    if match(text, "^use: ") or match(text, "^chance on hit: ") then Effect(stats, text); return false end
    local equip = match(text, "^equip: (.+)$")
    text = equip or text
    local low, high = match(text, "^(%d+) %- (%d+) ")
    if low and match(text, "damage$") then
        stats.swing = (stats.swing or 0) + (tonumber(low) + tonumber(high)) / 2
        return false
    end
    low, high = match(text, "^%+ ?(%d+) %- (%d+) %a+ damage$")
    if low then stats.swing = (stats.swing or 0) + (tonumber(low) + tonumber(high)) / 2; return false end
    local dps = match(text, "^%(([%d%.,]+) damage per second%)$")
    if dps then stats.dps = Number(dps); return false end
    if ReadStat(stats, text) then return false end
    if not equip then return false end
    -- "+14 Attack Power. This effect is tripled in Forest and Grassland areas.": the part you always get is read,
    -- the rest is an effect.
    local first, rest = match(text, "^(.-)[%.,] +(%a.+)$")
    if first and ReadStat(stats, first) then Effect(stats, rest) else Effect(stats, text) end
    return false
end

-- An item's stats, from its tooltip: { [stat] = amount, dps = n, swing = n, unusable = true (a type you can't use) },
-- or nil while the game hasn't loaded the item. Kept per link, enchants left out.
local statCache, plain, cached = {}, {}, 0 -- plain: a link without its enchant, by link

-- Kept for every item looked at; a long session starts over now and then.
local function Room()
    cached = cached + 1
    if cached < 2000 then return end
    wipe(statCache); wipe(plain)
    cached = 0
end

local function Plain(link)
    local p = plain[link]
    if not p then
        p = gsub(link, "(item:%-?%d+):%-?%d*", "%1:", 1)
        plain[link] = p
        Room()
    end
    return p
end

local function ReadStats(link)
    local name, _, _, _, _, _, subType = ItemInfo(link)
    if not name then return nil end
    local stats = {}
    if english == nil then english = GetLocale():match("^en") ~= nil end
    local tipData = C_TooltipInfo and C_TooltipInfo.GetHyperlink
    if english and tipData then
        local data = tipData(link)
        local lines = data and data.lines
        if not lines then return nil end
        subType = subType and lower(subType)
        for i = 2, #lines do
            local line = lines[i]
            local left, right = line.leftText, line.rightText
            if IsSecret(left) or IsSecret(right) then break end
            if subType and ((left and lower(left) == subType and IsRed(line.leftColor))
                or (right and lower(right) == subType and IsRed(line.rightColor))) then
                stats.unusable = true
            end
            if right then
                local speed = match(right, "^Speed ([%d%.,]+)$")
                if speed then stats.speed = Number(speed) end
            end
            if left and left ~= "" and ReadLine(stats, lower(left)) then break end
        end
    else
        local mods = C_Item and C_Item.GetItemStats and C_Item.GetItemStats(link)
        for key, amount in pairs(mods or {}) do
            local stat = ITEM_MODS[key]
            if stat and not IsSecret(amount) then Add(stats, stat, amount) end
        end
        local dps = mods and mods.ITEM_MOD_DAMAGE_PER_SECOND_SHORT
        if not IsSecret(dps) and dps then stats.dps = dps end
    end
    return stats
end

function U.Stats(link)
    if IsSecret(link) or not link then return nil end
    local key = Plain(link)
    local stats = statCache[key]
    if stats == nil then
        stats = ReadStats(key)
        if not stats then U:Wait(key); return nil end
        statCache[key] = stats
        Room()
    end
    return stats
end

---------------------------------------------------------------------------
-- Scales: the built-in ones and yours, made ready to score with: plain weights, and caps by the stat they're on.
---------------------------------------------------------------------------
-- Your class, read the first time it's needed.
local CLASS
local function Class()
    if not CLASS then CLASS = select(2, UnitClass("player")) end
    return CLASS
end
local compiled = {}

local function Compile(scale)
    local c = compiled[scale]
    if c then return c end
    c = { weights = {}, caps = {}, name = scale.name, key = scale.key }
    for stat, weight in pairs(scale.weights) do
        local cap = CAPS[stat]
        if cap then
            local list = c.caps[cap.stat] or {}
            c.caps[cap.stat] = list
            list[#list + 1] = { kind = stat, per = cap.per, bands = weight }
        elseif type(weight) == "number" then
            c.weights[stat] = weight
        end
    end
    -- Hit, crit and haste for only some attacks count for scales that use those attacks. A scale that weighs none of
    -- them counts them all.
    local w, given = c.weights, scale.weights
    local ranged = (w.RangedDps or 0) ~= 0 or given.RangedHitCap ~= nil
    local melee = not ranged and (given.MeleeHitCap ~= nil or (w.MeleeDps or 0) ~= 0 or (w.MainHandDps or 0) ~= 0
        or (w.OffHandDps or 0) ~= 0 or (w.FeralAp or 0) ~= 0)
    local spell = given.SpellHitCap ~= nil or (w.SpellDamage or 0) ~= 0 or (w.Healing or 0) ~= 0
    for _, school in pairs(SCHOOL) do spell = spell or (w[school] or 0) ~= 0 end
    if not (ranged or melee or spell) then ranged, melee, spell = true, true, true end
    local uses = { Melee = melee, Ranged = ranged, Spell = spell, Attack = melee or ranged }
    for _, stat in ipairs(TYPED) do
        for domain, used in pairs(uses) do
            if used and w[stat] then w[stat .. domain] = w[stat] end
        end
    end
    local hitCaps = c.caps.HitRating
    if hitCaps then
        for i = 1, #hitCaps do
            local cap = hitCaps[i]
            for _, key in ipairs(CAP_KEYS[cap.kind]) do
                local list = c.caps[key] or {}
                c.caps[key] = list
                list[#list + 1] = cap
            end
        end
    end
    compiled[scale] = c
    return c
end

-- Every scale this character can pick: its class's built-ins, then yours.
function U:Scales()
    local list = {}
    for _, scale in ipairs(SCALES[Class()] or {}) do list[#list + 1] = scale end
    for _, key in ipairs(self:CustomOrder()) do list[#list + 1] = self.db.global.scales[key] end
    return list
end

function U:CustomOrder()
    local order = {}
    for key, scale in pairs(self.db.global.scales) do
        if not scale.class or scale.class == Class() then order[#order + 1] = key end
    end
    table.sort(order, function(a, b) return a:lower() < b:lower() end)
    return order
end

function U:ScaleByKey(key)
    if not key then return nil end
    local custom = self.db.global.scales[key]
    if custom then return custom end
    for _, scale in ipairs(SCALES[Class()] or {}) do
        if scale.key == key then return scale end
    end
end

---------------------------------------------------------------------------
-- Your talent tree: the one you've spent the most points in (WoW Forever's talents are trait groups; Classic Era's
-- talent tabs). No points spent yet: the one most level with.
---------------------------------------------------------------------------
local function TalentTree()
    local Traits, configID = C_Traits, C_ClassTalents and C_ClassTalents.GetActiveConfigID and C_ClassTalents.GetActiveConfigID()
    if configID and Traits and Traits.GetConfigInfo and Traits.GetGroupDisplayInfoByTreeID and Traits.GetGroupCurrencyInfo then
        local config = Traits.GetConfigInfo(configID)
        local treeID = config and config.treeIDs and config.treeIDs[1]
        local groups = treeID and Traits.GetGroupDisplayInfoByTreeID(treeID)
        if groups and #groups > 0 then
            local ids, order = {}, {}
            for i, group in ipairs(groups) do
                ids[i] = group.groupID
                order[group.groupID] = group.orderIndex
            end
            local best, most = nil, 0
            for _, info in ipairs(Traits.GetGroupCurrencyInfo(configID, ids) or {}) do
                local currency = info.currencyInfos and info.currencyInfos[1]
                local spent = currency and currency.spent or 0
                if not IsSecret(spent) and spent > most then best, most = order[info.traitNodeGroupID], spent end
            end
            return best
        end
    end
    if GetNumTalentTabs and GetTalentTabInfo then
        local best, most = nil, 0
        for i = 1, GetNumTalentTabs() do
            -- Points spent: the third return on Classic Era, the fifth on later classic clients.
            local _, _, third, _, fifth = GetTalentTabInfo(i)
            local spent = type(third) == "number" and third or type(fifth) == "number" and fifth or 0
            if spent > most then best, most = i - 1, spent end
        end
        return best
    end
end

-- The scale in use: the one you picked, or your talent tree's.
function U:TalentScale()
    local tree = TalentTree()
    local scales = SCALES[Class()] or {}
    if tree then
        for _, scale in ipairs(scales) do
            if scale.tree == tree and not scale.alternate then return scale end
        end
    end
    return self:ScaleByKey(LEVELING[Class()]) or scales[1]
end

function U:Active()
    local picked = self.db.char.scale
    if picked ~= "AUTO" then
        local scale = self:ScaleByKey(picked)
        if scale then return scale end
    end
    return self.talentScale or self:TalentScale()
end

---------------------------------------------------------------------------
-- Your hit, expertise and defense now, for the caps. The game hides them in some places: the last values read stay.
---------------------------------------------------------------------------
local live = { MeleeHitCap = 0, RangedHitCap = 0, SpellHitCap = 0, ExpertiseCap = 0, DefenseCap = 0 }

local function Read(fn, ...)
    if not fn then return 0 end
    local ok, value = pcall(fn, ...)
    if not ok or IsSecret(value) or type(value) ~= "number" then return nil end
    return value
end

local function Sum(a, b) if a == nil or b == nil then return nil end return a + b end

local function ReadLive()
    local rating = GetCombatRatingBonus
    local melee = Sum(Read(rating, 6), Read(GetHitModifier))
    local ranged = Sum(Read(rating, 7), Read(GetRangedHitModifier or GetHitModifier))
    local spell = Sum(Read(rating, 8), Read(GetSpellHitModifier))
    local expertise = Read(GetExpertise)
    local defense
    -- WoW Forever's name for it, and the older one.
    local GetDefense = UnitDefenseSkill or UnitDefense
    if GetDefense then
        local ok, base, bonus = pcall(GetDefense, "player")
        if ok and not IsSecret(base) and not IsSecret(bonus) and base then defense = base + (bonus or 0) end
    end
    live.MeleeHitCap = melee or live.MeleeHitCap
    live.RangedHitCap = ranged or live.RangedHitCap
    live.SpellHitCap = spell or live.SpellHitCap
    live.ExpertiseCap = expertise or live.ExpertiseCap
    live.DefenseCap = defense or live.DefenseCap
end

---------------------------------------------------------------------------
-- Scoring. A stat with caps is worth each band's weight for the part of it that falls in that band, counted up from
-- where you'd be without the item coming off (base, in the cap's units).
---------------------------------------------------------------------------
local function CapValue(amount, from, per, bands)
    local value, at, left = 0, from * per, amount
    local n = #bands
    for i = 1, n - 1, 2 do
        local limit = bands[i] * per
        if at < limit and left > 0 then
            local take = math.min(left, limit - at)
            value, at, left = value + take * bands[i + 1], at + take, left - take
        end
    end
    return value + left * bands[n]
end

-- What a weapon's damage is worth in a hand: "MH" (two-handers too), "OH" or "RANGED".
local function WeaponValue(stats, w, hand)
    local dps, swing = stats.dps or 0, stats.swing or 0
    if dps == 0 and swing == 0 then return 0 end
    if hand == "RANGED" then return dps * (w.RangedDps or 0) + swing * (w.RangedDamage or 0) end
    if hand == "OH" then
        return dps * (w.OffHandDps or w.MeleeDps or 0) + swing * (w.OffHandDamage or w.MainHandDamage or 0)
    end
    return dps * (w.MainHandDps or w.MeleeDps or 0) + swing * (w.MainHandDamage or 0)
end

local function Value(stats, c, hand, base)
    local w, value = c.weights, 0
    for stat, amount in pairs(stats) do
        if type(amount) == "number" and stat ~= "dps" and stat ~= "swing" and stat ~= "speed" then
            local caps = c.caps[stat]
            if caps then
                for i = 1, #caps do
                    local cap = caps[i]
                    value = value + CapValue(amount, base[cap.kind], cap.per, cap.bands)
                end
            else
                value = value + amount * (w[stat] or 0)
            end
        end
    end
    return value + WeaponValue(stats, w, hand)
end

-- Your caps' values without the items that would come off.
local base = {}
local function Base(off1, off2)
    for kind, value in pairs(live) do
        local keys, minus = CAP_STATS[kind], 0
        for i = 1, #keys do
            local stat = keys[i]
            minus = minus + ((off1 and off1[stat]) or 0) + ((off2 and off2[stat]) or 0)
        end
        base[kind] = value - minus / CAPS[kind].per
    end
    return base
end

-- The change from wearing an item (stats, in hand) instead of the ones that would come off: the new score, and the
-- old. nil when the gear worn hasn't loaded.
local function Swap(c, stats, hand, off1, hand1, off2, hand2)
    local b = Base(off1, off2)
    local new = Value(stats, c, hand, b)
    local old = (off1 and Value(off1, c, hand1, b) or 0) + (off2 and Value(off2, c, hand2, b) or 0)
    return new, old
end

local SLOTS = {
    INVTYPE_HEAD = 1, INVTYPE_NECK = 2, INVTYPE_SHOULDER = 3, INVTYPE_CLOAK = 15, INVTYPE_CHEST = 5, INVTYPE_ROBE = 5,
    INVTYPE_WRIST = 9, INVTYPE_HAND = 10, INVTYPE_WAIST = 6, INVTYPE_LEGS = 7, INVTYPE_FEET = 8,
    INVTYPE_FINGER = "RING", INVTYPE_TRINKET = "TRINKET", INVTYPE_2HWEAPON = "2H", INVTYPE_WEAPON = "1H",
    INVTYPE_WEAPONMAINHAND = "MH", INVTYPE_WEAPONOFFHAND = "OH", INVTYPE_SHIELD = "OH", INVTYPE_HOLDABLE = "OH",
    INVTYPE_RANGED = "RANGED", INVTYPE_RANGEDRIGHT = "RANGED", INVTYPE_THROWN = "RANGED", INVTYPE_RELIC = "RANGED",
}
U.SLOTS = SLOTS

local function Worn(slot)
    local link = GetInventoryItemLink("player", slot)
    if IsSecret(link) then return nil, nil end
    return link, link and U.Stats(link)
end

local function IsTwoHand(link)
    if not link then return false end
    local _, _, _, equip = ItemInfoInstant(link)
    return equip == "INVTYPE_2HWEAPON"
end

-- Whether the game lets you wear only one of this item (unique, or unique-equipped with a limit of one): a second
-- copy for the other ring, trinket or hand is then no upgrade at all.
local function WearOnce(link)
    local unique, _, limit = C_Item.GetItemUniquenessByID(link)
    return unique == true or limit == 1
end

-- Whether scale c counts anything on an item: a stat it weighs, or weapon damage it weighs. Fishing poles never count.
local function Counts(c, stats, link, where)
    local classID, subclassID = select(6, ItemInfoInstant(link))
    if classID == 2 and subclassID == 20 then return false end
    local w = c.weights
    for stat, amount in pairs(stats) do
        if type(amount) == "number" and amount ~= 0 and stat ~= "dps" and stat ~= "swing" and stat ~= "speed"
            and (c.caps[stat] or (w[stat] or 0) ~= 0) then
            return true
        end
    end
    local hand = where == "RANGED" and "RANGED" or where == "OH" and "OH" or "MH"
    return WeaponValue(stats, w, hand) ~= 0
end

-- A worn item the scale gives nothing for, replaced by one it values: better, with no percent to it.
local OVER_NOTHING = 1e300
local function Percent(new, old)
    if old > 0 then return (new - old) / old * 100 end
    if new > 0 then return OVER_NOTHING end
    return 0
end

-- Weighs link against the gear you wear for compiled scale c, returning:
-- newScore, oldScore, deltaEP, percent, stats, where, isEmpty (or nil, WAIT while item/gear stats are loading).
-- For a slot you have two of, four more follow: the gain and the percent for each of them, in slot order (a ring's
-- 11 then 12, a trinket's 13 then 14, a one-hander's main hand then off hand; the off hand's are nil when you can't
-- dual-wield). An item worth more in the second slot is only worth taking for the one the first pick leaves, so the
-- caller needs both. With a two-hander worn, losing it is charged to the main hand and the off hand counts as empty,
-- so a main-hand gain and an off-hand gain add up to what taking both really gives.
-- For the tooltip (compare true), Show Statless Items lets through an item the scale counts nothing on, and a ring or
-- trinket you already wear in either slot isn't compared at all.
local WAIT = "wait"
local function Walk(c, link, compare)
    local _, _, _, equip = ItemInfoInstant(link)
    local where = SLOTS[equip]
    if not where then return nil end
    local stats = U.Stats(link)
    if not stats then return nil, WAIT end
    if stats.unusable then return nil end
    if not (compare and U.db.profile.statless) and not Counts(c, stats, link, where) then return nil end
    local key = Plain(link)
    if type(where) == "number" or where == "RANGED" then
        local slot = where == "RANGED" and 18 or where
        local worn, wornStats = Worn(slot)
        if worn and Plain(worn) == key then return nil end
        if worn and not wornStats then return nil, WAIT end
        local hand = where == "RANGED" and "RANGED" or "MH"
        local new, old = Swap(c, stats, hand, wornStats, hand)
        return new, old, new - old, worn and Percent(new, old) or huge, stats, where, worn == nil
    end
    if where == "RING" or where == "TRINKET" then
        local first = where == "RING" and 11 or 13
        local bestNew, bestOld, bestDelta, bestPct, bestEmpty
        -- Each of the two slots gives its own gain, and both are handed back: an item taken for the second slot has to
        -- be worth it against what's worn THERE, not against whichever of the pair is weaker.
        local deltaA, deltaB, pctA, pctB
        -- Worn in either slot already: the tooltip compares nothing, and one you can wear only once gains nothing.
        for slot = first, first + 1 do
            local worn = GetInventoryItemLink("player", slot)
            if not IsSecret(worn) and worn and Plain(worn) == key and (compare or WearOnce(link)) then return nil end
        end
        for slot = first, first + 1 do
            local worn, wornStats = Worn(slot)
            if worn and not wornStats then return nil, WAIT end
            -- Already wearing this very item in this slot: there is nothing to gain here. The other slot is still
            -- judged, since a second one of a ring you can wear twice belongs there.
            if not (worn and Plain(worn) == key) then
                local new, old = Swap(c, stats, "MH", wornStats, "MH")
                local delta = new - old
                local pct = worn and Percent(new, old) or huge
                if slot == first then deltaA, pctA = delta, pct else deltaB, pctB = delta, pct end
                if not bestDelta or delta > bestDelta then
                    bestNew, bestOld, bestDelta, bestPct, bestEmpty = new, old, delta, pct, worn == nil
                end
                -- The tooltip offers an empty slot as it comes to it, whatever the other slot holds.
                if compare and not worn then break end
            end
        end
        -- One in each slot already: nothing to offer.
        if not bestDelta then return nil end
        return bestNew, bestOld, bestDelta, bestPct, stats, where, bestEmpty, deltaA, deltaB, pctA, pctB
    end
    local main, mainStats = Worn(16)
    local off, offStats = Worn(17)
    if (main and not mainStats) or (off and not offStats) then return nil, WAIT end
    local inMain = main ~= nil and Plain(main) == key
    local inOff = off ~= nil and Plain(off) == key
    -- Wearing it already: in both hands, or in the only hand this item could go to (a one-hander's only hand is the
    -- main one when you can't dual-wield). A dual-wielder's second copy of a one-hander is still worth offering for
    -- the hand that hasn't got one, unless the game lets you wear just one. The tooltip never compares a weapon you
    -- wear with itself.
    if (compare and (inMain or inOff)) or (inMain and inOff) or (inMain and (where == "2H" or where == "MH"))
        or (inOff and where == "OH")
        or (inMain and where == "1H" and not CanDualWield())
        or ((inMain or inOff) and where == "1H" and WearOnce(link)) then
        return nil
    end
    local twoHand = IsTwoHand(main)
    if where == "2H" then
        local new, old = Swap(c, stats, "MH", mainStats, "MH", offStats, "OH")
        local empty = not main and not off
        return new, old, new - old, empty and huge or Percent(new, old), stats, where, empty
    end
    if where == "OH" then
        if twoHand then
            -- As for a one-hander: losing the two-hander is the main hand's cost, so the off hand counts as empty
            -- and a main-hand pick plus this one add up to what taking both gives.
            local new = Swap(c, stats, "OH")
            return new, 0, new, huge, stats, where, true
        end
        local new, old = Swap(c, stats, "OH", offStats, "OH")
        return new, old, new - old, off and Percent(new, old) or huge, stats, where, off == nil
    end
    local newM, oldM = Swap(c, stats, "MH", mainStats, "MH")
    local bestNew, bestOld, bestDelta, bestPct, bestEmpty = newM, oldM, newM - oldM, main and Percent(newM, oldM) or huge, main == nil
    -- A one-hander is worth different amounts in each hand, and the caller has to know which hand its gain is for.
    local deltaMH, deltaOH = newM - oldM, nil
    local pctMH, pctOH = main and Percent(newM, oldM) or huge, nil
    if where == "1H" and CanDualWield() then
        -- A one-hander in the off hand is scored with off-hand weights: it is worth less there than in the main hand.
        -- With a two-hander worn, taking it off is charged to the main hand (newM already lost it), so the off hand
        -- counts as empty here and a pair's two gains add up to what the pair really gives.
        local newO, oldO
        if twoHand then newO, oldO = Swap(c, stats, "OH"), 0
        else newO, oldO = Swap(c, stats, "OH", offStats, "OH") end
        local deltaO = newO - oldO
        deltaOH, pctOH = deltaO, (not twoHand and off) and Percent(newO, oldO) or huge
        if not twoHand and deltaO > bestDelta then
            bestNew, bestOld, bestDelta, bestPct, bestEmpty = newO, oldO, deltaO, pctOH, off == nil
        end
    end
    return bestNew, bestOld, bestDelta, bestPct, stats, where, bestEmpty, deltaMH, deltaOH, pctMH, pctOH
end

-- How an item compares with what you wear for scale c: the percent change (huge: a slot that's empty now) and where
-- ("OH" when it'd go in your off hand); or nil when it can't be compared (not gear, a type you can't use, the item
-- you're wearing), with WAIT while the item's or your gear's details are still loading. A ring or trinket, with both
-- of its slots worn, also gives the change for each: { { worn link, percent }, { worn link, percent } }.
local function Compare(c, link)
    local new, wait, _, pct, _, where, _, _, _, pctA, pctB = Walk(c, link, true)
    if not new then return nil, wait end
    if where == "RING" or where == "TRINKET" then
        if pctA == huge or pctB == huge then return huge end
        local first = where == "RING" and 11 or 13
        return max(pctA, pctB), nil, { { (Worn(first)), pctA }, { (Worn(first + 1)), pctB } }
    end
    if where == "OH" or where == "1H" then
        -- With a two-hander worn, an off-hand item has no hand to go to, and a one-hander only the main one.
        local twoHand = IsTwoHand((Worn(16)))
        if where == "OH" then return not twoHand and pct or nil end
        if pctB and not twoHand and pctB > pctA then return pctB, "OH" end
        return pctA
    end
    return pct
end

---------------------------------------------------------------------------
-- What's shown: the comparison's text, kept per scale and link until something changes it.
---------------------------------------------------------------------------
local results = {} -- [scale] = { [link] = { percent, text, color, ring and trinket lines } or false }
local guidLinks = {} -- tooltips' item links by GUID, emptied with the comparisons
U.generation = 0

local GREEN, RED, GREY = { 0.25, 1, 0.25 }, { 1, 0.4, 0.4 }, { 0.7, 0.7, 0.7 }
local NONE = false

-- A worn item's name in its quality's color, or nil while it hasn't loaded.
local function WornName(link)
    local name, _, quality = ItemInfo(link)
    if IsSecret(name) or not name then return nil end
    local color = ns.QualityColor(quality)
    return color and color.hex and color.hex .. name .. "|r" or name
end

local function Describe(percent, at)
    local where = at == "OH" and " (off hand)" or ""
    if percent == huge then return "Empty slot" .. where, GREEN end
    if percent == OVER_NOTHING then return "Upgrade" .. where, GREEN end
    if abs(percent) < 0.05 then return "No change" .. where, GREY end
    if percent > 0 then return format("+%.1f%%%s", percent, where), GREEN end
    return format("%.1f%%%s", percent, where), RED
end

function U:Result(scale, link)
    if IsSecret(link) or not link then return nil end
    local byLink = results[scale]
    if not byLink then byLink = {}; results[scale] = byLink end
    local result = byLink[link]
    if result == nil then
        local percent, at, each = Compare(Compile(scale), link)
        if percent then
            local text, color = Describe(percent, at)
            result = { percent, text, color }
            -- A ring or trinket: a line for each one worn, "Scale (Worn item)" and its change.
            if each then
                local a, b = WornName(each[1][1]), WornName(each[2][1])
                if a and b then
                    local textA, colorA = Describe(each[1][2])
                    local textB, colorB = Describe(each[2][2])
                    result[4] = { format("%s (%s)", scale.name, a), textA, colorA,
                        format("%s (%s)", scale.name, b), textB, colorB }
                end
            end
            byLink[link] = result
        elseif at ~= WAIT then
            byLink[link] = NONE -- nothing to compare with
            result = NONE
        end
        -- Still loading: worked out again next time.
    end
    return result or nil
end

-- Evaluates link against your currently worn gear for scale (or a custom { key, weights } table): what Walk returns.
function U:Evaluate(scale, link)
    if not scale or not link then return nil end
    return Walk(Compile(scale), link)
end

-- Something changed what items are worth: your gear, talents, level or scale.
function U:Changed()
    wipe(results)
    wipe(guidLinks)
    self.scaleList = nil
    self.generation = self.generation + 1
    ReadLive()
    self.talentScale = self:TalentScale()
    self:QueueRemark()
end

---------------------------------------------------------------------------
-- Item tooltips: a line per scale shown, on the game's tooltip and the one a clicked link opens.
---------------------------------------------------------------------------
local GetLinkByGUID = C_Item and C_Item.GetItemLinkByGUID

local function TooltipLink(data)
    local link = data.hyperlink
    if not IsSecret(link) and link then return link end
    local guid = data.guid
    if IsSecret(guid) or not guid or not GetLinkByGUID then return nil end
    link = guidLinks[guid]
    if not link then
        link = GetLinkByGUID(guid)
        guidLinks[guid] = link
    end
    return link
end

local LABEL = { 0.6, 0.6, 0.6 }
-- A scale's name is in its class's color. A scale's class and yours are never hidden, so this runs on every tooltip
-- redraw without asking.
local function NameColor(scale)
    local c = RAID_CLASS_COLORS[scale.class or Class()]
    if c then return c.r, c.g, c.b end
    return LABEL[1], LABEL[2], LABEL[3]
end

local equips = {} -- where each item ID goes (false: not gear)
local function AddLine(tip, scale, link)
    local result = U:Result(scale, link)
    if not result then return end
    local r, g, b = NameColor(scale)
    local each = result[4]
    if each then
        local color = each[3]
        tip:AddDoubleLine(each[1], each[2], r, g, b, color[1], color[2], color[3])
        color = each[6]
        tip:AddDoubleLine(each[4], each[5], r, g, b, color[1], color[2], color[3])
        return
    end
    local color = result[3]
    tip:AddDoubleLine(scale.name, result[2], r, g, b, color[1], color[2], color[3])
end

local function OnTooltip(tip, data)
    if (tip ~= GameTooltip and tip ~= ItemRefTooltip) or not data or not U:IsEnabled() then return end
    local p = U.db.profile
    if not p.tooltip then return end
    local id = data.id
    if IsSecret(id) or type(id) ~= "number" then return end
    local slot = equips[id]
    if slot == nil then
        local _, _, _, equip = ItemInfoInstant(id)
        slot = SLOTS[equip] or false
        equips[id] = slot
    end
    if not slot then return end
    local link = TooltipLink(data)
    if not link then return end
    if p.allScales then
        -- The list is kept until a scale is added or deleted, or what items are worth changes (see U:Changed): a
        -- tooltip is redrawn five times a second.
        local scales = U.scaleList
        if not scales then
            scales = U:Scales()
            U.scaleList = scales
        end
        for i = 1, #scales do AddLine(tip, scales[i], link) end
    else
        AddLine(tip, U:Active(), link)
    end
end

---------------------------------------------------------------------------
-- Arrows: on upgrades in your bags and the best quest reward to pick, at the icon's bottom right (Appearance
-- Collector's mark sits top right). EllesmereUI Bags draws its own bags: they get the arrow through its overlay API.
---------------------------------------------------------------------------
local arrows, arrowLinks = {}, {}
local ARROW_ATLAS = "bags-greenarrow"

local function Arrow(owner, parent)
    local arrow = arrows[owner]
    if arrow then return arrow end
    arrow = (parent or owner):CreateTexture(nil, "OVERLAY", nil, 4)
    if ns.HasAtlas(ARROW_ATLAS) then
        arrow:SetAtlas(ARROW_ATLAS)
    else
        arrow:SetTexture("Interface\\Buttons\\UI-MicroStream-Green")
        arrow:SetTexCoord(0, 1, 1, 0) -- the stream art points down: turned up
    end
    arrow:SetSize(14, 14)
    arrow:SetPoint("BOTTOMRIGHT", owner, "BOTTOMRIGHT", -1, 1)
    arrows[owner] = arrow
    return arrow
end

local function SetArrow(owner, on, parent)
    local arrow = arrows[owner]
    if on then
        arrow = arrow or Arrow(owner, parent)
        if not arrow:IsShown() then arrow:Show() end
    elseif arrow and arrow:IsShown() then
        arrow:Hide()
    end
end

function U:IsUpgrade(link)
    local result = link and self:Result(self:Active(), link)
    return result and result[1] >= max(self.db.profile.markFrom, 0.05) or false
end

local bags = {} -- the game's bag frames, hooked (see U:Hook)

local function MarkBag(frame)
    if U.db.profile.bags then
        for button, link in pairs(ns.SlotLinks(frame, U)) do
            link = link or nil
            arrowLinks[button] = link
            SetArrow(button, link and U:IsUpgrade(link))
        end
        return
    end
    for _, button in frame:EnumerateValidItems() do
        arrowLinks[button] = nil
        SetArrow(button, nil)
    end
end

-- EllesmereUI Bags paints each slot through this while the tweak is on; arrows go on its overlay above the icon.
local ELLESMERE = "HastesSuperTweaksGearUpgrades"
local ellesmere = {} -- its slot buttons painted so far, and the overlay each one's arrow is on
local function PaintEllesmere(button, data)
    local link = U.db.profile.bags and data and data.itemLink or nil
    if not ellesmere[button] then ellesmere[button] = button._textOverlay or button end
    arrowLinks[button] = link
    SetArrow(button, link and U:IsUpgrade(link), ellesmere[button])
end

local function Ellesmere(on)
    local api = _G.EUI_Bags
    if not (api and api.RegisterItemOverlayIcon and api.UnregisterItemOverlayIcon) then return end
    if on then api.RegisterItemOverlayIcon(ELLESMERE, PaintEllesmere)
    else api.UnregisterItemOverlayIcon(ELLESMERE) end
end

-- Quest rewards: the choice that's the biggest upgrade, when one is.
local questButtons = {}
-- An empty slot and gear with no weighted stats have no meaningful percent. An unweighted
-- reward can still qualify with Unweighted Items on; it loses to any positive gain.
local function QuestGain(scale, link)
    local _, _, gain = U:Evaluate(scale, link)
    return gain or 0
end

function U:MarkQuest()
    for button in pairs(questButtons) do SetArrow(button, false) end
    local frame = QuestInfoFrame
    local rewards = frame and (frame.rewardsFrame or QuestInfoRewardsFrame)
    if not (self:IsEnabled() and self.db.profile.quests and rewards and rewards:IsShown()) then return end
    local scale, best = self:Active(), 0
    local bestButton, bestLink, bestGain
    for _, button in ipairs(rewards.RewardButtons or {}) do
        if button:IsShown() and button.type == "choice" and button.objectType == "item" then
            questButtons[button] = true
            local index = button:GetID()
            local link
            if frame.questLog then link = GetQuestLogItemLink and GetQuestLogItemLink("choice", index)
            else link = GetQuestItemLink("choice", index) end
            local result = self:Result(scale, link)
            local percent = result and result[1]
            if percent and percent >= OVER_NOTHING and best >= OVER_NOTHING then
                bestGain = bestGain or QuestGain(scale, bestLink)
                local gain = QuestGain(scale, link)
                if gain > bestGain then bestGain, bestButton = gain, button end
            elseif percent and percent > best then
                best, bestButton, bestLink = percent, button, link
            end
        end
    end
    if bestButton and best >= max(self.db.profile.markFrom, 0.05) then SetArrow(bestButton, true) end
end

function U:Remark()
    if not self:IsEnabled() then return end
    for frame in pairs(bags) do
        if frame:IsShown() then MarkBag(frame) end
    end
    -- EllesmereUI Bags' slots, with the items they had when last painted.
    for button in pairs(ellesmere) do
        local link = self.db.profile.bags and arrowLinks[button] or nil
        SetArrow(button, link and button:IsVisible() and self:IsUpgrade(link), ellesmere[button])
    end
    self:MarkQuest()
end

function U:QueueRemark()
    if self.queued then return end
    self.queued = true
    C_Timer.After(0, self.Flush)
end
function U.Flush()
    U.queued = nil
    if U:IsEnabled() then U:Remark() end
end

local function HideArrows()
    for _, arrow in pairs(arrows) do arrow:Hide() end
    wipe(arrowLinks)
end

-- Hooked once, the first time this tweak is on; each hook checks it's on.
function U:Hook()
    if self.hooked then return end
    self.hooked = true
    bags = ns.HookBags(self, MarkBag)
    if QuestInfo_Display then hooksecurefunc("QuestInfo_Display", function() if U:IsEnabled() then U:MarkQuest() end end) end
    if QuestInfo_ShowRewards then
        hooksecurefunc("QuestInfo_ShowRewards", function() if U:IsEnabled() then U:MarkQuest() end end)
    end
    if TooltipDataProcessor and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, OnTooltip)
    end
end

-- Item details arriving: listened to only while an item waits for them. They arrive for every item anyone asks about
-- (other addons ask for hundreds): only those waited for here (awaiting, by item ID) matter.
local awaiting = {}
function U:Wait(link)
    local id = tonumber(match(link, "item:(%d+)"))
    if not id or awaiting[id] or not self.events then return end
    if next(awaiting) == nil then self.events:RegisterEvent("GET_ITEM_INFO_RECEIVED") end
    awaiting[id] = true
end

local CHANGES = { "PLAYER_EQUIPMENT_CHANGED", "PLAYER_LEVEL_UP", "TRAIT_CONFIG_UPDATED", "PLAYER_TALENT_UPDATE",
    "CHARACTER_POINTS_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED" }
ns.Listen(U, CHANGES, function(self, event, id, success)
    if event == "GET_ITEM_INFO_RECEIVED" then
        if not awaiting[id] then return end
        awaiting[id] = nil
        if next(awaiting) == nil then self.events:UnregisterEvent("GET_ITEM_INFO_RECEIVED") end
        -- Comparisons that waited on it are worked out again (they weren't kept). An item the game can't load would
        -- be asked for again by the slot it's in, over and over.
        if success ~= false then self:QueueRemark() end
        return
    end
    -- Several come together (a gear set, a talent reset): once, a frame later.
    if self.changing then return end
    self.changing = true
    C_Timer.After(0, function()
        self.changing = nil
        if self:IsEnabled() then self:Changed() end
    end)
end)
function U:OnListen()
    self:Hook()
    Ellesmere(true)
    self:Changed()
end
function U:OnUnlisten()
    wipe(awaiting)
    Ellesmere(false)
    HideArrows()
end

---------------------------------------------------------------------------
-- Scale strings to copy and paste.
---------------------------------------------------------------------------
local function Round(n) return (format("%.3f", n):gsub("0+$", ""):gsub("%.$", "")) end

-- A scale string: ( Gear Upgrades: v1: "Name": Class=Warrior, Strength=2.2, MeleeHitCap=8/4.16/2.59, Units=Rating ).
-- Other tools' strings of the same shape read the first band of a cap as the stat's weight.
local CLASS_NAMES = { WARRIOR = "Warrior", PALADIN = "Paladin", HUNTER = "Hunter", ROGUE = "Rogue", PRIEST = "Priest",
    SHAMAN = "Shaman", MAGE = "Mage", WARLOCK = "Warlock", DRUID = "Druid" }
function U.ScaleTag(scale)
    local parts, w = { "Class=" .. (CLASS_NAMES[scale.class or Class()] or "") }, scale.weights
    for _, stat in ipairs(STAT_ORDER) do
        local value = w[stat]
        -- A capped stat also gets its first band, for tools that don't read caps.
        if value == nil then
            for _, kind in ipairs(CAP_ORDER) do
                if CAPS[kind].stat == stat and w[kind] and value == nil then value = w[kind][2] end
            end
        end
        if type(value) == "number" then parts[#parts + 1] = stat .. "=" .. Round(value) end
    end
    for _, kind in ipairs(CAP_ORDER) do
        local bands = w[kind]
        if bands then
            local text = {}
            for i, n in ipairs(bands) do text[i] = Round(n) end
            parts[#parts + 1] = kind .. "=" .. table.concat(text, "/")
        end
    end
    parts[#parts + 1] = "Units=Rating"
    return format("( Gear Upgrades: v1: \"%s\": %s )", scale.name, table.concat(parts, ", "))
end

-- Other tools' names for stats this tweak counts another way.
local ALIASES = { OneHandDps = "MeleeDps", TwoHandDps = "MainHandDps", Dps = "MeleeDps" }

-- Reads a scale string. perPercent: its rating stats are per 1% (strings without Units=Rating). Returns name, class,
-- weights; or nil and what's wrong.
function U.ParseTag(text, perPercent)
    local name, body = match(text or "", "^%s*%(%s*[^:]+:%s*v%d+%s*:%s*\"([^\"]+)\"%s*:%s*(.-)%s*%)%s*$")
    if not name then return nil, "Can't read that scale. Copy the whole line, brackets included." end
    local weights, class, ours, minDamage, maxDamage = {}, nil, false, 0, 0
    for pair in body:gmatch("[^,]+") do
        local key, value = match(pair, "^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if key == "Class" then
            class = value:upper()
        elseif key == "Units" then
            ours = value == "Rating"
        elseif key and CAPS[key] then
            local list = {}
            for n in value:gmatch("[^/]+") do list[#list + 1] = tonumber(n) end
            if #list >= 3 and #list % 2 == 1 then weights[key] = list end
        elseif key then
            local number = tonumber(value)
            key = ALIASES[key] or key
            if number and key == "MeleeMinDamage" then minDamage = number
            elseif number and key == "MeleeMaxDamage" then maxDamage = number
            elseif number and STAT_NAMES[key] then weights[key] = (weights[key] or 0) + number end
        end
    end
    if minDamage + maxDamage > 0 then weights.MainHandDamage = minDamage + maxDamage end
    if perPercent and not ours then
        for stat, per in pairs(PER_PERCENT) do
            if weights[stat] then weights[stat] = weights[stat] / per end
        end
    end
    if not next(weights) then return nil, "That scale has no stats this tweak counts." end
    return name, class, weights
end

-- A new scale of yours, named after name (numbered when that's taken). Returns its key.
function U:AddScale(name, weights, class)
    local scales, key, n = self.db.global.scales, name, 1
    while scales[key] or self:ScaleByKey(key) do n = n + 1; key = name .. " " .. n end
    scales[key] = { key = key, name = key, class = class or Class(), weights = weights, custom = true }
    self.scaleList = nil
    return key
end

---------------------------------------------------------------------------
-- /hst upgrade <item link>: what the tweak reads from an item and what each of your scales makes of it.
---------------------------------------------------------------------------
-- A stat's name, with what it's for when it's for only some attacks: "Crit (melee and ranged)".
local FOR = { Melee = "melee", Ranged = "ranged", Spell = "spells", Attack = "melee and ranged" }
local function StatName(stat)
    if STAT_NAMES[stat] then return STAT_NAMES[stat] end
    local plainStat, domain = match(stat, "^(%a-Rating)(%u%a+)$")
    if plainStat and STAT_NAMES[plainStat] and FOR[domain] then
        return STAT_NAMES[plainStat] .. " (" .. FOR[domain] .. ")"
    end
    return stat
end

HST.commands.upgrade = function(text)
    local link = match(text or "", "|H(item:[^|]+)|h") or select(2, GameTooltip:GetItem())
    if not link then return HST:Print("Shift-click an item into /hst upgrade, or point at one.") end
    local stats = U.Stats(link)
    if not stats then return HST:Print("That item is still loading. Try again.") end
    local parts = {}
    for stat, amount in pairs(stats) do
        if type(amount) == "number" then parts[#parts + 1] = StatName(stat) .. " " .. Round(amount) end
    end
    table.sort(parts)
    HST:Print(link .. ": " .. (#parts > 0 and table.concat(parts, ", ") or "no stats") .. (stats.unusable and ", can't be used" or ""))
    if stats.fx then HST:Print("Not counted: " .. gsub(stats.fx, "\n", "; ")) end
    for _, scale in ipairs(U:Scales()) do
        local result = U:IsEnabled() and U:Result(scale, link)
        if result then HST:Print(scale.name .. ": " .. result[2]) end
    end
end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------
local SOURCES = {
    MOB = "Mobalytics' guide by <Progress> Ahlaundoh.",
    MS = "MythicSim's simulations for WoW Forever.",
    SU = "Sixty Upgrades' Fury stat weights for WoW Forever.",
    HJ = "HawsJon's scale for WoW Forever. No guide gives numbers for it yet.",
}

ns.Configure(U, { tooltip = true, allScales = false, bags = true, quests = true, markFrom = 1,
    statless = false },
    function(m) return m:BuildOptions() end, "Changed")
U.defaults.char = { scale = "AUTO" }
U.defaults.global = { scales = {} }

-- The Export and Import popups, defined the first time they're needed. data.import(text) adds the pasted weights, or
-- says why it can't and keeps the popup open.
local function Dialogs()
    if StaticPopupDialogs.HASTES_SUPER_TWEAKS_WEIGHTS_EXPORT then return end
    ns.CopyPopup("HASTES_SUPER_TWEAKS_WEIGHTS_EXPORT", "Stat weights of \"%s\"\n\nPress Ctrl+C to copy them.")
    ns.PastePopup("HASTES_SUPER_TWEAKS_WEIGHTS_IMPORT", "Paste stat weights:",
        function(typed, data) return data.import(typed) end)
    -- Weights from elsewhere don't say what their hit, crit, haste and expertise are per: the player picks.
    StaticPopupDialogs.HASTES_SUPER_TWEAKS_WEIGHTS_UNITS = {
        text = "Are its hit, crit, haste and expertise weights per rating point or per 1%%?",
        button1 = "Per rating point", button2 = "Per 1%",
        OnAccept = function(_, data) data.add(false) end,
        OnCancel = function(_, data, reason) if reason == "clicked" then data.add(true) end end,
        noCancelOnEscape = true, timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
end

function U:BuildOptions()
    local function remark() if self:IsEnabled() then self:Changed() end end
    local profile, option = ns.OptionsFor(self, remark)
    local function char() return self.db.char end
    local function picked() return self:Active() end
    local function isCustom() return picked().custom == true end

    local function scaleSelect(order)
        return ns.Option(char, "select", "scale", "Scale", order, {
            values = function()
                local values = { AUTO = "From your talents (" .. self:TalentScale().name .. ")" }
                for _, scale in ipairs(self:Scales()) do values[scale.key] = scale.name end
                return values
            end,
            sorting = function()
                local order = { "AUTO" }
                for _, scale in ipairs(self:Scales()) do order[#order + 1] = scale.key end
                return order
            end,
            desc = function()
                local scale = picked()
                return scale.custom and "Your own scale." or SOURCES[scale.source]
            end,
        }, remark)
    end

    -- The scale to change: yours, or from the first change to a built-in one, your own copy of it.
    local function writable()
        local scale = picked()
        if scale.custom then return scale end
        local weights = {}
        for stat, value in pairs(scale.weights) do
            if type(value) == "table" then
                local copy = {}
                for i, n in ipairs(value) do copy[i] = n end
                value = copy
            end
            weights[stat] = value
        end
        char().scale = self:AddScale(scale.name .. " (yours)", weights)
        return self:ScaleByKey(char().scale)
    end
    local function changed(scale) compiled[scale] = nil; remark() end
    local function number(_, text)
        text = strtrim(text or "")
        if text == "" or tonumber(text) then return true end
        return "Type a number, or clear it to remove the stat."
    end
    local function weightInput(order, name, desc, hidden, get, set)
        return { type = "input", order = order, name = name, desc = desc, hidden = hidden, validate = number,
            get = function() local n = get(); return n and Round(n) or "" end,
            set = function(_, text) local scale = writable(); set(scale, tonumber(strtrim(text or ""))); changed(scale) end }
    end

    local function add(text, perPercent)
        local name, class, weights = self.ParseTag(text, perPercent)
        if not name then return end
        char().scale = self:AddScale(name, weights, class)
        remark()
        HST:RefreshSettings()
        HST:Print("Added " .. char().scale .. ".")
    end
    local function import(text)
        local name, problem = self.ParseTag(text)
        if not name then HST:Print(problem); return false end
        if text:find("Units=Rating", 1, true) then
            add(text, false)
        else
            StaticPopup_Show("HASTES_SUPER_TWEAKS_WEIGHTS_UNITS", nil, nil,
                { add = function(perPercent) add(text, perPercent) end })
        end
        return true
    end

    local weightArgs = {
        scale = scaleSelect(1),
        import = { type = "execute", order = 3, name = "Import", desc = "Add stat weights someone copied for you.",
            func = function()
                Dialogs()
                StaticPopup_Show("HASTES_SUPER_TWEAKS_WEIGHTS_IMPORT", nil, nil, { import = import })
            end },
        export = { type = "execute", order = 4, name = "Export",
            func = function()
                Dialogs()
                StaticPopup_Show("HASTES_SUPER_TWEAKS_WEIGHTS_EXPORT", picked().name, nil, self.ScaleTag(picked()))
            end },
        help = { type = "description", order = 2, name = function()
            if isCustom() then return "Clear a weight to remove it." end
            return "Clear a weight to remove it. Changing " .. picked().name .. " makes your own copy, "
                .. picked().name .. " (yours)."
        end },
    }
    -- A capped stat: its cap, its weight below it (twice, when it has a second cap), and its weight past it.
    for i, kind in ipairs(CAP_ORDER) do
        local cap = CAPS[kind]
        local unit = cap.unit == "%" and " (%)" or ""
        local function bands() return picked().weights[kind] end
        for j = 1, 2 do
            local at = j * 2 - 1
            local function hidden() local b = bands(); return not b or #b < at + 2 end
            local capLabel = j == 1 and "Cap" or "Cap 2"
            weightArgs[kind .. j] = weightInput(i * 10 + j * 2 - 1, cap.name .. " " .. capLabel .. unit,
                j == 1 and "Clear it to remove the cap." or "Second cap threshold. Clear it to remove.", hidden,
                function() local b = bands(); return b and b[at] end,
                function(scale, n)
                    local b = scale.weights[kind]
                    if n then b[at] = n
                    elseif j == 1 then scale.weights[kind] = nil
                    else table.remove(b, at); table.remove(b, at) end
                end)
            weightArgs[kind .. j .. "Below"] = weightInput(i * 10 + j * 2,
                cap.name .. (j == 1 and " (< Cap)" or " (< Cap 2)"),
                j == 1 and ("Weight per rating point under the " .. cap.name:lower() .. " cap.")
                    or ("Weight per rating point under the second " .. cap.name:lower() .. " cap."),
                hidden,
                function() local b = bands(); return b and b[at + 1] end,
                function(scale, n) scale.weights[kind][at + 1] = n or 0 end)
        end
        weightArgs[kind .. "Past"] = weightInput(i * 10 + 5, function()
                local b = bands()
                return cap.name .. (b and #b >= 5 and " (> Cap 2)" or " (> Cap)")
            end, "Weight per rating point past the cap.", function() return not bands() end,
            function() local b = bands(); return b and b[#b] end,
            function(scale, n) local b = scale.weights[kind]; b[#b] = n or 0 end)
    end
    for i, stat in ipairs(STAT_ORDER) do
        local per = PER_PERCENT[stat]
        weightArgs[stat] = weightInput(100 + i, STAT_NAMES[stat],
            per and format("Per rating point: %d make 1%%.", per) or nil,
            function() return type(picked().weights[stat]) ~= "number" end,
            function() return picked().weights[stat] end,
            function(scale, n) scale.weights[stat] = n end)
    end
    local CAP_AT = { MeleeHitCap = 8, RangedHitCap = 8, SpellHitCap = 16, ExpertiseCap = 6.5, DefenseCap = 440 }
    weightArgs.add = { type = "select", order = 200, name = "Add Stat",
        values = function()
            local w, values = picked().weights, {}
            for _, stat in ipairs(STAT_ORDER) do if w[stat] == nil then values[stat] = STAT_NAMES[stat] end end
            for _, kind in ipairs(CAP_ORDER) do if not w[kind] then values[kind] = CAPS[kind].name .. " with a cap" end end
            return values
        end,
        sorting = function()
            local w, order = picked().weights, {}
            for _, stat in ipairs(STAT_ORDER) do if w[stat] == nil then order[#order + 1] = stat end end
            for _, kind in ipairs(CAP_ORDER) do if not w[kind] then order[#order + 1] = kind end end
            return order
        end,
        get = function() return nil end,
        set = function(_, key)
            local scale = writable()
            scale.weights[key] = CAPS[key] and { CAP_AT[key], 1, 0 } or 1
            changed(scale)
        end }
    weightArgs.delete = { type = "execute", order = 201, name = "Delete Scale",
        hidden = function() return not isCustom() end,
        confirm = function() return "Delete " .. picked().name .. "?" end,
        func = function()
            local scale = picked()
            self.db.global.scales[scale.key] = nil
            self.scaleList = nil
            compiled[scale] = nil
            char().scale = "AUTO"
            remark()
        end }

    return { name = self.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            weights = ns.Section("Stat Weights", 1, {
                scale = scaleSelect(1),
                allScales = option("toggle", "allScales", "All Scales in Tooltip", 2,
                    { desc = "Show every scale for your class on item tooltips, not just the active one.",
                        disabled = function() return not profile().tooltip end }),
            }),
            show = ns.Section("Show", 2, {
                tooltip = option("toggle", "tooltip", "Item Tooltips", 1,
                    { desc = "Show the upgrade percentage on item tooltips." }),
                bags = option("toggle", "bags", "Bag Upgrade Arrows", 2,
                    { desc = "Show upgrade arrows on better gear in the game's bags. Bag addons that replace them draw their own." }),
                quests = option("toggle", "quests", "Quest Reward Arrow", 3,
                    { desc = "On the reward that's the biggest upgrade." }),
                markFrom = option("range", "markFrom", "Min Upgrade (%)", 4,
                    { min = 0, max = 20, step = 0.5,
                        desc = "For the arrows only, not the percentage on tooltips.",
                        disabled = function() local p = profile(); return not (p.bags or p.quests) end }),
                statless = option("toggle", "statless", "Unweighted Items", 5,
                    { desc = "Compare items that have none of your weighted stats, such as Carrot on a Stick or a fishing pole." }),
            }),
        } },
        scales = { type = "group", name = "Stat Weights", order = 2, args = {
            edit = ns.Section("Settings", 1, weightArgs),
        } },
    } }
end

---------------------------------------------------------------------------
-- Settings preview: an item's tooltip with its line, and a bag with an upgrade marked.
---------------------------------------------------------------------------
local BAG = { "INV_Chest_Plate06", "INV_Misc_Food_14", "INV_Sword_04", "INV_Potion_51", "INV_Helmet_03", "INV_Boots_05" }
local UPGRADES = { [1] = true, [3] = true }
function U.info.preview(frame)
    local W = ns.Widgets
    local v = frame.hstUpgrades
    if not v then
        v = { texts = {} }
        frame.hstUpgrades = v
        v.tip = W.Panel(frame, 190, 76)
        local lines = {
            { "Lionheart Breastplate", { 0.12, 1, 0 } }, { "+12 Strength" }, { "+9 Agility" },
            { "Equip: Improves your chance to hit by 1%.", { 0.12, 1, 0 } },
        }
        local y = -7
        for _, line in ipairs(lines) do
            local text = W.Text(v.tip, "GameFontHighlightSmall", line[2], "LEFT")
            text:SetPoint("TOPLEFT", 8, y)
            text:SetText(line[1])
            v.texts[#v.texts + 1] = text
            y = y - 13
        end
        v.label = W.Text(v.tip, "GameFontHighlightSmall", LABEL, "LEFT")
        v.label:SetPoint("TOPLEFT", 8, y)
        local change = W.Text(v.tip, "GameFontHighlightSmall", GREEN, "RIGHT")
        change:SetPoint("TOPRIGHT", -8, y)
        change:SetText("+6.4%")
        v.change = change
        v.bag = CreateFrame("Frame", nil, frame)
        v.bag:SetSize(#BAG * 25 - 3, 22)
        for i, icon in ipairs(BAG) do
            local slot = W.Slot(v.bag, "Interface\\Icons\\" .. icon, 22)
            slot:SetPoint("TOPLEFT", (i - 1) * 25, 0)
            if UPGRADES[i] then
                local arrow = slot:CreateTexture(nil, "OVERLAY", nil, 4)
                if ns.HasAtlas(ARROW_ATLAS) then
                    arrow:SetAtlas(ARROW_ATLAS)
                else
                    arrow:SetTexture("Interface\\Buttons\\UI-MicroStream-Green")
                    arrow:SetTexCoord(0, 1, 1, 0)
                end
                arrow:SetSize(11, 11)
                arrow:SetPoint("BOTTOMRIGHT", -1, 1)
            end
        end
    end
    local p = U.db.profile
    local scale = U:Active()
    v.label:SetText(scale and scale.name or "Fury")
    if scale then v.label:SetTextColor(NameColor(scale)) end
    -- The tooltip is as wide as its longest line, as the game's are.
    local wide = v.label:GetStringWidth() + 12 + v.change:GetStringWidth()
    for _, text in ipairs(v.texts) do wide = math.max(wide, text:GetStringWidth()) end
    v.tip:SetWidth(math.min(math.ceil(wide) + 16, W.PREVIEW_WIDTH - 4))
    v.tip:SetShown(p.tooltip)
    v.bag:SetShown(p.bags)
    if p.tooltip and p.bags then W.Column(frame, { v.tip, 10, v.bag })
    elseif p.tooltip then W.Column(frame, { v.tip })
    elseif p.bags then W.Column(frame, { v.bag }) end
end
