-- Two walkthroughs in one window, with the same title bar, rail of steps, footer and motion.
-- The setup wizard opens once, the first time an account logs in with the addon, and again with /hst welcome. Four
-- steps: Look (theme, class accent, scale, money and click sounds, each applied as it's picked), Playstyle (a set of
-- tweaks to start from, adjusted tweak by tweak: a plan, carried out on the way to the next step), Highlights (a tour of
-- the big pieces that plays by itself) and Ready (what was chosen, and the commands worth knowing).
-- What's new opens once for an account that had the addon before this release (RELEASE), and again with
-- /hst whatsnew: what the release brings, a tour of its biggest pieces, where merged and removed tweaks went, and where
-- to go next. It shows and changes no settings.
-- Nothing of either exists until it first shows: loading this file only makes ns.Welcome with Show, ShowWhatsNew and
-- Hide. Closed, it runs nothing: its tweens are settled, its loops stopped and its events dropped.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST, W = ns.HST, ns.Widgets
local C = W.C
local floor, ceil, max, min, cos, pi = math.floor, math.ceil, math.max, math.min, math.cos, math.pi
local format = string.format

local Welcome = {}
ns.Welcome = Welcome
-- The release the What's New walkthrough is written for, as HST.whatsNewRelease. An account that has seen it has this
-- in HST.db.global.whatsNewSeen (Core.lua's HST:Introduce): a later patch of the same release doesn't show it again.
local RELEASE = "7.0"
HST.whatsNewRelease = RELEASE

-- The window, in its own units: a title bar, the rail of steps, the step itself and a footer.
local NAME = "HastesSuperTweaksWelcome"
local WIDTH, HEIGHT = 780, 540
local HEAD_H, RAIL_H, FOOT_H = 40, 52, 52
local PAD, PAD_TOP, PAD_BOTTOM, GAP = 24, 16, 12, 12
local PAGE_W = WIDTH - PAD * 2
local PAGE_H = HEIGHT - HEAD_H - RAIL_H - FOOT_H - PAD_TOP - PAD_BOTTOM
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

local root, win -- the dimmer over the screen and the window on it, made when the window first shows
local ui = {} -- the window's parts
-- The walkthroughs (filled in below their steps), the one showing or last shown, and its state and the pages of it
-- built so far. Each keeps its own, so either comes back where it was left.
local MODES = {}
local mode
local state, pages = { step = 1, reached = 1 }, {}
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

-- A card that is a button. Pointed at, its rim lights; chosen, it takes the accent (W.Chosen). card.Painted, when it
-- has one, paints what else the card shows.
local function PaintCard(card)
    local chosen, lit = card.chosen == true, card.lit == true
    card.box:SetRim(chosen and C.accent or lit and C.line or C.border)
    card.box:SetFill(chosen and C.chosenFill or lit and C.rowHover or C.card)
    card.picked:SetShown(chosen)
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

-- marked: the card shows a check while chosen (card.picked.mark, for the caller to place).
local function Card(parent, width, height, marked)
    local card = CreateFrame("Button", nil, parent)
    card:SetSize(width, height)
    card.box = W.Box(card, C.card, C.border)
    card.picked = W.Chosen(card, marked)
    card:SetScript("OnEnter", EnterCard)
    card:SetScript("OnLeave", LeaveCard)
    return card
end

-- A small tag in the accent, as "RECOMMENDED" on a preset.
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
            on = { "AutoQuests", "SellClutter", "AutoRepair", "LootWindow", "Tooltip", "XPTracker", "GearUpgrades",
                "BagTweaks", "MailHelper", "FlightTimer", "DeathRecap" } },
        { name = "Leveling Speedrun", note = "Quest and loot faster", icon = "Competitive", small = true,
            on = { "AutoQuests", "XPTracker", "QuestItemButton", "BagTweaks", "SpellRanks", "TrainAll",
                "LootWindow", "SellClutter", "AutoRepair", "CampfireHelper", "FlightTimer" } },
        { name = "Dungeon & Raid Pro", note = "Timers, alerts, combat", icon = "Expert", small = true,
            on = { "CombatText", "ReadyCheck", "InstanceTracker", "AuraReminders", "SwingTimer",
                "EnemyAlerter", "DeathRecap", "GearShift", "BarSnapshot", "GroupFinder" } },
        { name = "Auction House Mogul", note = "Trade, mail, bag tools", icon = "Cart",
            on = { "SuperAuctionHouse", "FarmTracker", "MailHelper", "SellClutter", "BagCleaner",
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
    CampfireHelper = true, CombatText = true, DruidMana = true, EnemyAlerter = true,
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
local Go, Finish, Open -- defined with the steps' navigation and the window, below
local StepAside, StepBack -- defined with the window, below

-- The auction house window, in front. Its command closes it when it's already up on saved prices.
local function OpenAuctionHouse()
    local frame = ns.SuperAuctionHouse.Window.frame
    if frame and frame:IsShown() then return frame:Raise() end
    SlashCmdList.HSTSUPERAH()
end

-- Gives the window the settings window's scale. Returns whether that changed it.
local function FitScale()
    local scale = W.MainScale()
    if scale == win.fitted then return false end
    win.fitted = scale
    win:SetScale(scale)
    ui.bar:SetHeight(ns.Pixels(ui.bar, 2))
    -- Each rail's track and its filled part are the same two pixels, measured at the window's new scale.
    for _, m in pairs(MODES) do
        local rail = m.rail
        if rail then
            local thick = ns.Pixels(rail.track, 2)
            rail.track:SetHeight(thick)
            rail.fill:SetHeight(thick)
        end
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
    local unit, fill = glider.unit, glider.fill
    glider.at, glider.wide = Lerp(glider.fromX, glider.toX, p), Lerp(glider.fromW, glider.toW, p)
    glider.filled = Lerp(glider.fromFill, glider.toFill, p)
    glider:SetPoint("LEFT", glider:GetParent(), "LEFT", Snap(glider.at, unit), 0)
    glider:SetWidth(Snap(glider.wide, unit))
    fill:SetWidth(max(unit, glider.filled))
    fill:SetShown(glider.filled >= unit)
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

-- The footer for the step shown: Skip until the last step, Back from the second on, and Continue (or what the
-- walkthrough says it does there, mode.Next). The last step ends the walkthrough either way. Beside the title, the
-- step's hint.
local function PaintFoot()
    local step = state.step
    local last = step >= #mode.steps
    ui.skip:SetShown(not last)
    ui.back:SetShown(step > 1)
    if last then
        SetLabel(ui.back, "Start Playing", 110)
        SetLabel(ui.next, "Open Settings", 120)
    else
        SetLabel(ui.back, "Back", 84)
        SetLabel(ui.next, mode.Next and mode.Next(step) or "Continue", 120)
    end
    Write(ui.hint, mode.steps[step].hint)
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
    local card = Card(parent, width, THEME_H, true)
    card.theme = theme
    local mini = ThemeMini(card, theme)
    mini:SetPoint("TOP", 0, -12)
    card.picked.mark:SetPoint("CENTER", mini, "TOPRIGHT", -7, -7)
    card.title = W.Text(card, "GameFontNormal", C.text)
    card.title:SetPoint("TOPLEFT", 14, -100)
    card.title:SetText(theme.name)
    local line = Line(card, "GameFontNormalSmall", C.muted, width - 28)
    line:SetPoint("TOPLEFT", 14, -117)
    line:SetText(note or "")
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
        for _, card in ipairs(self.cards) do
            card.chosen = card.theme == W.theme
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
        module = "SuperAuctionHouse", jump = "Open Auction House", open = OpenAuctionHouse,
        lines = { "The Desk: a morning brief of your market", "Post Scan and Cancel Scan for everything you sell",
            "A command palette for items, tabs and lists", "Prices on every item's tooltip" } })
    add({ name = "Combat & Dungeon Suite", note = "Clearer fights, faster runs", draw = DrawCombat, chips = { "/hst sct" },
        module = "CombatText",
        lines = { "Scrolling combat text and visual/audio Aura Alerts", "Ready checks with food, flasks and raid buffs",
            "Instance Tracker with boss splits and Death Recap", "Detailed Death Recap with spell icons and HP bars" } })
    add({ name = "Character & Alt Command", note = "Every alt's gold, runs and mail", draw = DrawAlts, chips = { "/hst alts" },
        module = "AltDashboard", jump = "Open Alt Dashboard",
        open = function() HST:GetModule("AltDashboard"):ToggleWindow(true) end,
        lines = { "Sortable Alt Dashboard: gold, rested, cooldowns, mail", "Instance Tracker: your runs and hourly lockout counter",
            "Group Finder that sorts and filters groups", "UI & Bar Snapshots: action bars, binds and Edit Mode backups" } })
    return list
end

-- Goes to what a highlight is about: with `open`, its window (while its tweak, when it has one, is on); else its
-- tweak's settings page, or with no tweak the settings window.
local function Visit(spot)
    local module = spot.module and HST:GetModule(spot.module)
    if spot.open and (not module or module:IsEnabled()) then return spot.open() end
    HST:OpenSettings(spot.module)
end

-- What a highlight's button says: spot.jump for where Visit goes, unless that's its tweak's settings.
local function JumpLabel(spot)
    local module = spot.module and HST:GetModule(spot.module)
    if module and not (spot.open and module:IsEnabled()) then return "Open Its Settings" end
    return spot.jump or "Open Settings"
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

-- A tour of highlights (spots: each with name, note, draw, lines, and optionally chips, module, open and jump; jump
-- false for no button), under a heading and a line about it.
local function Tour(host, heading, about, spots)
    local page = { shown = 1, auto = true, at = 0 }
    local title = W.Text(host, "GameFontNormalLarge", C.title)
    title:SetPoint("TOPLEFT", 2, -2)
    title:SetText(heading)
    local intro = Line(host, "GameFontHighlight", C.body, PAGE_W - 4)
    intro:SetPoint("TOPLEFT", 2, -25)
    intro:SetText(about)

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
    local lines, dots = {}, {}
    for i = 1, 4 do
        local y = -202 - (i - 1) * 20
        dots[i] = W.Dot(inner, 4, C.accent, nil, "ARTWORK")
        dots[i]:SetPoint("CENTER", inner, "TOPLEFT", 20, y - 6)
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
    -- Going to see a highlight leaves the walkthrough open where it is, stepped aside under what opens.
    jump:SetScript("OnClick", function()
        StepAside()
        Visit(spots[page.shown])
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
        for i = 1, 4 do
            local line = spot.lines[i]
            Write(lines[i], line or "")
            dots[i]:SetShown(line ~= nil)
        end
        local x = 16
        for i, chip in ipairs(chips) do
            local text = spot.chips and spot.chips[i]
            chip:SetShown(text ~= nil)
            if text then
                Write(chip.label, text)
                chip:SetWidth(ceil(chip.label:GetStringWidth()) + 18)
                chip:ClearAllPoints()
                chip:SetPoint("BOTTOMLEFT", x, 15)
                x = x + chip:GetWidth() + 6
            end
        end
        jump:SetShown(spot.jump ~= false)
        if spot.jump ~= false then SetLabel(jump, JumpLabel(spot), 130) end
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

local function BuildHighlights(host)
    return Tour(host, "What's inside", "A quick tour of the big pieces. It plays by itself: click a card to take over.",
        Spotlights())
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

-- The top of a last step: a check that pops in as the step arrives, with two rings spreading from it (page.rings,
-- page.badge), and beside it a title and a line under it. Returns them.
local function Finale(page, host)
    local level = host:GetFrameLevel()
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
    page.badge = badge
    badge:SetFrameLevel(level + 3)
    badge:SetPoint("CENTER", seat, "CENTER")
    badge:SetSize(56, 56)
    W.Box(badge, C.trackOn, nil, { radius = 12 })
    Icon(badge, "Check", 26, C.onAccent):SetPoint("CENTER")

    local title = W.Text(host, "GameFontNormalHuge", C.title)
    title:SetPoint("TOPLEFT", seat, "TOPRIGHT", 16, -8)
    local intro = Line(host, "GameFontHighlight", C.body, PAGE_W - 72)
    intro:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
    return title, intro
end

-- The check pops in and its rings spread.
local function Arrive(page)
    Tween(page.badge, "pop", 0.7, 1, 0.3, ApplyPop)
    for i, ring in ipairs(page.rings) do
        Tween(ring, "burst", -0.5 * (i - 1), 1, 0.7 + 0.25 * (i - 1), ApplyBurst)
    end
end

-- A row of figures under a step's title, one tile for each label; tile.figure holds the figure.
local function StatTiles(host, labels)
    local width = floor((PAGE_W - GAP * (#labels - 1)) / #labels)
    local stats = {}
    for i, label in ipairs(labels) do
        local tile = CreateFrame("Frame", nil, host)
        tile:SetSize(width, STAT_H)
        tile:SetPoint("TOPLEFT", (i - 1) * (width + GAP), -76)
        W.Box(tile, C.card, C.border)
        Heading(tile, label, 14, -12)
        tile.figure = Line(tile, "GameFontNormalLarge", C.bright, width - 28)
        tile.figure:SetPoint("TOPLEFT", 14, -31)
        stats[i] = tile
    end
    return stats, width
end

-- Commands ({ command, what it does }), as a section of the settings window from 148 down to the community row: two
-- to a band, every other band striped, a rule down the middle.
local function CommandSheet(host, list)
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
    for i, command in ipairs(list) do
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
end

-- Along a last step's foot: where to ask, suggest and report. The game can't open web pages, so a button puts its
-- address in a box, selected for copying, in place of the line beside the buttons.
local function Community(host)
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
            local b = W.ActionButton(community, link.name, nil, link.icon, 14)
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
end

local function BuildReady(host)
    local page = {}
    local title, intro = Finale(page, host)
    intro:SetText(HST.title .. " is set up and saved. Change any of it, any time, in settings.")
    local stats, width = StatTiles(host, { "THEME", "ACCENT", "ACTIVE TWEAKS", "PROFILE" })
    page.stats = stats
    -- The accent's own color beside its name.
    W.Dot(stats[2], 10, C.accent, nil, "ARTWORK"):SetPoint("CENTER", stats[2], "TOPLEFT", 19, -39)
    stats[2].figure:SetPoint("TOPLEFT", 31, -31)
    stats[2].figure:SetWidth(width - 45)
    CommandSheet(host, Commands())
    Community(host)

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

    -- Arriving here is finishing.
    function page:Enter()
        local first = not state.done
        state.done = true
        HST:RefreshSettings()
        Arrive(self)
        Stagger(stats)
        Tween(stats[3].figure, "count", 0, stats[3].on, 0.6, RollActive)
        if first then W.Play("IG_QUEST_LIST_COMPLETE") end
    end

    return page
end

-- What's new has a scope of its own: the file's main chunk can hold only 200 locals at once.
do
    ---------------------------------------------------------------------------
    -- What's new: the release in figures, tours of its biggest pieces, the tweaks it merged and removed, and where to go
    -- next
    ---------------------------------------------------------------------------
    -- The Desk: its four figures filling in, the month's profit rising day by day, and the market's tiles lighting up.
    local DESK_DAYS = { 12, 18, 9, 22, 16, 28, 20, 34, 26, 38 }
    local function DrawDesk(sketch)
        local window = Block(sketch, 24, 12, 412, 126, C.window, C.border, 6)
        local x = 14
        for tab, width in ipairs({ 26, 22, 20, 36, 26, 30 }) do
            Bar(window, x, 10, width, 3, tab == 1 and C.bright or C.muted)
            if tab == 1 then Bar(window, x, 17, width, 2, C.accent) end
            x = x + width + 14
        end
        local figures, shares = {}, { 0.8, 0.55, 0.95, 0.4 }
        for i = 1, 4 do
            local tile = Block(window, 12 + (i - 1) * 98, 26, 90, 30, C.card, C.border, 5)
            Bar(tile, 8, 8, 32, 2, C.muted)
            figures[i] = Bar(tile, 8, 17, 1, 5, i == 3 and C.accent or C.bright)
        end
        local chart = Block(window, 12, 62, 188, 56, C.card, C.border, 5)
        local days = {}
        for i = 1, #DESK_DAYS do
            local day = W.Fill(chart, i % 4 == 3 and C.warning or C.accent, "ARTWORK")
            day:SetWidth(10)
            day:SetHeight(1)
            day:SetPoint("BOTTOMLEFT", 10 + (i - 1) * 17, 8)
            days[i] = day
        end
        local map = Block(window, 208, 62, 192, 56, C.card, C.border, 5)
        local tiles, tints = {}, { C.accent, C.line, C.warning, C.trackOn, C.line, C.accent, C.muted, C.warning }
        for i = 1, 8 do
            tiles[i] = Bar(map, 8 + ((i - 1) % 4) * 45, 8 + floor((i - 1) / 4) * 21, 41, 17, tints[i])
        end

        function sketch:Play(t)
            for i = 1, 4 do figures[i]:SetWidth(max(1, 60 * shares[i] * W.Ease(t, 0.2 + i * 0.2, 1 + i * 0.2))) end
            for i = 1, #days do days[i]:SetHeight(max(1, DESK_DAYS[i] * W.Ease(t, 1 + i * 0.15, 1.6 + i * 0.15))) end
            for i = 1, 8 do tiles[i]:SetAlpha(0.3 + 0.7 * W.Ease(t, 3 + i * 0.2, 3.4 + i * 0.2)) end
        end
    end

    -- Batch Post Scan: the bags' items priced one by one, then posted a key press at a time, a check on each.
    local POST_NAMES = { 96, 74, 110, 82, 66 }
    local function DrawPostScan(sketch)
        local window = Block(sketch, 24, 12, 412, 126, C.window, C.border, 6)
        Bar(window, 14, 12, 84, 4, C.title)
        Bar(window, 14, 21, 120, 2, C.muted)
        local post = Block(window, 290, 8, 110, 20, C.primaryFill, nil, 5)
        Bar(post, 12, 9, 44, 2, C.onPrimary)
        -- The post key, on its keycap.
        Block(post, 72, 4, 30, 12, C.well, C.inputRim, 3)
        local prices, marks = {}, {}
        for row, width in ipairs(POST_NAMES) do
            local y = 34 + (row - 1) * 18
            if row % 2 == 1 then Bar(window, 6, y, 400, 18, C.rowOdd, "BORDER") end
            Bar(window, 14, y + 5, 8, 8, C.line)
            Bar(window, 30, y + 7, width, 3, C.text)
            prices[row] = Bar(window, 250, y + 7, 1, 3, C.accent)
            marks[row] = Icon(window, "Check", 10, C.accent)
            marks[row]:SetPoint("CENTER", window, "TOPLEFT", 386, -(y + 9))
        end
        local pick = Block(window, 6, 34, 400, 18, C.selected, nil, 4)

        function sketch:Play(t)
            for row = 1, #POST_NAMES do
                prices[row]:SetWidth(max(1, 44 * W.Ease(t, 0.1 + row * 0.25, 0.5 + row * 0.25)))
                marks[row]:SetAlpha(W.Ease(t, 2.6 + row * 0.8, 2.8 + row * 0.8))
            end
            local at = min(4, max(0, t - 2.2) / 0.8)
            local row = min(4, floor(at))
            pick:SetPoint("TOPLEFT", 6, -Snap(34 + min(4, row + W.Ease(at - row, 0.7, 1)) * 18, self.unit))
        end
    end

    -- The Upgrades tab: upgrades found one after another, each with its gain, and the budget filling as they're picked.
    local UPGRADE_NAMES, UPGRADE_GAINS = { 84, 104, 70, 92 }, { "+12%", "+8%", "+21%", "+5%" }
    local function DrawUpgrades(sketch)
        local window = Block(sketch, 24, 12, 412, 126, C.window, C.border, 6)
        Bar(window, 14, 12, 80, 4, C.title)
        Bar(window, 262, 13, 136, 4, C.trackOff)
        local spent = Bar(window, 262, 13, 1, 4, C.trackOn, "OVERLAY")
        local gains = {}
        for row, width in ipairs(UPGRADE_NAMES) do
            local y = 26 + (row - 1) * 24
            if row % 2 == 1 then Bar(window, 6, y, 400, 24, C.rowOdd, "BORDER") end
            Block(window, 12, y + 3, 18, 18, C.well, C.line, 4)
            Bar(window, 38, y + 7, width, 3, C.text)
            Bar(window, 38, y + 14, 44, 2, C.muted)
            local gain = W.Text(window, "GameFontNormalSmall", C.accent, "RIGHT")
            gain:SetPoint("RIGHT", window, "TOPLEFT", 300, -(y + 12))
            gain:SetText(UPGRADE_GAINS[row])
            gains[row] = gain
            Bar(window, 330, y + 11, 56, 3, C.muted)
        end

        function sketch:Play(t)
            for row = 1, #gains do gains[row]:SetAlpha(W.Ease(t, 0.4 + row * 0.6, 0.7 + row * 0.6)) end
            spent:SetWidth(max(1, 110 * W.Ease(t, 1, 3.4)))
        end
    end

    -- Death Recap: the death panel's button over the last hits, each with its icon and a health bar running down.
    local DEATH_NAMES, DEATH_HEALTH = { 58, 72, 50, 66, 80 }, { 0.9, 0.7, 0.52, 0.26, 0.04 }
    local function DrawDeath(sketch)
        local panel = Block(sketch, 24, 12, 412, 126, C.window, C.border, 6)
        Bar(panel, 14, 12, 64, 4, C.title)
        Bar(panel, 14, 21, 132, 2, C.muted)
        local release = Block(panel, 300, 8, 98, 20, C.primaryFill, nil, 5)
        Bar(release, 28, 9, 42, 2, C.onPrimary)
        local rows, bars = {}, {}
        for row, width in ipairs(DEATH_NAMES) do
            local last = row == #DEATH_NAMES
            local line = CreateFrame("Frame", nil, panel)
            line:SetPoint("TOPLEFT", 6, -(34 + (row - 1) * 18))
            line:SetSize(400, 18)
            if row % 2 == 1 then Bar(line, 0, 0, 400, 18, C.rowOdd, "BORDER") end
            Block(line, 6, 3, 12, 12, C.well, last and C.warning or C.line, 3)
            Bar(line, 26, 7, width, 3, last and C.bright or C.text)
            Bar(line, 150, 7, 28, 3, last and C.warning or C.muted)
            Bar(line, 210, 6, 176, 5, C.trackOff)
            bars[row] = Bar(line, 210, 6, 1, 5, row >= 4 and C.warning or C.trackOn, "OVERLAY")
            rows[row] = line
        end

        function sketch:Play(t)
            for row = 1, #rows do
                local p = W.Ease(t, 0.2 + row * 0.55, 0.6 + row * 0.55)
                rows[row]:SetAlpha(0.15 + 0.85 * p)
                bars[row]:SetWidth(max(1, 176 * DEATH_HEALTH[row] * p))
            end
        end
    end

    -- UI & Bar Snapshots: the saved snapshots, and the one picked filling an action bar in, button by button.
    local SNAPSHOT_NAMES = { 74, 56, 88, 62 }
    local function DrawSnapshots(sketch)
        local list = Block(sketch, 24, 12, 150, 126, C.window, C.border, 6)
        Bar(list, 12, 12, 62, 4, C.title)
        for row, width in ipairs(SNAPSHOT_NAMES) do
            local y = 28 + (row - 1) * 23
            Bar(list, 14, y + 7, width, 3, row == 1 and C.bright or C.text)
            Bar(list, 14, y + 14, 42, 2, C.muted)
        end
        Block(list, 6, 28, 138, 23, C.selected, nil, 4)
        local bars = Block(sketch, 186, 12, 250, 126, C.window, C.border, 6)
        Bar(bars, 12, 12, 84, 4, C.title)
        local icons, tints = {}, { C.accent, C.bright, C.warning, C.header }
        for i = 1, 24 do
            local x, y = 12 + ((i - 1) % 12) * 19, 28 + floor((i - 1) / 12) * 21
            Bar(bars, x, y, 17, 17, C.well)
            icons[i] = Bar(bars, x + 3, y + 3, 11, 11, tints[i % 4 + 1], "OVERLAY")
        end
        Bar(bars, 12, 82, 118, 3, C.text)
        Bar(bars, 12, 92, 90, 3, C.muted)
        Bar(bars, 12, 102, 104, 3, C.muted)
        local done = Icon(bars, "Check", 12, C.accent)
        done:SetPoint("BOTTOMRIGHT", -14, 14)

        function sketch:Play(t)
            for i = 1, #icons do icons[i]:SetAlpha(W.Ease(t, 0.6 + i * 0.12, 0.85 + i * 0.12)) end
            done:SetAlpha(W.Ease(t, 4, 4.4))
        end
    end

    -- Flight Timer: its card, the mount going along the route past each stop, the countdown to the landing, which lights
    -- up, and the button to get off under them.
    local FLIGHT_SECONDS, FLIGHT_STOPS, FLIGHT_W = 48, { 0.35, 0.7 }, 268
    local function PaintStop(stop, passed)
        if stop.passed == passed then return end
        stop.passed = passed
        W.Paint(stop.dot, passed and C.accent or C.line)
        W.Paint(stop.mark, passed and C.accent or C.line)
        W.Paint(stop.name, passed and C.line or C.text)
        stop.time:SetShown(not passed)
    end
    local function DrawFlight(sketch)
        local card = Block(sketch, 80, 12, FLIGHT_W + 32, 126, C.card, C.border, 6)
        local clock = W.Text(card, "GameFontNormal", C.bright)
        clock:SetPoint("TOPLEFT", 14, -10)
        Bar(card, FLIGHT_W - 34, 16, 52, 2, C.muted)
        Bar(card, 16, 42, FLIGHT_W, 4, C.trackOff)
        local flown = Bar(card, 16, 42, 1, 4, C.trackOn, "OVERLAY")
        W.Dot(card, 8, C.accent, nil, "OVERLAY", 1):SetPoint("CENTER", card, "TOPLEFT", 16, -44)
        local landing = W.Dot(card, 24, C.halo, nil, "ARTWORK", 1)
        landing:SetPoint("CENTER", card, "TOPLEFT", 16 + FLIGHT_W, -44)
        W.Dot(card, 8, C.header, nil, "OVERLAY", 1):SetPoint("CENTER", card, "TOPLEFT", 16 + FLIGHT_W, -44)
        local stops = {}
        for i, share in ipairs(FLIGHT_STOPS) do
            local y = 62 + (i - 1) * 16
            local stop = { mark = W.Dot(card, 8, C.line, nil, "OVERLAY", 1), dot = W.Dot(card, 5, C.line, nil, "ARTWORK"),
                name = Bar(card, 28, y, i == 1 and 84 or 66, 3, C.text), time = Bar(card, FLIGHT_W - 8, y, 24, 2, C.muted) }
            stop.mark:SetPoint("CENTER", card, "TOPLEFT", 16 + FLIGHT_W * share, -44)
            stop.dot:SetPoint("CENTER", card, "TOPLEFT", 18, -(y + 1))
            stops[i] = stop
        end
        local off = Block(card, 14, 96, FLIGHT_W + 4, 20, C.pane, C.btnRim, 5)
        Bar(off, FLIGHT_W / 2 - 38, 9, 80, 2, C.text)
        local flyer = W.Dot(card, 14, C.accent, nil, "OVERLAY", 3)

        function sketch:Play(t)
            local share = t / DWELL
            flyer:SetPoint("CENTER", card, "TOPLEFT", 16 + FLIGHT_W * share, -44)
            flown:SetWidth(max(1, FLIGHT_W * share))
            for i, at in ipairs(FLIGHT_STOPS) do PaintStop(stops[i], share >= at) end
            off:SetShown(share < FLIGHT_STOPS[#FLIGHT_STOPS])
            local seconds = ceil(FLIGHT_SECONDS * (1 - share))
            if clock.seconds ~= seconds then
                clock.seconds = seconds
                clock:SetText(format("0:%02d", seconds))
            end
            landing:SetAlpha(W.Window(t, DWELL * 0.75, DWELL, 0.3))
        end
    end

    -- Better Cursor: the world turning past while the pointer holds still, a ring filling around it with each cooldown.
    local CURSOR_TREES, CURSOR_GCD = { 18, 30, 12, 24, 36, 16 }, 1.5
    local function DrawCursor(sketch)
        Bar(sketch, 12, 112, SKETCH_W - 24, 1, C.line)
        local trees = {}
        for i, height in ipairs(CURSOR_TREES) do
            local tree = W.Fill(sketch, C.line, "ARTWORK")
            tree:SetSize(6, height)
            trees[i] = tree
        end
        local cx, cy = SKETCH_W / 2, 64
        local glow = sketch:CreateTexture(nil, "ARTWORK", nil, 1)
        glow:SetTexture(W.ART .. "CampfireGlow")
        glow:SetSize(70, 70)
        glow:SetPoint("CENTER", sketch, "TOPLEFT", cx, -cy)
        glow:SetAlpha(0.35)
        W.Paint(glow, C.accent)
        local ring = sketch:CreateTexture(nil, "ARTWORK", nil, 2)
        ring:SetTexture(W.ART .. "CampfireRing")
        ring:SetPoint("CENTER", sketch, "TOPLEFT", cx, -cy)
        W.Paint(ring, C.accent)
        local pointer = sketch:CreateTexture(nil, "OVERLAY")
        pointer:SetTexture(W.ART .. "CursorPointer")
        pointer:SetSize(22, 22)
        pointer:SetPoint("CENTER", sketch, "TOPLEFT", cx, -cy)
        W.Paint(pointer, C.bright)

        function sketch:Play(t)
            local span = SKETCH_W - 24
            for i, tree in ipairs(trees) do
                tree:SetPoint("BOTTOMLEFT", sketch, "TOPLEFT", 12 + (i * 71 - t * 40) % (span - 6), -112)
            end
            local p = (t % CURSOR_GCD) / CURSOR_GCD
            local size = 26 + 20 * p
            ring:SetSize(size, size)
            ring:SetAlpha(1 - p * 0.8)
        end
    end

    -- Sharing one tweak: Export on its page writes a line of text, and Import on another character's page takes it in.
    local SHARE_ROWS = { 54, 70, 46, 62 }
    local function DrawShare(sketch)
        local from = Block(sketch, 24, 12, 140, 126, C.window, C.border, 6)
        local to = Block(sketch, 296, 12, 140, 126, C.window, C.border, 6)
        local arrived = {}
        for side, page in ipairs({ from, to }) do
            Bar(page, 12, 12, 56, 4, C.title)
            local button = Block(page, 86, 8, 44, 14, C.field, C.inputRim, 4)
            Bar(button, 10, 6, 24, 2, C.text)
            for row, width in ipairs(SHARE_ROWS) do
                local y = 30 + (row - 1) * 22
                local line = CreateFrame("Frame", nil, page)
                line:SetPoint("TOPLEFT", 0, -y)
                line:SetSize(140, 22)
                if row % 2 == 1 then Bar(line, 4, 0, 132, 22, C.rowOdd, "BORDER") end
                Bar(line, 12, 10, width, 3, C.text)
                MiniSwitch(line, row ~= 3, C):SetPoint("RIGHT", -12, 0)
                if side == 2 then arrived[row] = line end
            end
        end
        local text = Block(sketch, 180, 62, 100, 24, C.field, C.inputRim, 5)
        local prefix = W.Text(text, "GameFontNormalSmall", C.header)
        prefix:SetPoint("LEFT", 7, 0)
        prefix:SetText("HST2M:")
        local typed = Bar(text, 52, 11, 1, 2, C.text)
        W.Chevron(sketch, 10, C.header):SetPoint("CENTER", sketch, "TOPLEFT", 172, -74)
        W.Chevron(sketch, 10, C.header):SetPoint("CENTER", sketch, "TOPLEFT", 288, -74)
        local done = Icon(to, "Check", 12, C.accent)
        done:SetPoint("BOTTOMRIGHT", -12, 10)

        function sketch:Play(t)
            typed:SetWidth(max(1, 38 * W.Ease(t, 0.6, 2.2)))
            for row = 1, #arrived do arrived[row]:SetAlpha(0.2 + 0.8 * W.Ease(t, 2.6 + row * 0.35, 2.9 + row * 0.35)) end
            done:SetAlpha(W.Ease(t, 4.4, 4.8))
        end
    end

    -- Edit Mode: a frame picked out on the grid, nudged a step at a time onto the screen's center, its X, Y under it.
    local NUDGES, NUDGE_EVERY = 6, 0.45
    local function DrawEditMode(sketch)
        for x = 30, SKETCH_W - 30, 40 do Bar(sketch, x, 10, 1, SKETCH_H - 20, C.divider) end
        for y = 15, SKETCH_H - 15, 30 do Bar(sketch, 10, y, SKETCH_W - 20, 1, C.divider) end
        local guide = Bar(sketch, SKETCH_W / 2, 4, 1, SKETCH_H - 8, C.accent, "OVERLAY")
        local box = CreateFrame("Frame", nil, sketch)
        box:SetSize(112, 34)
        W.Box(box, C.accentWash, C.accent, { radius = 4 })
        Bar(box, 10, 10, 60, 3, C.bright)
        Bar(box, 10, 19, 88, 5, C.trackOff)
        local readout = W.Text(sketch, "GameFontNormalSmall", C.bright)
        readout:SetPoint("BOTTOMLEFT", 14, 10)

        function sketch:Play(t)
            local step = min(NUDGES, floor(t / NUDGE_EVERY))
            if box.step ~= step then
                box.step = step
                box:SetPoint("CENTER", sketch, "TOPLEFT", Snap(SKETCH_W / 2 + (step - NUDGES) * 14, self.unit), -64)
                readout:SetText((step - NUDGES) * 10 .. ", 24")
            end
            guide:SetAlpha(W.Ease(t, NUDGES * NUDGE_EVERY, NUDGES * NUDGE_EVERY + 0.2))
        end
    end

    -- Quick Windows: a click on the minimap button, and its menu of windows with the pick moving down it.
    local LAUNCHER_ROWS = { 76, 104, 58, 88 }
    local function DrawLauncher(sketch)
        local map = Block(sketch, 58, 46, 60, 60, C.well, C.border, 30)
        Bar(map, 14, 26, 32, 1, C.line)
        Bar(map, 28, 12, 1, 36, C.line)
        local halo = W.Dot(sketch, 30, C.halo, nil, "ARTWORK")
        halo:SetPoint("CENTER", sketch, "TOPLEFT", 114, -50)
        local button = Block(sketch, 104, 40, 20, 20, C.pane, C.line, 10)
        Icon(button, "Logo", 12, C.logo):SetPoint("CENTER")
        local menu = CreateFrame("Frame", nil, sketch)
        menu:SetPoint("TOPLEFT", 150, -20)
        menu:SetSize(170, 116)
        W.Box(menu, C.window, C.btnRim, { radius = 5 })
        local heading = W.Text(menu, "GameFontNormalSmall", C.header)
        heading:SetPoint("TOPLEFT", 10, -8)
        heading:SetText("QUICK WINDOWS")
        for row, width in ipairs(LAUNCHER_ROWS) do Bar(menu, 12, 30 + (row - 1) * 16, width, 3, C.text) end
        Bar(menu, 8, 94, 154, 1, C.border)
        Bar(menu, 12, 104, 66, 3, C.muted)
        local pick = Block(menu, 4, 24, 162, 15, C.selected, nil, 3)

        function sketch:Play(t)
            halo:SetAlpha(W.Window(t, 0.3, 1.1, 0.3))
            menu:SetAlpha(W.Ease(t, 0.8, 1.2))
            local at = min(3, max(0, t - 1.8) / 1.1)
            local row = min(2, floor(at))
            pick:SetPoint("TOPLEFT", 4, -Snap(24 + min(3, row + W.Ease(at - row, 0.7, 1)) * 16, self.unit))
        end
    end

    -- The tours' highlights, with only what this client has.
    local function Present(list)
        local present = {}
        for _, spot in ipairs(list) do
            if not spot.module or Usable(spot.module) then present[#present + 1] = spot end
        end
        return present
    end

    local function AuctionSpots()
        return Present({
            { name = "The Desk", note = "Your market at a glance", draw = DrawDesk, chips = { SLASH_HSTSUPERAH1 },
                module = "SuperAuctionHouse", jump = "Open Auction House", open = OpenAuctionHouse,
                lines = { "A new first tab: your gold, auctions and mail", "Your profit over the last 30 days, charted",
                    "Deals and price moves on the items you track", "Post, Cancel and Market Scan a click away" } },
            { name = "Batch Post Scan", note = "Post your bags in one pass", draw = DrawPostScan,
                chips = { "/hst ahpost", "/hst ahcancel" },
                module = "SuperAuctionHouse", jump = "Open Auction House", open = OpenAuctionHouse,
                lines = { "Prices everything in your bags by your rules", "One key press posts each item in turn",
                    "Cancel Scan finds auctions to cancel and post again", "The Sell tab opens on it" } },
            { name = "Command Palette", note = "Jump anywhere by typing", draw = DrawAuction, chips = { PaletteKey() },
                module = "SuperAuctionHouse", jump = "Open Auction House", open = OpenAuctionHouse,
                lines = { "Type to go to a tab or start a scan", "Find a shopping list or a selling group's rules",
                    "Open any item with a saved price" } },
            { name = "Upgrades Tab", note = "Gear upgrades within a budget", draw = DrawUpgrades,
                chips = { "/hst upgrades" }, module = "SuperAuctionHouse",
                lines = { "An optional tab, off until you turn it on", "Finds cheap gear upgrades on the auction house",
                    "Scored with Gear Upgrades' stat weights", "Buy Next buys them one click at a time" } },
        })
    end

    -- A tweak's own window, opened.
    local function OpenWindow(key)
        return function() HST:GetModule(key):ToggleWindow(true) end
    end

    local function TweakSpots()
        return Present({
            { name = "Death Recap", note = "What killed you, and how", draw = DrawDeath, chips = { "/hst death" },
                module = "DeathRecap", jump = "Open Death Recap", open = OpenWindow("DeathRecap"),
                lines = { "The hits and heals before you died", "Top damage sources, with spell icons and health bars",
                    "Can replace the death dialog with a panel you move", "Your deaths are kept across /reload" } },
            { name = "Alt Dashboard", note = "Every character on one page", draw = DrawAlts, chips = { "/hst alts" },
                module = "AltDashboard", jump = "Open Alt Dashboard", open = OpenWindow("AltDashboard"),
                lines = { "Gold, rested XP and profession cooldowns", "Expiring mail and raid lockouts",
                    "Rested XP counts up while you're logged out", "Sorts by gold, level, rested XP, mail or name" } },
            { name = "UI & Bar Snapshots", note = "Save and load your bars", draw = DrawSnapshots, chips = { "/hst bars" },
                module = "BarSnapshot", jump = "Open Snapshots", open = OpenWindow("BarSnapshot"),
                lines = { "Save action bars, keybinds and macros by name", "Load them on another spec or character",
                    "Share a snapshot as text", "Backs up your Edit Mode layouts" } },
            { name = "Flight Timer", note = "Know when you'll land", draw = DrawFlight, chips = { "/hst flight" },
                module = "FlightTimer", jump = "Show a Sample", open = function() HST.commands.flight("") end,
                lines = { "Counts down to your landing, with every stop on the way", "Get off at the next stop with a click",
                    "Flashes the taskbar and plays a sound before you land" } },
            { name = "Better Cursor", note = "Never lose your pointer", draw = DrawCursor, chips = { "/hst cursor" },
                module = "BetterCursor",
                lines = { "Keeps a pointer on screen while you turn the camera", "A glow or ring around your cursor",
                    "Rings that fill with your global cooldown and casts" } },
        })
    end

    -- A page of the settings window, opened.
    local function SettingsPage(show)
        return function()
            HST:OpenSettings()
            HST.settingsPanel[show](HST.settingsPanel)
        end
    end

    local function SettingsSpots()
        return {
            { name = "Tidier Settings", note = "Fewer categories, compact rows", draw = DrawSettings,
                chips = { "/hst", "/hst welcome" }, jump = "Open Settings",
                lines = { "Eight categories in place of ten", "Compact setting rows fit more on each page",
                    "A setup wizard for your theme and playstyle" } },
            { name = "Share a Tweak", note = "One tweak's settings as text", draw = DrawShare, jump = "Open Profiles",
                open = SettingsPage("ShowProfiles"),
                lines = { "Export and Import on every tweak's page", "Share one tweak and leave the rest as they are",
                    "Profile strings can carry which tweaks are on" } },
            { name = "Edit Mode", note = "Place frames to the pixel", draw = DrawEditMode, chips = { "Arrow keys", "Shift" },
                jump = false,
                lines = { "Click one of this addon's frames to select it", "Nudge it with the arrow keys, 10 at a time with Shift",
                    "Snaps to the screen's center, with its X, Y shown" } },
            { name = "Quick Windows", note = "Right-click the minimap button", draw = DrawLauncher, jump = "Open Settings",
                open = SettingsPage("ShowGeneral"),
                lines = { "Right-click the minimap button for a menu", "Lists the windows of the tweaks you have on",
                    "Alt Dashboard, Group Finder, Instance Tracker and more" } },
        }
    end

    -- The tweaks new in this release (the tours show all but Game Menu, which the Changes step lists).
    local NEW_TWEAKS = { "DeathRecap", "AltDashboard", "BarSnapshot", "FlightTimer", "BetterCursor", "GameMenu" }

    -- Where the tweaks this release merged went, by the tweak that took them in, and how many it took. Their settings
    -- and whether they were on came along (HST:AdoptRetired).
    local MERGED = {
        { key = "AuraReminders", took = 2, text = "Was Aura Reminders. Aura Sounds and Windfury Sound are part of it now." },
        { key = "InstanceTracker", took = 1, text = "Dungeon Timer is part of it now, as a live boss timer with splits." },
        { key = "BattlegroundAlerts", took = 2, text = "Was Battleground Alerts. Better Battleground Countdown and Auto"
            .. " Release in Battlegrounds are part of it now." },
        { key = "LootWindow", took = 2, text = "Was Loot Window. Fast Loot and Movable Loot Rolls are part of it now." },
        { key = "SellClutter", took = 1,
            text = "Was Sell Clutter Automatically. Sell Junk Automatically is part of it now." },
        { key = "AutoQuests", took = 1, text = "Was Auto Accept & Turn In Quests. Skip NPC Chat is part of it now." },
        { key = "AutoAccept", took = 2, text = "Auto Accept Summons and Auto Accept Resurrection, as one tweak." },
        { key = "AutoDecline", took = 6, text = "The six Auto-Decline tweaks (duels, party invites, join requests, guild"
            .. " charters, shared quests and Battle.net friend requests), as one tweak." },
        { key = "MailHelper", took = 1, text = "Was Mail Expiry & Alt List. Mail Gold Guard is part of it now." },
        { key = "ChatFilter", took = 1, text = "Was Chat Spam Filter. Hide Warlock Pet Chatter is part of it now." },
        { key = "BagTweaks", took = 1, text = "Was Bag Tweaks. Auto-Equip Bags is part of it now." },
        { key = "GameSettings", took = 2, text = "Hide Ghost Effect and Quest Item Sparkle are switches in it now."
            .. " Its Edit Mode backups moved to UI & Bar Snapshots, which is on if you had them. Console settings are no"
            .. " longer backed up." },
        { key = "MuteCustomSounds", took = 1, text = "Mute Mount Sounds is part of it now." },
        { key = "XPTracker", took = 1, text = "Kills to Level is part of it now, and works with the bar off." },
        { name = "Minimap Button", took = 1, text = "No longer a tweak: show or hide it from the settings window's cog." },
    }

    -- The rest of the Changes step: { name, text }, under its heading.
    local ALSO_CHANGED = {
        { "Super Auction House", "Its tabs are Desk, Buy, Sell, Auctions, Craft and Ledger, with Upgrades when you turn it"
            .. " on. Prices show every coin: 19g 00s 00c." },
        { "Table columns", "In Super Auction House and Group Finder, drag the line between two column headers to size a"
            .. " column. Double-click it to put it back." },
        { "Categories", "Eight in place of ten: Accept & Decline joined Social, Mail & Invites, and Interface and Sound"
            .. " are one." },
    }
    local REMOVED = "Hide Issue Reporter, Faction Tracker, Auto-Invite Customers, Quest XP in Quest Log and Zone Levels"
        .. " on World Map."

    -- The cards on the welcome step, for the steps of the tour this client has.
    local NEWS_CARDS = {
        { step = "auction", icon = "Cart", title = "Super Auction House", note = "The Desk, Batch Post Scan, a palette" },
        { step = "tweaks", icon = "Expert", small = true, title = "New Tweaks", note = "Death Recap, Alt Dashboard and more" },
        { step = "settings", icon = "Cog", title = "Settings", note = "Sharing, Edit Mode and Quick Windows" },
        { step = "changes", icon = "Check", title = "Merged & Renamed", note = "Where your old tweaks went" },
    }

    -- Where a step is in the walkthrough showing, by its key.
    local function StepIndex(key)
        for i, step in ipairs(mode.steps) do
            if step.key == key then return i end
        end
    end

    local function GoToCard(card)
        W.Play("IG_CHARACTER_INFO_TAB")
        Go(card.index)
    end

    -- A card that goes somewhere: an icon on its badge, a title and a line under it, painted as the presets are.
    local function LinkCard(parent, width, height, spec)
        local card = Card(parent, width, height)
        local badge = CreateFrame("Frame", nil, card)
        badge:SetSize(34, 34)
        badge:SetPoint("LEFT", 12, 0)
        card.badge = W.Box(badge, C.well, C.border, { radius = 8 })
        card.icon = Icon(badge, spec.icon, 16, C.header, spec.small)
        card.icon:SetPoint("CENTER")
        local top = floor((height - 34) / 2)
        card.title = Line(card, "GameFontNormal", C.text, width - 58 - 30)
        card.title:SetPoint("TOPLEFT", 58, -top)
        card.title:SetText(spec.title)
        local note = Line(card, "GameFontNormalSmall", C.muted, width - 58 - 30)
        note:SetPoint("TOPLEFT", 58, -top - 18)
        note:SetText(spec.note)
        W.Chevron(card, 10, C.header):SetPoint("RIGHT", -14, 0)
        card.Painted = PaintPreset
        PaintCard(card)
        return card
    end

    local function BuildNewsWelcome(host)
        local page = { cards = {} }
        local emblem = CreateFrame("Frame", nil, host)
        emblem:SetFrameLevel(host:GetFrameLevel() + 2)
        emblem:SetPoint("TOPLEFT")
        emblem:SetSize(56, 56)
        W.Box(emblem, C.well, C.tagRim, { radius = 12 })
        W.PixelIcon(emblem, W.ART .. "Logo", 32, C.logo):SetPoint("CENTER")
        local title = W.Text(host, "GameFontNormalHuge", C.title)
        title:SetPoint("TOPLEFT", emblem, "TOPRIGHT", 16, -8)
        title:SetText("What's new in " .. RELEASE)
        local intro = Line(host, "GameFontHighlight", C.body, PAGE_W - 72)
        intro:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)

        local fresh, took = 0, 0
        for _, key in ipairs(NEW_TWEAKS) do
            if Usable(key) then fresh = fresh + 1 end
        end
        for _, merged in ipairs(MERGED) do took = took + merged.took end
        intro:SetText("A rebuilt auction house, " .. fresh .. " new tweaks and fewer, fuller ones.")
        local stats = StatTiles(host, { "NEW TWEAKS", "MERGED INTO OTHERS", "ACTIVE TWEAKS", "YOUR SETTINGS" })
        page.stats = stats
        Write(stats[1].figure, fresh)
        Write(stats[2].figure, took)
        Write(stats[4].figure, "Kept")

        Heading(host, "IN THIS TOUR", 2, -152)
        local width = floor((PAGE_W - GAP) / 2)
        for _, spec in ipairs(NEWS_CARDS) do
            local index = StepIndex(spec.step)
            if index then
                local n = #page.cards
                local card = LinkCard(host, width, PRESET_H, spec)
                card.index = index
                card:SetPoint("TOPLEFT", (n % 2) * (width + GAP), -170 - floor(n / 2) * (PRESET_H + 8))
                card:SetScript("OnClick", GoToCard)
                page.cards[n + 1] = card
            end
        end

        function page:Refresh()
            local on, total = HST:CountEnabled()
            Write(stats[3].figure, on .. " of " .. total)
        end

        function page:Enter()
            Stagger(self.stats)
            Stagger(self.cards)
        end

        return page
    end

    local function BuildNewsTour(host, step) return Tour(host, step.heading, step.about, step.spots) end

    -- One line of the Changes step: a name and what changed, wrapped. With a tweak, it opens that tweak's settings.
    local function EnterChange(row)
        row.hover:Show()
        W.ShowTooltip(row, row.name:GetText(), "Click to open its settings.", "ANCHOR_TOP")
    end

    local function LeaveChange(row)
        row.hover:Hide()
        W.HideTooltip(row)
    end

    local function OpenChange(row)
        W.Play("IG_MAINMENU_OPTION")
        StepAside()
        HST:OpenSettings(row.key)
    end

    local function BuildNewsChanges(host)
        local page = {}
        local title = W.Text(host, "GameFontNormalLarge", C.title)
        title:SetPoint("TOPLEFT", 2, -2)
        title:SetText("Merged, renamed and removed")
        local intro = Line(host, "GameFontHighlight", C.body, PAGE_W - 4)
        intro:SetPoint("TOPLEFT", 2, -25)
        intro:SetText("Tweaks that shared a job are one now, as you had them. If one was off, only the part that joined it runs.")

        local box = CreateFrame("Frame", nil, host)
        box:SetPoint("TOPLEFT", 0, -48)
        box:SetPoint("BOTTOMRIGHT")
        W.Box(box, C.card, C.border)
        local list = W.ScrollArea(box)
        page.list = list
        list:SetPoint("TOPLEFT", 12, -10)
        list:SetPoint("BOTTOMRIGHT", -20, 10)
        local sheet, width = list.child, PAGE_W - 32
        local y, odd = 0, false

        local function section(text)
            local heading = W.Text(sheet, "GameFontNormalSmall", C.header)
            heading:SetPoint("TOPLEFT", 4, -(y + 8))
            heading:SetText(text)
            y, odd = y + 26, false
        end
        local function row(name, text, key)
            local line = CreateFrame("Button", nil, sheet)
            line:SetPoint("TOPLEFT", 0, -y)
            line:SetWidth(width)
            odd = not odd
            if odd then W.Fill(line, C.rowOdd, "BACKGROUND"):SetAllPoints() end
            line.name = Line(line, "GameFontHighlight", C.bright, 176)
            line.name:SetPoint("TOPLEFT", 12, -7)
            line.name:SetText(name)
            local what = W.Text(line, "GameFontHighlight", C.body)
            what:SetPoint("TOPLEFT", 196, -7)
            what:SetWidth(width - 208)
            what:SetText(text)
            local tall = max(26, ceil(what:GetStringHeight()) + 13)
            line:SetHeight(tall)
            y = y + tall
            if key then
                line.key = key
                line.hover = W.Fill(line, C.rowHover, "BACKGROUND", 1)
                line.hover:SetAllPoints()
                line.hover:Hide()
                line:SetScript("OnEnter", EnterChange)
                line:SetScript("OnLeave", LeaveChange)
                line:SetScript("OnClick", OpenChange)
            end
        end

        section("MERGED INTO OTHER TWEAKS")
        for _, merged in ipairs(MERGED) do
            local module = merged.key and Usable(merged.key)
            if module then
                row(module.info.name, merged.text, merged.key)
            elseif not merged.key then
                row(merged.name, merged.text)
            end
        end
        local menu = Usable("GameMenu")
        if menu then
            section("ALSO NEW")
            row(menu.info.name, "Drag the Escape menu anywhere on screen and scale it.", "GameMenu")
        end
        section("ALSO CHANGED")
        for _, change in ipairs(ALSO_CHANGED) do row(change[1], change[2]) end
        section("REMOVED")
        row("Gone in " .. RELEASE, REMOVED)
        list:SetContentHeight(y + 4)

        function page:Refresh() end

        function page:Reset() list:ScrollTo(0) end

        return page
    end

    -- The commands worth knowing after the tour, the ones this client has.
    local function NewsCommands()
        local list = { { "/hst whatsnew", "Replay this tour" }, { "/hst welcome", "Replay the setup wizard" } }
        local function add(module, command, what)
            if #list < 5 and Usable(module) then list[#list + 1] = { command, what } end
        end
        add("DeathRecap", "/hst death", "Death Recap")
        add("AltDashboard", "/hst alts", "Alt Dashboard")
        add("BarSnapshot", "/hst bars", "UI & Bar Snapshots")
        list[#list + 1] = { "/hst <tweak>", "A tweak's settings: /hst auras" }
        return list
    end

    local function OpenNotes()
        StepAside()
        HST:OpenSettings()
        HST.settingsPanel:ShowNotes()
    end

    local function OpenSetup()
        Welcome:Hide()
        HST:ShowWelcome()
    end

    local NEWS_NEXT = {
        { icon = "Logo", title = "Patch Notes", note = "Every change in " .. RELEASE .. ", one by one", run = OpenNotes },
        { icon = "Cog", title = "Setup Wizard", note = "Pick a theme and a set of tweaks", run = OpenSetup },
    }

    local function RunCard(card)
        W.Play("IG_MAINMENU_OPTION")
        card.run()
    end

    local function BuildNewsDone(host)
        local page = { cards = {} }
        local title, intro = Finale(page, host)
        title:SetText("You're up to date")
        intro:SetText("All of it is in settings, and every change is in the patch notes.")
        local width = floor((PAGE_W - GAP) / 2)
        for i, spec in ipairs(NEWS_NEXT) do
            local card = LinkCard(host, width, STAT_H, spec)
            card.run = spec.run
            card:SetPoint("TOPLEFT", (i - 1) * (width + GAP), -76)
            card:SetScript("OnClick", RunCard)
            page.cards[i] = card
        end
        CommandSheet(host, NewsCommands())
        Community(host)

        function page:Refresh() end

        function page:Enter()
            local first = not state.done
            state.done = true
            Arrive(self)
            Stagger(self.cards)
            if first then W.Play("IG_QUEST_LIST_COMPLETE") end
        end

        return page
    end

    ---------------------------------------------------------------------------
    -- The walkthroughs. Each: its state and pages, its Skip label, Steps() (made when it first shows: each step's key,
    -- name on the rail, hint beside the title and build(host, step)), and what it does when it starts afresh (Start),
    -- comes back (Resume), labels Continue (Next), moves (Moving) and is closed before its end (Closed).
    ---------------------------------------------------------------------------
    MODES.setup = {
        state = state, pages = pages, skip = "Skip Setup",
        Steps = function()
            return {
                { name = "Look", build = BuildLook,
                    hint = "Picks here apply at once. All of it can be changed later in settings." },
                { name = "Playstyle", build = BuildPlaystyle, hint = "Nothing changes until you continue." },
                { name = "Highlights", build = BuildHighlights, hint = "Every tweak has a page of its own in settings." },
                { name = "Ready", build = BuildReady, hint = "Replay this walkthrough any time with /hst welcome." },
            }
        end,
        -- At a first login the recommended set is picked to begin with; any other time, keeping things as they are.
        Start = function(first)
            state.first = first == true
            local sets = Presets()
            ReadTweaks()
            Choose(sets[state.first and 1 or #sets])
        end,
        -- Coming back from a fight or a highlight keeps the plan as it was left: reading the tweaks again would take the
        -- record of what was on before the wizard started, which "Keep Current Setup" puts back.
        Resume = function() Reconcile() end,
        -- Continue says so when it carries out a plan that changes something.
        Next = function(step)
            if step ~= 2 then return "Continue" end
            local on, off = Changes()
            return on + off > 0 and "Apply & Continue" or "Continue"
        end,
        -- On the way past the Playstyle step, its plan is carried out.
        Moving = function(index)
            if index > 2 and state.step <= 2 and state.shown then ApplyPlan() end
        end,
        Closed = function()
            if state.first then HST:Print("Setup closed. Replay it any time with /hst welcome; /hst opens settings.") end
        end,
    }

    MODES.news = {
        state = { step = 1, reached = 1 }, pages = {}, skip = "Skip Tour",
        Steps = function()
            local steps = { { key = "welcome", name = "Welcome", build = BuildNewsWelcome,
                hint = "What changed in " .. RELEASE .. "." } }
            local function tour(key, name, hint, heading, about, spots)
                if #spots == 0 then return end
                steps[#steps + 1] = { key = key, name = name, hint = hint, heading = heading, about = about, spots = spots,
                    build = BuildNewsTour }
            end
            tour("auction", "Auction House", "Opens at the auction house, or anywhere with /ah.",
                "Super Auction House, rebuilt",
                "A Desk to start from, scans that post and cancel in bulk, and a palette to find anything.", AuctionSpots())
            tour("tweaks", "New Tweaks", "New tweaks start off, unless they took over something you had on.", "New tweaks",
                "Each has a page in settings to turn it on. The tour plays by itself: click a card to take over.", TweakSpots())
            tour("settings", "Settings", "Every tweak's page has its own Export and Import.", "Settings and sharing",
                "Find, share and place things faster. The tour plays by itself: click a card to take over.",
                SettingsSpots())
            steps[#steps + 1] = { key = "changes", name = "Changes", build = BuildNewsChanges,
                hint = "Click a tweak to open its settings." }
            steps[#steps + 1] = { key = "done", name = "Done", build = BuildNewsDone,
                hint = "Replay this tour any time with /hst whatsnew." }
            return steps
        end,
        Start = function(auto) state.auto = auto == true end,
        Closed = function()
            if state.auto then HST:Print("What's new closed. Replay it any time with /hst whatsnew.") end
        end,
    }
end

---------------------------------------------------------------------------
-- Moving between the steps
---------------------------------------------------------------------------
-- A step's page, built the first time it's asked for: its parts go on a host frame the size of a page.
local function Page(index)
    local page = pages[index]
    if not page then
        local host = CreateFrame("Frame", nil, ui.stage)
        host:SetSize(PAGE_W, PAGE_H)
        host:SetPoint("TOPLEFT", PAD, -PAD_TOP)
        host:Hide()
        local step = mode.steps[index]
        page = step.build(host, step)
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
    index = max(1, min(#mode.steps, index))
    W.CancelTween(ui.stage, "swap", true)
    if index == state.shown then return end
    if mode.Moving then mode.Moving(index) end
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

-- Ends the walkthrough from its last step, into the settings window or back to the game.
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

-- Opening something from the wizard (settings, a tweak's window) leaves it open but steps it aside: no dimmer, clicks
-- go through around it, and it sits under what opened. A click on it brings it back in front. Escape is for what opened
-- meanwhile: the game closes every window in UISpecialFrames at once, so the wizard isn't among them until it's back.
function StepAside()
    if ui.aside then return end
    ui.aside = true
    ui.veil:Hide()
    root:EnableMouse(false)
    root:SetFrameStrata("LOW")
    ui.catcher:Show()
    for i = #UISpecialFrames, 1, -1 do
        if UISpecialFrames[i] == NAME then table.remove(UISpecialFrames, i) end
    end
end

function StepBack()
    if not ui.aside then return end
    ui.aside = nil
    ui.veil:Show()
    root:EnableMouse(true)
    root:SetFrameStrata("DIALOG")
    ui.catcher:Hide()
    tinsert(UISpecialFrames, NAME)
    root:Raise()
end

-- The wizard was put away: what moved comes to rest and what listened stops. Put away by a fight, it waits for the
-- fight's end to come back.
local function Close()
    StepBack()
    Settle()
    local page = pages[state.shown]
    if page and page.Leave then page:Leave() end
    for _, built in pairs(pages) do built.host:Hide() end
    state.shown = nil
    root:UnregisterEvent("PLAYER_REGEN_DISABLED")
    if state.combat then root:RegisterEvent("PLAYER_REGEN_ENABLED") end
    if mode.Closed and not state.done and not state.resume then mode.Closed() end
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
    local close = W.HeadClose(head)
    close:SetPoint("RIGHT", -7, 0)
    -- Beside the title, what the step shown is about (PaintFoot writes it).
    ui.hint = W.Text(head, "GameFontNormalSmall", C.muted)
    ui.hint:SetPoint("LEFT", title, "RIGHT", 12, -1)
    ui.hint:SetPoint("RIGHT", close, "LEFT", -12, -1)
    ui.hint:SetWordWrap(false)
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

-- A walkthrough's rail of steps, made the first time it shows: its pills, the track behind them and the accent pill.
local function BuildRail(m)
    local rail = CreateFrame("Frame", nil, ui.rails)
    rail:SetAllPoints()
    local level = rail:GetFrameLevel()
    -- Each step's pill is two frames, with the accent pill gliding between them: over a pill's box, under its text.
    local steps = m.steps
    local total = 0
    local pills = {}
    for i, step in ipairs(steps) do
        local name = step.name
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
        pills[i] = pill
    end
    local gap, x = (PAGE_W - total) / (#steps - 1), PAD
    for _, pill in ipairs(pills) do
        pill.x = floor(x + 0.5)
        pill:SetSize(pill.width, PILL_H)
        pill:SetPoint("LEFT", rail, "LEFT", pill.x, 0)
        x = x + pill.width + gap
    end

    -- The rail runs behind the pills from the first to the last, filled in the accent as far as the step you're on.
    local first, last = pills[1], pills[#steps]
    local thick = ns.Pixels(rail, 2)
    local track = W.Fill(rail, C.trackOff, "ARTWORK")
    track:SetHeight(thick)
    track:SetPoint("LEFT", rail, "LEFT", first.x + first.width / 2, 0)
    track:SetPoint("RIGHT", rail, "LEFT", last.x + last.width / 2, 0)
    local fill = W.Fill(rail, C.accent, "ARTWORK", 1)
    fill:SetHeight(thick)
    fill:SetPoint("LEFT", track, "LEFT")
    fill:Hide()
    local glider = CreateFrame("Frame", nil, rail)
    glider.fill = fill
    glider:SetFrameLevel(level + 2)
    glider:SetHeight(PILL_H)
    W.Box(glider, C.accentWash, C.accent, { radius = PILL_H / 2 })
    return { frame = rail, pills = pills, track = track, fill = fill, glider = glider }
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
        if state.step >= #mode.steps then return Finish(true) end
        W.Play("IG_CHARACTER_INFO_TAB")
        Go(state.step + 1)
    end)
    ui.back = W.Button(foot, "")
    ui.back:SetPoint("RIGHT", ui.next, "LEFT", -8, 0)
    ui.back:SetScript("OnClick", function()
        if state.step >= #mode.steps then return Finish(false) end
        W.Play("IG_CHARACTER_INFO_TAB")
        Go(state.step - 1)
    end)

    local skip = CreateFrame("Button", nil, foot)
    ui.skip = skip
    skip.label = W.Text(skip, "GameFontNormalSmall", C.muted)
    skip.label:SetPoint("LEFT")
    skip:SetPoint("LEFT", PAD, 0)
    skip.rule = W.Fill(skip, C.bright, "ARTWORK")
    skip.rule:SetPoint("TOPLEFT", skip.label, "BOTTOMLEFT", 0, -1)
    skip.rule:SetPoint("TOPRIGHT", skip.label, "BOTTOMRIGHT", 0, -1)
    W.Line(skip.rule)
    skip.rule:Hide()
    skip:SetScript("OnEnter", function(self) W.Paint(self.label, C.bright); self.rule:Show() end)
    skip:SetScript("OnLeave", function(self) W.Paint(self.label, C.muted); self.rule:Hide() end)
    skip:SetScript("OnClick", function() Welcome:Hide() end)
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
    ui.veil = W.Fill(root, C.veil)
    ui.veil:SetAllPoints()
    root:SetScript("OnHide", function(self)
        -- Hidden with the whole UI (Alt+Z, a cinematic), the wizard comes back by itself, where it was.
        if self:IsShown() then return end
        Close()
    end)
    -- A fight puts the wizard away, and its end brings it back where it was.
    root:SetScript("OnEvent", function(self, event)
        if event == "PLAYER_REGEN_DISABLED" then
            state.resume, state.combat, state.aside = true, true, ui.aside
            -- Hidden with the whole UI already (Alt+Z, a cinematic), there's no OnHide to come: the wizard puts
            -- itself away here, so the fight's end still brings it back.
            local visible = self:IsVisible()
            self:Hide()
            if not visible then Close() end
        else
            self:UnregisterEvent("PLAYER_REGEN_ENABLED")
            local aside = state.aside
            state.combat = nil
            -- Stepped aside before the fight, it comes back there, not over what you had open.
            if Open(mode) and aside then StepAside() end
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
    -- Where the rail of the walkthrough showing goes (BuildRail).
    ui.rails = CreateFrame("Frame", nil, win)
    ui.rails:SetPoint("TOPLEFT", ui.head, "BOTTOMLEFT")
    ui.rails:SetPoint("TOPRIGHT", ui.head, "BOTTOMRIGHT")
    ui.rails:SetHeight(RAIL_H)
    BuildFoot()
    -- Stepped aside, the window takes a click anywhere on it to come back in front (StepAside).
    local catcher = CreateFrame("Button", nil, win)
    ui.catcher = catcher
    catcher:SetAllPoints()
    catcher:SetFrameLevel(win:GetFrameLevel() + 50)
    catcher:SetScript("OnClick", StepBack)
    catcher:Hide()
    local stage = CreateFrame("Frame", nil, win)
    ui.stage = stage
    stage:SetPoint("TOPLEFT", ui.rails, "BOTTOMLEFT")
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
        local look = MODES.setup.pages[1]
        if root:IsShown() and not (look and look.slider.dragging) then Rescale() end
    end)
end

-- Makes a walkthrough the one the window shows: its state, its pages, its rail (made the first time) and its Skip.
local function Use(m)
    mode, state, pages = m, m.state, m.pages
    if not m.steps then m.steps = m.Steps() end
    if not m.rail then m.rail = BuildRail(m) end
    for _, other in pairs(MODES) do
        if other.rail then other.rail.frame:SetShown(other == m) end
    end
    local rail = m.rail
    ui.pills, ui.glider = rail.pills, rail.glider
    local skip = ui.skip
    skip.label:SetText(m.skip)
    skip:SetSize(ceil(skip.label:GetStringWidth()) + 4, 24)
end

-- Opens a walkthrough: at its first step, or where it was when a fight or a look at a highlight put it away. The other
-- one, showing, closes first. flag goes to the walkthrough's Start. Returns true once it shows.
function Open(m, flag)
    if not root then Build() end
    StepBack()
    if root:IsShown() then
        if m == mode then
            root:Raise()
            return true
        end
        -- Hidden with the whole UI (Alt+Z), there's no OnHide to come.
        local visible = root:IsVisible()
        root:Hide()
        if not visible then Close() end
    end
    Use(m)
    if not state.resume then
        state.step, state.reached, state.done = 1, 1, nil
        for _, page in pairs(pages) do
            if page.Reset then page:Reset() end
        end
        m.Start(flag)
    elseif m.Resume then
        m.Resume()
    end
    state.resume, state.combat, state.aside = nil, nil, nil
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

-- The setup wizard. first: this is the account's first login, so the recommended set is the one picked to begin with;
-- any other time the tweaks stay as they are until a set is picked.
function Welcome:Show(first) return Open(MODES.setup, first) end

-- What's new in RELEASE. auto: it opened by itself, at the first login since the update.
function Welcome:ShowWhatsNew(auto) return Open(MODES.news, auto) end

function Welcome:Hide()
    if root and root:IsShown() then root:Hide() end
end

