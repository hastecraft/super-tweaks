-- The command palette: type to jump to a tab, run an action (> Post Scan, > Cancel Scan, > Full Scan, > Deal Radar),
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
    return { kind = "tab", badge = "TAB", title = title, sub = sub, tags = tags,
        run = function() S.Window.Select(tab) end }
end

-- Built on first open and kept: each match takes its score on the command itself.
local commands, upgradesTab
local function Commands()
    if commands then return commands end
    upgradesTab = Tab("Upgrades · Gear Upgrades for Your Budget", "Quick scan for cheap gear upgrades & Buy Next",
        "upgrades gear armor weapons budget", "upgrades")
    commands = {
        { kind = "action", badge = "CMD", title = "Post Scan (Sell Your Bags)", sub = "Price your bags and post them one by one",
          tags = "post scan sell batch bags tsm", run = function()
              S.Window.Select("selling")
              S.Selling.OpenPostScan(true)
          end },
        { kind = "action", badge = "CMD", title = "Cancel Scan (Find Undercuts)", sub = "Check your auctions against your rules",
          tags = "cancel scan undercut repost auctions", run = function()
              S.Window.Select("auctions")
              S.Auctions.StartScan()
          end },
        { kind = "action", badge = "CMD", title = "Full Market Scan", sub = "Update this realm's prices",
          tags = "scan market prices replicate full", run = function() S.Scan.Start() end },
        { kind = "action", badge = "CMD", title = "Deal Radar (Sniper)", sub = "Watch for items under your target price",
          tags = "sniper radar deals snipe buy", run = function()
              S.Window.Select("shopping")
              S.Shopping.OpenSniper()
          end },
        Tab("Desk · Overview", "Your gold, auctions, mail, bags and watched items",
            "desk home overview brief dashboard", "desk"),
        Tab("Buy · Shopping", "Search, lists, deals and every listing of an item", "buy shopping search lists",
            "shopping"),
        Tab("Sell · Post Scan & Single Item", "Post your bags in a batch, or price one item",
            "sell selling post bags", "selling"),
        upgradesTab,
        Tab("Auctions · Active & Bids", "Your auctions, cancelling and bids", "auctions active undercut bids",
            "auctions"),
        Tab("Craft · Recipes, Queue & Disenchant", "Crafts that make gold, and their materials",
            "craft crafting recipes queue disenchant", "crafting"),
        Tab("Ledger · Sales & Flips", "What you sold and bought, flip profit, and how close prices came",
            "ledger history flips accounting gold profit", "history"),
        Tab("Market · Prices & Watchlist", "Scans, every saved price, and your watchlist",
            "market prices scan explorer watchlist", "prices"),
        { kind = "action", badge = "CMD", title = "Toggle Compact Table Rows", sub = "Smaller rows in every table",
          tags = "compact density rows layout", run = function()
              S.db.profile.compact = not S.db.profile.compact
              S:Apply()
              K.Toast(S.db.profile.compact and "Compact rows on" or "Compact rows off")
          end },
        { kind = "action", badge = "CMD", title = "Super Auction House Settings", sub = "Presets, keys, tooltips and rules",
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

local function BuildMatches(raw)
    wipe(matches)
    local q = lower(ns.Trim(raw or ""))
    local actionsOnly = q:sub(1, 1) == ">"
    if actionsOnly then q = ns.Trim(q:sub(2)) end

    -- 1. Actions & tabs
    local upgradesOn = S.db.profile.upgrades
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
                        kind = "list", badge = "LIST",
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
                    kind = "group", badge = "GROUP",
                    title = "Rules: " .. group.name, sub = "Edit posting and buying rules",
                    score = sc - 5,
                    run = function() S.Rules.EditGroup(group) end,
                }
            end
        end

        -- 4. Known items from price database (when query >= 2 chars)
        if #q >= 2 then
            local keys = S.Prices.FindNames(q, 8)
            for i = 1, #keys do
                local key = keys[i]
                local name, quality = S.Prices.NameOf(key)
                if name then
                    local m = S.Prices.Metrics(key)
                    local price = S.Prices.Get(key)
                    local right = price and K.ShortMoney(price) or ""
                    if m and m.valid and m.fmv and price then
                        local diff = (price - m.fmv) / m.fmv
                        local c = diff <= -0.05 and K.GAIN or diff >= 0.05 and K.LOSS or P.muted
                        right = right .. "  " .. K.ColorCode(c) .. K.Percent(diff) .. "|r"
                    end
                    matches[#matches + 1] = {
                        kind = "item", badge = "ITEM",
                        icon = S.Prices.IconOf(key),
                        title = K.QualityCode(quality) .. name .. "|r",
                        sub = m and m.valid and ("Usual " .. K.ShortMoney(m.fmv) .. " · " .. (m.kept or 0) .. " prices")
                            or "Saved price",
                        right = right,
                        score = 45 - i,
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
        end
    end

    table.sort(matches, function(a, b)
        if a.score ~= b.score then return a.score > b.score end
        return (a.title or "") < (b.title or "")
    end)
    for i = #matches, MAX_ROWS + 1, -1 do matches[i] = nil end
    cursor = #matches > 0 and min(max(1, cursor), #matches) or 1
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

local function Render()
    local n = #matches
    for i = 1, MAX_ROWS do
        local row = rows[i]
        local item = matches[i]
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
        onChange = function(text)
            cursor = 1
            BuildMatches(text)
            Render()
        end,
        onEnter = function() Execute(cursor) end,
        onArrow = function(key)
            if #matches == 0 then return end
            if key == "DOWN" then
                cursor = cursor % #matches + 1
                Render()
            elseif key == "UP" then
                cursor = (cursor - 2) % #matches + 1
                Render()
            end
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
        row.badge:SetWidth(44)
        row.badge:SetPoint("LEFT", 12, 0)

        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(20, 20)
        row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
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
    hintText:SetText("Enter to open  ·  Shift+Enter for History  ·  Up/Down navigate  ·  Esc close")

    overlay:Hide()
    K.BackLayer(overlay, Pal.Close)
end

function Pal.Open(prefill)
    if not S.Window.frame then return end
    if not overlay then Build() end
    cursor = 1
    input:SetText(prefill or "")
    BuildMatches(prefill or "")
    Render()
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
