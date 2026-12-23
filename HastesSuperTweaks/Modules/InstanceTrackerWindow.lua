-- Instance Tracker's window: how many instances you've entered against the game's limits, totals for the runs shown,
-- the runs as a table (or totals per instance), and a run's details over it: its reputation, group and loot.
-- Built the first time it opens, from the same kit as the Super Auction House window, in the settings window's theme.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local I = ns.InstanceTracker
local HST = ns.HST
local W = ns.Widgets
local K = ns.SuperAuctionHouse.Kit -- the flat window parts, shared with the auction house window
local P
local Win = {}
I.Window = Win

local floor, max, min = math.floor, math.max, math.min
local Date, Duration, Commas, Rate = I.Date, I.Duration, I.Commas, I.Rate

local WIDTH, HEIGHT = 980, 600
-- The band holds the lockout card and tiles PAD from its edges; the bar below it is one control tall, inset PAD like
-- the band and the tables, with PAD under it before the table header. GAP spaces the bar's controls.
local FOOT, BAND, BAR, PAD, GAP = 34, 96, K.CONTROL_H, 12, 8
local LOCKOUT_W, DETAIL_W = 330, 340
local PIP, PIP_GAP, PIP_MAX = 10, 6, 20
local LINE = 18
local PERIOD_SECONDS = { week = 7 * 86400, month = 30 * 86400 }
local VIEWS = { { "runs", "Runs" }, { "instances", "Instances" } }
local SCOPES = { { "char", "This character" }, { "all", "All characters" } }
-- The auction value (what the runs' loot sold for at auction as it was looted: a run's av) only shows, as a tile and
-- as a column, while a run shown has one (Win.auction). So do XP (Win.xp) and kills (Win.kills, counted from XP), which
-- runs at the level cap don't have.
local TOTALS = { { "runs", "Runs" }, { "time", "Time inside" }, { "xp", "XP" }, { "rate", "XP an hour" }, { "gold", "Gold" },
    { "auction", "Auction value" }, { "kills", "Kills" }, { "deaths", "Deaths" } }

-- The runs shown, their owners (which character's) and those characters' keys, and the hour's entry times, all reused
-- between refreshes.
local list, owner, keyOf, hourTimes = {}, setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" }), {}
local totals = {}
local byName, instances = {}, {}

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------
-- "Today 14:32", "Yesterday 20:10", "8 Nov 14:32". Remembered per time, and forgotten at midnight when the labels
-- move: the list redraws every second while a run is on.
local whenCache, whenDay, whenAt = {}, nil, nil
local function When(t)
    local now = time()
    if now ~= whenAt then
        whenAt = now
        local day = Date("%Y%m%d", now)
        if day ~= whenDay then whenDay = day; wipe(whenCache) end
    end
    local text = whenCache[t]
    if text then return text end
    local day = Date("%Y%m%d", t)
    local label
    if day == whenDay then label = "Today"
    elseif day == Date("%Y%m%d", now - 86400) then label = "Yesterday"
    else label = Date("%d %b", t):gsub("^0", "") end
    text = label .. " " .. Date("%H:%M", t)
    whenCache[t] = text
    return text
end

-- A run's seconds inside, the live one's up to now.
local function Seconds(run)
    local live, seconds = I:Live()
    if run == live then return seconds end
    return run.d
end

local function ShortXP(xp) return xp > 0 and ns.ShortNumber(xp) or "" end
local function ShortRate(run)
    local rate = Rate(run.xp, Seconds(run))
    return rate and rate > 0 and ns.ShortNumber(rate) or ""
end
local function Count(n) return n > 0 and tostring(n) or "" end
-- A row's gold: as coins where the table draws them, else as text. The column is narrow: from a hundred gold up, the
-- copper goes.
local function Rounded(copper) return copper >= 1000000 and floor(copper / 100 + 0.5) * 100 or copper end
-- A column's money of nil is drawn as an empty cell, which is what a run with none should show.
local function Gold(e) return e.g > 0 and Rounded(e.g) or nil end
local function Auction(e) return (e.av or 0) > 0 and Rounded(e.av) or nil end
local function AuctionHidden() return not Win.auction end
local function XPHidden() return not Win.xp end
local function KillsHidden() return not Win.kills end
local function FreesHidden() return not Win.counting end

-- When a run frees its place in the hour (it counts from when you left it), or nil: it's over and not counted, or
-- it's the run you're inside.
local function FreesIn(r)
    if r == I.run or not r.e or not I.Counted(r) then return nil end
    local left = r.e + 3600 - time()
    return left > 0 and left or nil
end

local function CharacterName(key)
    return key and key:match("^(.-) %- ") or key or ""
end

---------------------------------------------------------------------------
-- Placing the window: where it was dragged (Win.Place, from W.Movable in Build), else mid-screen.
---------------------------------------------------------------------------
local function Profile() return I.db.profile end
-- The tables' hidden columns and the widths the player dragged them to, by table (see K.Table).
local function Columns() return I.db.profile.columns end

local function EffectiveScale()
    return ns.OwnWindowScale(I.db.profile) or W.MainScale()
end

local function FitToScreen()
    local f, scale = Win.frame, EffectiveScale()
    f:SetScale(scale)
    local width = min(WIDTH, (UIParent:GetWidth() or WIDTH) / scale - 30)
    local height = min(HEIGHT, (UIParent:GetHeight() or HEIGHT) / scale - 60)
    f:SetSize(max(760, width), max(480, height))
    Win.Place()
    if Win.options then Win.options:Sync() end
end

---------------------------------------------------------------------------
-- A question over the window: one at a time.
---------------------------------------------------------------------------
local function Confirm(text, onYes)
    local d = Win.confirm
    if not d then
        local veil = CreateFrame("Frame", nil, Win.frame)
        veil:SetAllPoints()
        veil:SetFrameLevel(Win.frame:GetFrameLevel() + 60)
        veil:EnableMouse(true)
        veil:EnableMouseWheel(true)
        veil:SetScript("OnMouseWheel", function() end)
        W.Fill(veil, P.veil, "BACKGROUND"):SetAllPoints()
        local card = CreateFrame("Frame", nil, veil)
        card:SetSize(380, 110)
        card:SetPoint("CENTER")
        card:EnableMouse(true)
        K.Box(card, P.window, P.line)
        local label = K.Text(card, "GameFontHighlight", P.text)
        label:SetPoint("TOPLEFT", 16, -16)
        label:SetPoint("TOPRIGHT", -16, -16)
        label:SetSpacing(2)
        local ok = K.Button(card, "Delete", "primary")
        ok:SetPoint("BOTTOMRIGHT", -16, 14)
        ok:Fit(80)
        local no = K.Button(card, "Cancel")
        no:SetPoint("RIGHT", ok, "LEFT", -6, 0)
        no:Fit(70)
        d = { veil = veil, card = card, label = label }
        ok:SetScript("OnClick", function()
            veil:Hide()
            if d.onYes then d.onYes() end
            d.onYes = nil
        end)
        no:SetScript("OnClick", function() veil:Hide(); d.onYes = nil end)
        veil:SetScript("OnMouseDown", function() veil:Hide(); d.onYes = nil end)
        veil:Hide()
        Win.confirm = d
    end
    d.onYes = onYes
    d.label:SetText(text)
    d.veil:Show()
    d.card:SetHeight(16 + (d.label:GetStringHeight() or 14) + 56)
end

---------------------------------------------------------------------------
-- The band along the top: entries against the limits, and totals for the runs shown
---------------------------------------------------------------------------
local function BuildLockout(band)
    local card = CreateFrame("Frame", nil, band)
    card:SetPoint("TOPLEFT", PAD, -PAD)
    card:SetPoint("BOTTOMLEFT", PAD, PAD)
    card:SetWidth(LOCKOUT_W)
    K.Box(card, P.card, P.border)
    card.title = K.Text(card, "GameFontNormalSmall", P.header)
    card.title:SetPoint("TOPLEFT", 14, -12)
    card.title:SetText("Instances entered")
    card.hour = K.Text(card, "GameFontNormal", P.bright, "RIGHT")
    card.hour:SetPoint("TOPRIGHT", -14, -11)
    card.pips = {}
    card.next = K.Text(card, "GameFontHighlightSmall", P.muted)
    Win.lockout = card
end

-- The pips: one per entry the hour allows, lit for each entry made. Rebuilt when the limit changes.
local function LayoutPips()
    local card, limit = Win.lockout, min(I.db.profile.limitHour, PIP_MAX)
    for i = 1, max(limit, #card.pips) do
        local pip = card.pips[i]
        if not pip and i <= limit then
            pip = W.Dot(card, PIP, P.trackOff)
            pip:SetPoint("LEFT", card, "TOPLEFT", 14 + (i - 1) * (PIP + PIP_GAP), -48)
            card.pips[i] = pip
        end
        if pip then pip:SetShown(i <= limit) end
    end
    card.next:ClearAllPoints()
    card.next:SetPoint("LEFT", card, "TOPLEFT", 14 + limit * (PIP + PIP_GAP) + 4, -48)
    card.next:SetPoint("RIGHT", card, "TOPRIGHT", -14, -48)
    card.pipCount = limit
end

local function SetText(fs, text)
    if fs.shownText ~= text then fs.shownText = text; fs:SetText(text) end
end

-- Counts the hour's entries, lights the pips and says when the next place frees.
local function PaintLockout()
    local card, p = Win.lockout, I.db.profile
    if card.pipCount ~= min(p.limitHour, PIP_MAX) then LayoutPips() end
    local hour = I:Entries(3600, hourTimes)
    SetText(card.hour, hour .. " of " .. p.limitHour .. " this hour")
    for i = 1, card.pipCount do
        local pip = card.pips[i]
        local color = i <= hour and (hour >= p.limitHour and P.warning or P.accent) or P.trackOff
        if pip.painted ~= color then
            pip.painted = color
            W.Paint(pip, color)
        end
    end
    local text
    if hour == 0 then
        text = "None in the last hour"
    else
        local frees = hourTimes[1] + 3600 - time()
        text = (hour >= p.limitHour and "Full: a place frees in " or "The oldest frees in ") .. Duration(max(frees, 1))
    end
    SetText(card.next, text)
end

-- The tiles share what's left of the band, each after the one shown before it, as tall as the lockout card. Only
-- their edges are anchored: a centered point as well pulls two tiles onto each other until the band is resized.
-- Money tiles take two shares: a sum in gold, silver and copper is about twice as wide as a count.
local TILE_SHOWN = { auction = "auction", xp = "xp", rate = "xp", kills = "kills" }
local TILE_SHARES = { gold = 2, auction = 2 }
local function TileShown(tile)
    local flag = TILE_SHOWN[tile.key]
    return not flag or Win[flag] == true
end

local function LayoutTiles()
    local shown, shares = 0, 0
    for _, tile in ipairs(Win.tiles) do
        if TileShown(tile) then
            shown = shown + 1
            shares = shares + (TILE_SHARES[tile.key] or 1)
        end
    end
    -- Every share is a unit wide with a gap after it, the gaps inside a money tile included.
    local share = max(40, floor((Win.band:GetWidth() - LOCKOUT_W - PAD * 3 - 6 * (shares - 1)) / shares))
    local previous
    for _, tile in ipairs(Win.tiles) do
        local show = TileShown(tile)
        tile:SetShown(show)
        if show then
            local left, gap = previous or Win.lockout, previous and 6 or PAD
            tile:ClearAllPoints()
            tile:SetPoint("TOPLEFT", left, "TOPRIGHT", gap, 0)
            tile:SetPoint("BOTTOMLEFT", left, "BOTTOMRIGHT", gap, 0)
            -- A money tile's two shares take the gap between them too, so the row still ends at the band's edge.
            local n = TILE_SHARES[tile.key] or 1
            tile:SetWidth(share * n + 6 * (n - 1))
            previous = tile
        end
    end
end

local function BuildTotals(band)
    Win.tiles, Win.band = {}, band
    for i, spec in ipairs(TOTALS) do
        local tile = CreateFrame("Frame", nil, band)
        K.Box(tile, P.card, P.border)
        tile.value = K.Text(tile, "GameFontNormalLarge", P.bright, "CENTER")
        tile.value:SetPoint("TOP", 0, -22)
        tile.value:SetPoint("LEFT", 6, 0)
        tile.value:SetPoint("RIGHT", -6, 0)
        tile.value:SetWordWrap(false)
        tile.label = K.Text(tile, "GameFontHighlightSmall", P.muted, "CENTER")
        tile.label:SetPoint("BOTTOM", 0, 14)
        tile.label:SetText(spec[2])
        tile.key = spec[1]
        -- Gold with coin textures, where the widget exists; else as text.
        if (spec[1] == "gold" or spec[1] == "auction") and W.MoneyText then
            tile.money = W.MoneyText(tile, "GameFontNormalLarge", P.bright)
            tile.money:SetPoint("TOP", 0, -22)
        end
        Win.tiles[i] = tile
    end
    band:HookScript("OnSizeChanged", LayoutTiles)
    LayoutTiles()
end

-- The tiles that count: their numbers roll to new totals (a kill, a filter changed). Time inside and XP an hour are
-- written as they are: they move with the clock.
local ROLLED = { runs = true, xp = true, kills = true, deaths = true, gold = true, auction = true }
local function XPText(xp) return xp > 0 and ns.ShortNumber(xp) or "0" end

local function PaintTotals()
    -- Just opened, the totals are written as they are; after that the window is up whenever they're painted.
    local instant = Win.rollInstant or false
    Win.rollInstant = nil
    local runs, seconds, xp, gold, auction, kills, deaths = 0, 0, 0, 0, 0, 0, 0
    for i = 1, #list do
        local run = list[i]
        runs, seconds, xp, gold = runs + 1, seconds + Seconds(run), xp + run.xp, gold + run.g
        auction, kills, deaths = auction + (run.av or 0), kills + run.k, deaths + run.dt
    end
    local rate = Rate(xp, seconds)
    -- From 10 hours up, whole hours: the minutes don't fit the tile.
    local inside = seconds >= 36000 and (floor(seconds / 3600) .. "h") or runs > 0 and Duration(seconds) or "0m"
    -- Numbers for the tiles that roll, text for the others.
    totals.runs, totals.time, totals.xp, totals.rate = runs, inside, xp, rate and rate > 0 and ns.ShortNumber(rate) or "--"
    totals.gold, totals.auction, totals.kills, totals.deaths = gold, auction, kills, deaths
    for _, tile in ipairs(Win.tiles) do
        local key = tile.key
        if tile.money then W.Roll(tile.money, totals[key], nil, nil, instant)
        elseif key == "gold" or key == "auction" then W.Roll(tile.value, totals[key], K.Money, nil, instant)
        elseif ROLLED[key] then W.Roll(tile.value, totals[key], key == "xp" and XPText or nil, nil, instant)
        else SetText(tile.value, totals[key]) end
    end
end

---------------------------------------------------------------------------
-- Filters
---------------------------------------------------------------------------
local instanceValues, instanceOrder = { [""] = "All instances" }, { "" }

-- "All instances" first, then by name.
local function ByName(a, b)
    if a == "" or b == "" then return a == "" end
    return a < b
end

-- The instances among the scoped runs, for the filter menu.
local function InstanceEntries()
    for key in pairs(instanceValues) do if key ~= "" then instanceValues[key] = nil end end
    wipe(instanceOrder)
    instanceOrder[1] = ""
    local p = I.db.profile
    for key, char in pairs(I.db.global.chars) do
        if p.scope == "all" or key == HST.charKey then
            for _, run in ipairs(char.runs) do
                if not instanceValues[run.n] then
                    instanceValues[run.n] = run.n
                    instanceOrder[#instanceOrder + 1] = run.n
                end
            end
        end
    end
    table.sort(instanceOrder, ByName)
    return instanceValues, instanceOrder
end

local function BuildBar(bar)
    -- The profile is read at each click: it can change while the window exists.
    Win.views = K.Pills(bar, VIEWS, function(key)
        I.db.profile.view = key
        Win.Refresh()
    end)
    Win.views:SetPoint("LEFT", 0, 0)
    Win.scopes = K.Pills(bar, SCOPES, function(key)
        I.db.profile.scope = key
        Win.instance = ""
        Win.instanceSelect:Refresh()
        Win.Refresh()
    end)
    Win.scopes:SetPoint("LEFT", Win.views, "RIGHT", GAP, 0)
    Win.periodSelect = K.Select(bar, function() return I.PERIODS, I.PERIOD_ORDER end,
        function() return I.db.profile.period end, function(key) I.db.profile.period = key; Win.Refresh() end)
    Win.periodSelect:SetWidth(140)
    Win.periodSelect:SetPoint("LEFT", Win.scopes, "RIGHT", GAP, 0)
    Win.instance = ""
    Win.instanceSelect = K.Select(bar, InstanceEntries, function() return Win.instance end,
        function(key) Win.instance = key; Win.Refresh() end)
    Win.instanceSelect:SetWidth(220)
    Win.instanceSelect:SetPoint("LEFT", Win.periodSelect, "RIGHT", GAP, 0)
end

local function PaintBar()
    local p = I.db.profile
    Win.views:Choose(p.view)
    Win.scopes:Choose(p.scope)
    Win.periodSelect:Refresh()
    -- Only the runs have the instance filter: its menu is read through then, and an instance whose runs are all gone
    -- (deleted, or the history cleared) is no longer filtered by.
    local runs = p.view == "runs"
    if runs then
        if Win.instance ~= "" and not InstanceEntries()[Win.instance] then Win.instance = "" end
        Win.instanceSelect:Refresh()
    end
    Win.instanceSelect:SetShown(runs)
end

---------------------------------------------------------------------------
-- The runs
---------------------------------------------------------------------------
-- When the period shown begins.
local function Cutoff()
    local period = I.db.profile.period
    if period == "today" then
        local t = Date("*t")
        t.hour, t.min, t.sec = 0, 0, 0
        return time(t)
    end
    local seconds = PERIOD_SECONDS[period]
    return seconds and (time() - seconds) or 0
end

-- Fills `list` with the runs the filters allow, newest first, and remembers whose each is, and whether any has an
-- auction value to show.
local function Collect()
    wipe(list)
    local p, cutoff, filter = I.db.profile, Cutoff(), Win.instance or ""
    local auction, xp, kills, counting = false, false, false, false
    local hourAgo = time() - 3600
    for key, char in pairs(I.db.global.chars) do
        if p.scope == "all" or key == HST.charKey then
            keyOf[char] = key
            local runs = char.runs
            for i = #runs, 1, -1 do
                local run = runs[i]
                if run.t < cutoff then break end
                if p.view ~= "runs" or filter == "" or run.n == filter then
                    list[#list + 1] = run
                    owner[run] = char
                    if run.av then auction = true end
                    if run.xp > 0 then xp = true end
                    if run.k > 0 then kills = true end
                    if run.e and run.e > hourAgo and I.Counted(run) then counting = true end
                end
            end
        end
    end
    Win.auction, Win.xp, Win.kills, Win.counting = auction, xp, kills, counting
end

local RUN_COLUMNS = {
    { key = "t", title = "When", width = 118, text = function(r) return When(r.t) end, sort = function(r) return r.t end },
    { key = "n", title = "Instance", fill = 1, text = function(r) return r.n end, sort = function(r) return r.n end },
    { key = "char", title = "Character", width = 110, hide = function() return I.db.profile.scope ~= "all" end,
        text = function(r) local c = owner[r]; return c and (ns.ClassCode(c.class) .. CharacterName(keyOf[c]) .. "|r") or "" end,
        sort = function(r) local c = owner[r]; return c and keyOf[c] or "" end },
    { key = "lv", title = "Level", width = 72, justify = "CENTER", text = function(r) return r.lv2 and (r.lv .. " > " .. r.lv2) or tostring(r.lv) end,
        sort = function(r) return r.lv end },
    { key = "d", title = "Time", width = 68, justify = "RIGHT", text = function(r) return Duration(Seconds(r)) end, sort = Seconds },
    { key = "xp", title = "XP", width = 66, justify = "RIGHT", hide = XPHidden, text = function(r) return ShortXP(r.xp) end, sort = function(r) return r.xp end },
    { key = "rate", title = "XP an hour", width = 78, justify = "RIGHT", hide = XPHidden, text = ShortRate, sort = function(r) return Rate(r.xp, Seconds(r)) or 0 end },
    { key = "g", title = "Gold", width = 100, justify = "RIGHT", money = Gold, sort = function(r) return r.g end },
    { key = "av", title = "Auction value", width = 96, justify = "RIGHT", hide = AuctionHidden, money = Auction,
        sort = function(r) return r.av or 0 end },
    { key = "k", title = "Kills", width = 50, justify = "RIGHT", hide = KillsHidden, text = function(r) return Count(r.k) end, sort = function(r) return r.k end },
    { key = "dt", title = "Deaths", width = 58, justify = "RIGHT", text = function(r) return Count(r.dt) end, sort = function(r) return r.dt end },
    { key = "grp", title = "Group", width = 52, justify = "RIGHT", text = function(r) return r.grp and tostring(#r.grp + 1) or "" end,
        sort = function(r) return r.grp and #r.grp or 0 end },
    { key = "frees", title = "Frees in", width = 64, justify = "RIGHT", hide = FreesHidden,
        text = function(r) local left = FreesIn(r); return left and Duration(max(left, 60)) or "" end,
        sort = function(r) return FreesIn(r) or 0 end },
}

local function LiveColor(r)
    if r == I.run then return P.accent end
    return P.text
end
for _, column in ipairs(RUN_COLUMNS) do
    if column.key == "t" or column.key == "d" then column.color = LiveColor end
end

local INSTANCE_COLUMNS = {
    { key = "n", title = "Instance", fill = 1, text = function(e) return e.n end, sort = function(e) return e.n end },
    { key = "runs", title = "Runs", width = 56, justify = "RIGHT", text = function(e) return tostring(e.runs) end, sort = function(e) return e.runs end },
    { key = "d", title = "Time", width = 76, justify = "RIGHT", text = function(e) return Duration(e.d) end, sort = function(e) return e.d end },
    { key = "avg", title = "Average", width = 76, justify = "RIGHT", text = function(e) return Duration(e.d / e.runs) end, sort = function(e) return e.d / e.runs end },
    { key = "xp", title = "XP", width = 72, justify = "RIGHT", hide = XPHidden, text = function(e) return ShortXP(e.xp) end, sort = function(e) return e.xp end },
    { key = "rate", title = "XP an hour", width = 82, justify = "RIGHT", hide = XPHidden, text = function(e) local r = Rate(e.xp, e.d); return r and r > 0 and ns.ShortNumber(r) or "" end,
        sort = function(e) return Rate(e.xp, e.d) or 0 end },
    { key = "g", title = "Gold", width = 100, justify = "RIGHT", money = Gold, sort = function(e) return e.g end },
    { key = "av", title = "Auction value", width = 96, justify = "RIGHT", hide = AuctionHidden, money = Auction,
        sort = function(e) return e.av or 0 end },
    { key = "k", title = "Kills", width = 56, justify = "RIGHT", hide = KillsHidden, text = function(e) return Count(e.k) end, sort = function(e) return e.k end },
    { key = "dt", title = "Deaths", width = 60, justify = "RIGHT", text = function(e) return Count(e.dt) end, sort = function(e) return e.dt end },
    { key = "last", title = "Last run", width = 118, justify = "RIGHT", text = function(e) return When(e.last) end, sort = function(e) return e.last end },
}

-- Totals per instance from the runs collected. Entries are kept between refreshes.
local function Aggregate()
    for _, e in pairs(byName) do e.runs = 0 end
    for i = 1, #list do
        local run = list[i]
        local e = byName[run.n]
        if not e then e = { n = run.n, runs = 0 }; byName[run.n] = e end
        if e.runs == 0 then e.d, e.xp, e.g, e.av, e.k, e.dt, e.last = 0, 0, 0, 0, 0, 0, 0 end
        e.runs, e.d, e.xp, e.g, e.k, e.dt = e.runs + 1, e.d + Seconds(run), e.xp + run.xp, e.g + run.g, e.k + run.k, e.dt + run.dt
        e.av = e.av + (run.av or 0)
        if run.t > e.last then e.last = run.t end
    end
    wipe(instances)
    for _, e in pairs(byName) do
        if e.runs > 0 then instances[#instances + 1] = e end
    end
end

---------------------------------------------------------------------------
-- A run's details
---------------------------------------------------------------------------
local function DetailLine(pane, i)
    local line = pane.lines[i]
    if line then return line end
    line = CreateFrame("Button", nil, pane.scroll.child)
    line:SetHeight(LINE)
    line:SetPoint("LEFT")
    line:SetPoint("RIGHT")
    line.icon = line:CreateTexture(nil, "ARTWORK")
    line.icon:SetSize(LINE - 2, LINE - 2)
    line.icon:SetPoint("LEFT", 0, 0)
    line.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    line.left = K.Text(line, "GameFontHighlightSmall", P.text)
    line.left:SetPoint("LEFT", 0, 0)
    line.left:SetWordWrap(false)
    line.right = K.Text(line, "GameFontHighlightSmall", P.bright, "RIGHT")
    line.right:SetPoint("RIGHT", 0, 0)
    line.left:SetPoint("RIGHT", line.right, "LEFT", -6, 0)
    if W.MoneyText then
        line.money = W.MoneyText(line, "GameFontHighlightSmall", P.bright)
        line.money:SetPoint("RIGHT", 0, 0)
    end
    line:SetScript("OnEnter", function(self)
        if self.item then
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetItemByID(self.item)
            GameTooltip:Show()
        elseif self.tip then
            W.Paint(self.left, P.accent)
            GameTooltip:SetOwner(self, "ANCHOR_LEFT")
            GameTooltip:SetText(self.tip, 1, 1, 1)
            GameTooltip:Show()
        end
    end)
    line:SetScript("OnLeave", function(self)
        if self.tip then W.Paint(self.left, P.text) end
        GameTooltip:Hide()
    end)
    line:SetScript("OnClick", function(self)
        if self.onClick then self.onClick() end
    end)
    pane.lines[i] = line
    return line
end

-- Lays the next line: a header (left in the header color), or a label and a value, with an icon for an item. An
-- amount of money goes in `money` (copper) and draws with coins.
local function Put(pane, left, right, header, icon, item, money, onClick, tip)
    pane.count = pane.count + 1
    local line = DetailLine(pane, pane.count)
    local gap = header and (pane.count > 1 and 10 or 0) or 0
    line:ClearAllPoints()
    line:SetPoint("TOPLEFT", 0, -(pane.y + gap))
    line:SetPoint("TOPRIGHT", 0, -(pane.y + gap))
    pane.y = pane.y + gap + LINE
    line.item, line.onClick, line.tip = item, onClick, tip
    line.icon:SetShown(icon ~= nil)
    if icon then line.icon:SetTexture(icon) end
    local coins = money ~= nil and line.money ~= nil
    if coins then line.money:SetMoney(money) end
    if line.money then line.money:SetShown(coins) end
    line.left:ClearAllPoints()
    line.left:SetPoint("LEFT", icon and LINE + 4 or 0, 0)
    line.left:SetPoint("RIGHT", coins and line.money or line.right, "LEFT", -6, 0)
    line.left:SetText(left or "")
    W.Paint(line.left, header and P.header or P.text)
    line.right:SetText(coins and "" or right or (money ~= nil and K.Money(money)) or "")
    line:Show()
end

-- A run's details open over the window, on a veil that closes them when clicked.
local function BuildDetail()
    local veil = CreateFrame("Frame", nil, Win.frame)
    veil:SetAllPoints()
    veil:SetFrameLevel(Win.frame:GetFrameLevel() + 40)
    veil:EnableMouse(true)
    veil:EnableMouseWheel(true)
    veil:SetScript("OnMouseWheel", function() end)
    veil:SetScript("OnMouseDown", function() Win.Select(nil) end)
    W.Fill(veil, P.veil, "BACKGROUND"):SetAllPoints()
    local pane = CreateFrame("Frame", nil, veil)
    pane:SetSize(DETAIL_W, 200)
    pane:SetPoint("CENTER")
    pane:EnableMouse(true)
    pane:EnableMouseWheel(true)
    pane:SetScript("OnMouseWheel", function() end)
    pane.veil = veil
    K.Box(pane, P.window, P.line)
    pane.title = K.Text(pane, "GameFontNormal", P.title)
    pane.title:SetPoint("TOPLEFT", 14, -14)
    pane.title:SetPoint("TOPRIGHT", -36, -14)
    pane.title:SetWordWrap(false)
    pane.when = K.Text(pane, "GameFontHighlightSmall", P.muted)
    pane.when:SetPoint("TOPLEFT", 14, -32)
    pane.when:SetPoint("TOPRIGHT", -14, -32)
    local close = K.Close(pane)
    close:SetPoint("TOPRIGHT", -6, -8)
    close:SetScript("OnClick", function() Win.Select(nil) end)
    pane.scroll = W.ScrollArea(pane)
    pane.scroll:SetPoint("TOPLEFT", 14, -54)
    pane.scroll:SetPoint("BOTTOMRIGHT", -22, 46)
    pane.lines, pane.count, pane.y = {}, 0, 0
    pane.delete = K.Button(pane, "Delete run", "ghost")
    pane.delete:Fit(90)
    pane.delete:SetPoint("BOTTOMRIGHT", -10, 10)
    pane.delete:SetScript("OnClick", function()
        local run, char = Win.selected, Win.selected and owner[Win.selected]
        if not (run and char) then return end
        if run == I.run then return end
        Confirm("Delete this " .. run.n .. " run from " .. When(run.t) .. "?", function()
            Win.Select(nil)
            I:DeleteRun(char, run)
        end)
    end)
    veil:Hide()
    Win.detail = pane
end

local function ItemInfo(id)
    local name, _, quality, _, _, _, _, _, _, icon = C_Item.GetItemInfo(id)
    return name, quality, icon
end

local ITEM_LOADED = "GET_ITEM_INFO_RECEIVED" -- heard only while a loot line waits for its item's name
local awaited = {} -- the IDs of those items
local detailQueued = false

local function PaintDetail()
    local pane, run = Win.detail, Win.selected
    wipe(awaited)
    if not run or not owner[run] then
        if Win.selected then Win.selected = nil end
        Win.frame:UnregisterEvent(ITEM_LOADED)
        pane.veil:Hide()
        return
    end
    pane.veil:Show()
    local seconds = Seconds(run)
    local live = run == I.run
    pane.title:SetText(run.n .. (run.df and run.df ~= "" and (" (" .. run.df .. ")") or ""))
    local char = owner[run]
    pane.when:SetText(When(run.t) .. (live and ", still inside" or run.e and (" to " .. Date("%H:%M", run.e)) or "")
        .. (I.db.profile.scope == "all" and (", " .. CharacterName(keyOf[char])) or ""))
    pane.count, pane.y = 0, 0
    Put(pane, "Time inside", I.LongDuration(seconds))
    if run.re then Put(pane, "Re-entered", I.Plural(run.re, "time", "times")) end
    Put(pane, "Level", run.lv2 and (run.lv .. " to " .. run.lv2) or tostring(run.lv))
    local rate = Rate(run.xp, seconds)
    Put(pane, "XP", Commas(run.xp) .. (rate and rate > 0 and (", " .. ns.ShortNumber(rate) .. " an hour") or ""))
    Put(pane, "Gold gained", nil, false, nil, nil, run.g)
    if run.sp > 0 then Put(pane, "Gold spent", nil, false, nil, nil, run.sp) end
    if run.av then Put(pane, "Auction value of loot", nil, false, nil, nil, run.av) end
    Put(pane, "Kills", tostring(run.k))
    Put(pane, "Deaths", tostring(run.dt))
    if run.dl and #run.dl > 0 then
        Put(pane, "Death Log", nil, true)
        local dr = ns.DeathRecap
        local canOpen = dr and dr:IsEnabled() and dr.OpenAtTime and char == I:Character()
        for _, d in ipairs(run.dl) do
            local ts = d.t
            local click = canOpen and function()
                if not dr:OpenAtTime(ts) then
                    HST:Print("That death is no longer in Death Recap's saved history.")
                end
            end or nil
            Put(pane, d.s or "Died", Date("%H:%M", ts), false, nil, nil, nil,
                click, click and "Click to view in Death Recap" or nil)
        end
    end
    if run.rep then
        Put(pane, "Reputation", nil, true)
        for faction, change in pairs(run.rep) do
            Put(pane, faction, (change > 0 and "+" or "") .. Commas(change))
        end
    end
    if run.grp and #run.grp > 0 then
        local sum, known = run.lv, 1
        for _, member in ipairs(run.grp) do
            if member.l then sum, known = sum + member.l, known + 1 end
        end
        Put(pane, "Group", I.Plural(#run.grp + 1, "player", "players")
            .. (known > 1 and (", level " .. floor(sum / known + 0.5) .. " on average") or ""), true)
        for _, member in ipairs(run.grp) do Put(pane, ns.ClassCode(member.c) .. member.n .. "|r") end
    end
    if run.items and #run.items > 0 then
        Put(pane, "Loot", nil, true)
        local minQuality = I.db.profile.lootQuality
        for _, item in ipairs(run.items) do
            local name, quality, icon = ItemInfo(item[1])
            if not name then
                awaited[item[1]] = true
                C_Item.RequestLoadItemDataByID(item[1])
            end
            if not quality or quality >= minQuality then
                Put(pane, (quality and K.QualityCode(quality) or "|cffffffff") .. (name or ("Item " .. item[1])) .. "|r",
                    item[2] > 1 and ("x" .. item[2]) or "", false, icon or "Interface\\Icons\\INV_Misc_QuestionMark", item[1])
            end
        end
    end
    if next(awaited) then Win.frame:RegisterEvent(ITEM_LOADED) else Win.frame:UnregisterEvent(ITEM_LOADED) end
    for i = pane.count + 1, #pane.lines do pane.lines[i]:Hide() end
    pane.scroll:SetContentHeight(pane.y + 4)
    -- As tall as its lines, within the window.
    local height = min(54 + pane.y + 4 + 46, Win.frame:GetHeight() - 2 * PAD)
    if pane.height ~= height then pane.height = height; pane:SetHeight(height) end
    pane.delete:SetDisabled(live)
    pane.delete.tipText = live and "You're still inside." or nil
end

-- An item loaded, this addon's or another's: the details are drawn again for the ones they wait for, once for all
-- that come in one frame.
local function ItemLoaded(_, _, id, success)
    if detailQueued or not success or not awaited[id] then return end
    detailQueued = true
    C_Timer.After(0, function()
        detailQueued = false
        if Win.selected and Win.frame:IsShown() then PaintDetail() end
    end)
end

function Win.Select(run)
    Win.selected = run
    PaintDetail()
    Win.table:Redraw()
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
-- The tables take the body under the band and the bar.
function Win.Layout()
    for _, t in pairs(Win.tables) do
        t:ClearAllPoints()
        t:SetPoint("TOPLEFT", Win.body, "TOPLEFT", PAD, -(BAND + BAR + PAD))
        t:SetPoint("BOTTOMRIGHT", Win.body, "BOTTOMRIGHT", -PAD, PAD)
    end
end

local function PaintStatus()
    local char = HST.charKey and I.db.global.chars[HST.charKey]
    local runs = char and #char.runs or 0
    local text = runs == 0 and "No runs saved for this character yet. Enter a dungeon or raid and it's recorded."
        or (I.Plural(runs, "run", "runs") .. " saved for this character since " .. Date("%d %b %Y", char.runs[1].t):gsub("^0", ""))
    SetText(Win.status, text)
    -- Clear history deletes what's in scope, whatever the period and instance filters show.
    local any = runs > 0
    if not any and I.db.profile.scope == "all" then
        for _, other in pairs(I.db.global.chars) do
            if #other.runs > 0 then any = true; break end
        end
    end
    Win.clear:SetDisabled(not any)
end

local function PaintLive()
    local run, seconds = I:Live()
    SetText(Win.live, run and (run.n .. ", " .. Duration(seconds)) or "")
end

-- Gold is written in the money style, which the settings window can switch while this is open.
ns.OnMoneyStyle(function() if Win.frame and Win.frame:IsShown() then Win.Refresh() end end)

function Win.Refresh()
    local p = I.db.profile
    Win.dirty = nil
    PaintBar()
    Collect()
    -- The auction value's, XP's and kills' tiles and columns come and go with the runs shown. Another profile has
    -- column widths of its own.
    if Win.shownColumns ~= p.columns or Win.shownAuction ~= Win.auction or Win.shownXP ~= Win.xp or Win.shownKills ~= Win.kills
        or Win.shownCounting ~= Win.counting then
        Win.shownColumns = p.columns
        Win.shownAuction, Win.shownXP, Win.shownKills, Win.shownCounting = Win.auction, Win.xp, Win.kills, Win.counting
        LayoutTiles()
        Win.tables.runs:Layout()
        Win.tables.instances:Layout()
    end
    PaintTotals()
    PaintLockout()
    PaintLive()
    PaintStatus()
    local runs = p.view == "runs"
    Win.tables.runs:SetShown(runs)
    Win.tables.instances:SetShown(not runs)
    Win.table = runs and Win.tables.runs or Win.tables.instances
    if runs then
        -- The Character column comes and goes with the scope.
        if Win.shownScope ~= p.scope then Win.shownScope = p.scope; Win.tables.runs:Layout() end
        Win.tables.runs:SetEntries(list, true)
    else
        Aggregate()
        Win.tables.instances:SetEntries(instances, true)
    end
    Win.Layout()
    PaintDetail()
end

-- The columns of a run that change while you're inside: sorted by one of them, the live run can change places.
local LIVE_SORTS = { d = true, xp = true, rate = true, g = true, av = true, k = true, dt = true, grp = true }

-- Whether the live run's events (I:Refresh) changed more than its own row, the totals and its details: it isn't
-- listed, its first auction value brings that column in, the table is sorted by one of its numbers, or the table
-- shows totals per instance.
local function LiveNeedsAll(run)
    if not run or not owner[run] or I.db.profile.view ~= "runs" then return true end
    if run.av and not Win.auction then return true end
    if (run.xp > 0 and not Win.xp) or (run.k > 0 and not Win.kills) then return true end
    return LIVE_SORTS[Win.tables.runs.sortKey] == true
end

-- The live run's row, when it's in view: the other rows show runs that are over.
local function PaintLiveRow(run)
    local runs = Win.tables.runs
    if Win.table ~= runs then return end
    for _, row in ipairs(runs.rows) do
        if row.entry == run then
            runs:FillRow(row, run)
            runs:PaintRow(row)
            return
        end
    end
end

-- Once a second while shown: the live run's time and row, the totals it adds to, and when the next place frees. The
-- run's events since the last look are drawn by that too; all of it only when they changed more (LiveNeedsAll).
local function Tick()
    if not Win.frame:IsShown() then return end
    local run = I.run
    if Win.dirty then
        Win.dirty = nil
        if LiveNeedsAll(run) then return Win.Refresh() end
    end
    PaintLive()
    if run then
        PaintTotals()
        PaintLiveRow(run)
        if Win.selected == run then PaintDetail() end
    end
    if #hourTimes > 0 or run then PaintLockout() end
    local minute = floor(time() / 60)
    if Win.counting and Win.minute ~= minute then
        Win.minute = minute
        Win.Refresh()
    end
end

local function Build()
    P = K.Palette()
    local f = CreateFrame("Frame", "HSTInstanceTracker", UIParent)
    Win.frame = f
    f:Hide()
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function() end)
    W.Fill(f, P.window):SetAllPoints()
    W.Border(f, P.border)
    table.insert(UISpecialFrames, "HSTInstanceTracker")

    local head, _, settings = W.WindowHead(f, "Instance Tracker", { cog = "InstanceTracker", colors = P })
    Win.Place = W.Movable(f, head, { profile = Profile })
    Win.live = K.Text(head, "GameFontHighlight", P.accent)
    Win.live:SetPoint("LEFT", head.title, "RIGHT", 14, 0)
    -- Its scale sits in the window's options, as in every window, so the title bar keeps to the title and icons.
    Win.options = W.WindowOptions(f, head, settings, {
        tip = "Scale, or put the window back where it opens.",
        scale = {
            min = 0.6, max = 1.5,
            get = EffectiveScale,
            set = function(scale)
                local p = I.db.profile
                p.scale = scale
                p.scaleOverride = true
                Win.Apply()
                HST:RefreshSettings()
            end,
            reset = function()
                local p = I.db.profile
                p.scaleOverride = false
                Win.Apply()
                HST:RefreshSettings()
            end,
            isCustom = function() return I.db.profile.scaleOverride == true end,
        },
        resetPosition = function()
            local p = I.db.profile
            p.posX, p.posY = nil, nil
            Win.Place()
        end,
    })
    W.OnMainScale(function()
        if Win.frame and not I.db.profile.scaleOverride then Win.Apply() end
    end)

    local foot = CreateFrame("Frame", nil, f)
    W.Inside(foot, f, "BOTTOMLEFT", "BOTTOMRIGHT")
    foot:SetHeight(FOOT)
    W.Movable(f, foot)
    W.Fill(foot, P.titlebar, "BACKGROUND", 1):SetAllPoints()
    local footRule = W.Fill(foot, P.border, "ARTWORK")
    footRule:SetPoint("TOPLEFT")
    footRule:SetPoint("TOPRIGHT")
    W.Line(footRule)
    Win.status = K.Text(foot, "GameFontHighlightSmall", P.muted)
    Win.status:SetPoint("LEFT", 12, 0)
    Win.status:SetPoint("RIGHT", -140, 0)
    Win.status:SetWordWrap(false)
    Win.clear = K.Button(foot, "Clear history", "ghost")
    Win.clear:Fit(90)
    Win.clear:SetPoint("RIGHT", -10, 0)
    Win.clear:SetScript("OnClick", function()
        local all = I.db.profile.scope == "all"
        local count = 0
        for key, char in pairs(I.db.global.chars) do
            if all or key == HST.charKey then count = count + #char.runs end
        end
        Confirm("Delete the " .. I.Plural(count, "run", "runs") .. " saved for " .. (all and "all characters" or "this character")
            .. "? A run you're still inside stays. Runs from the last day still count toward the limits.", function()
            Win.Select(nil)
            I:ClearHistory(all)
        end)
    end)

    local body = CreateFrame("Frame", nil, f)
    body:SetPoint("TOPLEFT", head, "BOTTOMLEFT")
    body:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT")
    Win.body = body

    local band = CreateFrame("Frame", nil, body)
    band:SetPoint("TOPLEFT")
    band:SetPoint("TOPRIGHT")
    band:SetHeight(BAND)
    BuildLockout(band)
    LayoutPips()
    BuildTotals(band)

    local bar = CreateFrame("Frame", nil, body)
    bar:SetPoint("TOPLEFT", PAD, -BAND)
    bar:SetPoint("TOPRIGHT", -PAD, -BAND)
    bar:SetHeight(BAR)
    BuildBar(bar)

    Win.tables = {}
    Win.tables.runs = K.Table(body, { id = "runs", columnStore = Columns, rowHeight = 24, columns = RUN_COLUMNS,
        empty = "No runs here yet.",
        isSelected = function(run) return run == Win.selected end,
        onClick = function(run, button)
            if button == "RightButton" then
                K.Menu(Win.tables.runs, function(root)
                    if root.CreateTitle then root:CreateTitle(run.n) end
                    if run ~= I.run then
                        root:CreateButton("Delete run", function()
                            local char = owner[run]
                            if char then
                                if Win.selected == run then Win.Select(nil) end
                                I:DeleteRun(char, run)
                            end
                        end)
                    end
                end)
                return
            end
            Win.Select(Win.selected ~= run and run or nil)
        end,
        onLeave = function() end })
    Win.tables.runs:SortBy("t", true)
    Win.tables.instances = K.Table(body, { id = "instances", columnStore = Columns, rowHeight = 24,
        columns = INSTANCE_COLUMNS, empty = "No runs here yet.",
        onClick = function(entry)
            I.db.profile.view = "runs"
            Win.instance = entry.n
            Win.Refresh()
        end,
        onLeave = function() end })
    Win.tables.instances:SortBy("runs", true)
    Win.tables.instances:Hide()
    Win.table = Win.tables.runs
    BuildDetail()
    Win.Layout()

    f:SetScript("OnEvent", ItemLoaded)
    f:SetScript("OnShow", function()
        -- Shown again after the UI was hidden (Alt+Z, a cinematic), where OnHide leaves everything running.
        if not Win.ticker then Win.ticker = C_Timer.NewTicker(1, Tick) end
        Win.rollInstant = true
        Win.Refresh()
    end)
    f:SetScript("OnHide", function()
        -- Hiding the whole UI (Alt+Z, a cinematic) fires this with the window still shown: a "Delete run?" waiting
        -- for an answer should still be waiting when the UI comes back.
        if f:IsShown() then return end
        if Win.ticker then Win.ticker:Cancel(); Win.ticker = nil end
        f:UnregisterEvent(ITEM_LOADED)
        if Win.confirm then Win.confirm.veil:Hide(); Win.confirm.onYes = nil end
    end)
    FitToScreen()
    W.FitIcons() -- the rules were drawn before the window took its scale
end

function Win.Toggle()
    if not Win.frame then Build() end
    if Win.frame:IsShown() then return Win.Close() end
    FitToScreen()
    Win.frame:Show()
    W.FadeIn(Win.frame, 0.14, 0.35)
end

function Win.Close()
    local f = Win.frame
    if not f or not f:IsShown() then return end
    -- Closed while the whole UI is hidden (Alt+Z, a cinematic), no OnHide comes: the ticker would run on.
    local visible = f:IsVisible()
    f:Hide()
    if not visible then f:GetScript("OnHide")(f) end
end

-- Settings changed while the window exists.
function Win.Apply()
    FitToScreen()
    W.FitIcons()
    if Win.frame:IsShown() then Win.Refresh() end
end
