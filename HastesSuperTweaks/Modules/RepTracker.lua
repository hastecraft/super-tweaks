-- Rep Tracker: the XP Tracker's bar for a reputation, with rep per hour and time to the next standing. Right-click it
-- to pick the faction (or follow the game's watched one) and to start the session over.
-- The bar itself is the tracker bar shared with XP Tracker (ns.TrackerBar, XPTracker.lua).
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local R = HST:NewFeature("RepTracker", {
    name = "Rep Tracker", category = "leveling", order = 1.5, command = "rep", enabledByDefault = false,
    summary = "A reputation bar with rep per hour and time to the next standing.",
    examples = { { "hideCombat", "Hide in combat" }, { "mouseover", "Show only on mouseover" }, { "width", "Bar width" }, "font" },
    essentials = { "hideBlizzard", { "hideCombat", "Hide in combat" }, { "mouseover", "Show only on mouseover" },
        { "width", "Bar width" } },
    description = "A reputation bar that shows how fast you're gaining rep and how long until your next standing. "
        .. "Right-click it to choose the faction or reset the session. Move it in Edit Mode.",
})
ns.RepTracker = R
ns.MixTrackerBar(R)
local min, max = math.min, math.max
local textDefault = ns.TrackerLabel

R.defaults = { profile = {
    locked = true, width = 600, height = 24, scale = 1,
    x = 0, y = -290, strata = "MEDIUM", alpha = 1, combatAlpha = 1,
    hideCombat = false, hideMax = false, hideDungeon = false, hideRaid = false,
    mouseover = false, clickThrough = false, ignoreMouseInCombat = true,
    hideBlizzard = false, tooltip = true,
    reverse = false, orientation = "HORIZONTAL", texture = ns.GLOBAL_TEXTURE,
    texturePath = "", backgroundTexture = "Solid", backgroundPath = "",
    font = "Inter Semi Bold", fontPath = "", outline = "OUTLINE", textScale = 1,
    standingColor = true, repColor = { 0.00, 0.60, 0.10, 1 },
    backgroundColor = { 0.035, 0.045, 0.06, 0.90 }, borderColor = { 0, 0, 0, 1 },
    border = 1, padding = 1, ticks = 10, tickColor = { 0, 0, 0, 0.32 },
    spark = true, sparkColor = { 1, 1, 1, 0.65 }, sparkWidth = 2,
    numberClassColor = true, numberColor = { 1, 0.86, 0.45, 1 },
    compact = true, decimals = 1, resetOnLogin = true, resetOnReload = false,
    pauseAFK = true, updateInterval = 1, perLayout = true, layouts = {},
    texts = {
        name = textDefault("{name}", "LEFT", 8, 0, 13, "LEFT"),
        progress = textDefault("{rep} / {max}", "CENTER", 0, 0, 13, "CENTER"),
        percent = textDefault("{percent}%", "RIGHT", -8, 0, 13, "RIGHT"),
        rate = textDefault("{rate} rep/hr", "TOPLEFT", 0, 21, 12, "LEFT", true),
        standing = textDefault("{standing}", "TOPRIGHT", 0, 21, 12, "RIGHT", true),
        session = textDefault("Session {session}  |  +{gained} rep", "BOTTOMLEFT", 0, -21, 12, "LEFT", true),
        next = textDefault("{next} in {ttl}", "BOTTOMRIGHT", 0, -21, 12, "RIGHT", true),
    },
-- factionID 0 follows the game's watched faction. session.faction is the faction the session counts.
}, char = { factionID = 0, session = { seconds = 0, gained = 0 } } }

R.FRAME_NAME = "HastesSuperTweaksRepBar"
R.FILLS = { "rep" }
R.blizzardKind = "Reputation"
R.SAMPLE_GAINED = 1400
R.TIMED = { rate = true, ttl = true, session = true }
R.QUEST, R.CLOCKS = {}, {}
-- Names and standings are words, not numbers.
R.NUMBER_KIND = { name = false, standing = false, next = false }
R.TOOLTIP_ROWS = { { "Faction", "name" }, { "Standing", "standing" }, { "Reputation", "progress" },
    { "Remaining", "remaining" }, { "Rep per hour", "rate" }, { "Time to next standing", "ttl" },
    { "Session", "session" }, { "Session rep", "gained" } }
R.AMOUNT = "rep"
R.CLICK_TIP, R.DRAG_TIP = "Right-click to choose a faction", "Drag to move. Right-click to choose a faction"

---------------------------------------------------------------------------
-- Factions. Forever has C_Reputation; Classic Era the older globals.
---------------------------------------------------------------------------
local Rep = C_Reputation
local MAX_REACTION = MAX_REPUTATION_REACTION or 8

-- A faction's id, name, standing (1-8), standing's start and end, and current value; the watched one for id 0.
local function ReadFaction(id)
    if Rep and Rep.GetFactionDataByID then
        local d
        if id and id > 0 then d = Rep.GetFactionDataByID(id) else d = Rep.GetWatchedFactionData() end
        if not d or not d.factionID or d.factionID == 0 then return nil end
        return d.factionID, d.name, d.reaction, d.currentReactionThreshold, d.nextReactionThreshold, d.currentStanding
    end
    if id and id > 0 then
        if not GetFactionInfoByID then return nil end
        local name, _, standing, low, high, value = GetFactionInfoByID(id)
        if not name then return nil end
        return id, name, standing, low, high, value
    end
    if not GetWatchedFactionInfo then return nil end
    local name, standing, low, high, value, factionID = GetWatchedFactionInfo()
    if not name or not factionID or factionID == 0 then return nil end
    return factionID, name, standing, low, high, value
end

-- The reputation list's entry at index: name, header, has rep of its own, collapsed, id, standing, child.
local function Entry(index)
    if Rep and Rep.GetFactionDataByIndex then
        local d = Rep.GetFactionDataByIndex(index)
        if not d then return nil end
        return d.name, d.isHeader, not d.isHeader or d.isHeaderWithRep, d.isCollapsed, d.factionID, d.reaction, d.isChild
    end
    local name, _, standing, _, _, _, _, _, header, collapsed, hasRep, _, child, id = GetFactionInfo(index)
    return name, header, not header or hasRep, collapsed, id, standing, child
end

local function NumFactions() return (Rep and Rep.GetNumFactions or GetNumFactions)() end
local function Expand(index) (Rep and Rep.ExpandFactionHeader or ExpandFactionHeader)(index) end
local function Collapse(index) (Rep and Rep.CollapseFactionHeader or CollapseFactionHeader)(index) end

-- Every faction in the reputation list, under its headers: { { name = header, { name, id, standing, child }... } }.
-- Collapsed headers are opened to read them and closed again, so the game's list looks as it did.
function R:FactionList()
    -- A header is known by its faction ID, or by its name when it has none.
    local collapsed, any = {}, false
    local i = 1
    while i <= NumFactions() do
        local name, header, _, isCollapsed, id = Entry(i)
        if not name then break end
        if header and isCollapsed then
            collapsed[id and id ~= 0 and id or name], any = true, true
            Expand(i)
        end
        i = i + 1
    end
    local groups, group = {}, nil
    local reopened = {}
    for index = 1, NumFactions() do
        local name, header, hasRep, _, id, standing, child = Entry(index)
        if not name then break end
        if header and not child then
            group = { name = name }
            groups[#groups + 1] = group
            -- A header with a reputation of its own leads its group.
            if hasRep then group[1] = { name = name, id = id, standing = standing } end
        elseif header and child and group then
            group[#group + 1] = { name = name, id = hasRep and id or nil, standing = standing, header = true }
        elseif not header then
            if not group then group = { name = "" }; groups[#groups + 1] = group end
            group[#group + 1] = { name = name, id = id, standing = standing, child = child }
        end
        if header and collapsed[id and id ~= 0 and id or name] then reopened[#reopened + 1] = index end
    end
    -- From the end, so closing one doesn't move the headers before it.
    for k = #reopened, 1, -1 do Collapse(reopened[k]) end
    -- Opening and closing headers sends UPDATE_FACTION, which mustn't count as the list changing (see FactionChoices).
    if any then self.listedAt = GetTime() end
    return groups
end

-- The Faction setting's choices: the watched faction, then every faction in the reputation list's order. Kept until
-- the list changes.
function R:FactionChoices()
    local choices = self.choices
    if not choices then
        local values, order = { [0] = "Watched faction" }, { 0 }
        for _, group in ipairs(self:FactionList()) do
            for _, entry in ipairs(group) do
                if entry.id and not values[entry.id] then
                    values[entry.id] = entry.name
                    order[#order + 1] = entry.id
                end
            end
        end
        -- The tracked faction, should the list not have it.
        local id = self.db.char.factionID
        if id ~= 0 and not values[id] then
            local _, name = ReadFaction(id)
            if name then
                values[id] = name
                order[#order + 1] = id
            end
        end
        choices = { values = values, order = order }
        self.choices = choices
    end
    return choices
end

local function StandingName(standing)
    return standing and _G["FACTION_STANDING_LABEL" .. standing] or ""
end

-- The game's color for a standing ({ r, g, b }), or nil.
local function StandingColor(standing)
    return FACTION_BAR_COLORS and standing and FACTION_BAR_COLORS[standing] or nil
end

---------------------------------------------------------------------------
-- Session and readouts
---------------------------------------------------------------------------
local function NewSession(faction) return { seconds = 0, gained = 0, faction = faction } end

-- The tracked faction as last read.
local faction = {}

function R:ResetSession()
    self.db.char.session = NewSession(faction.id)
    self:Render()
end

-- Reads the tracked faction and adds what you gained since the last read to the session. Another faction (a new pick,
-- or a new watched faction) starts a new session. Returns whether anything the bar shows changed: the game sends
-- UPDATE_FACTION for every faction, and for much else.
function R:SampleRep()
    local id, name, standing, low, high, value = ReadFaction(self.db.char.factionID)
    local session = self.db.char.session
    if id ~= faction.id or not faction.read then
        if id and session.faction ~= id then self.db.char.session = NewSession(id) end
    elseif value and faction.value and value > faction.value then
        session.gained = session.gained + value - faction.value
    end
    local changed = not faction.read or id ~= faction.id or value ~= faction.value or standing ~= faction.standing
        or low ~= faction.low or high ~= faction.high or name ~= faction.name
    faction.read = true
    faction.id, faction.name, faction.standing, faction.low, faction.high, faction.value = id, name, standing, low, high, value
    return changed
end

local PERCENT = { [0] = "%.0f", "%.1f", "%.2f" }

-- Sample numbers stand in with Preview on, and in Edit Mode with no faction to show.
function R:Sampling() return self.preview or (self.editMode and not faction.name) or false end

function R:GetState()
    local state, tokens = self.state, self.tokens
    local name, standing, low, high, value = faction.name, faction.standing, faction.low, faction.high, faction.value
    local sample = self:Sampling()
    if sample then name, standing, low, high, value = "Stormwind", 6, 9000, 21000, 15500 end
    local none = not name
    if none then name, standing, low, high, value = "", 4, 0, 1, 0 end
    local cap, rep = max(0, high - low), max(0, value - low)
    local atMax = not none and standing >= MAX_REACTION
    local remaining = max(0, cap - rep)
    local decimals = self.db.profile.decimals
    local percent = PERCENT[decimals] or ("%." .. decimals .. "f")
    state.rep, state.cap, state.remaining, state.atMax, state.none, state.standing = rep, cap, remaining, atMax, none, standing
    tokens.name, tokens.standing = name, StandingName(standing)
    tokens.next = atMax and tokens.standing or StandingName(standing + 1)
    tokens.rep, tokens.max, tokens.remaining = self:FormatNumber(rep), self:FormatNumber(cap), self:FormatNumber(remaining)
    tokens.gained = self:FormatNumber(sample and self.SAMPLE_GAINED or self.db.char.session.gained)
    tokens.percent = string.format(percent, cap > 0 and rep / cap * 100 or 100)
    tokens.remainingpercent = string.format(percent, cap > 0 and remaining / cap * 100 or 0)
    self:TimeTokens()
    return state
end

-- "none" with no faction to track, "max" at Exalted when hiding there.
function R:HiddenBy(p)
    if not faction.name then return "none" end
    if p.hideMax and faction.standing >= MAX_REACTION then return "max" end
end

-- The session clock runs while there is a faction to track.
function R:Counting() return faction.name ~= nil end

---------------------------------------------------------------------------
-- The bar
---------------------------------------------------------------------------
-- The fill's color: the standing's, or the one chosen.
function R:BarColor(standing)
    local p = self.db.profile
    if p.standingColor then
        local c = StandingColor(standing)
        if c then return { c.r, c.g, c.b, p.repColor[4] } end
    end
    return p.repColor
end

-- Draws the fill (a fraction of the bar) and the spark, at the size DrawBars last noted.
local function PaintFill(bar, fill)
    local p, drawn = R.db.profile, R.drawn
    local width, height = drawn.width, drawn.height
    drawn.shownFill = fill
    bar:SetValue(fill)
    if drawn.showSpark then
        local at = p.reverse and 1 - fill or fill
        -- Its only point is CENTER, so setting it replaces it.
        if p.orientation == "HORIZONTAL" then
            R.spark:SetPoint("CENTER", bar, "LEFT", width * at, 0)
        else
            R.spark:SetPoint("CENTER", bar, "BOTTOM", 0, height * at)
        end
    end
end

function R:DrawBars()
    local p, state, drawn, bar = self.db.profile, self.state, self.drawn, self.bars.rep
    local fill = state.atMax and 1 or min(1, state.rep / max(1, state.cap))
    local standing = state.standing
    local width, height = bar:GetWidth(), bar:GetHeight()
    if drawn.fill == fill and drawn.standing == standing and drawn.width == width and drawn.height == height then return end
    -- Reputation gained within a standing glides the fill there (a texture growing; the numbers are written at once).
    -- A new standing, a resize or a loss is drawn as it is.
    local gained = drawn.fill ~= nil and fill > drawn.fill and drawn.standing == standing and drawn.width == width
        and drawn.height == height
    if drawn.standing ~= standing then bar:SetStatusBarColor(unpack(self:BarColor(standing))) end
    local wasSpark = drawn.showSpark
    drawn.fill, drawn.standing, drawn.width, drawn.height = fill, standing, width, height
    local showSpark = p.spark and fill > 0 and fill < 1
    drawn.showSpark = showSpark
    if wasSpark ~= showSpark then self.spark:SetShown(showSpark) end
    if showSpark then
        local sparkWidth, sparkHeight = p.sparkWidth, height
        if p.orientation ~= "HORIZONTAL" then sparkWidth, sparkHeight = width, p.sparkWidth end
        if drawn.sparkWidth ~= sparkWidth or drawn.sparkHeight ~= sparkHeight then
            drawn.sparkWidth, drawn.sparkHeight = sparkWidth, sparkHeight
            self.spark:SetSize(sparkWidth, sparkHeight)
        end
    end
    local W = ns.Widgets
    if gained and drawn.shownFill and W.Animates() and self.frame:IsVisible() then
        -- From where the fill is now: a glide still going on carries on from there.
        W.Tween(bar, "sweep", drawn.shownFill, fill, 0.5, PaintFill)
    else
        W.CancelTween(bar, "sweep", false)
        PaintFill(bar, fill)
    end
end

---------------------------------------------------------------------------
-- Right-click menu
---------------------------------------------------------------------------
function R:Track(id)
    self.db.char.factionID = id
    self:SampleRep()
    self:Render()
    HST:RefreshSettings()
end

local function Colored(entry)
    local c = StandingColor(entry.standing)
    return c and (ns.ColorCode(c) .. entry.name .. "|r") or entry.name
end

function R:BuildMenu(root)
    local char = self.db.char
    local function isTracked(id) return char.factionID == id end
    local function track(id) self:Track(id) end
    root:CreateTitle("Rep Tracker")
    local _, watched = ReadFaction(0)
    root:CreateRadio("Watched faction" .. (watched and ("  |cff808080" .. watched .. "|r") or ""), isTracked, track, 0)
    for _, group in ipairs(self:FactionList()) do
        local menu = group.name ~= "" and root:CreateButton(group.name) or root
        for _, entry in ipairs(group) do
            local label = entry.child and ("   " .. Colored(entry)) or Colored(entry)
            if entry.id then
                menu:CreateRadio(label, isTracked, track, entry.id)
            elseif entry.header then
                menu:CreateTitle(entry.name)
            end
        end
    end
    root:CreateDivider()
    root:CreateButton("Reset session", function() self:ResetSession() end)
    root:CreateButton("Settings", function() HST:OpenSettings("RepTracker") end)
end

function R:OpenMenu()
    if not (MenuUtil and MenuUtil.CreateContextMenu) then return HST:OpenSettings("RepTracker") end
    MenuUtil.CreateContextMenu(self.frame, function(_, root) self:BuildMenu(root) end)
end

---------------------------------------------------------------------------
-- Life cycle
---------------------------------------------------------------------------
function R:OnInitialize()
    self.db = HST.db:RegisterNamespace("RepTracker", self.defaults)
    ns.OnProfile(self, "Apply")
    ns.LazyOptions(self, self.BuildOptions)
    self.info.preview = function(frame) return self:DrawPreview(frame) end
end

ns.Listen(R, { "UPDATE_FACTION", "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "PLAYER_REGEN_DISABLED",
    "PLAYER_REGEN_ENABLED" }, function(self, event, ...)
    if event == "UPDATE_FACTION" then
        -- It comes in bursts (a kill, a turn-in, opening the reputation list): read once after them.
        if not self.repPending then
            self.repPending = true
            C_Timer.After(0.1, self.settleRep)
        end
        return
    elseif event == "PLAYER_ENTERING_WORLD" then
        local initial, reload = ...
        HST:EnsureCharacterKey()
        if not self.loginHandled then self:EnteredWorld(initial, reload) end
        self:SampleRep(); self:UpdateBlizzardBar()
    elseif event == "PLAYER_REGEN_DISABLED" then self.inCombat = true; self:UpdateMouse()
    elseif event == "PLAYER_REGEN_ENABLED" then self.inCombat = false; self:UpdateMouse() end
    self:Render(event ~= "PLAYER_ENTERING_WORLD")
    local panel = HST.settingsPanel
    if panel and panel.settingsOwner == "RepTracker" then HST:RefreshSettings() end
end)

-- Reads the faction afresh on being turned on.
function R:Resample()
    self.settleRep = self.settleRep or function()
        if not self.repPending then return end -- turned off since, which read it
        self.repPending = nil
        -- The reputation list may have changed too, unless this is the list being read (see FactionList).
        if not (self.listedAt and GetTime() - self.listedAt < 1) then self.choices = nil end
        local standing = faction.standing
        if not self:SampleRep() then return end
        self:Render()
        -- The Visibility page's status follows Exalted and a faction to track.
        if faction.standing ~= standing and HST.settingsPanel and HST.settingsPanel.settingsOwner == "RepTracker" then
            HST:RefreshSettings()
        end
    end
    faction.read = false
    self:SampleRep()
end

function R:Listening()
    if not self.loginHandled and HST.worldEntry then
        self:EnteredWorld(HST.worldEntry.initial, HST.worldEntry.reload)
        self:Render() -- the session may have started over
    end
end

-- Rep that arrived while on and is still waiting to be read counts now; nothing is read after this. The reputation
-- list isn't followed while off.
function R:StopListening()
    if self.repPending then
        self.repPending = nil
        self:SampleRep()
    end
    self.choices = nil
end

function R:EnteredWorld(initial, reload)
    self.loginHandled = true
    local p = self.db.profile
    if (p.resetOnLogin and initial) or (p.resetOnReload and reload) then
        self.db.char.session = NewSession(self.db.char.session.faction)
    end
end
