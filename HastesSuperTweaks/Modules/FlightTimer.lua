-- Flight Timer: learns taxi flight durations automatically across all characters, shows the flight as a route ribbon
-- (where you left, every stop on the way, where you're going, a traveller gliding between them and a countdown to the
-- landing), gets you off at the next stop, and alerts you (taskbar flash + chime) a few seconds before landing so you
-- can alt-tab safely.
-- Zero idle cost: nothing is made until the first flight, and nothing runs between flights. While flying, the motion is
-- the game's own animations; Lua runs once a second, for the countdown and the next second's slide.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local W = ns.Widgets
local C = W.C

local M = HST:NewFeature("FlightTimer", {
    name = "Flight Timer", category = "leveling", order = 7, command = "flight", enabledByDefault = false,
    summary = "Shows your flight's stops and time left, and flashes the taskbar before you land.",
    examples = { "warnSeconds", "flashTaskbar", "playSound" },
    description = "Shows your flight as a route with every stop on the way, counting down to the landing. A route you "
        .. "haven't flown yet is estimated from its length; after that it's timed from the flights any of your "
        .. "characters took. A button gets you off at the next stop, and the taskbar flashes and a sound plays just "
        .. "before you land.",
})
ns.FlightTimer = M

local floor, ceil, max, min, abs = math.floor, math.ceil, math.max, math.min, math.abs
local IsSecret = ns.IsSecret

ns.Configure(M, {
    warnSeconds = 5,
    flashTaskbar = true,
    playSound = true,
    width = 240,
    scale = 1,
    showEta = true,
    showRoute = true,
    showStops = true,
    showGetOff = true,
    x = false,
    y = false,
}, function(m)
    local function apply() m:Apply() end
    local profile, option = ns.OptionsFor(m, apply)
    return { name = m.info.name, type = "group", args = {
        general = { type = "group", name = "General", order = 1, args = {
            timer = ns.Section("Timer", 1, {
                showEta = option("toggle", "showEta", "Show landing time", 1,
                    { desc = "Shows the time of day you'll land at, beside the countdown. It says \"about\" until "
                        .. "you've flown that route once." }),
                showRoute = option("toggle", "showRoute", "Show route names", 2,
                    { desc = "Names where you flew from and where you're going under the route. Off, the timer is "
                        .. "shorter." }),
                showStops = option("toggle", "showStops", "Show stops", 3,
                    { desc = "Lists every stop on the way, marks them along the route and counts down to the next "
                        .. "one." }),
                showGetOff = option("toggle", "showGetOff", "Show get off button", 4,
                    { desc = "Adds a button that lands you at the next stop on the way, instead of at the end of "
                        .. "the route. A direct flight has none, and says so." }),
                width = option("range", "width", "Width", 5, { min = 180, max = 400, step = 10 }),
                scale = option("range", "scale", "Scale", 6, { min = 0.6, max = 1.6, step = 0.05 }),
                test = { type = "execute", name = "Show test flight", order = 7,
                    desc = "Shows the timer for a short pretend flight, so you can drag it where you want it (or "
                        .. "place it in Edit Mode). /hst flight learn shows a route being learned instead.",
                    func = function() m:StartTest() end },
                reset = ns.ResetPositionOption(8, function()
                    local p = profile()
                    p.x, p.y = false, false
                    apply()
                end),
            }),
            alert = ns.Section("Landing alert", 2, {
                warnSeconds = option("range", "warnSeconds", "Landing alert (sec)", 1,
                    { min = 1, max = 20, step = 1, desc = "How many seconds before you land the alert goes off." }),
                flashTaskbar = option("toggle", "flashTaskbar", "Flash taskbar", 2,
                    { desc = "Flashes the taskbar just before you land." }),
                playSound = option("toggle", "playSound", "Play landing chime", 3),
            }),
        } },
    } }
end, "Apply")
M.defaults.global = { times = {} }

---------------------------------------------------------------------------
-- The route ribbon. One build serves the timer in play and the settings preview:
--
--   4:32                              lands 14:32     the countdown, and when you'll land (or what's being learned)
--   ●━━━━━━━━━━━━━━━━[^]──────────────────────○      the route: where you left, your mount, where you're going
--   Ironforge                          Southshore     the route's names (Show route names)
--   ●  Thelsamar                                      the stops on the way, in order (Show stops): passed ones faded,
--   ○  Menethil Harbor                       1:12     the next one bright with the time to it; each is a dot on the
--   [          Get off at Menethil Harbor          ]  route too. And the button that lands there.
--
-- A stop has a line of its own, so names never meet however many there are or how narrow the card is.
--
-- Everything that moves is the game's own animation, on textures and on frames that hold no text: a glint sweeps the
-- fill, the traveller's halo breathes, and the landing pulses and flares in loops. The traveller and the fill behind
-- it are put exactly where the flight is once a second, and slide on from there at its pace for a little longer than
-- that second, so they never stop between two and never drift: one slide over a whole flight runs far too fast in
-- this client. The text only fades with the card.
---------------------------------------------------------------------------
local GLOW = W.ART .. "CampfireGlow" -- a soft white round glow, tinted here
local PAD, TOP = 14, 10              -- the card's inner margin; the countdown's top
local BIG = 22                       -- the countdown's size
local TRACK_H, TRACK_Y = 4, -47      -- the route's thickness, and its middle from the card's top
local PIP, CUT = 8, 12               -- the route's end dots, and the card-colored discs that set them off the route
local TILE, ICON, HALO = 22, 18, 44  -- the traveller's tile, the mount on it, and its glow
local END = PAD + PIP / 2            -- from each side to an end dot's middle: where the route starts and ends
local NAMES_Y, NAME_GAP = -62, 12
local HEIGHT, HEIGHT_COMPACT = 84, 66
local MIN_WIDTH = 180                -- the countdown and the landing time side by side
local STOP_H, STOP_X = 16, PAD + 16  -- a stop's line, and where its name starts
local STOP_PIP, STOP_CUT = 6, 10     -- a stop's dot, on the route and on its line
local TIME_W = 38                    -- the room for the time to the next stop
local SLIDE = 1.5                    -- seconds a slide lasts: longer than the longest wait between two (Tick)
local GLINT_W, SHIMMER_W = 44, 64
local LANDING = 10                   -- seconds left at which the landing look starts
local ARRIVE_HOLD, ARRIVE_FADE = 1.6, 0.45
local LEAVE_FADE = 0.25

local function Anim(group, kind, duration, smoothing, order)
    local a = group:CreateAnimation(kind)
    a:SetDuration(duration)
    if smoothing then a:SetSmoothing(smoothing) end
    if order then a:SetOrder(order) end
    return a
end

local function Fader(group, from, to, duration, smoothing, order)
    local a = Anim(group, "Alpha", duration, smoothing, order)
    a:SetFromAlpha(from)
    a:SetToAlpha(to)
    return a
end

local function Scaler(group, from, to, duration, smoothing, order)
    local a = Anim(group, "Scale", duration, smoothing, order)
    a:SetScaleFrom(from, from)
    a:SetScaleTo(to, to)
    return a
end

local function Pulse(region, from, to, duration)
    local g = region:CreateAnimationGroup()
    g:SetLooping("BOUNCE")
    Fader(g, from, to, duration, "IN_OUT")
    return g
end

local function Glow(parent, size, color, layer, sublevel)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sublevel)
    t:SetTexture(GLOW)
    t:SetBlendMode("ADD")
    t:SetSize(size, size)
    W.Paint(t, color)
    return t
end

-- The fill fades from faint at the origin to the full accent at the traveller, a comet's tail: a gradient, which
-- W.Paint doesn't draw this way round, so it's painted here and again after a theme or accent change.
local views = {}
local tailFrom, tailTo
local function PaintTail(v)
    local c = C.accent
    if not tailFrom then tailFrom, tailTo = CreateColor(0, 0, 0, 0), CreateColor(0, 0, 0, 0) end
    tailFrom.r, tailFrom.g, tailFrom.b, tailFrom.a = c[1], c[2], c[3], 0.12
    tailTo.r, tailTo.g, tailTo.b, tailTo.a = c[1], c[2], c[3], 1
    v.fill:SetGradient("HORIZONTAL", tailFrom, tailTo)
end
W.OnTheme(function() for i = 1, #views do PaintTail(views[i]) end end)

-- The traveller and the fill at x along the route, standing still.
local function PlaceMark(v, x)
    v.mark:ClearAllPoints()
    v.mark:SetPoint("CENTER", v.rail, "LEFT", x, 0)
end
local function PlaceFill(v, x)
    v.rider:ClearAllPoints()
    v.rider:SetPoint("RIGHT", v.clip, "LEFT", x, 0)
end
local function Place(v, frac)
    local x = frac * v.trackW
    PlaceMark(v, x)
    PlaceFill(v, x)
end

-- The traveller and the fill at frac of the route, moving on at `speed` of it a second. A slide ends at the route's end
-- at the latest; one that isn't followed in time stays where it ended.
local function Slide(v, frac, speed)
    v.markGlide:Stop()
    v.fillGlide:Stop()
    if frac < 0 then frac = 0 end
    if frac >= 1 or speed <= 0 then return Place(v, min(frac, 1)) end
    local duration = min(SLIDE, (1 - frac) / speed)
    local dx = duration * speed * v.trackW
    local x = frac * v.trackW
    v.mark:SetPoint("CENTER", v.rail, "LEFT", x, 0)
    v.rider:SetPoint("RIGHT", v.clip, "LEFT", x, 0)
    v.slideTo = x + dx
    if v.slideBy ~= dx or v.slideFor ~= duration then
        v.slideBy, v.slideFor = dx, duration
        v.markMove:SetOffset(dx, 0)
        v.markMove:SetDuration(duration)
        v.fillMove:SetOffset(dx, 0)
        v.fillMove:SetDuration(duration)
    end
    v.markGlide:Play()
    v.fillGlide:Play()
end

-- The glides, the glint and the learning shimmer stopped.
local function StopMotion(v)
    v.markGlide:Stop()
    v.fillGlide:Stop()
    v.glint.sweep:Stop()
    v.glint:Hide()
    v.shimmer.sweep:Stop()
    v.shimmer:Hide()
end

-- The last seconds: the countdown in the accent, the card's rim and the destination breathing.
local function Landing(v, on)
    if v.isLanding == on then return end
    v.isLanding = on
    W.Paint(v.count, on and C.accent or C.bright)
    v.rim:SetShown(on)
    v.beacon:SetShown(on)
    if on then
        v.rim.pulse:Play()
        v.beacon.pulse:Play()
    else
        v.rim.pulse:Stop()
        v.beacon.pulse:Stop()
    end
end

-- Every loop stopped, so nothing animates while the card is hidden or standing as a sample.
local function Calm(v)
    StopMotion(v)
    Landing(v, false)
    v.halo.pulse:Stop()
    v.burst.pop:Stop()
    v.burst:Hide()
    v.enter:Stop()
    v.rail.draw:Stop()
    v.destPin.pop:Stop()
end

local function Build(v)
    views[#views + 1] = v
    local base = v:GetFrameLevel()
    v.box = W.Box(v, C.window, C.border)

    -- The route under everything, drawn in from the origin as the card arrives (a frame of textures, scaled).
    local rail = CreateFrame("Frame", nil, v)
    rail:SetFrameLevel(base + 1)
    rail:SetHeight(TRACK_H)
    rail:SetPoint("LEFT", v, "TOPLEFT", END, TRACK_Y)
    rail:SetPoint("RIGHT", v, "TOPRIGHT", -END, TRACK_Y)
    W.Box(rail, C.trackOff, nil, { pill = true })
    rail.draw = rail:CreateAnimationGroup()
    local draw = Scaler(rail.draw, 0.02, 1, 0.5, "OUT")
    draw:SetScaleFrom(0.02, 1) -- across only
    draw:SetScaleTo(1, 1)
    draw:SetOrigin("LEFT", 0, 0)
    v.rail = rail

    -- The fill: as long as the route, its right end at the traveller, in a frame the route's size that clips it, so
    -- sliding it right reveals it from the origin. A glint sweeps along it to the traveller.
    local clip = CreateFrame("Frame", nil, v)
    clip:SetFrameLevel(base + 2)
    clip:SetAllPoints(rail)
    clip:SetClipsChildren(true)
    v.clip = clip
    local rider = CreateFrame("Frame", nil, clip)
    rider:SetHeight(TRACK_H)
    v.rider = rider
    local fill = rider:CreateTexture(nil, "ARTWORK")
    fill:SetAllPoints()
    fill:SetColorTexture(1, 1, 1, 1)
    v.fill = fill
    PaintTail(v)
    local glint = Glow(rider, GLINT_W, C.bright, "OVERLAY")
    glint:SetHeight(10)
    glint:SetPoint("CENTER", rider, "LEFT", -GLINT_W / 2, 0)
    glint:SetAlpha(0) -- seen only while its fades run, not while it waits at the traveller between sweeps
    glint:Hide()
    glint.sweep = glint:CreateAnimationGroup()
    glint.sweep:SetLooping("REPEAT")
    v.glintMove = Anim(glint.sweep, "Translation", 1.9, "IN_OUT")
    v.glintMove:SetEndDelay(1.1)
    Fader(glint.sweep, 0, 0.7, 0.35, "OUT")
    local out = Fader(glint.sweep, 0.7, 0, 0.35, "IN")
    out:SetStartDelay(1.55)
    v.glint = glint
    v.fillGlide = rider:CreateAnimationGroup()
    v.fillMove = Anim(v.fillGlide, "Translation", 1)
    v.fillGlide:SetScript("OnFinished", function() PlaceFill(v, v.slideTo) end)

    -- Learning a route: no fill, a shimmer running the route over and over instead.
    local shimmer = Glow(clip, SHIMMER_W, C.accent, "OVERLAY")
    shimmer:SetHeight(10)
    shimmer:SetPoint("CENTER", clip, "LEFT", -SHIMMER_W / 2, 0)
    shimmer:Hide()
    shimmer.sweep = shimmer:CreateAnimationGroup()
    shimmer.sweep:SetLooping("REPEAT")
    v.shimmerMove = Anim(shimmer.sweep, "Translation", 1.6, "IN_OUT")
    v.shimmerMove:SetEndDelay(0.25)
    v.shimmer = shimmer

    -- The ends: where you left, a dot in the accent; where you're going, a ring, filled when you land. The beacon
    -- breathes over it in the last seconds and the burst flares from it on landing.
    local ends = CreateFrame("Frame", nil, v)
    ends:SetFrameLevel(base + 3)
    ends:SetAllPoints(rail)
    v.ends = ends
    W.Dot(ends, CUT, C.window, nil, "ARTWORK", 0):SetPoint("CENTER", rail, "LEFT")
    W.Dot(ends, PIP, C.accent, nil, "ARTWORK", 1):SetPoint("CENTER", rail, "LEFT")
    local beacon = Glow(ends, 30, C.accent, "BACKGROUND")
    beacon:SetPoint("CENTER", rail, "RIGHT")
    beacon:Hide()
    beacon.pulse = Pulse(beacon, 0.15, 1, 0.45)
    v.beacon = beacon
    local burst = Glow(ends, 28, C.accent, "OVERLAY")
    burst:SetPoint("CENTER", rail, "RIGHT")
    burst:Hide()
    burst.pop = burst:CreateAnimationGroup()
    Scaler(burst.pop, 0.4, 2.4, 0.7, "OUT")
    Fader(burst.pop, 0.95, 0, 0.7, "IN")
    burst.pop:SetScript("OnFinished", function() burst:Hide() end)
    v.burst = burst
    local destPin = CreateFrame("Frame", nil, ends)
    destPin:SetFrameLevel(base + 4)
    destPin:SetSize(CUT, CUT)
    destPin:SetPoint("CENTER", rail, "RIGHT")
    W.Dot(destPin, CUT, C.window, nil, "ARTWORK", 0):SetPoint("CENTER")
    W.Ring(destPin, PIP, C.line, "ARTWORK", 1):SetPoint("CENTER")
    v.landed = W.Dot(destPin, PIP, C.accent, nil, "ARTWORK", 2)
    v.landed:SetPoint("CENTER")
    v.landed:Hide()
    -- It pops in once the route has drawn most of the way to it.
    destPin.pop = destPin:CreateAnimationGroup()
    Fader(destPin.pop, 0, 0, 0.32, nil, 1)
    Scaler(destPin.pop, 0.2, 1, 0.28, "OUT", 2)
    Fader(destPin.pop, 0, 1, 0.2, "OUT", 2)
    v.destPin = destPin

    -- The traveller: your faction's flying mount on an accent tile, in a glow. The mount fits inside the tile's round
    -- corners, so it needs no mask. A client without the icon gets a bright dot.
    local mark = CreateFrame("Frame", nil, v)
    mark:SetFrameLevel(base + 5)
    mark:SetSize(HALO, HALO)
    local halo = Glow(mark, HALO, C.accent, "BACKGROUND")
    halo:SetPoint("CENTER")
    halo:SetAlpha(0.6)
    halo.pulse = Pulse(halo, 0.4, 0.85, 1.1)
    v.halo = halo
    local tile = CreateFrame("Frame", nil, mark)
    tile:SetFrameLevel(base + 6)
    tile:SetSize(TILE, TILE)
    tile:SetPoint("CENTER")
    W.Box(tile, C.accent, nil, { radius = 5 })
    local mount = "Interface\\Icons\\Ability_Mount_"
        .. (UnitFactionGroup("player") == "Horde" and "Wyvern_01" or "Gryphon_01")
    if GetFileIDFromPath and GetFileIDFromPath(mount) then
        local icon = W.Icon(tile, mount, ICON)
        icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        icon:SetPoint("CENTER")
    else
        W.Dot(tile, 8, C.bright):SetPoint("CENTER")
    end
    v.mark = mark
    v.markGlide = mark:CreateAnimationGroup()
    v.markMove = Anim(v.markGlide, "Translation", 1)
    v.markGlide:SetScript("OnFinished", function() PlaceMark(v, v.slideTo) end)

    -- The text, over all of it.
    local texts = CreateFrame("Frame", nil, v)
    texts:SetFrameLevel(base + 7)
    texts:SetAllPoints()
    local count = W.Text(texts, "GameFontHighlightLarge", C.bright)
    local path, _, flags = count:GetFont()
    if path then count:SetFont(path, BIG, flags) end
    count:SetPoint("TOPLEFT", v, "TOPLEFT", PAD, -TOP)
    v.count = count
    local status = W.Text(texts, "GameFontHighlightSmall", C.muted, "RIGHT")
    status:SetPoint("BOTTOMRIGHT", v, "TOPRIGHT", -PAD, -(TOP + BIG) + 1)
    status:SetWordWrap(false)
    v.status = status
    local origin = W.Text(texts, "GameFontHighlightSmall", C.muted)
    origin:SetPoint("TOPLEFT", v, "TOPLEFT", PAD, NAMES_Y)
    origin:SetWordWrap(false)
    v.origin = origin
    local dest = W.Text(texts, "GameFontHighlightSmall", C.text, "RIGHT")
    dest:SetPoint("TOPRIGHT", v, "TOPRIGHT", -PAD, NAMES_Y)
    dest:SetWordWrap(false)
    v.dest = dest

    -- The stops' lines (made as routes need them: StopLine), their dots threaded together, and the time to the next.
    local list = CreateFrame("Frame", nil, v)
    list:SetFrameLevel(base + 7)
    list:SetHeight(1)
    v.list, v.lines, v.listed = list, {}, 0
    v.thread = W.Line(W.Fill(list, C.line, "BACKGROUND"), true)
    v.thread:Hide()
    v.nextIn = W.Text(list, "GameFontHighlightSmall", C.accent, "RIGHT")
    v.nextIn:Hide()

    -- The button takes its own clicks, so pressing it never drags the card.
    local off = W.ActionButton(v, "")
    off:SetFrameLevel(base + 9)
    off:SetPoint("BOTTOMLEFT", v, "BOTTOMLEFT", PAD, PAD - 4)
    off:SetPoint("BOTTOMRIGHT", v, "BOTTOMRIGHT", -PAD, PAD - 4)
    off:Hide()
    v.off = off

    -- The landing's accent rim over the card's own.
    local rim = CreateFrame("Frame", nil, v)
    rim:SetFrameLevel(base + 8)
    rim:SetAllPoints()
    W.Box(rim, nil, C.accent)
    rim:Hide()
    rim.pulse = Pulse(rim, 0.1, 1, 0.6)
    v.rim = rim

    -- Arriving: the card fades in as the route draws in. Leaving: it fades out, then hides with every loop stopped.
    v.enter = v:CreateAnimationGroup()
    Fader(v.enter, 0, 1, 0.22, "OUT")
    v.exit = v:CreateAnimationGroup()
    v.exit:SetToFinalAlpha(true)
    v.exitFade = Fader(v.exit, 1, 0, ARRIVE_FADE, "IN")
    v.exit:SetScript("OnFinished", function()
        Calm(v)
        v:Hide()
    end)
    return v
end

-- Sizes the card: its width, no route names (compact), a line for each of `stops` and the button.
local function Layout(v, width, compact, stops, button)
    width = max(width, MIN_WIDTH)
    local head = compact and HEIGHT_COMPACT or HEIGHT
    local height = head + (stops > 0 and stops * STOP_H + 2 or 0) + (button and W.CONTROL_H + 8 or 0)
    if v.button ~= button then
        v.button = button
        v.off:SetShown(button)
    end
    if v.width == width and v.height == height and v.compact == compact then return end
    v.head, v.height = head, height
    v:SetSize(width, height)
    if v.width == width and v.compact == compact then return end
    v.width, v.compact = width, compact
    v.list:SetPoint("TOPLEFT", v, "TOPLEFT", 0, 6 - head)
    v.list:SetPoint("TOPRIGHT", v, "TOPRIGHT", 0, 6 - head)
    local trackW = width - 2 * END
    v.trackW = trackW
    v.rider:SetWidth(trackW)
    v.glintMove:SetOffset(trackW, 0)
    v.shimmerMove:SetOffset(trackW + SHIMMER_W, 0)
    v.status:SetWidth(width - 2 * PAD - 60) -- clear of the countdown
    v.origin:SetShown(not compact)
    v.dest:SetShown(not compact)
end

-- "Ironforge, Dun Morogh" without its zone.
local function ShortNode(name) return name:match("^([^,]+)") or name end

local function NaturalWidth(fs)
    return fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth() or fs:GetStringWidth()
end

-- The route's names, whole: the origin loses its zone first, then the destination; only names too long even then end
-- in an ellipsis, the destination keeping more of its room.
local function SetRoute(v, origin, dest)
    local room = v.width - 2 * PAD - NAME_GAP
    local o, d = v.origin, v.dest
    o:SetText(origin)
    d:SetText(dest)
    local wo, wd = NaturalWidth(o), NaturalWidth(d)
    if wo + wd > room and ShortNode(origin) ~= origin then
        o:SetText(ShortNode(origin))
        wo = NaturalWidth(o)
    end
    if wo + wd > room and ShortNode(dest) ~= dest then
        d:SetText(ShortNode(dest))
        wd = NaturalWidth(d)
    end
    local half = room / 2
    if wo + wd > room then
        if wo <= half then wd = room - wo
        elseif wd <= half then wo = room - wd
        else wo, wd = room - ceil(room * 0.55), ceil(room * 0.55) end
    end
    o:SetWidth(min(ceil(wo) + 2, room))
    d:SetWidth(min(ceil(wd) + 2, room))
end

-- The countdown's digits, drawn again only when they change.
local function ShowSeconds(v, sec)
    if v.sec == sec then return end
    v.sec = sec
    v.count:SetText(ns.Clock(sec))
end

---------------------------------------------------------------------------
-- Stops. A flight (`a`, in play and for the samples) counts in seconds at its ordinary speed: `full` for the whole
-- route, `duration` to where you'll land (nil: not known), share[i] the part of the route flown at stop i, and
-- names[i + 1] its name. `count` stops lie before the landing, and `next` is the one ahead (past count: none left).
-- With no shares, next is nil: the stops are known, but not where they are.
---------------------------------------------------------------------------
local function StopLine(v, i)
    local line = v.lines[i]
    if line then return line end
    local y = STOP_H / 2 - i * STOP_H
    line = { y = y }
    line.cut = W.Dot(v.list, STOP_CUT, C.window, nil, "ARTWORK", 0)
    line.cut:SetPoint("CENTER", v.list, "TOPLEFT", END, y)
    line.dot = W.Dot(v.list, STOP_PIP, C.line, nil, "ARTWORK", 1)
    line.dot:SetPoint("CENTER", v.list, "TOPLEFT", END, y)
    line.name = W.Text(v.list, "GameFontHighlightSmall", C.muted)
    line.name:SetPoint("LEFT", v.list, "TOPLEFT", STOP_X, y)
    line.name:SetPoint("RIGHT", v.list, "TOPRIGHT", -PAD - TIME_W, y)
    line.name:SetWordWrap(false)
    line.pipCut = W.Dot(v.ends, STOP_CUT, C.window, nil, "ARTWORK", 0)
    line.pip = W.Dot(v.ends, STOP_PIP, C.line, nil, "ARTWORK", 1)
    v.lines[i] = line
    return line
end

-- Passed stops in the accent with a faded name, the next one bright with the time to it, the rest waiting.
local function MarkStops(v, a)
    local at = a.next
    for i = 1, v.listed do
        local line = v.lines[i]
        local passed, ahead = at and i < at, at == i
        local dot = passed and C.accent or ahead and C.bright or C.line
        W.Paint(line.dot, dot)
        W.Paint(line.pip, dot)
        W.Paint(line.name, passed and C.disabled or ahead and C.bright or C.muted)
    end
    v.nextSec = nil
    local shown = at ~= nil and at <= v.listed
    v.nextIn:SetShown(shown)
    if shown then v.nextIn:SetPoint("RIGHT", v.list, "TOPRIGHT", -PAD, v.lines[at].y) end
end

-- Lists the first `listed` stops (all of them, or none with Show stops off) and marks them along the route.
local function SetStops(v, a, listed)
    for i = 1, max(listed, v.listed) do
        local on = i <= listed
        local line = on and StopLine(v, i) or v.lines[i]
        line.cut:SetShown(on); line.dot:SetShown(on); line.name:SetShown(on)
        local placed = on and a.share ~= nil and a.duration ~= nil
        line.pipCut:SetShown(placed); line.pip:SetShown(placed)
        if on then line.name:SetText(ShortNode(a.names[i + 1])) end
        if placed then
            local x = a.share[i] * a.full / a.duration * v.trackW
            line.pipCut:SetPoint("CENTER", v.rail, "LEFT", x, 0)
            line.pip:SetPoint("CENTER", v.rail, "LEFT", x, 0)
        end
    end
    v.listed = listed
    v.thread:SetShown(listed > 1)
    if listed > 1 then
        v.thread:SetPoint("TOP", v.list, "TOPLEFT", END, v.lines[1].y)
        v.thread:SetPoint("BOTTOM", v.list, "TOPLEFT", END, v.lines[listed].y)
    end
    MarkStops(v, a)
end

local function ButtonText(v, text, disabled)
    if v.offText == text and v.offDisabled == disabled then return end
    v.offText, v.offDisabled = text, disabled
    v.off:SetLabel(text)
    v.off:SetDisabled(disabled)
end

-- Where the flight is, in seconds at its ordinary speed.
local function Progress(a, now) return a.base + (now - a.baseAt) * a.pace end

local function SetStatus(v, text, color)
    v.status:SetText(text or "")
    W.Paint(v.status, color or C.muted)
end

-- The card as the flight is now: the countdown, the stops passed and the time to the next, the landing look, and the
-- traveller, moving on or (`still`) standing. Returns the seconds left, nil while the landing isn't known (the
-- countdown is the time flown then).
local function Draw(v, a, now, still)
    if not a.duration then
        ShowSeconds(v, floor(now - a.startedAt + 0.5))
        return nil
    end
    local at = Progress(a, now)
    local i = a.next
    if i then
        while i <= a.count and at >= a.share[i] * a.full do i = i + 1 end
        if i ~= a.next then
            a.next = i
            MarkStops(v, a)
        end
        if i <= v.listed then
            local sec = max(0, floor((a.share[i] * a.full - at) / a.pace + 0.5))
            if v.nextSec ~= sec then
                v.nextSec = sec
                v.nextIn:SetText(ns.Clock(sec))
            end
        end
    end
    local rem = (a.duration - at) / a.pace
    local sec = max(0, floor(rem + 0.5))
    ShowSeconds(v, sec)
    if still then
        Place(v, at / a.duration)
    else
        Landing(v, sec <= (a.landing or LANDING))
        Slide(v, at / a.duration, a.pace / a.duration)
    end
    return rem
end

-- The loops for the flight's state: the glint along the fill or, with no landing known, the shimmer along the route
-- while the traveller waits at the origin; the halo; the landing's pulses.
local function Loops(v, a)
    StopMotion(v)
    if a.duration then
        v.glint:Show()
        v.glint.sweep:Play()
    else
        Place(v, 0)
        v.shimmer:Show()
        v.shimmer.sweep:Play()
    end
    v.halo.pulse:Play()
    if v.isLanding then
        v.rim.pulse:Play()
        v.beacon.pulse:Play()
    end
end

local function Enter(v)
    v.exit:Stop()
    Calm(v)
    v.landed:Hide()
    W.Paint(v.count, C.bright)
    v.sec = nil
    v:SetAlpha(1)
    v:Show()
    v.enter:Play()
    v.rail.draw:Play()
    v.destPin.pop:Play()
    v.halo.pulse:Play()
end

-- Landed: the traveller home, the destination filled and flaring, then the card fades.
local function Arrive(v, a, learned)
    StopMotion(v)
    Landing(v, false)
    if a.next then
        a.next = a.count + 1
        MarkStops(v, a)
    end
    Layout(v, v.width, v.compact, v.listed, false)
    Place(v, 1)
    v.landed:Show()
    W.Paint(v.count, C.accent)
    v.sec = nil
    if learned then
        ShowSeconds(v, learned)
        SetStatus(v, "Route learned", C.accent)
    else
        v.count:SetText("Landed")
        SetStatus(v, nil)
    end
    v.burst:Show()
    v.burst.pop:Play()
    v.exitFade:SetStartDelay(ARRIVE_HOLD)
    v.exitFade:SetDuration(ARRIVE_FADE)
    v.exit:Play()
end

local function Leave(v)
    v.exitFade:SetStartDelay(0)
    v.exitFade:SetDuration(LEAVE_FADE)
    v.exit:Play()
end

-- "lands 14:32", or "lands 2:32 PM" with the game's clock set to 12 hours; "about 14:32" for an estimate. Made when a
-- flight starts and when its landing changes.
local function LandsAt(seconds, estimate)
    local at = time() + floor(seconds + 0.5)
    local clock = date("%H:%M", at)
    if GetCVar and GetCVar("timeMgrUseMilitaryTime") == "0" then clock = date("%I:%M %p", at):gsub("^0", "") end
    return (estimate and "about " or "lands ") .. clock
end

---------------------------------------------------------------------------
-- Routes
---------------------------------------------------------------------------
-- Yards a second, until flights have taught it (db.global.speed). The hops' lengths run from point to point, so this is
-- a little under the speed the game itself gives.
local SPEED = 30.4
-- A saved time this far from what the route's length says was cut short or held up: it isn't used, nor saved.
local LEAST, MOST = 0.7, 1.5

local function Speed() return M.db.global.speed or SPEED end

-- The yards from one taxi node to the next, or nil for a hop the data lacks (FlightTimerData.lua: one text, searched
-- here when a flight starts and never taken apart).
local function HopYards(from, to)
    if not (ns.FlightHops and from and to) then return nil end
    local ends = ns.FlightHops:match(";" .. from .. ">([^;]*)")
    return ends and tonumber((("," .. ends .. ","):match("," .. to .. "=(%d+),")))
end

-- How far along the route each stop is (share[i] for stop i, the last one the destination's, 1) and its length in
-- yards. A hop the data lacks counts by the time it took when flown alone (then `exact` is false); nil without either.
local function Measure(route)
    local names, nodes, share, total, exact = route.names, route.nodes, {}, 0, true
    for i = 2, #names do
        local yards = HopYards(nodes[i - 1], nodes[i])
        if not yards then
            local seconds = M.db.global.times[names[i - 1] .. " -> " .. names[i]]
            if not seconds then return nil end
            yards, exact = seconds * Speed(), false
        end
        total = total + yards
        share[i - 1] = total
    end
    for i = 1, #share do share[i] = share[i] / total end
    return share, total, exact
end

-- A flight along a route, `seconds` long at its ordinary speed (nil: not known).
local function Flight(route, seconds, share)
    local names, now = route.names, GetTime()
    local count = #names - 2
    return {
        names = names, count = count, share = share, next = share and seconds and 1 or nil,
        origin = names[1], dest = names[#names],
        full = seconds, duration = seconds,
        startedAt = now, base = 0, baseAt = now, pace = 1,
    }
end

-- The samples' route (the test flight, Edit Mode and the preview), and its stops' places along it.
local SAMPLE = { names = { "Ironforge, Dun Morogh", "Thelsamar, Loch Modan", "Menethil Harbor, Wetlands",
    "Southshore, Hillsbrad" }, nodes = { 6, 8, 7, 14 } }
local SAMPLE_SHARE = { 0.28, 0.7, 1 }

-- The card standing part way along the sample route: the settings preview with animations off, and Edit Mode's sample.
local SAMPLE_SECONDS, SAMPLE_AT = 145, 0.42
local function Sample()
    local a = Flight(SAMPLE, SAMPLE_SECONDS, SAMPLE_SHARE)
    a.base, a.isTest = SAMPLE_SECONDS * SAMPLE_AT, true
    a.next = 2 -- its first stop is behind it
    a.eta = LandsAt(SAMPLE_SECONDS * (1 - SAMPLE_AT))
    return a
end

-- What the button says, and whether it's only saying it: nil for no button. It shows while a stop lies ahead, and when
-- it can't be known whether one does (a route never seen being taken, as after a /reload in the air); once pressed, it
-- says where you'll land. A flight with no stops says so: the game lands you early only at a flight master on the way.
local DIRECT = "Direct flight, no stops"
local function GetOffText(a)
    if a.asked then
        return "Landing at " .. (a.duration and ShortNode(a.dest) or "next stop"), true
    elseif a.count == 0 and a.dest then
        return DIRECT, true
    elseif a.next then
        return a.next <= a.count and "Get off at " .. ShortNode(a.names[a.next + 1]) or nil
    elseif a.count and a.count > 0 or not a.dest then
        return "Get off at next stop"
    end
end

-- The corner beside the countdown: when you'll land ("about", for an estimate), or that the route is being learned.
local function Status(v, a)
    if a.duration then
        if M.db.profile.showEta then return SetStatus(v, a.eta) end
        return SetStatus(v, a.estimate and "Estimated" or nil)
    elseif a.asked then
        SetStatus(v, "Landing early")
    elseif a.dest then
        SetStatus(v, v.width < 220 and "Learning" or "Learning this route")
    else
        SetStatus(v, nil)
    end
end

-- Lays a flight out on the card with the settings in use.
local function Dress(v, a, width)
    local p = M.db.profile
    local text, disabled
    if p.showGetOff and (a.isTest or TaxiRequestEarlyLanding) then text, disabled = GetOffText(a) end
    if text then ButtonText(v, text, disabled == true) end
    local listed = p.showStops and a.count or 0
    Layout(v, width, p.showRoute == false, listed, text ~= nil)
    SetRoute(v, a.origin or "", a.dest or "Unknown route")
    SetStops(v, a, listed)
    Status(v, a)
end

local function Still(v, a)
    v.exit:Stop()
    Calm(v)
    v.landed:Hide()
    v:SetAlpha(1)
    v:Show()
    W.Paint(v.count, C.bright)
    v.sec = nil
    Draw(v, a, a.baseAt, true)
end

---------------------------------------------------------------------------
-- Settings preview: the real card, flying the sample route, landing, and starting over.
---------------------------------------------------------------------------
local PREVIEW_SECONDS, PREVIEW_PERIOD, PREVIEW_LANDING = 7, 9.6, 2

-- The card for a sample flight, scaled down to fit the preview with everything it starts with.
local function DressPreview(v, a)
    Dress(v, a, W.PREVIEW_WIDTH - 20)
    local scale = min(1, (W.PREVIEW_HEIGHT - 8) / v.height)
    if v.shownScale ~= scale then
        v.shownScale = scale
        v:SetScale(scale)
        W.FitIconsIn(v)
    end
end

function M.info.preview(frame)
    local v = frame.hstFlight
    if not v then
        v = Build(CreateFrame("Frame", nil, frame))
        v.off:EnableMouse(false)
        v:SetPoint("CENTER")
        frame.hstFlight = v
    end
    v.at = nil
    W.Loop(frame, PREVIEW_PERIOD, function(t, still)
        if still then
            local a = Sample()
            DressPreview(v, a)
            return Still(v, a)
        end
        -- A pass starts: the card arrives and flies the whole route.
        if not v.at or t < v.at then
            local a = Flight(SAMPLE, PREVIEW_SECONDS, SAMPLE_SHARE)
            a.isTest, a.landing, a.startedAt, a.baseAt, a.eta = true, PREVIEW_LANDING, 0, 0, LandsAt(PREVIEW_SECONDS)
            v.flight, v.drawnAt = a, nil
            DressPreview(v, a)
            Enter(v)
            Loops(v, a)
        end
        v.at = t
        local a, second = v.flight, floor(t)
        if not a or v.drawnAt == second then return end
        v.drawnAt = second
        if second >= PREVIEW_SECONDS then
            v.flight = nil
            return Arrive(v, a)
        end
        local ahead = a.next
        Draw(v, a, t)
        if a.next ~= ahead then Dress(v, a, W.PREVIEW_WIDTH - 20) end
    end, PREVIEW_SECONDS * SAMPLE_AT)
end

---------------------------------------------------------------------------
-- The timer in play
---------------------------------------------------------------------------
local pendingRoute, pendingAt
local active = nil -- the flight (see Stops), with key, known, estimate, yards, exact, perk, early, asked, alerted, isTest
local barFrame, hookedTaxi, hookedLanding
local tickQueued = false

-- The legacy perk Frequent Flier (spell 1225490) makes a character's flights 20% faster. Saved times and the speed are
-- shared by all your characters, so both are kept as they'd be without it.
local ADVENTURE_TREE, FREQUENT_FLIER, FLIER_PACE = 1188, 110300, 1.2
local function Perk()
    if not (C_Traits and C_Traits.GetConfigIDByTreeID and C_Traits.GetNodeInfo) then return 1 end
    local config = C_Traits.GetConfigIDByTreeID(ADVENTURE_TREE)
    local rank = config and ns.Number((C_Traits.GetNodeInfo(config, FREQUENT_FLIER) or {}).activeRank)
    return rank and rank > 0 and FLIER_PACE or 1
end

local function FireLandingAlert()
    local p = M.db.profile
    if p.flashTaskbar then FlashClientIcon() end
    if p.playSound and PlaySound then
        local kit = SOUNDKIT and (SOUNDKIT.READY_CHECK or SOUNDKIT.RAID_WARNING)
        if kit then PlaySound(kit, "Master") end
    end
end

local function SetEta(a, now)
    if a.duration then a.eta = LandsAt((a.duration - Progress(a, now)) / a.pace, a.estimate) end
end

-- The flight on the card in the settings in use, and its motion from where it is now.
local function DressBar(a) Dress(barFrame, a, M.db.profile.width or 240) end
local function Resync()
    Loops(barFrame, active)
    Draw(barFrame, active, GetTime())
end

-- The server can change a flight's speed on the way: read once a second, it sets the pace of what's left. The ordinary
-- speed is what flights before this one read (db.global.cruise), or this one's first steady reading. Two readings have
-- to agree, and a change of less than PACE_STEP is left alone, so the countdown never jitters. The reading can be a
-- hidden value, or 0: the pace then stays as it was.
local PACE_STEP, STEADY = 0.05, 0.02
local TAKEOFF, SETTLED = 3, 8 -- seconds: no reading counts before the first; one until the second is from the start
local function ReadPace(a, now)
    if not GetUnitSpeed then return end
    local speed = GetUnitSpeed("player")
    if IsSecret(speed) or type(speed) ~= "number" or speed < 8 or speed > 200 then
        a.speed = nil
        return
    end
    local last, flown = a.speed, now - a.startedAt
    a.speed = speed
    if not last or abs(speed - last) > last * STEADY or flown < TAKEOFF then return end
    if not a.cruise then
        a.cruise = speed / a.perk
        return
    end
    local pace = speed / a.cruise
    if abs(pace - a.perk) <= a.perk * PACE_STEP then pace = a.perk end
    if abs(pace - a.pace) <= a.pace * PACE_STEP then return end
    -- Off from the first reading: it flew at this pace all along.
    if flown < SETTLED then
        a.base = flown * pace
    else
        a.base, a.varied = Progress(a, now), true
    end
    a.baseAt, a.pace = now, pace
    SetEta(a, now)
    Status(barFrame, a)
end

-- Makes stop i (past the last one: the route's end) where the flight lands.
local function LandAt(i)
    local a, f, now = active, barFrame, GetTime()
    a.count = i - 1
    a.next = min(a.next, i)
    a.dest = a.names[i + 1]
    a.duration = a.share[i] * a.full
    a.alerted = a.alerted and (a.duration - Progress(a, now)) / a.pace <= (M.db.profile.warnSeconds or 5)
    SetEta(a, now)
    DressBar(a)
    Resync()
    -- The route is drawn again, to its new end.
    f.rail.draw:Play()
    f.destPin.pop:Play()
end

-- An early landing was asked for, by the card's button or the game's own: the flight lands at the next stop. What it
-- took then says nothing about the route (StopFlight).
local function GetOff()
    local a = active
    if not a or a.early then return end
    a.early = true
    if a.next then
        if a.next > a.count then return end -- the last hop: it lands where it was going
        a.asked = true
        LandAt(a.next)
    elseif a.count == 0 then
        return -- no stop on the way
    else
        -- Which stop is next isn't known, so neither is when it lands.
        a.asked, a.duration = true, nil
        DressBar(a)
        Landing(barFrame, false)
        Resync()
    end
end

local function OnGetOff()
    if not active then return end
    if active.isTest then return GetOff() end
    if TaxiRequestEarlyLanding then TaxiRequestEarlyLanding() end -- hooked: GetOff follows
end

-- A flight that ended while the interface was hidden has no fade left to finish: its card goes at once. One still
-- going picks its motion up from where it is now, as animations don't run on what's hidden (Alt+Z).
local function OnShow(f)
    if active then return Resync() end
    if M.editMode then return end
    f.exit:Stop()
    Calm(f)
    f:Hide()
end

-- Positions are of the card's top part (its middle from the screen's), so stops and the button hang below it and the
-- card's top stays put however many there are. This is how far the whole card's middle lies under that one's.
local function Hang() return (barFrame.height - barFrame.head) / 2 * barFrame:GetScale() end

local function SavePosition(x, y)
    local p = M.db.profile
    p.x, p.y = floor(x + 0.5), floor(y + Hang() + 0.5)
end

local function ScreenPosition()
    local f = barFrame
    local cx, cy = f:GetCenter()
    local ux, uy = UIParent:GetCenter()
    if not (cx and cy and ux and uy) then return nil end
    local s = f:GetScale()
    return cx * s - ux, cy * s - uy
end

local function BuildBar()
    if barFrame then return barFrame end
    local f = CreateFrame("Frame", "HST_FlightTimerBar", UIParent)
    f:SetFrameStrata("MEDIUM")
    f:SetMovable(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:Hide()
    Build(f)
    Layout(f, M.db.profile.width or 240, M.db.profile.showRoute == false, 0, false)
    f:HookScript("OnShow", OnShow) -- hooked: its box fits its corners there too
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        self:SetUserPlaced(false)
        local x, y = ScreenPosition()
        if x then SavePosition(x, y) end
        M:Place()
    end)
    f:SetScript("OnEnter", function(self)
        W.ShowTooltip(self, M.info.name, "Drag to move, or place it in Edit Mode.")
    end)
    f:SetScript("OnLeave", function(self) W.HideTooltip(self) end)
    f.off:SetScript("OnClick", OnGetOff)
    f.off:HookScript("OnEnter", function(self)
        W.ShowTooltip(self, f.offText, f.offText == DIRECT
            and "You can only get off at a flight master on the way, and this flight passes none."
            or not f.offDisabled and "Lands at the next flight master on the way. You can't take it back." or nil)
    end)
    f.off:HookScript("OnLeave", function(self) W.HideTooltip(self) end)
    barFrame = f
    return f
end

-- Edit Mode with no flight: a sample to place.
local function ShowSample()
    local a = Sample()
    DressBar(a)
    Still(barFrame, a)
end

-- Puts the card where it was dragged to, or in its first place.
function M:Place()
    local f, p = barFrame, self.db.profile
    local s = f:GetScale()
    f:ClearAllPoints()
    if p.x and p.y then
        f:SetPoint("TOP", UIParent, "CENTER", p.x / s, p.y / s + f.head / 2)
    else
        f:SetPoint("TOP", UIParent, "TOP", 0, -140 / s)
    end
end

function M:Apply()
    local f = barFrame
    if not f then return end
    local scale = self.db.profile.scale or 1
    if f:GetScale() ~= scale then
        f:SetScale(scale)
        W.FitIconsIn(f)
    end
    if active then
        DressBar(active)
        if f:IsShown() then Resync() end
    elseif self.editMode then
        ShowSample()
    elseif f:IsShown() and not f.exit:IsPlaying() then
        Calm(f)
        f:Hide()
    end
    self:Place()
end

-- What a flight that landed where it was going teaches: its route's time, and the speed flights go at. Returns whether
-- the route had no time before.
local function Learn(a, now)
    local took = Progress(a, now)
    if a.early or a.isTest or not a.key or took < 5 or took > 1800 then return false end
    local g = M.db.global
    if a.yards then
        local ratio = took * Speed() / a.yards
        if ratio < LEAST or ratio > MOST then return false end
        if a.exact and took >= 30 then g.speed = Speed() * 0.8 + a.yards / took * 0.2 end
    end
    if a.cruise and a.speed and not a.varied and a.pace == a.perk then
        g.cruise = a.cruise * 0.8 + a.speed / a.perk * 0.2
    end
    g.times[a.key] = floor((a.known and (a.known + took) / 2 or took) + 0.5)
    return not a.known
end

-- How a flight ends: "landed" (what it teaches, then the arrival), "cancel" (fades out) or "off" (the caller hides
-- the card).
local function StopFlight(how)
    local a = active
    if not a then return end
    active = nil
    local now, learned = GetTime(), nil
    if how == "landed" and (Learn(a, now) or a.isTest and not a.duration and not a.early) then
        learned = floor(now - a.startedAt + 0.5)
    end
    local f = barFrame
    if not f or how == "off" then return end
    if M.editMode then
        ShowSample()
        M:Place()
    elseif how == "landed" then
        Arrive(f, a, learned)
    else
        Leave(f)
    end
end

-- Once a second while flying, on the second: the pace, then the card (Draw), the button gone or renamed after a stop,
-- the alert, and a test flight's end. Each tick asks for the next on the countdown's next whole second (the time
-- flown's, with no landing known), so it never drifts.
local TEST_LEARN = 8
local SOONEST = 0.35 -- a whole second nearer than this is left to the tick after it, so ticks are at most 1.35 apart
local function Tick()
    tickQueued = false
    local a = active
    if not (a and barFrame) then return end
    local now = GetTime()
    if not a.isTest then
        -- PLAYER_CONTROL_GAINED came while the game still had you flying (as it can with the game in the background, at a
        -- few frames a second), or the time is up: nothing else would end the flight.
        if (a.regained or a.duration and Progress(a, now) >= a.duration) and not UnitOnTaxi("player") then
            return StopFlight("landed")
        end
        ReadPace(a, now)
    end
    local ahead = a.next
    local rem = Draw(barFrame, a, now)
    if a.next ~= ahead then DressBar(a) end
    local wait
    if rem then
        if not a.alerted and rem <= (M.db.profile.warnSeconds or 5) then
            a.alerted = true
            FireLandingAlert()
        end
        if a.isTest and rem <= 0.05 then return StopFlight("landed") end
        -- Well past the stop it was to land at: the server took it on to the one after.
        if a.asked and rem < -6 - 0.1 * a.duration and a.share[a.count + 2] then
            LandAt(a.count + 2)
        end
        wait = rem % 1
    else
        local flown = now - a.startedAt
        if a.isTest and flown >= TEST_LEARN then return StopFlight("landed") end
        wait = 1 - flown % 1
    end
    tickQueued = true
    C_Timer.After(wait < SOONEST and wait + 1 or wait, Tick)
end

-- A saved time for these stops: the exact route's or, for one through stops, the time its two ends were saved under
-- before routes were told apart. `length`: what the route's yards say, when they're known.
local function SavedTime(names, key, length)
    local times = M.db.global.times
    local time = times[key]
    if not time and #names > 2 then time = times[names[1] .. " -> " .. names[#names]] end
    if time and length and (time < length * LEAST or time > length * MOST) then return nil end
    return time
end

-- Starts the timer for a flight. route: { names = every stop's name, the two ends included, nodes = their taxi node IDs
-- }, or nil for one known only by its ends (or not at all). seconds: how long it takes, for a test.
function M:StartFlight(origin, dest, seconds, isTest, route)
    if not route and origin and dest then route = { names = { origin, dest }, nodes = {} } end
    local a
    if route then
        local key = table.concat(route.names, " -> ")
        local share, yards, exact
        if isTest then
            share = seconds and SAMPLE_SHARE
        else
            share, yards, exact = Measure(route)
        end
        local length = yards and yards / Speed()
        local known = not isTest and SavedTime(route.names, key, length) or nil
        a = Flight(route, seconds or known or length, share)
        a.key, a.known, a.yards, a.exact = key, known, yards, exact
        a.estimate = not (seconds or known) and length ~= nil
    else
        local now = GetTime()
        a = { origin = origin, dest = dest, startedAt = now, base = 0, baseAt = now, pace = 1 }
    end
    a.isTest = isTest or false
    a.perk = isTest and 1 or Perk()
    a.pace, a.cruise = a.perk, self.db.global.cruise
    SetEta(a, a.startedAt)
    active = a
    local f = BuildBar()
    self:Apply()
    Enter(f)
    Resync()
    if not tickQueued then
        tickQueued = true
        C_Timer.After(1, Tick)
    end
end

local TEST_SECONDS = 30
function M:StartTest(learning)
    self:StartFlight(nil, nil, not learning and max(TEST_SECONDS, (self.db.profile.warnSeconds or 5) + 4) or nil, true,
        SAMPLE)
end

-- Every stop of the route to a flight master (its slot on the map), or nil where the client can't tell: hop by hop, as
-- the flight map draws it.
local function ReadRoute(slot)
    if not (GetNumRoutes and TaxiGetNodeSlot) then return nil end
    local hops = GetNumRoutes(slot) or 0
    if hops < 1 then return nil end
    local map = C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and GetTaxiMapID and GetTaxiMapID()
    local ids = {}
    for _, node in ipairs(map and C_TaxiMap.GetAllTaxiNodes(map) or {}) do ids[node.slotIndex] = node.nodeID end
    local names, nodes = {}, {}
    for hop = 0, hops do
        local at = TaxiGetNodeSlot(slot, max(hop, 1), hop == 0)
        local name = at and TaxiNodeName(at)
        if not name or name == "" then return nil end
        names[hop + 1], nodes[hop + 1] = name, ids[at] or false
    end
    return { names = names, nodes = nodes }
end

local function OnTakeTaxiNode(slot)
    if not M:IsEnabled() or not (TaxiNodeName and NumTaxiNodes and TaxiNodeGetType) then return end
    pendingAt, pendingRoute = GetTime(), ReadRoute(slot)
    if pendingRoute then return end
    for i = 1, (NumTaxiNodes() or 0) do
        if TaxiNodeGetType(i) == "CURRENT" then
            local origin, dest = TaxiNodeName(i), TaxiNodeName(slot)
            if origin and dest then pendingRoute = { names = { origin, dest }, nodes = {} } end
            return
        end
    end
end

function M:OnCommand(msg)
    local cmd = ns.Trim(msg or ""):lower()
    if cmd == "settings" or cmd == "config" or not self:IsEnabled() then
        return HST:OpenSettings("FlightTimer")
    elseif cmd == "stop" then
        StopFlight("cancel")
    else
        self:StartTest(cmd == "learn")
    end
end

HST.commands.flight = function(rest) M:OnCommand(rest) end

---------------------------------------------------------------------------
-- Edit Mode: while it's open the timer stands as a sample to drag (see EditMode.lua).
---------------------------------------------------------------------------
function M:EditFrame() return BuildBar() end
function M:GetPosition()
    local x, y = ScreenPosition()
    return x or 0, y or 0
end
function M:SetPosition(x, y) SavePosition(x, y) end
function M:EditSize()
    local f, s = barFrame, barFrame:GetScale()
    return f:GetWidth() * s, f:GetHeight() * s
end
function M:EditPlace(x, y)
    local f = barFrame
    local s = f:GetScale()
    f:ClearAllPoints()
    f:SetPoint("CENTER", UIParent, "CENTER", x / s, y / s)
end
function M:ApplyEditMode() self:Apply() end
ns.EditMode.Add(M)

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------
-- Losing control is also a stun, a fear or mind control, which happen all through a fight: the wait is one function,
-- made once, so none of them makes garbage.
local function TaxiStarted()
    if M:IsEnabled() and UnitOnTaxi("player") and not (active and not active.isTest) then
        local route = pendingAt and (GetTime() - pendingAt) <= 5 and pendingRoute or nil
        pendingRoute, pendingAt = nil, nil
        M:StartFlight(nil, nil, nil, false, route)
    end
end

ns.Listen(M, { "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED", "PLAYER_ENTERING_WORLD" }, function(self, event)
    if event == "PLAYER_CONTROL_LOST" then
        -- Wait one frame so UnitOnTaxi("player") is updated by the client.
        C_Timer.After(0.15, TaxiStarted)
    elseif active and not active.isTest then
        -- A loading screen takes you off a flight before it lands (a summons), so that one teaches nothing.
        if not UnitOnTaxi("player") then
            StopFlight(event == "PLAYER_CONTROL_GAINED" and "landed" or "cancel")
        elseif event == "PLAYER_CONTROL_GAINED" then
            active.regained = true -- the next tick looks again
        end
    elseif event == "PLAYER_ENTERING_WORLD" then
        -- A /reload in the air: a flight is under way, its route not known.
        C_Timer.After(0.15, TaxiStarted)
    end
end)

function M:OnListen()
    if not hookedTaxi and TakeTaxiNode then
        hookedTaxi = true
        hooksecurefunc("TakeTaxiNode", OnTakeTaxiNode)
    end
    if not hookedLanding and TaxiRequestEarlyLanding then
        hookedLanding = true
        hooksecurefunc("TaxiRequestEarlyLanding", function()
            if active and not active.isTest then GetOff() end
        end)
    end
    -- Turned on in the air.
    if UnitOnTaxi("player") then C_Timer.After(0, TaxiStarted) end
    -- Turned on with Edit Mode open: selectable at once, as when Edit Mode opens.
    self:UpdateEditMode()
end

function M:OnUnlisten()
    StopFlight("off")
    pendingRoute, pendingAt = nil, nil
    self:UpdateEditMode(false)
    -- Edit Mode's sample, or the last flight fading out.
    if barFrame then
        barFrame.exit:Stop()
        Calm(barFrame)
        barFrame:Hide()
    end
end
