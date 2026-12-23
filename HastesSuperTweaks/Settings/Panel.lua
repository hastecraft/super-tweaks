-- The settings window: a sidebar with search and the categories, an overview of all modules, and each
-- module's settings page beside a live preview of what its settings change; Profiles and About. The window can be
-- moved, resized and scaled, and opens the way it was left.
-- Settings pages are rendered from options trees (AceConfig-style tables) supplied by the modules.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local HST, W = ns.HST, ns.Widgets
local C = W.C
local P = { pages = {}, nav = {}, rows = {}, results = {}, headers = {}, tabs = {}, chips = {}, stages = {}, lives = {} }
HST.settingsPanel = P

local TITLE, SIDEBAR, PAD, GAP = 40, 216, 16, 16
local NAV_ROW, MODULE_ROW, RESULT_ROW = 30, 34, 40
local MIN_W, MIN_H, DEFAULT_W, DEFAULT_H = 860, 500, 1140, 680
-- The sidebar can be dragged between these widths (SIDEBAR is its default), as far as the main area keeps the width it
-- has in the smallest window. The least is raised to fit the row along its bottom (P.sidebarLeast).
local SIDEBAR_LEAST, SIDEBAR_MOST = 170, 400
-- Between the About button and the first web link, at the narrowest.
local LINKS_GAP = 12
-- The path of a tweak's Essentials page, which isn't in its options (see P:Essentials).
local ESSENTIALS = "essentials"
-- The overview's details pane, a share of the main area within these widths.
local DETAIL_LEAST, DETAIL_MOST = 240, 300
local MIN_SCALE, MAX_SCALE = 0.6, 1.5
-- Settings sections at least this wide lay out eligible controls in a clean 2-column striped grid.
local TWO_COL_INNER = 520
-- Room right of a scroll area for its thumb.
local SCROLLBAR = 12
-- The live preview: beside the settings, or above them for wide previews (a share of the window between these sizes).
local SIDE_LEAST, SIDE_MOST, TOP_LEAST, TOP_MOST = 260, 380, 92, 192
-- The box over a tweak that's off: its padding, its width, the height of the tweak's preview in it, and the size of its
-- struck-through logo (over the dimmed preview, or above the title without one).
local OFF_PAD, OFF_WIDTH, OFF_PREVIEW, OFF_ICON = 20, 460, 190, 56
-- Round boxes inside cards are a little less round; round hover and selection tints in lists are this round.
local INNER, TINT = { radius = 6 }, { radius = 6 }

-- How the window was left, saved account-wide: size, scale, place, sidebar width and whether previews show.
local function State()
    local global = HST.db.global
    local state = global.window
    if not state then
        state = {}
        global.window = state
    end
    return state
end

local function Clamp(value, low, high) return math.max(low, math.min(high, value)) end

-- Tweaks pinned to the top of the sidebar, by name in the order pinned, saved account-wide.
local function Pinned()
    local global = HST.db.global
    global.pinned = global.pinned or {}
    return global.pinned
end

local function PinIndex(key)
    for i, name in ipairs(Pinned()) do if name == key then return i end end
end

-- The Pinned category's key, beside the categories' (HST.categories).
local PINNED = "pinned"

-- How many pinned tweaks there are, and how many are on. A pin left by a tweak since renamed or removed is kept,
-- not counted.
local function PinnedCount()
    local on, count = 0, 0
    for _, key in ipairs(Pinned()) do
        local module = HST:GetModule(key, true)
        if module and module.info then
            count = count + 1
            if module:IsEnabled() then on = on + 1 end
        end
    end
    return on, count
end

---------------------------------------------------------------------------
-- Options-tree helpers. Like AceConfigDialog, the deepest group or option in
-- the path that defines `disabled` or `hidden` decides.
---------------------------------------------------------------------------
local function Resolve(value, info, ...)
    if type(value) == "function" then return value(info, ...) end
    return value
end

local function Inherited(chain, member)
    for i = #chain, 1, -1 do
        local value = chain[i][member]
        if value ~= nil then return value end
    end
end

local function Extend(chain, option)
    local copy = { unpack(chain) }
    copy[#copy + 1] = option
    return copy
end

local function Disabled(chain, info) return Resolve(Inherited(chain, "disabled"), info) and true or false end

-- Whether a setting on a page (chain starting with the page) is hidden, by itself or a section it's in. The page's own
-- `hidden` only takes away its tab (see Pages): a page opened anyway shows its settings.
local function Hidden(chain, info)
    for i = #chain, 2, -1 do
        local value = chain[i].hidden
        if value ~= nil then return Resolve(value, info) end
    end
end

-- Whether a setting, a section it's in or its page is hidden: a hidden section hides its settings on the page whatever
-- they say themselves, and the search goes by the same.
local function HiddenAnywhere(chain, info)
    for i = #chain, 1, -1 do
        if Resolve(chain[i].hidden, info) then return true end
    end
    return false
end

-- Whether a setting's `hidden` (its own, or a section's it's in) is decided as settings change, by a function, rather
-- than fixed: such a setting is built anyway, and shown or hidden as its page is refreshed.
local function HidesLater(chain)
    for i = #chain, 2, -1 do
        local value = chain[i].hidden
        if value ~= nil then return type(value) == "function" end
    end
    return false
end

local function Sorted(args)
    local list = {}
    for key, option in pairs(args or {}) do list[#list + 1] = { key = key, option = option } end
    table.sort(list, function(a, b)
        local oa, ob = a.option.order or 100, b.option.order or 100
        if oa ~= ob then return oa < ob end
        return a.key < b.key
    end)
    return list
end

local function IsPage(option) return option.type == "group" and not option.inline end

-- Child pages of a group, in order; a page whose `hidden` says so is left out (until a setting shows it).
local function Pages(group)
    local list = {}
    for _, entry in ipairs(Sorted(group.args)) do
        local o = entry.option
        if IsPage(o) and not Resolve(o.hidden, { option = o, key = entry.key }) then list[#list + 1] = entry end
    end
    return list
end

-- Whether a group's pages, or pages under them, can change while it shows: a page `hidden` or named by a function.
-- The tabs of a module whose pages can't are only built when it opens (see P:Refresh).
local function PagesChange(group)
    for _, o in pairs(group.args or {}) do
        if IsPage(o) and (type(o.hidden) == "function" or type(o.name) == "function" or PagesChange(o)) then return true end
    end
    return false
end

StaticPopupDialogs.HASTES_SUPER_TWEAKS_CONFIRM = {
    text = "%s", button1 = YES or "Yes", button2 = NO or "No",
    OnAccept = function(_, run) run() end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

-- Runs `run` directly, or after the option's confirmation (true, a string, or a function returning one). A
-- confirmation accepted after the profile changed does nothing: it was asked about the profile before.
local function Confirm(option, chain, info, run, ...)
    local confirm = Inherited(chain, "confirm")
    if type(confirm) == "function" then confirm = confirm(info, ...) end
    if not confirm then return run() end
    local text = type(confirm) == "string" and confirm or option.confirmText
    if not text then
        text = Resolve(option.name, info)
        local desc = Resolve(option.desc, info)
        if desc then text = text .. "\n\n" .. desc end
    end
    local generation = HST.profileGeneration
    StaticPopup_Show("HASTES_SUPER_TWEAKS_CONFIRM", text, nil, function() if HST.profileGeneration == generation then run() end end)
end

local function FormatNumber(option, value)
    if option.isPercent then return string.format("%d%%", math.floor(value * 100 + 0.5)) end
    if (option.step or 1) < 1 then return (string.format("%.2f", value):gsub("0+$", ""):gsub("%.$", "")) end
    return tostring(math.floor(value + 0.5))
end

-- Modules without settings have no page: their switch is all there is.
local function HasPage(module) return module.info.options ~= nil end

-- Turns a module on or off, as clicking its switch does. quiet: a switch was clicked, and it played the sound.
local function Flip(module, quiet)
    if module.info.unavailable then return end
    local on = not module:IsEnabled()
    if not quiet then W.Play(on and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF") end
    HST:SetFeatureEnabled(module:GetName(), on)
end

-- A setting's current value as a short text, for search results and the details pane. info: the search index entry
-- or details pane item it's for, which has the option and its key.
local function ValueText(o, info)
    if o.type == "range" then return FormatNumber(o, o.get(info)) end
    if o.type == "select" then
        local value = o.get(info)
        local values = Resolve(o.values, info) or {}
        return value ~= nil and tostring(values[value] or value) or nil
    end
    if o.type == "input" then
        local text = o.get(info)
        text = text and text:gsub("%s+", " ")
        return text and text ~= "" and (#text > 18 and (text:sub(1, 16) .. "...") or text) or nil
    end
    if o.type == "items" then
        local count = 0
        for _, v in pairs(o.get(info) or {}) do if v then count = count + 1 end end
        return count .. (count == 1 and " item" or " items")
    end
end

local function CategoryName(key)
    for _, category in ipairs(HST.categories) do
        if category.key == key then return category.name end
    end
    return key
end

---------------------------------------------------------------------------
-- Controls. Each builder returns a control with Refresh(), and Layout(width)
-- returning its height. A control is disabled by its option, or by gate()
-- (its module being off).
---------------------------------------------------------------------------
local Build = {}

-- Writes an option's value.
local function Write(o, info, ...)
    o.set(info, ...)
    P:Refresh()
end

local function Bind(c, o, chain, info, gate)
    c.option, c.chain, c.info, c.gate = o, chain, info, gate
    return c
end

local function IsOff(c) return (c.gate ~= nil and c.gate()) or Disabled(c.chain, c.info) end

-- The control's label and description, from its option.
local function Texts(c) W.SetTexts(c, Resolve(c.option.name, c.info), Resolve(c.option.desc, c.info)) end

function Build.toggle(parent, o, chain, info, gate)
    local c = Bind(W.ToggleRow(parent), o, chain, info, gate)
    c.onToggle = function(value) Write(o, info, value) end
    function c:Refresh()
        Texts(self)
        self:SetValue(o.get(info), IsOff(self))
    end
    return c
end

function Build.range(parent, o, chain, info, gate)
    local c = Bind(W.SliderRow(parent), o, chain, info, gate)
    local step = o.step or 1
    c:Setup(o.min, o.max, step)
    local function set(value)
        value = o.min + math.floor((value - o.min) / step + 0.5) * step
        value = tonumber(string.format("%.4f", Clamp(value, o.min, o.max)))
        if value ~= o.get(info) then Write(o, info, value) end
    end
    c.onChange = set
    -- A value typed into the box: "125%" or "125" on a percent setting is 1.25.
    c.onText = function(text)
        local number = tonumber((text:gsub("[%%%s]", "")))
        if not number or IsOff(c) then return c:Refresh() end
        set(o.isPercent and number / 100 or number)
    end
    function c:Refresh()
        Texts(self)
        local value = o.get(info)
        self:SetValue(value, FormatNumber(o, value), IsOff(self))
    end
    return c
end

function Build.select(parent, o, chain, info, gate)
    local c = Bind(W.DropdownRow(parent), o, chain, info, gate)
    c.getEntries = function()
        local values = Resolve(o.values, info) or {}
        local order = Resolve(o.sorting, info)
        if not order then
            order = {}
            for key in pairs(values) do order[#order + 1] = key end
            table.sort(order, function(a, b) return tostring(values[a]) < tostring(values[b]) end)
        end
        return values, order
    end
    c.getValue = function() return o.get(info) end
    c.onSelect = function(key) Confirm(o, chain, info, function() Write(o, info, key) end, key) end
    if o.mediaKind == "font" then
        c.fontFor = function(key) return key ~= "" and HST.LSM:Fetch("font", key, true) or nil end
    end
    -- Every change refreshes the page; the menu is only rebuilt when what it shows changed. Choices given as the
    -- same tables as last time are unchanged: fixed lists, and media lists, which are new tables only once media
    -- is added (ns.MediaChoices).
    function c:Refresh()
        Texts(self)
        local value, values, order = o.get(info), Resolve(o.values, info) or {}, Resolve(o.sorting, info)
        local text, off = value == nil and "Select..." or values[value] or tostring(value), IsOff(self)
        if text == self.shownText and off == self.shownOff and values == self.shownValues and order == self.shownOrder then return end
        self.shownText, self.shownOff, self.shownValues, self.shownOrder = text, off, values, order
        self:SetValue(text, off)
    end
    return c
end

function Build.color(parent, o, chain, info, gate)
    local c = Bind(W.ColorRow(parent), o, chain, info, gate)
    c.hasAlpha = o.hasAlpha
    c.onChange = function(...) Write(o, info, ...) end
    function c:Refresh()
        Texts(self)
        local r, g, b, a = o.get(info)
        self:SetValue(r, g, b, a, IsOff(self))
    end
    return c
end

-- o.live: what's typed or pasted is set as it changes, with no Enter (text that buttons beside it act on).
-- o.multiline: a box that many lines tall (true: 3) for long text.
function Build.input(parent, o, chain, info, gate)
    local onEdit = o.live and function(text) o.set(info, text); P:RefreshPage() end or nil
    local row = o.multiline and W.TextAreaRow(parent, tonumber(o.multiline), onEdit)
        or W.InputRow(parent, o.width == "full", onEdit)
    local c = Bind(row, o, chain, info, gate)
    c.onCommit = function(text)
        local valid = true
        if o.validate then valid = o.validate(info, text) end
        if valid ~= true then
            HST:Print(type(valid) == "string" and valid or "That value isn't valid.")
            return c:Refresh()
        end
        Confirm(o, chain, info, function() Write(o, info, text) end, text)
    end
    function c:Refresh()
        Texts(self)
        self:SetValue(o.get(info), IsOff(self))
    end
    return c
end

-- A button; buttons next to each other in a section share a row (ButtonBar). Its description is its tooltip.
function Build.execute(parent, o, chain, info, gate)
    local c = Bind(W.Button(parent), o, chain, info, gate)
    c:SetScript("OnClick", function()
        Confirm(o, chain, info, function() o.func(info); P:Refresh() end)
    end)
    function c:Refresh()
        local name = Resolve(o.name, info)
        self.tipTitle, self.tipText = name, Resolve(o.desc, info)
        if name ~= self.shownName then
            self.shownName = name
            self.label:SetText(name)
            self:Fit(110)
        end
        self:SetDisabled(IsOff(self))
    end
    return c
end

function Build.description(parent, o, chain, info)
    local c = CreateFrame("Frame", nil, parent)
    c.text = W.Text(c, o.fontSize == "medium" and "GameFontHighlight" or "GameFontHighlightSmall", C.body)
    c.text:SetPoint("TOPLEFT", 2, -6)
    c.text:SetSpacing(3)
    function c:Refresh()
        local text = Resolve(o.name, info) or ""
        if text == self.shown then return end
        -- A text that changes may take more or fewer lines.
        self.resized = self.shown ~= nil
        self.shown = text
        self.text:SetText(text)
    end
    function c:Layout(width)
        self.text:SetWidth(width - 4)
        return math.max(16, self.text:GetStringHeight() + 12)
    end
    c:Refresh()
    return c
end

---------------------------------------------------------------------------
-- Patch notes (PatchNotes.lua): what reads a note, links one to its tweak, and the New Patch Dot switch for the page
-- header. The page itself is Build.notes, further down.
---------------------------------------------------------------------------
-- A color as a text escape, to color part of a text.
local Hex = ns.ColorCode

-- The module a highlight or change leads to, when it names one this addon has.
local function NoteModule(note)
    return type(note) == "table" and note.module and HST:GetModule(note.module, true) or nil
end

local function NoteText(note) return type(note) == "table" and (note.text or note[1]) or note end

-- Makes b open the note's module's settings when clicked (at note.path, flashing note.setting); lit(b, on) paints
-- it while pointed at.
local function LinkNote(b, note, module, lit)
    b:SetScript("OnClick", function()
        W.Play("IG_MAINMENU_OPTION")
        P:OpenModule(note.module, note.path, note.setting)
    end)
    b:SetScript("OnEnter", function(self)
        lit(self, true)
        W.ShowTooltip(self, module.info.name, nil, "ABOVE")
    end)
    b:SetScript("OnLeave", function(self)
        lit(self, false)
        W.HideTooltip(self)
    end)
end

-- The New Patch Dot switch and its label, as one button; toggle:Refresh() shows the setting.
local function NotesDotToggle(parent)
    local tip = HST.NOTES_DOT_TIP
    local toggle = CreateFrame("Button", nil, parent)
    toggle:SetHeight(24)
    local switch = W.Switch(toggle)
    switch:SetPoint("RIGHT", -2, 0)
    switch.tipTitle, switch.tipText = "New Patch Dot", tip
    local label = W.Text(toggle, "GameFontHighlight", C.text, "RIGHT")
    label:SetPoint("RIGHT", switch, "LEFT", -8, 0)
    label:SetText("New Patch Dot")
    toggle:SetWidth(math.ceil(label:GetStringWidth()) + 8 + switch:GetWidth() + 2)
    local function set(on)
        HST:SetNotesDot(on)
        toggle:Refresh()
        P:PaintPip()
    end
    local function lit(on)
        switch:SetLit(on)
        W.Paint(label, on and C.bright or C.text)
    end
    switch.onClick = set
    switch.onEnter = function() lit(true) end
    switch.onLeave = function() lit(false) end
    toggle:SetScript("OnClick", function()
        W.Play(switch.on and "IG_MAINMENU_OPTION_CHECKBOX_OFF" or "IG_MAINMENU_OPTION_CHECKBOX_ON")
        set(not switch.on)
    end)
    toggle:SetScript("OnEnter", function(self) lit(true); W.ShowTooltip(self, "New Patch Dot", tip) end)
    toggle:SetScript("OnLeave", function(self) lit(false); W.HideTooltip(self) end)
    function toggle:Refresh() switch:SetOn(HST:NotesDotOn(), true) end
    return toggle
end

-- A titled grid of items: o.get returns a set of item IDs. Dropping an item on the grid, or clicking it while holding
-- one, adds it (o.add(info, itemID)); right-clicking an item takes it off (o.remove(info, itemID)). Longer lists scroll
-- with the mouse wheel, a row at a time; past either end, and for lists that fit, the wheel scrolls the page. As many
-- columns as fit the width.
local ITEM_SLOT, ITEM_GAP = 30, 4
local function ItemIcon(itemID)
    local icon = select(5, C_Item.GetItemInfoInstant(itemID))
    return icon or "Interface\\Icons\\INV_Misc_QuestionMark"
end
function Build.items(parent, o, chain, info, gate)
    local c = Bind(CreateFrame("Frame", nil, parent), o, chain, info, gate)
    c.title = W.Text(c, "GameFontHighlight", C.text)
    c.title:SetPoint("TOPLEFT", 2, -8)
    local rows = o.rows or 2
    c.columns = 2
    local box = CreateFrame("Frame", nil, c)
    box:SetPoint("TOPLEFT", 0, -28)
    box:SetPoint("TOPRIGHT", 0, -28)
    box:SetHeight(rows * (ITEM_SLOT + ITEM_GAP) + ITEM_GAP)
    W.Box(box, C.field, C.border, INNER)
    c.hint = W.Text(box, "GameFontDisableSmall", C.header)
    c.hint:SetPoint("TOPLEFT", ITEM_SLOT + ITEM_GAP * 4, -ITEM_GAP - ITEM_SLOT / 2 + 6)
    c.hint:SetText("Drop an item here, or click + while holding one.")
    c.offset, c.list, c.slots = 0, {}, {}
    local function add()
        local kind, itemID = GetCursorInfo()
        if kind ~= "item" or not itemID or c.off then return false end
        ClearCursor()
        o.add(info, itemID)
        P:Refresh()
        return true
    end
    local function scroll(_, delta)
        local hidden = math.ceil((#c.list + 1) / c.columns) - rows
        local offset = Clamp(c.offset - delta, 0, math.max(0, hidden))
        if offset == c.offset then
            local area = P.pageArea
            return area:GetScript("OnMouseWheel")(area, delta)
        end
        c.offset = offset
        c:Refresh()
    end
    box:EnableMouse(true)
    box:EnableMouseWheel(true)
    box:SetScript("OnMouseWheel", scroll)
    box:SetScript("OnReceiveDrag", add)
    box:SetScript("OnMouseUp", add)
    local function slot(i)
        local s = c.slots[i]
        if s then return s end
        s = CreateFrame("Button", nil, box)
        c.slots[i] = s
        s:SetSize(ITEM_SLOT, ITEM_SLOT)
        W.Fill(s, C.pane):SetAllPoints()
        s.SetBorderColor = W.Border(s, C.line)
        s.icon = s:CreateTexture(nil, "ARTWORK")
        W.Inside(s.icon, s)
        s.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
        s.plus = W.Text(s, "GameFontNormalLarge", C.header, "CENTER")
        s.plus:SetPoint("CENTER", 0, 1)
        s.plus:SetText("+")
        s:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        s:SetScript("OnReceiveDrag", add)
        s:SetScript("OnMouseWheel", scroll)
        s:SetScript("OnClick", function(self, button)
            if add() or c.off then return end
            if button == "RightButton" and self.itemID then
                GameTooltip:Hide()
                o.remove(info, self.itemID)
                P:Refresh()
            elseif o.ordered and self.itemID then
                o.move(info, self.itemID)
                P:Refresh()
            end
        end)
        s:SetScript("OnEnter", function(self)
            self.SetBorderColor(C.accent)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            if self.itemID then
                GameTooltip:SetItemByID(self.itemID)
                if o.ordered then
                    GameTooltip:AddLine("Click to move it up the list.", C.body[1], C.body[2], C.body[3], true)
                end
                GameTooltip:AddLine("Right-click to take it off this list.", C.body[1], C.body[2], C.body[3], true)
            else
                GameTooltip:SetText("Add an item", 1, 1, 1, 1, true)
                GameTooltip:AddLine("Click here while holding an item, or drop one on this list.", C.body[1], C.body[2], C.body[3], true)
            end
            GameTooltip:Show()
        end)
        s:SetScript("OnLeave", function(self)
            self.SetBorderColor(C.line)
            if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
        end)
        return s
    end
    function c:Layout(width)
        local columns = math.max(2, math.floor((width - ITEM_GAP) / (ITEM_SLOT + ITEM_GAP)))
        if columns ~= self.columns or #self.slots == 0 then
            self.columns = columns
            for i = 1, rows * columns do
                local s = slot(i)
                s:ClearAllPoints()
                s:SetPoint("TOPLEFT", ITEM_GAP + (i - 1) % columns * (ITEM_SLOT + ITEM_GAP),
                    -ITEM_GAP - math.floor((i - 1) / columns) * (ITEM_SLOT + ITEM_GAP))
            end
            for i = rows * columns + 1, #self.slots do self.slots[i]:Hide() end
            self:Refresh()
        end
        return 28 + box:GetHeight() + 10
    end
    function c:Refresh()
        local name = Resolve(o.name, info)
        self.title:SetText(name)
        self.off = IsOff(self)
        W.Paint(self.title, self.off and C.disabled or C.text)
        box:SetAlpha(self.off and 0.5 or 1)
        local list, columns = self.list, self.columns
        wipe(list)
        -- An imported profile can hold any key: only item IDs are items (and numbers sort together). An ordered list
        -- (o.ordered) holds item IDs in its own order, and o.move moves one up.
        local items = o.get(info)
        if items and o.ordered then
            for _, itemID in ipairs(items) do
                if type(itemID) == "number" then list[#list + 1] = itemID end
            end
        elseif items then
            -- An imported list can hold an item set to false: it isn't on the list.
            for itemID, on in pairs(items) do
                if type(itemID) == "number" and on then list[#list + 1] = itemID end
            end
            table.sort(list)
        end
        self.offset = math.min(self.offset, math.max(0, math.ceil((#list + 1) / columns) - rows))
        -- The + slot leads the first row; the items follow it.
        local first = self.offset * columns
        for i = 1, math.min(#self.slots, rows * columns) do
            local s = self.slots[i]
            local index = first + i - 1
            local itemID = index > 0 and list[index] or nil
            s.itemID = itemID
            s.plus:SetShown(index == 0)
            s.icon:SetShown(itemID ~= nil)
            if itemID then s.icon:SetTexture(ItemIcon(itemID)) end
            s:SetShown(index == 0 or itemID ~= nil)
        end
        self.hint:SetShown(#list == 0)
    end
    return c
end

-- A control a tweak draws itself (o.type "custom"): o.build(parent) returns a frame with Layout(width), which returns
-- its height, and Refresh(off), off when its tweak or the option is off. A Refresh that changes the height sets
-- self.resized, so the page is laid out again.
function Build.custom(parent, o, chain, info, gate)
    local c = Bind(o.build(parent), o, chain, info, gate)
    local refresh = c.Refresh
    function c:Refresh() refresh(self, IsOff(self)) end
    return c
end

-- Themes (o.type "theme"): a tile for each, a sketch of the settings window in its colors over its name. Clicking one
-- switches to it; the chosen one is rimmed in the accent.
local SKETCH_W, SKETCH_H, TILE_PAD, TILE_GAP, TILE_MOST = 200, 116, 8, 12, 240

-- A flat rectangle in the sketch, x and y from its top left.
local function SketchRect(sketch, x, y, w, h, color, layer)
    local t = W.Fill(sketch, color, layer or "ARTWORK")
    t:SetPoint("TOPLEFT", x, -y)
    t:SetSize(w, h)
    return t
end

-- A rounded shape in the sketch (a pill without a radius), with a rim when given one.
local function SketchRound(sketch, x, y, w, h, fill, radius, rim)
    local f = CreateFrame("Frame", nil, sketch)
    f:SetPoint("TOPLEFT", x, -y)
    f:SetSize(w, h)
    W.Round(f, radius, 0, "BACKGROUND")(fill)
    if rim then W.Round(f, radius, 0, "BORDER", 0, true)(rim) end
    return f
end

-- A switch in the sketch, on or off.
local function SketchSwitch(sketch, x, y, colors, on)
    local s = SketchRound(sketch, x, y, 16, 9, on and colors.trackOn or colors.trackOff)
    local knob = W.Dot(s, 5, on and colors.knobOn or colors.knob, nil, "ARTWORK")
    knob:SetPoint(on and "RIGHT" or "LEFT", on and -2 or 2, 0)
end

-- The settings window drawn small in a theme's colors and shapes: title bar, sidebar with a row selected, and a card
-- with two switches and a button. Text is drawn as lines, on a frame over the shapes.
local function ThemeSketch(parent, theme)
    local colors, round = theme.palette, theme.round
    local s = CreateFrame("Frame", nil, parent)
    s:SetSize(SKETCH_W, SKETCH_H)
    local window = colors.window
    SketchRect(s, 0, 0, SKETCH_W, SKETCH_H, { window[1], window[2], window[3], 1 }, "BACKGROUND")
    W.Border(s, colors.border, "OVERLAY")
    SketchRect(s, 0, 0, SKETCH_W, 14, colors.titlebar)
    SketchRect(s, 0, 14, SKETCH_W, 1, colors.border)
    SketchRect(s, 0, 15, 58, SKETCH_H - 15, colors.sidebar)
    SketchRect(s, 58, 15, 1, SKETCH_H - 15, colors.border)
    SketchRound(s, 5, 20, 48, 9, colors.field, nil, colors.border)
    if round then
        SketchRound(s, 4, 43, 50, 9, colors.selected, 3)
    else
        SketchRect(s, 1, 43, 57, 9, colors.selected)
        SketchRect(s, 1, 43, 2, 9, colors.accent)
    end
    local cardW, cardH = SKETCH_W - 75, SKETCH_H - 42
    if round then
        SketchRound(s, 67, 34, cardW, cardH, colors.card, 5, colors.border)
    else
        local card = CreateFrame("Frame", nil, s)
        card:SetPoint("TOPLEFT", 67, -34)
        card:SetSize(cardW, cardH)
        W.Fill(card, colors.card):SetAllPoints()
        W.Border(card, colors.border)
    end
    local top = CreateFrame("Frame", nil, s)
    top:SetAllPoints()
    top:SetFrameLevel(s:GetFrameLevel() + 3)
    SketchRect(top, 8, 6, 34, 3, colors.title)
    for i, width in ipairs({ 30, 36, 26, 32 }) do
        SketchRect(top, 9, 36 + (i - 1) * 10, width, 2, i == 2 and colors.bright or colors.text)
    end
    SketchRect(top, 67, 22, 46, 4, colors.bright)
    SketchRect(top, 75, 41, 30, 2, colors.title)
    for row = 0, 1 do
        local y = 51 + row * 22
        SketchRect(top, 75, y, row == 0 and 50 or 40, 2, colors.text)
        SketchRect(top, 75, y + 6, row == 0 and 66 or 56, 2, colors.muted)
        SketchSwitch(top, 67 + cardW - 24, y - 1, colors, row == 0)
    end
    SketchRect(top, 75, 66, cardW - 16, 1, colors.divider)
    SketchRound(top, 75, 92, 26, 8, colors.trackOn)
    return s
end

function Build.theme(parent, o, chain, info)
    local c = CreateFrame("Frame", nil, parent)
    c.option, c.chain, c.info = o, chain, info
    c.label = W.Text(c, "GameFontHighlight", C.text)
    c.label:SetPoint("TOPLEFT", 2, -8)
    local themes = {}
    for _, theme in pairs(W.THEMES) do themes[#themes + 1] = theme end
    table.sort(themes, function(a, b) return a.order < b.order end)
    c.tiles = {}
    -- The chosen tile takes the accent rim, tint and check (W.Chosen); the one pointed at, a lighter rim.
    local function paint(tile)
        local chosen, lit = tile.theme.key == c.value, tile:IsMouseOver()
        tile.box:SetRim(chosen and C.accent or lit and C.line or C.border)
        tile.box:SetFill(chosen and C.chosenFill or C.well)
        W.Paint(tile.name, (chosen or lit) and C.bright or C.text)
        tile.chosen:SetShown(chosen)
    end
    for i, theme in ipairs(themes) do
        local tile = CreateFrame("Button", nil, c)
        tile.theme = theme
        tile.box = W.Box(tile, C.well, C.border)
        tile.sketch = ThemeSketch(tile, theme)
        tile.sketch:SetPoint("TOPLEFT", TILE_PAD, -TILE_PAD)
        tile.chosen = W.Chosen(tile, true)
        tile.chosen.mark:SetPoint("CENTER", tile.sketch, "TOPRIGHT", -7, -7)
        tile.name = W.Text(tile, "GameFontHighlight", C.text)
        tile.name:SetPoint("BOTTOMLEFT", TILE_PAD + 2, TILE_PAD + 3)
        tile.name:SetPoint("BOTTOMRIGHT", -TILE_PAD - 2, TILE_PAD + 3)
        tile.name:SetWordWrap(false)
        tile.name:SetText(theme.name)
        tile:SetScript("OnEnter", paint)
        tile:SetScript("OnLeave", paint)
        tile:SetScript("OnClick", function(self)
            if self.theme.key == c.value then return end
            W.Play("IG_MAINMENU_OPTION_CHECKBOX_ON")
            Write(o, info, self.theme.key)
        end)
        c.tiles[i] = tile
    end
    function c:Refresh()
        local name = Resolve(o.name, info)
        if name ~= self.shownName then self.shownName = name; self.label:SetText(name or "") end
        self.value = o.get(info)
        for _, tile in ipairs(self.tiles) do paint(tile) end
    end
    -- Tiles side by side, as wide as fit (up to TILE_MOST), their sketches scaled to match.
    function c:Layout(width)
        local count = #self.tiles
        local tileWidth = math.min(TILE_MOST, math.floor((width - TILE_GAP * (count - 1)) / count))
        local scale = (tileWidth - TILE_PAD * 2) / SKETCH_W
        local height = math.floor(TILE_PAD + SKETCH_H * scale + 8 + self.tiles[1].name:GetStringHeight() + TILE_PAD + 4)
        local refit = false
        for i, tile in ipairs(self.tiles) do
            tile:ClearAllPoints()
            tile:SetPoint("TOPLEFT", (i - 1) * (tileWidth + TILE_GAP), -30)
            tile:SetSize(tileWidth, height)
            -- Compared with the scale last set: the game keeps it less exactly, so GetScale rarely gives it back.
            if tile.sketchScale ~= scale then
                tile.sketchScale = scale
                -- Its offset is in its own, scaled, units.
                tile.sketch:SetScale(scale)
                tile.sketch:SetPoint("TOPLEFT", TILE_PAD / scale, -TILE_PAD / scale)
                refit = true
            end
        end
        if refit then W.FitIcons() end
        return 30 + height + 10
    end
    c:Refresh()
    return c
end

-- The game can't open web pages, so a link opens a popup with the address selected for copying.
ns.CopyPopup("HASTES_SUPER_TWEAKS_LINK", "%s\n\nPress Ctrl+C to copy the link.").editBoxWidth = 280

-- Buttons side by side, wrapping onto more lines when they don't fit. Its rule only separates the buttons from a row
-- above them, never from the top of a card or from a subheading of their own; which row that is can change as rows
-- are hidden, so the card decides it as it lays out (LayoutCard).
local function ButtonBar(parent)
    local bar = CreateFrame("Frame", nil, parent)
    bar.buttons = {}
    bar.divider = W.Fill(bar, C.divider, "BORDER")
    bar.divider:SetPoint("TOPLEFT"); bar.divider:SetPoint("TOPRIGHT"); W.Line(bar.divider)
    function bar:Layout(width)
        local x, y = 0, 8
        for _, b in ipairs(self.buttons) do
            local w = b:GetWidth()
            if x > 0 and x + w > width then x, y = 0, y + 32 end
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", x, -y)
            b.barY = y
            x = x + w + 8
        end
        return y + 26 + 8
    end
    return bar
end

-- A heading inside a section, for a section within it.
local function Subheading(parent, text)
    local h = CreateFrame("Frame", nil, parent)
    h.label = W.Text(h, "GameFontNormalSmall", C.header)
    h.label:SetPoint("BOTTOMLEFT", 2, 4)
    h.label:SetText(text)
    h.noDivider = true
    function h:Layout() return 26 end
    return h
end

---------------------------------------------------------------------------
-- Pages: paragraphs, and sections (inline groups) as cards; loose settings
-- share an untitled card. Cards sit in one column, or two on a wide page when there are two or more side by side.
---------------------------------------------------------------------------
local FULL = { description = true, items = true, notes = true, aboutHero = true, aboutPerformance = true }

-- What's on a page, for its link on the Essentials page: its sections and sub-pages, by name.
local function PageSummary(group)
    local names = {}
    for _, entry in ipairs(Sorted(group.args)) do
        local o = entry.option
        local info = { option = o, key = entry.key }
        if o.type == "group" and o.name and not Resolve(o.hidden, info) then names[#names + 1] = Resolve(o.name, info) end
    end
    return table.concat(names, ", ")
end

-- essentials, given: the Essentials page of the tweak whose options are group (see P:Essentials).
function P:BuildPage(group, gate, essentials)
    local content = CreateFrame("Frame", nil, self.pageArea.child)
    -- hiders: the rows and blocks whose `hidden` can change, each with its hiddenWhen (see HidesLater).
    local page = { content = content, blocks = {}, controls = {}, hiders = {} }
    -- Settings hidden for good are left out; those hidden for now are built, and hidden as their page is refreshed.
    local function skip(path, info) return Hidden(path, info) and not HidesLater(path) end
    local function hider(region, path, info)
        if not HidesLater(path) then return end
        region.hiddenWhen = function() return Hidden(path, info) and true or false end
        page.hiders[#page.hiders + 1] = region
    end
    local function add(card, key, o, path, info)
        local host = card.body or card
        local last = card.rows[#card.rows]
        local parent = o.type == "execute" and (last and last.buttons and last or ButtonBar(host)) or host
        local c = Build[o.type](parent, o, path, info, gate)
        c.key = key
        page.controls[#page.controls + 1] = c
        if parent ~= host then
            if parent ~= last then
                card.rows[#card.rows + 1] = parent
                hider(parent, path, info)
            end
            parent.buttons[#parent.buttons + 1] = c
        else
            card.rows[#card.rows + 1] = c
            hider(c, path, info)
        end
    end
    local function fill(card, args, chain)
        local host = card.body or card
        for _, entry in ipairs(Sorted(args)) do
            local o = entry.option
            local info, path = { option = o, key = entry.key }, Extend(chain, o)
            if skip(path, info) then
                -- left out
            elseif o.type == "group" then
                if o.inline then
                    local heading = Subheading(host, Resolve(o.name, info))
                    card.rows[#card.rows + 1] = heading
                    hider(heading, path, info)
                    fill(card, o.args, path)
                end
            elseif Build[o.type] then
                add(card, entry.key, o, path, info)
            end
        end
    end
    if essentials then
        -- A tweak's Essentials page: its main settings (named for showing outside their sections), then a link to
        -- each of its other pages, listing what's on it.
        local card = W.Card(content)
        card.rows, card.isCard = {}, true
        page.blocks[1] = card
        for _, item in ipairs(essentials) do
            local o, info = item.option, { option = item.option, key = item.key }
            if not skip(item.chain, info) then
                if item.label then o = setmetatable({ name = item.label }, { __index = o }) end
                add(card, item.key, o, item.chain, info)
            end
        end
        local more = W.Card(content, "More settings")
        more.rows, more.isCard = {}, true
        page.blocks[2] = more
        for _, entry in ipairs(Pages(group)) do
            local row = W.LinkRow(more.body or more)
            W.SetTexts(row, Resolve(entry.option.name, {}), PageSummary(entry.option))
            row.onClick = function() self:OpenModule(self.openModule, { entry.key }) end
            more.rows[#more.rows + 1] = row
        end
        return page
    end
    local loose
    for _, entry in ipairs(Sorted(group.args)) do
        local o = entry.option
        local info, path = { option = o, key = entry.key }, Extend({ group }, o)
        if skip(path, info) or IsPage(o) then
            -- left out; sub-pages have tabs of their own
        elseif o.type == "group" then
            loose = nil
            local card = W.Card(content, Resolve(o.name, info))
            card.rows, card.isCard = {}, true
            hider(card, path, info)
            fill(card, o.args, path)
            page.blocks[#page.blocks + 1] = card
        elseif FULL[o.type] then
            loose = nil
            local c = Build[o.type](content, o, path, info, gate)
            c.key = entry.key
            page.controls[#page.controls + 1] = c
            page.blocks[#page.blocks + 1] = c
            hider(c, path, info)
        elseif Build[o.type] then
            if not loose then
                loose = W.Card(content)
                loose.rows, loose.isCard = {}, true
                page.blocks[#page.blocks + 1] = loose
            end
            add(loose, entry.key, o, path, info)
        end
    end
    return page
end

-- Pooled alternating row-stripe texture owned by the section body (never by individual rows, so hidden rows never
-- corrupt stripe parity).
local function GetStripe(card, index)
    card.stripes = card.stripes or {}
    local s = card.stripes[index]
    if not s then
        s = W.Fill(card.body or card, C.rowOdd, "BACKGROUND", 2)
        card.stripes[index] = s
    end
    return s
end

-- Pooled 1px vertical center divider owned by the section body for each contiguous 2-column run.
local function GetVDivider(card, index)
    card.vDividers = card.vDividers or {}
    local d = card.vDividers[index]
    if not d then
        d = W.Fill(card.body or card, C.rowDivider, "ARTWORK", 1)
        W.Line(d, true)
        card.vDividers[index] = d
    end
    return d
end

-- Hoisted layout state & helpers for LayoutCard (zero closures allocated per resize-drag frame).
local LC = {}

local function LC_DrawStripe(bandTop, bandH)
    LC.band = LC.band + 1
    if LC.band % 2 == 1 then
        LC.stripeN = LC.stripeN + 1
        local s = GetStripe(LC.card, LC.stripeN)
        s:ClearAllPoints()
        s:SetPoint("TOPLEFT", LC.body, "TOPLEFT", LC.padX, -bandTop)
        s:SetPoint("TOPRIGHT", LC.body, "TOPRIGHT", -LC.padX, -bandTop)
        s:SetHeight(bandH)
        s:Show()
    end
end

local function LC_FlushRun()
    if LC.runTop and LC.runBottom and LC.runBottom > LC.runTop then
        LC.vDivN = LC.vDivN + 1
        local d = GetVDivider(LC.card, LC.vDivN)
        d:ClearAllPoints()
        d:SetPoint("TOPLEFT", LC.body, "TOPLEFT", LC.padX + LC.leftW, -LC.runTop)
        d:SetHeight(LC.runBottom - LC.runTop)
        d:Show()
    end
    LC.runTop, LC.runBottom = nil, nil
end

local function LC_FlushPending()
    local row = LC.pendingLeft
    if not row then return end
    LC.pendingLeft = nil
    row.inGrid = true
    local h = row:Layout(LC.leftW)
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", LC.body, "TOPLEFT", LC.padX, -LC.y)
    row:SetSize(LC.leftW, h)
    row.top = LC.top + LC.headOffset + LC.y
    LC_DrawStripe(LC.y, h)
    if LC.twoCol then
        LC.runTop = LC.runTop or LC.y
        LC.runBottom = LC.y + h
    end
    LC.y = LC.y + h
end

-- Places a section's rows in a clean 2-column striped grid when wide enough (gracefully collapsing to 1 column on
-- narrow panes). The section owns the alternating band stripes and 1px center divider; rows hide their per-row
-- horizontal lines so the surface stays quiet and scannable.
local function LayoutCard(card, width, top)
    local body = card.body or card
    local headOffset = card.title and 22 or 0
    local padX = W.theme.round and 4 or 1
    local bodyW = math.max(40, width - padX * 2)
    local twoCol = bodyW >= TWO_COL_INNER
    local leftW = twoCol and math.floor((bodyW - 1) / 2) or bodyW
    local rightW = twoCol and (bodyW - leftW - 1) or bodyW

    LC.card, LC.body, LC.top, LC.headOffset = card, body, top, headOffset
    LC.padX, LC.twoCol, LC.leftW = padX, twoCol, leftW
    LC.y, LC.band, LC.stripeN, LC.vDivN = 4, 0, 0, 0
    LC.runTop, LC.runBottom, LC.pendingLeft = nil, nil, nil

    -- The last row drawn, so a button bar's rule only shows with something above it to separate from.
    local previous
    for _, row in ipairs(card.rows) do
        if row.hiddenWhen then row:SetShown(not row.hiddenNow) end
        if not row.hiddenNow then
            if row.divider and row.buttons then
                row.divider:SetShown(previous ~= nil and not previous.noDivider)
            end
            previous = row
            local canPair = twoCol and row.gridCell and not (row.option and row.option.width == "full")
            if canPair then
                if not LC.pendingLeft then
                    LC.pendingLeft = row
                else
                    local left = LC.pendingLeft
                    LC.pendingLeft = nil
                    left.inGrid, row.inGrid = true, true
                    local lh = left:Layout(leftW)
                    local rh = row:Layout(rightW)
                    local h = math.max(lh, rh)
                    left:ClearAllPoints()
                    left:SetPoint("TOPLEFT", body, "TOPLEFT", padX, -LC.y)
                    left:SetSize(leftW, h)
                    left.top = top + headOffset + LC.y
                    row:ClearAllPoints()
                    row:SetPoint("TOPLEFT", body, "TOPLEFT", padX + leftW + 1, -LC.y)
                    row:SetSize(rightW, h)
                    row.top = top + headOffset + LC.y
                    LC_DrawStripe(LC.y, h)
                    LC.runTop = LC.runTop or LC.y
                    LC.runBottom = LC.y + h
                    LC.y = LC.y + h
                end
            else
                LC_FlushPending()
                LC_FlushRun()
                row.inGrid = row.gridCell and true or false
                local padFull = row.gridCell and 0 or 12
                local availW = math.max(40, bodyW - padFull * 2)
                row:ClearAllPoints()
                row:SetPoint("TOPLEFT", body, "TOPLEFT", padX + padFull, -LC.y)
                row:SetWidth(availW)
                local h = row:Layout(availW)
                row:SetHeight(h)
                row.top = top + headOffset + LC.y
                if row.buttons then for _, b in ipairs(row.buttons) do b.top = top + headOffset + LC.y + b.barY end end
                if row.gridCell then LC_DrawStripe(LC.y, h) end
                LC.y = LC.y + h
            end
        end
    end
    LC_FlushPending()
    LC_FlushRun()

    if card.stripes then
        for i = LC.stripeN + 1, #card.stripes do card.stripes[i]:Hide() end
    end
    if card.vDividers then
        for i = LC.vDivN + 1, #card.vDividers do card.vDividers[i]:Hide() end
    end

    local totalH = headOffset + LC.y + 4
    card:SetSize(width, totalH)
    LC.card, LC.body = nil, nil
    return totalH
end

-- Unified full-width section stacking (every section uses internal 2-column rows when wide enough).
function P:LayoutPage(page, width)
    if page.width == width then return end
    page.width = width
    local y = 0
    for _, block in ipairs(page.blocks) do
        if block.hiddenWhen then block:SetShown(not block.hiddenNow) end
        if not block.hiddenNow then
            block:ClearAllPoints()
            block:SetPoint("TOPLEFT", 0, -y)
            block.top = y
            local height
            if block.isCard then
                height = LayoutCard(block, width, y)
            else
                block:SetWidth(width)
                height = block:Layout(width)
                block:SetHeight(height)
            end
            y = y + height + GAP
        end
    end
    page.height = math.max(0, y - GAP)
    page.content:SetSize(width, math.max(1, page.height))
end

-- Refreshes the page's controls; a page whose text changed its height, or whose settings hidden for now changed, is
-- laid out again.
function P:RefreshPage()
    local page = self.page
    if not page then return end
    local resized = false
    -- Rows and blocks whose `hidden` changed: the page is laid out again.
    for _, region in ipairs(page.hiders) do
        local off = region.hiddenWhen()
        if region.hiddenNow ~= off then region.hiddenNow, resized = off, true end
    end
    for _, c in ipairs(page.controls) do
        c:Refresh()
        if c.resized then c.resized = nil; resized = true end
    end
    if resized and page.width then
        local width = page.width
        page.width = nil
        self:LayoutPage(page, width)
        self.pageArea:SetContentHeight(page.height + PAD)
    end
end

-- Ends the highlight on a setting just searched for: its page going away would otherwise pause it half faded.
function P:StopFlash()
    local control = self.flashing
    if not control then return end
    self.flashing = nil
    W.CancelTween(control.flash, "flash", false)
    control.flash:Hide()
end

-- The highlight holds while its value is above 1, then fades with it.
local function StepFlash(flash, value) flash:SetAlpha(value < 1 and value or 1) end
local function FlashDone() P:StopFlash() end

function P:Flash(control)
    self:StopFlash()
    self.flashing = control
    if not control.flash then
        control.flash = W.Fill(control, C.selected, "BACKGROUND")
        -- The row's own width, as its hover light is: the card's rim is only a few units away now.
        control.flash:SetPoint("TOPLEFT", 0, 2)
        control.flash:SetPoint("BOTTOMRIGHT", 0, -2)
    end
    control.flash:SetAlpha(1)
    control.flash:Show()
    W.Tween(control.flash, "flash", 2.2, 0, 1.5, StepFlash, FlashDone)
end

---------------------------------------------------------------------------
-- Window: title bar, sidebar, main area, resize grip
---------------------------------------------------------------------------
local CLEAR = { 0, 0, 0, 0 }

-- A small text button for the title bar and the page header.
local function TextButton(parent, text, font)
    local b = CreateFrame("Button", nil, parent)
    b.label = W.Text(b, font or "GameFontNormal", C.header, "CENTER")
    b.label:SetPoint("CENTER")
    b.label:SetText(text)
    b:SetSize(math.max(22, b.label:GetStringWidth() + 14), 22)
    -- Pointing at it shows a pill behind its text.
    b.SetHover = W.Round(b, nil, 0, "BACKGROUND")
    b.SetHover(CLEAR)
    b:SetScript("OnEnter", function(self)
        self.SetHover(C.hover); W.Paint(self.label, C.bright)
        W.ShowTooltip(self, self.tipTitle, self.tipText, "ANCHOR_BOTTOM")
    end)
    b:SetScript("OnLeave", function(self)
        self.SetHover(CLEAR); W.Paint(self.label, C.header)
        W.HideTooltip(self)
    end)
    return b
end

-- A small button: the list filters, sub-page tabs, Profiles and About. Its corners are rounded as every other
-- button's are (5 units), not a pill. The selected one is tinted and rimmed with the accent.
local function Chip(parent, text)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(22)
    b.SetBorderColor, b.SetFill = W.Outline(b, 5, C.btnRim, C.pane)
    b.label = W.Text(b, "GameFontNormalSmall", C.text, "CENTER")
    b.label:SetPoint("CENTER")
    b.label:SetText(text)
    function b:SetText(value)
        self.label:SetText(value)
        self:SetWidth(math.max(44, math.ceil(self.label:GetStringWidth()) + 24))
    end
    function b:SetSelected(selected)
        self.isSelected = selected
        self.SetFill(selected and C.accentWash or C.pane)
        self.SetBorderColor(selected and C.accent or C.btnRim)
        W.Paint(self.label, selected and C.bright or C.text)
    end
    -- Pointing at one lights it as a button lights: a lifted fill and the accent's rim.
    b:SetScript("OnEnter", function(self)
        if self.isSelected then return end
        self.SetFill(C.buttonLit)
        self.SetBorderColor(C.accent)
        W.Paint(self.label, C.bright)
    end)
    b:SetScript("OnLeave", function(self) if not self.isSelected then self:SetSelected(false) end end)
    b:SetText(text)
    return b
end

local RowPin

-- A pin: an outline that lights when pointed at, filled in the accent color while its tweak is pinned.
local function PinButton(parent)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(22, 22)
    b.open = W.PixelIcon(b, W.ART .. "Pin", 14, C.muted)
    b.open:SetPoint("CENTER")
    b.fill = W.PixelIcon(b, W.ART .. "PinFill", 14, C.accent)
    b.fill:SetPoint("CENTER")
    b.fill:Hide()
    function b:SetPinned(pinned)
        if self.pinned == pinned then return end
        self.pinned = pinned
        self.open:SetShown(not pinned)
        self.fill:SetShown(pinned)
    end
    b:SetScript("OnEnter", function(self)
        W.Paint(self.open, C.bright)
        W.ShowTooltip(self, self.pinned and "Unpin" or "Pin to the top", nil, "ANCHOR_TOP")
        if self.onEnter then self.onEnter() end
    end)
    b:SetScript("OnLeave", function(self)
        W.Paint(self.open, C.muted)
        W.HideTooltip(self)
        if self.onLeave then self.onLeave() end
    end)
    return b
end

-- The sidebar's active-row glow, in the theme's accent (or with hover, the grey one of the row under the mouse): a
-- gradient where the client draws one, else a flat tint.
local function PaintNavGlow(tex, hover)
    local a = hover and C.navHoverGlow or C.navGlow
    if tex.SetGradient and CreateColor then
        tex:SetColorTexture(1, 1, 1, 1)
        tex:SetGradient("HORIZONTAL", CreateColor(a[1], a[2], a[3], a[4] or 0.18), CreateColor(a[1], a[2], a[3], 0))
    else
        tex:SetColorTexture(a[1], a[2], a[3], (a[4] or 0.18) * 0.6)
    end
end

function P:Create()
    local state = State()
    -- Forgets which sidebar categories were open: the sidebar no longer lists each category's tweaks.
    state.expanded = nil
    local f = CreateFrame("Frame", "HastesSuperTweaksSettings", UIParent)
    self.frame = f
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:SetResizable(true)
    -- Its place is kept with its other settings, not the game's layout cache.
    if f.SetDontSavePosition then f:SetDontSavePosition(true) end
    f:SetScript("OnHide", function()
        if self.search then self.search:ClearFocus() end
        -- A search typed just before closing isn't run on the hidden window.
        if self.searchTimer then self.searchTimer:Cancel(); self.searchTimer = nil end
        self:StopFlash()
        -- Hidden with the whole UI (Alt+Z), the window comes back by itself, still on its page: keep its owner.
        if not f:IsShown() then self:SetSettingsOwner(nil) end
    end)
    f:SetScript("OnSizeChanged", function(_, width, height) self:Resized(width, height) end)
    tinsert(UISpecialFrames, f:GetName())
    W.Fill(f, C.window):SetAllPoints()
    W.Border(f, C.border)
    self:CreateTitleBar(f)
    self:CreateSidebar(f)
    local main = CreateFrame("Frame", nil, f)
    main:SetPoint("TOPLEFT", self.sidebar, "TOPRIGHT")
    W.Inside(main, f, "BOTTOMRIGHT")
    self:CreateOverview(main)
    self:CreatePageView(main)
    -- Resize grip: drag to resize, right-click for the default size.
    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(18, 18)
    grip:SetPoint("BOTTOMRIGHT", -2, 2)
    -- Above the off overlay (the page view's level + 100, P:CreateOffOverlay), so the window still resizes under it.
    grip:SetFrameLevel(self.pageView:GetFrameLevel() + 110)
    -- Dots in the corner (Art/Grip): muted, lit while pointed at, gold while dragging.
    grip.icon = W.PixelIcon(grip, W.ART .. "Grip", 14, C.header)
    grip.icon:SetPoint("BOTTOMRIGHT", -3, 3)
    local function paint()
        W.Paint(grip.icon, self.sizing and C.accent or grip:IsMouseOver() and C.bright or C.header)
    end
    grip:RegisterForClicks("RightButtonUp")
    grip:SetScript("OnMouseDown", function(_, button)
        if button == "LeftButton" then self.sizing = true; f:StartSizing("BOTTOMRIGHT"); paint() end
    end)
    grip:SetScript("OnMouseUp", function()
        if not self.sizing then return end
        self.sizing = false
        f:StopMovingOrSizing()
        self:SavePlace()
        paint()
    end)
    grip:SetScript("OnClick", function() self:SetSize(DEFAULT_W, DEFAULT_H); self:SavePlace() end)
    grip:SetScript("OnEnter", function(g)
        paint()
        W.ShowTooltip(g, "Resize", "Right-click for the default size.")
    end)
    grip:SetScript("OnLeave", function(g) paint(); W.HideTooltip(g) end)
    self:CreateSidebarEdge(f, grip:GetFrameLevel())
    -- Single panel-level theme listener: repaints shared nav glow, rounded vs square stripe insets, and theme tile rules.
    W.OnTheme(function()
        if self.navActiveGlow then PaintNavGlow(self.navActiveGlow) end
        if self.navHoverGlow then PaintNavGlow(self.navHoverGlow, true); W.Paint(self.navHoverBar, C.header) end
        if not self.mode then return end
        self:RefreshNav()
        for _, pg in pairs(self.pages) do pg.width = nil end
        if self.mode == "page" then self:LayoutPageView() end
    end)
    self:ApplyScale(state.scale or 1)
    self:SetSize(state.width or DEFAULT_W, state.height or DEFAULT_H)
    f:ClearAllPoints()
    if state.x and state.y then
        f:SetPoint("CENTER", UIParent, "BOTTOMLEFT", state.x / f:GetScale(), state.y / f:GetScale())
    else
        f:SetPoint("CENTER")
    end
end

-- The window's size, kept between the smallest it can be and the screen.
function P:SetSize(width, height)
    local f = self.frame
    local scale = f:GetScale()
    local most = { UIParent:GetWidth() / scale, UIParent:GetHeight() / scale }
    width = math.floor(Clamp(width, MIN_W, math.max(MIN_W, most[1])))
    height = math.floor(Clamp(height, MIN_H, math.max(MIN_H, most[2])))
    if f.SetResizeBounds then
        f:SetResizeBounds(MIN_W, MIN_H, math.max(MIN_W, most[1]), math.max(MIN_H, most[2]))
    elseif f.SetMinResize then
        f:SetMinResize(MIN_W, MIN_H)
        f:SetMaxResize(math.max(MIN_W, most[1]), math.max(MIN_H, most[2]))
    end
    f:SetSize(width, height)
    self:Resized(width, height)
end

-- Lays the window out again for its new size (while you drag its grip, once a frame).
function P:Resized(width, height)
    width, height = math.floor(width + 0.5), math.floor(height + 0.5)
    if width == self.width and height == self.height then return end
    self.width, self.height = width, height
    self:Layout()
end

-- The widest the sidebar can be in a window this wide.
function P:SidebarMost()
    local least = self.sidebarLeast or SIDEBAR_LEAST
    return Clamp(self.width - MIN_W + SIDEBAR, least, math.max(least, SIDEBAR_MOST))
end

-- Lays the sidebar and main area out for the window's width and the sidebar's.
function P:Layout()
    local sidebar = Clamp(State().sidebar or SIDEBAR, self.sidebarLeast or SIDEBAR_LEAST, self:SidebarMost())
    if sidebar ~= self.sidebarWidth then
        self.sidebarWidth = sidebar
        self.sidebar:SetWidth(sidebar)
        self.navArea.child:SetWidth(sidebar - 9)
    end
    local main = self.width - sidebar - 2
    self.detailWidth = Clamp(math.floor(main * 0.38), DETAIL_LEAST, DETAIL_MOST)
    self.detail:SetWidth(self.detailWidth)
    -- Its texts get widths of their own, so their wrapped heights are right the moment they are set.
    for _, text in ipairs({ self.detail.title, self.detail.category, self.detail.text, self.detail.status }) do
        text:SetWidth(self.detailWidth - 28)
    end
    self.detail.preview:SetHeight(math.floor(W.PREVIEW_HEIGHT * (self.detailWidth - 24) / W.PREVIEW_WIDTH))
    self.listWidth = main - PAD * 2 - self.detailWidth - GAP - SCROLLBAR
    self.list.child:SetWidth(self.listWidth)
    self:Relayout()
end

-- Remembers where the window is, how big and how scaled.
function P:SavePlace()
    local f, state = self.frame, State()
    local x, y = f:GetCenter()
    local scale = f:GetScale()
    if x and y then state.x, state.y = x * scale, y * scale end
    state.width, state.height, state.scale = self.width, self.height, scale
end

-- Scales the window around its middle.
function P:ApplyScale(scale)
    local f = self.frame
    scale = Clamp(math.floor(scale * 20 + 0.5) / 20, MIN_SCALE, MAX_SCALE)
    local old = f:GetScale()
    local x, y = f:GetCenter()
    f:SetScale(scale)
    W.FitIcons()
    if x and y and self.width then
        f:ClearAllPoints()
        f:SetPoint("CENTER", UIParent, "BOTTOMLEFT", x * old / scale, y * old / scale)
    end
    if self.windowOptions then self.windowOptions:Sync() end
end

function P:SetScale(scale)
    self:ApplyScale(scale)
    -- A bigger scale may no longer fit the screen.
    self:SetSize(self.width, self.height)
    self:SavePlace()
    W.NotifyMainScale()
end

-- Back to where, how big and how scaled the window first opens; nothing is remembered until it's moved again.
function P:ResetWindow()
    local f = self.frame
    self:ApplyScale(1)
    self:SetSize(DEFAULT_W, DEFAULT_H)
    f:ClearAllPoints()
    f:SetPoint("CENTER")
    local state = State()
    state.x, state.y, state.width, state.height, state.scale = nil, nil, nil, nil, nil
    W.NotifyMainScale()
end

function P:CreateTitleBar(f)
    local bar = CreateFrame("Frame", nil, f)
    self.titleBar = bar
    W.Inside(bar, f, "TOPLEFT", "TOPRIGHT")
    bar:SetHeight(TITLE)
    W.Fill(bar, C.titlebar):SetAllPoints()
    local rule = W.Fill(bar, C.border, "BORDER")
    rule:SetPoint("BOTTOMLEFT"); rule:SetPoint("BOTTOMRIGHT"); W.Line(rule)
    bar:EnableMouse(true)
    bar:RegisterForDrag("LeftButton")
    bar:SetScript("OnDragStart", function() f:StartMoving() end)
    bar:SetScript("OnDragStop", function() f:StopMovingOrSizing(); self:SavePlace() end)
    local logo = W.PixelIcon(bar, W.ART .. "Logo", 20, C.logo)
    logo:SetPoint("LEFT", 12, 0)
    local title = W.Text(bar, "GameFontNormalLarge", C.title)
    title:SetPoint("LEFT", logo, "RIGHT", 8, 0)
    title:SetText("Super Tweaks")
    self.titleText = title
    -- Title bar icons: Window options dropdown (Reload UI, Scale), Appearance & Settings cog, and Close.
    local close = W.HeadClose(bar)
    close:SetPoint("RIGHT", -7, 0)
    close:SetScript("OnClick", function() f:Hide() end)
    local cog = W.HeadButton(bar, W.ART .. "Cog", "Appearance & Settings", 16)
    self.cog = cog
    cog:SetPoint("RIGHT", close, "LEFT", -2, 0)
    cog:SetScript("OnClick", function() W.Play("IG_MAINMENU_OPTION"); self:ShowGeneral() end)
    cog:SetScript("OnEnter", function()
        cog.hovered = true
        self:PaintCog()
        W.ShowTooltip(cog, "Appearance & Settings", nil, "ANCHOR_BOTTOM")
    end)
    cog:SetScript("OnLeave", function()
        cog.hovered = nil
        self:PaintCog()
        W.HideTooltip(cog)
    end)
    self.windowOptions = W.WindowOptions(f, bar, cog, {
        tip = "Scale or reload the UI.",
        actions = {
            { text = "Reload UI", onClick = function() ReloadUI() end },
        },
        scale = {
            min = MIN_SCALE, max = MAX_SCALE,
            tip = "Window scale. Click the percentage for 100%, or use the mouse wheel over it.",
            get = function() return f:GetScale() end,
            set = function(s) self:SetScale(s) end,
            reset = function() self:SetScale(1) end,
        },
    })
end

---------------------------------------------------------------------------
-- Sidebar: search, then every module by category (categories open and close),
-- and Profiles and About at the bottom (the version pip sits in the title bar).
---------------------------------------------------------------------------
-- Single shared active-row accent rail + horizontal glow for the sidebar (avoids 2x textures per nav button).
local function PlaceNavActive(b)
    local bar, glow = P.navActiveBar, P.navActiveGlow
    if not bar then
        local holder = P.navArea and P.navArea.child or b:GetParent()
        glow = holder:CreateTexture(nil, "BACKGROUND", nil, 2)
        PaintNavGlow(glow)
        bar = W.Fill(holder, C.accent, "ARTWORK")
        bar:SetWidth(3)
        P.navActiveGlow, P.navActiveBar = glow, bar
    end
    if b then
        glow:ClearAllPoints()
        glow:SetPoint("TOPLEFT", b, "TOPLEFT", 3, -1)
        glow:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -4, 1)
        glow:Show()
        bar:ClearAllPoints()
        bar:SetPoint("TOPLEFT", b, "TOPLEFT", 0, -2)
        bar:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 2)
        bar:Show()
        P.navActiveTarget = b
    else
        glow:Hide()
        bar:Hide()
        P.navActiveTarget = nil
    end
end

-- The row under the mouse looks like the active one in grey: the same rail and a fainter glow, one pair for the
-- sidebar like the active row's. Not drawn over the active row itself.
local function PlaceNavHover(b)
    local bar, glow = P.navHoverBar, P.navHoverGlow
    if not bar then
        if not b then return end
        local holder = P.navArea and P.navArea.child or b:GetParent()
        glow = holder:CreateTexture(nil, "BACKGROUND", nil, 1)
        PaintNavGlow(glow, true)
        bar = W.Fill(holder, C.header, "ARTWORK")
        bar:SetWidth(3)
        P.navHoverGlow, P.navHoverBar = glow, bar
    end
    if b then
        glow:ClearAllPoints()
        glow:SetPoint("TOPLEFT", b, "TOPLEFT", 3, -1)
        glow:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -4, 1)
        glow:Show()
        bar:ClearAllPoints()
        bar:SetPoint("TOPLEFT", b, "TOPLEFT", 0, -2)
        bar:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 2)
        bar:Show()
    else
        glow:Hide()
        bar:Hide()
    end
    P.navHoverTarget = b
end

local function NavButton(parent)
    local b = CreateFrame("Button", nil, parent)
    b:SetHeight(NAV_ROW)
    b.label = W.Text(b, "GameFontNormal", C.text)
    b.label:SetWordWrap(false)
    b.label:SetPoint("LEFT", 16, 0)
    -- Clear of the count, "22/73" at its widest.
    b.label:SetPoint("RIGHT", -56, 0)
    b.count = W.Badge(b)
    b.count:SetPoint("RIGHT", -8, 0)
    b:SetScript("OnEnter", function(self)
        if not (self.entry and self.entry.selected == true) then PlaceNavHover(self) end
        self.labelColor = C.bright
        W.Paint(self.label, C.bright)
    end)
    b:SetScript("OnLeave", function(self)
        if P.navHoverTarget == self then PlaceNavHover(nil) end
        self:Paint()
    end)
    b:SetScript("OnClick", function(self) P:NavClick(self.entry) end)
    -- Only what changed is set: every navigation paints every row (a theme change repaints the label itself).
    function b:Paint()
        local entry = self.entry
        local on = entry.selected == true
        local color = entry.selected and C.bright or C.text
        if color ~= self.labelColor then self.labelColor = color; W.Paint(self.label, color) end
        self.count:SetActive(on)
        if on then
            if P.navHoverTarget == self then PlaceNavHover(nil) end
            if P.navActiveTarget ~= self then PlaceNavActive(self) end
        elseif P.navActiveTarget == self then
            PlaceNavActive(nil)
        end
    end
    return b
end

function P:CreateSidebar(f)
    local sidebar = CreateFrame("Frame", nil, f)
    self.sidebar = sidebar
    sidebar:SetPoint("TOPLEFT", self.titleBar, "BOTTOMLEFT")
    W.Inside(sidebar, f, "BOTTOMLEFT")
    sidebar:SetWidth(SIDEBAR)
    W.Fill(sidebar, C.sidebar):SetAllPoints()
    local edge = W.Fill(sidebar, C.border, "BORDER")
    edge:SetPoint("TOPRIGHT"); edge:SetPoint("BOTTOMRIGHT"); W.Line(edge, true)
    self:CreateSearch(sidebar)
    -- Profiles and About as small chips, pinned to the bottom.
    local bottom = CreateFrame("Frame", nil, sidebar)
    bottom:SetPoint("BOTTOMLEFT", 0, 8)
    bottom:SetPoint("BOTTOMRIGHT", -1, 8)
    bottom:SetHeight(24)
    self.fixedNav = {}
    local previous
    for _, entry in ipairs({ { kind = "profiles", text = "Profiles" }, { kind = "about", text = "About" } }) do
        local b = Chip(bottom, entry.text)
        b:SetHeight(24)
        if previous then b:SetPoint("LEFT", previous, "RIGHT", 4, 0) else b:SetPoint("BOTTOMLEFT", PAD - 4, 0) end
        b.entry = entry
        b:SetScript("OnClick", function() self:NavClick(entry) end)
        self.fixedNav[entry.kind] = b
        previous = b
    end
    -- The version, in a pip (half discs at the ends of a bar) beside the title that opens the patch notes. A blinking
    -- dot in it marks notes this account hasn't opened yet (see P:PaintPip).
    local pip = CreateFrame("Button", nil, self.titleBar)
    self.versionPip = pip
    pip:SetPoint("LEFT", self.titleText, "RIGHT", 10, 0)
    pip:SetHeight(18)
    pip.text = W.Text(pip, "GameFontNormalSmall", C.muted, "CENTER")
    pip.text:SetPoint("CENTER", 0, 0)
    pip.text:SetText(HST.version ~= "" and HST.version or HST.title)
    pip.paint = W.Round(pip, nil, 0, "ARTWORK")
    pip.dot = W.Dot(pip, 6, C.accent)
    pip.dot:SetDrawLayer("OVERLAY")
    pip.dot:SetPoint("LEFT", 8, 0)
    pip.dot:Hide()
    -- The client animates the blink; it only runs while the pip shows.
    pip.blink = pip.dot:CreateAnimationGroup()
    pip.blink:SetLooping("BOUNCE")
    local fade = pip.blink:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.15)
    fade:SetDuration(0.8)
    fade:SetSmoothing("IN_OUT")
    pip:SetScript("OnShow", function() if pip.unseen then pip.blink:Play() end end)
    pip:SetScript("OnHide", function() pip.blink:Stop() end)
    pip:SetScript("OnEnter", function()
        pip.hovered = true
        self:PaintPip()
        W.ShowTooltip(pip, "Patch notes", pip.unseen and "New since you last looked." or nil)
    end)
    pip:SetScript("OnLeave", function()
        pip.hovered = nil
        self:PaintPip()
        W.HideTooltip(pip)
    end)
    pip:SetScript("OnClick", function() self:NavClick({ kind = "notes" }) end)
    self:PaintPip()
    -- The web links (GitHub, Donate) as icons across from Profiles and About, at the right; a link without a URL
    -- yet isn't shown.
    -- As tall as the Profiles and About buttons, level with them.
    local x = -(PAD - 3)
    for i = #HST.links, 1, -1 do
        local link = HST.links[i]
        if link.url ~= "" then
            local b = CreateFrame("Button", nil, bottom)
            b:SetSize(24, 24)
            b:SetPoint("BOTTOMRIGHT", x, 0)
            b.icon = W.PixelIcon(b, link.icon, 22, C.muted)
            b.icon:SetPoint("CENTER")
            b:SetScript("OnEnter", function()
                W.Paint(b.icon, C.accent)
                W.ShowTooltip(b, link.name, link.url)
            end)
            b:SetScript("OnLeave", function()
                W.Paint(b.icon, C.muted)
                W.HideTooltip(b)
            end)
            b:SetScript("OnClick", function()
                StaticPopup_Show("HASTES_SUPER_TWEAKS_LINK", link.name, nil, link.url)
            end)
            x = x - 30
        end
    end
    -- The narrowest sidebar that keeps the web links clear of Profiles and About: the buttons from the left, the
    -- links from the right (the last step's 6 past the last icon isn't room they take), and the row's 1 short of the
    -- edge.
    local about = self.fixedNav.about
    local buttons = (PAD - 4) + self.fixedNav.profiles:GetWidth() + 4 + about:GetWidth()
    local links = x < -(PAD - 3) and (-x - 6) or 0
    self.sidebarLeast = math.max(SIDEBAR_LEAST, math.ceil(buttons + (links > 0 and LINKS_GAP + links or 0) + 1))
    self.sidebarBottom = bottom
    self:CreateCpuGraph(bottom)
    self.navArea = W.ScrollArea(sidebar)
    self.navArea:SetPoint("TOPLEFT", 0, -56)
    self.navArea:SetPoint("BOTTOMRIGHT", bottom, "TOPRIGHT", -8, 4)
    self.navArea.child:SetWidth(SIDEBAR - 9)
end

-- The CPU graph above Profiles and About: this addon's time per frame, as the game's AddOns list counts it, while the
-- window is open. The game averages the last 60 frames; reading it every 60th frame covers every frame once, so a
-- burst between readings is never missed. Each bar is a second or more of those readings, oldest to newest. The
-- scale is logarithmic, from 0.00001 ms up to the highest bar shown or 0.01 ms: an idle addon costs a millionth of a
-- frame and a busy one a thousand times that, and a straight scale would show only the bursts. Under the graph: the
-- average since login and the last bar. The frame count runs only while the graph
-- shows: OnUpdate stops with the window, and the graph turned off is hidden.
local CPU_BARS, CPU_WINDOW = 40, 60
local CPU_LOW, CPU_TOP = math.log10(0.00001), math.log10(0.01)
-- The header, graph and figures lines, and the gaps between them.
local CPU_HEAD, CPU_GRAPH, CPU_LINE, CPU_GAP = 12, 24, 12, 4
local CPU_FIGURES = CPU_LINE
local CPU_ROW = CPU_HEAD + CPU_GRAPH + CPU_FIGURES + 2 * CPU_GAP

local function CpuProfiler()
    local profiler = C_AddOnProfiler
    return profiler and profiler.IsEnabled and profiler.IsEnabled() and profiler or nil
end

-- Enough digits that a light load doesn't read as 0: below 0.01, down to its first digit (0.00006).
local function FormatSmall(value, unit)
    if value >= 10 then return ("%.0f%s"):format(value, unit) end
    if value >= 1 then return ("%.1f%s"):format(value, unit) end
    if value >= 0.01 then return ("%.2f%s"):format(value, unit) end
    if value ~= value or value < 1e-8 then return "0" .. unit end
    return ("%." .. math.ceil(-math.log10(value) - 1e-9) .. "f%s"):format(value, unit)
end

function P:CreateCpuGraph(bottom)
    local cpu = CreateFrame("Frame", nil, bottom)
    self.cpu = cpu
    cpu:SetPoint("TOPLEFT", PAD - 4, 0)
    cpu:SetPoint("TOPRIGHT", -(PAD - 3), 0)
    cpu:SetHeight(CPU_ROW)
    cpu:EnableMouse(true)
    local title = W.Text(cpu, "GameFontNormalSmall", C.header)
    title:SetPoint("TOPLEFT")
    title:SetText("CPU")
    local unit = W.Text(cpu, "GameFontNormalSmall", C.muted, "RIGHT")
    unit:SetPoint("TOPRIGHT")
    unit:SetText("ms/frame")
    local graph = CreateFrame("Frame", nil, cpu)
    graph:SetPoint("TOPLEFT", 0, -(CPU_HEAD + CPU_GAP))
    graph:SetPoint("TOPRIGHT", 0, -(CPU_HEAD + CPU_GAP))
    graph:SetHeight(CPU_GRAPH)
    local floor = W.Fill(graph, C.divider, "BORDER")
    floor:SetPoint("BOTTOMLEFT"); floor:SetPoint("BOTTOMRIGHT"); W.Line(floor)
    cpu.bars, cpu.samples, cpu.head, cpu.ms = {}, {}, 1, 0
    for i = 1, CPU_BARS do
        local bar = W.Fill(graph, C.accent, "ARTWORK")
        bar:SetHeight(1)
        bar:Hide()
        cpu.bars[i] = bar
        cpu.samples[i] = 0
    end
    graph:SetScript("OnSizeChanged", function(_, width)
        local step = width / CPU_BARS
        for i, bar in ipairs(cpu.bars) do
            bar:SetPoint("BOTTOMLEFT", (i - 1) * step, 0)
            bar:SetWidth(math.max(1, step - 1))
        end
    end)
    -- Avg at the left and Now at the right, under the graph, each a label and its figure.
    local y = -(CPU_HEAD + CPU_GRAPH + 2 * CPU_GAP)
    cpu.figures = {}
    for i, label in ipairs({ "Avg", "Now" }) do
        local figure = { label = W.Text(cpu, "GameFontNormalSmall", C.muted),
            value = W.Text(cpu, "GameFontNormalSmall", C.text) }
        figure.label:SetText(label)
        figure.value:SetText("0 ms")
        if i == 1 then
            figure.label:SetPoint("TOPLEFT", 0, y)
            figure.value:SetPoint("LEFT", figure.label, "RIGHT", 3, 0)
        else
            figure.value:SetPoint("TOPRIGHT", 0, y)
            figure.label:SetPoint("RIGHT", figure.value, "LEFT", -3, 0)
        end
        cpu.figures[i] = figure
    end
    cpu:SetScript("OnEnter", function()
        W.ShowTooltip(cpu, "CPU use", "How long " .. HST.title .. " takes to run each frame.")
    end)
    cpu:SetScript("OnLeave", function() W.HideTooltip(cpu) end)
    -- Frames since the last reading; the readings, the addon's time and the seconds since the last bar.
    local frames, readings, addonTime, seconds = 0, 0, 0, 0
    cpu:SetScript("OnUpdate", function(_, elapsed)
        frames, seconds = frames + 1, seconds + elapsed
        if frames < CPU_WINDOW then return end
        frames = 0
        local profiler = CpuProfiler()
        if not profiler then return end
        local metric = Enum.AddOnProfilerMetric.RecentAverageTime
        readings, addonTime = readings + 1, addonTime + profiler.GetAddOnMetric(ADDON, metric)
        if seconds < 1 then return end
        self:AddCpuBar(addonTime / readings)
        readings, addonTime, seconds = 0, 0, 0
    end)
    -- A new open starts counting afresh, so the time the window was closed isn't in the first bar; Avg shows at once.
    cpu:SetScript("OnShow", function()
        frames, readings, addonTime, seconds = 0, 0, 0, 0
        self:PaintCpuFigures()
    end)
    self:ApplyCpuGraph()
end

function P:PaintCpuFigures()
    local cpu, profiler = self.cpu, CpuProfiler()
    if not profiler then return end
    local metric = Enum.AddOnProfilerMetric
    local figures = cpu.figures
    local avg, now = FormatSmall(profiler.GetAddOnMetric(ADDON, metric.SessionAverageTime), " ms"), FormatSmall(cpu.ms, " ms")
    if figures[1].shown ~= avg then figures[1].shown = avg; figures[1].value:SetText(avg) end
    if figures[2].shown ~= now then figures[2].shown = now; figures[2].value:SetText(now) end
end

-- ms: the addon's average time a frame over the bar's readings.
function P:AddCpuBar(ms)
    local cpu = self.cpu
    local samples = cpu.samples
    samples[cpu.head] = ms
    cpu.head = cpu.head % CPU_BARS + 1
    cpu.ms = ms
    local most = 0
    for i = 1, CPU_BARS do
        if samples[i] > most then most = samples[i] end
    end
    local top = most > 0 and math.max(CPU_TOP, math.log10(most)) or CPU_TOP
    local height = CPU_GRAPH - 1
    for i, bar in ipairs(cpu.bars) do
        local value = samples[(cpu.head + i - 2) % CPU_BARS + 1]
        local share = value > 0 and (math.log10(value) - CPU_LOW) / (top - CPU_LOW) or 0
        if share > 0 then
            bar:SetHeight(math.max(1, share * height))
            bar:Show()
        else
            bar:Hide()
        end
    end
    self:PaintCpuFigures()
end

-- Shows or hides the graph for its setting; the sidebar's list ends above whatever shows.
function P:ApplyCpuGraph()
    local on = HST.db.global.cpuGraph == true and CpuProfiler() ~= nil
    self.cpu:SetShown(on)
    self.sidebarBottom:SetHeight(on and 24 + CPU_ROW + 10 or 24)
end

-- The sidebar's right edge: drag it to widen or narrow the sidebar, right-click for its default width. It lights while
-- pointed at and turns gold while dragged; the drag follows the cursor once a frame, and only while dragging.
function P:CreateSidebarEdge(f, level)
    local edge = CreateFrame("Button", nil, f)
    edge:SetPoint("TOPLEFT", self.sidebar, "TOPRIGHT", -1, 0)
    edge:SetPoint("BOTTOMLEFT", self.sidebar, "BOTTOMRIGHT", -1, 0)
    edge:SetWidth(6)
    edge:SetFrameLevel(level)
    edge.line = W.Fill(edge, C.line, "OVERLAY")
    edge.line:SetPoint("TOPLEFT"); edge.line:SetPoint("BOTTOMLEFT"); edge.line:SetWidth(2)
    edge.line:Hide()
    local grab
    local function paint()
        local dragging = grab ~= nil
        edge.line:SetShown(dragging or edge:IsMouseOver())
        W.Paint(edge.line, dragging and C.accent or C.line)
    end
    local function follow()
        local x = GetCursorPosition() / f:GetEffectiveScale()
        local width = math.floor(x - grab - self.sidebar:GetLeft() + 0.5)
        width = Clamp(width, self.sidebarLeast or SIDEBAR_LEAST, self:SidebarMost())
        if width == self.sidebarWidth then return end
        State().sidebar = width
        self:Layout()
    end
    local function stop()
        if not grab then return end
        grab = nil
        edge:SetScript("OnUpdate", nil)
        paint()
    end
    edge:RegisterForClicks("RightButtonUp")
    edge:SetScript("OnMouseDown", function(_, button)
        if button ~= "LeftButton" then return end
        -- Where on the edge it was taken, so the edge stays under the cursor.
        grab = GetCursorPosition() / f:GetEffectiveScale() - self.sidebar:GetRight()
        edge:SetScript("OnUpdate", follow)
        paint()
    end)
    edge:SetScript("OnMouseUp", stop)
    edge:SetScript("OnHide", stop)
    edge:SetScript("OnClick", function()
        State().sidebar = nil
        self:Layout()
    end)
    edge:SetScript("OnEnter", paint)
    edge:SetScript("OnLeave", paint)
end

function P:CreateSearch(sidebar)
    local e = CreateFrame("EditBox", nil, sidebar)
    self.search = e
    e:SetPoint("TOPLEFT", PAD - 4, -PAD + 2)
    e:SetPoint("TOPRIGHT", -PAD + 4, -PAD + 2)
    e:SetHeight(28)
    e:SetFontObject("ChatFontNormal")
    e:SetTextInsets(30, 28, 0, 0)
    e:SetAutoFocus(false)
    e.SetBorderColor = W.Outline(e, 5, C.border, C.field)
    local icon = W.PixelIcon(e, W.ART .. "Search", 14, C.header)
    icon:SetPoint("LEFT", 10, 0)
    local placeholder = W.Text(e, "GameFontDisable", C.muted)
    placeholder:SetPoint("LEFT", 30, 0)
    placeholder:SetText("Search settings")
    local clear = CreateFrame("Button", nil, e)
    clear:SetSize(18, 18)
    clear:SetPoint("RIGHT", -6, 0)
    clear.icon = W.CloseIcon(clear, 10)
    clear:SetScript("OnClick", function() e:SetText(""); e:ClearFocus() end)
    clear:SetScript("OnEnter", function() W.Paint(clear.icon, C.bright) end)
    clear:SetScript("OnLeave", function() W.Paint(clear.icon, C.header) end)
    local function paint()
        local text = e:GetText()
        placeholder:SetShown(text == "" and not e:HasFocus())
        clear:SetShown(text ~= "")
        e.SetBorderColor(e:HasFocus() and C.accent or C.border)
    end
    e:SetScript("OnEditFocusGained", paint)
    e:SetScript("OnEditFocusLost", paint)
    e:SetScript("OnEscapePressed", function() if e:GetText() ~= "" then e:SetText("") else e:ClearFocus() end end)
    -- Enter opens the chosen result (the first, or one picked with the arrow keys).
    e:SetScript("OnEnterPressed", function()
        if self.searchTimer then self.searchTimer:Cancel(); self.searchTimer = nil; self:Search(e:GetText()) end
        e:ClearFocus()
        if self.mode == "search" then self:OpenCursor() end
    end)
    e:SetScript("OnArrowPressed", function(_, key)
        if self.mode ~= "search" then return end
        if key == "DOWN" then self:MoveCursor(1) elseif key == "UP" then self:MoveCursor(-1) end
    end)
    e:SetScript("OnTextChanged", function()
        paint()
        if self.searchTimer then self.searchTimer:Cancel() end
        self.searchTimer = C_Timer.NewTimer(0.15, function() self.searchTimer = nil; self:Search(e:GetText()) end)
    end)
    paint()
end

-- Whether a sidebar row is selected: in the list, the category scrolled to (All tweaks at the top); on a tweak's page,
-- its category.
function P:NavSelected(entry)
    if self.mode == "modules" then return entry.key == self.inView end
    if self.mode == "page" and self.view == "module" and entry.key then
        return HST:GetModule(self.openModule).info.category == entry.key
    end
    return false
end

-- The sidebar's nth row, its table reused from the last time the rows were listed (every field is set again).
local function NavEntry(entries, n, kind, key, text)
    local entry = entries[n] or {}
    entries[n] = entry
    entry.kind, entry.key, entry.text = kind, key, text
    return entry
end

-- A row's count as text ("3/7"), written anew only when one of its numbers changed.
local function SetCount(entry, on, count)
    if entry.on ~= on or entry.total ~= count then
        entry.on, entry.total = on, count
        entry.count = on .. "/" .. count
    end
end

-- How many tweaks each category has (navTotal) and has on (navOn), counted in one pass over the tweaks. Returns the
-- same for all of them.
local navOn, navTotal = {}, {}
local function CountTweaks()
    wipe(navOn)
    wipe(navTotal)
    local allOn, all = 0, 0
    for _, module in ipairs(HST:Features()) do
        local category, on = module.info.category, module:IsEnabled()
        all = all + 1
        if on then allOn = allOn + 1 end
        if category then
            navTotal[category] = (navTotal[category] or 0) + 1
            if on then navOn[category] = (navOn[category] or 0) + 1 end
        end
    end
    return allOn, all
end

-- The sidebar's rows: All tweaks, Pinned while a tweak is, then each category.
function P:NavEntries()
    local entries = self.navEntries or {}
    self.navEntries = entries
    local onCount, total, n = 0, 0, 1
    local home = NavEntry(entries, 1, "home", nil, "All tweaks")
    local pinnedOn, pinnedCount = PinnedCount()
    if pinnedCount > 0 then
        n = n + 1
        SetCount(NavEntry(entries, n, "category", PINNED, "Pinned"), pinnedOn, pinnedCount)
    end
    CountTweaks()
    for _, category in ipairs(HST.categories) do
        local on, count = navOn[category.key] or 0, navTotal[category.key] or 0
        if count > 0 then
            onCount, total = onCount + on, total + count
            n = n + 1
            SetCount(NavEntry(entries, n, "category", category.key, category.name), on, count)
        end
    end
    for i = #entries, n + 1, -1 do entries[i] = nil end
    SetCount(home, onCount, total)
    return entries
end

function P:RefreshNav()
    local child, y = self.navArea.child, 4
    local entries = self:NavEntries()
    -- The rows shown are always the first navCount.
    local shown = self.navCount or 0
    for i, entry in ipairs(entries) do
        local b = self.nav[i]
        if not b then
            b = NavButton(child)
            self.nav[i] = b
        end
        b.entry = entry
        if i == 2 then y = y + 6 end
        -- A row keeps its place and text while they stay the same (most navigation only moves the selection).
        if b.top ~= y then
            b.top = y
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", 0, -y)
            b:SetPoint("TOPRIGHT", 0, -y)
        end
        if b.text ~= entry.text then b.text = entry.text; b.label:SetText(entry.text) end
        if b.countText ~= entry.count then b.countText = entry.count; b.count:SetText(entry.count) end
        entry.selected = self:NavSelected(entry)
        b:Paint()
        if i > shown then b:Show() end
        y = y + NAV_ROW
    end
    for i = #entries + 1, shown do self.nav[i]:Hide() end
    self.navCount = #entries
    if self.navHeight ~= y then
        self.navHeight = y
        self.navArea:SetContentHeight(y + 4)
    end
    for kind, b in pairs(self.fixedNav) do b:SetSelected(self.mode == "page" and self.view == kind) end
    self:PaintPip()
end

-- Counts follow tweaks turning on and off, without rebuilding the rows.
function P:PaintNav()
    local allOn, all = CountTweaks()
    for _, b in ipairs(self.nav) do
        local entry = b:IsShown() and b.entry
        if entry then
            if entry.key == PINNED then
                SetCount(entry, PinnedCount())
            elseif entry.kind == "home" then
                SetCount(entry, allOn, all)
            else
                SetCount(entry, navOn[entry.key] or 0, navTotal[entry.key] or 0)
            end
            local text = entry.count
            if b.countText ~= text then b.countText = text; b.count:SetText(text) end
        end
    end
end

-- Moves the sidebar's selection without rebuilding its rows.
function P:PaintNavSelection()
    for _, b in ipairs(self.nav) do
        local entry = b:IsShown() and b.entry
        if entry then
            local selected = self:NavSelected(entry)
            if entry.selected ~= selected then entry.selected = selected; b:Paint() end
        end
    end
end

-- Selects the category whose tweaks are at the top of the list as it scrolls; All tweaks above the first. A category
-- picked in the sidebar stays selected until the list is scrolled by hand (the last ones can't reach the top).
function P:SpyNav()
    if self.navPinned or self.mode ~= "modules" then return end
    local scroll, key, best = self.list:GetVerticalScroll() + 8, nil, -1
    if scroll > 8.5 then
        for category, top in pairs(self.categoryTop) do
            if top <= scroll and top > best then key, best = category, top end
        end
    end
    if key ~= self.inView then
        self.inView = key
        self:PaintNavSelection()
    end
end

function P:NavClick(entry)
    if entry.kind == "home" or entry.kind == "category" then
        -- All tweaks glides to the top of the list, a category to its tweaks.
        self:ClearSearch()
        if self.mode ~= "modules" then self:ShowModules() end
        local top = entry.key and self.categoryTop[entry.key]
        if entry.key and not top then
            self.filter = "all"
            self:ShowModules()
            top = self.categoryTop[entry.key]
        end
        self.inView, self.navPinned = entry.key, true
        self:PaintNavSelection()
        self.list:GlideTo(top or 0)
    elseif entry.kind == "profiles" then
        self:ShowProfiles()
    elseif entry.kind == "about" then
        self:ShowAbout()
    elseif entry.kind == "notes" then
        self:ShowNotes()
    end
end

-- Pins a tweak to the top of the list, or unpins it.
function P:TogglePin(key)
    local pinned, index = Pinned(), PinIndex(key)
    if index then table.remove(pinned, index) else pinned[#pinned + 1] = key end
    if self.mode == "modules" then
        local scroll = self.list:GetVerticalScroll()
        self:ShowModules()
        self.list:SetVerticalScroll(math.min(scroll, math.max(0, self.list.child:GetHeight() - self.list:GetHeight())))
    else
        self:RefreshNav()
        if self.mode == "page" then self:RefreshHeader() end
    end
end

-- The version pip: its blinking dot while there are notes to read, and its look while pointed at or open.
function P:PaintPip()
    local pip = self.versionPip
    local unseen = HST:HasUnseenNotes() and HST:NotesDotOn()
    if pip.unseen ~= unseen then
        pip.unseen = unseen
        pip.dot:SetShown(unseen)
        if not unseen then pip.blink:Stop() elseif pip:IsVisible() then pip.blink:Play() end
        pip.text:SetPoint("CENTER", unseen and 5 or 0, 0)
        pip:SetWidth(math.floor(pip.text:GetStringWidth() + 22 + (unseen and 10 or 0)))
    end
    local open = self.mode == "page" and self.view == "notes"
    local lit = open or pip.hovered == true
    if pip.lit ~= lit then
        pip.lit = lit
        local tint = lit and C.pipLit or C.pipTint
        pip.paint(tint)
    end
    W.Paint(pip.text, pip.hovered and C.bright or open and C.accent or C.muted)
    self:PaintCog()
end

-- The cog: lit while pointed at, in the accent while its page shows.
function P:PaintCog()
    local cog = self.cog
    cog.hover:SetShown(cog.hovered == true)
    W.Paint(cog.icon, cog.hovered and C.bright or self.mode == "page" and self.view == "general" and C.accent or C.header)
end

---------------------------------------------------------------------------
-- Overview: every module with a switch, grouped by category, and a details
-- pane with the preview of the module under the mouse. Search results use it too.
---------------------------------------------------------------------------
function P:CreateOverview(main)
    local view = CreateFrame("Frame", nil, main)
    self.overview = view
    view:SetAllPoints()
    view.title = W.Text(view, "GameFontNormalHuge", C.bright)
    view.title:SetPoint("TOPLEFT", PAD, -PAD)
    view.sub = W.Text(view, "GameFontHighlight", C.body)
    self:CreateDetail(view)
    local detail = self.detail
    view.sub:SetPoint("TOPLEFT", view.title, "BOTTOMLEFT", 0, -6)
    view.sub:SetPoint("RIGHT", detail, "LEFT", -GAP, 0)
    view.sub:SetWordWrap(false)
    -- All, On, Off.
    self.filter = "all"
    self.filters = {}
    local anchor
    for _, key in ipairs({ "off", "on", "all" }) do
        local chip = Chip(view, key == "all" and "All" or key == "on" and "On" or "Off")
        chip:SetScript("OnClick", function() self.filter = key; self:ShowModules() end)
        if anchor then chip:SetPoint("RIGHT", anchor, "LEFT", -6, 0) else chip:SetPoint("TOPRIGHT", detail, "TOPLEFT", -GAP, -4) end
        anchor = chip
        self.filters[key] = chip
    end
    view.rule = W.FadeLine(view, C.line, 0.5)
    self.list = W.ScrollArea(view)
    self.list:SetPoint("BOTTOMRIGHT", detail, "BOTTOMLEFT", -GAP - SCROLLBAR, 0)
    self.list.onScroll = function() self:SpyNav() end
    self.list.onUserScroll = function() self.navPinned = nil end
    self:ListTop(false)
end

-- What the list shows when it has nothing: an icon, a title, a hint and buttons (see P:ShowEmpty). It hangs from a
-- fixed point EMPTY_RISE above the middle of its space, about half its usual height, so it sits centered. Built the
-- first time it shows.
local EMPTY_WIDTH, EMPTY_ICON, EMPTY_RISE = 400, 48, 100

function P:CreateEmpty(view)
    local e = CreateFrame("Frame", nil, view)
    self.empty = e
    e:SetWidth(EMPTY_WIDTH)
    -- Search: the logo in white, its magnifying glass in the logo's color.
    local search = CreateFrame("Frame", nil, e)
    search:SetSize(EMPTY_ICON, EMPTY_ICON)
    W.PixelIcon(search, W.ART .. "LogoSearch", EMPTY_ICON, C.bright):SetPoint("CENTER")
    W.PixelIcon(search, W.ART .. "LogoSearchGlass", EMPTY_ICON, C.logo):SetPoint("CENTER")
    e.icons = {
        search = search,
        off = W.PixelIcon(e, W.ART .. "LogoOff", EMPTY_ICON, C.muted),
        on = W.PixelIcon(e, W.ART .. "Logo", EMPTY_ICON, C.logo),
    }
    for _, icon in pairs(e.icons) do icon:SetPoint("TOP") end
    e.title = W.Text(e, "GameFontNormalLarge", C.bright, "CENTER")
    e.title:SetPoint("TOP", 0, -(EMPTY_ICON + 16))
    e.title:SetWidth(EMPTY_WIDTH)
    e.title:SetWordWrap(false)
    e.text = W.Text(e, "GameFontHighlight", C.muted, "CENTER")
    e.text:SetPoint("TOP", e.title, "BOTTOM", 0, -8)
    e.text:SetWidth(EMPTY_WIDTH)
    e.text:SetSpacing(3)
    e.buttons = { W.Button(e, "", "primary"), W.Button(e, "") }
    for _, b in ipairs(e.buttons) do b:SetScript("OnClick", function() if b.run then b.run() end end) end
    e:Hide()
end

-- Shows the empty list's message: spec.icon ("search", "off" or "on"), spec.title, spec.text and spec.buttons ({ text,
-- run } each, the first drawn primary). In the list's space, or in all the space under the header while the details
-- pane is hidden. Nothing in it is placed from a measured text height: the mode switch every search makes hides and
-- shows it, and a wrapped text measured right after can read a line short, which made the buttons jump as you typed.
-- The buttons hang from the hint's bottom instead, and the whole from a fixed point.
function P:ShowEmpty(spec)
    if not self.empty then self:CreateEmpty(self.overview) end
    local e = self.empty
    e:Show()
    for name, icon in pairs(e.icons) do icon:SetShown(name == spec.icon) end
    e.title:SetText(spec.title)
    e.text:SetText(spec.text)
    local buttons, width = spec.buttons or {}, 0
    for i, b in ipairs(e.buttons) do
        local entry = buttons[i]
        b:SetShown(entry ~= nil)
        if entry then
            -- Measured only when its text changes, so the buttons hold still while a search is typed.
            if b.text ~= entry[1] then
                b.text = entry[1]
                b.label:SetText(entry[1])
                b:Fit(120)
            end
            b.run = entry[2]
            width = width + b:GetWidth() + (i > 1 and 8 or 0)
        end
    end
    local x = -math.floor(width / 2)
    for i, b in ipairs(e.buttons) do
        if buttons[i] then
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", e.text, "BOTTOM", x, -20)
            x = x + b:GetWidth() + 8
        end
    end
    e:SetHeight(EMPTY_RISE * 2)
    e:ClearAllPoints()
    if self.detail:IsShown() then
        e:SetPoint("TOP", self.list, "CENTER", 0, EMPTY_RISE)
    else
        e:SetPoint("TOP", self.overview, "CENTER", 0, EMPTY_RISE - math.floor(self.listTop / 2))
    end
end

function P:CreateDetail(view)
    local d = CreateFrame("Frame", nil, view)
    self.detail = d
    d:SetPoint("TOPRIGHT", -PAD, -PAD)
    d:SetPoint("BOTTOMRIGHT", -PAD, PAD)
    d:SetWidth(DETAIL_MOST)
    W.Box(d, C.card, C.border)
    d.preview = CreateFrame("Frame", nil, d)
    d.preview:SetPoint("TOPLEFT", 12, -12)
    d.preview:SetPoint("TOPRIGHT", -12, -12)
    W.Box(d.preview, C.well, C.border, INNER)
    d.icon = d.preview:CreateTexture(nil, "ARTWORK")
    d.icon:SetSize(48, 48)
    d.icon:SetPoint("CENTER")
    d.title = W.Text(d, "GameFontNormalLarge", C.bright)
    d.title:SetPoint("TOPLEFT", d.preview, "BOTTOMLEFT", 2, -14)
    d.category = W.Text(d, "GameFontNormalSmall", C.header)
    d.category:SetPoint("TOPLEFT", d.title, "BOTTOMLEFT", 0, -4)
    d.text = W.Text(d, "GameFontHighlight", C.body)
    d.text:SetPoint("TOPLEFT", d.category, "BOTTOMLEFT", 0, -12)
    d.text:SetSpacing(4)
    d.status = W.Text(d, "GameFontNormalSmall", C.warning)
    d.status:SetPoint("TOPLEFT", d.text, "BOTTOMLEFT", 0, -12)
    d.button = W.Button(d, "Open settings", "primary")
    d.button:SetPoint("BOTTOMLEFT", 12, 12)
    d.button:SetPoint("BOTTOMRIGHT", -12, 12)
    d.examplesTitle = W.Text(d, "GameFontNormalSmall", C.header)
    d.examplesTitle:SetText("Settings")
    d.examples = {}
    d.button:SetScript("OnClick", function()
        if d.result then return self:OpenModule(d.result.owner, d.result.path, d.result.option) end
        self:OpenModule(self.detailModule:GetName())
    end)
end

-- Starts the list under the title, or under the line below it that search results have (sub).
function P:ListTop(sub)
    if sub == self.listSub then return end
    self.listSub = sub
    local view, top = self.overview, sub and 70 or 48
    view.sub:SetShown(sub)
    view.rule:ClearAllPoints()
    view.rule:SetPoint("TOPLEFT", PAD, -top)
    view.rule:SetPoint("TOPRIGHT", self.detail, "TOPLEFT", -GAP, PAD - top)
    self.list:SetPoint("TOPLEFT", PAD, -top - 8)
    self.listTop = top + 8
end

-- Draws a module's preview into its own 256 x 136 frame (one per place it shows in), scaled to fit. keep: the window
-- was only resized, so a stage already showing this preview is scaled and nothing else: drawing it again would start
-- its animation over on every frame of the drag.
function P:Stage(set, parent, info, scale, keep)
    local stage = set[info.key]
    if not stage then
        stage = CreateFrame("Frame", nil, parent)
        stage:SetSize(W.PREVIEW_WIDTH, W.PREVIEW_HEIGHT)
        stage:SetPoint("CENTER")
        set[info.key] = stage
    end
    if scale ~= stage.shownScale then stage.shownScale = scale; stage:SetScale(scale) end
    if keep and stage:IsShown() then return stage end
    stage:Show()
    info.preview(stage)
    return stage
end

-- The details pane's picture for a module: its preview, or its icon. keep: see P:Stage.
function P:ShowPreview(info, keep)
    local d = self.detail
    d.stages = d.stages or {}
    -- Of its stages, only the one shown last can be showing.
    if d.shownStage and d.shownStage ~= info.key then d.stages[d.shownStage]:Hide(); d.shownStage = nil end
    if info.preview then
        d.icon:Hide()
        d.shownStage = info.key
        self:Stage(d.stages, d.preview, info, (self.detailWidth - 26) / W.PREVIEW_WIDTH, keep)
    else
        d.icon:SetTexture(info.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
        d.icon:Show()
    end
end

function P:ShowDetail(module)
    local d, info = self.detail, module.info
    self.detailModule, d.result = module, nil
    d.title:SetText(info.name)
    d.category:SetText(CategoryName(info.category))
    d.text:SetText(info.description)
    self:ShowPreview(info)
    d.status:SetText(info.unavailable or "")
    d.status:SetShown(info.unavailable ~= nil)
    -- A tweak without settings is turned on and off by its row's switch alone.
    d.button.label:SetText("Open settings")
    d.button:SetShown(HasPage(module))
    d.button:SetDisabled(info.unavailable ~= nil)
    self:ShowExamples(module)
end

-- A few of a tweak's settings (info.examples: option keys, or { key, label } to name one more clearly out of its section;
-- else its first few), each with the page it's on, found in its options once and kept. field names another list
-- like info.examples, such as "essentials".
function P:Examples(module, field)
    field = field or "examples"
    self.exampleCache = self.exampleCache or {}
    local key = module:GetName() .. "/" .. field
    local found = self.exampleCache[key]
    if found then return found end
    found = {}
    local options = module.info.options and module.info.options()
    local wanted = module.info[field]
    if options then
        local seen = {}
        local function walk(group, chain, path)
            for _, entry in ipairs(Sorted(group.args)) do
                local o = entry.option
                local subChain = Extend(chain, o)
                if o.type == "group" then
                    local subPath = path
                    if not o.inline then subPath = { unpack(path) }; subPath[#subPath + 1] = entry.key end
                    walk(o, subChain, subPath)
                elseif not seen[entry.key] and (o.type == "toggle" or o.type == "range" or o.type == "select"
                    or o.type == "color" or o.type == "input" or o.type == "items") then
                    seen[entry.key] = true
                    found[#found + 1] = { key = entry.key, option = o, chain = subChain, path = path, owner = module:GetName() }
                end
            end
        end
        walk(options, { options }, {})
        if wanted then
            local byKey, picked = {}, {}
            for _, item in ipairs(found) do byKey[item.key] = item end
            for _, want in ipairs(wanted) do
                local item = byKey[type(want) == "table" and want[1] or want]
                if item then
                    if type(want) == "table" then item.label = want[2] end
                    picked[#picked + 1] = item
                end
            end
            found = picked
        else
            for i = #found, 5, -1 do found[i] = nil end
        end
    end
    self.exampleCache[key] = found
    return found
end

-- A row of the details pane's settings: its name, and its value (a color as a swatch).
function P:ExampleRow(index)
    local d = self.detail
    local row = d.examples[index]
    if row then return row end
    row = CreateFrame("Button", nil, d)
    d.examples[index] = row
    row:SetHeight(22)
    row.highlight = W.Tint(row, C.hover, TINT)
    row.label = W.Text(row, "GameFontHighlightSmall", C.body)
    row.label:SetPoint("LEFT", 4, 0)
    row.label:SetPoint("RIGHT", -96, 0)
    row.label:SetWordWrap(false)
    row.value = W.Text(row, "GameFontNormalSmall", C.header, "RIGHT")
    row.value:SetPoint("RIGHT", -4, 0)
    row.value:SetWidth(90)
    row.value:SetWordWrap(false)
    row.swatch = W.Fill(row, { 1, 1, 1, 1 }, "ARTWORK")
    row.swatch:SetSize(26, 12)
    row.swatch:SetPoint("RIGHT", -4, 0)
    row:SetScript("OnEnter", function(r) r.highlight:Show(); W.Paint(r.label, C.bright) end)
    row:SetScript("OnLeave", function(r) r.highlight:Hide(); W.Paint(r.label, C.body) end)
    row:SetScript("OnClick", function(r) self:OpenModule(r.item.owner, r.item.path, r.item.option) end)
    return row
end

-- Fills the details pane's settings for a tweak (none for nil), as many as fit between its description and the button.
function P:ShowExamples(module)
    local d = self.detail
    local items = module and HasPage(module) and self:Examples(module) or {}
    -- What the pane shows above them, and how many rows fit under that.
    local above = 12 + d.preview:GetHeight() + 14 + d.title:GetStringHeight() + 4 + d.category:GetStringHeight() + 12
        + d.text:GetStringHeight() + (d.status:IsShown() and 12 + d.status:GetStringHeight() or 0)
    local height = self.height - TITLE - 2 - PAD * 2
    local fits = math.floor((height - above - 12 - 26 - 12 - 22) / 22)
    local count = math.max(0, math.min(#items, fits))
    local width = self.detailWidth - 24
    for i = 1, count do
        local row, item = self:ExampleRow(i), items[i]
        local o = item.option
        row.item = item
        row:ClearAllPoints()
        row:SetPoint("BOTTOMLEFT", 12, 12 + 26 + 10 + (count - i) * 22)
        row:SetWidth(width)
        -- The item, which has the option and its key, is the option's info.
        row.label:SetText(item.label or Resolve(o.name, item))
        row.swatch:SetShown(o.type == "color")
        row.value:SetShown(o.type ~= "color")
        if o.type == "color" then
            local r, g, b, a = o.get(item)
            row.swatch:SetColorTexture(r, g, b, a or 1)
        elseif o.type == "toggle" then
            local on = o.get(item)
            row.value:SetText(on and "On" or "Off")
            W.Paint(row.value, on and C.accent or C.muted)
        else
            local text = ValueText(o, item)
            row.value:SetText(text ~= nil and text ~= "" and text or "None")
            W.Paint(row.value, text ~= nil and text ~= "" and C.header or C.muted)
        end
        row:Show()
    end
    for i = count + 1, #d.examples do d.examples[i]:Hide() end
    d.examplesTitle:ClearAllPoints()
    d.examplesTitle:SetPoint("BOTTOMLEFT", 16, 12 + 26 + 10 + count * 22 + 4)
    d.examplesTitle:SetShown(count > 0)
end

-- A setting found by search: its name and description, under the preview of the module it belongs to.
function P:ShowResultDetail(result)
    local d = self.detail
    d.result = result
    d.title:SetText(result.name)
    d.category:SetText(result.where)
    -- Read now, as the setting's page shows it: some say what's set (the search index keeps the text it was built with).
    d.text:SetText(Resolve(result.option.desc, result) or "")
    self:ShowPreview(HST:GetModule(result.owner).info)
    d.status:Hide()
    d.button.label:SetText("Go to setting")
    d.button:Show()
    d.button:SetDisabled(false)
    self:ShowExamples(nil)
end

-- A module's row: its name (what it does shows in the details as it's pointed at), a switch, and an arrow to its page. Switches line up whether or not the arrow
-- shows. A module without a page has no arrow, and clicking its row flips its switch.
-- A list row's pin, left of its switch: made the first time the row is pointed at or shows a pinned tweak, and shown
-- while it's pointed at or its tweak is pinned.
function RowPin(row, shown)
    local pin = row.pin
    if not pin then
        pin = PinButton(row)
        row.pin = pin
        pin:SetPoint("RIGHT", row.switch, "LEFT", -6, 0)
        pin:SetScript("OnClick", function() P:TogglePin(row.module:GetName()) end)
        pin.onEnter = function() row:GetScript("OnEnter")(row) end
        pin.onLeave = function() row:GetScript("OnLeave")(row) end
        pin.isShown = true
    end
    if pin.isShown ~= shown then pin.isShown = shown; pin:SetShown(shown) end
    return pin
end

function P:ModuleRow(index)
    local row = self.rows[index]
    if row then return row end
    row = CreateFrame("Button", nil, self.list.child)
    self.rows[index] = row
    row:SetHeight(MODULE_ROW)
    row.highlight = W.Tint(row, C.hover, TINT)
    row.cursor = W.Tint(row, C.selected, TINT)
    row.label = W.Text(row, "GameFontNormal", C.text)
    row.label:SetPoint("LEFT", 12, 0)
    row.label:SetPoint("RIGHT", -100, 0)
    row.label:SetWordWrap(false)
    row.switch = W.Switch(row)
    row.switch:SetPoint("RIGHT", -38, 0)
    row.switch.onClick = function() Flip(row.module, true) end
    row.switch.onEnter = function() row:GetScript("OnEnter")(row) end
    row.switch.onLeave = function() row:GetScript("OnLeave")(row) end
    row.arrow = W.Chevron(row, 14, C.header)
    row.arrow:SetPoint("RIGHT", -10, 0)
    row:SetScript("OnEnter", function(r)
        RowPin(r, true)
        r.highlight:Show()
        W.Paint(r.label, C.bright)
        W.Paint(r.arrow, C.accent)
        self:ShowDetail(r.module)
    end)
    row:SetScript("OnLeave", function(r)
        if r.pin and not r.pin.pinned and not r:IsMouseOver() then RowPin(r, false) end
        r.highlight:Hide()
        W.Paint(r.label, r.module.info.unavailable and C.disabled or C.text)
        W.Paint(r.arrow, C.header)
    end)
    row:SetScript("OnClick", function(r)
        if HasPage(r.module) then return self:OpenModule(r.module:GetName()) end
        Flip(r.module)
    end)
    return row
end

-- Category headers in the list, made once each.
function P:ListHeader(key, text)
    local header = self.headers[key]
    if not header then
        header = W.Header(self.list.child, text)
        self.headers[key] = header
    end
    return header
end

-- Places category headers and module rows in the list, which is self.listHeight high. Rows are reused in order, and a
-- row that stays shown isn't hidden first: showing a row runs its switch's OnShow work. The rows shown are always the
-- first rowCount, and each is placed again only when it moved.
function P:LayoutModules(modules)
    local y, used, shown = 0, 0, self.rowCount or 0
    -- Headers, like rows, are placed again only when they moved, and hidden at the end if no category took them.
    local pass = (self.layoutPass or 0) + 1
    self.layoutPass = pass
    -- A search's arrow-key highlight goes with it (P:PaintCursor draws it again when a search lays rows out).
    for _, row in ipairs(self.rows) do row.cursor:Hide() end
    self.categoryTop = {}
    local width = self.listWidth
    local function Place(module)
        used = used + 1
        local row = self:ModuleRow(used)
        row.module = module
        if row.top ~= y then
            row.top = y
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 0, -y)
        end
        if row.placedWidth ~= width then row.placedWidth = width; row:SetWidth(width) end
        if used > shown then row:Show() end
        y = y + MODULE_ROW
    end
    local function Head(key, name)
        if y > 0 then y = y + 10 end
        local header = self:ListHeader(key, name)
        header.pass = pass
        if header.top ~= y or not header:IsShown() then
            header.top = y
            header:ClearAllPoints()
            header:SetPoint("TOPLEFT", 0, -y)
        end
        if header.placedWidth ~= width then header.placedWidth = width; header:SetWidth(width) end
        if not header:IsShown() then header:Show() end
        self.categoryTop[key] = y
        y = y + 30
    end
    -- Pinned tweaks first, in the order pinned, and again in their own categories.
    for _, key in ipairs(Pinned()) do
        for _, module in ipairs(modules) do
            if module:GetName() == key then
                if not self.categoryTop[PINNED] then Head(PINNED, "Pinned") end
                Place(module)
            end
        end
    end
    for _, category in ipairs(HST.categories) do
        local first = true
        for _, module in ipairs(modules) do
            if module.info.category == category.key then
                if first then
                    first = false
                    Head(category.key, category.name)
                end
                Place(module)
            end
        end
    end
    for _, header in pairs(self.headers) do
        if header.pass ~= pass and header:IsShown() then header:Hide() end
    end
    for i = used + 1, shown do self.rows[i]:Hide() end
    self.rowCount = used
    self.listHeight = y
end

-- skipResults: the result rows are about to be filled anew (P:LayoutResults).
function P:RefreshRows(skipResults)
    for i = 1, self.rowCount or 0 do
        local row = self.rows[i]
        local module = row.module
        if module then
            -- What a row shows of its module is set once; after that only its being on or off changes (its switch
            -- slides then, not when the row is reused for another module).
            local info, same = module.info, row.drawn == module
            if not same then
                row.drawn = module
                row.label:SetText(info.name)
                W.Paint(row.label, info.unavailable and C.disabled or C.text)
                row.switch:SetDisabledLook(info.unavailable ~= nil)
                row.switch.tipTitle = info.name
                row.arrow:SetShown(HasPage(module))
            end
            local on = module:IsEnabled()
            row.switch:SetOn(on, same)
            local pinned = PinIndex(module:GetName()) ~= nil
            if pinned or row.pin then
                RowPin(row, pinned or row:IsMouseOver()):SetPinned(pinned)
            end
        end
    end
    -- Result rows only show in search mode (P:ShowModules hides them for the list).
    if self.mode == "search" and not skipResults then
        for _, row in ipairs(self.results) do
            if row:IsShown() and row.result then self:PaintResult(row) end
        end
    end
end

function P:ShowModules()
    -- The list is shown afresh, so the sidebar follows it again (P:NavClick pins it after).
    self.navPinned = nil
    self:ClearSearch()
    self:SetMode("modules")
    local all, shown = HST:Features(), {}
    for _, module in ipairs(all) do
        if self.filter == "all" or (self.filter == "on") == module:IsEnabled() then shown[#shown + 1] = module end
    end
    local view = self.overview
    view.title:SetText("Tweaks")
    self:ListTop(false)
    for key, chip in pairs(self.filters) do chip:SetSelected(key == self.filter) end
    self:LayoutModules(shown)
    for _, row in ipairs(self.results) do row:Hide() end
    if self.moreResults then self.moreResults:Hide() end
    self:RefreshRows()
    self.list:SetContentHeight(self.listHeight + 20)
    -- Kept for laying the list out again at another size (P:Relayout).
    self.overviewShown = shown
    self.detail:Show()
    if #shown == 0 then
        local showAll = { "Show all tweaks", function() self.filter = "all"; self:ShowModules() end }
        if self.filter == "on" then
            self:ShowEmpty({ icon = "off", title = "No tweaks are on", text = "Turn one on from the full list.",
                buttons = { showAll } })
        else
            self:ShowEmpty({ icon = "on", title = "Every tweak is on", text = "",
                buttons = { showAll } })
        end
    elseif self.empty then
        self.empty:Hide()
    end
    local detail = self.detailModule
    if not detail or (#shown > 0 and self.filter ~= "all" and (self.filter == "on") ~= detail:IsEnabled()) then
        detail = shown[1] or all[1]
    end
    self:ShowDetail(detail)
    self:SpyNav()
    self:RefreshNav()
end

-- A module without a page (/hst <module>): the list, scrolled to its row, lit up, with its details.
function P:ShowInList(module)
    if self.filter ~= "all" and (self.filter == "on") ~= module:IsEnabled() then self.filter = "all" end
    self:ShowModules()
    for _, row in ipairs(self.rows) do
        if row:IsShown() and row.module == module then
            self.list:ScrollTo(row.top - 40)
            self:Flash(row)
            break
        end
    end
    self:ShowDetail(module)
end

---------------------------------------------------------------------------
-- Page view: a header (with the module's switch), tabs for its pages, the
-- settings, and the live preview beside or above them.
---------------------------------------------------------------------------
function P:CreatePageView(main)
    local view = CreateFrame("Frame", nil, main)
    self.pageView = view
    view:SetAllPoints()
    local header = CreateFrame("Frame", nil, view)
    self.pageHeader = header
    header:SetPoint("TOPLEFT", PAD, -PAD)
    header:SetPoint("TOPRIGHT", -PAD, -PAD)
    header.title = W.Text(header, "GameFontNormalHuge", C.bright)
    header.title:SetPoint("TOPLEFT", 0, 0)
    header.crumb = W.Text(header, "GameFontNormalSmall", C.header)
    header.crumb:SetPoint("TOPLEFT", header.title, "BOTTOMLEFT", 0, -6)
    header.crumb:SetWordWrap(false)
    -- On a tweak's page the crumb is in parts that take you back (P:SetCrumbs), and why the tweak isn't available
    -- follows them. The crumb keeps its text, hidden, so the header measures the same.
    header.parts = {}
    header.crumbNote = W.Text(header, "GameFontNormalSmall", C.warning)
    header.crumbNote:SetWordWrap(false)
    header.text = W.Text(header, "GameFontHighlight", C.body)
    header.text:SetSpacing(3)
    -- The module's own switch, with "On" or "Off" beside it.
    header.toggle = W.Switch(header)
    header.toggle:SetPoint("TOPRIGHT", 0, -4)
    header.toggle.onClick = function(on) if self.openModule then HST:SetFeatureEnabled(self.openModule, on) end end
    header.state = W.Text(header, "GameFontNormal", C.text, "RIGHT")
    header.state:SetPoint("RIGHT", header.toggle, "LEFT", -8, 0)
    header.pin = PinButton(header)
    header.pin:SetPoint("RIGHT", header.state, "LEFT", -8, 0)
    header.pin:SetScript("OnClick", function() if self.openModule then self:TogglePin(self.openModule) end end)
    header.importBtn = TextButton(header, "Import", "GameFontNormalSmall")
    header.importBtn:SetPoint("RIGHT", header.pin, "LEFT", -10, 0)
    header.importBtn:SetScript("OnClick", function()
        if self.openModule then HST:ShowModuleImport(self.openModule) end
    end)
    header.importBtn:Hide()
    header.exportBtn = TextButton(header, "Export", "GameFontNormalSmall")
    header.exportBtn:SetPoint("RIGHT", header.importBtn, "LEFT", -10, 0)
    header.exportBtn:SetScript("OnClick", function()
        if self.openModule then HST:ShowModuleExport(self.openModule) end
    end)
    header.exportBtn:Hide()
    -- On the patch notes, the New Patch Dot switch in its place, level with the line under the title (P:RefreshHeader).
    header.notesDot = NotesDotToggle(header)
    header.notesDot:Hide()
    -- Tabs for the pages, chips for a page's sub-pages, and the preview's show/hide.
    header.rule = W.Fill(view, C.border, "BORDER")
    W.Line(header.rule)
    local tabBar = W.Fill(view, C.accent, "OVERLAY")
    tabBar:SetHeight(2)
    tabBar:Hide()
    self.tabBar = tabBar
    header.previewToggle = TextButton(view, "Hide preview", "GameFontNormalSmall")
    header.previewToggle:SetScript("OnClick", function()
        local state = State()
        state.hidePreview = not state.hidePreview or nil
        self:LayoutPageView()
    end)
    self.pageArea = W.ScrollArea(view)
    -- Live preview.
    local live = W.Card(view)
    self.live = live
    live.area = CreateFrame("Frame", nil, live)
    W.Inside(live.area, live)
    if live.area.SetClipsChildren then live.area:SetClipsChildren(true) end
    W.Box(live.area, C.well, nil, { radius = W.BOX_RADIUS - 1 })
    live:Hide()
end

-- Over the tabs, settings and preview while the module is off: a dimmed backdrop that takes the mouse, and a box in
-- its middle with the module's preview, dimmed under the struck-through logo (or the logo alone), saying it's off, and
-- a button to turn it on. Built the first time it shows.
function P:CreateOffOverlay()
    local view, header = self.pageView, self.pageHeader
    local off = CreateFrame("Frame", nil, view)
    self.offOverlay = off
    off:SetPoint("TOPLEFT", header, "BOTTOMLEFT", -PAD, -6)
    off:SetPoint("BOTTOMRIGHT", view, "BOTTOMRIGHT")
    off:SetFrameLevel(view:GetFrameLevel() + 100)
    off:EnableMouse(true)
    off:EnableMouseWheel(true)
    off:SetScript("OnMouseWheel", function() end)
    W.Fill(off, C.shade):SetAllPoints()
    local box = W.Card(off)
    off.box = box
    box:SetPoint("CENTER")
    box:SetWidth(OFF_WIDTH)
    box.preview = CreateFrame("Frame", nil, box)
    box.preview:SetPoint("TOPLEFT", OFF_PAD, -OFF_PAD)
    box.preview:SetPoint("TOPRIGHT", -OFF_PAD, -OFF_PAD)
    box.preview:SetHeight(OFF_PREVIEW)
    if box.preview.SetClipsChildren then box.preview:SetClipsChildren(true) end
    W.Box(box.preview, C.well, C.border, INNER)
    box.stages = {}
    -- Above the preview's stages: a dark veil and the logo in its middle.
    local veil = CreateFrame("Frame", nil, box.preview)
    veil:SetAllPoints()
    veil:SetFrameLevel(box.preview:GetFrameLevel() + 100)
    W.Box(veil, C.veil, nil, INNER)
    W.PixelIcon(veil, W.ART .. "LogoOff", OFF_ICON, C.text):SetPoint("CENTER")
    box.icon = W.PixelIcon(box, W.ART .. "LogoOff", OFF_ICON, C.muted)
    box.icon:SetPoint("TOP", 0, -OFF_PAD)
    box.title = W.Text(box, "GameFontNormalLarge", C.bright, "CENTER")
    box.title:SetWidth(OFF_WIDTH - 2 * OFF_PAD)
    box.text = W.Text(box, "GameFontHighlight", C.muted, "CENTER")
    box.text:SetWidth(OFF_WIDTH - 2 * OFF_PAD)
    box.text:SetSpacing(3)
    box.button = W.Button(box, "Turn on", "primary")
    box.button:Fit(120)
    box.button:SetPoint("TOP", box.text, "BOTTOM", 0, -18)
    box.button:SetScript("OnClick", function()
        W.Play("IG_MAINMENU_OPTION_CHECKBOX_ON")
        if self.openModule then HST:SetFeatureEnabled(self.openModule, true) end
    end)
    off:Hide()
end

-- Shows the off overlay for the open module when it's off, or hides it.
function P:RefreshOffOverlay(module, on)
    if not module or on or not self.pageOptions then
        if self.offShown then self.offShown = false; self.offOverlay:Hide() end
        return
    end
    if not self.offOverlay then self:CreateOffOverlay() end
    local off = self.offOverlay
    local box, info = off.box, module.info
    local unavailable = info.unavailable
    box.title:SetText(info.name .. (unavailable and " isn't available" or " is off"))
    box.text:SetText(unavailable or "Turn it on to change its settings.")
    box.button:SetShown(not unavailable)
    -- Of its stages, only the one shown last can be showing.
    if box.shownStage and box.shownStage ~= info.key then box.stages[box.shownStage]:Hide(); box.shownStage = nil end
    local previewed = info.preview ~= nil
    box.preview:SetShown(previewed)
    box.icon:SetShown(not previewed)
    local y = OFF_PAD
    if previewed then
        box.shownStage = info.key
        self:Stage(box.stages, box.preview, info, OFF_PREVIEW / W.PREVIEW_HEIGHT)
        y = y + OFF_PREVIEW + 16
    else
        y = y + OFF_ICON + 14
    end
    box.title:ClearAllPoints()
    box.title:SetPoint("TOP", 0, -y)
    y = y + box.title:GetStringHeight()
    box.text:ClearAllPoints()
    box.text:SetPoint("TOP", 0, -(y + 6))
    local height = y + 6 + box.text:GetStringHeight() + OFF_PAD
    if not unavailable then height = height + 18 + box.button:GetHeight() end
    box:SetHeight(math.floor(height + 0.5))
    if not self.offShown then self.offShown = true; off:Show() end
end

-- A tab (top level page) or chip (sub-page) button, from its pool.
function P:TabButton(pool, index, chip)
    local b = pool[index]
    if b then return b end
    if chip then
        b = Chip(self.pageView, "")
    else
        b = CreateFrame("Button", nil, self.pageView)
        b:SetHeight(28)
        b.label = W.Text(b, "GameFontNormal", C.text, "CENTER")
        b.label:SetPoint("CENTER", 0, 1)
        b.line = W.Fill(b, C.accent, "ARTWORK")
        b.line:SetPoint("BOTTOMLEFT", 6, 0); b.line:SetPoint("BOTTOMRIGHT", -6, 0); b.line:SetHeight(2)
        function b:SetText(value)
            self.label:SetText(value)
            self:SetWidth(self.label:GetStringWidth() + 24)
        end
        function b:SetSelected(selected)
            self.isSelected = selected
            self.line:SetShown(selected and not (P.tabBar and P.tabBar:IsShown()))
            W.Paint(self.label, selected and C.accent or C.text)
        end
        b:SetScript("OnEnter", function(self) if not self.isSelected then W.Paint(self.label, C.bright) end end)
        b:SetScript("OnLeave", function(self) W.Paint(self.label, self.isSelected and C.accent or C.text) end)
    end
    b:SetScript("OnClick", function(self)
        W.Play("IG_CHARACTER_INFO_TAB")
        P:OpenModule(P.openModule, self.path)
    end)
    pool[index] = b
    return b
end

-- Places tab buttons left to right from (x, y), wrapping within width; returns the height used.
local function FlowButtons(buttons, count, x0, y, width, height, gap)
    local x = x0
    for i = 1, count do
        local b = buttons[i]
        local w = b:GetWidth()
        if x > x0 and x + w > x0 + width then x, y = x0, y + height + 4 end
        b.flowX, b.flowY, b.flowW = x, y, w
        b:ClearAllPoints()
        b:SetPoint("TOPLEFT", x, -y)
        b:Show()
        x = x + w + gap
    end
    for i = count + 1, #buttons do buttons[i]:Hide() end
    return y + height
end

-- Smoothly glides the shared 2px accent underline to the active page tab (snaps across modules, rows, or on first open).
function P:SyncTabBar(animate)
    local bar = self.tabBar
    if not bar then return end
    local active
    for i = 1, self.tabCount do
        local b = self.tabs[i]
        if b and b.isSelected then active = b; break end
    end
    if not (active and active.flowX and active.flowW) then
        bar:Hide()
        return
    end
    for i = 1, self.tabCount do
        local b = self.tabs[i]
        if b and b.line then b.line:Hide() end
    end
    local tx, ty, tw = active.flowX + 6, -math.floor(active.flowY + 26 + 0.5), math.max(12, active.flowW - 12)
    local sameModule = bar._owner == self.openModule
    bar._owner = self.openModule
    local wasShown = bar:IsShown()
    bar:Show()
    -- Across modules, or onto another line of tabs, it's put there: only a move along the same line glides.
    W.Glide(bar, "TOPLEFT", tx, ty, tw, animate and sameModule and wasShown, 0.15)
end

-- Whether a module's settings page shows a preview. info.pagePreview = false keeps its sketch to the tweak list.
local function HasPagePreview(info)
    return info ~= nil and (info.livePreview ~= nil or (info.preview ~= nil and info.pagePreview ~= false))
end

-- The page view's widths: settings, and the preview (above them by default so settings always get the full
-- 2-column grid, or beside them only when the main canvas is wide enough to keep >= TWO_COL_INNER beside the preview).
function P:PageGeometry()
    local main = self.width - self.sidebarWidth - 2
    local info = self.pageInfo
    local dock
    -- The preview takes a share of the canvas, not its smallest width, so whether it fits beside the settings is
    -- answered by the width it would really leave them: anything less than two columns puts it above instead.
    local beside = Clamp(math.floor(main * 0.32), SIDE_LEAST, SIDE_MOST)
    if HasPagePreview(info) then
        if State().hidePreview then dock = nil
        elseif info.previewDock == "top" then dock = "top"
        -- A card loses its own padding out of the settings width before it can hold two columns (LayoutCard's padX).
        elseif main - PAD * 2 - SCROLLBAR - beside - GAP >= TWO_COL_INNER + (W.theme.round and 4 or 1) * 2 then
            dock = "side"
        else dock = "top" end
    end
    local side = dock == "side" and beside or 0
    local content = main - PAD * 2 - SCROLLBAR - (side > 0 and side + GAP or 0)
    return main, dock, side, content
end

-- Places the header, tabs, preview and settings for the window's size. resized: only the size changed (P:Stage's keep).
function P:LayoutPageView(resized)
    if self.mode ~= "page" then return end
    local view, header = self.pageView, self.pageHeader
    local main, dock, side, content = self:PageGeometry()
    local module = self.view == "module"
    -- Header: title, where it is, and the module's description beside its switch, Pin, and Export/Import.
    local shareWidth = header.shownShare and (header.exportBtn:GetWidth() + header.importBtn:GetWidth() + 20) or 0
    local textWidth = main - PAD * 2 - (module and 110 + header.pin:GetWidth() + 12 + shareWidth or self.view == "notes" and header.notesDot:GetWidth() + 16 or 0)
    header.title:SetWidth(textWidth)
    header.crumb:SetWidth(textWidth)
    local y = header.title:GetStringHeight() + 6 + header.crumb:GetStringHeight()
    header.text:ClearAllPoints()
    if header.text:GetText() and header.text:GetText() ~= "" then
        header.text:SetWidth(textWidth)
        header.text:SetPoint("TOPLEFT", 0, -y - 10)
        header.text:Show()
        y = y + 10 + header.text:GetStringHeight()
    else
        header.text:Hide()
    end
    header:SetHeight(y)
    y = PAD + y + 12
    -- Tabs and the preview toggle on one line, the toggle at its right.
    local toggle = header.previewToggle
    toggle:SetShown(module and HasPagePreview(self.pageInfo))
    toggle.label:SetText(State().hidePreview and "Show preview" or "Hide preview")
    toggle:SetWidth(toggle.label:GetStringWidth() + 16)
    toggle:ClearAllPoints()
    toggle:SetPoint("TOPRIGHT", view, "TOPRIGHT", -PAD, -y - 3)
    local tabWidth = main - PAD * 2 - (toggle:IsShown() and toggle:GetWidth() + 12 or 0)
    local tabsBottom = y
    if self.tabCount > 0 then
        tabsBottom = FlowButtons(self.tabs, self.tabCount, PAD, y, tabWidth, 28, 2)
        self:SyncTabBar(true)
    else
        for _, tab in ipairs(self.tabs) do tab:Hide() end
        if self.tabBar then self.tabBar:Hide() end
    end
    if self.tabCount == 0 and toggle:IsShown() then tabsBottom = y + 28 end
    y = tabsBottom
    header.rule:ClearAllPoints()
    header.rule:SetPoint("TOPLEFT", view, "TOPLEFT", PAD, -y)
    header.rule:SetPoint("TOPRIGHT", view, "TOPRIGHT", -PAD, -y)
    header.rule:SetShown(y > PAD)
    y = y + 10
    if self.chipCount > 0 then
        y = FlowButtons(self.chips, self.chipCount, PAD, y, main - PAD * 2, 22, 6) + 10
    else
        for _, chip in ipairs(self.chips) do chip:Hide() end
    end
    -- The preview, then the settings.
    local live, bottom = self.live, PAD
    live:ClearAllPoints()
    live:SetShown(dock ~= nil)
    local area = self.pageArea
    area:ClearAllPoints()
    if dock == "top" then
        local top = Clamp(math.floor((self.height - TITLE) * 0.25), TOP_LEAST, TOP_MOST)
        live:SetPoint("TOPLEFT", PAD, -y)
        live:SetPoint("TOPRIGHT", -PAD, -y)
        live:SetHeight(top)
        live.areaWidth, live.areaHeight = main - PAD * 2 - 2, top - 2
        y = y + top + GAP
    elseif dock == "side" then
        live:SetPoint("TOPRIGHT", -PAD, -y)
        live:SetPoint("BOTTOMRIGHT", -PAD, bottom)
        live:SetWidth(side)
        live.areaWidth, live.areaHeight = side - 2, self.height - TITLE - 2 - y - bottom - 2
    end
    -- On the patch notes, their rail of releases takes the left of it when there's room (P:PlaceNotesRail).
    local rail = self:PlaceNotesRail(y, bottom, content)
    content = content - rail
    area:SetPoint("TOPLEFT", PAD + rail, -y)
    area:SetPoint("BOTTOMRIGHT", -PAD - SCROLLBAR - (dock == "side" and side + GAP or 0), bottom)
    self.pageArea.child:SetWidth(content)
    if self.page then
        self:LayoutPage(self.page, content)
        area:SetContentHeight(self.page.height + PAD)
    end
    self:DrawLivePreview(resized)
end

-- Draws the open module's live preview: its own (info.livePreview(frame, width, height, path)) when it has one,
-- else its preview sketch scaled up to fit. Every settings change draws it again. resized: see P:LayoutPageView.
function P:DrawLivePreview(resized)
    local live, info = self.live, self.pageInfo
    if not (live:IsShown() and info) then return end
    -- Of the live frames and stages, only the ones shown last can be showing.
    if self.shownLive and self.shownLive ~= info.key then self.lives[self.shownLive]:Hide(); self.shownLive = nil end
    if self.shownStage and (self.shownStage ~= info.key or info.livePreview) then
        self.stages[self.shownStage]:Hide()
        self.shownStage = nil
    end
    local width, height = live.areaWidth, math.max(40, live.areaHeight)
    if info.livePreview then
        local frame = self.lives[info.key]
        if not frame then
            frame = CreateFrame("Frame", nil, live.area)
            frame:SetAllPoints()
            self.lives[info.key] = frame
        end
        frame:Show()
        self.shownLive = info.key
        info.livePreview(frame, width, height, self.openPath or {})
    else
        local scale = Clamp(math.min((width - 16) / W.PREVIEW_WIDTH, (height - 16) / W.PREVIEW_HEIGHT), 0.5, 1.6)
        self.shownStage = info.key
        self:Stage(self.stages, live.area, info, scale, resized)
    end
end

-- Fills the page header: title, where you are and a description.
function P:SetHeader(title, crumb, text)
    local header = self.pageHeader
    header.title:SetText(title)
    header.crumb:SetText(crumb or "")
    -- A tweak's page shows its crumb in parts (P:SetCrumbs); other pages, as it is.
    if self.view ~= "module" and header.crumbCount then
        header.crumbCount = nil
        header.crumb:Show()
        for _, part in ipairs(header.parts) do part:Hide(); part.sep:Hide() end
        header.crumbNote:Hide()
    end
    header.text:SetText(text or "")
end

-- A part of a tweak's crumb, from its pool: a category or page name, after the part before it and a >.
function P:CrumbPart(index)
    local header = self.pageHeader
    local part = header.parts[index]
    if part then return part end
    part = CreateFrame("Button", nil, header)
    part:SetHeight(18)
    part.label = W.Text(part, "GameFontNormalSmall", C.header)
    part.label:SetPoint("LEFT")
    part.sep = W.Text(header, "GameFontNormalSmall", C.header)
    part.sep:SetText(">")
    local previous = header.parts[index - 1]
    if previous then
        part.sep:SetPoint("LEFT", previous, "RIGHT", 7, 0)
        part:SetPoint("LEFT", part.sep, "RIGHT", 7, 0)
    else
        part:SetPoint("LEFT", header.crumb, "LEFT")
    end
    part:SetScript("OnEnter", function(b) W.Paint(b.label, C.bright) end)
    part:SetScript("OnLeave", function(b) W.Paint(b.label, C.header) end)
    part:SetScript("OnClick", function() self:CrumbClick(index) end)
    header.parts[index] = part
    return part
end

-- A tweak's crumb: its category, then the names of the pages down to the open one. Each but the last is a link.
function P:SetCrumbs(category, names)
    local header = self.pageHeader
    local count = #names + 1
    -- Only what changed is written: moving between pages mostly changes the last part.
    for i = 1, count do
        local part = self:CrumbPart(i)
        local text = i == 1 and category or names[i - 1]
        if part.text ~= text then
            part.text = text
            part.label:SetText(text)
            part:SetWidth(math.ceil(part.label:GetStringWidth()))
        end
        -- The last part is where you are.
        local link = i < count
        if part.link ~= link then
            part.link = link
            part:EnableMouse(link)
            W.Paint(part.label, C.header)
        end
    end
    if header.crumbCount ~= count then
        header.crumbCount = count
        header.crumb:Hide()
        for i, part in ipairs(header.parts) do
            -- A part hidden while pointed at missed its OnLeave.
            if i <= count and not part:IsShown() then W.Paint(part.label, C.header) end
            part:SetShown(i <= count)
            part.sep:SetShown(i > 1 and i <= count)
        end
        header.crumbNote:ClearAllPoints()
        header.crumbNote:SetPoint("LEFT", header.parts[count], "RIGHT", 12, 0)
    end
end

-- A crumb part clicked: its category in the tweak list, or its page.
function P:CrumbClick(index)
    if index == 1 then return self:NavClick({ kind = "category", key = self.pageInfo.category }) end
    W.Play("IG_CHARACTER_INFO_TAB")
    self:OpenModule(self.openModule, { unpack(self.openPath, 1, index - 1) })
end

-- The header's switch and its On/Off, and the overlay over the settings while the module is off.
function P:RefreshHeader()
    local header = self.pageHeader
    local module = self.view == "module" and HST:GetModule(self.openModule)
    -- Only what changed is set: every settings change refreshes the header.
    local switch, notes = module ~= false, self.view == "notes"
    if switch ~= header.shownSwitch then
        header.shownSwitch = switch
        header.toggle:SetShown(switch)
        header.state:SetShown(switch)
        header.pin:SetShown(switch)
    end
    if notes ~= header.shownNotes then header.shownNotes = notes; header.notesDot:SetShown(notes) end
    if notes then
        header.notesDot:Refresh()
        -- Centered on the crumb's line (both one line, so their heights hold).
        local middle = header.title:GetStringHeight() + 6 + header.crumb:GetStringHeight() / 2
        header.notesDot:ClearAllPoints()
        header.notesDot:SetPoint("RIGHT", header, "TOPRIGHT", 0, -math.floor(middle + 0.5))
    end
    local share = switch and HST:CanShareModule(self.openModule) or false
    if share ~= header.shownShare then
        header.shownShare = share
        header.exportBtn:SetShown(share)
        header.importBtn:SetShown(share)
    end
    if not module then return self:RefreshOffOverlay(nil) end
    local on, info = module:IsEnabled(), module.info
    -- It slides when this module is turned on or off, not when another one opens.
    header.toggle:SetOn(on, header.module == module)
    header.module = module
    header.toggle:SetDisabledLook(info.unavailable ~= nil)
    if on ~= header.shownOn then
        header.shownOn = on
        header.state:SetText(on and "On" or "Off")
        W.Paint(header.state, on and C.accent or C.muted)
    end
    header.pin:SetPinned(PinIndex(self.openModule) ~= nil)
    header.crumbNote:SetText(info.unavailable or "")
    header.crumbNote:SetShown(info.unavailable ~= nil)
    self:RefreshOffOverlay(module, on)
end

-- Shows a settings page's content. id names it in the page cache. focus, a setting's option (or its key, which sections
-- on one page can share), is scrolled to and flashed. essentials: the settings of the Essentials page group belongs to.
function P:ShowPage(id, group, gate, focus, essentials)
    self:StopFlash()
    -- Of the pages built, only the one shown last can be showing (hidden even when it shows again).
    if self.page then self.page.content:Hide() end
    local page
    if group then
        page = self.pages[id]
        if not page then
            page = self:BuildPage(group, gate, essentials)
            self.pages[id] = page
        end
        page.content:ClearAllPoints()
        page.content:SetPoint("TOPLEFT", 0, 0)
        page.content:Show()
    end
    local switched = self.page ~= page
    self.page = page
    if page then self:RefreshPage() end
    self:LayoutPageView()
    self.pageArea:ScrollTo(0)
    if switched and page and page.content then W.FadeIn(page.content, 0.12, 0.35) end
    if page and focus then
        for _, c in ipairs(page.controls) do
            if c.option == focus or c.key == focus then
                self.pageArea:ScrollTo((c.top or 0) - 24)
                self:Flash(c)
                break
            end
        end
    end
end

-- Tells modules when their settings start and stop showing (module:OnSettingsShown / OnSettingsHidden).
function P:SetSettingsOwner(key)
    if self.settingsOwner == key then return end
    local old = self.settingsOwner and HST:GetModule(self.settingsOwner)
    self.settingsOwner = key
    if old and old.OnSettingsHidden then old:OnSettingsHidden() end
    local new = key and HST:GetModule(key)
    if new and new.OnSettingsShown then new:OnSettingsShown() end
end

function P:SetMode(mode, view)
    if mode ~= "modules" then self.navPinned = nil end
    self.mode, self.view = mode, mode == "page" and view or nil
    -- A settings page keeps its owner until another page opens.
    if mode ~= "page" or view ~= "module" then self:SetSettingsOwner(nil) end
    local list, filters = mode == "modules" or mode == "search", mode == "modules"
    if list ~= self.shownList then
        self.shownList = list
        self.overview:SetShown(list)
        self.pageView:SetShown(not list)
    end
    if filters ~= self.filtersShown then
        self.filtersShown = filters
        for _, chip in pairs(self.filters) do chip:SetShown(filters) end
    end
    if self.empty then self.empty:Hide() end
    if not list then self.tabCount, self.chipCount = 0, 0 end
end

-- The settings on a tweak's Essentials page (info.essentials, else info.examples), when it has more than one page: nil
-- for a tweak without one. Found once per tweak and kept.
function P:Essentials(module, options)
    self.essentialsCache = self.essentialsCache or {}
    local key = module:GetName()
    local items = self.essentialsCache[key]
    if items == nil then
        local info = module.info
        items = false
        if (info.essentials or info.examples) and not options.args[ESSENTIALS] and #Pages(options) > 1 then
            -- Full-width blocks (item lists) stay on their own pages.
            local found = {}
            for _, item in ipairs(self:Examples(module, info.essentials and "essentials")) do
                if not FULL[item.option.type] then found[#found + 1] = item end
            end
            if #found >= 2 then items = found end
        end
        -- A tweak whose pages come and go is asked again each time.
        if not PagesChange(options) then self.essentialsCache[key] = items end
    end
    return items or nil
end

-- Opens a module's page: path selects a settings page (by default the one last shown, then Essentials or the first),
-- focus highlights a setting (see P:ShowPage).
function P:OpenModule(key, path, focus)
    local module = HST:GetModule(key)
    local options = module.info.options and module.info.options()
    if not options then return self:ShowInList(module) end
    self:ClearSearch()
    self.lastPath = self.lastPath or {}
    path = path or self.lastPath[key]
    local essentials = self:Essentials(module, options)
    self.essentials = essentials
    -- A path can name a page the module doesn't have (a patch note naming a section, or a page since removed): it
    -- opens the deepest page it does have, or the first.
    local depth, group = 0, options
    for _, part in ipairs(path or {}) do
        local page = group.args and group.args[part]
        if not (page and IsPage(page)) then break end
        depth, group = depth + 1, page
    end
    if depth == 0 then
        path = { essentials and ESSENTIALS or Pages(options)[1].key }
    elseif depth < #path then
        path = { unpack(path, 1, depth) }
    end
    self.openModule, self.openPath = key, path
    self.lastPath[key] = path
    self:SetMode("page", "module")
    self:SetSettingsOwner(key)
    local info = module.info
    self.pageInfo, self.pageOptions = info, options
    local names = {}
    group = options
    local onEssentials = path[1] == ESSENTIALS
    if onEssentials then
        names[1] = "Essentials"
    else
        for _, part in ipairs(path) do group = group.args[part]; names[#names + 1] = Resolve(group.name, {}) end
    end
    local category = CategoryName(info.category)
    self:SetHeader(info.name, category .. (#names > 0 and ("  >  " .. table.concat(names, "  >  ")) or ""), info.description)
    self:SetCrumbs(category, names)
    self:BuildTabs()
    self.tabsChange = PagesChange(options)
    self:RefreshHeader()
    local gate = function() return not module:IsEnabled() end
    self:ShowPage(key .. "/" .. table.concat(path, "/"), group, gate, focus, onEssentials and essentials or nil)
    self:RefreshNav()
end

-- Tabs for the open module's pages, and chips for the open page's sub-pages (those shown with its settings as they
-- are), led by an Overview chip for the page's own settings so there's always a way back to them. Returns whether
-- which ones show changed.
function P:BuildTabs()
    local options, path = self.pageOptions, self.openPath
    local tabs, chips = {}, {}
    local pages = Pages(options)
    if #pages > 1 or (pages[1] and #Pages(pages[1].option) > 0) then
        -- Essentials first, for a tweak that has it.
        local first = self.essentials and 1 or 0
        if first == 1 then
            local b = self:TabButton(self.tabs, 1)
            b.path = { ESSENTIALS }
            b:SetText("Essentials")
            b:SetSelected(path[1] == ESSENTIALS)
            tabs[1] = ESSENTIALS
        end
        for n, page in ipairs(pages) do
            local i = n + first
            local b = self:TabButton(self.tabs, i)
            b.path = { page.key }
            b:SetText(Resolve(page.option.name, {}))
            b:SetSelected(path[1] == page.key)
            tabs[i] = page.key
            local subs = path[1] == page.key and Pages(page.option)
            if subs and #subs > 0 then
                local overview = self:TabButton(self.chips, 1, true)
                overview.path = b.path
                overview:SetText("Overview")
                overview:SetSelected(path[2] == nil)
                chips[1] = ""
                for j, sub in ipairs(subs) do
                    local chip = self:TabButton(self.chips, j + 1, true)
                    chip.path = { page.key, sub.key }
                    chip:SetText(Resolve(sub.option.name, {}))
                    chip:SetSelected(path[2] == sub.key)
                    chips[j + 1] = sub.key
                end
            end
        end
    end
    local shown = table.concat(tabs, "/") .. "|" .. table.concat(chips, "/")
    local changed = shown ~= self.shownTabs
    self.shownTabs, self.tabCount, self.chipCount = shown, #tabs, #chips
    return changed
end

function P:ShowProfiles()
    self:ClearSearch()
    self:SetMode("page", "profiles")
    self.pageInfo, self.pageOptions = nil, nil
    self:SetHeader("Profiles", "Active profile: " .. HST.db:GetCurrentProfile())
    self:RefreshHeader()
    self:ShowPage("profiles", HST:ProfileOptions())
    self:RefreshNav()
end

---------------------------------------------------------------------------
-- About (HST:AboutOptions): the addon at a glance, the newest release's headlines, what the addon costs, and every
-- command, each opening its tweak's settings.
---------------------------------------------------------------------------
local HERO_PAD, HERO_LOGO, FIGURE_H, COMMAND_H = 20, 56, 54, 44

-- Figures side by side, each a value over its label, divided by hairlines. specs: { label, tooltip, onClick }; a figure
-- with onClick is a button that lights its value. figure:SetValue(text) writes only a change.
local function Figures(parent, specs)
    local figures = {}
    for i, spec in ipairs(specs) do
        local f = CreateFrame("Button", nil, parent)
        f:SetHeight(FIGURE_H)
        f.value = W.Text(f, "GameFontNormalLarge", C.bright)
        f.value:SetPoint("TOPLEFT", 16, -10)
        f.value:SetWordWrap(false)
        f.label = W.Text(f, "GameFontNormalSmall", C.header)
        f.label:SetPoint("TOPLEFT", f.value, "BOTTOMLEFT", 0, -5)
        f.label:SetWordWrap(false)
        f.label:SetText(spec[1])
        f.name, f.tip, f.onClick = spec[1], spec[2], spec[3]
        if i > 1 then
            f.divider = W.Fill(parent, C.rowDivider, "ARTWORK")
            W.Line(f.divider, true)
            f.divider:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -10)
            f.divider:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 0, 10)
        end
        f:SetScript("OnEnter", function(self)
            if self.onClick then W.Paint(self.value, C.accent) end
            W.ShowTooltip(self, self.name .. ": " .. (self.shown or ""), self.tip, "ABOVE")
        end)
        f:SetScript("OnLeave", function(self)
            W.Paint(self.value, C.bright)
            W.HideTooltip(self)
        end)
        f:SetScript("OnClick", function(self)
            if not self.onClick then return end
            W.Play("IG_CHARACTER_INFO_TAB")
            self.onClick()
        end)
        function f:SetValue(text)
            if text == self.shown then return end
            self.shown = text
            self.value:SetText(text)
        end
        figures[i] = f
    end
    return figures
end

-- Places figures in equal shares of a width, from x, y.
local function PlaceFigures(figures, x, y, width)
    local count = #figures
    local share = math.floor(width / count)
    for i, f in ipairs(figures) do
        local w = i == count and width - share * (count - 1) or share
        f:ClearAllPoints()
        f:SetPoint("TOPLEFT", x + (i - 1) * share, -y)
        f:SetWidth(w)
        f.value:SetWidth(w - 32)
        f.label:SetWidth(w - 32)
    end
end

-- The list of tweaks, filtered ("all" or "on").
local function ShowTweaks(filter)
    P:ClearSearch()
    P.filter = filter
    P:ShowModules()
    P:RefreshNav()
end

-- The addon at a glance: its logo, name, version and what it is, how many tweaks are on and the profile, and buttons
-- for the setup wizard, the patch notes and the web links.
function Build.aboutHero(parent, o, chain, info)
    local c = W.Card(parent)
    c.logo = W.PixelIcon(c, W.ART .. "Logo", HERO_LOGO, C.logo)
    c.logo:SetPoint("TOPLEFT", HERO_PAD, -HERO_PAD)
    c.title = W.Text(c, "GameFontNormalHuge", C.title)
    c.title:SetPoint("TOPLEFT", c.logo, "TOPRIGHT", 16, -6)
    c.title:SetWordWrap(false)
    c.title:SetText(HST.title)
    c.titleWidth = math.ceil(c.title.GetUnboundedStringWidth and c.title:GetUnboundedStringWidth() or c.title:GetStringWidth())
    if HST.version ~= "" then
        local tag = CreateFrame("Frame", nil, c)
        W.Outline(tag, 4, C.tagRim, C.tagFill)
        local label = W.Text(tag, "GameFontNormalSmall", C.accent, "CENTER")
        label:SetPoint("CENTER", 0, 0)
        label:SetText("Version " .. HST.version)
        tag:SetSize(math.floor(label:GetStringWidth() + 18), 18)
        tag:SetPoint("LEFT", c.title, "RIGHT", 10, 0)
        c.tag = tag
    end
    c.tagline = W.Text(c, "GameFontHighlight", C.body)
    c.tagline:SetPoint("TOPLEFT", c.title, "BOTTOMLEFT", 0, -8)
    c.tagline:SetSpacing(3)
    c.tagline:SetText(Resolve(o.name, info) or "")
    c.band = W.Fill(c, C.rowOdd, "BACKGROUND", 2)
    c.figures = Figures(c, {
        { "Tweaks on", "Click to list the tweaks that are on.", function() ShowTweaks("on") end },
        { "Available", "Tweaks this client can use. Click to list every tweak.", function() ShowTweaks("all") end },
        { "Profile", "Holds every tweak's settings. Click to manage profiles.", function() P:ShowProfiles() end },
    })
    c.buttons = {}
    local function button(text, style, art, tipTitle, tipText, onClick)
        local b = W.Button(c, text, style, nil, art)
        b:Fit(96)
        b.tipTitle, b.tipText = tipTitle, tipText
        b:SetScript("OnClick", function()
            W.Play("IG_MAINMENU_OPTION")
            onClick()
        end)
        c.buttons[#c.buttons + 1] = b
    end
    button("Setup wizard", "primary", nil, "Setup wizard", "Replays the setup that opens on your first login. Also /hst welcome.",
        function() HST:ShowWelcome() end)
    button("What's new", nil, nil, "What's new", "A tour of what's new in this version. Also /hst whatsnew.",
        function() HST:ShowWhatsNew() end)
    button("Patch notes", nil, nil, "Patch notes", "Every change, release by release.", function() P:ShowNotes() end)
    for _, link in ipairs(HST.links) do
        if link.url ~= "" then
            button(link.name, nil, link.icon, link.name, link.url,
                function() StaticPopup_Show("HASTES_SUPER_TWEAKS_LINK", link.name, nil, link.url) end)
        end
    end
    function c:Refresh()
        local on, total = HST:CountEnabled()
        self.figures[1]:SetValue(on)
        self.figures[2]:SetValue(total)
        self.figures[3]:SetValue(HST.db:GetCurrentProfile())
    end
    function c:Layout(width)
        local textWidth = width - HERO_PAD * 2 - HERO_LOGO - 16
        local tagWidth = self.tag and self.tag:GetWidth() + 10 or 0
        self.title:SetWidth(math.max(40, math.min(self.titleWidth, textWidth - tagWidth)))
        self.tagline:SetWidth(textWidth)
        local text = 6 + self.title:GetStringHeight() + 8 + self.tagline:GetStringHeight()
        local y = HERO_PAD + math.max(HERO_LOGO, text) + 18
        self.band:ClearAllPoints()
        self.band:SetPoint("TOPLEFT", 1, -y)
        self.band:SetPoint("TOPRIGHT", -1, -y)
        self.band:SetHeight(FIGURE_H)
        PlaceFigures(self.figures, HERO_PAD - 16, y, width - (HERO_PAD - 16) * 2)
        y = y + FIGURE_H + 16
        -- The buttons in a row, wrapping onto more when they don't fit.
        local x = HERO_PAD
        for _, b in ipairs(self.buttons) do
            local w = b:GetWidth()
            if x > HERO_PAD and x + w > width - HERO_PAD then x, y = HERO_PAD, y + W.CONTROL_H + 8 end
            b:ClearAllPoints()
            b:SetPoint("TOPLEFT", x, -y)
            x = x + w + 8
        end
        return y + W.CONTROL_H + HERO_PAD
    end
    return c
end

-- The addon's own memory. Measuring it (UpdateAddOnMemoryUsage) walks every loaded addon's memory, which stalls the
-- game for a moment with large addons loaded, so it's measured only when the figure is clicked. Opening the page
-- shows the last reading the game has, from this addon or any other, which costs nothing.
local UpdateMemory = UpdateAddOnMemoryUsage
local GetMemory = GetAddOnMemoryUsage

local function MemoryText(measure)
    if not (UpdateMemory and GetMemory) then return "n/a" end
    if measure then UpdateMemory() end
    local kb = ns.Number(GetMemory(ADDON))
    if not kb or kb <= 0 then return measure and "n/a" or "Measure" end
    if kb >= 1024 then return ("%.1f MB"):format(kb / 1024) end
    return ("%d KB"):format(kb)
end

-- What the addon costs: its time per frame (since login, and lately) and its memory, read as the page opens or
-- refreshes; nothing runs while it shows.
function Build.aboutPerformance(parent)
    local c = W.Card(parent, "Performance")
    local body = c.body
    c.figures = Figures(body, {
        { "CPU average", "This addon's time per frame since you logged in, as the game's AddOns list counts it." },
        { "CPU now", "This addon's time per frame over the last few seconds." },
        { "Memory", "What this addon holds, as last measured. Click to measure it now: the game pauses for a moment"
            .. " while it counts every addon's memory.", function() c.figures[3]:SetValue(MemoryText(true)) end },
    })
    c.note = W.Text(body, "GameFontHighlightSmall", C.muted)
    c.note:SetSpacing(2)
    c.note:SetText("Tweaks that are off cost nothing: no events, hooks or timers. The tweaks that are on do their work"
        .. " as things happen, not on a timer.")
    c.rule = W.Fill(body, C.rowDivider, "ARTWORK")
    W.Line(c.rule)
    function c:Refresh()
        local profiler, figures = CpuProfiler(), self.figures
        if profiler then
            local metric = Enum.AddOnProfilerMetric
            figures[1]:SetValue(FormatSmall(profiler.GetAddOnMetric(ADDON, metric.SessionAverageTime), " ms"))
            figures[2]:SetValue(FormatSmall(profiler.GetAddOnMetric(ADDON, metric.RecentAverageTime), " ms"))
        else
            figures[1]:SetValue("n/a")
            figures[2]:SetValue("n/a")
        end
        figures[3]:SetValue(MemoryText(false))
    end
    function c:Layout(width)
        PlaceFigures(self.figures, 0, 4, width)
        local y = 4 + FIGURE_H + 2
        self.rule:ClearAllPoints()
        self.rule:SetPoint("TOPLEFT", 16, -y)
        self.rule:SetPoint("TOPRIGHT", -16, -y)
        y = y + 12
        self.note:ClearAllPoints()
        self.note:SetPoint("TOPLEFT", 16, -y)
        self.note:SetWidth(width - 32)
        return 22 + y + self.note:GetStringHeight() + 14
    end
    return c
end

-- A headline of the newest release (o.note, as the patch notes write one): its title over its text, the title in the
-- accent for a highlight (o.highlight). One that names a tweak lights up when pointed at and opens its settings.
function Build.headline(parent, o)
    local note = o.note
    local module = NoteModule(note)
    local c = CreateFrame(module and "Button" or "Frame", nil, parent)
    c.gridCell = true
    local title, text = type(note) == "table" and note.title, NoteText(note)
    local titleColor = o.highlight and C.accent or C.text
    if title then
        c.title = W.Text(c, "GameFontHighlight", titleColor)
        c.title:SetText(title)
    end
    if text and text ~= "" then
        c.text = W.Text(c, "GameFontHighlightSmall", title and C.muted or C.body)
        c.text:SetSpacing(2)
        c.text:SetText(text)
    end
    if module then
        c.hover = W.Tint(c, C.hover, TINT, { x = 0 })
        LinkNote(c, note, module, function(self, on)
            self.hover:SetShown(on)
            if self.title then W.Paint(self.title, on and C.bright or titleColor) end
            if self.text then W.Paint(self.text, on and C.text or (self.title and C.muted or C.body)) end
        end)
    end
    function c:Refresh() end
    function c:Layout(width)
        local inner, y = width - 24, 10
        if self.title then
            self.title:SetWidth(inner)
            self.title:SetPoint("TOPLEFT", 12, -y)
            y = y + self.title:GetStringHeight() + (self.text and 4 or 0)
        end
        if self.text then
            self.text:SetWidth(inner)
            self.text:SetPoint("TOPLEFT", 12, -y)
            y = y + self.text:GetStringHeight()
        end
        return y + 10
    end
    return c
end

-- A row leading somewhere (o.func) with o.name, and o.desc in its tooltip.
function Build.link(parent, o, chain, info)
    local c = W.LinkRow(parent)
    c.option, c.chain, c.info = o, chain, info
    W.SetTexts(c, Resolve(o.name, info), Resolve(o.desc, info))
    c.onClick = function() o.func(info) end
    return c
end

-- A slash command (o.name) over what it does (o.desc), with its tweak's name (o.module) and a dot that's lit while the
-- tweak is on. Clicking it opens the tweak's settings; for a tweak without settings, or none, it runs the command
-- (o.run), or shows the tweak in the list when it needs words typed after it.
function Build.command(parent, o, chain, info)
    local module = o.module and HST:GetModule(o.module, true)
    local action = module and HasPage(module) and "settings" or o.run and "run" or module and "list" or nil
    local c = CreateFrame(action and "Button" or "Frame", nil, parent)
    c.gridCell, c.option, c.chain, c.info = true, o, chain, info
    c.line = W.Text(c, "GameFontNormal", C.accent)
    c.line:SetPoint("TOPLEFT", 12, -9)
    c.line:SetWordWrap(false)
    c.line:SetText(o.name)
    c.desc = W.Text(c, "GameFontHighlightSmall", C.muted)
    c.desc:SetPoint("TOPLEFT", c.line, "BOTTOMLEFT", 0, -5)
    c.desc:SetWordWrap(false)
    c.desc:SetText(o.desc or "")
    c.tweakWidth = 0
    if module then
        c.dot = W.Dot(c, 6, C.accent)
        c.dot:SetPoint("TOPRIGHT", -12, -12)
        c.ring = W.Ring(c, 6, C.line)
        c.ring:SetPoint("TOPRIGHT", -12, -12)
        c.tweak = W.Text(c, "GameFontNormalSmall", C.muted, "RIGHT")
        c.tweak:SetPoint("RIGHT", c.dot, "LEFT", -6, 0)
        c.tweak:SetWordWrap(false)
        c.tweak:SetText(module.info.name)
        c.tweakWidth = math.ceil(c.tweak.GetUnboundedStringWidth and c.tweak:GetUnboundedStringWidth() or c.tweak:GetStringWidth())
    end
    c:EnableMouse(true)
    c:SetScript("OnEnter", function(self)
        local text = o.desc or ""
        if module then
            text = text .. "\n\n" .. module.info.name .. (module:IsEnabled() and " is on." or " is off.")
            if module.info.unavailable then text = text .. " " .. module.info.unavailable end
        end
        if action == "settings" then text = text .. "\nClick to open its settings."
        elseif action == "run" then text = text .. "\nClick to run it."
        elseif action == "list" then text = text .. "\nClick to show it in the list." end
        W.ShowTooltip(self, o.name, text, "ABOVE")
        if not action then return end
        self.hover:Show()
        W.Paint(self.line, C.bright)
        W.Paint(self.desc, C.body)
    end)
    c:SetScript("OnLeave", function(self)
        W.HideTooltip(self)
        if not action then return end
        self.hover:Hide()
        W.Paint(self.line, C.accent)
        W.Paint(self.desc, C.muted)
    end)
    if action then
        c.hover = W.Tint(c, C.hover, TINT, { x = 0 })
        c:SetScript("OnClick", function()
            W.Play("IG_MAINMENU_OPTION")
            if action == "settings" then P:OpenModule(o.module)
            elseif action == "run" then o.run()
            else P:ShowInList(module) end
        end)
    end
    function c:Refresh()
        if not module then return end
        local on = module:IsEnabled()
        if on == self.on then return end
        self.on = on
        self.dot:SetShown(on)
        self.ring:SetShown(not on)
        W.Paint(self.tweak, on and C.text or C.muted)
    end
    function c:Layout(width)
        local inner = width - 24
        if self.tweak then
            local tweak = math.min(self.tweakWidth, math.floor(inner * 0.45))
            self.tweak:SetWidth(tweak)
            self.line:SetWidth(math.max(40, inner - tweak - 20))
        else
            self.line:SetWidth(inner)
        end
        self.desc:SetWidth(inner)
        return COMMAND_H
    end
    return c
end

-- One of the window's own pages (not a tweak's), by its key, with its title and options.
function P:ShowOwnPage(key, title, options)
    self:ClearSearch()
    self:SetMode("page", key)
    self.pageInfo, self.pageOptions = nil, nil
    self:SetHeader(title)
    self:RefreshHeader()
    self:ShowPage(key, options)
    self:RefreshNav()
end

function P:ShowAbout() self:ShowOwnPage("about", "About", HST:AboutOptions()) end

-- The window's own settings (the cog).
function P:ShowGeneral() self:ShowOwnPage("general", "Settings", HST:GeneralOptions()) end

---------------------------------------------------------------------------
-- The patch notes page (HST:PatchNoteReleases): a slim rail of releases left of the page's scroll (P.notesRail, placed
-- by P:PlaceNotesRail; a select over the notes takes its place in a narrow window) and the releases (Build.notes): the
-- picked one and every older one under it, added as the page nears its end. Each has three tiers: a card for each new tweak and big feature, with the tweak's own preview; then the
-- other features and changes by tweak; then the fixes, small, folded into one row when there are more than a few.
-- Nothing is made until the page first shows, a major version's rail rows until it's opened, a release's fixes until
-- they show, and a preview until its card is on screen (it's hidden, so stopped, as soon as the card isn't). A release's
-- frames are used again for another; a filter only lays out what's there. Picking a release or a filter brings
-- the blocks in one after another (alpha only); nothing runs once they've settled but the previews on screen. The
-- release and the rail have a scope each: the file's main chunk can hold only 200 locals at once.
---------------------------------------------------------------------------
local MONTHS = { "January", "February", "March", "April", "May", "June", "July", "August", "September", "October",
    "November", "December" }

local function DateParts(date)
    local year, month, day = (date or ""):match("^(%d+)-(%d+)-(%d+)$")
    return MONTHS[tonumber(month)], tonumber(day), year
end

-- A release stands for its X.Y series, patch releases folded in.
local function Series(release) return release.version:match("^%d+%.%d+") or release.version end

-- Text without the font's drop shadow, which smears small body text.
local function Flat(text)
    text:SetShadowOffset(0, 0)
    return text
end

-- Whether the window animates ("Animate previews").
local function Animated() return HST.db.global.animate ~= false end

-- The release picked.
do
    -- The header's line, and the space under it over changes; the space above the cards, the changes under them and the
    -- fixes; between cards; a card's padding, and its preview's inset, least and most width beside the text, and room
    -- around the sketch.
    local HEAD_LINE, HEAD_BELOW, CARDS_ABOVE, LIST_ABOVE, FIXES_ABOVE = 28, 14, 20, 28, 20
    local CARD_GAP, CARD_IN, WELL_IN, WELL_W, WELL_MOST, WELL_ROOM = 12, 16, 8, 272, 480, 8
    -- The changes: the column of tweak names, the space around a group, and the widest a line gets.
    local NAME_W, GROUP_SPACE, LINE_MOST = 176, 14, 760
    local FOLD_H, FIX_GAP, FIX_COLUMN_GAP = 30, 14, 28
    -- Fixes fold away when there are this many; pills show with more entries than fit a glance.
    local FOLD_LEAST, PILLS_OVER = 4, 10
    -- How long a block takes to arrive, how far apart blocks start, how many wait their turn at most, and how long the
    -- fixes unroll.
    local ARRIVE, STAGGER, STAGGER_MOST, UNFOLD = 0.2, 0.03, 5, 0.2
    -- Between releases, and how many views of older ones are ready under the one in view.
    local SECTION_GAP, AHEAD = 56, 1
    local KINDS = {
        { key = "new", pill = "New", one = "new", many = "new" },
        { key = "changed", pill = "Changes", one = "change", many = "changes" },
        { key = "fixed", pill = "Fixes", one = "fix", many = "fixes" },
    }
    local NO_NOTES = {}

    -- "2026-12-15" as "December 15, 2026".
    local function LongDate(date)
        local month, day, year = DateParts(date)
        return month and month .. " " .. day .. ", " .. year or date or ""
    end

    -- The tweak a note starts with ("Bag Cleaner: bags stay in sync") and the rest: its module's name, else a name of a
    -- few words, not a sentence.
    local function SplitTweak(text, module)
        local own = module and module.info.name .. ": "
        if own and text:sub(1, #own) == own then return module.info.name, text:sub(#own + 1) end
        local name, rest = text:match("^(%u[^:,%.]*): (.+)$")
        if not name or #name > 40 or select(2, name:gsub(" ", "")) > 4 then return nil, text end
        return name, rest
    end

    -- A tweak's key by its name, for notes that name a tweak without linking it.
    local tweakKeys
    local function TweakNamed(name)
        if not tweakKeys then
            tweakKeys = {}
            for _, module in ipairs(HST:Features()) do tweakKeys[module.info.name:lower()] = module:GetName() end
        end
        return tweakKeys[name:lower()]
    end

    -- Groups with new features first, then by name; General (the notes naming no tweak) last.
    local function GroupOrder(a, b)
        if a.general ~= b.general then return b.general end
        if a.hasNew ~= b.hasNew then return a.hasNew end
        return a.sort < b.sort
    end

    -- Adds a note to the group of the tweak it names (its module, or the name it starts with, taken off its text).
    local function AddLine(groups, note, kind)
        local text, title = NoteText(note) or "", type(note) == "table" and note.title or nil
        local module = NoteModule(note)
        local name, rest = SplitTweak(title or text, module)
        if name then
            if title then title = rest else text = rest:gsub("^%l", string.upper) end
        elseif module then
            name = module.info.name
        end
        local sort = name and name:lower() or ""
        local group = groups[sort]
        if not group then
            group = { name = name or "General", sort = sort, general = name == nil, hasNew = false, lines = {} }
            groups[sort] = group
            groups[#groups + 1] = group
        end
        group.hasNew = group.hasNew or kind == "new"
        group.module = group.module or (module and note.module) or (name and TweakNamed(name)) or nil
        group.lines[#group.lines + 1] = { kind = kind, title = title, text = text ~= "" and text or nil,
            module = module and note.module or nil, path = module and note.path, setting = module and note.setting }
    end

    -- A card's note: its title without the tweak it names, that name over it (over), its link, and the module whose
    -- preview it shows: only a card for the tweak itself has one, as its picture says nothing about one feature of it.
    local function NewCard(note)
        local title, module = type(note) == "table" and note.title or nil, NoteModule(note)
        local over
        if title then over, title = SplitTweak(title, module) end
        local info = module and module.info
        return { over = over, title = title, text = NoteText(note) or "",
            module = module and note.module or title and TweakNamed(over or title) or nil,
            path = module and note.path, setting = module and note.setting,
            preview = not over and info and info.preview and not info.unavailable and info or nil }
    end

    -- A release as the page shows it, worked out the first time it does and kept: its cards (the highlights, then new
    -- tweaks: new features naming a module whose title has no "Tweak: " before it; in a release with neither, all its
    -- titled new features, none of them leading), its other features and changes by tweak, and its fixes by tweak (in
    -- with the changes when it has nothing else); and how many of each kind there are (highlights count as new).
    local parsedNotes = {}
    local function ParseNotes(release)
        local p = parsedNotes[release]
        if p then return p end
        local highlights, new = release.highlights or NO_NOTES, release.new or NO_NOTES
        local changed, fixed = release.changed or NO_NOTES, release.fixed or NO_NOTES
        p = { cards = {}, groups = {}, fixes = {},
            counts = { new = #highlights + #new, changed = #changed, fixed = #fixed } }
        p.total = p.counts.new + p.counts.changed + p.counts.fixed
        for _, note in ipairs(highlights) do p.cards[#p.cards + 1] = NewCard(note) end
        local function isTweak(note)
            return type(note) == "table" and note.title ~= nil and note.module ~= nil and not SplitTweak(note.title)
        end
        p.lead = #p.cards > 0
        for _, note in ipairs(new) do p.lead = p.lead or isTweak(note) end
        for _, note in ipairs(new) do
            if isTweak(note) or not p.lead and type(note) == "table" and note.title then
                p.cards[#p.cards + 1] = NewCard(note)
            else
                AddLine(p.groups, note, "new")
            end
        end
        for _, note in ipairs(changed) do AddLine(p.groups, note, "changed") end
        local only = #p.cards == 0 and #p.groups == 0
        for _, note in ipairs(fixed) do AddLine(only and p.groups or p.fixes, note, "fixed") end
        p.fixCount = only and 0 or #fixed
        table.sort(p.groups, GroupOrder)
        table.sort(p.fixes, GroupOrder)
        parsedNotes[release] = p
        return p
    end

    -- "2 new, 5 changes, 1 fix".
    local function CountText(counts)
        local parts = {}
        for _, kind in ipairs(KINDS) do
            local n = counts[kind.key]
            if n > 0 then parts[#parts + 1] = n .. " " .. (n == 1 and kind.one or kind.many) end
        end
        return table.concat(parts, ", ")
    end

    -- Another font for a text: it brings its own color and shadow, so both are set again.
    local function SetNoteFont(text, font)
        text:SetFontObject(font)
        W.ForgetPaint(text)
        Flat(text)
    end

    -- Cards, group names and lines that lead to a tweak open its settings (at self.path, flashing self.setting);
    -- self:Paint shows them pointed at (self.lit).
    local function OpenLinked(self)
        W.Play("IG_MAINMENU_OPTION")
        P:OpenModule(self.module, self.path, self.setting)
    end
    local function LightLinked(self) self.lit = true; self:Paint() end
    local function DimLinked(self) self.lit = nil; self:Paint() end
    local function Linkable(b)
        b:SetScript("OnClick", OpenLinked)
        b:SetScript("OnEnter", LightLinked)
        b:SetScript("OnLeave", DimLinked)
    end

    ---------------------------------------------------------------------------
    -- Cards: new tweaks and big features
    ---------------------------------------------------------------------------
    local function FeatureCard(parent)
        local card = CreateFrame("Frame", nil, parent)
        card.box = W.Box(card, C.card, C.border)
        card.over = Flat(W.Text(card, "GameFontNormalSmall", C.muted))
        card.title = Flat(W.Text(card, "GameFontNormalLarge", C.bright))
        card.text = Flat(W.Text(card, "GameFontHighlight", C.body))
        card.text:SetSpacing(3)
        card.open = Flat(W.Text(card, "GameFontNormal", C.accent))
        card.open:SetPoint("BOTTOMLEFT", CARD_IN, CARD_IN)
        card.open:SetText("Open")
        card.chevron = W.Chevron(card, 10, C.accent)
        card.chevron:SetPoint("LEFT", card.open, "RIGHT", 5, 0)
        -- Takes the mouse over the whole card, its preview's own buttons included.
        local hit = CreateFrame("Button", nil, card)
        card.hit = hit
        hit:SetAllPoints()
        hit:SetFrameLevel(card:GetFrameLevel() + 40)
        Linkable(hit)
        function hit:Paint()
            local lit = self.lit == true
            card.box:SetRim(lit and C.accent or C.border)
            W.Paint(card.open, lit and C.bright or C.accent)
            W.Paint(card.chevron, lit and C.bright or C.accent)
        end
        -- lead: the release's first card, in the biggest title.
        function card:Fill(note, lead)
            self.note = note
            if self.lead ~= lead then
                self.lead = lead
                SetNoteFont(self.title, lead and "GameFontNormalHuge" or "GameFontNormalLarge")
                W.Paint(self.title, C.bright)
            end
            self.over:SetText(note.over or "")
            self.over:SetShown(note.over ~= nil)
            self.title:SetText(note.title or "")
            self.title:SetShown(note.title ~= nil)
            self.text:SetText(note.text)
            hit.module, hit.path, hit.setting, hit.lit = note.module, note.path, note.setting, nil
            hit:EnableMouse(note.module ~= nil)
            self.open:SetShown(note.module ~= nil)
            self.chevron:SetShown(note.module ~= nil)
            hit:Paint()
            -- Not laid out yet: no width it was measured at, and no place on the page.
            self.laidW, self.y = nil, nil
        end
        -- Its height at a width, with its preview (when it has one) beside the text (wide) or over it.
        function card:Measure(width, wide, preview)
            if self.laidW == width and self.wide == wide and self.hasWell == preview then return self.laidH end
            self.laidW, self.wide, self.hasWell = width, wide, preview
            local beside = preview and wide
            local wellWidth = beside and Clamp(math.floor(width * 0.36), WELL_W, WELL_MOST) or width - WELL_IN * 2
            local inner = math.min(LINE_MOST, width - CARD_IN * 2 - (beside and wellWidth + WELL_IN or 0))
            local y = CARD_IN
            if preview then
                local well = self.well
                if not well then
                    well = CreateFrame("Frame", nil, self)
                    self.well = well
                    if well.SetClipsChildren then well:SetClipsChildren(true) end
                    W.Box(well, C.well, nil, { radius = 6 })
                end
                self.scale = math.min(1, wellWidth / W.PREVIEW_WIDTH)
                self.wellHeight = math.floor(W.PREVIEW_HEIGHT * self.scale + 0.5) + WELL_ROOM
                well:ClearAllPoints()
                well:SetPoint("TOPRIGHT", -WELL_IN, -WELL_IN)
                if beside then well:SetPoint("BOTTOMRIGHT", -WELL_IN, WELL_IN) else well:SetHeight(self.wellHeight) end
                well:SetWidth(wellWidth)
                if not beside then y = WELL_IN + self.wellHeight + 14 end
            end
            if self.well then self.well:SetShown(preview) end
            if self.note.over then
                self.over:SetPoint("TOPLEFT", CARD_IN, -y)
                y = y + self.over:GetStringHeight() + 4
            end
            if self.note.title then
                self.title:SetPoint("TOPLEFT", CARD_IN, -y)
                self.title:SetWidth(inner)
                y = y + self.title:GetStringHeight() + 8
            end
            self.text:SetPoint("TOPLEFT", CARD_IN, -y)
            self.text:SetWidth(inner)
            y = y + self.text:GetStringHeight() + CARD_IN
            if self.note.module then y = y + 12 + self.open:GetStringHeight() end
            if beside then y = math.max(y, self.wellHeight + WELL_IN * 2) end
            self.laidH = y
            return y
        end
        return card
    end

    ---------------------------------------------------------------------------
    -- Lines by tweak: the changes, and (small) the fixes
    ---------------------------------------------------------------------------
    -- A line: a dot (in the accent for a new feature) and its text, or its title over its text in a smaller, muted
    -- font. It reaches 8 units past its text on either side, for the tint that lights it while pointed at when it leads
    -- to a tweak.
    local function NoteRow(group, i)
        local small = group.small
        local row = CreateFrame("Button", nil, group)
        group.rows[i] = row
        row.tint = W.Tint(row, C.hover, { radius = 5 })
        row.dot = W.Dot(row, small and 4 or 6, C.line)
        row.indent = small and 10 or 14
        row.font = small and "GameFontHighlightSmall" or "GameFontHighlight"
        row.color = small and C.muted or C.body
        row.text = Flat(W.Text(row, row.font, row.color))
        row.text:SetSpacing(small and 2 or 3)
        row.titled = false
        Linkable(row)
        function row:Paint()
            local lit = self.lit == true
            self.tint:SetShown(lit)
            if self.titled then
                W.Paint(self.title, lit and C.bright or C.text)
                W.Paint(self.text, lit and C.body or C.muted)
            else
                W.Paint(self.text, lit and C.bright or self.color)
            end
        end
        function row:Fill(line, groupModule)
            self.kind = line.kind
            self.module, self.path, self.setting = line.module or groupModule, line.path, line.setting
            -- Under a title, the text is a description, smaller.
            local titled = line.title ~= nil
            if titled ~= self.titled then
                self.titled = titled
                if titled and not self.title then
                    self.title = Flat(W.Text(self, "GameFontHighlight", C.text))
                    self.title:SetPoint("TOPLEFT", 8 + self.indent, -3)
                end
                self.title:SetShown(titled)
                SetNoteFont(self.text, titled and "GameFontHighlightSmall" or self.font)
                self.text:SetSpacing((titled or small) and 2 or 3)
            end
            if titled then self.title:SetText(line.title) end
            self.hasText = line.text ~= nil
            self.text:SetText(line.text or "")
            W.Paint(self.dot, line.kind == "new" and C.accent or C.line)
            self.dot:SetPoint("CENTER", self, "TOPLEFT", 11, small and -8 or -9)
            self:EnableMouse(self.module ~= nil)
            self.lit, self.laidW = nil, nil
            self:Paint()
        end
        function row:Measure(width)
            if self.laidW == width then return self.laidH end
            local inner, y = math.min(LINE_MOST, width - 16 - self.indent), 3
            if self.titled then
                self.title:SetWidth(inner)
                y = y + self.title:GetStringHeight() + (self.hasText and 3 or 0)
            end
            if self.hasText then
                self.text:SetPoint("TOPLEFT", 8 + self.indent, -y)
                self.text:SetWidth(inner)
                y = y + self.text:GetStringHeight()
            end
            self.laidW, self.laidH = width, y + 3
            return self.laidH
        end
        return row
    end

    -- A tweak's lines, its name in a column beside them or over them; a rule tops each group of changes.
    local function NoteGroup(parent, small)
        local g = CreateFrame("Frame", nil, parent)
        g.small, g.rows, g.count = small, {}, 0
        if not small then
            g.rule = W.Fill(g, C.rowDivider, "ARTWORK")
            g.rule:SetPoint("TOPLEFT")
            g.rule:SetPoint("TOPRIGHT")
            W.Line(g.rule)
        end
        local head = CreateFrame("Button", nil, g)
        local restColor = small and C.body or C.bright
        head.name = Flat(W.Text(head, small and "GameFontNormalSmall" or "GameFontNormal", restColor))
        head.name:SetPoint("TOPLEFT")
        Linkable(head)
        function head:Paint() W.Paint(self.name, self.lit and C.accent or restColor) end
        function g:Fill(group)
            head.module, head.lit = group.module, nil
            head.name:SetText(group.name)
            head:EnableMouse(group.module ~= nil)
            head:Paint()
            local lines = group.lines
            for i = 1, #lines do (self.rows[i] or NoteRow(self, i)):Fill(lines[i], group.module) end
            for i = #lines + 1, #self.rows do self.rows[i]:Hide() end
            self.count = #lines
        end
        -- Lays out its lines of the kind shown (filter, or "all") at a width, its name in a column nameWidth wide (0:
        -- over them; nil: not shown); returns its height, 0 with none to show.
        function g:Layout(width, filter, nameWidth)
            local space, any = small and 0 or GROUP_SPACE, false
            local y, x, nameHeight = space, 0, 0
            head:SetShown(nameWidth ~= nil)
            if nameWidth then
                local beside = nameWidth > 0
                head.name:SetWidth(beside and nameWidth - 16 or width)
                nameHeight = head.name:GetStringHeight()
                head:SetSize(beside and nameWidth - 16 or math.min(width, math.ceil(head.name:GetStringWidth())), nameHeight)
                head:SetPoint("TOPLEFT", 0, -y - (beside and 3 or 0))
                if beside then x, nameHeight = nameWidth, nameHeight + 6 else y, nameHeight = y + nameHeight + 2, 0 end
            end
            local first, rowWidth = y, width - x + 16
            for i = 1, self.count do
                local row = self.rows[i]
                local shown = filter == "all" or row.kind == filter
                row:SetShown(shown)
                if shown then
                    if any and not small then y = y + 3 end
                    any = true
                    local height = row:Measure(rowWidth)
                    row:SetPoint("TOPLEFT", x - 8, -y)
                    row:SetSize(rowWidth, height)
                    y = y + height
                end
            end
            self:SetShown(any)
            return any and math.max(y, first + nameHeight) + space or 0
        end
        return g
    end

    -- Fills a pool of groups (small: for the fixes) from a list of them, and hides the rest.
    local function FillGroups(pool, parent, list, small)
        for i, group in ipairs(list) do
            pool[i] = pool[i] or NoteGroup(parent, small)
            pool[i]:Fill(group)
        end
        for i = #list + 1, #pool do pool[i]:Hide() end
    end

    ---------------------------------------------------------------------------
    -- Motion
    ---------------------------------------------------------------------------
    -- A block arriving: transparent until its turn (frame.noteDelay), then fading in. The tween eases its progress, so
    -- the time it stands for is worked back out of it.
    local function ArriveStep(frame, _, eased)
        local t = ((1 - (1 - eased) ^ (1 / 3)) * frame.noteTotal - frame.noteDelay) / ARRIVE
        if t <= 0 then return frame:SetAlpha(0) end
        if t > 1 then t = 1 end
        local inv = 1 - t
        frame:SetAlpha(1 - inv * inv * inv)
    end

    -- The nth block of an arrival.
    local function ArriveAt(frame, n)
        local delay = math.min(n, STAGGER_MOST) * STAGGER
        frame.noteDelay, frame.noteTotal = delay, delay + ARRIVE
        frame:SetAlpha(0)
        W.Tween(frame, "noteArrive", 0, 1, delay + ARRIVE, ArriveStep)
        return n + 1
    end

    -- A release down the page: its header, cards, changes and fixes, in a frame used again for another release. c: the page.
    local function NewSection(c)
        local K = ns.SuperAuctionHouse.Kit
        local s = CreateFrame("Frame", nil, c)
        s.filter, s.pillSets, s.cards, s.groups = "all", {}, {}, {}
        s.stages = {} -- each tweak's preview, in the card showing it (P:Stage)
        -- A line over it, under the release above.
        s.rule = W.Fill(s, C.rowDivider, "ARTWORK")
        s.rule:SetPoint("BOTTOMLEFT", s, "TOPLEFT", 0, SECTION_GAP / 2)
        s.rule:SetPoint("BOTTOMRIGHT", s, "TOPRIGHT", 0, SECTION_GAP / 2)
        W.Line(s.rule)
        -- One line: the version (in the accent while unread), its date and, without pills, how many of each kind.
        local head = CreateFrame("Frame", nil, s)
        s.head = head
        head.version = Flat(W.Text(head, "GameFontNormalLarge", C.bright))
        head.version:SetPoint("LEFT", head, "TOPLEFT", 0, -HEAD_LINE / 2)
        head.date = Flat(W.Text(head, "GameFontHighlightSmall", C.muted))
        head.date:SetPoint("LEFT", head.version, "RIGHT", 12, -1)
        head.sep = W.Dot(head, 4, C.line)
        head.sep:SetPoint("LEFT", head.date, "RIGHT", 8, 0)
        head.counts = Flat(W.Text(head, "GameFontHighlightSmall", C.muted))
        head.counts:SetPoint("LEFT", head.sep, "RIGHT", 8, 0)
        head.summary = Flat(W.Text(head, "GameFontHighlight", C.body))
        head.summary:SetPoint("TOPLEFT", 0, -HEAD_LINE - 8)
        head.summary:SetSpacing(3)
        -- The fixes: a row that folds them open (or just names them, for a few), over a body whose frame clips them as
        -- it unrolls.
        local fixes = CreateFrame("Frame", nil, s)
        s.fixes = fixes
        fixes.rule = W.Fill(fixes, C.rowDivider, "ARTWORK")
        fixes.rule:SetPoint("TOPLEFT")
        fixes.rule:SetPoint("TOPRIGHT")
        W.Line(fixes.rule)
        local fold = CreateFrame("Button", nil, fixes)
        fixes.fold = fold
        fold:SetPoint("TOPLEFT", 0, -1)
        fold:SetPoint("TOPRIGHT", 0, -1)
        fold:SetHeight(FOLD_H)
        fold.label = Flat(W.Text(fold, "GameFontHighlightSmall", C.muted))
        fold.label:SetPoint("LEFT")
        fold.chevron = W.Chevron(fold, 10, C.header)
        fold.chevron:SetPoint("LEFT", fold.label, "RIGHT", 6, 0)
        function fold:Paint()
            W.Paint(self.label, self.lit and C.bright or C.muted)
            W.Paint(self.chevron, self.lit and C.accent or C.header)
            self.chevron:Point(s.fixesOpen and "DOWN" or "RIGHT")
        end
        fold:SetScript("OnEnter", LightLinked)
        fold:SetScript("OnLeave", DimLinked)
        fold:SetScript("OnClick", function() s:FoldFixes(not s.fixesOpen) end)
        fixes.body = CreateFrame("Frame", nil, fixes)
        fixes.groups, fixes.columns = {}, { 0, 0 }

        -- The version's color, by whether this account had read the release when the page opened.
        function s:PaintVersion() W.Paint(head.version, self.index <= c.unread and C.accent or C.bright) end

        -- The filter pills for a set of kinds (mask: their keys' first letters), made the first time a release has them.
        local function pillsFor(mask)
            local pills = s.pillSets[mask]
            if pills then return pills end
            local items = { { "all", "All" } }
            for _, kind in ipairs(KINDS) do
                if mask:find(kind.key:sub(1, 1), 1, true) then items[#items + 1] = { kind.key, kind.pill } end
            end
            pills = K.Pills(s, items, function(key) s:SetFilter(key) end)
            s.pillSets[mask] = pills
            return pills
        end

        -- Hides every preview, which stops it: one that shows again is drawn again, with the settings of that moment.
        function s:StopPreviews()
            for _, card in ipairs(self.cards) do
                if card.stage then card.stage:Hide(); card.stage = nil end
            end
        end

        -- Whether a card shows its tweak's preview.
        local function hasPreview(card) return card.note.preview ~= nil and not c.broken[card.note.preview.key] end

        -- Draws a card's preview in its well. A preview that fails is reported, and its card goes without.
        local function play(card, keep)
            local info, stages = card.note.preview, s.stages
            local stage = stages[info.key]
            if stage and stage:GetParent() ~= card.well then
                stage:SetParent(card.well)
                stage:ClearAllPoints()
                stage:SetPoint("CENTER")
            end
            card.stageScale = card.scale
            local ok, result = pcall(P.Stage, P, stages, card.well, info, card.scale, keep)
            if ok then card.stage = result; return true end
            c.broken[info.key], card.stage = true, nil
            if stages[info.key] then stages[info.key]:Hide() end
            geterrorhandler()(result)
        end

        -- Runs the previews of the cards from top to bottom down the section and stops the others. Returns true when one
        -- failed: its card is then laid out again without it.
        function s:SyncPreviews(top, bottom)
            local failed = false
            for i = 1, #self.parsed.cards do
                local card = self.cards[i]
                local seen = card.y and hasPreview(card) and card.y < bottom and card.y + card.previewBottom > top
                if not seen then
                    if card.stage then card.stage:Hide(); card.stage = nil end
                elseif not card.stage or card.stageScale ~= card.scale then
                    if not play(card, card.stage ~= nil) then failed = true end
                end
            end
            if failed then self.width = nil end
            return failed
        end

        -- Shows a release: its texts go into the pooled header, cards and groups (the fixes' when they first show), its
        -- filter back to All and its fixes folded.
        function s:Fill(index)
            self:StopPreviews()
            self.index, self.filter, self.width = index, "all", nil
            self.fixesOpen, self.fixesFilled = false, false
            W.CancelTween(fixes.body, "unroll", true)
            local release = c.releases[index]
            local p = ParseNotes(release)
            self.parsed = p
            head.version:SetText(release.version)
            head.date:SetText(LongDate(release.date))
            head.summary:SetText(release.summary or "")
            head.summary:SetShown(release.summary ~= nil)
            self:PaintVersion()
            local kinds, mask = 0, ""
            for _, kind in ipairs(KINDS) do
                if p.counts[kind.key] > 0 then kinds, mask = kinds + 1, mask .. kind.key:sub(1, 1) end
            end
            if self.pills then self.pills:Hide() end
            self.pills = nil
            -- Pills, with the counts, when there's enough to sift; else the counts as text.
            local sift = kinds > 1 and p.total > PILLS_OVER
            head.sep:SetShown(not sift)
            head.counts:SetText(sift and "" or CountText(p.counts))
            if sift then
                local pills = pillsFor(mask)
                pills:SetLabel("all", "All " .. p.total)
                for _, kind in ipairs(KINDS) do
                    if p.counts[kind.key] > 0 then pills:SetLabel(kind.key, kind.pill .. " " .. p.counts[kind.key]) end
                end
                pills:Choose("all", false)
                pills:Show()
                self.pills = pills
            end
            for i, note in ipairs(p.cards) do
                self.cards[i] = self.cards[i] or FeatureCard(self)
                self.cards[i]:Fill(note, i == 1 and p.lead)
            end
            for i = #p.cards + 1, #self.cards do self.cards[i]:Hide() end
            FillGroups(self.groups, self, p.groups, false)
            fold.label:SetText(p.fixCount < FOLD_LEAST and "Fixes" or p.fixCount .. " fixes")
            local folds = p.fixCount >= FOLD_LEAST
            fold:EnableMouse(folds)
            fold.chevron:SetShown(folds)
            fold.lit = nil
            fold:Paint()
        end

        function s:SetFilter(key)
            if key == self.filter then return end
            W.Play("IG_CHARACTER_INFO_TAB")
            self.filter, self.width, c.resized = key, nil, true
            P:RefreshPage()
            self:Arrive(false)
        end

        -- Folds the fixes open or shut. Opening, they unroll, and the page glides up to show them, their row staying in
        -- view.
        function s:FoldFixes(open)
            W.Play(open and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
            W.CancelTween(fixes.body, "unroll", true)
            self.fixesOpen, self.width, c.resized = open, nil, true
            P:RefreshPage()
            fold:Paint()
            if not open then return end
            W.Unroll(fixes.body, fixes.bodyHeight, UNFOLD)
            local area = P.pageArea
            local top = (c.top or 0) + self.y + fixes.y
            local to = math.min(top - 8, top + FOLD_H + fixes.bodyHeight - area:GetHeight() + PAD)
            if to <= area:GetVerticalScroll() then return end
            if Animated() then area:GlideTo(to) else area:ScrollTo(to) end
        end

        -- Places the header at y, its pills at the right of its line or, when they don't fit there, under it.
        local function layoutHead(width, y)
            head:SetPoint("TOPLEFT", 0, -y)
            local height = HEAD_LINE
            if head.summary:IsShown() then
                head.summary:SetWidth(math.min(LINE_MOST, width))
                height = height + 8 + head.summary:GetStringHeight()
            end
            head:SetSize(width, height)
            local pills = s.pills
            if not pills then return y + height end
            pills:ClearAllPoints()
            local x = width - pills:GetWidth()
            if x >= head.version:GetStringWidth() + 12 + head.date:GetStringWidth() + 24 then
                pills:SetPoint("TOPLEFT", x, -y)
                return y + height
            end
            pills:SetPoint("TOPLEFT", 0, -y - height - 12)
            return y + height + 12 + pills:GetHeight()
        end

        -- A row of cards at y: one across, its preview beside its text, or two side by side, their previews over it.
        local function placeCards(width, y, wide, a, b)
            local cardWidth = b and math.floor((width - CARD_GAP) / 2) or width
            local height = a:Measure(cardWidth, wide, hasPreview(a))
            if b then height = math.max(height, b:Measure(cardWidth, wide, hasPreview(b))) end
            for i = 1, b and 2 or 1 do
                local card = i == 1 and a or b
                card.y = y
                card.previewBottom = wide and height or WELL_IN + (card.wellHeight or 0)
                card:SetPoint("TOPLEFT", (i - 1) * (cardWidth + CARD_GAP), -y)
                card:SetSize(cardWidth, height)
                card:Show()
            end
            return y + height + CARD_GAP
        end

        -- The cards from y: the lead across the page, then those with previews and those without two by two, so cards
        -- side by side match; an odd one out goes across too.
        local function layoutCards(width, y)
            local cards, count, from = s.cards, #s.parsed.cards, 1
            local wide = width >= TWO_COL_INNER
            if s.parsed.lead then
                y, from = placeCards(width, y, wide, cards[1]), 2
            end
            for pass = 1, 2 do
                local left
                for i = from, count do
                    local card = cards[i]
                    if hasPreview(card) == (pass == 1) then
                        if not wide then
                            y = placeCards(width, y, false, card)
                        elseif left then
                            y = placeCards(width, y, false, left, card)
                            left = nil
                        else
                            left = card
                        end
                    end
                end
                if left then y = placeCards(width, y, true, left) end
            end
            return y - CARD_GAP
        end

        -- The fixes' groups, in two columns when there's room, each group under the shorter one; returns their height.
        local function layoutFixes(width)
            if not s.fixesFilled then
                s.fixesFilled = true
                FillGroups(fixes.groups, fixes.body, s.parsed.fixes, true)
            end
            local list, columns = s.parsed.fixes, fixes.columns
            local two = width >= TWO_COL_INNER and #list > 1
            local columnWidth = two and math.floor((width - FIX_COLUMN_GAP) / 2) or width
            local named = not (#list == 1 and list[1].general) and 0 or nil
            columns[1], columns[2] = 0, 0
            for i = 1, #list do
                local g = fixes.groups[i]
                local column = two and columns[2] < columns[1] and 2 or 1
                local height = g:Layout(columnWidth, "all", named)
                g:SetPoint("TOPLEFT", (column - 1) * (columnWidth + FIX_COLUMN_GAP), -columns[column])
                g:SetSize(columnWidth, height)
                columns[column] = columns[column] + height + FIX_GAP
            end
            return math.max(columns[1], columns[2]) - FIX_GAP
        end

        local function layout(width)
            local y = 0
            y = layoutHead(width, y)
            local filter, p = s.filter, s.parsed
            local cards = #p.cards > 0 and (filter == "all" or filter == "new")
            if cards then
                y = layoutCards(width, y + CARDS_ABOVE)
            else
                for i = 1, #p.cards do
                    s.cards[i].y = nil
                    s.cards[i]:Hide()
                end
            end
            -- The changes' names stand beside them when there's room, and aren't shown when none names a tweak.
            local nameWidth = width >= TWO_COL_INNER and NAME_W or 0
            if #p.groups == 1 and p.groups[1].general then nameWidth = nil end
            local first = true
            for i = 1, #p.groups do
                local g = s.groups[i]
                local height = g:Layout(width, filter, nameWidth)
                if height > 0 then
                    if first then y = y + (cards and LIST_ABOVE or HEAD_BELOW) end
                    first = false
                    g:SetPoint("TOPLEFT", 0, -y)
                    g:SetSize(width, height)
                    y = y + height
                end
            end
            local all = filter == "all"
            local shown = p.fixCount > 0 and (all or filter == "fixed")
            fixes:SetShown(shown)
            if shown then
                local open = not all or s.fixesOpen or p.fixCount < FOLD_LEAST
                -- Under the changes, their last group's space is already above it.
                y = y + (first and FIXES_ABOVE or FIXES_ABOVE - GROUP_SPACE)
                fixes.y = y
                fixes:SetPoint("TOPLEFT", 0, -y)
                fold:SetShown(all)
                fixes.rule:SetShown(all)
                local height = all and FOLD_H or 0
                fixes.body:SetShown(open)
                if open then
                    fixes.bodyHeight = layoutFixes(width)
                    fixes.body:SetPoint("TOPLEFT", 0, -height)
                    fixes.body:SetWidth(width)
                    W.UnrollHeight(fixes.body, fixes.bodyHeight)
                    height = height + fixes.bodyHeight
                end
                fixes:SetSize(width, height)
                y = y + height
            end
            return y
        end

        -- Its height at this width, worked out again only when something about it changed.
        function s:Layout(width)
            if self.width ~= width then self.width, self.height = width, layout(width) end
            return self.height
        end

        -- Brings the blocks in one after another: with full (a release picked), the header and pills first.
        function s:Arrive(full)
            if not Animated() or not self:IsVisible() then return end
            local n = 0
            if full then
                n = ArriveAt(head, n)
                if self.pills then ArriveAt(self.pills, 0) end
            end
            for i = 1, #self.parsed.cards do
                if self.cards[i]:IsShown() then n = ArriveAt(self.cards[i], n) end
            end
            for i = 1, #self.parsed.groups do
                if self.groups[i]:IsShown() then n = ArriveAt(self.groups[i], n) end
            end
            if fixes:IsShown() then ArriveAt(fixes, n) end
        end
        return s
    end

    ---------------------------------------------------------------------------
    -- The page: the picked release and, under it, every older one, added as the page nears its end.
    ---------------------------------------------------------------------------
    function Build.notes(parent)
        ns.SuperAuctionHouse.Kit.Palette()
        local c = CreateFrame("Frame", nil, parent)
        P.notes = c
        c.releases = HST:PatchNoteReleases()
        c.unread = HST:UnseenReleases()
        -- The sections on the page from the top, and those out of use. Previews whose drawing failed aren't tried again.
        c.shown, c.spare, c.broken = {}, {}, {}

        function c:Refresh() end

        local function add(index)
            local s = table.remove(c.spare) or NewSection(c)
            s:Fill(index)
            s:Show()
            c.shown[#c.shown + 1] = s
            s.rule:SetShown(#c.shown > 1)
        end

        -- Where a section is down the page's scroll.
        local function topOf(s) return (c.top or 0) + (s.y or 0) end

        local function paintIndex(index)
            c.index = index
            if c.select then c.select:SetText(c.selectValues[index]) end
        end

        -- Starts the page at a release. The page lays it out (P:RefreshPage, as c.resized says).
        function c:Select(index)
            for i = #self.shown, 1, -1 do
                local s = self.shown[i]
                s:StopPreviews()
                s:Hide()
                self.spare[#self.spare + 1], self.shown[i] = s, nil
            end
            add(index)
            paintIndex(index)
            self.resized = true
        end

        -- As the page opens: from the latest release, every kind shown, the fixes folded.
        function c:Reset()
            self.unread = HST:UnseenReleases()
            self:Select(1)
            P.pageArea:ScrollTo(0)
        end

        -- A release's section, when it's on the page.
        function c:SectionOf(index)
            for _, s in ipairs(self.shown) do if s.index == index then return s end end
        end

        -- The release select, in the rail's place on a narrow window.
        function c:MakeSelect()
            local values, order = {}, {}
            for i, release in ipairs(self.releases) do
                values[i], order[i] = Series(release) .. "   " .. LongDate(release.date), i
            end
            self.selectValues = values
            self.select = W.Select(self, {
                getEntries = function() return values, order end,
                getValue = function() return self.index end,
                onSelect = function(index) P:PickRelease(index) end,
            })
            self.select:SetText(values[self.index])
            return self.select
        end

        -- Places the sections one under another, with enough of them to scroll on: AHEAD views past what's in view.
        local function layout(width)
            local area, y = P.pageArea, 0
            c.railShown = P.notesRailShown == true
            if not c.railShown then
                local select = c.select or c:MakeSelect()
                select:SetPoint("TOPLEFT", 0, 0)
                select:SetWidth(math.min(width, 280))
                select:Show()
                y = select:GetHeight() + 16
            elseif c.select then
                c.select:Hide()
            end
            local enough = (c.goal or area:GetVerticalScroll()) + area:GetHeight() * (1 + AHEAD)
            local i = 0
            while true do
                i = i + 1
                local s = c.shown[i]
                if not s then
                    local last = c.shown[i - 1].index
                    if y > enough or last >= #c.releases then break end
                    add(last + 1)
                    s = c.shown[i]
                end
                if i > 1 then y = y + SECTION_GAP end
                local height = s:Layout(width)
                s.y = y
                s:SetPoint("TOPLEFT", 0, -y)
                s:SetSize(width, height)
                y = y + height
            end
            c.height = y
            return y
        end

        -- Runs the previews in view, in every section. Returns true when one failed.
        function c:SyncPreviews()
            local area, failed = P.pageArea, false
            local top = area:GetVerticalScroll()
            for _, s in ipairs(self.shown) do
                local from = top - topOf(s)
                if s:SyncPreviews(from, from + area:GetHeight()) then failed = true end
            end
            return failed
        end

        function c:Layout(width)
            local height = layout(width)
            while self:SyncPreviews() do height = layout(width) end
            return height
        end

        function c:PlayPreviews()
            if P.view ~= "notes" or not self:SyncPreviews() then return end
            self.resized = true
            P:RefreshPage()
        end

        -- The page scrolled, or its height changed: older releases are added as its end nears, cards come on screen and
        -- leave it, and the rail follows to the release in view.
        local moving = false
        local function moved()
            if moving or P.view ~= "notes" or not c.height then return end
            moving = true
            local area = P.pageArea
            local top, height = area:GetVerticalScroll(), area:GetHeight()
            if c.shown[#c.shown].index < #c.releases and top + height * 2 > (c.top or 0) + c.height then
                c.resized = true
                P:RefreshPage()
            end
            local at = c.shown[1]
            for _, s in ipairs(c.shown) do
                if topOf(s) > top + height * 0.3 then break end
                at = s
            end
            if at.index ~= c.index then
                paintIndex(at.index)
                P:SyncRail(true)
            end
            c:PlayPreviews()
            moving = false
        end
        P.pageArea.onScroll = moved
        P.pageArea:HookScript("OnSizeChanged", moved)
        c:Select(1)
        return c
    end
end

-- The rail.
do
    -- The rail: its width, a row's height, where the dots and dates sit, the room between majors, and the least width
    -- of the page's place that has room for it.
    local RAIL_W, RAIL_ROW, RAIL_DOT, RAIL_DATE, RAIL_GAP, RAIL_LEAST = 128, 24, 11, 60, 6, 620
    -- How long the marker glides, and a major version unrolls.
    local RAIL_GLIDE, UNFOLD = 0.18, 0.2

    -- "Dec 15", with the year ("Dec 15 '25") when it isn't that of the release above (after).
    local function RailDate(date, after)
        local month, day, year = DateParts(date)
        if not month then return date or "" end
        local _, _, above = DateParts(after)
        return month:sub(1, 3) .. " " .. day .. ((above and above ~= year) and " '" .. year:sub(3) or "")
    end

    local function IsMajor(release) return release.version:match("^%d+%.(%d+)") == "0" end

    -- The marker (the accent bar and glow the sidebar's chosen row wears) at y down the rail.
    local function PlaceRailMark(rail, y)
        rail.markY = y
        local ry = math.floor(y + 0.5)
        if ry == rail.markRY then return end
        rail.markRY = ry
        local child = rail.area.child
        rail.glow:SetPoint("TOPLEFT", child, "TOPLEFT", 3, -ry)
        rail.glow:SetPoint("TOPRIGHT", child, "TOPRIGHT", 0, -ry)
        rail.bar:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -ry - 2)
    end

    -- A release the account hasn't read keeps an accent dot in a soft ring for this visit; the picked one's is accent too.
    local function PaintRailRow(b)
        local on, lit, unread = P.notesRail.index == b.index, b.lit == true, b.index <= P.notes.unread
        W.Paint(b.version, (on or lit or unread) and C.bright or C.text)
        W.Paint(b.date, (on or lit) and C.body or C.header)
        W.Paint(b.dot, (on or unread) and C.accent or lit and C.text or C.line)
        if unread and not b.halo then
            b.halo = W.Dot(b, 14, C.halo, nil, "ARTWORK", 0)
            b.halo:SetPoint("CENTER", b.dot)
        end
        if b.halo then b.halo:SetShown(unread) end
    end

    local function HideRailHover() P.notesRail.hover:Hide() end
    local function ShowRailHover(b)
        local hover = P.notesRail.hover
        hover:SetPoint("TOPLEFT", b, "TOPLEFT", 3, 0)
        hover:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
        hover:Show()
    end

    local function RailEnter(self)
        self.lit = true
        PaintRailRow(self)
        if P.notesRail.index ~= self.index then ShowRailHover(self) end
    end

    local function RailLeave(self)
        self.lit = nil
        PaintRailRow(self)
        HideRailHover()
    end

    local function RailClick(self)
        W.Play("IG_CHARACTER_INFO_TAB")
        P:PickRelease(self.index)
    end

    -- A release's row: its dot on the timeline, its version and its date. An X.0 has a bigger dot and version.
    local function RailRow(rail, group, index)
        local release, above = P.notes.releases[index], P.notes.releases[index - 1]
        local b = CreateFrame("Button", nil, group.box)
        b.index = index
        b:SetPoint("TOPLEFT", 0, -(index - group.first) * RAIL_ROW)
        b:SetPoint("TOPRIGHT", 0, -(index - group.first) * RAIL_ROW)
        b:SetHeight(RAIL_ROW)
        local major = IsMajor(release)
        b.dot = W.Dot(b, major and 10 or 6, C.line, nil, "ARTWORK", 2)
        b.dot:SetPoint("CENTER", b, "LEFT", RAIL_DOT, 0)
        -- The timeline, from under this release's dot to over the next one's.
        if index < group.last then
            local line = W.Fill(b, C.border, "BORDER")
            W.Line(line, true)
            line:SetPoint("TOP", b, "TOPLEFT", RAIL_DOT, -RAIL_ROW / 2 - 7)
            line:SetPoint("BOTTOM", b, "BOTTOMLEFT", RAIL_DOT, -5)
        end
        b.version = Flat(W.Text(b, major and "GameFontNormalLarge" or "GameFontHighlight", C.text))
        b.version:SetPoint("LEFT", RAIL_DOT + 12, 0)
        b.version:SetText(Series(release))
        b.date = Flat(W.Text(b, "GameFontHighlightSmall", C.header))
        b.date:SetPoint("LEFT", RAIL_DATE, 0)
        b.date:SetText(RailDate(release.date, above and above.date))
        b:SetScript("OnEnter", RailEnter)
        b:SetScript("OnLeave", RailLeave)
        b:SetScript("OnClick", RailClick)
        rail.rows[index] = b
        PaintRailRow(b)
    end

    -- An older major version's row, which folds its releases open and shut. The picked release's can't be shut.
    local function PaintRailHead(b)
        local locked = b.group == P.notesRail.picked
        b:EnableMouse(not locked)
        if locked then b.lit = nil end
        W.Paint(b.label, b.lit and C.bright or C.muted)
        W.Paint(b.chevron, locked and C.line or b.lit and C.accent or C.header)
        b.chevron:Point(b.group.open and "DOWN" or "RIGHT")
    end

    local function RailHead(rail, group)
        local b = CreateFrame("Button", nil, rail.area.child)
        b.group = group
        b:SetHeight(RAIL_ROW)
        b.chevron = W.Chevron(b, 10, C.header)
        b.chevron:SetPoint("CENTER", b, "LEFT", RAIL_DOT, 0)
        b.label = Flat(W.Text(b, "GameFontNormal", C.muted))
        b.label:SetPoint("LEFT", RAIL_DOT + 12, 0)
        b.label:SetText(group.major .. ".x")
        b:SetScript("OnEnter", function(self) self.lit = true; PaintRailHead(self); ShowRailHover(self) end)
        b:SetScript("OnLeave", function(self) self.lit = nil; PaintRailHead(self); HideRailHover() end)
        b:SetScript("OnClick", function(self)
            local open = not group.open
            W.Play(open and "IG_MAINMENU_OPTION_CHECKBOX_ON" or "IG_MAINMENU_OPTION_CHECKBOX_OFF")
            W.CancelTween(group.box, "unroll", true)
            group.open = open
            P:LayoutNotesRail()
            PaintRailHead(self)
            if open then W.Unroll(group.box, group.height, UNFOLD) end
        end)
        return b
    end

    -- Places the rail's majors and the rows of those open, made the first time each opens, and the marker on its row.
    function P:LayoutNotesRail()
        local rail, y = self.notesRail, 0
        local child = rail.area.child
        for _, group in ipairs(rail.groups) do
            if group.head then
                group.head:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
                group.head:SetPoint("TOPRIGHT", child, "TOPRIGHT", 0, -y)
                y = y + RAIL_ROW
            end
            group.y = y
            if group.open then
                if not group.box then
                    group.box = CreateFrame("Frame", nil, child)
                    group.height = (group.last - group.first + 1) * RAIL_ROW
                    group.box:SetHeight(group.height)
                    for index = group.first, group.last do RailRow(rail, group, index) end
                end
                group.box:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y)
                group.box:SetPoint("TOPRIGHT", child, "TOPRIGHT", 0, -y)
                y = y + group.height
            end
            if group.box then group.box:SetShown(group.open) end
            y = y + RAIL_GAP
        end
        rail.area:SetContentHeight(y - RAIL_GAP)
        if rail.picked then
            W.CancelTween(rail, "railMark", false)
            PlaceRailMark(rail, rail.picked.y + (rail.index - rail.picked.first) * RAIL_ROW)
        end
    end

    -- The rail: the newest major version's releases on a timeline, then a row for each older major, folded.
    function P:CreateNotesRail()
        local rail = CreateFrame("Frame", nil, self.pageView)
        self.notesRail = rail
        rail:SetWidth(RAIL_W)
        local area = W.ScrollArea(rail)
        area:SetPoint("TOPLEFT")
        area:SetPoint("BOTTOMRIGHT", -10, 0)
        rail.area = area
        local child = area.child
        rail.glow = child:CreateTexture(nil, "BACKGROUND", nil, 2)
        rail.glow:SetHeight(RAIL_ROW)
        rail.bar = W.Fill(child, C.accent, "ARTWORK")
        rail.bar:SetSize(3, RAIL_ROW - 4)
        rail.hover = child:CreateTexture(nil, "BACKGROUND", nil, 1)
        rail.hover:Hide()
        local function paintGlows()
            PaintNavGlow(rail.glow)
            PaintNavGlow(rail.hover, true)
        end
        paintGlows()
        W.OnTheme(paintGlows)
        rail.rows, rail.groups = {}, {}
        local group
        for i, release in ipairs(self.notes.releases) do
            local major = release.version:match("^%d+")
            if not group or group.major ~= major then
                group = { major = major, first = i, open = i == 1 }
                rail.groups[#rail.groups + 1] = group
            end
            group.last = i
        end
        for i, g in ipairs(rail.groups) do
            -- A major with one release is that release's row.
            if i > 1 and g.first == g.last then g.open = true elseif i > 1 then g.head = RailHead(rail, g) end
        end
        self:LayoutNotesRail()
        return rail
    end

    -- Shows the picked release on the rail: its major open, its row lit, the marker on it (gliding there with glide), and
    -- scrolled into view.
    function P:SyncRail(glide)
        local rail, c = self.notesRail, self.notes
        if not (rail and c) then return end
        if rail.unread ~= c.unread then
            rail.unread = c.unread
            for _, row in pairs(rail.rows) do PaintRailRow(row) end
        end
        local index = c.index
        if rail.index == index then return end
        local old, group = rail.rows[rail.index], nil
        for _, g in ipairs(rail.groups) do
            if index >= g.first and index <= g.last then group = g; break end
        end
        local before = rail.picked
        if not group.open then
            group.open = true
            self:LayoutNotesRail()
        end
        rail.index, rail.picked = index, group
        if old then PaintRailRow(old) end
        PaintRailRow(rail.rows[index])
        if before and before.head then PaintRailHead(before.head) end
        if group.head then PaintRailHead(group.head) end
        rail.hover:Hide()
        local y = group.y + (index - group.first) * RAIL_ROW
        if glide and rail.markY and Animated() and rail:IsVisible() then
            W.Tween(rail, "railMark", rail.markY, y, RAIL_GLIDE, PlaceRailMark)
        else
            W.CancelTween(rail, "railMark", false)
            PlaceRailMark(rail, y)
        end
        local area = rail.area
        local top, height = area:GetVerticalScroll(), area:GetHeight()
        if y < top then
            area:ScrollTo(y)
        elseif height > 0 and y + RAIL_ROW > top + height then
            area:ScrollTo(y + RAIL_ROW - height)
        end
    end

    -- Places the rail (called as the page view is laid out) at y, `bottom` off the view's bottom, while the patch notes
    -- show and their place (content wide) has room for it beside them. Returns the width it takes from that place.
    function P:PlaceNotesRail(y, bottom, content)
        local notes = self.view == "notes"
        local shown = notes and content >= RAIL_LEAST
        if notes then
            self.notesRailShown = shown
            -- The notes trade their select for it, or back: laid out with or without it, they're laid out again.
            local laid = self.notes and self.notes.railShown
            if laid ~= nil and laid ~= shown and self.page then self.page.width = nil end
        end
        local rail = self.notesRail
        if not shown then
            if rail and rail.placed then
                rail.placed = false
                rail:Hide()
            end
            return 0
        end
        rail = rail or self:CreateNotesRail()
        rail.placed = true
        rail:ClearAllPoints()
        rail:SetPoint("TOPLEFT", PAD, -y)
        rail:SetPoint("BOTTOMLEFT", PAD, bottom)
        rail:Show()
        self:SyncRail(false)
        return RAIL_W + GAP
    end

    -- Picks a release on the rail or the select: the page goes to it when it's on the page, else starts from it, its blocks
    -- arriving.
    function P:PickRelease(index)
        local c = self.notes
        if not c then return end
        local s = c:SectionOf(index)
        if s then
            -- Enough under it first, for the page to scroll that far.
            local y = index == c.shown[1].index and 0 or (c.top or 0) + s.y - 8
            c.goal, c.resized = y, true
            self:RefreshPage()
            c.goal = nil
            self.pageArea:ScrollTo(y)
            return
        end
        c:Select(index)
        -- Before it's laid out, so only the previews that will show are drawn.
        self.pageArea:ScrollTo(0)
        self:RefreshPage()
        self:SyncRail(true)
        c.shown[1]:Arrive(true)
    end
end

-- Opening the patch notes counts as reading them: the pip's dot goes out. They open on the latest release, those this
-- account hadn't read yet marked for the visit.
function P:ShowNotes()
    self:ClearSearch()
    self:SetMode("page", "notes")
    self.pageInfo, self.pageOptions = nil, nil
    self:SetHeader("Patch Notes", HST.title .. (HST.version ~= "" and ("  " .. HST.version) or ""))
    self:RefreshHeader()
    if self.notes then self.notes:Reset() end
    self:ShowPage("notes", HST:PatchNotesOptions())
    self.notes:PlayPreviews()
    HST:MarkNotesSeen()
    self:RefreshNav()
end

-- "modules", "profiles", "about", "notes" or "general"; a module's page when one was open.
function P:ShowTab(tab)
    if tab == "profiles" then return self:ShowProfiles() end
    if tab == "about" then return self:ShowAbout() end
    if tab == "notes" then return self:ShowNotes() end
    if tab == "general" then return self:ShowGeneral() end
    self:ShowModules()
end

-- Lays out whatever shows for the window's new size, once a frame while its grip or the sidebar's edge is dragged:
-- what the list, search or page shows stays as it is, and a preview playing goes on where it was. Filling them again
-- (the list's rows, a whole search, a preview drawn from its start) is for when what they show changes.
function P:Relayout()
    if not self.mode then return end
    if self.mode == "page" then
        self:LayoutPageView(true)
    elseif self.mode == "modules" then
        local shown = self.overviewShown
        -- The empty list's message is laid out by P:ShowModules.
        if not shown or #shown == 0 then return self:ShowModules() end
        self:LayoutModules(shown)
        self.list:SetContentHeight(self.listHeight + 20)
        self:RelayoutDetail()
        self:SpyNav()
    elseif self.mode == "search" then
        if not self.foundModules or #self.foundModules + #self.foundRanked == 0 then
            return self:Search(self.search:GetText(), true)
        end
        self:LayoutResults(self.foundModules, self.foundRanked, self.foundWords)
        self:PaintCursor()
        self:RelayoutDetail()
    end
end

-- The details pane at a new width: its preview scaled, and as many of its tweak's settings as now fit.
function P:RelayoutDetail()
    local d = self.detail
    local module = d.result and HST:GetModule(d.result.owner) or self.detailModule
    if module then self:ShowPreview(module.info, true) end
    self:ShowExamples(not d.result and module or nil)
end

---------------------------------------------------------------------------
-- Search: module names and descriptions, plus every setting's name, description,
-- section, page and choices. Every word typed must match.
---------------------------------------------------------------------------
function P:SettingsIndex()
    if self.index then return self.index end
    local index = {}
    local function walk(module, group, chain, path, names, section)
        for _, entry in ipairs(Sorted(group.args)) do
            local o = entry.option
            local subChain = Extend(chain, o)
            if o.type == "group" then
                if o.inline then
                    walk(module, o, subChain, path, names, Resolve(o.name, {}))
                else
                    local subPath, subNames = { unpack(path) }, { unpack(names) }
                    subPath[#subPath + 1] = entry.key
                    subNames[#subNames + 1] = Resolve(o.name, {})
                    walk(module, o, subChain, subPath, subNames, nil)
                end
            elseif o.type ~= "description" then
                local info = module.info
                local name, desc = Resolve(o.name, {}), Resolve(o.desc, {})
                local where = { info.name, unpack(names) }
                if section and section ~= names[#names] then where[#where + 1] = section end
                -- Choices of a fixed list are searched too ("burnt page" finds the Style menu).
                local choices = ""
                if o.type == "select" and type(o.values) == "table" then
                    for _, value in pairs(o.values) do choices = choices .. " " .. tostring(value) end
                end
                index[#index + 1] = {
                    owner = module:GetName(), path = path, key = entry.key, name = name, desc = desc, option = o,
                    chain = subChain, where = table.concat(where, "  >  "), section = section,
                    lname = (name or ""):lower(),
                    near = table.concat({ name or "", section or "", table.concat(names, " "), info.name }, "\n"):lower(),
                    all = table.concat({ name or "", section or "", table.concat(names, " "), info.name, desc or "", choices },
                        "\n"):lower(),
                }
            end
        end
    end
    for _, module in ipairs(HST:Features()) do
        local options = module.info.options and module.info.options()
        if options then walk(module, options, { options }, {}, {}, nil) end
    end
    self.index = index
    return index
end

-- Whether every word is in the text.
local function All(text, words)
    for _, word in ipairs(words) do
        if not text:find(word, 1, true) then return false end
    end
    return true
end

-- The name with each searched word lit in the accent color (names holding color codes are left as they are).
local function Highlight(name, words)
    if name:find("|", 1, true) then return name end
    local lower, marks = name:lower(), {}
    for _, word in ipairs(words) do
        local first, last = lower:find(word, 1, true)
        if first then marks[#marks + 1] = { first, last } end
    end
    if #marks == 0 then return name end
    table.sort(marks, function(a, b) return a[1] < b[1] end)
    local out, at = {}, 1
    for _, mark in ipairs(marks) do
        if mark[1] >= at then
            out[#out + 1] = name:sub(at, mark[1] - 1)
            out[#out + 1] = Hex(C.accent) .. name:sub(mark[1], mark[2]) .. "|r"
            at = mark[2] + 1
        end
    end
    out[#out + 1] = name:sub(at)
    return table.concat(out)
end

-- A setting's result row: its name, where it is, and its value; a toggle's switch works right there.
function P:ResultRow(index)
    local row = self.results[index]
    if row then return row end
    row = CreateFrame("Button", nil, self.list.child)
    self.results[index] = row
    row:SetHeight(RESULT_ROW)
    row.highlight = W.Tint(row, C.hover, TINT)
    row.cursor = W.Tint(row, C.selected, TINT)
    row.label = W.Text(row, "GameFontNormal", C.text)
    row.label:SetPoint("TOPLEFT", 12, -6)
    row.label:SetPoint("RIGHT", -130, 0)
    row.label:SetWordWrap(false)
    row.sub = W.Text(row, "GameFontHighlightSmall", C.muted)
    row.sub:SetPoint("TOPLEFT", 12, -23)
    row.sub:SetPoint("RIGHT", -130, 0)
    row.sub:SetWordWrap(false)
    row.value = W.Text(row, "GameFontNormalSmall", C.header, "RIGHT")
    row.value:SetPoint("RIGHT", -12, 0)
    row.value:SetWidth(116)
    row.value:SetWordWrap(false)
    row.swatch = W.Fill(row, { 1, 1, 1, 1 }, "ARTWORK")
    row.swatch:SetSize(30, 14)
    row.swatch:SetPoint("RIGHT", -12, 0)
    row.switch = W.Switch(row)
    row.switch:SetPoint("RIGHT", -12, 0)
    row.switch.onClick = function(on)
        local result = row.result
        Write(result.option, result, on)
    end
    row:SetScript("OnEnter", function(r)
        r.highlight:Show()
        W.Paint(r.label, C.bright)
        self:ShowResultDetail(r.result)
    end)
    row:SetScript("OnLeave", function(r)
        r.highlight:Hide()
        W.Paint(r.label, C.text)
    end)
    row.switch.onEnter = function() row:GetScript("OnEnter")(row) end
    row.switch.onLeave = function() row:GetScript("OnLeave")(row) end
    row:SetScript("OnClick", function(r) self:OpenModule(r.result.owner, r.result.path, r.result.option) end)
    return row
end

-- A result's value: a working switch for toggles, the color for colors, else the value as text.
function P:PaintResult(row)
    local result = row.result
    local o = result.option
    -- Which of the three shows only changes with the kind of setting (rows are reused); only PaintResult sets them.
    if row.shownType ~= o.type then
        row.shownType = o.type
        row.switch:SetShown(o.type == "toggle")
        row.swatch:SetShown(o.type == "color")
        row.value:SetShown(o.type ~= "toggle" and o.type ~= "color")
    end
    -- The result, which has the option and its key, is the option's info.
    if o.type == "toggle" then
        local off = not HST:GetModule(result.owner):IsEnabled() or Disabled(result.chain, result)
        -- It slides when this setting changes, not when another search puts a different one in the row.
        row.switch:SetOn(o.get(result), row.painted == result)
        row.painted = result
        row.switch:SetDisabledLook(off)
    elseif o.type == "color" then
        local r, g, b, a = o.get(result)
        row.swatch:SetColorTexture(r, g, b, a or 1)
    else
        local text = ValueText(o, result) or ""
        if text ~= row.valueText then row.valueText = text; row.value:SetText(text) end
    end
end

-- Runs a search. again: the same search laid out anew (the window was resized).
function P:Search(text, again)
    local query = ns.Trim((text or ""):lower())
    if query == "" then
        if self.mode == "search" then self:Return() end
        return
    end
    if self.mode ~= "search" then
        -- Clearing the search goes back to what was showing.
        self.returnTo = { mode = self.mode, view = self.view, key = self.openModule, path = self.openPath }
    end
    local words = {}
    for word in query:gmatch("%S+") do words[#words + 1] = word end
    local modules = {}
    for _, module in ipairs(HST:Features()) do
        local info = module.info
        local haystack = (info.name .. "\n" .. (info.summary or "") .. "\n" .. (info.description or "") .. "\n"
            .. CategoryName(info.category)):lower()
        if All(haystack, words) then modules[#modules + 1] = module end
    end
    -- Settings whose name has every word come first, then those whose section, page or module does, then the rest.
    -- Settings hidden for now, or on a page that is, aren't offered.
    local ranked = {}
    for i, entry in ipairs(self:SettingsIndex()) do
        if All(entry.all, words) and not HiddenAnywhere(entry.chain, entry) then
            local rank = All(entry.lname, words) and 1 or All(entry.near, words) and 2 or 3
            ranked[#ranked + 1] = { entry = entry, rank = rank, order = i }
        end
    end
    table.sort(ranked, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        return a.order < b.order
    end)
    self:SetMode("search")
    -- Kept for laying the results out again at another size (P:Relayout).
    self.foundModules, self.foundRanked, self.foundWords = modules, ranked, words
    self:LayoutResults(modules, ranked, words)
    if not again then
        self.list:ScrollTo(0)
        self.cursorIndex = 1
    end
    self:PaintCursor()
    local view = self.overview
    local count = #modules + #ranked
    view.title:SetText("Search")
    self:ListTop(true)
    view.sub:SetText(count .. (count == 1 and " match for \"" or " matches for \"") .. (query:gsub("|", "||")) .. "\"")
    self.detail:SetShown(count > 0)
    if count == 0 then
        -- A fixed title: one with the query in it would grow as you type and push everything under it around.
        self:ShowEmpty({ icon = "search", title = "No matching tweaks or settings",
            text = "Try fewer or different words.",
            buttons = {
                -- Left focused, to type another search right away.
                { "Clear search", function() self.search:SetText(""); self.search:SetFocus() end },
                { "Browse all tweaks", function() self.filter = "all"; self:ShowModules() end },
            } })
    elseif self.empty then
        self.empty:Hide()
    end
    if modules[1] then self:ShowDetail(modules[1]) elseif ranked[1] then self:ShowResultDetail(ranked[1].entry) end
    self:RefreshNav()
end

-- Modules that match, then matching settings: the best RESULTS of them, which a word or two more narrows down to the
-- one you want (a one-letter search matches nearly all of the hundreds there are).
P.RESULTS = 50
function P:LayoutResults(modules, ranked, words)
    self:LayoutModules(modules)
    self:RefreshRows(true)
    local y, width, shown = self.listHeight, self.listWidth, math.min(#ranked, self.RESULTS)
    self.cursorRows = {}
    for i = 1, self.rowCount do self.cursorRows[i] = self.rows[i] end
    if shown > 0 then
        if y > 0 then y = y + 10 end
        local header = self:ListHeader("settings", "Settings")
        header:ClearAllPoints()
        header:SetPoint("TOPLEFT", 0, -y)
        header:SetWidth(width)
        header:Show()
        y = y + 30
        for i = 1, shown do
            local item = ranked[i]
            local row = self:ResultRow(i)
            local result = item.entry
            row.result, row.top = result, y
            row.label:SetText(Highlight(result.name or "", words))
            row.sub:SetText(result.where)
            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 0, -y)
            row:SetWidth(width)
            row:Show()
            self:PaintResult(row)
            self.cursorRows[#self.cursorRows + 1] = row
            y = y + RESULT_ROW
        end
    end
    for i = shown + 1, #self.results do self.results[i]:Hide() end
    local more = self.moreResults
    if #ranked > shown then
        if not more then
            more = W.Text(self.list.child, "GameFontHighlightSmall", C.muted)
            self.moreResults = more
        end
        local left = #ranked - shown
        more:SetText((left == 1 and "1 more setting matches." or left .. " more settings match.")
            .. " Add a word to find the one you want.")
        more:ClearAllPoints()
        more:SetPoint("TOPLEFT", 12, -(y + 8))
        more:Show()
        y = y + 30
    elseif more then
        more:Hide()
    end
    self.list:SetContentHeight(y + 20)
end

-- The arrow keys move a highlight through the results; Enter opens the highlighted one.
function P:PaintCursor()
    for i, row in ipairs(self.cursorRows or {}) do
        local cursor = row.cursor
        if cursor then cursor:SetShown(i == self.cursorIndex) end
    end
end

function P:MoveCursor(step)
    local rows = self.cursorRows or {}
    if #rows == 0 then return end
    self.cursorIndex = Clamp((self.cursorIndex or 1) + step, 1, #rows)
    local row = rows[self.cursorIndex]
    if row.module then self:ShowDetail(row.module) else self:ShowResultDetail(row.result) end
    self:PaintCursor()
    -- Scrolled just enough to show the highlighted row (the first one with its heading).
    local list, top = self.list, self.cursorIndex > 1 and row.top or 0
    if top then
        local scroll, bottom = list:GetVerticalScroll(), top + row:GetHeight() - list:GetHeight()
        if top < scroll then list:ScrollTo(top) elseif bottom > scroll then list:ScrollTo(bottom) end
    end
end

function P:OpenCursor()
    local row = (self.cursorRows or {})[self.cursorIndex or 1]
    if not row then return end
    if row.module then
        if HasPage(row.module) then return self:OpenModule(row.module:GetName()) end
        return Flip(row.module)
    end
    self:OpenModule(row.result.owner, row.result.path, row.result.option)
end

-- Empties the search box without going back (something else is about to show).
function P:ClearSearch()
    if self.search and self.search:GetText() ~= "" then
        self.search:SetText("")
        self.search:ClearFocus()
        if self.searchTimer then self.searchTimer:Cancel(); self.searchTimer = nil end
    end
end

-- Back to what showed before the search.
function P:Return()
    local to = self.returnTo or { mode = "modules" }
    self.returnTo = nil
    if to.mode == "page" and to.view == "module" and to.key then return self:OpenModule(to.key, to.path) end
    if to.mode == "page" and to.view then return self:ShowTab(to.view) end
    self:ShowModules()
end

---------------------------------------------------------------------------
-- Blizzard's Options > AddOns entry points to this window. Its page is filled in the first time it's shown (hidden
-- until Blizzard shows it, so that fires OnShow): most sessions never open it.
---------------------------------------------------------------------------
function P:CreateBlizzardCategory()
    if not (Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory) then return end
    local canvas = CreateFrame("Frame")
    canvas:Hide()
    canvas:SetScript("OnShow", function()
        canvas:SetScript("OnShow", nil)
        local title = W.Text(canvas, "GameFontNormalLarge", C.title)
        title:SetPoint("TOPLEFT", 16, -16)
        title:SetText(HST.title)
        local text = W.Text(canvas, "GameFontHighlight", C.body)
        text:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8)
        text:SetText("Settings open in their own window. You can also type /hst.")
        local button = W.Button(canvas, "Open settings", "primary")
        button:SetSize(160, 26)
        button:SetPoint("TOPLEFT", text, "BOTTOMLEFT", 0, -12)
        -- Blizzard's settings stay open, under this window (drawn above them). Closing them from here would run their
        -- saving of settings and key bindings, or their discard prompt, from an addon, where the game may block it.
        button:SetScript("OnClick", function() HST:OpenSettings() end)
    end)
    local category = Settings.RegisterCanvasLayoutCategory(canvas, HST.title)
    Settings.RegisterAddOnCategory(category)
end

---------------------------------------------------------------------------
-- Entry points
---------------------------------------------------------------------------
-- Whether a tweak has asked for a refresh that hasn't happened yet (see HST:RefreshSettings).
local refreshWanted, refreshQueued = false, false

function P:Refresh()
    refreshWanted = false
    if not (self.frame and self.frame:IsShown()) then return end
    if self.mode == "modules" or self.mode == "search" then
        self:RefreshRows()
        self:PaintNav()
    else
        if self.view == "profiles" then self.pageHeader.crumb:SetText("Active profile: " .. HST.db:GetCurrentProfile()) end
        self:RefreshHeader()
        -- Tabs are rebuilt only for modules whose pages can change; the rest keep what OpenModule built.
        if self.view == "module" and self.pageOptions and self.tabsChange and self:BuildTabs() then self:LayoutPageView() end
        self:RefreshPage()
        self:DrawLivePreview()
        self:PaintNav()
    end
end

function HST:OpenSettings(moduleKey)
    if not P.frame then P:Create() end
    local wasShown = P.frame:IsShown()
    P.frame:Show()
    P.frame:Raise()
    if not wasShown then W.FadeIn(P.frame, 0.14, 0.35) end
    if moduleKey then return P:OpenModule(moduleKey) end
    -- Reopened where it was left.
    if P.view == "module" and P.openModule then return P:OpenModule(P.openModule) end
    if P.mode == "page" and P.view then return P:ShowTab(P.view) end
    P:ShowModules()
end

function HST:PaintSettingsPip()
    if P.versionPip then P:PaintPip() end
end

function HST:ResetSettingsWindow()
    if P.frame then P:ResetWindow() end
end

function HST:ApplyCpuGraph()
    if P.cpu then P:ApplyCpuGraph() end
end

function HST:CanShowCpuGraph()
    return CpuProfiler() ~= nil
end

-- Asked for by tweaks as their state changes, often several times in a frame: the window is refreshed once, at the
-- next frame, unless it refreshed itself meanwhile (see P:Refresh).
local function RefreshWanted()
    refreshQueued = false
    if refreshWanted then P:Refresh() end
end
function HST:RefreshSettings()
    if not (P.frame and P.frame:IsShown()) then return end
    refreshWanted = true
    if refreshQueued then return end
    refreshQueued = true
    C_Timer.After(0, RefreshWanted)
end

function HST:ToggleSettings()
    if P.frame and P.frame:IsShown() then P.frame:Hide() else self:OpenSettings() end
end

P:CreateBlizzardCategory()
