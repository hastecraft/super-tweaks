-- The setup wizard: a short walkthrough that opens once, the first time an account logs in with the addon, and again
-- with /hst welcome. Four steps: Look (theme, class accent, scale, money and click sounds, each applied as it's picked),
-- Playstyle (a set of tweaks to start from, adjusted tweak by tweak: a plan, carried out on the way to the next step),
-- Highlights (a tour of the big pieces that plays by itself) and Ready (what was chosen, and the commands worth knowing).
-- Nothing of it exists until it first shows: loading this file only makes ns.Welcome with Show and Hide. Closed, it
-- runs nothing: its tweens are settled, its loops stopped and its events dropped.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST, W = ns.HST, ns.Widgets
local C = W.C
local floor, ceil, max, min, cos, pi = math.floor, math.ceil, math.max, math.min, math.cos, math.pi

local Welcome = {}
ns.Welcome = Welcome

-- The window, in its own units: a title bar, the rail of steps, the step itself and a footer.
local NAME = "HastesSuperTweaksWelcome"
local WIDTH, HEIGHT = 780, 540
local HEAD_H, RAIL_H, FOOT_H = 40, 52, 52
local PAD, PAD_TOP, PAD_BOTTOM, GAP = 24, 16, 12, 12
local PAGE_W = WIDTH - PAD * 2
local PAGE_H = HEIGHT - HEAD_H - RAIL_H - FOOT_H - PAD_TOP - PAD_BOTTOM
local STEPS = 4
-- Motion, in seconds: the window fades in over OPEN as it opens; a step fades in over STEP as it takes the last one's
-- place.
local OPEN, STEP = 0.22, 0.18
-- The glint that crosses the accent bar (how long it takes, how wide it is), and how long the tour stays on one
-- highlight.
local GLINT, GLINT_W, DWELL = 1.3, 160, 7
-- Sizes of the steps' parts.
local PILL_H, BADGE = 28, 18
local THEME_H, MINI_W, MINI_H, CELL_H = 138, 212, 78, 48
local PRESET_H, TWEAK_H, TWEAK_GAP, LIST_W = 58, 24, 6, PAGE_W - 34
local TAB_W, SKETCH_W, SKETCH_H = 236, 460, 150
local STAT_H, ROW_H = 62, 46
-- The last step's row for the Discord and GitHub links, under its commands.
local COMMUNITY_H = 46

local root, win -- the dimmer over the screen and the window on it, made when the wizard first shows
local ui, pages = {}, {} -- the window's parts, and the steps built so far
local state = { step = 1, reached = 1 }
-- The tweaks this client can use: whether each was on when the wizard opened, and whether it is to be (the plan).
local before, plan = {}, {}

---------------------------------------------------------------------------
-- Motion. Every tween runs on the settings window's driver (W.Tween), which works only while something moves.
---------------------------------------------------------------------------
-- The tweens started, by kind and owner, so closing the wizard can end them all at once.
local started = {}

local function Mark(owner, kind)
    local owners = started[kind]
    if not owners then
        owners = {}
        started[kind] = owners
    end
    owners[owner] = true
end

local function Tween(owner, kind, from, to, dur, apply, done)
    Mark(owner, kind)
    return W.Tween(owner, kind, from, to, dur, apply, done)
end

-- Ends every tween where it was going.
local function Settle()
    for kind, owners in pairs(started) do
        for owner in pairs(owners) do W.CancelTween(owner, kind, true) end
    end
end

local function FadeIn(frame, dur, from)
    Mark(frame, "fade")
    W.FadeIn(frame, dur, from)
end

local function ApplyArrival(frame, value) frame:SetAlpha(value < 0 and 0 or value) end

-- Fades a row of things in, each starting a little after the one before it.
local function Stagger(list)
    for i = 1, #list do
        list[i]:SetAlpha(0)
        Tween(list[i], "fade", -0.6 * (i - 1), 1, 0.22 + 0.05 * (i - 1), ApplyArrival)
    end
end

-- One screen pixel in a frame's units. Whatever glides with text on it moves by whole pixels, which keeps the text sharp.
local function PixelOf(frame)
    local _, height = GetPhysicalScreenSize()
    local scale = frame:GetEffectiveScale()
    if not height or height <= 0 or scale <= 0 then return 1 end
    return 768 / height / scale
end

local function Snap(value, unit) return floor(value / unit + 0.5) * unit end

local function Lerp(from, to, p) return from + (to - from) * p end

---------------------------------------------------------------------------
-- Parts
---------------------------------------------------------------------------
local function Nothing() end

-- Writes text only when it changed.
local function Write(text, value)
    if text.written == value then return end
    text.written = value
    text:SetText(value)
end

-- A button's text, the button fitted to it (at least `least` wide).
local function SetLabel(button, value, least)
    if button.caption == value then return end
    button.caption = value
    button.label:SetText(value)
    button:Fit(least)
end

-- A section's name above it, as the settings window writes them.
local function Heading(parent, text, x, y)
    local heading = W.Text(parent, "GameFontNormalSmall", C.header)
    heading:SetPoint("TOPLEFT", x, y)
    heading:SetText(text)
    return heading
end

-- One line of text, cut short where it would pass `width`.
local function Line(parent, font, color, width)
    local line = W.Text(parent, font, color)
    line:SetWidth(width)
    line:SetWordWrap(false)
    return line
end

-- An icon from this addon's art. Art with no full-size file (`small`) is never drawn larger than its largest drawn size.
local function Icon(parent, name, size, color, small)
    local icon = W.PixelIcon(parent, W.ART .. name, size, color)
    if small then
        icon.big, icon.fitScale = nil, nil
        icon:Fit()
    end
    return icon
end

-- A card that is a button. Pointed at, its rim lights; chosen, it takes the accent. card.Painted, when it has one,
-- paints what else the card shows.
local function PaintCard(card)
    local chosen, lit = card.chosen == true, card.lit == true
    card.box:SetRim(chosen and C.accent or lit and C.line or C.border)
    card.box:SetFill(chosen and C.tagFill or lit and C.rowHover or C.card)
    if card.title then W.Paint(card.title, (chosen or lit) and C.bright or C.text) end
    if card.Painted then card:Painted(chosen, lit) end
end

local function EnterCard(card)
    card.lit = true
    PaintCard(card)
end

local function LeaveCard(card)
    card.lit = false
    PaintCard(card)
end

local function Card(parent, width, height)
    local card = CreateFrame("Button", nil, parent)
    card:SetSize(width, height)
    card.box = W.Box(card, C.card, C.border)
    card:SetScript("OnEnter", EnterCard)
    card:SetScript("OnLeave", LeaveCard)
    return card
end

-- A small tag in the accent, as "IN USE" on the theme in use.
local function Tag(parent, text)
    local tag = CreateFrame("Frame", nil, parent)
    W.Box(tag, C.tagFill, C.tagRim, { radius = 8 })
    local label = W.Text(tag, "GameFontNormalSmall", C.accent, "CENTER")
    label:SetPoint("CENTER")
    label:SetText(text)
    tag:SetSize(max(46, ceil(label:GetStringWidth()) + 16), 16)
    return tag
end

-- Sketches are drawn from flat blocks and bars. A block is a box `width` by `height` at x, y from its parent's top left,
-- in the theme's shape; a bar stands for a line of text or a meter.
local function Block(parent, x, y, width, height, fill, rim, radius)
    local block = CreateFrame("Frame", nil, parent)
    block:SetSize(width, height)
    block:SetPoint("TOPLEFT", x, -y)
    block.box = W.Box(block, fill, rim, { radius = radius or 5 })
    return block
end

local function Bar(parent, x, y, width, height, color, layer)
    local bar = W.Fill(parent, color, layer or "ARTWORK")
    bar:SetSize(width, height)
    bar:SetPoint("TOPLEFT", x, -y)
    return bar
end

-- A sketch of a switch, in `colors` (a palette).
local function MiniSwitch(parent, on, colors)
    local switch = CreateFrame("Frame", nil, parent)
    switch:SetSize(16, 8)
    W.Round(switch, nil, 0, "ARTWORK", 1)(on and colors.trackOn or colors.trackOff)
    local knob = W.Dot(switch, 4, on and colors.knobOn or colors.knob, nil, "ARTWORK", 2)
    knob:SetPoint("LEFT", on and 10 or 2, 0)
    return switch
end

---------------------------------------------------------------------------
-- The settings the Look step changes, and the tweaks the Playstyle step plans
---------------------------------------------------------------------------
-- One of the settings window's own settings (HST:GeneralOptions), so the wizard and that window change them one way.
local function Setting(group, key)
    return HST:GeneralOptions().args[group].args[key]
end

-- The settings window's scale, which this addon's other windows follow: through the window once it's made, which also
-- saves it; until then where the window will read it.
local function SetMainScale(scale)
    local panel = HST.settingsPanel
    if panel and panel.frame then return panel:SetScale(scale) end
    local global = HST.db.global
    global.window = global.window or {}
    global.window.scale = scale
    W.NotifyMainScale()
end

-- A tweak this client can use, by key; nil for one it can't, or one that isn't there.
local function Usable(key)
    local module = HST:GetModule(key, true)
    if module and module.info and not module.info.unavailable then return module end
end

-- The sets of tweaks to start from. A set's tweaks are added to what's on; `clean` turns everything else off, and `keep`
-- changes nothing: its list is what was on when the wizard opened.
local presets
local function Presets()
    if presets then return presets end
    presets = {
        { name = "All-Rounder", note = "Everyday essentials", icon = "Logo", tag = "RECOMMENDED",
            on = { "AutoQuests", "AutoGossip", "SellJunk", "AutoRepair", "FastLoot", "Tooltip", "XPTracker", "GearUpgrades",
                "BagTweaks", "MailHelper", "FlightTimer", "DeathRecap" } },
        { name = "Leveling Speedrun", note = "Quest and loot faster", icon = "Competitive", small = true,
            on = { "AutoQuests", "AutoGossip", "XPTracker", "KillsToLevel", "QuestXP", "QuestItemButton", "ZoneLevels",
                "AutoBags", "SpellRanks", "TrainAll", "FastLoot", "SellJunk", "SellClutter", "AutoRepair", "CampfireHelper",
                "FlightTimer" } },
        { name = "Dungeon & Raid Pro", note = "Timers, alerts, combat", icon = "Expert", small = true,
            on = { "CombatText", "ReadyCheck", "DungeonTimer", "InstanceTracker", "AuraReminders", "SwingTimer",
                "EnemyAlerter", "DeathRecap", "GearShift", "BarSnapshot", "GroupFinder" } },
        { name = "Auction House Mogul", note = "Trade, mail, bag tools", icon = "Cart",
            on = { "SuperAuctionHouse", "FarmTracker", "MailHelper", "MailGuard", "SellClutter", "BagCleaner",
                "AltDashboard" } },
        { name = "Minimalist", note = "Every tweak off", icon = "Relaxed", small = true, clean = true },
        { name = "Keep Current Setup", note = "Every tweak as it is", icon = "Lock", keep = true },
    }
    for _, preset in ipairs(presets) do
        preset.modules, preset.set = {}, {}
        for _, key in ipairs(preset.on or {}) do
            local module = Usable(key)
            if module then
                preset.modules[#preset.modules + 1] = module
                preset.set[key] = true
            end
        end
    end
    return presets
end

-- What each tweak was last known to be here: anything different from this, the player changed somewhere else.
local settled = {}

local function KeptList()
    for _, preset in ipairs(Presets()) do
        if preset.keep then return preset.modules end
    end
end

-- Notes which tweaks are on, and plans to leave them so.
local function ReadTweaks()
    wipe(before)
    wipe(plan)
    wipe(settled)
    local kept = KeptList()
    wipe(kept)
    local total = 0
    for _, module in ipairs(HST:Features()) do
        if not module.info.unavailable then
            local key, on = module:GetName(), module:IsEnabled() == true
            before[key], plan[key], settled[key] = on, on, on
            total = total + 1
            if on then kept[#kept + 1] = module end
        end
    end
    state.total = total
end

-- The wizard sends you to a tweak's settings and waits; a fight does the same. Whatever you turned on or off while
-- it was away is your choice: it becomes the plan, so pressing Continue again doesn't undo it.
local function Reconcile()
    local kept, changed = KeptList(), false
    for _, module in ipairs(HST:Features()) do
        if not module.info.unavailable then
            local key, on = module:GetName(), module:IsEnabled() == true
            if settled[key] ~= nil and on ~= settled[key] then
                before[key], plan[key], settled[key] = on, on, on
                changed = true
            end
        end
    end
    if not changed then return end
    -- The plan is no longer the set you picked: the card says so, and picking that set again puts it back.
    if state.choice and not state.choice.keep then state.custom = true end
    wipe(kept)
    for _, module in ipairs(HST:Features()) do
        if not module.info.unavailable and before[module:GetName()] then kept[#kept + 1] = module end
    end
end

-- Plans a set: what was on plus the set's tweaks, the set's tweaks alone, or what was on.
local function Choose(preset)
    state.choice, state.custom = preset, nil
    local set = preset.set
    for key, on in pairs(before) do
        if preset.keep then
            plan[key] = on
        elseif preset.clean then
            plan[key] = set[key] == true
        else
            plan[key] = on or set[key] == true
        end
    end
end

-- How many tweaks the plan has on.
local function Planned()
    local count = 0
    for _, on in pairs(plan) do
        if on then count = count + 1 end
    end
    return count
end

-- How many tweaks carrying out the plan would turn on, and how many off.
local function Changes()
    local on, off = 0, 0
    for _, module in ipairs(HST:Features()) do
        local want = plan[module:GetName()]
        if want ~= nil and want ~= module:IsEnabled() then
            if want then on = on + 1 else off = off + 1 end
        end
    end
    return on, off
end

-- The tweaks whose Outline menus offer Match EllesmereUI (ns.OutlineChoices), so "EUI" is a value they understand.
local EUI_OUTLINES = { AuraReminders = true, BagCleaner = true, BattlegroundAlerts = true, BreathMeter = true,
    CampfireHelper = true, CombatText = true, DruidMana = true, DungeonTimer = true, EnemyAlerter = true,
    FarmTracker = true, GearShift = true, GuildMOTD = true, LootWindow = true, ReadyCheck = true,
    Tooltip = true, WorldRefresh = true, XPTracker = true, RepTracker = true }

-- On a first setup with EllesmereUI loaded, every tweak's text takes EllesmereUI's font and outline, so the addon
-- reads as part of the same interface from the start. Only settings still at their defaults change: a choice already
-- made stays. A tweak that changed is told, as a profile change tells it, so what's on screen takes the new font.
local function AdoptEllesmere()
    local eui = _G.EllesmereUI
    if not (ns.AddOnLoaded("EllesmereUI") and eui and eui.GetFontName) then return 0 end
    local ok, fontName = pcall(eui.GetFontName)
    local font = ok and type(fontName) == "string" and ("EUI: " .. fontName) or nil
    if font and not HST.LSM:IsValid("font", font) then font = nil end
    local changed = 0
    for _, module in HST:IterateModules() do
        local defaults = module.defaults and module.defaults.profile
        local profile = defaults and module.db and module.db.profile
        if profile then
            local touched = false
            if font and type(defaults.font) == "string" and profile.font == defaults.font and profile.font ~= font then
                profile.font = font
                touched = true
            end
            if EUI_OUTLINES[module:GetName()] and type(defaults.outline) == "string" and profile.outline == defaults.outline
                and profile.outline ~= "EUI" then
                profile.outline = "EUI"
                touched = true
            end
            if touched then
                changed = changed + 1
                module.db.callbacks:Fire("OnProfileChanged", module.db, HST.db:GetCurrentProfile())
            end
        end
    end
    return changed
end

-- Carries the plan out, and says in chat what that changed.
local function ApplyPlan()
    local on, off = 0, 0
    if state.first and not state.adopted then
        state.adopted = true
        local changed = AdoptEllesmere()
        if changed > 0 then
            HST:Print("Setup matched " .. changed .. (changed == 1 and " tweak's" or " tweaks'")
                .. " text to your EllesmereUI font and outline.")
        end
    end
    for _, module in ipairs(HST:Features()) do
        local key = module:GetName()
        local want = plan[key]
        if want ~= nil and want ~= module:IsEnabled() then
            HST:SetFeatureEnabled(key, want, true)
            if want then on = on + 1 else off = off + 1 end
        end
        -- What the wizard leaves each tweak as: a difference from this later is the player's own doing.
        if settled[key] ~= nil then settled[key] = module:IsEnabled() == true end
    end
    if on + off == 0 then return end
    HST:RefreshSettings()
    local text = on > 0 and ("turned on " .. on .. (on == 1 and " tweak" or " tweaks")) or nil
    if off > 0 then
        text = (text and text .. " and " or "") .. "turned off " .. off .. (off == 1 and " tweak" or " tweaks")
    end
    HST:Print("Setup " .. text .. ". Change any of them with /hst.")
end

---------------------------------------------------------------------------
-- The window's scale, the rail of steps and the footer
---------------------------------------------------------------------------
local Go, Finish -- defined with the steps' navigation, below

-- Gives the window the settings window's scale. Returns whether that changed it.
local function FitScale()
    local scale = W.MainScale()
    if scale == win.fitted then return false end
    win.fitted = scale
    win:SetScale(scale)
    ui.bar:SetHeight(ns.Pixels(ui.bar, 2))
    -- The step rail's track and its filled part are the same two pixels, measured at the window's new scale.
    if ui.track then
        local thick = ns.Pixels(ui.track, 2)
        ui.track:SetHeight(thick)
        ui.fill:SetHeight(thick)
    end
    W.FitIcons()
    return true
end

-- Takes the settings window's scale around the window's middle.
local function Rescale()
    local old = win:GetScale()
    local x, y = win:GetCenter()
    if not FitScale() or not (x and y) then return end
    local scale = win:GetScale()
    win:ClearAllPoints()
    win:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x * old / scale, y * old / scale)
end

-- A step's pill on the rail: its number (a check once the step is behind you) and its name. Steps reached so far can
-- be clicked; the ones ahead are dimmed.
local function PaintPill(pill)
    local index, step = pill.index, state.step
    local current, done, open = index == step, index < step, index <= state.reached
    local lit = pill.lit == true and open and not current
    pill.box:SetRim(lit and C.accent or C.border)
    W.Paint(pill.label, (current or lit) and C.bright or open and C.text or C.disabled)
    W.Paint(pill.disc, current and C.trackOn or done and C.halo or C.trackOff)
    W.Paint(pill.number, current and C.onAccent or open and C.text or C.disabled)
    pill.number:SetShown(not done)
    pill.check:SetShown(done)
end

-- The accent pill under the step you're on, and the rail's fill up to it, glide there together.
local function ApplyGlider(glider, _, p)
    local unit = glider.unit
    glider.at, glider.wide = Lerp(glider.fromX, glider.toX, p), Lerp(glider.fromW, glider.toW, p)
    glider.filled = Lerp(glider.fromFill, glider.toFill, p)
    glider:SetPoint("LEFT", ui.rail, "LEFT", Snap(glider.at, unit), 0)
    glider:SetWidth(Snap(glider.wide, unit))
    ui.fill:SetWidth(max(unit, glider.filled))
    ui.fill:SetShown(glider.filled >= unit)
end

local function PaintRail(instant)
    for _, pill in ipairs(ui.pills) do PaintPill(pill) end
    local pill, first, glider = ui.pills[state.step], ui.pills[1], ui.glider
    local fill = pill.x + pill.width / 2 - first.x - first.width / 2
    glider.fromX, glider.fromW, glider.fromFill = glider.at or pill.x, glider.wide or pill.width, glider.filled or fill
    glider.toX, glider.toW, glider.toFill = pill.x, pill.width, fill
    glider.unit = PixelOf(glider)
    Tween(glider, "glide", 0, 1, (instant or not glider.at) and 0 or 0.26, ApplyGlider)
end

-- The footer for the step shown: Skip Setup until the last step, Back from the second on, and Continue, which says so
-- when it carries out a plan that changes something. The last step ends the wizard either way.
local HINTS = {
    "Picks here apply at once. All of it can be changed later in settings.",
    "Nothing changes until you continue.",
    "Every tweak has a page of its own in settings.",
    "Replay this walkthrough any time with /hst welcome.",
}
local function PaintFoot()
    local step = state.step
    local last = step >= STEPS
    ui.skip:SetShown(not last)
    ui.back:SetShown(step > 1)
    if last then
        SetLabel(ui.back, "Start Playing", 110)
        SetLabel(ui.next, "Open Settings", 120)
    else
        local on, off = 0, 0
        if step == 2 then on, off = Changes() end
        SetLabel(ui.back, "Back", 84)
        SetLabel(ui.next, on + off > 0 and "Apply & Continue" or "Continue", 120)
    end
    Write(ui.hint, HINTS[step])
end

---------------------------------------------------------------------------
-- Step 1, Look: a card for each theme, drawn as that theme looks, and the settings window's own settings beside it
---------------------------------------------------------------------------
-- A small window in a theme's own colors and shape: its title bar, the accent under it and a card of striped rows.
local function ThemeMini(card, theme)
    local p, round = theme.palette, theme.round == true
    local mini = CreateFrame("Frame", nil, card)
    mini:SetSize(MINI_W, MINI_H)
    local bar = CreateFrame("Frame", nil, mini)
    bar:SetPoint("TOPLEFT", 1, -1)
    bar:SetPoint("TOPRIGHT", -1, -1)
    bar:SetHeight(15)
    local sheet = CreateFrame("Frame", nil, mini)
    sheet:SetPoint("TOPLEFT", 8, -24)
    sheet:SetSize(MINI_W - 16, 46)
    if round then
        W.Round(mini, 6, 0, "BACKGROUND", 1)(p.window)
        W.Round(mini, 6, 0, "BORDER", 0, true)(p.border)
        -- The title bar is round at the top only: a flat fill squares off its lower half.
        W.Round(bar, 5, 0, "BACKGROUND", 1)(p.titlebar)
        local lower = W.Fill(bar, p.titlebar, "BACKGROUND", 1)
        lower:SetPoint("TOPLEFT", 0, -7)
        lower:SetPoint("BOTTOMRIGHT")
        W.Round(sheet, 4, 0, "BACKGROUND", 1)(p.card)
    else
        W.Fill(mini, p.window, "BACKGROUND", 1):SetAllPoints()
        W.Border(mini, p.border)
        W.Fill(bar, p.titlebar, "BACKGROUND", 1):SetAllPoints()
        W.Fill(sheet, p.card, "BACKGROUND", 1):SetAllPoints()
    end
    W.Dot(bar, 6, p.logo, nil, "ARTWORK"):SetPoint("LEFT", 7, 0)
    local name = W.Fill(bar, p.title, "ARTWORK")
    name:SetSize(40, 3)
    name:SetPoint("LEFT", 18, 0)
    W.Dot(bar, 4, p.header, nil, "ARTWORK"):SetPoint("RIGHT", -7, 0)
    local accent = W.Fill(mini, p.accent, "ARTWORK")
    accent:SetPoint("TOPLEFT", bar, "BOTTOMLEFT")
    accent:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT")
    accent:SetHeight(2)
    local widths = { 58, 44, 66 }
    for row = 1, 3 do
        local y = -2 - (row - 1) * 14
        if row ~= 2 then
            local stripe = W.Fill(sheet, p.rowOdd, "BACKGROUND", 2)
            stripe:SetPoint("TOPLEFT", 4, y)
            stripe:SetSize(MINI_W - 24, 14)
        end
        local text = W.Fill(sheet, row == 1 and p.bright or p.text, "ARTWORK")
        text:SetSize(widths[row], 3)
        text:SetPoint("LEFT", sheet, "TOPLEFT", 10, y - 7)
        MiniSwitch(sheet, row ~= 2, p):SetPoint("RIGHT", sheet, "TOPRIGHT", -10, y - 7)
    end
    return mini
end

local function PickTheme(card)
    if card.theme == W.theme then return end
    W.Play("IG_MAINMENU_OPTION_CHECKBOX_ON")
    -- Everything painted from the palette takes the new theme at once (W.SetTheme), this window included.
    Setting("appearance", "theme").set(nil, card.theme.key)
    HST:RefreshSettings()
    FadeIn(win, 0.24, 0.55)
end

local function ThemeCard(parent, theme, width, note)
    local card = Card(parent, width, THEME_H)
    card.theme = theme
    card.top = W.Fill(card, theme.palette.accent, "OVERLAY")
    card.top:SetHeight(2)
    ThemeMini(card, theme):SetPoint("TOP", 0, -12)
    card.title = W.Text(card, "GameFontNormal", C.text)
    card.title:SetPoint("TOPLEFT", 14, -100)
    card.title:SetText(theme.name)
    local line = Line(card, "GameFontNormalSmall", C.muted, width - 28)
    line:SetPoint("TOPLEFT", 14, -117)
    line:SetText(note or "")
    card.tag = Tag(card, "IN USE")
    card.tag:SetPoint("TOPRIGHT", -12, -98)
    card.tag:Hide()
    card:SetScript("OnClick", PickTheme)
    return card
end

-- A cell of the settings grid: a label and a line under it, with room at the right for its control.
local function Cell(grid, column, row, label)
    local cell = CreateFrame("Frame", nil, grid)
    cell:SetSize(PAGE_W / 2, CELL_H)
    cell:SetPoint("TOPLEFT", (column - 1) * PAGE_W / 2, -(row - 1) * CELL_H)
    cell.label = W.Text(cell, "GameFontHighlight", C.text)
    cell.label:SetPoint("TOPLEFT", 16, -10)
    cell.label:SetText(label)
    cell.hint = W.Text(cell, "GameFontNormalSmall", C.muted)
    cell.hint:SetPoint("TOPLEFT", 16, -27)
    return cell
end

local function SwitchCell(grid, column, row, label, tip)
    local cell = Cell(grid, column, row, label)
    cell.switch = W.Switch(cell)
    cell.switch:SetPoint("RIGHT", -16, 0)
    cell.switch.tipTitle, cell.switch.tipText = label, tip
    return cell
end

local function BuildLook(host)
    local page = {}
    local level = host:GetFrameLevel()

    -- The emblem: the logo on a still tile.
    local emblem = CreateFrame("Frame", nil, host)
    emblem:SetFrameLevel(level + 2)
    emblem:SetPoint("TOPLEFT")
    emblem:SetSize(56, 56)
    W.Box(emblem, C.well, C.tagRim, { radius = 12 })
    W.PixelIcon(emblem, W.ART .. "Logo", 32, C.logo):SetPoint("CENTER")
    local title = W.Text(host, "GameFontNormalHuge", C.title)
    title:SetPoint("TOPLEFT", emblem, "TOPRIGHT", 16, -8)
    title:SetText("Welcome to " .. HST.title)
    page.intro = Line(host, "GameFontHighlight", C.body, PAGE_W - 72)
    page.intro:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)

    Heading(host, "THEME", 2, -74)
    local notes = { graphite = "Neutral greys, your class color", ember = "Warm browns and gold",
        moonwell = "Night blues and teal" }
    local themes = {}
    for _, theme in pairs(W.THEMES) do themes[#themes + 1] = theme end
    table.sort(themes, function(a, b) return a.order < b.order end)
    local width = floor((PAGE_W - GAP * (#themes - 1)) / #themes)
    page.cards = {}
    for i, theme in ipairs(themes) do
        local card = ThemeCard(host, theme, width, notes[theme.key])
        card:SetPoint("TOPLEFT", (i - 1) * (width + GAP), -92)
        page.cards[i] = card
    end

    -- The settings window's own settings, as a section of that window lays them out: two to a band, the first band
    -- striped, a rule down the middle.
    local section = W.Card(host, "Fine-tune")
    section:SetPoint("TOPLEFT", 0, -240)
    section:SetSize(PAGE_W, 22 + CELL_H * 2)
    local grid = section.body
    W.Box(grid, C.rowOdd, nil, { radius = 6, x = 4, top = 4, bottom = CELL_H }, { x = 1, top = 1, bottom = CELL_H }, 1)
    local divider = W.Fill(grid, C.rowDivider, "ARTWORK")
    divider:SetPoint("TOP", 0, -8)
    divider:SetPoint("BOTTOM", 0, 8)
    W.Line(divider, true)

    local accent = SwitchCell(grid, 1, 1, "Class Color Accent",
        "Uses your class color as the accent color. Only the Graphite theme takes one.")
    local scale = Cell(grid, 2, 1, "Window Scale")
    local money = SwitchCell(grid, 1, 2, "Letter Money Format", "Shows money as letters (1g 2s 3c) instead of coin icons.")
    local sounds = SwitchCell(grid, 2, 2, "Click Sounds", "Plays a soft click when you press things in this addon's windows.")
    page.switches = { accent.switch, money.switch, sounds.switch }

    accent.switch.onClick = function(on)
        accent.switch:SetOn(on, true)
        Setting("appearance", "classAccent").set(nil, on)
        HST:RefreshSettings()
    end
    money.switch.onClick = function(on)
        money.switch:SetOn(on, true)
        Setting("appearance", "moneyLetters").set(nil, on)
        HST:RefreshSettings()
        page:Refresh()
    end
    sounds.switch.onClick = function(on)
        sounds.switch:SetOn(on, true)
        Setting("window", "sounds").set(nil, on)
        HST:RefreshSettings()
        -- Turned on, they're heard at once: the click that did it came before they were.
        if on then W.Play("IG_MAINMENU_OPTION_CHECKBOX_ON") end
    end

    -- Dragged, the slider scales the settings window as it goes, and this one when it's let go: a window that scaled
    -- under the cursor would pull the thumb away from it.
    Write(scale.hint, "Scales every HST window")
    scale.percent = W.Text(scale, "GameFontHighlight", C.bright, "RIGHT")
    scale.percent:SetPoint("RIGHT", -16, 0)
    scale.percent:SetWidth(40)
    local slider = W.Slider(scale)
    page.slider = slider
    slider:SetWidth(150)
    slider:SetPoint("RIGHT", scale.percent, "LEFT", -8, 0)
    -- The same range the settings window's own scale control has, so the thumb can show whatever is set.
    slider:SetRange(60, 150, 5)
    slider.onChange = function(value)
        Write(scale.percent, value .. "%")
        SetMainScale(value / 100)
    end
    slider.track:HookScript("OnMouseUp", Rescale)

    function page:Refresh()
        local on, total = HST:CountEnabled()
        Write(self.intro, total .. " tweaks for this client, " .. on .. " of them on. Four quick steps make it yours.")
        local inset = W.Corner()
        for _, card in ipairs(self.cards) do
            card.chosen = card.theme == W.theme
            card.tag:SetShown(card.chosen)
            -- The bar along a card's top stops where the card's corners start to turn.
            if card.inset ~= inset then
                card.inset = inset
                card.top:ClearAllPoints()
                card.top:SetPoint("TOPLEFT", inset, -1)
                card.top:SetPoint("TOPRIGHT", -inset, -1)
            end
            PaintCard(card)
        end
        local accentable = W.theme.accentable == true
        accent.switch:SetOn(Setting("appearance", "classAccent").get())
        accent.switch:SetDisabledLook(not accentable)
        W.Paint(accent.label, accentable and C.text or C.disabled)
        Write(accent.hint, accentable and "Tints this theme in your class color" or "Only Graphite takes a class color")
        local percent = floor(W.MainScale() * 100 + 0.5)
        slider:SetValue(max(60, min(150, percent)))
        Write(scale.percent, percent .. "%")
        money.switch:SetOn(Setting("appearance", "moneyLetters").get())
        Write(money.hint, "Prices read " .. ns.Money(123456))
        sounds.switch:SetOn(Setting("window", "sounds").get())
        Write(sounds.hint, "Soft clicks in this addon's windows")
    end

    function page:Enter() Stagger(self.cards) end

    -- A switch caught mid-slide is put where it was going.
    function page:Leave()
        for _, switch in ipairs(self.switches) do W.CancelTween(switch, "knob", true) end
    end

    return page
end

---------------------------------------------------------------------------
-- Step 2, Playstyle: the sets to start from, the chosen set's tweaks as pills that turn each on or off in the plan, and
-- how many tweaks the plan has on
---------------------------------------------------------------------------
local function PaintPreset(card, chosen, lit)
    card.badge:SetFill(chosen and C.trackOn or C.well)
    card.badge:SetRim(chosen and C.accent or C.border)
    W.Paint(card.icon, chosen and C.onAccent or lit and C.bright or C.header)
end

local function PickPreset(card)
    if state.choice == card.preset and not state.custom then return end
    W.Play("IG_MAINMENU_OPTION_CHECKBOX_ON")
    Choose(card.preset)
    local page = pages[2]
    page.list:ScrollTo(0)
    page:Refresh(true)
    PaintFoot()
end

local function PresetCard(parent, preset, width)
    local card = Card(parent, width, PRESET_H)
    card.preset = preset
    local badge = CreateFrame("Frame", nil, card)
    badge:SetSize(34, 34)
    badge:SetPoint("LEFT", 12, 0)
    card.badge = W.Box(badge, C.well, C.border, { radius = 8 })
    card.icon = Icon(badge, preset.icon, 16, C.header, preset.small)
    card.icon:SetPoint("CENTER")
    card.title = Line(card, "GameFontNormal", C.text, width - 58 - 42)
    card.title:SetPoint("TOPLEFT", 58, -13)
    card.title:SetText(preset.name)
    card.note = Line(card, "GameFontNormalSmall", C.muted, width - 58 - 42)
    card.note:SetPoint("TOPLEFT", 58, -31)
    card.count = W.Badge(card)
    card.count:SetPoint("RIGHT", -12, 0)
    if preset.tag then
        local tag = Tag(card, preset.tag)
        tag:SetFrameLevel(card:GetFrameLevel() + 2)
        tag:SetPoint("TOPRIGHT", -10, 7)
    end
    card.Painted = PaintPreset
    card:SetScript("OnClick", PickPreset)
    return card
end

-- A tweak's pill: lit while the plan has the tweak on.
local function PaintTweak(pill)
    local on, lit = plan[pill.key] == true, pill.lit == true
    pill.box:SetFill(on and C.tagFill or C.field)
    pill.box:SetRim(lit and C.accent or on and C.tagRim or C.border)
    W.Paint(pill.dot, on and C.accent or C.trackOff)
    W.Paint(pill.label, on and C.bright or lit and C.text or C.muted)
end

local function EnterTweak(pill)
    pill.lit = true
    PaintTweak(pill)
    local info = pill.module.info
    W.ShowTooltip(pill, info.name, info.summary, "ANCHOR_TOP")
end

local function LeaveTweak(pill)
    pill.lit = false
    PaintTweak(pill)
    W.HideTooltip(pill)
end

local function ToggleTweak(pill)
    local on = not plan[pill.key]
    plan[pill.key], state.custom = on, true
    W.Play(on and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
    PaintTweak(pill)
    local page = pages[2]
    page:Count(true)
    PaintFoot()
end

-- The count rolls to its new number.
local function RollCount(text, value)
    text.rolled = value
    Write(text, floor(value + 0.5))
end

local function BuildPlaystyle(host)
    local page = { pills = {}, cards = {} }
    local title = W.Text(host, "GameFontNormalLarge", C.title)
    title:SetPoint("TOPLEFT", 2, -2)
    title:SetText("Pick your playstyle")
    local intro = Line(host, "GameFontHighlight", C.body, PAGE_W - 4)
    intro:SetPoint("TOPLEFT", 2, -25)
    intro:SetText("Start from a set that fits how you play, then fine-tune it tweak by tweak below.")

    local width = floor((PAGE_W - GAP * 2) / 3)
    for i, preset in ipairs(Presets()) do
        local card = PresetCard(host, preset, width)
        card:SetPoint("TOPLEFT", ((i - 1) % 3) * (width + GAP), -48 - floor((i - 1) / 3) * (PRESET_H + 8))
        page.cards[i] = card
    end

    local detail = CreateFrame("Frame", nil, host)
    detail:SetPoint("TOPLEFT", 0, -(48 + PRESET_H * 2 + 8 + GAP))
    detail:SetPoint("BOTTOMRIGHT")
    W.Box(detail, C.card, C.border)
    page.name = W.Text(detail, "GameFontNormal", C.bright)
    page.name:SetPoint("TOPLEFT", 16, -13)
    page.mode = W.Text(detail, "GameFontNormalSmall", C.muted)
    page.mode:SetPoint("TOPLEFT", 16, -31)
    page.total = W.Text(detail, "GameFontHighlight", C.body, "RIGHT")
    page.total:SetPoint("TOPRIGHT", -16, -15)
    page.count = W.Text(detail, "GameFontNormalHuge", C.bright, "RIGHT")
    page.count:SetPoint("BOTTOMRIGHT", page.total, "BOTTOMLEFT", -6, -3)
    page.diff = W.Text(detail, "GameFontNormalSmall", C.muted, "RIGHT")
    page.diff:SetPoint("TOPRIGHT", -16, -34)
    page.list = W.ScrollArea(detail)
    page.list:SetPoint("TOPLEFT", 14, -54)
    page.list:SetPoint("BOTTOMRIGHT", -20, 10)
    page.empty = W.Text(page.list.child, "GameFontHighlight", C.muted)
    page.empty:SetPoint("TOPLEFT", 4, -4)
    page.empty:SetText("No tweak is on yet. Pick a set above, or turn tweaks on in settings.")

    -- Pills are made as a set needs them, and used again for the next set.
    function page:Pill(index)
        local pill = self.pills[index]
        if pill then return pill end
        pill = CreateFrame("Button", nil, self.list.child)
        pill:SetHeight(TWEAK_H)
        pill.box = W.Box(pill, C.field, C.border, { radius = TWEAK_H / 2 })
        pill.dot = W.Dot(pill, 6, C.trackOff, nil, "ARTWORK")
        pill.dot:SetPoint("LEFT", 9, 0)
        pill.label = W.Text(pill, "GameFontHighlightSmall", C.muted)
        pill.label:SetPoint("LEFT", 21, 0)
        pill:SetScript("OnEnter", EnterTweak)
        pill:SetScript("OnLeave", LeaveTweak)
        pill:SetScript("OnClick", ToggleTweak)
        self.pills[index] = pill
        return pill
    end

    -- How many tweaks the plan has on, and what carrying it out would change.
    function page:Count(animated)
        local planned = Planned()
        local on, off = Changes()
        Write(self.total, "of " .. state.total .. " tweaks active")
        Tween(self.count, "count", animated and self.count.rolled or planned, planned, 0.35, RollCount)
        Write(self.name, state.choice.name .. (state.custom and " (customized)" or ""))
        if on + off == 0 then return Write(self.diff, "No changes to apply") end
        local text = on > 0 and (ns.ColorCode(C.accent) .. "+" .. on .. " on|r") or ""
        if off > 0 then text = text .. (on > 0 and "   " or "") .. ns.ColorCode(C.warning) .. "-" .. off .. " off|r" end
        Write(self.diff, text)
    end

    function page:Refresh(animated)
        local choice = state.choice
        -- With a plan carried out, keeping what you had takes it back.
        local changed = false
        for _, module in ipairs(HST:Features()) do
            local was = before[module:GetName()]
            if was ~= nil and was ~= module:IsEnabled() then changed = true end
        end
        for _, card in ipairs(self.cards) do
            local preset = card.preset
            card.chosen = preset == choice
            card.count:SetText(#preset.modules)
            Write(card.note, preset.keep and changed and "As it was before setup" or preset.note)
            PaintCard(card)
        end
        Write(self.mode, choice.keep and (changed and "Puts every tweak back as it was. Click one to turn it off."
                or "Changes nothing. Click a tweak to turn it off.")
            or choice.clean and "Turns everything else off. Click a tweak to leave it out too."
            or "Adds these to what's already on. Click a tweak to leave it out.")
        -- The set's tweaks, flowing onto as many lines as they take.
        local x, y, count = 0, 0, #choice.modules
        for i, module in ipairs(choice.modules) do
            local pill = self:Pill(i)
            pill.key, pill.module = module:GetName(), module
            Write(pill.label, module.info.name)
            local wide = 21 + ceil(pill.label:GetStringWidth()) + 12
            if x > 0 and x + wide > LIST_W then x, y = 0, y + TWEAK_H + TWEAK_GAP end
            pill:SetWidth(wide)
            pill:ClearAllPoints()
            pill:SetPoint("TOPLEFT", x, -y)
            pill:Show()
            PaintTweak(pill)
            x = x + wide + TWEAK_GAP
        end
        for i = count + 1, #self.pills do self.pills[i]:Hide() end
        self.empty:SetShown(count == 0)
        self.list:SetContentHeight(y + TWEAK_H)
        self:Count(animated)
    end

    function page:Enter() Stagger(self.cards) end

    return page
end

---------------------------------------------------------------------------
-- Step 3, Highlights: a tour of the big pieces. Each has a tab, a sketch that plays while it shows, a few lines about
-- it and a way to go and see it. The tour moves on by itself until a tab is clicked.
---------------------------------------------------------------------------
-- The settings window: its sidebar with a selection gliding down it, a page of two-column rows and a live preview.
local function DrawSettings(sketch)
    local window = Block(sketch, 24, 12, 412, 126, C.window, C.border, 6)
    local side = Block(window, 6, 6, 92, 114, C.titlebar, nil, 4)
    local search = Block(side, 6, 6, 80, 14, C.field, C.inputRim, 7)
    Icon(search, "Search", 8, C.header):SetPoint("LEFT", 5, 0)
    Bar(search, 17, 6, 30, 2, C.muted)
    local rows = { 44, 56, 38, 50, 60, 42 }
    for row, width in ipairs(rows) do Bar(side, 12, 33 + (row - 1) * 14, width, 3, C.muted) end
    local cursor = Block(side, 4, 28, 84, 13, C.selected, nil, 4)
    Bar(cursor, 0, 2, 2, 9, C.accent)

    Bar(window, 108, 12, 96, 4, C.title)
    local card = Block(window, 106, 24, 196, 96, C.card, C.border, 5)
    local labels = { 40, 52, 34, 46, 38, 50, 44, 30, 48, 36 }
    for row = 1, 5 do
        local y = 3 + (row - 1) * 18
        if row % 2 == 1 then Bar(card, 3, y, 190, 18, C.rowOdd, "BORDER") end
        for column = 0, 1 do
            local index = (row - 1) * 2 + column + 1
            Bar(card, 10 + column * 98, y + 8, labels[index], 3, C.text)
            MiniSwitch(card, index % 3 ~= 0, C):SetPoint("TOPLEFT", 72 + column * 98, -(y + 5))
        end
    end
    Bar(card, 98, 6, 1, 84, C.rowDivider)

    local dock = Block(window, 308, 24, 98, 96, C.well, C.border, 5)
    local tip = Block(dock, 12, 14, 74, 50, C.field, C.line, 4)
    Bar(tip, 8, 8, 40, 3, C.accent)
    Bar(tip, 8, 17, 52, 2, C.muted)
    Bar(tip, 8, 24, 34, 2, C.muted)
    Bar(tip, 8, 36, 58, 5, C.trackOff)
    local health = Bar(tip, 8, 36, 58, 5, C.trackOn, "OVERLAY")
    Bar(dock, 22, 76, 54, 2, C.header)

    function sketch:Play(t)
        local at = t / DWELL * #rows
        local row = min(#rows - 1, floor(at))
        cursor:SetPoint("TOPLEFT", 4, -Snap(28 + min(#rows - 1, row + W.Ease(at - row, 0.6, 1)) * 14, self.unit))
        health:SetWidth(58 * (0.3 + 0.7 * (0.5 - 0.5 * cos(t / DWELL * 4 * pi))))
    end
end

-- The auction house's command palette key as its window writes it ("Ctrl+K"), or nil while it has none.
local function PaletteKey()
    local S = ns.SuperAuctionHouse
    return S.Kit.KeyName(S.db.profile.keyPalette)
end

-- The auction house: its tabs, the desk's three figures filling in, a list of auctions, and the command palette
-- opening over it.
local function DrawAuction(sketch)
    local window = Block(sketch, 24, 12, 412, 126, C.window, C.border, 6)
    local x = 14
    for tab, width in ipairs({ 30, 22, 26, 40, 28 }) do
        Bar(window, x, 12, width, 3, tab == 1 and C.bright or C.muted)
        if tab == 1 then Bar(window, x, 19, width, 2, C.accent) end
        x = x + width + 16
    end
    local figures, shares = {}, { 0.7, 1, 0.5 }
    for i = 1, 3 do
        local tile = Block(window, 12 + (i - 1) * 82, 30, 74, 36, C.card, C.border, 5)
        Bar(tile, 9, 9, 30, 2, C.muted)
        figures[i] = Bar(tile, 9, 19, 1, 5, i == 2 and C.accent or C.bright)
    end
    local names = { 96, 72, 110, 84 }
    for row, width in ipairs(names) do
        local y = 74 + (row - 1) * 12
        Bar(window, 14, y, 7, 7, C.line)
        Bar(window, 27, y + 2, width, 3, C.text)
        Bar(window, 190, y + 2, 34, 3, row == 2 and C.accent or C.muted)
    end

    local palette = CreateFrame("Frame", nil, window)
    palette:SetFrameLevel(window:GetFrameLevel() + 6)
    palette:SetSize(140, 94)
    palette:SetPoint("TOPLEFT", 262, -24)
    W.Box(palette, C.pane, C.accent, { radius = 6 })
    local field = Block(palette, 8, 8, 124, 18, C.field, C.inputRim, 9)
    Icon(field, "Search", 8, C.header):SetPoint("LEFT", 6, 0)
    Bar(field, 19, 8, 34, 2, C.text)
    local paletteKey = PaletteKey()
    if paletteKey then
        local key = W.Text(field, "GameFontNormalSmall", C.header, "RIGHT")
        key:SetPoint("RIGHT", -7, 0)
        key:SetText(paletteKey)
    end
    for row, width in ipairs({ 70, 52, 84 }) do Bar(palette, 16, 39 + (row - 1) * 18, width, 3, row == 1 and C.bright or C.text) end
    local pick = Block(palette, 6, 32, 128, 16, C.selected, nil, 4)

    function sketch:Play(t)
        for i = 1, 3 do figures[i]:SetWidth(max(1, 56 * shares[i] * W.Ease(t, 0.2 + i * 0.25, 1 + i * 0.25))) end
        palette:SetAlpha(W.Ease(t, 2.2, 2.7))
        local at = max(0, t - 3.4) / 1.2
        local row = min(2, floor(at))
        pick:SetPoint("TOPLEFT", 6, -Snap(32 + min(2, row + W.Ease(at - row, 0.6, 1)) * 18, self.unit))
    end
end

-- Combat and dungeons: damage numbers over a target losing health, a ready check filling in, and two timers running.
local function DrawCombat(sketch)
    local plate = Block(sketch, 28, 100, 124, 12, C.field, C.border, 4)
    local health = Bar(plate, 2, 2, 120, 8, C.warning)
    Bar(sketch, 28, 118, 64, 3, C.muted)
    local hits = {}
    for i, hit in ipairs({ { "248", "GameFontNormalLarge", C.bright, 54, 74 }, { "1,204", "GameFontNormalHuge", C.accent, 96, 48 },
        { "312", "GameFontNormalLarge", C.bright, 44, 28 } }) do
        local text = W.Text(sketch, hit[2], hit[3], "CENTER")
        text:SetPoint("CENTER", sketch, "TOPLEFT", hit[4], -hit[5])
        text:SetText(hit[1])
        hits[i] = text
    end

    local ready = Block(sketch, 176, 14, 122, 122, C.card, C.border, 6)
    Bar(ready, 12, 12, 62, 4, C.title)
    local marks = {}
    for row, width in ipairs({ 48, 38, 54, 42, 50 }) do
        local y = 26 + (row - 1) * 18
        W.Dot(ready, 8, row == 4 and C.warning or C.line, nil, "ARTWORK"):SetPoint("CENTER", ready, "TOPLEFT", 18, -(y + 4))
        Bar(ready, 30, y + 2, width, 3, C.text)
        if row ~= 4 then
            local mark = Icon(ready, "Check", 10, C.accent)
            mark:SetPoint("CENTER", ready, "TOPRIGHT", -16, -(y + 4))
            marks[#marks + 1] = mark
        end
    end

    local timers = {}
    for i, clock in ipairs({ "12:41", "1:26" }) do
        local timer = Block(sketch, 318, 14 + (i - 1) * 66, 118, 56, C.card, C.border, 6)
        Bar(timer, 12, 12, i == 1 and 48 or 38, 3, C.muted)
        local text = W.Text(timer, "GameFontNormalLarge", C.bright)
        text:SetPoint("TOPLEFT", 12, -20)
        text:SetText(clock)
        Bar(timer, 12, 44, 94, 4, C.trackOff)
        timers[i] = Bar(timer, 12, 44, 1, 4, C.trackOn, "OVERLAY")
    end

    function sketch:Play(t)
        health:SetWidth(120 * (1 - 0.65 * W.Ease(t, 0.4, 5)))
        for i = 1, 3 do hits[i]:SetAlpha(W.Window(t, 0.3 + (i - 1) * 1.3, 2.9 + (i - 1) * 1.3, 0.3)) end
        for i = 1, #marks do marks[i]:SetAlpha(W.Ease(t, 0.6 + i * 0.7, 0.85 + i * 0.7)) end
        timers[1]:SetWidth(94 * (0.35 + 0.5 * t / DWELL))
        timers[2]:SetWidth(94 * (0.1 + 0.8 * t / DWELL))
    end
end

-- Characters and alts: a list of alts with their gold and rested XP filling in, this hour's instances, and an upgrade.
local function DrawAlts(sketch)
    local window = Block(sketch, 24, 12, 280, 126, C.window, C.border, 6)
    Bar(window, 14, 12, 70, 4, C.title)
    Bar(window, 150, 13, 26, 2, C.header)
    Bar(window, 206, 13, 30, 2, C.header)
    local dots, gold, rest = { C.accent, C.warning, C.bright, C.muted }, {}, {}
    local shares = { 0.9, 0.55, 0.75, 0.3 }
    for row, width in ipairs({ 58, 46, 66, 52 }) do
        local y = 26 + (row - 1) * 24
        if row % 2 == 1 then Bar(window, 6, y, 268, 24, C.rowOdd, "BORDER") end
        W.Dot(window, 10, dots[row], nil, "ARTWORK"):SetPoint("CENTER", window, "TOPLEFT", 20, -(y + 12))
        Bar(window, 32, y + 7, width, 3, C.text)
        Bar(window, 32, y + 14, 30, 2, C.muted)
        gold[row] = Bar(window, 150, y + 10, 1, 4, C.accent)
        Bar(window, 206, y + 10, 56, 4, C.trackOff)
        rest[row] = Bar(window, 206, y + 10, 1, 4, C.trackOn, "OVERLAY")
    end

    local runs = Block(sketch, 316, 12, 120, 58, C.card, C.border, 6)
    Bar(runs, 12, 12, 54, 3, C.muted)
    local pips = {}
    for i = 1, 5 do
        pips[i] = W.Dot(runs, 10, C.trackOff, nil, "ARTWORK")
        pips[i]:SetPoint("CENTER", runs, "TOPLEFT", 17 + (i - 1) * 18, -38)
    end
    local gear = Block(sketch, 316, 80, 120, 58, C.card, C.border, 6)
    Bar(gear, 12, 12, 44, 3, C.muted)
    local gain = W.Text(gear, "GameFontNormalLarge", C.accent)
    gain:SetPoint("TOPLEFT", 12, -22)
    gain:SetText("+4.2%")
    Bar(gear, 12, 46, 70, 2, C.muted)

    function sketch:Play(t)
        for row = 1, 4 do
            local p = W.Ease(t, 0.2 + row * 0.3, 1.2 + row * 0.3)
            gold[row]:SetWidth(max(1, 44 * shares[row] * p))
            rest[row]:SetWidth(max(1, 56 * shares[5 - row] * p))
        end
        for i = 1, 5 do
            local lit = i <= 3 and t > 1.4 + i * 0.8
            if lit ~= pips[i].lit then
                pips[i].lit = lit
                W.Paint(pips[i], lit and C.accent or C.trackOff)
            end
        end
        gain:SetAlpha(W.Ease(t, 3.6, 4.1))
    end
end

-- The highlights this client has, in the tour's order. go opens what the highlight is about; with `module`, that's the
-- tweak's own window while the tweak is on (open), and its settings page while it's off.
local function Spotlights()
    local list = {}
    local function add(spot)
        if not spot.module or Usable(spot.module) then list[#list + 1] = spot end
    end
    add({ name = "Redesigned Settings", note = "Find and change anything in seconds", draw = DrawSettings, chips = { "/hst" },
        jump = "Open Settings",
        lines = { "Two-column pages you can scan at a glance", "Search that finds any tweak or setting as you type",
            "Live previews beside the settings that change them", "Bars and frames move in the game's Edit Mode" } })
    add({ name = "Super Auction House", note = "Price, post and buy in a few clicks", draw = DrawAuction,
        chips = { SLASH_HSTSUPERAH1, PaletteKey() },
        module = "SuperAuctionHouse", jump = "Open Auction House", open = function() SlashCmdList.HSTSUPERAH() end,
        lines = { "The Desk: a morning brief of your market", "Post Scan and Cancel Scan for everything you sell",
            "A command palette for items, tabs and lists", "Prices on every item's tooltip" } })
    add({ name = "Combat & Dungeon Suite", note = "Clearer fights, faster runs", draw = DrawCombat, chips = { "/hst sct" },
        module = "CombatText",
        lines = { "Scrolling combat text you can actually read", "Ready checks with food, flasks and raid buffs",
            "Dungeon runs timed boss by boss, flights counted down", "A death recap, and a cursor you can't lose" } })
    add({ name = "Character & Alt Command", note = "Every alt's gold, runs and mail", draw = DrawAlts, chips = { "/hst alts" },
        module = "AltDashboard", jump = "Open Alt Dashboard",
        open = function() HST:GetModule("AltDashboard"):ToggleWindow(true) end,
        lines = { "Alt Dashboard: gold, rested XP, cooldowns, mail", "Instance Tracker: your runs, and instances an hour",
            "Group Finder that sorts and filters groups", "Action bars saved and shared across alts" } })
    return list
end

local function PaintTab(tab)
    local chosen, lit = tab.chosen == true, tab.lit == true
    tab.box:SetRim((lit and not chosen) and C.line or C.border)
    W.Paint(tab.title, (chosen or lit) and C.bright or C.text)
    W.Paint(tab.number, chosen and C.accent or C.header)
end

local function ApplyTabGlide(glider, _, p)
    glider.y = Lerp(glider.fromY, glider.toY, p)
    glider:SetPoint("TOPLEFT", 0, -Snap(glider.y, glider.unit))
end

local function BuildHighlights(host)
    local page = { shown = 1, auto = true, at = 0 }
    local title = W.Text(host, "GameFontNormalLarge", C.title)
    title:SetPoint("TOPLEFT", 2, -2)
    title:SetText("What's inside")
    local intro = Line(host, "GameFontHighlight", C.body, PAGE_W - 4)
    intro:SetPoint("TOPLEFT", 2, -25)
    intro:SetText("A quick tour of the big pieces. It plays by itself: click a card to take over.")

    local spots = Spotlights()
    page.spots = spots
    local column = CreateFrame("Frame", nil, host)
    column:SetPoint("TOPLEFT", 0, -48)
    column:SetSize(TAB_W, PAGE_H - 48)
    local level = column:GetFrameLevel()
    local height = floor((PAGE_H - 48 - 8 * (#spots - 1)) / #spots)
    local glider = CreateFrame("Frame", nil, column)
    glider:SetFrameLevel(level + 2)
    glider:SetSize(TAB_W, height)
    W.Box(glider, C.accentWash, C.accent)
    page.tabs = {}
    for i, spot in ipairs(spots) do
        local y = (i - 1) * (height + 8)
        local back = CreateFrame("Frame", nil, column)
        back:SetFrameLevel(level + 1)
        back:SetSize(TAB_W, height)
        back:SetPoint("TOPLEFT", 0, -y)
        local tab = CreateFrame("Button", nil, column)
        tab:SetFrameLevel(level + 3)
        tab:SetAllPoints(back)
        tab.index, tab.y = i, y
        tab.box = W.Box(back, C.card, C.border)
        -- Three lines, in the middle of the tab however tall it is.
        local top = floor((height - 46) / 2)
        tab.number = W.Text(tab, "GameFontNormalSmall", C.header)
        tab.number:SetPoint("TOPLEFT", 14, -top)
        tab.number:SetText("0" .. i)
        tab.title = Line(tab, "GameFontNormal", C.text, TAB_W - 28)
        tab.title:SetPoint("TOPLEFT", 14, -top - 16)
        tab.title:SetText(spot.name)
        local line = Line(tab, "GameFontNormalSmall", C.muted, TAB_W - 28)
        line:SetPoint("TOPLEFT", 14, -top - 34)
        line:SetText(spot.note)
        -- A line along the tab's foot runs out as the tour's time on this highlight does.
        tab.progress = W.Fill(tab, C.accent, "OVERLAY")
        tab.progress:SetHeight(2)
        tab.progress:Hide()
        tab:SetScript("OnEnter", function(self) self.lit = true; PaintTab(self) end)
        tab:SetScript("OnLeave", function(self) self.lit = false; PaintTab(self) end)
        tab:SetScript("OnClick", function(self)
            W.Play("IG_CHARACTER_INFO_TAB")
            -- Clicked, the tour is yours: it stays on what you pick.
            page.auto = false
            page:Select(self.index, true)
        end)
        page.tabs[i] = tab
    end

    local view = CreateFrame("Frame", nil, host)
    view:SetPoint("TOPLEFT", TAB_W + GAP, -48)
    view:SetPoint("BOTTOMRIGHT")
    W.Box(view, C.card, C.border)
    -- What changes with the highlight fades in on its own frame, so the card around it stays put.
    local inner = CreateFrame("Frame", nil, view)
    inner:SetAllPoints()
    local well = CreateFrame("Frame", nil, inner)
    well:SetPoint("TOPLEFT", 12, -12)
    well:SetSize(SKETCH_W, SKETCH_H)
    W.Box(well, C.well, C.border, { radius = 6 })
    local name = W.Text(inner, "GameFontNormalLarge", C.title)
    name:SetPoint("TOPLEFT", 16, -176)
    local lines = {}
    for i = 1, 4 do
        local y = -202 - (i - 1) * 20
        W.Dot(inner, 4, C.accent, nil, "ARTWORK"):SetPoint("CENTER", inner, "TOPLEFT", 20, y - 6)
        lines[i] = Line(inner, "GameFontHighlight", C.body, SKETCH_W - 24)
        lines[i]:SetPoint("TOPLEFT", 30, y)
    end
    local chips = {}
    for i = 1, 2 do
        local chip = CreateFrame("Frame", nil, inner)
        chip:SetHeight(22)
        W.Box(chip, C.field, C.inputRim, { radius = 5 })
        chip.label = W.Text(chip, "GameFontHighlightSmall", C.bright, "CENTER")
        chip.label:SetPoint("CENTER")
        chips[i] = chip
    end
    local jump = W.Button(inner, "")
    jump:SetPoint("BOTTOMRIGHT", -14, 12)
    -- Going to see a highlight puts the wizard away where it is: /hst welcome brings it back to this step.
    jump:SetScript("OnClick", function()
        local spot = spots[page.shown]
        local module = spot.module and HST:GetModule(spot.module)
        state.resume = true
        root:Hide()
        if spot.open and module:IsEnabled() then return spot.open() end
        HST:OpenSettings(spot.module)
    end)
    -- Runs the tour while this step shows.
    local loop = CreateFrame("Frame", nil, view)
    loop:SetAllPoints()

    function page:Select(index, animated)
        local spot, old = spots[index], spots[self.shown]
        self.shown = index
        if old.sketch and old ~= spot then old.sketch:Hide() end
        -- A highlight's sketch is drawn the first time it shows.
        if not spot.sketch then
            spot.sketch = CreateFrame("Frame", nil, well)
            spot.sketch:SetAllPoints()
            spot.draw(spot.sketch)
        end
        spot.sketch.unit = PixelOf(spot.sketch)
        spot.sketch:Show()
        Write(name, spot.name)
        for i = 1, 4 do Write(lines[i], spot.lines[i]) end
        local x = 16
        for i, chip in ipairs(chips) do
            local text = spot.chips[i]
            chip:SetShown(text ~= nil)
            if text then
                Write(chip.label, text)
                chip:SetWidth(ceil(chip.label:GetStringWidth()) + 18)
                chip:ClearAllPoints()
                chip:SetPoint("BOTTOMLEFT", x, 15)
                x = x + chip:GetWidth() + 6
            end
        end
        local module = spot.module and HST:GetModule(spot.module)
        SetLabel(jump, (not module or spot.open and module:IsEnabled()) and spot.jump or "Open Its Settings", 130)
        -- The line along a tab's foot starts where the tab's corners stop turning.
        local inset = W.Corner()
        self.span = TAB_W - inset * 2
        for _, tab in ipairs(self.tabs) do
            tab.chosen = tab.index == index
            tab.timed = nil
            tab.progress:Hide()
            tab.progress:SetPoint("BOTTOMLEFT", inset, 1)
            PaintTab(tab)
        end
        local to = self.tabs[index].y
        glider.fromY, glider.toY, glider.unit = glider.y or to, to, PixelOf(glider)
        Tween(glider, "glide", 0, 1, animated and 0.24 or 0, ApplyTabGlide)
        if animated then FadeIn(inner, 0.24, 0.1) end
    end

    -- One step of the tour's loop: the sketch plays, the tab's line runs out, and when the loop comes around the tour
    -- moves on. With animation turned off (still), it's drawn once, near its end.
    local function Tour(t, still)
        if still then return spots[page.shown].sketch:Play(DWELL * 0.85) end
        if page.auto and t < page.at then page:Select(page.shown % #spots + 1, true) end
        page.at = t
        spots[page.shown].sketch:Play(t)
        if not page.auto then return end
        local tab = page.tabs[page.shown]
        tab.progress:SetWidth(max(1, page.span * t / DWELL))
        if not tab.timed then
            tab.timed = true
            tab.progress:Show()
        end
    end

    function page:Refresh() self:Select(self.shown) end

    -- A wizard opened afresh starts the tour over, playing by itself.
    function page:Reset()
        self.auto = true
        self:Select(1)
    end

    function page:Enter()
        self.at = 0
        Stagger(self.tabs)
        FadeIn(inner, 0.24, 0.1)
        W.Loop(loop, DWELL, Tour, DWELL * 0.85)
    end

    function page:Leave() loop:SetScript("OnUpdate", nil) end

    return page
end

---------------------------------------------------------------------------
-- Step 4, Ready: what was chosen, and the commands worth knowing
---------------------------------------------------------------------------
-- The accent a theme paints with, in a word.
local ACCENTS = { graphite = "Violet", ember = "Gold", moonwell = "Teal" }

-- The commands worth knowing, the ones this client has: the window's first, then the tweaks with a window of their own.
local function Commands()
    local list = { { "/hst", "Open or close settings" } }
    local function add(module, command, what)
        if command and #list < 4 and Usable(module) then list[#list + 1] = { command, what } end
    end
    add("SuperAuctionHouse", SLASH_HSTSUPERAH1, "Super Auction House")
    add("AltDashboard", HST.commands.alts and "/hst alts", "Alt Dashboard")
    add("InstanceTracker", SLASH_HSTINSTANCES1, "Instance Tracker")
    add("FarmTracker", SLASH_HSTFARM1, "Farm Tracker")
    add("EnemyAlerter", SLASH_HSTENEMIES1, "Enemy Alerter")
    add("BagTweaks", HST.commands.sort and "/hst sort", "Sort your bags")
    list[#list + 1] = { "/hst <tweak>", "A tweak's settings: /hst tooltip" }
    list[#list + 1] = { "/hst welcome", "Replay this walkthrough" }
    return list
end

local function ApplyBurst(ring, value)
    local p = value < 0 and 0 or value
    local size = 56 + 44 * p
    ring:SetSize(size, size)
    ring:SetAlpha(p > 0 and 0.55 * (1 - p) or 0)
end

local function ApplyPop(badge, value)
    badge:SetScale(value)
    badge:SetAlpha(min(1, (value - 0.7) / 0.18))
end

local function RollActive(text, value)
    Write(text, floor(value + 0.5) .. " of " .. state.total)
end

local function BuildReady(host)
    local page = {}
    local level = host:GetFrameLevel()

    -- The check; as the step arrives it pops in and two rings spread from it.
    local seat = CreateFrame("Frame", nil, host)
    seat:SetPoint("TOPLEFT")
    seat:SetSize(56, 56)
    page.rings = {}
    for i = 1, 2 do
        local ring = CreateFrame("Frame", nil, host)
        ring:SetFrameLevel(level + 1)
        ring:SetPoint("CENTER", seat, "CENTER")
        ring:SetSize(56, 56)
        W.Box(ring, nil, C.accent, { radius = 14 })
        ring:SetAlpha(0)
        page.rings[i] = ring
    end
    local badge = CreateFrame("Frame", nil, host)
    badge:SetFrameLevel(level + 3)
    badge:SetPoint("CENTER", seat, "CENTER")
    badge:SetSize(56, 56)
    W.Box(badge, C.trackOn, nil, { radius = 12 })
    Icon(badge, "Check", 26, C.onAccent):SetPoint("CENTER")

    local title = W.Text(host, "GameFontNormalHuge", C.title)
    title:SetPoint("TOPLEFT", seat, "TOPRIGHT", 16, -8)
    local intro = Line(host, "GameFontHighlight", C.body, PAGE_W - 72)
    intro:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    intro:SetText(HST.title .. " is set up and saved. Change any of it, any time, in settings.")

    local width = floor((PAGE_W - GAP * 3) / 4)
    local stats = {}
    for i, label in ipairs({ "THEME", "ACCENT", "ACTIVE TWEAKS", "PROFILE" }) do
        local tile = CreateFrame("Frame", nil, host)
        tile:SetSize(width, STAT_H)
        tile:SetPoint("TOPLEFT", (i - 1) * (width + GAP), -76)
        W.Box(tile, C.card, C.border)
        Heading(tile, label, 14, -12)
        tile.figure = Line(tile, "GameFontNormalLarge", C.bright, width - 28)
        tile.figure:SetPoint("TOPLEFT", 14, -31)
        stats[i] = tile
    end
    page.stats = stats
    -- The accent's own color beside its name.
    W.Dot(stats[2], 10, C.accent, nil, "ARTWORK"):SetPoint("CENTER", stats[2], "TOPLEFT", 19, -39)
    stats[2].figure:SetPoint("TOPLEFT", 31, -31)
    stats[2].figure:SetWidth(width - 45)

    -- The commands, as a section of the settings window: two to a band, every other band striped, a rule down the middle.
    local section = W.Card(host, "Quick commands")
    section:SetPoint("TOPLEFT", 0, -148)
    section:SetPoint("BOTTOMRIGHT", 0, COMMUNITY_H)
    local sheet = section.body
    local tall = PAGE_H - 170 - COMMUNITY_H
    for band = 0, 2, 2 do
        local top = 7 + band * ROW_H
        local bottom = tall - top - ROW_H
        W.Box(sheet, C.rowOdd, nil, { radius = 6, x = 4, top = top, bottom = bottom }, { x = 1, top = top, bottom = bottom }, 1)
    end
    local divider = W.Fill(sheet, C.rowDivider, "ARTWORK")
    divider:SetPoint("TOP", 0, -12)
    divider:SetPoint("BOTTOM", 0, 12)
    W.Line(divider, true)
    for i, command in ipairs(Commands()) do
        local cell = CreateFrame("Frame", nil, sheet)
        cell:SetSize(PAGE_W / 2, ROW_H)
        cell:SetPoint("TOPLEFT", ((i - 1) % 2) * PAGE_W / 2, -7 - floor((i - 1) / 2) * ROW_H)
        local chip = CreateFrame("Frame", nil, cell)
        chip:SetHeight(22)
        chip:SetPoint("LEFT", 16, 0)
        W.Box(chip, C.field, C.inputRim, { radius = 5 })
        local label = W.Text(chip, "GameFontHighlightSmall", C.bright, "CENTER")
        label:SetPoint("CENTER")
        label:SetText(command[1])
        chip:SetWidth(ceil(label:GetStringWidth()) + 18)
        local what = Line(cell, "GameFontHighlight", C.body, PAGE_W / 2 - chip:GetWidth() - 16 - 10 - 14)
        what:SetPoint("LEFT", chip, "RIGHT", 10, 0)
        what:SetText(command[2])
    end

    -- Under the commands: where to ask, suggest and report. The game can't open web pages, so a button puts its
    -- address in a box, selected for copying, in place of the line beside the buttons.
    local community = CreateFrame("Frame", nil, host)
    community:SetPoint("BOTTOMLEFT")
    community:SetPoint("BOTTOMRIGHT")
    community:SetHeight(COMMUNITY_H - 10)
    local say = Line(community, "GameFontHighlight", C.body, PAGE_W - 260)
    say:SetPoint("LEFT", 2, 0)
    say:SetText("Questions, ideas or a bug? Join the Discord, or follow along on GitHub.")
    local copy = CreateFrame("EditBox", nil, community)
    copy:SetPoint("LEFT", 2, 0)
    copy:SetSize(PAGE_W - 260, 22)
    copy:SetAutoFocus(false)
    copy:SetFontObject("GameFontHighlight")
    copy:Hide()
    local copyHint = W.Text(community, "GameFontHighlightSmall", C.muted)
    copyHint:SetPoint("TOPLEFT", copy, "BOTTOMLEFT", 0, 0)
    copyHint:SetText("Ctrl+C to copy")
    copyHint:Hide()
    local function Uncopy()
        copy:ClearFocus()
        copy:Hide()
        copyHint:Hide()
        say:Show()
    end
    -- The address can't be edited: whatever is typed puts it back.
    copy:SetScript("OnTextChanged", function(self)
        if self.url and self:GetText() ~= self.url then
            self:SetText(self.url)
            self:HighlightText()
        end
    end)
    copy:SetScript("OnEscapePressed", Uncopy)
    copy:SetScript("OnEnterPressed", Uncopy)
    copy:SetScript("OnEditFocusLost", Uncopy)
    local right = community
    for i = #HST.links, 1, -1 do
        local link = HST.links[i]
        if link.url ~= "" and (link.key == "discord" or link.key == "github") then
            local b = W.ActionButton(community, link.name, link.key == "discord" and "primary" or nil, link.icon, 14)
            b:SetSize(link.key == "discord" and 112 or 100, W.CONTROL_H)
            b:SetPoint("RIGHT", right, right == community and "RIGHT" or "LEFT", right == community and 0 or -8, 0)
            b:SetScript("OnClick", function()
                say:Hide()
                copy.url = link.url
                copy:Show()
                copyHint:Show()
                copy:SetText(link.url)
                copy:SetFocus()
                copy:HighlightText()
            end)
            right = b
        end
    end

    function page:Refresh()
        -- The whole name: a WoW Forever character has a surname too ("Bank Haste", not "Bank").
        local name = ns.PlayerName()
        Write(title, name and ("You're all set, " .. name .. "!") or "You're all set!")
        local theme = W.theme
        Write(stats[1].figure, theme.name)
        local class = theme.accentable and HST.db.global.classAccent ~= false and UnitClass("player")
        Write(stats[2].figure, class or ACCENTS[theme.key] or theme.name)
        local on, total = HST:CountEnabled()
        stats[3].on = on
        Write(stats[3].figure, on .. " of " .. total)
        Write(stats[4].figure, HST.db:GetCurrentProfile())
    end

    -- Arriving here is finishing: the settings window's own welcome card, which offers the same starting points, is
    -- put away with it.
    function page:Enter()
        local first = not state.done
        state.done = true
        HST.db.global.welcomed = true
        HST:RefreshSettings()
        Tween(badge, "pop", 0.7, 1, 0.3, ApplyPop)
        for i, ring in ipairs(self.rings) do
            Tween(ring, "burst", -0.5 * (i - 1), 1, 0.7 + 0.25 * (i - 1), ApplyBurst)
        end
        Stagger(stats)
        Tween(stats[3].figure, "count", 0, stats[3].on, 0.6, RollActive)
        if first then W.Play("IG_QUEST_LIST_COMPLETE") end
    end

    return page
end

---------------------------------------------------------------------------
-- Moving between the steps
---------------------------------------------------------------------------
local BUILD = { BuildLook, BuildPlaystyle, BuildHighlights, BuildReady }

-- A step's page, built the first time it's asked for: its parts go on a host frame the size of a page.
local function Page(index)
    local page = pages[index]
    if not page then
        local host = CreateFrame("Frame", nil, ui.stage)
        host:SetSize(PAGE_W, PAGE_H)
        host:SetPoint("TOPLEFT", PAD, -PAD_TOP)
        host:Hide()
        page = BUILD[index](host)
        page.host = host
        pages[index] = page
    end
    return page
end

-- The steps trade places where they stand: the one leaving is gone in the first half of the fade, while the one
-- arriving fades in over all of it.
local swap = {}
local function ApplySwap(_, _, p)
    swap.to:SetAlpha(p)
    local from = swap.from
    if from then from:SetAlpha(p < 0.5 and 1 - p * 2 or 0) end
end

local function DoneSwap()
    local from = swap.from
    if not from then return end
    swap.from = nil
    from:Hide()
    from:SetAlpha(1)
end

-- Shows a step. A fade still under way ends first, so clicking fast never leaves two steps on screen.
function Go(index, instant)
    index = max(1, min(STEPS, index))
    W.CancelTween(ui.stage, "swap", true)
    if index == state.shown then return end
    -- On the way past the Playstyle step, its plan is carried out.
    if index > 2 and state.step <= 2 and state.shown then ApplyPlan() end
    local old = pages[state.shown]
    if old and old.Leave then old:Leave() end
    local page = Page(index)
    state.step, state.shown = index, index
    if index > state.reached then state.reached = index end
    page.host:Show()
    page:Refresh()
    swap.from, swap.to = old and old.host or nil, page.host
    ApplySwap(ui.stage, 0, 0)
    Tween(ui.stage, "swap", 0, 1, (instant or not W.Animates()) and 0 or STEP, ApplySwap, DoneSwap)
    if page.Enter then page:Enter() end
    PaintRail(instant)
    PaintFoot()
end

-- Ends the wizard from its last step, into the settings window or back to the game.
function Finish(settings)
    Welcome:Hide()
    if settings then HST:OpenSettings() end
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------
-- The glint is two fades back to back, from clear to the theme's brightest and back.
local glintClear, glintLit
local function PaintGlint()
    local bright = C.bright
    if not glintClear then glintClear, glintLit = CreateColor(0, 0, 0, 0), CreateColor(0, 0, 0, 0) end
    glintClear.r, glintClear.g, glintClear.b, glintClear.a = bright[1], bright[2], bright[3], 0
    glintLit.r, glintLit.g, glintLit.b, glintLit.a = bright[1], bright[2], bright[3], 0.9
    ui.glintIn:SetGradient("HORIZONTAL", glintClear, glintLit)
    ui.glintOut:SetGradient("HORIZONTAL", glintLit, glintClear)
end

-- A glint crosses the accent bar once as the wizard opens, then rests out of sight. It holds only textures, and with
-- animation turned off it doesn't run at all.
local function ApplyGlint(glint, x) glint:SetPoint("LEFT", ui.bar, "LEFT", x, 0) end
local function DoneGlint(glint) glint:Hide() end

local function Glint()
    if not W.Animates() then return end
    ui.glint:Show()
    Tween(ui.glint, "glint", -GLINT_W, WIDTH, GLINT, ApplyGlint, DoneGlint)
end

-- Everything painted from the palette follows a theme by itself; this paints the rest of what shows.
local function Repaint()
    PaintGlint()
    local page = pages[state.shown]
    if page then page:Refresh() end
    PaintFoot()
end

-- The wizard was put away: what moved comes to rest and what listened stops. Put away by a fight, it waits for the
-- fight's end to come back.
local function Close()
    Settle()
    local page = pages[state.shown]
    if page and page.Leave then page:Leave() end
    for _, built in pairs(pages) do built.host:Hide() end
    state.shown = nil
    root:UnregisterEvent("PLAYER_REGEN_DISABLED")
    if state.combat then root:RegisterEvent("PLAYER_REGEN_ENABLED") end
    if state.first and not state.done and not state.resume then
        HST:Print("Setup closed. Replay it any time with /hst welcome; /hst opens settings.")
    end
end

local function BuildHead()
    local head = CreateFrame("Frame", nil, win)
    ui.head = head
    head:SetHeight(HEAD_H)
    W.Inside(head, win, "TOPLEFT", "TOPRIGHT")
    W.Fill(head, C.titlebar, "BACKGROUND", 1):SetAllPoints()
    local rule = W.Fill(head, C.border, "ARTWORK")
    rule:SetPoint("BOTTOMLEFT")
    rule:SetPoint("BOTTOMRIGHT")
    W.Line(rule)
    -- The window moves by its title bar. It opens in the middle of the screen every time.
    head:EnableMouse(true)
    head:RegisterForDrag("LeftButton")
    head:SetScript("OnDragStart", function() win:StartMoving() end)
    head:SetScript("OnDragStop", function() win:StopMovingOrSizing() end)

    local logo = CreateFrame("Frame", nil, head)
    logo:SetSize(20, 20)
    logo:SetPoint("LEFT", 12, 0)
    W.PixelIcon(logo, W.ART .. "Logo", 20, C.logo):SetPoint("CENTER")
    local title = W.Text(head, "GameFontNormal", C.title)
    title:SetPoint("LEFT", logo, "RIGHT", 8, 0)
    title:SetText(HST.title)
    local tag = W.Text(head, "GameFontNormalSmall", C.header)
    tag:SetPoint("LEFT", title, "RIGHT", 10, -1)
    tag:SetText("SETUP")
    local close = W.HeadClose(head)
    close:SetPoint("RIGHT", -7, 0)
    close:SetScript("OnClick", function() Welcome:Hide() end)

    -- The accent bar along the window's top, and the glint that crosses it.
    local bar = CreateFrame("Frame", nil, win)
    ui.bar = bar
    bar:SetFrameLevel(head:GetFrameLevel() + 2)
    bar:SetHeight(2)
    W.Inside(bar, win, "TOPLEFT", "TOPRIGHT")
    bar:SetClipsChildren(true)
    W.Fill(bar, C.accent):SetAllPoints()
    -- Taller than the bar, which cuts it to its own height.
    local glint = CreateFrame("Frame", nil, bar)
    ui.glint = glint
    glint:SetSize(GLINT_W, 6)
    glint:SetPoint("LEFT", -GLINT_W, 0)
    glint:Hide()
    ui.glintIn, ui.glintOut = glint:CreateTexture(nil, "OVERLAY"), glint:CreateTexture(nil, "OVERLAY")
    ui.glintIn:SetColorTexture(1, 1, 1, 1)
    ui.glintIn:SetPoint("TOPLEFT")
    ui.glintIn:SetPoint("BOTTOMRIGHT", glint, "BOTTOM")
    ui.glintOut:SetColorTexture(1, 1, 1, 1)
    ui.glintOut:SetPoint("TOPLEFT", glint, "TOP")
    ui.glintOut:SetPoint("BOTTOMRIGHT")
end

local function BuildRail()
    local rail = CreateFrame("Frame", nil, win)
    ui.rail = rail
    rail:SetPoint("TOPLEFT", ui.head, "BOTTOMLEFT")
    rail:SetPoint("TOPRIGHT", ui.head, "BOTTOMRIGHT")
    rail:SetHeight(RAIL_H)
    local level = rail:GetFrameLevel()
    -- Each step's pill is two frames, with the accent pill gliding between them: over a pill's box, under its text.
    local names = { "Look", "Playstyle", "Highlights", "Ready" }
    local total = 0
    ui.pills = {}
    for i, name in ipairs(names) do
        local back = CreateFrame("Frame", nil, rail)
        back:SetFrameLevel(level + 1)
        local pill = CreateFrame("Button", nil, rail)
        pill:SetFrameLevel(level + 3)
        pill.index = i
        pill.box = W.Box(back, C.pane, C.border, { radius = PILL_H / 2 })
        pill.disc = W.Dot(pill, BADGE, C.trackOff, nil, "ARTWORK")
        pill.disc:SetPoint("LEFT", 5, 0)
        pill.number = W.Text(pill, "GameFontNormalSmall", C.text, "CENTER")
        -- No drop shadow: under the dark ink on the accent disc it smears the digit into a blurred double.
        pill.number:SetShadowOffset(0, 0)
        pill.number:SetShadowColor(0, 0, 0, 0)
        -- Centered by its glyph, not by the text's box: the box is the disc itself with the digit justified to its
        -- middle both ways (a box sized to the text centers its line height, which sits the digit low). A "1" is
        -- narrow in a wide slot and reads to the right of center, so it moves a unit left.
        pill.number:SetJustifyH("CENTER")
        pill.number:SetJustifyV("MIDDLE")
        pill.number:SetPoint("TOPLEFT", pill.disc, "TOPLEFT", i == 1 and -1 or 0, 0)
        pill.number:SetPoint("BOTTOMRIGHT", pill.disc, "BOTTOMRIGHT", i == 1 and -1 or 0, 0)
        pill.number:SetText(i)
        pill.check = W.PixelIcon(pill, W.ART .. "Check", 10, C.accent, "OVERLAY")
        pill.check:SetPoint("CENTER", pill.disc, "CENTER")
        pill.label = W.Text(pill, "GameFontNormal", C.text)
        pill.label:SetPoint("LEFT", pill.disc, "RIGHT", 8, 0)
        pill.label:SetText(name)
        pill.width = 5 + BADGE + 8 + ceil(pill.label:GetStringWidth()) + 14
        total = total + pill.width
        back:SetAllPoints(pill)
        pill:SetScript("OnEnter", function(self) self.lit = true; PaintPill(self) end)
        pill:SetScript("OnLeave", function(self) self.lit = false; PaintPill(self) end)
        pill:SetScript("OnClick", function(self)
            if self.index > state.reached or self.index == state.step then return end
            W.Play("IG_CHARACTER_INFO_TAB")
            Go(self.index)
        end)
        ui.pills[i] = pill
    end
    local gap, x = (PAGE_W - total) / (#names - 1), PAD
    for _, pill in ipairs(ui.pills) do
        pill.x = floor(x + 0.5)
        pill:SetSize(pill.width, PILL_H)
        pill:SetPoint("LEFT", rail, "LEFT", pill.x, 0)
        x = x + pill.width + gap
    end

    -- The rail runs behind the pills from the first to the last, filled in the accent as far as the step you're on.
    local first, last = ui.pills[1], ui.pills[#names]
    local thick = ns.Pixels(rail, 2)
    local track = W.Fill(rail, C.trackOff, "ARTWORK")
    ui.track = track
    track:SetHeight(thick)
    track:SetPoint("LEFT", rail, "LEFT", first.x + first.width / 2, 0)
    track:SetPoint("RIGHT", rail, "LEFT", last.x + last.width / 2, 0)
    ui.fill = W.Fill(rail, C.accent, "ARTWORK", 1)
    ui.fill:SetHeight(thick)
    ui.fill:SetPoint("LEFT", track, "LEFT")
    ui.fill:Hide()
    local glider = CreateFrame("Frame", nil, rail)
    ui.glider = glider
    glider:SetFrameLevel(level + 2)
    glider:SetHeight(PILL_H)
    W.Box(glider, C.accentWash, C.accent, { radius = PILL_H / 2 })
end

local function BuildFoot()
    local foot = CreateFrame("Frame", nil, win)
    ui.foot = foot
    foot:SetHeight(FOOT_H)
    W.Inside(foot, win, "BOTTOMLEFT", "BOTTOMRIGHT")
    W.Fill(foot, C.titlebar, "BACKGROUND", 1):SetAllPoints()
    local rule = W.Fill(foot, C.border, "ARTWORK")
    rule:SetPoint("TOPLEFT")
    rule:SetPoint("TOPRIGHT")
    W.Line(rule)

    ui.next = W.Button(foot, "", "primary")
    ui.next:SetPoint("RIGHT", -PAD, 0)
    ui.next:SetScript("OnClick", function()
        if state.step >= STEPS then return Finish(true) end
        W.Play("IG_CHARACTER_INFO_TAB")
        Go(state.step + 1)
    end)
    ui.back = W.Button(foot, "")
    ui.back:SetPoint("RIGHT", ui.next, "LEFT", -8, 0)
    ui.back:SetScript("OnClick", function()
        if state.step >= STEPS then return Finish(false) end
        W.Play("IG_CHARACTER_INFO_TAB")
        Go(state.step - 1)
    end)

    local skip = CreateFrame("Button", nil, foot)
    ui.skip = skip
    skip.label = W.Text(skip, "GameFontNormalSmall", C.muted)
    skip.label:SetPoint("LEFT")
    skip.label:SetText("Skip Setup")
    skip:SetSize(ceil(skip.label:GetStringWidth()) + 4, 24)
    skip:SetPoint("LEFT", PAD, 0)
    skip.rule = W.Fill(skip, C.bright, "ARTWORK")
    skip.rule:SetPoint("TOPLEFT", skip.label, "BOTTOMLEFT", 0, -1)
    skip.rule:SetPoint("TOPRIGHT", skip.label, "BOTTOMRIGHT", 0, -1)
    W.Line(skip.rule)
    skip.rule:Hide()
    skip:SetScript("OnEnter", function(self) W.Paint(self.label, C.bright); self.rule:Show() end)
    skip:SetScript("OnLeave", function(self) W.Paint(self.label, C.muted); self.rule:Hide() end)
    skip:SetScript("OnClick", function() Welcome:Hide() end)

    ui.hint = W.Text(foot, "GameFontNormalSmall", C.muted, "CENTER")
    ui.hint:SetPoint("LEFT", skip, "RIGHT", 16, 0)
    ui.hint:SetPoint("RIGHT", ui.back, "LEFT", -16, 0)
    ui.hint:SetWordWrap(false)
end

local function Build()
    root = CreateFrame("Frame", NAME, UIParent)
    root:Hide()
    root:SetAllPoints(UIParent)
    root:SetFrameStrata("DIALOG")
    root:SetToplevel(true)
    -- The dimmer takes the clicks meant for what's under it. Escape closes the wizard.
    root:EnableMouse(true)
    tinsert(UISpecialFrames, NAME)
    W.Fill(root, C.veil):SetAllPoints()
    root:SetScript("OnHide", function(self)
        -- Hidden with the whole UI (Alt+Z, a cinematic), the wizard comes back by itself, where it was.
        if self:IsShown() then return end
        Close()
    end)
    -- A fight puts the wizard away, and its end brings it back where it was.
    root:SetScript("OnEvent", function(self, event)
        if event == "PLAYER_REGEN_DISABLED" then
            state.resume, state.combat = true, true
            -- Hidden with the whole UI already (Alt+Z, a cinematic), there's no OnHide to come: the wizard puts
            -- itself away here, so the fight's end still brings it back.
            local visible = self:IsVisible()
            self:Hide()
            if not visible then Close() end
        else
            self:UnregisterEvent("PLAYER_REGEN_ENABLED")
            state.combat = nil
            Welcome:Show(state.first)
        end
    end)

    win = CreateFrame("Frame", nil, root)
    win:SetSize(WIDTH, HEIGHT)
    win:SetPoint("CENTER")
    win:SetMovable(true)
    win:SetClampedToScreen(true)
    win:EnableMouse(true)
    -- So the wheel doesn't zoom the camera through the window.
    win:EnableMouseWheel(true)
    win:SetScript("OnMouseWheel", Nothing)
    W.Fill(win, C.window):SetAllPoints()
    W.Border(win, C.border)
    BuildHead()
    BuildRail()
    BuildFoot()
    local stage = CreateFrame("Frame", nil, win)
    ui.stage = stage
    stage:SetPoint("TOPLEFT", ui.rail, "BOTTOMLEFT")
    stage:SetPoint("BOTTOMRIGHT", ui.foot, "TOPRIGHT")
    -- A step sliding in or out is cut off at the stage's sides.
    stage:SetClipsChildren(true)
    W.Fill(stage, C.pane):SetAllPoints()
    local rule = W.Fill(stage, C.divider, "ARTWORK")
    rule:SetPoint("TOPLEFT")
    rule:SetPoint("TOPRIGHT")
    W.Line(rule)
    -- For tools that drive the wizard: its buttons.
    root.next, root.back = ui.next, ui.back

    -- These listeners stay for the session, so they look at whether the wizard is showing. While the scale slider is
    -- dragged the window keeps its scale: it takes the new one when the slider is let go.
    W.OnTheme(function()
        if root:IsShown() then Repaint() end
    end)
    W.OnMainScale(function()
        local look = pages[1]
        if root:IsShown() and not (look and look.slider.dragging) then Rescale() end
    end)
end

---------------------------------------------------------------------------
-- ns.Welcome
---------------------------------------------------------------------------
-- Opens the wizard: at its first step, or where it was when a fight or a look at a highlight put it away. first: this
-- is the account's first login, so the recommended set is the one picked to begin with; any other time the tweaks stay
-- as they are until a set is picked. Returns true once it shows.
function Welcome:Show(first)
    if not root then Build() end
    if root:IsShown() then
        root:Raise()
        return true
    end
    -- Coming back from a fight or a highlight keeps the plan as it was left: reading the tweaks again would take the
    -- record of what was on before the wizard started, which "Keep Current Setup" puts back.
    if not state.resume then
        state.step, state.reached, state.done = 1, 1, nil
        state.first = first == true
        for _, page in pairs(pages) do
            if page.Reset then page:Reset() end
        end
        local sets = Presets()
        ReadTweaks()
        Choose(sets[state.first and 1 or #sets])
    else
        Reconcile()
    end
    state.resume, state.combat = nil, nil
    root:Show()
    root:Raise()
    FitScale()
    win:ClearAllPoints()
    win:SetPoint("CENTER", root, "CENTER")
    PaintGlint()
    Go(state.step, true)
    FadeIn(root, OPEN, 0)
    Glint()
    root:RegisterEvent("PLAYER_REGEN_DISABLED")
    return true
end

function Welcome:Hide()
    if root and root:IsShown() then root:Hide() end
end

