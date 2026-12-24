-- Building blocks for the settings window: palette, text, switches, setting rows, cards and scroll areas, and the
-- sketches of the game's UI that module previews are drawn with. Flat textures and this addon's own shapes (Art);
-- sliders and the color picker are Blizzard's.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local W = {}
ns.Widgets = W

-- Themes for the settings window. Both step lighter from the title bar and sidebar to the page, its cards and their
-- controls, with near-black only for the wells previews sit in. Graphite: greys, an accent in your class color (or
-- violet, see W.SetAccent) and round-cornered boxes. Ember: warm browns, parchment text and a gold accent. Moonwell:
-- night blues, silvered text and a moonwell-teal accent, round-cornered. The game draws these darks a little darker
-- than their values, so neighboring steps are kept well apart.
local THEMES = {
    graphite = { name = "Graphite", order = 1, round = true, accentable = true, colors = {
        window = { 0.106, 0.106, 0.106, 0.98 },
        titlebar = { 0.075, 0.075, 0.075, 1 },
        sidebar = { 0.075, 0.075, 0.075, 1 },
        pane = { 0.165, 0.165, 0.165, 1 },
        card = { 0.137, 0.137, 0.137, 1 },
        field = { 0.098, 0.098, 0.098, 1 },
        well = { 0.055, 0.055, 0.055, 1 },
        border = { 0.192, 0.192, 0.192, 1 },
        divider = { 0.176, 0.176, 0.176, 1 },
        line = { 0.32, 0.32, 0.32, 1 },
        text = { 0.92, 0.92, 0.92 },
        bright = { 1, 1, 1 },
        title = { 1, 1, 1 },
        header = { 0.52, 0.52, 0.52 },
        body = { 0.74, 0.74, 0.74 },
        muted = { 0.60, 0.60, 0.60 },
        accent = { 0.651, 0.490, 0.949 },
        logo = { 0.651, 0.490, 0.949 },
        onAccent = { 0.08, 0.05, 0.14 },
        warning = { 0.96, 0.60, 0.26 },
        disabled = { 0.40, 0.40, 0.40 },
        hover = { 1, 1, 1, 0.05 },
        selected = { 1, 1, 1, 0.08 },
        knob = { 1, 1, 1, 1 },
        knobOn = { 1, 1, 1, 1 },
        trackOff = { 0.235, 0.235, 0.235, 1 },
        trackOn = { 0.651, 0.490, 0.949, 1 },
    } },
    ember = { name = "Ember", order = 2, colors = {
        window = { 0.118, 0.102, 0.090, 0.98 },
        titlebar = { 0.086, 0.075, 0.065, 1 },
        sidebar = { 0.086, 0.075, 0.065, 1 },
        pane = { 0.188, 0.163, 0.141, 1 },
        card = { 0.153, 0.133, 0.116, 1 },
        field = { 0.102, 0.088, 0.078, 1 },
        well = { 0.059, 0.051, 0.045, 1 },
        border = { 0.27, 0.225, 0.17, 1 },
        divider = { 0.22, 0.19, 0.155, 1 },
        line = { 0.50, 0.41, 0.30, 1 },
        text = { 0.86, 0.77, 0.65 },
        bright = { 1, 1, 1 },
        title = { 1, 0.80, 0.40 },
        header = { 0.66, 0.55, 0.43 },
        body = { 0.72, 0.69, 0.64 },
        muted = { 0.58, 0.54, 0.49 },
        accent = { 1, 0.80, 0.40 },
        logo = { 0.961, 0.761, 0.196 },
        onAccent = { 0.12, 0.08, 0.03 },
        warning = { 0.95, 0.52, 0.22 },
        disabled = { 0.45, 0.45, 0.45 },
        hover = { 1, 0.86, 0.60, 0.07 },
        selected = { 1, 0.80, 0.40, 0.13 },
        knob = { 0.66, 0.58, 0.49, 1 },
        knobOn = { 1, 0.97, 0.90, 1 },
        trackOff = { 0.25, 0.215, 0.18, 1 },
        trackOn = { 0.86, 0.62, 0.24, 1 },
    } },
    moonwell = { name = "Moonwell", order = 3, round = true, colors = {
        window = { 0.075, 0.102, 0.122, 0.98 },
        titlebar = { 0.055, 0.075, 0.090, 1 },
        sidebar = { 0.055, 0.075, 0.090, 1 },
        pane = { 0.125, 0.165, 0.192, 1 },
        card = { 0.098, 0.133, 0.157, 1 },
        field = { 0.066, 0.090, 0.108, 1 },
        well = { 0.035, 0.050, 0.062, 1 },
        border = { 0.16, 0.215, 0.25, 1 },
        divider = { 0.14, 0.188, 0.22, 1 },
        line = { 0.27, 0.36, 0.41, 1 },
        text = { 0.82, 0.88, 0.92 },
        bright = { 1, 1, 1 },
        title = { 0.72, 0.93, 0.94 },
        header = { 0.48, 0.58, 0.64 },
        body = { 0.70, 0.77, 0.82 },
        muted = { 0.54, 0.62, 0.68 },
        accent = { 0.36, 0.84, 0.82 },
        logo = { 0.36, 0.84, 0.82 },
        onAccent = { 0.03, 0.10, 0.11 },
        warning = { 0.98, 0.62, 0.38 },
        disabled = { 0.38, 0.43, 0.47 },
        hover = { 0.70, 0.90, 1, 0.06 },
        selected = { 0.36, 0.84, 0.82, 0.12 },
        knob = { 0.62, 0.70, 0.76, 1 },
        knobOn = { 0.94, 1, 1, 1 },
        trackOff = { 0.17, 0.225, 0.26, 1 },
        trackOn = { 0.30, 0.74, 0.72, 1 },
    } },
}

-- The original Ember colors, which windows shown in play (the Loot window, the whispers list, the guild message) keep
-- whatever the theme (W.INGAME): Ember's, with darker surfaces and no logo color.
local INGAME = { colors = {
        window = { 0.067, 0.058, 0.051, 0.98 },
        titlebar = { 0.047, 0.041, 0.036, 1 },
        sidebar = { 0.055, 0.048, 0.042, 1 },
        pane = { 0.098, 0.084, 0.073, 1 },
        card = { 0.090, 0.078, 0.068, 1 },
        field = { 0.035, 0.030, 0.027, 1 },
        well = { 0.035, 0.030, 0.027, 1 },
        border = { 0.25, 0.21, 0.16, 1 },
        divider = { 0.25, 0.21, 0.16, 0.45 },
        muted = { 0.56, 0.52, 0.47 },
        trackOff = { 0.14, 0.12, 0.105, 1 },
} }
for key, color in pairs(THEMES.ember.colors) do
    if INGAME.colors[key] == nil and key ~= "logo" then INGAME.colors[key] = color end
end
local DEFAULT_THEME = "graphite"
for key, theme in pairs(THEMES) do theme.key = key end
W.THEMES, W.DEFAULT_THEME = THEMES, DEFAULT_THEME

-- `over` (a color with alpha, or with `alpha` in its place) laid over the opaque `base`, as one opaque color, written
-- into `into`.
local function Mix(into, over, base, alpha)
    local a = alpha or over[4] or 1
    into[1], into[2], into[3], into[4] = base[1] + (over[1] - base[1]) * a, base[2] + (over[2] - base[2]) * a,
        base[3] + (over[3] - base[3]) * a, 1
end

local function Fade(into, color, alpha)
    into[1], into[2], into[3], into[4] = color[1], color[2], color[3], alpha
end

local WHITE = { 1, 1, 1 }

-- The accent Graphite takes in place of its violet ({ r, g, b }: the player's class color), or nil (W.SetAccent).
local accent

-- sRGB relative luminance.
local function Linear(c)
    c = c or 0
    return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4
end

local function Luminance(color)
    return 0.2126 * Linear(color[1]) + 0.7152 * Linear(color[2]) + 0.0722 * Linear(color[3])
end

-- Does dark ink read better on this fill than white? White and a near-black are equally legible at about 0.20
-- relative luminance, which is where they swap. Anything brighter -- a gold, a Mage's cyan, a Paladin's pink -- takes
-- dark ink, where white would be about 2:1 against it; only the genuinely dark fills take white.
local function DarkInk(color)
    if not color then return false end
    return Luminance(color) >= 0.20
end
W.InkIsDark = DarkInk

-- Fills a palette (`into`) with a theme's colors and the colors made from them, each in a table of its own.
local function FillPalette(into, theme)
    for key, color in pairs(theme.colors) do
        local c = into[key] or {}
        into[key] = c
        c[1], c[2], c[3], c[4] = color[1], color[2], color[3], color[4]
    end
    local function made(key)
        into[key] = into[key] or {}
        return into[key]
    end
    local onAcc = made("onAccent")
    -- The slider's thumb rides the card, not the accent track a switch's knob rides, so it keeps the theme's own light
    -- knob color whatever the accent turns the knob into.
    local thumbOn = made("thumbOn")
    thumbOn[1], thumbOn[2], thumbOn[3], thumbOn[4] = into.knobOn[1], into.knobOn[2], into.knobOn[3], into.knobOn[4]
    if theme.accentable and accent then
        local a, logo, track, knob = into.accent, into.logo, into.trackOn, into.knobOn
        a[1], a[2], a[3], a[4] = accent[1], accent[2], accent[3], nil
        logo[1], logo[2], logo[3] = accent[1], accent[2], accent[3]
        track[1], track[2], track[3], track[4] = accent[1], accent[2], accent[3], 1
        local dark = DarkInk(accent)
        local k = dark and 0.10 or 1
        knob[1], knob[2], knob[3], knob[4] = k, k, k, 1
        if dark then
            onAcc[1], onAcc[2], onAcc[3], onAcc[4] = into.well[1], into.well[2], into.well[3], 1
        else
            onAcc[1], onAcc[2], onAcc[3], onAcc[4] = 1, 1, 1, 1
        end
    -- A theme dark enough that white reads best takes white; the rest keep the ink the theme chose for itself.
    elseif not DarkInk(into.trackOn or into.accent) then
        onAcc[1], onAcc[2], onAcc[3], onAcc[4] = 1, 1, 1, 1
    end
    -- Theme-tinted 2-column grid surface tokens (inherit each theme's text temperature, never muddy black).
    Mix(made("rowOdd"), into.text, into.card, 0.036)
    Mix(made("rowHover"), into.text, into.card, 0.072)
    Mix(made("rowDivider"), into.text, into.card, 0.105)
    Mix(made("btnRim"), into.text, into.pane, 0.14)
    Mix(made("inputRim"), into.text, into.field, 0.16)
    Mix(made("selectedFill"), into.selected, into.pane)
    Mix(made("tagFill"), into.selected, into.card)
    Mix(made("tagRim"), into.accent, into.card, 0.5)
    -- A picked card (W.Chosen): the card tinted toward the accent, and the softer accent ring inside its accent rim.
    Mix(made("chosenFill"), into.accent, into.card, 0.08)
    Mix(made("chosenGlow"), into.accent, into.card, 0.4)
    Mix(made("buttonLit"), into.hover, into.pane)
    Mix(made("primaryLit"), WHITE, into.trackOn, 0.12)
    -- A primary button: the accent at half strength, so a bright class color doesn't glare, in white ink, or in dark
    -- ink where the accent over the window comes out light enough (a priest's white, a rogue's yellow) that white
    -- wouldn't read.
    Fade(made("primaryFill"), into.accent, 0.5)
    Fade(made("primaryFillLit"), into.accent, 0.66)
    local seen = made("primarySeen")
    Mix(seen, into.accent, into.window, 0.5)
    local ink = made("onPrimary")
    if DarkInk(seen) then
        ink[1], ink[2], ink[3], ink[4] = 0.08, 0.08, 0.09, 1
    else
        ink[1], ink[2], ink[3], ink[4] = 1, 1, 1, 1
    end
    Fade(made("menuHover"), into.hover, into.hover[4] + 0.04)
    Fade(made("pipTint"), into.border, 0.7)
    Fade(made("pipLit"), into.line, 0.55)
    Fade(made("thumb"), into.line, 0.7)
    Fade(made("shade"), into.window, 0.82)
    Fade(made("veil"), into.window, 0.6)
    Fade(made("accentWash"), into.accent, 0.12)
    -- A title bar's close button while pointed at: red whatever the theme, as closing is.
    local closeHover = made("closeHover")
    closeHover[1], closeHover[2], closeHover[3], closeHover[4] = 0.8, 0.25, 0.15, 0.25
    Fade(made("halo"), into.accent, 0.25)
    Fade(made("navGlow"), into.accent, 0.18)
    -- A count's pill (W.Badge): the theme's text color, faint, so it reads as part of the surface it sits on.
    Fade(made("badgeFill"), into.text, 0.07)
    -- The sidebar row under the mouse: the active row's glow in the theme's text color, fainter.
    Fade(made("navHoverGlow"), into.text, 0.09)
    -- The auction house window's quiet structure (S.Kit): the theme's text color at low strength, laid over whichever
    -- surface it lands on, so lines and tints keep each theme's temperature. The strengths are a touch above what pure
    -- white would need, since every theme's text is a little dimmer than white.
    Fade(made("hairline"), into.text, 0.09)
    Fade(made("tableHead"), into.text, 0.035)
    Fade(made("tableHeadRule"), into.text, 0.12)
    Fade(made("quietBtn"), into.text, 0.09)
    Fade(made("quietBtnHover"), into.text, 0.155)
    Fade(made("quietBtnDown"), into.text, 0.055)
    Fade(made("btnRimLit"), into.text, 0.33)
    Fade(made("btnRimOff"), into.text, 0.065)
    Fade(made("pillTrackRim"), into.text, 0.12)
    Fade(made("pillActiveRim"), into.text, 0.24)
    Fade(made("inputRimHover"), into.text, 0.31)
    Fade(made("inputSep"), into.text, 0.09)
    Fade(made("hoverRow"), into.text, 0.05)
    Fade(made("selRow"), into.text, 0.10)
    Fade(made("depthNeutral"), into.text, 0.09)
    -- The well is each theme's darkest surface: a shade of it sinks an input without going muddy black.
    Fade(made("inputShadow"), into.well, 0.5)
    return into
end

-- The palette the settings window paints with: the chosen theme's colors. A theme change copies the new colors into
-- these same tables, then paints again everything that was painted with them (W.Paint).
local C = FillPalette({}, THEMES[DEFAULT_THEME])
W.C = C
W.theme = THEMES[DEFAULT_THEME]
W.INGAME = FillPalette({}, INGAME)

-- The palette's colors, and each theme's own (theme.palette, for drawing it as it looks).
local palette = {}
for _, color in pairs(C) do palette[color] = true end
for _, theme in pairs(THEMES) do
    theme.palette = FillPalette({}, theme)
    for _, color in pairs(theme.palette) do palette[color] = true end
end

-- What each region was last painted with, when that was a palette color.
local painted = setmetatable({}, { __mode = "k" })

-- A fading line's two ends, used again for every one painted: the game copies what they hold.
local fadeFrom, fadeTo

local function Apply(region, color)
    local r, g, b, a = color[1], color[2], color[3], color[4] or 1
    if region.hstFade then
        if not fadeFrom then fadeFrom, fadeTo = CreateColor(0, 0, 0, 0), CreateColor(0, 0, 0, 0) end
        fadeFrom.r, fadeFrom.g, fadeFrom.b, fadeFrom.a = r, g, b, region.hstFade
        fadeTo.r, fadeTo.g, fadeTo.b = r, g, b
        region:SetGradient("HORIZONTAL", fadeFrom, fadeTo)
    elseif region.SetTextColor then
        region:SetTextColor(r, g, b, a)
    elseif region.hstFlat then
        region:SetColorTexture(r, g, b, a)
    else
        region:SetVertexColor(r, g, b, a)
    end
end

-- Forgets what W.Paint last put on a region, for the one thing that changes its color behind the painter's back:
-- SetFontObject, which brings the font object's own color with it. The next W.Paint then really paints.
function W.ForgetPaint(region) painted[region] = nil end

-- Paints text (its color), a flat fill (W.Fill, W.Border), a fading line (W.FadeLine) or other art (its tint).
-- Skips redundant widget calls when painting the same live palette token (Repaint() calls Apply() directly on theme switch).
function W.Paint(region, color)
    if palette[color] then
        if painted[region] == color then return end
        painted[region] = color
    else
        painted[region] = nil
    end
    Apply(region, color)
end

-- Run after every theme change, for what isn't simply painted: text with colors in it, boxes changing shape.
local themed = {}
function W.OnTheme(run) themed[#themed + 1] = run end

-- Fills the palettes again and paints everything painted with them.
local function Repaint()
    FillPalette(C, W.theme)
    for _, theme in pairs(THEMES) do FillPalette(theme.palette, theme) end
    for color in pairs(palette) do ns.ForgetColorCode(color) end
    for region, color in pairs(painted) do Apply(region, color) end
    for i = 1, #themed do themed[i]() end
end

-- Switches the settings window to a theme (by key; the default for one that doesn't exist).
function W.SetTheme(key)
    local theme = THEMES[key] or THEMES[DEFAULT_THEME]
    if theme == W.theme then return end
    W.theme = theme
    Repaint()
end

-- Gives Graphite this accent ({ r, g, b }), or its violet back (nil).
function W.SetAccent(color)
    if color == accent or color and accent and color[1] == accent[1] and color[2] == accent[2]
        and color[3] == accent[3] then return end
    accent = color
    Repaint()
end

local ART = "Interface\\AddOns\\HastesSuperTweaks\\Art\\"
W.ART = ART

-- The window's click sounds, unless turned off.
local quiet = false
function W.SetSounds(on) quiet = not on end
local function Play(sound)
    if quiet then return end
    if SOUNDKIT and SOUNDKIT[sound] then PlaySound(SOUNDKIT[sound]) end
end
W.Play = Play

---------------------------------------------------------------------------
-- Zero-idle shared motion engine: single hidden-when-idle tween driver
-- created lazily on first play (zero frames/CPU when unused). Never slides
-- frames holding text; uses alpha arrivals, clipped height unrolls, and
-- texture-only glides (tab underlines, pill backdrops).
---------------------------------------------------------------------------
local tweenDriver
local activeTweens, tweenCount = {}, 0
local tweenByKey = {}
-- Finished tweens' records, used again by the next ones: a window's numbers roll and its rows arrive on every change,
-- and none of that should leave a table behind.
local spareTweens, spareCount = {}, 0
-- Whether the driver is shown: a burst of tweens started by one event shows it once. tweenClock is the time tweens
-- start from: read when the driver starts, then each frame it runs, so a tween started while others run (a window's
-- numbers rolling together) doesn't read the clock again.
local tweenDriverOn, tweenClock = false, 0
-- Whether windows animate: the settings window's "Animate previews". Off, every transition below lands at once.
local animate = true

local function EaseOutCubic(t)
    local inv = 1 - t
    return 1 - inv * inv * inv
end

local function RemoveTweenAt(i)
    local tw = activeTweens[i]
    local bucket = tw.kind and tweenByKey[tw.kind]
    if bucket then bucket[tw.owner] = nil end
    local last = activeTweens[tweenCount]
    activeTweens[i] = last
    activeTweens[tweenCount] = nil
    tweenCount = tweenCount - 1
    if i <= tweenCount and last and last.kind then
        local lb = tweenByKey[last.kind]
        if lb then lb[last.owner] = i end
    end
    if tweenCount == 0 and tweenDriver then
        tweenDriverOn = false
        tweenDriver:Hide()
    end
    return tw
end

-- A finished record is emptied and put aside before its last step and done run: one of those may start a tween that
-- takes this very record, so nothing is read from it afterwards.
local function SpareTween(tw)
    tw.kind, tw.owner, tw.from, tw.to, tw.start, tw.dur, tw.apply, tw.done = nil, nil, nil, nil, nil, nil, nil, nil
    spareCount = spareCount + 1
    spareTweens[spareCount] = tw
end

local function StepTweens()
    local now = GetTime()
    tweenClock = now
    local i = 1
    while i <= tweenCount do
        local tw = activeTweens[i]
        local dur = tw.dur
        local p = dur > 0 and (now - tw.start) / dur or 1
        if p >= 1 then
            RemoveTweenAt(i)
            local owner, to, apply, done = tw.owner, tw.to, tw.apply, tw.done
            SpareTween(tw)
            apply(owner, to, 1)
            if done then done(owner) end
        else
            local e = EaseOutCubic(p < 0 and 0 or p)
            tw.apply(tw.owner, tw.from + (tw.to - tw.from) * e, e)
            i = i + 1
        end
    end
end

function W.CancelTween(owner, kind, settle)
    if not owner or tweenCount == 0 then return end
    local bucket = tweenByKey[kind]
    local idx = bucket and bucket[owner]
    if not idx then return end
    local tw = RemoveTweenAt(idx)
    local to, apply, done = tw.to, tw.apply, tw.done
    SpareTween(tw)
    if settle then
        apply(owner, to, 1)
        if done then done(owner) end
    end
end

-- apply(owner, value, progress) runs every frame until progress reaches 1, then done(owner). The record returned is
-- used again once the tween ends: don't keep it.
function W.Tween(owner, kind, from, to, dur, apply, done)
    if not owner then return nil end
    if from == to or not dur or dur <= 0 then
        W.CancelTween(owner, kind, false)
        apply(owner, to, 1)
        if done then done(owner) end
        return nil
    end
    local bucket = tweenByKey[kind]
    if not bucket then
        bucket = setmetatable({}, { __mode = "k" })
        tweenByKey[kind] = bucket
    end
    local idx = bucket[owner]
    local tw
    if idx then
        tw = activeTweens[idx]
    else
        tweenCount = tweenCount + 1
        if spareCount > 0 then
            tw = spareTweens[spareCount]
            spareTweens[spareCount] = nil
            spareCount = spareCount - 1
        else
            tw = {}
        end
        activeTweens[tweenCount] = tw
        bucket[owner] = tweenCount
    end
    tw.kind, tw.owner, tw.from, tw.to = kind, owner, from, to
    if not tweenDriver then
        tweenDriver = CreateFrame("Frame")
        tweenDriver:Hide()
        tweenDriver:SetScript("OnUpdate", StepTweens)
    end
    if not tweenDriverOn then
        tweenDriverOn = true
        tweenClock = GetTime()
        tweenDriver:Show()
    end
    tw.start, tw.dur, tw.apply, tw.done = tweenClock, dur, apply, done
    return tw
end

-- Whether a tween of this kind is running on owner.
function W.Tweening(owner, kind)
    local bucket = tweenCount > 0 and tweenByKey[kind]
    return bucket and bucket[owner] ~= nil or false
end

local function ApplyAlpha(frame, alpha) frame:SetAlpha(alpha) end

-- A window or page that has just opened fades in from fromAlpha.
function W.FadeIn(frame, dur, fromAlpha)
    if not frame then return end
    if not (animate and frame:IsVisible()) then
        W.CancelTween(frame, "fade", false)
        return frame:SetAlpha(1)
    end
    local start = fromAlpha or 0.30
    frame:SetAlpha(start)
    W.Tween(frame, "fade", start, 1, dur or 0.12, ApplyAlpha)
end

-- Glide: a texture-only marker (a tab's underline, a segmented control's active backdrop) moves from where it is to
-- x along its parent's `point`, y off it, w wide. It glides with animate (and animations on, and the marker on screen,
-- on the same line as before); otherwise it's put there. Whole units only, so its edges stay crisp; nothing holding
-- text ever moves this way.
local function PlaceGlide(bar, x, w)
    bar.hstGlideX, bar.hstGlideW = x, w
    local rx, rw = math.floor(x + 0.5), math.max(1, math.floor(w + 0.5))
    if rx == bar.hstGlideRX and rw == bar.hstGlideRW and bar.hstGlidePlacedY == bar.hstGlideY then return end
    bar.hstGlideRX, bar.hstGlideRW, bar.hstGlidePlacedY = rx, rw, bar.hstGlideY
    bar:ClearAllPoints()
    bar:SetPoint(bar.hstGlidePoint, bar:GetParent(), bar.hstGlidePoint, rx, bar.hstGlideY)
    bar:SetWidth(rw)
end

local function GlideStep(bar, p)
    local fx, fw = bar.hstGlideFX, bar.hstGlideFW
    PlaceGlide(bar, fx + (bar.hstGlideTX - fx) * p, fw + (bar.hstGlideTW - fw) * p)
end

function W.Glide(bar, point, x, y, w, glide, dur)
    local fx, fw = bar.hstGlideX, bar.hstGlideW
    local sameLine = bar.hstGlidePoint == point and bar.hstGlideY == y
    bar.hstGlidePoint, bar.hstGlideY = point, y
    if glide and animate and fx and sameLine and bar:IsVisible()
        and (math.abs(fx - x) > 0.5 or math.abs(fw - w) > 0.5) then
        bar.hstGlideFX, bar.hstGlideFW, bar.hstGlideTX, bar.hstGlideTW = fx, fw, x, w
        W.Tween(bar, "glide", 0, 1, dur or 0.16, GlideStep)
        return
    end
    W.CancelTween(bar, "glide", false)
    PlaceGlide(bar, x, w)
end

-- Unroll: a panel that opens (a dropdown, a popover, a folded section) grows from a quarter of its height to all of it
-- as it fades in, clipping what it holds only while it grows. Nothing in it moves: the bottom edge travels over it.
local function UnrollStep(frame, p)
    local from, to = frame.hstUnrollFrom, frame.hstUnrollTo
    frame:SetHeight(math.max(1, math.floor(from + (to - from) * p + 0.5)))
    frame:SetAlpha(p < 0.72 and (0.18 + 0.82 * (p / 0.72)) or 1)
end

local function UnrollDone(frame)
    frame:SetHeight(frame.hstUnrollTo)
    frame:SetAlpha(1)
    if frame.SetClipsChildren then frame:SetClipsChildren(false) end
end

function W.Unroll(frame, height, dur)
    if not frame then return end
    height = height or frame:GetHeight() or 0
    frame.hstUnrollTo = height
    if not (animate and frame:IsVisible()) then
        W.CancelTween(frame, "unroll", false)
        return UnrollDone(frame)
    end
    -- Too short to read as unrolling: it fades in instead.
    if height <= 24 then
        frame:SetHeight(height)
        return W.FadeIn(frame, dur or 0.14, 0.25)
    end
    local from = math.max(14, math.floor(height * 0.24))
    frame.hstUnrollFrom = from
    if frame.SetClipsChildren then frame:SetClipsChildren(true) end
    frame:SetHeight(from)
    frame:SetAlpha(0.18)
    W.Tween(frame, "unroll", 0, 1, dur or 0.18, UnrollStep, UnrollDone)
end

-- Gives a frame that may be unrolling a new height: one unrolling goes on to it, any other takes it now.
function W.UnrollHeight(frame, height)
    frame.hstUnrollTo = height
    if not W.Tweening(frame, "unroll") then frame:SetHeight(height) end
end

function W.Fill(parent, color, layer, sublevel)
    local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sublevel)
    t.hstFlat = true
    W.Paint(t, color)
    return t
end

function W.Text(parent, font, color, justify)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
    if color then W.Paint(fs, color) end
    fs:SetJustifyH(justify or "LEFT")
    return fs
end

-- Horizontal line that fades out to the right.
function W.FadeLine(parent, color, alpha)
    local line = parent:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 1, 1, 1)
    W.Line(line)
    line.hstFade = alpha or 0.8
    W.Paint(line, color or C.line)
    return line
end

-- Section header: label over a small diamond and a fading rule.
function W.Header(parent, text)
    local h = CreateFrame("Frame", nil, parent)
    h:SetHeight(26)
    h.label = W.Text(h, "GameFontNormal", C.header)
    h.label:SetPoint("BOTTOMLEFT", 2, 8)
    h.label:SetText(text)
    local diamond = W.Fill(h, C.line, "ARTWORK")
    diamond:SetSize(5, 5)
    diamond:SetPoint("CENTER", h, "BOTTOMLEFT", 3, 3)
    diamond:SetRotation(math.rad(45))
    local line = W.FadeLine(h)
    line:SetPoint("LEFT", diamond, "RIGHT", 2, 0)
    line:SetPoint("RIGHT")
    return h
end

-- anchor: a GameTooltip anchor ("ANCHOR_RIGHT" unless given), or "ABOVE" for a row in a list or grid: over its left
-- end, where it covers neither the row beside it nor anything past the window's edge.
function W.ShowTooltip(owner, title, text, anchor)
    if not title and not text then return end
    if anchor == "ABOVE" then
        GameTooltip:SetOwner(owner, "ANCHOR_NONE")
        GameTooltip:SetPoint("BOTTOMLEFT", owner, "TOPLEFT", -6, 2)
    else
        GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
    end
    if title then GameTooltip:SetText(title, 1, 1, 1, 1, true) end
    if text and text ~= "" then GameTooltip:AddLine(text, C.body[1], C.body[2], C.body[3], true) end
    GameTooltip:Show()
end

function W.HideTooltip(owner)
    if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
end

-- Pixel-exact art. Art/Close and each Art/<name>Sizes hold an icon drawn for every size from 2 to 32 screen pixels,
-- side by side a pixel apart (tools/make_art.py draws them); Fit shows the one that maps texel for texel onto the
-- screen at the texture's current scale, snapped to the pixel grid, so it stays sharp at any UI scale. Past 32 pixels
-- it scales down the 64-pixel Art/<name>, or with none, shows the 32. Fit runs again when the parent shows and when
-- the UI scale or the resolution changes; call W.FitIcons(frame) after changing a frame's scale.
local SIZES_MIN, SIZES_MAX, SIZES_WIDTH, SIZES_HEIGHT = 2, 32, 1024, 32
-- The art points right; the other ways swap its corners' texture coordinates (UL, LL, UR, LR), so they stay exact.
local TURNS = {
    RIGHT = function(l, r, t, b) return l, t, l, b, r, t, r, b end,
    DOWN = function(l, r, t, b) return l, b, r, b, l, t, r, t end,
    LEFT = function(l, r, t, b) return r, b, r, t, l, b, l, t end,
    UP = function(l, r, t, b) return r, t, l, t, r, b, l, b end,
}

-- The screen's height in pixels, read once and again after the interface's scale or the display changes: that also
-- fits everything again (W.FitIcons), listened to once anything is fitted.
local screenHeight, refit
local function ScreenHeight()
    if screenHeight then return screenHeight end
    if not refit then
        refit = CreateFrame("Frame")
        refit:RegisterEvent("UI_SCALE_CHANGED")
        refit:RegisterEvent("DISPLAY_SIZE_CHANGED")
        refit:SetScript("OnEvent", function() screenHeight = nil; W.FitIcons() end)
    end
    local _, height = GetPhysicalScreenSize()
    if height and height > 0 then
        screenHeight = height
        return height
    end
    return 768 -- not known yet (the game is still starting): a unit is a pixel until it is, and that fits again
end

-- screen: the screen's height, when the caller read it for a pass over many textures.
local function FitIcon(t, screen, _, _, scale)
    scale = scale or t:GetEffectiveScale()
    screen = screen or ScreenHeight()
    if scale == t.fitScale and screen == t.fitScreen then return end
    t.fitScale, t.fitScreen = scale, screen
    local px = 768 / screen / scale -- units per screen pixel here
    local n = math.floor(t.size / px + 0.5)
    local l, r, top, bottom
    if n <= SIZES_MAX or not t.big then
        n = math.min(math.max(n, SIZES_MIN), SIZES_MAX)
        local left = (n - SIZES_MIN) * (SIZES_MIN + n + 1) / 2 -- the sizes before n, each with its gap
        t:SetTexture(t.atlas)
        l, r, top, bottom = left / SIZES_WIDTH, (left + n) / SIZES_WIDTH, 0, n / SIZES_HEIGHT
    else
        t:SetTexture(t.big)
        l, r, top, bottom = 0, 1, 0, 1
    end
    t:SetSize(n * px, n * px)
    t:SetTexCoord(TURNS[t.direction or "RIGHT"](l, r, top, bottom))
end

-- Fits every pixel-exact region again. frame: the frame whose scale the caller may have changed; while that frame's
-- scale and the screen are what they were at its last call, nothing has moved and nothing is looked at.
local icons = setmetatable({}, { __mode = "k" })
function W.FitIcons(frame)
    local screen = ScreenHeight()
    if frame then
        local scale = frame:GetEffectiveScale()
        if scale == frame.hstFitScale and screen == frame.hstFitScreen then return end
        frame.hstFitScale, frame.hstFitScreen = scale, screen
    end
    for t in pairs(icons) do t:Fit(screen) end
end
-- Fits again only the icons inside `root` (a window whose scale changed): every other icon kept its scale.
function W.FitIconsIn(root)
    local screen = ScreenHeight()
    for t in pairs(icons) do
        local p = t.hstParent or t:GetParent()
        while p and p ~= root do p = p:GetParent() end
        if p then t:Fit(screen) end
    end
end
-- A pixel-exact texture, fitted again when its parent shows (one OnShow hook per parent) and, with `sized`, when its
-- parent changes size. Set its fields (hstParent, the frame it was made on: these are never moved to another), then
-- Fit it.
local function FitShown(parent)
    local list, screen, scale = parent.hstIcons, ScreenHeight(), parent:GetEffectiveScale()
    -- Only shapes read their parent's size.
    local width, height
    if parent.hstHasShape then width, height = parent:GetWidth(), parent:GetHeight() end
    for i = 1, #list do list[i]:Fit(screen, width, height, scale) end
end
local function FitSized(parent)
    local shapes, screen, scale = parent.hstShapes, ScreenHeight(), parent:GetEffectiveScale()
    local width, height = parent:GetWidth(), parent:GetHeight()
    for i = 1, #shapes do shapes[i]:Fit(screen, width, height, scale) end
end
-- Has W.FitIcons fit a texture again.
local function Listed(t) icons[t] = true end
local function Track(t, sized)
    local parent = t.hstParent
    Listed(t)
    local list = parent.hstIcons
    if not list then
        list = {}
        parent.hstIcons = list
        parent:HookScript("OnShow", FitShown)
    end
    list[#list + 1] = t
    if sized then
        parent.hstHasShape = true
        local shapes = parent.hstShapes
        if not shapes then
            shapes = {}
            parent.hstShapes = shapes
            parent:HookScript("OnSizeChanged", FitSized)
        end
        shapes[#shapes + 1] = t
    end
    return t
end

-- A unit in whole screen pixels (at least one) at a region's scale, as a ring's stroke is; nil when the region is
-- fitted to this scale already. Asked for one region (after its window took another scale), only the scale is checked:
-- the display changing fits every region, with the screen's height (W.FitIcons).
local function Hairline(t, screen)
    local scale = t:GetEffectiveScale()
    if scale == t.fitScale and (not screen or screen == t.fitScreen) then return end
    screen = screen or ScreenHeight()
    t.fitScale, t.fitScreen = scale, screen
    local px = 768 / screen / scale -- units per screen pixel here
    return math.max(1, math.floor(1 / px + 0.5)) * px
end

local function FitLine(t, screen)
    local thick = Hairline(t, screen)
    if not thick then return end
    if t.vertical then t:SetWidth(thick) else t:SetHeight(thick) end
end

-- Makes a texture a hairline: a unit high, or with `vertical` a unit wide, drawn a whole number of screen pixels thick
-- at any UI scale, so every rule in a window comes out the same. Its points are the caller's. Fitted here and by
-- W.FitIcons, not each time its frame shows: windows shown in play have rules, and showing one costs nothing more.
function W.Line(t, vertical)
    t.vertical, t.Fit = vertical, FitLine
    Listed(t)
    t:Fit()
    return t
end

local function FitBorder(top, screen)
    local thick = Hairline(top, screen)
    if not thick then return end
    local edges = top.hstEdges
    top:SetHeight(thick); edges[2]:SetHeight(thick)
    edges[3]:SetWidth(thick); edges[4]:SetWidth(thick)
end

-- A border a unit wide inside the frame's edges, in whole screen pixels as a line is (W.Line); returns a setter for
-- its color, and its edges (top, bottom, left, right). The sides run between the top and bottom edges, so their inner
-- corners are the corners of the space inside: W.Inside puts a region there.
function W.Border(frame, color, layer)
    layer = layer or "BORDER"
    local top, bottom = frame:CreateTexture(nil, layer), frame:CreateTexture(nil, layer)
    local left, right = frame:CreateTexture(nil, layer), frame:CreateTexture(nil, layer)
    top:SetPoint("TOPLEFT"); top:SetPoint("TOPRIGHT")
    bottom:SetPoint("BOTTOMLEFT"); bottom:SetPoint("BOTTOMRIGHT")
    left:SetPoint("TOPLEFT", top, "BOTTOMLEFT"); left:SetPoint("BOTTOMLEFT", bottom, "TOPLEFT")
    right:SetPoint("TOPRIGHT", top, "BOTTOMRIGHT"); right:SetPoint("BOTTOMRIGHT", bottom, "TOPRIGHT")
    local edges = { top, bottom, left, right }
    for i = 1, 4 do edges[i].hstFlat = true end
    local function set(c) for i = 1, 4 do W.Paint(edges[i], c) end end
    set(color or C.border)
    frame.hstBorder = edges
    top.hstEdges, top.Fit = edges, FitBorder
    Listed(top)
    top:Fit()
    return set, edges
end

-- Fits a frame's border again, after the frame took another scale.
function W.FitBorder(frame) frame.hstBorder[1]:Fit() end

local function FitInside(region, screen)
    local thick = Hairline(region, screen)
    if not thick then return end
    local frame = region.hstInside
    region:SetPoint("TOPLEFT", frame, "TOPLEFT", thick, -thick)
    region:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -thick, thick)
end

-- Pins a region's corners to the inside of a frame's border, so the two meet at any UI scale: W.Inside(icon, slot)
-- fills the inside, W.Inside(head, window, "TOPLEFT", "TOPRIGHT") runs along its top. A frame with a box for a border
-- (W.Box: no edges to pin to until it shows, and a ring in a round theme) can only be filled: the region is kept a
-- border's width in from its sides.
local INSIDE = {
    TOPLEFT = { 3, "TOPRIGHT" }, BOTTOMLEFT = { 3, "BOTTOMRIGHT" },
    TOPRIGHT = { 4, "TOPLEFT" }, BOTTOMRIGHT = { 4, "BOTTOMLEFT" },
}
function W.Inside(region, frame, a, b)
    local edges = frame.hstBorder
    if not edges then
        region.hstInside, region.Fit = frame, FitInside
        Listed(region)
        return region:Fit()
    end
    if not a then a, b = "TOPLEFT", "BOTTOMRIGHT" end
    local to = INSIDE[a]
    region:SetPoint(a, edges[to[1]], to[2])
    if b then
        to = INSIDE[b]
        region:SetPoint(b, edges[to[1]], to[2])
    end
end

local function Icon(parent, atlas, big, size, color, layer, sublevel)
    local t = parent:CreateTexture(nil, layer or "ARTWORK", nil, sublevel)
    t:SetSnapToPixelGrid(true)
    if color then W.Paint(t, color) end
    t.atlas, t.big, t.size, t.Fit, t.hstParent = atlas, big, size, FitIcon, parent
    return Track(t)
end

-- A pixel-exact icon from `path` (an Art file with a <path>Sizes atlas beside it: Chevron, GitHub, Heart, Logo).
-- Not for icons other addons may crop with SetTexCoord (minimap buttons): they would show a strip of the atlas.
-- The white full-size art of an icon whose own file is colored: the logo's is the addon list's icon, in gold, and a
-- tint over gold comes out as neither color.
local BIG = { [ART .. "Logo"] = ART .. "LogoTint" }

function W.PixelIcon(parent, path, size, color, layer, sublevel)
    local t = Icon(parent, path .. "Sizes", BIG[path] or path, size, color, layer, sublevel)
    t:Fit()
    return t
end

-- A chevron pointing "RIGHT", "LEFT", "DOWN" or "UP".
function W.Chevron(parent, size, color, layer)
    local t = W.PixelIcon(parent, ART .. "Chevron", size, color or C.header, layer)
    function t:Point(direction)
        -- It's drawn pointing right until told otherwise.
        if (self.direction or "RIGHT") == direction then return end
        self.direction, self.fitScale = direction, nil
        self:Fit()
    end
    return t
end

-- A close X in a circle, crisp and symmetrical at every size. size is the X's: the circle around it is 4 more.
function W.CloseIcon(parent, size, color)
    local t = Icon(parent, ART .. "Close", nil, size + 4, color or C.header)
    t:SetPoint("CENTER")
    t:Fit()
    return t
end

-- Dots and rounded shapes, pixel exact. Art/RoundSizes holds a disc and Art/RingSizes a ring (a row for each stroke,
-- 1 and 2 pixels), each drawn at every even size from 2 to 62 pixels, side by side a pixel apart (tools/make_art.py).
-- A shape takes the size that fits it on screen: halves or quarters of it are the round ends or corners, and its
-- middle column or row, stretched, the straight sides, so curves and sides share one pixel grid and meet seamlessly.
local ROUND_MAX, ROUND_WIDTH = 62, 1024
local DISC = { atlas = ART .. "RoundSizes", height = 64 }
local RING = { atlas = ART .. "RingSizes", height = 128 }
-- Parts of the disc (left, right, top, bottom, as fractions), each sized to its share.
local PARTS = {
    WHOLE = { 0, 1, 0, 1 }, LEFT = { 0, 0.5, 0, 1 }, RIGHT = { 0.5, 1, 0, 1 },
    TOPLEFT = { 0, 0.5, 0, 0.5 }, TOPRIGHT = { 0.5, 1, 0, 0.5 },
    BOTTOMLEFT = { 0, 0.5, 0.5, 1 }, BOTTOMRIGHT = { 0.5, 1, 0.5, 1 },
}
-- Strips: the disc's middle column (stretched across) or row (stretched down), between two fractions of it.
local STRIPS = {
    ACROSS = { true, 0, 1 }, TOP = { true, 0, 0.5 }, BOTTOM = { true, 0.5, 1 },
    LEFTSIDE = { false, 0, 0.5 }, RIGHTSIDE = { false, 0.5, 1 },
}
-- Which way the parts of a shape sit in from their corner of the frame.
local INSETS = {
    LEFT = { 1, 0 }, RIGHT = { -1, 0 },
    TOPLEFT = { 1, -1 }, TOPRIGHT = { -1, -1 }, BOTTOMLEFT = { 1, 1 }, BOTTOMRIGHT = { -1, 1 },
}

-- The disc's size in pixels, even so halves end on a texel: t.size for a dot; for a shape, as tall as its frame for a
-- pill, twice the radius for corners, never wider than the frame. Insets are whole pixels too, so shapes inside one
-- another stay concentric. screen, width and height: the screen's height and the frame's size, when the caller read
-- them for a pass over many textures.
local function FitRound(t, screen, width, height, scale)
    scale = scale or t:GetEffectiveScale()
    screen = screen or ScreenHeight()
    -- A dot's size is its own.
    if t.size then
        width, height = nil, nil
    elseif not width then
        local frame = t.hstParent
        width, height = frame:GetWidth(), frame:GetHeight()
    end
    if scale == t.fitScale and screen == t.fitScreen and width == t.fitWidth and height == t.fitHeight then return end
    t.fitScale, t.fitScreen, t.fitWidth, t.fitHeight = scale, screen, width, height
    local px = 768 / screen / scale -- units per screen pixel here
    local n
    local x, top, bottom = 0, 0, 0
    if t.size then
        n = 2 * math.floor(t.size / px / 2 + 0.5)
    else
        x, top, bottom = math.floor(t.insetX / px + 0.5), math.floor(t.insetTop / px + 0.5),
            math.floor(t.insetBottom / px + 0.5)
        -- The width rounds down: a pill's two halves sit at the frame's two ends, and a size rounded up overlaps them
        -- in the middle of a square frame (a scale button's hover), drawing a line down it where both halves paint.
        local fit = math.min(math.floor(width / px) - 2 * x, math.floor(height / px + 0.5) - top - bottom)
        -- Corners keep their radius until the frame is laid out (a frame anchored to a hidden one can read 0 wide
        -- when this runs, and isn't always fitted again when it shows), then shrink only to fit a smaller frame.
        local corner = t.radius and 2 * math.floor((t.radius - t.insetX) / px + 0.5)
        if corner then n = (width > 0 and height > 0) and math.min(corner, fit) or corner else n = fit end
        n = n - n % 2
    end
    n = math.max(2, math.min(n, ROUND_MAX))
    -- A ring's stroke is a unit, in whole pixels.
    local row = t.art == RING and (math.min(2, math.max(1, math.floor(1 / px + 0.5))) - 1) * 64 or 0
    -- What's drawn depends on these alone. A frame that only got wider or narrower (a list row while its window is
    -- resized: every frame of the drag) keeps its corners' size, so it's left as it is.
    if n == t.fitN and px == t.fitPx and row == t.fitRow and x == t.fitX and top == t.fitTop
        and bottom == t.fitBottom then
        return
    end
    t.fitN, t.fitPx, t.fitRow, t.fitX, t.fitTop, t.fitBottom = n, px, row, x, top, bottom
    local k = n / 2
    local left = k * k - 1 -- the even sizes before n, each with its gap
    local w, h = ROUND_WIDTH, t.art.height
    local part, strip = PARTS[t.piece], STRIPS[t.piece]
    if part then
        t:SetTexCoord((left + n * part[1]) / w, (left + n * part[2]) / w, (row + n * part[3]) / h,
            (row + n * part[4]) / h)
        t:SetSize(n * px * (part[2] - part[1]), n * px * (part[4] - part[3]))
        local way = not t.size and INSETS[t.piece]
        if way then
            local y = way[2] < 0 and -top or way[2] > 0 and bottom or (bottom - top) / 2
            t:ClearAllPoints()
            t:SetPoint(t.piece, way[1] * x * px, y * px)
        end
    elseif strip[1] then
        local u = (left + k - 0.5) / w -- the middle column's texel centers
        t:SetTexCoord(u, u, (row + n * strip[2]) / h, (row + n * strip[3]) / h)
    else
        local v = (row + k - 0.5) / h
        t:SetTexCoord((left + n * strip[2]) / w, (left + n * strip[3]) / w, v, v)
    end
end

local function Round(frame, art, piece, layer, sublevel)
    local t = frame:CreateTexture(nil, layer or "ARTWORK", nil, sublevel)
    t:SetTexture(art.atlas)
    t:SetSnapToPixelGrid(true)
    t.art, t.piece, t.Fit, t.hstParent = art, piece, FitRound, frame
    return t
end

-- A round dot, as the sidebar shows a module being on; with half "LEFT" or "RIGHT", that half of it.
function W.Dot(parent, size, color, half, layer, sublevel)
    local t = Round(parent, DISC, half or "WHOLE", layer, sublevel)
    W.Paint(t, color or C.accent)
    t.size = size
    Track(t)
    t:Fit()
    return t
end

-- An empty circle, a pixel-exact ring the size of W.Dot's.
function W.Ring(parent, size, color, layer, sublevel)
    local t = Round(parent, RING, "WHOLE", layer, sublevel)
    W.Paint(t, color or C.line)
    t.size = size
    Track(t)
    t:Fit()
    return t
end

local function Painter(pieces)
    return function(c) for i = 1, #pieces do W.Paint(pieces[i], c) end end
end

-- A shape filling `frame`, `inset` units in from its edges (or { x =, top =, bottom = } units in from its sides, top
-- and bottom): a rectangle with corners `radius` units round (less the inset, so shapes inside one another stay
-- concentric), or, with no radius, a pill whose ends follow the frame's height. With `ring`, only its outline, a unit
-- wide. Returns a setter for its color, and its pieces.
function W.Round(frame, radius, inset, layer, sublevel, ring, fixed)
    local art = ring and RING or DISC
    local pieces = {}
    local x, top, bottom = inset or 0, inset or 0, inset or 0
    if type(inset) == "table" then x, top, bottom = inset.x or 0, inset.top or 0, inset.bottom or 0 end
    local function piece(name)
        local t = Round(frame, art, name, layer, sublevel)
        t.insetX, t.insetTop, t.insetBottom, t.radius = x, top, bottom, radius
        pieces[#pieces + 1] = t
        return t
    end
    local function between(name, a, from, b, to)
        local t = piece(name)
        t:SetPoint("TOPLEFT", a, from)
        t:SetPoint("BOTTOMRIGHT", b, to)
        return t
    end
    if not radius then
        local l, r = piece("LEFT"), piece("RIGHT")
        between("ACROSS", l, "TOPRIGHT", r, "BOTTOMLEFT")
    else
        local tl, tr, bl, br = piece("TOPLEFT"), piece("TOPRIGHT"), piece("BOTTOMLEFT"), piece("BOTTOMRIGHT")
        between("TOP", tl, "TOPRIGHT", tr, "BOTTOMLEFT")
        between("BOTTOM", bl, "TOPRIGHT", br, "BOTTOMLEFT")
        between("LEFTSIDE", tl, "BOTTOMLEFT", bl, "TOPRIGHT")
        between("RIGHTSIDE", tr, "BOTTOMLEFT", br, "TOPRIGHT")
        if not ring then
            local middle = frame:CreateTexture(nil, layer or "ARTWORK", nil, sublevel)
            middle:SetTexture("Interface\\Buttons\\WHITE8X8")
            middle:SetSnapToPixelGrid(true) -- or it can land a pixel off the snapped corners
            middle:SetPoint("TOPLEFT", tl, "BOTTOMRIGHT")
            middle:SetPoint("BOTTOMRIGHT", br, "TOPLEFT")
            pieces[#pieces + 1] = middle
        end
    end
    frame.hstHasShape = true
    local screen, width, height, scale = ScreenHeight(), frame:GetWidth(), frame:GetHeight(), frame:GetEffectiveScale()
    for i = 1, #pieces do
        if pieces[i].Fit then
            Track(pieces[i], not fixed)
            pieces[i]:Fit(screen, width, height, scale)
        end
    end
    return Painter(pieces), pieces
end

-- A rounded control's look: its fill, and a rim a unit wide around its edge (a pill with no radius), in `layer`
-- (BACKGROUND unless given). Returns setters for the rim and the fill.
function W.Outline(frame, radius, rim, fill, layer, fixed)
    local setFill = W.Round(frame, radius, 0, layer or "BACKGROUND", 0, false, fixed)
    local setRim = W.Round(frame, radius, 0, layer or "BACKGROUND", 1, true, fixed)
    setRim(rim or C.border); setFill(fill or C.pane)
    return setRim, setFill
end

-- Boxes: a fill and a rim a unit wide (either can be nil), square-cornered, or round-cornered in a theme with round
-- boxes, and changing with the theme. W.Box(frame, fill, rim, round, square) fills `frame`; `round` says how round
-- ones look ({ radius =, pill = true, x =, top =, bottom = }: the corners' radius, BOX_RADIUS unless given, or a pill;
-- how far in from the frame's sides, top and bottom, out for less than 0), and `square` how far in square ones are
-- ({ x =, top =, bottom = }).
-- The parts for a shape are made the first time the box shows in it. Returns the box: box:SetFill(color),
-- box:SetRim(color), box:SetShown(shown) (with Show, Hide and IsShown).
local BOX_RADIUS = 8
W.BOX_RADIUS = BOX_RADIUS
local NONE, UNMADE = {}, { textures = {} }
local Box = {}
Box.__index = Box
local boxes = {}

local function BoxParts(box, round)
    local frame, parts, textures = box.frame, {}, {}
    parts.textures = textures
    local function add(list) for i = 1, #list do textures[#textures + 1] = list[i] end end
    if round then
        local shape = box.round
        local radius = not shape.pill and (shape.radius or BOX_RADIUS) + (shape.x or 0) or nil
        if box.fill then
            local set, pieces = W.Round(frame, radius, shape, "BACKGROUND", box.sublevel, false)
            set(box.fill)
            parts.fill = set
            add(pieces)
        end
        if box.rim then
            local set, pieces = W.Round(frame, radius, shape, "BORDER", 0, true)
            set(box.rim)
            parts.rim = set
            add(pieces)
        end
    else
        local inset = box.square
        local x, top, bottom = inset.x or 0, inset.top or 0, inset.bottom or 0
        if box.fill then
            local t = W.Fill(frame, box.fill, "BACKGROUND", box.sublevel)
            t:SetPoint("TOPLEFT", x, -top)
            t:SetPoint("BOTTOMRIGHT", -x, bottom)
            parts.fill = function(c) W.Paint(t, c) end
            textures[#textures + 1] = t
        end
        if box.rim then
            local set, edges = W.Border(frame, box.rim)
            parts.rim = set
            add(edges)
        end
    end
    return parts
end

-- Shows the box in the shape the theme gives it; a hidden box takes it when it next shows. Returns true when it showed
-- the box's parts.
function Box:Shape()
    local round = W.theme.round == true and self.round ~= W.FLAT
    if self.isRound == round then return end
    for _, t in ipairs(self.parts.textures) do t:Hide() end
    if not self.shown then
        self.parts, self.isRound = UNMADE, nil
        return
    end
    self.isRound = round
    local key = round and "roundParts" or "squareParts"
    local parts = self[key]
    if parts then
        if parts.fill then parts.fill(self.fill) end
        if parts.rim then parts.rim(self.rim) end
        for _, t in ipairs(parts.textures) do t:Show() end
    else
        -- New parts are made painted and shown.
        parts = BoxParts(self, round)
        self[key] = parts
    end
    self.parts = parts
    return true
end

function Box:SetFill(color)
    self.fill = color
    if self.parts.fill then self.parts.fill(color) end
end

function Box:SetRim(color)
    self.rim = color
    if self.parts.rim then self.parts.rim(color) end
end

function Box:SetShown(shown)
    shown = shown and true or false
    if shown == self.shown then return end
    self.shown = shown
    if shown and self:Shape() then return end
    for _, t in ipairs(self.parts.textures) do t:SetShown(shown) end
end
function Box:Show() self:SetShown(true) end
function Box:Hide() self:SetShown(false) end
function Box:IsShown() return self.shown end

local function NewBox(frame, fill, rim, round, square, sublevel, shown)
    local box = setmetatable({ frame = frame, fill = fill, rim = rim, round = round or NONE, square = square or NONE,
        sublevel = sublevel or 0, shown = shown, parts = UNMADE }, Box)
    boxes[#boxes + 1] = box
    box:Shape()
    return box
end

-- sublevel: the fill's, in the BACKGROUND layer (0 unless given).
function W.Box(frame, fill, rim, round, square, sublevel)
    return NewBox(frame, fill, rim, round, square, sublevel, true)
end

-- A box's round shape that stays square in every theme: for a tint over square bands (the settings grid's stripes),
-- where a rounded light would sit inside a straight-edged row.
W.FLAT = {}

-- A hover or selection tint: a box with only a fill, hidden, and made the first time it shows.
function W.Tint(frame, color, round, square)
    return NewBox(frame, color, nil, round, square, 0, false)
end

-- Boxes take the new theme's shape before anything else follows a theme change.
table.insert(themed, 1, function() for i = 1, #boxes do boxes[i]:Shape() end end)

-- How far in from a box's corners its straight sides start: where things along its edges begin and end.
function W.Corner() return W.theme.round and BOX_RADIUS or 1 end

-- What a picked card wears besides its C.accent rim and C.chosenFill fill (the theme in use): a softer ring of the
-- accent inside that rim, a whole pixel in, so the rim reads twice as thick; and with `marked`, a check in an accent
-- disc (chosen.mark, for the caller to place over the card's corner), in a ring of the card's picked fill that cuts it
-- out of whatever it overlaps. Hidden, and the ring made the first time it shows: chosen:SetShown(picked).
local CHOSEN_DISC = 18
local Chosen = {}
Chosen.__index = Chosen
function Chosen:SetShown(shown)
    self.ring:SetShown(shown)
    if self.mark then self.mark:SetShown(shown) end
end

function W.Chosen(card, marked)
    local inner = CreateFrame("Frame", nil, card)
    W.Inside(inner, card)
    local chosen = setmetatable({
        ring = NewBox(inner, nil, C.chosenGlow, { radius = BOX_RADIUS - 1 }, nil, 0, false),
    }, Chosen)
    if marked then
        local mark = CreateFrame("Frame", nil, card)
        mark:SetSize(CHOSEN_DISC + 4, CHOSEN_DISC + 4)
        mark:SetFrameLevel(card:GetFrameLevel() + 8)
        mark:Hide()
        W.Dot(mark, CHOSEN_DISC + 4, C.chosenFill, nil, "BACKGROUND"):SetPoint("CENTER")
        W.Dot(mark, CHOSEN_DISC, C.trackOn):SetPoint("CENTER")
        W.PixelIcon(mark, ART .. "Check", 10, C.onAccent, "OVERLAY"):SetPoint("CENTER")
        chosen.mark = mark
    end
    return chosen
end

-- A count in a small pill, as the sidebar shows them. SetText("") or nil hides it, the first call included.
-- b:SetActive(on) gives it the accent, for the row that's chosen.
local BADGE_H, BADGE_PAD = 16, 7
function W.Badge(parent)
    local b = CreateFrame("Frame", nil, parent)
    b:SetHeight(BADGE_H)
    b.fill = W.Round(b)
    b.fill(C.badgeFill)
    b.label = W.Text(b, "GameFontNormalSmall", C.muted, "CENTER")
    -- Flat: a drop shadow smears figures this small.
    b.label:SetShadowOffset(0, 0)
    b.label:SetPoint("CENTER", 0, 0)
    b.text = false -- no text set yet
    b.active = false
    function b:SetActive(on)
        on = on == true
        if on == self.active then return end
        self.active = on
        self.fill(on and C.accentWash or C.badgeFill)
        W.Paint(self.label, on and C.accent or C.muted)
    end
    function b:SetText(text)
        if text == self.text then return end
        self.text = text
        local shown = text ~= nil and text ~= ""
        self:SetShown(shown)
        if not shown then return end
        self.label:SetText(text)
        self:SetWidth(math.max(BADGE_H * 2, math.ceil(self.label:GetStringWidth()) + BADGE_PAD * 2))
    end
    return b
end

---------------------------------------------------------------------------
-- Switch: a pill whose knob slides right when on. A button of its own, so a row
-- can hold one and still be clicked elsewhere; s.onClick runs on a click.
---------------------------------------------------------------------------
local SWITCH_W, SWITCH_H, KNOB = 34, 18, 12
local KNOB_OFF, KNOB_ON, SLIDE = 3, SWITCH_W - 3 - KNOB, 0.12

local function SlideKnob(s, x)
    s.knobX = x
    s.knob:SetPoint("LEFT", x, 0)
end

function W.Switch(parent)
    local s = CreateFrame("Button", nil, parent)
    s:SetSize(SWITCH_W, SWITCH_H)
    -- Made as Paint draws it switched off, unlit and enabled.
    s.SetRim, s.SetTrack = W.Outline(s, nil, C.border, C.trackOff, "ARTWORK", true)
    s.knob = W.Dot(s, KNOB, C.knob, nil, "ARTWORK", 3)
    s.knob:SetPoint("LEFT", KNOB_OFF, 0)
    s.off = false
    s:SetMotionScriptsWhileDisabled(true)
    function s:Paint()
        local on, lit = self.on, self.lit and not self.off
        self.SetRim(lit and (on and C.bright or C.accent) or on and C.trackOn or C.border)
        self.SetTrack(on and C.trackOn or C.trackOff)
        W.Paint(self.knob, on and C.knobOn or C.knob)
    end
    -- Only what changed is set: every settings change refreshes the page. slide moves the knob there, except the
    -- first time (the switch is drawn off until then).
    function s:SetOn(on, slide)
        on = on and true or false
        if on == self.on then return end
        local first = self.on == nil
        self.on = on
        if first and not on then return end
        self:Paint()
        local x = on and KNOB_ON or KNOB_OFF
        -- From where the knob is: a switch flipped again mid-slide turns back from there.
        W.Tween(self, "knob", self.knobX or (on and KNOB_OFF or KNOB_ON), x,
            (slide and animate and not first and self:IsVisible()) and SLIDE or 0, SlideKnob)
    end
    function s:SetLit(lit) self.lit = lit; self:Paint() end
    function s:SetDisabledLook(off)
        off = off and true or false
        if off == self.off then return end
        self.off = off
        self:SetAlpha(off and 0.4 or 1)
        self:SetEnabled(not off)
        self:Paint()
    end
    s:SetScript("OnClick", function(self)
        Play(self.on and "IG_MAINMENU_OPTION_CHECKBOX_OFF" or "IG_MAINMENU_OPTION_CHECKBOX_ON")
        if self.onClick then self.onClick(not self.on) end
    end)
    s:SetScript("OnEnter", function(self)
        self:SetLit(true)
        if self.onEnter then self.onEnter() end
        W.ShowTooltip(self, self.tipTitle, self.tipText)
    end)
    s:SetScript("OnLeave", function(self)
        self:SetLit(false)
        if self.onLeave then self.onLeave() end
        W.HideTooltip(self)
    end)
    return s
end

---------------------------------------------------------------------------
-- Setting rows. A row has its label at the left and its control at the right;
-- pointing at it shows its description in a tooltip. row:Layout(width) places
-- them for that width and returns the row's height; row:SetDisabled(off) dims it.
-- Inside 2-column sections (c.inGrid = true), labels stay single-line with
-- clean ellipsis and surface the full label + description in the hover tooltip.
---------------------------------------------------------------------------
local HEAD, ROW_PAD = 30, 2
W.CONTROL_H = 28

-- How wide a row's control is (adapts seamlessly to both 2-column cells and full-width rows).
function W.ControlWidth(width)
    if width < 460 then
        return math.max(128, math.min(196, math.floor(width * 0.48)))
    end
    return math.max(150, math.min(260, math.floor(width * 0.44)))
end

local function NewRow(parent, kind)
    local c = CreateFrame(kind or "Frame", nil, parent)
    c.label = W.Text(c, "GameFontHighlight", C.text)
    return c
end

-- Places the label for the width, the control taking `control` of it at the right. Returns the row's height.
local function PlaceText(c, width, control, head)
    head = head or HEAD
    local label = c.label
    local leftPad = c.inGrid and 12 or 2
    local rightPad = c.inGrid and 12 or 2
    local maxW = math.max(40, width - control - leftPad - rightPad - 10)
    label:SetWidth(maxW)
    local wrap = not c.inGrid
    if label.hstWrap ~= wrap then label.hstWrap = wrap; label:SetWordWrap(wrap) end
    label:ClearAllPoints()
    local labelHeight = label:GetStringHeight()
    if not c.inGrid and labelHeight > head - 10 then head = labelHeight + 12 end
    label:SetPoint("TOPLEFT", leftPad, -ROW_PAD - (head - labelHeight) / 2)
    return head + ROW_PAD * 2, head
end

-- The row's description (or full label when truncated in a 2-col cell) in a tooltip above it.
local function ShowTip(c)
    local text = c.descText
    local truncated = c.label and c.label.IsTruncated and c.label:IsTruncated()
    if (not text or text == "") and not truncated then return end
    GameTooltip:SetOwner(c, "ANCHOR_NONE")
    GameTooltip:SetPoint("BOTTOMLEFT", c, "TOPLEFT", -6, 2)
    GameTooltip:SetText(c.labelText or "", 1, 1, 1, 1, true)
    if text and text ~= "" then
        GameTooltip:AddLine(text, C.body[1], C.body[2], C.body[3], true)
    end
    GameTooltip:Show()
end

-- Sets the label and description; only text that changed is written.
local function SetTexts(c, label, desc)
    if label ~= c.labelText then c.labelText = label; c.label:SetText(label or "") end
    if desc ~= c.descText then
        c.descText = desc
        if GameTooltip:IsOwned(c) then ShowTip(c) end
    end
end
W.SetTexts = SetTexts

local function DimLabel(c, off)
    W.Paint(c.label, off and C.disabled or (c.lit and C.bright or C.text))
end

-- A row that isn't a button still shows its description while pointed at.
local function Tipped(c)
    c:EnableMouse(true)
    c:SetScript("OnEnter", ShowTip)
    c:SetScript("OnLeave", W.HideTooltip)
end

-- A row that is one big button: hovering lights it, clicking it does what its control does.
-- The light is the row's own width: rows now sit against the card's rim, so one any wider would draw over it,
-- and in two columns over the divider into the row beside it. It's square in every theme, as the rows' stripes are.
local ROW_HOVER = { x = 0 }
local function Clickable(c)
    c.hover = W.Tint(c, C.hover, W.FLAT, ROW_HOVER)
    c:SetMotionScriptsWhileDisabled(true)
    c:SetScript("OnEnter", function(self)
        ShowTip(self)
        if self.off then return end
        self.lit = true
        self.hover:Show()
        DimLabel(self, false)
        if self.OnLit then self:OnLit(true) end
    end)
    c:SetScript("OnLeave", function(self)
        W.HideTooltip(self)
        self.lit = false
        self.hover:Hide()
        DimLabel(self, self.off)
        if self.OnLit then self:OnLit(false) end
    end)
end

-- A row that leads somewhere else, with an arrow at its right; the whole row is the button (c.onClick).
function W.LinkRow(parent)
    local c = NewRow(parent, "Button")
    c.gridCell = true
    Clickable(c)
    c.arrow = W.Chevron(c, 14, C.header)
    c.arrow:SetPoint("TOPRIGHT", -12, -ROW_PAD - (HEAD - 14) / 2)
    c:HookScript("OnEnter", function(self) W.Paint(self.arrow, C.accent) end)
    c:HookScript("OnLeave", function(self) W.Paint(self.arrow, C.header) end)
    c:SetScript("OnClick", function(self)
        Play("IG_CHARACTER_INFO_TAB")
        if self.onClick then self.onClick() end
    end)
    function c:Layout(width) return (PlaceText(self, width, 24)) end
    function c:Refresh() end
    return c
end

-- A switch row; the whole row toggles it.
function W.ToggleRow(parent)
    local c = NewRow(parent, "Button")
    c.gridCell = true
    c.off = false
    Clickable(c)
    c.switch = W.Switch(c)
    c.switch:SetPoint("TOPRIGHT", -12, -ROW_PAD - (HEAD - SWITCH_H) / 2)
    local function toggle(value)
        if c.onToggle then c.onToggle(value) end
    end
    c.switch.onClick = toggle
    c.switch.onEnter = function() c:GetScript("OnEnter")(c) end
    c.switch.onLeave = function() c:GetScript("OnLeave")(c) end
    c:SetScript("OnClick", function(self)
        Play(self.switch.on and "IG_MAINMENU_OPTION_CHECKBOX_OFF" or "IG_MAINMENU_OPTION_CHECKBOX_ON")
        toggle(not self.switch.on)
    end)
    function c:OnLit(lit) self.switch:SetLit(lit) end
    function c:Layout(width) return (PlaceText(self, width, SWITCH_W)) end
    function c:SetValue(on, off)
        self.switch:SetOn(on, true)
        off = off and true or false
        if off == self.off then return end
        self.off = off
        self:SetEnabled(not off)
        self.switch:SetDisabledLook(off)
        if off then self.hover:Hide() end
        DimLabel(self, off)
    end
    return c
end

-- A small field showing a value; typing a new one and pressing Enter sets it (parse returns it, or nil).
local function ValueBox(parent, width)
    local e = CreateFrame("EditBox", nil, parent)
    e:SetSize(width, 22)
    e:SetFontObject("GameFontHighlightSmall")
    e:SetJustifyH("CENTER")
    e:SetTextInsets(6, 6, 0, 0)
    e:SetAutoFocus(false)
    e.SetBorderColor = W.Outline(e, 4, C.inputRim, C.field)
    e:SetScript("OnEditFocusGained", function(self) self.SetBorderColor(C.accent); self:HighlightText() end)
    e:SetScript("OnEditFocusLost", function(self) self.SetBorderColor(C.inputRim); self:SetText(self.shown or "") end)
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    e:SetScript("OnEnterPressed", function(self)
        local text = self:GetText()
        self:ClearFocus()
        if self.onCommit then self.onCommit(text) end
    end)
    function e:SetValueText(text)
        self.shown = text
        if not self:HasFocus() then self:SetText(text) end
    end
    return e
end

---------------------------------------------------------------------------
-- Slider: a stepper at each end and a track between them, filled in the accent up to a round thumb. Pressing the track
-- moves the thumb there and dragging moves it along (following the cursor once a frame, only while dragging); the
-- steppers move it a step. Values snap to steps. s:SetRange(low, high, step), s:SetValue(value) (which doesn't call
-- back), s.onChange(value) for each new value picked, s:SetDisabledLook(off).
---------------------------------------------------------------------------
local THUMB, RAIL, STEPPER_W = 12, 3, 12

local function SnapValue(s, value)
    local steps = math.floor((value - s.low) / s.step + 0.5)
    return math.min(s.high, math.max(s.low, s.low + steps * s.step))
end

-- Puts the thumb and the end of the fill at the value.
local function PlaceThumb(s)
    local width = s.track:GetWidth()
    if not (s.value and width and width > THUMB) then return end
    local span = s.high - s.low
    local x = THUMB / 2 + (span > 0 and (s.value - s.low) / span or 0) * (width - THUMB)
    if x == s.thumbX then return end
    s.thumbX = x
    s.knob:SetPoint("CENTER", s.track, "LEFT", x, 0)
    s.fill:SetWidth(math.max(RAIL, x))
end

-- A stepper dims at the end it can't go past; whatever is pointed at or dragged lights.
local function PaintSlider(s)
    local off = s.off
    W.Paint(s.less.icon, (off or s.value == s.low) and C.disabled or s.less.lit and C.bright or C.header)
    W.Paint(s.more.icon, (off or s.value == s.high) and C.disabled or s.more.lit and C.bright or C.header)
    s.halo:SetShown(not off and (s.lit or s.dragging) == true)
end

local function Pick(s, value)
    value = SnapValue(s, value)
    if value == s.value then return end
    s.value = value
    PlaceThumb(s)
    PaintSlider(s)
    if s.onChange then s.onChange(value) end
end

local function FollowCursor(s)
    local track = s.track
    local left, width = track:GetLeft(), track:GetWidth()
    if not left or width <= THUMB then return end
    local x = GetCursorPosition() / track:GetEffectiveScale()
    local f = math.min(1, math.max(0, (x - left - THUMB / 2) / (width - THUMB)))
    Pick(s, s.low + f * (s.high - s.low))
end

local function StopDrag(s)
    if not s.dragging then return end
    s.dragging = nil
    s:SetScript("OnUpdate", nil)
    PaintSlider(s)
end

local function Stepper(s, direction, step)
    local b = CreateFrame("Button", nil, s)
    b:SetSize(STEPPER_W, 20)
    b.icon = W.Chevron(b, 10, C.header)
    b.icon:SetPoint("CENTER")
    b.icon:Point(direction)
    b:SetScript("OnClick", function()
        if s.off then return end
        Play("U_CHAT_SCROLL_BUTTON")
        Pick(s, (s.value or s.low) + step * s.step)
    end)
    b:SetScript("OnEnter", function(self) self.lit = true; PaintSlider(s) end)
    b:SetScript("OnLeave", function(self) self.lit = nil; PaintSlider(s) end)
    return b
end

function W.Slider(parent)
    local s = CreateFrame("Frame", nil, parent)
    s:SetHeight(20)
    s.low, s.high, s.step, s.off = 0, 1, 1, false
    s.less, s.more = Stepper(s, "LEFT", -1), Stepper(s, "RIGHT", 1)
    s.less:SetPoint("LEFT")
    s.more:SetPoint("RIGHT")
    local track = CreateFrame("Frame", nil, s)
    s.track = track
    track:SetPoint("TOPLEFT", s.less, "TOPRIGHT", 2, 0)
    track:SetPoint("BOTTOMRIGHT", s.more, "BOTTOMLEFT", -2, 0)
    track:EnableMouse(true)
    local rail = CreateFrame("Frame", nil, track)
    rail:SetHeight(RAIL)
    rail:SetPoint("LEFT")
    rail:SetPoint("RIGHT")
    W.Round(rail)(C.trackOff)
    s.fill = CreateFrame("Frame", nil, track)
    s.fill:SetHeight(RAIL)
    s.fill:SetPoint("LEFT")
    s.fill:SetFrameLevel(rail:GetFrameLevel() + 1)
    W.Round(s.fill)(C.trackOn)
    s.knob = CreateFrame("Frame", nil, track)
    s.knob:SetSize(THUMB, THUMB)
    s.knob:SetFrameLevel(rail:GetFrameLevel() + 2)
    s.halo = W.Dot(s.knob, THUMB + 8, C.halo, nil, "BACKGROUND")
    s.halo:SetPoint("CENTER")
    s.halo:Hide()
    W.Dot(s.knob, THUMB, C.thumbOn):SetPoint("CENTER")
    track:SetScript("OnSizeChanged", function() s.thumbX = nil; PlaceThumb(s) end)
    track:SetScript("OnEnter", function() s.lit = true; PaintSlider(s) end)
    track:SetScript("OnLeave", function() s.lit = nil; PaintSlider(s) end)
    track:SetScript("OnMouseDown", function(_, button)
        if button ~= "LeftButton" or s.off then return end
        s.dragging = true
        FollowCursor(s)
        PaintSlider(s)
        s:SetScript("OnUpdate", FollowCursor)
    end)
    track:SetScript("OnMouseUp", function() StopDrag(s) end)
    s:SetScript("OnHide", StopDrag)
    function s:SetRange(low, high, step)
        self.low, self.high, self.step = low, high, step or 1
        self.thumbX = nil
        PlaceThumb(self)
    end
    function s:SetValue(value)
        if value == self.value then return end
        self.value = value
        PlaceThumb(self)
        PaintSlider(self)
    end
    function s:SetDisabledLook(off)
        off = off and true or false
        if off == self.off then return end
        self.off = off
        if off then StopDrag(self) end
        self:SetAlpha(off and 0.4 or 1)
        PaintSlider(self)
    end
    return s
end

-- A slider with a box showing (and taking) the exact value.
local VALUE_W = 46
function W.SliderRow(parent)
    local c = NewRow(parent)
    c.gridCell = true
    Tipped(c)
    c.value = ValueBox(c, VALUE_W)
    c.value:SetPoint("TOPRIGHT", -12, -ROW_PAD - (HEAD - 22) / 2)
    c.value.onCommit = function(text) if c.onText then c.onText(text) end end
    c.slider = W.Slider(c)
    c.slider:SetPoint("RIGHT", c.value, "LEFT", -6, 0)
    c.slider.onChange = function(value) if c.onChange then c.onChange(value) end end
    function c:Setup(low, high, step) self.slider:SetRange(low, high, step) end
    function c:Layout(width)
        local control = W.ControlWidth(width)
        self.slider:SetWidth(control - VALUE_W - 6)
        return (PlaceText(self, width, control))
    end
    function c:SetValue(value, text, off)
        self.slider:SetValue(value)
        if text ~= self.shownText then self.shownText = text; self.value:SetValueText(text) end
        off = off and true or false
        if off == self.off then return end
        self.off = off
        self.slider:SetDisabledLook(off)
        self.value:SetEnabled(not off)
        W.Paint(self.value, off and C.disabled or C.bright)
        DimLabel(self, off)
    end
    return c
end

---------------------------------------------------------------------------
-- Select: a pill showing the chosen entry; clicking it opens a menu of the entries under it. One menu serves every
-- select. It shows MENU_ROWS entries at most, the mouse wheel scrolling the rest, and is filled only when it opens
-- or scrolls. A select's source has getEntries() (values and display order), getValue(), onSelect(key) and,
-- optionally, fontFor(key), a font file to show that entry in. A source that picks several has isChosen(key) instead
-- of getValue(): its menu stays open, and onSelect(key) turns an entry on or off.
---------------------------------------------------------------------------
local SELECT_H, MENU_ROW, MENU_ROWS, MENU_PAD, MENU_RADIUS = W.CONTROL_H, 24, 14, 4, 6
local menu

local function PaintSelect(s)
    local open = menu and menu:IsShown() and menu.owner == s
    -- A select can have a look of its own (source.look: rim, fill, lit, open, chevron), for a window where the
    -- settings window's quiet field would be lost among other parts.
    local look = s.source.look
    s.SetRim(s.off and C.border or (open or s.lit) and C.accent or look and look.rim or C.inputRim)
    if look then s.SetFill(s.off and C.field or open and look.open or s.lit and look.lit or look.fill) end
    W.Paint(s.label, s.off and C.disabled or C.bright)
    W.Paint(s.chevron, s.off and C.disabled or (open or s.lit) and C.accent or look and look.chevron or C.header)
    s.chevron:Point(open and "UP" or "DOWN")
end

-- An entry's font: its own file when it has one that loads, else the menu's.
local function SetEntryFont(row, path)
    if path == row.fontPath then return end
    row.fontPath = path
    local ok, loaded = false, false
    if path then ok, loaded = pcall(row.label.SetFont, row.label, path, menu.fontSize, "") end
    if not (ok and loaded) then row.label:SetFont(menu.fontFile, menu.fontSize, menu.fontFlags) end
end

local function FillMenu()
    local source, values, order = menu.owner.source, menu.values, menu.order
    local isChosen = source.isChosen
    local current = not isChosen and source.getValue()
    for i, row in ipairs(menu.rows) do
        local key = order[menu.offset + i]
        if i > menu.shown or key == nil then
            row:Hide()
        else
            row.key = key
            row.label:SetText(tostring(values[key]))
            SetEntryFont(row, source.fontFor and source.fontFor(key) or nil)
            if isChosen then row.selected = isChosen(key) and true or false else row.selected = key == current end
            row.check:SetShown(row.selected)
            W.Paint(row.label, row.selected and C.accent or row:IsMouseOver() and C.bright or C.text)
            row:Show()
        end
    end
    local hidden = #order - menu.shown
    menu.track:SetShown(hidden > 0)
    if hidden > 0 then
        local trackHeight = menu.shown * MENU_ROW
        local size = math.max(16, trackHeight * menu.shown / #order)
        menu.thumb:SetHeight(size)
        menu.thumb:SetPoint("TOP", menu.track, "TOP", 0, -(trackHeight - size) * menu.offset / hidden)
    end
    -- The row under the pointer may now hold another entry.
    menu.hover:Hide()
    for i = 1, menu.shown do
        local row = menu.rows[i]
        if row:IsShown() and row:IsMouseOver() then row:GetScript("OnEnter")(row) end
    end
end

local function MenuRow(i)
    local row = CreateFrame("Button", nil, menu)
    row:SetHeight(MENU_ROW)
    row:SetPoint("TOPLEFT", MENU_PAD, -MENU_PAD - (i - 1) * MENU_ROW)
    row:SetPoint("TOPRIGHT", -MENU_PAD - 6, -MENU_PAD - (i - 1) * MENU_ROW)
    row:SetFrameLevel(menu:GetFrameLevel() + 2)
    row.check = W.Dot(row, 6, C.accent)
    row.check:SetPoint("LEFT", 8, 0)
    row.label = W.Text(row, "GameFontHighlight", C.text)
    row.label:SetPoint("LEFT", 20, 0)
    row.label:SetPoint("RIGHT", -6, 0)
    row.label:SetWordWrap(false)
    row:SetScript("OnEnter", function(self)
        menu.hover:ClearAllPoints()
        menu.hover:SetAllPoints(self)
        menu.hover:Show()
        if not self.selected then W.Paint(self.label, C.bright) end
    end)
    row:SetScript("OnLeave", function(self)
        menu.hover:Hide()
        if not self.selected then W.Paint(self.label, C.text) end
    end)
    row:SetScript("OnClick", function(self)
        Play("U_CHAT_SCROLL_BUTTON")
        local source = menu.owner.source
        if source.isChosen then
            source.onSelect(self.key)
            FillMenu()
            return
        end
        menu:Hide()
        if source.onSelect then source.onSelect(self.key) end
    end)
    row:EnableMouseWheel(true)
    row:SetScript("OnMouseWheel", function(_, delta) menu:GetScript("OnMouseWheel")(menu, delta) end)
    return row
end

local function CreateMenu()
    menu = CreateFrame("Frame", nil, UIParent)
    menu:SetFrameStrata("FULLSCREEN_DIALOG")
    menu:SetToplevel(true)
    menu:SetClampedToScreen(true)
    menu:EnableMouse(true)
    menu:EnableMouseWheel(true)
    menu:Hide()
    W.Outline(menu, MENU_RADIUS, C.line, C.pane)
    menu.fontFile, menu.fontSize, menu.fontFlags = GameFontHighlight:GetFont()
    menu.hover = CreateFrame("Frame", nil, menu)
    menu.hover:SetFrameLevel(menu:GetFrameLevel() + 1)
    W.Round(menu.hover, 4, 0, "BACKGROUND")(C.menuHover)
    menu.hover:Hide()
    menu.track = CreateFrame("Frame", nil, menu)
    menu.track:SetWidth(3)
    menu.track:SetPoint("TOPRIGHT", -MENU_PAD - 1, -MENU_PAD)
    menu.track:SetPoint("BOTTOMRIGHT", -MENU_PAD - 1, MENU_PAD)
    menu.thumb = CreateFrame("Frame", nil, menu.track)
    menu.thumb:SetWidth(3)
    W.Round(menu.thumb, 1.5, 0)(C.line)
    menu.rows = {}
    for i = 1, MENU_ROWS do menu.rows[i] = MenuRow(i) end
    menu:SetScript("OnMouseWheel", function(self, delta)
        local offset = math.max(0, math.min(#self.order - self.shown, self.offset - delta * 3))
        if offset ~= self.offset then self.offset = offset; FillMenu() end
    end)
    -- A click anywhere else closes it; a click on its select closes it there (see the select's OnClick).
    menu:SetScript("OnEvent", function(self)
        if not self:IsMouseOver() and not self.owner:IsMouseOver() then self:Hide() end
    end)
    menu:SetScript("OnShow", function(self) self:RegisterEvent("GLOBAL_MOUSE_DOWN") end)
    menu:SetScript("OnHide", function(self)
        W.CancelTween(self, "unroll", true)
        self:UnregisterEvent("GLOBAL_MOUSE_DOWN")
        local owner = self.owner
        if owner then PaintSelect(owner) end
    end)
end

local function OpenMenu(s)
    if not menu then CreateMenu() end
    local values, order = s.source.getEntries()
    local previous = menu:IsShown() and menu.owner
    menu.owner, menu.values, menu.order = s, values, order
    if previous and previous ~= s then PaintSelect(previous) end
    menu.shown = math.min(#order, MENU_ROWS)
    -- Opened at the chosen entry.
    local current, at = s.source.getValue and s.source.getValue(), 1
    for i, key in ipairs(order) do if key == current then at = i; break end end
    menu.offset = math.max(0, math.min(#order - menu.shown, at - math.ceil(menu.shown / 2)))
    -- As big as the select, wherever the window is scaled; under it, or over it when there's no room below.
    local scale = s:GetEffectiveScale() / UIParent:GetEffectiveScale()
    menu:SetScale(scale)
    W.FitIcons(menu)
    local height = math.max(1, menu.shown) * MENU_ROW + MENU_PAD * 2
    menu:SetSize(s:GetWidth(), height)
    menu:ClearAllPoints()
    local bottom = (s:GetBottom() or 0) * s:GetEffectiveScale() / menu:GetEffectiveScale()
    if bottom - height - 4 < 0 then
        menu:SetPoint("BOTTOMLEFT", s, "TOPLEFT", 0, 3)
    else
        menu:SetPoint("TOPLEFT", s, "BOTTOMLEFT", 0, -3)
    end
    menu:Show()
    menu:Raise()
    FillMenu()
    PaintSelect(s)
    W.Unroll(menu, height, 0.16)
end

function W.Select(parent, source)
    local s = CreateFrame("Button", nil, parent)
    s.source = source
    s:SetHeight(SELECT_H)
    local look = source.look
    -- Shaped as a text field is (K.Input, W.PillInput): 5-unit corners in a round theme, square in a square one.
    local box = W.Box(s, look and look.fill or C.field, look and look.rim or C.inputRim, { radius = 5 })
    s.SetRim = function(color) box:SetRim(color) end
    s.SetFill = function(color) box:SetFill(color) end
    s.label = W.Text(s, "GameFontHighlight", C.bright)
    s.label:SetPoint("LEFT", 12, 0)
    s.label:SetPoint("RIGHT", -28, 0)
    s.label:SetWordWrap(false)
    s.chevron = W.Chevron(s, 12, look and look.chevron or C.header)
    s.chevron:SetPoint("RIGHT", -10, 0)
    s:SetMotionScriptsWhileDisabled(true)
    s:SetScript("OnEnter", function(self) self.lit = true; PaintSelect(self) end)
    s:SetScript("OnLeave", function(self) self.lit = false; PaintSelect(self) end)
    s:SetScript("OnClick", function(self)
        Play("IG_MAINMENU_OPTION_CHECKBOX_ON")
        if menu and menu:IsShown() and menu.owner == self then menu:Hide() else OpenMenu(self) end
    end)
    s:SetScript("OnHide", function(self) if menu and menu.owner == self then menu:Hide() end end)
    function s:SetText(text) self.label:SetText(text or "") end
    function s:SetDisabledLook(off)
        self.off = off
        self:SetEnabled(not off)
        if off and menu and menu.owner == self then menu:Hide() end
        PaintSelect(self)
    end
    -- Made as PaintSelect draws it while closed, unlit and enabled.
    s.off = false
    s.chevron:Point("DOWN")
    return s
end

-- A select row. Its source is the row: set getEntries, getValue, onSelect and fontFor on it (see W.Select).
function W.DropdownRow(parent)
    local c = NewRow(parent)
    c.gridCell = true
    c.off = false
    Tipped(c)
    c.dropdown = W.Select(c, c)
    c.dropdown:SetPoint("TOPRIGHT", -12, -ROW_PAD - (HEAD - SELECT_H) / 2)
    function c:Layout(width)
        local control = W.ControlWidth(width)
        self.dropdown:SetWidth(control)
        return (PlaceText(self, width, control))
    end
    function c:SetValue(text, off)
        off = off and true or false
        self.dropdown:SetText(text)
        if off ~= self.off then self.dropdown:SetDisabledLook(off) end
        self.off = off
        DimLabel(self, off)
    end
    return c
end

-- The color picker edit in progress. Blizzard's picker keeps calling back (live changes, and cancel, which puts
-- the old color back) until it closes, so an edit is numbered and a callback from an ended edit does nothing.
local colorEdit, colorEditFunc = 0, nil

-- Ends the open color picker edit, keeping the changes made so far, and closes the picker if it's showing it.
-- Profile changes call this, so an open picker can't write into a profile it wasn't opened for.
function W.EndColorEdit()
    colorEdit = colorEdit + 1
    local picker = ColorPickerFrame
    if colorEditFunc and picker and picker.IsShown and picker:IsShown() and picker.swatchFunc == colorEditFunc then picker:Hide() end
    colorEditFunc = nil
end

-- A color swatch over a checkerboard (so opacity shows); the whole row opens Blizzard's color picker.
function W.ColorRow(parent)
    local c = NewRow(parent, "Button")
    c.gridCell = true
    Clickable(c)
    c.swatch = CreateFrame("Frame", nil, c)
    c.swatch:SetSize(38, 20)
    c.swatch:SetPoint("TOPRIGHT", -12, -ROW_PAD - (HEAD - 20) / 2)
    W.Fill(c.swatch, { 0.5, 0.5, 0.5, 1 }):SetAllPoints()
    for i = 0, 3 do
        local square = W.Fill(c.swatch, { 0.85, 0.85, 0.85, 1 }, "BACKGROUND", 1)
        square:SetSize(9.5, 9)
        square:SetPoint("TOPLEFT", i * 9.5, i % 2 == 0 and 0 or -9)
    end
    c.color = c.swatch:CreateTexture(nil, "ARTWORK")
    c.color:SetAllPoints()
    c.swatch.SetBorderColor = W.Border(c.swatch, C.line, "OVERLAY")
    function c:OnLit(lit) self.swatch.SetBorderColor(lit and C.accent or C.line) end
    c:SetScript("OnClick", function(self)
        local r, g, b, a = unpack(self.rgba)
        W.EndColorEdit()
        local edit = colorEdit
        -- The picker reports each change through both its color and opacity callbacks, and reports while it opens;
        -- only real changes are written, once.
        local written, opening = { r, g, b, a }, true
        local function set(nr, ng, nb, na)
            if edit ~= colorEdit or opening or not self.onChange then return end
            if nr == written[1] and ng == written[2] and nb == written[3] and na == written[4] then return end
            written[1], written[2], written[3], written[4] = nr, ng, nb, na
            self.onChange(nr, ng, nb, na)
        end
        local function changed()
            local nr, ng, nb = ColorPickerFrame:GetColorRGB()
            set(nr, ng, nb, self.hasAlpha and ColorPickerFrame:GetColorAlpha() or a)
        end
        colorEditFunc = changed
        ColorPickerFrame:SetupColorPickerAndShow({
            r = r, g = g, b = b, opacity = a, hasOpacity = self.hasAlpha,
            swatchFunc = changed, opacityFunc = changed,
            cancelFunc = function() set(r, g, b, a) end,
        })
        opening = false
    end)
    c.rgba = {}
    function c:Layout(width) return (PlaceText(self, width, 38)) end
    -- Only what changed is set: every settings change refreshes the page.
    function c:SetValue(r, g, b, a, off)
        local rgba = self.rgba
        a = a or 1
        if r ~= rgba[1] or g ~= rgba[2] or b ~= rgba[3] or a ~= rgba[4] then
            rgba[1], rgba[2], rgba[3], rgba[4] = r, g, b, a
            self.color:SetColorTexture(r, g, b, a)
        end
        off = off and true or false
        if off == self.off then return end
        self:SetEnabled(not off)
        self.swatch:SetAlpha(off and 0.45 or 1)
        self.off = off
        if off then self.hover:Hide() end
        DimLabel(self, off)
    end
    return c
end

-- What W.InputRow and W.TextAreaRow share: row.hstEdit is the edit box (its .hstRow the row), row.hstRim sets the
-- border's color. The border lights while the box has the focus or holds an unsaved edit.
do
    local function EditDirty(c) return c.hstEdit:GetText() ~= (c.saved or "") end
    local function EditPaint(c) c.hstRim((c.hstEdit:HasFocus() or EditDirty(c)) and C.accent or C.inputRim) end
    local function EditFocus(e) EditPaint(e.hstRow) end
    local function EditChanged(e, userInput)
        local c = e.hstRow
        EditPaint(c)
        if userInput and c.hstOnEdit then c.hstOnEdit(e:GetText()) end
    end
    local function EditEscape(e)
        e:SetText(e.hstRow.saved or "")
        e:ClearFocus()
    end
    local function EditEnter(e)
        if e.hstMultiline and IsShiftKeyDown() then return e:Insert("\n") end
        e:ClearFocus()
        local c = e.hstRow
        if c.onCommit then c.onCommit(e:GetText()) end
    end
    -- An unsaved edit stays (its border lit) until Enter or Escape, unless the setting itself changed meanwhile. A live
    -- row's edits are already saved, so it only follows changes made elsewhere (emptied once used).
    local function EditSetValue(self, text, off)
        local e, saved = self.hstEdit, text or ""
        local kept
        if self.live then kept = e:GetText() == saved else kept = e:HasFocus() or (saved == self.saved and EditDirty(self)) end
        self.saved = saved
        if not kept then e:SetText(saved) end
        off = off and true or false
        if off ~= self.off then
            e:SetEnabled(not off)
            W.Paint(e, off and C.disabled or C.bright)
            self.off = off
            DimLabel(self, off)
        end
        EditPaint(self)
    end
    -- Enter applies (Shift+Enter starts a new line when multiline), Escape reverts; onEdit makes the row live.
    local function WireEdit(c, e, rim, onEdit, multiline)
        c.hstEdit, c.hstRim, c.hstOnEdit, e.hstRow, e.hstMultiline = e, rim, onEdit, c, multiline
        if onEdit then c.live = true end
        e:SetScript("OnEditFocusGained", EditFocus)
        e:SetScript("OnEditFocusLost", EditFocus)
        e:SetScript("OnTextChanged", EditChanged)
        e:SetScript("OnEscapePressed", EditEscape)
        e:SetScript("OnEnterPressed", EditEnter)
        c.SetValue = EditSetValue
    end

    -- A text field. Enter applies, Escape reverts; unsaved edits light the border. A full row has the field under the
    -- label, across the row. Given onEdit, the row is live: onEdit(text) gets each change as it's typed or pasted, and the
    -- field takes text of any length.
    function W.InputRow(parent, full, onEdit)
        local c = NewRow(parent)
        if not full then c.gridCell = true end
        Tipped(c)
        local e = CreateFrame("EditBox", nil, c)
        e:SetHeight(24)
        e:SetFontObject("ChatFontNormal")
        e:SetTextInsets(10, 10, 0, 0)
        e:SetAutoFocus(false)
        e.SetBorderColor = W.Outline(e, 5, C.inputRim, C.field)
        WireEdit(c, e, e.SetBorderColor, onEdit)
        if onEdit then e:SetMaxLetters(0) end
        function c:Layout(width)
            e:ClearAllPoints()
            if not full then
                local control = W.ControlWidth(width)
                e:SetWidth(control)
                e:SetPoint("TOPRIGHT", -12, -ROW_PAD - (HEAD - 24) / 2)
                return (PlaceText(self, width, control))
            end
            -- The label alone on the first line, the field under it.
            local _, head = PlaceText(self, width, 0, 22)
            e:SetPoint("TOPLEFT", 12, -ROW_PAD - head)
            e:SetPoint("TOPRIGHT", -12, -ROW_PAD - head)
            return ROW_PAD * 2 + head + 28
        end
        return c
    end

    -- A text box `lines` lines tall (3 unless given) for long text, such as word lists: the label above it, the text
    -- wrapping inside it and scrolling past that. Enter applies, Shift+Enter starts a new line, Escape reverts; unsaved
    -- edits light the border. It takes text of any length. Given onEdit, the box is live, as W.InputRow's is.
    function W.TextAreaRow(parent, lines, onEdit)
        local c = NewRow(parent)
        Tipped(c)
        local box = CreateFrame("Frame", nil, c)
        box.SetBorderColor = W.Outline(box, 7, C.inputRim, C.field)
        local area = W.ScrollArea(box)
        area:SetPoint("TOPLEFT", 11, -5)
        area:SetPoint("BOTTOMRIGHT", -14, 5)
        area:EnableMouseWheel(false)
        local e = CreateFrame("EditBox", nil, area.child)
        e:SetPoint("TOPLEFT")
        e:SetPoint("TOPRIGHT")
        e:SetMultiLine(true)
        e:SetMaxLetters(0)
        e:SetFontObject("ChatFontNormal")
        e:SetAutoFocus(false)
        local _, size = e:GetFont()
        local line = math.floor((size or 14) + 2.5)
        box:SetHeight((lines or 3) * line + 10)
        -- Keeps the cursor in view as it moves or the text grows.
        local function follow()
            if not (e:HasFocus() and c.cursorY) then return end
            local top, view, scroll = -c.cursorY, area:GetHeight(), area:GetVerticalScroll()
            if top < scroll then area:ScrollTo(top)
            elseif top + c.cursorH > scroll + view then area:ScrollTo(top + c.cursorH - view) end
        end
        e:SetScript("OnCursorChanged", function(_, _, y, _, h) c.cursorY, c.cursorH = y, h; follow() end)
        e:SetScript("OnSizeChanged", function(_, _, height)
            area:SetContentHeight(height)
            -- The wheel scrolls the page around the box unless the box has text to scroll.
            area:EnableMouseWheel(area:GetVerticalScrollRange() > 0.5)
            follow()
        end)
        area:SetScript("OnMouseWheel", function(self, delta) self:ScrollTo(self:GetVerticalScroll() - delta * line * 2) end)
        WireEdit(c, e, box.SetBorderColor, onEdit, true)
        -- Clicking the box under the text puts the cursor at its end.
        box:EnableMouse(true)
        box:SetScript("OnMouseDown", function()
            if c.off then return end
            e:SetFocus()
            e:SetCursorPosition(#e:GetText())
        end)
        function c:Layout(width)
            -- The label alone on the first line, the box under it.
            local _, head = PlaceText(self, width, 0, 22)
            local tall = box:GetHeight()
            box:ClearAllPoints()
            box:SetPoint("TOPLEFT", 0, -ROW_PAD - head)
            box:SetPoint("TOPRIGHT", -2, -ROW_PAD - head)
            return ROW_PAD * 2 + head + tall + 4
        end
        return c
    end
end

-- A filled button's text is set again a frame after it's made (see W.Button): one timer does it for every button made
-- in that frame.
local relabel, relabelQueued = {}, false
local function Relabel()
    relabelQueued = false
    for i = 1, #relabel do
        local label = relabel[i]
        relabel[i] = nil
        local shown = label:GetText()
        label:SetText("")
        label:SetText(shown)
    end
end

-- A flat button; "primary" ones are filled with the accent color. In `colors` (W.C unless given, W.INGAME in windows
-- shown in play). artPath: a W.PixelIcon before its text, in the text's color.
local BUTTON_ICON = 14
function W.Button(parent, text, style, colors, artPath)
    local C = colors or C
    local primary = style == "primary"
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(W.CONTROL_H)
    -- Tactile button with crisp resting rim and luminance-aware primary ink.
    local fill = primary and C.primaryFill or C.pane
    local lit = primary and C.primaryFillLit or C.buttonLit
    local restRim = primary and C.accent or C.btnRim or C.line
    b.SetBorderColor, b.SetFill = W.Outline(b, 5, restRim, fill)
    local color = primary and C.onPrimary or C.text
    -- Where the text starts: past the icon, when there is one.
    local left = 12
    if artPath then
        b.icon = W.PixelIcon(b, artPath, BUTTON_ICON, color)
        b.icon:SetPoint("LEFT", 12, 0)
        left = 12 + BUTTON_ICON + 6
    end
    b.label = W.Text(b, "GameFontNormal", color, "CENTER")
    b.label:SetPoint("LEFT", left, 0)
    b.label:SetPoint("RIGHT", -12, 0)
    b.label:SetWordWrap(false)
    -- Dark text on the accent fill: without the font's shadow (or an outline another addon gives it), which would smear it.
    if primary then
        local file, size
        if GameFontNormal then file, size = GameFontNormal:GetFont() end
        if file and size then ns.SetFont(b.label, file, size, "") end
        b.label:SetShadowColor(0, 0, 0, 0)
        b.label:SetShadowOffset(0, 0)
    end
    -- After the font: text set before a font change can stay blank until it's set again.
    b.label:SetText(text or "")
    if primary then
        relabel[#relabel + 1] = b.label
        if not relabelQueued then
            relabelQueued = true
            C_Timer.After(0, Relabel)
        end
    end
    b:SetMotionScriptsWhileDisabled(true)
    -- The label and the icon take the same color.
    local function ink(self, c)
        W.Paint(self.label, c)
        if self.icon then W.Paint(self.icon, c) end
    end
    b:SetScript("OnEnter", function(self)
        if self:IsEnabled() then
            self.SetFill(lit); self.SetBorderColor(primary and C.bright or C.accent)
            if not primary then ink(self, C.bright) end
        end
        W.ShowTooltip(self, self.tipTitle, self.tipText)
    end)
    b:SetScript("OnLeave", function(self)
        self.SetFill(fill); self.SetBorderColor(restRim)
        ink(self, self:IsEnabled() and color or C.disabled)
        W.HideTooltip(self)
    end)
    b:SetScript("OnMouseDown", function(self) if self:IsEnabled() then self.label:SetPoint("LEFT", left + 1, -1) end end)
    b:SetScript("OnMouseUp", function(self) self.label:SetPoint("LEFT", left, 0) end)
    function b:SetDisabled(disabled)
        self:SetEnabled(not disabled)
        self:SetAlpha(disabled and 0.6 or 1)
        ink(self, disabled and C.disabled or color)
    end
    -- Fits the button to its text (and icon).
    -- Unbounded: the label is pinned to the button's sides, so its plain string width depends on the button's
    -- current width (and whether it's laid out yet).
    function b:Fit(least)
        local label = self.label
        local width = label.GetUnboundedStringWidth and label:GetUnboundedStringWidth() or label:GetStringWidth()
        self:SetWidth(math.max(least or 90, math.floor(width + 30 + left - 12)))
    end
    return b
end

-- A settings section container. When given a title, renders a section header ABOVE a rounded dark
-- body container (`card.body`) that owns pooled alternating band stripes and 1px vertical center dividers.
-- Without a title (live preview dock, off-overlay, loose controls), wraps the frame directly as a clean matte card.
function W.Card(parent, title)
    local card = CreateFrame("Frame", nil, parent)
    if title and title ~= "" then
        card.title = W.Text(card, "GameFontNormalSmall", C.header)
        card.title:SetPoint("TOPLEFT", 2, -2)
        card.title:SetText(title)
        local body = CreateFrame("Frame", nil, card)
        body:SetPoint("TOPLEFT", 0, -22)
        body:SetPoint("BOTTOMRIGHT", 0, 0)
        card.body = body
        card.box = W.Box(body, C.card, C.border)
    else
        card.body = card
        card.box = W.Box(card, C.card, C.border)
    end
    return card
end

-- How long a scroll area's glide takes, in seconds.
local GLIDE = 0.3

-- Scroll frame with a slim draggable thumb. Content goes in area.child; call area:SetContentHeight.
function W.ScrollArea(parent)
    local area = CreateFrame("ScrollFrame", nil, parent)
    area.child = CreateFrame("Frame", nil, area)
    area.child:SetSize(1, 1)
    area:SetScrollChild(area.child)
    area:EnableMouseWheel(true)
    local track = CreateFrame("Frame", nil, parent)
    track:SetWidth(5)
    track:SetPoint("TOPLEFT", area, "TOPRIGHT", 4, -2)
    track:SetPoint("BOTTOMLEFT", area, "BOTTOMRIGHT", 4, 2)
    W.Fill(track, { 1, 1, 1, 0.04 }):SetAllPoints()
    local thumb = CreateFrame("Frame", nil, track)
    thumb:SetWidth(5)
    thumb.texture = W.Fill(thumb, C.thumb)
    thumb.texture:SetAllPoints()
    thumb:EnableMouse(true)
    area.track, area.thumb = track, thumb
    function area:ScrollTo(offset)
        local range = self:GetVerticalScrollRange()
        self:SetVerticalScroll(math.max(0, math.min(range, offset)))
    end
    -- Glides to an offset, easing out, with a frame handler only while it moves. The wheel and the thumb stop it.
    local glideFrom, glideTo, glideTime
    local function glide(self, elapsed)
        glideTime = glideTime + elapsed
        local t = math.min(1, glideTime / GLIDE)
        self:SetVerticalScroll(glideFrom + (glideTo - glideFrom) * (1 - (1 - t) ^ 3))
        if t == 1 then self:SetScript("OnUpdate", nil) end
    end
    function area:GlideTo(offset)
        local range = self:GetVerticalScrollRange()
        glideFrom, glideTo, glideTime = self:GetVerticalScroll(), math.max(0, math.min(range, offset)), 0
        self:SetScript("OnUpdate", math.abs(glideTo - glideFrom) >= 1 and glide or nil)
    end
    -- The wheel or the thumb took over: onUserScroll, when set, hears of it.
    local function taken()
        area:SetScript("OnUpdate", nil)
        if area.onUserScroll then area.onUserScroll() end
    end
    function area:UpdateThumb()
        local range, height = self:GetVerticalScrollRange(), self:GetHeight()
        track:SetShown(self:IsShown() and range > 0.5)
        if range <= 0.5 then return end
        local trackHeight = track:GetHeight()
        local size = math.max(24, trackHeight * height / (height + range))
        thumb:SetHeight(size)
        thumb:ClearAllPoints()
        thumb:SetPoint("TOP", track, "TOP", 0, -(trackHeight - size) * self:GetVerticalScroll() / range)
    end
    -- UpdateScrollChildRect makes the game measure everything in the content there and then: 20 ms for the settings
    -- window's list of tweaks. A layout that keeps the height (a window resized only wider or narrower, every frame
    -- of the drag) has nothing to measure; the area's own height changing is OnScrollRangeChanged's.
    function area:SetContentHeight(height)
        height = math.max(1, height)
        if height == self.contentHeight then return end
        self.contentHeight = height
        self.child:SetHeight(height)
        self:UpdateScrollChildRect()
        self:ScrollTo(self:GetVerticalScroll())
        self:UpdateThumb()
    end
    area:SetScript("OnMouseWheel", function(self, delta)
        taken()
        self:ScrollTo(self:GetVerticalScroll() - delta * 60)
    end)
    area:SetScript("OnVerticalScroll", function(self)
        self:UpdateThumb()
        if self.onScroll then self.onScroll() end
    end)
    -- A taller area has less to scroll: a list scrolled past its new end comes back to it.
    area:SetScript("OnScrollRangeChanged", function(self)
        local range = self:GetVerticalScrollRange()
        if self:GetVerticalScroll() > range then self:SetVerticalScroll(range) end
        self:UpdateThumb()
    end)
    area:SetScript("OnSizeChanged", function(self, width) self.child:SetWidth(width); self:UpdateThumb() end)
    area:SetScript("OnShow", function(self) self:UpdateThumb() end)
    area:SetScript("OnHide", function(self)
        track:Hide()
        -- A glide cut short ends where it was going.
        if self:GetScript("OnUpdate") then self:SetScript("OnUpdate", nil); self:ScrollTo(glideTo) end
    end)
    thumb:SetScript("OnMouseDown", function(self)
        taken()
        local _, cursorY = GetCursorPosition()
        local startY, startScroll, scale = cursorY, area:GetVerticalScroll(), self:GetEffectiveScale()
        self:SetScript("OnUpdate", function()
            local _, y = GetCursorPosition()
            local free = track:GetHeight() - self:GetHeight()
            if free <= 0 then return end
            area:ScrollTo(startScroll + (startY - y) / scale * area:GetVerticalScrollRange() / free)
        end)
    end)
    thumb:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
    thumb:SetScript("OnHide", function(self) self:SetScript("OnUpdate", nil) end)
    return area
end

---------------------------------------------------------------------------
-- Sketches of the game's own UI for module previews. A preview area is 256 x 136.
---------------------------------------------------------------------------
W.PREVIEW_WIDTH, W.PREVIEW_HEIGHT = 256, 136

-- A region's height in its parent's units; text by its wrapped lines.
local function Tall(region)
    if region.GetStringHeight then return region:GetStringHeight() end
    return region:GetHeight() * region:GetScale()
end

-- Stacks a preview's parts top to bottom, centered in the preview: parts alternate regions and the gaps below
-- them ({ region, gap, region }). Call it again after a text changes its line count.
function W.Column(frame, parts)
    local total = 0
    for i, part in ipairs(parts) do total = total + (i % 2 == 1 and Tall(part) or part) end
    local y = -(W.PREVIEW_HEIGHT - total) / 2
    for i = 1, #parts, 2 do
        local region = parts[i]
        local scale = region.GetStringHeight and 1 or region:GetScale()
        region:ClearAllPoints()
        region:SetPoint("TOP", frame, "TOP", 0, y / scale)
        y = y - Tall(region) - (parts[i + 1] or 0)
    end
end

local SKETCH, SKETCH_EDGE, GOLD = { 0.02, 0.02, 0.02, 0.95 }, { 0.35, 0.35, 0.35, 1 }, { 1, 0.82, 0 }
local BUTTON_ART = { 0, 0.625, 0, 0.6875 } -- the 80 x 22 button inside Blizzard's 128 x 32 texture

-- A dark game panel, like a menu or tooltip.
function W.Panel(parent, width, height)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetSize(width, height)
    W.Fill(panel, SKETCH):SetAllPoints()
    W.Border(panel, SKETCH_EDGE)
    return panel
end

function W.Icon(parent, texture, size, layer)
    local icon = parent:CreateTexture(nil, layer or "ARTWORK")
    icon:SetSize(size, size)
    icon:SetTexture(texture)
    return icon
end

-- Money as digits with a coin texture after each: "47 [g] 21 [s] 14 [c]". Coins in text can't be sized or placed on
-- WoW Forever (the client draws them at the font's height, below the digits' middle), so these are textures, as tall
-- as the digits and centered on them. The frame is as wide as what it shows, so it anchors like a font string.
-- From the largest coin that isn't zero down, every coin shows, those after it with two digits ("1g 00s 50c"); copper
-- alone shows for nothing at all. SetMoney(copper, prefix, suffix) puts
-- text before ("+", "Materials: ") and after (" a day"); SetMoney(nil) shows nothing. SetColor paints it all, and
-- SetFont(path, height, flags) / SetShadowOffset follow the font string calls. W.SetMoneyLetters(true) draws every
-- one as letters instead ("47g 21s 14c", as ns.Money writes it), the settings window's "Money as letters".
local COINS = { "Interface\\MoneyFrame\\UI-GoldIcon", "Interface\\MoneyFrame\\UI-SilverIcon", "Interface\\MoneyFrame\\UI-CopperIcon" }
local COIN_GAP, GROUP_GAP = 1, 4
local moneyLetters = false
local moneyTexts = setmetatable({}, { __mode = "k" })
-- Digit widths by font, shared by every widget: "47" is as wide under one bag slot as under the next.
local MONEY_WIDTHS = {}
-- "00" to "99", for a coin after a larger one: built once, so a redraw makes no strings.
local TWO_DIGITS = {}
for i = 0, 99 do TWO_DIGITS[i] = string.format("%02d", i) end
function W.SetMoneyLetters(on)
    on = on == true
    if moneyLetters == on then return end
    moneyLetters = on
    for f in pairs(moneyTexts) do
        if f.copper ~= false then f:SetMoney(f.copper, f.shownPrefix, f.shownSuffix) end
    end
end
function W.MoneyText(parent, font, color)
    local f = CreateFrame("Frame", nil, parent)
    moneyTexts[f] = true
    local digits, coins, texts = {}, {}, {}
    for i = 1, 5 do
        local fs = f:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
        fs:SetJustifyH("RIGHT")
        if color then W.Paint(fs, color) end
        texts[i] = fs
        if i <= 3 then
            local coin = f:CreateTexture(nil, "ARTWORK")
            coin:SetTexture(COINS[i])
            digits[i], coins[i] = fs, coin
        end
    end
    local before, after = texts[4], texts[5]
    -- Every piece remembers what it shows and where, so a redraw only touches what changed: a price under a bag slot
    -- changes with every bag event, and the texts' widths are measured once per text.
    local amounts, shown, textAt, widthAt, visible, xAt = { 0, 0, 0 }, {}, {}, {}, {}, {}
    local size, lift, widths
    local function Fit()
        local path, height, flags = digits[1]:GetFont()
        height = height or 12
        local key = (path or "") .. ":" .. height .. ":" .. (flags or "")
        widths = MONEY_WIDTHS[key]
        if not widths then widths = {}; MONEY_WIDTHS[key] = widths end
        size, lift = math.floor(height * 0.9 + 0.5), math.floor(height * 0.1 + 0.5)
        for i = 1, 3 do coins[i]:SetSize(size, size) end
        f:SetHeight(height)
        wipe(textAt) -- measured and placed again on the next SetMoney
        wipe(xAt)
        f.copper = false
    end
    Fit()
    f:SetWidth(1)
    local function Place(i, region, x, y)
        if xAt[i] ~= x then
            xAt[i] = x
            region:SetPoint("RIGHT", f, "RIGHT", -x, y or 0)
        end
    end
    local function Text(i, text)
        if textAt[i] ~= text then
            textAt[i] = text
            texts[i]:SetText(text)
            local width = widths[text]
            if not width then
                width = math.ceil(texts[i]:GetStringWidth())
                -- Amounts under 1000 and two-digit coins are few; prefixes, suffixes and big gold are measured each
                -- time they change.
                if type(text) == "number" and text < 1000 or TWO_DIGITS[tonumber(text)] == text then
                    widths[text] = width
                end
            end
            widthAt[i] = width
        end
        return widthAt[i]
    end
    local function Shown(i, region, on)
        if visible[i] ~= on then
            visible[i] = on
            region:SetShown(on)
        end
    end
    function f:SetMoney(copper, prefix, suffix)
        if copper ~= nil then copper = math.floor(copper) end
        if prefix == "" then prefix = nil end
        if suffix == "" then suffix = nil end
        if self.copper == copper and self.shownPrefix == prefix and self.shownSuffix == suffix
            and self.letters == moneyLetters then return end
        self.copper, self.shownPrefix, self.shownSuffix, self.letters = copper, prefix, suffix, moneyLetters
        local x = 0
        if moneyLetters then
            for i = 1, 3 do
                Shown(i, digits[i], false)
                Shown(i + 5, coins[i], false)
            end
            Shown(5, after, false)
            Place(4, before, 0)
            x = Text(4, (prefix or "") .. (copper and ns.Money(copper) or "") .. (suffix or ""))
            Shown(4, before, true)
        else
            -- Laid out from the right edge, so a hidden coin leaves no gap.
            Shown(5, after, suffix ~= nil)
            if suffix then
                Place(5, after, 0)
                x = Text(5, suffix)
            end
            if copper then
                amounts[1], amounts[2], amounts[3] = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
                shown[1] = amounts[1] > 0
                shown[2] = shown[1] or amounts[2] > 0
                shown[3] = true
            else
                shown[1], shown[2], shown[3] = false, false, false
            end
            for i = 3, 1, -1 do
                Shown(i, digits[i], shown[i])
                Shown(i + 5, coins[i], shown[i])
                if shown[i] then
                    if x > 0 then x = x + GROUP_GAP end
                    Place(i + 5, coins[i], x, lift)
                    x = x + size + COIN_GAP
                    Place(i, digits[i], x)
                    x = x + Text(i, (i > 1 and shown[i - 1]) and TWO_DIGITS[amounts[i]] or amounts[i])
                end
            end
            Shown(4, before, prefix ~= nil)
            if prefix then
                Place(4, before, x)
                x = x + Text(4, prefix)
            end
        end
        x = math.max(1, x)
        if self.shownWidth ~= x then
            self.shownWidth = x
            self:SetWidth(x)
        end
    end
    function f:SetColor(paint)
        for i = 1, 5 do W.Paint(texts[i], paint) end
    end
    function f:SetFont(path, height, flags)
        for i = 1, 5 do ns.SetFont(texts[i], path, height, flags) end
        Fit()
    end
    function f:SetShadowOffset(dx, dy)
        for i = 1, 5 do texts[i]:SetShadowOffset(dx, dy) end
    end
    return f
end

-- The ready-check mark: a green check for accepted, a red cross for declined.
function W.Mark(parent, accepted, size)
    return W.Icon(parent, accepted and "Interface\\RaidFrame\\ReadyCheck-Ready" or "Interface\\RaidFrame\\ReadyCheck-NotReady",
        size or 16, "OVERLAY")
end

-- An item slot; slot.icon holds the item's icon.
function W.Slot(parent, texture, size)
    local slot = CreateFrame("Frame", nil, parent)
    slot:SetSize(size, size)
    W.Fill(slot, { 0.08, 0.08, 0.08, 1 }):SetAllPoints()
    W.Border(slot, { 0.28, 0.28, 0.28, 1 })
    if texture then
        slot.icon = slot:CreateTexture(nil, "ARTWORK")
        W.Inside(slot.icon, slot)
        slot.icon:SetTexture(texture)
        slot.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
    end
    return slot
end

-- W.BagPreview(frame, items) -> v, built: a "Backpack" panel (v.bag) of items, six to a row, kept on the preview frame
-- (frame.hstBag). items: { iconName } entries ("INV_Potion_51", without the path), {} for an empty slot; v.icons[i]
-- is item i's icon. built is true the first time, for the caller to finish building v.
function W.BagPreview(frame, items)
    local v = frame.hstBag
    if v then return v, false end
    v = { icons = {} }
    frame.hstBag = v
    local bag = W.Panel(frame, 160, 68)
    v.bag = bag
    local title = W.Text(bag, "GameFontNormalSmall")
    title:SetPoint("TOPLEFT", 8, -6)
    title:SetText("Backpack")
    for i, item in ipairs(items) do
        local slot = W.Slot(bag, item[1] and "Interface\\Icons\\" .. item[1], 20)
        slot:SetPoint("TOPLEFT", 13 + (i - 1) % 6 * 23, -20 - math.floor((i - 1) / 6) * 23)
        v.icons[i] = slot.icon
    end
    return v, true
end

-- W.Speaker(parent, size): a speaker on a dark disc, size units square; badge.waves are its sound waves, to show
-- while it plays.
function W.Speaker(parent, size)
    local badge = CreateFrame("Frame", nil, parent)
    badge:SetSize(size, size)
    local disc = W.Icon(badge, "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask", size + 2, "BACKGROUND")
    disc:SetPoint("CENTER")
    disc:SetVertexColor(0, 0, 0, 0.85)
    -- The speaker and its waves are drawn to line up in the same square (as is the game's crossed-out speaker).
    W.Icon(badge, "Interface\\Common\\VoiceChat-Speaker", size, "ARTWORK"):SetPoint("CENTER")
    badge.waves = W.Icon(badge, "Interface\\Common\\VoiceChat-On", size, "ARTWORK")
    badge.waves:SetPoint("CENTER")
    return badge
end

-- A red game button; SetLit(true) shows it being clicked for you.
function W.GameButton(parent, text, width)
    local b = CreateFrame("Frame", nil, parent)
    b:SetSize(width, 18)
    local art = b:CreateTexture(nil, "ARTWORK")
    art:SetAllPoints()
    art:SetTexture("Interface\\Buttons\\UI-Panel-Button-Up")
    art:SetTexCoord(unpack(BUTTON_ART))
    b.glow = b:CreateTexture(nil, "ARTWORK", nil, 1)
    b.glow:SetAllPoints()
    b.glow:SetTexture("Interface\\Buttons\\UI-Panel-Button-Highlight")
    b.glow:SetTexCoord(unpack(BUTTON_ART))
    b.glow:SetBlendMode("ADD")
    b.label = W.Text(b, "GameFontNormalSmall", GOLD, "CENTER")
    b.label:SetPoint("CENTER", 0, 1)
    b.label:SetText(text)
    function b:SetLit(lit)
        self.glow:SetShown(lit)
        W.Paint(self.label, lit and C.bright or GOLD)
    end
    b:SetLit(false)
    return b
end

-- A game popup: an icon, its text and buttons. The button at spec.pick is pressed for you and marked with a
-- check (spec.accept) or a cross; popup.mark is that mark.
function W.Popup(parent, spec)
    local popup = W.Panel(parent, 208, 68)
    local icon = W.Icon(popup, spec.icon, 26)
    icon:SetPoint("TOPLEFT", 9, -8)
    local text = W.Text(popup, "GameFontHighlightSmall")
    text:SetPoint("TOPLEFT", icon, "TOPRIGHT", 8, -1)
    text:SetWidth(156)
    text:SetText(spec.text)
    popup.buttons, popup.pick = {}, spec.pick
    local count = #spec.buttons
    local width = count == 1 and 96 or 72
    for i, name in ipairs(spec.buttons) do
        local b = W.GameButton(popup, name, width)
        b:SetPoint("BOTTOM", (i - (count + 1) / 2) * (width + 8), 7)
        popup.buttons[i] = b
    end
    local picked = popup.buttons[spec.pick]
    picked:SetLit(true)
    popup.mark = W.Mark(picked, spec.accept)
    popup.mark:SetPoint("CENTER", picked, "TOPRIGHT", -3, -3)
    return popup
end

-- Text as this addon prints it to chat, and a line showing it.
function W.Chat(text) return ns.CHAT_PREFIX .. text end
function W.ChatLine(parent, text)
    local line = W.Text(parent, "GameFontHighlightSmall", nil, "CENTER")
    line:SetWidth(242)
    line:SetText(W.Chat(text))
    return line
end

-- A short grey note under a sketch.
function W.Caption(parent, text)
    local caption = W.Text(parent, "GameFontDisableSmall", nil, "CENTER")
    caption:SetWidth(242)
    caption:SetText(text)
    return caption
end

-- Calls update(t) every frame while the frame is shown, t running from 0 to period and starting over.
-- Calling it again restarts from 0, so a preview replays each time it is shown. With previews' animation turned off,
-- it's drawn once, at `still` (default: half way through), the moment that shows it best, and update gets true after
-- t: what the game itself would move (a cooldown's sweep) stands still too.
function W.SetAnimate(on) animate = on end
-- Every loop's frame runs this one step: where it is, how long it is and what it draws are kept on the frame.
local function LoopStep(frame, delta)
    local elapsed = (frame.hstLoopAt + delta) % frame.hstLoopPeriod
    frame.hstLoopAt = elapsed
    frame.hstLoopUpdate(elapsed)
end
function W.Loop(frame, period, update, still)
    if not animate then
        frame:SetScript("OnUpdate", nil)
        update(still or period / 2, true)
        return
    end
    frame.hstLoopAt, frame.hstLoopPeriod, frame.hstLoopUpdate = 0, period, update
    update(0)
    frame:SetScript("OnUpdate", LoopStep)
end

-- For a W.Loop step: 0 before time a, 1 after b, easing in and out between.
function W.Ease(t, a, b)
    local p = (t - a) / (b - a)
    if p <= 0 then return 0 elseif p >= 1 then return 1 end
    return p * p * (3 - 2 * p)
end

-- For a W.Loop step: 0 before a, rising to 1 by a + fade, falling back to 0 from b - fade to b.
function W.Window(t, a, b, fade)
    return math.min(W.Ease(t, a, a + fade), 1 - W.Ease(t, b - fade, b))
end

---------------------------------------------------------------------------
-- Standalone window chrome and theme-following controls
---------------------------------------------------------------------------
-- A title-bar button is narrower than it is tall: buttons side by side sit close, each keeping a tall target.
local HEAD_H, HEAD_BTN, HEAD_BTN_W = 40, 36, 30
-- The round hover behind a title-bar button: smaller than the button, which keeps its larger target for clicks, so
-- the hover hugs a 16-unit icon instead of swallowing it.
local HEAD_DOT = 28
local SCALE_MIN, SCALE_MAX, SCALE_STEP = 0.6, 1.5, 0.05
local CLEAR_BG = { 0, 0, 0, 0 }
local mainScaleListeners = {}

local function ClampScale(s, lo, hi)
    lo, hi = lo or SCALE_MIN, hi or SCALE_MAX
    s = math.floor((tonumber(s) or 1) * 20 + 0.5) / 20
    if s < lo then return lo end
    if s > hi then return hi end
    return s
end

function W.MainScale()
    local win = ns.HST.db.global.window
    return ClampScale(win and win.scale or 1)
end

function W.OnMainScale(fn)
    mainScaleListeners[#mainScaleListeners + 1] = fn
end

function W.NotifyMainScale()
    for i = 1, #mainScaleListeners do
        mainScaleListeners[i]()
    end
end

local function ScaleTextButton(parent, text, font)
    local b = CreateFrame("Button", nil, parent)
    b.label = W.Text(b, font or "GameFontNormal", C.header, "CENTER")
    b.label:SetPoint("CENTER")
    b.label:SetText(text)
    b:SetSize(math.max(22, (b.label:GetStringWidth() or 8) + 14), 22)
    b.SetHover = W.Round(b, nil, 0, "BACKGROUND")
    b.SetHover(CLEAR_BG)
    b:SetScript("OnEnter", function(self)
        self.SetHover(C.hover)
        W.Paint(self.label, C.bright)
        W.ShowTooltip(self, self.tipTitle, self.tipText, "ANCHOR_BOTTOM")
    end)
    b:SetScript("OnLeave", function(self)
        self.SetHover(CLEAR_BG)
        W.Paint(self.label, C.header)
        W.HideTooltip(self)
    end)
    return b
end

-- Exact titlebar "-  90%  +" scale stepper matching Settings/Panel.lua.
-- opts: { get(), set(scale), reset(), isCustom(), min, max }
function W.ScaleControl(parent, rightAnchor, opts)
    local lo, hi = opts.min or SCALE_MIN, opts.max or SCALE_MAX
    local larger = ScaleTextButton(parent, "+", "GameFontNormalLarge")
    larger:SetPoint("RIGHT", rightAnchor, "LEFT", -8, 0)
    local text = ScaleTextButton(parent, "100%", "GameFontNormalSmall")
    text:SetWidth(44)
    text:SetPoint("RIGHT", larger, "LEFT", -2, 0)
    local smaller = ScaleTextButton(parent, "-", "GameFontNormalLarge")
    smaller:SetPoint("RIGHT", text, "LEFT", -2, 0)

    local buttons = { larger, text, smaller }
    local ctrl = { left = smaller, text = text, larger = larger, smaller = smaller }
    -- A window's own set() often refreshes this as well as the step that called it, so nothing is redrawn twice.
    local shownPercent, shownTip
    local function Refresh()
        local percent = math.floor(ClampScale(opts.get(), lo, hi) * 100 + 0.5)
        local custom = opts.isCustom and opts.isCustom()
        local tip = opts.tip or (custom
            and "Custom scale for this window. Click to follow the main window scale, or scroll to adjust."
            or "Following main window scale. Click +/- or scroll to override for this window.")
        if percent == shownPercent and tip == shownTip then return end
        shownPercent, shownTip = percent, tip
        text.label:SetText(percent .. "%")
        for i = 1, 3 do
            buttons[i].tipTitle, buttons[i].tipText = "Scale", tip
        end
    end
    ctrl.Refresh = Refresh

    local function Step(delta)
        opts.set(ClampScale(opts.get() + delta * SCALE_STEP, lo, hi))
        Refresh()
    end
    for i = 1, 3 do
        buttons[i]:EnableMouseWheel(true)
        buttons[i]:SetScript("OnMouseWheel", function(_, delta) Step(delta) end)
    end
    larger:SetScript("OnClick", function() Step(1) end)
    smaller:SetScript("OnClick", function() Step(-1) end)
    text:SetScript("OnClick", function()
        if opts.reset then opts.reset() end
        Refresh()
    end)
    Refresh()
    return ctrl
end

local function MakeHeadFrame(parent, hoverColor)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(HEAD_BTN_W, HEAD_BTN)
    b.hoverColor = hoverColor
    b.hover = W.Dot(b, HEAD_DOT, hoverColor)
    b.hover:SetDrawLayer("BACKGROUND")
    b.hover:SetPoint("CENTER")
    b.hover:Hide()
    return b
end

local function PaintHeadBtn(b)
    if b.hoverColor then W.Paint(b.hover, b.hoverColor) end
    b.hover:SetShown(b.lit == true)
    if b.icon then W.Paint(b.icon, b.lit and C.bright or C.header) end
end

function W.HeadButton(parent, artPath, tipTitle, iconSize)
    local b = MakeHeadFrame(parent, C.hover)
    b.icon = W.PixelIcon(b, artPath, iconSize or 16, C.header)
    b.icon:SetPoint("CENTER")
    b.tipTitle = tipTitle
    b:SetScript("OnEnter", function(self)
        self.lit = true
        PaintHeadBtn(self)
        if self.tipTitle then W.ShowTooltip(self, self.tipTitle, nil, "ANCHOR_BOTTOM") end
    end)
    b:SetScript("OnLeave", function(self)
        self.lit = false
        PaintHeadBtn(self)
        W.HideTooltip(self)
    end)
    return b
end

function W.HeadClose(parent)
    local b = MakeHeadFrame(parent, C.closeHover)
    b.icon = W.CloseIcon(b, 12, C.header)
    b:SetScript("OnEnter", function(self) self.lit = true; PaintHeadBtn(self) end)
    b:SetScript("OnLeave", function(self) self.lit = false; PaintHeadBtn(self) end)
    return b
end

---------------------------------------------------------------------------
-- Window options: where a window keeps what's set now and then (its scale, lock, a switch to the game's own window),
-- so its title bar holds only the logo, the title and a few icons. A chevron in the title bar unrolls a small panel.
-- spec:
--   tip: the button's tooltip text.
--   actions: { { text =, onClick = fn, shown = fn } } buttons across the top; shown() false leaves one out.
--   scale: { get, set(scale), reset, isCustom, min, max } a "-  90%  +" stepper, as the settings window's, and Auto
--     while the window has a scale of its own.
--   switches: { { text =, get = fn, set = fn(on) } } lines with a switch.
--   resetPosition: fn, a button at the foot.
-- Returns the button: button.menu is the panel, button:Sync() redraws it after a setting changed elsewhere.
---------------------------------------------------------------------------
local OPT_W, OPT_PAD, OPT_ROW, OPT_GAP = 236, 10, W.CONTROL_H, 6

local function OptionsHairline(menu)
    local line = W.Fill(menu, C.line, "ARTWORK")
    W.Line(line)
    return line
end

local function PlaceOption(menu, region, y, height)
    region:ClearAllPoints()
    region:SetPoint("TOPLEFT", OPT_PAD, y)
    region:SetPoint("TOPRIGHT", -OPT_PAD, y)
    if height then region:SetHeight(height) end
    return y - (height or region:GetHeight())
end

-- Lays the panel out for what it shows now (an action can come and go) and returns its height. y is where the last
-- part placed ends; each part keeps a gap from the one before it, and a hairline parts the groups.
local function SyncOptions(b)
    local menu, spec = b.menu, b.spec
    local y, placed = -OPT_PAD, false
    local function Next(region, gap)
        if placed then y = y - gap end
        placed = true
        y = PlaceOption(menu, region, y, OPT_ROW)
    end
    for _, a in ipairs(menu.actions) do
        local shown = not a.spec.shown or a.spec.shown() and true or false
        a:SetShown(shown)
        if shown then Next(a, OPT_GAP) end
    end
    local below = menu.scale or #menu.switches > 0
    menu.topRule:SetShown(placed and below and true or false)
    if placed and below then
        PlaceOption(menu, menu.topRule, y - OPT_GAP)
        y = y - OPT_GAP - 1
    end
    if menu.scale then
        menu.scale.ctrl.Refresh()
        menu.scale.auto:SetShown(spec.scale.isCustom and spec.scale.isCustom() and true or false)
        Next(menu.scale, OPT_GAP)
    end
    for _, row in ipairs(menu.switches) do
        row.switch:SetOn(row.spec.get())
        Next(row, 2)
    end
    if menu.resetPos then
        menu.footRule:SetShown(placed)
        if placed then
            PlaceOption(menu, menu.footRule, y - OPT_GAP)
            y = y - OPT_GAP - 1
        end
        Next(menu.resetPos, OPT_GAP)
    end
    local height = -y + OPT_PAD
    W.UnrollHeight(menu, height)
    return height
end

local function OptionsSwitchRow(menu, s)
    local row = CreateFrame("Button", nil, menu)
    row.spec = s
    row.label = W.Text(row, "GameFontHighlightSmall", C.text)
    row.label:SetPoint("LEFT", 2, 0)
    row.label:SetText(s.text)
    row.switch = W.Switch(row)
    row.switch:SetPoint("RIGHT")
    row.switch.onClick = function(on)
        row.switch:SetOn(on, true)
        s.set(on)
    end
    row.switch.onEnter = function() W.Paint(row.label, C.bright) end
    row.switch.onLeave = function() W.Paint(row.label, C.text) end
    row:SetScript("OnClick", function() row.switch:Click() end)
    row:SetScript("OnEnter", function() row.switch:SetLit(true); W.Paint(row.label, C.bright) end)
    row:SetScript("OnLeave", function() row.switch:SetLit(false); W.Paint(row.label, C.text) end)
    return row
end

local function OptionsScaleRow(menu, b, scale)
    local row = CreateFrame("Frame", nil, menu)
    local label = W.Text(row, "GameFontHighlightSmall", C.text)
    label:SetPoint("LEFT", 2, 0)
    label:SetText("Scale")
    local edge = CreateFrame("Frame", nil, row)
    edge:SetSize(1, 1)
    edge:SetPoint("RIGHT", 8, 0)
    local function Changed() SyncOptions(b) end
    row.ctrl = W.ScaleControl(row, edge, {
        min = scale.min, max = scale.max, tip = scale.tip,
        get = scale.get, isCustom = scale.isCustom,
        set = function(s) scale.set(s); Changed() end,
        reset = function() if scale.reset then scale.reset() end; Changed() end,
    })
    row.auto = W.ActionButton(row, "Auto")
    row.auto:SetHeight(22)
    row.auto:Fit(44, 20)
    row.auto:SetPoint("RIGHT", row.ctrl.left, "LEFT", -6, 0)
    row.auto.tipTitle = "Follow the main scale"
    row.auto.tipText = "This window takes the settings window's scale again."
    row.auto:SetScript("OnClick", function()
        if scale.reset then scale.reset() end
        Changed()
    end)
    return row
end

local function PaintOptionsButton(b)
    local open = b.menu:IsShown()
    b.hover:SetShown(b.lit == true)
    W.Paint(b.chev, (b.lit or open) and C.bright or C.header)
    b.chev:Point(open and "UP" or "DOWN")
end

function W.WindowOptions(frame, head, rightAnchor, spec)
    local b = MakeHeadFrame(head, C.hover)
    b.spec = spec
    b:SetPoint("RIGHT", rightAnchor, "LEFT", -2, 0)
    b.chev = W.Chevron(b, 12, C.header)
    b.chev:SetPoint("CENTER")

    local menu = CreateFrame("Frame", nil, frame)
    b.menu = menu
    menu:Hide()
    menu:SetFrameLevel(frame:GetFrameLevel() + 250)
    menu:SetWidth(OPT_W)
    menu:EnableMouse(true)
    W.Box(menu, C.window, C.btnRim, { radius = 6 })
    menu.actions, menu.switches = {}, {}
    for _, a in ipairs(spec.actions or NONE) do
        local btn = W.ActionButton(menu, a.text)
        btn.spec = a
        btn:SetScript("OnClick", function()
            menu:Hide()
            a.onClick()
        end)
        menu.actions[#menu.actions + 1] = btn
    end
    menu.topRule = OptionsHairline(menu)
    if spec.scale then menu.scale = OptionsScaleRow(menu, b, spec.scale) end
    for _, s in ipairs(spec.switches or NONE) do menu.switches[#menu.switches + 1] = OptionsSwitchRow(menu, s) end
    if spec.resetPosition then
        menu.footRule = OptionsHairline(menu)
        menu.resetPos = W.ActionButton(menu, "Reset window position")
        menu.resetPos:SetScript("OnClick", function()
            menu:Hide()
            spec.resetPosition()
        end)
    end

    -- A click anywhere else closes it, as the dropdowns do.
    menu:SetScript("OnEvent", function(self)
        if not self:IsMouseOver() and not b:IsMouseOver() then self:Hide() end
    end)
    menu:SetScript("OnShow", function(self)
        self:RegisterEvent("GLOBAL_MOUSE_DOWN")
        PaintOptionsButton(b)
    end)
    menu:SetScript("OnHide", function(self)
        W.CancelTween(self, "unroll", true)
        self:UnregisterEvent("GLOBAL_MOUSE_DOWN")
        -- Hidden with its window, it closes (and isn't open when the window opens again); hidden with the whole
        -- interface (Alt+Z), the window is still shown and it comes back as it was.
        if self:IsShown() and not frame:IsShown() then self:Hide() end
        PaintOptionsButton(b)
    end)

    b:SetScript("OnEnter", function(self)
        self.lit = true
        PaintOptionsButton(self)
        W.ShowTooltip(self, "Window options", spec.tip, "ANCHOR_BOTTOM")
    end)
    b:SetScript("OnLeave", function(self)
        self.lit = false
        PaintOptionsButton(self)
        W.HideTooltip(self)
    end)
    b:SetScript("OnClick", function(self)
        if menu:IsShown() then return menu:Hide() end
        W.HideTooltip(self)
        Play("IG_MAINMENU_OPTION_CHECKBOX_ON")
        menu:ClearAllPoints()
        menu:SetPoint("TOPRIGHT", self, "BOTTOMRIGHT", 2, -4)
        menu:Show()
        W.Unroll(menu, SyncOptions(self), 0.16)
    end)
    function b:Sync()
        if self.menu:IsShown() then SyncOptions(self) end
    end
    PaintOptionsButton(b)
    return b
end

---------------------------------------------------------------------------
-- Standalone windows: title bar, moving and sizing.
---------------------------------------------------------------------------
do
    local function HideHeadWindow(close) close.hstWindow:Hide() end
    local function OpenHeadSettings(cog)
        local open = cog.hstOpen
        if type(open) == "function" then return open() end
        ns.HST:OpenSettings(open)
    end

    -- W.WindowHead(f, title, o) -> head, close, cog: window f's title bar across its top, HEAD_H (40) tall: the titlebar
    -- fill and a rule under it, the 20-unit logo at the left in the logo color (head.logo), the title beside it
    -- (head.title; none when title is nil), the close button at the right, and before it, with o.cog, a Settings cog
    -- (o.cog: the module key whose settings it opens, or a function run on a click). o.colors: the palette (W.C unless
    -- given, such as the auction house's). o may be nil.
    function W.WindowHead(f, title, o)
        local colors = o and o.colors or C
        local head = CreateFrame("Frame", nil, f)
        head:SetHeight(HEAD_H)
        W.Inside(head, f, "TOPLEFT", "TOPRIGHT")
        W.Fill(head, colors.titlebar, "BACKGROUND", 1):SetAllPoints()
        local rule = W.Fill(head, colors.border, "ARTWORK")
        rule:SetPoint("BOTTOMLEFT")
        rule:SetPoint("BOTTOMRIGHT")
        W.Line(rule)
        head.logo = W.PixelIcon(head, W.ART .. "Logo", 20, colors.logo)
        head.logo:SetPoint("LEFT", 12, 0)
        if title then
            head.title = W.Text(head, "GameFontNormal", colors.title)
            head.title:SetPoint("LEFT", head.logo, "RIGHT", 8, 0)
            head.title:SetText(title)
        end
        local close = W.HeadClose(head)
        close:SetPoint("RIGHT", -7, 0)
        close.hstWindow = f
        close:SetScript("OnClick", HideHeadWindow)
        local cog
        if o and o.cog then
            cog = W.HeadButton(head, W.ART .. "Cog", "Settings")
            cog:SetPoint("RIGHT", close, "LEFT", -2, 0)
            cog.hstOpen = o.cog
            cog:SetScript("OnClick", OpenHeadSettings)
        end
        return head, close, cog
    end

    -- Where a W.Movable window goes: where it was left, else o.home's place, else the middle of the screen.
    local function PlaceMovable(f)
        local o = f.hstMove
        if o.place then return o.place(f) end
        local p = o.profile()
        f:ClearAllPoints()
        if p.posX and p.posY then
            local scale = f:GetEffectiveScale()
            f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", p.posX / scale, p.posY / scale)
        elseif o.home then
            o.home(f)
        else
            f:SetPoint("CENTER", UIParent, "CENTER")
        end
    end

    local function SaveMovable(f)
        -- The saved position is this addon's, not the game's layout file.
        f:SetUserPlaced(false)
        local o = f.hstMove
        if o.save then return o.save(f) end
        local p, scale = o.profile(), f:GetEffectiveScale()
        p.posX, p.posY = f:GetLeft() * scale, f:GetTop() * scale
    end

    local function MovableLocked(o)
        if o.locked then return o.locked() end
        return o.profile ~= nil and o.profile().locked == true
    end

    local function StartMove(bar)
        local f = bar.hstMoves
        if f.hstDragging or MovableLocked(f.hstMove) then return end
        f.hstDragging = true
        f:StartMoving()
    end

    local function StopMove(bar)
        local f = bar.hstMoves
        if not f.hstDragging then return end
        f.hstDragging = false
        f:StopMovingOrSizing()
        SaveMovable(f)
        PlaceMovable(f)
    end

    -- W.Movable(f, bar, o) -> Place: dragging bar (a title bar, a foot, or f itself) moves window f; call it again with
    -- another bar (and no o) for more. o, with the first bar:
    --   profile(): the table the position is saved in: posX, posY, the window's top left in screen units (so a new scale
    --     leaves it there), and locked (true: it stays put).
    --   locked(): whether it stays put now, in place of profile().locked.
    --   home(f): places it while no position is saved (default: the middle of the screen).
    --   save(f), place(f): save and place it another way, in place of profile()'s posX and posY.
    -- Place() puts it where it was saved; a drag saves where it's left. f.hstDragging is true during one.
    function W.Movable(f, bar, o)
        if o then
            f.hstMove = o
            f:SetMovable(true)
            f.hstPlace = function() PlaceMovable(f) end
        end
        bar.hstMoves = f
        bar:EnableMouse(true)
        bar:RegisterForDrag("LeftButton")
        bar:SetScript("OnDragStart", StartMove)
        bar:SetScript("OnDragStop", StopMove)
        -- Hidden during a drag (Escape, Alt+Z), the game sends no OnDragStop: it stays where it was.
        bar:HookScript("OnHide", StopMove)
        return f.hstPlace
    end

    local function PaintGrip(grip)
        local colors = grip.colors
        W.Paint(grip.icon, grip.hstWindow.hstSizing and colors.accent or grip:IsMouseOver() and colors.bright or colors.header)
    end
    local function GripEnter(grip)
        PaintGrip(grip)
        if grip.o.tip then W.ShowTooltip(grip, grip.o.tip, nil, "ANCHOR_TOP") end
    end
    local function GripLeave(grip)
        PaintGrip(grip)
        W.HideTooltip(grip)
    end
    local function StartSize(grip, button)
        if button and button ~= "LeftButton" then return end
        local f, o = grip.hstWindow, grip.o
        if f.hstSizing or (o.locked and o.locked()) then return end
        f.hstSizing = true
        f:StartSizing("BOTTOMRIGHT")
        PaintGrip(grip)
    end
    local function StopSize(grip)
        local f, o = grip.hstWindow, grip.o
        if not f.hstSizing then return end
        f.hstSizing = false
        f:StopMovingOrSizing()
        f:SetUserPlaced(false)
        PaintGrip(grip)
        local width = math.min(o.maxW, math.max(o.minW, math.floor(f:GetWidth() / 10 + 0.5) * 10))
        local height = math.min(o.maxH, math.max(o.minH, math.floor(f:GetHeight() / 10 + 0.5) * 10))
        if f.hstMove then SaveMovable(f) end
        o.onSized(width, height)
    end

    -- W.ResizeGrip(f, o) -> grip: a corner at window f's bottom right that sizes it, between o.minW x o.minH and
    -- o.maxW x o.maxH. On release the size, snapped to 10 units, goes to o.onSized(width, height), to save and apply; a
    -- W.Movable window's position is saved first. o.locked(): no sizing while it's true. o.tip: its tooltip. o.colors:
    -- the palette (W.C unless given).
    function W.ResizeGrip(f, o)
        f:SetResizable(true)
        if f.SetResizeBounds then f:SetResizeBounds(o.minW, o.minH, o.maxW, o.maxH) end
        local colors = o.colors or C
        local grip = CreateFrame("Button", nil, f)
        grip.hstWindow, grip.o, grip.colors = f, o, colors
        grip:SetSize(18, 18)
        grip:SetPoint("BOTTOMRIGHT", -2, 2)
        grip:SetFrameLevel(f:GetFrameLevel() + 30)
        grip.icon = W.PixelIcon(grip, W.ART .. "Grip", 14, colors.header)
        grip.icon:SetPoint("BOTTOMRIGHT", -3, 3)
        grip:SetScript("OnEnter", GripEnter)
        grip:SetScript("OnLeave", GripLeave)
        grip:SetScript("OnMouseDown", StartSize)
        grip:SetScript("OnMouseUp", StopSize)
        grip:SetScript("OnHide", StopSize)
        return grip
    end

    -- W.Frame windows keep their position (global.windowPos[name]: the center, in screen units) and their own scale
    -- (global.windowScales[name], none while they follow the settings window's) account-wide, by their global name.
    local function FrameStore(key)
        local g = ns.HST.db.global
        local t = g[key]
        if not t then t = {}; g[key] = t end
        return t
    end
    local function FrameOverride(f) return FrameStore("windowScales")[f.hstName] end
    local function FrameScale(f) return ClampScale(FrameOverride(f) or W.MainScale()) end

    local function SaveFramePos(f)
        local cx, cy = f:GetCenter()
        local s = f:GetScale() or 1
        if cx and cy then FrameStore("windowPos")[f.hstName] = { x = cx * s, y = cy * s } end
    end

    local function PlaceFrame(f)
        local pos = FrameStore("windowPos")[f.hstName]
        if not (pos and pos.x and pos.y) then return end
        local s = f:GetScale()
        f:ClearAllPoints()
        f:SetPoint("CENTER", UIParent, "BOTTOMLEFT", pos.x / s, pos.y / s)
    end

    -- Scales a W.Frame window about its center, and fits its icons to the new scale.
    local function ScaleFrame(f, scale)
        scale = ClampScale(scale)
        local old = f:GetScale() or 1
        local cx, cy = f:GetCenter()
        f:SetScale(scale)
        W.FitIconsIn(f)
        if cx and cy then
            f:ClearAllPoints()
            f:SetPoint("CENTER", UIParent, "BOTTOMLEFT", cx * old / scale, cy * old / scale)
        end
    end

    local function ShowFrame(f)
        local want = FrameScale(f)
        if math.abs((f:GetScale() or 1) - want) > 0.001 then ScaleFrame(f, want) end
        f:Raise()
    end

    -- W.Frame(globalName, title, width, height, settingsModule): a standalone window, hidden until shown, that Escape
    -- closes: W.WindowHead's title bar (with a cog for settingsModule's settings), dragged anywhere to move, and window
    -- options for its scale and position. f.head, f.title, f.closeBtn; f.headRightAnchor is the leftmost title-bar button.
    function W.Frame(globalName, titleText, width, height, settingsModule)
        local f = CreateFrame("Frame", globalName, UIParent)
        f.hstName = globalName
        f:Hide()
        table.insert(UISpecialFrames, globalName)
        f:SetSize(width, height)
        f:SetPoint("CENTER")
        f:SetFrameStrata("HIGH")
        f:SetToplevel(true)
        f:SetClampedToScreen(true)
        W.Movable(f, f, { save = SaveFramePos, place = PlaceFrame })
        f:SetScript("OnShow", ShowFrame)
        f:SetScript("OnMouseDown", f.Raise)
        W.Fill(f, C.window):SetAllPoints()
        W.Border(f, C.border)

        local head, close, cog = W.WindowHead(f, titleText or "", { cog = settingsModule })
        local options = W.WindowOptions(f, head, cog or close, {
            tip = "Scale, or put the window back where it opens.",
            scale = {
                get = function() return FrameScale(f) end,
                isCustom = function() return FrameOverride(f) ~= nil end,
                set = function(s)
                    FrameStore("windowScales")[globalName] = s
                    ScaleFrame(f, s)
                    SaveFramePos(f)
                end,
                reset = function()
                    FrameStore("windowScales")[globalName] = nil
                    ScaleFrame(f, W.MainScale())
                    SaveFramePos(f)
                end,
            },
            resetPosition = function()
                FrameStore("windowPos")[globalName] = nil
                f:ClearAllPoints()
                f:SetPoint("CENTER")
            end,
        })

        W.OnMainScale(function()
            -- A hidden window takes the new scale when it is shown (OnShow). Doing it here would refit every icon in
            -- the addon, for every window there is, on every step of the scale slider.
            if FrameOverride(f) == nil and f:IsShown() then
                ScaleFrame(f, W.MainScale())
                options:Sync()
            end
        end)

        f:SetScale(FrameScale(f))
        PlaceFrame(f)

        f.head = head
        f.title = head.title
        f.closeBtn = close
        f.headRightAnchor = options
        return f
    end
end

-- W.ToggleFrame(f, onShow, force): shows window f, fading it in when it was away, and runs onShow(f); or, when it's
-- already shown and force isn't true, hides it.
function W.ToggleFrame(f, onShow, force)
    local shown = f:IsShown()
    if shown and force ~= true then return f:Hide() end
    f:Show()
    -- One already up would blink back to a third of its alpha.
    if not shown then W.FadeIn(f, 0.14, 0.35) end
    if onShow then onShow(f) end
end

-- Painted as W.Button and the auction house's K.Button are: a primary one filled with the accent at half strength in
-- its ink (C.onPrimary: white, dark on a light accent), a secondary one a lifted pane with a rim that lights up.
local function PaintActionButton(b)
    local off = not b:IsEnabled()
    local lit = b.lit and not off
    local fill, rim, fg
    if b.style == "primary" then
        fill = off and C.pane or lit and C.primaryFillLit or C.primaryFill
        rim  = off and C.border or lit and C.bright or C.accent
        fg   = off and C.disabled or C.onPrimary
    else
        fill = lit and C.buttonLit or C.pane
        rim  = off and C.border or lit and C.accent or C.btnRim
        fg   = off and C.disabled or lit and C.bright or C.text
    end
    b.SetFill(fill)
    b.SetRim(rim)
    W.Paint(b.label, fg)
    if b.icon then W.Paint(b.icon, fg) end
end

local function LayoutActionButton(b)
    if not b.icon then return end
    local bw = b:GetWidth() or 0
    local isize = b.iconSize or 14
    local maxText = bw > 0 and math.max(0, bw - isize - 24) or nil
    b.label:SetWidth(0)
    local tw = b.label:GetStringWidth() or 0
    if maxText and tw > maxText then
        tw = maxText
        b.label:SetWidth(tw)
    end
    local gap = tw > 0 and 6 or 0
    local total = isize + gap + tw
    local startX = -math.floor(total / 2 + 0.5)
    b.icon:ClearAllPoints()
    b.icon:SetPoint("LEFT", b, "CENTER", startX, 0)
    b.label:ClearAllPoints()
    b.label:SetPoint("LEFT", b.icon, "RIGHT", gap, 0)
end

-- A button in a standalone window, shaped and painted as W.Button and K.Button are (W.CONTROL_H tall, 5-unit corners),
-- with an optional W.PixelIcon before its text.
function W.ActionButton(parent, text, style, artPath, iconSize)
    local b = CreateFrame("Button", nil, parent)
    b.style = style
    b:SetHeight(W.CONTROL_H)
    b.SetRim, b.SetFill = W.Outline(b, 5, C.btnRim, C.pane)
    b.label = W.Text(b, "GameFontHighlightSmall", C.text, "CENTER")
    b.label:SetWordWrap(false)
    -- Ink on the accent fill goes without the font's shadow, which would smear dark text.
    if style == "primary" then
        b.label:SetShadowColor(0, 0, 0, 0)
        b.label:SetShadowOffset(0, 0)
    end
    b.label:SetText(text or "")
    if artPath then
        b.iconSize = iconSize or 14
        b.icon = W.PixelIcon(b, artPath, b.iconSize, C.text)
        b:SetScript("OnSizeChanged", LayoutActionButton)
        LayoutActionButton(b)
    else
        b.label:SetPoint("LEFT", 4, 0)
        b.label:SetPoint("RIGHT", -4, 0)
    end
    b:SetMotionScriptsWhileDisabled(true)
    b:RegisterForClicks("LeftButtonUp")
    b:SetScript("OnEnter", function(self) self.lit = true; PaintActionButton(self) end)
    b:SetScript("OnLeave", function(self) self.lit = false; PaintActionButton(self) end)
    function b:SetDisabled(off)
        self:SetEnabled(not off)
        PaintActionButton(self)
    end
    function b:SetLabel(value)
        self.label:SetText(value or "")
        if self.fitLeast then self:Fit(self.fitLeast, self.fitPadding) end
        LayoutActionButton(self)
    end
    -- As wide as its label (and icon) needs, at least `least`: a fixed width would cut a longer label short. It stays
    -- fitted when its label changes.
    function b:Fit(least, padding)
        self.fitLeast, self.fitPadding = least or 60, padding
        local label = self.label
        local width = label.GetUnboundedStringWidth and label:GetUnboundedStringWidth() or label:GetStringWidth() or 0
        if self.icon then width = width + self.iconSize + 6 end
        self:SetWidth(math.max(self.fitLeast, math.ceil(width + (padding or 30))))
        return self
    end
    PaintActionButton(b)
    return b
end

-- Theme-aware HST checkbox using custom Art/Check icon and theme shape/accent.
function W.Checkbox(parent, size)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(size or 16, size or 16)
    b.box = W.Box(b, C.field, C.line, { radius = 4 })
    b.mark = W.PixelIcon(b, W.ART .. "Check", 12, C.accent)
    b.mark:SetPoint("CENTER")
    b.mark:Hide()
    b.checked = false
    local function Paint()
        b.mark:SetShown(b.checked)
        b.box:SetFill(b.checked and C.accentWash or (b.lit and C.buttonLit or C.field))
        b.box:SetRim((b.checked or b.lit) and C.accent or C.line)
        W.Paint(b.mark, b.lit and C.bright or C.accent)
    end
    b:SetScript("OnEnter", function(self) self.lit = true; Paint() end)
    b:SetScript("OnLeave", function(self) self.lit = false; Paint() end)
    function b:SetChecked(on)
        self.checked = on and true or false
        Paint()
    end
    Paint()
    return b
end

-- Theme-aware pill/square text input (matches SuperAuctionHouse/Kit.lua K.Input).
function W.PillInput(parent, width, initial, onCommit, enterOnly)
    local wrap = CreateFrame("Frame", nil, parent)
    wrap:SetSize(width, W.CONTROL_H)
    wrap.box = W.Box(wrap, C.field, C.inputRim, { radius = 5 })
    local e = CreateFrame("EditBox", nil, wrap)
    e:SetPoint("LEFT", 10, 0)
    e:SetPoint("RIGHT", -10, 0)
    e:SetHeight(20)
    e:SetAutoFocus(false)
    e:SetFontObject("GameFontHighlightSmall")
    e:SetText(initial or "")
    e.saved = initial or ""
    e:SetScript("OnEditFocusGained", function() wrap.box:SetRim(C.accent) end)
    -- Enter applies, Escape puts back what was there, as every other input in the settings window does. Clearing the
    -- focus runs OnEditFocusLost straight away, so each key settles the text itself and the handler stands aside.
    e:SetScript("OnEscapePressed", function(self)
        self:SetText(self.saved or "")
        self.settled = true
        self:ClearFocus()
    end)
    e:SetScript("OnEnterPressed", function(self)
        local text = self:GetText()
        self.settled = true
        self:ClearFocus()
        if text ~= self.saved then
            self.saved = text
            if onCommit then onCommit(text) end
        end
    end)
    e:SetScript("OnEditFocusLost", function(self)
        wrap.box:SetRim(C.inputRim)
        if self.settled then self.settled = nil; return end
        -- Clicked away: an input that only applies on Enter keeps what's typed and waits (a button beside it reads the
        -- box, and the click takes the focus before OnClick runs); the rest apply it.
        if enterOnly then return end
        local text = self:GetText()
        if text == self.saved then return end
        self.saved = text
        if onCommit then onCommit(text) end
    end)
    wrap.edit = e
    function wrap:HasFocus() return e:HasFocus() end
    function wrap:SetText(v) e:SetText(v or ""); e.saved = v or "" end
    function wrap:GetText() return e:GetText() end
    return wrap
end

---------------------------------------------------------------------------
-- Rolling numbers and row arrivals for every window, on the shared tween driver above. A number that changes in
-- front of the player counts its way to the new value; one that isn't shown yet, a window's first paint and anyone
-- with animations turned off ("Animate previews") get the value at once. Nothing here makes garbage of its own: the
-- format is a plain function given a value and one argument, both kept on the region.
---------------------------------------------------------------------------
do
    -- A roll writes at most 15 times a second (the eye reads no more of a changing number), then its last value.
    local ROLL_TIME, ROLL_GAP, floor = 0.45, 1 / 15, math.floor

    -- Writes value as the region's format says: a money widget (W.MoneyText) is given the amount (it skips what it
    -- shows already), anything else text, unless that text is what it shows.
    local function RollPaint(region, value)
        local format = region.hstRollFormat
        if region.SetMoney then
            region:SetMoney(format and format(value, region.hstRollArg) or value)
            return
        end
        local text = format and format(value, region.hstRollArg) or tostring(value)
        if text == region.hstRollText then return end
        region.hstRollText = text
        region:SetText(text)
    end

    -- Only whole numbers are written, each once, and no more often than ROLL_GAP apart until the last.
    local function RollStep(region, value, progress)
        local last = progress >= 1
        if not last and tweenClock - region.hstRollAt < ROLL_GAP then return end
        local n = last and region.hstRollTo or floor(value + 0.5)
        if n == region.hstRollShown then return end
        region.hstRollShown, region.hstRollAt = n, tweenClock
        RollPaint(region, n)
    end

    -- Shows the whole number `to` in region (a FontString, or a W.MoneyText for money), written by format(value, arg)
    -- (default: as it is), rolling there from what it shows. instant: true writes it at once, as for a window just
    -- opened; false says the caller knows the region is on screen, so it isn't asked; nil asks it.
    -- A region is written again only when its value, format, argument or the money style changed: call W.RollReset
    -- when something else writes it.
    function W.Roll(region, to, format, arg, instant)
        local restyled = region.hstRollFormat ~= format or region.hstRollArg ~= arg
            or region.hstRollLetters ~= moneyLetters
        -- Already there, or on its way: most calls are a window repainting what it shows.
        if not (restyled or instant) and region.hstRollTo == to then return end
        region.hstRollFormat, region.hstRollArg, region.hstRollLetters = format, arg, moneyLetters
        local shown = region.hstRollShown
        if instant or shown == nil or not animate or (instant == nil and not region:IsVisible()) then
            W.CancelTween(region, "roll", false)
            region.hstRollShown, region.hstRollTo = to, to
            return RollPaint(region, to)
        end
        if region.hstRollTo == to then
            -- Restyled: one on its way writes the new style from its next step.
            if shown == to then RollPaint(region, to) end
            return
        end
        region.hstRollTo = to
        region.hstRollAt = 0 -- its first step that changes the number writes it
        W.Tween(region, "roll", shown, to, ROLL_TIME, RollStep)
    end

    -- Forgets what the region shows (something else wrote it): its next W.Roll writes its value at once.
    function W.RollReset(region)
        if region.hstRollShown == nil then return end
        W.CancelTween(region, "roll", false)
        region.hstRollShown, region.hstRollTo, region.hstRollText = nil, nil, nil
    end

    -- Whether the region is still on its way to the value it was last given (what's on it now isn't that).
    function W.Rolling(region) return region.hstRollShown ~= region.hstRollTo end

    -- A tween's value starts below 0 for a delay, so the region stays clear until then: far enough below that the eased
    -- value crosses 0 just as the delay ends.
    local function ArriveStep(region, value) region:SetAlpha(value > 0 and value * region.hstArriveAlpha or 0) end

    -- A row (or any region) that has just appeared fades in after `delay` seconds (default none), so rows arriving
    -- together can come one after another, up to `alpha` (default full: a dimmed row arrives dimmed). Hidden, or with
    -- animations off, it's simply shown at that opacity.
    function W.Arrive(region, delay, time, alpha)
        alpha = alpha or 1
        region.hstArriveAlpha = alpha
        if not (animate and region:IsVisible()) then
            W.CancelTween(region, "fade", false)
            return region:SetAlpha(alpha)
        end
        time, delay = time or 0.2, delay or 0
        local wait = 1 - delay / (time + delay)
        local crossed = 1 - wait * wait * wait
        region:SetAlpha(0)
        W.Tween(region, "fade", -crossed / (1 - crossed), 1, time + delay, ArriveStep)
    end

    -- Whether windows animate: the settings window's "Animate previews".
    function W.Animates() return animate end
end

-- W.ListRow(parent, index, height): a list's row at `index`, top-down in `parent` at full width. A row keeps its place,
-- so its stripe (every odd row, as the settings window's rows are striped) is made with it and never painted again.
function W.ListRow(parent, index, height)
    local row = CreateFrame("Frame", nil, parent)
    local y = -(index - 1) * height
    row:SetHeight(height)
    row:SetPoint("TOPLEFT", 0, y)
    row:SetPoint("TOPRIGHT", 0, y)
    if index % 2 == 1 then W.Fill(row, W.C.rowOdd, "BACKGROUND", 1):SetAllPoints() end
    return row
end
