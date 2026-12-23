-- More of the window's parts, shared by its tabs: a note in the bar along the bottom, the right-click menu every
-- item row has, what Escape closes before the window, cards for one figure, and what an empty screen shows.
-- Nothing here runs until the window first opens.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local K = S.Kit
local W = ns.Widgets

local floor, max, min = math.floor, math.max, math.min

---------------------------------------------------------------------------
-- A note in the bar along the bottom, where it covers nothing: K.Toast(text, color). It sits over the status line
-- (hidden meanwhile) and fades on its own; color tints the dot before the text (the accent unless given), and the text
-- stays bright. A new one takes the place of the one showing. The pointer over it holds it; a click puts it away.
-- Nothing shows while the window is closed, and closing it clears it.
---------------------------------------------------------------------------
local TOAST_IN, TOAST_HOLD, TOAST_OUT = 0.15, 5, 0.4
local TOAST_H, TOAST_MIN_W, TOAST_DOT, TOAST_PAD = 24, 140, 8, 10
local toast

local function ToastDone(f)
    f.fade:Stop()
    f.linger:Stop()
    f:Hide()
    if S.Window.status then S.Window.status:SetAlpha(1) end
end

-- An alpha step in group: from, to, seconds, its order in the group, and a wait before it.
local function Fade(group, from, to, duration, order, delay)
    local a = group:CreateAnimation("Alpha")
    a:SetFromAlpha(from)
    a:SetToAlpha(to)
    a:SetDuration(duration)
    a:SetOrder(order)
    if delay then a:SetStartDelay(delay) end
end

local function BuildToast(foot)
    local P = K.Palette()
    local f = CreateFrame("Frame", nil, foot)
    f:SetFrameLevel(foot:GetFrameLevel() + 10)
    f:SetHeight(TOAST_H)
    f:SetPoint("LEFT", 8, 0)
    f:EnableMouse(true)
    f.box = K.Box(f, P.overlay, P.btnRim, K.PILL)
    f.dot = W.Dot(f, TOAST_DOT, P.accent)
    f.dot:SetPoint("LEFT", TOAST_PAD, 0)
    f.label = K.Text(f, "body", P.bright, "LEFT")
    f.label:SetPoint("LEFT", f.dot, "RIGHT", 8, 0)
    f.label:SetPoint("RIGHT", -TOAST_PAD - 2, 0)
    f.label:SetWordWrap(false)
    -- fade: in, held, out. linger: held again and out, once the pointer has left it.
    f.fade = f:CreateAnimationGroup()
    Fade(f.fade, 0, 1, TOAST_IN, 1)
    Fade(f.fade, 1, 0, TOAST_OUT, 2, TOAST_HOLD)
    f.linger = f:CreateAnimationGroup()
    Fade(f.linger, 1, 0, TOAST_OUT, 1, TOAST_HOLD)
    local function done() ToastDone(f) end
    f.fade:SetScript("OnFinished", done)
    f.linger:SetScript("OnFinished", done)
    f:SetScript("OnEnter", function(self)
        self.fade:Stop()
        self.linger:Stop()
    end)
    f:SetScript("OnLeave", function(self) if self:IsShown() then self.linger:Play() end end)
    f:SetScript("OnMouseUp", done)
    -- Closing the window clears it: it's about now, not about when the window opens again.
    f:SetScript("OnHide", done)
    f:Hide()
    return f
end

function K.Toast(text, color)
    local host, foot = S.Window.frame, S.Window.foot
    if not (host and host:IsShown() and foot) or not text or text == "" then return end
    local P = K.Palette()
    if not toast then toast = BuildToast(foot) end
    local label = toast.label
    label:SetText(text)
    local width = label.GetUnboundedStringWidth and label:GetUnboundedStringWidth() or label:GetStringWidth()
    -- As wide as the text, up to the status line's room; a longer one is cut short.
    local room = max(TOAST_MIN_W, floor(S.Window.status:GetWidth() + 6))
    toast:SetWidth(min(room, max(TOAST_MIN_W, floor((width or 100) + TOAST_PAD * 2 + TOAST_DOT + 10))))
    W.Paint(toast.dot, color or P.accent)
    toast.linger:Stop()
    toast.fade:Stop()
    toast:Show()
    S.Window.status:SetAlpha(0)
    if not toast:IsMouseOver() then toast.fade:Play() end
end

---------------------------------------------------------------------------
-- Escape. What opens on top of a tab (a dialog, the buy screen, an item's page) closes on Escape before the window
-- does: K.BackLayer(frame, close) names one such frame, and K.Back() closes the one that opened last. The window
-- binds the key while any is open (Window.lua).
---------------------------------------------------------------------------
local layers, opens = {}, 0

function K.BackTop()
    local top
    for i = 1, #layers do
        local layer = layers[i]
        if layer.frame:IsVisible() and (not top or layer.at > top.at) then top = layer end
    end
    return top
end

-- close: what closes it (hiding the frame unless given).
function K.BackLayer(frame, close)
    local layer = { frame = frame, close = close, at = 0 }
    layers[#layers + 1] = layer
    frame:HookScript("OnShow", function()
        opens = opens + 1
        layer.at = opens
        S.Window.BindKeys()
    end)
    frame:HookScript("OnHide", function() S.Window.BindKeys() end)
    if frame:IsVisible() then
        opens = opens + 1
        layer.at = opens
        S.Window.BindKeys()
    end
end

-- Closes the top layer. Returns whether there was one.
function K.Back()
    local top = K.BackTop()
    if not top then
        S.Window.BindKeys()
        return false
    end
    if top.close then top.close() else top.frame:Hide() end
    return true
end

---------------------------------------------------------------------------
-- The right-click menu every item row shares. item: name, and what's known of key (its price key), link, itemKey
-- and itemID. more(root), when given, adds the row's own entries above the shared ones.
---------------------------------------------------------------------------
local function CopyName(name)
    K.Dialog({ title = "Copy name", text = "Press Ctrl-C to copy.", input = true, inputText = name, hideCancel = true,
        confirm = "Close" })
end

-- Asks for a list's name, then makes the list with this item on it. ItemPage.lua's menu uses it too.
function K.NewListWith(name)
    K.Dialog({ title = "New list", input = "List name", confirm = "Create", confirmDisabled = true,
        onInput = function(text, dialog) dialog.ok:SetDisabled(text:match("^%s*$") ~= nil) end,
        onConfirm = function(_, text)
            local list = S.Lists.Create(ns.Trim(text))
            S.Lists.AddItem(list, name)
            K.Toast("Added to " .. list.name)
        end })
end

function K.ItemMenu(owner, item, more)
    local name = item.name
    local key = item.key
    K.Menu(owner, function(root)
        if more then
            more(root)
            if root.CreateDivider then root:CreateDivider() end
        end
        if key or item.itemKey or item.link then
            root:CreateButton("Price history", function() S.ItemPage.Open(item) end)
        end
        if name and name ~= "" then
            if not item.searched then
                root:CreateButton("Search for it", function()
                    S.Window.Select("shopping")
                    S.Shopping.SearchExact(name)
                end)
            end
            local add = root:CreateButton("Add to list")
            for _, list in ipairs(S.Lists.All()) do
                if not list.temporary then
                    add:CreateButton(list.name, function()
                        local added = S.Lists.AddItem(list, name)
                        K.Toast(added and ("Added to " .. list.name) or ("Already on " .. list.name))
                    end)
                end
            end
            add:CreateButton("New list", function() K.NewListWith(name) end)
        end
        if key then
            local watched = S.Watch.Has(key)
            root:CreateButton(watched and "Stop watching" or "Watch", function()
                S.Watch.Toggle(key, name)
                K.Toast(watched and "No longer watched" or "Watching " .. (name or "this item"))
            end)
        end
        if name and name ~= "" then
            root:CreateButton("Copy name", function() CopyName(name) end)
        end
    end)
end

---------------------------------------------------------------------------
-- A button that stays lit while what it names is on: K.Toggle(parent, text, get, set). toggle:Sync() reads it again.
---------------------------------------------------------------------------
function K.Toggle(parent, text, get, set)
    local b = K.Button(parent, text)
    b:Fit(60)
    function b:Sync() self:SetStyle(get() and "primary" or nil) end
    b:SetScript("OnClick", function(self)
        set(not get())
        self:Sync()
    end)
    b:Sync()
    return b
end

---------------------------------------------------------------------------
-- A card for one figure: a small title, the figure, a line under it, and a sparkline on its right when given values.
-- card:SetMoney(copper, prefix), card:SetText(text), card:SetNote(text, color), card:SetSpark(values, color).
-- card:SetAccent(color) puts a status dot before the title (nil takes it away), as the toasts and the gold show theirs.
---------------------------------------------------------------------------
function K.Card(parent, title, width, height)
    local P = K.Palette()
    local c = CreateFrame("Frame", nil, parent)
    c:SetSize(width or 180, height or 76)
    -- Quiet raised elevation (no loud resting outline).
    c.box = K.Box(c, P.raised, P.clear, { radius = 6 })
    c.title = K.Text(c, "micro", P.muted)
    c.title:SetPoint("TOPLEFT", 16, -12)
    c.title:SetText(string.upper(title or ""))
    -- The figure and the note keep the card's left edge whether or not the dot pushes the title over, so the figure
    -- hangs from the title's line, not from the title.
    local titleH = math.ceil(c.title:GetStringHeight())
    c.dot = W.Dot(c, 6, P.accent)
    -- At the card's left edge, centered on the title's line.
    c.dot:SetPoint("LEFT", c, "TOPLEFT", 16, -12 - floor(titleH / 2))
    c.dot:Hide()
    c.dotShown = false
    c.value = K.Text(c, "kpi", P.bright)
    c.value:SetPoint("TOPLEFT", 16, -12 - titleH - 6)
    c.note = K.Text(c, "note", P.muted)
    c.note:SetPoint("BOTTOMLEFT", 16, 10)
    c.note:SetPoint("RIGHT", -16, 0)
    c.note:SetWordWrap(false)
    function c:SetAccent(color)
        local on = color ~= nil
        if on then W.Paint(self.dot, color) end
        if self.dotShown == on then return end
        self.dotShown = on
        self.dot:SetShown(on)
        -- The title steps right to make room, so the dot sits where the title began, over the figure's edge.
        self.title:SetPoint("TOPLEFT", on and 28 or 16, -12)
    end
    function c:SetMoney(copper, prefix)
        if copper == nil then
            self.value:SetText("")
        else
            local pre = prefix or (copper < 0 and "-" or "")
            self.value:SetText(pre .. K.Money(math.abs(copper)))
        end
    end
    function c:SetText(text)
        self.value:SetText(text or "")
    end
    function c:SetNote(text, color)
        self.note:SetText(text or "")
        W.Paint(self.note, color or P.muted)
    end
    function c:SetSpark(values, color)
        if not self.spark then
            self.spark = K.Spark(self, 68, 26)
            self.spark:SetPoint("TOPRIGHT", -14, -14)
        end
        self.spark:SetValues(values, color)
    end
    return c
end

---------------------------------------------------------------------------
-- What an empty screen shows: what's missing, what to do about it, and a button that does it.
-- empty:Set(title, text, action, onClick); the button shows only with an action.
---------------------------------------------------------------------------
function K.Empty(parent)
    local P = K.Palette()
    local e = CreateFrame("Frame", nil, parent)
    e:SetSize(360, 110)
    e.title = K.Text(e, "GameFontNormal", P.text, "CENTER")
    e.title:SetPoint("TOP", 0, -6)
    e.text = K.Text(e, "GameFontHighlightSmall", P.muted, "CENTER")
    e.text:SetPoint("TOP", e.title, "BOTTOM", 0, -6)
    e.text:SetPoint("LEFT", 10, 0)
    e.text:SetPoint("RIGHT", -10, 0)
    e.text:SetWordWrap(true)
    e.text:SetSpacing(2)
    e.button = K.Button(e, "", "primary")
    e.button:SetPoint("TOP", e.text, "BOTTOM", 0, -12)
    local function FitWidth()
        local pw = parent and parent:GetWidth() or 0
        local w = pw > 40 and math.min(360, math.max(180, math.floor(pw - 32))) or 340
        if w ~= e.fitW then
            e.fitW = w
            e:SetWidth(w)
        end
    end
    if parent and parent.HookScript then parent:HookScript("OnSizeChanged", FitWidth) end
    function e:Set(title, text, action, onClick)
        FitWidth()
        self.title:SetText(title or "")
        self.text:SetText(text or "")
        self.button:SetShown(action ~= nil)
        if action then
            self.button:SetText(action)
            self.button:Fit(90)
            self.button:SetScript("OnClick", onClick)
        end
    end
    return e
end

---------------------------------------------------------------------------
-- A tab with more than one view: K.Views(frame, tab, own, top) puts pills along the top of the tab's frame, for the
-- tab's own view (own: { key = , name = }) and every view added with S.AddView(tab, ...). Each view has a frame under
-- the pills (top: how far under the tab's top, 46 unless given), built the first time it shows. The pills sit centered
-- up and down in a 45-unit bar with a rule under it, as the Sell tab's mode bar does; a view whose frame starts at the
-- tab's top (top 0) keeps its own actions in that bar, right of the pills. Under the rule a view's first row starts
-- 12 down, as the Sell tab's panes do.
-- views:Frame(key) is a view's frame, views:Show(key) shows one, views.current is the one showing, views.pills the pills.
---------------------------------------------------------------------------
function K.Views(frame, tab, own, top)
    local v = { frames = {}, byKey = {}, own = own }
    local items = { { own.key, own.name } }
    v.byKey[own.key] = own
    for _, view in ipairs(S.Views(tab) or {}) do
        items[#items + 1] = { view.key, view.name }
        v.byKey[view.key] = view
    end
    v.pills = K.Pills(frame, items, function(key) v:Show(key) end)
    local bar = (top and top > 0) and top - 1 or 45
    v.pills:SetPoint("LEFT", frame, "TOPLEFT", 16, -math.floor(bar / 2))
    local rule = K.Hairline(frame)
    rule:SetPoint("TOPLEFT", 0, -bar)
    rule:SetPoint("TOPRIGHT", 0, -bar)
    function v:Frame(key)
        local f = self.frames[key]
        if not f then
            f = CreateFrame("Frame", nil, frame)
            f:SetPoint("TOPLEFT", 0, -(top or 46))
            f:SetPoint("BOTTOMRIGHT")
            f:Hide()
            self.frames[key] = f
        end
    -- Allow callers to swap the active view programmatically
        return f
    end
    function v:Show(key)
        local view = self.byKey[key]
        if not view then key, view = self.own.key, self.own end
        local old = self.current
        if old and old ~= key then
            self.frames[old]:Hide()
            local was = self.byKey[old]
            if was.hide then was.hide() end
        end
        self.current = key
        self.pills:Choose(key)
        local f = self:Frame(key)
        if not self.frames[view] then
            self.frames[view] = true
            if view.build then view.build(f) end
        end
        f:Show()
        if view.show then view.show() end
    end
    return v
end

---------------------------------------------------------------------------
-- "Why this price?" Provenance Popover: click any suggested price or FMV to
-- audit exact inputs, MAD confidence band, effective samples n, data age,
-- live shelf P*, bait skipped, rule source, and FMV self-grading accuracy.
---------------------------------------------------------------------------
local provFrame

local function BuildProvenance()
    local P = K.Palette()
    local f = CreateFrame("Frame", nil, S.Window.frame)
    f:SetFrameLevel(S.Window.frame:GetFrameLevel() + 90)
    f:SetSize(348, 272)
    f:EnableMouse(true)
    K.Box(f, P.overlay, P.hairline, { radius = 6 })

    f.title = K.Text(f, "title", P.bright)
    f.title:SetPoint("TOPLEFT", 16, -14)
    f.title:SetPoint("RIGHT", -36, 0)
    f.title:SetWordWrap(false)

    local close = K.Close(f)
    close:SetPoint("TOPRIGHT", -8, -8)
    close:SetScript("OnClick", function() f:Hide() end)

    f.sub = K.Text(f, "note", P.muted)
    f.sub:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -3)
    f.sub:SetPoint("RIGHT", -16, 0)
    f.sub:SetWordWrap(false)

    local sep = K.Hairline(f)
    sep:SetPoint("TOPLEFT", 16, -50)
    sep:SetPoint("TOPRIGHT", -16, -50)

    f.rows = {}
    for i = 1, 12 do
        local row = CreateFrame("Frame", nil, f)
        row:SetPoint("TOPLEFT", 16, -58 - (i - 1) * 21)
        row:SetPoint("TOPRIGHT", -16, -58 - (i - 1) * 21)
        row:SetHeight(20)
        row.k = K.Text(row, "note", P.muted)
        row.k:SetPoint("LEFT")
        row.v = K.Text(row, "body", P.bright, "RIGHT")
        row.v:SetPoint("RIGHT")
        f.rows[i] = row
    end

    f.foot = K.Text(f, "note", P.muted)
    f.foot:SetPoint("BOTTOMLEFT", 16, 12)
    f.foot:SetPoint("BOTTOMRIGHT", -16, 12)
    f.foot:SetWordWrap(true)
    -- Its own width, so how many lines it wraps to can be measured before the card is anchored (Show).
    f.foot:SetWidth(348 - 32)

    f:Hide()
    K.BackLayer(f, function() f:Hide() end)
    provFrame = f
    return f
end

function K.ShowProvenance(anchor, key, name, decision)
    if not S.Window.frame then return end
    local f = provFrame or BuildProvenance()
    local P = K.Palette()
    local m = key and S.Prices.Metrics(key) or (decision and decision.metrics)
    local book = decision and decision.book
    local acc = S.Prices.Accuracy()

    f.title:SetText((name and name ~= "" and name or "How this price was worked out"))
    f.sub:SetText((decision and decision.source) or "How this price was worked out")

    local lines = {}
    if decision and decision.price then
        lines[#lines + 1] = { "Suggested price", K.Money(decision.price), P.accent }
    end
    if m and m.valid and m.fmv then
        local fmvLabel = m.fromTSM and ("Usual price (" .. (m.source or "TSM") .. ")") or "Usual price, last 14 days"
        lines[#lines + 1] = { fmvLabel, K.Money(m.fmv), P.bright }
        lines[#lines + 1] = { "Usual range", K.Money(m.bandLo) .. " to " .. K.Money(m.bandHi), P.text }
        lines[#lines + 1] = { "How much it moves", string.format("±%.1f%%", (m.volatility or 0) * 100), P.text }
    elseif m and m.n and m.n > 0 then
        lines[#lines + 1] = { "Usual price", "Too few prices to tell", P.warning }
        if m.price then
            lines[#lines + 1] = { "Lowest when last seen", K.Money(m.price), P.text }
        end
    else
        lines[#lines + 1] = { "Usual price", "No scan history yet", P.muted }
    end
    if m and not m.fromTSM then
        local ageStr = not m.age and "Unknown" or m.age == 0 and "Today" or m.age == 1 and "Yesterday" or (m.age .. "d ago")
        local sampleStr = string.format("%d of %d (counts as %.1f) · %s", m.kept or 0, m.n or 0, m.nEff or 0, ageStr)
        lines[#lines + 1] = { "Days of prices used", sampleStr, (m.age and m.age > 3) and P.warning or P.muted }
    end
    local tsm = (m and m.tsm) or (key and S.Compat.TSMData(key)) or nil
    if tsm then
        if tsm.market or tsm.historical then
            local parts = {}
            if tsm.market then parts[#parts + 1] = K.Money(tsm.market) .. " market" end
            if tsm.historical then parts[#parts + 1] = K.Money(tsm.historical) .. " historical" end
            lines[#lines + 1] = { "TSM Desktop App", table.concat(parts, " · "), P.text }
        end
        if tsm.regionSale or tsm.regionMarket then
            lines[#lines + 1] = { "TSM region average", K.Money(tsm.regionSale or tsm.regionMarket), P.muted }
        end
        local rateStr = S.Compat.FormatSaleRate(tsm)
        if rateStr then
            lines[#lines + 1] = { "TSM region sale rate", rateStr, P.bright }
        end
    end
    if book then
        lines[#lines + 1] = { "Lowest past a day's sales", K.Money(book.shelf) .. " (past " .. book.depthD .. ")", P.bright }
        if book.baitQty > 0 then
            lines[#lines + 1] = { "Priced far under the rest", book.baitQty .. (book.snipeBait and (", buy for +" .. K.Money(book.baitProfit)) or ", passed over"), book.snipeBait and K.GAIN or P.warning }
        end
        if book.wallQty > 0 and book.wallShare >= 0.25 then
            lines[#lines + 1] = { "Biggest listing", FormatLargeNumber(book.wallQty) .. " at " .. K.Money(book.wallPrice) .. " (" .. floor(book.wallShare * 100) .. "% of all)", P.muted }
        end
    end
    if acc and acc.n >= 3 then
        lines[#lines + 1] = { "How far off past prices were", string.format("±%.1f%% (%d checks)", (acc.mae or 0) * 100, acc.n), P.muted }
    end

    for i = 1, #f.rows do
        local row = f.rows[i]
        local entry = lines[i]
        if entry then
            row.k:SetText(entry[1])
            row.v:SetText(entry[2])
            W.Paint(row.v, entry[3] or P.text)
            row:Show()
        else
            row:Hide()
        end
    end
    local reason = decision and decision.reason or "Click outside or press Esc to close."
    f.foot:SetText(reason)
    -- The rows sit 21 apart from 58 down (see Build); the footer wraps, so it is measured rather than guessed.
    local rowsBottom = 58 + #lines * 21
    local targetH = rowsBottom + 10 + math.max(12, f.foot:GetStringHeight() or 12) + 12
    f:SetHeight(targetH)

    f:ClearAllPoints()
    if anchor and anchor.GetCenter then
        local cx = anchor:GetCenter() or 0
        local winCx = S.Window.frame:GetCenter() or 0
        if cx > winCx then
            f:SetPoint("TOPRIGHT", anchor, "TOPLEFT", -8, 0)
        else
            f:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 8, 0)
        end
    else
        f:SetPoint("CENTER", S.Window.frame, "CENTER")
    end
    f:SetClampedToScreen(true)
    f:Show()
    W.Unroll(f, targetH, 0.16)
end

---------------------------------------------------------------------------
-- Draggable Vertical Splitter: lets players resize side panels smoothly,
-- double-click resets default width, persists per-key in profile.splits.
-- key, defaultW and maxW can each be a function, for a panel whose limits change with what it shows.
---------------------------------------------------------------------------
local function Now(value) if type(value) == "function" then return value() end return value end
S.defaults.profile.splits = {}

function K.Splitter(parent, key, defaultW, minW, maxW, onResize)
    local P = K.Palette()
    local bar = CreateFrame("Frame", nil, parent)
    bar:SetWidth(10)
    bar:EnableMouse(true)
    local line = W.Fill(bar, P.border, "ARTWORK")
    line:SetPoint("TOP", 0, -4)
    line:SetPoint("BOTTOM", 0, 4)
    W.Line(line, true)
    -- The grip at its middle, there to be seen before the pointer finds the line.
    local grip = W.Fill(bar, P.line, "OVERLAY")
    grip:SetSize(4, 36)
    grip:SetPoint("CENTER")
    local function Lit(on)
        W.Paint(line, on and P.accent or P.border)
        W.Paint(grip, on and P.accent or P.line)
    end

    local dragging, startX, startW = false, 0, 0
    local lastClick = 0

    local function Clamp(w) return math.max(minW, math.min(Now(maxW), w)) end
    local function CurrentW()
        local saved = S.db.profile.splits and S.db.profile.splits[Now(key)]
        return Clamp(saved or Now(defaultW))
    end

    -- The drag runs every frame, and laying the panes out again is far too much work for a mouse that hasn't moved a
    -- whole unit: a width that rounds to what's already drawn changes nothing.
    local appliedW
    local function ApplyW(w)
        w = Clamp(floor(w + 0.5))
        if w == appliedW then return end
        appliedW = w
        S.db.profile.splits = S.db.profile.splits or {}
        S.db.profile.splits[Now(key)] = w
        if onResize then onResize(w) end
    end

    local function StepDrag()
        if not dragging then return end
        local cx = GetCursorPosition() / bar:GetEffectiveScale()
        ApplyW(startW + (cx - startX))
    end

    bar:SetScript("OnEnter", function() Lit(true) end)
    bar:SetScript("OnLeave", function() if not dragging then Lit(false) end end)
    bar:SetScript("OnMouseDown", function(_, btn)
        if btn ~= "LeftButton" then return end
        local now = GetTime()
        if now - lastClick < 0.35 then
            lastClick = 0
            if S.db.profile.splits then S.db.profile.splits[Now(key)] = nil end
            if onResize then onResize(CurrentW()) end
            return
        end
        lastClick = now
        dragging = true
        startX = GetCursorPosition() / bar:GetEffectiveScale()
        startW = CurrentW()
        appliedW = startW
        bar:SetScript("OnUpdate", StepDrag)
    end)
    local function StopDrag()
        if not dragging then return end
        dragging = false
        bar:SetScript("OnUpdate", nil)
        Lit(bar:IsMouseOver())
    end
    bar:SetScript("OnMouseUp", StopDrag)
    bar:SetScript("OnHide", StopDrag)
    bar.GetWidthValue = CurrentW
    return bar
end

---------------------------------------------------------------------------
-- A small label in a tinted tag, for a row's state ("Undercut", "Sold"): tag:Set(text, color); "" hides it. Its
-- corners are rounded a little, as the buttons, fields and chips are.
---------------------------------------------------------------------------
function K.Tag(parent)
    local P = K.Palette()
    local t = CreateFrame("Frame", nil, parent)
    t:SetHeight(16)
    t.box = K.Box(t, P.wash, nil, { radius = 4 })
    t.label = K.Text(t, "GameFontHighlightSmall", P.accent, "CENTER")
    t.label:SetPoint("CENTER")
    function t:Set(text, color)
        if not text or text == "" then return self:Hide() end
        color = color or P.accent
        self.label:SetText(text)
        W.Paint(self.label, color)
        self.box:SetFill(K.Faded(color, 0.14))
        self:SetWidth(floor((self.label:GetStringWidth() or 30) + 16))
        self:Show()
    end
    t:Hide()
    return t
end
