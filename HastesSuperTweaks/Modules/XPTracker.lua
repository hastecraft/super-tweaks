-- XP Tracker: customizable XP bar with rested/quest projections and leveling statistics.
-- XP Tracker is inspired by Luxthos and Daemoos's XP WeakAura.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local X = HST:NewFeature("XPTracker", {
    name = "XP Tracker", category = "leveling", order = 1, command = "xp",
    summary = "An XP bar with rested and quest XP, XP per hour and time to level.", examples = { { "hideCombat", "Hide in combat" }, { "mouseover", "Show only on mouseover" }, { "width", "Bar width" }, { "showRested", "Shade rested XP" }, "font" },
    essentials = { "hideBlizzard", { "showRested", "Shade rested XP" }, { "showQuests", "Shade quest XP" },
        { "hideCombat", "Hide in combat" }, { "mouseover", "Show only on mouseover" }, { "width", "Bar width" } },
    description = "An XP bar that shows your rested and quest XP, how fast you're leveling, and how long until your next level. "
        .. "Move it in Edit Mode.",
})
ns.XPTracker = X
local WHITE = ns.WHITE
local min, max, floor = math.min, math.max, math.floor

---------------------------------------------------------------------------
-- The tracker bar: what the XP and Rep Trackers' bars share, mixed into both by ns.MixTrackerBar. Each tracker sets
-- FRAME_NAME, FILLS (its status bars' keys, lowest first), TIMED (readouts that change with time alone), QUEST
-- (readouts of completed quests' XP), CLOCKS (time readouts kept in db.char: token -> field), NUMBER_KIND (token ->
-- number color setting; false for words), TOOLTIP_ROWS ("progress" is AMOUNT / max (percent)), CLICK_TIP and
-- DRAG_TIP, SAMPLE_GAINED and blizzardKind, and defines BarColor, GetState, HiddenBy, DrawBars, OpenMenu, Resample,
-- Listening, StopListening and EnteredWorld. It may replace Sampling, Counting, ScanDue / Scan, Stale and TickScan.
---------------------------------------------------------------------------
local B = {}
ns.TrackerBar = B

-- A text label's defaults. outside: a label off the bar, in grey with colored numbers.
function ns.TrackerLabel(template, point, x, y, size, align, outside)
    return { enabled = true, template = template, point = point, x = x, y = y,
        size = size, align = align, width = 0, font = "", fontPath = "",
        outline = "INHERIT", shadow = true, color = outside and { 0.80, 0.82, 0.86, 1 } or { 0.93, 0.95, 1, 1 },
        colorNumbers = outside or false }
end

-- Per hour readouts and time to the next level or standing read "--" until a session is this many seconds old: a
-- gain in its first moments would otherwise read as hundreds of thousands an hour.
B.RATE_AFTER = 60

function B:FormatNumber(value)
    value = max(0, tonumber(value) or 0)
    if self.db.profile.compact then return ns.ShortNumber(value) end
    return tostring(floor(value + 0.5))
end

function B:FormatTime(seconds)
    if not seconds then return "--" end
    seconds = max(0, floor(seconds))
    if seconds >= 3600 then return string.format("%dh %02dm", floor(seconds / 3600), floor(seconds / 60) % 60) end
    return string.format("%dm %02ds", floor(seconds / 60), seconds % 60)
end

-- Sets a readout; true when that changed it.
function B:SetToken(token, text)
    local tokens = self.tokens
    if tokens[token] == text then return false end
    tokens[token] = text
    return true
end

-- What each time readout was last written from (self.timeShown): the whole second under an hour, the whole minute from
-- an hour up, the whole amount an hour. One is written again only when that changed. Apply clears it ("Short numbers").
-- Returns the seconds a time readout shows, when it wasn't last written from them; nil when it was.
function B:TimeChanged(token, seconds)
    local shown = max(0, floor(seconds or 0))
    if shown >= 3600 then shown = shown - shown % 60 end
    if self.timeShown[token] == shown then return nil end
    self.timeShown[token] = shown
    return shown
end

-- Whether sample numbers stand in for the real ones.
function B:Sampling() return self.preview end

-- The TIMED readouts, from what GetState last read. A tick gives `used`, the readouts its labels show, and only those
-- are worked out. Returns whether any changed.
function B:TimeTokens(used)
    local char, state, timeShown = self.db.char, self.state, self.timeShown
    local seconds, gained = char.session.seconds, char.session.gained
    if self:Sampling() then seconds, gained = 1800, self.SAMPLE_GAINED end
    local changed = false
    if not used or used.rate or used.ttl then
        local measured = seconds >= self.RATE_AFTER
        local rate = measured and gained / seconds * 3600 or 0
        local whole = measured and floor(rate + 0.5) or -1
        if timeShown.rate ~= whole then
            timeShown.rate = whole
            changed = self:SetToken("rate", measured and self:FormatNumber(whole) or "--")
        end
        if state.atMax or state.xpOff or rate <= 0 then
            timeShown.ttl = nil
            changed = self:SetToken("ttl", state.atMax and "MAX" or "--") or changed
        else
            local shown = self:TimeChanged("ttl", state.remaining / rate * 3600)
            if shown then changed = self:SetToken("ttl", self:FormatTime(shown)) or changed end
        end
    end
    if not used or used.session then
        local shown = self:TimeChanged("session", seconds)
        if shown then changed = self:SetToken("session", self:FormatTime(shown)) or changed end
    end
    for token, field in pairs(self.CLOCKS) do
        if not used or used[token] then
            local shown = self:TimeChanged(token, char[field])
            if shown then changed = self:SetToken(token, self:FormatTime(shown)) or changed end
        end
    end
    return changed
end

-- Returns why the bar is hidden (the tracker's own reasons from HiddenBy, then "dungeon", "raid" or "combat"), or nil.
-- Instance rules use the zone's instance type, not group membership; Preview overrides every rule.
function B:HiddenReason()
    if self.preview or self.editMode then return nil end
    local p = self.db.profile
    local reason = self:HiddenBy(p)
    if reason then return reason end
    if p.hideDungeon or p.hideRaid then
        local _, instanceType = IsInInstance()
        if p.hideDungeon and instanceType == "party" then return "dungeon" end
        if p.hideRaid and instanceType == "raid" then return "raid" end
    end
    if p.hideCombat and self:InCombat() then return "combat" end
end

-- Whether the bar is in use: a tracker can be on for something else alone (see X:BarOn).
function B:BarOn() return self:IsEnabled() end

-- PLAYER_REGEN_DISABLED fires before InCombatLockdown() turns true, so track the events as well.
function B:InCombat()
    return self.inCombat or InCombatLockdown()
end

function B:UpdateMouse()
    local p = self.db.profile
    local enabled = (not p.clickThrough or not p.locked or p.mouseover) and not (p.ignoreMouseInCombat and self:InCombat())
    if self.frame.mouseOn ~= enabled then self.frame.mouseOn = enabled; self.frame:EnableMouse(enabled) end
    if not enabled and self.hovered then
        self.hovered = false
        ns.Widgets.HideTooltip(self.frame)
    end
end

function B:CreateBar()
    local f = CreateFrame("Frame", self.FRAME_NAME, UIParent)
    self.frame = f
    -- Shown and hidden only by Render and OnUnlisten, which keep that here rather than ask the frame.
    self.shown = true
    f:SetMovable(true)
    f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function()
        if not self.db.profile.locked then self.moving = true; f:StartMoving() end
    end)
    f:SetScript("OnDragStop", function()
        if not self.moving then return end
        self.moving = false
        f:StopMovingOrSizing()
        local cx, cy = f:GetCenter()
        local scale = f:GetEffectiveScale() / UIParent:GetEffectiveScale()
        self:SetPosition(cx * scale - UIParent:GetWidth() / 2, cy * scale - UIParent:GetHeight() / 2)
        self:Apply()
        HST:RefreshSettings()
    end)
    f:SetScript("OnMouseUp", function(_, button) if button == "RightButton" then self:OpenMenu() end end)
    f:SetScript("OnEnter", function() self.hovered = true; self:ShowTooltip(self:Render()) end)
    f:SetScript("OnLeave", function()
        self.hovered = false
        ns.Widgets.HideTooltip(f)
        self:Render()
    end)
    self.background = f:CreateTexture(nil, "BACKGROUND")
    -- Four plain edges: a backdrop would draw eight pieces and redo them whenever the bar is resized.
    self.border = ns.CreateEdges(f, "BORDER")
    self.bars = {}
    for i, key in ipairs(self.FILLS) do
        local bar = CreateFrame("StatusBar", nil, f)
        bar:SetFrameLevel(f:GetFrameLevel() + i)
        bar:SetMinMaxValues(0, 1)
        self.bars[key] = bar
    end
    self.overlay = CreateFrame("Frame", nil, f)
    self.overlay:SetAllPoints(f)
    self.overlay:SetFrameLevel(f:GetFrameLevel() + 5)
    self.spark = self.overlay:CreateTexture(nil, "ARTWORK")
    self.spark:SetTexture(WHITE)
    self.ticks, self.texts = {}, {}
    -- The shown labels that use a TIMED readout, and the readouts they use (see Apply).
    self.timedTexts, self.timedTokens = {}, {}
    for key in pairs(self.defaults.profile.texts) do
        self.texts[key] = self.overlay:CreateFontString(nil, "OVERLAY")
    end
end

-- The active Edit Mode layout's info, or nil on clients without Edit Mode.
local function ActiveLayout()
    local manager = EditModeManagerFrame
    if not (manager and manager.GetActiveLayoutInfo) then return nil end
    local ok, info = pcall(manager.GetActiveLayoutInfo, manager)
    return ok and info and info.layoutName and info or nil
end

-- The key a layout's position is kept under (the active layout's without info): the game's preset layouts by number,
-- since their names follow the game's language; a character's own layouts with the character, since another
-- character's layout of that name is another layout; others by type and name, as all were before ("type:name").
local PRESET, CHARACTER = 0, 2
function B:LayoutKey(info)
    info = info or ActiveLayout()
    if not info then return nil end
    local kind = info.layoutType or PRESET
    if kind == PRESET and info.layoutIndex then return "preset#" .. info.layoutIndex end
    if kind == CHARACTER and HST.charKey then return "character#" .. HST.charKey .. "#" .. info.layoutName end
    return kind .. ":" .. info.layoutName
end

-- The position saved for the active layout, taking over one saved under the key earlier versions used (type:name).
function B:LayoutPosition()
    local info = ActiveLayout()
    local key = info and self:LayoutKey(info)
    if not key then return nil end
    local layouts = self.db.profile.layouts
    if layouts[key] then return layouts[key] end
    local old = (info.layoutType or PRESET) .. ":" .. info.layoutName
    local saved = old ~= key and layouts[old]
    if saved then
        layouts[key] = saved
        -- Other characters' layouts of that name may have used the old entry too; they take it over the same way.
        if (info.layoutType or PRESET) ~= CHARACTER then layouts[old] = nil end
    end
    return saved or nil
end

-- The bar's center relative to the screen's, from the active Edit Mode layout when positions are kept per
-- layout and this layout has one; otherwise the profile's position.
function B:GetPosition()
    local p = self.db.profile
    local saved = p.perLayout and self:LayoutPosition()
    if saved then return saved.x, saved.y end
    return p.x, p.y
end

function B:SetPosition(x, y)
    local p = self.db.profile
    local key = p.perLayout and self:LayoutKey()
    if key then p.layouts[key] = { x = x, y = y } else p.x, p.y = x, y end
end

-- Moves the bar to its position in the active layout.
function B:PlaceBar()
    local p, f = self.db.profile, self.frame
    local x, y = self:GetPosition()
    f:ClearAllPoints()
    f:SetPoint("CENTER", UIParent, "CENTER", x / p.scale, y / p.scale)
end

-- Styles a label's font string from its settings t and the profile p, placed on anchor (the bar, or its preview).
function B:StyleLabel(fontString, t, p, anchor)
    local font = ns.Media("font", t.font ~= "" and t.font or p.font,
        t.fontPath ~= "" and t.fontPath or (t.font == "" and p.fontPath or ""))
    local flags = ns.OutlineFlags(t.outline == "INHERIT" and p.outline or t.outline)
    -- Whole sizes keep text sharp at a pixel-perfect UI scale.
    local size = max(1, floor(t.size * p.textScale + 0.5))
    ns.SetFont(fontString, font, size, flags)
    fontString:ClearAllPoints()
    fontString:SetPoint(t.point, anchor, t.point, t.x, t.y)
    fontString:SetWidth(t.width)
    fontString:SetJustifyH(t.align)
    fontString:SetTextColor(unpack(t.color))
    fontString:SetShadowColor(0, 0, 0, t.shadow and 0.9 or 0)
    fontString:SetShadowOffset(1, -1)
end

-- Colors the status bars for their settings; a tracker whose fill color follows what it shows sets it in DrawBars.
function B:ColorBars() end

function B:Apply()
    if not self.frame or not self:BarOn() then return end
    wipe(self.paintedFrom)
    wipe(self.timeShown)
    if self.ticker and self.tickerInterval ~= self.db.profile.updateInterval then self:StartTicker() end
    local p, f = self.db.profile, self.frame
    f:SetSize(p.width, p.height)
    f:SetScale(p.scale)
    self:PlaceBar()
    f:SetFrameStrata(p.strata)
    self:UpdateMouse()
    self.border:Layout(f, p.border, false)
    self.border:SetColor(unpack(p.borderColor))
    self.border:SetShown(p.border > 0)
    self.background:SetAllPoints(f)
    self.background:SetTexture(ns.Media("statusbar", p.backgroundTexture, p.backgroundPath))
    self.background:SetVertexColor(unpack(p.backgroundColor))
    -- In whole screen pixels, as the border is drawn, so the fill sits the same distance from every side.
    local inset = min(ns.Pixels(f, p.padding) + ns.Border(f, p.border), min(p.width, p.height) / 2 - 1)
    local barTexture = ns.Media("statusbar", p.texture, p.texturePath)
    for _, bar in pairs(self.bars) do
        bar:ClearAllPoints()
        bar:SetPoint("TOPLEFT", f, "TOPLEFT", inset, -inset)
        bar:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -inset, inset)
        bar:SetOrientation(p.orientation)
        bar:SetReverseFill(p.reverse)
        bar:SetStatusBarTexture(barTexture)
    end
    self:ColorBars()
    wipe(self.timedTexts); wipe(self.timedTokens)
    -- Whether the bar itself shows completed quests' XP: its shading, or a label.
    local timed, quest, questShown = self.TIMED, self.QUEST, p.showQuests
    for key, fontString in pairs(self.texts) do
        local t = p.texts[key]
        if t.enabled then
            for token in t.template:gmatch("{(%a+)}") do
                if timed[token] then self.timedTexts[key], self.timedTokens[token] = fontString, true end
                if quest[token] then questShown = true end
            end
        end
        self:StyleLabel(fontString, t, p, f)
        fontString:SetShown(t.enabled)
    end
    self.questShown = questShown
    local width, height = p.width - inset * 2, p.height - inset * 2
    local thin = ns.Pixels(f, 1) -- a tick's thickness: a unit, in whole screen pixels
    for i = 1, 39 do
        local tick = self.ticks[i]
        if i < p.ticks then
            if not tick then tick = self.overlay:CreateTexture(nil, "ARTWORK"); self.ticks[i] = tick end
            tick:SetTexture(WHITE)
            tick:SetVertexColor(unpack(p.tickColor))
            tick:ClearAllPoints()
            if p.orientation == "HORIZONTAL" then
                tick:SetSize(thin, height); tick:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", inset + width * i / p.ticks, inset)
            else
                tick:SetSize(width, thin); tick:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", inset, inset + height * i / p.ticks)
            end
            tick:Show()
        elseif tick then tick:Hide() end
    end
    self.spark:SetVertexColor(unpack(p.sparkColor))
    self:UpdateBlizzardBar()
    self:RedrawBars()
    self:Render()
end

-- Whether Render has a scan to run before it reads the readouts (see X:ScanDue).
function B:ScanDue() return false end

-- Shows or hides the bar, and redraws what it shows. With sameContent (combat starting or ending, a new zone: they
-- change whether and how faintly the bar shows, not what's on it) a bar that was already in view is left as drawn.
-- Returns true when it read the readouts, so a tooltip shown next needn't read them again.
function B:Render(sameContent)
    if not self.frame or not self:BarOn() then return end
    if self:HiddenReason() then
        -- OnLeave may not fire for a hidden frame; OnEnter fires again if it reappears under the cursor.
        self.hovered = false
        if self.shown then self.shown = false; self.frame:Hide() end
        return
    end
    local f = self.frame
    local shown = self.shown
    local inView = sameContent and not self.faded and shown
    if not shown then self.shown = true; f:Show() end
    local p = self.db.profile
    local alpha = p.mouseover and not self.hovered and not self.preview and not self.editMode and p.locked and 0
        or self:InCombat() and p.combatAlpha or p.alpha
    -- Only set here, so only set when it changes.
    if f.shownAlpha ~= alpha then f.shownAlpha = alpha; f:SetAlpha(alpha) end
    -- Fully faded (Mouseover only, or no combat opacity): nothing to redraw until the bar shows again,
    -- which pointing at it, combat ending or a settings change all trigger.
    self.faded = alpha == 0
    local scan = self:ScanDue()
    if self.faded or (inView and not scan and not self.hovered) then return end
    if scan then self:Scan() end
    self:GetState(p.hideMax and not self.preview and not self.editMode)
    self:DrawTexts()
    self:DrawBars()
    -- The tooltip follows the readouts while you point at the bar.
    if self.hovered and GameTooltip:IsOwned(f) then self:ShowTooltip(true) end
    return true
end

-- The tracker PaintTemplate is painting for, so gsub can take one function for every tracker.
local painter
-- Numbers in a label with colorNumbers: in their NUMBER_KIND color, or your class color or the number color.
local function PaintToken(token)
    local kind = painter.NUMBER_KIND[token]
    if kind == false then return "{" .. token .. "}" end
    local p = painter.db.profile
    if kind then return ns.ColorCode(p[kind]) .. "{" .. token .. "}|r" end
    local _, class = UnitClass("player")
    local code = p.numberClassColor and not ns.IsSecret(class) and class and ns.ClassCode(class) or ns.ColorCode(p.numberColor)
    return code .. "{" .. token .. "}|r"
end

-- A template with each readout in its color; the settings window's preview fills it in too.
function B:PaintTemplate(template)
    painter = self
    return (template:gsub("{(%a+)}", PaintToken))
end

-- A label's painted template, made again only when its template or the colors change (Apply clears paintedFrom).
function B:Painted(key, template)
    if self.paintedFrom[key] ~= template then
        self.paintedFrom[key] = template
        self.painted[key] = self:PaintTemplate(template)
    end
    return self.painted[key]
end

-- Writes the shown labels' text (with timedOnly, only those using a TIMED readout); unchanged text isn't rewritten.
-- What each label was given is kept here rather than read back from it.
function B:DrawTexts(timedOnly)
    local texts, tokens = self.db.profile.texts, self.tokens
    for key, fontString in pairs(timedOnly and self.timedTexts or self.texts) do
        local t = texts[key]
        if t.enabled then
            local text = (t.colorNumbers and self:Painted(key, t.template) or t.template):gsub("{(%a+)}", tokens)
            if fontString.hstText ~= text then fontString.hstText = text; fontString:SetText(text) end
        end
    end
end

-- Whether a tick should redraw in full, for a change an event missed.
function B:Stale() return false end

-- The ticker's redraw between full ones: what the bar shows, visibility and fading change with events (each of which
-- renders in full), so a tick redraws the time readouts its labels show, when one changed (from an hour up they change
-- once a minute), and the bars once the frame reports its size (see DrawBars).
function B:RenderTimes()
    if self.faded or not self.state.cap then return end
    if self:Stale() then return self:Render() end
    if self:TimeTokens(self.timedTokens) then self:DrawTexts(true) end
    -- What the bars show only changes with a full redraw; a tick draws them just until the frame has reported its size.
    local drawn = self.drawn
    if not ((drawn.width or 0) > 0 and (drawn.height or 0) > 0) then self:DrawBars() end
end

-- Most refreshes only change the time readouts, so DrawBars redraws only when what the bars show changed (self.drawn);
-- Apply (size, orientation, colors, profile) clears that record.
function B:RedrawBars() wipe(self.drawn) end

-- fresh: the readouts were just read (Render), so they aren't read again.
function B:ShowTooltip(fresh)
    local p = self.db.profile
    if not p.tooltip then return end
    if not fresh then self:GetState() end
    local s = self.tokens
    GameTooltip:SetOwner(self.frame, "ANCHOR_TOP")
    GameTooltip:AddLine(self.info.name, 1, 0.82, 0.4)
    for _, row in ipairs(self.TOOLTIP_ROWS) do
        local value = row[2] == "progress" and (s[self.AMOUNT] .. " / " .. s.max .. " (" .. s.percent .. "%)") or s[row[2]]
        GameTooltip:AddDoubleLine(row[1], value, 0.8, 0.8, 0.8, 1, 1, 1)
    end
    GameTooltip:AddLine(p.locked and self.CLICK_TIP or self.DRAG_TIP, 1, 0.82, 0.4)
    GameTooltip:Show()
end

-- The game's XP bar (or, with blizzardKind, another of its status bars), as regions to fade out. Both clients keep it
-- in the status bar containers at the bottom of the screen (StatusTrackingBarManager.barContainers), each holding one
-- bar of each kind: the tracker's one is faded, plus a container's frame art while it is the bar that container shows
-- (Forever's frame and dividers, Classic Era's two sets of border textures, of which the game shows one). The other
-- bars stay.
local NO_ART = {}
function B:BlizzardXPRegions()
    local regions = {}
    local manager, kinds = StatusTrackingBarManager, StatusTrackingBarInfo and StatusTrackingBarInfo.BarsEnum
    local kind = kinds and kinds[self.blizzardKind]
    if not (manager and manager.barContainers and kind) then return regions end
    for _, container in ipairs(manager.barContainers) do
        local bar = container.bars and container.bars[kind]
        -- The rested marker is a button of its own, with the same tooltip.
        if bar then regions[#regions + 1] = bar; regions[#regions + 1] = bar.ExhaustionTick end
        if container.shownBarIndex == kind then
            regions[#regions + 1] = container.BarFrameTexture
            local dividers = container.HorizontalDividersPool
            if dividers and dividers.EnumerateActive then
                for divider in dividers:EnumerateActive() do regions[#regions + 1] = divider end
            end
            for _, art in ipairs(container.MainMenuBarTextures or NO_ART) do regions[#regions + 1] = art end
            for _, art in ipairs(container.StandaloneTextures or NO_ART) do regions[#regions + 1] = art end
        end
    end
    return regions
end

-- The game redraws its status bars when the shown bar changes and when they're resized; fade again after that.
function B:HookBlizzardBar()
    local manager = StatusTrackingBarManager
    if self.blizzardHooked or not (manager and manager.barContainers) then return end
    self.blizzardHooked = true
    local function refresh() if self.blizzardHidden and next(self.blizzardHidden) then self:UpdateBlizzardBar() end end
    for _, container in ipairs(manager.barContainers) do
        for _, method in ipairs({ "ApplyPendingBarToShow", "UpdateDividers" }) do
            if container[method] then hooksecurefunc(container, method, refresh) end
        end
    end
end

local function Protected(region) return region.IsProtected ~= nil and region:IsProtected() == true end

-- What hidden regions looked like before: { alpha, mouse, users }. Shared by the XP and Rep Trackers, since a
-- container's frame art goes with whichever bar it shows: when that changes, one tracker lets go of the art as the
-- other hides it, in either order, and it comes back only once neither hides it.
local blizzardSaved = {}

-- Hides the game's bar while the setting is on and the module is enabled, and restores what it hid otherwise: each
-- region's own alpha from before, and whether a frame took the mouse (an invisible bar would still show its tooltip
-- and catch clicks). This client's bars aren't protected, so this works in combat; protected ones wait for it to end.
function B:UpdateBlizzardBar()
    local hide = self.db.profile.hideBlizzard and self:BarOn()
    local hidden = self.blizzardHidden
    if not (hide or (hidden and next(hidden))) then return end -- off, with nothing to restore
    hidden = hidden or {}
    if hide then self:HookBlizzardBar() end
    self.blizzardHidden = hidden
    local regions = hide and self:BlizzardXPRegions() or {}
    if InCombatLockdown() then
        local waiting = false
        for _, region in ipairs(regions) do waiting = waiting or Protected(region) end
        for region in pairs(hidden) do waiting = waiting or Protected(region) end
        if waiting then
            self.blizzardWatcher = self.blizzardWatcher or CreateFrame("Frame")
            self.blizzardWatcher:RegisterEvent("PLAYER_REGEN_ENABLED")
            self.blizzardWatcher:SetScript("OnEvent", function(frame) frame:UnregisterAllEvents(); self:UpdateBlizzardBar() end)
            return
        end
    end
    local wanted = {}
    for _, region in ipairs(regions) do
        if region.SetAlpha then
            wanted[region] = true
            local saved = blizzardSaved[region]
            if not saved then
                saved = { alpha = region:GetAlpha(), mouse = region.IsMouseEnabled ~= nil and region:IsMouseEnabled() == true,
                    users = 0 }
                blizzardSaved[region] = saved
            end
            if not hidden[region] then
                hidden[region] = true
                saved.users = saved.users + 1
            end
            region:SetAlpha(0)
            if saved.mouse then region:EnableMouse(false) end
        end
    end
    for region in pairs(hidden) do
        if not wanted[region] then
            hidden[region] = nil
            local saved = blizzardSaved[region]
            saved.users = saved.users - 1
            if saved.users == 0 then
                blizzardSaved[region] = nil
                region:SetAlpha(saved.alpha)
                if saved.mouse then region:EnableMouse(true) end
            end
        end
    end
end

-- True when a newly registered LibSharedMedia entry is one the current profile selects.
function B:UsesMedia(kind, name)
    local p = self.db.profile
    if kind == "statusbar" then return name == ns.BarTexture(p.texture) or name == p.backgroundTexture end
    if kind ~= "font" then return false end
    if name == p.font then return true end
    for _, t in pairs(p.texts) do
        if t.font == name then return true end
    end
    return false
end

-- Edit Mode redraws its layouts through UpdateLayoutInfo, both on its layouts event and when the game switches them
-- without saying so (a specialization change, an override layout), and the bar follows to that layout's position.
-- Hooks can't be removed; this one checks the module state.
function B:HookLayouts()
    local manager = EditModeManagerFrame
    if self.layoutsHooked or not (manager and manager.UpdateLayoutInfo) then return end
    self.layoutsHooked = true
    hooksecurefunc(manager, "UpdateLayoutInfo", function()
        if self:BarOn() and self.frame and not self.editDrag then self:PlaceBar() end
    end)
    -- Renaming a layout (Edit Mode's rename dialog, then RenameLayout) keeps its position under the new name.
    if not (manager.ShowRenameLayoutDialog and manager.RenameLayout) then return end
    hooksecurefunc(manager, "ShowRenameLayoutDialog", function(_, index, info)
        self.renaming = info and info.layoutName and { index = index, key = self:LayoutKey(info) } or nil
    end)
    hooksecurefunc(manager, "RenameLayout", function(frame, index)
        local renaming, info = self.renaming, frame.layoutInfo and frame.layoutInfo.layouts[index]
        self.renaming = nil
        if not (renaming and renaming.index == index and info and info.layoutName) then return end
        local layouts, key = self.db.profile.layouts, self:LayoutKey(info)
        if key ~= renaming.key and layouts[renaming.key] and not layouts[key] then
            layouts[key], layouts[renaming.key] = layouts[renaming.key], nil
        end
    end)
end

-- Whether you're AFK. Where the game hides that from addons (dungeons and raids, where chat is restricted), the last
-- answer it gave stands.
function B:IsAFK()
    local afk = UnitIsAFK("player")
    if ns.IsSecret(afk) then return self.afk == true end
    self.afk = afk == true
    return self.afk
end

-- Whether the session clock runs.
function B:Counting() return true end

-- Whether a tick should redraw in full after a scan of its own (see X:TickScan).
function B:TickScan() return false end

-- Counts session time (and the CLOCKS) and refreshes the time readouts every Refresh interval seconds. Time is
-- measured, not assumed, so a longer interval only makes the readouts update less often; changing it keeps the time
-- since the last tick.
function B:Tick()
    local now, char = GetTime(), self.db.char
    local elapsed = max(0, now - self.lastTick)
    self.lastTick = now
    if self:Counting() and not (self.db.profile.pauseAFK and self:IsAFK()) then
        char.session.seconds = char.session.seconds + elapsed
    end
    for _, field in pairs(self.CLOCKS) do char[field] = char[field] + elapsed end
    -- Hidden and fully faded bars skip refreshes; events re-show them and the next tick catches up. The tooltip
    -- needs a full refresh; anything else only the time readouts.
    if self.faded or not self.shown then return end
    if self.hovered or self:TickScan(now) then return self:Render() end
    self:RenderTimes()
end

function B:StartTicker()
    if self.ticker then self.ticker:Cancel() end
    local interval = self.db.profile.updateInterval
    self.tickerInterval = interval
    self.onTick = self.onTick or function() self:Tick() end
    self.ticker = C_Timer.NewTicker(interval, self.onTick)
end

function B:OnListen()
    HST:EnsureCharacterKey()
    if not self.frame then self:CreateBar() end
    self.inCombat = InCombatLockdown()
    self:Resample()
    self:Apply()
    self.lastTick = GetTime()
    self:StartTicker()
    -- Joined the first time this is turned on: off, it doesn't follow Edit Mode (XP Tracker joins at load).
    if not self.UpdateEditMode then ns.EditMode.Add(self) end
    self:UpdateEditMode()
    self:HookLayouts()
    HST.LSM.RegisterCallback(self, "LibSharedMedia_Registered", function(_, kind, name)
        if self:UsesMedia(kind, name) then self:Apply() end
    end)
    self:Listening()
end

function B:OnUnlisten()
    self:UpdateEditMode(false)
    self:StopListening()
    if self.ticker then self.ticker:Cancel(); self.ticker = nil end
    HST.LSM.UnregisterCallback(self, "LibSharedMedia_Registered")
    self.preview, self.hovered, self.moving = false, false, false
    if self.frame then
        ns.Widgets.HideTooltip(self.frame)
        self.frame:StopMovingOrSizing()
        self.shown = false
        self.frame:Hide()
    end
    self:UpdateBlizzardBar()
end

-- Edit Mode (see EditMode.lua): while the game's Edit Mode is open the bar shows and can be dragged.
function B:EditFrame() return self.frame end

function B:EditSize()
    local p = self.db.profile
    return p.width * p.scale, p.height * p.scale
end

function B:EditPlace(x, y)
    local p = self.db.profile
    self.frame:ClearAllPoints()
    self.frame:SetPoint("CENTER", UIParent, "CENTER", x / p.scale, y / p.scale)
end

-- Apply shows the bar while Edit Mode is open, whatever its visibility rules say.
function B:ApplyEditMode() self:Apply() end

-- Gives a tracker the bar's methods (its own, defined after this, replace them) and its own caches.
function ns.MixTrackerBar(module)
    for name, fn in pairs(B) do module[name] = fn end
    -- The readouts (reused on every refresh; callers read them immediately), what GetState read, the labels' painted
    -- templates and what they were made from, and what DrawBars last drew.
    module.tokens, module.state, module.painted, module.paintedFrom, module.timeShown, module.drawn = {}, {}, {}, {}, {}, {}
    -- The padding and ticks go back on whole screen pixels when a pixel becomes another size.
    ns.OnPixels(function() module:Apply() end)
end

---------------------------------------------------------------------------
-- XP Tracker
---------------------------------------------------------------------------
ns.MixTrackerBar(X)
local textDefault = ns.TrackerLabel

X.defaults = { profile = {
    locked = true, width = 600, height = 24, scale = 1,
    x = 0, y = -230, strata = "MEDIUM", alpha = 1, combatAlpha = 1,
    hideCombat = false, hideMax = true, hideDungeon = false, hideRaid = false,
    mouseover = false, clickThrough = true, ignoreMouseInCombat = true,
    showBar = true, hideBlizzard = false, tooltip = true, showRested = true, showQuests = true, killsToLevel = true,
    reverse = false, orientation = "HORIZONTAL", texture = ns.GLOBAL_TEXTURE,
    texturePath = "", backgroundTexture = "Solid", backgroundPath = "",
    font = "Inter Semi Bold", fontPath = "", outline = "OUTLINE", textScale = 1,
    classColor = false, xpColor = { 0.45, 0.35, 0.95, 1 },
    restedColor = { 0.18, 0.52, 0.96, 0.65 }, questColor = { 1, 0.65, 0.16, 0.85 },
    backgroundColor = { 0.035, 0.045, 0.06, 0.90 }, borderColor = { 0, 0, 0, 1 },
    border = 1, padding = 1, ticks = 10, tickColor = { 0, 0, 0, 0.32 },
    spark = true, sparkColor = { 1, 1, 1, 0.65 }, sparkWidth = 2,
    numberClassColor = true, numberColor = { 1, 0.86, 0.45, 1 }, restedNumberColor = { 0.40, 0.70, 1, 1 }, questNumberColor = { 1, 0.62, 0.20, 1 },
    compact = true, decimals = 1, resetOnLogin = true, resetOnReload = false,
    pauseAFK = true, updateInterval = 1, perLayout = true, layouts = {},
    texts = {
        level = textDefault("Lv {level}", "LEFT", 8, 0, 13, "LEFT"),
        progress = textDefault("{xp} / {max}", "CENTER", 0, 0, 13, "CENTER"),
        percent = textDefault("{percent}%", "RIGHT", -8, 0, 13, "RIGHT"),
        rate = textDefault("{rate} XP/hr  |  Level in {ttl}", "TOPLEFT", 0, 21, 12, "LEFT", true),
        bonus = textDefault("Rested {rested}  |  Quests {quest}", "TOPRIGHT", 0, 21, 12, "RIGHT", true),
        session = textDefault("Session {session}  |  +{gained} XP", "BOTTOMLEFT", 0, -21, 12, "LEFT", true),
        levelTime = textDefault("This level {leveltime}", "BOTTOMRIGHT", 0, -21, 12, "RIGHT", true),
        total = textDefault("Played {played}", "BOTTOM", 0, -41, 12, "CENTER", true),
    },
}, char = { session = { seconds = 0, gained = 0 }, played = 0, levelTime = 0 } }
X.defaults.profile.texts.total.enabled = false

X.FRAME_NAME = "HastesSuperTweaksXPBar"
X.FILLS = { "rested", "quest", "xp" }
X.blizzardKind = "Experience"
X.SAMPLE_GAINED = 14000
-- Readouts that change with time alone; between XP events the ticker redraws only the labels using them.
X.TIMED = { rate = true, ttl = true, session = true, leveltime = true, played = true }
-- Readouts of completed quests' XP: the quest log is scanned only while something shows it (see ScanDue).
X.QUEST = { quest = true, questpercent = true }
-- Time readouts counted in db.char on every tick, on or off a session.
X.CLOCKS = { leveltime = "levelTime", played = "played" }
-- Numbers of rested and quest readouts take their own colors.
X.NUMBER_KIND = { rested = "restedNumberColor", restedpercent = "restedNumberColor",
    quest = "questNumberColor", questpercent = "questNumberColor" }
X.TOOLTIP_ROWS = { { "Level", "level" }, { "Experience", "progress" }, { "Remaining", "remaining" },
    { "Rested XP", "rested" }, { "Completed quest XP", "quest" }, { "XP per hour", "rate" }, { "Time to level", "ttl" },
    { "Session", "session" }, { "Session XP", "gained" }, { "Time this level", "leveltime" }, { "Total played", "played" } }
X.AMOUNT = "xp"
X.CLICK_TIP, X.DRAG_TIP = "Right-click for settings", "Drag to move. Right-click for settings"

local function NewSession() return { seconds = 0, gained = 0 } end

function X:ResetSession()
    self.db.char.session = NewSession()
    self.lastXP, self.lastMax, self.lastLevel = UnitXP("player"), UnitXPMax("player"), UnitLevel("player")
    self:Render()
end

function X:SampleXP(xp, cap, level)
    xp = xp or UnitXP("player") or 0
    cap = cap or UnitXPMax("player") or 0
    level = level or UnitLevel("player")
    if self.lastXP then
        local gain = 0
        if level == self.lastLevel then
            gain = max(0, xp - self.lastXP)
        elseif level > self.lastLevel then
            if level == self.lastLevel + 1 then
                gain = max(0, self.lastMax - self.lastXP) + xp
            else
                -- Intermediate XP caps are unavailable after a boost/multi-level jump.
                -- Start a fresh rate window instead of reporting an invented gain.
                self.db.char.session = NewSession()
                HST:Print("You gained more than one level at once, so the XP/hour session started over.")
            end
            self.db.char.levelTime = 0
            self.questDirty = true
        end
        self.db.char.session.gained = self.db.char.session.gained + gain
    end
    self.lastXP, self.lastMax, self.lastLevel = xp, cap, level
end

local FOREVER_NO_QUESTIE = not ns.AddOnLoaded("Questie") and select(7, C_Item.GetItemInfoInstant(2589)) == 5

function X:UpdateQuestXP()
    -- Only scan on quest changes. Never change the user's selected quest.
    local Q = C_QuestLog
    local count = Q.GetNumQuestLogEntries or GetNumQuestLogEntries
    -- Rewards come from ns.QuestRewardXP; one that's unknown makes the total unknown.
    local total, available, estimated = 0, count ~= nil, false
    if count then
        for i = 1, count() do
            local id, header, complete
            if Q.GetQuestIDForLogIndex then
                -- Just the quest's ID (none for headers), without the table GetInfo makes for every entry.
                id = Q.GetQuestIDForLogIndex(i)
            elseif GetQuestLogTitle then -- Classic Era
                local _, _, _, h, _, c, _, questID = GetQuestLogTitle(i)
                id, header, complete = questID, h, c == 1
            end
            if id and id > 0 and not header then
                if Q.IsComplete then complete = Q.IsComplete(id) end
                if not complete and Q.ReadyForTurnIn then complete = Q.ReadyForTurnIn(id) end
                if complete then
                    local reward, source = ns.QuestRewardXP(id)
                    -- WoW Forever answers 0 for every quest: without Questie that's not a known reward.
                    if reward and not (reward == 0 and source == "game" and FOREVER_NO_QUESTIE) then
                        total, estimated = total + reward, estimated or source == "questie"
                    else available = false end
                end
            end
        end
    end
    self.questXP, self.questAvailable, self.questEstimated = total, available, available and estimated
end

local PERCENT = { [0] = "%.0f", "%.1f", "%.2f" }

-- gaining: HiddenReason has just found you can gain XP, so neither is asked again.
function X:GetState(gaining)
    local state, tokens = self.state, self.tokens
    local xp, cap, level = UnitXP("player") or 0, UnitXPMax("player") or 0, UnitLevel("player")
    local rested, quest, questKnown = GetXPExhaustion() or 0, self.questXP or 0, self.questAvailable ~= false
    local questEstimate = self.questEstimated and "~" or ""
    local gained = self.db.char.session.gained
    -- At the level cap, or with XP turned off (which isn't the cap: the bar still shows where you are).
    local atMax, xpOff = false, false
    if not gaining then atMax, xpOff = ns.AtMaxLevel(level, cap), IsXPUserDisabled() end
    if self.preview then
        xp, cap, level, rested, quest, questKnown, gained = 6500, 10000, 32, 2200, 1200, true, 14000
        questEstimate, atMax, xpOff = "", false, false
    end
    local remaining = max(0, cap - xp)
    local decimals = self.db.profile.decimals
    local percent = PERCENT[decimals] or ("%." .. decimals .. "f")
    state.xp, state.cap, state.rested, state.quest, state.remaining = xp, cap, rested, quest, remaining
    state.atMax, state.xpOff, state.noGain, state.questKnown = atMax, xpOff, atMax or xpOff, questKnown
    tokens.level, tokens.xp, tokens.max = tostring(level), self:FormatNumber(xp), self:FormatNumber(cap)
    tokens.remaining, tokens.gained = self:FormatNumber(remaining), self:FormatNumber(gained)
    tokens.percent = string.format(percent, cap > 0 and xp / cap * 100 or 100)
    tokens.remainingpercent = string.format(percent, cap > 0 and remaining / cap * 100 or 0)
    -- "~" marks a total that includes Questie's estimates.
    tokens.rested, tokens.quest = self:FormatNumber(rested), questKnown and (questEstimate .. self:FormatNumber(quest)) or "--"
    tokens.restedpercent = string.format(percent, cap > 0 and rested / cap * 100 or 0)
    tokens.questpercent = string.format(percent, cap > 0 and quest / cap * 100 or 0)
    tokens.status = atMax and "MAX LEVEL" or xpOff and "XP OFF" or ""
    self:TimeTokens()
    return state
end

-- With Show XP Bar off, only Kills to level runs.
function X:BarOn() return self:IsEnabled() and self.db.profile.showBar end

-- "off" with the bar switched off; "max" at the level cap and "xpoff" with XP turned off, when hiding at maximum level.
function X:HiddenBy(p)
    if not p.showBar then return "off" end
    if p.hideMax then
        if ns.AtMaxLevel(UnitLevel("player"), UnitXPMax("player")) then return "max" end
        if IsXPUserDisabled() then return "xpoff" end
    end
end

function X:OpenMenu() HST:OpenSettings("XPTracker") end

-- Fill color for "xp", "rested" or "quest", honoring class color for XP.
function X:BarColor(key)
    local p = self.db.profile
    if key == "xp" and p.classColor then
        local _, class = UnitClass("player")
        if not ns.IsSecret(class) and class then
            local r, g, b = ns.ClassColor(class)
            return { r, g, b, p.xpColor[4] }
        end
    end
    return p[key .. "Color"]
end

function X:ColorBars()
    for key, bar in pairs(self.bars) do bar:SetStatusBarColor(unpack(self:BarColor(key))) end
end

-- Whether a quest log change waits for a scan that something would show: the bar's quest shading, a label with a
-- quest readout, or the tooltip while it's up. With none of those the log isn't scanned; the change waits.
function X:ScanDue()
    return self.questDirty and (self.questShown or (self.hovered and self.db.profile.tooltip)) or false
end

-- Quest log changes are only noted; Render scans once, while the bar is visible.
function X:Scan()
    self.questDirty = false
    self:UpdateQuestXP()
end

-- XP an event missed still shows within a tick.
function X:Stale()
    local state = self.state
    return not self.preview and ((UnitXP("player") or 0) ~= state.xp or (UnitXPMax("player") or 0) ~= state.cap
        or (GetXPExhaustion() or 0) ~= state.rested)
end

-- Quest changes waiting for a scan need a full refresh when they changed the completed-quest total. The quest log
-- changes with every objective counted: it's walked at most every few seconds.
function X:TickScan(now)
    if not (self.questDirty and self.questShown and now - (self.questScanned or 0) >= 3) then return false end
    local quest, known, estimated = self.questXP, self.questAvailable, self.questEstimated
    self.questDirty, self.questScanned = false, now
    self:UpdateQuestXP()
    return self.questXP ~= quest or self.questAvailable ~= known or self.questEstimated ~= estimated
end

-- Places a projection's bar over what's left after start (a fraction of the XP bar) and fills amount of the whole
-- bar there, so the fills sit side by side: on top of one another, their colors would blend.
local function PlaceAfter(bar, xpBar, p, width, height, start, amount)
    local offset = (p.orientation == "HORIZONTAL" and width or height) * start
    -- It only ever has these two points (see Apply), so setting them replaces them.
    if p.orientation == "HORIZONTAL" then
        bar:SetPoint("TOPLEFT", xpBar, "TOPLEFT", p.reverse and 0 or offset, 0)
        bar:SetPoint("BOTTOMRIGHT", xpBar, "BOTTOMRIGHT", p.reverse and -offset or 0, 0)
    else
        bar:SetPoint("TOPLEFT", xpBar, "TOPLEFT", 0, p.reverse and -offset or 0)
        bar:SetPoint("BOTTOMRIGHT", xpBar, "BOTTOMRIGHT", 0, p.reverse and 0 or offset)
    end
    bar:SetValue(start < 1 and min(1, amount / (1 - start)) or 0)
end

-- Where the fills are drawn right now, and where a sweep started from: XP gained within a level glides the fills there
-- (textures growing; the numbers are written at once). A level, a resize or less XP is drawn as it is.
local fill = {}

-- Draws the fills (fractions of the bar) and the spark, at the size DrawBars last noted.
local function PaintFills(xp, rested, quest)
    local p, bars, drawn = X.db.profile, X.bars, X.drawn
    local width, height = drawn.width, drawn.height
    fill.xp, fill.rested, fill.quest = xp, rested, quest
    bars.xp:SetValue(xp)
    PlaceAfter(bars.rested, bars.xp, p, width, height, xp, rested)
    PlaceAfter(bars.quest, bars.xp, p, width, height, xp + rested, quest)
    if drawn.showSpark then
        local fraction = p.reverse and 1 - xp or xp
        -- Its only point is CENTER, so setting it replaces it.
        if p.orientation == "HORIZONTAL" then
            X.spark:SetPoint("CENTER", bars.xp, "LEFT", width * fraction, 0)
        else
            X.spark:SetPoint("CENTER", bars.xp, "BOTTOM", 0, height * fraction)
        end
    end
end

-- A redraw starts the fills again from nothing: a sweep still going would read the record it wipes.
function X:RedrawBars()
    ns.Widgets.CancelTween(self.bars.xp, "sweep", false)
    wipe(self.drawn)
end

local function SweepFills(_, t)
    local drawn = X.drawn
    PaintFills(fill.fromXP + (drawn.xp - fill.fromXP) * t, fill.fromRested + (drawn.rested - fill.fromRested) * t,
        fill.fromQuest + (drawn.quest - fill.fromQuest) * t)
end

-- Fills and the spark: XP, then rested right after it as the game's own bar shows it, then completed quests in
-- what's left of the level.
function X:DrawBars()
    local p, state, drawn = self.db.profile, self.state, self.drawn
    local cap = max(1, state.cap)
    local xp = state.atMax and 1 or min(1, state.xp / cap)
    local showRested, showQuest = p.showRested and not state.noGain, p.showQuests and not state.noGain and state.questKnown
    local rested = showRested and min(1 - xp, state.rested / cap) or 0
    local quest = min(1 - xp - rested, state.quest / cap)
    -- The spark is placed by the bar's size, which a frame may only report a moment after it's sized.
    local width, height = self.bars.xp:GetWidth(), self.bars.xp:GetHeight()
    if drawn.xp == xp and drawn.rested == rested and drawn.quest == quest and drawn.showRested == showRested
        and drawn.showQuest == showQuest and drawn.width == width and drawn.height == height then return end
    local wasRested, wasQuest, wasSpark = drawn.showRested, drawn.showQuest, drawn.showSpark
    local gained = drawn.xp ~= nil and xp > drawn.xp and drawn.width == width and drawn.height == height
        and drawn.showRested == showRested and drawn.showQuest == showQuest
    drawn.xp, drawn.rested, drawn.quest, drawn.showRested, drawn.showQuest = xp, rested, quest, showRested, showQuest
    drawn.width, drawn.height = width, height
    if wasRested ~= showRested then self.bars.rested:SetShown(showRested) end
    if wasQuest ~= showQuest then self.bars.quest:SetShown(showQuest) end
    local fraction = min(1, state.xp / cap)
    local showSpark = p.spark and fraction > 0 and fraction < 1 and not state.atMax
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
    if gained and fill.xp and ns.Widgets.Animates() and self.frame:IsVisible() then
        -- From where the fills are now: a sweep still going on carries on from there.
        fill.fromXP, fill.fromRested, fill.fromQuest = fill.xp, fill.rested, fill.quest
        ns.Widgets.Tween(self.bars.xp, "sweep", 0, 1, 0.5, SweepFills)
    else
        ns.Widgets.CancelTween(self.bars.xp, "sweep", false)
        PaintFills(xp, rested, quest)
    end
end

function X:OnInitialize()
    self.db = HST.db:RegisterNamespace("XPTracker", self.defaults)
    ns.OnProfile(self, "Apply")
    ns.LazyOptions(self, self.BuildOptions)
    self.info.preview = function(frame) return self:DrawPreview(frame) end
    -- Reward data a quest was waiting for (see ns.QuestRewardXP) changes the total of completed quests, while one of
    -- them has no known reward: data for others (the quest log asks about every quest it shows) changes nothing.
    ns.OnQuestRewardData(function()
        if self:IsEnabled() and self.questAvailable == false then self.questDirty = true; self:Render() end
    end)
    local function run(fn) return function() fn(); HST:RefreshSettings() end end
    local commands = HST.xpCommands
    commands.lock = run(function() self.db.profile.locked = true; self:Apply(); HST:Print("Position locked.") end)
    commands.unlock = run(function() self.db.profile.locked = false; self:Apply(); HST:Print("Drag the bar to move it.") end)
    commands.center = run(function() self:SetPosition(0, 0); self:Apply() end)
    commands.resetstats = run(function() self:ResetSession(); HST:Print("Session statistics reset.") end)
    commands.preview = run(function()
        if not self:BarOn() then return HST:Print("The XP bar is off. /hxp show turns it on.") end
        self.preview = not self.preview; self:Render()
        HST:Print(self.preview and "Preview on: sample data, visibility rules ignored." or "Preview off.")
    end)
    commands.show = function()
        self.db.profile.showBar = true
        self:Apply()
        HST:SetFeatureEnabled("XPTracker", true)
    end
    commands.hide = function() HST:SetFeatureEnabled("XPTracker", false) end
end

---------------------------------------------------------------------------
-- Kills to Level (optional mob tooltip line, folded into XP Tracker)
---------------------------------------------------------------------------
local IsSecret, ceil = ns.IsSecret, math.ceil
local KTL_LABEL = "Kills to level"
local ZERO_DIFF = { { 7, 5 }, { 9, 6 }, { 11, 7 }, { 15, 8 }, { 19, 9 }, { 29, 11 }, { 39, 12 }, { 44, 13 },
    { 49, 14 }, { 54, 15 }, { 59, 16 } }
local ELITE_KIND = { elite = true, rareelite = true, worldboss = true }
local KILL_UNITS = { "target", "mouseover" }

local function ZeroDiff(level)
    for _, step in ipairs(ZERO_DIFF) do
        if level <= step[1] then return step[2] end
    end
    return 17
end

local function GrayLevel(level)
    if level <= 5 then return 0 end
    if level <= 39 then return level - floor(level / 10) - 5 end
    if level <= 59 then return level - floor(level / 5) - 1 end
    return level - 9
end

local function FormulaXP(level, mobLevel, classification)
    if not mobLevel or mobLevel <= 0 or mobLevel <= GrayLevel(level) then return 0 end
    local base = level * 5 + 45
    local xp
    if mobLevel >= level then
        xp = base * (1 + 0.05 * min(mobLevel - level, 4))
    else
        xp = base * (1 - (level - mobLevel) / ZeroDiff(level))
    end
    if ELITE_KIND[classification] then xp = xp * 2 end
    return max(0, floor(xp + 0.5))
end

local function KillsNeeded(xp, remaining, rested)
    if xp <= 0 or remaining <= 0 then return nil end
    rested = max(0, rested or 0)
    local restedKills = floor(rested / xp)
    if restedKills * xp * 2 >= remaining then return ceil(remaining / (xp * 2)) end
    remaining = remaining - restedKills * xp * 2
    local partial = rested - restedKills * xp
    if partial > 0 then restedKills, remaining = restedKills + 1, remaining - xp - partial end
    if remaining <= 0 then return restedKills end
    return restedKills + ceil(remaining / xp)
end

local function XpPattern(fmt)
    local escaped = fmt:gsub("[%%%(%)%.%+%-%*%?%[%]%^%$]", "%%%0")
    return "^" .. escaped:gsub("%%%%s", "(.-)"):gsub("%%%%d", "(%%d+)")
end
local KTL_KILL = XpPattern((COMBATLOG_XPGAIN_FIRSTPERSON or "%s dies, you gain %d experience."):gsub("%.$", ""))
local KTL_RESTED = XpPattern((COMBATLOG_XPGAIN_EXHAUSTION1 or "%s dies, you gain %d experience. (%s exp %s bonus)"):gsub("%)$", ""))

local function KillContext(mobLevel)
    local group = IsInGroup() and GetNumGroupMembers() or 0
    return (UnitLevel("player") * 100 + mobLevel) * 100 + group
end

function X:OnKillXPMessage(message)
    if not self.db.profile.killsToLevel or IsSecret(message) or not message then return end
    if self.ktlNoXP then self.ktlNoXP = ns.AtMaxLevel() end
    local name, total = message:match(KTL_KILL)
    if not name then return end
    local base = tonumber(total)
    local _, _, bonus = message:match(KTL_RESTED)
    if bonus then base = base - (tonumber((bonus:gsub("[^%d]", ""))) or 0) end
    if base <= 0 then return end
    for _, unit in ipairs(KILL_UNITS) do
        local unitName = UnitName(unit)
        if not IsSecret(unitName) and unitName == name then
            local level = UnitLevel(unit)
            if IsSecret(level) or not level or level <= 0 then return end
            self.ktlSeen = self.ktlSeen or {}
            local entry = self.ktlSeen[name] or {}
            self.ktlSeen[name], entry[KillContext(level)] = entry, base
            return
        end
    end
end

function X:OnUnitTooltip(tip, _, unit)
    if self.ktlNoXP or not unit or not (self:IsEnabled() and self.db.profile.killsToLevel) then return end
    local isPlayer = UnitIsPlayer(unit)
    if IsSecret(isPlayer) or isPlayer then return end
    local canAttack = UnitCanAttack("player", unit)
    if IsSecret(canAttack) or not canAttack then return end
    local dead = UnitIsDead(unit)
    if IsSecret(dead) or dead then return end
    local controlled = UnitPlayerControlled(unit)
    if not IsSecret(controlled) and controlled then return end
    local name, mobLevel = UnitName(unit), UnitLevel(unit)
    if IsSecret(name) or IsSecret(mobLevel) or not name then return end
    local entry = self.ktlSeen and self.ktlSeen[name]
    local xp = entry and entry[KillContext(mobLevel)]
    if not xp then
        local classification = UnitClassification(unit)
        if IsSecret(classification) then classification = nil end
        xp = FormulaXP(UnitLevel("player"), mobLevel, classification)
    end
    if xp <= 0 then return end
    local kills = KillsNeeded(xp, UnitXPMax("player") - (UnitXP("player") or 0), GetXPExhaustion() or 0)
    if not kills then return end
    if kills ~= self.ktlShownKills then
        self.ktlShownKills, self.ktlShownText = kills, "~" .. kills
    end
    tip:AddDoubleLine(KTL_LABEL, self.ktlShownText, 0.7, 0.7, 0.7, 1, 1, 1)
end

-- Events a client lacks are skipped. The last two say the level cap changed, which the maximum level rule and the bar's
-- "MAX LEVEL" depend on. Edit Mode switching layouts is followed through its UpdateLayoutInfo (see HookLayouts).
ns.Listen(X, { "PLAYER_XP_UPDATE", "PLAYER_LEVEL_UP", "UPDATE_EXHAUSTION", "QUEST_LOG_UPDATE", "PLAYER_ENTERING_WORLD",
    "ZONE_CHANGED_NEW_AREA", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "TIME_PLAYED_MSG", "ENABLE_XP_GAIN",
    "DISABLE_XP_GAIN", "PLAYER_MAX_LEVEL_UPDATE", "UPDATE_EXPANSION_LEVEL" }, function(self, event, ...)
    if event == "CHAT_MSG_COMBAT_XP_GAIN" then
        return self:OnKillXPMessage(...)
    elseif not self.barListening then
        -- Kills to level alone (KILL_EVENTS).
        if event == "PLAYER_LEVEL_UP" then
            self.ktlSeen = {}
            self.ktlNoXP = ns.AtMaxLevel((...), 1)
        else
            self.ktlNoXP = ns.AtMaxLevel()
        end
        return
    elseif event == "PLAYER_XP_UPDATE" then
        if (...) ~= "player" then return end
        local xp, cap, level = UnitXP("player") or 0, UnitXPMax("player") or 0, UnitLevel("player")
        -- Ordinary same-level XP gains update immediately; level-ups and cap changes settle once after 0.1s.
        if not self.xpPending and self.lastXP and level == self.lastLevel and cap == self.lastMax and xp >= self.lastXP then
            self:SampleXP(xp, cap, level)
            self:Render()
            return
        end
        if not self.xpPending then self.xpPending = C_Timer.NewTimer(0.1, self.settleXP) end
        return
    elseif event == "PLAYER_LEVEL_UP" then
        self.ktlSeen = {}
        self.ktlNoXP = ns.AtMaxLevel((...), 1)
        if not self.xpPending then self.xpPending = C_Timer.NewTimer(0.1, self.settleXP) end
        return
    elseif event == "UPDATE_EXHAUSTION" then
        if self.xpPending or (self.shown and not self.questDirty and (GetXPExhaustion() or 0) == self.state.rested) then return end
    elseif event == "QUEST_LOG_UPDATE" then
        self.questDirty = true
        return
    elseif event == "TIME_PLAYED_MSG" then
        -- Written under the real character, known by now, never the placeholder it may have loaded as.
        HST:EnsureCharacterKey()
        self.db.char.played, self.db.char.levelTime = ...
        self:UnmutePlayed()
    elseif event == "PLAYER_ENTERING_WORLD" then
        local initial, reload = ...
        HST:EnsureCharacterKey()
        self.ktlNoXP = ns.AtMaxLevel()
        if not self.loginHandled then
            self:EnteredWorld(initial, reload)
            -- A /reload keeps the times it counted; logging in asks the game.
            if initial then self:Greet() end
        end
        self:SampleXP(); self.questDirty = true; self:UpdateBlizzardBar()
    elseif event == "ENABLE_XP_GAIN" or event == "DISABLE_XP_GAIN" or event == "PLAYER_MAX_LEVEL_UPDATE"
        or event == "UPDATE_EXPANSION_LEVEL" then
        self.ktlNoXP = ns.AtMaxLevel()
    elseif event == "PLAYER_REGEN_DISABLED" then self.inCombat = true; self:UpdateMouse()
    elseif event == "PLAYER_REGEN_ENABLED" then self.inCombat = false; self:UpdateMouse() end
    self:Render(event == "PLAYER_REGEN_DISABLED" or event == "PLAYER_REGEN_ENABLED" or event == "ZONE_CHANGED_NEW_AREA")
    -- The Visibility page says whether the bar is hidden, which combat, zoning and XP changes affect.
    local panel = HST.settingsPanel
    if panel and panel.settingsOwner == "XPTracker" and event ~= "TIME_PLAYED_MSG" then HST:RefreshSettings() end
end)

function X:SyncKillsToLevel()
    if not self.events or not self:IsEnabled() then return end
    if self.db.profile.killsToLevel then
        self.events:RegisterEvent("CHAT_MSG_COMBAT_XP_GAIN")
        if not self.ktlHooked then
            self.ktlHooked = true
            C_Timer.After(0, function() ns.HookUnitTooltip(self, function(tip, data, unit) self:OnUnitTooltip(tip, data, unit) end) end)
        end
    else
        self.events:UnregisterEvent("CHAT_MSG_COMBAT_XP_GAIN")
    end
end

-- With the bar off, only what says whether kills can give XP is listened to: nothing is counted, asked for or drawn.
local KILL_EVENTS = { "PLAYER_LEVEL_UP", "PLAYER_ENTERING_WORLD", "ENABLE_XP_GAIN", "DISABLE_XP_GAIN",
    "PLAYER_MAX_LEVEL_UPDATE", "UPDATE_EXPANSION_LEVEL" }
function X:OnListen()
    self.barListening = self.db.profile.showBar
    if self.barListening then return B.OnListen(self) end
    self.events:UnregisterAllEvents()
    for _, event in ipairs(KILL_EVENTS) do pcall(self.events.RegisterEvent, self.events, event) end
    self.ktlNoXP = ns.AtMaxLevel()
    self:SyncKillsToLevel()
end

function X:OnUnlisten()
    local bar = self.barListening
    self.barListening = nil
    if bar then B.OnUnlisten(self) end
end

function X:Apply()
    -- The bar switched on or off, or another profile's: what's listened to starts over.
    if self.barListening ~= nil and self.barListening ~= self.db.profile.showBar then
        self:OnDisable()
        return self:OnEnable()
    end
    B.Apply(self)
    self:SyncKillsToLevel()
end

-- Edit Mode shows the bar only while it's in use.
function X:EditFrame() return self.db.profile.showBar and self.frame or nil end

-- Reads XP afresh on being turned on; Apply scans the quest log, if something shows its XP.
function X:Resample()
    self.settleXP = self.settleXP or function() self.xpPending = nil; self:SampleXP(); self:Render() end
    self.lastXP = nil
    self.ktlNoXP = ns.AtMaxLevel()
    self:SampleXP()
    self.questDirty = true
end

-- Turned on after logging in: nothing counted while it was off, so ask now. At login it asks once in the world.
-- Off since before this session entered the world, it missed that: the session starts as that entry says.
function X:Listening()
    if not self.loginHandled and HST.worldEntry then self:EnteredWorld(HST.worldEntry.initial, HST.worldEntry.reload) end
    if self.loginHandled then self:Greet() end
end

-- Kills to Level, folded in. With XP Tracker off, it comes on for this alone, its bar off.
ns.Retire("KillsToLevel", {
    into = "XPTracker", enabledByDefault = true,
    adopt = function(_, write, wasOn, _, hostWasOn)
        if not wasOn then
            write.killsToLevel = false
        elseif not hostWasOn then
            write.showBar = false
        end
    end,
})

-- XP that arrived while on and is still waiting to be read counts now; nothing is read after this.
function X:StopListening()
    if self.xpPending then
        self.xpPending:Cancel()
        self.xpPending = nil
        self:SampleXP()
    end
end

-- The first time in the world this session: a new XP/hour session when logging in or reloading asks for one.
function X:EnteredWorld(initial, reload)
    self.loginHandled = true
    local p = self.db.profile
    if (p.resetOnLogin and initial) or (p.resetOnReload and reload) then self:ResetSession() end
end

-- Played and this-level time are only counted while the tracker is on, so at login and whenever it's turned on it asks
-- the game for both, and reminds you when the bar can still be dragged. The game prints its answer in every chat window
-- that listens for it; those stop listening until the answer comes (or 10 seconds pass), so asking prints nothing.
function X:Greet()
    if RequestTimePlayed then
        self:MutePlayed()
        RequestTimePlayed()
    end
    if not self.db.profile.locked then HST:Print("XP bar unlocked: drag to move, then /hxp lock. /hxp opens settings.") end
end

function X:MutePlayed()
    if self.muted then return end
    self.muted = {}
    for i = 1, NUM_CHAT_WINDOWS or 10 do
        local frame = _G["ChatFrame" .. i]
        if frame and frame.IsEventRegistered and frame:IsEventRegistered("TIME_PLAYED_MSG") then
            frame:UnregisterEvent("TIME_PLAYED_MSG")
            self.muted[#self.muted + 1] = frame
        end
    end
    C_Timer.After(10, function() self:UnmutePlayed() end)
end

function X:UnmutePlayed()
    local muted = self.muted
    if not muted then return end
    self.muted = nil
    for _, frame in ipairs(muted) do frame:RegisterEvent("TIME_PLAYED_MSG") end
end
