-- Better Ready Check: when a ready check starts, a window lists everyone in the group with their answer, food, flask or
-- elixirs, the raid buffs the group's classes can give, Soulstones and (when chosen) world buffs, with how many lack each above its
-- column; a click on a column says who lacks it in group chat. Buffs about to run out show their minutes left. Members
-- with this tweak on send their gear's durability (the most worn item) and resistances in an addon message as the check
-- starts. "/hst ready check" opens the window without a check.
-- A column for a class's buff shows only with that class in the group; Divine Spirit, Shadow Protection, world buffs
-- and Soulstones only once someone has them; durability only once someone else has sent theirs, resistance only for the
-- school chosen. Intellect and Spirit count only for classes with mana. Auras are read when the window opens and again as they change. Where the game hides them (a fight, a dungeon, a raid) the row says so, and members
-- out of sight have none to read, so neither counts as missing anything.
-- While no window shows this costs the three ready check events. While one shows it listens to aura, roster, addon
-- message and durability events, and runs an OnUpdate for its countdown and a once-a-second redraw.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret = ns.IsSecret
local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

local R = HST:NewFeature("ReadyCheck", {
    name = "Better Ready Check", category = "pvp", order = 1.7, command = "ready", enabledByDefault = false,
    summary = "Shows who's ready in a ready check, with food, flasks and buffs.",
    examples = { "showFor", "expiring", "share" },
    description = "When a ready check starts, shows each member's answer, food, flask and raid buffs. Click a column to "
        .. "say who's missing it in chat. /hst ready check opens it without a ready check. Move it in Edit Mode.",
})
ns.ReadyCheck = R

local defaults = {
    showFor = "all", party = true, keep = 10, expiring = 5, share = true,
    food = true, flask = true, fort = true, spirit = true, shadow = true, mark = true, intellect = true,
    blessings = true, world = false, soulstone = true, resist = "", durability = true,
    font = "Inter Semi Bold", fontSize = 12, outline = "", background = 0.88, x = 0, y = 300, minimized = false,
}
ns.Configure(R, defaults, function(m) return m:BuildOptions() end, "Apply")

local SpellName = ns.SpellName
local SpellIcon = C_Spell.GetSpellTexture
local GetAura = C_UnitAuras.GetAuraDataByIndex
-- Whether the game is hiding auras from addons right now. While it is, a buff lookup and UNIT_AURA's own payload
-- come back hidden, where even testing one is an error. ADDON_RESTRICTION_STATE_CHANGED says when this changes.
local function AurasAreHidden()
    local ok, hidden = pcall(C_Secrets.ShouldAurasBeSecret)
    if not ok or IsSecret(hidden) then return true end -- no answer: treat them as hidden
    return hidden and true or false
end
local PREFIX = "HSTReady"
local PAD, GROUP_GAP = 6, 3
local RED, YELLOW, WHITE = { 1, 0.3, 0.3 }, { 1, 0.82, 0.1 }, { 1, 1, 1 }
local GREY = { 0.62, 0.62, 0.62, 1 }

---------------------------------------------------------------------------
-- What's checked. Each column: key (its setting), name, icon (a spell's) or texture; spells: the buffs that count, by
-- spell ID; byName: buffs that count at any rank, matched by name; class: the class that gives it (the column shows
-- only with one in the group); mana: counts only for classes with mana; seen: shows only once someone has it; info:
-- never missing; say: what a click says in chat before the names. The flask column counts a flask, or else elixirs.
-- A column with multi shows an icon for each of those buffs a member has (each a spell ID, or a list of them); its
-- buffs are numbered from its base.
---------------------------------------------------------------------------
-- The buffs, by spell ID, read from the game's own tables (wago.tools wowf 1.60.1.71542: each flask's and elixir's use
-- spell). WoW Forever adds its own: the four Flasks of Natural Accuracy, Aggression, Precision and Swiftness, and a
-- whole line of elixirs (Cleric's, Mageblood, Spirit, the Endless ones and more). Utility draughts (water breathing,
-- detection, tongues) and the Endless elixirs of Growth and Experience aren't combat buffs and aren't listed.
local FLASKS = { 17626, 17627, 17628, 17629, 17624, 1293740, 1293741, 1293742, 1293743 }
local ELIXIRS = {
    17538, 11405, 17537, 11334, 11328, 11396, 17535, 3593, 11348, 11349, 17539, 11390, 11474, 26276, 7844, 21920,
    24361, 24363, 11371, 24382, 24383, 24417, 17038, 16323, 16329, 10669, 10667, 10668, 10692, 10693,
    -- The lesser vanilla elixirs: Minor Strength, Minor Agility, Minor Fortitude, the three Troll's Blood, Wisdom,
    -- Lesser Defense, Lesser Agility, Ogre Strength, Minor Defense.
    2367, 2374, 2378, 3219, 3222, 3223, 3166, 3220, 3160, 3164, 673,
    -- WoW Forever's: Holy Power, Minor Arcane, Minor Force, Lesser Arcane (both), Cunning, the Phalanx, the four
    -- Cleric's, Fortitude and Greater Fortitude, Wicked Regeneration, the Owl, Sages, the three Mageblood, Nature
    -- Power, the four Spirit, the Whale, Strength, Ferocity, the Grizzly, Lesser Intellect, Intellect, and the Endless
    -- Intellect, Power, Healing, Rapidity, Opportunity and Mana.
    1310077, 1245244, 1245249, 439959, 1250971, 1250918, 1250920, 1250922, 1250924, 1250925, 1250926, 1250928,
    1250931, 1250932, 1250940, 1250941, 1250942, 1250944, 1250948, 1250972, 1250974, 1250976, 1250978, 1250979,
    1250981, 1250984, 1250985, 1250986, 1250988, 1250989, 1327736, 1327737, 1327738, 1327751, 1327753, 1328032,
}
-- Each blessing: its single and greater versions. Might, Wisdom, Kings, Salvation, Light, Sanctuary.
local BLESSINGS = { { 19740, 25782 }, { 19742, 25894 }, { 20217, 25898 }, { 1038, 25895 }, { 19977, 25890 },
    { 20911, 25899 } }
-- World buffs: Rallying Cry of the Dragonslayer, Warchief's Blessing, Spirit of Zandalar, Songflower Serenade, Dire
-- Maul's three tribute buffs and the Darkmoon Faire's fortunes.
local WORLD = { 22888, 16609, 24425, 15366, 22817, 22818, 22820, 23768, 23766, 23738, 23737, 23735, 23736, 23767, 23769 }
-- Resistances members share: the game's number for each school, its name and an icon.
local SCHOOLS = {
    fire = { 2, "Fire resistance", "Interface\\Icons\\Spell_Fire_FireArmor" },
    nature = { 3, "Nature resistance", "Interface\\Icons\\Spell_Nature_ResistNature" },
    frost = { 4, "Frost resistance", "Interface\\Icons\\Spell_Frost_FrostWard" },
    shadow = { 5, "Shadow resistance", "Interface\\Icons\\Spell_Shadow_AntiShadow" },
    arcane = { 6, "Arcane resistance", "Interface\\Icons\\Spell_Nature_StarFall" },
}
local COLUMNS = {
    { key = "food", name = "Food", icon = 19705, byName = { 19705 }, say = "Missing food",
        spells = { 19706, 19708, 19709, 19710, 19711, 24799, 18194, 22730, 25661, 18125, 18141, 25804 } },
    { key = "flask", name = "Flask or elixirs", icon = 17626, say = "No flask or elixirs" },
    { key = "fort", name = "Fortitude", icon = 21562, class = "PRIEST", byName = { 1243, 21562 } },
    { key = "spirit", name = "Divine Spirit", icon = 27681, class = "PRIEST", mana = true, seen = true,
        byName = { 14752, 27681 } },
    { key = "shadow", name = "Shadow Protection", icon = 27683, class = "PRIEST", seen = true, byName = { 976, 27683 } },
    { key = "mark", name = "Mark of the Wild", icon = 21849, class = "DRUID", byName = { 1126, 21849 } },
    { key = "intellect", name = "Arcane Intellect", icon = 23028, class = "MAGE", mana = true, byName = { 1459, 23028 } },
    { key = "blessings", name = "Blessings", icon = 25898, class = "PALADIN", multi = BLESSINGS, base = 0,
        say = "Missing blessings" },
    { key = "world", name = "World buffs", icon = 22888, seen = true, info = true, multi = WORLD, base = 100 },
    { key = "soulstone", name = "Soulstone", icon = 20707, class = "WARLOCK", seen = true, info = true,
        byName = { 20707, 20762, 20763, 20764, 20765 } },
    { key = "resist", name = "Resistance", texture = SCHOOLS.fire[3], info = true },
    { key = "durability", name = "Durability", texture = "Interface\\Icons\\Trade_BlackSmithing", info = true },
}
local MANA = { PRIEST = true, MAGE = true, WARLOCK = true, DRUID = true, PALADIN = true, SHAMAN = true, HUNTER = true }
-- The blessing a class has no use for, by its number in BLESSINGS: Wisdom without mana, Might for a caster. Of the
-- four a raid's paladins hand out (Might, Wisdom, Kings, Salvation) those classes are expected to have three.
local USELESS_BLESSING = { WARRIOR = 2, ROGUE = 2, PRIEST = 1, MAGE = 1, WARLOCK = 1 }
local STATUS = {
    ready = "Interface\\RaidFrame\\ReadyCheck-Ready",
    notready = "Interface\\RaidFrame\\ReadyCheck-NotReady",
    waiting = "Interface\\RaidFrame\\ReadyCheck-Waiting",
}
local STATES = { offline = "Offline", dead = "Dead", far = "Out of range", hidden = "Buffs hidden" }

-- Spell ID to what it counts for (a column's key, "elixir", or the number of a multi column's buff), and the same by
-- name; KIND_COLUMN gives a buff's number its column. Built the first time a window opens, with each column's icon.
local byID, byName
local KIND_COLUMN = {}
local function Build()
    if byID then return end
    byID, byName = {}, {}
    local function add(id, kind, named)
        byID[id] = kind
        local name = named and SpellName(id)
        if not IsSecret(name) and name then byName[name] = kind end
    end
    for _, c in ipairs(COLUMNS) do
        for _, id in ipairs(c.spells or {}) do add(id, c.key) end
        for _, id in ipairs(c.byName or {}) do add(id, c.key, true) end
        c.file = c.texture or SpellIcon(c.icon) or 134400
        if c.multi then
            c.kinds = {}
            for i, entry in ipairs(c.multi) do
                local kind = c.base + i
                c.kinds[i], KIND_COLUMN[kind] = kind, c.key
                if type(entry) == "table" then
                    for _, id in ipairs(entry) do add(id, kind, true) end
                else
                    add(entry, kind, true)
                end
            end
        end
    end
    for _, id in ipairs(FLASKS) do add(id, "flask") end
    for _, id in ipairs(ELIXIRS) do add(id, "elixir") end
end

---------------------------------------------------------------------------
-- Members. A row: unit, guid, name, class, group, me; status (the ready check answer); state (offline, dead, far or
-- hidden, when its buffs can't be read); durability; t[kind] = when that buff runs out (0: never), icon[kind] and
-- label[kind] its icon and name; elixirs (how many), elixirNames; multi[n] = when a multi column's buff n runs out,
-- multiIcon[n], multiName[n], count[column key] (how many it has); resist (shared resistances, by school number);
-- inst[auraInstanceID] for the auras counted, to know which changes matter.
---------------------------------------------------------------------------
local function NewRow()
    return { t = {}, icon = {}, label = {}, inst = {}, multi = {}, multiIcon = {}, multiName = {}, count = {},
        elixirNames = {}, elixirs = 0 }
end

local function Soonest(a, b)
    if not a or a == 0 then return b end
    if not b or b == 0 then return a end
    return min(a, b)
end

-- One member's buffs. The game hides auras under a restriction, and a single spell can be marked always-secret
-- whatever the restriction: a hidden value errors on any test, index or join, so this whole read is guarded once
-- by its caller rather than every value in it being asked about, on a path that runs for every member.
local function ReadSlots(row, t, icon, label, inst, multi, count)
    for i = 1, 40 do
        local aura = GetAura(row.unit, i, "HELPFUL")
        if not aura then return end
        local id, name = aura.spellId, aura.name
        local kind = byID[id] or byName[name]
        if kind then
            local expires, file, instance = aura.expirationTime, aura.icon, aura.auraInstanceID
            if IsSecret(expires) or type(expires) ~= "number" then expires = 0 end
            if IsSecret(file) then file = nil end
            if not IsSecret(instance) and instance then inst[instance] = true end
            if type(kind) == "number" then
                local key = KIND_COLUMN[kind]
                if not multi[kind] then count[key] = (count[key] or 0) + 1 end
                multi[kind], row.multiIcon[kind], row.multiName[kind] = expires, file, name
            elseif kind == "elixir" then
                row.elixirs = row.elixirs + 1
                row.elixirNames[row.elixirs] = name
                if row.elixirs == 1 or Soonest(t.elixir, expires) ~= t.elixir then
                    t.elixir, icon.elixir = expires, file
                end
            else
                t[kind], icon[kind], label[kind] = expires, file, name
            end
        end
    end
end

-- Reads a member's buffs again. Where the game hides them, the row shows that it's hidden.
local function Scan(row)
    row.dirty, row.hidden = nil, nil
    local t, icon, label, inst, multi, count = row.t, row.icon, row.label, row.inst, row.multi, row.count
    wipe(t); wipe(inst); wipe(multi); wipe(count); wipe(row.elixirNames)
    row.elixirs = 0
    if not pcall(ReadSlots, row, t, icon, label, inst, multi, count) then
        -- One of them was hidden: what was read before it is dropped, and the row says so.
        wipe(t); wipe(inst); wipe(multi); wipe(count); wipe(row.elixirNames)
        row.elixirs, row.hidden = 0, true
    end
end

-- Why a member's buffs can't be read right now, or nil.
local function UnitState(unit)
    local connected = UnitIsConnected(unit)
    if not IsSecret(connected) and not connected then return "offline" end
    local dead = UnitIsDeadOrGhost(unit)
    if not IsSecret(dead) and dead then return "dead" end
    local visible = UnitIsVisible(unit)
    if not IsSecret(visible) and not visible then return "far" end
end

-- Your most worn item's durability, in percent.
local function MyDurability()
    local lowest = 100
    for slot = 1, 18 do
        local current, most = GetInventoryItemDurability(slot)
        if current and most and most > 0 then lowest = min(lowest, floor(current * 100 / most)) end
    end
    return lowest
end

-- Your resistance to a school. WoW Forever gives base, real, effective and bonus resistance, Classic Era base, total,
-- bonus and penalty: the larger of the second and third is the total on both.
local function MyResistance(school)
    if not UnitResistance then return 0 end
    local _, a, b = UnitResistance("player", school)
    if IsSecret(a) or IsSecret(b) then return 0 end
    return max(tonumber(a) or 0, tonumber(b) or 0)
end

-- The chat channel that reaches your whole group, or nil outside one.
local function GroupChannel()
    if LE_PARTY_CATEGORY_INSTANCE and IsInGroup(LE_PARTY_CATEGORY_INSTANCE) and not IsInGroup(LE_PARTY_CATEGORY_HOME) then
        return "INSTANCE_CHAT"
    end
    if IsInRaid() then return "RAID" end
    if IsInGroup() then return "PARTY" end
end

-- Whether a member lacks what a column counts.
local function Needed(row, c) return not (c.mana and not MANA[row.class]) end
local function Missing(row, c, ctx)
    if row.state or c.info then return false end
    local key = c.key
    if key == "blessings" then
        -- A blessing the class has no use for isn't expected, and having it doesn't make up for another.
        local have, expected, useless = row.count.blessings or 0, ctx.blessExpected, USELESS_BLESSING[row.class]
        if useless then
            if row.multi[useless] then have = have - 1 end
            expected = min(expected, 3)
        end
        return have < expected
    end
    if key == "flask" then return not row.t.flask and row.elixirs == 0 end
    return not row.t[key] and Needed(row, c)
end

-- The columns shown for these rows, in ctx.cols; ctx.shown[key] for each; ctx.classes counts each class, ctx.seen the
-- buffs anyone has; ctx.blessExpected is how many blessings each member should have; ctx.slots[key] how many icons a
-- multi column has room for; ctx.school the resistance shown; ctx.mask tells layouts apart.
local function Context(rows, p, ctx)
    local classes, seen, shown, cols = ctx.classes, ctx.seen, ctx.shown, ctx.cols
    wipe(classes); wipe(seen); wipe(shown); wipe(cols)
    local others, blessings, world = false, 1, 1
    for i = 1, #rows do
        local row = rows[i]
        if row.class then classes[row.class] = (classes[row.class] or 0) + 1 end
        for kind in pairs(row.t) do seen[kind] = true end
        for key in pairs(row.count) do seen[key] = true end
        if row.durability and not row.me then others = true end
        blessings = max(blessings, row.count.blessings or 0)
        world = max(world, row.count.world or 0)
    end
    ctx.blessExpected = min(classes.PALADIN or 0, 4)
    ctx.slots.blessings = min(max(blessings, ctx.blessExpected), 6)
    ctx.slots.world = min(world, 6)
    local school = SCHOOLS[p.resist]
    ctx.school = school and school[1]
    local mask = 0
    for i, c in ipairs(COLUMNS) do
        local key = c.key
        local on = p[key]
        if key == "resist" then
            on = school ~= nil
            if on then c.name, c.file = school[2], school[3] end
        end
        if on and (not c.class or classes[c.class]) and (not c.seen or seen[key]) and (key ~= "durability" or others) then
            cols[#cols + 1] = c
            shown[key] = true
            mask = mask + 2 ^ (i - 1)
        end
    end
    ctx.mask = mask + ctx.slots.blessings * 2 ^ 12 + ctx.slots.world * 2 ^ 15 + (ctx.school or 0) * 2 ^ 18
end

local function NewContext() return { classes = {}, seen = {}, shown = {}, cols = {}, slots = {} } end

-- Minutes left on a buff, when it runs out within the warning time; else nil.
local function MinutesLeft(expires, now, p)
    if not expires or expires == 0 or p.expiring == 0 then return nil end
    local left = expires - now
    if left > p.expiring * 60 then return nil end
    return max(1, ceil(left / 60))
end

---------------------------------------------------------------------------
-- The window: a title with the count of members ready, a bar running down the time left, a row of column icons with
-- how many miss each, and a line per member. A click on the title minimizes it to the title and bar. Every setter
-- skips a value already shown.
---------------------------------------------------------------------------
local function ShowTexture(tex, file)
    if tex.hstFile == file then return end
    tex.hstFile = file
    if file then
        tex:SetTexture(file)
        tex:Show()
    else
        tex:Hide()
    end
end

local function ShowFlag(region, shown)
    if region.hstShown == shown then return end
    region.hstShown = shown
    region:SetShown(shown)
end

local function ShowNumber(fs, n, color)
    if fs.hstN ~= n then
        fs.hstN = n
        if n then
            fs:SetFormattedText(fs.hstFormat, n)
            fs:Show()
        else
            fs:Hide()
        end
    end
    if n and fs.hstColor ~= color then
        fs.hstColor = color
        fs:SetTextColor(color[1], color[2], color[3])
    end
end

local function ShowText(fs, text)
    if fs.hstText == text then return end
    fs.hstText = text
    if text then
        fs:SetText(text)
        fs:Show()
    else
        fs:Hide()
    end
end

local function FontOf(v, fs, small)
    local flags = v.flags
    if small and flags == "" then flags = "OUTLINE" end
    ns.SetFontShadow(fs, flags == "")
    ns.SetFont(fs, v.fontPath, small and v.smallSize or v.fontSize, flags)
end

local function NewText(v, parent, justify, small)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    fs:SetJustifyH(justify)
    fs:SetWordWrap(false)
    fs.hstFormat = "%d"
    local list = small and v.smallTexts or v.texts
    list[#list + 1] = fs
    if v.fontPath then FontOf(v, fs, small) end
    return fs
end

local ClassColor = ns.ClassColor

local function Left(expires, now)
    if not expires or expires == 0 then return "" end
    local minutes = max(0, ceil((expires - now) / 60))
    if minutes == 0 then return "0m" end
    return ns.Duration(minutes * 60)
end

-- A member's tooltip: each column's buff and the time it has left, or that it's missing.
local function LineEnter(l)
    local row, v = l.row, l.view
    if not row then return end
    local now = GetTime()
    GameTooltip:SetOwner(l, "ANCHOR_RIGHT")
    GameTooltip:AddLine(row.name, ClassColor(row.class))
    if row.state then
        GameTooltip:AddLine(STATES[row.state], GREY[1], GREY[2], GREY[3])
    else
        for _, c in ipairs(v.ctx.cols) do
            local key = c.key
            if key == "durability" then
                if row.durability then GameTooltip:AddDoubleLine(c.name, row.durability .. "%", 1, 1, 1, 1, 1, 1) end
            elseif key == "resist" then
                local value = row.resist and row.resist[v.ctx.school]
                if value then GameTooltip:AddDoubleLine(c.name, value, 1, 1, 1, 1, 1, 1) end
            elseif c.multi then
                for _, kind in ipairs(c.kinds) do
                    if row.multi[kind] then
                        GameTooltip:AddDoubleLine(row.multiName[kind], Left(row.multi[kind], now), 1, 1, 1, 1, 1, 1)
                    end
                end
                if Missing(row, c, v.ctx) then GameTooltip:AddDoubleLine(c.name, "Missing", 1, 1, 1, RED[1], RED[2], RED[3]) end
            elseif key == "flask" and not row.t.flask and row.elixirs > 0 then
                for i = 1, row.elixirs do GameTooltip:AddLine(row.elixirNames[i], 1, 1, 1) end
            elseif row.t[key] then
                GameTooltip:AddDoubleLine(row.label[key] or c.name, Left(row.t[key], now), 1, 1, 1, 1, 1, 1)
            elseif Missing(row, c, v.ctx) then
                GameTooltip:AddDoubleLine(c.name, "Missing", 1, 1, 1, RED[1], RED[2], RED[3])
            end
        end
    end
    GameTooltip:Show()
end

-- A column's tooltip: who's missing it.
local function HeadEnter(head)
    local v, c = head.view, head.col
    if not c then return end
    GameTooltip:SetOwner(head, "ANCHOR_TOP")
    GameTooltip:AddLine(c.name)
    local key = c.key
    if key == "durability" then
        GameTooltip:AddLine("The most worn item. Shows for members with this tweak on.", 1, 1, 1, true)
    elseif key == "resist" then
        GameTooltip:AddLine("Shows for members with this tweak on.", 1, 1, 1, true)
    elseif c.info then
        local names = {}
        for _, row in ipairs(v.rows or {}) do
            if row.t[key] or row.count[key] then names[#names + 1] = row.name end
        end
        GameTooltip:AddLine(#names == 0 and "Nobody has one." or table.concat(names, ", "), 1, 1, 1, true)
    else
        local names = {}
        for _, row in ipairs(v.rows or {}) do
            if Missing(row, c, v.ctx) then names[#names + 1] = row.name end
        end
        if #names == 0 then
            GameTooltip:AddLine("Nobody is missing it.", 1, 1, 1)
        else
            GameTooltip:AddLine("Missing: " .. table.concat(names, ", "), RED[1], RED[2], RED[3], true)
            if v.canReport then GameTooltip:AddLine("Click to say it in chat.", GREY[1], GREY[2], GREY[3]) end
        end
    end
    GameTooltip:Show()
end

local function HideTooltip(frame) if GameTooltip:IsOwned(frame) then GameTooltip:Hide() end end

local function HeadClick(head, button)
    if button == "LeftButton" and head.view.canReport then R:Report(head.col) end
end

local function PaintWindowChrome(v, p)
    local W = ns.Widgets
    local C = W.C
    local win, border, accent = C.window, C.border, C.accent
    v.bg:SetColorTexture(win[1], win[2], win[3], p and p.background or 0.92)
    v.edges:SetColor(border[1], border[2], border[3], border[4] or 1)
    v.bar:SetStatusBarColor(accent[1], accent[2], accent[3], 1)
end

local function NewWindow(parent, name)
    local W = ns.Widgets
    local C = W.C
    local v = CreateFrame("Frame", name, parent)
    v.texts, v.smallTexts, v.lines, v.heads = {}, {}, {}, {}
    v.bg = v:CreateTexture(nil, "BACKGROUND")
    v.bg:SetAllPoints()
    v.edges = ns.CreateEdges(v, "BORDER")
    v.titleBg = W.Fill(v, C.titlebar, "BACKGROUND", 1)
    v.title = NewText(v, v, "LEFT")
    v.count = NewText(v, v, "RIGHT")
    v.count.hstFormat = "%d/%d ready"
    v.bar = CreateFrame("StatusBar", nil, v)
    v.bar:SetStatusBarTexture(ns.WHITE)
    v.bar:SetHeight(2)
    v.bar:Hide()
    v.close = CreateFrame("Button", nil, v)
    v.close:SetSize(16, 16)
    v.close.icon = W.CloseIcon(v.close, 10, C.muted)
    v.close:SetScript("OnEnter", function(b) W.Paint(b.icon, C.bright) end)
    v.close:SetScript("OnLeave", function(b) W.Paint(b.icon, C.muted) end)
    PaintWindowChrome(v, R.db and R.db.profile)
    W.OnTheme(function() PaintWindowChrome(v, R.db and R.db.profile) end)
    return v
end

local function Line(v, i)
    local l = v.lines[i]
    if l then return l end
    local W = ns.Widgets
    l = CreateFrame("Frame", nil, v)
    l.view, l.cells = v, {}
    l.stripe = W.Fill(l, W.C.rowOdd, "BACKGROUND", 1)
    l.stripe:SetAllPoints()
    l.mark = l:CreateTexture(nil, "ARTWORK")
    l.name = NewText(v, l, "LEFT")
    l.note = NewText(v, l, "LEFT")
    l.note:SetTextColor(GREY[1], GREY[2], GREY[3])
    l:EnableMouse(true)
    l:SetScript("OnEnter", LineEnter)
    l:SetScript("OnLeave", HideTooltip)
    v.lines[i] = l
    return l
end

local function Cell(v, l, key)
    local cell = l.cells[key]
    if cell then return cell end
    cell = { icons = {} }
    cell.tint = l:CreateTexture(nil, "BACKGROUND", nil, 2)
    cell.tint:SetColorTexture(0.9, 0.16, 0.16, 0.3)
    cell.tint:Hide()
    cell.icon = l:CreateTexture(nil, "ARTWORK")
    cell.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    cell.icon:Hide()
    if key == "durability" or key == "resist" then
        cell.text = NewText(v, l, "CENTER")
        cell.text.hstFormat = key == "durability" and "%d%%" or "%d"
    else
        cell.text = NewText(v, l, "RIGHT", true)
    end
    cell.text:Hide()
    l.cells[key] = cell
    return cell
end

local function ClearCell(cell)
    ShowTexture(cell.icon, nil)
    ShowNumber(cell.text, nil)
    ShowFlag(cell.tint, false)
    for i = 1, #cell.icons do ShowTexture(cell.icons[i], nil) end
end

local function Head(v, key)
    local head = v.heads[key]
    if head then return head end
    head = CreateFrame("Frame", nil, v)
    head.view = v
    head.icon = head:CreateTexture(nil, "ARTWORK")
    head.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    head.icon:SetAllPoints()
    head.text = NewText(v, head, "RIGHT", true)
    head.text:SetPoint("BOTTOMRIGHT", 3, -2)
    head.text:Hide()
    head:EnableMouse(true)
    head:SetScript("OnEnter", HeadEnter)
    head:SetScript("OnLeave", HideTooltip)
    head:SetScript("OnMouseUp", HeadClick)
    v.heads[key] = head
    return head
end

-- The window's fonts, colors and sizes, from the settings; the next draw lays it out again.
local function Style(v, p)
    v.fontPath, v.flags = ns.Media("font", p.font), ns.OutlineFlags(p.outline)
    v.fontSize, v.smallSize = p.fontSize, max(8, p.fontSize - 2)
    for _, fs in ipairs(v.texts) do FontOf(v, fs) end
    for _, fs in ipairs(v.smallTexts) do FontOf(v, fs, true) end
    v.edges:Layout(v, 1)
    PaintWindowChrome(v, p)
    v.rowH = p.fontSize + 6
    v.mask = nil
    for _, l in ipairs(v.lines) do l.nameRow, l.nameText = nil, nil end
end

local function SetName(l, row)
    if l.nameRow == row and l.nameText == row.name then return end
    l.nameRow, l.nameText = row, row.name
    l.name:SetText(row.name)
    l.name:SetTextColor(ClassColor(row.class))
end

-- Places the header, columns and a line per row.
local function Layout(v, rows, ctx)
    local rowH, fs = v.rowH, v.fontSize
    local markW, iconSize, small = rowH - 3, rowH - 3, rowH - 5
    local nameW = fs * 4
    for i, row in ipairs(rows) do
        local l = Line(v, i)
        SetName(l, row)
        nameW = max(nameW, (l.name.GetUnboundedStringWidth or l.name.GetStringWidth)(l.name))
    end
    nameW = min(ceil(nameW), fs * 10)

    local titleH = fs + 12
    v.titleBg:ClearAllPoints()
    v.titleBg:SetPoint("TOPLEFT", 1, -1)
    v.titleBg:SetPoint("TOPRIGHT", -1, -1)
    v.titleBg:SetHeight(titleH - 1)
    v.title:ClearAllPoints()
    v.title:SetPoint("LEFT", v, "TOPLEFT", PAD + 2, -titleH / 2)
    v.close:ClearAllPoints()
    v.close:SetPoint("RIGHT", v, "TOPRIGHT", -4, -titleH / 2)
    v.count:ClearAllPoints()
    v.count:SetPoint("RIGHT", v.close, "LEFT", -2, 0)
    v.title:SetPoint("RIGHT", v.count, "LEFT", -8, 0)
    v.bar:ClearAllPoints()
    v.bar:SetPoint("TOPLEFT", 1, -titleH)
    v.bar:SetPoint("TOPRIGHT", -1, -titleH)

    -- Columns, left to right after the names.
    local x0 = PAD + markW + 4 + nameW + 8
    local x = x0
    local colX, colW = v.colX or {}, v.colW or {}
    v.colX, v.colW = colX, colW
    for _, c in ipairs(ctx.cols) do
        local w = rowH + 3
        if c.multi then w = ctx.slots[c.key] * (small + 1) + 3
        elseif c.key == "durability" then w = fs * 3 + 4
        elseif c.key == "resist" then w = fs * 2 + 6 end
        colX[c.key], colW[c.key] = x, w
        x = x + w + 2
    end
    local width = max(x - 2 + PAD, fs * 14)

    local headH = rowH
    local headY = -(titleH + 4)
    for key, head in pairs(v.heads) do
        if not ctx.shown[key] then head:Hide() end
    end
    for _, c in ipairs(ctx.cols) do
        local head = Head(v, c.key)
        head.col = c
        local size = rowH - 2
        head:SetSize(size, size)
        head:ClearAllPoints()
        head:SetPoint("CENTER", v, "TOPLEFT", colX[c.key] + colW[c.key] / 2, headY - headH / 2)
        ShowTexture(head.icon, c.file)
        head:SetShown(not v.min)
    end

    local y = headY - headH - 3
    local group
    for i, row in ipairs(rows) do
        if group and row.group ~= group then y = y - GROUP_GAP end
        group = row.group
        local l = v.lines[i]
        l:ClearAllPoints()
        l:SetPoint("TOPLEFT", v, "TOPLEFT", 1, y)
        l:SetPoint("RIGHT", v, "RIGHT", -1, 0)
        l:SetHeight(rowH)
        ShowFlag(l.stripe, i % 2 == 1)
        l.mark:SetSize(markW, markW)
        l.mark:ClearAllPoints()
        l.mark:SetPoint("LEFT", PAD - 1, 0)
        l.name:ClearAllPoints()
        l.name:SetPoint("LEFT", PAD - 1 + markW + 4, 0)
        l.name:SetWidth(nameW)
        l.note:ClearAllPoints()
        l.note:SetPoint("LEFT", x0 - 1, 0)
        for key, cell in pairs(l.cells) do
            if not ctx.shown[key] then ClearCell(cell) end
        end
        for _, c in ipairs(ctx.cols) do
            local key = c.key
            local cell = Cell(v, l, key)
            local cx, w = colX[key] - 1, colW[key]
            cell.tint:ClearAllPoints()
            cell.tint:SetPoint("TOPLEFT", l, "TOPLEFT", cx, -1)
            cell.tint:SetSize(w, rowH - 2)
            cell.icon:SetSize(iconSize, iconSize)
            cell.icon:ClearAllPoints()
            cell.icon:SetPoint("CENTER", l, "LEFT", cx + w / 2, 0)
            cell.text:ClearAllPoints()
            if key == "durability" or key == "resist" then
                cell.text:SetPoint("CENTER", l, "LEFT", cx + w / 2, 0)
            elseif c.multi then
                local slots = ctx.slots[key]
                cell.text:SetPoint("BOTTOMRIGHT", l, "BOTTOMLEFT", cx + w + 1, -1)
                for j = 1, slots do
                    local icon = cell.icons[j]
                    if not icon then
                        icon = l:CreateTexture(nil, "ARTWORK")
                        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                        icon:Hide()
                        cell.icons[j] = icon
                    end
                    icon:SetSize(small, small)
                    icon:ClearAllPoints()
                    icon:SetPoint("LEFT", l, "LEFT", cx + 2 + (j - 1) * (small + 1), 0)
                end
                for j = slots + 1, #cell.icons do ShowTexture(cell.icons[j], nil) end
            else
                cell.text:SetPoint("BOTTOMRIGHT", cell.icon, "BOTTOMRIGHT", 3, -2)
            end
        end
        l:SetShown(not v.min)
        y = y - rowH
    end
    for i = #rows + 1, #v.lines do v.lines[i]:Hide() end
    v:SetSize(floor(width + 0.5), v.min and titleH + 3 or floor(-y + PAD + 0.5))
end

local function PaintCell(cell, row, c, now, p, ctx)
    local key = c.key
    if row.state then return ClearCell(cell) end
    if key == "durability" then
        local d = row.durability
        ShowNumber(cell.text, d, d and (d < 30 and RED or d < 60 and YELLOW or WHITE))
        return
    end
    if key == "resist" then
        ShowNumber(cell.text, row.resist and row.resist[ctx.school], WHITE)
        return
    end
    if c.multi then
        local n, soonest = 0, nil
        for _, kind in ipairs(c.kinds) do
            local expires = row.multi[kind]
            if expires then
                n = n + 1
                local icon = cell.icons[n]
                if icon then ShowTexture(icon, row.multiIcon[kind] or c.file) end
                soonest = Soonest(soonest, expires)
            end
        end
        for j = n + 1, #cell.icons do ShowTexture(cell.icons[j], nil) end
        ShowNumber(cell.text, MinutesLeft(soonest, now, p), YELLOW)
        ShowFlag(cell.tint, Missing(row, c, ctx))
        return
    end
    local expires, file, number, color = row.t[key], nil, nil, YELLOW
    if expires then
        file = row.icon[key] or c.file
        number = MinutesLeft(expires, now, p)
    elseif key == "flask" and row.elixirs > 0 then
        file, number, color = row.icon.elixir or c.file, row.elixirs, WHITE
    end
    ShowTexture(cell.icon, file)
    ShowNumber(cell.text, number, color)
    ShowFlag(cell.tint, not file and Missing(row, c, ctx))
end

-- Draws rows (laid out by Layout) as they are now. title, when given, replaces the title.
local function Paint(v, p, rows, ctx, now, checking)
    v.rows, v.ctx = rows, ctx
    local ready = 0
    for i, row in ipairs(rows) do
        local l = v.lines[i]
        l.row = row
        SetName(l, row)
        if row.status == "ready" then ready = ready + 1 end
        ShowTexture(l.mark, STATUS[row.status])
        local dim = row.state ~= nil
        if l.dim ~= dim then
            l.dim = dim
            l.name:SetAlpha(dim and 0.45 or 1)
        end
        ShowText(l.note, row.state and STATES[row.state] or nil)
        for _, c in ipairs(ctx.cols) do PaintCell(l.cells[c.key], row, c, now, p, ctx) end
    end
    for _, c in ipairs(ctx.cols) do
        local missing = 0
        for _, row in ipairs(rows) do
            if Missing(row, c, ctx) then missing = missing + 1 end
        end
        ShowNumber(v.heads[c.key].text, missing > 0 and missing or nil, RED)
    end
    if checking ~= nil then
        if v.ready ~= ready or v.total ~= #rows then
            v.ready, v.total = ready, #rows
            v.count:SetFormattedText(v.count.hstFormat, ready, #rows)
        end
        ShowFlag(v.count, true)
    else
        ShowFlag(v.count, false)
    end
end

---------------------------------------------------------------------------
-- Samples: a group of ten for Play sample and Edit Mode, the first five for the settings preview. Each: name, class,
-- group, its answer and when (seconds into the check), its buffs (minutes left), blessings and durability.
---------------------------------------------------------------------------
local PHYSICAL, CASTER = { 3, 1, 4, 5 }, { 3, 2, 4, 5 }
local SAMPLES = {
    { "Aldric", "WARRIOR", 1, "ready", 1, food = 41, flask = 95, fort = 48, mark = 52, bless = 4, world = 2,
        resist = 214, durability = 92 },
    { "Brenna", "PRIEST", 1, "ready", 2, food = 38, elixirs = 2, fort = 48, spirit = 30, mark = 52, intellect = 3,
        bless = 3, world = 3, soulstone = 28, durability = 100 },
    { "Corwin", "MAGE", 1, "notready", 4, elixirs = 1, fort = 48, intellect = 55, bless = 2, durability = 23 },
    { "Daela", "DRUID", 1, "ready", 3, food = 40, flask = 80, fort = 2, spirit = 30, mark = 52, intellect = 55,
        bless = 4, world = 1, resist = 96, durability = 77 },
    { "Eamon", "PALADIN", 1, "waiting", nil, food = 22, fort = 48, mark = 52, intellect = 55, bless = 3, durability = 54 },
    { "Fenna", "ROGUE", 2, "ready", 2, food = 44, elixirs = 2, fort = 48, mark = 50, bless = 3, durability = 88 },
    { "Garrick", "HUNTER", 2, "ready", 5, mark = 50, intellect = 55, bless = 4, durability = 45 },
    { "Hollis", "WARLOCK", 2, "waiting", nil, state = "offline" },
    { "Isolde", "PRIEST", 2, "ready", 6, food = 39, flask = 70, fort = 48, spirit = 30, mark = 50, intellect = 55,
        bless = 4, durability = 81 },
    { "Jorund", "WARRIOR", 2, "ready", 3, state = "far" },
}
local ELIXIR_SAMPLES = { 17538, 17539 }
local WORLD_SAMPLES = { 101, 104, 103 } -- Rallying Cry, Songflower Serenade, Spirit of Zandalar

-- Sample rows as they'd be at the start of a check (answered: as at its end), their buffs counted from now.
local function SampleRows(list, count, now, answered)
    for i = 1, count do
        local s = SAMPLES[i]
        local row = list[i] or NewRow()
        list[i] = row
        row.name, row.class, row.group, row.answer, row.at = s[1], s[2], s[3], s[4], s[5]
        row.status = answered and s[4] or (s[5] == 0 and s[4]) or "waiting"
        row.state, row.durability, row.me, row.sample = s.state, s.durability, i == 1, true
        wipe(row.t); wipe(row.multi); wipe(row.count); wipe(row.elixirNames)
        for _, c in ipairs(COLUMNS) do
            local minutes = s[c.key]
            if minutes and not c.multi and (not c.info or c.key == "soulstone") then
                row.t[c.key], row.icon[c.key], row.label[c.key] = now + minutes * 60, c.file, nil
            end
        end
        if s.flask then row.icon.flask = SpellIcon(17626) or nil end
        row.elixirs = s.elixirs or 0
        for j = 1, row.elixirs do
            row.elixirNames[j] = SpellName(ELIXIR_SAMPLES[j]) or "Elixir"
            row.t.elixir, row.icon.elixir = now + 50 * 60, SpellIcon(ELIXIR_SAMPLES[1])
        end
        local kinds = MANA[s[2]] and CASTER or PHYSICAL
        for j = 1, s.bless or 0 do
            local kind = kinds[j]
            row.multi[kind] = now + (j == 1 and 12 or 40) * 60
            row.multiIcon[kind] = SpellIcon(BLESSINGS[kind][2])
            row.multiName[kind] = SpellName(BLESSINGS[kind][2])
            row.count.blessings = j
        end
        for j = 1, s.world or 0 do
            local kind = WORLD_SAMPLES[j]
            local id = WORLD[kind - 100]
            row.multi[kind], row.multiIcon[kind], row.multiName[kind] = now + (70 + j * 10) * 60,
                SpellIcon(id), SpellName(id)
            row.count.world = j
        end
        if s.resist then
            row.resist = row.resist or {}
            for school = 2, 6 do row.resist[school] = s.resist end
        else
            row.resist = nil
        end
    end
    for i = #list, count + 1, -1 do list[i] = nil end
    return list
end

---------------------------------------------------------------------------
-- The live window
---------------------------------------------------------------------------
local RAID, PARTY = {}, {}
for i = 1, 40 do RAID[i] = "raid" .. i end
for i = 1, 4 do PARTY[i] = "party" .. i end

local rows = {}        -- shown, in order
local rowByGuid = {}   -- live rows by member
local byUnit = {}      -- live rows by unit token (raidN or partyN, and player)
local pool = {}
local ctx = NewContext()
R.durability = {}      -- [guid] = percent, from this check's messages and your own
R.resist = {}          -- [guid] = resistances by school number, the same way

local function SortRows(a, b)
    if a.group ~= b.group then return a.group < b.group end
    return a.index < b.index
end

local function Release(row)
    row.status, row.state, row.hidden, row.durability, row.resist, row.sample, row.me = nil, nil, nil, nil, nil, nil, nil
    -- The next member to get the row may not be read at once (offline, dead, far).
    wipe(row.t); wipe(row.inst); wipe(row.multi); wipe(row.count); wipe(row.elixirNames)
    row.elixirs = 0
    pool[#pool + 1] = row
end

local function ClearRows()
    for i = #rows, 1, -1 do
        if not rows[i].sample then Release(rows[i]) end
        rows[i] = nil
    end
    wipe(rowByGuid)
    wipe(byUnit)
end

-- The group's members, in group order. Members already listed keep what was read.
function R:Roster()
    local stamp = (self.stamp or 0) + 1
    self.stamp = stamp
    wipe(rows)
    wipe(byUnit)
    local me = UnitGUID("player")
    local raid = IsInRaid()
    local count = raid and GetNumGroupMembers() or 5
    for i = 1, count do
        local unit = raid and RAID[i] or (i == 1 and "player" or PARTY[i - 1])
        local guid = UnitExists(unit) and UnitGUID(unit)
        if not IsSecret(guid) and guid then
            local row = rowByGuid[guid]
            if not row then
                row = table.remove(pool) or NewRow()
                row.dirty, row.guid = true, guid
                rowByGuid[guid] = row
            end
            row.unit, row.index, row.stamp, row.me = unit, i, stamp, guid == me or nil
            local name = UnitName(unit)
            row.name = not IsSecret(name) and name or row.name or "?"
            local _, class = UnitClass(unit)
            row.class = not IsSecret(class) and class or nil
            local group = 1
            if raid then
                local _, _, subgroup = GetRaidRosterInfo(i)
                if not IsSecret(subgroup) and type(subgroup) == "number" then group = subgroup end
            end
            row.group = group
            rows[#rows + 1] = row
            byUnit[unit] = row
            if row.me then byUnit.player = row end
        end
    end
    for guid, row in pairs(rowByGuid) do
        if row.stamp ~= stamp then
            rowByGuid[guid] = nil
            Release(row)
        end
    end
    table.sort(rows, SortRows)
    self.relayout, self.dirty = true, true
end

-- Members whose buffs can't be read (offline, dead, out of sight, or hidden by the game), and back again.
function R:UpdateStates()
    local hiding = self.restricted
    for _, row in ipairs(rows) do
        if row.hidden and not hiding then row.hidden, row.dirty = nil, true end
        local state = UnitState(row.unit) or (row.hidden and "hidden") or nil
        if state ~= row.state then
            if row.state and not state then row.dirty = true end
            row.state = state
        end
    end
end

function R:Statuses()
    if not (self.checking and GetReadyCheckStatus) then return end
    for _, row in ipairs(rows) do
        local status = GetReadyCheckStatus(row.unit)
        if not IsSecret(status) and status and STATUS[status] then row.status = status end
    end
end

-- Reads rows that changed and draws the window.
function R:Refresh()
    self.dirty = false
    local f, p = self.frame, self.db.profile
    if not (f and f:IsShown()) then return end
    local live = self.mode == "check" or self.mode == "buffs"
    if live then
        local durability = self.durability
        for _, row in ipairs(rows) do
            if row.dirty and (not row.state or row.state == "hidden") then
                Scan(row)
                if row.hidden then row.state = "hidden" elseif row.state == "hidden" then row.state = nil end
            end
            row.durability, row.resist = durability[row.guid], self.resist[row.guid]
        end
    end
    Context(rows, p, ctx)
    if f.mask ~= ctx.mask or self.relayout then
        self.relayout = false
        f.mask = ctx.mask
        Layout(f, rows, ctx)
        self:Place()
    end
    Paint(f, p, rows, ctx, GetTime(), self.mode ~= "buffs" or nil)
end

local function OnUpdate(f, elapsed)
    local self = R
    local now = GetTime()
    if self.checking and self.endTime then
        local left = self.endTime - now
        f.bar:SetValue(left > 0 and left or 0)
        if self.mode == "sample" then
            for _, row in ipairs(rows) do
                if row.status == "waiting" and row.at and now - self.started >= row.at then
                    row.status, self.dirty = row.answer, true
                end
            end
            if left <= 0 then self:Finish() end
        end
    end
    f.tick = f.tick + elapsed
    if f.tick >= 1 then
        f.tick = 0
        if self.mode == "check" or self.mode == "buffs" then self:UpdateStates() end
        if not f.min then self.dirty = true end -- minutes left move on
        if self.closeAt and now >= self.closeAt and not f:IsMouseOver() then return self:Close() end
    end
    if self.dirty then self:Refresh() end
end

local LIVE_EVENTS = { "UNIT_AURA", "GROUP_ROSTER_UPDATE", "CHAT_MSG_ADDON", "UPDATE_INVENTORY_DURABILITY",
    "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "ADDON_RESTRICTION_STATE_CHANGED", "PLAYER_ENTERING_WORLD" }
function R:ListenLive(on)
    if (self.live or false) == on or not self.events then return end
    self.live = on
    for _, event in ipairs(LIVE_EVENTS) do
        if on then pcall(self.events.RegisterEvent, self.events, event) else self.events:UnregisterEvent(event) end
    end
end

function R:CreateWindow()
    local f = NewWindow(UIParent, "HastesSuperTweaksReadyCheck")
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:Hide()
    f.tick = 0
    f.canReport = true
    f.close:SetScript("OnClick", function() R:Close() end)
    -- The title, up to the close button.
    f.header = CreateFrame("Button", nil, f)
    f.header:SetPoint("TOPLEFT", f.titleBg)
    f.header:SetPoint("BOTTOMRIGHT", f.titleBg, "BOTTOMRIGHT", -21, 0)
    f.header:SetScript("OnClick", function() R:Minimize(not R.db.profile.minimized) end)
    f.header:SetScript("OnEnter", function() ns.Widgets.Paint(f.titleBg, ns.Widgets.C.hover) end)
    f.header:SetScript("OnLeave", function() ns.Widgets.Paint(f.titleBg, ns.Widgets.C.titlebar) end)
    f:SetScript("OnUpdate", OnUpdate)
    -- Escape closes it, as it does the game's windows. Hidden with the whole UI (Alt+Z, cinematic), keep it open.
    f:SetScript("OnHide", function() if not f:IsShown() and R.mode then R:Close() end end)
    if UISpecialFrames then table.insert(UISpecialFrames, f:GetName()) end
    Style(f, self.db.profile)
    self.frame = f
    return f
end

function R:Place()
    local f, p = self.frame, self.db.profile
    if not f then return end
    f:ClearAllPoints()
    f:SetPoint("TOP", UIParent, "CENTER", p.x, p.y)
end

-- Shrinks the window to its title and bar, or back. Edit Mode always shows it whole.
function R:Minimize(on)
    self.db.profile.minimized = on
    local f = self.frame
    if not f then return end
    f.min = on and self.mode ~= "edit"
    self.relayout = true
    if f:IsShown() then self:Refresh() end
end

-- Your own durability and resistances, as members with this tweak on send theirs.
function R:Mine(me)
    self.durability[me] = MyDurability()
    local resist = self.resist[me] or {}
    for school = 2, 6 do resist[school] = MyResistance(school) end
    self.resist[me] = resist
end

-- Opens the window: "check" for a ready check (seconds long), "buffs" without one, "sample" for Play sample, "edit"
-- for Edit Mode.
function R:Open(mode, initiator, seconds)
    Build()
    local f = self.frame or self:CreateWindow()
    if self.mode then ClearRows() end
    self.mode, self.closeAt, self.started = mode, nil, GetTime()
    local live = mode == "check" or mode == "buffs"
    self:ListenLive(live)
    if live then
        -- Where auras are hidden, the aura event's own payload is hidden with them (see Aura).
        self.restricted = AurasAreHidden()
        local me = UnitGUID("player")
        if not IsSecret(me) and me then self:Mine(me) end
        self:Roster()
        self:UpdateStates()
    else
        SampleRows(rows, #SAMPLES, GetTime(), mode == "edit")
    end
    -- A check counts answers even when the game doesn't say how long it runs.
    local timed = type(seconds) == "number" and seconds > 0
    self.checking = mode == "check" or (mode == "sample" and timed)
    self.endTime = timed and GetTime() + seconds or nil
    if timed then
        f.bar:SetMinMaxValues(0, seconds)
        f.bar:SetValue(seconds)
    end
    f.bar:SetShown(self.endTime ~= nil)
    if mode == "buffs" then
        f.title:SetText("Buffs")
    elseif mode == "check" and (IsSecret(initiator) or type(initiator) == "string" and initiator ~= "") then
        -- The name may be hidden from addons (in some instances); the window can still show it.
        f.title:SetFormattedText("Ready check  |cff9e9e9e%s|r", initiator)
    else
        f.title:SetText("Ready check")
    end
    self:Statuses()
    f.min = self.db.profile.minimized and mode ~= "edit"
    self.relayout = true
    f:Show()
    self:Refresh()
end

function R:Close()
    local f = self.frame
    self.mode, self.checking, self.closeAt = nil, false, nil
    self:ListenLive(false)
    ClearRows()
    if f then
        f.mask = nil
        f:Hide()
    end
    if self.editMode and self:IsEnabled() then self:Open("edit") end
end

-- The check ended: whoever didn't answer isn't ready. The window stays as long as chosen, and while pointed at.
function R:Finish()
    if not self.checking then return end
    self.checking = false
    for _, row in ipairs(rows) do
        if row.status == "waiting" then row.status = "notready" end
    end
    if self.frame then self.frame.bar:Hide() end
    self.closeAt = GetTime() + self.db.profile.keep
    self.dirty = true
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
-- Whether this check gets a window, by the settings.
function R:ShouldShow()
    local p = self.db.profile
    if not IsInRaid() and not p.party then return false end
    if p.showFor == "lead" then
        local lead, assist = UnitIsGroupLeader("player"), UnitIsGroupAssistant("player")
        if not IsSecret(lead) and lead then return true end
        return not IsSecret(assist) and assist and true or false
    end
    return true
end

-- Sends your durability and resistances (fire, nature, frost, shadow, arcane) to the group, for their windows.
function R:Share()
    if not self.db.profile.share then return end
    local me, channel = UnitGUID("player"), GroupChannel()
    if IsSecret(me) or not me or not channel then return end
    pcall(C_ChatInfo.SendAddonMessage, PREFIX, ("d:%s:%d:%d:%d:%d:%d:%d"):format(me, MyDurability(), MyResistance(2),
        MyResistance(3), MyResistance(4), MyResistance(5), MyResistance(6)), channel)
end

-- Says in group chat who lacks what a column counts (outside a group, or for a sample, in your own chat). Chat lines
-- hold 255 characters: the names go on as many as they need.
function R:Report(c)
    if not c or c.info then return end
    local names = {}
    for _, row in ipairs(rows) do
        if Missing(row, c, ctx) then names[#names + 1] = row.name end
    end
    if #names == 0 then return end
    local channel = (self.mode == "check" or self.mode == "buffs") and GroupChannel() or nil
    local send = C_ChatInfo.SendChatMessage
    local say = (c.say or ("Missing " .. c.name)) .. ": "
    local line = say .. names[1]
    for i = 2, #names + 1 do
        local name = names[i]
        if not name or #line + 2 + #name > 250 then
            if channel then pcall(send, line, channel) else HST:Print(line) end
            line = name and say .. name
        else
            line = line .. ", " .. name
        end
    end
end

function R:Start(initiator, seconds)
    self:Share()
    if not self:ShouldShow() then return end
    if IsSecret(seconds) or type(seconds) ~= "number" then
        seconds = GetReadyCheckTimeLeft and GetReadyCheckTimeLeft()
        if IsSecret(seconds) then seconds = nil end
    end
    wipe(self.durability)
    wipe(self.resist)
    self:Open("check", initiator, seconds)
end

local function Counted(inst, list)
    if not list then return false end
    for i = 1, #list do
        local id = list[i]
        if not IsSecret(id) and inst[id] then return true end
    end
    return false
end

-- Asked on the frame after a restriction or a fight begins or ends, by which time the game has switched over.
local function ReadRestriction()
    local was = R.restricted
    R.restricted = AurasAreHidden()
    -- Rows put aside while the game was hiding auras are read again as soon as it stops.
    if was and not R.restricted and R.mode then
        R:UpdateStates()
        R.dirty = true
    end
end

-- An aura change matters when it's a buff counted, or one counted changed or went.
function R:Aura(unit, info)
    local row = byUnit[unit]
    if not row or row.dirty or (row.state and row.state ~= "hidden") then return end
    -- Where the game hides auras it hands this event its change hidden too, and even testing a field of that is
    -- an error. Rather than ask about every value carried here, the row is read again whole on the next frame,
    -- and that read asks (see Scan). self.restricted comes from the game itself, so a change outside all that
    -- costs nothing.
    if self.restricted then
        -- A row already known to be unreadable stays that way until the game lets go; UpdateStates reads it again
        -- each second. One that was readable is read whole, since the change itself can't be looked at.
        if row.state ~= "hidden" then row.dirty, self.dirty = true, true end
        return
    end
    if not info or info.isFullUpdate then
        row.dirty, self.dirty = true, true
        return
    end
    local added = info.addedAuras
    if added then
        for i = 1, #added do
            local aura = added[i]
            local id, name = aura.spellId, aura.name
            if IsSecret(id) or IsSecret(name) or byID[id] or byName[name] then
                row.dirty, self.dirty = true, true
                return
            end
        end
    end
    if Counted(row.inst, info.updatedAuraInstanceIDs) or Counted(row.inst, info.removedAuraInstanceIDs) then
        row.dirty, self.dirty = true, true
    end
end

function R:Message(prefix, text)
    if IsSecret(prefix) or prefix ~= PREFIX or IsSecret(text) or type(text) ~= "string" then return end
    local guid, percent, fire, nature, frost, shadow, arcane =
        text:match("^d:([^:]+):(%d+):(%d+):(%d+):(%d+):(%d+):(%d+)$")
    if not (guid and rowByGuid[guid]) then return end
    self.durability[guid] = min(100, tonumber(percent))
    local resist = self.resist[guid] or {}
    resist[2], resist[3], resist[4], resist[5], resist[6] = tonumber(fire), tonumber(nature), tonumber(frost),
        tonumber(shadow), tonumber(arcane)
    self.resist[guid] = resist
    self.dirty = true
end

ns.Listen(R, { "READY_CHECK", "READY_CHECK_CONFIRM", "READY_CHECK_FINISHED" }, function(self, event, a, b)
    if event == "UNIT_AURA" then
        self:Aura(a, b)
    elseif event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED"
        or event == "ADDON_RESTRICTION_STATE_CHANGED" or event == "PLAYER_ENTERING_WORLD" then
        -- Each of these comes before the game has switched over ("won't be enforced until event dispatch has
        -- completed"), so asking now gives the state that is about to end. Until the next frame says otherwise,
        -- auras are taken to be hidden, which costs a whole-row read rather than an error (see Aura).
        self.restricted = true
        C_Timer.After(0, ReadRestriction)
    elseif event == "READY_CHECK" then
        self:Start(a, b)
    elseif event == "READY_CHECK_CONFIRM" then
        if self.mode == "check" and self.checking then
            self:Statuses()
            self.dirty = true
        end
    elseif event == "READY_CHECK_FINISHED" then
        if self.mode == "check" then self:Finish() end
    elseif event == "GROUP_ROSTER_UPDATE" then
        self:Roster()
        self:UpdateStates()
        self:Statuses()
    elseif event == "CHAT_MSG_ADDON" then
        self:Message(a, b)
    elseif event == "UPDATE_INVENTORY_DURABILITY" then
        local me = UnitGUID("player")
        if not IsSecret(me) and me then
            self:Mine(me)
            self.dirty = true
        end
    end
end)
-- The addon message prefix, registered once.
local Listened = R.OnEnable
function R:OnEnable()
    Listened(self)
    if not self.prefix then
        self.prefix = true
        C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
    end
end

function R:OnListen()
    self.live = false
    self:Apply()
    self:UpdateEditMode()
end

function R:OnUnlisten()
    self.live = false
    if self.mode then self:Close() end
    self:UpdateEditMode(false)
end

-- Settings changed, or the profile did.
function R:Apply()
    if not self:IsEnabled() then return end
    local f = self.frame
    if not f then return end
    Style(f, self.db.profile)
    f.min = self.db.profile.minimized and self.mode ~= "edit"
    f.mask = nil
    self:Place()
    if f:IsShown() then self:Refresh() end
end

function R:PlaySample()
    if not self:IsEnabled() then return HST:Print("Turn on " .. self.info.name .. " to see it.") end
    if self.mode == "check" then return end
    self:Open("sample", nil, 12)
end

function R:CheckBuffs()
    if not self:IsEnabled() then return HST:Print("Turn on " .. self.info.name .. " to use it.") end
    if self.mode == "check" then return end
    self:Open("buffs")
end

HST.commands.ready = function(text)
    if (text or ""):lower():match("^%s*check") then return R:CheckBuffs() end
    HST:OpenSettings("ReadyCheck")
end

---------------------------------------------------------------------------
-- Edit Mode: while it's open the window shows a sample group to drag (see EditMode.lua). Its top stays put as the
-- group grows; Edit Mode works with its middle.
---------------------------------------------------------------------------
function R:EditFrame()
    if not self:IsEnabled() then return nil end
    return self.frame or self:CreateWindow()
end
function R:GetPosition()
    local p, f = self.db.profile, self.frame
    return p.x, p.y - (f and f:GetHeight() or 0) / 2
end
function R:SetPosition(x, y)
    local p = self.db.profile
    p.x, p.y = floor(x + 0.5), floor(y + self.frame:GetHeight() / 2 + 0.5)
end
function R:EditSize() return self.frame:GetWidth(), self.frame:GetHeight() end
function R:EditPlace(x, y)
    local f = self.frame
    f:ClearAllPoints()
    f:SetPoint("TOP", UIParent, "CENTER", x, y + f:GetHeight() / 2)
end
function R:ApplyEditMode()
    if self.editMode and not self.mode then
        self:Open("edit")
    elseif not self.editMode and self.mode == "edit" then
        self:Close()
    end
    self:Place()
end
ns.EditMode.Add(R)

---------------------------------------------------------------------------
-- Settings preview: the first five of the sample group, partway through a check.
---------------------------------------------------------------------------
function R.info.preview(frame)
    local W = ns.Widgets
    Build()
    local p = R.db.profile
    local v = frame.hstReadyCheck
    if not v then
        v = NewWindow(frame)
        v.close:EnableMouse(false)
        v.rows, v.ctx = {}, NewContext()
        v.parts = { v }
        frame.hstReadyCheck = v
    end
    Style(v, p)
    SampleRows(v.rows, 5, GetTime(), true)
    Context(v.rows, p, v.ctx)
    Layout(v, v.rows, v.ctx)
    v.title:SetText("Ready check")
    v.bar:SetMinMaxValues(0, 30)
    v.bar:SetValue(17)
    v.bar:Show()
    Paint(v, p, v.rows, v.ctx, GetTime(), true)
    v:SetScale(min(1, (W.PREVIEW_HEIGHT - 4) / v:GetHeight(), (W.PREVIEW_WIDTH - 4) / v:GetWidth()))
    W.Column(frame, v.parts)
end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------
function R:BuildOptions()
    local function apply() R:Apply() end
    local profile, option = ns.OptionsFor(R, apply)
    local columns = {}
    for i, c in ipairs(COLUMNS) do
        if c.key == "resist" then
            columns.resist = option("select", "resist", "Resistance", i, {
                values = { [""] = "Off", fire = "Fire", nature = "Nature", frost = "Frost", shadow = "Shadow",
                    arcane = "Arcane" },
                sorting = { "", "fire", "nature", "frost", "shadow", "arcane" },
                desc = "Shows for members with this tweak on." })
        else
            columns[c.key] = option("toggle", c.key, c.name, i, c.key == "durability"
                and { desc = "Shows for members with this tweak on." } or nil)
        end
    end
    return { name = R.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            window = ns.Section("Window", 1, {
                showFor = option("select", "showFor", "Show For", 1, { values = {
                    all = "Every ready check", lead = "Checks while you lead or assist" }, sorting = { "all", "lead" } }),
                party = option("toggle", "party", "Include Parties", 2,
                    { desc = "Also opens the ready check window in 5-player parties." }),
                keep = option("range", "keep", "Hold After (sec)", 3,
                    { min = 0, max = 60, step = 1,
                        desc = "Seconds to keep the window open after the ready check ends. 0: closes immediately." }),
                expiring = option("range", "expiring", "Low Buff Warn (min)", 4,
                    { min = 0, max = 30, step = 1,
                        desc = "Shows remaining minutes on buffs with less than this time left. 0: never." }),
                share = option("toggle", "share", "Share Durability", 5,
                    { desc = "Group members with this tweak on see it in their window." }),
                sample = { type = "execute", name = "Play sample", order = 6, func = function() R:PlaySample() end },
                check = { type = "execute", name = "Check Buffs", order = 7, func = function() R:CheckBuffs() end },
            }),
            columns = ns.Section("Columns", 2, columns),
            text = ns.Section("Text", 3, {
                font = ns.MediaOption(profile, "font", "font", "Font", 1, nil, apply),
                fontSize = option("range", "fontSize", "Size", 2, { min = 8, max = 20, step = 1 }),
                outline = option("select", "outline", "Outline", 3, ns.With({ desc = ns.OutlineDesc() },
                    ns.OutlineChoices("Drop shadow"))),
                background = option("range", "background", "Background opacity", 4,
                    { min = 0, max = 1, step = 0.05, isPercent = true }),
                reset = ns.ResetPositionOption(5, function()
                    local p = R.db.profile
                    p.x, p.y = defaults.x, defaults.y
                    apply()
                end),
            }),
        } },
    } }
end
