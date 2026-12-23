-- Editing the Desk: every block gets a cover with its name, dragged to move it and with a button that hides it; the
-- lines between blocks and between the columns resize them; and a bar over the window's foot holds the hidden blocks,
-- Reset layout and Done. Each change goes to the profile as it's made (Desk.lua says how it's kept).
-- Built the first time it's used; nothing here runs outside it.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local E = {}
S.DeskEdit = E

local W = ns.Widgets
local K = S.Kit
local D = S.Desk
local P

local floor, max, min = math.floor, math.max, math.min
local BLOCKS, plan, view = D.BLOCKS, D.plan, D.view

local layer, bar, ghost, line, slot, columnLine
local covers, chips, rowLines = {}, {}, {}

function E.On() return layer ~= nil and layer:IsShown() end

local function Round(value) return floor(value + 0.5) end

-- The pointer in the Desk's own units, from its top left and down, as the layout counts.
local function Cursor()
    local x, y = GetCursorPosition()
    local scale = D.frame:GetEffectiveScale()
    return x / scale - D.frame:GetLeft(), D.frame:GetTop() - y / scale
end

---------------------------------------------------------------------------
-- Moving a block. The list of what's beside it (others) is without the block itself, so a place among them is where it
-- goes. While dragging, a line shows where it will land, or a slot for a column of its own.
---------------------------------------------------------------------------
local COLUMN_EDGE = 0.2 -- how much of either side, with one column up, makes a second one
local drag = { others = {} }

local function Others(list, key)
    local others = drag.others
    wipe(others)
    for i = 1, #list do if list[i] ~= key then others[#others + 1] = list[i] end end
    return others
end

-- Where the pointer would put the block: the list ("figures", "left", "right", or "bar" with its place), its place
-- among the others there, and whether that's a new column.
local function Target(x, y)
    local key = drag.key
    local kind = BLOCKS[key].kind
    if kind == "bar" then
        local figures, columns = view.figuresY ~= nil, view.h ~= nil
        if figures and y < view.figuresY + D.FIGURE_H / 2 then return "bar", "top" end
        if columns and y >= view.y + view.h / 2 then return "bar", "bottom" end
        return "bar", "middle"
    end
    if kind == "figure" then
        local others = Others(view.figures, key)
        local at = 1
        while others[at] and x > BLOCKS[others[at]].x + BLOCKS[others[at]].w / 2 do at = at + 1 end
        return "figures", at
    end
    local side
    if view.leftW then
        side = x < view.x + view.leftW + D.GUTTER / 2 and "left" or "right"
    else
        side = #view.left > 0 and "left" or "right"
        local alone = #view[side] == 1
        if not alone and x < view.x + view.w * COLUMN_EDGE then return "left", 1, true end
        if not alone and x > view.x + view.w * (1 - COLUMN_EDGE) then return "right", 1, true end
    end
    local others = Others(view[side], key)
    local at = 1
    while others[at] and y > BLOCKS[others[at]].y + BLOCKS[others[at]].h / 2 do at = at + 1 end
    return side, at
end

local function PlaceLine(x, y, w, h)
    line:ClearAllPoints()
    line:SetPoint("TOPLEFT", D.frame, "TOPLEFT", Round(x), -Round(y))
    line:SetSize(w, h)
    line:Show()
    slot:Hide()
end

local function PlaceSlot(x, w)
    slot:ClearAllPoints()
    slot:SetPoint("TOPLEFT", D.frame, "TOPLEFT", Round(x), -view.y)
    slot:SetSize(Round(w), view.h)
    slot:Show()
    line:Hide()
end

local LINE = 3 -- how thick the landing line is
local function ShowTarget(list, at, newColumn)
    local others = drag.others
    if list == "bar" then
        local y
        if at == "top" then y = view.figuresY - 7
        elseif at == "bottom" then y = view.y + view.h + 5
        elseif view.h then y = view.y - 11
        elseif view.figuresY then y = view.figuresY + D.FIGURE_H + 7
        else return end
        return PlaceLine(BLOCKS.bar.x, y, BLOCKS.bar.w, LINE)
    end
    if list == "figures" then
        local block = BLOCKS[others[at] or others[#others]]
        if not block then return end
        return PlaceLine(block.x + (others[at] and 0 or block.w) - 1, view.figuresY, LINE, D.FIGURE_H)
    end
    if newColumn then
        local half = (view.w - D.GUTTER) / 2
        return PlaceSlot(list == "left" and view.x or view.x + view.w - half, half)
    end
    local block = BLOCKS[others[at] or others[#others]]
    if not block then
        -- The only block of its column: it stays.
        local left = list == "left" or not view.leftW
        return PlaceSlot(left and view.x or view.x + view.leftW + D.GUTTER,
            not view.leftW and view.w or left and view.leftW or view.w - view.leftW - D.GUTTER)
    end
    local middle = (D.GAP - LINE) / 2
    PlaceLine(block.x, others[at] and block.y - middle - LINE or block.y + block.h + middle, block.w, LINE)
end

local function RemoveFrom(list, key)
    for i = #list, 1, -1 do if list[i] == key then table.remove(list, i) end end
end

-- Puts key in the plan's list at that place among the showing others; hidden blocks stay where they are.
local function Insert(list, key, others, at)
    local before, after = others[at], others[#others]
    if before then
        for i = 1, #list do if list[i] == before then return table.insert(list, i, key) end end
    elseif after then
        for i = 1, #list do if list[i] == after then return table.insert(list, i + 1, key) end end
    end
    list[#list + 1] = key
end

local function Changed()
    D.SavePlan()
    D.Relayout()
end

local function Drop(list, at, newColumn)
    local key = drag.key
    if list == "bar" then
        plan.bar = at
        return Changed()
    end
    if list == "figures" then
        RemoveFrom(plan.figures, key)
        Insert(plan.figures, key, drag.others, at)
        return Changed()
    end
    local from = "right"
    for i = 1, #plan.left do if plan.left[i] == key then from = "left" end end
    if newColumn and from == list then
        -- The column it's in becomes the other one, and it starts this side's.
        plan.left, plan.right = plan.right, plan.left
        from = from == "left" and "right" or "left"
    end
    -- Another column is another height: it takes a new share there.
    if from ~= list then plan.heights[key] = nil end
    RemoveFrom(plan[from], key)
    if newColumn then wipe(drag.others) end
    Insert(plan[list], key, drag.others, at)
    Changed()
end

local function Follow()
    local x, y = Cursor()
    ghost:SetPoint("CENTER", D.frame, "TOPLEFT", x, -y)
    local list, at, newColumn = Target(x, y)
    newColumn = newColumn or false
    if list == drag.list and at == drag.at and newColumn == drag.newColumn then return end
    drag.list, drag.at, drag.newColumn = list, at, newColumn
    ShowTarget(list, at, newColumn)
end

-- drop: let go of, so the block goes where the line is; otherwise it stays where it was.
local function StopDrag(drop)
    local key = drag.key
    if not key then return end
    ghost:SetScript("OnUpdate", nil)
    ghost:Hide()
    line:Hide()
    slot:Hide()
    covers[key].box:SetRim(P.btnRimLit)
    if drop and drag.list then
        -- Read again: the pointer may have moved since the last frame, and Others holds what the drop needs.
        local list, at, newColumn = Target(Cursor())
        Drop(list, at, newColumn)
    end
    drag.key, drag.list, drag.at, drag.newColumn = nil, nil, nil, nil
end

local function StartDrag(cover)
    StopDrag(false)
    drag.key = cover.key
    cover.box:SetRim(P.accent)
    ghost.label:SetText(BLOCKS[cover.key].name)
    ghost:SetWidth(floor(K.TextWidth(ghost.label)) + 24)
    ghost:Show()
    ghost:SetScript("OnUpdate", Follow)
    Follow()
end

---------------------------------------------------------------------------
-- Covers: over a block while editing, so nothing under them is clicked.
---------------------------------------------------------------------------
local function NewTag(parent)
    local tag = CreateFrame("Frame", nil, parent)
    tag:SetHeight(22)
    tag.box = K.Box(tag, P.overlay, P.btnRim, { radius = 5 })
    tag.label = K.Text(tag, "body", P.bright, "CENTER")
    tag.label:SetPoint("CENTER")
    return tag
end

local function Hide(key)
    plan.hidden[key] = true
    Changed()
end

local function NewCover(key)
    local block = BLOCKS[key]
    local c = CreateFrame("Frame", nil, layer)
    c.key = key
    c:EnableMouse(true)
    c:RegisterForDrag("LeftButton")
    c.box = K.Box(c, K.Faded(P.window, 0.5), P.btnRimLit, { radius = 6 })
    c.hide = K.Button(c, "Hide")
    c.hide:SetHeight(20)
    K.ButtonFont(c.hide, "note")
    c.hide:Fit(40, 16)
    c.hide:SetScript("OnClick", function() Hide(key) end)
    -- Figures stand side by side, the others have a gap around them to reach into.
    local x, y = 3, 3
    if block.kind == "figure" then x, y = -2, 0 end
    c:SetPoint("TOPLEFT", block.frame, "TOPLEFT", -x, y)
    c:SetPoint("BOTTOMRIGHT", block.frame, "BOTTOMRIGHT", x, -y)
    if block.kind == "bar" then c.hide:SetPoint("RIGHT", -7, 0) else c.hide:SetPoint("TOPRIGHT", -7, -7) end
    c.tag = NewTag(c)
    c.tag.label:SetText(block.name)
    c.tag:SetWidth(floor(K.TextWidth(c.tag.label)) + 24)
    -- A figure is narrow: its name keeps clear of the button.
    c.tag:SetPoint("CENTER", block.kind == "figure" and -26 or 0, 0)
    c:SetScript("OnEnter", function(self) self.box:SetRim(P.accent) end)
    c:SetScript("OnLeave", function(self) if drag.key ~= self.key then self.box:SetRim(P.btnRimLit) end end)
    c:SetScript("OnDragStart", StartDrag)
    c:SetScript("OnDragStop", function() StopDrag(true) end)
    covers[key] = c
    return c
end

---------------------------------------------------------------------------
-- The lines that resize: a splitter (as K.Splitter's) between the columns, and one under each block of a column that
-- has another below it. A double click puts the standard size back. They follow the pointer only while held.
---------------------------------------------------------------------------
local DOUBLE_CLICK = 0.35

local function LineStop(l)
    if not l.held then return end
    l.held = false
    l:SetScript("OnUpdate", nil)
    l:Light(l:IsMouseOver())
    if l.moved then D.SavePlan() end
end

local function StepColumns(l)
    local x = Cursor()
    local room = view.w - D.GUTTER
    local w = max(D.COLUMN_LEAST, min(room - D.COLUMN_LEAST, Round(l.startSize + x - l.start)))
    if w == l.size then return end
    l.size, l.moved = w, true
    plan.split = (w + 0.5) / room -- the layout rounds down
    D.Layout()
end

local function StepRow(l)
    local _, y = Cursor()
    local over, under = BLOCKS[l.over], BLOCKS[l.under]
    local both = over.h + under.h
    local h = Round(l.startSize + y - l.start)
    h = max(min(over.least, l.startSize), min(both - min(under.least, l.startUnder), h))
    if h == l.size then return end
    l.size = h
    if not l.moved then
        -- From here on every block of the column goes by its share.
        l.moved = true
        for i = 1, #l.list do plan.heights[l.list[i]] = BLOCKS[l.list[i]].h / l.room end
    end
    plan.heights[l.over], plan.heights[l.under] = h / l.room, (both - h) / l.room
    D.Layout()
end

local function LineDown(l, button)
    if button ~= "LeftButton" then return end
    local now = GetTime()
    if l.clickedAt and now - l.clickedAt < DOUBLE_CLICK then
        l.clickedAt = nil
        if l.list then
            for i = 1, #l.list do plan.heights[l.list[i]] = nil end
        else
            D.StandardSplit()
        end
        D.SavePlan()
        return D.Layout()
    end
    l.clickedAt = now
    local x, y = Cursor()
    l.held, l.moved = true, false
    if l.list then
        l.start, l.startSize, l.startUnder = y, BLOCKS[l.over].h, BLOCKS[l.under].h
        l.room = view.h - D.GAP * (#l.list - 1)
    else
        l.start, l.startSize = x, view.leftW
    end
    l.size = l.startSize
    l:SetScript("OnUpdate", l.list and StepRow or StepColumns)
end

local function NewLine(upright)
    local l = CreateFrame("Frame", nil, layer)
    l:SetFrameLevel(layer:GetFrameLevel() + 8)
    l:EnableMouse(true)
    local rule = W.Line(W.Fill(l, P.line, "ARTWORK"), upright)
    local grip = W.Fill(l, P.header, "OVERLAY")
    grip:SetPoint("CENTER")
    if upright then
        rule:SetPoint("TOP")
        rule:SetPoint("BOTTOM")
        grip:SetSize(4, 36)
    else
        rule:SetPoint("LEFT")
        rule:SetPoint("RIGHT")
        grip:SetSize(36, 4)
    end
    function l:Light(on)
        W.Paint(rule, on and P.accent or P.line)
        W.Paint(grip, on and P.accent or P.header)
    end
    l:SetScript("OnEnter", function(self) self:Light(true) end)
    l:SetScript("OnLeave", function(self) if not self.held then self:Light(false) end end)
    l:SetScript("OnMouseDown", LineDown)
    l:SetScript("OnMouseUp", LineStop)
    l:SetScript("OnHide", LineStop)
    return l
end

local function SyncRowLines(list, used)
    for i = 1, #list - 1 do
        used = used + 1
        local l = rowLines[used]
        if not l then l = NewLine(false); rowLines[used] = l end
        local block = BLOCKS[list[i]]
        l.list, l.over, l.under = list, list[i], list[i + 1]
        l:SetPoint("TOPLEFT", D.frame, "TOPLEFT", block.x, -block.y - block.h)
        l:SetSize(block.w, D.GAP)
        l:Show()
    end
    return used
end

local function SyncLines()
    local two = view.h ~= nil and view.leftW ~= nil
    if two then
        columnLine = columnLine or NewLine(true)
        columnLine:SetPoint("TOPLEFT", D.frame, "TOPLEFT", view.x + view.leftW + D.GUTTER / 2 - 5, -view.y)
        columnLine:SetSize(10, view.h)
        columnLine:Show()
    elseif columnLine then
        columnLine:Hide()
    end
    local used = 0
    if view.h then used = SyncRowLines(view.right, SyncRowLines(view.left, 0)) end
    for i = used + 1, #rowLines do rowLines[i]:Hide() end
end

---------------------------------------------------------------------------
-- The bar over the window's foot: the hidden blocks, a click from being back, then Reset layout and Done.
---------------------------------------------------------------------------
local ORDER = { "gold", "sale", "profit", "prices", "bar", "tiles", "deals", "chart", "sales" }
local CHIP_GAP, CHIP_LEAST = 4, 30

local function ShowBlock(chip)
    W.HideTooltip(chip)
    plan.hidden[chip.key] = nil
    Changed()
end

local function BuildBar()
    bar = CreateFrame("Frame", nil, layer)
    bar:SetAllPoints(S.Window.foot)
    -- Over the foot's scan button and its notes, under the window's corner grip.
    bar:SetFrameLevel(S.Window.foot:GetFrameLevel() + 20)
    bar:EnableMouse(true)
    K.Surface(bar, P.overlay)
    local rule = K.Hairline(bar, false, P.accent)
    rule:SetPoint("TOPLEFT")
    rule:SetPoint("TOPRIGHT")
    bar.done = K.Button(bar, "Done", "primary")
    bar.done:SetHeight(22)
    bar.done:Fit(58)
    bar.done:SetPoint("RIGHT", -22, 0)
    bar.done:SetScript("OnClick", function() E.Stop() end)
    bar.reset = K.Button(bar, "Reset layout")
    bar.reset:SetHeight(22)
    bar.reset:Fit(58, 20)
    bar.reset:SetPoint("RIGHT", bar.done, "LEFT", -6, 0)
    bar.reset.tipText = "Shows every block again, where and as big as it first was."
    bar.reset:SetScript("OnClick", function()
        StopDrag(false)
        D.ResetPlan()
    end)
    bar.label = K.Text(bar, "note", P.text, "LEFT")
    bar.label:SetPoint("LEFT", 14, 0)
    bar.label:SetWordWrap(false)
end

local function SyncBar()
    local used, total = 0, 0
    for i = 1, #ORDER do
        local key = ORDER[i]
        if plan.hidden[key] then
            used = used + 1
            local chip = chips[used]
            if not chip then
                chip = K.Button(bar, "")
                chip:SetHeight(22)
                K.ButtonFont(chip, "note")
                chip.tipText = "Click to put it back."
                chip:SetScript("OnClick", ShowBlock)
                chips[used] = chip
            end
            chip.key, chip.tipTitle = key, BLOCKS[key].name
            chip:SetText(BLOCKS[key].name)
            chip:Fit(CHIP_LEAST, 16)
            total = total + chip:GetWidth()
            chip:Show()
        end
    end
    for i = used + 1, #chips do chips[i]:Hide() end
    bar.label:SetText(used > 0 and "Hidden:" or "Drag a block to move it, or the line between two to resize them.")
    -- With many hidden in a narrow window they're all cut a little narrower; pointing at one says its name.
    local x = 14 + Round(K.TextWidth(bar.label)) + 8
    local room = bar:GetWidth() - 22 - bar.done:GetWidth() - 6 - bar.reset:GetWidth() - 12 - x - CHIP_GAP * (used - 1)
    local scale = total > room and room / total or 1
    for i = 1, used do
        local w = floor(chips[i]:GetWidth() * scale)
        chips[i]:SetWidth(w)
        chips[i]:SetPoint("LEFT", x, 0)
        x = x + w + CHIP_GAP
    end
    bar.reset:SetDisabled(D.IsStandard())
end

---------------------------------------------------------------------------
-- On and off
---------------------------------------------------------------------------
local function Build()
    P = K.Palette()
    layer = CreateFrame("Frame", nil, D.frame)
    layer:SetAllPoints()
    layer:SetFrameLevel(D.frame:GetFrameLevel() + 40)
    layer:Hide()
    ghost = NewTag(layer)
    ghost:SetFrameStrata("TOOLTIP")
    ghost:Hide()
    line = CreateFrame("Frame", nil, layer)
    line:SetFrameLevel(layer:GetFrameLevel() + 12)
    W.Fill(line, P.accent, "OVERLAY"):SetAllPoints()
    line:Hide()
    slot = CreateFrame("Frame", nil, layer)
    slot:SetFrameLevel(layer:GetFrameLevel() + 12)
    K.Box(slot, P.wash, P.accent, { radius = 6 })
    slot:Hide()
    BuildBar()
    -- Hidden with the whole interface too (Alt+Z): a block in hand goes back, and editing goes on once it's shown.
    layer:SetScript("OnHide", function() StopDrag(false) end)
    K.BackLayer(layer, function() E.Stop() end)
end

-- Follows the layout: Desk.lua calls it whenever that changed.
function E.Sync()
    if not E.On() then return end
    for key in pairs(BLOCKS) do
        local cover = covers[key]
        if D.shown[key] then
            if not cover then cover = NewCover(key) end
            cover:Show()
        elseif cover then
            cover:Hide()
        end
    end
    SyncLines()
    SyncBar()
end

function E.Start()
    if E.On() or not (D.frame and D.frame:IsVisible()) then return end
    if not layer then Build() end
    layer:Show()
    E.Sync()
    D.SyncEmpty()
    W.FadeIn(layer, 0.14, 0.2)
end

function E.Stop()
    if not E.On() then return end
    layer:Hide()
    D.SyncEmpty()
end
