-- The window's parts: flat boxes, buttons, inputs, money boxes, tabs, tables and dialogs, in the settings window's theme.
-- Nothing here runs until the window first opens.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local K = {}
S.Kit = K

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local W = ns.Widgets
local P

---------------------------------------------------------------------------
-- Palette
---------------------------------------------------------------------------
-- The settings window's palette (W.C), which it reads through, plus names for the window's surfaces from the back
-- (canvas) to the front (overlay). They are the theme's own tables, so a theme change repaints them.
function K.Palette()
    if P then return P end
    local C = W.C
    P = setmetatable({}, { __index = C })
    P.clear = { 0, 0, 0, 0 }
    P.wash = C.accentWash
    P.chrome = C.sidebar
    P.canvas = C.window
    P.raised = C.card
    P.overlay = C.pane
    -- A side list's tree lines: a touch stronger than a hairline, so nested rows read as hanging off their parent.
    P.guide = C.tableHeadRule
    -- The quiet structure and button tokens (hairline, quietBtn, btnRim, inputRim, hoverRow, ...) come from the
    -- theme itself (Widgets.lua FillPalette), so they repaint with it.
    return P
end

-- Semantic font roles mapped to the game's own FontObjects so every label inherits the client's (or font replacement's)
-- hinting, flags, and crisp rasterization at every UI scale.
local ROLE_FONTS = {
    hero = "GameFontNormalHuge",
    kpi = "GameFontNormalLarge",
    title = "GameFontNormalLarge",
    body = "GameFontHighlight",
    note = "GameFontHighlightSmall",
    micro = "GameFontNormalSmall",
}

function K.Font(role)
    return ROLE_FONTS[role] or role
end

-- Puts a role's font on a region. Its own color comes with it, so whatever the painter last put there is forgotten
-- and the caller paints again (see W.ForgetPaint).
function K.UseFont(region, role)
    region:SetFontObject(K.Font(role))
    W.ForgetPaint(region)
end

-- Accepts either a semantic role ("hero"|"kpi"|"title"|"body"|"note"|"micro") or a WoW FontObject name.
function K.Text(parent, font, color, justify)
    return W.Text(parent, ROLE_FONTS[font] or font or "GameFontHighlightSmall", color or P.text, justify)
end

-- Pixel-snapped 1px hairline divider (horizontal by default, vertical when `vertical` is true).
function K.Hairline(parent, vertical, color)
    local line = W.Fill(parent, color or P.hairline, "ARTWORK")
    if vertical then
        if PixelUtil and PixelUtil.GetNearestPixelSize then
            line:SetWidth(PixelUtil.GetNearestPixelSize(1, line:GetEffectiveScale(), 1))
        else
            line:SetWidth(1)
        end
    else
        W.Line(line)
    end
    return line
end

-- A flat fill behind a whole frame, with no border: a lighter or darker surface is its edge.
function K.Surface(parent, fill, layer, sublevel)
    local t = W.Fill(parent, fill or P.raised, layer or "BACKGROUND", sublevel or 0)
    t:SetAllPoints()
    return t
end

-- A small section header with optional right-aligned metadata.
function K.SectionHead(parent, title, rightText)
    local h = CreateFrame("Frame", nil, parent)
    h:SetHeight(20)
    h.label = K.Text(h, "micro", P.muted, "LEFT")
    h.label:SetPoint("LEFT")
    h.label:SetText(title or "")
    if rightText ~= nil then
        h.right = K.Text(h, "note", P.muted, "RIGHT")
        h.right:SetPoint("RIGHT")
        h.right:SetText(rightText)
    end
    return h
end

-- Shapes for round themes, as the settings window has them: fields as pills, list tints a little less round than cards.
K.PILL, K.TINT = { pill = true }, { radius = 6 }

-- A flat box behind a frame, in the shape the theme gives it. Pass `rim = P.clear` for borderless quiet elevation.
function K.Box(frame, fill, rim, shape)
    return W.Box(frame, fill, rim, shape)
end

-- A framed item icon matching the window's button geometry: rounded well with btnRim border and cleanly inset texture.
function K.Icon(parent, size, radius)
    size = size or K.CONTROL_H
    local r = radius or (size >= K.CONTROL_H and 5 or 4)
    local inset = size >= K.CONTROL_H and 3 or 2
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(size, size)
    f.box = K.Box(f, P.well, P.btnRim, { radius = r })
    local tex = f:CreateTexture(nil, "ARTWORK")
    tex:SetPoint("TOPLEFT", inset, -inset)
    tex:SetPoint("BOTTOMRIGHT", -inset, inset)
    tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    f.texture = tex
    function f:SetTexture(t) tex:SetTexture(t) end
    function f:SetTexCoord(...) tex:SetTexCoord(...) end
    function f:SetRim(c) f.box:SetRim(c or P.btnRim) end
    return f
end

-- Money as text, in the money style the settings window sets ("Letter Money Format"): colored letters, in the colors
-- ns.Money gives them, or the game's coin icons. K.GOLD_TAG, K.SILVER_TAG and K.COPPER_TAG are the letters;
-- K.MoneyTags() returns what the style shows now.
K.GOLD_TAG, K.SILVER_TAG, K.COPPER_TAG = "|cffffd700g|r", "|cffc7c7cfs|r", "|cffeda55fc|r"
local GOLD_COIN = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t"
local SILVER_COIN = "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t"
local COPPER_COIN = "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"
local format = string.format

function K.MoneyTags()
    if ns.MoneyLetters() then return K.GOLD_TAG, K.SILVER_TAG, K.COPPER_TAG end
    return GOLD_COIN, SILVER_COIN, COPPER_COIN
end

local function FormatGold(n) return n >= 1000 and BreakUpLargeNumbers(n) or tostring(n) end

-- The amounts, each followed by its tag (g, s, c): from the largest that isn't zero down, every unit, those after it
-- with two digits ("19g 00s 00c", "5s 07c"). Nothing at all is "0c".
local function Compose(gold, silver, rest, g, s, c)
    if gold > 0 then return FormatGold(gold) .. g .. format(" %02d", silver) .. s .. format(" %02d", rest) .. c end
    if silver > 0 then return silver .. s .. format(" %02d", rest) .. c end
    return rest .. c
end

-- The units of an amount's size: callers write the sign.
local function Units(copper)
    copper = floor(abs(copper or 0) + 0.5)
    return floor(copper / 10000), floor(copper / 100) % 100, copper % 100
end

-- Money's size, every unit (see Compose), without its sign.
function K.Money(copper)
    local gold, silver, rest = Units(copper)
    local g, s, c = K.MoneyTags()
    return Compose(gold, silver, rest, g, s, c)
end

-- Money in plain letters, with no color codes, for a button filled with the accent.
function K.PlainMoney(copper)
    local gold, silver, rest = Units(copper)
    return Compose(gold, silver, rest, "g", "s", "c")
end

function K.Plural(count, one, many) return count == 1 and one or many end

-- Time left, shortened: 23h, 45m, 12s.
function K.Time(seconds)
    if not seconds then return "" end
    -- A scan from last week reads as "7d", not "168h". Always rounded down: this says how long an auction has
    -- left, where "2d" for 36 hours would promise half a day it hasn't got, and rounding one unit up while the
    -- next rounds down would put "24h" and "1d" the wrong way round.
    if seconds >= 86400 then return floor(seconds / 86400) .. "d" end
    if seconds >= 3600 then return floor(seconds / 3600) .. "h" end
    if seconds >= 60 then return floor(seconds / 60) .. "m" end
    return floor(seconds) .. "s"
end

local BANDS = { [0] = "Under 30m", [1] = "Under 2h", [2] = "Under 12h", [3] = "Over 12h" }
function K.Band(band) return BANDS[band] or "" end

function K.QualityCode(quality)
    local c = ns.QualityColor(quality)
    return c and c.hex or "|cffffffff"
end

-- The logo inside a spinning ring with a fading tail, for while you wait; the logo breathes. It plays only while it's
-- on screen: Show and Hide it.
local LOADER_ARC = "Interface\\AddOns\\HastesSuperTweaks\\Art\\LoaderArc"
local LOADER_LOGO = "Interface\\AddOns\\HastesSuperTweaks\\Art\\LogoTint"
local LOADER_SIZE, LOADER_LOGO_SIZE = 56, 26
local LOADER_TURN, LOADER_BREATH, LOADER_DIM = 0.9, 0.8, 0.45 -- seconds a turn, seconds each way, the logo's dimmest

local function LoaderShown(self)
    self.spin:Play()
    self.breath:Play()
end
local function LoaderHidden(self)
    self.spin:Stop()
    self.breath:Stop()
end

function K.Loader(parent)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(LOADER_SIZE, LOADER_SIZE)
    f:Hide()
    local arc = f:CreateTexture(nil, "ARTWORK")
    arc:SetAllPoints()
    arc:SetTexture(LOADER_ARC)
    W.Paint(arc, P.accent)
    f.spin = arc:CreateAnimationGroup()
    f.spin:SetLooping("REPEAT")
    local turn = f.spin:CreateAnimation("Rotation")
    turn:SetDegrees(-360)
    turn:SetDuration(LOADER_TURN)
    local logo = f:CreateTexture(nil, "ARTWORK")
    logo:SetSize(LOADER_LOGO_SIZE, LOADER_LOGO_SIZE)
    logo:SetPoint("CENTER")
    logo:SetTexture(LOADER_LOGO)
    W.Paint(logo, P.logo)
    f.breath = logo:CreateAnimationGroup()
    f.breath:SetLooping("BOUNCE")
    local fade = f.breath:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(LOADER_DIM)
    fade:SetDuration(LOADER_BREATH)
    fade:SetSmoothing("IN_OUT")
    f:SetScript("OnShow", LoaderShown)
    f:SetScript("OnHide", LoaderHidden)
    return f
end

-- Shows an item in the game's tooltip beside a frame. listing: the row is an auction, so "Auction listings" decides
-- whether it gets price lines, as on the game's own auction rows.
function K.ItemTip(owner, link, itemKey, listing)
    owner.hstListing = listing or nil
    if link and link:find("battlepet:", 1, true) and BattlePetToolTip_ShowLink then
        BattlePetToolTip_ShowLink(link)
        return
    end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    if link then
        GameTooltip:SetHyperlink(link)
    elseif itemKey and GameTooltip.SetItemKey then
        GameTooltip:SetItemKey(itemKey.itemID, itemKey.itemLevel, itemKey.itemSuffix,
            C_AuctionHouse.GetItemKeyRequiredLevel(itemKey))
    elseif itemKey then
        GameTooltip:SetItemByID(itemKey.itemID)
    end
    GameTooltip:Show()
end

function K.HideItemTip()
    GameTooltip:Hide()
    if BattlePetTooltip then BattlePetTooltip:Hide() end
end

---------------------------------------------------------------------------
-- Buttons
---------------------------------------------------------------------------
local function PaintButton(b)
    local off = not b:IsEnabled()
    local lit = b.lit and not off
    local down = b.down and not off
    if b.style == "primary" then
        -- The main action: the accent at half strength under the accent's rim, in the ink Settings/Widgets.lua picks
        -- for it (C.onPrimary: white, dark on a light accent), as every primary button in the addon is. Palette
        -- colors, so a theme or accent change repaints them.
        b.SetFill(off and P.quietBtn or lit and P.primaryFillLit or P.primaryFill)
        b.SetRim(off and P.btnRimOff or lit and P.bright or P.accent)
        local darkInk = W.InkIsDark(P.primarySeen)
        W.Paint(b.label, off and P.disabled or P.onPrimary)
        if b.label.SetShadowOffset then
            if not off and not darkInk then
                b.label:SetShadowOffset(0, -1)
                b.label:SetShadowColor(0, 0, 0, 0.45)
            else
                b.label:SetShadowOffset(0, 0)
            end
        end
        b:SetAlpha(down and 0.84 or lit and 1 or (off and 0.65 or 0.94))
    elseif b.style == "ghost" or b.style == "link" then
        b.SetFill((b.style == "ghost" and lit) and P.hoverRow or P.clear)
        b.SetRim((b.style == "ghost" and lit) and P.hairline or P.clear)
        W.Paint(b.label, off and P.disabled or lit and P.bright or P.muted)
        if b.label.SetShadowOffset then b.label:SetShadowOffset(0, 0) end
        b:SetAlpha(1)
    else
        -- Secondary button: a lifted surface in a 1-pixel rim, flat as every other button in the addon.
        b.SetFill(off and P.clear or down and P.quietBtnDown or lit and P.quietBtnHover or P.quietBtn)
        b.SetRim(off and P.btnRimOff or lit and P.btnRimLit or P.btnRim)
        W.Paint(b.label, off and P.disabled or lit and P.bright or P.text)
        if b.label.SetShadowOffset then b.label:SetShadowOffset(0, 0) end
        b:SetAlpha(1)
    end
end

-- A key as it's read: "SHIFT-SPACE" is "Shift+Space". Nil for no key.
local KEY_WORDS = { SPACE = "Space", BACKSPACE = "Backspace", ESCAPE = "Esc", ENTER = "Enter", TAB = "Tab", DELETE = "Del",
    CTRL = "Ctrl", SHIFT = "Shift", ALT = "Alt", LALT = "Alt", RALT = "Alt", LSHIFT = "Shift", RSHIFT = "Shift",
    LCTRL = "Ctrl", RCTRL = "Ctrl" }
function K.KeyName(key)
    if not key or key == "" then return nil end
    local text
    for part in key:gmatch("[^-]+") do
        local word = KEY_WORDS[part] or part
        text = text and (text .. "+" .. word) or word
    end
    return text
end

-- A key, drawn as a keycap: a small sunken key with its name.
-- K.Keycap(parent, height) returns it; cap:SetKey(name) writes the name (as K.KeyName gives it) and fits the width.
local KEYCAP_H, KEYCAP_PAD = 18, 6

function K.Keycap(parent, height)
    local cap = CreateFrame("Frame", nil, parent)
    cap:SetHeight(height or KEYCAP_H)
    cap.box = K.Box(cap, P.well, P.btnRim, { radius = 4 })
    cap.text = K.Text(cap, "micro", P.text, "CENTER")
    cap.text:SetPoint("CENTER")
    cap.text:SetShadowOffset(0, 0)
    function cap:SetKey(name)
        if name == self.name then return end
        self.name = name
        self.text:SetText(name or "")
        local h = self:GetHeight()
        self:SetWidth(max(h, floor(self.text:GetStringWidth() + 12)))
    end
    return cap
end

-- A button's label and keycap sit side by side, centered together in the room left of an auto switch; without a
-- keycap the label is centered alone, right of the button's icon if it has one (b.iconRoom, the room that takes).
-- Placed again when the text, the key, the width or the press changes.
local function PlaceContent(b)
    local right = b.autoRight or 6
    local dy = b.down and -1 or 0
    local label, cap = b.label, b.cap
    label:ClearAllPoints()
    if not (cap and cap.on) then
        b.labelRight = right
        label:SetPoint("LEFT", 6 + (b.iconRoom or 0), dy)
        label:SetPoint("RIGHT", -right, dy)
        return
    end
    local capW = cap:GetWidth()
    b.labelRight = right + capW + KEYCAP_PAD
    local room = b:GetWidth() - 6 - right
    local textW = ceil(label.GetUnboundedStringWidth and label:GetUnboundedStringWidth() or label:GetStringWidth())
    textW = max(0, min(textW, room - capW - KEYCAP_PAD))
    local x = 6 + max(0, floor((room - textW - KEYCAP_PAD - capW) / 2))
    label:SetPoint("LEFT", x, dy)
    label:SetPoint("RIGHT", b, "LEFT", x + textW, dy)
    cap:ClearAllPoints()
    cap:SetPoint("LEFT", x + textW + KEYCAP_PAD, 0)
end

-- The height of every toolbar control (Button, Toggle, Input, MoneyInput, Select, Pills), so a row of them lines up.
K.CONTROL_H = 28

-- style: "primary" (solid accent CTA), nil (quiet borderless secondary), "ghost" (hover fill), "link" (plain text).
-- name, when given, is a global name a key binding can click.
function K.Button(parent, text, style, name)
    local b = CreateFrame("Button", name, parent)
    b.style = style
    b.text = text or ""
    b:SetHeight(K.CONTROL_H)
    b.SetRim, b.SetFill = W.Outline(b, 5, P.btnRim, P.quietBtn)
    b.label = K.Text(b, "body", nil, "CENTER")
    b.label:SetPoint("LEFT", 6, 0)
    b.label:SetPoint("RIGHT", -6, 0)
    b.label:SetWordWrap(false)
    b.label:SetText(text or "")
    b:SetMotionScriptsWhileDisabled(true)
    b:RegisterForClicks("LeftButtonUp")
    b:SetScript("OnEnter", function(self)
        self.lit = true
        PaintButton(self)
        if self.tipText or self.tipTitle then W.ShowTooltip(self, self.tipTitle, self.tipText) end
    end)
    b:SetScript("OnLeave", function(self)
        self.lit = false
        self.down = false
        PaintButton(self)
        W.HideTooltip(self)
    end)
    b:SetScript("OnMouseDown", function(self)
        if not self:IsEnabled() then return end
        self.down = true
        PlaceContent(self)
        PaintButton(self)
    end)
    b:SetScript("OnMouseUp", function(self)
        self.down = false
        PlaceContent(self)
        PaintButton(self)
    end)
    function b:SetDisabled(off)
        self:SetEnabled(not off)
        PaintButton(self)
    end
    function b:SetText(value)
        value = value or ""
        if value == self.text then return end
        self.text = value
        self.label:SetText(value)
        if self.fitLeast then self:Fit(self.fitLeast, self.fitPadding) elseif self.cap and self.cap.on then PlaceContent(self) end
    end
    function b:SetKey(key)
        local keyName = K.KeyName(key)
        if keyName == self.keyName then return end
        self.keyName = keyName
        local cap = self.cap
        if keyName and not cap then
            cap = K.Keycap(self, min(KEYCAP_H, self:GetHeight() - 8))
            self.cap = cap
            -- A button sized by its anchors places its label and key again when its width changes.
            self:HookScript("OnSizeChanged", PlaceContent)
        end
        if cap then
            cap.on = keyName ~= nil
            cap:SetShown(cap.on)
            if keyName then cap:SetKey(keyName) end
        end
        PlaceContent(self)
        if self.fitLeast then self:Fit(self.fitLeast, self.fitPadding) end
    end
    function b:SetStyle(value)
        if value == self.style then return end
        self.style = value
        PaintButton(self)
    end
    -- A framed icon (K.Icon) at its left end. Set it before Fit, whose padding then has to hold it too.
    function b:SetIcon(texture)
        if not self.icon then
            local size = self:GetHeight() - 8
            self.icon = K.Icon(self, size)
            self.icon:SetPoint("LEFT", 4, 0)
            self.iconRoom = size + 4
            PlaceContent(self)
        end
        self.icon:SetTexture(texture)
    end
    -- As wide as its label needs, at least `least`; it stays fitted when its text or key changes, so no label is cut
    -- short by a width chosen for another one.
    function b:Fit(least, padding)
        self.fitLeast, self.fitPadding = least or 60, padding
        local width = self.label.GetUnboundedStringWidth and self.label:GetUnboundedStringWidth() or self.label:GetStringWidth()
        local extra = (self.labelRight or 6) - 6
        self:SetWidth(max(self.fitLeast + extra, floor(width + extra + (padding or (self.style == "ghost" and 20 or 30)))))
        if self.cap and self.cap.on then PlaceContent(self) end
        return self
    end
    PaintButton(b)
    return b
end

-- A switch inside a button's right end, behind a hairline: the button runs something now, the switch has it run by
-- itself (the auto scan, the auto Post Scan). It shows a bolt (Nucleo's duotone bolt-speed, Art/Competitive), in the
-- accent on a wash while on.
-- opts: get() and set(on) the setting; tipTitle and tip(on) for its tooltip; disabled() when it can't be turned on.
-- Call b.auto:Refresh() when the setting changes elsewhere. Set the button's height before this, and Fit after.
local AUTO_ART = W.ART .. "Competitive"

local function PaintAuto(t)
    local off = not t:IsEnabled()
    local on = not off and t.opts.get() and true or false
    t.wash:SetShown(on or (t.lit and not off))
    t.wash:SetFill(on and P.wash or P.hoverRow)
    W.Paint(t.icon, off and P.disabled or on and P.accent or t.lit and P.bright or P.muted)
end

local function AutoTip(t)
    local opts = t.opts
    local off = opts.disabled and opts.disabled()
    W.ShowTooltip(t, opts.tipTitle, opts.tip(not off and opts.get() and true or false, off))
end

-- The switch's room: a little wider than the button is tall, with its wash the same distance from the divider and
-- from the button's rim on every side.
local AUTO_WIDER, AUTO_INSET, AUTO_INSET_SMALL = 6, 5, 4

function K.ButtonAuto(b, opts)
    local h = b:GetHeight()
    local big = h >= K.CONTROL_H
    local inset = big and AUTO_INSET or AUTO_INSET_SMALL
    local t = CreateFrame("Button", nil, b)
    t.opts = opts
    t:SetPoint("TOPRIGHT")
    t:SetPoint("BOTTOMRIGHT")
    t:SetWidth(h + AUTO_WIDER)
    t:RegisterForClicks("LeftButtonUp")
    t:SetMotionScriptsWhileDisabled(true)
    local well = CreateFrame("Frame", nil, t)
    well:SetPoint("TOPLEFT", inset, -inset)
    well:SetPoint("BOTTOMRIGHT", -inset, inset)
    t.wash = W.Tint(well, P.wash, { radius = 4 })
    t.icon = W.PixelIcon(t, AUTO_ART, big and 14 or 10, P.muted)
    t.icon:SetPoint("CENTER", well, "CENTER")
    local rule = K.Hairline(b, true, P.btnRim)
    rule:SetPoint("TOP", t, "TOPLEFT", 0, -(inset + 1))
    rule:SetPoint("BOTTOM", t, "BOTTOMLEFT", 0, inset + 1)
    t:SetScript("OnEnter", function(self)
        self.lit = true
        PaintAuto(self)
        AutoTip(self)
    end)
    t:SetScript("OnLeave", function(self)
        self.lit = false
        PaintAuto(self)
        W.HideTooltip(self)
    end)
    t:SetScript("OnClick", function(self)
        self.opts.set(not self.opts.get())
        PaintAuto(self)
        AutoTip(self)
    end)
    function t:Refresh()
        self:SetEnabled(not (self.opts.disabled and self.opts.disabled()))
        PaintAuto(self)
    end
    b.auto = t
    b.autoRight = h + AUTO_WIDER + 2
    PlaceContent(b)
    t:Refresh()
    return t
end

-- A button's label in another role's font. The font object brings its own colour, so the button is painted again
-- with the one its style asks for (K.UseFont alone would leave the font's).
function K.ButtonFont(b, role)
    K.UseFont(b.label, role)
    PaintButton(b)
end

-- A row of small buttons for set amounts (1 5 10 20 100 Max); with totalWidth they fill exactly that width.
function K.QuantityRow(parent, amounts, onPick, totalWidth)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(24)
    local gap = 4
    local n = #amounts
    local equalW = totalWidth and n > 0 and floor((totalWidth - (n - 1) * gap) / n) or nil
    local buttons, x = {}, 0
    for i, amount in ipairs(amounts) do
        local b = K.Button(row, tostring(amount))
        K.ButtonFont(b, "note")
        b.label:SetWordWrap(false)
        b:SetHeight(24)
        if equalW then
            -- Give the last chip any remainder pixels so the row ends flush with totalWidth.
            local w = (i == n) and max(24, totalWidth - x) or equalW
            b:SetWidth(w)
        else
            b:Fit(30, 22)
        end
        b:SetPoint("LEFT", x, 0)
        b:SetScript("OnClick", function() onPick(amount) end)
        x = x + b:GetWidth() + gap
        buttons[i] = b
    end
    row:SetWidth(totalWidth or max(1, x - gap))
    -- Greys out the numbers past this many, and the words when there are none.
    function row:SetMost(most)
        for i, amount in ipairs(amounts) do
            buttons[i]:SetDisabled((type(amount) == "number" and amount or 1) > most)
        end
    end
    return row
end

-- A small round-less square button holding a glyph drawn from the widgets' icons.
function K.Close(parent)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(22, 22)
    local icon = W.CloseIcon(b, 10, P.header)
    icon:SetPoint("CENTER")
    b:SetScript("OnEnter", function() W.Paint(icon, P.bright) end)
    b:SetScript("OnLeave", function() W.Paint(icon, P.header) end)
    return b
end

---------------------------------------------------------------------------
-- Inputs
---------------------------------------------------------------------------
local function NewEdit(parent, numeric)
    local e = CreateFrame("EditBox", nil, parent)
    e:SetAutoFocus(false)
    e:SetFontObject("GameFontHighlight")
    if numeric then e:SetNumeric(true) end
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    e:SetScript("OnEditFocusLost", function(self) self:HighlightText(0, 0) end)
    return e
end

-- For saved-name searches, onChange returns the query still to look up. Navigation needs the
-- answer before moving the cursor, and the palette needs it before Enter chooses the first match.
local function PausedInput(e, spec)
    local timer, pending
    local function Pause()
        if timer then timer:Cancel(); timer = nil end
    end
    local function Complete()
        local query = pending
        timer, pending = nil, nil
        if e:IsVisible() then spec.onPause(query) end
    end
    local function Resume()
        if pending and not timer and e:HasFocus() and e:IsVisible() then timer = C_Timer.NewTimer(0.15, Complete) end
    end
    local function Flush()
        if pending then Pause(); Complete() end
    end
    local function Changed(user)
        Pause()
        pending = user and spec.onChange(e:GetText())
        Resume()
    end
    e:SetScript("OnHide", Pause)
    e:SetScript("OnShow", Resume)
    e:HookScript("OnEditFocusGained", Resume)
    e:HookScript("OnEditFocusLost", Pause)
    return Changed, Flush
end

-- A flat text box. spec: placeholder, numeric, onChange(text), onEnter(text), width, clear (a button at its right end
-- that empties it, then runs onChange("") and onClear()), onArrow(key) for the arrow keys ("UP", "DOWN").
function K.Input(parent, spec)
    spec = spec or {}
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(spec.height or K.CONTROL_H)
    if spec.width then f:SetWidth(spec.width) end
    -- A sunken field: a rim that lights up while pointed at and takes the accent while typing, and a shade along its top.
    f.box = K.Box(f, P.well, P.inputRim, { radius = 5 })
    local shadow = W.Fill(f, P.inputShadow, "ARTWORK", 0)
    shadow:SetPoint("TOPLEFT", 5, -1)
    shadow:SetPoint("TOPRIGHT", -5, -1)
    shadow:SetHeight(1)
    local e = NewEdit(f, spec.numeric)
    local paused, flush
    if e.SetFontObject then K.UseFont(e, "body") end
    e:SetPoint("LEFT", 10, 0)
    e:SetPoint("RIGHT", spec.clear and -26 or -10, 0)
    e:SetHeight(22)
    f.edit = e
    local hint = K.Text(f, "note", P.muted)
    hint:SetPoint("LEFT", 10, 0)
    hint:SetText(spec.placeholder or "")
    local hovered, focused = false, false
    local function PaintRim()
        f.box:SetRim(focused and P.accent or hovered and P.inputRimHover or P.inputRim)
    end
    local clear
    if spec.clear then
        clear = K.Close(f)
        clear:SetPoint("RIGHT", -4, 0)
        clear:Hide()
        clear:SetScript("OnClick", function()
            e:SetText("")
            hint:Show()
            clear:Hide()
            if spec.onChange then spec.onChange("") end
            if spec.onClear then spec.onClear() end
        end)
    end
    if spec.onArrow then
        e:SetAltArrowKeyMode(false)
        e:SetScript("OnArrowPressed", function(_, key)
            if flush and (key == "UP" or key == "DOWN") then flush() end
            spec.onArrow(key)
        end)
    end
    local function changed(self, user)
        local empty = self:GetText() == ""
        hint:SetShown(empty)
        if clear then clear:SetShown(not empty) end
        if paused then paused(user)
        elseif user and spec.onChange then spec.onChange(self:GetText()) end
    end
    e:SetScript("OnTextChanged", changed)
    e:SetScript("OnEnterPressed", function(self)
        if flush and spec.completeOnEnter then flush() end
        self:ClearFocus()
        if spec.onEnter then spec.onEnter(self:GetText()) end
    end)
    e:SetScript("OnEnter", function() hovered = true; PaintRim() end)
    e:SetScript("OnLeave", function() hovered = false; PaintRim() end)
    f:EnableMouse(true)
    f:SetScript("OnEnter", function() hovered = true; PaintRim() end)
    f:SetScript("OnLeave", function() hovered = false; PaintRim() end)
    f:SetScript("OnMouseDown", function() if e:IsEnabled() then e:SetFocus() end end)
    e:SetScript("OnEditFocusGained", function(self)
        focused = true
        self:HighlightText()
        PaintRim()
        if spec.onFocus then spec.onFocus(true) end
    end)
    e:SetScript("OnEditFocusLost", function(self)
        focused = false
        self:HighlightText(0, 0)
        PaintRim()
        if spec.onFocus then spec.onFocus(false) end
    end)
    if spec.onPause then paused, flush = PausedInput(e, spec) end
    function f:GetText() return e:GetText() end
    function f:GetNumber() return tonumber(e:GetText()) or 0 end
    function f:SetText(value)
        e:SetText(value == nil and "" or tostring(value))
        local empty = e:GetText() == ""
        hint:SetShown(empty)
        if clear then clear:SetShown(not empty) end
    end
    function f:SetEnabledLook(on)
        e:SetEnabled(on)
        self:SetAlpha(on and 1 or 0.5)
    end
    function f:Focus() e:SetFocus() end
    return f
end

-- A money field in three parts, gold, silver and copper, each followed by its letter in the color ns.Money gives it.
local COIN_LETTERS = {
    { "g", 1, 0.843, 0, 58, 7 },
    { "s", 0.780, 0.780, 0.812, 22, 2 },
    { "c", 0.929, 0.647, 0.373, 22, 2 },
}

function K.MoneyInput(parent, onChange, onEnter)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(176, K.CONTROL_H)
    f.box = K.Box(f, P.well, P.inputRim, { radius = 5 })
    local shadow = W.Fill(f, P.inputShadow, "ARTWORK", 0)
    shadow:SetPoint("TOPLEFT", 5, -1)
    shadow:SetPoint("TOPRIGHT", -5, -1)
    shadow:SetHeight(1)
    local parts = {}
    local hovered = false
    local function PaintRim()
        f.box:SetRim(f:HasFocus() and P.accent or hovered and P.inputRimHover or P.inputRim)
    end
    local x = 8
    for i, spec in ipairs(COIN_LETTERS) do
        if i > 1 then
            local sep = W.Fill(f, P.inputSep, "ARTWORK", 0)
            sep:SetSize(1, 16)
            sep:SetPoint("LEFT", f, "LEFT", x - 5, 0)
        end
        local e = NewEdit(f, true)
        if e.SetFontObject then K.UseFont(e, "body") end
        e:SetSize(spec[5], 22)
        e:SetPoint("LEFT", x, 0)
        e:SetJustifyH("RIGHT")
        e:SetMaxLetters(spec[6])
        -- Gold, silver and copper keep their own colours, which no theme changes: given to the painter, so it
        -- knows what is on the letter and a theme switch doesn't repaint them the theme's grey.
        spec.color = spec.color or { spec[2], spec[3], spec[4] }
        local letter = K.Text(f, "note", spec.color, "LEFT")
        letter:SetText(spec[1])
        letter:SetWidth(10)
        letter:SetPoint("LEFT", e, "RIGHT", 2, 0)
        x = x + spec[5] + 22
        parts[i] = e
        e:SetScript("OnTextChanged", function(self, user)
            if user then
                if onChange then onChange(f:GetValue()) end
                if i == 2 and #self:GetText() == 2 then parts[3]:SetFocus() end
            end
        end)
        e:SetScript("OnEnterPressed", function(self)
            self:ClearFocus()
            if onEnter then onEnter(f:GetValue()) end
        end)
        e:SetScript("OnTabPressed", function()
            local nextPart = parts[IsShiftKeyDown() and (i == 1 and 3 or i - 1) or (i == 3 and 1 or i + 1)]
            nextPart:SetFocus()
        end)
        e:SetScript("OnEnter", function() hovered = true; PaintRim() end)
        e:SetScript("OnLeave", function() hovered = false; PaintRim() end)
        e:SetScript("OnEditFocusGained", function(self) self:HighlightText(); PaintRim() end)
        e:SetScript("OnEditFocusLost", function(self) self:HighlightText(0, 0); PaintRim() end)
    end
    f:EnableMouse(true)
    f:SetScript("OnEnter", function() hovered = true; PaintRim() end)
    f:SetScript("OnLeave", function() hovered = false; PaintRim() end)
    f:SetScript("OnMouseDown", function() if parts[1]:IsEnabled() then parts[1]:SetFocus() end end)
    function f:GetValue()
        return (tonumber(parts[1]:GetText()) or 0) * 10000 + (tonumber(parts[2]:GetText()) or 0) * 100 + (tonumber(parts[3]:GetText()) or 0)
    end
    function f:SetValue(copper)
        copper = floor(copper or 0)
        local gold = floor(copper / 10000)
        parts[1]:SetText(gold > 0 and gold or "")
        local silver = floor(copper % 10000 / 100)
        parts[2]:SetText((gold > 0 or silver > 0) and silver or "")
        parts[3]:SetText(copper > 0 and copper % 100 or "")
    end
    function f:HasFocus()
        return parts[1]:HasFocus() or parts[2]:HasFocus() or parts[3]:HasFocus()
    end
    function f:SetEnabledLook(on)
        for _, e in ipairs(parts) do e:SetEnabled(on) end
        self:SetAlpha(on and 1 or 0.5)
    end
    function f:Focus() parts[1]:SetFocus() end
    return f
end

-- A dropdown. getEntries() returns values and order; the label follows the value. It's drawn as the buttons are, with
-- a rim and a fill that stand off the cards it sits on, and lights up while pointed at and while open.
local selectLook
function K.Select(parent, getEntries, getValue, onSelect)
    selectLook = selectLook or { rim = P.inputRim, fill = P.well, lit = P.quietBtnHover, open = P.wash, chevron = P.muted }
    local s
    s = W.Select(parent, {
        getEntries = getEntries, getValue = getValue, look = selectLook,
        onSelect = function(key)
            onSelect(key)
            local values = getEntries()
            s:SetText(values[key])
        end,
    })
    s:SetHeight(K.CONTROL_H)
    function s:Refresh()
        local values = getEntries()
        self:SetText(values[getValue()] or "")
    end
    s:Refresh()
    return s
end

local function PaintPill(f, b)
    local on = f.value == b.key
    local useSlider = f.slider ~= nil and f.slider._shown
    local fill = (on and not useSlider) and P.pane or (not on and b.lit) and P.hoverRow or P.clear
    local rim = (on and not useSlider) and P.pillActiveRim or P.clear
    local ink = on and P.bright or b.lit and P.text or P.muted
    if b._fill ~= fill then b._fill = fill; b.SetFill(fill) end
    if b._rim ~= rim then b._rim = rim; b.SetRim(rim) end
    if b._ink ~= ink then b._ink = ink; W.Paint(b.label, ink) end
end

-- A row of choices in a sunken well; the chosen one sits on a backdrop that glides to the next one picked.
function K.Pills(parent, items, onSelect, height, equal)
    local h = height or K.CONTROL_H
    local compact = h < K.CONTROL_H
    local radius = compact and 4 or 5
    local pad = 0
    local gap = 0
    local f = CreateFrame("Frame", nil, parent)
    f:SetHeight(h)
    f.box = K.Box(f, P.well, P.btnRim, { radius = radius })
    -- The backdrop under the chosen pill: fills the exact container height flush with its border, matching sibling buttons.
    local slider = CreateFrame("Frame", nil, f)
    slider:SetHeight(h - pad * 2)
    slider:SetFrameLevel(f:GetFrameLevel() + 1)
    slider.SetRim, slider.SetFill = W.Outline(slider, radius, P.pillActiveRim, P.pane)
    slider:Hide()
    slider._shown = false
    f.slider = slider
    f.buttons = {}
    f.pad, f.gap, f.equal, f.compact = pad, gap, equal and true or false, compact
    local fontRole = compact and "note" or "body"
    local previous
    for _, item in ipairs(items) do
        local b = CreateFrame("Button", nil, f)
        b.key = item[1]
        b:SetHeight(h - pad * 2)
        b:SetFrameLevel(f:GetFrameLevel() + 2)
        b.SetRim, b.SetFill = W.Outline(b, radius, P.clear, P.clear)
        b._fill, b._rim, b._ink = P.clear, P.clear, P.muted
        b.label = K.Text(b, fontRole, P.muted, "CENTER")
        b.label:SetPoint("LEFT", 6, 0)
        b.label:SetPoint("RIGHT", -6, 0)
        b.label:SetWordWrap(false)
        b.label:SetText(item[2])
        if previous then b:SetPoint("LEFT", previous, "RIGHT", gap, 0) else b:SetPoint("LEFT", pad, 0) end
        previous = b
        f.buttons[#f.buttons + 1] = b
        b:SetScript("OnClick", function()
            f:Choose(b.key, true)
            if onSelect then onSelect(b.key) end
        end)
        b:SetScript("OnEnter", function(self) self.lit = true; PaintPill(f, self) end)
        b:SetScript("OnLeave", function(self) self.lit = false; PaintPill(f, self) end)
    end
    local function TargetGeom(self, key)
        local x = self.pad
        for _, b in ipairs(self.buttons) do
            local w = b:GetWidth() or 52
            if b.key == key then return x, w end
            x = x + w + self.gap
        end
        return nil, nil
    end
    local function SyncSlider(self, animate)
        local tx, tw = TargetGeom(self, self.value)
        local s = self.slider
        if not tx then
            if s._shown then s._shown = false; s:Hide() end
            return
        end
        local wasShown = s._shown
        if not wasShown then s._shown = true; s:Show() end
        W.Glide(s, "LEFT", tx, 0, max(12, tw), animate and wasShown, 0.16)
    end
    function f:Refit()
        if self.equal then return end
        local total = self.pad * 2
        local minW = self.compact and 44 or 56
        local padX = self.compact and 20 or 26
        for i, b in ipairs(self.buttons) do
            local tw = b.label.GetUnboundedStringWidth and b.label:GetUnboundedStringWidth() or b.label:GetStringWidth() or 32
            local w = max(minW, floor(tw + padX))
            b:SetWidth(w)
            total = total + w + (i > 1 and self.gap or 0)
        end
        self:SetWidth(total)
        if self.value ~= nil then SyncSlider(self, false) end
    end
    function f:SetLabel(key, text)
        for _, b in ipairs(self.buttons) do
            if b.key == key then
                b.label:SetText(text or "")
                self:Refit()
                return
            end
        end
    end
    if equal then
        -- Hooked: the box's round parts fit themselves to this frame the same way, and a set script would end that.
        f:HookScript("OnSizeChanged", function(self, width)
            local n = #self.buttons
            if n == 0 then return end
            local bw = max(24, (width - pad * 2 - (n - 1) * gap) / n)
            for _, b in ipairs(self.buttons) do b:SetWidth(bw) end
            if self.value ~= nil then SyncSlider(self, false) end
        end)
    else
        f:Refit()
    end
    -- animate: the backdrop glides there (a click). Choosing what is already chosen leaves a glide under way alone,
    -- so a caller that picks the clicked pill again in its onSelect doesn't cut the glide short.
    function f:Choose(key, animate)
        local changed = self.value ~= key
        self.value = key
        if changed or not W.Tweening(self.slider, "glide") then SyncSlider(self, animate and changed) end
        for _, b in ipairs(self.buttons) do PaintPill(self, b) end
    end
    return f
end

-- A line of accent across the top of something, for how far a job has come. nil hides it.
function K.Progress(parent)
    local track = CreateFrame("Frame", nil, parent)
    track:SetHeight(2)
    local bar = W.Fill(track, P.accent, "ARTWORK")
    bar:SetPoint("TOPLEFT")
    bar:SetPoint("BOTTOMLEFT")
    bar:SetWidth(1)
    track:Hide()
    function track:SetProgress(fraction)
        if not fraction then return self:Hide() end
        self:Show()
        bar:SetWidth(max(1, (self:GetWidth() or 1) * min(1, fraction)))
    end
    return track
end

-- A label and a value on one line, for a summary column.
function K.Field(parent, label, width)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(width or 220, 20)
    f.label = K.Text(f, "note", P.muted, "LEFT")
    f.label:SetPoint("LEFT")
    f.label:SetText(label)
    f.value = K.Text(f, "body", P.bright, "RIGHT")
    f.value:SetPoint("RIGHT")
    function f:SetMoney(copper)
        if copper == nil then
            self.value:SetText("")
        else
            self.value:SetText((copper < 0 and "-" or "") .. K.Money(copper))
        end
    end
    return f
end

---------------------------------------------------------------------------
-- Tables. spec: id (remembers hidden columns and the widths the player dragged them to), columnStore (returns the
-- saved table holding each id's columns: the auction house profile's columns by default), rowHeight, columns,
-- onClick(entry, button, row), onEnter(entry, row), onLeave(entry, row), isSelected(entry), dim(entry), empty (text with
-- no rows).
-- A column: key, title, width or fill, justify, text(entry) or field, sort(entry) or field, icon(entry), color(entry).
-- A money column has money(entry) instead of text: copper draws with coins (signed = true puts a + before gains, a -
-- before losses), a string shows as text ("None"), nil shows nothing.
-- A column can also draw: spark(entry) returns a list of values for a sparkline in place of text (sparkColor(entry)
-- colors it), and bar(entry) a share from 0 to 1 for a thin bar under the cell's text (barColor(entry) colors it).
-- table:MoveCursor(delta) moves the keyboard's row.
-- spec.group(entry) returns a number rows are kept together by, lowest first: sorting a column sorts inside each group.
---------------------------------------------------------------------------
local HEADER_H = 28
local ROW_H = 28
local tables = setmetatable({}, { __mode = "k" })

-- What a table remembers about its columns, by its id: a column's key set while it's hidden, and widths (widths by
-- column key) the player dragged columns to.
local function SAHColumns() return S.db.profile.columns end

-- A column can also hide itself (column.hide()), such as the ones that only mean something at an auction house.
local function Hidden(t, column)
    if column.hide and column.hide() then return true end
    local stored = t.id and t.columnStore()[t.id]
    return stored and stored[column.key]
end

-- A label's text's whole width, however narrow the label.
local function TextWidth(label)
    return label.GetUnboundedStringWidth and label:GetUnboundedStringWidth() or label:GetStringWidth() or 0
end
K.TextWidth = TextWidth

---------------------------------------------------------------------------
-- Column widths the player sets, for these tables and the group finder's lists: a grip on the line between two
-- header cells drags a column wider or narrower, and a double click on it puts the column back.
-- The owner (a table or list) keeps visible (its columns shown, left to right) and Layout(), which sets each visible
-- column's _min (the least it takes: K.ColumnMin) and _want (a width the player gave it, or the one being dragged:
-- owner.dragCol at owner.dragW), then lays them out with K.FitColumns and puts the grips on with K.PlaceGrips.
-- owner:SavedWidths(mode) returns its saved widths by column key (nil for none): mode "make" makes them, "drop"
-- forgets them all. owner:ColumnMenu(), when it has one, opens on a right click on a grip as on a header.
-- A grip runs an OnUpdate only while it's held.
---------------------------------------------------------------------------
-- The least a column takes, the least each fill column keeps while the others grow, a grip's width, and the most
-- seconds between a double click's clicks.
local MIN_COL, FILL_MIN, GRIP_W, GRIP_DOUBLE = 40, 80, 8, 0.3

-- The least a column takes: its header's text (need: the header's width with its padding and sort arrow) and
-- MIN_COL. A fixed column its table made narrower keeps its own width as its least, and one without a title (an
-- icon, buttons) keeps its width.
function K.ColumnMin(column, need)
    local least = max(MIN_COL, need or 0)
    if column.fill then return least end
    if not column.title or column.title == "" then return column.width end
    return min(least, column.width)
end

-- Lays the owner's visible columns across width, setting each one's x and w. A width the player gave a column (_want)
-- is kept, no less than its _min, and makes a fill column a fixed one: the fill columns left (_free) share what's
-- over. With no fill column left that way, the given widths of fill columns are set aside so the columns still reach
-- across. A table too narrow for them all takes the fill columns down to FILL_MIN, then the fixed ones toward their
-- _min, each by its share of what it has over that. With fit, a fixed column without a given width grows toward its
-- content's width (_fit: its header, and in a table its money) while the fill columns keep FILL_MIN.
function K.FitColumns(owner, width, fit)
    local visible = owner.visible
    owner.fitWidth = width
    local anyFree = false
    for _, c in ipairs(visible) do
        if c.fill and not c._want then anyFree = true; break end
    end
    local weight, used, fillLeast = 0, 0, 0
    for _, c in ipairs(visible) do
        local free = c.fill and (not anyFree or not c._want) and true or false
        c._free = free
        if free then
            weight = weight + c.fill
            fillLeast = fillLeast + max(c._min, FILL_MIN)
            c.w = 0
        else
            local w = c._want and max(c._min, c._want) or c.width
            c.w = w
            used = used + w
        end
    end
    if fit and weight > 0 then
        local budget = width - used - fillLeast
        for _, c in ipairs(visible) do
            if budget <= 0 then break end
            if not c._free and not c._want and c._fit and c._fit > c.w then
                local add = min(c._fit - c.w, budget)
                c.w, used, budget = c.w + add, used + add, budget - add
            end
        end
    end
    local over = used + fillLeast - width
    if over > 0 then
        local spare = 0
        for _, c in ipairs(visible) do
            if not c._free and c.w > c._min then spare = spare + c.w - c._min end
        end
        if spare > 0 then
            local share = min(1, over / spare)
            for _, c in ipairs(visible) do
                if not c._free and c.w > c._min then
                    local cut = min(c.w - c._min, math.ceil((c.w - c._min) * share))
                    c.w, used = c.w - cut, used - cut
                end
            end
        end
    end
    local left, x = max(0, width - used), 0
    for _, c in ipairs(visible) do
        if c._free then c.w = floor(left * c.fill / weight) end
        c.x = x
        x = x + c.w
    end
end

-- The column the grip after visible column i sizes, and 1 when it grows as the grip goes right or -1 when it shrinks:
-- the column on the left, unless that one fills and the one on the right doesn't (so the line moves with the pointer
-- and a fill column stays). nil when that column has no title to size it by.
local function GripColumn(owner, i)
    local leftCol, rightCol = owner.visible[i], owner.visible[i + 1]
    if not rightCol then return nil end
    local c, sign = leftCol, 1
    if leftCol._free and not rightCol._free then c, sign = rightCol, -1 end
    if not c.title or c.title == "" then return nil end
    return c, sign
end

-- How narrow and how wide the grip can make c: from its _min to taking what the fill columns have over FILL_MIN and
-- any room left at the right.
local function GripBounds(owner, c)
    local slack, total = 0, 0
    for _, o in ipairs(owner.visible) do
        total = total + o.w
        if o._free and o ~= c then slack = slack + o.w - max(o._min, FILL_MIN) end
    end
    slack = slack + (owner.fitWidth or total) - total
    return c._min, max(c._min, c.w + max(0, slack))
end

local function PaintGrip(grip)
    local on = (grip.over or grip.held) and true or false
    if grip.lineOn ~= on then
        grip.lineOn = on
        grip.line:SetShown(on)
    end
end

local function GripX(grip)
    return (GetCursorPosition()) / grip:GetEffectiveScale()
end

local function GripUpdate(grip)
    local w = floor(grip.startW + (GripX(grip) - grip.startX) * grip.sign + 0.5)
    if w < grip.least then w = grip.least elseif w > grip.most then w = grip.most end
    if w == grip.lastW then return end
    grip.lastW = w
    local owner = grip.owner
    owner.dragCol, owner.dragW = grip.col, w
    owner:Layout()
end

-- Let go: a column that moved keeps its width.
local function GripStop(grip)
    if not grip.held then return end
    grip.held = false
    grip:SetScript("OnUpdate", nil)
    local owner = grip.owner
    if owner.dragCol then
        owner:SavedWidths("make")[owner.dragCol.key] = owner.dragW
        owner.dragCol, owner.dragW = nil, nil
        grip.clickedAt = nil
    end
    PaintGrip(grip)
end

-- Puts column c back to the width its table gives it, or with no c every column.
function K.ResetColumnWidths(owner, c)
    local saved = owner:SavedWidths()
    if not saved then return end
    if c then
        if saved[c.key] == nil then return end
        saved[c.key] = nil
        if next(saved) ~= nil then return owner:Layout() end
    end
    owner:SavedWidths("drop")
    owner:Layout()
end

local function NewGrip(owner, i, height)
    local grip = CreateFrame("Frame", nil, owner)
    grip:SetSize(GRIP_W, height)
    -- Over the header cells, so a press on the line never reaches a header's sort click.
    grip:SetFrameLevel(owner:GetFrameLevel() + 3)
    grip:EnableMouse(true)
    grip.owner, grip.index = owner, i
    grip.line = W.Line(W.Fill(grip, P.accent, "OVERLAY"), true)
    grip.line:SetPoint("TOP")
    grip.line:SetPoint("BOTTOM")
    grip.line:Hide()
    grip.lineOn, grip.on = false, true
    grip:SetScript("OnEnter", function(self) self.over = true; PaintGrip(self) end)
    grip:SetScript("OnLeave", function(self) self.over = false; PaintGrip(self) end)
    grip:SetScript("OnMouseDown", function(self, button)
        if button ~= "LeftButton" then return end
        local c, sign = GripColumn(owner, self.index)
        if not c then return end
        local now = GetTime()
        if self.clickedAt and now - self.clickedAt < GRIP_DOUBLE then
            self.clickedAt = nil
            K.ResetColumnWidths(owner, c)
            return
        end
        self.clickedAt = now
        self.col, self.sign, self.startW, self.lastW = c, sign, c.w, c.w
        self.least, self.most = GripBounds(owner, c)
        self.startX = GripX(self)
        self.held = true
        self:SetScript("OnUpdate", GripUpdate)
        PaintGrip(self)
    end)
    grip:SetScript("OnMouseUp", function(self, button)
        if button == "LeftButton" then
            GripStop(self)
        elseif button == "RightButton" and owner.ColumnMenu then
            owner:ColumnMenu()
        end
    end)
    grip:SetScript("OnHide", function(self)
        self.over = false
        GripStop(self)
        PaintGrip(self)
    end)
    owner.grips[i] = grip
    return grip
end

-- Puts a grip on the line after each visible column but the last, made the first time one's needed, and hides the
-- grips of columns there's nothing to size by.
function K.PlaceGrips(owner, height)
    local grips, visible = owner.grips, owner.visible
    local n = #visible
    for i = 1, n - 1 do
        local grip = grips[i] or NewGrip(owner, i, height)
        local on = GripColumn(owner, i) ~= nil
        if on then
            local c = visible[i]
            local x = c.x + c.w
            if grip.placedX ~= x then
                grip.placedX = x
                grip:ClearAllPoints()
                grip:SetPoint("TOP", owner, "TOPLEFT", x, 0)
            end
        end
        if grip.on ~= on then
            grip.on = on
            grip:SetShown(on)
        end
    end
    for i = max(1, n), #grips do
        local grip = grips[i]
        if grip.on then
            grip.on = false
            grip:Hide()
        end
    end
end

local function NewRow(t)
    local row = CreateFrame("Button", nil, t.area.child)
    row:SetHeight(t.rowHeight)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    if t.depthBar then
        row.depthFill = row:CreateTexture(nil, "BACKGROUND", nil, 0)
        row.depthFill:SetPoint("TOPRIGHT", 0, -1)
        row.depthFill:SetPoint("BOTTOMRIGHT", 0, 1)
        row.depthFill:SetWidth(1)
        row.depthFill:Hide()
    end
    row.tint = W.Fill(row, P.hoverRow, "BACKGROUND", 1)
    row.tint:SetAllPoints()
    row.tint:Hide()
    if t.accentRail then
        row.rail = W.Fill(row, P.accent, "OVERLAY")
        row.rail:SetPoint("TOPLEFT", 0, 0)
        row.rail:SetPoint("BOTTOMLEFT", 0, 0)
        row.rail:SetWidth(2)
        row.rail:Hide()
    end
    if t.hasIcons then
        local iconSz = min(22, max(18, t.rowHeight - 6))
        row.icon = K.Icon(row, iconSz)
        row.icon:Hide()
    end
    row.cells = {}
    row:SetScript("OnEnter", function(self)
        self.over = true
        t:PaintRow(self)
        if t.onEnter and self.entry then t.onEnter(self.entry, self) end
    end)
    row:SetScript("OnLeave", function(self)
        self.over = false
        t:PaintRow(self)
        if t.onLeave then t.onLeave(self.entry, self) else K.HideItemTip() end
    end)
    row:SetScript("OnHide", function(self)
        if self.over then
            self.over = false
            t:PaintRow(self)
        end
    end)
    row:SetScript("OnClick", function(self, button)
        if t.onClick and self.entry then t.onClick(self.entry, button, self) end
    end)
    t.rows[#t.rows + 1] = row
    return row
end

local Table = {}

function Table:PaintRow(row)
    local entry = row.entry
    local selected = entry and (entry == self.cursor or self.isSelected and self.isSelected(entry))
    local tint = selected and P.selRow or row.over and P.hoverRow
    if tint and tint ~= row.tintColor then
        row.tintColor = tint
        W.Paint(row.tint, tint)
    end
    local showTint = tint and true or false
    if row.tintShown ~= showTint then
        row.tintShown = showTint
        row.tint:SetShown(showTint)
    end
    if row.rail then
        local showRail = (selected and entry ~= nil) and true or false
        if row.railShown ~= showRail then
            row.railShown = showRail
            row.rail:SetShown(showRail)
        end
    end
end

-- The widths the player dragged this table's columns to, by column key (see K.FitColumns).
function Table:SavedWidths(mode)
    if not self.id then return nil end
    local all = self.columnStore()
    local stored = all[self.id]
    if mode == "drop" then
        if stored then
            stored.widths = nil
            if next(stored) == nil then all[self.id] = nil end
        end
        return nil
    end
    if mode == "make" then
        if not stored then stored = {}; all[self.id] = stored end
        if not stored.widths then stored.widths = {} end
    end
    return stored and stored.widths
end

-- Column positions from the table's width (K.FitColumns): a fixed column grows to fit its header and sort chevron,
-- and the widest money it has shown (_money, see FitMoney), whenever the table has room, so neither truncates when it
-- needn't.
function Table:Layout()
    local width = self.area:GetWidth() or 0
    if width <= 1 then return end
    local visible = self.visible
    if visible then wipe(visible) else visible = {}; self.visible = visible end
    for _, c in ipairs(self.columns) do
        c._vis = nil
        if not Hidden(self, c) then
            visible[#visible + 1] = c
            c._vis = #visible
        end
    end
    local visN = #visible
    local headed = not self.noHeader
    local headerOf, saved = self.headerOf, self:SavedWidths()
    local dragCol, dragW = self.dragCol, self.dragW
    for idx, c in ipairs(visible) do
        local need = 0
        if headed and c.title and c.title ~= "" then
            local tw = TextWidth(headerOf[c].label)
            if tw > 0 then
                need = floor(tw + (idx == 1 and 12 or 8) + (idx == visN and 12 or 8) + (c.noSort and 4 or 18))
            end
        end
        c._fit = max(need, c._money or 0)
        c._min = K.ColumnMin(c, need)
        c._want = (c == dragCol and dragW) or (saved and saved[c.key]) or nil
    end
    K.FitColumns(self, width, true)
    for i, column in ipairs(self.columns) do
        local h = self.headers[i]
        local vIdx = column._vis
        local shown = headed and vIdx ~= nil
        h:SetShown(shown)
        if shown then
            h.visIdx, h.visN = vIdx, visN
            h:ClearAllPoints()
            h:SetPoint("TOPLEFT", self, "TOPLEFT", column.x, 0)
            h:SetSize(column.w, HEADER_H)
            self:PositionHeader(h, column)
        end
    end
    if headed and self.id then K.PlaceGrips(self, HEADER_H) end
    self:Render()
end

-- Places a column header's label and sort chevron, the chevron beside the label and clear of it.
function Table:PositionHeader(h, column)
    local padL = (h.visIdx == 1) and 12 or 8
    local padR = (h.visIdx == h.visN) and 12 or 8
    local active = column.key == self.sortKey
    h.placedActive = active
    local arrowSpace = active and 14 or 0
    local label = h.label
    label:ClearAllPoints()
    if column.justify == "RIGHT" then
        label:SetPoint("LEFT", h, "LEFT", padL + arrowSpace, 0)
        label:SetPoint("RIGHT", h, "RIGHT", -padR, 0)
    elseif column.justify == "CENTER" then
        label:SetPoint("LEFT", h, "LEFT", padL, 0)
        label:SetPoint("RIGHT", h, "RIGHT", -padR, 0)
    else
        label:SetPoint("LEFT", h, "LEFT", padL, 0)
        label:SetPoint("RIGHT", h, "RIGHT", -(padR + arrowSpace), 0)
    end
    local avail = max(0, (column.w or 0) - padL - padR - arrowSpace)
    local raw = label.GetUnboundedStringWidth and label:GetUnboundedStringWidth() or label:GetStringWidth() or 0
    local title = min(avail, raw)
    h.arrow:ClearAllPoints()
    if column.justify == "RIGHT" then
        h.arrow:SetPoint("RIGHT", h, "RIGHT", -(padR + floor(title) + 5), 0)
    elseif column.justify == "CENTER" then
        h.arrow:SetPoint("LEFT", h, "CENTER", floor(min(raw, max(0, (column.w or 0) - 18)) / 2) + 5, 0)
    else
        h.arrow:SetPoint("LEFT", h, "LEFT", padL + floor(title) + 5, 0)
    end
end

-- What an empty table shows: the loader while something's on its way, or else its empty text.
function Table:PaintEmpty()
    local none = #self.entries == 0
    self.emptyText:SetShown(none and not self.loading and (self.empty or "") ~= "")
    if self.loader then self.loader:SetShown(none and self.loading or false) end
end

function Table:SetLoading(on)
    self.loading = on
    if on and not self.loader then
        self.loader = K.Loader(self)
        self.loader:SetPoint("CENTER", self.area)
    end
    self:PaintEmpty()
end

-- A row whose numbers count up from nothing (rollAt gives when that began), with a glow that fades meanwhile. Returns
-- how far along it is and when it ends, or nil for a row that isn't rolling.
local ROW_ROLL_DUR = 0.48
local function RollRow(t, row, now)
    local at = now and t.rollAt(row.entry)
    local elapsed = at and now - at
    if elapsed and elapsed < ROW_ROLL_DUR then
        local inv = 1 - max(0, elapsed / ROW_ROLL_DUR)
        local fill = row.popFill
        if not fill then
            fill = W.Fill(row, P.accent, "BACKGROUND", 3)
            fill:SetAllPoints()
            row.popFill = fill
        end
        fill:SetAlpha(inv * 0.16)
        if not row.popShown then row.popShown = true; fill:Show() end
        return 1 - inv * inv * inv, at + ROW_ROLL_DUR
    end
    if row.popShown then row.popShown = false; row.popFill:Hide() end
end

-- Each frame of it writes only the rows that are rolling.
local function RollTick(t)
    local now = GetTime()
    for i = 1, #t.rows do
        local row = t.rows[i]
        if row.popShown then t:FillRow(row, row.entry, (RollRow(t, row, now))) end
    end
    if t.moneyGrew then
        t.moneyGrew = nil
        t:Layout()
    end
end
local function RollDone(t)
    t.rollUntil = nil
    t:Render()
end

function Table:Render()
    local entries = self.entries
    local area = self.area
    local height = area:GetHeight() or 0
    -- Setting the content height can scroll, and scrolling renders.
    if not self.visible or height <= 1 or self.rendering then return end
    self.rendering = true
    local rowH = self.rowHeight
    if self.contentHeight ~= #entries * rowH then
        self.contentHeight = #entries * rowH
        area:SetContentHeight(self.contentHeight)
    end
    local offset = area:GetVerticalScroll() or 0
    local first = floor(offset / rowH)
    local count = min(floor(height / rowH) + 2, #entries - first)
    while #self.rows < count do NewRow(self) end
    local width = area:GetWidth()
    local rollNow = (self.rollAt and W.Animates()) and GetTime() or nil
    local maxRollEnd
    for i, row in ipairs(self.rows) do
        local entry = entries[first + i]
        if i > count or entry == nil then
            if row.popShown then row.popShown = false; row.popFill:Hide() end
            if row.entry ~= nil or row:IsShown() then row.entry = nil; row.over = false; row:Hide() end
        else
            row.entry = entry
            local y = -(first + i - 1) * rowH
            if row.placedY ~= y then
                row.placedY = y
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", area.child, "TOPLEFT", 0, y)
            end
            if row.placedW ~= width then
                row.placedW = width
                row:SetWidth(width)
            end
            if row.depthFill then
                local share = self.depthBar and self.depthBar(entry) or nil
                if share and share > 0 then
                    local dw = max(2, floor(width * min(1, share)))
                    if row.depthW ~= dw then
                        row.depthW = dw
                        row.depthFill:SetWidth(dw)
                    end
                    local dc = self.depthColor and self.depthColor(entry) or P.depthNeutral
                    if row.depthC ~= dc then
                        row.depthC = dc
                        row.depthFill:SetColorTexture(dc[1], dc[2], dc[3], dc[4] or 0.08)
                    end
                    if not row.depthShown then
                        row.depthShown = true
                        row.depthFill:Show()
                    end
                elseif row.depthShown then
                    row.depthShown = false
                    row.depthFill:Hide()
                end
            end
            local eased, ends = RollRow(self, row, rollNow)
            if ends and (not maxRollEnd or ends > maxRollEnd) then maxRollEnd = ends end
            self:FillRow(row, entry, eased)
            self:PaintRow(row)
            local alpha = self.dim and self.dim(entry) and 0.45 or 1
            if row.shownAlpha ~= alpha then
                row.shownAlpha = alpha
                row:SetAlpha(alpha)
            end
            row:Show()
        end
    end
    self:PaintEmpty()
    self.rendering = false
    -- Laid out again only when an amount was wider than any before it, so this ends.
    if self.moneyGrew then
        self.moneyGrew = nil
        return self:Layout()
    end
    if maxRollEnd and self:IsVisible() then
        if not self.rollUntil or maxRollEnd > self.rollUntil then
            self.rollUntil = maxRollEnd
            W.Tween(self, "rowRoll", 0, 1, max(0.05, maxRollEnd - rollNow), RollTick, RollDone)
        end
    elseif self.rollUntil then
        self.rollUntil = nil
        W.CancelTween(self, "rowRoll", false)
    end
end

-- A money cell was written: the column remembers the widest amount it has shown, in its padding, and the table lays
-- itself out again when that's wider than the column (coin icons take more room than letters).
local function FitMoney(t, c, cell, padding)
    local need = math.ceil(TextWidth(cell)) + padding
    if need <= (c._money or 0) then return end
    c._money = need
    if need > c.w and not c._free and not c._want then t.moneyGrew = true end
end

function Table:FillRow(row, entry, eased)
    local rowIcon
    local visN = #self.visible
    local iconSz = min(22, max(18, self.rowHeight - 6))
    for i, c in ipairs(self.visible) do
        local cell = row.cells[i]
        if not cell then
            cell = K.Text(row, "body")
            cell:SetWordWrap(false)
            row.cells[i] = cell
        end
        local padL = (i == 1 and not self.noHeader) and 12 or 8
        local padR = (i == visN and not self.noHeader) and 12 or 8
        local left = c.x + padL
        if c.icon then
            local texture = c.icon(entry)
            if texture then
                rowIcon = texture
                local indent = c.indent and c.indent(entry) or 0
                local iconAt = left + indent
                if row.iconAt ~= iconAt then
                    row.iconAt = iconAt
                    row.icon:ClearAllPoints()
                    row.icon:SetPoint("LEFT", row, "LEFT", iconAt, 0)
                end
                left = left + iconSz + 8 + indent
            elseif c.indent then
                left = left + c.indent(entry)
            end
        elseif c.indent then
            left = left + c.indent(entry)
        end
        local right = c.x + c.w - padR
        if cell.placedLeft ~= left or cell.placedRight ~= right then
            cell.placedLeft, cell.placedRight = left, right
            cell:ClearAllPoints()
            cell:SetPoint("LEFT", row, "LEFT", left, 0)
            cell:SetPoint("RIGHT", row, "LEFT", right, 0)
        end
        local justify = c.justify or "LEFT"
        if cell.placedJustify ~= justify then
            cell.placedJustify = justify
            cell:SetJustifyH(justify)
        end
        local color = c.color and c.color(entry) or P.text
        local text
        if c.money then
            local money = c.money(entry)
            if type(money) == "number" then
                if eased and c.roll == "money" then
                    money = floor(money * eased + (money < 0 and -0.5 or 0.5))
                end
                -- Scrolling redraws every row: the same copper gives the same string, so it's built once per cell.
                local letters = ns.MoneyLetters()
                if cell.moneyOf == money and cell.moneySigned == c.signed and cell.moneyLetters == letters then
                    text = cell.moneyText
                else
                    local prefix = money < 0 and "-" or (c.signed and money > 0) and "+" or ""
                    text = prefix .. K.Money(money)
                    cell.moneyOf, cell.moneySigned, cell.moneyText, cell.moneyLetters = money, c.signed, text, letters
                end
            else
                text = money or ""
                cell.moneyOf = nil
            end
        elseif c.percent then
            local pct = c.percent(entry)
            if type(pct) == "number" then
                if eased and c.roll == "percent" then pct = pct * eased end
                text = K.Percent(pct)
            else
                text = c.text and c.text(entry) or ""
            end
            cell.moneyOf = nil
        elseif c.roll == "int" then
            local v = c.value and c.value(entry) or entry[c.field or c.key]
            if type(v) == "number" then
                if eased then v = floor(v * eased + 0.5) end
                text = tostring(v)
            else
                text = v or ""
            end
            cell.moneyOf = nil
        elseif c.text then
            text = c.text(entry)
            cell.moneyOf = nil
        else
            text = entry[c.field or c.key]
            cell.moneyOf = nil
        end
        if text == nil then text = "" end
        if cell.shownText ~= text then
            cell.shownText = text
            cell:SetText(text)
            if c.money then FitMoney(self, c, cell, left - c.x + padR + 1) end
        end
        if cell.painted ~= color then
            cell.painted = color
            W.Paint(cell, color)
        end
        cell:Show()
        local spark = row.sparks and row.sparks[i]
        local values = c.spark and c.spark(entry)
        if values then
            local sparkW, sparkH = max(10, c.w - 12), self.rowHeight - 8
            if not spark then
                row.sparks = row.sparks or {}
                spark = K.Spark(row, sparkW, sparkH)
                row.sparks[i] = spark
            end
            spark:Resize(sparkW, sparkH)
            if spark.placedAt ~= left then
                spark.placedAt = left
                spark:ClearAllPoints()
                spark:SetPoint("LEFT", row, "LEFT", left, 0)
            end
            spark:SetValues(values, c.sparkColor and c.sparkColor(entry) or nil)
            spark:Show()
        elseif spark then
            spark:Hide()
        end
        local bar = row.bars and row.bars[i]
        local share = c.bar and c.bar(entry)
        if share then
            if not bar then
                row.bars = row.bars or {}
                bar = row:CreateTexture(nil, "BORDER")
                bar:SetHeight(2)
                row.bars[i] = bar
            end
            local barW = max(1, floor((c.w - 12) * min(1, max(0, share))))
            if bar.placedAt ~= left then
                bar.placedAt = left
                bar:ClearAllPoints()
                bar:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", left, 2)
            end
            if bar.placedW ~= barW then
                bar.placedW = barW
                bar:SetWidth(barW)
            end
            local barColor = c.barColor and c.barColor(entry) or P.accent
            if bar.painted ~= barColor then
                bar.painted = barColor
                bar:SetColorTexture(barColor[1], barColor[2], barColor[3], barColor[4] or 0.85)
            end
            bar:Show()
        elseif bar then
            bar:Hide()
        end
    end
    for i = #self.visible + 1, #row.cells do
        row.cells[i]:Hide()
        if row.sparks and row.sparks[i] then row.sparks[i]:Hide() end
        if row.bars and row.bars[i] then row.bars[i]:Hide() end
    end
    if row.icon then
        if rowIcon then
            if row.shownIcon ~= rowIcon then
                row.shownIcon = rowIcon
                row.icon:SetTexture(rowIcon)
            end
            row.icon:Show()
        else
            row.icon:Hide()
        end
    end
end

local function SortValue(column, entry)
    if column.sort then return column.sort(entry) end
    return entry[column.field or column.key]
end

-- Ties keep the order the rows came in. The order is kept beside the rows, never on them: rows can be saved data.
local orderOf = {}
function Table:Sort()
    local column
    for _, c in ipairs(self.columns) do if c.key == self.sortKey then column = c end end
    local group = self.group
    if column or group then
        local reverse = self.sortReverse
        for i, e in ipairs(self.entries) do orderOf[e] = i end
        table.sort(self.entries, function(a, b)
            -- Rows stay with their group, whatever the column.
            if group then
                local ga, gb = group(a), group(b)
                if ga ~= gb then return ga < gb end
            end
            if not column then return (orderOf[a] or 0) < (orderOf[b] or 0) end
            local x, y = SortValue(column, a), SortValue(column, b)
            if x == y or x == nil or y == nil or type(x) ~= type(y) then
                if x == nil and y ~= nil then return false end
                if y == nil and x ~= nil then return true end
                return (orderOf[a] or 0) < (orderOf[b] or 0)
            end
            if reverse then return x > y end
            return x < y
        end)
        wipe(orderOf)
    end
    for i, c in ipairs(self.columns) do
        local h = self.headers[i]
        local active = c.key == self.sortKey
        h.arrow:SetShown(active)
        W.Paint(h.label, active and P.accent or P.muted)
        if active then h.arrow:Point(self.sortReverse and "DOWN" or "UP") end
        -- Sorting runs for every page of results; only a header whose arrow came or went has moved. Layout clears
        -- this when the columns themselves move.
        if h.visIdx and h.placedActive ~= active then
            h.placedActive = active
            self:PositionHeader(h, c)
        end
    end
end

-- Shows these rows. keepScroll leaves the view where it is. The table sorts its own copy: callers count on their list
-- keeping its order (listings cheapest first, posting history newest first).
function Table:SetEntries(entries, keepScroll)
    local shown = self.entries
    if shown == entries then shown = {} end
    local count = entries and #entries or 0
    for i = 1, count do shown[i] = entries[i] end
    for i = #shown, count + 1, -1 do shown[i] = nil end
    self.entries = shown
    -- The keyboard's row goes with its entry.
    local cursor = self.cursor
    if cursor then
        local kept = false
        for i = 1, count do
            if shown[i] == cursor then kept = true; break end
        end
        if not kept then self.cursor = nil end
    end
    self:Sort()
    if not keepScroll then self.area:ScrollTo(0) end
    if not self.visible then self:Layout() else self:Render() end
end

function Table:SortBy(key, reverse)
    self.sortKey, self.sortReverse = key, reverse and true or false
    self:Sort()
end

function Table:Redraw() if self.visible then self:Render() end end

-- Moves the keyboard's row by delta (from none: to the first), keeps it in view and returns its entry.
function Table:MoveCursor(delta)
    local entries = self.entries
    local n = #entries
    if n == 0 then return nil end
    local at = 0
    local cursor = self.cursor
    if cursor then
        for i = 1, n do
            if entries[i] == cursor then at = i; break end
        end
    end
    at = min(n, max(1, at + delta))
    self.cursor = entries[at]
    local rowH, area = self.rowHeight, self.area
    local top, height, scroll = (at - 1) * rowH, area:GetHeight() or 0, area:GetVerticalScroll() or 0
    if top < scroll then
        area:ScrollTo(top)
    elseif top + rowH > scroll + height then
        area:ScrollTo(top + rowH - height)
    end
    self:Redraw()
    return self.cursor
end

function Table:ClearCursor()
    if not self.cursor then return end
    self.cursor = nil
    self:Redraw()
end

function Table:SetEmpty(text)
    self.empty = text
    self.emptyText:SetText(text or "")
    self:PaintEmpty()
end

-- Draws every table's rows again, such as after the money style changed.
function K.RedrawTables()
    for t in pairs(tables) do t:Redraw() end
end

-- The header's right-click menu: which columns show, and putting their widths back.
function Table:ColumnMenu()
    if not MenuUtil then return end
    local t = self
    MenuUtil.CreateContextMenu(t, function(_, root)
        for _, column in ipairs(t.columns) do
            if column.title and column.title ~= "" and not (column.hide and column.hide()) then
                root:CreateCheckbox(column.title,
                    function() return not Hidden(t, column) end,
                    function()
                        local all = t.columnStore()
                        local stored = all[t.id] or {}
                        all[t.id] = stored
                        local shown = 0
                        for _, c in ipairs(t.columns) do if not stored[c.key] then shown = shown + 1 end end
                        if not stored[column.key] and shown <= 1 then return end
                        stored[column.key] = not stored[column.key] or nil
                        t:Layout()
                    end)
            end
        end
        if root.CreateDivider then root:CreateDivider() end
        local reset = root:CreateButton("Reset column widths", function() K.ResetColumnWidths(t) end)
        if not t:SavedWidths() and reset and reset.SetEnabled then reset:SetEnabled(false) end
    end)
end

function K.Table(parent, spec)
    local t = CreateFrame("Frame", nil, parent)
    for key, value in pairs(Table) do t[key] = value end
    t.id, t.columns, t.onClick, t.onEnter, t.onLeave = spec.id, spec.columns, spec.onClick, spec.onEnter, spec.onLeave
    t.columnStore = spec.columnStore or SAHColumns
    t.isSelected, t.dim, t.empty, t.group = spec.isSelected, spec.dim, spec.empty, spec.group
    t.depthBar, t.depthColor, t.accentRail, t.rollAt = spec.depthBar, spec.depthColor, spec.accentRail, spec.rollAt
    t.rowHeight = spec.rowHeight or ROW_H
    tables[t] = true
    t.noHeader = spec.noHeader
    for i = 1, #t.columns do
        if t.columns[i].icon then t.hasIcons = true; break end
    end
    t.entries, t.rows, t.headers, t.headerOf, t.grips = {}, {}, {}, {}, {}
    if not t.noHeader then
        -- The header's tint, and a line under it.
        local headBg = W.Fill(t, P.tableHead, "BACKGROUND", 0)
        headBg:SetPoint("TOPLEFT", 0, 0)
        headBg:SetPoint("TOPRIGHT", -10, 0)
        headBg:SetHeight(HEADER_H)
        local divider = K.Hairline(t, false, P.tableHeadRule)
        divider:SetPoint("TOPLEFT", 0, -HEADER_H)
        divider:SetPoint("TOPRIGHT", -10, -HEADER_H)
    end
    t.area = W.ScrollArea(t)
    t.area:SetPoint("TOPLEFT", 0, t.noHeader and 0 or -(HEADER_H + 1))
    t.area:SetPoint("BOTTOMRIGHT", -10, 0)
    t.area.onScroll = function() t:Render() end
    t.area:SetScript("OnMouseWheel", function(self, delta)
        self:ScrollTo(self:GetVerticalScroll() - delta * t.rowHeight * 3)
    end)
    t.emptyText = K.Text(t, "note", P.muted, "CENTER")
    t.emptyText:SetPoint("TOP", t.area, "TOP", 0, -36)
    t.emptyText:SetText(spec.empty or "")
    t.emptyText:Hide()
    local colN = #t.columns
    for i, column in ipairs(t.columns) do
        local h = CreateFrame("Button", nil, t)
        h:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        h.hover = W.Fill(h, P.hoverRow, "BACKGROUND", 1)
        h.hover:SetAllPoints()
        h.hover:Hide()
        h.label = K.Text(h, "micro", P.muted, column.justify)
        h.label:SetWordWrap(false)
        local padL = (i == 1) and 12 or 8
        local padR = (i == colN) and 12 or 8
        h.label:SetPoint("LEFT", padL, 0)
        h.label:SetPoint("RIGHT", -padR, 0)
        h.label:SetText(column.title or "")
        h.arrow = W.Chevron(h, 10, P.accent)
        h.arrow:SetPoint("LEFT")
        h.arrow:Hide()
        h:SetScript("OnEnter", function(self)
            if not column.noSort then self.hover:Show() end
            W.Paint(self.label, P.bright)
        end)
        h:SetScript("OnLeave", function(self)
            self.hover:Hide()
            W.Paint(self.label, t.sortKey == column.key and P.accent or P.muted)
        end)
        h:SetScript("OnClick", function(_, button)
            if button == "RightButton" then
                if t.id then t:ColumnMenu() end
                return
            end
            if column.noSort then return end
            if t.sortKey == column.key then
                t.sortReverse = not t.sortReverse
            else
                t.sortKey, t.sortReverse = column.key, false
            end
            t:Sort()
            t:Render()
        end)
        t.headers[i] = h
        t.headerOf[column] = h
    end
    -- The columns go by the width of the area in the table, which is told of a new size after the table is: laid out on the
    -- table's own event, they'd still be fitted to the old one.
    t.area:HookScript("OnSizeChanged", function() t:Layout() end)
    t:SetScript("OnShow", function(self) self:Layout() end)
    t:SetScript("OnHide", function(self)
        if self.rollUntil then
            self.rollUntil = nil
            W.CancelTween(self, "rowRoll", false)
        end
    end)
    return t
end

---------------------------------------------------------------------------
-- The dialog: one at a time, over the whole window, which a shade dims behind it.
-- spec: title, text, confirm (button text), onConfirm(dialog) inside the click, onCancel, input (placeholder or true),
-- inputText, inputNumeric, multiline (big text box), confirmDisabled, onInput(text, dialog), hideCancel, cancel text,
-- icon (a texture; an item link in the title brings its item's icon by itself), kind (a key can answer it: its button
-- names the key), byHand (only a click answers it).
---------------------------------------------------------------------------
local dialog
-- Inside the card: its padding, the item icon, the gap from the head (icon, title, text) to what's under it, and from
-- there to the buttons.
local DIALOG_PAD, DIALOG_ICON, DIALOG_GAP, DIALOG_FOOT = 20, 40, 14, 20

local function BuildDialog(parent)
    local veil = CreateFrame("Frame", nil, parent)
    veil:SetAllPoints()
    veil:SetFrameLevel(parent:GetFrameLevel() + 60)
    veil:EnableMouse(true)
    veil:EnableMouseWheel(true)
    veil:SetScript("OnMouseWheel", function() end)
    W.Fill(veil, P.shade, "BACKGROUND"):SetAllPoints()
    -- A click outside the card answers no, as Escape does.
    veil:SetScript("OnMouseDown", function() K.CloseDialog() end)
    local card = CreateFrame("Frame", nil, veil)
    card:SetWidth(420)
    card:SetPoint("CENTER")
    card:EnableMouse(true)
    K.Box(card, P.overlay, P.btnRim, { radius = 8 })
    local icon = K.Icon(card, DIALOG_ICON)
    icon:SetPoint("TOPLEFT", DIALOG_PAD, -DIALOG_PAD)
    icon:Hide()
    local title = K.Text(card, "title", P.bright)
    title:SetWordWrap(true)
    local text = K.Text(card, "body", P.text)
    text:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    text:SetPoint("TOPRIGHT", title, "BOTTOMRIGHT", 0, -6)
    text:SetSpacing(3)
    local input = K.Input(card, { onChange = function(value)
        if dialog.spec and dialog.spec.onInput then dialog.spec.onInput(value, dialog) end
    end, onEnter = function() if dialog.ok:IsEnabled() then dialog.ok:Click() end end })
    input:SetPoint("LEFT", DIALOG_PAD, 0)
    input:SetPoint("RIGHT", -DIALOG_PAD, 0)
    -- A big text box for import and export.
    local box = CreateFrame("Frame", nil, card)
    box:SetHeight(220)
    box:SetPoint("LEFT", DIALOG_PAD, 0)
    box:SetPoint("RIGHT", -DIALOG_PAD, 0)
    K.Box(box, P.well, P.inputRim, { radius = 5 })
    local scroll = W.ScrollArea(box)
    scroll:SetPoint("TOPLEFT", 6, -6)
    scroll:SetPoint("BOTTOMRIGHT", -14, 6)
    local multi = NewEdit(scroll.child)
    multi:SetMultiLine(true)
    multi:SetPoint("TOPLEFT")
    multi:SetWidth(370)
    multi:SetScript("OnTextChanged", function(self)
        scroll:SetContentHeight(self:GetHeight() + 8)
    end)
    box:SetScript("OnMouseDown", function() multi:SetFocus() end)
    local ok = K.Button(card, "OK", "primary")
    ok:SetPoint("BOTTOMRIGHT", -DIALOG_PAD, DIALOG_PAD)
    local no = K.Button(card, "Cancel")
    no:SetPoint("RIGHT", ok, "LEFT", -8, 0)
    no:SetKey("ESCAPE")
    local extra = K.Button(card, "")
    extra:SetPoint("BOTTOMLEFT", DIALOG_PAD, DIALOG_PAD)
    dialog = { veil = veil, card = card, icon = icon, title = title, text = text, input = input, box = box, multi = multi,
        ok = ok, no = no, extra = extra, scroll = scroll }
    -- The action runs before the dialog closes: buying an item out from it was refused by the game when it ran after.
    -- An action that opens another dialog leaves that one up.
    ok:SetScript("OnClick", function()
        local spec = dialog.spec
        local text = spec and (spec.multiline and dialog.multi:GetText() or dialog.input:GetText()) or ""
        dialog.spec = nil
        if spec and spec.onConfirm then spec.onConfirm(dialog, text) end
        if dialog.spec == nil then dialog:Close() end
    end)
    no:SetScript("OnClick", function()
        local spec = dialog.spec
        dialog:Close()
        if spec and spec.onCancel then spec.onCancel() end
    end)
    extra:SetScript("OnClick", function()
        local spec = dialog.spec
        if spec and spec.onExtra then spec.onExtra(dialog) end
    end)
    function dialog:Close()
        self.input.edit:ClearFocus()
        self.multi:ClearFocus()
        self.veil:Hide()
        self.spec = nil
    end
    veil:Hide()
    -- Escape answers no.
    K.BackLayer(veil, K.CloseDialog)
end

function K.Dialog(spec)
    if not dialog then BuildDialog(S.Window.frame) end
    local d = dialog
    -- A question still open that this one doesn't update is answered no.
    local old = d.spec
    if old and old.onCancel and not spec.replaces then old.onCancel() end
    d.spec = spec
    -- The item the question is about, by its icon: the one given, or that of an item linked in the title.
    local icon = spec.icon
    local itemID = not icon and spec.title and tonumber(spec.title:match("|Hitem:(%d+)"))
    if itemID then icon = C_Item.GetItemIconByID(itemID) end
    d.icon:SetShown(icon ~= nil)
    if icon then d.icon:SetTexture(icon) end
    local left = icon and (DIALOG_PAD + DIALOG_ICON + 14) or DIALOG_PAD
    -- The width first: the title and text wrap to it as they're measured.
    d.card:SetWidth(spec.wide and 540 or 440)
    d.multi:SetWidth(spec.wide and 470 or 370)
    d.title:ClearAllPoints()
    -- Beside an icon the title lines up with its middle when it's a single line with nothing under it.
    d.title:SetPoint("TOPLEFT", left, -DIALOG_PAD)
    d.title:SetPoint("RIGHT", -DIALOG_PAD, 0)
    d.title:SetText(spec.title or "")
    local hasText = spec.text ~= nil and spec.text ~= ""
    d.text:SetText(spec.text or "")
    d.text:SetShown(hasText)
    local head = (d.title:GetStringHeight() or 16) + (hasText and (6 + (d.text:GetStringHeight() or 14)) or 0)
    if icon and head < DIALOG_ICON then
        local drop = floor((DIALOG_ICON - head) / 2)
        d.title:SetPoint("TOPLEFT", left, -DIALOG_PAD - drop)
        head = DIALOG_ICON
    end
    -- What's under the head starts here, down from the card's top.
    local under = DIALOG_PAD + head + DIALOG_GAP
    d.input:SetShown(spec.input and true or false)
    d.box:SetShown(spec.multiline and true or false)
    local body = 0
    if spec.input then
        d.input:ClearAllPoints()
        d.input:SetPoint("TOPLEFT", DIALOG_PAD, -under)
        d.input:SetPoint("TOPRIGHT", -DIALOG_PAD, -under)
        d.input.edit:SetNumeric(spec.inputNumeric and true or false)
        d.input:SetText(spec.inputText or "")
        body = d.input:GetHeight() + DIALOG_GAP
    end
    if spec.multiline then
        d.box:ClearAllPoints()
        d.box:SetPoint("TOPLEFT", DIALOG_PAD, -under)
        d.box:SetPoint("TOPRIGHT", -DIALOG_PAD, -under)
        d.multi:SetText(spec.inputText or "")
        body = d.box:GetHeight() + DIALOG_GAP
    end
    d.ok:SetText(spec.confirm or "OK")
    -- A key answers it (Buy Next's, for a purchase): the button names it.
    d.ok:SetKey(spec.kind == "buy" and not spec.byHand and S.db.profile.keyBuy or nil)
    d.ok:Fit(80)
    d.ok:SetDisabled(spec.confirmDisabled and true or false)
    d.no:SetText(spec.cancel or "Cancel")
    d.no:Fit(70)
    d.no:SetShown(not spec.hideCancel)
    d.extra:SetShown(spec.extra ~= nil)
    if spec.extra then d.extra:SetText(spec.extra); d.extra:Fit(70) end
    d.veil:Show()
    d.card:SetHeight(DIALOG_PAD + head + DIALOG_FOOT + body + d.ok:GetHeight() + DIALOG_PAD)
    W.FadeIn(d.card, 0.14, 0.35)
    if spec.input then d.input.edit:SetFocus() end
    if spec.multiline and spec.focus then d.multi:SetFocus(); d.multi:HighlightText() end
    return d
end

function K.DialogShown() return dialog ~= nil and dialog.veil:IsShown() end

-- Answers yes, as a click on the dialog's button does. For a key: it has to run inside a key press or a click.
-- With a kind, only a dialog of that kind (spec.kind) is answered; one that says byHand takes a click, never a key.
-- Returns whether a dialog was up, answered or not.
function K.ConfirmDialog(kind)
    if not K.DialogShown() then return false end
    local spec = dialog.spec
    if spec and not spec.byHand and (kind == nil or spec.kind == kind) and dialog.ok:IsEnabled() then
        dialog.ok:GetScript("OnClick")(dialog.ok)
    end
    return true
end

-- Closing without an answer is answering no.
function K.CloseDialog()
    local spec = dialog and dialog.spec
    if not spec then return end
    dialog:Close()
    if spec.onCancel then spec.onCancel() end
end

-- A right-click menu. fill(root) adds root:CreateButton(text, fn) and so on.
function K.Menu(owner, fill)
    if MenuUtil and MenuUtil.CreateContextMenu then
        MenuUtil.CreateContextMenu(owner, function(_, root) fill(root) end)
    end
end

---------------------------------------------------------------------------
-- A side list: a 264-unit column with a line down its right edge, sections that fold, and pooled 32-unit rows. One
-- hover tint, one accent bar and one glow fading to the right serve every row.
-- spec:
--   width        default 264
--   placeholder  optional top filter input placeholder (nil omits filter)
--   onFilter(q)  called when filter text changes
--   onSelect(item, button, row)
--   onEnter(item, row) / onLeave(item, row)
--   isSelected(item) -> bool
--   isCollapsed(sectionKey) -> bool
--   onToggleSection(sectionKey)
-- Items passed to rail:SetItems(items):
--   { kind = "pinned"|"section"|"item"|"more", key, label, count, value, valueColor, icon, quality, indent, collapsed, data }
-- A row set in further than the row above it hangs off it: tree lines run down from under the parent's first letter
-- and branch into each of its children, as a file tree's do.
---------------------------------------------------------------------------
local RAIL_PIN_H, RAIL_SEC_H, RAIL_ROW_H = 36, 28, 32
-- Below a pinned row (Market Home): its rule sits in the middle of this gap, clear of the row's highlight.
local RAIL_PIN_GAP = 12
-- How far each level is set in, where a row's content starts at level 0, and where a level's tree line runs: under its
-- rows' first letter. A branch stops TREE_GAP short of the child's content; the line out of a parent starts TREE_STUB
-- below its middle, clear of its text or icon.
local RAIL_INDENT, RAIL_LEFT, TREE_X, TREE_GAP, TREE_STUB = 14, 16, 20, 4, 11
-- A section header's line, below the row's middle: its chevron, title and count all sit on it.
local RAIL_SECTION_Y = -2
-- How strong the selected row's glow starts at its left end; it fades to nothing at the right (W.Paint's hstFade).
local RAIL_GLOW = 0.13

-- Writes a rail row for its item. Scrolling renders every row in view, so a row showing the same item as it did, with
-- the same label, value and look, is left as it is. An item with valueOf has its value worked out the first time it's in
-- view: valueOf(its raw).
local function FillRailRow(row, it, isSec, selected, lit)
    if it.value == nil and it.valueOf then it.value = it.valueOf(it.raw) end
    if row.shownItem == it and row.shownSel == selected and row.shownLit == lit and row.shownLabel == it.label
        and row.shownValue == it.value and row.shownValueColor == it.valueColor and row.shownIcon == it.icon
        and row.shownIndent == it.indent and row.shownCollapsed == it.collapsed and row.shownCount == it._countStr then
        return
    end
    row.shownItem, row.shownSel, row.shownLit, row.shownLabel = it, selected, lit, it.label
    row.shownValue, row.shownValueColor, row.shownIcon = it.value, it.valueColor, it.icon
    row.shownIndent, row.shownCollapsed, row.shownCount = it.indent, it.collapsed, it._countStr
    row.rule:SetShown(it.kind == "pinned")
    if isSec then
        row.icon:Hide()
        row.chev:Show()
        row.chev:Point(it.collapsed and "RIGHT" or "DOWN")
        if row.placedFont ~= "micro" then
            row.placedFont = "micro"
            K.UseFont(row.label, "micro")
        end
        row.label:ClearAllPoints()
        row.label:SetPoint("LEFT", 28, RAIL_SECTION_Y)
        row.label:SetPoint("RIGHT", -44, RAIL_SECTION_Y)
        row.label:SetText(it.label or "")
        row.val:SetPoint("RIGHT", -12, RAIL_SECTION_Y)
        W.Paint(row.label, lit and P.bright or P.muted)
        row.val:SetWidth(32)
        row.val:SetText(it._countStr or "")
        W.Paint(row.val, P.muted)
        return
    end
    row.chev:Hide()
    local font = it.kind == "more" and "note" or "body"
    if row.placedFont ~= font then
        row.placedFont = font
        K.UseFont(row.label, font)
    end
    local leftX = RAIL_LEFT + (it.indent or 0) * RAIL_INDENT
    if it.icon then
        row.icon:ClearAllPoints()
        row.icon:SetPoint("LEFT", leftX, 0)
        row.icon:SetTexture(it.icon)
        row.icon:Show()
        leftX = leftX + 28
    else
        row.icon:Hide()
    end
    local vtxt = it.value or ""
    row.val:SetPoint("RIGHT", -12, 0)
    row.val:SetWidth(0)
    row.val:SetText(vtxt)
    W.Paint(row.val, it.valueColor or (selected and P.bright or P.muted))
    local valBoxW = min(84, vtxt ~= "" and floor((row.val:GetStringWidth() or 0) + 2) or 0)
    if valBoxW > 0 then row.val:SetWidth(valBoxW) end
    row.label:ClearAllPoints()
    row.label:SetPoint("LEFT", leftX, 0)
    row.label:SetPoint("RIGHT", -(valBoxW > 0 and (valBoxW + 20) or 12), 0)
    row.label:SetText(it.label or "")
    W.Paint(row.label, selected and P.bright or (it.kind == "more" and P.accent or P.text))
end

-- Puts a row's tree line for level c in one of its modes: "full" (top to bottom), "upper" (top to the middle, for a
-- last child), "stub" (from under the parent's text to the bottom), or false (none). Lines are made the first time a
-- row needs one at that level, and kept.
local function TreeLine(row, c, mode)
    local g = row.guides[c + 1]
    if not g then
        if not mode then return end
        g = W.Fill(row, P.guide, "ARTWORK")
        W.Line(g, true)
        row.guides[c + 1] = g
    end
    if g.mode == mode then return end
    g.mode = mode
    if not mode then
        g:Hide()
        return
    end
    local x = TREE_X + c * RAIL_INDENT
    g:ClearAllPoints()
    if mode == "stub" then g:SetPoint("TOPLEFT", row, "LEFT", x, -TREE_STUB) else g:SetPoint("TOPLEFT", x, 0) end
    if mode == "upper" then g:SetPoint("BOTTOMLEFT", row, "LEFT", x, 0) else g:SetPoint("BOTTOMLEFT", x, 0) end
    g:Show()
end

-- Draws a row's part of the tree: the lines of the levels above it that go on past it (pass, one bit per level), the
-- line from its parent's level (col, -1 when it has none) with the branch into it, and the line down to its own
-- children (stub). Left alone when nothing about it changed.
local function DrawTree(row, indent, col, pass, isLast, stub)
    if row.treeIndent == indent and row.treeCol == col and row.treePass == pass and row.treeLast == isLast
        and row.treeStub == stub then
        return
    end
    row.treeIndent, row.treeCol, row.treePass, row.treeLast, row.treeStub = indent, col, pass, isLast, stub
    for c = 0, max(indent, #row.guides - 1) do
        local mode = false
        if c == col then
            mode = isLast and "upper" or "full"
        elseif c == indent then
            mode = stub and "stub"
        elseif c < col and floor(pass / 2 ^ c) % 2 == 1 then
            mode = "full"
        end
        TreeLine(row, c, mode)
    end
    local e = row.elbow
    if col >= 0 then
        if not e then
            e = W.Fill(row, P.guide, "ARTWORK")
            W.Line(e)
            row.elbow = e
        end
        local x = TREE_X + col * RAIL_INDENT
        e:ClearAllPoints()
        e:SetPoint("TOPLEFT", row, "LEFT", x, 0)
        e:SetWidth(RAIL_LEFT + indent * RAIL_INDENT - TREE_GAP - x)
        e:Show()
    elseif e then
        e:Hide()
    end
end

function K.Rail(parent, spec)
    spec = spec or {}
    local r = CreateFrame("Frame", nil, parent)
    r:SetWidth(spec.width or 264)
    K.Surface(r, P.chrome)
    local edge = K.Hairline(r, true)
    edge:SetPoint("TOPRIGHT")
    edge:SetPoint("BOTTOMRIGHT")
    -- Where a splitter centers itself, so its line lands on this one.
    r.edge = edge

    local topY = 0
    if spec.placeholder then
        r.filter = K.Input(r, {
            placeholder = spec.placeholder, clear = true, height = 30,
            onChange = function(text) if spec.onFilter then spec.onFilter(text) end end,
        })
        r.filter:SetPoint("TOPLEFT", 10, -10)
        r.filter:SetPoint("TOPRIGHT", -10, -10)
        topY = -48
    end

    r.area = W.ScrollArea(r)
    r.area:SetPoint("TOPLEFT", 0, topY)
    r.area:SetPoint("BOTTOMRIGHT", -1, spec.footerHeight or 0)
    r.area:SetScript("OnMouseWheel", function(self, delta)
        self:ScrollTo(self:GetVerticalScroll() - delta * RAIL_ROW_H * 3)
    end)

    -- One hover tint, one accent bar and one glow, moved to the row they belong to.
    local hoverTex = W.Fill(r.area.child, P.hoverRow, "BACKGROUND", 0)
    hoverTex:Hide()
    local activeGlow = r.area.child:CreateTexture(nil, "BACKGROUND", nil, 1)
    activeGlow:SetColorTexture(1, 1, 1, 1)
    activeGlow.hstFade = RAIL_GLOW
    W.Paint(activeGlow, P.accent)
    activeGlow:Hide()
    local activeBar = W.Fill(r.area.child, P.accent, "OVERLAY")
    activeBar:SetWidth(2)
    activeBar:Hide()
    local activeRow

    r.items, r.offsets, r.heights, r.pool = {}, {}, {}, {}
    -- The tree, per item: its parent's level (-1 for none), the levels above whose lines pass it (bits), whether it is
    -- its parent's last child, whether its first child follows it; and scratch for working them out.
    r.tCol, r.tPass, r.tLast, r.tStub, r.tPar, r.tStack, r.tSib = {}, {}, {}, {}, {}, {}, {}
    local hoveredRow

    local function AcquireRow(idx)
        local row = r.pool[idx]
        if row then return row end
        row = CreateFrame("Button", nil, r.area.child)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row.chev = W.Chevron(row, 10, P.muted)
        row.chev:SetPoint("LEFT", 14, RAIL_SECTION_Y)
        row.chev:Hide()
        row.icon = K.Icon(row, 22)
        row.icon:Hide()
        row.label = K.Text(row, "body", P.text, "LEFT")
        row.label:SetWordWrap(false)
        row.val = K.Text(row, "note", P.muted, "RIGHT")
        row.val:SetPoint("RIGHT", -12, 0)
        row.val:SetWordWrap(false)
        row.rule = K.Hairline(row)
        row.rule:SetPoint("BOTTOMLEFT", 12, -RAIL_PIN_GAP / 2)
        row.rule:SetPoint("BOTTOMRIGHT", -12, -RAIL_PIN_GAP / 2)
        row.rule:Hide()
        row.guides = {}

        row:SetScript("OnEnter", function(self)
            hoveredRow = self
            local it = self.item
            if it then
                hoverTex:ClearAllPoints()
                hoverTex:SetAllPoints(self)
                hoverTex:Show()
                if it.kind == "section" then W.Paint(self.label, P.bright) end
                -- Noted here as well as in Render, or scrolling a row back under the cursor leaves the tooltip of
                -- whatever was shown last.
                r.tipItem = it
                if spec.onEnter then spec.onEnter(it, self) end
            end
        end)
        row:SetScript("OnLeave", function(self)
            if hoveredRow == self then hoveredRow, r.tipItem = nil, nil; hoverTex:Hide() end
            local it = self.item
            if it and it.kind == "section" then W.Paint(self.label, P.muted) end
            if it and spec.onLeave then spec.onLeave(it, self) else K.HideItemTip() end
        end)
        row:SetScript("OnClick", function(self, button)
            local it = self.item
            if not it then return end
            if it.kind == "section" then
                if spec.onToggleSection then spec.onToggleSection(it.key) end
                return
            end
            if spec.onSelect then spec.onSelect(it, button, self) end
        end)
        r.pool[idx] = row
        return row
    end

    local function Render()
        local area = r.area
        local h = area:GetHeight() or 0
        local w = area:GetWidth() or 0
        if h <= 1 or w <= 1 then return end
        local scroll = area:GetVerticalScroll() or 0
        local bottom = scroll + h
        local items, offsets, heights = r.items, r.offsets, r.heights
        local used = 0
        local activeFound = false
        for i = 1, #items do
            local y = offsets[i]
            if y > bottom then break end
            local rh = heights[i]
            if y + rh >= scroll then
                used = used + 1
                local row = AcquireRow(used)
                local it = items[i]
                row.item = it
                -- Scrolling re-renders every visible row: only a row that actually moved or resized is re-anchored.
                if row.placedY ~= y then
                    row.placedY = y
                    row:ClearAllPoints()
                    row:SetPoint("TOPLEFT", area.child, "TOPLEFT", 0, -y)
                end
                if row.placedW ~= w or row.placedH ~= rh then
                    row.placedW, row.placedH = w, rh
                    row:SetSize(w, rh)
                end

                local isSec = it.kind == "section"
                local selected = (not isSec) and spec.isSelected and spec.isSelected(it) or false
                local lit = isSec and row == hoveredRow

                FillRailRow(row, it, isSec, selected, lit)
                DrawTree(row, it.indent or 0, r.tCol[i], r.tPass[i], r.tLast[i], r.tStub[i])

                if selected then
                    activeFound = true
                    if activeRow ~= row then
                        activeRow = row
                        activeBar:ClearAllPoints()
                        activeBar:SetPoint("TOPLEFT", row, "TOPLEFT", 0, 0)
                        activeBar:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
                        activeGlow:ClearAllPoints()
                        activeGlow:SetPoint("TOPLEFT", row, "TOPLEFT", 2, 0)
                        activeGlow:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
                    end
                    activeBar:Show()
                    activeGlow:Show()
                end
                row:Show()
            end
        end
        for i = used + 1, #r.pool do
            local pr = r.pool[i]
            if pr:IsShown() then pr:Hide() end
            pr.item, pr.shownItem = nil, nil
        end
        if hoveredRow and hoveredRow:IsShown() and hoveredRow.item then
            hoverTex:ClearAllPoints()
            hoverTex:SetAllPoints(hoveredRow)
            hoverTex:Show()
            -- The tooltip is only re-shown for a row the mouse has moved onto, not on every scroll step.
            if spec.onEnter and r.tipItem ~= hoveredRow.item then
                r.tipItem = hoveredRow.item
                spec.onEnter(hoveredRow.item, hoveredRow)
            end
        else
            hoveredRow, r.tipItem = nil, nil
            hoverTex:Hide()
        end
        if not activeFound then
            activeRow = nil
            activeBar:Hide()
            activeGlow:Hide()
        end
    end

    r.area.onScroll = Render
    -- The rows go by the area's size, which it is told of after the rail is told of its own.
    r.area:HookScript("OnSizeChanged", Render)
    r:SetScript("OnShow", Render)

    function r:SetItems(items, keepScroll)
        self.items = items or {}
        wipe(self.offsets)
        wipe(self.heights)
        local y = 4
        for i = 1, #self.items do
            local it = self.items[i]
            if it.kind == "section" then
                it._countStr = it.count and tostring(it.count) or ""
            end
            local h = it.kind == "pinned" and RAIL_PIN_H or it.kind == "section" and RAIL_SEC_H or RAIL_ROW_H
            if it.kind == "section" and i > 1 then y = y + 8 end
            self.offsets[i] = y
            self.heights[i] = h
            y = y + h
            if it.kind == "pinned" then y = y + RAIL_PIN_GAP end
        end

        -- The tree. A row's parent is the nearest row above it, in its section, set in less far than it is.
        local list, n = self.items, #self.items
        local col, pass, last, stub = self.tCol, self.tPass, self.tLast, self.tStub
        local par, stack, sib = self.tPar, self.tStack, self.tSib
        local depth = 0
        for i = 1, n do
            local it = list[i]
            local d = it.indent or 0
            par[i], stub[i] = 0, false
            if it.kind == "section" or it.kind == "pinned" then
                depth = 0
            else
                while depth > 0 and (list[stack[depth]].indent or 0) >= d do depth = depth - 1 end
                if depth > 0 then
                    par[i] = stack[depth]
                    -- A parent's first child comes right after it.
                    if par[i] == i - 1 then stub[i - 1] = true end
                end
                depth = depth + 1
                stack[depth] = i
            end
        end
        wipe(sib)
        for i = n, 1, -1 do
            local p = par[i]
            last[i] = p > 0 and not sib[p]
            if p > 0 then sib[p] = true end
        end
        -- Parents come first, so each row takes the lines passing its parent, and its parent's own line when the parent
        -- has a sibling still to come.
        for i = 1, n do
            local p = par[i]
            if p > 0 then
                local gp = par[p]
                col[i] = list[p].indent or 0
                pass[i] = pass[p] + ((gp > 0 and not last[p]) and 2 ^ (list[gp].indent or 0) or 0)
            else
                col[i], pass[i] = -1, 0
            end
        end
        self.area:SetContentHeight(y + 8)
        if not keepScroll then self.area:ScrollTo(0) end
        Render()
    end

    function r:Redraw() Render() end
    return r
end
