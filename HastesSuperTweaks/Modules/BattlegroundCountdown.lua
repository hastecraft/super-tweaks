-- Better Battleground Countdown: the game's countdown bar (battleground gates, /countdown) redone with your own look,
-- a warning color as it runs out, and a place you choose in Edit Mode. The game's big final numbers still show.
-- START_TIMER and its kin say how many seconds are left; the bar counts down from that on its own, and runs no
-- OnUpdate while no countdown shows.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret = ns.IsSecret
local C = HST:NewFeature("BattlegroundCountdown", {
    name = "Better Battleground Countdown", category = "pvp", order = 2.5, enabledByDefault = false,
    summary = "A countdown bar for the battleground gates in your own look.",
    examples = { "showLabel", "warnAt", { "width", "Bar width" } },
    description = "Replaces the game's countdown bar, for the battleground gates and for /countdown, with one in your "
        .. "own look that changes color as it runs out. Move it in Edit Mode.",
})
ns.BattlegroundCountdown = C
local floor, ceil, max, min, abs, cos = math.floor, math.ceil, math.max, math.min, math.abs, math.cos

local defaults = {
    hideBlizzard = true, showLabel = true, showTime = true,
    warnAt = 10, warnPulse = true, warnColor = { 1, 0.82, 0.1, 1 },
    width = 240, height = 18, gap = 4, x = 0, y = 220,
    texture = ns.GLOBAL_TEXTURE, font = "Inter Semi Bold", fontSize = 12, outline = "OUTLINE", textColor = { 1, 1, 1, 1 },
    border = 1, borderColor = { 0, 0, 0, 1 }, backgroundColor = { 0.035, 0.045, 0.06, 0.9 },
    barColor = { 0.85, 0.15, 0.15, 1 },
}
ns.Configure(C, defaults, function(m) return m:BuildOptions() end, "Apply")

local TYPES = Enum and Enum.StartTimerType or {}
local PVP = TYPES.PvPBeginTimer or 0
local PLAYER = TYPES.PlayerCountdown or 2
local LABELS = { [PVP] = "Battle begins", SAMPLE = "Battle begins" }
local COUNTDOWN = "Countdown"
local EVENTS = { "START_TIMER", "START_PLAYER_COUNTDOWN", "CANCEL_PLAYER_COUNTDOWN", "STOP_TIMER_OF_TYPE",
    "PLAYER_ENTERING_WORLD" }
C.SAMPLE_SECONDS = 20

-- Countdowns showing, in the order they started: { kind, endTime, total, bar }.
local timers = {}

local function Flags(p) return ns.OutlineFlags(p.outline) end

---------------------------------------------------------------------------
-- Bars
---------------------------------------------------------------------------
local function CreateBar(parent)
    local bar = CreateFrame("StatusBar", nil, parent)
    bar.bg = bar:CreateTexture(nil, "BACKGROUND")
    bar.bg:SetAllPoints()
    bar.bg:SetTexture(ns.WHITE)
    bar.edges = ns.CreateEdges(bar, "OVERLAY")
    bar.label = bar:CreateFontString(nil, "OVERLAY")
    bar.label:SetPoint("LEFT", 5, 0)
    bar.label:SetJustifyH("LEFT")
    bar.time = bar:CreateFontString(nil, "OVERLAY")
    bar.time:SetJustifyH("RIGHT")
    for _, text in ipairs({ bar.label, bar.time }) do text:SetShadowColor(0, 0, 0, 1) end
    return bar
end

-- Gives a bar the look the settings choose. Without a label the time sits in the middle, as the game's does.
local function Style(bar, p, font, flags)
    bar:SetSize(p.width, p.height)
    bar:SetStatusBarTexture(ns.Media("statusbar", p.texture))
    bar.bg:SetVertexColor(unpack(p.backgroundColor))
    bar.edges:Layout(bar, p.border, true)
    bar.edges:SetColor(unpack(p.borderColor))
    bar.edges:SetShown(p.border > 0)
    local shadow = flags == "" and 1 or 0
    for _, text in ipairs({ bar.label, bar.time }) do
        ns.SetFont(text, font, p.fontSize, flags)
        text:SetShadowOffset(shadow, -shadow)
        text:SetTextColor(unpack(p.textColor))
    end
    bar.label:SetShown(p.showLabel)
    bar.time:SetShown(p.showTime)
    bar.time:ClearAllPoints()
    if p.showLabel then bar.time:SetPoint("RIGHT", -5, 0) else bar.time:SetPoint("CENTER") end
    bar.shownColor, bar.shownKey, bar.shownAlpha = nil, nil, nil
end

-- The time left as m:ss, set only when the second changes.
local function TimeText(bar, seconds)
    local key = ceil(seconds)
    if bar.shownKey == key then return end
    bar.shownKey = key
    bar.time:SetFormattedText("%d:%02d", floor(key / 60), key % 60)
end

local function SetColor(bar, color)
    if bar.shownColor == color then return end
    bar.shownColor = color
    bar:SetStatusBarColor(color[1], color[2], color[3], color[4] or 1)
end

-- One bar drawn for this moment, seconds left of total.
local function DrawBar(bar, p, seconds, now)
    bar:SetValue(seconds)
    if p.showTime then TimeText(bar, seconds) end
    local warning = p.warnAt > 0 and seconds <= p.warnAt
    SetColor(bar, warning and p.warnColor or p.barColor)
    local alpha = warning and p.warnPulse and 0.55 + 0.45 * abs(cos(now * 4)) or 1
    if bar.shownAlpha ~= alpha then bar.shownAlpha = alpha; bar:SetAlpha(alpha) end
end

-- Places the bars shown, top down, and runs the OnUpdate only while one shows.
function C:Layout()
    local p, f = self.db.profile, self.frame
    if not f then return end
    local now = GetTime()
    for i, timer in ipairs(timers) do
        local bar = timer.bar
        bar:ClearAllPoints()
        bar:SetPoint("TOP", f, "TOP", 0, -(i - 1) * (p.height + p.gap))
        bar:Show()
        DrawBar(bar, p, max(0, timer.endTime - now), now)
    end
    local sample = self.sampleBar
    if sample then
        local showSample = self.editMode and #timers == 0 or false
        sample:SetShown(showSample)
        if showSample then sample:ClearAllPoints(); sample:SetPoint("TOP", f, "TOP") end
    end
    f:SetShown(#timers > 0 or self.editMode or false)
    local moving = #timers > 0
    if moving ~= (f.updating or false) then
        f.updating = moving
        f:SetScript("OnUpdate", moving and self.onUpdate or nil)
    end
end

function C:CreateFrame()
    local f = CreateFrame("Frame", "HastesSuperTweaksBattlegroundCountdown", UIParent)
    self.frame = f
    f:SetFrameStrata("MEDIUM")
    f:Hide()
    self.pool = {}
    self.onUpdate = function()
        local p, now = self.db.profile, GetTime()
        for i = #timers, 1, -1 do
            local timer = timers[i]
            local left = timer.endTime - now
            if left <= 0 then self:Stop(timer.kind) else DrawBar(timer.bar, p, left, now) end
        end
    end
    self.sampleBar = CreateBar(f)
    self.sampleBar:Hide()
end

-- Settings applied to the frame and every bar.
function C:Apply()
    if not self:IsEnabled() then return end
    if not self.frame then self:CreateFrame() end
    local p, f = self.db.profile, self.frame
    f:SetSize(p.width, p.height)
    f:ClearAllPoints()
    f:SetPoint("CENTER", UIParent, "CENTER", p.x, p.y)
    local font, flags = ns.Media("font", p.font), Flags(p)
    for _, timer in ipairs(self.pool) do Style(timer.bar, p, font, flags) end
    for _, timer in ipairs(timers) do Style(timer.bar, p, font, flags) end
    local sample = self.sampleBar
    Style(sample, p, font, flags)
    sample:SetMinMaxValues(0, 120)
    sample.label:SetText(LABELS[PVP])
    DrawBar(sample, p, 97, 0)
    self:Layout()
    self:UpdateBlizzard()
end

---------------------------------------------------------------------------
-- Countdowns
---------------------------------------------------------------------------
local function Find(kind)
    for i, timer in ipairs(timers) do
        if timer.kind == kind then return timer, i end
    end
end

-- A countdown of this kind starting, or changing, with seconds left of total.
function C:Start(kind, seconds, total)
    if IsSecret(kind) or IsSecret(seconds) or IsSecret(total) then return end
    if type(seconds) ~= "number" or seconds <= 0 then return self:Stop(kind) end
    if type(total) ~= "number" or total < seconds then total = seconds end
    if not self.frame then self:CreateFrame() end
    local timer = Find(kind)
    if not timer then
        -- Countdowns kept from earlier ones have their bar and its look already (see Apply).
        timer = table.remove(self.pool)
        if not timer then
            local p, bar = self.db.profile, CreateBar(self.frame)
            Style(bar, p, ns.Media("font", p.font), Flags(p))
            timer = { bar = bar }
        end
        timer.kind = kind
        timers[#timers + 1] = timer
    end
    timer.endTime, timer.total = GetTime() + seconds, total
    local bar = timer.bar
    bar:SetMinMaxValues(0, total)
    bar.label:SetText(LABELS[kind] or COUNTDOWN)
    bar.shownKey = nil
    self:Layout()
    return timer
end

function C:Stop(kind)
    local timer, index = Find(kind)
    if not timer then return end
    table.remove(timers, index)
    timer.bar:Hide()
    self.pool[#self.pool + 1] = timer
    self:Layout()
end

function C:ClearTimers()
    for i = #timers, 1, -1 do self:Stop(timers[i].kind) end
end

-- Countdowns the game already shows (when this is turned on mid-countdown).
function C:ReadTimers()
    local list = TimerTracker and TimerTracker.timerList
    if not list then return end
    local now = GetTime()
    for _, t in ipairs(list) do
        if not t.isFree and t.type and type(t.endTime) == "number" and t.endTime > now then
            local _, total = t.bar:GetMinMaxValues()
            self:Start(t.type, t.endTime - now, total)
        end
    end
end

-- A gates countdown running down, to see the settings and the warning at work.
function C:PlaySample()
    if not self:IsEnabled() then return HST:Print("Turn on " .. self.info.name .. " to see it.") end
    self:Start("SAMPLE", C.SAMPLE_SECONDS, 120)
end

ns.Listen(C, EVENTS,
    function(self, event, a, b, c)
        if event == "START_TIMER" then self:Start(a, b, c)
        elseif event == "START_PLAYER_COUNTDOWN" then self:Start(PLAYER, b, c)
        elseif event == "CANCEL_PLAYER_COUNTDOWN" then self:Stop(PLAYER)
        elseif event == "STOP_TIMER_OF_TYPE" then self:Stop(a)
        elseif event == "PLAYER_ENTERING_WORLD" then self:Stop(PVP) end
        -- The game made its bar for this countdown before this ran (it listens first): put it away too.
        if self.hidingGame then self:HideGameBars(true) end
    end)

function C:OnListen()
    self:Apply()
    self:ReadTimers()
    self:UpdateEditMode()
end

function C:OnUnlisten()
    self:ClearTimers()
    if self.frame then self.frame:Hide() end
    self:UpdateBlizzard()
    self:UpdateEditMode(false)
end

---------------------------------------------------------------------------
-- The game's bars: each countdown's bar is moved into a hidden frame while this replaces it, and back after. Its big
-- final numbers and the logo as the gates open stay.
---------------------------------------------------------------------------
function C:HideGameBars(hide)
    local list = TimerTracker and TimerTracker.timerList
    if not list then return end
    if hide and not self.hiddenParent then
        self.hiddenParent = CreateFrame("Frame")
        self.hiddenParent:Hide()
    end
    for _, t in ipairs(list) do
        local bar = t.bar
        if bar then
            local parent = hide and self.hiddenParent or t
            if bar:GetParent() ~= parent then bar:SetParent(parent) end
        end
    end
end

function C:UpdateBlizzard()
    local hide = self:IsEnabled() and self.db.profile.hideBlizzard or false
    if hide == (self.hidingGame or false) then return end
    self.hidingGame = hide
    self:HideGameBars(hide)
end

---------------------------------------------------------------------------
-- Edit Mode: while it's open the bar shows a sample to drag (see EditMode.lua).
---------------------------------------------------------------------------
function C:EditFrame() return self.frame end
function C:GetPosition() local p = self.db.profile; return p.x, p.y end
function C:SetPosition(x, y) local p = self.db.profile; p.x, p.y = floor(x + 0.5), floor(y + 0.5) end
function C:EditSize() local p = self.db.profile; return p.width, p.height end
function C:EditPlace(x, y)
    self.frame:ClearAllPoints()
    self.frame:SetPoint("CENTER", UIParent, "CENTER", x, y)
end
function C:ApplyEditMode() self:Apply() end
ns.EditMode.Add(C)

---------------------------------------------------------------------------
-- Settings preview: the gates countdown running out, in the warning color at the end.
---------------------------------------------------------------------------
function C.info.preview(frame)
    local p = C.db.profile
    local v = frame.hstCountdown
    if not v then
        v = { box = CreateFrame("Frame", nil, frame) }
        frame.hstCountdown = v
        v.box:SetPoint("CENTER")
        v.bar = CreateBar(v.box)
        v.bar:SetPoint("CENTER")
    end
    local width = min(p.width, 240)
    v.box:SetSize(width, p.height)
    v.box:SetScale(min(1, 128 / (p.height + p.border * 2)))
    Style(v.bar, p, ns.Media("font", p.font), Flags(p))
    v.bar:SetWidth(width)
    v.bar.label:SetText(LABELS[PVP]) -- after Style: a font string without a font can't take text
    local seconds = 20
    v.bar:SetMinMaxValues(0, seconds)
    ns.Widgets.Loop(frame, seconds, function(t)
        DrawBar(v.bar, p, max(0.01, seconds - t), t)
    end, 6)
end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------
function C:BuildOptions()
    local function profile() return C.db.profile end
    local function apply() C:Apply() end
    local function option(kind, key, name, order, extra) return ns.Option(profile, kind, key, name, order, extra, apply) end
    local function noWarning() return C.db.profile.warnAt == 0 end
    return { name = C.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            main = ns.Section("Countdown", 1, {
                hideBlizzard = option("toggle", "hideBlizzard", "Replace the game's bar", 1),
                showLabel = option("toggle", "showLabel", "Label", 2),
                showTime = option("toggle", "showTime", "Time left", 3),
                sample = { type = "execute", name = "Play sample", order = 4,
                    func = function() C:PlaySample() end },
            }),
            warning = ns.Section("Running out", 2, {
                warnAt = option("range", "warnAt", "Warn at (seconds left)", 1, { min = 0, max = 60, step = 1,
                    desc = "0 turns the warning off." }),
                warnColor = option("color", "warnColor", "Warning color", 2, { disabled = noWarning }),
                warnPulse = option("toggle", "warnPulse", "Pulse", 3, { disabled = noWarning }),
            }),
        } },
        look = { type = "group", name = "Look", order = 2, args = {
            bar = ns.Section("Bar", 1, {
                width = option("range", "width", "Width", 1, { min = 80, max = 600, step = 1 }),
                height = option("range", "height", "Height", 2, { min = 6, max = 60, step = 1 }),
                texture = ns.MediaOption(profile, "statusbar", "texture", "Texture", 3, nil, apply),
                barColor = option("color", "barColor", "Color", 4),
                border = option("range", "border", "Border", 5, { min = 0, max = 4, step = 1 }),
                borderColor = option("color", "borderColor", "Border color", 6,
                    { disabled = function() return C.db.profile.border == 0 end }),
                backgroundColor = option("color", "backgroundColor", "Background", 7),
                reset = { type = "execute", name = "Reset position", order = 8,
                    func = function()
                        local p = C.db.profile
                        p.x, p.y = defaults.x, defaults.y
                        apply()
                    end },
            }),
            text = ns.Section("Text", 2, {
                font = ns.MediaOption(profile, "font", "font", "Font", 1, nil, apply),
                fontSize = option("range", "fontSize", "Size", 2, { min = 6, max = 32, step = 1 }),
                outline = option("select", "outline", "Outline", 3, ns.With({
                    desc = ns.OutlineDesc() }, ns.OutlineChoices("Drop shadow"))),
                textColor = option("color", "textColor", "Text color", 4),
            }),
        } },
    } }
end
