-- The Who tab: a /who with quick filters (levels near yours, your zone, your class) and sortable columns. The game
-- sends 50 players at most for a search; "No guild" filters what came back.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local G = ns.GroupFinder
local Win = G.Window
local Who = {}
G.Who = Who

local Read = G.Read
local max, min = math.max, math.min
local K, P
local TOOLBAR = 40
local ROW_H = 26
local WAIT = 6
local MOST = MAX_WHOS_FROM_SERVER or 50

local list
local entries, shown = {}, {}
local total = 0
local waiting, asked = false, false
-- "No guild" filters what came back; the other quick filters are /who words in the box (see Token).
local guildless = false
local chips = {}
local canInvite

-- Sort keys: the level, else a lower-case copy of a field, made the first time a sort needs it.
local SORTS = { name = "name", level = "level", class = "class", race = "race", guild = "guild", zone = "zone" }
local LOWER = { name = "nameLower", class = "classLower", race = "raceLower", guild = "guildLower", zone = "zoneLower" }
local sortField, sortReverse
local function Order(a, b)
    local va, vb = a[sortField], b[sortField]
    if va == vb then return a.name < b.name end
    if sortReverse then return va > vb end
    return va < vb
end

local function Status()
    local text
    if waiting then
        text = "Searching..."
    elseif not asked then
        text = "Type a name, guild, zone, class or levels (50-55), or pick a filter, then press Enter."
    else
        local hidden = #entries - #shown
        text = #shown .. (#shown == 1 and " player" or " players")
        if hidden > 0 then text = text .. " (" .. hidden .. " hidden by No guild)" end
        if total > MOST then
            text = text .. ". " .. total .. " match: the game sends " .. MOST .. " at most, so narrow the search"
        end
    end
    Win.Status(text)
end

local function Show(keepScroll)
    local p = G.db.profile
    wipe(shown)
    for _, e in ipairs(entries) do
        if not (guildless and e.guild ~= "") then shown[#shown + 1] = e end
    end
    local field = SORTS[p.whoSort] or "level"
    sortField, sortReverse = LOWER[field] or field, p.whoReverse
    if sortField ~= field then
        for _, e in ipairs(shown) do
            if not e[sortField] then e[sortField] = e[field]:lower() end
        end
    end
    table.sort(shown, Order)
    local invite = G.CanInvite() and true or false
    if invite ~= canInvite then
        canInvite = invite
        list.gen = list.gen + 1
    end
    if not list.laidOut then list:Layout() end
    list:SetLoading(waiting)
    list:SetEntries(shown, keepScroll)
    list:SetEmpty(asked and "No one matches." or "")
    Status()
end

local function ReadResults()
    wipe(entries)
    local count, all = C_FriendList.GetNumWhoResults()
    total = Read(all) or 0
    for i = 1, Read(count) or 0 do
        local info = Read(C_FriendList.GetWhoInfo(i))
        local name = info and Read(info.fullName)
        if name then
            local class, race = Read(info.classStr) or "", Read(info.raceStr) or ""
            local guild, zone = Read(info.fullGuildName) or "", Read(info.area) or ""
            entries[#entries + 1] = {
                name = name, level = Read(info.level) or 0, classFile = Read(info.filename),
                class = class, race = race, guild = guild, zone = zone,
            }
        end
    end
end

-- A quick filter's /who words: levels near yours, your zone, your class. Nil when the game doesn't know it yet.
local function Token(key)
    if key == "near" then
        local level = UnitLevel("player")
        return max(1, level - 3) .. "-" .. min(level + 3, GetMaxPlayerLevel())
    elseif key == "zone" then
        local zone = GetZoneText()
        return zone and zone ~= "" and ('z-"' .. zone .. '"') or nil
    elseif key == "class" then
        local className = UnitClass("player")
        return className and ('c-"' .. className .. '"') or nil
    end
end

---------------------------------------------------------------------------
-- The search box and the Who button are the game's own (WhoFrameEditBox and its search button, from the game's Group
-- Finder, Blizzard_GroupFinder_VanillaStyle), lent to this tab while it shows. The game blocks /who from addon code,
-- but their scripts are the game's: Enter in the box or a click on the button sends the search as the game's own
-- window does, in combat too. Nothing here writes into them or replaces their scripts (that would make them run as
-- addon code); only their look and place change, and both go back as they were when the tab hides. The quick
-- filters are /who words in the box, so what's sent is what you see.
---------------------------------------------------------------------------
local GAME_ADDON = "Blizzard_GroupFinder_VanillaStyle"
local send, sendEnter, sendLeave -- the Who button's look, under the game's button
local field, hint, clear         -- the box's look, under the game's box
local box, button                -- the game's
local lent, hooked = false, false
local saved

-- The game's box and button, loading its Group Finder if it isn't yet: its Who list's on WoW Forever, the Friends
-- window's on Classic Era (whose Group Finder has no Who list). Nil when the game has neither.
local function GameParts()
    if box then return box end
    if not LFGWhoListFrame and C_AddOns and C_AddOns.LoadAddOn then pcall(C_AddOns.LoadAddOn, GAME_ADDON) end
    local frame = LFGWhoListFrame
    if frame and frame.EditBox and frame.WhoSearch then
        box, button = frame.EditBox, frame.WhoSearch
    elseif WhoFrameEditBox and WhoFrameWhoButton then
        box, button = WhoFrameEditBox, WhoFrameWhoButton
    end
    return box
end

-- Makes a part of the game's look see-through, for this tab's own look under it; GiveBack puts its alpha back.
local function Veil(part)
    if not part then return end
    if saved.alphas[part] == nil then saved.alphas[part] = part:GetAlpha() end
    part:SetAlpha(0)
end

-- The button goes see-through whole and still takes the click. The box can't, or what you type would go too: only what
-- it's drawn on does, its own art and any a skin added (a fill behind the text, a border in a frame of its own).
local function VeilGame()
    Veil(button)
    Veil(box.Left)
    Veil(box.Right)
    Veil(box.Middle)
    Veil(box.searchIcon)
    Veil(box.Instructions)
    for _, region in ipairs({ box:GetRegions() }) do
        if region:IsObjectType("Texture") then
            local layer = region:GetDrawLayer()
            if layer == "BACKGROUND" or layer == "BORDER" then Veil(region) end
        end
    end
    for _, child in ipairs({ box:GetChildren() }) do Veil(child) end
end

local function Remember(frame)
    local s = { parent = frame:GetParent(), strata = frame:GetFrameStrata(), level = frame:GetFrameLevel() }
    s.w, s.h = frame:GetSize()
    for i = 1, frame:GetNumPoints() do s[i] = { frame:GetPoint(i) } end
    return s
end

local function Restore(frame, s)
    frame:SetParent(s.parent)
    frame:ClearAllPoints()
    for i = 1, #s do frame:SetPoint(unpack(s[i])) end
    frame:SetSize(s.w, s.h)
    frame:SetFrameStrata(s.strata)
    frame:SetFrameLevel(s.level)
end

local function PaintRim()
    field.box:SetRim(box and box:HasFocus() and P.accent or field.lit and P.inputRimHover or P.inputRim)
end

-- The quick filter chips follow the box: a chip is on while its words are in it.
local function SyncChips(text)
    for key, chip in pairs(chips) do
        local token = Token(key)
        local on = token ~= nil and text:find(token, 1, true) ~= nil
        if chip.on ~= on then
            chip.on = on
            chip:SetOn(on)
        end
    end
end

local function Sent()
    asked, waiting = true, true
    local token = {}
    Who.token = token
    C_Timer.After(WAIT, function()
        if Who.token == token and waiting then
            waiting = false
            if Who.built and Win.current == "who" then Show(true) end
        end
    end)
    Show()
end

-- Lays the game's box over this tab's field and its button over the Who button. Run again whenever the game's own
-- window shows (a /who result shows it, a frame before this window hides it again), so the box never stays behind
-- in the game's window while this tab has it.
local function Place()
    if box:GetParent() ~= field then box:SetParent(field) end
    box:ClearAllPoints()
    box:SetPoint("TOPLEFT", field, "TOPLEFT", 10, -3)
    box:SetPoint("BOTTOMRIGHT", field, "BOTTOMRIGHT", -26, 3)
    box:SetFrameStrata(field:GetFrameStrata())
    box:SetFrameLevel(field:GetFrameLevel() + 2)
    box:Show()
    if button:GetParent() ~= send then button:SetParent(send) end
    button:ClearAllPoints()
    button:SetAllPoints(send)
    button:SetFrameStrata(send:GetFrameStrata())
    button:SetFrameLevel(send:GetFrameLevel() + 5)
    button:Show()
    -- Each time: a skin can dress them after they're first lent.
    VeilGame()
end

local function PlaceSoon() if lent then Place() end end

-- Hooks on the game's box and button run after the game's own scripts, and only while they're lent here.
local function Hook()
    hooked = true
    -- The game's own Who list, where the box lives.
    local home = box:GetParent()
    home:HookScript("OnShow", function()
        if not lent then return end
        Place()
        C_Timer.After(0, PlaceSoon)
    end)
    -- The game's Who list hiding (the game shows it for a result, and this window hides it a frame later) sends
    -- results back to chat: they keep coming here while this tab has the box.
    home:HookScript("OnHide", function() if lent then C_FriendList.SetWhoToUi(true) end end)
    box:HookScript("OnShow", function() if lent and box:GetParent() ~= field then Place() end end)
    box:HookScript("OnTextChanged", function(self)
        if not lent then return end
        local text = self:GetText() or ""
        G.db.char.whoText = text
        hint:SetShown(text == "")
        clear:SetShown(text ~= "")
        SyncChips(text)
    end)
    box:HookScript("OnEditFocusGained", function() if lent then PaintRim() end end)
    box:HookScript("OnEditFocusLost", function() if lent then PaintRim() end end)
    box:HookScript("OnEnter", function() if lent then field.lit = true; PaintRim() end end)
    box:HookScript("OnLeave", function() if lent then field.lit = false; PaintRim() end end)
    box:HookScript("OnEnterPressed", function() if lent then Sent() end end)
    button:HookScript("OnClick", function() if lent then Sent() end end)
    button:HookScript("OnEnter", function() if lent then sendEnter(send) end end)
    button:HookScript("OnLeave", function() if lent then sendLeave(send) end end)
    button:HookScript("OnMouseDown", function() if lent then send:GetScript("OnMouseDown")(send) end end)
    button:HookScript("OnMouseUp", function() if lent then send:GetScript("OnMouseUp")(send) end end)
end

-- Lays the game's box over this tab's field and its button over the Who button.
local function Lend()
    if lent or not GameParts() then return end
    if not hooked then Hook() end
    lent = true
    -- The box keeps its own font: setting one on it and back (to the font object it gave) crashes the game.
    saved = { box = Remember(box), button = Remember(button), alphas = {},
        insets = { box:GetTextInsets() }, clearMouse = box.clearButton and box.clearButton:IsMouseEnabled() }
    if box.clearButton then box.clearButton:EnableMouse(false) end
    Place()
    box:SetTextInsets(0, 0, 0, 0)
    box:SetText(G.db.char.whoText)
    local text = box:GetText() or ""
    hint:SetShown(text == "")
    clear:SetShown(text ~= "")
    SyncChips(text)
    PaintRim()
end

-- Puts the game's box and button back in its own window, as they were.
local function GiveBack()
    if not lent then return end
    lent = false
    box:ClearFocus()
    Restore(box, saved.box)
    Restore(button, saved.button)
    for part, alpha in pairs(saved.alphas) do part:SetAlpha(alpha) end
    if box.clearButton then box.clearButton:EnableMouse(saved.clearMouse) end
    box:SetTextInsets(unpack(saved.insets))
    saved = nil
end

-- A quick filter chip puts its words in the box, or takes them out.
local function ToggleWords(key)
    if not lent then return end
    local token = Token(key)
    if not token then return end
    local text = box:GetText() or ""
    local s, e = text:find(token, 1, true)
    if s then
        text = text:sub(1, s - 1) .. text:sub(e + 1)
    else
        text = text .. " " .. token
    end
    box:SetText(ns.Trim((text:gsub("%s+", " "))))
end

-- Looks someone up (from the Find tab's menu): their name goes in the box, and Enter sends it.
function Who.Lookup(name)
    Win.Select("who")
    if not lent then return Win.Status("The game's Who search isn't available.") end
    box:SetText('n-"' .. name .. '"')
    box:SetFocus()
    Win.Status("Press Enter to look up " .. name .. ".")
end

---------------------------------------------------------------------------
-- Rows.
---------------------------------------------------------------------------
local function Tint(row) list:PaintTint(row) end

local function BuildRow(row)
    row.name = K.Text(row, "GameFontNormal")
    row.name:SetWordWrap(false)
    row.level = K.Text(row, "GameFontHighlight", P.text, "CENTER")
    row.class = K.Text(row, "GameFontHighlight")
    row.class:SetWordWrap(false)
    row.race = K.Text(row, "GameFontHighlight", P.body)
    row.race:SetWordWrap(false)
    row.guild = K.Text(row, "GameFontHighlight", P.body)
    row.guild:SetWordWrap(false)
    row.zone = K.Text(row, "GameFontHighlight", P.body)
    row.zone:SetWordWrap(false)
    G.RowActions(row, Tint, function() if row.entry then G.Whisper(row.entry.name) end end, function()
        if not row.entry then return end
        G.Invite(row.entry.name)
        Win.Status("Invited " .. row.entry.name)
    end)
end

local function PlaceRow(row, l)
    local x, w = l.colX, l.colW
    local function at(region, key, pad)
        region:ClearAllPoints()
        region:SetPoint("LEFT", row, "LEFT", x[key] + (pad or 6), 0)
        region:SetWidth(max(10, w[key] - 12))
    end
    at(row.name, "name", 8)
    at(row.level, "level", 0)
    row.level:SetWidth(w.level)
    at(row.class, "class")
    at(row.race, "race")
    at(row.guild, "guild")
    at(row.zone, "zone")
    row.invite:ClearAllPoints()
    row.invite:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    row.whisper:ClearAllPoints()
    row.whisper:SetPoint("RIGHT", row, "RIGHT", -(8 + row.invite:GetWidth() + 4), 0)
end

local function Paint(row, e)
    row.name:SetText(G.ClassCode(e.classFile) .. e.name .. "|r")
    row.level:SetText(e.level > 0 and tostring(e.level) or "")
    row.class:SetText(G.ClassCode(e.classFile) .. e.class .. "|r")
    row.race:SetText(e.race)
    row.guild:SetText(e.guild ~= "" and ("<" .. e.guild .. ">") or "")
    row.zone:SetText(e.zone)
end

-- The row's buttons, while the pointer is on it.
local function Actions(row)
    local on = row.over and row.entry ~= nil or false
    local invite = on and canInvite or false
    if row.whisperShown ~= on then
        row.whisperShown = on
        row.whisper:SetShown(on)
    end
    if row.inviteShown ~= invite then
        row.inviteShown = invite
        row.invite:SetShown(invite)
    end
end

local function QuickChip(key, text, tip)
    local chip = Win.Chip(Who.toolbar, text, function(self)
        if key == "guildless" then
            guildless = not guildless
            self:SetOn(guildless)
            Show()
        else
            ToggleWords(key)
        end
    end, true)
    chip.tipTitle = tip
    if key ~= "guildless" then
        chip.on = false
        chips[key] = chip
    end
    return chip
end

---------------------------------------------------------------------------
-- The tab.
---------------------------------------------------------------------------
local columnsOf -- the profile's column widths the list was last laid out by
local function ShowSort()
    local p = G.db.profile
    list:SetSort(p.whoSort, p.whoReverse)
end

function Who.Build(page)
    K, P = Win.K, Win.P
    local toolbar = G.Toolbar(page, TOOLBAR)
    Who.toolbar = toolbar

    send = K.Button(toolbar, "Who", "primary")
    send:Fit(70)
    send:SetPoint("RIGHT", -12, 0)
    send.tipText = "Searches with what's in the box. Enter in the box does too."
    -- The game's own button lies over this one (Lend); this is only reached without it.
    send:SetScript("OnClick", function() Win.Status("The game's Who search isn't available.") end)
    sendEnter, sendLeave = send:GetScript("OnEnter"), send:GetScript("OnLeave")

    local guildless = QuickChip("guildless", "No guild")
    guildless:SetPoint("RIGHT", send, "LEFT", -12, 0)
    local class = QuickChip("class", "My class")
    class:SetPoint("RIGHT", guildless, "LEFT", -6, 0)
    local zone = QuickChip("zone", "My zone")
    zone:SetPoint("RIGHT", class, "LEFT", -6, 0)
    local near = QuickChip("near", "Near my level", "Your level, 3 below to 3 above")
    near:SetPoint("RIGHT", zone, "LEFT", -6, 0)

    -- The field the game's box is laid over: the same look as every input in the window (K.Input).
    field = CreateFrame("Frame", nil, toolbar)
    field:SetHeight(K.CONTROL_H)
    field:SetPoint("LEFT", 12, 0)
    field:SetPoint("RIGHT", near, "LEFT", -12, 0)
    field.box = K.Box(field, P.well, P.inputRim, { radius = 5 })
    hint = K.Text(field, "note", P.muted)
    hint:SetPoint("LEFT", 10, 0)
    hint:SetText("Name, guild, zone, class or levels (50-55), then Enter")
    clear = K.Close(field)
    clear:SetPoint("RIGHT", -4, 0)
    clear:Hide()
    clear:SetScript("OnClick", function()
        if not lent then return end
        box:SetText("")
        box:SetFocus()
    end)
    field:EnableMouse(true)
    field:SetScript("OnEnter", function() field.lit = true; PaintRim() end)
    field:SetScript("OnLeave", function() field.lit = false; PaintRim() end)
    field:SetScript("OnMouseDown", function() if lent then box:SetFocus() end end)

    list = Win.List(page, {
        id = "who",
        key = function(e) return e.name end,
        rowHeight = ROW_H,
        columns = {
            { key = "name", title = "Name", fill = 1.1 },
            { key = "level", title = "Level", width = 56, justify = "CENTER" },
            { key = "class", title = "Class", width = 100 },
            { key = "race", title = "Race", width = 100 },
            { key = "guild", title = "Guild", fill = 1 },
            { key = "zone", title = "Zone", fill = 1.1 },
            { key = "actions", width = 72, noSort = true },
        },
        build = BuildRow,
        place = PlaceRow,
        paint = Paint,
        onClick = function(e, button)
            if button == "RightButton" then G.PlayerMenu(e.name) end
        end,
        actions = Actions,
        onDoubleClick = function(e) G.Whisper(e.name) end,
        onSort = function(key, reverse)
            local p = G.db.profile
            p.whoSort, p.whoReverse = key, reverse
            Show()
        end,
    })
    list:SetPoint("TOPLEFT", page, "TOPLEFT", 8, -(TOOLBAR + 6))
    list:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -6, 4)
    ShowSort()
end

function Who.Apply()
    -- Another profile has a sort and column widths of its own. Out of sight, the rest waits until the tab shows.
    ShowSort()
    if Win.current ~= "who" or not Win.IsOpen() then return end
    local columns = G.db.profile.columns
    if columnsOf ~= columns then
        columnsOf = columns
        list:Layout()
    end
    Show(true)
end

function Who.Shown()
    C_FriendList.SetWhoToUi(true)
    Lend()
    -- Whatever the last /who found, even one typed in chat.
    ReadResults()
    if #entries > 0 then asked = true end
    Show()
end

function Who.Hidden()
    C_FriendList.SetWhoToUi(false)
    GiveBack()
end

function Who.OnEvent(event)
    if event == "WHO_LIST_UPDATE" then
        waiting, asked = false, true
        -- The game shows its own window for a result: the box comes back here if anything took it away.
        if lent then Place() elseif Win.current == "who" and Win.IsOpen() then Lend() end
        -- Read when the tab shows.
        if Win.current ~= "who" then return end
        ReadResults()
        Show()
    elseif event == "GROUP_ROSTER_UPDATE" then
        -- Joining a group as a member, or filling the last seat, takes the Invite buttons away. Only then: a raid's
        -- roster changes constantly, and redrawing the list would throw it back to the top every time.
        if Win.current == "who" and #shown > 0 and (G.CanInvite() and true or false) ~= canInvite then Show(true) end
    end
end
