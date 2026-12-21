-- Dungeon Timer: a panel inside dungeons and raids with the run's time, each boss's kill time against your best, your
-- deaths, and the gold and loot the run gave.
-- The game has no run clock on WoW Forever, so the time is this tweak's own, counted from when you entered and saved
-- per character: a reload or a corpse run keeps it. Bosses come from the game's own encounter table
-- (DungeonTimerData.lua) and die by BOSS_KILL and ENCOUNTER_END, the only kill events the game still gives addons
-- inside. Scarlet Monastery, Blackrock Spire, Stratholme and Dire Maul keep their wings on one map: the wing comes from
-- the dungeon finder's dungeon, the room you're in (English room names only) or the last boss killed. A run ends as Instance Tracker's does: only a /reload or coming back as a ghost continues it, and any other
-- way in is a new run, unless Instance Tracker finds it's the copy of the run before. While Instance Tracker has a run
-- of this instance, its start time is used, so both show the same.
-- Away from instances this costs two events (entering the world, a new zone). Inside, the run's events add numbers
-- and the panel is drawn once a second, by a ticker that runs only while the panel shows a run: the clock each second,
-- and a row only when its number changed.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret = ns.IsSecret
local Widgets = ns.Widgets
local floor, max, min, abs = math.floor, math.max, math.min, math.abs

local I = ns.InstanceTracker
local D = { info = { name = "Dungeon Timer" } }
ns.DungeonTimer = D
I.Timer = D

local OLD_DEFAULTS = {
    dungeons = true, raids = false, onlyGroup = false, hideQuests = false,
    showBar = true, showBosses = false, showDeaths = false, showGold = true, showVendor = true, showAuction = false,
    targetBosses = true, texture = ns.GLOBAL_TEXTURE, border = 1, borderColor = { 0, 0, 0, 1 },
    font = "Inter Semi Bold", outline = "OUTLINE",
    locked = true, scale = 1, width = 220, height = 0, align = "RIGHT", x = nil, y = nil,
}
local TIMER_DEFAULTS = { enabled = false }
for k, v in pairs(OLD_DEFAULTS) do TIMER_DEFAULTS[k] = type(v) == "table" and { unpack(v) } or v end
I.defaults.profile.timer = TIMER_DEFAULTS

-- Proxy D.db onto InstanceTracker's AceDB namespace so profile strings and saved data live in one place.
D.db = setmetatable({}, {
    __index = function(_, k)
        if k == "profile" then return I.db.profile.timer
        elseif k == "char" then return I.db.char
        elseif k == "global" then return I.db.global end
    end,
})

function D:GetName() return "InstanceTracker" end
function D:IsEnabled() return I:IsEnabled() and I.db ~= nil and I.db.profile.timer.enabled == true end

-- One-time carry-over of saved boss best times from the old standalone DungeonTimer namespace.
function D:AdoptSaved()
    local old = HST.db.sv and HST.db.sv.namespaces and HST.db.sv.namespaces.DungeonTimer
    local oldBest = old and old.global and old.global.best
    if type(oldBest) ~= "table" or next(I.db.global.best) ~= nil then return end
    for map, data in pairs(oldBest) do
        if type(data) == "table" then
            local copy = {}
            for k, v in pairs(data) do copy[k] = v end
            I.db.global.best[map] = copy
        end
    end
end

local ALIGN_NAMES = { LEFT = "Left", CENTER = "Center", RIGHT = "Right" }
local ALIGN_ORDER = { "LEFT", "CENTER", "RIGHT" }

function D:BuildOptionsGroup()
    local function apply() D:SyncEnabled(); D:Apply() end
    local function profile() return D.db.profile end
    local function option(kind, key, name, order, extra)
        return ns.Option(profile, kind, key, name, order, extra, apply)
    end
    local function off() return not D.db.profile.enabled end
    local function noBar() return off() or not D.db.profile.showBar end
    local function noBorder() return noBar() or D.db.profile.border == 0 end
    return { type = "group", name = "Dungeon Timer", order = 2, args = {
        enable = ns.Section("Live Boss Timer", 0, {
            enabled = option("toggle", "enabled", "Show Dungeon Timer", 1,
                { desc = "Shows a live timer HUD inside dungeons and raids comparing each boss kill time against your best." }),
        }),
        where = ns.Section("Where", 1, {
            dungeons = option("toggle", "dungeons", "Dungeons", 1, { disabled = off }),
            raids = option("toggle", "raids", "Raids", 2, { disabled = off }),
            onlyGroup = option("toggle", "onlyGroup", "Group Only", 3,
                { desc = "Only tracks runs while you are in a party or raid.", disabled = off }),
        }),
        timer = ns.Section("Timer", 2, {
            showBosses = option("toggle", "showBosses", "Bosses killed", 2,
                { desc = "Shows while the timer doesn't know the instance's bosses.", disabled = off }),
            showDeaths = option("toggle", "showDeaths", "Deaths", 3, { disabled = off }),
            showGold = option("toggle", "showGold", "Gold looted", 4, { disabled = off }),
            showVendor = option("toggle", "showVendor", "Loot Vendor Value", 5, { disabled = off }),
            showAuction = option("toggle", "showAuction", "Loot Auction Value", 6,
                { desc = "Needs Super Auction House on.", disabled = function() return off() or ns.AuctionPricesOff() end }),
            hideQuests = option("toggle", "hideQuests", "Hide Quest Tracker", 7,
                { desc = "Hides the quest tracker from when you enter until the final boss dies, so it doesn't "
                    .. "cover the timer.", disabled = off }),
            targetBosses = option("toggle", "targetBosses", "Click Boss to Target", 8,
                { desc = "Click a boss in the list to target it. The list can't change during combat, so a boss "
                    .. "killed then moves after the fight.", disabled = off }),
        }),
        bar = ns.Section("Bar", 3, {
            showBar = option("toggle", "showBar", "Progress bar", 1, { disabled = off }),
            texture = ns.MediaOption(profile, "statusbar", "texture", "Texture", 2, { disabled = noBar }, apply),
            border = option("range", "border", "Border", 3, { min = 0, max = 4, step = 1, disabled = noBar }),
            borderColor = option("color", "borderColor", "Border color", 4, { disabled = noBorder }),
        }),
        text = ns.Section("Text", 4, {
            font = ns.MediaOption(profile, "font", "font", "Font", 1, { disabled = off }, apply),
            outline = option("select", "outline", "Outline", 2,
                ns.With({ desc = ns.OutlineDesc(), disabled = off }, ns.OutlineChoices("Drop shadow"))),
        }),
        position = ns.Section("Position", 5, {
            locked = option("toggle", "locked", "Lock position", 1,
                { desc = "While unlocked, the timer shows outside instances too and can be dragged.", disabled = off }),
            scale = option("range", "scale", "Scale", 2, { min = 0.6, max = 2, step = 0.05, disabled = off }),
            width = option("range", "width", "Width", 3, { min = 140, max = 500, step = 1, disabled = off }),
            height = option("range", "height", "Height", 4, { min = 0, max = 800, step = 10, disabled = off,
                desc = "0: tall enough for every boss. When it's shorter, bosses already killed make room first." }),
            align = option("select", "align", "Header Alignment", 5,
                { values = ALIGN_NAMES, sorting = ALIGN_ORDER, desc = "Alignment of the instance name and clock.", disabled = off }),
            reset = ns.ResetPositionOption(6, function()
                local p = D.db.profile
                p.x, p.y = nil, nil
                apply()
            end, nil, { disabled = off }),
        }),
    } }
end

---------------------------------------------------------------------------
-- Saved data
-- The run (db.char.run): map instance map ID, name, t when it was entered (time()), seen when it was last drawn, left
-- when you left it (nil while inside), gh whether you left as a ghost, kills { [boss] = seconds into the run },
-- order { boss, ... } as they died, diff { [boss] = seconds against the best there was }, extra { [boss] = name } for
-- bosses the game's table doesn't list, done seconds at the final boss's death, total its difference to the best,
-- deaths, gold (copper), vendor (copper), av (copper at auction), wing the index of the wing you're in (see WINGS).
-- A boss is known by the lowest of its encounter IDs (or by its name, should the game give no ID).
-- Bests (db.global.best[map]): { [boss] = seconds, total = seconds, total1 = seconds, ... }, lowest wins: totalN is
-- wing N's.
---------------------------------------------------------------------------
local TRACKED = { party = "dungeons", raid = "raids" } -- instance type -> the setting that turns it on
-- Instances whose wings share one map, so the map's bosses are never all part of one run. Each wing: its name, the
-- dungeon finder's dungeon for it, its rooms (as the game names them), and its bosses by key in the order you meet
-- them, the final boss last. A rare or summoned boss in none is listed once killed.
local WINGS = {
    [189] = {
        { name = "Scarlet Monastery - Graveyard", keys = { 444, 2779 },
            rooms = { ["Chamber of Atonement"] = true, ["Forlorn Cloister"] = true, ["Honor's Tomb"] = true } },
        { name = "Scarlet Monastery - Library", keys = { 446, 447 },
            rooms = { ["Huntsman's Cloister"] = true, ["Gallery of Treasures"] = true, ["Athenaeum"] = true } },
        { name = "Scarlet Monastery - Armory", keys = { 448 },
            rooms = { ["Training Grounds"] = true, ["Footman's Armory"] = true, ["Crusader's Armory"] = true,
                ["Hall of Champions"] = true } },
        { name = "Scarlet Monastery - Cathedral", keys = { 449, 450 },
            rooms = { ["Chapel Gardens"] = true, ["Crusader's Chapel"] = true } },
    },
    [229] = {
        { name = "Lower Blackrock Spire", lfg = 31, keys = { 267, 268, 269, 270, 271, 272, 274, 273, 275 },
            rooms = { ["Hordemar City"] = true, ["Mok'Doom"] = true, ["Tazz'Alaor"] = true, ["Tazz'Alor"] = true,
                ["Skitterweb Tunnels"] = true, ["The Storehouse"] = true, ["Halycon's Lair"] = true,
                ["Chamber of Battle"] = true } },
        { name = "Upper Blackrock Spire", lfg = 43, keys = { 3062, 3063, 3068, 3070, 3069 },
            rooms = { ["Hall of Binding"] = true, ["The Rookery"] = true, ["Blackrock Stadium"] = true,
                ["The Furnace"] = true, ["Dragonspire Hall"] = true, ["Spire Throne"] = true } },
    },
    [329] = {
        { name = "Stratholme - Main Gate", keys = { 473, 474, 476, 475, 477, 478 },
            rooms = { ["King's Square"] = true, ["Market Row"] = true, ["Festival Lane"] = true,
                ["Crusaders' Square"] = true, ["The Scarlet Bastion"] = true, ["The Hall of Lights"] = true,
                ["The Crimson Throne"] = true, ["Alonsus Chapel"] = true } },
        { name = "Stratholme - Service Entrance", keys = { 482, 479, 480, 481, 483, 484 },
            rooms = { ["The Gauntlet"] = true, ["Slaughter Square"] = true, ["The Slaughter House"] = true } },
    },
    [429] = {
        { name = "Dire Maul - East", lfg = 33, keys = { 2792, 343, 344, 345, 346 } },
        { name = "Dire Maul - West", lfg = 35, keys = { 350, 347, 348, 349, 361 } },
        { name = "Dire Maul - North", lfg = 37, keys = { 362, 363, 364, 365, 366, 367, 368 } },
    },
}
local pending = {} -- [itemID] = count looted of an item the game hasn't loaded yet, waiting for its price

local Number, Text = ns.Number, ns.Text

-- Reads a map's bosses from the game's table: self.bosses { { name, key }, ... } in order, self.byID
-- { [encounterID] = key }, self.byName { [name] = key } and self.names { [key] = name }.
function D:ReadBosses(map)
    local bosses, byID, names, byName = {}, {}, {}, {}
    local text = ns.DungeonBosses[map]
    if text then
        for ids, name in text:gmatch("([%d,]+)=([^;]+)") do
            local key
            for digits in ids:gmatch("%d+") do
                local id = tonumber(digits)
                key = key or id
                byID[id] = key
            end
            bosses[#bosses + 1] = { name = name, key = key }
            names[key], byName[name] = name, key
        end
    end
    self.bosses, self.byID, self.names, self.byName = bosses, byID, names, byName
    local wings = text and WINGS[map] or nil
    local wingOf
    if wings then
        wingOf = {}
        for wing, info in ipairs(wings) do
            for _, key in ipairs(info.keys) do wingOf[key] = wing end
        end
    end
    self.wings, self.wingOf = wings, wingOf
end

-- The wing you're in, from the room you're in, or on entering, first from the dungeon finder's dungeon: set on the
-- run, and true when it changed.
function D:FindWing(entering)
    local wings, run = self.wings, self.run
    if not wings then return false end
    local found
    if entering then
        local lfg = Number(select(10, GetInstanceInfo()))
        if lfg then
            for wing, info in ipairs(wings) do
                if info.lfg == lfg then found = wing break end
            end
        end
    end
    if not found then
        local room = Text(GetSubZoneText())
        if room then
            for wing, info in ipairs(wings) do
                if info.rooms and info.rooms[room] then found = wing break end
            end
        end
    end
    if not found or found == run.wing then return false end
    run.wing = found
    return true
end

-- "12:34", "1:02:03".
local function Clock(seconds) return ns.Clock(max(0, floor(seconds))) end

local GREEN, RED, GREY, LABEL = "|cff40e040", "|cffff4d4d", "|cff9d9d9d", "|cffffd100"

-- "-0:12" in green for faster than the best, "+0:30" in red for slower.
local function Diff(seconds)
    return (seconds <= 0 and GREEN .. "-" or RED .. "+") .. Clock(abs(seconds)) .. "|r"
end

-- What a boss's row says on the right: its kill time, after how much faster or slower that was than the best there
-- was; while it lives, your best.
local function BossText(key, run, best)
    local at = run.kills[key]
    if at then
        local diff = run.diff and run.diff[key]
        return (diff and Diff(diff) .. "  " or "") .. GREEN .. Clock(at) .. "|r"
    end
    local time = best and best[key]
    return time and GREY .. Clock(time) .. "|r" or ""
end

-- The rows the panel lists, { name, key, left, right } (left the name, greyed once the boss is dead): every boss of the
-- instance in order, then those killed that the table doesn't have. In an instance of wings, the bosses of each wing a
-- boss died in and of the wing you're in, then the others killed; in one the table doesn't have, the bosses killed, as
-- they died.
-- Also what the run is measured by: self.title the instance's or wing's name, self.core the bosses the progress bar
-- counts (the wing's, in an instance of wings; nil while the wing isn't known, so the run can't be done),
-- self.killed how many of them are dead, self.totalKey where the best time to finish is kept.
-- Their text is made here, when a run starts, when a boss dies and when the wing changes, so a redraw only compares it.
function D:BuildList()
    local run, list = self.run, {}
    local best = self.db.global.best[run.map]
    local wings, wingOf = self.wings, self.wingOf
    local wing = wings and run.wing and wings[run.wing] or nil
    local core
    if wings then
        local shown = {}
        local function AddWing(index)
            if shown[index] then return end
            shown[index] = true
            for _, key in ipairs(wings[index].keys) do
                if self.names[key] then list[#list + 1] = { name = self.names[key], key = key } end
            end
        end
        for _, key in ipairs(run.order) do
            if wingOf[key] then AddWing(wingOf[key]) end
        end
        if wing then
            AddWing(run.wing)
            core = {}
            for _, key in ipairs(wing.keys) do
                if self.names[key] then core[#core + 1] = key end
            end
        end
    elseif #self.bosses > 0 then
        core = {}
        for i, boss in ipairs(self.bosses) do
            list[i] = boss
            core[i] = boss.key
        end
    end
    for _, key in ipairs(run.order) do
        if not self.names[key] or (wings and not wingOf[key]) then
            list[#list + 1] = { name = self.names[key] or (run.extra and run.extra[key]) or tostring(key), key = key }
        end
    end
    for i = 1, #list do
        local boss = list[i]
        boss.right = BossText(boss.key, run, best)
        boss.left = run.kills[boss.key] and GREY .. boss.name .. "|r" or boss.name
    end
    local killed = 0
    if core then
        for i = 1, #core do
            if run.kills[core[i]] then killed = killed + 1 end
        end
    end
    self.list, self.core, self.killed = list, core, killed
    self.open = core == nil
    self.title = wing and wing.name or run.name
    self.totalKey = wing and "total" .. run.wing or "total"
end

-- Seconds into the run.
function D:Elapsed() return max(0, floor(GetTime() - self.base)) end

-- The run's start as the game's clock counts (GetTime), from its saved start: the same after a reload.
function D:SetStart(t)
    self.run.t = t
    self.base = GetTime() - max(0, time() - t)
end

---------------------------------------------------------------------------
-- The panel: the instance, the time, the bosses, then what the run gave. Text is set only when it changed.
---------------------------------------------------------------------------
local PAD, TITLE, CLOCK, ROW, GAP, BAR = 2, 13, 28, 15, 6, 12
local GOLD, WHITE, BAR_FILL = { 1, 0.82, 0 }, { 1, 1, 1 }, { 0.25, 0.75, 0.25 }
local BOSSES, BEST, DEATHS = LABEL .. "Bosses|r", LABEL .. "Best|r", LABEL .. "Deaths|r"
local GOLD_LOOTED, VENDOR, AUCTION = LABEL .. "Gold|r", LABEL .. "Vendor value|r", LABEL .. "Auction value|r"
-- Goes up when money changes between coins and letters, so every panel writes its money again.
local moneyStyle = 0

local function Set(fontString, text)
    if fontString.hstText == text then return end
    fontString.hstText = text
    fontString:SetText(text)
end

-- The look the settings choose, worked out when they change (Style): the font and its outline, and the bar's texture
-- and border. version goes up each time, so every panel styles itself again when it's next drawn.
local look = { version = 0 }
local function Style(p)
    look.font, look.flags = ns.Media("font", p.font), ns.OutlineFlags(p.outline)
    look.texture, look.border, look.borderColor = ns.Media("statusbar", p.texture), p.border, p.borderColor
    look.version = look.version + 1
end

local function StyleText(text)
    -- No outline is a drop shadow.
    ns.SetFontShadow(text, look.flags == "")
    ns.SetFont(text, look.font, text.hstSize, look.flags)
end

-- A text of the panel (v), on parent (the panel, unless given).
local function NewText(v, size, justify, parent)
    local text = (parent or v):CreateFontString(nil, "OVERLAY")
    text.hstSize = size
    StyleText(text)
    text:SetJustifyH(justify)
    text:SetWordWrap(false)
    v.texts[#v.texts + 1] = text
    return text
end

local function NewPanel(parent, name)
    if look.version == 0 then Style(D.db.profile) end
    local v = CreateFrame("Frame", name, parent)
    v.texts, v.look = {}, look.version
    v.title = NewText(v, TITLE, "RIGHT")
    v.title:SetTextColor(1, 0.82, 0)
    v.clock = NewText(v, CLOCK, "RIGHT")
    v.rows = {}
    -- What each stat row last showed, and from which number (see StatText).
    v.statValue, v.statText = {}, {}
    return v
end

-- A row of the panel, made the first time it's needed: a name on the left, its value on the right (nil: RollStat writes
-- it).
local function Row(v, index, y, left, right)
    local row = v.rows[index]
    if not row then
        row = { left = NewText(v, 12, "LEFT"), right = NewText(v, 12, "RIGHT") }
        v.rows[index] = row
    end
    if row.y ~= y then
        row.y = y
        row.right:ClearAllPoints()
        row.right:SetPoint("TOPRIGHT", -PAD, y)
        -- The name ends where its value begins, however long either is.
        row.left:ClearAllPoints()
        row.left:SetPoint("TOPLEFT", PAD, y)
        row.left:SetPoint("RIGHT", row.right, "LEFT", -6, 0)
    end
    if not row.shown then
        row.shown = true
        row.left:Show()
        row.right:Show()
    end
    Set(row.left, left)
    if right then
        -- It showed a rolling stat until now.
        if row.stat then
            row.stat = nil
            Widgets.RollReset(row.right)
        end
        Set(row.right, right)
    end
end

local function PaintClock(v, seconds, done)
    if v.seconds ~= seconds then
        v.seconds = seconds
        v.clock:SetText(Clock(seconds))
    end
    if v.done ~= done then
        v.done = done
        local color = done and GOLD or WHITE
        v.clock:SetTextColor(color[1], color[2], color[3])
    end
end

-- A stat's text, made again only when its number changed: as money, as a difference to the best ("diff"), as a
-- time ("time"), or as it is.
local function StatText(v, key, value, kind)
    if v.statValue[key] ~= value then
        v.statValue[key] = value
        v.statText[key] = kind == "money" and ns.Money(value, 12) or kind == "diff" and Diff(value)
            or kind == "time" and GREY .. Clock(value) .. "|r" or tostring(value)
    end
    return v.statText[key]
end

-- The next row, for a stat; returns the rows so far and where the next goes.
local function Stat(v, n, y, label, text)
    Row(v, n + 1, y, label, text)
    v.rows[n + 1].boss = nil
    return n + 1, y - ROW
end

local function StatMoney(copper) return ns.Money(copper, 12) end

-- The next row, for a stat that only grows through a run (gold, loot's worth, deaths): it counts up to each new value.
-- key names the stat, so a row that showed another one, or a lower value (a new run), writes it at once.
local function RollStat(v, n, y, label, key, value, money)
    Row(v, n + 1, y, label, nil)
    local row = v.rows[n + 1]
    row.boss = nil
    row.right.hstText = nil -- written here: Set writes it again when it next shows other text
    Widgets.Roll(row.right, value, money and StatMoney or nil, nil, row.stat ~= key or value < row.statValue)
    row.stat, row.statValue = key, value
    return n + 1, y - ROW
end

-- The progress bar's texture and border.
local function StyleBar(bar)
    bar:SetStatusBarTexture(look.texture)
    -- A new texture takes the bar's color again.
    bar.color = nil
    bar.edges:Layout(bar, look.border, false)
    local color = look.borderColor
    bar.edges:SetColor(color[1], color[2], color[3], color[4])
    bar.edges:SetShown(look.border > 0)
end

local function FillBar(bar, value) bar:SetValue(value) end

-- The progress bar: killed of count bosses, gold once the run is done. Made the first time it shows.
local function PaintBar(v, y, killed, count, done)
    local bar = v.bar
    if not bar then
        bar = CreateFrame("StatusBar", nil, v)
        bar:SetMinMaxValues(0, 1)
        bar:SetHeight(BAR)
        bar.bg = bar:CreateTexture(nil, "BACKGROUND")
        bar.bg:SetAllPoints()
        bar.bg:SetColorTexture(1, 1, 1, 0.12)
        bar.edges = ns.CreateEdges(bar, "OVERLAY")
        bar.text = NewText(v, 10, "CENTER", bar)
        bar.text:SetPoint("CENTER")
        v.bar = bar
        StyleBar(bar)
    end
    if bar.y ~= y then
        bar.y = y
        bar:ClearAllPoints()
        bar:SetPoint("TOPLEFT", PAD, y)
        bar:SetPoint("TOPRIGHT", -PAD, y)
    end
    if not bar.shown then
        bar.shown = true
        bar:Show()
    end
    if bar.killed ~= killed or bar.count ~= count then
        bar.killed, bar.count = killed, count
        bar.text:SetText(killed .. "/" .. count)
    end
    -- The fill sweeps to a boss's kill (a texture growing, not text moving); it's set at once the first time.
    local value = done and 1 or killed / count
    if bar.value ~= value then
        local from = bar.value
        bar.value = value
        if from and Widgets.Animates() and bar:IsVisible() then
            Widgets.Tween(bar, "fill", from, value, 0.4, FillBar)
        else
            Widgets.CancelTween(bar, "fill", false)
            bar:SetValue(value)
        end
    end
    local color = done and GOLD or BAR_FILL
    if bar.color ~= color then
        bar.color = color
        bar:SetStatusBarColor(color[1], color[2], color[3])
    end
end

local function HideBar(v)
    local bar = v.bar
    if bar and bar.shown then
        bar.shown = false
        bar:Hide()
    end
end

-- Draws a run: p the settings, list the boss rows (see BuildList), bestTotal the best time to finish (or nil), open
-- whether the run can't be done (the wing isn't known, or the table doesn't have the instance), killed of count the
-- bosses the progress bar counts. Returns the panel's height.
local function Paint(v, p, name, list, run, bestTotal, open, seconds, killed, count)
    if v.look ~= look.version then
        v.look = look.version
        for i = 1, #v.texts do StyleText(v.texts[i]) end
        if v.bar then StyleBar(v.bar) end
    end
    if v.moneyStyle ~= moneyStyle then
        v.moneyStyle = moneyStyle
        wipe(v.statValue)
    end
    local width = p.width
    if v.width ~= width then
        v.width = width
        v:SetWidth(width)
    end
    local align = p.align
    if v.align ~= align then
        v.align = align
        local point, x = "TOP" .. (align == "CENTER" and "" or align), align == "LEFT" and PAD or align == "RIGHT" and -PAD or 0
        v.title:ClearAllPoints()
        v.title:SetPoint(point, x, -PAD)
        v.title:SetJustifyH(align)
        v.clock:ClearAllPoints()
        v.clock:SetPoint(point, x, -(PAD + TITLE + 3))
        v.clock:SetJustifyH(align)
    end
    Set(v.title, name)
    PaintClock(v, run.done or seconds, run.done ~= nil)
    local y, n = -(PAD + TITLE + 3 + CLOCK + GAP), #list
    if p.showBar and count > 0 then
        PaintBar(v, y, killed, count, run.done ~= nil)
        y = y - BAR - GAP
    else
        HideBar(v)
    end
    v.listTop = y
    -- With a height set, the boss rows that fit: bosses killed before the first one alive go first, then the last.
    local skip = 0
    if v.hold and InCombatLockdown() then
        -- Click targets can't move during combat: the list stays where it was.
        skip = min(v.skip or 0, n)
        n = min(v.count or n, n - skip)
    elseif p.height > 0 and n > 0 then
        local stats = (open and p.showBosses or not open and (run.total or bestTotal)) and 1 or 0
        if p.showDeaths then stats = stats + 1 end
        if p.showGold then stats = stats + 1 end
        if p.showVendor then stats = stats + 1 end
        if p.showAuction and not ns.AuctionPricesOff() then stats = stats + 1 end
        local fit = max(1, floor((p.height + y - GAP - stats * ROW - PAD) / ROW))
        if fit < n then
            local alive = n + 1
            for i = 1, n do
                if not run.kills[list[i].key] then alive = i break end
            end
            skip = min(alive - 1, n - fit)
            n = fit
        end
    end
    v.skip, v.count, v.list = skip, n, list
    for i = 1, n do
        local boss = list[skip + i]
        -- A boss's split fades in on its row as it dies.
        local row = v.rows[i]
        local split = row and row.boss == boss.key and row.right.hstText ~= boss.right
        Row(v, i, y, boss.left, boss.right)
        row = v.rows[i]
        row.boss = boss.key
        if split then Widgets.Arrive(row.right) end
        y = y - ROW
    end
    if n > 0 then y = y - GAP end
    if open then
        if p.showBosses then n, y = Stat(v, n, y, BOSSES, StatText(v, "bosses", #run.order)) end
    elseif run.total then
        n, y = Stat(v, n, y, BEST, StatText(v, "total", run.total, "diff"))
    elseif bestTotal then
        n, y = Stat(v, n, y, BEST, StatText(v, "best", bestTotal, "time"))
    end
    if p.showDeaths then n, y = RollStat(v, n, y, DEATHS, "deaths", run.deaths) end
    if p.showGold then n, y = RollStat(v, n, y, GOLD_LOOTED, "gold", run.gold, true) end
    if p.showVendor then n, y = RollStat(v, n, y, VENDOR, "vendor", run.vendor, true) end
    if p.showAuction and not ns.AuctionPricesOff() then
        n, y = RollStat(v, n, y, AUCTION, "av", run.av or 0, true)
    end
    for i = n + 1, #v.rows do
        local row = v.rows[i]
        row.boss = nil
        if row.shown then
            row.shown = false
            row.left:Hide()
            row.right:Hide()
        end
    end
    local height = -y + PAD
    if v.height ~= height then
        v.height = height
        v:SetHeight(height)
    end
    return height
end

-- A run to show while there is none: in Edit Mode, while unlocked, and in the settings.
local SAMPLE_LIST = { { name = "Rhahk'Zor", key = 1 }, { name = "Sneed", key = 2 }, { name = "Gilnid", key = 3 },
    { name = "Mr. Smite", key = 4 }, { name = "Edwin VanCleef", key = 5 } }
local SAMPLE_RUN = { kills = { 252, 561, 803 }, diff = { -14, 9, -21 }, deaths = 1, gold = 21400, vendor = 8650, av = 152000 }
local SAMPLE_BEST = { 266, 552, 824, 1210, 1655, total = 1655 }
local SAMPLE_NAME, SAMPLE_SECONDS = "The Deadmines", 872

-- The sample's rows, their text made the first time they're shown.
local function SampleList()
    if not SAMPLE_LIST[1].right then
        for _, boss in ipairs(SAMPLE_LIST) do
            boss.right = BossText(boss.key, SAMPLE_RUN, SAMPLE_BEST)
            boss.left = SAMPLE_RUN.kills[boss.key] and GREY .. boss.name .. "|r" or boss.name
        end
    end
    return SAMPLE_LIST
end

function D:CreateFrame()
    local f = NewPanel(UIParent, "HastesSuperTweaksDungeonTimer")
    self.frame = f
    f:SetFrameStrata("MEDIUM")
    f:SetHeight(120)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function()
        if self.db.profile.locked or self.editMode then return end
        self.moving = true
        f:StartMoving()
    end)
    f:SetScript("OnDragStop", function()
        if not self.moving then return end
        self.moving = false
        f:StopMovingOrSizing()
        local x, y = f:GetCenter()
        local centerX, centerY = UIParent:GetCenter()
        local scale = f:GetScale()
        self:SetPosition(x * scale - centerX, y * scale - centerY)
        self:Place()
        HST:RefreshSettings()
    end)
    f:Hide()
    return f
end

-- The panel hangs from its top, so a longer boss list grows downward: x and y are that point, from the middle of the
-- screen. Until it's moved it sits at the right edge.
local function PlaceFrame(f, p)
    local scale = p.scale
    if f.scale ~= scale then
        f.scale = scale
        f:SetScale(scale)
    end
    f:ClearAllPoints()
    if p.x then
        f:SetPoint("TOP", UIParent, "CENTER", p.x / scale, p.y / scale)
    else
        f:SetPoint("TOPRIGHT", UIParent, "RIGHT", -24 / scale, 200 / scale)
    end
end

function D:Place() PlaceFrame(self.frame, self.db.profile) end

---------------------------------------------------------------------------
-- Click targets: secure buttons over the boss names, each a /targetexact of its boss. The game lets addons change
-- them only out of combat, so they sit on their own frame (not the panel, which then stays free to move and hide in
-- combat), and while they show, the panel's list holds still during combat (Paint's hold) until they catch up.
---------------------------------------------------------------------------
-- Whether the buttons already match the panel: nothing to change, so no asking about combat.
local function TargetsMatch(t, f, p)
    if not (t and t.visible) or t.count ~= f.count or t.x ~= p.x or t.y ~= p.y or t.scale ~= p.scale
        or t.width ~= p.width or t.top ~= f.listTop or t.look ~= look.version then
        return false
    end
    local buttons, list, skip = t.buttons, f.list, f.skip
    for i = 1, f.count do
        if buttons[i].hstName ~= list[skip + i].name then return false end
    end
    return true
end

function D:SyncTargets()
    local p, f, t = self.db.profile, self.frame, self.targets
    local want = self:IsEnabled() and p.targetBosses and self.live and p.locked and not self.editMode
        and f and f.visible and f.count and f.count > 0 or false
    if want then
        if TargetsMatch(t, f, p) then return end
    elseif not (t and t.visible) then
        if f then f.hold = false end
        return
    end
    if InCombatLockdown() then
        if not self.targetsPending then
            self.targetsPending = true
            self:Regen()
        end
        return
    end
    if self.targetsPending then
        self.targetsPending = false
        self:Regen()
    end
    if not want then
        if f then f.hold = false end
        t.visible = false
        t:Hide()
        return
    end
    if not t then
        t = CreateFrame("Frame", nil, UIParent)
        t:SetFrameStrata("MEDIUM")
        t:SetFrameLevel(f:GetFrameLevel() + 5)
        t:SetHeight(1)
        t.buttons = {}
        self.targets = t
    end
    local resized = t.width ~= p.width or t.look ~= look.version
    t.look = look.version
    if resized or t.x ~= p.x or t.y ~= p.y or t.scale ~= p.scale then
        t.x, t.y, t.width, t.scale = p.x, p.y, p.width, p.scale
        PlaceFrame(t, p)
        t:SetWidth(p.width)
    end
    local buttons, list, skip, top = t.buttons, f.list, f.skip, f.listTop
    local moved = t.top ~= top
    t.top = top
    for i = 1, f.count do
        local button = buttons[i]
        local new = not button
        if new then
            button = CreateFrame("Button", nil, t, "SecureActionButtonTemplate")
            button:RegisterForClicks("LeftButtonUp", "LeftButtonDown")
            button:SetAttribute("type", "macro")
            local highlight = button:CreateTexture(nil, "HIGHLIGHT")
            highlight:SetAllPoints()
            highlight:SetColorTexture(1, 1, 1, 0.12)
            buttons[i] = button
        end
        if new or moved then
            button:ClearAllPoints()
            button:SetPoint("TOPLEFT", PAD, top - (i - 1) * ROW)
        end
        local name = list[skip + i].name
        if button.hstName ~= name or resized then
            button.hstName = name
            button:SetAttribute("macrotext", "/targetexact " .. name)
            -- As wide as the name, so the rest of the row stays clear for clicks into the world.
            local text = f.rows[i].left
            button:SetSize(min(text:GetStringWidth(), text:GetWidth()) + 2, ROW)
        end
        if not button.shown then button.shown = true; button:Show() end
    end
    for i = f.count + 1, #buttons do
        local button = buttons[i]
        if button.shown then button.shown = false; button.hstName = nil; button:Hide() end
    end
    t.count = f.count
    -- A list cut to a height moves when a boss dies: during combat it waits for the buttons.
    f.hold = p.height > 0
    if not t.visible then t.visible = true; t:Show() end
end

-- Draws the run (seconds into it, when the caller has just read that), or the sample while there is none.
function D:Paint(seconds)
    local f, p = self.frame, self.db.profile
    self.dirty = false
    if self.live then
        local run, best = self.run, self.db.global.best[self.run.map]
        Paint(f, p, self.title, self.list, run, best and best[self.totalKey], self.open, seconds or self:Elapsed(),
            self.killed, self.core and #self.core or 0)
    else
        Paint(f, p, SAMPLE_NAME, SampleList(), SAMPLE_RUN, SAMPLE_BEST.total, false, SAMPLE_SECONDS, 3, #SAMPLE_LIST)
    end
end

ns.OnMoneyStyle(function()
    moneyStyle = moneyStyle + 1
    if D.frame and D.frame.visible then D:Paint() end
end)

-- Shows the panel inside a run; with no run, in Edit Mode and while unlocked, with a sample to drag.
-- The quest tracker hides while the clock runs, through Hide Quest Tracker (which works for this with it off).
function D:QuestTracker()
    local tracker = ns.QuestTracker
    if not tracker then return end
    local run = self.run
    tracker:Request(self, self:IsEnabled() and self.db.profile.hideQuests and self.live and run and not run.done or false)
end

-- A UI's own quest tracker (EUI_CustomQuestTracker), which hiding the game's tracker doesn't reach: whether it shows
-- expanded.
local function CustomTrackerOpen()
    local frame = EUI_CustomQuestTracker
    if not (frame and frame:IsShown()) then return false end
    local data = EllesmereUI and EllesmereUI.CharData and EllesmereUI.CharData("questTracker")
    local collapsed = type(data) == "table" and type(data.ctCollapsed) == "table" and data.ctCollapsed.all
    return collapsed ~= true
end

-- Whether a run's panel makes way for that quest tracker, expanded while "Hide the quest tracker" is on.
function D:Yield()
    local p = self.db.profile
    return self.live and p.hideQuests and p.locked and not self.editMode and CustomTrackerOpen() or false
end

-- That tracker is drawn again whenever it changes (expanded, minimized, a quest added) and sets its height:
-- the panel follows it then. Hooked the first time a run's panel shows with it there; hooks can't be removed, so this
-- checks the state.
local function OnCustomTracker()
    if D.live and D:Yield() ~= (D.yielding or false) then D:Update() end
end

function D:WatchCustomTracker()
    local frame = EUI_CustomQuestTracker
    if self.customTrackerHooked or not (frame and frame.SetHeight) then return end
    self.customTrackerHooked = true
    hooksecurefunc(frame, "SetHeight", OnCustomTracker)
    frame:HookScript("OnShow", OnCustomTracker)
    frame:HookScript("OnHide", OnCustomTracker)
end

function D:Update()
    self:QuestTracker()
    local p = self.db.profile
    if self.live and p.hideQuests then self:WatchCustomTracker() end
    self.yielding = self:Yield()
    local show = self:IsEnabled() and (self.live or self.editMode or not p.locked) and not self.yielding or false
    local f = self.frame
    if not show then
        if f and f.visible then f.visible = false; f:Hide() end
        self:Mouse()
        return self:SyncTargets()
    end
    f = f or self:CreateFrame()
    self:Place()
    self:Paint()
    if not f.visible then f.visible = true; f:Show() end
    self:Mouse()
    self:SyncTargets()
end

-- Fights end and begin: heard while the panel's menu waits for them, or the click targets for the end of one.
function D:Regen()
    local events, menu = self.events, self.menuOn
    if menu then events:RegisterEvent("PLAYER_REGEN_DISABLED") else events:UnregisterEvent("PLAYER_REGEN_DISABLED") end
    if menu or self.targetsPending then
        events:RegisterEvent("PLAYER_REGEN_ENABLED")
    else
        events:UnregisterEvent("PLAYER_REGEN_ENABLED")
    end
end

-- Right-clicking a run's panel out of combat opens its menu.
function D:OpenMenu()
    if InCombatLockdown() or not self.live or not (MenuUtil and MenuUtil.CreateContextMenu) then return end
    MenuUtil.CreateContextMenu(self.frame, function(_, root)
        root:CreateButton("Reset", function()
            if InCombatLockdown() or not self.live then return end
            local run = self.run
            self:NewRun(run.name, run.map, time())
            -- Instance Tracker's run of this instance no longer sets when this one started.
            self.run.own = true
            self:Paint()
        end)
    end)
end

local function OnMouseUp(_, button)
    if button == "RightButton" then D:OpenMenu() end
end

-- What the panel takes clicks for: dragging while unlocked, and its menu during a run, out of combat only, so a fight's
-- clicks reach the world. Left clicks pass through while it's locked.
function D:Mouse(combat)
    local f, p = self.frame, self.db.profile
    local shown = f and f.visible or false
    local menu = self.live and shown and not self.editMode or false
    if menu ~= (self.menuOn or false) then
        self.menuOn = menu
        self:Regen()
    end
    if not f then return end
    if combat == nil then combat = InCombatLockdown() end
    local drag = shown and not p.locked and not self.editMode
    local clicks = drag or (menu and not combat)
    if clicks and not f.clicked then
        f.clicked = true
        f:SetScript("OnMouseUp", OnMouseUp)
    end
    -- The game lets this be set out of combat only.
    if f.drag ~= drag and not combat then
        f.drag = drag
        if f.SetPassThroughButtons then
            if drag then f:SetPassThroughButtons() else f:SetPassThroughButtons("LeftButton", "MiddleButton", "Button4", "Button5") end
        end
    end
    if f.mouse ~= clicks then
        f.mouse = clicks
        f:SetMouseClickEnabled(clicks)
    end
end

---------------------------------------------------------------------------
-- The run
---------------------------------------------------------------------------
local RUN_EVENTS = { "BOSS_KILL", "ENCOUNTER_END", "PLAYER_DEAD", "PLAYER_MONEY", "CHAT_MSG_LOOT", "ZONE_CHANGED",
    "ZONE_CHANGED_INDOORS" }
local ITEM_LOADED = "GET_ITEM_INFO_RECEIVED" -- heard only while a looted item's price is waited for

-- What the game's messages for your own loot start with, and how many of its item a message names: Instance Tracker's.
local LOOT_PREFIXES, LootCount = ns.InstanceTracker.LOOT_PREFIXES, ns.InstanceTracker.LootCount

-- Forgets the looted items whose price was waited for.
function D:DropPending()
    if not next(pending) then return end
    wipe(pending)
    self.events:UnregisterEvent(ITEM_LOADED)
end

-- The run's events, each only while its number is shown.
function D:RegisterRun()
    local events, p = self.events, self.db.profile
    for _, event in ipairs(RUN_EVENTS) do events:UnregisterEvent(event) end
    if not (self.live and p.showVendor) then self:DropPending() end
    if not self.live then return end
    pcall(events.RegisterEvent, events, "BOSS_KILL")
    pcall(events.RegisterEvent, events, "ENCOUNTER_END")
    if p.showDeaths then events:RegisterEvent("PLAYER_DEAD") end
    if p.showGold then
        -- From what you have now: what changed while this wasn't heard isn't the run's.
        self.money = Number(GetMoney())
        events:RegisterEvent("PLAYER_MONEY")
    end
    if p.showVendor or p.showAuction then events:RegisterEvent("CHAT_MSG_LOOT") end
    -- In an instance of wings, the rooms you walk through say which wing you're in.
    if self.wings then
        events:RegisterEvent("ZONE_CHANGED")
        events:RegisterEvent("ZONE_CHANGED_INDOORS")
    end
end

-- Once a second while a run shows, on the second: the clock, and the rest when an event changed it. While Instance
-- Tracker has a run of this instance, the run starts when its run did: a later start is a new run there (a reset
-- instance), so it's one here too. An earlier start is the run before, which it went on with: so does this, with the
-- bosses it had, if that's the run Enter put aside.
function D:Tick()
    local run = self.run
    if not self.live then return end
    local tracker = ns.InstanceTracker
    local theirs = tracker and tracker.run
    if theirs and theirs.map == run.map then
        -- The run put aside is kept until it's taken back or a new one starts: Instance Tracker may learn which copy
        -- this is only from your first cast, ticks after you entered.
        local replaced = self.replaced
        if theirs.t > run.t then
            self.replaced = nil
            self:NewRun(run.name, run.map, theirs.t)
            run = self.run
        elseif theirs.t < run.t and not run.own then
            if replaced and replaced.t == theirs.t then
                self.replaced = nil
                replaced.left, replaced.gh, replaced.name = nil, nil, run.name
                run = replaced
                self.db.char.run, self.run = run, run
                self:BuildList()
                self.dirty = true
                self:QuestTracker()
            end
            self:SetStart(theirs.t)
        end
    end
    run.seen = time()
    -- Nothing to draw on while the panel is hidden or was never made (the quest tracker has its place): what changed
    -- stays marked, and is drawn when the panel shows.
    local f = self.frame
    if not (f and f.visible) then return end
    -- A finished run's clock stands still: only what was looted since is drawn.
    if run.done then
        if self.dirty then self:Paint(run.done); self:SyncTargets() end
        return
    end
    local now = GetTime() - self.base
    local seconds = max(0, floor(now))
    if self.dirty then
        self:Paint(seconds)
        self:SyncTargets()
    else
        PaintClock(self.frame, seconds, false)
    end
    -- The ticker runs a little late each time: once it has slipped half a second, it starts over on the second.
    if now % 1 > 0.5 then
        self:StopClock()
        self:Schedule()
    end
end

-- Starts the ticker on the run's next whole second, so the clock never skips one.
function D:Schedule()
    if self.timer then return end
    local now = GetTime() - self.base
    self.timer = C_Timer.NewTimer(floor(now) + 1.02 - now, self.onStart)
end

function D:StopClock()
    if self.timer then self.timer:Cancel(); self.timer = nil end
end

function D:NewRun(name, map, t)
    local run = { map = map, name = name, t = t, seen = time(), kills = {}, order = {}, deaths = 0, gold = 0, vendor = 0 }
    self.db.char.run = run
    self.run = run
    self:SetStart(t)
    self:DropPending()
    if self.live then
        self:FindWing(true)
        self:BuildList()
        self.dirty = true
        -- The run before may have been done, with the quest tracker back.
        self:QuestTracker()
    end
end

local function Ghost()
    local ghost = UnitIsGhost("player")
    return not IsSecret(ghost) and ghost == true
end

function D:Enter(name, map)
    if self.live then
        if self.run.map == map then return end -- a zone change inside the same instance
        self:Leave()
    end
    local now = time()
    HST:EnsureCharacterKey()
    local run = self.db.char.run
    local tracker = ns.InstanceTracker
    local theirs = tracker and tracker:IsEnabled() and tracker.run
    if theirs and theirs.map ~= map then theirs = nil end
    local continue = false
    local saved = run and run.map == map and type(run.kills) == "table" and type(run.order) == "table"
    if saved then
        if theirs then
            continue = theirs.t == run.t or (run.own and run.t > theirs.t) or false
        else
            -- A /reload inside, or back as a ghost.
            continue = (run.left == nil and self.reloading) or (run.left ~= nil and (run.gh or Ghost())) or false
        end
    end
    if continue then
        self.run = run
        run.left, run.gh, run.name = nil, nil, name
        self:SetStart(run.t)
    else
        self:NewRun(name, map, theirs and theirs.t or now)
        -- Instance Tracker hears of the instance too, before this or after, and may go on with the run before (a
        -- reload or a ghost it saw, or a cast that named the same copy): Tick takes that run back then.
        self.replaced = saved and tracker and tracker:IsEnabled() and run or nil
    end
    self.live = true
    self:ReadBosses(map)
    self:FindWing(true)
    self:BuildList()
    self:AwaitGroup(false)
    self:RegisterRun()
    self:Update()
    self:Schedule()
end

-- With "Only in a group", a run waits for a group: its roster is heard only meanwhile.
function D:AwaitGroup(on)
    if (self.awaiting or false) == on then return end
    self.awaiting = on
    if on then self.events:RegisterEvent("GROUP_ROSTER_UPDATE") else self.events:UnregisterEvent("GROUP_ROSTER_UPDATE") end
end

function D:Leave(turnedOff)
    self:AwaitGroup(false)
    if not self.live then return end
    local run = self.run
    self.live, self.replaced = false, nil
    run.left = time()
    local ghost = UnitIsDeadOrGhost("player")
    if IsSecret(ghost) then ghost = false end
    run.gh = (ghost or turnedOff) and true or nil
    self:StopClock()
    self.bosses, self.byID, self.names, self.byName, self.list = nil, nil, nil, nil, nil
    self.wings, self.wingOf, self.core = nil, nil, nil
    self:RegisterRun()
    self:Update()
end

-- Where you are: inside a dungeon or raid the run begins or continues; anywhere else it's left.
function D:CheckZone()
    local inInstance, kind = IsInInstance()
    if IsSecret(inInstance) or IsSecret(kind) then return end
    if inInstance and TRACKED[kind] and self.db.profile[TRACKED[kind]] then
        local name, _, _, _, _, _, _, map = GetInstanceInfo()
        name, map = Text(name), Number(map)
        if name and map then
            if self.db.profile.onlyGroup and not self.live then
                local grouped = IsInGroup()
                -- Alone: the run starts when you're in a group.
                if IsSecret(grouped) or not grouped then return self:AwaitGroup(true) end
            end
            return self:Enter(name, map)
        end
        -- Still inside, though the game wouldn't say which instance just now: the run goes on.
        if self.live then return end
    end
    self:Leave()
end

-- A boss died. The game's table says which boss an encounter is; one it doesn't have is listed by the name the game
-- gave. Both kill events come for most bosses: the second finds the boss dead already.
function D:Kill(id, name)
    local run = self.run
    id, name = Number(id), Text(name)
    local key = id and self.byID[id] or name and self.byName[name] or id or name
    if not key then return end
    local before = run.kills[key]
    if before then return end
    local at = self:Elapsed()
    run.kills[key] = at
    run.order[#run.order + 1] = key
    if not self.names[key] then
        local extra = run.extra
        if not extra then extra = {}; run.extra = extra end
        extra[key] = name or ("Boss " .. key)
    end
    local bests = self.db.global.best
    local best = bests[run.map]
    if not best then best = {}; bests[run.map] = best end
    local old = best[key]
    if old then
        local diff = run.diff
        if not diff then diff = {}; run.diff = diff end
        diff[key] = at - old
    end
    if not old or at < old then best[key] = at end
    -- A boss of a wing says you're in that wing.
    local wing = self.wingOf and self.wingOf[key]
    if wing then run.wing = wing end
    self:BuildList()
    local core = self.core
    if core and not run.done then
        -- Done once the final boss is dead (or every boss, should the game's order put an optional one last).
        if run.kills[core[#core]] or self.killed == #core then
            run.done = at
            local totalKey = self.totalKey
            if best[totalKey] then run.total = at - best[totalKey] end
            if not best[totalKey] or at < best[totalKey] then best[totalKey] = at end
            self:QuestTracker()
        end
    end
    -- Drawn by the next tick, with the clock, within the second.
    self.dirty = true
end

-- What a vendor pays for an item, or nil while the game hasn't loaded the item.
local function VendorPrice(id)
    local name, _, _, _, _, _, _, _, _, _, price = C_Item.GetItemInfo(id)
    if name == nil then return nil end
    return Number(price) or 0
end

-- The game loaded an item (or couldn't): one whose price was waited for is counted now.
function D:ItemLoaded(id)
    local count = pending[id]
    if not count then return end
    pending[id] = nil
    if not next(pending) then self.events:UnregisterEvent(ITEM_LOADED) end
    local price = VendorPrice(id)
    if price and price > 0 then
        self.run.vendor = self.run.vendor + price * count
        self.dirty = true
    end
end

-- An item you looted, by the link in the game's message: what a vendor pays for it, and what it sells for at auction
-- right now when Super Auction House has a price (gear by its link, which carries its suffix).
function D:Loot(message)
    local run, p = self.run, self.db.profile
    local id = tonumber(message:match("item:(%d+)"))
    if not id then return end
    local count = LootCount(message)
    if p.showVendor then
        local price = VendorPrice(id)
        if price then
            run.vendor = run.vendor + price * count
        else
            -- Asking made the game load it, and it says when it has.
            if not next(pending) then self.events:RegisterEvent(ITEM_LOADED) end
            pending[id] = (pending[id] or 0) + count
        end
    end
    if p.showAuction then
        local value = ns.AuctionValue(id)
        if value then
            local link = message:match("|H(item:[%-%d:]+)|h")
            value = link and ns.AuctionValue(link) or value
            run.av = (run.av or 0) + value * count
        end
    end
    self.dirty = true
end

local function OnTimerEvent(_, event, a, b, _, _, success)
    local self = D
    if event == "PLAYER_ENTERING_WORLD" then
        self.reloading = b and true or false
        self:CheckZone()
        self.reloading = false
        return
    end
    if event == "ZONE_CHANGED_NEW_AREA" or event == "GROUP_ROSTER_UPDATE" then return self:CheckZone() end
    if event == "PLAYER_REGEN_DISABLED" then return self:Mouse(true) end
    if event == "PLAYER_REGEN_ENABLED" then
        self:Mouse(false)
        if not self.targetsPending then return end
        -- The click targets can move again: the list catches up with the fight's kills first.
        if self.live and self.frame.visible then self:Paint() end
        return self:SyncTargets()
    end
    local run = self.run
    if not self.live then return end
    if event == "ZONE_CHANGED" or event == "ZONE_CHANGED_INDOORS" then
        if self:FindWing() then
            self:BuildList()
            self.dirty = true
        end
    elseif event == "BOSS_KILL" then
        self:Kill(a, b)
    elseif event == "ENCOUNTER_END" then
        if not IsSecret(success) and success == 1 then self:Kill(a, b) end
    elseif event == "PLAYER_MONEY" then
        local money = Number(GetMoney())
        if not money then return end
        local before = self.money
        self.money = money
        -- Looted, not earned selling: gains with a vendor open aren't counted.
        if before and money > before and not (MerchantFrame and MerchantFrame:IsShown()) then
            run.gold = run.gold + (money - before)
            self.dirty = true
        end
    elseif event == ITEM_LOADED then
        if not IsSecret(a) then self:ItemLoaded(a) end
    elseif event == "CHAT_MSG_LOOT" then
        if IsSecret(a) or type(a) ~= "string" then return end
        for i = 1, #LOOT_PREFIXES do
            if a:find(LOOT_PREFIXES[i], 1, true) == 1 then return self:Loot(a) end
        end
    elseif event == "PLAYER_DEAD" then
        run.deaths = run.deaths + 1
        self.dirty = true
    end
end

function D:SyncEnabled()
    local want = self:IsEnabled()
    if want == (self.active == true) then return end
    self.active = want
    if want then
        if not self.events then
            self.events = CreateFrame("Frame")
            self.events:SetScript("OnEvent", OnTimerEvent)
        end
        pcall(self.events.RegisterEvent, self.events, "PLAYER_ENTERING_WORLD")
        pcall(self.events.RegisterEvent, self.events, "ZONE_CHANGED_NEW_AREA")
        self:OnListen()
    else
        if self.events then self.events:UnregisterAllEvents() end
        self:OnUnlisten()
    end
end

function D:OnListen()
    if not self.onTick then
        self.onTick = function() self:Tick() end
        self.onStart = function()
            self.timer = C_Timer.NewTicker(1, self.onTick)
            self:Tick()
        end
    end
    -- Joined the first time this is turned on: off, it doesn't follow Edit Mode.
    if not self.UpdateEditMode then ns.EditMode.Add(self) end
    -- Turned on after logging in: there's no entering the world to hear.
    if HST.worldEntry then self:CheckZone() end
    self:Update()
    self:UpdateEditMode()
end

function D:OnUnlisten()
    self:Leave(true)
    self:Update()
    if self.UpdateEditMode then self:UpdateEditMode(false) end
end

-- Settings changed, or the profile did.
function D:Apply()
    if not self:IsEnabled() then return end
    Style(self.db.profile)
    if self.live then self:RegisterRun() end
    -- Dungeons, Raids and "Only in a group" may start or end a run, or stop waiting for a group.
    if HST.worldEntry then self:CheckZone() end
    self:Update()
end

---------------------------------------------------------------------------
-- Edit Mode, joined in OnListen: while it's open the panel shows (a sample, with no run) and can be dragged (see
-- EditMode.lua). Edit Mode places a frame by its middle; the panel keeps its top.
---------------------------------------------------------------------------
function D:EditFrame() return self.frame or self:CreateFrame() end

function D:EditSize()
    local p = self.db.profile
    local scale = p.scale
    return p.width * scale, (self.frame.height or self.frame:GetHeight()) * scale
end

function D:GetPosition()
    local p, f = self.db.profile, self.frame
    local _, height = self:EditSize()
    if p.x then return p.x, p.y - height / 2 end
    local x, y = f:GetCenter()
    local centerX, centerY = UIParent:GetCenter()
    if not (x and centerX) then return 0, 0 end
    return x * p.scale - centerX, y * p.scale - centerY
end

function D:SetPosition(x, y)
    local p = self.db.profile
    local _, height = self:EditSize()
    p.x, p.y = floor(x + 0.5), floor(y + height / 2 + 0.5)
end

function D:EditPlace(x, y)
    local scale = self.db.profile.scale
    local _, height = self:EditSize()
    self.frame:ClearAllPoints()
    self.frame:SetPoint("TOP", UIParent, "CENTER", x / scale, (y + height / 2) / scale)
end

function D:ApplyEditMode() self:Update() end

-- Dungeon Timer, folded into Instance Tracker.
ns.Retire("DungeonTimer", {
    into = "InstanceTracker", defaults = OLD_DEFAULTS, enabledByDefault = false,
    adopt = function(read, write, wasOn, _, hostWasOn)
        local t = write.timer or {}
        if wasOn then t.enabled = true end
        if wasOn and not hostWasOn then write.record = false end
        for k, def in pairs(OLD_DEFAULTS) do
            local v = read(k)
            if v ~= def then t[k] = type(v) == "table" and { unpack(v) } or v end
        end
        if next(t) ~= nil then write.timer = t end
    end,
})
