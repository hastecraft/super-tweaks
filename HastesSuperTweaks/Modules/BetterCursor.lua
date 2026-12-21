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
    examples = { "mouselook", "outline", "highlight", "gcd", "cast" },
    description = "Keeps a pointer on screen while you hold right-click to turn the camera. Can outline the cursor "
        .. "itself, add a glow or ring around it, and show rings that fill with your global cooldown and casts.",
})
ns.BetterCursor = M

local ART = "Interface\\AddOns\\HastesSuperTweaks\\Art\\"
local GLOW_ART = ART .. "CampfireGlow"
local POINTER_ART = ART .. "CursorPointer"
local CROSSHAIR_ART = ART .. "CursorCrosshair"
-- The game's global cooldown, read off a spell that has nothing else: 29515 on WoW Forever and Classic Era. The
-- "Global Cooldown" spell of newer data (61304) answers there too, but never with a cooldown, so it comes second.
-- Picked the first time it's needed.
local GCD_SPELLS = { 29515, 61304 }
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
-- Where the middle of each ring's line is, as a share of its radius: the path the spark runs.
local RING_LINE = { RING = 0.86, THIN = 0.93, THICK = 0.77, RIMMED = 0.84, SEGMENTED = 0.86, SOFT = 0.83 }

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
    "UNIT_SPELLCAST_SUCCEEDED",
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

    -- Cursor outline: the game's cursor, drawn around in its own shape
    outline = false,
    outlineStyle = "OUTLINE",
    outlineWidth = 2,
    outlineGlow = 8,
    outlineAlpha = 1,
    outlineClassColor = true,
    outlineColor = { 1, 0.82, 0, 1 },
    outlineSize = 0,
    outlineCombatOnly = false,
    outlineFade = true,

    -- The game draws its cursor itself, in step with everything here
    gameCursor = false,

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
M.defaults.global = {} -- hardwareCursor: the game's setting as it was before gameCursor changed it

-- Has the game draw its cursor instead of the system, which draws it ahead of the game's picture and so of all that's
-- drawn around it here. The setting goes back to what it was with this off; one the player changed is never touched.
local HARDWARE = "HardwareCursor"
local function DrawGameCursor(on)
    local global = M.db.global
    if on then
        if global.hardwareCursor == nil then
            local was = ns.ReadCVar(HARDWARE)
            if was == nil then return end -- a client without it
            global.hardwareCursor = was
            ns.WriteCVar(HARDWARE, "0")
        end
    elseif global.hardwareCursor ~= nil then
        ns.WriteCVar(HARDWARE, global.hardwareCursor)
        global.hardwareCursor = nil
    end
end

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

-- The global cooldown's start and duration, 0 and 0 while there's none. In a fight the game can hide both: then nil,
-- and whether one is running (which it never hides).
local function ReadGCD()
    local spell = GCDSpell()
    if not spell then return 0, 0 end
    local start, duration, hidden = ns.SpellCooldown(spell)
    if hidden then
        local info = C_Spell.GetSpellCooldown(spell)
        return nil, not IsSecret(info) and info.isActive == true
    end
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
-- The cursor's outline. The game draws its cursor over everything, so what shows round it is a copy of its shape in
-- one color behind it, moved a little each way: solid for the outline, faint and further out for the glow.
---------------------------------------------------------------------------
local OUTLINE_NAMES = { OUTLINE = "Outline", GLOW = "Glow", BOTH = "Outline & glow" }
local OUTLINE_ORDER = { "OUTLINE", "GLOW", "BOTH" }
local OUTLINE_SIZES = { [0] = "Match the game", [32] = "32x32", [48] = "48x48", [64] = "64x64", [96] = "96x96",
    [128] = "128x128" }
local OUTLINE_SIZE_ORDER = { 0, 32, 48, 64, 96, 128 }
-- The game's cursor sizes in screen pixels, by its Cursor Size setting (its default, -1, is the smallest).
local GAME_SIZES = { [0] = 32, 48, 64, 96, 128 }
local GLOW_RINGS, GLOW_ALPHA = 2, 0.2
local COMPASS = {}
for i = 1, 8 do COMPASS[i] = { math.cos(i * math.pi / 4), math.sin(i * math.pi / 4) } end

local function CursorPixels(p)
    if p.outlineSize ~= 0 then return p.outlineSize end
    return GAME_SIZES[tonumber(C_CVar.GetCVar("cursorSizePreferred"))] or 32
end

-- One of the game's cursors ("point", "attack", "unablemine") at a size, on a texture or a mask. Its art comes in every
-- size but for a stray one, which its 64 pixel art stands in for.
local function SetCursorArt(region, shape, pixels)
    local atlas = "cursor_" .. shape .. "_" .. pixels
    if not C_Texture.GetAtlasInfo(atlas) then atlas = "cursor_" .. shape .. "_64" end
    if C_Texture.GetAtlasInfo(atlas) then
        region:SetAtlas(atlas)
    else
        region:SetTexture("Interface\\Cursor\\" .. shape, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    end
end

-- The cursors the outline can't follow: they aren't drawn from the point they click at.
local CENTERED = { ["ui-cursor-size"] = true, ["ui-cursor-sizeleft"] = true, ["ui-cursor-sizeright"] = true,
    ["ui-cursor-move"] = true, openhand = true, openhandglow = true, holdinghand = true, grabbinghand = true,
    crosshairs = true }
-- The shape to draw for a cursor's name: itself, without "unable" when that has no art, or nil when there's none.
local shapes = {}
local function ShapeFor(name)
    local shape = shapes[name]
    if shape == nil then
        local base = name:gsub("^unable", "")
        shape = false
        if name == "point" then shape = name
        elseif CENTERED[base] then shape = false
        elseif C_Texture.GetAtlasInfo("cursor_" .. name .. "_64") then shape = name
        elseif C_Texture.GetAtlasInfo("cursor_" .. base .. "_64") then shape = base end
        shapes[name] = shape
    end
    return shape or nil
end

local function OutlineCopy(o, i)
    local copy = o.copies[i]
    if copy then return copy end
    copy = o:CreateTexture(nil, "BACKGROUND", nil, -8)
    copy:SetTexture(ns.WHITE)
    copy.mask = o:CreateMaskTexture()
    copy.mask:SetAllPoints(copy)
    copy:AddMaskTexture(copy.mask)
    o.copies[i] = copy
    return copy
end

-- An outline whose top left corner, where the cursor points, goes where the frame's does.
local function NewOutline(parent)
    local o = CreateFrame("Frame", nil, parent)
    o:SetSize(1, 1)
    o.copies, o.used, o.shape = {}, 0, "point"
    return o
end

local function SetOutlineShape(o, shape)
    if o.shape == shape then return end
    o.shape = shape
    for i = 1, o.used do SetCursorArt(o.copies[i].mask, shape, o.pixels) end
end

-- scale: the frame's effective scale, to draw in screen pixels as the game does.
local function StyleOutline(o, p, scale)
    local _, screen = GetPhysicalScreenSize()
    local px = 768 / (screen and screen > 0 and screen or 768) / scale
    local pixels = CursorPixels(p)
    local r, g, b, a = ResolveColor(p.outlineClassColor, p.outlineColor, p.outlineAlpha)
    local used = 0
    local function ring(radius, alpha, blend)
        for i = 1, #COMPASS do
            used = used + 1
            local copy = OutlineCopy(o, used)
            SetCursorArt(copy.mask, o.shape, pixels)
            copy:SetSize(pixels * px, pixels * px)
            copy:SetPoint("TOPLEFT", COMPASS[i][1] * radius * px, COMPASS[i][2] * radius * px)
            copy:SetBlendMode(blend)
            copy:SetVertexColor(r, g, b, alpha)
            copy:Show()
        end
    end
    if p.outlineStyle ~= "OUTLINE" then
        for i = GLOW_RINGS, 1, -1 do ring(p.outlineGlow * i / GLOW_RINGS, a * GLOW_ALPHA, "ADD") end
    end
    if p.outlineStyle ~= "GLOW" then ring(p.outlineWidth, a, "BLEND") end
    for i = used + 1, #o.copies do o.copies[i]:Hide() end
    o.used, o.pixels = used, pixels
end

---------------------------------------------------------------------------
-- Cursor overlay frame
---------------------------------------------------------------------------
local anchor -- root frame following the cursor
local lastX, lastY, uiScale = nil, nil, 1
-- The left button on the world holds the camera and the right one steers: the pointer is wanted for both (FollowMouse).
local inCombat, looking, turning = false, false, false
-- A button held isn't yet the cursor gone: the game hides it once the mouse has moved some way (HoldButton). pressX and
-- pressY are where it was pressed.
local mouselooking = false
local pressX, pressY

local function NewRadialCooldown(parent, level)
    local cd = CreateFrame("Cooldown", nil, parent, "CooldownFrameTemplate")
    -- The template fills its parent, here a frame one unit wide: left in place, that would win over the ring's size.
    cd:ClearAllPoints()
    cd:SetPoint("CENTER")
    cd:SetFrameLevel(level)
    if cd.SetHideCountdownNumbers then cd:SetHideCountdownNumbers(true) end
    if cd.SetDrawBling then cd:SetDrawBling(false) end
    if cd.SetDrawEdge then cd:SetDrawEdge(false) end
    cd:Hide()
    -- The spark at the ring's moving end: on the overlay, as a texture of the cooldown's would be under its swipe.
    local over = CreateFrame("Frame", nil, cd)
    over:SetFrameLevel(level + 1)
    over:SetAllPoints()
    cd.spark = over:CreateTexture(nil, "OVERLAY")
    cd.spark:SetTexture(GLOW_ART)
    cd.spark:SetBlendMode("ADD")
    cd.spark:Hide()
    return cd
end

-- The spark on or off for the ring as it starts: it needs the time, which the game can hide.
local function SetSpark(cd, on, start, duration)
    cd.from, cd.length = on and start or nil, on and duration or nil
    cd.spark:SetShown(on)
end

local TAU = math.pi * 2
local function MoveSpark(cd)
    local share = (GetTime() - cd.from) / cd.length
    if share >= 1 then return SetSpark(cd, false) end
    local angle = share * TAU
    cd.spark:SetPoint("CENTER", cd, "CENTER", math.sin(angle) * cd.path, math.cos(angle) * cd.path)
end

-- A ring's look from its settings.
local function StyleRing(cd, size, style)
    cd:SetSize(size, size)
    cd:SetSwipeTexture(RINGS[style])
    cd.path = size / 2 * RING_LINE[style]
    local spark = math.max(12, size * 0.4)
    cd.spark:SetSize(spark, spark)
end

local SyncUpdate

-- The cursor the game shows, by the name of its art, or nil where the outline can't follow it. Nothing says it outright:
-- the game tells the one it has for a unit (UnitCursor), and the rest goes by what changes it: a spell waiting for its
-- target, the interface asking for one (WatchCursor), or the pointer being over an object in the world.
local cursorShape = "point"
local holding, targeting, inWorld, overUnit = false, false, false, false
local asked -- the name of the cursor the interface asked for, and the frame it did so over
local askedOver

-- A cursor's name as its art has it, from what the game or an addon calls it: "Cursor Crosshair_Mine_64",
-- "Interface\\Cursor\\Mine.blp", "BUY_ERROR_CURSOR".
local function CursorName(text)
    local name = text:lower():match("([^\\/ ]+)$") or ""
    name = name:gsub("%.blp$", ""):gsub("^cursor_", ""):gsub("^crosshair_", ""):gsub("_%d+$", "")
    local failed = name:match("^(.+)_error_cursor$")
    if failed then return "unable" .. failed end
    name = name:gsub("_cursor$", "")
    return name == "ui_resize" and "ui-cursor-size" or name == "ui_move" and "ui-cursor-move" or name
end

-- The names of the cursors in the world, for telling one the game set by its file alone.
local WORLD_CURSORS = { "Point", "Attack", "Speak", "Buy", "Interact", "Pickup", "LootAll", "Mine", "GatherHerbs", "Skin",
    "Mail", "Lock", "PickLock", "Trainer", "Taxi", "Innkeeper", "RepairNPC", "Quest", "QuestTurnIn", "QuestInteract",
    "StableMaster", "Inspect", "Directions", "PVP", "Fishing" }
local probe, files
local function FileCursor(file)
    if not files then
        files = {}
        for _, name in ipairs(WORLD_CURSORS) do
            for _, prefix in ipairs({ "", "Unable" }) do
                probe:SetTexture("Interface\\Cursor\\" .. prefix .. name)
                local id = probe:GetTexture()
                if not IsSecret(id) and id then files[id] = (prefix .. name):lower() end
            end
        end
    end
    return files[file]
end

-- The cursor the game has for a unit, some of the world's objects among them: its name, false when it has none (the
-- hand stays), or nil when it won't say.
local function UnitCursor(unit)
    if not SetUnitCursorTexture then return nil end
    if not probe then
        probe = CreateFrame("Frame"):CreateTexture()
        probe:Hide()
    end
    local has = SetUnitCursorTexture(probe, unit, Enum.CursorStyle and Enum.CursorStyle.Mouse, true)
    if IsSecret(has) then return nil end
    if not has then return false end
    local art = probe:GetAtlas()
    if IsSecret(art) then return nil end
    if not art or art == "" then art = probe:GetTexture() end
    if IsSecret(art) or not art then return nil end
    return type(art) == "number" and FileCursor(art) or type(art) == "string" and CursorName(art) or nil
end

-- The cursor for an object the game gives none for, by its tooltip: what it takes to gather, a mailbox, a lock, and
-- else the gears it has for most things you can click. The hand when it's no object: a unit the pointer just left, whose
-- tooltip is still up.
local HERBALISM, MINING = 2366, 2575
local function ObjectCursor()
    local data = C_TooltipInfo and C_TooltipInfo.GetWorldCursor()
    if IsSecret(data) or not data then return "point" end
    local kind, lines = data.type, data.lines
    if IsSecret(kind) or kind ~= Enum.TooltipDataType.Object then return "point" end
    if IsSecret(lines) or not lines then return "interact" end
    local herbs, ore = ns.SpellName(HERBALISM), ns.SpellName(MINING)
    for _, line in ipairs(lines) do
        local text = ns.Text(line.leftText)
        if text then
            if text == MINIMAP_TRACKING_MAILBOX then return "mail" end
            if herbs and text:find(herbs, 1, true) then return "gatherherbs" end
            if ore and text:find(ore, 1, true) then return "mine" end
            if text == LOCKED then return "lock" end
        end
    end
    return "interact"
end
local function OverWorld()
    local focus = GetMouseFoci()[1]
    if not focus or focus == WorldFrame or focus:IsForbidden() then return true end
    local parent = focus:GetParent()
    return parent == WorldFrame or parent ~= nil and not parent:IsForbidden() and parent:GetParent() == WorldFrame
end
-- follow: the game answered for what's under the pointer, so it's asked again now and then (a target coming in reach).
local follow = false
local function ReadCursor()
    overUnit, follow = false, false
    -- What's held is drawn as its own icon.
    if holding then return nil end
    if targeting then return "cast" end
    if InRepairMode() then return "repair" end
    if asked then return asked end
    local unit = UnitExists("mouseover")
    if not inWorld then
        -- Over a unit frame the cursor stays as it is.
        if not (unit and OverWorld()) then return "point" end
        overUnit = true
    end
    local name = UnitCursor("mouseover")
    if name then
        follow = true
        return name
    end
    if not unit then return ObjectCursor() end
    local fight, dead = UnitCanAttack("player", "mouseover"), UnitIsDead("mouseover")
    if IsSecret(fight) or IsSecret(dead) then return nil end
    if fight and not dead then return "attack" end
    -- It has no cursor of its own; one that couldn't be told is left alone.
    return name == false and "point" or nil
end
local function ReadShape()
    local name = ReadCursor()
    return name and ShapeFor(name)
end

local function OutlineWanted(p)
    return p.outline and not mouselooking and cursorShape ~= nil and (not p.outlineCombatOnly or inCombat)
end

local function UpdateVisibility()
    if not anchor then return end
    local p = M.db.profile

    local showOutline = OutlineWanted(p)
    if anchor.outlineShown ~= showOutline then
        anchor.outlineShown = showOutline
        if anchor.outline then anchor.outline:SetShown(showOutline) end
    end
    if showOutline then SetOutlineShape(anchor.outline, cursorShape) end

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

local function UpdateCursor()
    -- With a button held on the world the game forgets what's under the pointer, and its cursor stays as it was.
    if pressX then return end
    local shape = ReadShape()
    if shape == cursorShape then return end
    cursorShape = shape
    UpdateVisibility()
end

-- Follows the cursors the interface asks for (a vendor's coin, a magnifying glass, a window's edge). Hooks can't be
-- taken off again: they only note it while the outline is on.
local cursorHooked = false
local askedAs -- as the interface named it: some windows ask again on every frame
local function AskCursor(name)
    if name == askedAs then return end
    if name == nil then
        askedAs, asked, askedOver = nil, nil, nil
    else
        if type(name) ~= "string" or not (M:IsEnabled() and M.db.profile.outline) then return end
        askedAs, asked, askedOver = name, CursorName(name), GetMouseFoci()[1]
    end
    if anchor and M:IsEnabled() then UpdateCursor() end
end
local function WatchCursor()
    if cursorHooked then return end
    cursorHooked = true
    local function ask() AskCursor("BUY_CURSOR") end
    hooksecurefunc("SetCursor", AskCursor)
    hooksecurefunc("ResetCursor", function() AskCursor(nil) end)
    if ShowBuybackSellCursor then hooksecurefunc("ShowBuybackSellCursor", ask) end
    if C_Container.ShowContainerSellCursor then hooksecurefunc(C_Container, "ShowContainerSellCursor", ask) end
    local function repair() if anchor and M:IsEnabled() then UpdateCursor() end end
    hooksecurefunc("ShowRepairCursor", repair)
    hooksecurefunc("HideRepairCursor", repair)
end

-- The game draws its cursor at the last moment and an addon's frames with the next picture, so the outline trails a fast
-- cursor. It fades out as the cursor speeds up from SLOW to FAST (screen heights a second), before that shows. The speed
-- is evened out over RISE seconds going up and FALL coming down, so a turn, where the cursor stands still for an
-- instant, doesn't bring it back. It takes OUT seconds at the least to go, and IN to come back.
local SLOW, FAST, RISE, FALL = 0.8, 2.2, 0.03, 0.12
local OUT, IN = 0.07, 0.15
local SCREEN = 768 -- the screen's height in the units the cursor's position is given in
local fading, speed, shade = true, 0, 1
local function FadeOutline(moved, elapsed)
    if elapsed <= 0 then return end
    local now = moved / SCREEN / elapsed
    speed = speed + (now - speed) * math.min(1, elapsed / (now > speed and RISE or FALL))
    if now == 0 and speed < 0.01 then speed = 0 end
    local alpha = math.max(0, math.min(1, (FAST - speed) / (FAST - SLOW)))
    alpha = math.max(shade - elapsed / OUT, math.min(shade + elapsed / IN, alpha))
    if alpha ~= shade then
        shade = alpha
        anchor.outline:SetAlpha(alpha)
    end
end
local ASK_AGAIN, asking = 0.2, 0 -- seconds between looks at a cursor that can change in place

local function Steer(on)
    if on == mouselooking then return end
    mouselooking = on
    UpdateVisibility()
end

-- What can tell that the game took its cursor away. One that says so already as a button goes down tells nothing, and
-- is dropped; one that changes its mind while the button is held is right (proven), and is then all that's asked. Till
-- then it goes by the distance the game waits for: CursorFreelookStartDelta, a share of the screen.
local TELLS = {
    IsCursorVisible and function() return not IsCursorVisible() end or false,
    IsMouselooking and function() return IsMouselooking() == true end or false,
}
local proven, startShare = false, 0.001
local quiet = {} -- the tells that said no since the button went down
local movedX, movedY -- how far the mouse went since, nil for the frame it went down in

local function PressButton()
    pressX, pressY = GetCursorPosition()
    movedX, movedY = nil, nil
    startShare = tonumber(C_CVar.GetCVar("CursorFreelookStartDelta")) or 0.001
    for i = 1, #TELLS do quiet[i] = false end
end

local function HoldButton()
    if mouselooking and proven then return end
    local x, y = GetCursorPosition()
    local dx, dy = 0, 0
    if GetCursorDelta then dx, dy = GetCursorDelta() end
    if movedX then movedX, movedY = movedX + dx, movedY + dy else movedX, movedY = 0, 0 end
    -- Both ways of measuring: the position stands still once the cursor is gone.
    local width = UIParent:GetWidth() * uiScale
    local far = math.max(((x - pressX) / width) ^ 2 + ((y - pressY) / SCREEN) ^ 2,
        (movedX / width) ^ 2 + (movedY / SCREEN) ^ 2)
    local told = false
    for i = 1, #TELLS do
        local tell = TELLS[i]
        if tell then
            if not tell() then quiet[i] = true
            elseif quiet[i] then told, proven = true, true
            elseif far == 0 then TELLS[i] = false
            else told = true end
        end
    end
    if told or not proven and far > startShare * startShare then Steer(true) end
end

local function OnUpdate(_, elapsed)
    if pressX then HoldButton() end
    -- Nothing says when the pointer leaves a unit for open ground, or a frame that never gave its cursor back.
    if overUnit and not UnitExists("mouseover") then UpdateCursor() end
    if follow then
        asking = asking + elapsed
        if asking >= ASK_AGAIN then
            asking = 0
            UpdateCursor()
        end
    end
    if askedOver and (askedOver:IsForbidden() or not askedOver:IsMouseMotionFocus()) then AskCursor(nil) end
    local x, y = GetCursorPosition()
    if x ~= lastX or y ~= lastY then
        if fading and lastX then FadeOutline(math.sqrt((x - lastX) ^ 2 + (y - lastY) ^ 2), elapsed) end
        lastX, lastY = x, y
        anchor:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x / uiScale, y / uiScale)
    elseif speed > 0 or shade < 1 then
        FadeOutline(0, elapsed)
    end
    if anchor.gcd.from then MoveSpark(anchor.gcd) end
    if anchor.cast.from then MoveSpark(anchor.cast) end
end

-- Runs OnUpdate ONLY while at least one cursor layer can render (0 idle CPU when combat-only out of combat).
SyncUpdate = function()
    if not anchor then return end
    local p = M.db.profile
    -- A highlight with no ring and no glow draws nothing, so it needs no frames either.
    local need = (p.highlight and (p.highlightRing ~= "NONE" or p.highlightGlow)
            and (not p.highlightCombatOnly or inCombat))
        or (p.mouselook and pressX ~= nil and (not p.mouselookCombatOnly or inCombat))
        or (p.outline and (not p.outlineCombatOnly or inCombat))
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

    -- GCD & Cast radial cooldowns. The game says when the global cooldown's ring runs out: nothing else may.
    f.gcd = NewRadialCooldown(f, 102)
    f.gcd:SetScript("OnCooldownDone", function() M:EndGCD() end)
    f.cast = NewRadialCooldown(f, 105)

    -- Mouselook replacement pointer
    local look = f:CreateTexture(nil, "OVERLAY")
    look:Hide()
    f.look = look

    f:Hide()
    anchor = f
    return anchor
end

function M:EndGCD()
    if not (anchor and anchor.gcdShown) then return end
    anchor.gcdShown = false
    anchor.gcdStart, anchor.gcdDur = nil, nil
    SetSpark(anchor.gcd, false)
    anchor.gcd:Clear()
    anchor.gcd:Hide()
    SyncUpdate()
end

local function ShowGCD()
    if anchor.gcdShown then return end
    anchor.gcdShown = true
    anchor.gcd:Show()
    SyncUpdate()
end

-- fresh: a spell was just cast, so a global cooldown running now is a new one.
function M:UpdateGCD(fresh)
    if not anchor then return end
    local p = self.db.profile
    if not p.gcd then return self:EndGCD() end
    local start, duration = ReadGCD()
    if start == nil then
        if not duration then return self:EndGCD() end
        -- Its numbers are hidden: the game's own duration goes to the ring as it is, once for each global cooldown.
        if fresh or not anchor.gcdShown then
            local length = C_Spell.GetSpellCooldownDuration(GCDSpell())
            if not length then return end
            anchor.gcdStart, anchor.gcdDur = nil, nil
            SetSpark(anchor.gcd, false)
            anchor.gcd:SetCooldownFromDurationObject(length)
            ShowGCD()
        end
    elseif start > 0 and duration > 0 and duration <= 1.6 then
        -- The game raises this many times for one global cooldown, with the same numbers each time.
        if anchor.gcdStart ~= start or anchor.gcdDur ~= duration then
            anchor.gcdStart, anchor.gcdDur = start, duration
            anchor.gcd:SetCooldown(start, duration)
            SetSpark(anchor.gcd, p.gcdSpark, start, duration)
        end
        ShowGCD()
    else
        self:EndGCD()
    end
end

function M:UpdateCast()
    if not anchor then return end
    local p = self.db.profile
    if not p.cast then
        if anchor.castShown then
            anchor.castShown = false
            SetSpark(anchor.cast, false)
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
        anchor.cast.spark:SetVertexColor(color[1], color[2], color[3])
        anchor.cast:SetCooldown(start, duration)
        SetSpark(anchor.cast, p.castSpark, start, duration)
        if not anchor.castShown then
            anchor.castShown = true
            anchor.cast:Show()
            SyncUpdate()
        end
    elseif anchor.castShown then
        anchor.castShown = false
        SetSpark(anchor.cast, false)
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
    DrawGameCursor(p.gameCursor)
    local any = p.mouselook or p.outline or p.highlight or p.gcd or p.cast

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
    fading, speed, shade = p.outline and p.outlineFade and not p.gameCursor, 0, 1

    -- Mouselook pointer
    StyleMouselook(anchor.look, p)

    -- The cursor's outline, made the first time it's on
    if p.outline then
        if not anchor.outline then
            anchor.outline = NewOutline(anchor)
            anchor.outline:SetPoint("TOPLEFT", anchor, "CENTER")
        end
        StyleOutline(anchor.outline, p, uiScale)
        anchor.outline:SetAlpha(1)
        WatchCursor()
        holding = GetCursorInfo() ~= nil
        targeting = SpellIsTargeting() == true
        cursorShape = ReadShape()
    end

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
    StyleRing(anchor.gcd, p.gcdSize, RINGS[p.gcdStyle] and p.gcdStyle or "THIN")
    anchor.gcd:SetReverse(p.gcdReverse)
    local cr, cg, cb, ca = ResolveColor(p.gcdClassColor, p.gcdColor)
    anchor.gcd:SetSwipeColor(cr, cg, cb, ca)
    anchor.gcd.spark:SetVertexColor(cr, cg, cb)
    -- Read again below, so a ring that's running takes the new settings.
    anchor.gcdStart, anchor.gcdDur = nil, nil

    -- Cast ring
    StyleRing(anchor.cast, p.castSize, RINGS[p.castStyle] and p.castStyle or "THICK")

    inCombat = UnitAffectingCombat("player") == true

    anchor.lookShown, anchor.ringShown, anchor.glowShown, anchor.outlineShown = nil, nil, nil, nil
    UpdateVisibility()
    self:RegisterEvents()
    self:UpdateGCD()
    self:UpdateCast()

    SyncUpdate()
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
-- Follows the camera buttons through the functions the game's own key bindings call, which run only for a press on the
-- world. Its turning events would also come for turning with the keyboard, where the cursor stays on screen.
local following, mouseHooked = false, false
local function SetSteering()
    local held = looking or turning
    if held == (pressX ~= nil) or held and not following then return end
    if held then
        PressButton()
    else
        pressX, pressY = nil, nil
        Steer(false)
        -- Looked at again in a moment, once the game knows what's under the pointer.
        follow, asking = true, 0
    end
    if following and anchor then SyncUpdate() end
end

local function FollowMouse(on)
    following = on
    if not on or mouseHooked or not (TurnOrActionStart and CameraOrSelectOrMoveStart) then return end
    mouseHooked = true
    hooksecurefunc("TurnOrActionStart", function() turning = true; SetSteering() end)
    hooksecurefunc("TurnOrActionStop", function() turning = false; SetSteering() end)
    hooksecurefunc("CameraOrSelectOrMoveStart", function() looking = true; SetSteering() end)
    hooksecurefunc("CameraOrSelectOrMoveStop", function() looking = false; SetSteering() end)
end

local events
local function OnEvent(_, event, arg)
    if event == "SPELL_UPDATE_COOLDOWN" then
        M:UpdateGCD()
    elseif event == "WORLD_CURSOR_TOOLTIP_UPDATE" then
        inWorld = arg ~= Enum.WorldCursorAnchorType.None
        UpdateCursor()
    elseif event == "UPDATE_MOUSEOVER_UNIT" then
        UpdateCursor()
    elseif event == "MERCHANT_CLOSED" then
        -- Repair mode ends with the vendor's window, a moment after this.
        C_Timer.After(0, UpdateCursor)
    elseif event == "CURSOR_CHANGED" then
        holding = not arg
        UpdateCursor()
    elseif event == "CURRENT_SPELL_CAST_CHANGED" then
        targeting = SpellIsTargeting() == true
        UpdateCursor()
    elseif event == "CVAR_UPDATE" then
        if arg == "cursorSizePreferred" and anchor.outline then StyleOutline(anchor.outline, M.db.profile, uiScale) end
    elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
        M:UpdateGCD(true)
    elseif event == "PLAYER_REGEN_DISABLED" then
        inCombat = true
        UpdateVisibility()
        SyncUpdate()
    elseif event == "PLAYER_REGEN_ENABLED" then
        inCombat = false
        UpdateVisibility()
        SyncUpdate()
    elseif event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
        RefreshScale()
        if M.db.profile.outline then StyleOutline(anchor.outline, M.db.profile, uiScale) end
    else
        -- A spell with a cast time starts its global cooldown with the cast.
        if event == "UNIT_SPELLCAST_START" or event == "UNIT_SPELLCAST_CHANNEL_START" then M:UpdateGCD(true) end
        M:UpdateCast()
    end
end

function M:RegisterEvents()
    if not events then
        events = CreateFrame("Frame")
        events:SetScript("OnEvent", OnEvent)
    end
    events:UnregisterAllEvents()
    if not self:IsEnabled() then return FollowMouse(false) end
    local p = self.db.profile
    FollowMouse(p.mouselook or p.outline or p.highlight and p.highlightHideMouselook)
    if not (p.mouselook or p.outline or p.highlight or p.gcd or p.cast) then return end

    events:RegisterEvent("UI_SCALE_CHANGED")
    events:RegisterEvent("DISPLAY_SIZE_CHANGED")
    if p.outline then
        inWorld = false
        -- Classic Era has no word of this kind: there only units are noticed.
        if Enum.WorldCursorAnchorType then pcall(events.RegisterEvent, events, "WORLD_CURSOR_TOOLTIP_UPDATE") end
        events:RegisterEvent("UPDATE_MOUSEOVER_UNIT")
        events:RegisterEvent("CURSOR_CHANGED")
        events:RegisterEvent("CURRENT_SPELL_CAST_CHANGED")
        events:RegisterEvent("MERCHANT_CLOSED")
        events:RegisterEvent("CVAR_UPDATE")
    end
    if p.mouselookCombatOnly or p.highlightCombatOnly or p.outlineCombatOnly then
        events:RegisterEvent("PLAYER_REGEN_DISABLED")
        events:RegisterEvent("PLAYER_REGEN_ENABLED")
    end
    if p.gcd then
        events:RegisterEvent("SPELL_UPDATE_COOLDOWN")
    end
    if p.gcd or p.cast then
        for i = 1, #CAST_EVENTS do
            events:RegisterUnitEvent(CAST_EVENTS[i], "player")
        end
    end
end

function M:OnEnable()
    self:Apply()
end

function M:OnDisable()
    DrawGameCursor(false)
    FollowMouse(false)
    if events then events:UnregisterAllEvents() end
    if anchor then
        anchor.updating = nil
        anchor.gcdShown = false
        anchor.gcdStart, anchor.gcdDur = nil, nil
        anchor.castShown = false
        SetSpark(anchor.gcd, false)
        SetSpark(anchor.cast, false)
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

    -- With the outline on, the game's own cursor stands in for the pointer.
    v.pointer:SetShown(not p.outline)
    if p.outline and not v.outline then
        v.outline = NewOutline(frame)
        v.outline:SetPoint("TOPLEFT", frame, "CENTER")
        v.hand = v.outline:CreateTexture(nil, "OVERLAY")
        v.hand:SetPoint("TOPLEFT")
    end
    if v.outline then v.outline:SetShown(p.outline) end
    if p.outline then
        StyleOutline(v.outline, p, frame:GetEffectiveScale())
        local side = v.outline.copies[1]:GetWidth()
        v.hand:SetSize(side, side)
        SetCursorArt(v.hand, "point", v.outline.pixels)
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
    local function noOutline() return not profile().outline end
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
            outlineTab = {
                type = "group", name = "Outline", order = 1.5,
                args = {
                    outline = ns.Section("Cursor Outline", 1, {
                        outline = opt("toggle", "outline", "Cursor Outline", 1, {
                            desc = "Draws around the game's own cursor, in the shape of whichever one it shows. Hidden "
                                .. "while you hold an item or resize a window.",
                        }),
                        outlineStyle = opt("select", "outlineStyle", "Style", 2, {
                            values = OUTLINE_NAMES, sorting = OUTLINE_ORDER, disabled = noOutline,
                        }),
                        outlineWidth = opt("range", "outlineWidth", "Outline width", 3, {
                            min = 1, max = 6, step = 1,
                            disabled = function() return noOutline() or profile().outlineStyle == "GLOW" end,
                        }),
                        outlineGlow = opt("range", "outlineGlow", "Glow size", 4, {
                            min = 4, max = 24, step = 1,
                            disabled = function() return noOutline() or profile().outlineStyle == "OUTLINE" end,
                        }),
                        outlineAlpha = opt("range", "outlineAlpha", "Opacity", 5, {
                            min = 0.1, max = 1, step = 0.05, isPercent = true, disabled = noOutline,
                        }),
                        outlineSize = opt("select", "outlineSize", "Cursor size", 6, {
                            values = OUTLINE_SIZES, sorting = OUTLINE_SIZE_ORDER, disabled = noOutline,
                            desc = "The size the game draws your cursor at. Pick it here if the outline doesn't line up.",
                        }),
                        outlineClassColor = opt("toggle", "outlineClassColor", "Class Color", 7, { disabled = noOutline }),
                        outlineColor = opt("color", "outlineColor", "Color", 8, {
                            disabled = function() return noOutline() or profile().outlineClassColor end,
                        }),
                        outlineCombatOnly = opt("toggle", "outlineCombatOnly", "Combat Only", 9, { disabled = noOutline }),
                        outlineFade = opt("toggle", "outlineFade", "Fade on Fast Moves", 10, {
                            desc = "Fades the outline while the mouse moves too fast for it to keep up with the cursor.",
                            disabled = function() return noOutline() or profile().gameCursor end,
                        }),
                    }),
                    sync = ns.Section("Game Cursor", 2, {
                        gameCursor = opt("toggle", "gameCursor", "Sync With Game", 1, {
                            desc = "Has the game draw the cursor, so the outline, rings and glow stay right on it. The "
                                .. "cursor then moves at your frame rate, which can feel less sharp.",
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
