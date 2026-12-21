-- Battleground Alerts: while a battleground invite is up, how long is left to enter it, with a taskbar flash and a
-- sound as time runs out; a flash and a sound as the gates open (10 seconds before too, if chosen); and a chat line
-- with the result. The game flashes the taskbar once as an invite pops but shows no time left anywhere, and plays its
-- gate countdown on the sound effects channel without a flash. A few events a match drive this, and a one-second
-- ticker runs only while an invite is up. Entering is always left to you: the game doesn't let addons do it.
-- Its countdown bar, when on, redoes the game's countdown bar (battleground gates, /countdown) with your own look, a
-- warning color as it runs out, and a place you choose in Edit Mode. The game's big final numbers still show.
-- START_TIMER and its kin say how many seconds are left; the bar counts down from that on its own, and runs no
-- OnUpdate while no countdown shows.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret = ns.IsSecret
local floor, ceil, max, min, abs, cos = math.floor, math.ceil, math.max, math.min, math.abs, math.cos

-- WoW Forever reports a match's end and what it earned (PVP_MATCH_COMPLETE); Classic Era only shows the winner, through
-- the battleground's status.
local MATCH_RESULTS = C_PvP ~= nil and C_PvP.GetPostMatchCurrencyRewards ~= nil

local A = HST:NewFeature("BattlegroundAlerts", {
    name = "Battlegrounds", category = "pvp", order = 2, command = "bg",
    summary = "Invite countdowns, gate alerts, match results and auto-release.",
    examples = { "invite", "gates", "result", "countdown", "autoRelease" },
    description = "Shows how long you have left to enter a battleground, flashes the taskbar as time runs out and as "
        .. "the gates open, posts the match result in chat, can replace the countdown bar, and can auto-release on death.",
})
ns.BattlegroundAlerts = A
-- The countdown bar: its own Edit Mode frame (see EditMode.lua), on while the tweak and its setting are.
local C = { info = { name = "Battleground Countdown" } }
A.Countdown = C

-- Seconds left to enter at which the taskbar flashes and the sound plays; while the game doesn't say how long an
-- invite lasts, every REPEAT seconds instead. EARLY: the gates' warning, in seconds before they open.
A.REMIND, A.REPEAT, A.EARLY = { 20, 10 }, 20, 10
-- The result line waits for the rewards: RESULT_WAIT seconds after the match ends, RESULT_SETTLE after the last reward
-- to arrive, RESULT_LONGEST at most.
A.RESULT_WAIT, A.RESULT_SETTLE, A.RESULT_LONGEST = 1.5, 0.5, 5
-- How early a timer's call may come and still count as due (the game runs timers on the frame after they're due).
local SLACK = 0.1

-- The gate countdown's timer type (START_TIMER), the same on both clients.
local GATES = Enum and Enum.StartTimerType and Enum.StartTimerType.PvPBeginTimer or 0
-- The countdown bar's kinds of countdown: the gates (GATES) and /countdown.
local PLAYER = Enum and Enum.StartTimerType and Enum.StartTimerType.PlayerCountdown or 2
local LABELS = { [GATES] = "Battle begins", SAMPLE = "Battle begins" }
local COUNTDOWN = "Countdown"
C.SAMPLE_SECONDS = 20

-- Registers an event; one this client doesn't have is skipped (registering it would raise an error).
local function Register(frame, event) pcall(frame.RegisterEvent, frame, event) end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------
-- The countdown bar's settings, kept in the tweak's profile beside the alerts' (Better Battleground Countdown's, which
-- it took in: see the ns.Retire at the end).
local BAR = {
    hideBlizzard = true, showLabel = true, showTime = true,
    warnAt = 10, warnPulse = true, warnColor = { 1, 0.82, 0.1, 1 },
    width = 240, height = 18, gap = 4, x = 0, y = 220,
    texture = ns.GLOBAL_TEXTURE, font = "Inter Semi Bold", fontSize = 12, outline = "OUTLINE", textColor = { 1, 1, 1, 1 },
    border = 1, borderColor = { 0, 0, 0, 1 }, backgroundColor = { 0.035, 0.045, 0.06, 0.9 },
    barColor = { 0.85, 0.15, 0.15, 1 },
}
local defaults = { invite = true, gates = true, gatesWarning = false, sound = false, result = true, countdown = false,
    autoRelease = false, releaseDelay = 0, skipAlterac = false }
for key, value in pairs(BAR) do defaults[key] = value end

ns.Configure(A, defaults, function(m)
    local function apply() m:Apply() end
    local profile, plain = ns.OptionsFor(m, apply)
    local function toggle(key, name, order, desc, extra)
        return plain("toggle", key, name, order, ns.With({ desc = desc }, extra))
    end
    local function off() return not m.db.profile.countdown end
    local function noWarning() return off() or m.db.profile.warnAt == 0 end
    local function option(kind, key, name, order, extra)
        return plain(kind, key, name, order, ns.With({ disabled = off }, extra))
    end
    local look = ns.BarLookOptions(option, profile, apply, 8)
    look.texture.disabled = off
    look.borderColor.disabled = function() return off() or m.db.profile.border == 0 end
    local options = ns.OnePage(m.info.name, "alerts", "Alerts", {
        invite = toggle("invite", "Invite countdown", 1, "While a battleground invite is up, shows how long you have "
            .. "left to enter, and flashes the taskbar at 20 and 10 seconds left. When the game doesn't say how long, "
            .. "it shows the invite and flashes every 20 seconds."),
        gates = toggle("gates", "Gates opening", 2, "Flashes the taskbar as the gates open."),
        gatesWarning = toggle("gatesWarning", "10s Warning", 3,
            "Also flashes the taskbar 10 seconds before the gates open.",
            { disabled = function() return not m.db.profile.gates end }),
        sound = toggle("sound", "Sound Alert", 4, "With each flash, on the Master channel, so you hear it with sound "
            .. "effects off. To hear it while the game is in the background, turn on Sound in Background in the game's "
            .. "Options > Audio.", { disabled = function() return not (m.db.profile.invite or m.db.profile.gates) end }),
        result = toggle("result", "Result in chat", 5, MATCH_RESULTS
            and "Whether you won, how long it took and the honor you earned."
            or "Whether you won and how long it took."),
        test = { type = "execute", name = "Play sample", order = 6, desc = "Shows a sample invite countdown.",
            disabled = function() return not m.db.profile.invite end, func = function() m:Test() end },
    })
    options.args.general.args.countdown = ns.Section("Countdown bar", 2, ns.With(look, {
        countdown = toggle("countdown", "Countdown bar", 1, "Replaces the game's countdown bar, for the battleground "
            .. "gates and for /countdown, with one in your own look that changes color as it runs out. Move it in "
            .. "Edit Mode."),
        hideBlizzard = option("toggle", "hideBlizzard", "Replace the game's bar", 2),
        showLabel = option("toggle", "showLabel", "Label", 3),
        showTime = option("toggle", "showTime", "Time left", 4),
        warnAt = option("range", "warnAt", "Warn at (seconds left)", 5, { min = 0, max = 60, step = 1,
            desc = "0 turns the warning off." }),
        warnColor = option("color", "warnColor", "Warning color", 6, { disabled = noWarning }),
        warnPulse = option("toggle", "warnPulse", "Pulse", 7, { disabled = noWarning }),
        barColor = option("color", "barColor", "Bar color", 10.5),
        font = ns.MediaOption(profile, "font", "font", "Font", 15, { disabled = off }, apply),
        fontSize = option("range", "fontSize", "Font size", 16, { min = 6, max = 32, step = 1 }),
        outline = option("select", "outline", "Outline", 17, ns.With({
            desc = ns.OutlineDesc() }, ns.OutlineChoices("Drop shadow"))),
        textColor = option("color", "textColor", "Text color", 18),
        reset = ns.ResetPositionOption(19, function()
            local p = m.db.profile
            p.x, p.y = BAR.x, BAR.y
            apply()
        end, nil, { disabled = off }),
        sample = { type = "execute", name = "Play sample", order = 20, desc = "Shows a sample gates countdown.",
            disabled = off, func = function() C:PlaySample() end },
    }))
    local function noRelease() return not m.db.profile.autoRelease end
    options.args.general.args.release = ns.Section("Auto release", 3, {
        autoRelease = toggle("autoRelease", "Auto-Release on Death", 1,
            "Releases your spirit automatically when you die in a battleground. Hold Shift to stay."),
        releaseDelay = plain("range", "releaseDelay", "Delay (seconds)", 2, { min = 0, max = 5, step = 0.5,
            desc = "Hold Shift during the countdown to stay.", disabled = noRelease }),
        skipAlterac = toggle("skipAlterac", "Skip Alterac Valley", 3,
            "Don't auto-release in Alterac Valley, where graveyards can be far away.", { disabled = noRelease }),
    })
    return options
end, "Apply")

---------------------------------------------------------------------------
-- Text
---------------------------------------------------------------------------
local GOLD, RED = "|cffffd100", "|cffff4040"
local DOT = " \194\183 " -- a middle dot between the result line's parts

-- The countdown for `left` whole seconds (nil while the game doesn't say), red from the last reminder on.
local function SetCountdown(text, left, map)
    if not left then
        if map then text:SetFormattedText("Ready to enter (%s)", map) else text:SetText("Ready to enter") end
        return
    end
    local color = left <= A.REMIND[#A.REMIND] and RED or GOLD
    if map then
        text:SetFormattedText("Enter within %s%d:%02d|r (%s)", color, floor(left / 60), left % 60, map)
    else
        text:SetFormattedText("Enter within %s%d:%02d|r", color, floor(left / 60), left % 60)
    end
end

-- A name the game gave, or nil when it's hidden from addons or empty.
local function Name(text)
    if IsSecret(text) or type(text) ~= "string" or text == "" then return nil end
    return text
end

---------------------------------------------------------------------------
-- Countdown bars
---------------------------------------------------------------------------
-- Gives a bar (ns.TimerBar) the look the settings choose. Without a label the time sits in the middle, as the game's
-- does.
local function Style(bar, p, font, flags)
    ns.StyleTimerBar(bar, p, font, flags)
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

---------------------------------------------------------------------------
-- Settings preview: the game's invite window with the countdown under it, ticking through the last reminder, the
-- countdown bar running into its warning, and the result line.
---------------------------------------------------------------------------
A.info.pagePreview = false -- its preview shows in the tweak list, not on its settings page

function A.info.preview(frame)
    local W = ns.Widgets
    local v = frame.hstBattleground
    if not v then
        v = {}
        frame.hstBattleground = v
        v.dialog = W.Panel(frame, 208, 64)
        local icon = W.Icon(v.dialog, "Interface\\Icons\\INV_BannerPVP_02", 26)
        icon:SetPoint("TOPLEFT", 9, -8)
        local text = W.Text(v.dialog, "GameFontHighlightSmall")
        text:SetPoint("TOPLEFT", icon, "TOPRIGHT", 8, -1)
        text:SetWidth(156)
        text:SetText("Your battleground is ready: Warsong Gulch")
        for i, name in ipairs({ "Enter Battle", "Leave Queue" }) do
            W.GameButton(v.dialog, name, 80):SetPoint("BOTTOM", (i - 1.5) * 88, 7)
        end
        v.countdown = W.Text(frame, "GameFontHighlight", { 1, 1, 1 }, "CENTER")
        ns.SetFont(v.countdown, ns.Media("font", "Inter Semi Bold"), 13, "OUTLINE")
        v.line = W.ChatLine(frame, "Victory in Arathi Basin (18:42)" .. (MATCH_RESULTS and DOT .. "+214 Honor" or ""))
    end
    local p = A.db.profile
    if p.countdown and not v.bar then
        v.box = CreateFrame("Frame", nil, frame)
        v.bar = ns.TimerBar(v.box)
        v.bar:SetPoint("CENTER")
        v.bar:SetMinMaxValues(0, C.SAMPLE_SECONDS)
    end
    if v.box then
        v.box:SetShown(p.countdown)
        if p.countdown then
            local width = min(p.width, 240)
            v.box:SetSize(width, p.height)
            v.box:SetScale(min(1, 18 / (p.height + p.border * 2)))
            Style(v.bar, p)
            v.bar:SetWidth(width)
            v.bar.label:SetText(LABELS[GATES]) -- after Style: a font string without a font can't take text
        end
    end
    v.countdown:SetShown(p.invite)
    v.line:SetShown(p.result)
    -- Only what shows takes room.
    local parts = { v.dialog }
    local function add(shown, gap, region) if shown then parts[#parts + 1], parts[#parts + 2] = gap, region end end
    add(p.invite, 6, v.countdown)
    add(p.countdown, 6, v.box)
    add(p.result, 10, v.line)
    W.Column(frame, parts)
    -- From 0:13 down through the last reminder, which blinks the countdown.
    local shown, shownAlpha
    W.Loop(frame, 6, function(t)
        local left = 13 - floor(t)
        if left ~= shown then
            shown = left
            SetCountdown(v.countdown, left, "Warsong Gulch")
        end
        local blink = t >= 3 and t < 3.8 and math.sin((t - 3) / 0.4 * math.pi) ^ 2 or 0
        local alpha = 1 - 0.75 * blink
        if alpha ~= shownAlpha then
            shownAlpha = alpha
            v.countdown:SetAlpha(alpha)
        end
        if p.countdown then DrawBar(v.bar, p, 13 - t, t) end
    end)
end

---------------------------------------------------------------------------
-- Alerts: the taskbar flash and, when chosen, a sound on the Master channel so it's heard with sound effects off.
---------------------------------------------------------------------------
local function Alert(sound)
    if FlashClientIcon then FlashClientIcon() end
    local id = A.db.profile.sound and SOUNDKIT[sound]
    if id then PlaySound(id, "Master") end
end

local function InBattleground()
    local _, kind = IsInInstance()
    return kind == "pvp" or kind == "arena"
end

---------------------------------------------------------------------------
-- Invite countdown. Each invite up is kept by its battlefield index (0 is the Test button's sample), in a record that's
-- reused: whether it's up, when it runs out (GetTime(); nil while the game doesn't say), the battleground's name, the
-- next reminder (an index into A.REMIND) or, with no time known, when the next reminder is due.
---------------------------------------------------------------------------
local invites, up = {}, 0

-- The seconds the game gives to enter, or nil when it doesn't say. (WoW Forever's own UI never asks; Classic Era's
-- minimap tooltip shows it.)
local function PortSeconds(index)
    local seconds = GetBattlefieldPortExpiration and GetBattlefieldPortExpiration(index)
    if IsSecret(seconds) or type(seconds) ~= "number" or seconds <= 0 then return nil end
    return seconds
end

-- The invite shown: the one that runs out first.
local function Soonest()
    local best
    for _, invite in pairs(invites) do
        if invite.up and (not best or invite.deadline and (not best.deadline or invite.deadline < best.deadline)) then
            best = invite
        end
    end
    return best
end

-- The countdown sits under the game's invite window while that shows, and stays where it was once it's closed (or at
-- the top of the screen, where the window shows, if it never was). The window is never touched.
local function Place(banner)
    local dialog = PVPReadyDialog
    if dialog ~= nil and banner.anchor == dialog then return end -- under it already, shown or not
    local shown = dialog ~= nil and dialog:IsShown()
    if IsSecret(shown) then shown = false end
    if shown then
        banner.anchor = dialog
        banner:ClearAllPoints()
        banner:SetPoint("TOP", dialog, "BOTTOM", 0, -6)
    elseif not banner.anchor then
        banner.anchor = UIParent
        banner:ClearAllPoints()
        banner:SetPoint("TOP", UIParent, "TOP", 0, -140)
    end
end

-- Above dialogs (the settings window too, for the Test button's sample); it takes no clicks.
function A:CreateBanner()
    local banner = CreateFrame("Frame", "HastesSuperTweaksBattlegroundInvite", UIParent)
    banner:SetFrameStrata("FULLSCREEN_DIALOG")
    banner:SetSize(480, 26)
    banner.text = banner:CreateFontString(nil, "OVERLAY")
    banner.text:SetPoint("CENTER")
    ns.SetFont(banner.text, ns.Media("font", "Inter Semi Bold"), 16, "OUTLINE")
    banner.text:SetShadowColor(0, 0, 0, 1)
    banner.text:SetShadowOffset(1, -1)
    banner:Hide()
    banner.hstShown = false
    self.banner = banner
    return banner
end

-- Shows or hides the countdown, only when that changes.
local function ShowBanner(banner, shown)
    if banner.hstShown == shown then return end
    banner.hstShown = shown
    banner:SetShown(shown)
end

-- Draws the countdown for the invite that runs out first; text is only written when the second shown changes.
function A:Draw(now)
    local invite = Soonest()
    if not invite then return end
    local banner = self.banner or self:CreateBanner()
    Place(banner)
    local left = invite.deadline and max(0, floor(invite.deadline - now + 0.5))
    if banner.shownLeft ~= (left or false) or banner.shownMap ~= invite.map then
        banner.shownLeft, banner.shownMap = left or false, invite.map
        SetCountdown(banner.text, left, invite.map)
    end
    ShowBanner(banner, true)
end

-- With an invite up the countdown is drawn; with none, the ticker stops and the countdown hides.
function A:Refresh(now)
    if up > 0 then return self:Draw(now or GetTime()) end
    if self.ticker then self.ticker:Cancel(); self.ticker = nil end
    if self.banner then ShowBanner(self.banner, false) end
end

-- Marks an invite as over (Refresh then tidies up).
function A:Drop(index)
    local invite = invites[index]
    if invite and invite.up then invite.up, up = false, up - 1 end
end

local function Tick() A:Tick() end

-- An invite is up for battlefield `index`, `seconds` from running out (nil when the game doesn't say), or its time
-- was given again.
function A:ShowInvite(index, map, seconds)
    local invite, now = invites[index], GetTime()
    if not invite then invite = {}; invites[index] = invite end
    if not invite.up then
        invite.up, invite.deadline, invite.map, up = true, nil, nil, up + 1
        -- Reminders already past (an invite found after a reload) aren't played late.
        local mark = 1
        while seconds and A.REMIND[mark] and seconds <= A.REMIND[mark] do mark = mark + 1 end
        invite.mark, invite.nextAt = mark, now + A.REPEAT
    end
    if seconds then invite.deadline = now + seconds end
    invite.map = Name(map) or invite.map
    if not self.ticker then self.ticker = C_Timer.NewTicker(1, Tick) end
    self:Refresh(now)
end

-- Once a second while an invite is up: an invite that ended unannounced is dropped, reminders come due, and the
-- countdown is drawn.
function A:Tick()
    local now, remind = GetTime(), false
    for index, invite in pairs(invites) do
        if invite.up then
            local left = invite.deadline and floor(invite.deadline - now + 0.5)
            local status = index > 0 and GetBattlefieldStatus(index)
            if index > 0 and not IsSecret(status) and status ~= "confirm" then
                self:Drop(index)
            elseif index == 0 and left < 0 then
                self:Drop(index) -- the sample ran out
            elseif left then
                local mark = invite.mark
                while A.REMIND[mark] and left <= A.REMIND[mark] do mark = mark + 1 end
                if mark ~= invite.mark then invite.mark, remind = mark, true end
            elseif now >= invite.nextAt then
                invite.nextAt, remind = now + A.REPEAT, true
            end
        end
    end
    if remind then Alert("PVP_THROUGH_QUEUE") end
    self:Refresh(now)
end

-- The Test button: a sample invite that runs out in 21 seconds, through both reminders.
function A:Test()
    if not (self:IsEnabled() and self.db.profile.invite) then return end
    self:Drop(0)
    self:ShowInvite(0, "Warsong Gulch", A.REMIND[1] + 1)
end

---------------------------------------------------------------------------
-- Gates. START_TIMER says how many seconds until they open, and comes again if the countdown changes; each call checks
-- the countdown as it is when the call comes, so calls an earlier START_TIMER scheduled do nothing.
---------------------------------------------------------------------------
local function GatesDue() A:CheckGates() end

-- START_TIMER and STOP_TIMER_OF_TYPE come while the gates alerts or the countdown bar is on, and go to each that is.
function A:START_TIMER(kind, seconds, total)
    local p = self.db.profile
    if p.countdown then C:Start(kind, seconds, total); C:FollowGame() end
    if p.gates then self:GatesTimer(kind, seconds) end
end

function A:GatesTimer(kind, seconds)
    if IsSecret(kind) or kind ~= GATES or IsSecret(seconds) or type(seconds) ~= "number" or seconds <= 0 then return end
    self.gatesAt = GetTime() + seconds
    self.warned = seconds <= A.EARLY -- too late for the warning
    if not self.warned then C_Timer.After(seconds - A.EARLY, GatesDue) end
    C_Timer.After(seconds, GatesDue)
end

-- The countdown stopped: as it ran out, that's the gates opening; before, it was called off.
function A:STOP_TIMER_OF_TYPE(kind)
    if self.db.profile.countdown then C:Stop(kind); C:FollowGame() end
    if not self.gatesAt or IsSecret(kind) or kind ~= GATES then return end
    if self.gatesAt - GetTime() <= 2 then self:OpenGates() else self.gatesAt = nil end
end

function A:CheckGates()
    local at = self.gatesAt
    if not at then return end
    local left = at - GetTime()
    if left > A.EARLY + SLACK then return end
    if left > SLACK then
        if self.warned then return end
        self.warned = true
        if self.db.profile.gatesWarning and InBattleground() then Alert("READY_CHECK") end
        return
    end
    self:OpenGates()
end

-- Not if you left the battleground before they opened.
function A:OpenGates()
    self.gatesAt = nil
    if InBattleground() then Alert("RAID_WARNING") end
end

---------------------------------------------------------------------------
-- Countdown bar: a bar for each countdown showing, top down, in the place chosen in Edit Mode.
---------------------------------------------------------------------------
-- Countdowns showing, in the order they started: { kind, endTime, total, bar }.
local timers = {}

function C:IsEnabled() return A:IsEnabled() and A.db.profile.countdown end
function C:GetName() return A:GetName() end -- Edit Mode's right-click opens the tweak's settings

-- Places the bars shown, top down, and runs the OnUpdate only while one shows.
function C:Layout()
    local p, f = A.db.profile, self.frame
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
        local p, now = A.db.profile, GetTime()
        for i = #timers, 1, -1 do
            local timer = timers[i]
            local left = timer.endTime - now
            if left <= 0 then self:Stop(timer.kind) else DrawBar(timer.bar, p, left, now) end
        end
    end
    self.sampleBar = ns.TimerBar(f)
    self.sampleBar:Hide()
end

-- Settings applied to the frame and every bar.
function C:Apply()
    if not self:IsEnabled() then return end
    if not self.frame then self:CreateFrame() end
    local p, f = A.db.profile, self.frame
    f:SetSize(p.width, p.height)
    f:ClearAllPoints()
    f:SetPoint("CENTER", UIParent, "CENTER", p.x, p.y)
    local font, flags = ns.Media("font", p.font), ns.OutlineFlags(p.outline)
    for _, timer in ipairs(self.pool) do Style(timer.bar, p, font, flags) end
    for _, timer in ipairs(timers) do Style(timer.bar, p, font, flags) end
    local sample = self.sampleBar
    Style(sample, p, font, flags)
    sample:SetMinMaxValues(0, 120)
    sample.label:SetText(LABELS[GATES])
    DrawBar(sample, p, 97, 0)
    self:Layout()
    self:UpdateBlizzard()
end

-- Follows the tweak and its setting: on, the bar takes the settings (and countdowns already up as it comes on); off,
-- it's put away and the game's bars come back.
function C:Update()
    if self:IsEnabled() then
        self:Apply()
        if not self.on then
            self.on = true
            self:ReadTimers()
        end
        self:UpdateEditMode()
    elseif self.on then
        self.on = false
        self:ClearTimers()
        self.frame:Hide()
        self:UpdateBlizzard()
        self:UpdateEditMode(false)
    end
end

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
            local bar = ns.TimerBar(self.frame)
            Style(bar, A.db.profile)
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

-- Countdowns the game already shows (when this comes on mid-countdown).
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
    if self:IsEnabled() then self:Start("SAMPLE", C.SAMPLE_SECONDS, 120) end
end

function A:START_PLAYER_COUNTDOWN(_, seconds, total) C:Start(PLAYER, seconds, total); C:FollowGame() end
function A:CANCEL_PLAYER_COUNTDOWN() C:Stop(PLAYER); C:FollowGame() end
function A:PLAYER_ENTERING_WORLD()
    if self.db.profile.countdown then C:Stop(GATES); C:FollowGame() end
    if self.db.profile.autoRelease then self:OnReleaseEvent("PLAYER_ENTERING_WORLD") end
end

-- The game's bars: each countdown's bar is moved into a hidden frame while this replaces it, and back after. Its big
-- final numbers and the logo as the gates open stay.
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

-- The game made its bar for a countdown before this heard of it (it listens first): put it away too.
function C:FollowGame()
    if self.hidingGame then self:HideGameBars(true) end
end

function C:UpdateBlizzard()
    local hide = self:IsEnabled() and A.db.profile.hideBlizzard or false
    if hide == (self.hidingGame or false) then return end
    self.hidingGame = hide
    self:HideGameBars(hide)
end

-- Edit Mode: while it's open the bar shows a sample to drag (see EditMode.lua).
function C:EditFrame() return self.frame end
function C:GetPosition() local p = A.db.profile; return p.x, p.y end
function C:SetPosition(x, y) local p = A.db.profile; p.x, p.y = floor(x + 0.5), floor(y + 0.5) end
function C:EditSize() local p = A.db.profile; return p.width, p.height end
function C:EditPlace(x, y)
    self.frame:ClearAllPoints()
    self.frame:SetPoint("CENTER", UIParent, "CENTER", x, y)
end
function C:ApplyEditMode() self:Apply() end

ns.EditMode.Add(C)

---------------------------------------------------------------------------
-- Result line: "Victory in Arathi Basin (18:42)", then what the match earned ("+214 Honor"), each after a middle dot.
---------------------------------------------------------------------------
-- Your team in the match as the game numbers the winner: 0 Horde, 1 Alliance.
local function MyTeam()
    local team = GetBattlefieldArenaFaction and GetBattlefieldArenaFaction()
    if not IsSecret(team) and (team == 0 or team == 1) then return team end
    local faction = UnitFactionGroup("player")
    if IsSecret(faction) then return nil end
    return faction == "Horde" and 0 or faction == "Alliance" and 1 or nil
end

-- Victory, Defeat or Draw, as the game's results window tells them apart; nil when it can't be told.
local function Outcome(winner)
    local team = MyTeam()
    if IsSecret(winner) or type(winner) ~= "number" or not team then return nil end
    if winner == team then return "Victory" end
    if winner == (team + 1) % 2 then return "Defeat" end
    return "Draw"
end

local function InstanceName() return Name((GetInstanceInfo())) end

-- What the match earned, as "+214 Honor", added to `parts` (WoW Forever).
local function Rewards(parts)
    local conquest = Constants and Constants.CurrencyConsts and Constants.CurrencyConsts.CONQUEST_CURRENCY_ID
    for _, reward in ipairs(C_PvP.GetPostMatchCurrencyRewards() or {}) do
        local id, amount = reward.currencyType, reward.quantityChanged
        if not IsSecret(id) and not IsSecret(amount) and type(amount) == "number" then
            -- Conquest is counted in hundredths, as the game's results window shows it.
            if id == conquest then amount = amount / 100 end
            amount = floor(amount)
            local info = amount ~= 0 and C_CurrencyInfo.GetCurrencyInfo(id)
            local name = info and Name(info.name)
            if name then parts[#parts + 1] = (amount > 0 and "+" or "") .. amount .. " " .. name end
        end
    end
end

function A:PrintResult(outcome, map, seconds, rewards)
    local line = outcome or "Match over"
    if map then line = line .. " in " .. map end
    if seconds then line = line .. " (" .. ns.Clock(floor(seconds + 0.5)) .. ")" end
    for _, reward in ipairs(rewards or {}) do line = line .. DOT .. reward end
    HST:Print(line)
end

-- The match waiting for its rewards before its line: outcome, map, seconds, due (when to say it) and by (the latest).
local result = {}
local function ResultDue() A:CheckResult() end

function A:PVP_MATCH_COMPLETE(winner, duration)
    local now = GetTime()
    if IsSecret(duration) or type(duration) ~= "number" or duration <= 0 then
        duration = C_PvP.GetActiveMatchDuration and C_PvP.GetActiveMatchDuration()
        if IsSecret(duration) or type(duration) ~= "number" or duration <= 0 then duration = nil end
    end
    result.outcome, result.map, result.seconds = Outcome(winner), InstanceName(), duration
    result.due, result.by = now + A.RESULT_WAIT, now + A.RESULT_LONGEST
    Register(self.events, "POST_MATCH_CURRENCY_REWARD_UPDATE")
    C_Timer.After(A.RESULT_WAIT, ResultDue)
end

-- Each reward that arrives puts the line off a little, for any that follow.
function A:POST_MATCH_CURRENCY_REWARD_UPDATE()
    if not result.due then return end
    local now = GetTime()
    local due = min(max(result.due, now + A.RESULT_SETTLE), result.by)
    if due <= result.due then return end
    result.due = due
    C_Timer.After(due - now, ResultDue)
end

function A:CheckResult()
    if not result.due or GetTime() < result.due - SLACK then return end
    result.due = nil
    self.events:UnregisterEvent("POST_MATCH_CURRENCY_REWARD_UPDATE")
    local rewards = {}
    Rewards(rewards)
    self:PrintResult(result.outcome, result.map, result.seconds, rewards)
end

-- Classic Era: a battleground's status names the winner once it's over. The line is said once for a match seen under
-- way, so a reload after it ended doesn't say it again.
function A:EraStatus(map)
    local winner = GetBattlefieldWinner and GetBattlefieldWinner()
    if IsSecret(winner) then return end
    if winner == nil then self.underway = true; return end
    if not self.underway then return end
    self.underway = false
    local ms = GetBattlefieldInstanceRunTime and GetBattlefieldInstanceRunTime()
    local seconds = not IsSecret(ms) and type(ms) == "number" and ms > 0 and ms / 1000 or nil
    self:PrintResult(Outcome(winner), Name(map) or InstanceName(), seconds)
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
-- What battlefield `index` is doing: an invite up, a match under way (for Classic Era's result line), or neither.
function A:Status(index)
    local status, map = GetBattlefieldStatus(index)
    if IsSecret(status) then return end
    local p = self.db.profile
    if status == "confirm" and p.invite then
        self:ShowInvite(index, map, PortSeconds(index))
    elseif invites[index] and invites[index].up then
        self:Drop(index)
        self:Refresh()
    end
    if status == "active" and p.result and not MATCH_RESULTS then self:EraStatus(map) end
end

function A:UPDATE_BATTLEFIELD_STATUS(index)
    if IsSecret(index) or type(index) ~= "number" then return end
    self:Status(index)
end

-- Invites already up and a match already under way, when turned on or after a reload.
function A:Scan()
    local count = GetMaxBattlefieldID and GetBattlefieldStatus and GetMaxBattlefieldID()
    if IsSecret(count) or type(count) ~= "number" then return end
    for index = 1, count do self:Status(index) end
end

---------------------------------------------------------------------------
-- Auto Release in Battlegrounds
---------------------------------------------------------------------------
A.ALTERAC_VALLEY = 30
A.RETRY, A.CONFIRM, A.TRIES = 0.25, 1, 8

local function CanSelfResurrect()
    for _, option in ipairs(C_DeathInfo.GetSelfResurrectOptions() or {}) do
        if option.canUse then return true end
    end
    return false
end

local function ResurrectionOffered()
    return ResurrectGetOfferer and ResurrectGetOfferer() ~= nil or false
end

local function ReleaseHeld()
    if IsFalling and IsFalling() and not (IsOutOfBounds and IsOutOfBounds()) then return true end
    if C_InstanceEncounter and C_InstanceEncounter.IsEncounterSuppressingRelease
        and C_InstanceEncounter.IsEncounterSuppressingRelease() then return true end
    return HasNoReleaseAura ~= nil and HasNoReleaseAura() == true
end

function A:ShouldRelease()
    local _, kind = IsInInstance()
    if kind ~= "pvp" or CanSelfResurrect() then return false end
    return not (self.db.profile.skipAlterac and select(8, GetInstanceInfo()) == self.ALTERAC_VALLEY)
end

local function ReleaseDue()
    A.releaseWaiting = A.releaseWaiting - 1
    if A.releaseWaiting == 0 then A:Release() end
end

function A:WaitRelease(seconds)
    self.releaseWaiting = (self.releaseWaiting or 0) + 1
    C_Timer.After(seconds, ReleaseDue)
end

function A:Release()
    if not self.releaseDead or not (self:IsEnabled() and self.db.profile.autoRelease) or IsShiftKeyDown()
        or UnitIsGhost("player") or not self:ShouldRelease() or ResurrectionOffered() then return end
    if ReleaseHeld() then return self:WaitRelease(self.RETRY) end
    if self.releaseTries >= self.TRIES then return end
    self.releaseTries = self.releaseTries + 1
    if UnitIsDead("player") then RepopMe() end
    self:WaitRelease(self.CONFIRM)
end

function A:OnReleaseEvent(event)
    local dead = event == "PLAYER_DEAD"
        or event == "PLAYER_ENTERING_WORLD" and UnitIsDead("player") and not UnitIsGhost("player")
    self.releaseDead, self.releaseTries = dead and self:ShouldRelease(), 0
    if self.releaseDead then self:WaitRelease(self.db.profile.releaseDelay) end
end

function A:PLAYER_DEAD() self:OnReleaseEvent("PLAYER_DEAD") end
function A:PLAYER_ALIVE() self:OnReleaseEvent("PLAYER_ALIVE") end
function A:PLAYER_UNGHOST() self:OnReleaseEvent("PLAYER_UNGHOST") end

-- Listens for what the settings that are on need, while the tweak is on, and ends what's under way for those that
-- aren't. Turned off, nothing is listened to and nothing runs; never turned on, nothing is made.
function A:Apply()
    if not (self.events or self:IsEnabled()) then return end
    local f = self.events
    if f then
        f:UnregisterAllEvents()
    else
        f = CreateFrame("Frame")
        self.events = f
        f:SetScript("OnEvent", function(_, event, ...) self[event](self, ...) end)
    end
    local on, p = self:IsEnabled(), self.db.profile
    local invite, gates, results, countdown, release = on and p.invite, on and p.gates, on and p.result,
        on and p.countdown, on and p.autoRelease
    if invite or results and not MATCH_RESULTS then Register(f, "UPDATE_BATTLEFIELD_STATUS") end
    if gates or countdown then
        Register(f, "START_TIMER")
        Register(f, "STOP_TIMER_OF_TYPE")
    end
    if countdown then
        Register(f, "START_PLAYER_COUNTDOWN")
        Register(f, "CANCEL_PLAYER_COUNTDOWN")
    end
    if countdown or release then
        Register(f, "PLAYER_ENTERING_WORLD")
    end
    if release then
        Register(f, "PLAYER_DEAD")
        Register(f, "PLAYER_ALIVE")
        Register(f, "PLAYER_UNGHOST")
    else
        self.releaseDead = false
    end
    if results and MATCH_RESULTS then
        Register(f, "PVP_MATCH_COMPLETE")
        if result.due then Register(f, "POST_MATCH_CURRENCY_REWARD_UPDATE") end
    end
    if not invite then
        for index in pairs(invites) do self:Drop(index) end
        self:Refresh()
    end
    if not gates then self.gatesAt = nil end
    if not results then result.due, self.underway = nil, false end
    C:Update()
    if on then self:Scan() end
end

function A:OnEnable() self:Apply() end
function A:OnDisable() self:Apply() end

-- Better Battleground Countdown, taken in as the countdown bar: its on/off becomes the "Countdown bar" setting and
-- every setting carries over, per profile. Turned on alone, this tweak comes on with its alerts off.
ns.Retire("BattlegroundCountdown", {
    into = "BattlegroundAlerts",
    defaults = BAR,
    enabledByDefault = false,
    adopt = function(read, write, wasOn, _, hostWasOn)
        for key, default in pairs(BAR) do
            local value = read(key)
            if value ~= default then write[key] = type(value) == "table" and { unpack(value) } or value end
        end
        if wasOn then write.countdown = true end
        if wasOn and not hostWasOn then write.invite, write.gates, write.result = false, false, false end
    end,
})

-- Auto Release in Battlegrounds, folded in.
ns.Retire("AutoReleasePvP", {
    into = "BattlegroundAlerts",
    defaults = { delay = 0, skipAlterac = false },
    enabledByDefault = false,
    adopt = function(read, write, wasOn, _, hostWasOn)
        if wasOn then write.autoRelease = true end
        local delay = read("delay")
        if delay ~= 0 then write.releaseDelay = delay end
        if read("skipAlterac") then write.skipAlterac = true end
        if wasOn and not hostWasOn then write.invite, write.gates, write.result = false, false, false end
    end,
})
