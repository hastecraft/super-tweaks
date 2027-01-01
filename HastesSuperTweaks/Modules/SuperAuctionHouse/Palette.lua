-- The command palette: type to jump to a tab, run an action (> Post Scan, > Cancel Scan, > Full Scan, > Sniper),
-- search a shopping list, edit a selling group's rules, or open any item with a saved price.
-- Built on first open; nothing runs while it is closed. Escape closes it.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local S = ns.SuperAuctionHouse
local Pal = {}
S.Palette = Pal

local W = ns.Widgets
local K = S.Kit
local P

local min, max = math.min, math.max
local lower, find = string.lower, string.find

local MAX_ROWS = 10
local ROW_H = 36
local WIDTH = 560

local overlay, card, input, listFrame, hintText
local rows = {}
local matches = {}
local cursor = 1

---------------------------------------------------------------------------
-- Built-in commands & tabs
---------------------------------------------------------------------------
local function Tab(title, sub, tags, tab)
    return { kind = "tab", badge = "Tab", title = title, sub = sub, tags = tags,
        run = function() S.Window.Select(tab) end }
end

-- Built on first open and kept: each match takes its score on the command itself.
local commands, upgradesTab
local function Commands()
    if commands then return commands end
    upgradesTab = Tab("Upgrades", "Cheap gear upgrades within your budget",
        "upgrades gear armor weapons budget", "upgrades")
    commands = {
        { kind = "action", badge = "Command", title = "Post Scan", sub = "Price your bags and post them one by one",
          tags = "post scan sell batch bags tsm", run = function()
              S.Window.Select("selling")
              S.Selling.OpenPostScan(true)
          end },
        { kind = "action", badge = "Command", title = "Cancel Scan", sub = "Check your auctions for undercuts",
          tags = "cancel scan undercut repost auctions", run = function()
              S.Window.Select("auctions")
              S.Auctions.StartScan()
          end },
        { kind = "action", badge = "Command", title = "Market Scan", sub = "Update this realm's prices",
          tags = "scan market prices replicate full", run = function() S.Scan.Start() end },
        { kind = "action", badge = "Command", title = "Quick scan",
          sub = "Scan only your lists, bags, auctions and watched items",
          tags = "quick scan prices lists bags auctions watchlist", run = function() S.Scan.Quick("all") end },
        { kind = "action", badge = "Command", title = "Export prices (CSV)",
          sub = "Copy this realm's saved prices as text",
          tags = "export csv market prices database", run = function() S.Scan.Export() end },
        { kind = "action", badge = "Command", title = "Sniper", sub = "Watch for items at or under your price",
          tags = "sniper radar deals snipe buy", run = function()
              S.Window.Select("shopping")
              S.Shopping.OpenSniper()
          end },
        Tab("Desk", "Your gold, auctions, mail, bags and watched items",
            "desk home overview brief dashboard", "desk"),
        { kind = "action", badge = "Command", title = "Edit Desk", sub = "Move, resize or hide the Desk's blocks",
          tags = "edit desk layout customize move hide resize", run = function()
              S.Window.Select("desk")
              S.DeskEdit.Start()
          end },
        Tab("Buy", "Search, lists, deals and every listing of an item", "buy shopping search lists",
            "shopping"),
        Tab("Sell", "Post all your bags, or price one item",
            "sell selling post bags", "selling"),
        upgradesTab,
        Tab("Auctions", "Your auctions, cancelling and bids", "auctions active undercut bids",
            "auctions"),
        Tab("Craft", "Crafts that make gold, and their materials",
            "craft crafting recipes queue disenchant", "crafting"),
        Tab("Ledger", "What you sold, bought and flipped, and the profit",
            "ledger history flips accounting gold profit", "history"),
        { kind = "action", badge = "Command", title = "Super Auction House settings", sub = "Presets, keys, tooltips and rules",
          tags = "settings options config preferences", run = function() ns.HST:OpenSettings("SuperAuctionHouse") end },
    }
    return commands
end

local function ScoreMatch(q, text, tags)
    if q == "" then return 1 end
    local l = lower(text or "")
    local at = find(l, q, 1, true)
    if at == 1 then return 100 end
    if at then return 60 - min(at, 40) end
    if tags then
        local tAt = find(tags, q, 1, true)
        if tAt then return 30 end
    end
    return nil
end

local ITEM_SCORE = 45
local function BuildMatches(raw)
    wipe(matches)
    local q = lower(ns.Trim(raw or ""))
    local actionsOnly = q:sub(1, 1) == ">"
    if actionsOnly then q = ns.Trim(q:sub(2)) end

    -- 1. Actions & tabs
    local upgradesOn = S.Upgrades.Shown()
    for _, cmd in ipairs(Commands()) do
        local sc = (upgradesOn or cmd ~= upgradesTab) and ScoreMatch(q, cmd.title, cmd.tags)
        if sc then
            cmd.score = sc + (actionsOnly and 50 or 0)
            matches[#matches + 1] = cmd
        end
    end

    if not actionsOnly then
        -- 2. Shopping lists
        for _, list in ipairs(S.Lists.All()) do
            if not list.temporary then
                local sc = ScoreMatch(q, list.name, "list")
                if sc and (q ~= "" or #matches < 6) then
                    matches[#matches + 1] = {
                        kind = "list", badge = "List",
                        title = list.name, sub = #list.terms .. " search terms",
                        score = sc,
                        run = function()
                            S.Window.Select("shopping")
                            S.Shopping.SearchList(list)
                        end,
                    }
                end
            end
        end

        -- 3. Selling groups
        for _, group in ipairs(S.db.global.groups or {}) do
            local sc = ScoreMatch(q, group.name, "group rules")
            if sc and q ~= "" then
                matches[#matches + 1] = {
                    kind = "group", badge = "Group",
                    title = "Rules: " .. group.name, sub = "Edit posting and buying rules",
                    score = sc - 5,
                    run = function() S.Rules.EditGroup(group) end,
                }
            end
        end

        if #q >= 2 then return q end
    end
end

local function AddItems(q)
    local keys = S.Prices.FindNames(q, 8)
    for i = 1, #keys do
        local key = keys[i]
        local name, quality = S.Prices.NameOf(key)
        if name then
            local m = S.Prices.Metrics(key)
            local price = S.Prices.Get(key)
            local right = price and K.Money(price) or ""
            if m and m.valid and m.fmv and price then
                local diff = (price - m.fmv) / m.fmv
                local c = diff <= -0.05 and K.GAIN or diff >= 0.05 and K.LOSS or P.muted
                right = right .. "  " .. K.ColorCode(c) .. K.Percent(diff) .. "|r"
            end
            matches[#matches + 1] = {
                kind = "item", badge = "Item",
                icon = S.Prices.IconOf(key),
                title = K.QualityCode(quality) .. name .. "|r",
                right = right,
                score = ITEM_SCORE - i,
                run = function(shift)
                    if not shift and S.Window.IsLive() then
                        S.Window.Select("shopping")
                        S.Shopping.SearchExact(name)
                    else
                        S.ItemPage.Open({ key = key, name = name, quality = quality })
                    end
                end,
            }
        end
    end
    return #keys > 0
end

local function ByScore(a, b)
    if a.score ~= b.score then return a.score > b.score end
    return (a.title or "") < (b.title or "")
end

local function SortMatches()
    table.sort(matches, ByScore)
    for i = #matches, MAX_ROWS + 1, -1 do matches[i] = nil end
end

-- The parts of a row that follow the cursor and the mouse.
local function PaintState(i)
    local row = rows[i]
    if not (row and matches[i]) then return end
    local sel = i == cursor
    W.Paint(row.tint, sel and P.accentWash or P.rowHover)
    row.tint:SetShown(sel or row.over)
    row.bar:SetShown(sel)
    W.Paint(row.title, sel and P.bright or P.text)
end

local function Render(n)
    for i = 1, MAX_ROWS do
        local row = rows[i]
        local item = i <= n and matches[i]
        if item then
            PaintState(i)
            row.badge:SetText(item.badge or "")
            W.Paint(row.badge, item.kind == "action" and P.accent or item.kind == "item" and K.GAIN or P.muted)
            if item.icon then
                row.icon:SetTexture(item.icon)
                row.icon:Show()
                row.title:SetPoint("LEFT", row.icon, "RIGHT", 10, 0)
            else
                row.icon:Hide()
                row.title:SetPoint("LEFT", row.badge, "RIGHT", 10, 0)
            end
            row.title:SetText(item.title or "")
            row.right:SetText(item.right or item.sub or "")
            W.Paint(row.right, item.right and P.bright or P.muted)
            row:Show()
        else
            row:Hide()
        end
    end
    local height = 64 + max(1, n) * ROW_H + 32
    W.UnrollHeight(card, height)
end

local visible
local function Matches(text, typing)
    cursor = 1
    local pending = BuildMatches(text)
    if pending and not typing then AddItems(pending); pending = nil end
    SortMatches()
    visible = #matches
    -- Only show rows that no arriving item can displace beneath the pointer or keyboard cursor.
    if pending then
        while visible > 0 and matches[visible].score < ITEM_SCORE do visible = visible - 1 end
        if visible == MAX_ROWS then pending = nil end
    end
    Render(visible)
    return pending
end

local function Complete(query)
    if AddItems(query) then SortMatches() elseif visible == #matches then return end
    Render(#matches)
end

local function Execute(index)
    local item = matches[index or cursor]
    Pal.Close()
    if item and item.run then item.run(IsShiftKeyDown()) end
end

local function Build()
    P = K.Palette()
    overlay = CreateFrame("Frame", nil, S.Window.frame)
    overlay:SetAllPoints()
    overlay:SetFrameLevel(S.Window.frame:GetFrameLevel() + 95)
    overlay:EnableMouse(true)
    -- The auction house dims well behind it (the window at 82%), so the palette reads as the one thing in front.
    W.Fill(overlay, P.shade, "BACKGROUND"):SetAllPoints()
    overlay:SetScript("OnMouseDown", function() Pal.Close() end)

    -- In the window's own surface and rim, as the auction house's dialogs are, not the lighter pane.
    card = CreateFrame("Frame", nil, overlay)
    card:SetWidth(WIDTH)
    card:SetPoint("TOP", overlay, "TOP", 0, -84)
    card:EnableMouse(true)
    K.Box(card, P.window, P.line, { radius = 8 })

    input = K.Input(card, {
        placeholder = "Search items, tabs, lists, or type > for commands",
        clear = true, height = 34,
        onChange = function(text) return Matches(text, true) end,
        onPause = Complete, completeOnEnter = true,
        onEnter = function() Execute(cursor) end,
        onArrow = function(key)
            if #matches == 0 then return end
            local old = cursor
            if key == "DOWN" then cursor = cursor % #matches + 1
            elseif key == "UP" then cursor = (cursor - 2) % #matches + 1 end
            if old ~= cursor then PaintState(old); PaintState(cursor) end
        end,
    })
    input:SetPoint("TOPLEFT", 16, -14)
    input:SetPoint("TOPRIGHT", -16, -14)
    input.edit:SetScript("OnEscapePressed", function() Pal.Close() end)

    local sep = K.Hairline(card, nil, P.border)
    sep:SetPoint("TOPLEFT", 1, -56)
    sep:SetPoint("TOPRIGHT", -1, -56)

    listFrame = CreateFrame("Frame", nil, card)
    listFrame:SetPoint("TOPLEFT", 0, -60)
    listFrame:SetPoint("TOPRIGHT", 0, -60)
    listFrame:SetHeight(MAX_ROWS * ROW_H)

    for i = 1, MAX_ROWS do
        local row = CreateFrame("Button", nil, listFrame)
        row:SetHeight(ROW_H)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
        row:SetPoint("TOPRIGHT", 0, -(i - 1) * ROW_H)
        row.tint = W.Fill(row, P.rowHover, "BACKGROUND")
        row.tint:SetAllPoints()
        row.tint:Hide()
        row.bar = W.Fill(row, P.accent, "OVERLAY")
        row.bar:SetPoint("TOPLEFT")
        row.bar:SetPoint("BOTTOMLEFT")
        row.bar:SetWidth(2)
        row.bar:Hide()

        row.badge = K.Text(row, "micro", P.muted, "CENTER")
        row.badge:SetWidth(60)
        row.badge:SetPoint("LEFT", 12, 0)

        row.icon = K.Icon(row, 22)
        row.icon:SetPoint("LEFT", row.badge, "RIGHT", 8, 0)
        row.icon:Hide()

        row.right = K.Text(row, "note", P.muted, "RIGHT")
        row.right:SetPoint("RIGHT", -16, 0)

        row.title = K.Text(row, "body", P.text)
        row.title:SetPoint("LEFT", row.badge, "RIGHT", 10, 0)
        row.title:SetPoint("RIGHT", row.right, "LEFT", -12, 0)
        row.title:SetWordWrap(false)

        -- Only the row left and the row entered change.
        row:SetScript("OnEnter", function(self)
            self.over = true
            local old = cursor
            cursor = i
            if old ~= i then PaintState(old) end
            PaintState(i)
        end)
        row:SetScript("OnLeave", function(self)
            self.over = false
            PaintState(i)
        end)
        row:SetScript("OnClick", function() Execute(i) end)
        rows[i] = row
    end

    local footSep = K.Hairline(card, nil, P.border)
    footSep:SetPoint("BOTTOMLEFT", 1, 28)
    footSep:SetPoint("BOTTOMRIGHT", -1, 28)
    hintText = K.Text(card, "note", P.muted)
    hintText:SetPoint("BOTTOMLEFT", 16, 8)
    hintText:SetText("Enter to open, Shift+Enter for an item's price history, Esc to close")

    overlay:Hide()
    K.BackLayer(overlay, Pal.Close)
end

function Pal.Open(prefill)
    if not S.Window.frame then return end
    if not overlay then Build() end
    input:SetText(prefill or "")
    Matches(prefill or "")
    overlay:Show()
    W.Unroll(card, card:GetHeight(), 0.16)
    input:Focus()
end

function Pal.Close()
    if overlay and overlay:IsShown() then
        overlay:Hide()
    end
end

function Pal.Toggle()
    if overlay and overlay:IsShown() then Pal.Close() else Pal.Open() end
end
