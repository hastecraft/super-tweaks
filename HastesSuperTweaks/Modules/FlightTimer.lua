-- Flight Timer: learns taxi flight durations automatically across all characters, shows a movable countdown bar
-- while flying, and alerts you (taskbar flash + chime) a few seconds before landing so you can alt-tab safely.
-- Zero idle cost: OnUpdate runs only while UnitOnTaxi("player") is true.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local W = ns.Widgets

local M = HST:NewFeature("FlightTimer", {
    name = "Flight Timer", category = "leveling", order = 7, command = "flight", enabledByDefault = false,
    summary = "Counts down your flight and flashes the taskbar before you land.",
    examples = { "warnSeconds", "flashTaskbar", "playSound" },
    description = "Shows a bar counting down to the end of your flight, timed from the flights any of your characters "
        .. "took before. Flashes the taskbar and plays a sound just before you land.",
})
ns.FlightTimer = M

local floor, max, min = math.floor, math.max, math.min
local format = string.format

ns.Configure(M, {
    warnSeconds = 5,
    flashTaskbar = true,
    playSound = true,
    width = 240,
    x = false,
    y = false,
}, function(m)
    local function apply() m:Apply() end
    local profile, option = ns.OptionsFor(m, apply)
    return { name = m.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            alert = ns.Section("Landing alert", 1, {
                warnSeconds = option("range", "warnSeconds", "Landing alert (sec)", 1,
                    { min = 1, max = 20, step = 1, desc = "How many seconds before you land the alert goes off." }),
                flashTaskbar = option("toggle", "flashTaskbar", "Flash taskbar", 2,
                    { desc = "Flashes the taskbar just before you land." }),
                playSound = option("toggle", "playSound", "Play landing chime", 3),
                width = option("range", "width", "Bar width", 4, { min = 160, max = 380, step = 10 }),
                test = { type = "execute", name = "Show test bar", order = 5,
                    desc = "Shows the bar for a short pretend flight, so you can drag it where you want it.",
                    func = function() m:StartTest() end },
                reset = ns.ResetPositionOption(6, function()
                    local p = profile()
                    p.x, p.y = false, false
                    apply()
                end),
            }),
        } },
    } }
end, "Apply")
M.defaults.global = { times = {} }

---------------------------------------------------------------------------
-- A boxed bar's progress fill: the bar's own shape, a unit inside its rim, in a frame that clips it at the progress.
-- Only that frame's width changes as the bar fills, so a round theme keeps its corners and nothing is drawn again per
-- frame. fill:SetWidth(width) sets the progress, fill.box:SetFill(color) its color.
---------------------------------------------------------------------------
local FILL_ROUND = { radius = W.BOX_RADIUS - 1, x = 1, top = 1, bottom = 1 }
local FILL_SQUARE = { x = 1, top = 1, bottom = 1 }
local function ProgressFill(bar, color)
    local fill = CreateFrame("Frame", nil, bar)
    fill:SetPoint("TOPLEFT")
    fill:SetPoint("BOTTOMLEFT")
    fill:SetWidth(1)
    if fill.SetClipsChildren then fill:SetClipsChildren(true) end
    local shape = CreateFrame("Frame", nil, fill)
    shape:SetAllPoints(bar)
    fill.box = W.Box(shape, color, nil, FILL_ROUND, FILL_SQUARE)
    return fill
end

---------------------------------------------------------------------------
-- Settings preview
---------------------------------------------------------------------------
function M.info.preview(frame)
    local v = frame.hstFlight
    if not v then
        v = {}
        frame.hstFlight = v
        local panel = W.Panel(frame, 204, 62)
        local dest = W.Text(panel, "GameFontHighlightSmall", W.C.title)
        dest:SetPoint("TOPLEFT", 10, -8)
        dest:SetText("Ironforge -> Gadgetzan")
        local track = CreateFrame("Frame", nil, panel)
        track:SetPoint("TOPLEFT", 10, -28)
        track:SetSize(184, 14)
        W.Box(track, W.C.field, W.C.line)
        local fill = ProgressFill(track, W.C.accent)
        fill:SetWidth(90)
        local eta = W.Text(panel, "GameFontHighlightSmall", W.C.muted, "RIGHT")
        eta:SetPoint("BOTTOMRIGHT", -10, 4)
        eta:SetText("Landing alert in 5s")
        v.fill, v.eta = fill, eta
        W.Column(frame, { panel })
    end
    W.Loop(frame, 4.0, function(t)
        local frac = min(1, t / 3.2)
        v.fill:SetWidth(max(2, floor(184 * frac)))
        local rem = max(0, floor((1 - frac) * 20))
        -- The line only changes once a second: building it every frame would make a string per frame for as long
        -- as the settings page is open.
        if v.rem ~= rem then
            v.rem = rem
            v.eta:SetText(rem <= 5 and ("Landing soon! (" .. rem .. "s)") or ("ETA 0:" .. format("%02d", rem)))
        end
    end)
end

---------------------------------------------------------------------------
-- Helpers & state
---------------------------------------------------------------------------
-- Seconds as a clock, rounded to the nearest second.
local function FormatTime(sec) return ns.Clock(max(0, floor(sec + 0.5))) end

local function ShortNode(name)
    if not name then return "" end
    return (name:match("^([^,]+)") or name)
end

local pendingOrigin, pendingDest, pendingAt
local active = nil -- { origin, dest, key, startedAt, duration, alerted, isTest }
local barFrame, hookedTaxi

local function FireLandingAlert()
    local p = M.db.profile
    if p.flashTaskbar then FlashClientIcon() end
    if p.playSound and PlaySound then
        local kit = SOUNDKIT and (SOUNDKIT.READY_CHECK or SOUNDKIT.RAID_WARNING)
        if kit then PlaySound(kit, "Master") end
    end
end

local function BuildBar()
    if barFrame then return barFrame end
    local f = CreateFrame("Frame", "HST_FlightTimerBar", UIParent)
    f:SetSize(M.db.profile.width or 240, 34)
    f:SetPoint("TOP", UIParent, "TOP", 0, -140)
    f:SetFrameStrata("MEDIUM")
    f:SetMovable(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        self:SetUserPlaced(false)
        local cx, cy = self:GetCenter()
        local ux, uy = UIParent:GetCenter()
        if cx and cy and ux and uy then
            M.db.profile.x = cx - ux
            M.db.profile.y = cy - uy
        end
    end)
    -- The bar is a box, so it's round-cornered in a round theme and follows a theme change by itself.
    W.Box(f, W.C.window, W.C.border)

    local fill = ProgressFill(f, W.C.accent)
    fill:SetAlpha(0.32)
    f.fill = fill

    -- The texts are drawn over the fill, which is a frame of its own.
    local texts = CreateFrame("Frame", nil, f)
    texts:SetAllPoints()
    texts:SetFrameLevel(fill:GetFrameLevel() + 2)

    f.dest = W.Text(texts, "GameFontHighlightSmall", W.C.bright)
    f.dest:SetPoint("LEFT", 10, 0)
    f.dest:SetPoint("RIGHT", -62, 0)
    f.dest:SetWordWrap(false)

    f.eta = W.Text(texts, "GameFontHighlightSmall", W.C.title, "RIGHT")
    f.eta:SetPoint("RIGHT", -10, 0)
    f.eta:SetWidth(54)

    f:Hide()
    barFrame = f
    return f
end

function M:Apply()
    if not barFrame then return end
    local p = self.db.profile
    barFrame:SetWidth(p.width or 240)
    if p.x and p.y then
        barFrame:ClearAllPoints()
        barFrame:SetPoint("CENTER", UIParent, "CENTER", p.x, p.y)
    else
        barFrame:ClearAllPoints()
        barFrame:SetPoint("TOP", UIParent, "TOP", 0, -140)
    end
end

local function StopFlight(save)
    if not active then return end
    local f = active
    active = nil
    if save and not f.isTest and f.key then
        local elapsed = GetTime() - f.startedAt
        if elapsed >= 5 and elapsed <= 1800 then
            local times = M.db.global.times
            local old = times[f.key]
            times[f.key] = old and floor(old * 0.5 + elapsed * 0.5 + 0.5) or floor(elapsed + 0.5)
        end
    end
    if barFrame then
        barFrame:SetScript("OnUpdate", nil)
        barFrame:Hide()
    end
end

-- Ten times a second is smooth enough for a bar that crosses its width over minutes; landing ends the flight through
-- PLAYER_CONTROL_GAINED, so nothing here asks whether you're still on the taxi.
local TICK = 0.1
local function OnUpdate(self, delta)
    if not active then
        self:SetScript("OnUpdate", nil)
        self:Hide()
        return
    end
    self.wait = (self.wait or 0) - (delta or TICK)
    if self.wait > 0 then return end
    self.wait = TICK
    local elapsed = GetTime() - active.startedAt
    -- The fill's frame runs from the bar's left edge to its right: the shape inside keeps clear of the rim.
    local w = self:GetWidth() or 240
    if active.duration and active.duration > 0 then
        local rem = max(0, active.duration - elapsed)
        local frac = min(1, elapsed / active.duration)
        local pw = max(1, floor(w * frac))
        if active.lastW ~= pw then
            active.lastW = pw
            self.fill:SetWidth(pw)
        end
        local sec = floor(rem + 0.5)
        if active.lastSec ~= sec then
            active.lastSec = sec
            self.eta:SetText(FormatTime(sec))
        end
        if not active.alerted and rem <= (M.db.profile.warnSeconds or 5) then
            active.alerted = true
            self.fill.box:SetFill(W.C.warning)
            self.fill:SetAlpha(0.48)
            FireLandingAlert()
        end
        if active.isTest and rem <= 0 then StopFlight(false) end
    else
        -- Learning route duration
        local pw = max(1, floor(w * ((elapsed % 4) / 4)))
        if active.lastW ~= pw then
            active.lastW = pw
            self.fill:SetWidth(pw)
        end
        local sec = floor(elapsed)
        if active.lastSec ~= sec then
            active.lastSec = sec
            self.eta:SetText(FormatTime(sec))
        end
    end
end

function M:StartFlight(origin, dest, durationOverride, isTest)
    local key = (origin and dest) and (origin .. " -> " .. dest) or nil
    local dur = durationOverride or (key and self.db.global.times[key]) or nil
    active = {
        origin = origin or "Flight",
        dest = dest or "Destination",
        key = key,
        startedAt = GetTime(),
        duration = dur,
        alerted = false,
        isTest = isTest or false,
    }
    local f = BuildBar()
    self:Apply()
    f.fill.box:SetFill(W.C.accent)
    f.fill:SetAlpha(0.32)
    f.dest:SetText(ShortNode(active.dest) .. (dur and "" or " (learning)"))
    f.eta:SetText(dur and FormatTime(dur) or "0:00")
    f:Show()
    f.wait = 0
    f:SetScript("OnUpdate", OnUpdate)
end

function M:StartTest()
    local warn = self.db.profile.warnSeconds or 5
    self:StartFlight("Stormwind", "Ironforge (test, drag to move)", warn + 4, true)
end

local function OnTakeTaxiNode(index)
    if not M:IsEnabled() or not (TaxiNodeName and NumTaxiNodes and TaxiNodeGetType) then return end
    local dest = TaxiNodeName(index)
    local origin
    for i = 1, (NumTaxiNodes() or 0) do
        if TaxiNodeGetType(i) == "CURRENT" then
            origin = TaxiNodeName(i)
            break
        end
    end
    pendingOrigin = origin
    pendingDest = dest
    pendingAt = GetTime()
end

function M:OnCommand(msg)
    local cmd = ns.Trim(msg or ""):lower()
    if cmd == "settings" or cmd == "config" or not self:IsEnabled() then
        return HST:OpenSettings("FlightTimer")
    elseif cmd == "stop" then
        StopFlight(false)
    else
        self:StartTest()
    end
end

HST.commands.flight = function(rest) M:OnCommand(rest) end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
-- Losing control is also a stun, a fear or mind control, which happen all through a fight: the wait is one function,
-- made once, so none of them makes garbage.
local function TaxiStarted()
    if M:IsEnabled() and UnitOnTaxi("player") and not (active and not active.isTest) then
        local fresh = pendingAt and (GetTime() - pendingAt) <= 5
        M:StartFlight(fresh and pendingOrigin or nil, fresh and pendingDest or nil)
        pendingOrigin, pendingDest, pendingAt = nil, nil, nil
    end
end

ns.Listen(M, { "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED", "PLAYER_ENTERING_WORLD" }, function(self, event)
    if event == "PLAYER_CONTROL_LOST" then
        -- Wait one frame so UnitOnTaxi("player") is updated by the client.
        C_Timer.After(0.15, TaxiStarted)
    elseif event == "PLAYER_CONTROL_GAINED" or event == "PLAYER_ENTERING_WORLD" then
        if active and not active.isTest and not UnitOnTaxi("player") then
            StopFlight(true)
        end
    end
end)

function M:OnListen()
    if not hookedTaxi and TakeTaxiNode then
        hookedTaxi = true
        hooksecurefunc("TakeTaxiNode", OnTakeTaxiNode)
    end
end

function M:OnUnlisten()
    StopFlight(false)
end

