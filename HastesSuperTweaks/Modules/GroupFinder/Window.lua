-- The window: a title bar with the tabs, the tab's page, and a bar along the bottom. It listens to the game's events
-- only while it's open. Also the list every tab draws its rows in (Win.List).
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local G = ns.GroupFinder
local HST = ns.HST
local W = ns.Widgets
local Win = {}
G.Window = Win

local ceil, floor, max, min = math.ceil, math.floor, math.max, math.min
local K, P
local HEAD, FOOT = 40, 30
local MIN_W, MIN_H, MAX_W, MAX_H = 760, 520, 1500, 1100
local TAB_ORDER = { "find", "listing", "who" }
local TAB_NAMES = { find = "Find", listing = "My Listing", who = "Who" }

-- Made on first use: the tabs' files load after this one.
local tabs
local function Tabs()
    if not tabs then tabs = { find = G.Find, listing = G.Listing, who = G.Who } end
    return tabs
end

function Win.IsOpen() return Win.frame ~= nil and Win.frame:IsShown() end

-- The counts at the footer's left: groups and players, each rolling to a new number as the settings window's numbers
-- do. nil hides them (Win.Status says something else then). Their words follow the numbers they end on.
local function GroupsWord(n) return n == 1 and " group, " or " groups, " end
local function PlayersWord(n) return n == 1 and " player" or " players" end
local function PlaceStatus(counted)
    if Win.counted == counted then return end
    Win.counted = counted
    Win.counts:SetShown(counted)
    Win.status:ClearAllPoints()
    if counted then
        Win.status:SetPoint("LEFT", Win.counts.playersWord, "RIGHT", 4, 0)
    else
        Win.status:SetPoint("LEFT", 12, 0)
    end
    Win.status:SetPoint("RIGHT", -30, 0)
end
function Win.Counts(groups, players)
    if not Win.counts then return end
    if not groups then return PlaceStatus(false) end
    local c = Win.counts
    -- Shown just now: the numbers are written, not rolled from what they said before they were hidden.
    local instant = not Win.counted
    PlaceStatus(true)
    W.Roll(c.groups, groups, nil, nil, instant)
    W.Roll(c.players, players, nil, nil, instant)
    local gw, pw = GroupsWord(groups), PlayersWord(players)
    if c.groupsText ~= gw then c.groupsText = gw; c.groupsWord:SetText(gw) end
    if c.playersText ~= pw then c.playersText = pw; c.playersWord:SetText(pw) end
end

-- The footer's text, and with link a link at its right that runs onLink (none without). Unless the counts were just
-- given (Win.Counts), the text has the footer to itself.
function Win.Status(text, link, onLink, counted)
    text = text or ""
    if Win.status and not counted then PlaceStatus(false) end
    if Win.status and Win.statusText ~= text then
        Win.statusText = text
        Win.status:SetText(text)
    end
    if Win.footLink then
        Win.footLink.onClick = onLink
        if link then Win.footLink:SetLabel(link) end
        Win.footLink:SetShown(link ~= nil)
    end
end

-- A line of accent text that runs onClick(link) when clicked. link:SetLabel(text) changes it.
local function PaintLink(b) W.Paint(b.label, b.lit and P.bright or P.accent) end
function Win.Link(parent, text, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(18)
    b.label = K.Text(b, "GameFontHighlightSmall", P.accent)
    b.label:SetPoint("CENTER")
    function b:SetLabel(label)
        if label == self.text then return end
        self.text = label
        self.label:SetText(label)
        self:SetWidth(ceil(self.label:GetStringWidth()) + 4)
    end
    b:SetLabel(text)
    b.onClick = onClick
    b:SetScript("OnEnter", function(self) self.lit = true; PaintLink(self) end)
    b:SetScript("OnLeave", function(self) self.lit = false; PaintLink(self) end)
    b:SetScript("OnClick", function(self) if self.onClick then self.onClick(self) end end)
    return b
end

---------------------------------------------------------------------------
-- The list: rows of a fixed height under a header of sortable columns, drawing only the rows in view. spec: id (the
-- list's widths the player dragged its columns to are saved under it), rowHeight,
-- columns ({ key, title, width or fill, justify, noSort }), build(row, list) makes a row's parts once, paint(row,
-- entry, list) fills them, and onClick(entry, button, row), onDoubleClick(entry, row), onEnter(entry, row), onLeave,
-- dim(entry), empty (text with no rows), onSort(key, reverse) when a header is clicked, actions(row) when the
-- pointer reaches or leaves a row (row.over), key(entry) what the entry is (a listing's id, a player's name), so a
-- row showing the same one after a new search doesn't fade in again.
-- list.colX[key] and list.colW[key] say where each column sits, for build and paint.
-- A row is painted again only when its entry, the entry's rev, or the list's gen (list:Invalidate) changed. Each entry
-- keeps one row while it's in view, so scrolling paints only the rows coming into view.
---------------------------------------------------------------------------
local HEADER_H = 22
local List = {}

local function NewRow(list)
    local row = CreateFrame("Button", nil, list.area.child)
    row:SetHeight(list.rowHeight)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.tint = W.Tint(row, P.hover, K.TINT) -- made hidden
    row.tintShown = false
    row:SetScript("OnEnter", function(self)
        self.over = true
        list:PaintTint(self)
        if list.onEnter and self.entry then list.onEnter(self.entry, self) end
    end)
    row:SetScript("OnLeave", function(self)
        -- Still over it when the pointer went onto one of its buttons.
        self.over = self:IsMouseOver() and true or false
        list:PaintTint(self)
        if list.onLeave then list.onLeave(self.entry, self) end
    end)
    row:SetScript("OnClick", function(self, button)
        if not self.entry then return end
        local now = GetTime()
        if button == "LeftButton" and list.onDoubleClick and self.clickedAt and now - self.clickedAt < 0.35
            and self.clickedEntry == self.entry then
            self.clickedAt = nil
            list.onDoubleClick(self.entry, self)
            return
        end
        self.clickedAt, self.clickedEntry = now, self.entry
        if list.onClick then list.onClick(self.entry, button, self) end
    end)
    list.build(row, list)
    list.rows[#list.rows + 1] = row
    return row
end

function List:PaintTint(row)
    local selected = row.entry ~= nil and row.entry == self.selected
    local tint = selected and P.selected or row.over and P.hover
    if tint and tint ~= row.tintColor then
        row.tintColor = tint
        row.tint:SetFill(tint)
    end
    local lit = tint and true or false
    if row.tintShown ~= lit then
        row.tintShown = lit
        row.tint:SetShown(lit)
    end
    if self.actions then self.actions(row) end
end

-- Paints every row again on the next render: something they all show changed.
function List:Invalidate()
    self.gen = (self.gen or 0) + 1
    self:Render()
end

-- How long after the row before it each arriving row starts to fade in, and the most rows that wait for one another.
local ARRIVE_STAGGER, ARRIVE_MOST = 0.018, 14

local function HideRow(row)
    if row.entry ~= nil or row.visible ~= false then
        row.entry = nil
        row.visible = false
        row:Hide()
    end
end

-- The scroll area's size. Right after it's made the game may not have worked it out yet, so it's taken from the
-- list's own size then (the area fills the list, less the headers and the scroll bar).
function List:AreaSize()
    local width, height = self.area:GetWidth() or 0, self.area:GetHeight() or 0
    if width <= 1 or height <= 1 then
        width, height = (self:GetWidth() or 0) - 10, (self:GetHeight() or 0) - HEADER_H - 1
    end
    return width, height
end

-- The widths the player dragged this list's columns to, by column key (see K.FitColumns).
function List:SavedWidths(mode)
    if not self.id then return nil end
    local all = G.db.profile.columns
    if mode == "drop" then
        all[self.id] = nil
        return nil
    end
    local saved = all[self.id]
    if not saved and mode == "make" then
        saved = {}
        all[self.id] = saved
    end
    return saved
end

-- Column positions from the list's width, with the widths the player gave them (K.FitColumns).
function List:Layout()
    local width = self:AreaSize()
    if width <= 1 then return end
    local saved, dragCol, dragW = self:SavedWidths(), self.dragCol, self.dragW
    for i, c in ipairs(self.columns) do
        -- A header's least: its title inside the label's insets, and the sort arrow beside it.
        local need = 0
        if c.title and c.title ~= "" then
            need = ceil(K.TextWidth(self.headers[i].label)) + 12 + (c.noSort and 0 or 14)
        end
        c._min = K.ColumnMin(c, need)
        c._want = (c == dragCol and dragW) or (saved and saved[c.key]) or nil
    end
    K.FitColumns(self, width)
    for i, c in ipairs(self.columns) do
        local x, w = c.x, c.w
        self.colX[c.key], self.colW[c.key] = x, w
        local h = self.headers[i]
        h:ClearAllPoints()
        h:SetPoint("TOPLEFT", self, "TOPLEFT", x, 0)
        h:SetSize(w, HEADER_H)
    end
    if self.id then K.PlaceGrips(self, HEADER_H) end
    self.laidOut = width
    for _, row in ipairs(self.rows) do
        row.placedW = nil
        if self.place then self.place(row, self) end
    end
    self:PaintHeaders()
    self:Invalidate()
end

function List:PaintHeaders()
    for i, c in ipairs(self.columns) do
        local h = self.headers[i]
        local on = self.sortKey == c.key
        h.arrow:SetShown(on)
        if on then
            h.arrow:Point(self.sortReverse and "DOWN" or "UP")
            local label = h.label
            local title = label.GetUnboundedStringWidth and label:GetUnboundedStringWidth() or label:GetStringWidth()
            h.arrow:ClearAllPoints()
            if c.justify == "RIGHT" then
                h.arrow:SetPoint("RIGHT", h, "RIGHT", -floor(title + 9), 0)
            elseif c.justify == "CENTER" then
                h.arrow:SetPoint("LEFT", h, "CENTER", floor(title / 2 + 3), 0)
            else
                h.arrow:SetPoint("LEFT", h, "LEFT", floor(title + 9), 0)
            end
        end
    end
end

-- Makes the rows the view takes a few at a time, a frame apart, while what they'll show is on its way: made all at once
-- as it arrives, they're a stall in that frame.
local PREPARE = 2 -- rows a frame
local function PrepareRows(self)
    self.preparing = false
    if not self.laidOut or not self:IsVisible() then return end
    local _, height = self:AreaSize()
    local missing = floor(height / self.rowHeight) + 2 - #self.rows
    for _ = 1, min(missing, PREPARE) do
        local row = NewRow(self)
        if self.place then self.place(row, self) end
        HideRow(row)
    end
    if missing > PREPARE then self:Prepare() end
end
function List:Prepare()
    if self.preparing then return end
    self.preparing = true
    C_Timer.After(0, function() PrepareRows(self) end)
end

function List:Render()
    local entries, area = self.entries, self.area
    local width, height = self:AreaSize()
    if not self.laidOut or height <= 1 or self.rendering then return end
    self.rendering = true
    local rowH = self.rowHeight
    if self.contentHeight ~= #entries * rowH then
        self.contentHeight = #entries * rowH
        area:SetContentHeight(self.contentHeight)
    end
    local first = floor((area:GetVerticalScroll() or 0) / rowH)
    local count = max(0, min(floor(height / rowH) + 2, #entries - first))
    while #self.rows < count do
        local row = NewRow(self)
        if self.place then self.place(row, self) end
    end
    -- Entry k is drawn by row (k - 1) % n + 1, so it keeps its row while the list scrolls.
    local rows, n, gen = self.rows, #self.rows, self.gen
    for k = first + 1, first + count do
        local row, entry = rows[(k - 1) % n + 1], entries[k]
        local moved = row.entry ~= entry
        row.entry = entry
        local y = -(k - 1) * rowH
        if row.placedY ~= y then
            row.placedY = y
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", area.child, "TOPLEFT", 0, y)
        end
        if row.placedW ~= width then
            row.placedW = width
            row:SetWidth(width)
        end
        local alpha
        if moved or row.paintedRev ~= entry.rev or row.paintedGen ~= gen then
            row.paintedRev, row.paintedGen = entry.rev, gen
            self.paint(row, entry, self)
            alpha = self.dim and self.dim(entry) and 0.45 or 1
        end
        self:PaintTint(row)
        if not row.visible then
            row.visible = true
            row:Show()
        end
        local key = moved and self.arriving and (self.key and self.key(entry) or entry)
        if key and key ~= row.arrivedKey then
            -- A new set of rows (a search, a filter, a sort) fades in from the top, row after row.
            local step = k - first - 1
            row.arrivedKey, row.shownAlpha = key, alpha
            W.Arrive(row, (step < ARRIVE_MOST and step or ARRIVE_MOST) * ARRIVE_STAGGER, 0.2, alpha)
        elseif alpha and row.shownAlpha ~= alpha then
            row.shownAlpha = alpha
            W.CancelTween(row, "fade", false)
            row:SetAlpha(alpha)
        end
    end
    self.arriving = false
    for j = count, n - 1 do HideRow(rows[(first + j) % n + 1]) end
    local none = #entries == 0
    self.emptyText:SetShown(none and not self.loading)
    if self.loader then self.loader:SetShown(none and self.loading or false) end
    self.rendering = false
end

-- Shows these rows; keepScroll leaves the view where it is (the same rows, brought up to date). Otherwise the rows
-- that show another entry than before arrive.
function List:SetEntries(entries, keepScroll)
    self.entries = entries
    if not keepScroll then
        self.arriving = true
        self.area:ScrollTo(0)
    end
    self:Render()
end

function List:Redraw() self:Render() end

function List:SetEmpty(text)
    text = text or ""
    if self.emptyValue == text then return end
    self.emptyValue = text
    self.emptyText:SetText(text)
end

-- The spinner over an empty list. Drawn at the next render (SetEntries).
function List:SetLoading(on)
    on = on and true or false
    if self.loading == on then return end
    self.loading = on
    if on and not self.loader then
        self.loader = K.Loader(self)
        self.loader:SetPoint("CENTER", self.area)
    end
end

function List:SetSort(key, reverse)
    self.sortKey, self.sortReverse = key, reverse
    self:PaintHeaders()
end

function Win.List(parent, spec)
    local list = CreateFrame("Frame", nil, parent)
    for key, value in pairs(List) do list[key] = value end
    for key, value in pairs(spec) do list[key] = value end
    list.entries, list.rows, list.headers, list.colX, list.colW, list.grips = {}, {}, {}, {}, {}, {}
    -- Every column shows: the grips (K.PlaceGrips) read them as the columns shown.
    list.visible = list.columns
    list.gen = 0
    local divider = W.Fill(list, P.divider, "ARTWORK")
    divider:SetPoint("TOPLEFT", 0, -HEADER_H)
    divider:SetPoint("TOPRIGHT", -10, -HEADER_H)
    W.Line(divider)
    list.area = W.ScrollArea(list)
    list.area:SetPoint("TOPLEFT", 0, -(HEADER_H + 1))
    list.area:SetPoint("BOTTOMRIGHT", -10, 0)
    list.area.onScroll = function() list:Render() end
    list.area:SetScript("OnMouseWheel", function(self, delta)
        self:ScrollTo(self:GetVerticalScroll() - delta * list.rowHeight * 3)
    end)
    list.emptyText = K.Text(list, "GameFontDisable", P.muted, "CENTER")
    list.emptyText:SetPoint("TOPLEFT", list.area, "TOPLEFT", 20, -40)
    list.emptyText:SetPoint("TOPRIGHT", list.area, "TOPRIGHT", -20, -40)
    list.emptyText:SetText(spec.empty or "")
    list.emptyText:Hide()
    for i, column in ipairs(list.columns) do
        local h = CreateFrame("Button", nil, list)
        h.label = K.Text(h, "GameFontHighlightSmall", P.muted, column.justify)
        h.label:SetPoint("LEFT", 6, 0)
        h.label:SetPoint("RIGHT", -6, 0)
        h.label:SetText(column.title or "")
        h.arrow = W.Chevron(h, 10, P.accent)
        h.arrow:Hide()
        if not column.noSort then
            h:SetScript("OnEnter", function(self) W.Paint(self.label, P.bright) end)
            h:SetScript("OnLeave", function(self) W.Paint(self.label, P.muted) end)
            h:SetScript("OnClick", function()
                local reverse = false
                if list.sortKey == column.key then reverse = not list.sortReverse end
                list:SetSort(column.key, reverse)
                if list.onSort then list.onSort(column.key, reverse) end
            end)
        end
        list.headers[i] = h
    end
    list:SetScript("OnSizeChanged", function(self) self:Layout() end)
    list:SetScript("OnShow", function(self) self:Layout() end)
    return list
end

-- An activity's icon, cut round in a thin ring like the members' class icons: icon:SetActivity(id) shows it.
local function SetActivity(f, id)
    local path = id and G.ActivityIcon(id)
    if path == f.path then return end
    f.path = path
    if path then f.art:SetTexture(path) end
    f:SetShown(path ~= nil)
end
-- As a checkbox: in color with an accent ring and dot while picked, gray while not (in color while lit).
local function SetPicked(f, on, lit)
    local color = on or lit
    f.art:SetDesaturated(not color)
    f.art:SetAlpha(color and 1 or 0.55)
    W.Paint(f.ring, on and P.accent or lit and P.bright or P.line)
    if on and not f.dot then
        f.dot = W.Dot(f, 7, P.accent, nil, "OVERLAY", 2)
        f.dot:SetPoint("BOTTOMRIGHT", 1, -1)
    end
    if f.dot then f.dot:SetShown(on) end
end
function Win.ActivityIcon(parent, size)
    local f = CreateFrame("Frame", nil, parent)
    f:SetSize(size, size)
    f.art = f:CreateTexture(nil, "ARTWORK")
    f.art:SetAllPoints()
    f.art:SetTexCoord(0.1, 0.9, 0.1, 0.9)
    local mask = f:CreateMaskTexture()
    mask:SetAllPoints()
    mask:SetTexture("Interface\\CHARACTERFRAME\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
    f.art:AddMaskTexture(mask)
    f.ring = W.Ring(f, size, P.line, "OVERLAY")
    f.ring:SetPoint("CENTER")
    f.SetActivity = SetActivity
    f.SetPicked = SetPicked
    f:Hide()
    return f
end

-- A small icon button on a row: art is the icon's name in the Art folder, tip its tooltip.
local ROW_BUTTON, ROW_ICON = 24, 14
local function PaintRowButton(b)
    b.hover:SetShown(b.lit == true)
    W.Paint(b.icon, b.lit and P.bright or P.muted)
end
function Win.RowButton(parent, art, tip)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(ROW_BUTTON, ROW_BUTTON)
    b.hover = W.Dot(b, ROW_BUTTON, P.hover)
    b.hover:SetDrawLayer("BACKGROUND")
    b.hover:SetPoint("CENTER")
    b.icon = W.PixelIcon(b, W.ART .. art, ROW_ICON, P.muted)
    b.icon:SetPoint("CENTER")
    b.tipTitle = tip
    b:SetScript("OnEnter", function(self)
        self.lit = true
        PaintRowButton(self)
        W.ShowTooltip(self, self.tipTitle, nil, "ANCHOR_TOP")
    end)
    b:SetScript("OnLeave", function(self)
        self.lit = false
        PaintRowButton(self)
        W.HideTooltip(self)
    end)
    PaintRowButton(b)
    b:Hide()
    return b
end

-- A chip: a filter that turns on and off. onClick(chip) runs on a click; chip:SetOn(on) paints it. Painted as the
-- role toggles are (Win.Toggle, without an icon): a field with
-- 5-unit corners, the accent's wash and rim while on. tall: a toolbar's, as tall as the box and button beside it
-- (K.CONTROL_H) with body-size text; else the side panel's 24.
local function PaintChip(c)
    c.box:SetFill(c.on and P.wash or c.lit and P.buttonLit or P.field)
    c.box:SetRim(c.on and P.accent or c.lit and P.line or P.border)
    W.Paint(c.label, c.on and P.accent or c.lit and P.bright or P.body)
end
function Win.Chip(parent, text, onClick, tall)
    local c = CreateFrame("Button", nil, parent)
    c:SetHeight(tall and K.CONTROL_H or 24)
    c.box = K.Box(c, P.field, P.border, { radius = 5 })
    c.label = K.Text(c, tall and "GameFontHighlight" or "GameFontHighlightSmall", P.body, "CENTER")
    c.label:SetPoint("CENTER")
    c.label:SetText(text)
    c:SetWidth(floor(c.label:GetStringWidth() + (tall and 24 or 20)))
    c:SetScript("OnEnter", function(self)
        self.lit = true
        PaintChip(self)
        if self.tipTitle or self.tipText then W.ShowTooltip(self, self.tipTitle, self.tipText) end
    end)
    c:SetScript("OnLeave", function(self)
        self.lit = false
        PaintChip(self)
        W.HideTooltip(self)
    end)
    c:SetScript("OnClick", function(self) if onClick then onClick(self) end end)
    function c:SetOn(on)
        on = on and true or false
        if self.on == on then return end
        self.on = on
        PaintChip(self)
    end
    c.on = false
    PaintChip(c)
    return c
end

-- A button that toggles a filter: an icon and a label. art is the game's atlas, or with pixel one of the addon's
-- icons in the Art folder; color, if given, is the label's color while on. onClick(toggle) runs on a click;
-- toggle:SetOn(on) paints it. Laid out by Win.FillChips, which sets its width.
local TOGGLE_H, TOGGLE_ICON, TOGGLE_GAP, TOGGLE_PAD, CHIP_GAP = 24, 14, 4, 8, 4
local function PaintToggle(c)
    c.box:SetFill(c.on and P.wash or c.lit and P.buttonLit or P.field)
    c.box:SetRim(c.on and P.accent or c.lit and P.line or P.border)
    local lit = c.on or c.lit
    if c.pixel then
        W.Paint(c.icon, c.on and P.accent or lit and P.bright or P.muted)
    else
        c.icon:SetDesaturated(not lit)
        c.icon:SetAlpha(lit and 1 or 0.6)
    end
    W.Paint(c.label, c.on and (c.color or P.accent) or c.lit and P.bright or P.body)
end
local function Natural(c)
    return ceil(c.label:GetStringWidth()) + TOGGLE_ICON + TOGGLE_GAP + 2 * TOGGLE_PAD
end
function Win.Toggle(parent, art, pixel, text, color, onClick)
    local c = CreateFrame("Button", nil, parent)
    c:SetHeight(TOGGLE_H)
    c.box = K.Box(c, P.field, P.border, { radius = 5 })
    c.pixel = pixel
    if pixel then
        c.icon = W.PixelIcon(c, W.ART .. art, TOGGLE_ICON, P.muted)
    else
        c.icon = c:CreateTexture(nil, "ARTWORK")
        c.icon:SetSize(TOGGLE_ICON, TOGGLE_ICON)
        c.icon:SetAtlas(art)
    end
    c.icon:SetPoint("LEFT", TOGGLE_PAD, 0)
    c.label = K.Text(c, "GameFontHighlightSmall", P.body)
    c.label:SetPoint("LEFT", c.icon, "RIGHT", TOGGLE_GAP, 0)
    c.label:SetWordWrap(false)
    c.label:SetText(text)
    c.color = color
    c:SetScript("OnEnter", function(self) self.lit = true; PaintToggle(self) end)
    c:SetScript("OnLeave", function(self) self.lit = false; PaintToggle(self) end)
    c:SetScript("OnClick", function(self) onClick(self) end)
    function c:SetOn(on)
        on = on and true or false
        if self.on == on then return end
        self.on = on
        PaintToggle(self)
    end
    c.on = false
    PaintToggle(c)
    return c
end

-- One line of toggles from chips[from] to chips[to], stretched to fill width, their icons and labels centered.
local function FillLine(chips, from, to, used, parent, x, y, width)
    local count = 0
    for i = from, to do
        if chips[i]:IsShown() then count = count + 1 end
    end
    local extra = (width - used) / count
    for i = from, to do
        local c = chips[i]
        if c:IsShown() then
            local natural = Natural(c)
            local w = natural + extra
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
            c:SetWidth(w)
            c.icon:SetPoint("LEFT", floor(extra / 2) + TOGGLE_PAD, 0)
            x = x + w + CHIP_GAP
        end
    end
end

-- Toggles from (x, y) in parent, as many to a line as fit whole in width, each line stretched to fill it. Returns
-- the height used.
function Win.FillChips(chips, parent, x, y, width)
    local from, used, top = 1, 0, 0
    for i, c in ipairs(chips) do
        if c:IsShown() then
            local w = Natural(c)
            local need = used > 0 and used + CHIP_GAP + w or w
            if used > 0 and need > width then
                FillLine(chips, from, i - 1, used, parent, x, y - top, width)
                top = top + TOGGLE_H + CHIP_GAP
                from, need = i, w
            end
            used = need
        end
    end
    if used == 0 then return 0 end
    FillLine(chips, from, #chips, used, parent, x, y - top, width)
    return top + TOGGLE_H
end

-- Chips laid out left to right from (x, y) in parent, wrapping at width. Returns the height used.
function Win.FlowChips(chips, parent, x, y, width)
    local cx, cy, line = 0, 0, 20
    for _, c in ipairs(chips) do
        if c:IsShown() then
            local w = c:GetWidth()
            if cx > 0 and cx + w > width then
                cx, cy = 0, cy + line + 4
            end
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", parent, "TOPLEFT", x + cx, y - cy)
            cx = cx + w + 4
        end
    end
    return cy + line
end

-- The category pills a tab's toolbar starts with: rebuilt when the categories you can use change (they may not be
-- known yet when the window is first built, and a level can unlock one). holder:Choose(key) picks one.
function Win.CategoryPills(parent, onSelect)
    local holder = CreateFrame("Frame", nil, parent)
    holder:SetHeight(K.CONTROL_H)
    function holder:Update()
        local categories = G.Categories()
        local key = ""
        for _, c in ipairs(categories) do key = key .. c[1] .. "," end
        if key == self.key then return false end
        self.key = key
        if self.pills then self.pills:Hide() end
        local items = {}
        for _, c in ipairs(categories) do items[#items + 1] = { c[1], c[2] } end
        -- A click glides the pill there (K.Pills); the holder keeps what was picked for when it's rebuilt.
        self.pills = K.Pills(self, items, function(picked)
            self.value = picked
            onSelect(picked)
        end)
        self.pills:SetPoint("LEFT")
        self:SetWidth(max(1, self.pills:GetWidth()))
        if self.value then self.pills:Choose(self.value) end
        return true
    end
    function holder:Choose(key)
        self.value = key
        self.pills:Choose(key)
    end
    holder:Update()
    return holder
end

-- A small label over a group of filters.
function Win.Label(parent, text)
    local t = K.Text(parent, "GameFontHighlightSmall", P.header)
    t:SetText(text)
    return t
end

---------------------------------------------------------------------------
-- The window.
---------------------------------------------------------------------------
local EVENTS = {
    "LFG_LIST_SEARCH_RESULTS_RECEIVED", "LFG_LIST_SEARCH_FAILED", "LFG_LIST_SEARCH_RESULT_UPDATED",
    "LFG_LIST_AVAILABILITY_UPDATE", "LFG_LIST_ROLE_UPDATE", "LFG_LIST_ENTRY_CREATION_FAILED", "GROUP_ROSTER_UPDATE",
    "PLAYER_ROLES_ASSIGNED", "WHO_LIST_UPDATE", "PLAYER_LEVEL_UP",
}

local function OnEvent(_, event, ...)
    for _, tab in pairs(Tabs()) do
        if tab.OnEvent and tab.built then tab.OnEvent(event, ...) end
    end
end

local function PaintTab(b)
    local on = Win.current == b.key
    W.Paint(b.label, on and P.accent or b.lit and P.text or P.muted)
end

-- The tabs' row: the logo at 12 units in, the first tab 10 after it, then each tab 2 after the one before.
local LOGO_X, LOGO, FIRST_GAP, TAB_GAP = 12, 20, 10, 2

-- The accent line under the tab that's open: one line for all the tabs, gliding from tab to tab (W.Glide). Where a
-- tab sits is worked out from the row's layout, so it's right before the game has laid the title bar out.
local function SyncTabBar(glide)
    local bar = Win.tabBar
    if not Win.current then return bar:Hide() end
    local x = LOGO_X + LOGO + FIRST_GAP
    for _, key in ipairs(TAB_ORDER) do
        local b = Win.tabs[key]
        local w = b:GetWidth()
        if key == Win.current then
            local wasShown = bar:IsShown()
            bar:Show()
            return W.Glide(bar, "BOTTOMLEFT", x + 10, 0, w - 20, glide and wasShown, 0.18)
        end
        x = x + w + TAB_GAP
    end
end

-- A word beside a tab's name, such as "Listed"; nil takes it away.
function Win.SetBadge(key, text)
    local b = Win.tabs and Win.tabs[key]
    if not b or b.badgeText == text then return end
    b.badgeText = text
    if text and not b.badge then
        b.badge = W.Badge(b)
        b.badge:SetPoint("LEFT", b.label, "RIGHT", 5, 0)
    end
    if b.badge then b.badge:SetText(text or "") end
    local extra = text and (b.badge:GetWidth() + 5) or 0
    b.label:ClearAllPoints()
    b.label:SetPoint("CENTER", -extra / 2, 0)
    b:SetWidth(b.plainWidth + extra)
    -- A wider or narrower tab moves the ones after it, and the line under the open one with them.
    if Win.tabBar then SyncTabBar(false) end
end

local function BuildTabs(head)
    Win.tabs = {}
    local previous = head.logo
    for i, key in ipairs(TAB_ORDER) do
        local b = CreateFrame("Button", nil, head)
        b.key = key
        b:SetHeight(HEAD)
        b.label = K.Text(b, "GameFontNormal", P.muted, "CENTER")
        b.label:SetPoint("CENTER")
        b.label:SetText(TAB_NAMES[key])
        b.plainWidth = floor(b.label:GetStringWidth() + 28)
        b:SetWidth(b.plainWidth)
        b:SetScript("OnClick", function() Win.Select(key) end)
        b:SetScript("OnEnter", function(self) self.lit = true; PaintTab(self) end)
        b:SetScript("OnLeave", function(self) self.lit = false; PaintTab(self) end)
        b:SetPoint("LEFT", previous, "RIGHT", i == 1 and FIRST_GAP or TAB_GAP, 0)
        previous = b
        Win.tabs[key] = b
    end
    Win.tabBar = W.Fill(head, P.accent, "OVERLAY")
    Win.tabBar:SetHeight(2)
    Win.tabBar:Hide()
end

-- Where the window opens until it's dragged (W.Movable keeps where it's left).
local function Home(f) f:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 40, -110) end
local function Profile() return G.db.profile end
-- Set by Build (W.Movable).
local Place

local function EffectiveScale()
    return ns.OwnWindowScale(G.db.profile) or W.MainScale()
end

function Win.Apply()
    local p = G.db.profile
    local f = Win.frame
    local s = EffectiveScale()
    f:SetScale(s)
    local width = min(p.width, (UIParent:GetWidth() or p.width) / s - 30)
    local height = min(p.height, (UIParent:GetHeight() or p.height) / s - 60)
    f:SetSize(max(MIN_W, width), max(MIN_H, height))
    Place()
    if Win.options then Win.options:Sync() end
    for _, tab in pairs(Tabs()) do
        if tab.built and tab.Apply then tab.Apply() end
    end
end

local function Sized(width, height)
    local p = G.db.profile
    p.width, p.height = width, height
    Win.Apply()
end

local function Build()
    K = ns.SuperAuctionHouse.Kit
    P = K.Palette()
    Win.K, Win.P = K, P
    local f = CreateFrame("Frame", "HSTGroupFinder", UIParent)
    Win.frame = f
    f:Hide()
    f:SetFrameStrata("HIGH")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function() end)
    W.Fill(f, P.window):SetAllPoints()
    W.Border(f, P.border)
    tinsert(UISpecialFrames, "HSTGroupFinder")

    local head, _, settings = W.WindowHead(f, nil, { cog = "GroupFinder", colors = P })
    Place = W.Movable(f, head, { profile = Profile, home = Home })
    BuildTabs(head)
    -- What's set now and then sits in the window's options, as in every window, so the title bar keeps to its tabs.
    Win.options = W.WindowOptions(f, head, settings, {
        tip = "Scale, lock position, or open the game's own window.",
        actions = {
            { text = "Open the game's window", onClick = function()
                G.ShowGameWindow(Win.current == "who" and 3 or Win.current == "find" and 2 or 1)
            end },
        },
        scale = {
            min = 0.6, max = 1.5,
            get = EffectiveScale,
            isCustom = function() return G.db.profile.scaleOverride == true end,
            set = function(s)
                G.db.profile.scale = s
                G.db.profile.scaleOverride = true
                Win.Apply()
                HST:RefreshSettings()
            end,
            reset = function()
                G.db.profile.scaleOverride = false
                Win.Apply()
                HST:RefreshSettings()
            end,
        },
        switches = {
            { text = "Lock position", get = function() return G.db.profile.locked == true end,
                set = function(on)
                    G.db.profile.locked = on
                    HST:RefreshSettings()
                end },
        },
        resetPosition = function()
            local p = G.db.profile
            p.posX, p.posY = nil, nil
            Place()
        end,
    })
    W.OnMainScale(function()
        -- A turned-off tweak costs nothing: Apply re-filters and sorts every listing into a window nobody can see.
        if Win.frame and G:IsEnabled() and not G.db.profile.scaleOverride then Win.Apply() end
    end)

    local foot = CreateFrame("Frame", nil, f)
    W.Inside(foot, f, "BOTTOMLEFT", "BOTTOMRIGHT")
    foot:SetHeight(FOOT)
    W.Movable(f, foot)
    W.Fill(foot, P.titlebar, "BACKGROUND", 1):SetAllPoints()
    local footRule = W.Fill(foot, P.border, "ARTWORK")
    footRule:SetPoint("TOPLEFT")
    footRule:SetPoint("TOPRIGHT")
    W.Line(footRule)
    local counts = CreateFrame("Frame", nil, foot)
    counts:SetSize(1, 1)
    counts:SetPoint("LEFT", 12, 0)
    counts:Hide()
    counts.groups = K.Text(counts, "GameFontHighlightSmall", P.text)
    counts.groups:SetPoint("LEFT")
    counts.groupsWord = K.Text(counts, "GameFontHighlightSmall", P.muted)
    counts.groupsWord:SetPoint("LEFT", counts.groups, "RIGHT")
    counts.players = K.Text(counts, "GameFontHighlightSmall", P.text)
    counts.players:SetPoint("LEFT", counts.groupsWord, "RIGHT")
    counts.playersWord = K.Text(counts, "GameFontHighlightSmall", P.muted)
    counts.playersWord:SetPoint("LEFT", counts.players, "RIGHT")
    Win.counts = counts
    Win.status = K.Text(foot, "GameFontHighlightSmall", P.muted)
    Win.status:SetPoint("LEFT", 12, 0)
    Win.status:SetPoint("RIGHT", -30, 0)
    Win.status:SetWordWrap(false)
    Win.counted = false
    Win.footLink = Win.Link(foot, "")
    Win.footLink:SetPoint("RIGHT", -30, 0)
    Win.footLink:Hide()
    W.ResizeGrip(f, { minW = MIN_W, minH = MIN_H, maxW = MAX_W, maxH = MAX_H, colors = P,
        locked = function() return G.db.profile.locked == true end, onSized = Sized })

    Win.body = CreateFrame("Frame", nil, f)
    Win.body:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -1)
    Win.body:SetPoint("BOTTOMRIGHT", foot, "TOPRIGHT", 0, 1)
    Win.pages = {}

    f:SetScript("OnEvent", OnEvent)
    -- Hiding the whole UI (Alt+Z, a cinematic) fires OnHide with the window still shown, and it must not act then:
    -- the tabs would hand back the game's note box and stop the "Listed for" ticker without ever being shown again.
    f:SetScript("OnShow", function(self)
        for _, event in ipairs(EVENTS) do pcall(self.RegisterEvent, self, event) end
        -- Shown again after the UI was hidden (Alt+Z, a cinematic): the window never closed, so it doesn't open.
        if not self.hstOpen then
            self.hstOpen = true
            PlaySound(SOUNDKIT.IG_CHARACTER_INFO_OPEN)
        end
    end)
    f:SetScript("OnHide", function(self)
        if self:IsShown() then return end
        self.hstOpen = nil
        self:UnregisterAllEvents()
        for _, tab in pairs(Tabs()) do
            if tab.built and tab.Hidden then tab.Hidden() end
        end
        PlaySound(SOUNDKIT.IG_CHARACTER_INFO_CLOSE)
    end)
    Win.Apply()
    W.OnTheme(function()
        if Win.frame then
            for _, b in pairs(Win.tabs) do PaintTab(b) end
            SyncTabBar(false)
        end
    end)
end

-- Shows a tab, building it the first time.
function Win.Select(key)
    if not Win.frame then Build() end
    local tabs = Tabs()
    local wasShown = Win.frame:IsShown()
    if not wasShown then Win.frame:Show() end
    if Win.current == key then
        -- Opening again on the tab it was left on.
        if not wasShown and tabs[key].Shown then tabs[key].Shown() end
        return
    end
    local old = Win.current and tabs[Win.current]
    if old and Win.pages[Win.current] then
        Win.pages[Win.current]:Hide()
        if old.Hidden then old.Hidden() end
    end
    Win.current = key
    if key ~= "who" then G.db.char.lastTab = key end
    local page = Win.pages[key]
    local tab = tabs[key]
    if not page then
        page = CreateFrame("Frame", nil, Win.body)
        page:SetAllPoints()
        -- Kept only once built: a build that fails is tried again the next time the tab opens.
        tab.Build(page)
        Win.pages[key] = page
        tab.built = true
    end
    page:Show()
    -- Another tab, chosen while the window was open: its page fades in as the line glides to its tab.
    if wasShown then W.FadeIn(page, 0.12, 0.5) end
    Win.Status("")
    if tab.Shown then tab.Shown() end
    for _, b in pairs(Win.tabs) do PaintTab(b) end
    SyncTabBar(wasShown)
end

-- Opens the window on a tab (the last one used unless given). fromInput: a key press or a click opened it, so Find
-- may search right away.
function Win.Open(key, fromInput)
    HST:EnsureCharacterKey() -- the tabs show this character's picks
    if not Win.frame then Build() end
    -- A scale set while the tweak was off was not applied then: this window takes it now. Compared loosely, since
    -- the game keeps a frame's scale as a short float and 0.9 never comes back as 0.9.
    local want = EffectiveScale()
    local has = Win.frame:GetScale() or want
    if not G.db.profile.scaleOverride and (has - want > 0.001 or want - has > 0.001) then Win.Apply() end
    Win.fromInput = fromInput
    Win.Select(key or Win.current or G.db.char.lastTab)
    Win.frame:Show()
    W.FadeIn(Win.frame, 0.14, 0.35)
    Win.frame:Raise()
    Win.ListingChanged()
    Win.fromInput = nil
end

function Win.Close()
    local f = Win.frame
    if not f or not f:IsShown() then return end
    -- Closed while the UI itself is hidden (Alt+Z, a cinematic), the frame is already invisible, so hiding it
    -- changes nothing and no OnHide comes: the tabs would keep the game's note box and its ticker would run on.
    -- The teardown is run here instead, by the same handler.
    local visible = f:IsVisible()
    f:Hide()
    if not visible then
        local onHide = f:GetScript("OnHide")
        if onHide then onHide(f) end
    end
end

-- Your listing changed (or the window opened): the My Listing tab's badge and page follow.
function Win.ListingChanged()
    if not Win.frame then return end
    Win.SetBadge("listing", G.Listed() and "Listed" or nil)
    if G.Listing.built then G.Listing.RefreshSoon() end
end
