-- The window, which stands on its own: it can open anywhere on saved prices. At an auction house the game's frame has
-- to stay shown (hiding it closes the auction house), so while this window is up the game's panes are hidden one by
-- one, and the rest of that frame is invisible and takes no clicks. The frame's display mode stays the game's own: a
-- right-click on an item in your bags reads it, and with a value written by an addon there the game blocks using the
-- item. A tab's parts are built the first time it's picked.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local Win = {}
S.Window = Win

-- What the window is doing: "closed"; "saved", open away from an auction house on saved prices; at an auction house,
-- "liveOurs" with this window up and the game's out of sight, or "liveGame" with the game's window up. Open, Close,
-- ToggleSaved, ShowGame and ShowOurs move between them.
Win.mode = "closed"
function Win.IsLive() return Win.mode == "liveOurs" or Win.mode == "liveGame" end

local HST = ns.HST
local W = ns.Widgets
local N = S.Net
local K = S.Kit
local P

local TAB_ORDER = { "desk", "shopping", "upgrades", "selling", "auctions", "crafting", "history" }
local TAB_NAMES = { desk = "Desk", shopping = "Buy", upgrades = "Upgrades", selling = "Sell", auctions = "Auctions",
    crafting = "Craft", history = "Ledger" }
local HEAD = 40
local FOOT = 32
-- Subtle vertical dividers separating tab groups: Desk | Buy Sell Auctions Craft | Ledger Market
local TAB_DIVIDER_BEFORE = { shopping = true, history = true }
local LayoutHeader, SyncPaletteKey
local BAR_SPEED = 5
local BAR_HOLD = 0.6
-- Tabs that need an auction house.
local LIVE_ONLY = { selling = true }
local SAVED_STATUS = "Saved prices from your last scan."

local function Modules()
    return { desk = S.Desk, shopping = S.Shopping, upgrades = S.Upgrades, selling = S.Selling, auctions = S.Auctions,
        crafting = S.CraftTab, history = S.History }
end

-- Whether a tab is on the bar: the Upgrades tab only with its setting on, and not hidden at the level cap.
local function TabOn(key) return key ~= "upgrades" or S.Upgrades.Shown() end

-- A tab's module, by the tab's key.
function Win.Module(key) return Modules()[key] end

-- Hides the panes of every display mode the game's frame has. Not through the game's SetDisplayMode, which run from
-- here would write the display mode.
local panesHidden = false
local function HideGamePanes()
    local game, modes = AuctionHouseFrame, AuctionHouseFrameDisplayMode
    if not (game and modes) then return end
    for _, panes in pairs(modes) do
        for i = 1, #panes do
            local pane = game[panes[i]]
            if pane and pane:IsShown() then
                pane:Hide()
                panesHidden = true
            end
        end
    end
end

-- Shows the panes of the display mode the game is in, which it takes to be showing: it doesn't show them itself when
-- it opens in the mode it was left in.
local function ShowGamePanes()
    panesHidden = false
    local game = AuctionHouseFrame
    local panes = game and game.displayMode
    if type(panes) ~= "table" then return end
    for i = 1, #panes do
        local pane = game[panes[i]]
        if pane and not pane:IsShown() then pane:Show() end
    end
end

-- The keys the bar along the bottom names while nothing is going on, as they are set ("Ctrl+K for commands, Space for
-- the next step, Esc to go back"); a key that's cleared is left out. Built again after the settings change (Win.Apply).
local idleHint
local function IdleHint()
    if idleHint then return idleHint end
    local p = S.db.profile
    local palette, post = K.KeyName(p.keyPalette), K.KeyName(p.keyPost)
    idleHint = (palette and (palette .. " for commands, ") or "") .. (post and (post .. " for the next step, ") or "")
        .. "Esc to go back"
    return idleHint
end

-- Sets the bar along the bottom. Text is what's going on right now; empty shows the keys.
function Win.Status(text)
    if not Win.status then return end
    local empty = not text or text == ""
    Win.statusIdle = empty
    Win.status:SetText(empty and IdleHint() or text)
    if P then W.Paint(Win.status, empty and P.muted or P.text) end
end

local function UpdateMoney()
    if Win.moneyText then
        S.Anim.RollMoney(Win.moneyText, GetMoney())
        if LayoutHeader then LayoutHeader() end
    end
end

---------------------------------------------------------------------------
-- The bar along the bottom that fills as a scan runs. It only has a frame handler while it's showing.
---------------------------------------------------------------------------
local function MoveScanBar(track, elapsed)
    local now = track.now + (track.goal - track.now) * math.min(1, elapsed * BAR_SPEED)
    if track.goal - now < 0.002 then now = track.goal end
    track.now = now
    local width = math.max(1, math.floor((track:GetWidth() or 1) * now))
    if width ~= track.width then
        track.width = width
        track.bar:SetWidth(width)
    end
    if track.finishing and now >= 1 then
        track.hold = track.hold - elapsed
        if track.hold <= 0 then track:Hide() end
    end
end

local function BuildScanBar(foot)
    local track = CreateFrame("Frame", nil, foot)
    track:SetPoint("BOTTOMLEFT")
    track:SetPoint("BOTTOMRIGHT")
    track:SetHeight(3)
    W.Fill(track, P.wash, "BACKGROUND"):SetAllPoints()
    track.bar = W.Fill(track, P.accent, "ARTWORK")
    track.bar:SetPoint("TOPLEFT")
    track.bar:SetPoint("BOTTOMLEFT")
    track.bar:SetWidth(1)
    track:SetScript("OnUpdate", MoveScanBar)
    track:SetScript("OnHide", function(self) self.finishing = false end)
    track:Hide()
    Win.scanBar = track
end

local function SetScanBar(fraction)
    local track = Win.scanBar
    if not track:IsShown() or track.finishing then
        track.now, track.goal, track.finishing, track.width = 0, 0, false, 1
        track.bar:SetWidth(1)
        track:Show()
    end
    track.goal = math.max(track.goal, fraction)
end

-- Another scan has taken over from the one the bar was following (a late snapshot replacing the stand-in or a
-- quick scan): it starts again from nothing rather than holding the old scan's progress.
function Win.ResetScanBar()
    local track = Win.scanBar
    if not track then return end
    track.now, track.goal, track.finishing, track.width = 0, 0, false, 1
    if track.bar then track.bar:SetWidth(1) end
end

-- A scan finished: the bar fills, stays a moment and goes.
function Win.FinishScanBar()
    local track = Win.scanBar
    if not track:IsShown() then return end
    track.goal, track.finishing, track.hold = 1, true, BAR_HOLD
end

-- The Scan button's auto-scan switch.
local AUTO_SCAN = {
    tipTitle = "Auto-scan",
    get = function() return S.db.profile.autoScan end,
    set = function(on)
        S.db.profile.autoScan = on
        HST:RefreshSettings()
    end,
    disabled = function() return S.Compat.TSMFirst() end,
    tip = function(on, off)
        if off then return "TSM mode is on: prices come from TSM, and the auction house isn't scanned when it opens." end
        return (on and "On" or "Off") .. ": scans when you open the auction house, if the last scan is over "
            .. S.db.profile.autoScanMinutes .. " minutes old. Click to turn it " .. (on and "off." or "on.")
    end,
}

function Win.UpdateScanLine()
    if not Win.scanLine then return end
    local last = S.Prices.LastScan()
    local running = S.Scan.IsRunning()
    Win.scanButton:SetText(running and "Stop" or "Scan")
    if running then
        SetScanBar(S.Scan.Fraction())
    elseif not Win.scanBar.finishing then
        Win.scanBar:Hide()
    end
    if running then
        Win.scanLine:SetText(S.Scan.ProgressText())
    elseif Win.waiting then
        Win.scanLine:SetText("Waiting for the auction house")
    elseif last and last > 0 then
        local minutes = math.floor((time() - last) / 60)
        if minutes < 1 then
            Win.scanLine:SetText("Scanned just now")
        elseif minutes < 60 then
            Win.scanLine:SetText("Scanned " .. minutes .. K.Plural(minutes, " minute ago", " minutes ago"))
        else
            local hours = math.floor(minutes / 60)
            if hours < 48 then
                Win.scanLine:SetText("Scanned " .. hours .. K.Plural(hours, " hour ago", " hours ago"))
            else
                Win.scanLine:SetText("Scanned " .. math.floor(hours / 24) .. " days ago")
            end
        end
    else
        Win.scanLine:SetText(S.Compat.TSMFirst() and "Prices from TSM" or "Not scanned yet")
    end
end

-- The game is slow to answer what you asked for: the bar along the bottom says so until it does.
function Win.Waiting(on)
    on = on and true or false
    if Win.waiting == on then return end
    Win.waiting = on
    Win.UpdateScanLine()
end

local function SyncTabBar(animate)
    local bar = Win.tabBar
    if not bar then return end
    local active = Win.current and Win.tabs and Win.tabs[Win.current]
    if not active then
        bar:Hide()
        return
    end
    local head = bar:GetParent()
    local hLeft, bLeft, bWidth = head:GetLeft(), active:GetLeft(), active:GetWidth()
    if not (hLeft and bLeft and bWidth and bWidth > 0) then
        -- Fallback before first layout pass: show per-tab static mark until OnShow settles.
        bar:Hide()
        for _, b in pairs(Win.tabs) do b.mark:SetShown(b == active) end
        return
    end
    for _, b in pairs(Win.tabs) do b.mark:Hide() end
    local tx, tw = (bLeft - hLeft) + 6, math.max(12, bWidth - 12)
    local wasShown = bar:IsShown()
    bar:Show()
    W.Glide(bar, "BOTTOMLEFT", tx, 0, tw, animate and wasShown, 0.18)
end

local function PaintTab(b)
    local on = Win.current == b.key
    local off = Win.mode == "saved" and LIVE_ONLY[b.key]
    W.Paint(b.label, off and P.disabled or on and P.bright or b.lit and P.text or P.muted)
    if not (Win.tabBar and Win.tabBar:IsShown()) then b.mark:SetShown(on) end
end

-- A count beside a tab's name ("3" auctions undercut); nil or "" takes it away. Kept for a window not built yet.
local badges = {}
function Win.SetBadge(key, text)
    if text == "" then text = nil end
    if text ~= nil then text = tostring(text) end
    badges[key] = text
    local b = Win.tabs and Win.tabs[key]
    if not b or b.badgeText == text then return end
    b.badgeText = text
    if text and not b.badge then
        b.badge = W.Badge(b)
        b.badge:SetPoint("LEFT", b.label, "RIGHT", 5, 0)
    end
    if b.badge then b.badge:SetText(text) end
    local extra = text and (b.badge:GetWidth() + 5) or 0
    b.label:ClearAllPoints()
    b.label:SetPoint("CENTER", -extra / 2, 0)
    b:SetWidth(b.plainWidth + extra)
    if LayoutHeader then LayoutHeader() end
    -- A wider or narrower tab moves every tab after it, so the shared underline would sit under the old spot.
    SyncTabBar(false)
end

-- Lines the tabs that are on up after the logo; one that's off is hidden and takes no room.
local function PlaceTabs()
    local previous, first = Win.logo, true
    for _, key in ipairs(TAB_ORDER) do
        local sep = Win.tabSeps[key]
        if sep then
            sep:ClearAllPoints()
            sep:SetPoint("LEFT", previous, "RIGHT", 7, 0)
            previous = sep
        end
        local b = Win.tabs[key]
        b:ClearAllPoints()
        if TabOn(key) then
            b:SetPoint("LEFT", previous, "RIGHT", first and 10 or (sep and 7 or 2), 0)
            b:Show()
            previous, first = b, false
        else
            b:Hide()
        end
    end
end

-- The Upgrades setting changed: its tab comes or goes, and the window leaves it when it goes.
local function SyncTabs()
    if not Win.tabs then return end
    PlaceTabs()
    if Win.current and not TabOn(Win.current) and Win.frame:IsShown() then Win.Select("desk") end
    SyncTabBar(false)
    if LayoutHeader then LayoutHeader() end
end

local function BuildTabs(head)
    Win.tabs, Win.tabSeps = {}, {}
    Win.logo = head.logo
    for _, key in ipairs(TAB_ORDER) do
        if TAB_DIVIDER_BEFORE[key] then
            local sep = K.Hairline(head, true)
            sep:SetHeight(14)
            Win.tabSeps[key] = sep
        end
        local b = CreateFrame("Button", nil, head)
        b.key = key
        b:SetHeight(HEAD)
        b.label = K.Text(b, "body", P.muted, "CENTER")
        b.label:SetPoint("CENTER")
        b.label:SetText(TAB_NAMES[key])
        b.plainWidth = math.floor((b.label.GetUnboundedStringWidth and b.label:GetUnboundedStringWidth() or b.label:GetStringWidth() or 32) + 20)
        b:SetWidth(b.plainWidth)
        b.mark = W.Fill(b, P.accent, "OVERLAY")
        b.mark:SetPoint("BOTTOMLEFT", 6, 0)
        b.mark:SetPoint("BOTTOMRIGHT", -6, 0)
        b.mark:SetHeight(2)
        b.mark:Hide()
        b:SetScript("OnClick", function() Win.Select(key) end)
        b:SetScript("OnEnter", function(self) self.lit = true; PaintTab(self) end)
        b:SetScript("OnLeave", function(self) self.lit = false; PaintTab(self) end)
        Win.tabs[key] = b
        if badges[key] then Win.SetBadge(key, badges[key]) end
    end
    PlaceTabs()
    local bar = W.Fill(head, P.accent, "OVERLAY", 2)
    bar:SetHeight(2)
    bar:Hide()
    Win.tabBar = bar
end

-- What this window hid of the game's frame, to show again.
local hiddenParts = {}

-- Takes the game's frame out of sight and out of the way of clicks. Its panes go first, so only the rest (tabs, border,
-- money, title, close button) is remembered.
-- Its own textures go too, not only its children: another addon can fade a game window in as it opens and write its
-- alpha every frame until the fade ends, which would undo the alpha set here and leave the bare frame showing behind
-- this window.
local function HideGameFrame()
    local game = AuctionHouseFrame
    HideGamePanes()
    game:SetAlpha(0)
    game:EnableMouse(false)
    for _, child in ipairs({ game:GetChildren() }) do
        if child ~= Win.back and child:IsShown() then
            child:Hide()
            hiddenParts[child] = true
        end
    end
    for _, region in ipairs({ game:GetRegions() }) do
        if region:IsShown() then
            region:Hide()
            hiddenParts[region] = true
        end
    end
end

local function ShowGameFrame()
    local game = AuctionHouseFrame
    if not game then return end
    for child in pairs(hiddenParts) do child:Show() end
    wipe(hiddenParts)
    game:SetAlpha(1)
    game:EnableMouse(true)
end

-- The game's window back as it was, on the panes of the display mode the game is in.
local function RestoreGame()
    ShowGameFrame()
    ShowGamePanes()
end

-- liveOurs to liveGame.
local function ShowGame()
    if Win.mode ~= "liveOurs" then return end
    Win.mode = "liveGame"
    Win.frame:Hide()
    RestoreGame()
    Win.back:Show()
end

-- True while the window shows on its way to Win.Select, which shows the tab: the window's OnShow leaves it to that.
-- Selecting(fn, ...) runs fn so; an error still shows, and doesn't leave it true.
local selecting = false
local function Selecting(fn, ...)
    selecting = true
    local ok, err = pcall(fn, ...)
    selecting = false
    if not ok then error(err, 0) end
end
local function TakeOver()
    Win.frame:Show()
    Win.back:Hide()
    HideGameFrame()
end

-- liveGame to liveOurs.
local function ShowOurs()
    if Win.mode ~= "liveGame" then return end
    Win.mode = "liveOurs"
    TakeOver()
end

-- What changes between the live window and saved prices. Only away from an auction house does Escape have to close it
-- by name.
local chromeSaved
local SyncOptionsMenu

local function PaintChrome()
    local offline = Win.mode == "saved"
    if chromeSaved == offline then return end
    chromeSaved = offline
    S.Shopping.ModeChanged()
    Win.scanButton:SetDisabled(offline)
    if Win.liveDot then W.Paint(Win.liveDot, offline and P.warning or K.GAIN) end
    for i = #UISpecialFrames, 1, -1 do
        if UISpecialFrames[i] == Win.frame:GetName() then table.remove(UISpecialFrames, i) end
    end
    if offline then table.insert(UISpecialFrames, Win.frame:GetName()) end
    for _, b in pairs(Win.tabs) do PaintTab(b) end
    if SyncOptionsMenu then SyncOptionsMenu() end
    if LayoutHeader then LayoutHeader() end
end

-- Where the window goes until it's dragged (W.Movable keeps where it's left): over the game's frame, or mid-screen
-- away from an auction house.
local function Home(f)
    if Win.mode == "saved" or not AuctionHouseFrame then
        f:SetPoint("CENTER", UIParent, "CENTER")
    else
        f:SetPoint("TOPLEFT", AuctionHouseFrame, "TOPLEFT", 0, 0)
    end
end
local function Profile() return S.db.profile end
-- Set by Build (W.Movable).
local Place

local function EffectiveScale()
    return ns.OwnWindowScale(S.db.profile) or math.max(0.7, math.min(1.3, W.MainScale()))
end

local function FitToScreen()
    local p = S.db.profile
    local f = Win.frame
    local s = EffectiveScale()
    f:SetScale(s)
    local width = math.min(p.width, (UIParent:GetWidth() or p.width) / s - 30)
    local height = math.min(p.height, (UIParent:GetHeight() or p.height) / s - 60)
    f:SetSize(math.max(900, width), math.max(570, height))
    Place()
    if SyncOptionsMenu then SyncOptionsMenu() end
end

-- The window's options (W.WindowOptions, as every window has): the game's auction house, scale and lock.
local function BuildOptions(f, head, rightAnchor)
    local function Changed()
        FitToScreen()
        HST:RefreshSettings()
    end
    local b = W.WindowOptions(f, head, rightAnchor, {
        tip = "Edit the Desk, scale, lock position, or open the game's window.",
        actions = {
            { text = "Edit Desk", onClick = function()
                Win.Select("desk")
                S.DeskEdit.Start()
            end, shown = function() return not S.DeskEdit.On() end },
            { text = "Open the game's window", onClick = function() ShowGame() end,
                shown = function() return Win.mode == "liveOurs" end },
        },
        scale = {
            min = 0.7, max = 1.3,
            get = EffectiveScale,
            isCustom = function() return S.db.profile.scaleOverride == true end,
            set = function(s)
                S.db.profile.scale = s
                S.db.profile.scaleOverride = true
                Changed()
            end,
            reset = function()
                S.db.profile.scaleOverride = false
                Changed()
            end,
        },
        switches = {
            { text = "Lock position", get = function() return S.db.profile.locked == true end,
                set = function(on)
                    S.db.profile.locked = on
                    HST:RefreshSettings()
                end },
        },
        resetPosition = function() Win.ResetPosition() end,
    })
    K.BackLayer(b.menu, function() b.menu:Hide() end)
    SyncOptionsMenu = function() b:Sync() end
    return b
end

function Win.ResetPosition()
    local p = S.db.profile
    p.posX, p.posY = nil, nil
    if Win.frame then Place() end
end

---------------------------------------------------------------------------
-- The corner that sizes the window. Dragged, the width and height settings follow it.
---------------------------------------------------------------------------
local MIN_W, MIN_H, MAX_W, MAX_H = 900, 570, 1600, 1100

local function Sized(width, height)
    local p = S.db.profile
    p.width, p.height = width, height
    Win.Apply()
    HST:RefreshSettings()
end

---------------------------------------------------------------------------
-- Keys while the window is up: the tab keys, the search key, and Escape while something is open on top of a tab
-- (K.BackLayer). Bindings can't change in combat: they go as a fight starts and come back after it.
---------------------------------------------------------------------------
local keyOwner

local function StepTab(by)
    local at = 1
    for i, key in ipairs(TAB_ORDER) do if key == Win.current then at = i end end
    for _ = 1, #TAB_ORDER do
        at = (at - 1 + by) % #TAB_ORDER + 1
        local key = TAB_ORDER[at]
        if TabOn(key) and not (Win.mode == "saved" and LIVE_ONLY[key]) then return Win.Select(key) end
    end
end

-- Every key this window and its tabs set, let go of at once.
function Win.ReleaseKeys()
    if InCombatLockdown() then return end
    if keyOwner then ClearOverrideBindings(keyOwner) end
    for _, module in pairs(Modules()) do
        if module and module.UnbindKeys then module.UnbindKeys() end
    end
end

function Win.BindKeys()
    if not keyOwner or InCombatLockdown() then return end
    ClearOverrideBindings(keyOwner)
    if not Win.frame:IsVisible() then return end
    local p = S.db.profile
    if p.keyNextTab ~= "" then SetOverrideBinding(keyOwner, true, p.keyNextTab, "CLICK HSTSuperAHNextTab:LeftButton") end
    if p.keyPrevTab ~= "" then SetOverrideBinding(keyOwner, true, p.keyPrevTab, "CLICK HSTSuperAHPrevTab:LeftButton") end
    if p.keyFind ~= "" then SetOverrideBinding(keyOwner, true, p.keyFind, "CLICK HSTSuperAHFind:LeftButton") end
    if p.keyPalette and p.keyPalette ~= "" then
        SetOverrideBinding(keyOwner, true, p.keyPalette, "CLICK HSTSuperAHPalette:LeftButton")
    end
    -- Buy Next has its key only while the Shopping tab has something for it to buy.
    if p.keyBuy ~= "" and Win.current == "shopping" and S.Shopping.WantsBuyKey() then
        SetOverrideBinding(keyOwner, true, p.keyBuy, "CLICK HSTSuperAHBuy:LeftButton")
    end
    if K.BackTop() then SetOverrideBinding(keyOwner, true, "ESCAPE", "CLICK HSTSuperAHBack:LeftButton") end
end

local function BuildKeys(f)
    keyOwner = CreateFrame("Frame", nil, f)
    keyOwner:SetScript("OnEvent", function(self, event)
        if event == "PLAYER_REGEN_DISABLED" then ClearOverrideBindings(self) else Win.BindKeys() end
    end)
    local function button(name, onClick)
        local b = CreateFrame("Button", name, f)
        b:SetScript("OnClick", onClick)
    end
    button("HSTSuperAHNextTab", function() StepTab(1) end)
    button("HSTSuperAHPrevTab", function() StepTab(-1) end)
    button("HSTSuperAHFind", function()
        local module = Win.current and S.Window.Module(Win.current)
        if module and module.Find then module.Find() end
    end)
    button("HSTSuperAHBack", function() K.Back() end)
    button("HSTSuperAHBuy", function() S.Shopping.BuyNext() end)
    button("HSTSuperAHPalette", function() if S.Palette then S.Palette.Toggle() end end)
end

-- Parts outside the tabs hear of settings changing and of the auction house closing: Win.OnApply(fn), Win.OnClose(fn).
local onApply, onClose, onSelect = {}, {}, {}
function Win.OnApply(fn) onApply[#onApply + 1] = fn end
function Win.OnClose(fn) onClose[#onClose + 1] = fn end
-- fn(key) runs after a tab has been picked.
function Win.OnSelect(fn) onSelect[#onSelect + 1] = fn end

local function Build()
    P = K.Palette()
    local f = CreateFrame("Frame", "HSTSuperAuctionHouse", UIParent)
    Win.frame = f
    f:Hide()
    -- Over the game's panels, under its popups and menus.
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function() end)
    W.Fill(f, P.window):SetAllPoints()
    W.Border(f, P.border)

    local head, close, cog = W.WindowHead(f, nil, { cog = "SuperAuctionHouse", colors = P })
    Place = W.Movable(f, head, { profile = Profile, home = Home })
    BuildTabs(head)

    -- The command palette's button between the tabs and the money: as wide as the room there allows, down to its
    -- icon, or gone (LayoutHeader).
    local palBtn = CreateFrame("Button", nil, head)
    palBtn:SetHeight(K.CONTROL_H)
    palBtn:SetWidth(180)
    palBtn.box = K.Box(palBtn, P.well, P.inputRim, { radius = 5 })
    local palIcon = W.PixelIcon(palBtn, W.ART .. "Search", 13, P.muted)
    palIcon:SetPoint("LEFT", 10, 0)
    local palSearch = K.Text(palBtn, "note", P.muted, "LEFT")
    palSearch:SetPoint("LEFT", palIcon, "RIGHT", 7, 0)
    palSearch:SetText("Search or run a command")
    local palKey = K.Keycap(palBtn, 18)
    palKey:SetPoint("RIGHT", -6, 0)
    palBtn:SetScript("OnEnter", function(self)
        self.box:SetRim(P.accent)
        W.Paint(palIcon, P.bright)
        W.Paint(palSearch, P.text)
        local key = K.KeyName(S.db.profile.keyPalette)
        W.ShowTooltip(self, key and ("Command palette (" .. key .. ")") or "Command palette",
            "Search any item, tab, list, group, or command.", "ANCHOR_BOTTOM")
    end)
    palBtn:SetScript("OnLeave", function(self)
        self.box:SetRim(P.inputRim)
        W.Paint(palIcon, P.muted)
        W.Paint(palSearch, P.muted)
        W.HideTooltip(self)
    end)
    palBtn:SetScript("OnClick", function() if S.Palette then S.Palette.Toggle() end end)
    Win.paletteBtn = palBtn
    -- The palette's key as it's set; none shows while it's cleared.
    local paletteKey
    SyncPaletteKey = function()
        paletteKey = K.KeyName(S.db.profile.keyPalette)
        palKey:SetKey(paletteKey)
        palKey:SetShown(paletteKey ~= nil and palSearch:IsShown())
    end

    -- At an auction house, closing the window closes the auction house. In combat an addon can't hide one of the game's
    -- panels: it ends the visit instead, and the game hides its own frame.
    close:SetScript("OnClick", function()
        if Win.mode == "saved" then
            f:Hide()
        elseif InCombatLockdown() then
            C_AuctionHouse.CloseAuctionHouse()
        else
            HideUIPanel(AuctionHouseFrame)
        end
    end)

    local optsBtn = BuildOptions(f, head, cog)
    Win.optionsMenu = optsBtn.menu

    local rightSep = K.Hairline(head, true)
    rightSep:SetHeight(14)
    rightSep:SetPoint("RIGHT", optsBtn, "LEFT", -6, 0)

    W.OnMainScale(function()
        if Win.frame and not S.db.profile.scaleOverride then FitToScreen() end
    end)

    Win.moneyText = K.Text(head, "body", P.bright, "RIGHT")
    Win.moneyText:SetPoint("RIGHT", rightSep, "LEFT", -10, 0)
    Win.liveDot = W.Dot(head, 6, K.GAIN)
    Win.liveDot:SetPoint("RIGHT", Win.moneyText, "LEFT", -7, 0)

    -- The title bar in three parts: the tabs, the palette's button in the room between the last tab and the money,
    -- and the money and buttons at the right. The button takes the size the room allows, so nothing overlaps.
    local lastPalMode, lastPalW
    LayoutHeader = function()
        if not (Win.paletteBtn and Win.tabs and Win.liveDot) then return end
        local lastTab = Win.tabs[TAB_ORDER[#TAB_ORDER]]
        local leftX = lastTab and lastTab.GetRight and lastTab:GetRight()
        local rightX = Win.liveDot.GetLeft and Win.liveDot:GetLeft()
        local gap
        if leftX and rightX and rightX > 0 and leftX > 0 then
            gap = rightX - leftX - 24
        else
            local hw = head:GetWidth() or 0
            if hw <= 1 then hw = S.db.profile.width or 1080 end
            local usedL = 420
            local usedR = 132 + math.max(56, math.floor((Win.moneyText:GetStringWidth() or 64) + 20))
            gap = hw - usedL - usedR - 24
        end
        local mode, pw
        if gap >= 196 then
            mode, pw = "full", math.min(244, math.floor(gap))
        elseif gap >= 132 then
            mode, pw = "short", math.floor(gap)
        elseif gap >= 34 then
            mode, pw = "icon", 28
        else
            mode, pw = "hide", 0
        end
        if mode == lastPalMode and pw == lastPalW then return end
        lastPalMode, lastPalW = mode, pw
        palBtn:ClearAllPoints()
        if mode == "full" or mode == "short" then
            local full = mode == "full"
            palBtn:SetWidth(pw)
            palBtn:SetPoint("RIGHT", Win.liveDot, "LEFT", -12, 0)
            palIcon:ClearAllPoints()
            palIcon:SetPoint("LEFT", 10, 0)
            palSearch:SetText(full and "Search or run a command" or "Search...")
            palSearch:Show()
            palKey:SetShown(paletteKey ~= nil)
            palBtn:Show()
        elseif mode == "icon" then
            palBtn:SetWidth(28)
            palBtn:SetPoint("RIGHT", Win.liveDot, "LEFT", -12, 0)
            palIcon:ClearAllPoints()
            palIcon:SetPoint("CENTER")
            palSearch:Hide()
            palKey:Hide()
            palBtn:Show()
        else
            palBtn:Hide()
        end
    end
    head:SetScript("OnSizeChanged", LayoutHeader)
    SyncPaletteKey()

    local foot = CreateFrame("Frame", nil, f)
    W.Inside(foot, f, "BOTTOMLEFT", "BOTTOMRIGHT")
    foot:SetHeight(FOOT)
    Win.foot = foot -- K.Toast's note sits in it
    W.Movable(f, foot)
    K.Surface(foot, P.chrome, "BACKGROUND", 1)
    local footRule = K.Hairline(foot)
    footRule:SetPoint("TOPLEFT")
    footRule:SetPoint("TOPRIGHT")
    Win.scanButton = K.Button(foot, "Scan")
    Win.scanButton:SetHeight(22)
    K.ButtonAuto(Win.scanButton, AUTO_SCAN)
    Win.scanButton:Fit(58)
    Win.scanButton:SetPoint("RIGHT", -22, 0)
    Win.scanButton:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    Win.scanButton.tipTitle = "Market Scan"
    Win.scanButton.tipText = "Left-click to run or stop a full scan. Right-click for a quick scan or to export prices."
    Win.scanButton:SetScript("OnClick", function(self, button)
        if button == "RightButton" then
            K.Menu(self, function(root)
                root:CreateButton(S.Scan.IsRunning() and "Stop scan" or "Full market scan", function()
                    if S.Scan.IsRunning() then S.Scan.Stop() else S.Scan.Start() end
                end)
                if Win.IsLive() and not S.Scan.IsRunning() and S.Scan.QuickKinds then
                    root:CreateDivider()
                    root:CreateTitle("Quick scan")
                    for _, kind in ipairs(S.Scan.QuickKinds()) do
                        root:CreateButton(kind[2], function() S.Scan.Quick(kind[1]) end)
                    end
                end
                root:CreateDivider()
                root:CreateButton("Export prices (CSV)", function() S.Scan.Export() end)
            end)
            return
        end
        if S.Scan.IsRunning() then S.Scan.Stop() else S.Scan.Start() end
    end)
    Win.scanLine = K.Text(foot, "note", P.muted, "RIGHT")
    Win.scanLine:SetPoint("RIGHT", Win.scanButton, "LEFT", -12, 0)
    Win.status = K.Text(foot, "note", P.muted, "LEFT")
    Win.status:SetPoint("LEFT", 14, 0)
    Win.status:SetPoint("RIGHT", Win.scanLine, "LEFT", -14, 0)
    Win.status:SetWordWrap(false)
    BuildScanBar(foot)

    Win.body = CreateFrame("Frame", nil, f)
    Win.body:SetPoint("TOPLEFT", head, "BOTTOMLEFT")
    Win.body:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT")
    W.ResizeGrip(f, { minW = MIN_W, minH = MIN_H, maxW = MAX_W, maxH = MAX_H, tip = "Drag to resize", colors = P,
        locked = function() return S.db.profile.locked == true end, onSized = Sized })
    BuildKeys(f)

    FitToScreen()
    W.FitIcons(f) -- the rules were drawn before the window took its scale
    N.On("PLAYER_MONEY", UpdateMoney)
    -- Shift-clicking an item with no chat line open searches for it.
    local function linked(text)
        if not f:IsShown() or not text then return end
        if ChatFrameUtil and ChatFrameUtil.GetActiveWindow and ChatFrameUtil.GetActiveWindow() then return end
        if Win.current == "shopping" and S.Shopping.frame then S.Shopping.FromLink(text) end
    end
    if ChatFrameUtil and ChatFrameUtil.InsertLink then
        hooksecurefunc(ChatFrameUtil, "InsertLink", linked)
    elseif ChatEdit_InsertLink then
        hooksecurefunc("ChatEdit_InsertLink", linked)
    end
    S.Selling.InstallBagShortcut()
    f:SetScript("OnHide", function(self)
        -- Hidden with the whole interface (Alt+Z, a cinematic): the window is still open, and comes back as it was.
        -- Its keys go all the same: Space would otherwise post, cancel or buy from a window you can't see, instead
        -- of jumping. Each tab sets its own again when it is shown.
        if self:IsShown() then return Win.ReleaseKeys() end
        -- Closed by its button or Escape.
        if Win.mode == "saved" then Win.mode = "closed" end
        -- The tab shows again in full when the window does.
        Win.settled = nil
        -- Closed while being dragged: it stays where it was let go.
        if self.hstDragging then head:GetScript("OnDragStop")(head) end
        local module = Modules()[Win.current]
        if module and module.OnHide then module.OnHide() end
        if Win.optionsMenu then Win.optionsMenu:Hide() end
        K.CloseDialog()
        keyOwner:UnregisterAllEvents()
        Win.BindKeys()
    end)
    f:SetScript("OnShow", function()
        local module = not selecting and Modules()[Win.current]
        if module and module.OnShow then module.OnShow() end
        UpdateMoney()
        Win.UpdateScanLine()
        W.FadeIn(f, 0.14, 0.35)
        C_Timer.After(0, function()
            if LayoutHeader then LayoutHeader() end
            SyncTabBar(false)
        end)
        keyOwner:RegisterEvent("PLAYER_REGEN_DISABLED")
        keyOwner:RegisterEvent("PLAYER_REGEN_ENABLED")
        Win.BindKeys()
    end)
end

---------------------------------------------------------------------------
-- The tabs along the bottom of the game's frame. A skin can draw the game's own tabs flat: their art cleared, their
-- label hidden and one of its own drawn over them. The tabs added after them (this one, and any other addon's) are
-- drawn the same way then, the in-game dark block and that label's font and color, and joined to the row as the skin
-- joins the game's, so the row reads as one.
---------------------------------------------------------------------------
local GAME_TABS = { "BuyTab", "SellTab", "AuctionsTab" }

-- The FontString drawn over a skinned tab instead of its own label, on it or on a frame of its own.
local function DrawnLabel(tab)
    local native = tab:GetFontString()
    for _, region in ipairs({ tab:GetRegions() }) do
        if region ~= native and region:IsObjectType("FontString") and region:IsShown() and (region:GetText() or "") ~= "" then
            return region
        end
    end
    for _, child in ipairs({ tab:GetChildren() }) do
        for _, region in ipairs({ child:GetRegions() }) do
            if region:IsObjectType("FontString") and region:IsShown() and (region:GetText() or "") ~= "" then return region end
        end
    end
end

-- The label of an unselected skinned game tab (the dimmest one), or nil while the game's tabs aren't skinned.
local function SkinnedLabel(game)
    local auctions = game.AuctionsTab
    local native = auctions and auctions:GetFontString()
    if not native or select(4, native:GetTextColor()) > 0 and native:GetAlpha() > 0 then return nil end
    local best, bestAlpha
    for _, key in ipairs(GAME_TABS) do
        local label = game[key] and DrawnLabel(game[key])
        local alpha = label and select(4, label:GetTextColor())
        if alpha and (not bestAlpha or alpha < bestAlpha) then best, bestAlpha = label, alpha end
    end
    return best
end

-- The label lit while pointed at, or while its tab is the one chosen (the game disables a chosen tab).
local function FlatLabelColor(tab)
    local look, label = tab.flatLook, tab.flatLabel
    if not (look and label) then return end
    local r, g, b, a = look:GetTextColor()
    label:SetTextColor(r, g, b, (tab:IsMouseOver() or not tab:IsEnabled()) and 1 or a)
end

-- Every label the tab draws besides the flat one goes unseen: its own, and any other drawn over it. Its text color
-- and shadow as well as its alpha, as the game writes them back when a tab is chosen.
local function HideNativeText(tab)
    for _, region in ipairs({ tab:GetRegions() }) do
        if region ~= tab.flatLabel and region:IsObjectType("FontString") then
            region:SetAlpha(0)
            region:SetTextColor(0, 0, 0, 0)
            region:SetShadowColor(0, 0, 0, 0)
        end
    end
end

local function SyncFlatText(tab)
    -- The tab's text without its color codes: the flat label takes the row's color.
    local text = (tab:GetText() or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    tab.flatLabel:SetText(text)
end

local function FlattenTab(tab, look, height)
    if not tab.flatLabel then
        for _, region in ipairs({ tab:GetRegions() }) do
            if region:IsObjectType("Texture") and region ~= tab.Icon and region ~= tab.icon then region:SetTexture("") end
        end
        local lit = tab:GetHighlightTexture()
        if lit then lit:SetTexture("") end
        W.Fill(tab, W.INGAME.window, "BACKGROUND", -1):SetAllPoints()
        -- A font from the start: text set before one errors.
        local label = tab:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        label:SetPoint("CENTER")
        tab.flatLabel = label
        hooksecurefunc(tab, "SetText", SyncFlatText)
        tab:HookScript("OnEnter", FlatLabelColor)
        tab:HookScript("OnLeave", FlatLabelColor)
        tab:HookScript("OnEnable", FlatLabelColor)
        tab:HookScript("OnDisable", function(self)
            HideNativeText(self)
            FlatLabelColor(self)
        end)
    end
    tab.flatLook = look
    tab.flatLabel:SetFont(look:GetFont())
    SyncFlatText(tab)
    HideNativeText(tab)
    FlatLabelColor(tab)
    if height and tab:GetHeight() ~= height then tab:SetHeight(height) end
end

-- The buttons shown in the row under the frame (top at or below its bottom): its own children, and those of a frame
-- of its own that holds another addon's tabs.
local function AddRowButton(list, button, below)
    if button:IsShown() and button:IsObjectType("Button") then
        local top = button:GetTop()
        if top and top <= below then list[#list + 1] = button end
    end
end
local function RowButtons(game, below)
    local list = {}
    for _, child in ipairs({ game:GetChildren() }) do
        if child:IsObjectType("Button") then
            AddRowButton(list, child, below)
        elseif child:IsShown() then
            for _, inner in ipairs({ child:GetChildren() }) do AddRowButton(list, inner, below) end
        end
    end
    return list
end

-- Whether a frame hangs off another: anchored to it, or to one that is, and so on. Placing that other one after it
-- would leave neither with a place.
local function HangsOff(frame, other)
    for _ = 1, 12 do
        local _, to = frame:GetPoint(1)
        if not to then return false end
        if to == other then return true end
        frame = to
    end
    return false
end

-- A tab as the game's templates make one, with art for being the chosen one (LeftActive, or LeftDisabled on Era). Other
-- buttons in the row are left alone.
local function IsTab(button) return (button.LeftActive or button.LeftDisabled) ~= nil end

-- Places this window's tab after the last one along the bottom; flattens the added tabs and joins them to the row while
-- the game's are skinned. Run as the tab shows, and once more a frame later: a skin can draw the game's tabs after.
local function PlaceBack()
    local game, back = AuctionHouseFrame, Win.back
    if not (game and back and back:IsShown()) then return end
    local look = SkinnedLabel(game)
    -- The tabs hang under the frame; one that's placed after this one stays after it.
    local below = (game:GetBottom() or 0) + 4
    local extra, last, lastRight = { back }, nil, nil
    for _, child in ipairs(RowButtons(game, below)) do
        if child ~= back and child ~= game.BuyTab and child ~= game.SellTab and child ~= game.AuctionsTab then
            -- One without a label of its own to read isn't drawn over.
            if look and IsTab(child) and child:GetFontString() then extra[#extra + 1] = child end
            local right = child:GetRight()
            if right and (not lastRight or right > lastRight) and not HangsOff(child, back) then
                last, lastRight = child, right
            end
        end
    end
    if not look then
        last = last or game.AuctionsTab
        if not last then return end
        back:ClearAllPoints()
        back:SetPoint("LEFT", last, "RIGHT", -15, 0)
        return
    end
    -- This window's first (another addon can place its tab after the game's last tab, which this one can be: placed
    -- before it, the two would stand on each other), then the rest in the order they stand, each one screen pixel after
    -- the one before, as the skin joins the game's.
    table.sort(extra, function(a, b)
        if a == b then return false end
        if a == back or b == back then return a == back end
        return (a:GetLeft() or 0) < (b:GetLeft() or 0)
    end)
    local _, screen = GetPhysicalScreenSize()
    local gap = 768 / (screen and screen > 0 and screen or 768) / back:GetEffectiveScale()
    local prev, height = game.AuctionsTab, game.AuctionsTab:GetHeight()
    for _, tab in ipairs(extra) do
        FlattenTab(tab, look, height)
        tab:ClearAllPoints()
        tab:SetPoint("LEFT", prev, "RIGHT", gap, 0)
        prev = tab
    end
end

-- What ties the window to the game's frame, the first time an auction house opens. That frame doesn't exist before then.
local function HookGame()
    if Win.back then return end
    local game = AuctionHouseFrame
    -- On the game's window: the way back, one of its own tabs along the bottom, after the last one there, the game's
    -- or another addon's (which isn't always in the game's list of tabs).
    local back = CreateFrame("Button", "HSTSuperAHGameTab", game, "AuctionHouseFrameTabTemplate")
    back:SetText("Super Auction House")
    PanelTemplates_DeselectTab(back)
    back:HookScript("OnShow", function()
        PlaceBack()
        C_Timer.After(0, PlaceBack)
    end)
    back:SetScript("OnClick", function()
        PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB)
        -- Picking a tab takes over from the game's window; the first time, none has been up yet.
        Win.Select(Win.current or "desk")
    end)
    back:Hide()
    Win.back = back
    -- The game sets its panes as its frame shows, which can come after this tweak's handler for the same event.
    game:HookScript("OnShow", function() if Win.mode == "liveOurs" then HideGameFrame() end end)
    -- Something can write the game's frame's alpha after it's hidden: a fade as it opens, run by another addon, writes it
    -- every frame until the fade ends, and the game shows panes again as it switches what it shows, which left the
    -- frame showing faintly behind this window. While this window has the auction house, the frame stays at 0.
    hooksecurefunc(game, "SetAlpha", function(self, alpha)
        if alpha ~= 0 and Win.mode == "liveOurs" then self:SetAlpha(0) end
    end)
    -- The auction house closed: the panes go back to shown for the next visit. With the frame hidden, that runs none
    -- of their handlers.
    game:HookScript("OnHide", function() if panesHidden then ShowGamePanes() end end)
    -- A right-click on an item in your bags goes to the game's frame, which puts it on its own sell pane: bring it
    -- to the Selling tab instead. From then on the game is listing, and sends every right-click here, also on items
    -- that can't be auctioned, which it turns down itself. The game's ClearPostItem isn't called: run from here it
    -- would leave the sell panes' state, and the display mode the game sets next, written by an addon.
    hooksecurefunc(game, "SetPostItem", function(_, location)
        if Win.mode ~= "liveOurs" then return end
        if not (location and location:IsValid() and C_AuctionHouse.IsSellItemValid(location, false)) then return end
        HideGamePanes()
        -- The game's sell pane locked the item as it took it.
        if C_Item.DoesItemExist(location) and C_Item.IsLocked(location) then C_Item.UnlockItem(location) end
        Win.Select("selling")
        S.Selling.SelectLocation(location)
    end)
end

function Win.Select(key)
    if not TAB_NAMES[key] or not TabOn(key) then key = "desk" end
    if Win.mode == "closed" then return end
    if Win.mode == "saved" and LIVE_ONLY[key] then return Win.Status("This tab needs an auction house.") end
    local modules = Modules()
    local module = modules[key]
    -- Picking the tab already up in the open window does nothing (no blink or redundant reload). Opening the window
    -- on it shows it in full: closing it unsettles the tab.
    if Win.settled == key and Win.current == key and Win.mode ~= "liveGame" then return end
    local switched = Win.current ~= nil and Win.current ~= key
    if Win.current and Win.current ~= key then
        local leaving = modules[Win.current]
        if leaving.frame then leaving.frame:Hide() end
        if leaving.OnHide then leaving.OnHide() end
    end
    if Win.mode == "liveGame" then
        Selecting(ShowOurs)
    end
    Win.current = key
    S.db.profile.lastTab = key
    if not module.frame then
        module.frame = CreateFrame("Frame", nil, Win.body)
        module.frame:SetAllPoints()
        module.Build(module.frame)
    end
    module.frame:Show()
    if switched then W.FadeIn(module.frame, 0.12, 0.5) end
    SyncTabBar(true)
    for _, b in pairs(Win.tabs) do PaintTab(b) end
    Win.Status(Win.mode == "saved" and SAVED_STATUS or "")
    if module.OnShow then module.OnShow() end
    -- Some keys belong to one tab.
    Win.BindKeys()
    for _, fn in ipairs(onSelect) do fn(key) end
    Win.settled = key
end

-- A page that takes a tab's place (the item page): the tab that's up is left as picking another would be, so its keys
-- go quiet, and no tab is lit. Returns the tab it covered.
function Win.Cover()
    local key = Win.current
    if not key then return nil end
    local leaving = Modules()[key]
    if leaving.frame then leaving.frame:Hide() end
    if leaving.OnHide then leaving.OnHide() end
    Win.current = nil
    SyncTabBar(false)
    for _, b in pairs(Win.tabs) do PaintTab(b) end
    Win.BindKeys()
    return key
end

-- Away from an auction house: closed to saved, or saved to closed.
function Win.ToggleSaved()
    if not Win.frame then Build() end
    local f = Win.frame
    if Win.mode == "saved" then return f:Hide() end
    if Win.mode ~= "closed" then return end
    Win.mode = "saved"
    PaintChrome()
    FitToScreen()
    if Win.current and LIVE_ONLY[Win.current] then
        local leaving = Modules()[Win.current]
        if leaving.frame then leaving.frame:Hide() end
        Win.current = nil
    end
    Selecting(f.Show, f)
    Win.Select(Win.current or "desk")
    S.Prices.FillNames()
end

-- An auction house opened: closed or saved to liveOurs, or to liveGame when that's what opens.
function Win.Open()
    if not Win.frame then Build() end
    HookGame()
    -- Up on saved prices, the window is now the live one.
    local openOn = S.db.profile.openOn
    Win.mode = openOn == "game" and "liveGame" or "liveOurs"
    PaintChrome()
    FitToScreen()
    if openOn == "game" then
        Win.frame:Hide()
        ShowGameFrame()
        Win.back:Show()
        return
    end
    if openOn == "last" then openOn = S.db.profile.lastTab end
    Selecting(TakeOver)
    Win.Select(openOn)
    UpdateMoney()
    Win.UpdateScanLine()
end

-- The auction house closed, or the tweak turned off with it open (turnedOff), when the game's window is what's left.
function Win.Close(turnedOff)
    S.Search.Stop()
    Win.mode = "closed"
    if Win.frame then
        K.CloseDialog()
        Win.scanBar:Hide()
        if Win.back then Win.back:Hide() end
        Win.frame:Hide()
        if turnedOff then RestoreGame() else ShowGameFrame() end
    end
    Win.Waiting(false)
    if S.Selling.frame then S.Selling.OnClosed() end
    if S.Auctions.frame then S.Auctions.OnClosed() end
    if S.Buy.frame then S.Buy.OnClosed() end
    for i = 1, #onClose do securecallfunction(onClose[i]) end
end

-- The money style changed ("Letter Money Format"): what the window shows is written again.
ns.OnMoneyStyle(function()
    if not (Win.frame and Win.frame:IsShown()) then return end
    K.RedrawTables()
    UpdateMoney()
    local module = Win.current and Modules()[Win.current]
    if module and module.OnShow then module.OnShow() end
end)

-- Settings changed while the window exists.
function Win.Apply()
    idleHint = nil
    SyncPaletteKey()
    if Win.statusIdle then Win.Status("") end
    SyncTabs()
    FitToScreen()
    W.FitIcons(Win.frame)
    if SyncOptionsMenu then SyncOptionsMenu() end
    Win.scanButton.auto:Refresh()
    Win.BindKeys()
    if S.Selling.frame then S.Selling.Apply() end
    if S.Shopping.frame then S.Shopping.Apply() end
    if S.Auctions.frame then S.Auctions.Apply() end
    for i = 1, #onApply do securecallfunction(onApply[i]) end
end
