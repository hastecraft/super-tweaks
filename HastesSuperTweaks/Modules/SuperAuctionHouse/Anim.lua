-- Super Auction House's own motion: money and counts that roll with their width held (so nothing beside them shifts)
-- and a short flash on a card whose value changed. Every tween runs on the settings window's one driver (W.Tween),
-- which works only while something moves; the rest of the window's motion (glides, unrolls, fades) is the shared
-- kind in Settings/Widgets.lua. With "Animate previews" off, numbers are written at once and nothing flashes.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local W = ns.Widgets
local K = S.Kit
local Anim = {}
S.Anim = Anim

local floor, abs, max = math.floor, math.abs, math.max

---------------------------------------------------------------------------
-- A counting number holds its width while it counts, so what's beside it stays put: the width is that of the start
-- and end values written in the font's widest digit, and it is given back when the count ends.
---------------------------------------------------------------------------
local DIGITS = { "0", "1", "2", "3", "4", "5", "6", "7", "8", "9" }
local widestCache = {} -- [fontPath .. ":" .. fontSize] -> widest digit char
local holds = setmetatable({}, { __mode = "k" })
local measureFS

local function EnsureMeasureFS()
    if not measureFS then
        local host = CreateFrame("Frame")
        host:Hide()
        measureFS = host:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        measureFS:Hide()
    end
    return measureFS
end

local function WidestDigit(fs)
    local font, size, flags = fs:GetFont()
    local cacheKey = font and size and (font .. ":" .. floor(size * 10 + 0.5))
    if cacheKey and widestCache[cacheKey] then return widestCache[cacheKey] end
    local m = EnsureMeasureFS()
    if font and size then m:SetFont(font, size, flags or "") end
    m:SetWidth(0)
    local best, bestW = "8", 0
    for i = 1, 10 do
        local ch = DIGITS[i]
        m:SetText(ch)
        local w = m:GetStringWidth() or 0
        if w > bestW then bestW, best = w, ch end
    end
    if cacheKey then widestCache[cacheKey] = best end
    return best
end

-- Replaces every digit outside inline texture/atlas tags with `d` for worst-case width measurement.
local function DigitTemplate(text, d)
    text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local out, i, n = "", 1, #text
    while i <= n do
        local s, e = text:find("|[TA].-|[ta]", i)
        out = out .. (text:sub(i, (s or n + 1) - 1):gsub("%d", d))
        if not s then break end
        out = out .. text:sub(s, e)
        i = e + 1
    end
    return out
end

local function HoldWidth(fs, fromText, toText)
    if not fs or not fs.GetStringWidth then return end
    local h = holds[fs]
    if not h then h = {}; holds[fs] = h end
    h.pinned = true
    local d = WidestDigit(fs)
    fs:SetWidth(0)
    fs:SetText(DigitTemplate(toText, d))
    local w1 = fs:GetStringWidth() or 0
    fs:SetText(DigitTemplate(fromText, d))
    local w2 = fs:GetStringWidth() or 0
    local w = max(w1, w2) + 2
    fs:SetWidth(w)
    h.w = w
end

local function ReleaseWidth(fs)
    local h = holds[fs]
    if not (h and h.pinned) then return end
    h.pinned = false
    fs:SetWidth(0)
end

-- A number that goes back to showing nothing: its roll stops, the width it held is given back and the value is
-- forgotten, so the next number it is given rolls from scratch rather than from one that was never shown.
function Anim.ClearNumber(fs)
    if not fs then return end
    W.CancelTween(fs, "roll", false)
    ReleaseWidth(fs)
    fs.hstRollValue, fs.hstRollLast = nil, nil
end

---------------------------------------------------------------------------
-- Rolling numbers: Anim.RollMoney(fs, target, opts) and Anim.RollInt(fs, target, opts) write a whole number into a
-- font string, counting there from what it shows while it's on screen. The first value, a hidden one and any with
-- animations off are written at once.
-- RollMoney's opts: compact (default true: a headline figure, K.Money's "hero"; false: every unit) and signed (a +
-- before a gain; a loss always has its -). RollInt's opts: prefix and suffix around the count. Pass one of the tables
-- below, or a table kept by the caller: how a number is written is kept on the font string, so a call that changes
-- nothing makes no garbage.
---------------------------------------------------------------------------
Anim.COMPACT, Anim.EXACT, Anim.SIGNED = { compact = true }, { compact = false }, { compact = true, signed = true }

local ROLL_TIME = 0.52

local function Write(fs, v)
    if fs.hstRollCount then
        return fs.hstRollPrefix .. (abs(v) >= 1000 and BreakUpLargeNumbers(v) or tostring(v)) .. fs.hstRollSuffix
    end
    local sign = v < 0 and "-" or (fs.hstRollSigned and v > 0) and "+" or ""
    return sign .. K.Money(abs(v), fs.hstRollCompact and "hero" or "exact")
end

local function RollApply(fs, value)
    local v = floor(value + (value < 0 and -0.5 or 0.5))
    if v == fs.hstRollLast then return end
    fs.hstRollLast = v
    fs:SetText(Write(fs, v))
    local h = holds[fs]
    if h and h.pinned then
        local width = fs:GetUnboundedStringWidth() + 2
        if width > h.w then
            h.w = width
            fs:SetWidth(width)
        end
    end
end

-- The roll's last step has written its value (hstRollValue, the target, already a whole number).
local function RollDone(fs)
    fs.hstRollLast = fs.hstRollValue
    ReleaseWidth(fs)
end

-- Rolls fs to target in the way of writing just set on it; restyled: that way changed, so it's written again at once.
local function Roll(fs, target, restyled)
    target = floor((target or 0) + ((target or 0) < 0 and -0.5 or 0.5))
    local prev = fs.hstRollValue
    -- Already there, or on its way: most calls are a window repainting what it shows.
    if prev == target and not restyled then return end
    -- What's on screen now: a roll already running has moved past the value the last one was asked for.
    local from = fs.hstRollLast or prev
    fs.hstRollValue = target
    if restyled or prev == nil or from == target or not W.Animates() or not fs:IsVisible() then
        W.CancelTween(fs, "roll", false)
        ReleaseWidth(fs)
        fs.hstRollLast = target
        fs:SetText(Write(fs, target))
        return
    end
    HoldWidth(fs, Write(fs, from), Write(fs, target))
    -- HoldWidth measures with placeholder digits and leaves them on screen: the first frame of a roll would show
    -- them, since RollApply returns early while the rounded value is still the one it started from.
    fs:SetText(Write(fs, from))
    W.Tween(fs, "roll", from, target, ROLL_TIME, RollApply, RollDone)
end

function Anim.RollMoney(fs, target, opts)
    local signed = opts and opts.signed == true or false
    local compact = not opts or opts.compact ~= false
    local letters = ns.MoneyLetters()
    local restyled = fs.hstRollCount ~= false or fs.hstRollSigned ~= signed or fs.hstRollCompact ~= compact
        or fs.hstRollLetters ~= letters
    if restyled then
        fs.hstRollCount, fs.hstRollSigned, fs.hstRollCompact, fs.hstRollLetters = false, signed, compact, letters
    end
    Roll(fs, target, restyled and fs.hstRollValue ~= nil)
end

function Anim.RollInt(fs, target, opts)
    local prefix, suffix = opts and opts.prefix or "", opts and opts.suffix or ""
    local restyled = fs.hstRollCount ~= true or fs.hstRollPrefix ~= prefix or fs.hstRollSuffix ~= suffix
    if restyled then fs.hstRollCount, fs.hstRollPrefix, fs.hstRollSuffix = true, prefix, suffix end
    Roll(fs, target, restyled and fs.hstRollValue ~= nil)
end

---------------------------------------------------------------------------
-- A short flash over a card whose value changed.
---------------------------------------------------------------------------
local FLASH_DUR = 0.18

local function FlashApply(tex, alpha)
    tex:SetAlpha(alpha)
end

local function FlashDone(tex)
    tex:SetAlpha(0)
    tex:Hide()
end

function Anim.Flash(frame, color, peak, dur)
    if not (frame and frame:IsVisible() and W.Animates()) then return end
    local tex = frame.hstFlashTex
    if not tex then
        tex = frame:CreateTexture(nil, "OVERLAY", nil, 6)
        tex:SetAllPoints()
        frame.hstFlashTex = tex
    end
    local c = color or K.Palette().accent
    tex:SetColorTexture(c[1], c[2], c[3], 1)
    tex:SetAlpha(peak or 0.22)
    tex:Show()
    W.Tween(tex, "flash", peak or 0.22, 0, dur or FLASH_DUR, FlashApply, FlashDone)
end
