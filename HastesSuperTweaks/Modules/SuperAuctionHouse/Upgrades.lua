-- The Upgrades tab: a quick, budget-capped scan of the auction house for gear upgrades, scored with Gear Upgrades' stat
-- weights, and a Buy Next cart that buys them one click at a time. It was the AH Upgrades tweak.
-- With the "Upgrades tab" setting off it costs nothing: the tab is hidden, and the auction house events it hears
-- through Net return at once.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local S = ns.SuperAuctionHouse
local U = {}
S.Upgrades = U

local IsSecret = ns.IsSecret
local W = ns.Widgets
local K = S.Kit
local P

local AH = C_AuctionHouse
local N = S.Net
local floor, max, min, abs, huge = math.floor, math.max, math.min, math.abs, math.huge
local format, tonumber, tostring = string.format, tonumber, tostring
-- The highest level a character can reach: raid weights are for it, leveling weights for the levels under it.
local CAP = GetMaxPlayerLevel()

local defaults = S.defaults.profile
defaults.upgrades = false              -- the tab, and everything it does at the auction house
defaults.upgradesMaxPrice = 50000      -- 5g max per item (0 = no per-item cap)
defaults.upgradesTotalBudget = 250000  -- 25g total cart budget (0 = no total cap)
defaults.upgradesLevelRange = 12       -- scan [playerLevel - levelRange, playerLevel] (0 = 1..playerLevel)
defaults.upgradesMinQuality = 2        -- Uncommon+
defaults.upgradesMinGain = 5           -- minimum % upgrade (empty slots always included)
defaults.upgradesRichMode = false      -- false: best EP per gold; true: biggest EP upgrade within the max price
defaults.upgradesWeightMode = "auto"   -- "auto" (Leveling under the level cap, Raid at it), "leveling", or "raid"
defaults.upgradesBestArmor = true      -- fighters only see their highest wearable armor type
defaults.upgradesAutoOpen = false      -- open the tab whenever the auction house opens
defaults.upgradesAutoScan = false      -- start scanning as soon as the tab opens at the auction house
defaults.upgradesHideAtCap = false     -- no tab on a character at the level cap

-- AH Upgrades was its own tweak: its on/off and every profile's settings come here. Players who had it on with Super
-- Auction House off keep the game's auction house window, tooltips and chat as they were.
ns.Retire("AuctionUpgrades", {
    into = "SuperAuctionHouse", enabledByDefault = false,
    defaults = { maxPrice = 50000, totalBudget = 250000, levelRange = 12, minQuality = 2, minGain = 5,
        richMode = false, weightMode = "auto", bestArmor = true, autoOpen = false, autoScan = false },
    adopt = function(read, write, wasOn, _, hostWasOn)
        if wasOn then write.upgrades = true end
        for _, key in ipairs({ "maxPrice", "totalBudget", "levelRange", "minQuality", "minGain", "richMode",
            "weightMode", "bestArmor", "autoOpen", "autoScan" }) do
            local newKey = "upgrades" .. key:sub(1, 1):upper() .. key:sub(2)
            local value = read(key)
            if value ~= defaults[newKey] then write[newKey] = value end
        end
        if wasOn and not hostWasOn then
            write.openOn = "game"
            write.tipAuction, write.tipMaterials, write.tipSaleRate = false, false, false
            write.alertSay, write.alertSound, write.alertLogin = false, false, false
            write.mailButtons, write.listAlerts, write.vendorChat, write.watchChat = false, false, false, false
        end
    end,
})

-- Set when this character levels to the cap, before UnitLevel may say so.
local reachedCap = false

-- Whether this character has the tab: the setting on, and not hidden for being at the level cap.
function U.Shown()
    local profile = S.db.profile
    return profile.upgrades and not (profile.upgradesHideAtCap and (reachedCap or UnitLevel("player") >= CAP))
end

local function On() return S.db ~= nil and S:IsEnabled() and S.info.unavailable == nil and U.Shown() end
U.On = On

-- Whether a two-hander fills both hands now: it is taken off once for a main-hand/off-hand pair, not twice.
local function WearingTwoHand()
    local link = GetInventoryItemLink("player", 16)
    if IsSecret(link) or not link then return false end
    local _, _, _, equip = C_Item.GetItemInfoInstant(link)
    return equip == "INVTYPE_2HWEAPON"
end

-- A gain as it reads on a row. Half of a weapon pair can be a loss on its own, so the sign is never assumed.
local function GainText(delta)
    local sign = delta < 0 and "-" or "+"
    local size = delta < 0 and -delta or delta
    return size >= 100 and format("%s%.0f EP", sign, size) or format("%s%.1f EP", sign, size)
end

-- Parses "50s", "2g 50s", "1.5g", or a bare gold number ("5") into copper; 0 means no cap.
local function ParseMoney(text)
    text = ns.Trim(tostring(text or "")):lower():gsub("%s+", "")
    if text == "" or text == "0" then return 0 end
    local plain = tonumber(text)
    if plain then return max(0, floor(plain * 10000 + 0.5)) end
    local total = 0
    for amount, unit in text:gmatch("([%d%.]+)([gsc])") do
        local n = tonumber(amount)
        if not n then return nil end
        total = total + n * (unit == "g" and 10000 or unit == "s" and 100 or 1)
    end
    if text:gsub("[%d%.]+[gsc]", "") ~= "" then return nil end
    return max(0, floor(total + 0.5))
end

-- Copper as the settings box shows it: "1g50s", "0" for no cap.
local function MoneyInputText(copper)
    copper = floor((copper or 0) + 0.5)
    if copper <= 0 then return "0" end
    local g, s, c = floor(copper / 10000), floor(copper % 10000 / 100), copper % 100
    return (g > 0 and (g .. "g") or "") .. (s > 0 and (s .. "s") or "") .. (c > 0 and (c .. "c") or "")
end

local QUALITY_VALUES = { [0] = "All (Poor+)", [1] = "Common+", [2] = "Uncommon+", [3] = "Rare+", [4] = "Epic" }
local QUALITY_ORDER = { 0, 1, 2, 3, 4 }
local RAID_NAME = "Raid (" .. CAP .. ")"
local WEIGHT_VALUES = { auto = "Auto", leveling = "Leveling", raid = RAID_NAME }
local WEIGHT_ORDER = { "auto", "leveling", "raid" }

---------------------------------------------------------------------------
-- Slot metadata & armor rules
---------------------------------------------------------------------------
local SLOT_INFO = {
    [1]  = { key = "HEAD",     name = "Head",      order = 1 },
    [2]  = { key = "NECK",     name = "Neck",      order = 2 },
    [3]  = { key = "SHOULDER", name = "Shoulder",  order = 3 },
    [15] = { key = "BACK",     name = "Back",      order = 4 },
    [5]  = { key = "CHEST",    name = "Chest",     order = 5 },
    [9]  = { key = "WRIST",    name = "Wrist",     order = 6 },
    [10] = { key = "HANDS",    name = "Hands",     order = 7 },
    [6]  = { key = "WAIST",    name = "Waist",     order = 8 },
    [7]  = { key = "LEGS",     name = "Legs",      order = 9 },
    [8]  = { key = "FEET",     name = "Feet",      order = 10 },
    RING1    = { key = "RING1",    name = "Ring 1",    order = 11 },
    RING2    = { key = "RING2",    name = "Ring 2",    order = 12 },
    TRINKET1 = { key = "TRINKET1", name = "Trinket 1", order = 13 },
    TRINKET2 = { key = "TRINKET2", name = "Trinket 2", order = 14 },
    MH       = { key = "MH",       name = "Main Hand", order = 15 },
    OH       = { key = "OH",       name = "Off Hand",  order = 16 },
    RANGED   = { key = "RANGED",   name = "Ranged",    order = 17 },
}

-- Armor subclasses (Enum.ItemArmorSubclass): 1=Cloth, 2=Leather, 3=Mail, 4=Plate.
-- Returns the required armor subclass for fighters when bestArmor is on, or nil for casters/healers/non-armor slots.
local ARMOR_SLOTS = { [1] = true, [3] = true, [5] = true, [6] = true, [7] = true, [8] = true, [9] = true, [10] = true }
local function BestArmorSubclass(class, level, scale)
    -- A scale that wants spell damage or healing more than it wants Strength and Agility is a caster's or a
    -- healer's. Every Paladin and Shaman scale names some spell damage, so a bare "more than nought" would let
    -- those two classes out of the armour rule the setting is mostly written for.
    local w = scale and scale.weights
    local magic = (w and (w.SpellDamage or 0) or 0) + (w and (w.Healing or 0) or 0)
    local physical = (w and (w.Strength or 0) or 0) + (w and (w.Agility or 0) or 0)
    if magic > physical then return nil end
    if class == "WARRIOR" or class == "PALADIN" then return level >= 40 and 4 or 3 end
    if class == "HUNTER" or class == "SHAMAN" then return level >= 40 and 3 or 2 end
    if class == "ROGUE" or class == "DRUID" then return 2 end
    return nil
end

local function PlayerClass()
    return select(2, UnitClass("player")) or "WARRIOR"
end

local function KeyString(itemKey)
    return (itemKey.itemID or 0) .. ":" .. (itemKey.itemLevel or 0) .. ":" .. (itemKey.itemSuffix or 0)
end

-- Builds a hyperlink from an AH itemKey so GearUpgrades can read exact tooltip stats (including "of the ..." suffixes).
local function ItemLinkFromKey(itemKey)
    if not itemKey or not itemKey.itemID then return nil end
    local suffix = itemKey.itemSuffix or 0
    local raw = suffix ~= 0 and format("item:%d:0:0:0:0:0:%d", itemKey.itemID, suffix) or ("item:" .. itemKey.itemID)
    local _, link = C_Item.GetItemInfo(raw)
    return link or raw
end

---------------------------------------------------------------------------
-- State
---------------------------------------------------------------------------
local ahOpen = false    -- at an auction house with the tab on
local scan = nil        -- active scan state while querying AH
local rawItems = {}     -- [keyStr] = { itemKey, minPrice, totalQuantity, link, name, quality, icon, ilvl }
local rawCount = 0
local lastScanAt = nil
local upgrades = {}     -- ordered list of picked slot rows for the UI
local activeScaleKey = nil -- nil = follow GearUpgrades:Active()
local buyState = nil    -- active prefetch / purchase state
-- What this visit to the auction house has already cost, so the total budget counts what you bought and not only
-- what the cart planned to spend. A new visit starts it again.
local spentGold = 0
local lastStatus        -- what the scan or the last purchase is doing, for the bar along the bottom
local ui                -- the tab's parts, once built
local Sync              -- at an open auction house the tab hasn't heard of yet: arrives (defined with Arrive)

local BROWSE_SORTS = { { sortOrder = Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Price or 0, reverseSort = false } }
local ITEM_SORTS = { { sortOrder = Enum.AuctionHouseSortOrder and Enum.AuctionHouseSortOrder.Buyout or 4, reverseSort = false } }
local CLASS_ARMOR = Enum.ItemClass and Enum.ItemClass.Armor or 4
local CLASS_WEAPON = Enum.ItemClass and Enum.ItemClass.Weapon or 2

local QUALITY_FILTER_MAP = {}
do
    local F = Enum.AuctionHouseFilter
    if F then
        QUALITY_FILTER_MAP = {
            [0] = F.PoorQuality, [1] = F.CommonQuality, [2] = F.UncommonQuality,
            [3] = F.RareQuality, [4] = F.EpicQuality,
        }
    end
end

-- WoW Forever leveling EP scales (1-59): value Stamina, Intellect, Spirit/sustain, and weapon/wand DPS much higher
-- than level-60 raid sims (where Int is 0.17, Stamina is 0.05-0.1, and Spirit/Wands are 0).
local LEVELING_WEIGHTS = {
    WARLOCK = {
        default     = { Intellect = 1.2, Stamina = 1.1, SpellDamage = 1.0, ShadowSpellDamage = 0.95, Spirit = 0.65, Mp5 = 1.2, CritRating = 0.6, HasteRating = 0.5, HitRating = 0.7, RangedDps = 2.0, Armor = 0.02 },
        Destruction = { Intellect = 1.2, Stamina = 1.05, SpellDamage = 1.0, FireSpellDamage = 0.7, ShadowSpellDamage = 0.5, Spirit = 0.65, Mp5 = 1.2, CritRating = 0.75, HasteRating = 0.55, HitRating = 0.7, RangedDps = 2.0, Armor = 0.02 },
    },
    MAGE = {
        default = { Intellect = 1.3, Stamina = 0.85, SpellDamage = 1.0, FrostSpellDamage = 0.9, FireSpellDamage = 0.9, ArcaneSpellDamage = 0.6, Spirit = 0.75, Mp5 = 1.3, CritRating = 0.65, HasteRating = 0.6, HitRating = 0.7, RangedDps = 1.8, Armor = 0.02 },
    },
    PRIEST = {
        default = { Spirit = 1.3, Intellect = 1.2, Stamina = 0.85, SpellDamage = 1.0, ShadowSpellDamage = 0.95, Healing = 0.45, Mp5 = 1.4, CritRating = 0.55, HasteRating = 0.5, HitRating = 0.7, RangedDps = 2.5, Armor = 0.02 },
        Holy    = { Spirit = 1.3, Intellect = 1.25, Stamina = 0.85, Healing = 0.95, SpellDamage = 0.75, Mp5 = 1.5, CritRating = 0.5, HasteRating = 0.5, RangedDps = 2.2, Armor = 0.02 },
    },
    WARRIOR = {
        default    = { MainHandDps = 12.0, MeleeDps = 10.0, MainHandDamage = 3.0, Strength = 2.0, Stamina = 1.3, Agility = 1.2, Ap = 0.9, CritRating = 1.4, HitRating = 1.6, HasteRating = 1.1, Spirit = 0.35, Armor = 0.05 },
        Protection = { MainHandDps = 8.0, Stamina = 2.0, Strength = 1.4, Agility = 1.1, DefenseRating = 1.2, DodgeRating = 0.9, ParryRating = 0.8, BlockRating = 0.9, BlockValue = 0.5, Armor = 0.12, HitRating = 1.2 },
    },
    ROGUE = {
        default = { MainHandDps = 10.0, OffHandDps = 4.5, MainHandDamage = 4.0, OffHandDamage = 2.0, Agility = 2.0, Strength = 1.1, Stamina = 1.1, Ap = 0.9, HitRating = 1.6, CritRating = 1.3, HasteRating = 1.2, Armor = 0.03 },
    },
    HUNTER = {
        default = { RangedDps = 10.0, RangedDamage = 2.5, Agility = 2.0, Intellect = 1.0, Stamina = 1.0, Rap = 0.9, Ap = 0.8, Spirit = 0.5, Mp5 = 1.0, CritRating = 1.2, HitRating = 1.4, MeleeDps = 2.0, Armor = 0.03 },
    },
    PALADIN = {
        default    = { MainHandDps = 10.0, MeleeDps = 8.0, Strength = 1.8, Stamina = 1.2, Intellect = 1.1, Agility = 0.9, SpellDamage = 1.0, HolySpellDamage = 1.0, Spirit = 0.5, Mp5 = 1.2, Ap = 0.8, CritRating = 1.2, HitRating = 1.4, Armor = 0.05 },
        Protection = { MainHandDps = 7.0, Stamina = 1.9, Intellect = 1.1, Strength = 1.2, SpellDamage = 0.9, HolySpellDamage = 0.9, DefenseRating = 1.1, BlockRating = 1.0, DodgeRating = 0.8, Armor = 0.1, Mp5 = 1.1 },
        Holy       = { Intellect = 1.3, Stamina = 0.9, Healing = 1.0, SpellDamage = 0.6, Mp5 = 1.4, Spirit = 0.6, CritRating = 0.6, Armor = 0.04 },
    },
    SHAMAN = {
        default     = { MainHandDps = 10.0, MeleeDps = 8.0, Strength = 1.8, Agility = 1.3, Stamina = 1.2, Intellect = 1.2, Spirit = 0.6, SpellDamage = 0.9, NatureSpellDamage = 0.7, Mp5 = 1.2, Ap = 0.8, CritRating = 1.2, HitRating = 1.4, Armor = 0.04 },
        Elemental   = { Intellect = 1.3, Stamina = 0.95, SpellDamage = 1.0, NatureSpellDamage = 0.9, Spirit = 0.75, Mp5 = 1.4, CritRating = 0.7, HasteRating = 0.65, HitRating = 0.7, Armor = 0.03 },
        Restoration = { Intellect = 1.3, Stamina = 0.9, Healing = 1.0, Spirit = 0.9, Mp5 = 1.5, SpellDamage = 0.5, CritRating = 0.55, Armor = 0.03 },
    },
    DRUID = {
        default     = { Agility = 2.0, Strength = 1.8, Stamina = 1.3, Intellect = 0.7, Spirit = 0.5, FeralAp = 0.9, Ap = 0.9, CritRating = 1.3, HitRating = 1.5, Armor = 0.05 },
        Bear        = { Stamina = 2.0, Agility = 1.5, Strength = 1.2, Armor = 0.18, DefenseRating = 1.0, DodgeRating = 0.9, FeralAp = 0.7, HitRating = 1.2 },
        Balance     = { Intellect = 1.3, Stamina = 0.95, SpellDamage = 1.0, ArcaneSpellDamage = 0.8, NatureSpellDamage = 0.8, Spirit = 0.9, Mp5 = 1.4, CritRating = 0.65, Armor = 0.03 },
        Restoration = { Intellect = 1.3, Stamina = 0.9, Healing = 1.0, Spirit = 1.1, Mp5 = 1.5, SpellDamage = 0.5, Armor = 0.03 },
    },
}

local levelingScaleCache = {}

local function UseLevelingWeights()
    local mode = S.db.profile.upgradesWeightMode or "auto"
    if mode == "leveling" then return true end
    if mode == "raid" then return false end
    return UnitLevel("player") < CAP
end

local function BaseSpecScale()
    local G = ns.GearUpgrades
    if not G then return nil end
    if activeScaleKey then
        local s = G:ScaleByKey(activeScaleKey)
        if s then return s end
    end
    return G:Active()
end

local function ActiveScale()
    local base = BaseSpecScale()
    if not base then return nil end
    if not UseLevelingWeights() then return base end
    local cls = PlayerClass()
    local byClass = LEVELING_WEIGHTS[cls]
    if not byClass then return base end
    local w = byClass[base.key] or byClass.default
    if not w then return base end
    local cacheKey = cls .. ":" .. base.key
    local s = levelingScaleCache[cacheKey]
    if not s then
        s = { key = "LVL_" .. cacheKey, name = base.name, class = cls, weights = w }
        levelingScaleCache[cacheKey] = s
    end
    return s
end

-- Compact human-readable stat summary for a row (e.g. "+6 Int  +5 Sta  +4 SP" or "18.4 DPS · +3 Sta").
local STAT_DISPLAY = {
    { "Intellect", "Int" }, { "Stamina", "Sta" }, { "Strength", "Str" }, { "Agility", "Agi" }, { "Spirit", "Spi" },
    { "SpellDamage", "SP" }, { "ShadowSpellDamage", "Shadow" }, { "FireSpellDamage", "Fire" },
    { "FrostSpellDamage", "Frost" }, { "NatureSpellDamage", "Nature" }, { "ArcaneSpellDamage", "Arcane" },
    { "HolySpellDamage", "Holy" }, { "Healing", "Heal" }, { "Ap", "AP" }, { "Rap", "RAP" }, { "FeralAp", "Feral" },
    { "CritRating", "Crit" }, { "HitRating", "Hit" }, { "HasteRating", "Haste" }, { "Mp5", "MP5" },
    { "DefenseRating", "Def" }, { "Armor", "Armor" },
}
local function SummarizeStats(stats, weights, where)
    if not stats then return "" end
    local parts = {}
    local showDps = (where == "RANGED" and (weights.RangedDps or 0) > 0)
        or (where ~= "RANGED" and ((weights.MainHandDps or 0) > 0 or (weights.MeleeDps or 0) > 0 or (weights.OffHandDps or 0) > 0))
    if stats.dps and stats.dps > 0 and showDps then
        parts[#parts + 1] = format("%.1f DPS", stats.dps)
    end
    local items = {}
    for _, def in ipairs(STAT_DISPLAY) do
        local key, label = def[1], def[2]
        local val = stats[key]
        if val and val > 0 then
            local wt = weights and weights[key] or 0
            -- Hide raw Armor unless it's the only stat or a tank scale
            if key ~= "Armor" or wt >= 0.08 or #items == 0 then
                items[#items + 1] = { label = label, val = val, score = val * (wt > 0 and wt or 0.01) }
            end
        end
    end
    table.sort(items, function(a, b) return a.score > b.score end)
    local limit = #parts > 0 and 3 or 4
    for i = 1, min(#items, limit) do
        parts[#parts + 1] = format("+%d %s", floor(items[i].val + 0.5), items[i].label)
    end
    return table.concat(parts, "  ")
end

local function EffectiveCeiling()
    local p = S.db.profile
    local a, b = p.upgradesMaxPrice or 0, p.upgradesTotalBudget or 0
    if a > 0 and b > 0 then return min(a, b) end
    if a > 0 then return a end
    if b > 0 then return b end
    return nil
end

local function Visible() return ui ~= nil and U.frame ~= nil and U.frame:IsVisible() end

local function StatusText(text)
    lastStatus = text
    if Visible() then S.Window.Status(text or "") end
end

---------------------------------------------------------------------------
-- Bag best-score lookup: never suggest buying something worse than an item already in your bags.
---------------------------------------------------------------------------
-- The best gain the bags already offer, by where it would go: each ring and trinket slot of the pair on its own,
-- and each hand on its own whatever kind of weapon fills it. Kept apart, since a bag ring worth a lot in one slot
-- says nothing about the other, and a two-hander in the bags still blocks a main-hand buy.
local function BagBestBySlot(G, scale)
    local best = {}
    local function note(key, delta)
        if key and delta and delta > 0 and (not best[key] or delta > best[key]) then best[key] = delta end
    end
    for bag = 0, (NUM_BAG_SLOTS or 4) do
        local slots = C_Container.GetContainerNumSlots(bag) or 0
        for slot = 1, slots do
            local link = C_Container.GetContainerItemLink(bag, slot)
            if not IsSecret(link) and link then
                local _, _, delta, _, _, where, _, deltaA, deltaB = G:Evaluate(scale, link)
                note(where, delta)
                if where == "RING" or where == "TRINKET" then
                    note(where .. "A", deltaA)
                    note(where .. "B", deltaB)
                elseif where == "2H" or where == "MH" or where == "1H" then
                    note("MHAND", deltaA or delta)
                    note("OHAND", deltaB)
                elseif where == "OH" then
                    note("OHAND", delta)
                end
            end
        end
    end
    return best
end

---------------------------------------------------------------------------
-- Pure upgrade picker (scores strictly by true EP delta, never saturating on empty/statless slots)
---------------------------------------------------------------------------
local function PickBetter(cur, cand, richMode)
    if not cur then return cand end
    if richMode then
        if abs(cand.deltaEP - cur.deltaEP) > 1e-4 then
            return cand.deltaEP > cur.deltaEP and cand or cur
        end
        return cand.price < cur.price and cand or cur
    end
    -- Half of a weapon pair can be a loss on its own, and gain per copper reads backwards for one: a bigger loss at
    -- a higher price comes out nearer zero. Losses are ranked by how small they are.
    if cand.deltaEP <= 0 or cur.deltaEP <= 0 then
        if abs(cand.deltaEP - cur.deltaEP) > 1e-4 then return cand.deltaEP > cur.deltaEP and cand or cur end
        return cand.price < cur.price and cand or cur
    end
    -- Best Value mode: EP gained per copper (so +14 EP for 30s beats +0.4 EP for 2s!).
    local candVal = cand.deltaEP / max(cand.price, 100)
    local curVal = cur.deltaEP / max(cur.price, 100)
    if abs(candVal - curVal) > 1e-9 then return candVal > curVal and cand or cur end
    if abs(cand.deltaEP - cur.deltaEP) > 1e-4 then return cand.deltaEP > cur.deltaEP and cand or cur end
    return cand.price < cur.price and cand or cur
end

local function ValueRatio(row)
    return (row.deltaEP or 0) / max(row.price, 100)
end

function U.ComputeUpgrades()
    local G = ns.GearUpgrades
    if not G then wipe(upgrades); return upgrades end
    local scale = ActiveScale()
    if not scale then wipe(upgrades); return upgrades end

    local p = S.db.profile
    local maxPrice = p.upgradesMaxPrice or 0
    local totalBudget = p.upgradesTotalBudget or 0
    -- The cart is planned against what is left of the budget this visit: ticking a row the budget has already
    -- gone on would only have Buy refuse it.
    local budgetLeft = max(totalBudget - spentGold, 0)
    local minQuality = p.upgradesMinQuality or 0
    local minGain = p.upgradesMinGain or 0
    local richMode = p.upgradesRichMode
    local playerLevel = UnitLevel("player")
    local reqArmor = p.upgradesBestArmor and BestArmorSubclass(PlayerClass(), playerLevel, scale) or nil
    local bagBest = BagBestBySlot(G, scale)

    -- Preserve bought status & manual uncheck across recalculations for the same itemKey.
    local prevState = {}
    for _, r in ipairs(upgrades) do
        prevState[r.keyStr] = { bought = r.bought, soldOut = r.soldOut, userUnchecked = r.userUnchecked }
    end

    local singles = {}   -- [slotNum or "RANGED"] = best candidate
    local rings = {}     -- list of ring candidates
    local trinkets = {}  -- list of trinket candidates
    local twoHands, mainHands, offHands = nil, nil, nil
    local oneHands = {}  -- list of 1H candidates (so dual-wield OH can fall back to 2nd-best 1H)
    local pending = 0
    local twoWorn = WearingTwoHand()

    -- An item taken for its other slot or hand shows that slot's gain, and is judged by it: the first pass only knew
    -- the better of the two. Returns whether it is still worth offering there.
    local function Rescore(cand, delta, pct, bagKey)
        cand.deltaEP = delta
        cand.percent = pct
        cand.gainText = GainText(delta)
        -- Percent says which: infinity for a slot you have nothing in, 1e300 for a stat you had none of.
        local empty = pct == huge
        cand.gainSub = empty and "EMPTY" or (pct == nil or pct >= 1e200) and "NEW STAT"
            or format("%s%.0f%%", pct < 0 and "-" or "+", abs(pct))
        local bagDelta = bagBest[bagKey or cand.where]
        if bagDelta and delta <= bagDelta + 0.05 then return false end
        return delta > 0.05 and (empty or pct == nil or pct >= 1e200 or pct >= minGain)
    end

    for keyStr, entry in pairs(rawItems) do
        local price = entry.minPrice
        local prev = prevState[keyStr]
        if not (prev and prev.soldOut) and price and price > 0
            and (maxPrice <= 0 or price <= maxPrice)
            and (totalBudget <= 0 or price <= totalBudget) then
            local link = entry.link or ItemLinkFromKey(entry.itemKey)
            local name, fullLink, quality, ilvl, reqLevel, _, _, _, equip, icon, _, classID, subclassID =
                C_Item.GetItemInfo(link)
            if not name then
                if entry.itemKey and entry.itemKey.itemID then
                    C_Item.RequestLoadItemDataByID(entry.itemKey.itemID)
                end
                pending = pending + 1
            else
                entry.link = fullLink or link
                entry.name = name
                entry.quality = quality or 1
                entry.icon = icon
                entry.ilvl = ilvl or 0
                local where = equip and G.SLOTS and G.SLOTS[equip]
                local levelOK = (reqLevel or 0) <= playerLevel
                local qualityOK = (quality or 0) >= minQuality
                local armorOK = true
                if reqArmor and classID == CLASS_ARMOR and ARMOR_SLOTS[where] and subclassID and subclassID ~= reqArmor then
                    armorOK = false
                end
                if where and levelOK and qualityOK and armorOK then
                    local newScore, oldScore, deltaEP, pct, itemStats, _, isEmpty, deltaA, deltaB, pctA, pctB =
                        G:Evaluate(scale, entry.link)
                    -- Its own details, or those of what you're wearing, are still on their way: counted as waiting
                    -- so the list is worked out again, rather than dropped until the next scan.
                    if newScore == nil and oldScore == "wait" then pending = pending + 1 end
                    -- A two-hander fills both hands, so taking it off is charged to whatever replaces the main hand:
                    -- half of a pair reads as a loss on its own. Such a half is let through and marked, and the
                    -- weapons block below drops it again unless its other half is offered too.
                    local pairOnly = twoWorn and (where == "1H" or where == "MH" or where == "OH")
                        and (deltaEP or 0) <= 0.05
                    if deltaEP and (deltaEP > 0.05 or pairOnly) then
                        -- Against what the bags offer for the slot this would really go in.
                        local bagKey = where
                        if (where == "RING" or where == "TRINKET") and deltaA and deltaB then
                            bagKey = where .. ((deltaA >= deltaB) and "A" or "B")
                        elseif where == "2H" or where == "MH" or where == "1H" then
                            bagKey = "MHAND"
                        elseif where == "OH" then
                            bagKey = "OHAND"
                        end
                        local bagDelta = bagBest[bagKey]
                        local beatsBags = not bagDelta or deltaEP > bagDelta + 0.05 or pairOnly
                        local passesGain = pairOnly or isEmpty or pct == huge or pct >= 1e200 or pct >= minGain
                        if passesGain and beatsBags then
                            local pctSub = isEmpty and "EMPTY"
                                or (pct >= 1e200 and "NEW STAT" or format("%s%.0f%%", pct < 0 and "-" or "+", abs(pct)))
                            local cand = {
                                keyStr = keyStr,
                                itemKey = entry.itemKey,
                                itemID = entry.itemKey.itemID,
                                link = entry.link,
                                name = name,
                                quality = quality or 1,
                                icon = icon,
                                ilvl = ilvl or 0,
                                reqLevel = reqLevel or 0,
                                price = price,
                                newScore = newScore,
                                oldScore = oldScore,
                                deltaEP = deltaEP,
                                percent = pct,
                                gainText = GainText(deltaEP),
                                gainSub = pctSub,
                                stats = itemStats,
                                statText = SummarizeStats(itemStats, scale.weights, where),
                                where = where,
                                bought = prev and prev.bought or false,
                                userUnchecked = prev and prev.userUnchecked or false,
                                pairOnly = pairOnly or nil,
                                -- What it gains in each of the two slots it could take (rings and trinkets), or in
                                -- each hand (a one-hander): the pick has to know which slot its gain belongs to.
                                deltaA = deltaA,
                                deltaB = deltaB,
                                pctA = pctA,
                                pctB = pctB,
                            }
                            if type(where) == "number" or where == "RANGED" then
                                singles[where] = PickBetter(singles[where], cand, richMode)
                            elseif where == "RING" then
                                rings[#rings + 1] = cand
                            elseif where == "TRINKET" then
                                trinkets[#trinkets + 1] = cand
                            elseif where == "2H" then
                                twoHands = PickBetter(twoHands, cand, richMode)
                            elseif where == "MH" then
                                mainHands = PickBetter(mainHands, cand, richMode)
                            elseif where == "1H" then
                                -- deltaA is the main hand's gain, deltaB the off hand's: an item that is only an
                                -- off-hand upgrade must not be offered as a main-hand one. With a two-hander worn
                                -- the off hand counts as empty, so deltaB is always the larger and says nothing:
                                -- every one-hander still competes for the main hand there.
                                if not deltaB or twoWorn or (deltaA or 0) >= deltaB then
                                    mainHands = PickBetter(mainHands, cand, richMode)
                                end
                                oneHands[#oneHands + 1] = cand
                            elseif where == "OH" then
                                offHands = PickBetter(offHands, cand, richMode)
                            end
                        end
                    end
                end
            end
        end
    end

    -- Helper for 2-slot categories (rings / trinkets): pick up to 2 distinct itemIDs.
    local function PickPair(list, slotA, slotB)
        if #list == 0 then return end
        -- PickBetter answers "which of these two" with a tolerance, which is no order to sort by: two entries within
        -- it are each "better" than the other, and Lua's sort gives up with "invalid order function for sorting".
        -- Sorting compares exactly, down to the item's own key, so no two entries are ever equal.
        local function Before(a, b)
            if not richMode then
                local va, vb = ValueRatio(a), ValueRatio(b)
                if va ~= vb then return va > vb end
            end
            if a.deltaEP ~= b.deltaEP then return a.deltaEP > b.deltaEP end
            if a.price ~= b.price then return a.price < b.price end
            return tostring(a.keyStr) < tostring(b.keyStr)
        end
        table.sort(list, Before)
        local first = list[1]
        -- The best pick takes the slot it is actually best in; the second has to be worth it against the OTHER slot,
        -- which is usually the stronger of the pair, so it is re-scored there and dropped when it isn't an upgrade.
        local firstIsA = not first.deltaB or (first.deltaA or 0) >= first.deltaB
        first.slotKey = firstIsA and slotA or slotB
        first.slotMeta = SLOT_INFO[first.slotKey]
        upgrades[#upgrades + 1] = first
        local otherKey = firstIsA and slotB or slotA
        -- The list is sorted by the better slot's gain, which says nothing about the other one: the second pick is
        -- the best of what's left FOR THAT SLOT, not simply the next in the list.
        local second, secondDelta, secondPct
        for i = 2, #list do
            local cand = list[i]
            if cand.itemID ~= first.itemID then
                local delta = firstIsA and cand.deltaB or cand.deltaA
                if delta and (not secondDelta or delta > secondDelta) then
                    second, secondDelta, secondPct = cand, delta, firstIsA and cand.pctB or cand.pctA
                end
            end
        end
        if second and Rescore(second, secondDelta, secondPct, second.where .. (firstIsA and "B" or "A")) then
            second.slotKey = otherKey
            second.slotMeta = SLOT_INFO[otherKey]
            upgrades[#upgrades + 1] = second
        end
    end

    wipe(upgrades)
    for slot, cand in pairs(singles) do
        cand.slotKey = slot
        cand.slotMeta = SLOT_INFO[slot]
        upgrades[#upgrades + 1] = cand
    end
    PickPair(rings, "RING1", "RING2")
    PickPair(trinkets, "TRINKET1", "TRINKET2")

    -- For dual-wielders, let any distinct 1H weapon compete for the off-hand slot.
    if CanDualWield() and #oneHands > 0 then
        for i = 1, #oneHands do
            local cand = oneHands[i]
            if not mainHands or cand.keyStr ~= mainHands.keyStr then
                -- In the off hand it is worth its off-hand gain, which is what the pair below is added up from.
                local deltaOH, pctOH = cand.deltaB, cand.pctB
                if deltaOH and Rescore(cand, deltaOH, pctOH, "OHAND") then
                    offHands = PickBetter(offHands, cand, richMode)
                end
            end
        end
    end

    -- A half that only makes sense as part of a pair goes if its other half isn't there, and an off-hander on its
    -- own always does while a two-hander is worn: taking it would mean putting the two-hander away for nothing.
    if twoWorn then
        if not mainHands then offHands = nil end
        if offHands == nil and mainHands and mainHands.pairOnly then mainHands = nil end
        -- A pair whose halves together still lose to the two-hander is no upgrade: both halves go.
        if mainHands and mainHands.pairOnly and offHands
            and (mainHands.deltaEP + offHands.deltaEP) <= 0.05 then
            mainHands, offHands = nil, nil
        end
    end

    -- Weapons: compare 2H vs MH + OH strictly by true EP gain.
    if twoHands or mainHands or offHands then
        -- Evaluate charges a worn two-hander to the main hand, so the two gains add up to what the pair gives.
        local pairDelta = (mainHands and mainHands.deltaEP or 0) + (offHands and offHands.deltaEP or 0)
        local twoDelta = twoHands and twoHands.deltaEP or -1
        local pairPrice = (mainHands and mainHands.price or 0) + (offHands and offHands.price or 0)
        local useTwoHand = twoHands ~= nil
        if useTwoHand and (mainHands or offHands) then
            if richMode then
                useTwoHand = twoDelta >= pairDelta
            else
                useTwoHand = (twoDelta / max(twoHands.price, 100)) >= (pairDelta / max(pairPrice, 100))
            end
            -- While a two-hander is worn the two halves are ticked together, so a pair the budget can't cover is
            -- offered and then unticked as over budget, leaving nothing: a two-hander that does fit is the better
            -- answer whatever the numbers say. Without one worn, each half stands on its own and this doesn't apply.
            if not useTwoHand and twoWorn and totalBudget > 0 and pairPrice > budgetLeft
                and twoHands.price <= budgetLeft then
                useTwoHand = true
            end
        end
        if useTwoHand then
            twoHands.slotKey = "MH"
            twoHands.slotMeta = SLOT_INFO.MH
            upgrades[#upgrades + 1] = twoHands
        else
            if mainHands then
                mainHands.slotKey = "MH"
                mainHands.slotMeta = SLOT_INFO.MH
                upgrades[#upgrades + 1] = mainHands
            end
            if offHands then
                offHands.slotKey = "OH"
                offHands.slotMeta = SLOT_INFO.OH
                upgrades[#upgrades + 1] = offHands
            end
        end
    end

    -- Apply totalBudget greedy selection (highest value-per-gold first) for unchecked/checked default.
    if totalBudget > 0 then
        local order = {}
        for i = 1, #upgrades do order[i] = upgrades[i] end
        table.sort(order, function(a, b) return ValueRatio(a) > ValueRatio(b) end)
        -- With a two-hander worn, a main-hand and an off-hand pick only make sense together: the off hand's gain is
        -- measured against the empty hand the two-hander leaves, so one without the other promises what it can't give.
        local pairMates
        if twoWorn then
            local mh, oh
            for i = 1, #upgrades do
                if upgrades[i].slotKey == "MH" then mh = upgrades[i]
                elseif upgrades[i].slotKey == "OH" then oh = upgrades[i] end
            end
            if mh and oh then pairMates = { [mh] = oh, [oh] = mh } end
        end
        local spent = 0
        for _, r in ipairs(order) do
            local mate = pairMates and pairMates[r]
            -- A half's mate is bought the same trip, so its gold is set aside here: charging only this one would
            -- let the rows in between spend what the other half needs.
            local together = mate and not mate.checked and not mate.bought
            local cost = r.price + (together and mate.price or 0)
            if r.bought then
                r.checked = false
                r.overBudget = false
            elseif r.checked then
                -- Its other half reached the list first and already set this gold aside.
                r.overBudget = false
            elseif r.userUnchecked or (mate and mate.userUnchecked) then
                r.checked = false
                r.overBudget = false
            elseif spent + cost <= budgetLeft then
                r.checked = true
                r.overBudget = false
                spent = spent + cost
                if together then mate.checked, mate.overBudget = true, false end
            else
                r.checked = false
                r.overBudget = true
            end
        end
    else
        for _, r in ipairs(upgrades) do
            r.checked = not r.bought and not r.userUnchecked
            r.overBudget = false
        end
    end

    table.sort(upgrades, function(a, b)
        return (a.slotMeta and a.slotMeta.order or 99) < (b.slotMeta and b.slotMeta.order or 99)
    end)

    return upgrades, pending
end

local rescoreQueued = false
local function Rescore()
    rescoreQueued = false
    if On() and rawCount > 0 then
        U.ComputeUpgrades()
        U.RefreshUI()
        U.PrefetchNext()
    end
end

function U.Recalculate()
    if not On() then return end
    local _, pending = U.ComputeUpgrades()
    U.RefreshUI()
    if pending and pending > 0 and ahOpen then
        -- Wait briefly for item info packets, then re-score once.
        if not rescoreQueued then
            rescoreQueued = true
            C_Timer.After(0.4, Rescore)
        end
    else
        U.PrefetchNext()
    end
end

---------------------------------------------------------------------------
-- Quick targeted AH scan (Armor + Weapons, UsableOnly, sorted cheapest first)
---------------------------------------------------------------------------
local function BuildBrowseQuery(classID)
    local p = S.db.profile
    local level = UnitLevel("player")
    local range = p.upgradesLevelRange or 0
    local minLevel = (range > 0 and level > range) and (level - range) or nil
    local filters = {}
    local F = Enum.AuctionHouseFilter
    if F and F.UsableOnly then filters[#filters + 1] = F.UsableOnly end
    local minQ = p.upgradesMinQuality or 0
    for q = max(0, minQ), 4 do
        if QUALITY_FILTER_MAP[q] then filters[#filters + 1] = QUALITY_FILTER_MAP[q] end
    end
    return {
        searchString = "",
        sorts = BROWSE_SORTS,
        minLevel = minLevel,
        maxLevel = level,
        filters = filters,
        itemClassFilters = { { classID = classID } },
    }
end

-- Another search took the game's one browse list: the scan stops with what it had found.
local function Lost(s)
    if scan ~= s then return end
    scan = nil
    U.ComputeUpgrades()
    StatusText("Scan stopped. Another search took over.")
    U.RefreshUI()
end

-- A category's first page and the pages after it go through Net's queue: the game takes them when it can, and whoever
-- held the browse list hears that it lost it.
local function SendCategory(s)
    N.Send(function()
        if scan ~= s then return end
        s.waiting = "results"
        N.SendBrowse(s, BuildBrowseQuery(s.categories[s.catIndex].classID))
    end, "upgrades")
end

local function AskMore(s)
    N.Later(function() if scan == s then N.MoreBrowse(s) end end, "upgrades")
end

local function SendNextCategory()
    if not (scan and ahOpen) then return end
    scan.catIndex = scan.catIndex + 1
    if scan.catIndex > #scan.categories then
        local seenTotal = scan.totalSeen or rawCount
        scan = nil
        lastScanAt = GetTime()
        if ns.GearUpgrades then ns.GearUpgrades:Changed() end
        local _, pending = U.ComputeUpgrades()
        StatusText(format("Scan complete (%d scanned, %d in budget, %d upgrades).", seenTotal, rawCount, #upgrades))
        U.RefreshUI()
        if pending and pending > 0 then
            C_Timer.After(0.5, function()
                if On() then
                    U.ComputeUpgrades()
                    U.RefreshUI()
                    U.PrefetchNext()
                end
            end)
        else
            U.PrefetchNext()
        end
        return
    end
    local cat = scan.categories[scan.catIndex]
    scan.waiting = "send"
    scan.pages = 0
    scan.overPages = 0
    StatusText(format("Scanning %s...", cat.name))
    SendCategory(scan)
end

local function IngestBrowse(results, isInitial)
    if not scan then return end
    local count = #results
    -- Some servers fire an initial empty UPDATED before the first ADDED page arrives; wait if not full yet.
    if isInitial and count == 0 and not AH.HasFullBrowseResults() then
        return
    end
    local ceiling = EffectiveCeiling()
    local addedOnPage = 0
    scan.totalSeen = (scan.totalSeen or 0) + count
    for i = 1, count do
        local r = results[i]
        local price = r and r.minPrice
        local key = r and r.itemKey
        if key and key.itemID and price and price > 0 and (r.totalQuantity or 0) > 0 and not r.containsOwnerItem then
            if not ceiling or price <= ceiling then
                addedOnPage = addedOnPage + 1
                local ks = KeyString(key)
                local cur = rawItems[ks]
                if not cur or price < cur.minPrice then
                    if not cur then rawCount = rawCount + 1 end
                    rawItems[ks] = {
                        itemKey = key,
                        minPrice = price,
                        totalQuantity = r.totalQuantity,
                        link = ItemLinkFromKey(key),
                    }
                end
            end
        end
    end
    scan.pages = (scan.pages or 0) + 1
    -- Only stop paging early when two consecutive non-empty pages have zero items under budget (safe even if server
    -- sort order is not strictly monotonic by minPrice).
    if ceiling and count > 0 and addedOnPage == 0 then
        scan.overPages = (scan.overPages or 0) + 1
    else
        scan.overPages = 0
    end
    local stopEarly = (scan.overPages or 0) >= 2
    local cat = scan.categories[scan.catIndex]
    StatusText(format("Scanning %s... (%d scanned, %d in budget)", cat.name, scan.totalSeen or 0, rawCount))
    if not stopEarly and not AH.HasFullBrowseResults() and scan.pages < 40 then
        AskMore(scan)
    else
        SendNextCategory()
    end
end

function U.StartScan()
    Sync()
    if not ahOpen then
        StatusText("Open the auction house to scan.")
        return
    end
    -- A purchase already sent is waiting for its answer, which marks its row: dropping it now would leave the item
    -- looking unbought and in the next cart.
    if buyState and buyState.state == "buying" then
        StatusText("Wait for the purchase to finish before scanning.")
        return
    end
    buyState = nil
    wipe(rawItems)
    rawCount = 0
    wipe(upgrades)
    -- A scan reading pages holds the browse list, and this needs it.
    if S.Scan.HoldsBrowse() then S.Scan.Yield() end
    scan = {
        lost = Lost,
        catIndex = 0,
        categories = {
            { name = "Armor", classID = CLASS_ARMOR },
            { name = "Weapons", classID = CLASS_WEAPON },
        },
    }
    U.RefreshUI()
    SendNextCategory()
end

---------------------------------------------------------------------------
-- 1-Click Buy Queue (prefetch live cheapest auctionID -> 1-click PlaceBid)
---------------------------------------------------------------------------
local function NextCheckedRow()
    for _, r in ipairs(upgrades) do
        if r.checked and not r.bought and not r.soldOut then return r end
    end
    return nil
end

local function FindCheapestListing(itemKey, maxAllowed)
    local count = AH.GetNumItemSearchResults(itemKey)
    local best
    for i = 1, count do
        local r = AH.GetItemSearchResultInfo(itemKey, i)
        if r and r.auctionID and r.buyoutAmount and r.buyoutAmount > 0
            and not r.containsOwnerItem and not r.containsAccountItem then
            if (not maxAllowed or r.buyoutAmount <= maxAllowed) and (not best or r.buyoutAmount < best.buyoutAmount) then
                best = r
            end
        end
    end
    return best
end

-- Marks a row bought or sold out. The list may have been worked out again since the row was picked, which makes new
-- row tables carrying over only the item's key: the row now on show for that item is marked too.
local function MarkRow(row, field)
    row[field] = true
    row.checked = false
    local key = row.keyStr
    for i = 1, #upgrades do
        local r = upgrades[i]
        if r ~= row and r.keyStr == key then
            r[field] = true
            r.checked = false
        end
    end
end

local function SendItemSearch(state)
    N.Send(function()
        if buyState == state and state.state == "loading" then AH.SendSearchQuery(state.itemKey, ITEM_SORTS, true) end
    end, "upgrades")
end

function U.PrefetchRow(row)
    if not (ahOpen and row) then
        buyState = nil
        U.UpdateBuyButton()
        return
    end
    -- A purchase already sent is never set aside: its answer names the auction, and losing it would leave the row
    -- unbought in the list and buy the item a second time on the next press.
    if buyState and (buyState.state == "buying"
        or (buyState.row == row and (buyState.state == "ready" or buyState.state == "loading"))) then
        U.UpdateBuyButton()
        return
    end
    buyState = { row = row, itemKey = row.itemKey, state = "loading", auctionID = nil, buyoutAmount = nil }
    U.UpdateBuyButton()
    SendItemSearch(buyState)
end

function U.PrefetchNext()
    if not ahOpen or scan then
        buyState = nil
        U.UpdateBuyButton()
        return
    end
    local nextRow = NextCheckedRow()
    if not nextRow then
        buyState = nil
        U.UpdateBuyButton()
        return
    end
    U.PrefetchRow(nextRow)
end

local function OnSearchResultsReady(itemKey)
    if not (buyState and buyState.state == "loading" and buyState.itemKey) then return end
    -- By the whole key: a main hand and an off hand of the same item differ only by their suffix, and taking one
    -- answer for the other reads the wrong listings.
    if itemKey and KeyString(itemKey) ~= KeyString(buyState.itemKey) then return end
    local row = buyState.row
    local maxPrice = S.db.profile.upgradesMaxPrice or 0
    local priceLimit = maxPrice > 0 and maxPrice or floor(row.price * 1.25)
    local best = FindCheapestListing(buyState.itemKey, priceLimit)
    if not best then
        MarkRow(row, "soldOut")
        StatusText(format("%s is no longer for sale within your budget. Skipped.", row.name or "Item"))
        buyState = nil
        U.RefreshUI()
        U.PrefetchNext()
        return
    end
    buyState.auctionID = best.auctionID
    buyState.buyoutAmount = best.buyoutAmount
    row.price = best.buyoutAmount
    buyState.state = "ready"
    U.RefreshUI()
end

-- Buys the row that's ready with one click (or loads `targetRow` when it's another one).
function U.BuyRow(targetRow)
    if not ahOpen then return StatusText("Open the auction house first.") end
    local row = targetRow or (buyState and buyState.row) or NextCheckedRow()
    if not row then return StatusText("Nothing left to buy.") end
    if not (buyState and buyState.row == row and buyState.state == "ready" and buyState.auctionID) then
        U.PrefetchRow(row)
        StatusText(format("Loading the price of %s. Click again to buy.", row.name or "the item"))
        return
    end
    local cost = buyState.buyoutAmount
    if cost > GetMoney() then
        StatusText("Not enough gold for " .. (row.name or "the item") .. ".")
        return
    end
    -- The live price can be above the one the cart was worked out from: the budget is what you said you'd spend
    -- this visit, so it is checked again here, against what has already gone.
    local budget = S.db.profile.upgradesTotalBudget or 0
    if budget > 0 and spentGold + cost > budget then
        StatusText(format("%s costs %s now, over what's left of your budget.", row.name or "That",
            ns.Money(cost)))
        row.overBudget, row.checked = true, false
        buyState = nil
        U.RefreshUI()
        return
    end
    buyState.state = "buying"
    StatusText(format("Buying %s for %s...", row.name or "the item", ns.Money(cost)))
    U.UpdateBuyButton()
    AH.PlaceBid(buyState.auctionID, cost)
end

local function OnPurchaseCompleted(auctionID)
    if not (buyState and buyState.state == "buying") then return end
    if auctionID and buyState.auctionID and auctionID ~= buyState.auctionID then return end
    local row = buyState.row
    MarkRow(row, "bought")
    local cost = buyState.buyoutAmount or row.price
    spentGold = spentGold + cost
    HST:Print(format("Bought %s for %s.", row.link or row.name or "an item", ns.Money(cost)))
    StatusText(format("Bought %s.", row.name or "the item"))
    buyState = nil
    U.RefreshUI()
    U.PrefetchNext()
end

local function OnPurchaseError()
    if not (buyState and buyState.state == "buying") then return end
    local row = buyState.row
    MarkRow(row, "soldOut")
    StatusText(format("Couldn't buy %s (sold already?). On to the next.", row.name or "the item"))
    buyState = nil
    U.RefreshUI()
    U.PrefetchNext()
end

---------------------------------------------------------------------------
-- Events, heard through Net while the auction house is open. With nothing scanning or buying they return at once.
---------------------------------------------------------------------------
-- Only this scan's own query counts: a search's page or one from the game's window is someone else's.
N.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function(event)
    if scan and scan.waiting == "results" and N.OwnsBrowse(scan, event) then IngestBrowse(AH.GetBrowseResults(), true) end
end)
N.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function(event, added)
    if scan and scan.waiting == "results" and N.OwnsBrowse(scan, event) then IngestBrowse(added, false) end
end)

-- Asks again for what the game didn't answer: the scan's search or page, or the price of the next item to buy.
local function Retry()
    if scan then
        StatusText("The auction house is busy. Trying again...")
        if scan.waiting == "send" or (scan.pages or 0) == 0 then SendCategory(scan) else AskMore(scan) end
    elseif buyState and buyState.state == "loading" then
        SendItemSearch(buyState)
    end
end
N.On("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", function()
    if N.WasDropped("upgrades") then Retry() end
end)
N.On("AUCTION_HOUSE_BROWSE_FAILURE", function(event)
    if scan and N.OwnsBrowse(scan, event) then Retry() end
end)
N.On("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey) OnSearchResultsReady(itemKey) end)
N.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID) OnPurchaseCompleted(auctionID) end)
N.On("AUCTION_HOUSE_SHOW_ERROR", OnPurchaseError)

-- At the auction house with the tab on: a new visit, so the budget starts again.
local function Arrive()
    ahOpen = true
    spentGold = 0
end

-- The tab can show before AUCTION_HOUSE_SHOW reaches this file (the window opens on it), or after an open the game
-- held back a frame: it arrives then.
Sync = function()
    if not ahOpen and On() and S.Window.IsLive() then Arrive() end
end

-- Away from the auction house, or the tab or the tweak went off.
local function Leave()
    ahOpen = false
    scan = nil
    buyState = nil
    spentGold = 0
end

---------------------------------------------------------------------------
-- The tab
---------------------------------------------------------------------------
local PAD = 12
local BAR_H = K.CONTROL_H
local FOOT_H = 82
local HEADER_H, ROW_H = 28, 42
-- Where a row's parts sit, shared with the titles over them. From its left: the checkbox, the slot's name, the icon
-- and the item. From its right: the Buy button, the price and the gain.
local CHECK_X, SLOT_X, SLOT_W, ICON = 10, 34, 64, 28
local ICON_X = SLOT_X + SLOT_W + 4
local NAME_X = ICON_X + ICON + 8
local BUY_W, PRICE_W, GAIN_W = 58, 96, 76
local PRICE_R = 8 + BUY_W + 12
local GAIN_R = PRICE_R + PRICE_W + 12
-- A row's two lines of text sit this far in from its top and bottom, level with its icon's.
local LINE_Y = (ROW_H - ICON) / 2

-- Recalculates a moment after the last change to a money box, so typing a price doesn't work the list out per key.
local recalcDue
local function DueRecalc()
    if recalcDue and GetTime() >= recalcDue - 0.01 then
        recalcDue = nil
        U.Recalculate()
    end
end
local function SetMoney(key, copper, now)
    if copper == nil or copper == S.db.profile[key] then
        if now and recalcDue then recalcDue = nil; U.Recalculate() end
        return
    end
    S.db.profile[key] = copper
    if now then
        recalcDue = nil
        U.Recalculate()
    else
        recalcDue = GetTime() + 0.4
        C_Timer.After(0.4, DueRecalc)
    end
end

local specValues, specOrder = {}, {}
local function SpecEntries()
    wipe(specValues); wipe(specOrder)
    local scales = ns.GearUpgrades and ns.GearUpgrades:Scales()
    if scales then
        for i = 1, #scales do
            local s = scales[i]
            specValues[s.key] = s.name
            specOrder[#specOrder + 1] = s.key
        end
    end
    return specValues, specOrder
end
local MODE_VALUES = { value = "Best value", biggest = "Biggest" }
local MODE_ORDER = { "value", "biggest" }

function U.SyncControls()
    if not ui then return end
    local p = S.db.profile
    if not ui.maxBox:HasFocus() then ui.maxBox:SetValue(p.upgradesMaxPrice) end
    if not ui.budgetBox:HasFocus() then ui.budgetBox:SetValue(p.upgradesTotalBudget) end
    ui.modeSelect:SetText(MODE_VALUES[p.upgradesRichMode and "biggest" or "value"])
    local mode = p.upgradesWeightMode or "auto"
    -- Auto says which set it follows now.
    ui.weightSelect:SetText(mode == "auto"
        and (UseLevelingWeights() and "Auto: Leveling" or "Auto: " .. RAID_NAME) or WEIGHT_VALUES[mode])
    local s = BaseSpecScale()
    ui.specSelect:SetText(s and s.name or "Auto")
    local anyUnchecked = false
    for _, r in ipairs(upgrades) do
        if not r.bought and not r.soldOut and not r.checked then anyUnchecked = true; break end
    end
    ui.selBtn:SetText(anyUnchecked and "Select all" or "Select none")
end

function U.UpdateBuyButton()
    if not ui then return end
    -- No new scan while a purchase is waiting for its answer (StartScan says so too).
    local buying = buyState ~= nil and buyState.state == "buying"
    if ui.scanLocked ~= buying then
        ui.scanLocked = buying
        ui.scanBtn:SetDisabled(buying)
    end
    local remaining, available, totalCost, totalEP = 0, 0, 0, 0
    local sumStats = {}
    for _, r in ipairs(upgrades) do
        if not r.bought and not r.soldOut then
            available = available + 1
            if r.checked then
                remaining = remaining + 1
                totalCost = totalCost + r.price
                totalEP = totalEP + (r.deltaEP or 0)
                if r.stats then
                    for k, v in pairs(r.stats) do
                        if type(v) == "number" and v > 0 and k ~= "dps" and k ~= "swing" and k ~= "speed" then
                            sumStats[k] = (sumStats[k] or 0) + v
                        end
                    end
                end
            end
        end
    end
    ui.summary:SetText(format("%d of %d selected  ·  Total: %s", remaining, available, K.Money(totalCost)))
    if remaining > 0 then
        local scale = ActiveScale()
        local statsLine = SummarizeStats(sumStats, scale and scale.weights or {}, nil)
        -- Unchecking half a weapon pair can leave the total negative, and it says so rather than reading "+".
        local epTxt = GainText(totalEP)
        local tone = ns.ColorCode(totalEP < 0 and K.LOSS or K.GAIN)
        ui.gainSummary:SetText(statsLine ~= ""
            and format("%s%s total|r  %s", tone, epTxt, statsLine)
            or format("%s%s total|r", tone, epTxt))
        W.Paint(ui.gainSummary, P.body)
    else
        ui.gainSummary:SetText("Select items to see what they add up to")
        W.Paint(ui.gainSummary, P.muted)
    end
    local b = ui.buyBtn
    if not ahOpen then
        b:SetText("Open the auction house to buy")
        b:SetDisabled(true)
        return
    end
    if scan then
        b:SetText("Scanning...")
        b:SetDisabled(true)
        return
    end
    if remaining == 0 then
        local msg
        if #upgrades == 0 then
            msg = lastScanAt and "No upgrades found" or "Press Quick scan above"
        elseif available > 0 then
            msg = "Select upgrades above to buy"
        else
            msg = "All upgrades bought"
        end
        b:SetText(msg)
        b:SetDisabled(true)
        return
    end
    if buying then
        b:SetText("Buying...")
        b:SetDisabled(true)
        return
    end
    if buyState and buyState.state == "loading" then
        b:SetText(format("Loading the next one (%d left)...", remaining))
        b:SetDisabled(true)
        return
    end
    if buyState and buyState.state == "ready" and buyState.row then
        local r = buyState.row
        b:SetText(format("Buy Next: %s (%s), %d left", r.name or "Item",
            K.PlainMoney(buyState.buyoutAmount or r.price), remaining))
        b:SetDisabled(false)
        return
    end
    b:SetText(format("Buy Next (%d left)", remaining))
    b:SetDisabled(false)
end

-- An item's quality color around its icon, reused for every row painted (W.Paint copies it).
local qualityRim = {}

-- The list's row at `index`. A row keeps its place, so its stripe (every other row) is made with it and never
-- painted again.
local function CreateRow(parent, index)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_H)
    row:SetPoint("TOPRIGHT", 0, -(index - 1) * ROW_H)
    if index % 2 == 1 then W.Fill(row, P.rowOdd, "BACKGROUND", 1):SetAllPoints() end
    row.hover = W.Fill(row, P.hoverRow, "BACKGROUND", 2)
    row.hover:SetAllPoints()
    row.hover:Hide()

    local check = W.Checkbox(row, 16)
    check:SetPoint("LEFT", CHECK_X, 0)
    check:SetScript("OnClick", function()
        local data = row.data
        if not data or data.bought or data.soldOut then return end
        data.checked = not data.checked
        data.userUnchecked = not data.checked
        data.overBudget = false
        U.RefreshUI()
        U.PrefetchNext()
    end)
    row.check = check

    local slotText = K.Text(row, "note", P.muted)
    slotText:SetPoint("LEFT", SLOT_X, 0)
    slotText:SetWidth(SLOT_W)
    slotText:SetWordWrap(false)
    row.slotText = slotText

    local iconFrame = CreateFrame("Frame", nil, row)
    iconFrame:SetSize(ICON, ICON)
    iconFrame:SetPoint("LEFT", ICON_X, 0)
    row.iconBorder = W.Fill(iconFrame, P.line)
    row.iconBorder:SetAllPoints()
    local icon = iconFrame:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("TOPLEFT", 1, -1)
    icon:SetPoint("BOTTOMRIGHT", -1, 1)
    icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.icon = icon

    -- The item and its stats end where the gain begins, so a long name never runs under it.
    local nameText = K.Text(row, "body", P.text)
    nameText:SetPoint("TOPLEFT", NAME_X, -LINE_Y)
    nameText:SetPoint("TOPRIGHT", -(GAIN_R + GAIN_W + 8), -LINE_Y)
    nameText:SetWordWrap(false)
    row.nameText = nameText

    local statText = K.Text(row, "note", P.body)
    statText:SetPoint("BOTTOMLEFT", NAME_X, LINE_Y)
    statText:SetPoint("BOTTOMRIGHT", -(GAIN_R + GAIN_W + 8), LINE_Y)
    statText:SetWordWrap(false)
    row.statText = statText

    local buy = K.Button(row, "Buy")
    buy:SetSize(BUY_W, 24)
    buy:SetPoint("RIGHT", -8, 0)
    buy:SetScript("OnClick", function()
        if row.data and not row.data.bought and not row.data.soldOut then U.BuyRow(row.data) end
    end)
    row.buy = buy

    local priceText = K.Text(row, "body", P.bright, "RIGHT")
    priceText:SetPoint("RIGHT", -PRICE_R, 0)
    priceText:SetWidth(PRICE_W)
    row.priceText = priceText

    local gainText = K.Text(row, "body", K.GAIN, "RIGHT")
    gainText:SetPoint("TOPRIGHT", -GAIN_R, -LINE_Y)
    gainText:SetWidth(GAIN_W)
    row.gainText = gainText

    local gainSub = K.Text(row, "note", P.muted, "RIGHT")
    gainSub:SetPoint("BOTTOMRIGHT", -GAIN_R, LINE_Y)
    gainSub:SetWidth(GAIN_W)
    row.gainSub = gainSub

    row:EnableMouse(true)
    row:SetScript("OnEnter", function(self)
        self.hover:Show()
        local d = self.data
        if d then K.ItemTip(self, d.link, d.itemKey) end
    end)
    row:SetScript("OnLeave", function(self)
        self.hover:Hide()
        K.HideItemTip()
    end)
    row:SetScript("OnMouseUp", function(self)
        local d = self.data
        if d and d.link and IsModifiedClick() then HandleModifiedItemClick(d.link) end
    end)
    return row
end

function U.RefreshUI()
    if not ui then return end
    U.SyncControls()
    local rows = ui.rows
    -- The level tag in the theme's muted text, read once a refresh so a theme switch shows on the next one.
    local m = P.muted
    local muted = format("|cff%02x%02x%02x", floor(m[1] * 255 + 0.5), floor(m[2] * 255 + 0.5), floor(m[3] * 255 + 0.5))
    for i = 1, #upgrades do
        local d = upgrades[i]
        local row = rows[i]
        if not row then
            row = CreateRow(ui.scroll.child, i)
            rows[i] = row
        end
        row.data = d
        row.slotText:SetText(d.slotMeta and d.slotMeta.name or tostring(d.slotKey))
        row.icon:SetTexture(d.icon or 134400)
        local qc = ns.QualityColor(d.quality)
        if qc then
            qualityRim[1], qualityRim[2], qualityRim[3], qualityRim[4] = qc.r, qc.g, qc.b, 0.75
            W.Paint(row.iconBorder, qualityRim)
        else
            W.Paint(row.iconBorder, P.line)
        end
        local lvlTag = (d.reqLevel and d.reqLevel > 0) and format(" %s(Lv %d)|r", muted, d.reqLevel) or ""
        row.nameText:SetText((qc and qc.hex or "|cffffffff") .. (d.name or "Item") .. "|r" .. lvlTag)
        row.statText:SetText(d.statText or "")
        row.gainText:SetText(d.bought and "DONE" or (d.soldOut and "GONE" or d.gainText))
        row.gainSub:SetText((d.bought or d.soldOut) and "" or (d.gainSub or ""))
        row.priceText:SetText(K.Money(d.price))
        row.check:SetChecked(d.bought or d.checked)
        row.buy:SetText(d.bought and "Done" or (d.soldOut and "Gone" or "Buy"))
        row.buy:SetDisabled(not ahOpen or d.bought or d.soldOut)
        row:SetAlpha((d.bought or d.soldOut) and 0.45 or (d.overBudget and 0.65 or 1))
        row:Show()
    end
    for i = #upgrades + 1, #rows do rows[i]:Hide() end
    ui.scroll:SetContentHeight(max(1, #upgrades * ROW_H))
    ui.empty:SetShown(#upgrades == 0 and not scan)
    ui.empty:SetText(rawCount == 0 and "Press Quick scan at the auction house to find cheap upgrades."
        or "No upgrades within your budget and filters.")
    U.UpdateBuyButton()
end

local function SelectAll()
    local anyUnchecked = false
    for _, r in ipairs(upgrades) do
        if not r.bought and not r.soldOut and not r.checked then anyUnchecked = true; break end
    end
    for _, r in ipairs(upgrades) do
        if not r.bought and not r.soldOut then
            r.checked = anyUnchecked
            r.userUnchecked = not anyUnchecked
            r.overBudget = false
        end
    end
    U.RefreshUI()
    U.PrefetchNext()
end

function U.Build(frame)
    P = K.Palette()
    ui = { rows = {} }

    -- Row 1: what to spend, then the scan.
    local function Label(text, anchor, gap, y)
        local label = K.Text(frame, "note", P.muted)
        if anchor then
            label:SetPoint("LEFT", anchor, "RIGHT", gap, 0)
        else
            label:SetPoint("LEFT", frame, "TOPLEFT", PAD, y)
        end
        label:SetText(text)
        return label
    end
    local row1 = -(PAD + BAR_H / 2)
    local maxLbl = Label("Max per item", nil, 0, row1)
    ui.maxBox = K.MoneyInput(frame,
        function(v) SetMoney("upgradesMaxPrice", v) end,
        function(v) SetMoney("upgradesMaxPrice", v, true) end)
    ui.maxBox:SetPoint("LEFT", maxLbl, "RIGHT", 8, 0)
    local budLbl = Label("Total budget", ui.maxBox, 16)
    ui.budgetBox = K.MoneyInput(frame,
        function(v) SetMoney("upgradesTotalBudget", v) end,
        function(v) SetMoney("upgradesTotalBudget", v, true) end)
    ui.budgetBox:SetPoint("LEFT", budLbl, "RIGHT", 8, 0)

    ui.scanBtn = K.Button(frame, "Quick scan", "primary")
    ui.scanBtn:Fit(120)
    ui.scanBtn:SetPoint("RIGHT", frame, "TOPRIGHT", -PAD, row1)
    ui.scanBtn:SetScript("OnClick", function() U.StartScan() end)

    -- Row 2: which spec's weights, which set of weights, and how to rank; then Select all / none.
    local row2 = row1 - BAR_H - 8
    local specLbl = Label("Spec", nil, 0, row2)
    ui.specSelect = K.Select(frame, SpecEntries, function() local s = BaseSpecScale(); return s and s.key end,
        function(key)
            activeScaleKey = key
            U.Recalculate()
        end)
    ui.specSelect:SetWidth(130)
    ui.specSelect:SetPoint("LEFT", specLbl, "RIGHT", 8, 0)
    local weightLbl = Label("Weights", ui.specSelect, 16)
    ui.weightSelect = K.Select(frame, function() return WEIGHT_VALUES, WEIGHT_ORDER end,
        function() return S.db.profile.upgradesWeightMode or "auto" end,
        function(key)
            S.db.profile.upgradesWeightMode = key
            HST:RefreshSettings()
            U.Recalculate()
        end)
    ui.weightSelect:SetWidth(140)
    ui.weightSelect:SetPoint("LEFT", weightLbl, "RIGHT", 8, 0)
    local modeLbl = Label("Mode", ui.weightSelect, 16)
    ui.modeSelect = K.Select(frame, function() return MODE_VALUES, MODE_ORDER end,
        function() return S.db.profile.upgradesRichMode and "biggest" or "value" end,
        function(key)
            S.db.profile.upgradesRichMode = key == "biggest"
            HST:RefreshSettings()
            U.Recalculate()
        end)
    ui.modeSelect:SetWidth(116)
    ui.modeSelect:SetPoint("LEFT", modeLbl, "RIGHT", 8, 0)

    ui.selBtn = K.Button(frame, "Select all")
    ui.selBtn:Fit(110)
    ui.selBtn:SetPoint("RIGHT", frame, "TOPRIGHT", -PAD, row2)
    ui.selBtn:SetScript("OnClick", SelectAll)

    -- The table: a card holding the titles over the scrolling rows.
    local tableTop = PAD + 2 * BAR_H + 8 + PAD
    local panel = CreateFrame("Frame", nil, frame)
    panel:SetPoint("TOPLEFT", PAD, -tableTop)
    panel:SetPoint("BOTTOMRIGHT", -PAD, FOOT_H + PAD)
    K.Box(panel, P.raised, P.hairline)
    ui.scroll = W.ScrollArea(panel)
    local header = CreateFrame("Frame", nil, panel)
    header:SetHeight(HEADER_H)
    header:SetPoint("BOTTOMLEFT", ui.scroll, "TOPLEFT", 0, 1)
    header:SetPoint("BOTTOMRIGHT", ui.scroll, "TOPRIGHT", 0, 1)
    local function Title(text, point, x)
        local title = K.Text(header, "micro", P.muted, point)
        title:SetPoint(point, x, 0)
        title:SetText(text:upper())
    end
    Title("Slot", "LEFT", SLOT_X)
    Title("Upgrade & stats", "LEFT", ICON_X)
    Title("Price", "RIGHT", -PRICE_R)
    Title("Gain", "RIGHT", -GAIN_R)
    local rule = K.Hairline(panel)
    rule:SetPoint("TOPLEFT", 1, -(HEADER_H + 1))
    rule:SetPoint("TOPRIGHT", -1, -(HEADER_H + 1))
    -- The rows keep clear of a round card's corners and meet a square one's rim.
    local function PlaceList()
        local inset = W.theme.round and 4 or 1
        ui.scroll:ClearAllPoints()
        ui.scroll:SetPoint("TOPLEFT", inset, -(HEADER_H + 2))
        ui.scroll:SetPoint("BOTTOMRIGHT", -(inset + 9), inset)
    end
    PlaceList()
    W.OnTheme(PlaceList)

    ui.empty = K.Text(panel, "body", P.muted, "CENTER")
    ui.empty:SetPoint("CENTER", ui.scroll, "CENTER")
    ui.empty:SetPoint("LEFT", 40, 0)
    ui.empty:SetPoint("RIGHT", -40, 0)

    -- What the cart adds up to, and Buy Next.
    ui.summary = K.Text(frame, "body", P.text)
    ui.summary:SetPoint("BOTTOMLEFT", PAD, PAD + BAR_H + 30)
    ui.gainSummary = K.Text(frame, "note", P.text)
    ui.gainSummary:SetPoint("BOTTOMLEFT", PAD, PAD + BAR_H + 12)
    ui.gainSummary:SetPoint("BOTTOMRIGHT", -PAD, PAD + BAR_H + 12)
    ui.gainSummary:SetWordWrap(false)

    ui.buyBtn = K.Button(frame, "Buy Next", "primary")
    ui.buyBtn:SetPoint("BOTTOMLEFT", PAD, PAD)
    ui.buyBtn:SetPoint("BOTTOMRIGHT", -PAD, PAD)
    ui.buyBtn:SetScript("OnClick", function() U.BuyRow() end)
end

function U.OnShow()
    Sync()
    U.RefreshUI()
    if lastStatus and ahOpen then S.Window.Status(lastStatus) end
    -- TSM mode leaves auction house scans to the player: Quick scan still runs one.
    local p = S.db.profile
    if ahOpen and p.upgradesAutoScan and rawCount == 0 and not scan and not ns.AuctionTSMMode() then
        U.StartScan()
    elseif ahOpen then
        U.PrefetchNext()
    end
end

ns.OnMoneyStyle(function()
    if Visible() then U.RefreshUI() end
end)

-- Opens the tab: at an auction house in the live window, elsewhere on saved prices. toggle: pressed again away from
-- an auction house, it closes.
function U.Open(toggle)
    local Win = S.Window
    if Win.IsLive() then return Win.Select("upgrades") end
    if Win.mode == "saved" then
        if toggle and Win.current == "upgrades" then return Win.frame:Hide() end
        return Win.Select("upgrades")
    end
    Win.ToggleSaved()
    Win.Select("upgrades")
end

-- Settings changed, or the profile did.
function U.Apply()
    local on = On()
    if on and not ahOpen and S.Window.IsLive() then
        Arrive()
    elseif not on and ahOpen then
        Leave()
    end
    if on and ui then U.Recalculate() end
end

S.On("AUCTION_HOUSE_SHOW", function()
    if not On() or not S.Window.IsLive() then return end
    Arrive()
    if S.db.profile.upgradesAutoOpen then
        S.Window.Select("upgrades")
    elseif Visible() then
        U.RefreshUI()
        U.PrefetchNext()
    end
end)
S.On("AUCTION_HOUSE_CLOSED", function() if ahOpen then Leave() end end)
-- Reaching the cap with "Hide at max level" on takes the tab away now, not at the next reload.
S.On("PLAYER_LEVEL_UP", function(_, level)
    if reachedCap or IsSecret(level) or not level or level < CAP then return end
    reachedCap = true
    if S.db.profile.upgrades and S.db.profile.upgradesHideAtCap then S:Apply() end
end)
-- Turned on at an open auction house: the window opens there after this.
S.WhenOn(function()
    if On() and AuctionHouseFrame and AuctionHouseFrame:IsShown() then Arrive() end
end)
S.WhenOff(function() if ahOpen then Leave() end end)

---------------------------------------------------------------------------
-- /hst upgrades [scan | max <gold> | budget <gold>]
---------------------------------------------------------------------------
HST.commands.upgrades = function(rest)
    local cmd = ns.Trim(rest or ""):lower()
    if S.info.unavailable then return HST:Print(S.info.unavailable) end
    if cmd == "settings" or cmd == "config" or not On() then
        return HST:OpenSettings("SuperAuctionHouse")
    end
    if cmd == "scan" then
        U.Open()
        U.StartScan()
    elseif cmd:match("^max ") then
        local c = ParseMoney(cmd:sub(5))
        if c ~= nil then
            S.db.profile.upgradesMaxPrice = c
            HST:Print("Upgrades max per item set to " .. (c > 0 and ns.Money(c) or "unlimited") .. ".")
            HST:RefreshSettings()
            U.Recalculate()
        end
    elseif cmd:match("^budget ") then
        local c = ParseMoney(cmd:sub(8))
        if c ~= nil then
            S.db.profile.upgradesTotalBudget = c
            HST:Print("Upgrades total budget set to " .. (c > 0 and ns.Money(c) or "unlimited") .. ".")
            HST:RefreshSettings()
            U.Recalculate()
        end
    else
        U.Open(true)
    end
end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------
S.Extend(function(args, option, profile)
    local function off() return not profile().upgrades end
    local function money(key, name, order, desc)
        return { type = "input", name = name, order = order, desc = desc, disabled = off,
            get = function() return MoneyInputText(profile()[key]) end,
            set = function(_, v)
                local c = ParseMoney(v)
                if c ~= nil then profile()[key] = c; S:Apply() end
            end }
    end
    args.upgrades = { type = "group", name = "Upgrades", order = 4.5, args = {
        upgrades = ns.Section("Upgrades", 1, {
            upgrades = option("toggle", "upgrades", "Upgrades tab", 1,
                { desc = "Scans the auction house for cheap gear upgrades within a budget, scored with Gear Upgrades'"
                    .. " stat weights, and buys them one click at a time. Also /hst upgrades." }),
            upgradesMaxPrice = money("upgradesMaxPrice", "Max per item", 2, "5g, 50s or 1g50s. 0: no limit."),
            upgradesTotalBudget = money("upgradesTotalBudget", "Total budget", 3,
                "Ticks the best upgrades that fit in this much a visit. 0: no limit."),
            upgradesRichMode = option("toggle", "upgradesRichMode", "Biggest upgrade first", 4,
                { desc = "Picks the biggest upgrade under your max price instead of the most upgrade per gold.",
                  disabled = off }),
            upgradesWeightMode = option("select", "upgradesWeightMode", "Stat weights", 5,
                { values = WEIGHT_VALUES, sorting = WEIGHT_ORDER,
                  desc = "Auto: leveling weights below level " .. CAP .. ", raid weights at " .. CAP .. ".",
                  disabled = off }),
            upgradesMinQuality = option("select", "upgradesMinQuality", "Lowest quality", 6,
                { values = QUALITY_VALUES, sorting = QUALITY_ORDER, disabled = off }),
            upgradesMinGain = option("range", "upgradesMinGain", "Min upgrade (%)", 7,
                { min = 1, max = 50, step = 1, desc = "Empty slots always show.", disabled = off }),
            upgradesLevelRange = option("range", "upgradesLevelRange", "Max levels below", 8,
                { min = 0, max = CAP, step = 1, desc = "0: every level up to yours.", disabled = off }),
            upgradesBestArmor = option("toggle", "upgradesBestArmor", "Best armor only", 9,
                { desc = "Keeps Warriors, Paladins, Hunters, Shamans, Rogues and Druids in their highest armor type.",
                  disabled = off }),
            upgradesAutoOpen = option("toggle", "upgradesAutoOpen", "Open at auction house", 10,
                { desc = "Opens the Upgrades tab whenever you open the auction house.", disabled = off }),
            upgradesAutoScan = option("toggle", "upgradesAutoScan", "Scan on open", 11,
                { desc = "Starts a quick scan when the Upgrades tab opens at the auction house. Not in TSM mode.",
                  disabled = function() return off() or S.Compat.TSMFirst() end }),
            upgradesHideAtCap = option("toggle", "upgradesHideAtCap", "Hide at max level", 12,
                { desc = "Hides the Upgrades tab on characters at level " .. CAP .. ". Characters below it keep it.",
                  disabled = off }),
        }),
    } }
end)
