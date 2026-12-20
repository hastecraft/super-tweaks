-- Better Cursor: keeps a pointer visible while right-click turning the camera, adds custom glows and rings around the
-- cursor, and shows radial GCD and cast/channel progress rings at the mouse.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST = ns.HST
local IsSecret = ns.IsSecret
local W = ns.Widgets

local M = HST:NewFeature("BetterCursor", {
    name = "Better Cursor", category = "interface", order = 12, command = "cursor", enabledByDefault = false,
    summary = "Keeps your cursor on screen while you turn the camera, with rings.",
    examples = { "mouselook", "highlight", "gcd", "cast" },
    description = "Keeps a pointer on screen while you hold right-click to turn the camera. Can add a glow or ring "
        .. "around your cursor, and rings that fill with your global cooldown and casts.",
})
ns.BetterCursor = M

local ART = "Interface\\AddOns\\HastesSuperTweaks\\Art\\"
local GLOW_ART = ART .. "CampfireGlow"
local POINTER_ART = ART .. "CursorPointer"
local CROSSHAIR_ART = ART .. "CursorCrosshair"
-- The game's global cooldown, read off a spell that has it: the "Global Cooldown" spell where the game's data has
-- one, else the one older data keeps for it. Picked the first time it's needed.
local GCD_SPELLS = { 61304, 29515 }
local gcdSpell

local RINGS = {
    RING      = ART .. "CampfireRing",
    THIN      = ART .. "CampfireRingThin",
    THICK     = ART .. "CampfireRingThick",
    RIMMED    = ART .. "CampfireRingRimmed",
    SEGMENTED = ART .. "CampfireRingSegmented",
    SOFT      = ART .. "CampfireRingSoft",
}
local RING_NAMES = {
    RING      = "Default ring",
    THIN      = "Thin ring",
    THICK     = "Thick ring",
    RIMMED    = "Rimmed ring",
    SEGMENTED = "Segmented ring",
    SOFT      = "Soft ring",
}
local RING_ORDER = { "RING", "THIN", "THICK", "RIMMED", "SEGMENTED", "SOFT" }

-- The highlight's rings can also be none.
local HIGHLIGHT_RING_NAMES, HIGHLIGHT_RING_ORDER = { NONE = "None" }, { "NONE" }
for _, key in ipairs(RING_ORDER) do
    HIGHLIGHT_RING_NAMES[key] = RING_NAMES[key]
    HIGHLIGHT_RING_ORDER[#HIGHLIGHT_RING_ORDER + 1] = key
end

local MOUSELOOK_NAMES = {
    POINT     = "Crisp pointer",
    RING      = "Ring",
    CROSSHAIR = "Reticle crosshair",
    DOT       = "Soft dot",
}
local MOUSELOOK_ORDER = { "POINT", "RING", "CROSSHAIR", "DOT" }

local CAST_EVENTS = {
    "UNIT_SPELLCAST_START",
    "UNIT_SPELLCAST_STOP",
    "UNIT_SPELLCAST_FAILED",
    "UNIT_SPELLCAST_INTERRUPTED",
    "UNIT_SPELLCAST_DELAYED",
    "UNIT_SPELLCAST_CHANNEL_START",
    "UNIT_SPELLCAST_CHANNEL_STOP",
    "UNIT_SPELLCAST_CHANNEL_UPDATE",
}

local defaults = {
    -- Mouselook cursor
    mouselook = true,
    mouselookStyle = "POINT",
    mouselookSize = 32,
    mouselookAlpha = 0.85,
    mouselookClassColor = false,
    mouselookColor = { 1, 1, 1, 1 },
    mouselookCombatOnly = false,

    -- Cursor highlight (ring + glow)
    highlight = true,
    highlightRing = "RING",
    highlightSize = 44,
    highlightAlpha = 0.85,
    highlightClassColor = true,
    highlightColor = { 1, 0.82, 0, 1 },
    highlightGlow = true,
    highlightGlowSize = 56,
    highlightGlowAlpha = 0.45,
    highlightGlowClassColor = true,
    highlightGlowColor = { 1, 0.82, 0, 1 },
    highlightCombatOnly = false,
    highlightHideMouselook = false,

    -- GCD ring
    gcd = true,
    gcdStyle = "THIN",
    gcdSize = 48,
    gcdReverse = false,
    gcdClassColor = false,
    gcdColor = { 1, 1, 1, 0.85 },
    gcdSpark = false,

    -- Cast / channel ring
    cast = true,
    castStyle = "THICK",
    castSize = 60,
    castColor = { 1, 0.78, 0.15, 0.9 },
    channelColor = { 0.25, 0.85, 0.45, 0.9 },
    castSpark = true,
}

ns.Configure(M, defaults, function(m) return m:BuildOptions() end, "Apply")

---------------------------------------------------------------------------
-- Color & API helpers
---------------------------------------------------------------------------
-- Your class color, read when the tweak applies its settings: the class isn't always known while addons load.
local classR, classG, classB = 1, 0.82, 0
local function ReadClassColor()
    local _, class = UnitClass("player")
    if IsSecret(class) or type(class) ~= "string" then return end
    local colors = CUSTOM_CLASS_COLORS or RAID_CLASS_COLORS
    local color = colors and colors[class]
    if color then classR, classG, classB = color.r, color.g, color.b end
end

local function ResolveColor(useClass, color, alphaOverride)
    local a = alphaOverride or (color and color[4]) or 1
    if useClass then return classR, classG, classB, a end
    return color[1] or 1, color[2] or 1, color[3] or 1, a
end

local function GCDSpell()
    if gcdSpell == nil then
        gcdSpell = false
        for _, id in ipairs(GCD_SPELLS) do
            if C_Spell.DoesSpellExist(id) then gcdSpell = id; break end
        end
    end
    return gcdSpell
end

local function ReadGCD()
    local spell = GCDSpell()
    if not spell then return 0, 0 end
    local start, duration = ns.SpellCooldown(spell)
    return type(start) == "number" and start or 0, type(duration) == "number" and duration or 0
end

local function ReadCast()
    local name, _, _, startMS, endMS = UnitCastingInfo("player")
    if not IsSecret(name) and name and not IsSecret(startMS) and not IsSecret(endMS)
        and type(startMS) == "number" and type(endMS) == "number" and endMS > startMS then
        return startMS / 1000, (endMS - startMS) / 1000, false
    end
    name, _, _, startMS, endMS = UnitChannelInfo("player")
    if not IsSecret(name) and name and not IsSecret(startMS) and not IsSecret(endMS)
        and type(startMS) == "number" and type(endMS) == "number" and endMS > startMS then
        return startMS / 1000, (endMS - startMS) / 1000, true
    end
    return nil, nil, false
end

---------------------------------------------------------------------------
-- Cursor overlay frame
---------------------------------------------------------------------------
local anchor -- root frame following the cursor
local lastX, lastY, uiScale = nil, nil, 1
-- Mouselook is the left button holding the camera, turning is the right button steering: the pointer is wanted for
-- both, and the game raises an event for each, so neither has to be asked for every frame.
local inCombat, looking, turning = false, false, false
local mouselooking = false

local function NewRadialCooldown(parent, level)
    local cd = CreateFrame("Cooldown", nil, parent, "CooldownFrameTemplate")
    cd:SetPoint("CENTER")
    cd:SetFrameLevel(level)
    if cd.SetHideCountdownNumbers then cd:SetHideCountdownNumbers(true) end
    if cd.SetDrawBling then cd:SetDrawBling(false) end
    if cd.SetDrawEdge then cd:SetDrawEdge(false) end
    if cd.SetUseCircularEdge then cd:SetUseCircularEdge(true) end
    cd:Hide()
    return cd
end

local SyncUpdate

local function UpdateVisibility()
    if not anchor then return end
    local p = M.db.profile

    local showLook = p.mouselook and mouselooking and (not p.mouselookCombatOnly or inCombat)
    if anchor.lookShown ~= showLook then
        anchor.lookShown = showLook
        anchor.look:SetShown(showLook)
    end

    local showHigh = p.highlight and (not p.highlightCombatOnly or inCombat)
        and not (p.highlightHideMouselook and mouselooking)
    local showRing = showHigh and p.highlightRing ~= "NONE"
    local showGlow = showHigh and p.highlightGlow
    if anchor.ringShown ~= showRing then
        anchor.ringShown = showRing
        anchor.ring:SetShown(showRing)
    end
    if anchor.glowShown ~= showGlow then
        anchor.glowShown = showGlow
        anchor.glow:SetShown(showGlow)
    end
end

local function OnUpdate()
    local x, y = GetCursorPosition()
    if x ~= lastX or y ~= lastY then
        lastX, lastY = x, y
        anchor:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / uiScale, y / uiScale)
    end
end

-- Runs OnUpdate ONLY while at least one cursor layer can render (0 idle CPU when combat-only out of combat).
SyncUpdate = function()
    if not anchor then return end
    local p = M.db.profile
    -- A highlight with no ring and no glow draws nothing, so it needs no frames either.
    local need = (p.highlight and (p.highlightRing ~= "NONE" or p.highlightGlow)
            and (not p.highlightCombatOnly or inCombat))
        or (p.mouselook and mouselooking and (not p.mouselookCombatOnly or inCombat))
        or anchor.gcdShown == true
        or anchor.castShown == true
    if need then
        if not anchor.updating then
            anchor.updating = true
            lastX, lastY = nil, nil
            anchor:Show()
            anchor:SetScript("OnUpdate", OnUpdate)
        end
    elseif anchor.updating then
        anchor.updating = nil
        anchor:SetScript("OnUpdate", nil)
        anchor:Hide()
    end
end

local function RefreshScale()
    local scale = UIParent and UIParent:GetEffectiveScale()
    uiScale = (scale and scale > 0) and scale or 1
    lastX, lastY = nil, nil
end

local function CreateOverlay()
    if anchor then return anchor end
    local f = CreateFrame("Frame", nil, UIParent)
    f:SetSize(1, 1)
    f:SetFrameStrata("TOOLTIP")
    f:SetFrameLevel(100)
    f:EnableMouse(false)

    -- Soft radial glow
    local glow = f:CreateTexture(nil, "BACKGROUND")
    glow:SetTexture(GLOW_ART)
    glow:SetBlendMode("ADD")
    glow:SetPoint("CENTER")
    glow:Hide()
    f.glow = glow

    -- Highlight ring
    local ring = f:CreateTexture(nil, "BORDER")
    ring:SetPoint("CENTER")
    ring:Hide()
    f.ring = ring

    -- GCD & Cast radial cooldowns
    f.gcd = NewRadialCooldown(f, 102)
    f.cast = NewRadialCooldown(f, 104)

    -- Mouselook replacement pointer
    local look = f:CreateTexture(nil, "OVERLAY")
    look:Hide()
    f.look = look

    f:Hide()
    anchor = f
    return anchor
end

function M:UpdateGCD()
    if not anchor then return end
    local p = self.db.profile
    if not p.gcd then
        if anchor.gcdShown then
            anchor.gcdShown = false
            anchor.gcdStart, anchor.gcdDur = nil, nil
            anchor.gcd:Clear()
            anchor.gcd:Hide()
            SyncUpdate()
        end
        return
    end
    local start, duration = ReadGCD()
    if start > 0 and duration > 0 and duration <= 1.51 then
        -- The game raises this many times for one global cooldown, with the same numbers each time.
        if anchor.gcdStart ~= start or anchor.gcdDur ~= duration then
            anchor.gcdStart, anchor.gcdDur = start, duration
            anchor.gcd:SetCooldown(start, duration)
        end
        if not anchor.gcdShown then
            anchor.gcdShown = true
            anchor.gcd:Show()
            SyncUpdate()
        end
    elseif anchor.gcdShown then
        anchor.gcdShown = false
        anchor.gcdStart, anchor.gcdDur = nil, nil
        anchor.gcd:Clear()
        anchor.gcd:Hide()
        SyncUpdate()
    end
end

function M:UpdateCast()
    if not anchor then return end
    local p = self.db.profile
    if not p.cast then
        if anchor.castShown then
            anchor.castShown = false
            anchor.cast:Clear()
            anchor.cast:Hide()
            SyncUpdate()
        end
        return
    end
    local start, duration, isChannel = ReadCast()
    if start and duration and duration > 0 then
        local color = isChannel and p.channelColor or p.castColor
        anchor.cast:SetReverse(not isChannel)
        anchor.cast:SetSwipeColor(color[1], color[2], color[3], color[4] or 0.9)
        anchor.cast:SetCooldown(start, duration)
        if not anchor.castShown then
            anchor.castShown = true
            anchor.cast:Show()
            SyncUpdate()
        end
    elseif anchor.castShown then
        anchor.castShown = false
        anchor.cast:Clear()
        anchor.cast:Hide()
        SyncUpdate()
    end
end

local function StyleMouselook(tex, p)
    tex:ClearAllPoints()
    local style = p.mouselookStyle
    local sz = p.mouselookSize
    if style == "POINT" then
        tex:SetTexture(POINTER_ART)
        -- Align crisp 128x128 vector pointer tip (0.125, 0.125) directly to the cursor hotspot.
        tex:SetPoint("TOPLEFT", anchor, "CENTER", -sz * 0.125, sz * 0.125)
    elseif style == "CROSSHAIR" then
        tex:SetTexture(CROSSHAIR_ART)
        tex:SetPoint("CENTER", anchor, "CENTER", 0, 0)
    elseif style == "DOT" then
        tex:SetTexture(GLOW_ART)
        tex:SetPoint("CENTER", anchor, "CENTER", 0, 0)
    else
        tex:SetTexture(RINGS.RING)
        tex:SetPoint("CENTER", anchor, "CENTER", 0, 0)
    end
    tex:SetSize(sz, sz)
    local r, g, b, a = ResolveColor(p.mouselookClassColor, p.mouselookColor, p.mouselookAlpha)
    tex:SetVertexColor(r, g, b, a)
end

function M:Apply()
    if not self:IsEnabled() then return end
    ReadClassColor()
    local p = self.db.profile
    local any = p.mouselook or p.highlight or p.gcd or p.cast

    if not any then
        if anchor then
            anchor.updating, anchor.gcdShown, anchor.castShown = nil, false, false
            anchor:SetScript("OnUpdate", nil)
            anchor:Hide()
        end
        self:RegisterEvents()
        return
    end

    CreateOverlay()
    RefreshScale()

    -- Mouselook pointer
    StyleMouselook(anchor.look, p)

    -- Highlight ring
    if p.highlightRing ~= "NONE" then
        anchor.ring:SetTexture(RINGS[p.highlightRing] or RINGS.RING)
        anchor.ring:SetSize(p.highlightSize, p.highlightSize)
        local r, g, b, a = ResolveColor(p.highlightClassColor, p.highlightColor, p.highlightAlpha)
        anchor.ring:SetVertexColor(r, g, b, a)
    end

    -- Highlight glow
    anchor.glow:SetSize(p.highlightGlowSize, p.highlightGlowSize)
    local gr, gg, gb, ga = ResolveColor(p.highlightGlowClassColor, p.highlightGlowColor, p.highlightGlowAlpha)
    anchor.glow:SetVertexColor(gr, gg, gb, ga)

    -- GCD ring
    anchor.gcd:SetSize(p.gcdSize, p.gcdSize)
    anchor.gcd:SetSwipeTexture(RINGS[p.gcdStyle] or RINGS.THIN)
    anchor.gcd:SetReverse(p.gcdReverse)
    anchor.gcd:SetDrawEdge(p.gcdSpark)
    local cr, cg, cb, ca = ResolveColor(p.gcdClassColor, p.gcdColor)
    anchor.gcd:SetSwipeColor(cr, cg, cb, ca)

    -- Cast ring
    anchor.cast:SetSize(p.castSize, p.castSize)
    anchor.cast:SetSwipeTexture(RINGS[p.castStyle] or RINGS.THICK)
    anchor.cast:SetDrawEdge(p.castSpark)

    inCombat = UnitAffectingCombat("player") == true
    -- The game says whether the camera is held, not by which button, so the flags start clear and the answer stands
    -- on its own until the next press or release.
    looking, turning = false, false
    mouselooking = IsMouselooking and IsMouselooking() == true or false

    anchor.lookShown, anchor.ringShown, anchor.glowShown = nil, nil, nil
    UpdateVisibility()
    self:RegisterEvents()
    self:UpdateGCD()
    self:UpdateCast()

    SyncUpdate()
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local events
local function OnEvent(_, event)
    if event == "SPELL_UPDATE_COOLDOWN" then
        M:UpdateGCD()
    elseif event == "PLAYER_REGEN_DISABLED" then
        inCombat = true
        UpdateVisibility()
        SyncUpdate()
    elseif event == "PLAYER_REGEN_ENABLED" then
        inCombat = false
        UpdateVisibility()
        SyncUpdate()
    elseif event == "PLAYER_STARTED_LOOKING" or event == "PLAYER_STOPPED_LOOKING"
        or event == "PLAYER_STARTED_TURNING" or event == "PLAYER_STOPPED_TURNING" then
        if event == "PLAYER_STARTED_LOOKING" then looking = true
        elseif event == "PLAYER_STOPPED_LOOKING" then looking = false
        elseif event == "PLAYER_STARTED_TURNING" then turning = true
        else turning = false end
        -- Holding both buttons and letting one go keeps the pointer: it is still steering the camera. On a release
        -- the game is asked outright, so a button held since before the tweak started can't leave it stuck on. The
        -- answer isn't filed under either button: the next release asks again.
        local now = looking or turning
        if not now and IsMouselooking then now = IsMouselooking() == true end
        if now == mouselooking then return end
        mouselooking = now
        UpdateVisibility()
        SyncUpdate()
    elseif event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        RefreshScale()
    else
        M:UpdateCast()
    end
end

function M:RegisterEvents()
    if not events then
        events = CreateFrame("Frame")
        events:SetScript("OnEvent", OnEvent)
    end
    events:UnregisterAllEvents()
    if not self:IsEnabled() then return end
    local p = self.db.profile
    if not (p.mouselook or p.highlight or p.gcd or p.cast) then return end

    events:RegisterEvent("UI_SCALE_CHANGED")
    events:RegisterEvent("DISPLAY_SIZE_CHANGED")
    -- The game says when mouselook starts and stops, so the cursor's own frames never have to ask.
    if p.mouselook or p.highlightHideMouselook then
        looking, turning = false, false
        mouselooking = IsMouselooking and IsMouselooking() == true or false
        events:RegisterEvent("PLAYER_STARTED_LOOKING")
        events:RegisterEvent("PLAYER_STOPPED_LOOKING")
        events:RegisterEvent("PLAYER_STARTED_TURNING")
        events:RegisterEvent("PLAYER_STOPPED_TURNING")
    end
    if p.mouselookCombatOnly or p.highlightCombatOnly then
        events:RegisterEvent("PLAYER_REGEN_DISABLED")
        events:RegisterEvent("PLAYER_REGEN_ENABLED")
    end
    if p.gcd then
        events:RegisterEvent("SPELL_UPDATE_COOLDOWN")
    end
    if p.cast then
        for i = 1, #CAST_EVENTS do
            events:RegisterUnitEvent(CAST_EVENTS[i], "player")
        end
    end
end

function M:OnEnable()
    self:Apply()
end

function M:OnDisable()
    if events then events:UnregisterAllEvents() end
    if anchor then
        anchor.updating = nil
        anchor.gcdShown = false
        anchor.gcdStart, anchor.gcdDur = nil, nil
        anchor.castShown = false
        anchor:SetScript("OnUpdate", nil)
        anchor.gcd:Clear()
        anchor.cast:Clear()
        anchor:Hide()
    end
end

---------------------------------------------------------------------------
-- Settings & Live Preview
---------------------------------------------------------------------------
M.info.preview = function(frame)
    local p = M.db.profile
    ReadClassColor()
    local v = frame.hstCursor
    if not v then
        v = {}
        frame.hstCursor = v
        v.bg = W.Fill(frame, W.C.well)
        v.bg:SetAllPoints()

        v.glow = frame:CreateTexture(nil, "ARTWORK", nil, 0)
        v.glow:SetTexture(GLOW_ART)
        v.glow:SetBlendMode("ADD")
        v.glow:SetPoint("CENTER")

        v.ring = frame:CreateTexture(nil, "ARTWORK", nil, 1)
        v.ring:SetPoint("CENTER")

        v.gcd = frame:CreateTexture(nil, "ARTWORK", nil, 2)
        v.gcd:SetPoint("CENTER")

        v.cast = frame:CreateTexture(nil, "ARTWORK", nil, 3)
        v.cast:SetPoint("CENTER")

        v.pointer = frame:CreateTexture(nil, "OVERLAY")
        v.pointer:SetTexture(POINTER_ART)
    end

    v.glow:SetShown(p.highlight and p.highlightGlow)
    if p.highlight and p.highlightGlow then
        v.glow:SetSize(p.highlightGlowSize, p.highlightGlowSize)
        local r, g, b, a = ResolveColor(p.highlightGlowClassColor, p.highlightGlowColor, p.highlightGlowAlpha)
        v.glow:SetVertexColor(r, g, b, a)
    end

    local showRing = p.highlight and p.highlightRing ~= "NONE"
    v.ring:SetShown(showRing)
    if showRing then
        v.ring:SetTexture(RINGS[p.highlightRing] or RINGS.RING)
        v.ring:SetSize(p.highlightSize, p.highlightSize)
        local r, g, b, a = ResolveColor(p.highlightClassColor, p.highlightColor, p.highlightAlpha)
        v.ring:SetVertexColor(r, g, b, a)
    end

    v.gcd:SetShown(p.gcd)
    if p.gcd then
        v.gcd:SetTexture(RINGS[p.gcdStyle] or RINGS.THIN)
        v.gcd:SetSize(p.gcdSize, p.gcdSize)
        local r, g, b, a = ResolveColor(p.gcdClassColor, p.gcdColor)
        v.gcd:SetVertexColor(r, g, b, a * 0.7)
    end

    v.cast:SetShown(p.cast)
    if p.cast then
        v.cast:SetTexture(RINGS[p.castStyle] or RINGS.THICK)
        v.cast:SetSize(p.castSize, p.castSize)
        v.cast:SetVertexColor(p.castColor[1], p.castColor[2], p.castColor[3], (p.castColor[4] or 0.9) * 0.7)
    end

    v.pointer:ClearAllPoints()
    if p.mouselook and p.mouselookStyle == "CROSSHAIR" then
        v.pointer:SetTexture(CROSSHAIR_ART)
        v.pointer:SetPoint("CENTER")
    elseif p.mouselook and p.mouselookStyle == "DOT" then
        v.pointer:SetTexture(GLOW_ART)
        v.pointer:SetPoint("CENTER")
    elseif p.mouselook and p.mouselookStyle == "RING" then
        v.pointer:SetTexture(RINGS.RING)
        v.pointer:SetPoint("CENTER")
    else
        local pSize = p.mouselook and p.mouselookSize or 32
        v.pointer:SetTexture(POINTER_ART)
        v.pointer:SetPoint("TOPLEFT", frame, "CENTER", -pSize * 0.125, pSize * 0.125)
    end
    local pSize = p.mouselook and p.mouselookSize or 32
    v.pointer:SetSize(pSize, pSize)
    if p.mouselook then
        local r, g, b, a = ResolveColor(p.mouselookClassColor, p.mouselookColor, p.mouselookAlpha)
        v.pointer:SetVertexColor(r, g, b, a)
    else
        v.pointer:SetVertexColor(1, 1, 1, 1)
    end
end

function M:BuildOptions()
    local profile, opt = ns.OptionsFor(self, function() self:Apply() end)

    local function noLook() return not profile().mouselook end
    local function noHigh() return not profile().highlight end
    local function noRing() return noHigh() or profile().highlightRing == "NONE" end
    local function noGlow() return noHigh() or not profile().highlightGlow end
    local function noGCD() return not profile().gcd end
    local function noCast() return not profile().cast end

    return {
        name = "Better Cursor", type = "group",
        args = {
            mouselookTab = {
                type = "group", name = "Mouselook", order = 1,
                args = {
                    mouselook = ns.Section("Mouselook Cursor", 1, {
                        mouselook = opt("toggle", "mouselook", "Mouselook Cursor", 1, {
                            desc = "Draws a pointer at your cursor's position while holding right-click to turn the camera.",
                        }),
                        mouselookStyle = opt("select", "mouselookStyle", "Pointer style", 2, {
                            values = MOUSELOOK_NAMES, sorting = MOUSELOOK_ORDER, disabled = noLook,
                        }),
                        mouselookSize = opt("range", "mouselookSize", "Size", 3, {
                            min = 16, max = 64, step = 2, disabled = noLook,
                        }),
                        mouselookAlpha = opt("range", "mouselookAlpha", "Opacity", 4, {
                            min = 0.1, max = 1, step = 0.05, isPercent = true, disabled = noLook,
                        }),
                        mouselookClassColor = opt("toggle", "mouselookClassColor", "Class Color", 5, {
                            disabled = noLook,
                        }),
                        mouselookColor = opt("color", "mouselookColor", "Color", 6, {
                            disabled = function() return noLook() or profile().mouselookClassColor end,
                        }),
                        mouselookCombatOnly = opt("toggle", "mouselookCombatOnly", "Combat Only", 7, {
                            disabled = noLook,
                        }),
                    }),
                },
            },
            highlightTab = {
                type = "group", name = "Highlight", order = 2,
                args = {
                    ring = ns.Section("Cursor Ring", 1, {
                        highlight = opt("toggle", "highlight", "Cursor Highlight", 1, {
                            desc = "Adds a customizable ring and/or soft glow around your regular mouse cursor.",
                        }),
                        highlightRing = opt("select", "highlightRing", "Ring style", 2, {
                            values = HIGHLIGHT_RING_NAMES, sorting = HIGHLIGHT_RING_ORDER, disabled = noHigh,
                        }),
                        highlightSize = opt("range", "highlightSize", "Ring size", 3, {
                            min = 20, max = 96, step = 2, disabled = noRing,
                        }),
                        highlightAlpha = opt("range", "highlightAlpha", "Ring opacity", 4, {
                            min = 0.1, max = 1, step = 0.05, isPercent = true, disabled = noRing,
                        }),
                        highlightClassColor = opt("toggle", "highlightClassColor", "Class Color", 5, {
                            disabled = noRing,
                        }),
                        highlightColor = opt("color", "highlightColor", "Ring color", 6, {
                            disabled = function() return noRing() or profile().highlightClassColor end,
                        }),
                        highlightCombatOnly = opt("toggle", "highlightCombatOnly", "Combat Only", 7, {
                            disabled = noHigh,
                        }),
                        highlightHideMouselook = opt("toggle", "highlightHideMouselook", "Hide on Mouselook", 8, {
                            desc = "Hides the cursor highlight while holding right-click to turn the camera.",
                            disabled = noHigh,
                        }),
                    }),
                    glow = ns.Section("Cursor glow", 2, {
                        highlightGlow = opt("toggle", "highlightGlow", "Soft Glow", 1, {
                            disabled = noHigh,
                        }),
                        highlightGlowSize = opt("range", "highlightGlowSize", "Glow size", 2, {
                            min = 24, max = 128, step = 2, disabled = noGlow,
                        }),
                        highlightGlowAlpha = opt("range", "highlightGlowAlpha", "Glow opacity", 3, {
                            min = 0.1, max = 1, step = 0.05, isPercent = true, disabled = noGlow,
                        }),
                        highlightGlowClassColor = opt("toggle", "highlightGlowClassColor", "Class Color", 4, {
                            disabled = noGlow,
                        }),
                        highlightGlowColor = opt("color", "highlightGlowColor", "Glow color", 5, {
                            disabled = function() return noGlow() or profile().highlightGlowClassColor end,
                        }),
                    }),
                },
            },
            ringsTab = {
                type = "group", name = "GCD & Cast", order = 3,
                args = {
                    gcd = ns.Section("GCD Ring", 1, {
                        gcd = opt("toggle", "gcd", "GCD Ring", 1, {
                            desc = "Shows a radial swipe around your cursor during the global cooldown.",
                        }),
                        gcdStyle = opt("select", "gcdStyle", "Ring style", 2, {
                            values = RING_NAMES, sorting = RING_ORDER, disabled = noGCD,
                        }),
                        gcdSize = opt("range", "gcdSize", "Size", 3, {
                            min = 20, max = 96, step = 2, disabled = noGCD,
                        }),
                        gcdReverse = opt("toggle", "gcdReverse", "Fill Up", 4, {
                            desc = "Fills the GCD ring up instead of draining it down.",
                            disabled = noGCD,
                        }),
                        gcdSpark = opt("toggle", "gcdSpark", "Edge Spark", 5, {
                            disabled = noGCD,
                        }),
                        gcdClassColor = opt("toggle", "gcdClassColor", "Class Color", 6, {
                            disabled = noGCD,
                        }),
                        gcdColor = opt("color", "gcdColor", "Color", 7, {
                            hasAlpha = true,
                            disabled = function() return noGCD() or profile().gcdClassColor end,
                        }),
                    }),
                    cast = ns.Section("Cast & Channel ring", 2, {
                        cast = opt("toggle", "cast", "Cast & Channel Ring", 1, {
                            desc = "Shows a radial progress ring around your cursor while casting or channeling a spell.",
                        }),
                        castStyle = opt("select", "castStyle", "Ring style", 2, {
                            values = RING_NAMES, sorting = RING_ORDER, disabled = noCast,
                        }),
                        castSize = opt("range", "castSize", "Size", 3, {
                            min = 24, max = 110, step = 2, disabled = noCast,
                        }),
                        castSpark = opt("toggle", "castSpark", "Edge Spark", 4, {
                            disabled = noCast,
                        }),
                        castColor = opt("color", "castColor", "Cast color", 5, {
                            hasAlpha = true, disabled = noCast,
                        }),
                        channelColor = opt("color", "channelColor", "Channel color", 6, {
                            hasAlpha = true, disabled = noCast,
                        }),
                    }),
                },
            },
        },
    }
end
