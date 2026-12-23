-- The Find tab: the groups and players listed for a category's activities. A search asks the game for them (it has to
-- run inside a click or a key press); filters and sorting work on what came back, without searching again. Each row
-- shows the leader, the activities, every member's class and role, their levels, and how long it's been listed.
-- SPDX-License-Identifier: MPL-2.0
local ADDON, ns = ...
local G = ns.GroupFinder
local W = ns.Widgets
local Win = G.Window
local F = {}
G.Find = F

local Read = G.Read
local IsSecret = ns.IsSecret
local floor, max, min = math.floor, math.max, math.min
local K, P
local RAIL = 240
local TOOLBAR = 40
local ROW_H = 40
local SEARCH_TIMEOUT = 10

local list, rail, toolbar
local entries, shown = {}, {}
local byID = {}
-- Listings seen at each category's last search (by party), for marking new ones; the search's category.
local seenBy, lastSeen, seenNow = {}, nil, {}
local searchCategory
local searching, searchedAt, failed = false, nil, false
-- A search that timed out: its results may still come, and are this tab's.
local late = false
local hiddenBySecret = 0
local redrawQueued = false
-- Results the game updated, read again on the next redraw; results that weren't ready to read yet.
local dirty, unready = {}, {}
local filterText = ""
-- The entries are sorted again only when they or the sort changed (filtering keeps their order).
local needSort = true
-- What every row's look depends on beyond its entry: whether you can invite, and whether new listings are marked.
local canInvite, marking
-- Your group and roles as the last redraw saw them, so a burst of roster events that changes neither costs nothing.
local seenGroup, seenRoles = nil, ""

---------------------------------------------------------------------------
-- Parts every tab uses (this file loads before My Listing and Who).
---------------------------------------------------------------------------
-- A tab's toolbar along its top, `height` tall, with a rule under it.
function G.Toolbar(page, height)
    local bar = CreateFrame("Frame", nil, page)
    bar:SetPoint("TOPLEFT")
    bar:SetPoint("TOPRIGHT")
    bar:SetHeight(height)
    local rule = W.Fill(bar, Win.P.divider, "ARTWORK")
    rule:SetPoint("BOTTOMLEFT")
    rule:SetPoint("BOTTOMRIGHT")
    W.Line(rule)
    return bar
end

-- A row's buttons keep it lit while pointed at: tint(row) repaints it.
local function ActionEnter(b)
    local row = b.hstRow
    row.over = true
    b.hstTint(row)
end
local function ActionLeave(b)
    local row = b.hstRow
    if not row:IsMouseOver() then
        row.over = false
        b.hstTint(row)
    end
end
local function RowAction(row, art, tint, onClick)
    local b = Win.RowButton(row, art, art)
    b.hstRow, b.hstTint = row, tint
    b:SetScript("OnClick", onClick)
    b:HookScript("OnEnter", ActionEnter)
    b:HookScript("OnLeave", ActionLeave)
    return b
end

-- A row's Whisper and Invite buttons (row.whisper, row.invite).
function G.RowActions(row, tint, onWhisper, onInvite)
    row.whisper = RowAction(row, "Whisper", tint, onWhisper)
    row.invite = RowAction(row, "Invite", tint, onInvite)
end

-- A class chip's color while on, one table per class.
local chipColors = {}
local function ChipColor(class)
    local color = chipColors[class]
    if not color then
        color = { G.ClassColor(class) }
        chipColors[class] = color
    end
    return color
end

---------------------------------------------------------------------------
-- Reading results.
---------------------------------------------------------------------------
-- How many players each activity takes, by its ID: the game is asked once, as that never changes.
local activityPlayers = {}
local function MaxPlayers(activityIDs)
    local most = 0
    for _, id in ipairs(activityIDs) do
        local players = activityPlayers[id]
        if not players then
            local info = C_LFGList.GetActivityInfoTable(id)
            players = info and info.maxNumPlayers or 0
            if info then activityPlayers[id] = players end
        end
        if players > most then most = players end
    end
    return most
end

local function ActivityText(activityIDs)
    if #activityIDs == 1 then return G.ActivityName(activityIDs[1]) end
    local names = {}
    for i = 1, min(#activityIDs, 3) do names[i] = G.ActivityName(activityIDs[i]) end
    local text = table.concat(names, ", ")
    if #activityIDs > 3 then text = text .. " +" .. (#activityIDs - 3) end
    return text
end

-- A result as a row's entry; or nil and true when the game hides it, nil alone when it isn't ready to read yet.
local function ReadResult(id, entry)
    local info = C_LFGList.GetSearchResultInfo(id)
    if IsSecret(info) then return nil, true end
    if not info then return nil end
    -- The leader's name can come later (the game's own window lists the group without it).
    local leader = info.leaderName
    if IsSecret(leader) then return nil, true end
    local count = info.numMembers
    if IsSecret(count) then return nil, true end
    if not count then return nil end
    -- Activity IDs are table keys here: a listing whose IDs are hidden is left out.
    local ids = info.activityIDs
    if IsSecret(ids) then return nil, true end
    if ids == nil then return nil end
    for i = 1, #ids do if IsSecret(ids[i]) then return nil, true end end
    entry = entry or {}
    entry.id = id
    entry.guid = Read(info.partyGUID) or ("id" .. id)
    entry.solo = count <= 1
    entry.count = count
    entry.activityIDs = ids
    entry.activity = ActivityText(entry.activityIDs)
    entry.activityLower = entry.activity:lower()
    entry.max = max(MaxPlayers(entry.activityIDs), count)
    entry.playstyle = Read(info.generalPlaystyle) or 0
    local comment = Read(info.comment) or ""
    if comment ~= "" and Read(info.censored) then comment = "" end
    -- A note of only spaces or line breaks is none; on a row it's one line.
    if comment ~= "" then comment = ns.Trim(comment) end
    if entry.comment ~= comment then
        entry.comment = comment
        entry.commentLine = comment ~= "" and ("|cffd8d8d8" .. comment:gsub("%s*[\r\n]+%s*", " ") .. "|r") or nil
    end
    entry.voice = Read(info.voiceMode) or 0
    entry.newPlayers = Read(info.newPlayerFriendly) and true or false
    entry.guild = Read(info.numGuildMates) or 0
    entry.friends = (Read(info.numCharFriends) or 0) + (Read(info.numBNetFriends) or 0)
    entry.delisted = Read(info.isDelisted) and true or false
    entry.self = Read(info.hasSelf) and true or false
    local age = Read(info.age)
    entry.age = type(age) == "number" and age or nil
    -- Members, the leader first.
    local members = entry.members or {}
    entry.members = members
    local low, high, levels = nil, nil, 0
    local leaderClass, zone
    for i = 1, count do
        local m = members[i] or {}
        members[i] = m
        local p = C_LFGList.GetSearchResultPlayerInfo(id, i)
        if IsSecret(p) then p = nil end
        m.name = p and Read(p.name) or nil
        m.class = p and Read(p.classFilename) or nil
        m.level = p and Read(p.level) or nil
        m.role = p and Read(p.assignedRole) or nil
        m.zone = p and Read(p.areaName) or nil
        m.leader = p and Read(p.isLeader) and true or false
        local roles = p and p.lfgRoles
        if IsSecret(roles) then roles = nil end
        m.tank = roles and Read(roles.tank) and true or false
        m.healer = roles and Read(roles.healer) and true or false
        m.dps = roles and Read(roles.dps) and true or false
        if m.leader or (i == 1 and not leaderClass) then leaderClass = m.class end
        -- Where the group is: its leader's zone, else the first one the game gives.
        if m.zone and (m.leader or not zone) then zone = m.zone end
        if m.level then
            low = low and min(low, m.level) or m.level
            high = high and max(high, m.level) or m.level
            levels = levels + m.level
        end
    end
    for i = count + 1, #members do members[i] = nil end
    -- Until the game sends the leader's name, the leader member's name stands in (or none).
    if not leader or leader == "" then
        leader = nil
        for i = 1, count do
            if members[i].leader then leader = members[i].name end
        end
        leader = leader or ""
    end
    entry.leader = leader
    entry.leaderLower = leader:lower()
    entry.class = leaderClass
    entry.zone = zone
    entry.low, entry.high = low, high
    entry.avg = count > 0 and levels / count or 0
    -- What the group still needs. The game's documentation doesn't list this function; its own group window calls it.
    local counts = C_LFGList.GetSearchResultMemberCounts and C_LFGList.GetSearchResultMemberCounts(id)
    if IsSecret(counts) then counts = nil end
    entry.needTank = counts and (Read(counts.TANK_REMAINING) or 0) > 0 or false
    entry.needHealer = counts and (Read(counts.HEALER_REMAINING) or 0) > 0 or false
    entry.needDps = counts and (Read(counts.DAMAGER_REMAINING) or 0) > 0 or false
    if entry.solo and members[1] then
        entry.needTank, entry.needHealer, entry.needDps = members[1].tank, members[1].healer, members[1].dps
    end
    entry.full = not entry.solo and entry.max > 0 and count >= entry.max
    entry.isNew = lastSeen ~= nil and not lastSeen[entry.guid]
    entry.search = nil
    entry.rev = (entry.rev or 0) + 1
    return entry
end

-- The text a search box matches: names, activities, comment and zones, lower case. Built on first use.
local function SearchText(e)
    if not e.search then
        local parts = { e.leader, e.activity, e.comment }
        for _, m in ipairs(e.members) do
            parts[#parts + 1] = m.name or ""
            parts[#parts + 1] = m.zone or ""
        end
        for _, id in ipairs(e.activityIDs) do parts[#parts + 1] = G.ActivityName(id) end
        e.search = table.concat(parts, " "):lower()
    end
    return e.search
end

---------------------------------------------------------------------------
-- Filters and sorting.
---------------------------------------------------------------------------
-- The activities picked in the shown category, as a set (nil before the first pick).
local function Chosen()
    local picks = G.db.char
    return picks.activities[picks.category]
end

-- The activities for your level in the shown category, as a set (nil with All levels). Rebuilt when any of them changes.
local levelActivities, levelKey = nil, nil

local function LevelActivities(picks)
    if picks.allLevels then
        levelActivities, levelKey = nil, nil
        return
    end
    local key = picks.category * 1000 + UnitLevel("player")
    if key == levelKey then return end
    levelKey = key
    levelActivities = {}
    for _, id in ipairs(G.Activities(picks.category, false)) do levelActivities[id] = true end
    -- A category with nothing for your level shows every level, as the search used to.
    if not next(levelActivities) then levelActivities = nil end
end

-- Whether a listing is for the activities wanted (the ones picked, else the ones for your level; nil for all): picks
-- changed since the search apply at once. Listings it leaves out weren't asked for, so they don't count as hidden by
-- filters.
local function Searched(e, wanted)
    if e.self or not wanted then return true end
    for _, id in ipairs(e.activityIDs) do
        if wanted[id] then return true end
    end
    return false
end

-- Whether a group has room for a role you've picked.
local function RoomForMe(e, roles)
    return (roles.tank and e.needTank) or (roles.healer and e.needHealer) or (roles.dps and e.needDps) or false
end

-- Whether you could join a group: it isn't full, has room for a role your class can take, and lists an activity for
-- your level.
local function FitsMe(e)
    if e.solo or e.full or not RoomForMe(e, G.ClassRoles()) then return false end
    for _, id in ipairs(e.activityIDs) do
        if G.ForMyLevel(id) then return true end
    end
    return false
end

-- Whether any filter is on, the filter box's text included.
local function Filtering()
    local picks = G.db.char
    return filterText ~= "" or picks.fitsMe or picks.show ~= "both" or next(picks.need) ~= nil
        or next(picks.plays) ~= nil or next(picks.classes) ~= nil or next(picks.playstyles) ~= nil
end

-- Whether a searched listing gets past the filters.
local function Passes(e, picks)
    if e.self then return true end
    if picks.show == "groups" and e.solo then return false end
    if picks.show == "players" and not e.solo then return false end
    if picks.hideFull and e.full then return false end
    if picks.fitsMe and not FitsMe(e) then return false end
    -- A group needs the roles picked under "Groups that need"; a player plays one picked under "Players who play".
    local roles = e.solo and picks.plays or picks.need
    if roles.TANK or roles.HEALER or roles.DAMAGER then
        if not ((roles.TANK and e.needTank) or (roles.HEALER and e.needHealer) or (roles.DAMAGER and e.needDps)) then
            return false
        end
    end
    local styles = picks.playstyles
    if next(styles) and not styles[e.playstyle] then return false end
    -- A player of a class picked, or a group with one.
    local classes = picks.classes
    if next(classes) then
        local found = false
        for i = 1, e.count do
            local class = e.members[i] and e.members[i].class
            if class and classes[class] then found = true; break end
        end
        if not found then return false end
    end
    if filterText ~= "" and not SearchText(e):find(filterText, 1, true) then return false end
    return true
end

local sortKey, sortReverse, myRoles, inGroup, myLevel
local SORTS = {
    name = function(e) return e.leaderLower end,
    activity = function(e) return e.activityLower end,
    members = function(e) return e.count end,
    level = function(e) return e.avg end,
    seen = function(e) return e.age or 0 end,
}

local function Best(a, b)
    if a.self ~= b.self then return a.self end
    if a.delisted ~= b.delisted then return b.delisted end
    if a.solo ~= b.solo then
        if inGroup then return a.solo end
        return b.solo
    end
    if not a.solo then
        local ra, rb = RoomForMe(a, myRoles), RoomForMe(b, myRoles)
        if ra ~= rb then return ra end
        if (a.guild + a.friends > 0) ~= (b.guild + b.friends > 0) then return a.guild + a.friends > 0 end
        if a.count ~= b.count then return a.count > b.count end
    else
        if a.needTank ~= b.needTank then return a.needTank end
        if a.needHealer ~= b.needHealer then return a.needHealer end
    end
    local da, db = math.abs(a.avg - myLevel), math.abs(b.avg - myLevel)
    if da ~= db then return da < db end
    if (a.age or 0) ~= (b.age or 0) then return (a.age or 0) < (b.age or 0) end
    return a.id < b.id
end

local function ByColumn(a, b)
    if a.self ~= b.self then return a.self end
    local get = SORTS[sortKey]
    local va, vb = get(a), get(b)
    if va == vb then return a.id < b.id end
    if sortReverse then return va > vb end
    return va < vb
end

local searchedCount = 0 -- listings for the activities picked (or for your level), shown or hidden by filters
-- How many were in your group at the last search: once that changes, the window searches again when it next opens.
local searchedGroup = 0
local function GroupSize() return IsInGroup() and GetNumGroupMembers() or 0 end
-- The activities the search under way asks for and the ones the last finished search asked for, as sets; and whether
-- that one asked for everything wanted now (see PicksChanged). What it didn't ask for isn't among its listings.
local asking, searchedFor, covered = nil, nil, false

local function Status()
    local total, hidden = searchedCount, searchedCount - #shown
    local text, counted
    if searching then
        text = "Searching..."
    elseif failed then
        text = "The search failed. Search again in a moment."
    elseif not searchedAt then
        text = "Pick what to search for, then Search."
    elseif not covered then
        text = "Press Search to list these activities."
    else
        local groups, players = 0, 0
        for _, e in ipairs(shown) do
            if e.solo then players = players + 1 elseif not e.self then groups = groups + 1 end
        end
        -- The counts roll in the footer (Win.Counts); the text goes on after them.
        Win.Counts(groups, players)
        counted = true
        text = hidden > 0 and ("(" .. hidden .. " hidden by filters)") or ""
        if hiddenBySecret > 0 then
            text = text .. (hidden > 0 and ". " or "") .. "The game hides " .. hiddenBySecret .. " more right now"
        end
    end
    local clear = Filtering()
    if F.clearFilters then F.clearFilters:SetShown(clear) end
    if failed or searching then
        list:SetEmpty("")
    elseif not searchedAt then
        list:SetEmpty("Pick what to search for, then Search.")
    elseif not covered then
        list:SetEmpty("Press Search to list these activities.")
    elseif total == 0 then
        list:SetEmpty(hiddenBySecret > 0 and "The game hides these listings right now."
            or "No one is listed for this. Try more activities, or All levels.")
    else
        list:SetEmpty("Nothing matches these filters.")
    end
    Win.Status(text, clear and hidden > 0 and covered and not searching and "Clear filters" or nil, F.ClearFilters,
        counted)
end

-- Filters and sorts the entries into the list.
local function Show(keepScroll)
    local p, picks = G.db.profile, G.db.char
    if needSort then
        needSort = false
        sortKey, sortReverse = p.sortKey, p.sortReverse
        myRoles, inGroup, myLevel = G.MyRoles(), IsInGroup(), UnitLevel("player")
        table.sort(entries, (sortKey == "best" or not SORTS[sortKey]) and Best or ByColumn)
    end
    wipe(shown)
    LevelActivities(picks)
    local wanted = Chosen()
    if not (wanted and next(wanted)) then wanted = levelActivities end
    searchedCount = 0
    for _, e in ipairs(entries) do
        if Searched(e, wanted) then
            searchedCount = searchedCount + 1
            if Passes(e, picks) then shown[#shown + 1] = e end
        end
    end
    local invite, mark = G.CanInvite() and true or false, p.markNew and true or false
    if invite ~= canInvite or mark ~= marking then
        canInvite, marking = invite, mark
        list.gen = list.gen + 1
    end
    list:SetLoading(searching)
    list:SetEntries(shown, keepScroll)
    Status()
end

-- Whether your group or roles changed since the last redraw (they decide the best matches and Invite).
local function GroupChanged()
    local group = IsInGroup() and (G.CanInvite() and 2 or 1) or 0
    local r = G.MyRoles()
    local roles = (r.tank and "t" or "") .. (r.healer and "h" or "") .. (r.dps and "d" or "")
    if group == seenGroup and roles == seenRoles then return false end
    seenGroup, seenRoles = group, roles
    return true
end

local function ReadDirty()
    local added = false
    for id in pairs(dirty) do
        local e = byID[id]
        if e then
            ReadResult(id, e)
            needSort = true
        elseif unready[id] then
            local hidden
            e, hidden = ReadResult(id)
            if e then
                unready[id] = nil
                entries[#entries + 1] = e
                byID[id] = e
                seenNow[e.guid] = true
                added = true
                needSort = true
            elseif hidden then
                unready[id] = nil
                hiddenBySecret = hiddenBySecret + 1
            end
        end
    end
    wipe(dirty)
    if added and F.built then F.CountActivities() end
end

local groupQueued = false
local function Redraw()
    redrawQueued = false
    if F.built and Win.current == "find" and Win.IsOpen() then
        local changed = next(dirty) ~= nil
        if groupQueued then
            groupQueued = false
            if GroupChanged() then
                needSort, changed = true, true
            end
        end
        if not changed then return end
        ReadDirty()
        Show(true)
    end
end

local function QueueRedraw()
    if redrawQueued then return end
    redrawQueued = true
    C_Timer.After(0, Redraw)
end

-- Reads every result of the last search again.
local function ReadAll()
    if searchCategory then seenBy[searchCategory] = seenNow end
    wipe(entries)
    wipe(byID)
    wipe(unready)
    hiddenBySecret = 0
    local _, results = C_LFGList.GetFilteredSearchResults()
    needSort = true
    for _, id in ipairs(results or {}) do
        local e, hidden = ReadResult(id)
        if e then
            entries[#entries + 1] = e
            byID[id] = e
            seenNow[e.guid] = true
        elseif hidden then
            hiddenBySecret = hiddenBySecret + 1
        else
            unready[id] = true
        end
    end
    wipe(dirty)
    if F.built then F.CountActivities() end
end

local Covers

-- Someone else's search (the game's own window searches when you list) replaced the results the game holds: the
-- ones shown here can't be read or updated any more.
local function Replaced()
    wipe(entries)
    wipe(byID)
    wipe(unready)
    wipe(dirty)
    hiddenBySecret = 0
    searchedFor, covered = nil, false
    if F.CountActivities and F.built then F.CountActivities() end
    if Win.current == "find" and Win.IsOpen() then Show() end
end

-- The search's results, read once they're in (or once the timeout passes with the window closed, its event missed).
local function Received()
    searching, failed, late, searchedAt = false, false, false, GetTime()
    searchedGroup = GroupSize()
    searchedFor = asking or searchedFor
    covered = Covers()
    F.searchButton:SetDisabled(false)
    ReadAll()
    if Win.current == "find" then Show() end
end

---------------------------------------------------------------------------
-- Searching.
---------------------------------------------------------------------------
local function CurrentCategory()
    local picks = G.db.char
    local categories = G.Categories()
    for _, c in ipairs(categories) do
        if c[1] == picks.category then return picks.category end
    end
    picks.category = categories[1] and categories[1][1] or 0
    return picks.category
end

-- What a search asks for, as the game's own window does: the activities picked, else every one in the category for
-- your level (or every level). The server returns a limited number of listings, so a search for the whole category
-- would leave most of a busy dungeon's out.
local function SearchActivities(category)
    local picks = G.db.char
    local chosen = picks.activities[category]
    local ids = {}
    if chosen then
        for id, on in pairs(chosen) do if on then ids[#ids + 1] = id end end
    end
    if #ids == 0 then ids = G.Activities(category, picks.allLevels) end
    if #ids == 0 then ids = G.Activities(category, true) end
    return ids
end

-- Whether the last search asked for every activity wanted now.
function Covers()
    local category = G.db.char.category
    if not searchedFor or category ~= searchCategory then return false end
    for _, id in ipairs(SearchActivities(category)) do
        if not searchedFor[id] then return false end
    end
    return true
end

function F.Search()
    local category = CurrentCategory()
    if category == 0 then return end
    if searching and searchCategory == category then return end
    local ids = SearchActivities(category)
    local ok = pcall(C_LFGList.Search, category, 0, 0, nil, false, nil, ids)
    if not ok then
        failed = true
        Status()
        return
    end
    asking = {}
    for _, id in ipairs(ids) do asking[id] = true end
    -- What was listed at this category's last search, for marking new listings.
    searchCategory = category
    lastSeen = seenBy[category]
    seenNow = {}
    searching, failed, late = true, false, false
    F.searchButton:SetDisabled(true)
    local token = {}
    F.searchToken = token
    C_Timer.After(SEARCH_TIMEOUT, function()
        if F.searchToken == token and searching then
            local _, results = C_LFGList.GetFilteredSearchResults()
            if results and #results > 0 then return Received() end
            searching, failed, late = false, true, true
            F.searchButton:SetDisabled(false)
            if Win.current == "find" then Show(true) end
        end
    end)
    Show()
    list:Prepare()
end

-- The category, the picks or All levels changed, inside the click that did it: what the last search didn't ask for is
-- searched for now, as the game's own window does. What it did ask for is only filtered.
local function PicksChanged()
    covered = Covers()
    if searchedAt and not covered then
        local token = F.searchToken
        F.Search()
        if F.searchToken ~= token then return end -- a search began, and drew the list
    end
    Show()
end

---------------------------------------------------------------------------
-- Rows.
---------------------------------------------------------------------------
local VOICE = { [2] = "Discord", [3] = "Voice" }

local function Badge(row, i)
    local b = row.badges[i]
    if not b then
        b = CreateFrame("Frame", nil, row)
        b:SetHeight(14)
        b.box = K.Box(b, P.wash, nil, K.PILL)
        b.label = K.Text(b, "GameFontHighlightSmall", P.accent, "CENTER")
        b.label:SetPoint("CENTER", 0, 0)
        row.badges[i] = b
    end
    return b
end

-- Badges after the leader's name, while they fit in room: n is how many are placed so far. Returns n and the room left.
local function AddBadge(row, n, room, text, color)
    if room <= 0 then return n, room end
    local b = Badge(row, n + 1)
    b.label:SetText(text)
    local width = floor(b.label:GetStringWidth() + 12)
    room = room - width - (n == 0 and 6 or 4)
    if room < 0 then return n, room end
    n = n + 1
    W.Paint(b.label, color or P.accent)
    b:SetWidth(width)
    b:ClearAllPoints()
    if n == 1 then
        b:SetPoint("LEFT", row.name, "RIGHT", 6, 0)
    else
        b:SetPoint("LEFT", row.badges[n - 1], "RIGHT", 4, 0)
    end
    b:Show()
    return n, room
end

local function SetBadges(row, e, room)
    local n = 0
    if e.self then n, room = AddBadge(row, n, room, e.solo and "You" or "Your group") end
    if e.delisted then n, room = AddBadge(row, n, room, "Delisted", P.muted) end
    if e.isNew and marking then n, room = AddBadge(row, n, room, "New") end
    if e.guild > 0 then n, room = AddBadge(row, n, room, e.guild .. " guild") end
    if e.friends > 0 then n, room = AddBadge(row, n, room, e.friends == 1 and "Friend" or (e.friends .. " friends")) end
    if e.newPlayers then n = AddBadge(row, n, room, "New players welcome", P.muted) end
    for i = n + 1, #row.badges do row.badges[i]:Hide() end
end

local function Members(row, e)
    local slots = row.slots
    local total = e.solo and 1 or max(e.max, e.count)
    total = min(total, #slots)
    for i, slot in ipairs(slots) do
        local m = e.members[i]
        if i > total then
            slot:Hide()
            slot.role:Hide()
            slot.empty:Hide()
        elseif m then
            slot.empty:Hide()
            local atlas = m.class and G.ClassAtlas(m.class)
            if atlas then slot:SetAtlas(atlas) else slot:SetColorTexture(0.5, 0.5, 0.5, 0.6) end
            slot:SetDesaturated(e.delisted)
            slot:SetAlpha(1)
            slot:Show()
            local role = m.role
            if e.solo then role = m.tank and "TANK" or m.healer and "HEALER" or m.dps and "DAMAGER" or nil end
            local roleAtlas = role and G.ROLE_ATLAS[role]
            if roleAtlas then
                slot.role:SetAtlas(roleAtlas)
                slot.role:Show()
            else
                slot.role:Hide()
            end
        else
            slot:Hide()
            slot.role:Hide()
            slot.empty:Show()
        end
    end
end

-- Reused for every row painted: the roles a player looks for, and the parts of a row's second line.
local soloRoles, subParts = {}, {}
local function SoloRoles(m)
    local roles = soloRoles
    wipe(roles)
    if m.tank then roles[#roles + 1] = G.ROLE_NAMES.TANK end
    if m.healer then roles[#roles + 1] = G.ROLE_NAMES.HEALER end
    if m.dps then roles[#roles + 1] = G.ROLE_NAMES.DAMAGER end
    return table.concat(roles, ", ")
end

local function Paint(row, e)
    row.name:SetText(G.ClassCode(e.class) .. e.leader .. "|r")
    local name = row.name
    name:SetWidth(0)
    local room = (list.colW.name or 200) - 16
    local nameWidth = name:GetStringWidth()
    if nameWidth > room * 0.6 then
        nameWidth = floor(room * 0.6)
        name:SetWidth(nameWidth)
    end
    SetBadges(row, e, room - nameWidth)
    local parts = subParts
    wipe(parts)
    local style = G.PlaystyleName(e.playstyle)
    if style then parts[#parts + 1] = style end
    if e.solo and e.members[1] then
        local roles = SoloRoles(e.members[1])
        if roles ~= "" then parts[#parts + 1] = roles end
    end
    if VOICE[e.voice] then parts[#parts + 1] = VOICE[e.voice] end
    if e.commentLine then parts[#parts + 1] = e.commentLine end
    row.sub:SetText(table.concat(parts, ", "))
    row.activity:SetText(e.activity)
    row.icon:SetActivity(e.activityIDs[1])
    row.zone:SetText(e.zone or "")
    Members(row, e)
    row.more:SetText(not e.solo and e.max > 5 and (e.count .. "/" .. e.max) or "")
    if e.low then
        row.level:SetText(e.low == e.high and tostring(e.low) or (e.low .. "-" .. e.high))
    else
        row.level:SetText("")
    end
    row.seen:SetText(e.age and G.Ago(e.age) or "")
    F.ShowActions(row)
end

-- The row's buttons, while the pointer is on it: Whisper, and Invite for a player you can invite. None for your own
-- listing, or one whose leader's name the game hasn't sent yet.
function F.ShowActions(row)
    local e = row.entry
    local whisper = row.over and e ~= nil and not e.self and e.leader ~= ""
    local invite = whisper and e.solo and canInvite and not e.delisted or false
    if row.whisperShown ~= whisper then
        row.whisperShown = whisper
        row.whisper:SetShown(whisper)
    end
    if row.inviteShown ~= invite then
        row.inviteShown = invite
        row.invite:SetShown(invite)
    end
end

local function Tooltip(row, e)
    local tip = GameTooltip
    tip:SetOwner(row, "ANCHOR_NONE")
    tip:SetPoint("TOPLEFT", row, "TOPRIGHT", 12, 0)
    tip:SetText(e.activity, 1, 0.82, 0)
    if e.solo then
        local m = e.members[1] or {}
        tip:AddDoubleLine(G.ClassCode(m.class) .. e.leader .. "|r", m.level and ("Level " .. m.level) or "", 1, 1, 1, 0.8, 0.8, 0.8)
        local roles = SoloRoles(m)
        if roles ~= "" then tip:AddLine(roles, 0.8, 0.8, 0.8) end
        if m.zone then tip:AddLine(m.zone, 0.6, 0.6, 0.6) end
    else
        for _, m in ipairs(e.members) do
            local left = G.ClassCode(m.class) .. (m.name or "?") .. "|r"
            if m.leader then left = left .. " |cffffd100(leader)|r" end
            local role = m.role and G.ROLE_NAMES[m.role]
            local right = (m.level and ("Level " .. m.level) or "") .. (role and ("  " .. role) or "")
            tip:AddDoubleLine(left, right, 1, 1, 1, 0.8, 0.8, 0.8)
        end
        local need = soloRoles
        wipe(need)
        if e.needTank then need[#need + 1] = G.ROLE_NAMES.TANK end
        if e.needHealer then need[#need + 1] = G.ROLE_NAMES.HEALER end
        if e.needDps then need[#need + 1] = G.ROLE_NAMES.DAMAGER end
        if #need > 0 and not e.full then tip:AddLine("Room for " .. table.concat(need, ", "), 0.5, 0.9, 0.5) end
    end
    local style = G.PlaystyleName(e.playstyle)
    if style then tip:AddLine(style, 0.8, 0.8, 0.8) end
    if e.comment ~= "" then tip:AddLine(e.comment, 1, 1, 1, true) end
    if #e.activityIDs > 1 then
        tip:AddLine(" ")
        for _, id in ipairs(e.activityIDs) do
            local levels = G.ActivityLevels(id)
            tip:AddDoubleLine(G.ActivityName(id), levels, 0.8, 0.8, 0.8, 0.6, 0.6, 0.6)
        end
    end
    if not e.self and e.leader ~= "" then
        tip:AddLine(" ")
        tip:AddLine(e.solo and G.CanInvite() and "Double-click to invite" or "Double-click to whisper", 0.5, 0.5, 0.5)
    end
    tip:Show()
end

-- The default action: invite a player you can invite, else whisper the leader.
local function Act(e)
    if e.self or e.delisted or e.leader == "" then return end
    local p = G.db.profile
    if e.solo and G.CanInvite() then
        G.Invite(e.leader)
        Win.Status("Invited " .. e.leader)
    else
        local sent = G.Whisper(e.leader, e.solo and p.playerWhisper or p.groupWhisper, e.activity)
        if sent then Win.Status("Whispered " .. e.leader) end
    end
end

local function Menu(row, e)
    if e.self or e.leader == "" then return end
    local p = G.db.profile
    K.Menu(row, function(root)
        root:CreateTitle(e.leader)
        root:CreateButton("Whisper", function()
            G.Whisper(e.leader, e.solo and p.playerWhisper or p.groupWhisper, e.activity)
        end)
        root:CreateButton("Empty whisper", function() G.Whisper(e.leader) end)
        if e.solo and G.CanInvite() then
            root:CreateButton("Invite", function() G.Invite(e.leader) end)
        end
        root:CreateButton("Look up on Who", function() G.Who.Lookup(e.leader) end)
        root:CreateButton("More...", function() G.PlayerMenu(e.leader) end)
    end)
end

local function Tint(row) list:PaintTint(row) end

local function BuildRow(row)
    row.name = K.Text(row, "GameFontNormal")
    row.name:SetWordWrap(false)
    row.sub = K.Text(row, "GameFontHighlightSmall", P.muted)
    row.sub:SetWordWrap(false)
    row.icon = Win.ActivityIcon(row, 26)
    row.activity = K.Text(row, "GameFontHighlight", P.text)
    row.activity:SetWordWrap(false)
    row.zone = K.Text(row, "GameFontHighlightSmall", P.muted)
    row.zone:SetWordWrap(false)
    row.more = K.Text(row, "GameFontHighlightSmall", P.muted)
    row.level = K.Text(row, "GameFontHighlight", P.text, "CENTER")
    row.seen = K.Text(row, "GameFontHighlightSmall", P.muted, "RIGHT")
    row.badges = {}
    row.slots = {}
    for i = 1, 5 do
        local slot = row:CreateTexture(nil, "ARTWORK")
        slot:SetSize(22, 22)
        slot.role = row:CreateTexture(nil, "OVERLAY")
        slot.role:SetSize(14, 14)
        slot.role:SetPoint("BOTTOMRIGHT", slot, "BOTTOMRIGHT", 4, -4)
        slot.empty = W.Ring(row, 22, P.line)
        slot.empty:SetPoint("CENTER", slot)
        slot.empty:Hide()
        row.slots[i] = slot
    end
    G.RowActions(row, Tint, function()
        local e = row.entry
        if not e then return end
        local p = G.db.profile
        local sent = G.Whisper(e.leader, e.solo and p.playerWhisper or p.groupWhisper, e.activity)
        if sent then Win.Status("Whispered " .. e.leader) end
    end, function()
        local e = row.entry
        if not e or e.leader == "" then return end
        G.Invite(e.leader)
        Win.Status("Invited " .. e.leader)
    end)
end

local function PlaceRow(row, l)
    local x, w = l.colX, l.colW
    row.name:ClearAllPoints()
    row.name:SetPoint("TOPLEFT", row, "TOPLEFT", x.name + 8, -5)
    row.sub:ClearAllPoints()
    row.sub:SetPoint("TOPLEFT", row, "TOPLEFT", x.name + 8, -22)
    row.sub:SetWidth(max(10, w.name - 12))
    row.icon:ClearAllPoints()
    row.icon:SetPoint("LEFT", row, "LEFT", x.activity + 6, 0)
    row.activity:ClearAllPoints()
    row.activity:SetPoint("TOPLEFT", row, "TOPLEFT", x.activity + 40, -6)
    row.activity:SetWidth(max(10, w.activity - 44))
    row.zone:ClearAllPoints()
    row.zone:SetPoint("TOPLEFT", row, "TOPLEFT", x.activity + 40, -22)
    row.zone:SetWidth(max(10, w.activity - 44))
    for i, slot in ipairs(row.slots) do
        slot:ClearAllPoints()
        slot:SetPoint("LEFT", row, "LEFT", x.members + 6 + (i - 1) * 26, 0)
    end
    row.more:ClearAllPoints()
    row.more:SetPoint("LEFT", row.slots[5], "RIGHT", 6, 0)
    row.level:ClearAllPoints()
    row.level:SetPoint("LEFT", row, "LEFT", x.level, 0)
    row.level:SetWidth(w.level)
    row.seen:ClearAllPoints()
    row.seen:SetPoint("RIGHT", row, "LEFT", x.seen + w.seen - 8, 0)
    -- Whisper keeps its place when there's no Invite.
    row.invite:ClearAllPoints()
    row.invite:SetPoint("RIGHT", row, "RIGHT", -8, 0)
    row.whisper:ClearAllPoints()
    row.whisper:SetPoint("RIGHT", row, "RIGHT", -(8 + row.invite:GetWidth() + 4), 0)
end

---------------------------------------------------------------------------
-- The rail: show, role, class, playstyle and hide filters, and the category's activities.
---------------------------------------------------------------------------
local chips = {}
local activityRows = {}
local activityCounts = {}

local selects = {}

local function PaintChips()
    local picks = G.db.char
    for _, c in ipairs(chips) do c:SetOn(c.isOn(picks)) end
    for _, d in ipairs(selects) do d:Refresh() end
end

local function FilterChanged()
    PaintChips()
    Show()
end

-- chosen: the category's picked activities (Chosen), looked up once by whoever paints every row.
local function PaintActivityRow(r, chosen)
    local on = chosen and chosen[r.id] or false
    r.icon:SetPicked(on, r.lit)
    W.Paint(r.label, on and P.bright or r.lit and P.text or P.body)
    local n = activityCounts[r.id]
    r.count:SetText(n and n > 0 and n or "")
end

local function ActivityRow(i)
    local r = activityRows[i]
    if r then return r end
    r = CreateFrame("Button", nil, F.activityBody)
    r:SetHeight(22)
    -- The activity's icon is its checkbox.
    r.icon = Win.ActivityIcon(r, 18)
    r.icon:SetPoint("LEFT", 2, 0)
    r.label = K.Text(r, "GameFontHighlightSmall", P.body)
    r.label:SetPoint("LEFT", 28, 0)
    r.label:SetPoint("RIGHT", -64, 0)
    r.label:SetWordWrap(false)
    r.levels = K.Text(r, "GameFontHighlightSmall", P.muted, "RIGHT")
    r.levels:SetPoint("RIGHT", -2, 0)
    -- How many listings the last search found for it.
    r.count = K.Text(r, "GameFontHighlightSmall", P.accent, "RIGHT")
    r.count:SetPoint("RIGHT", -40, 0)
    r:SetScript("OnEnter", function(self) self.lit = true; PaintActivityRow(self, Chosen()) end)
    r:SetScript("OnLeave", function(self) self.lit = false; PaintActivityRow(self, Chosen()) end)
    r:SetScript("OnClick", function(self)
        local chosen = Chosen()
        if not chosen then
            local picks = G.db.char
            chosen = {}
            picks.activities[picks.category] = chosen
        end
        chosen[self.id] = not chosen[self.id] or nil
        PaintActivityRow(self, chosen)
        F.PaintClear()
        PicksChanged()
    end)
    activityRows[i] = r
    return r
end

-- How many listings came back for each activity, beside its name.
function F.CountActivities()
    wipe(activityCounts)
    for _, e in ipairs(entries) do
        for _, id in ipairs(e.activityIDs) do activityCounts[id] = (activityCounts[id] or 0) + 1 end
    end
    local chosen = Chosen()
    for _, r in ipairs(activityRows) do
        if r:IsShown() then PaintActivityRow(r, chosen) end
    end
end

function F.PaintClear()
    local chosen = Chosen()
    F.clearActivities:SetShown(chosen ~= nil and next(chosen) ~= nil)
end

local NONE = {}
-- The category's activities, from y down in the Activities section's body. Returns where they end.
local function LayoutActivities(body, open, y)
    local picks = G.db.char
    local ids = open and G.Activities(picks.category, picks.allLevels) or NONE
    -- Picked activities stay listed when they're outside your level.
    local chosen = Chosen()
    if open and chosen and not picks.allLevels then
        local listed = {}
        for _, id in ipairs(ids) do listed[id] = true end
        local copied
        for id in pairs(chosen) do
            if not listed[id] then
                if not copied then copied = { unpack(ids) }; ids = copied end
                ids[#ids + 1] = id
            end
        end
    end
    for i, id in ipairs(ids) do
        local r = ActivityRow(i)
        r.id = id
        r.label:SetText(G.ActivityName(id))
        r.icon:SetActivity(id)
        r.levels:SetText(G.ActivityLevels(id))
        r:ClearAllPoints()
        r:SetPoint("TOPLEFT", body, "TOPLEFT", 10, y)
        r:SetPoint("TOPRIGHT", body, "TOPLEFT", RAIL - 12, y)
        PaintActivityRow(r, chosen)
        r:Show()
        y = y - 22
    end
    for i = #ids + 1, #activityRows do activityRows[i]:Hide() end
    if open and #ids == 0 then
        F.noActivities:ClearAllPoints()
        F.noActivities:SetPoint("TOPLEFT", body, "TOPLEFT", 12, y - 2)
        F.noActivities:Show()
        y = y - 20
    else
        F.noActivities:Hide()
    end
    return y
end

-- The sections down the rail: each one's header, and under it while it's open its body, which holds what it shows. A
-- section opened by a click on its header unrolls (W.Unroll); the ones below take their places at once, so nothing
-- holding text slides.
local function LayoutRail()
    if not rail then return end
    local folded, show = G.db.profile.railCollapsed, G.db.char.show
    local width = RAIL - 26
    local y = -8
    for _, section in ipairs(F.sections) do
        -- A role filter for groups or players shows only while they're shown.
        local shown = not section.only or show == "both" or show == section.only
        local open = shown and not folded[section.key]
        local body = section.body
        section.head:SetShown(shown)
        if shown then
            section.head:ClearAllPoints()
            section.head:SetPoint("TOPLEFT", rail.child, "TOPLEFT", 8, y)
            section.head:SetWidth(width + 4)
            section.head:Paint()
            y = y - 22
        end
        if open then
            local by = 0
            if section.select then
                section.select:ClearAllPoints()
                section.select:SetPoint("TOPLEFT", body, "TOPLEFT", 12, by)
                section.select:SetWidth(width)
                by = by - section.select:GetHeight() - 4
            end
            if section.chips then by = by - Win.FillChips(section.chips, body, 12, by, width) - 4 end
            for _, row in ipairs(section.rows or NONE) do
                row:SetShown(show ~= row.hiddenFor)
                if row:IsShown() then
                    row:ClearAllPoints()
                    row:SetPoint("TOPLEFT", body, "TOPLEFT", 12, by)
                    row:SetWidth(width)
                    by = by - row:GetHeight()
                end
            end
            if section.activities then
                by = LayoutActivities(body, true, by - 2) - 10
            else
                by = by - 8
            end
            body:ClearAllPoints()
            body:SetPoint("TOPLEFT", rail.child, "TOPLEFT", 0, y)
            body:SetWidth(RAIL - 10)
            body:Show()
            if section.unroll then
                section.unroll = nil
                W.Unroll(body, -by)
            else
                W.UnrollHeight(body, -by)
            end
            y = y + by
        else
            body:Hide()
            if section.activities then LayoutActivities(body, false, 0) end
        end
    end
    F.PaintClear()
    rail:SetContentHeight(-y + 2)
end

-- A section's header: click it to fold the section away or open it again. While folded, it says how many of its
-- filters are on.
local function PaintHead(h)
    local folded = G.db.profile.railCollapsed[h.section.key]
    h.chevron:Point(folded and "RIGHT" or "DOWN")
    W.Paint(h.chevron, h.lit and P.accent or P.muted)
    W.Paint(h.label, h.lit and P.bright or P.header)
    local n = folded and h.section.count and h.section.count(G.db.char) or 0
    h.count:SetText(n > 0 and n or "")
end

-- Turns every filter off, the filter box's text too.
function F.ClearFilters()
    local picks = G.db.char
    picks.show, picks.fitsMe = "both", false
    wipe(picks.need)
    wipe(picks.plays)
    wipe(picks.classes)
    wipe(picks.playstyles)
    if filterText ~= "" then
        filterText = ""
        F.filter:SetText("")
    end
    PaintChips()
    LayoutRail()
    Show()
end
local function SectionHead(section)
    local h = CreateFrame("Button", nil, rail.child)
    h:SetHeight(20)
    h.section = section
    h.chevron = W.Chevron(h, 10, P.muted)
    h.chevron:SetPoint("LEFT", 4, 0)
    h.label = K.Text(h, "GameFontHighlightSmall", P.header)
    h.label:SetPoint("LEFT", 18, 0)
    h.label:SetText(section.title)
    h.count = K.Text(h, "GameFontHighlightSmall", P.accent, "RIGHT")
    h.count:SetPoint("RIGHT", -4, 0)
    h.Paint = PaintHead
    h:SetScript("OnEnter", function(self) self.lit = true; PaintHead(self) end)
    h:SetScript("OnLeave", function(self) self.lit = false; PaintHead(self) end)
    h:SetScript("OnClick", function(self)
        local folded = G.db.profile.railCollapsed
        folded[self.section.key] = not folded[self.section.key] or nil
        -- Opened: it unrolls.
        self.section.unroll = not folded[self.section.key]
        LayoutRail()
    end)
    return h
end

-- A line with a switch at its right: get(picks) reads it from the character's picks, set(picks, on) changes it.
local function SwitchRow(text, get, set)
    local r = CreateFrame("Button", nil, rail.child)
    r:SetHeight(24)
    r.label = K.Text(r, "GameFontHighlightSmall", P.body)
    r.label:SetPoint("LEFT", 2, 0)
    r.label:SetText(text)
    r.switch = W.Switch(r)
    r.switch:SetPoint("RIGHT")
    r.switch.onClick = function(on)
        r.switch:SetOn(on, true)
        set(G.db.char, on)
    end
    r.switch.onEnter = function() W.Paint(r.label, P.bright) end
    r.switch.onLeave = function() W.Paint(r.label, P.body) end
    r:SetScript("OnClick", function() r.switch:Click() end)
    r:SetScript("OnEnter", function() r.switch:SetLit(true); W.Paint(r.label, P.bright) end)
    r:SetScript("OnLeave", function() r.switch:SetLit(false); W.Paint(r.label, P.body) end)
    function r:Refresh() self.switch:SetOn(get(G.db.char)) end
    selects[#selects + 1] = r
    return r
end

local function BuildRail(page)
    rail = W.ScrollArea(page)
    rail:SetPoint("TOPLEFT", page, "TOPLEFT", 0, -(TOOLBAR + 1))
    rail:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", 0, 4)
    rail:SetWidth(RAIL - 10)
    rail.child:SetWidth(RAIL - 10)
    local edge = W.Fill(page, P.border, "ARTWORK")
    edge:SetPoint("TOPLEFT", page, "TOPLEFT", RAIL, -(TOOLBAR + 1))
    edge:SetPoint("BOTTOMLEFT", page, "BOTTOMLEFT", RAIL, 0)
    W.Line(edge, true)

    -- section: key (where its folding is saved), title, and what it holds: select, chips, rows. only: "groups" or
    -- "players" while it's only for them. count(picks): how many of its filters are on.
    F.sections = {}
    local function Section(section)
        section.head = SectionHead(section)
        -- What the section shows sits in a body of its own, so opening it can unroll it.
        local body = CreateFrame("Frame", nil, rail.child)
        body:SetHeight(1)
        section.body = body
        if section.select then section.select:SetParent(body) end
        for _, chip in ipairs(section.chips or NONE) do chip:SetParent(body) end
        for _, row in ipairs(section.rows or NONE) do row:SetParent(body) end
        F.sections[#F.sections + 1] = section
    end
    local function Picked(set)
        return function(picks)
            local n = 0
            for _ in pairs(picks[set]) do n = n + 1 end
            return n
        end
    end

    -- Buttons that toggle the keys of a set in the character's picks: art(key) is the icon, name(key) the label.
    local function Toggles(set, keys, art, name, pixel, color)
        local list = {}
        for _, key in ipairs(keys) do
            local c = Win.Toggle(rail.child, art(key), pixel, name(key), color and color(key), function()
                local t = G.db.char[set]
                t[key] = not t[key] or nil
                FilterChanged()
            end)
            c.isOn = function(picks) return picks[set][key] == true end
            chips[#chips + 1] = c
            list[#list + 1] = c
        end
        return list
    end
    local function RoleArt(role) return G.ROLE_ATLAS[role] end
    local function RoleName(role) return G.ROLE_NAMES[role] end
    local show = K.Pills(rail.child, { { "both", "Everyone" }, { "groups", "Groups" }, { "players", "Players" } },
        function(key)
            G.db.char.show = key
            LayoutRail()
            FilterChanged()
        end, 22, true)
    function show:Refresh() self:Choose(G.db.char.show) end
    selects[#selects + 1] = show
    local fitsMe = SwitchRow("Groups I can join", function(picks) return picks.fitsMe end, function(picks, on)
        picks.fitsMe = on
        FilterChanged()
    end)
    fitsMe.hiddenFor = "players"
    local hideFull = SwitchRow("Hide full groups", function(picks) return picks.hideFull end, function(picks, on)
        picks.hideFull = on
        FilterChanged()
    end)
    hideFull.hiddenFor = "players"
    local showSection = { key = "show", title = "Show", select = show, rows = { fitsMe, hideFull },
        count = function(picks) return (picks.show ~= "both" and 1 or 0) + (picks.fitsMe and 1 or 0) end }
    Section(showSection)
    -- Shown while any filter is on.
    F.clearFilters = Win.Link(showSection.head, "Clear filters", F.ClearFilters)
    F.clearFilters:SetPoint("RIGHT", -2, 0)
    F.clearFilters:Hide()
    showSection.head.count:ClearAllPoints()
    showSection.head.count:SetPoint("RIGHT", F.clearFilters, "LEFT", -8, 0)
    Section({ key = "need", title = "Groups that need", only = "groups", count = Picked("need"),
        chips = Toggles("need", G.ROLE_ORDER, RoleArt, RoleName) })
    Section({ key = "plays", title = "Players who play", only = "players", count = Picked("plays"),
        chips = Toggles("plays", G.ROLE_ORDER, RoleArt, RoleName) })
    Section({ key = "classes", title = "Class", count = Picked("classes"),
        chips = Toggles("classes", G.CLASSES, G.ClassAtlas, G.ClassName, false, ChipColor) })
    Section({ key = "playstyles", title = "Playstyle", count = Picked("playstyles"),
        chips = Toggles("playstyles", G.PLAYSTYLES, function(value) return G.PLAYSTYLE_ART[value] end,
            G.PlaystyleName, true) })
    local levels = SwitchRow("All levels", function(picks) return picks.allLevels end, function(picks, on)
        picks.allLevels = on
        LayoutRail()
        PicksChanged()
    end)
    local activities = { key = "activities", title = "Activities", rows = { levels }, activities = true }
    Section(activities)
    F.activityBody = activities.body

    F.clearActivities = K.Close(activities.head)
    F.clearActivities:SetPoint("RIGHT", -2, 0)
    F.clearActivities:HookScript("OnEnter", function(self) W.ShowTooltip(self, "Clear") end)
    F.clearActivities:HookScript("OnLeave", function(self) W.HideTooltip(self) end)
    F.clearActivities:SetScript("OnClick", function()
        local picks = G.db.char
        picks.activities[picks.category] = nil
        LayoutRail()
        PicksChanged()
    end)
    F.noActivities = K.Text(activities.body, "GameFontDisableSmall", P.muted)
    F.noActivities:SetText("Nothing for your level here.")
    PaintChips()
end

---------------------------------------------------------------------------
-- The toolbar: categories, the filter box and Search.
---------------------------------------------------------------------------
local function BuildToolbar(page)
    toolbar = G.Toolbar(page, TOOLBAR)
    F.categories = Win.CategoryPills(toolbar, function(key)
        G.db.char.category = key
        LayoutRail()
        -- Another category's results aren't this one's: search it (this runs inside the click).
        PicksChanged()
    end)
    F.categories:SetPoint("LEFT", 12, 0)
    F.categories:Choose(CurrentCategory())

    F.searchButton = K.Button(toolbar, "Search", "primary")
    F.searchButton:Fit(80)
    F.searchButton:SetPoint("RIGHT", -12, 0)
    F.searchButton:SetScript("OnClick", F.Search)

    F.filter = K.Input(toolbar, {
        placeholder = "Filter by name, activity, note or zone", clear = true,
        onChange = function(text)
            text = (text or ""):lower()
            if text == filterText then return end
            filterText = text
            Show()
        end,
    })
    F.filter:SetPoint("RIGHT", F.searchButton, "LEFT", -8, 0)
    F.filter:SetPoint("LEFT", F.categories, "RIGHT", 16, 0)
end

---------------------------------------------------------------------------
-- The tab.
---------------------------------------------------------------------------
local columnsOf -- the profile's column widths the list was last laid out by
local function ShowSort()
    local p = G.db.profile
    list:SetSort(p.sortKey ~= "best" and p.sortKey or nil, p.sortReverse)
end

function F.Build(page)
    K, P = Win.K, Win.P
    BuildToolbar(page)
    BuildRail(page)
    list = Win.List(page, {
        id = "find",
        rowHeight = ROW_H,
        columns = {
            { key = "name", title = "Leader", fill = 1.5 },
            { key = "activity", title = "Activity", fill = 1 },
            { key = "members", title = "Members", width = 180 },
            { key = "level", title = "Level", width = 64, justify = "CENTER" },
            { key = "seen", title = "Listed", width = 64, justify = "RIGHT" },
            { key = "actions", width = 72, noSort = true },
        },
        build = BuildRow,
        place = PlaceRow,
        paint = Paint,
        empty = "Pick what to search for, then Search.",
        dim = function(e) return e.delisted end,
        key = function(e) return e.id end,
        onEnter = function(e, row) Tooltip(row, e) end,
        onLeave = function() GameTooltip:Hide() end,
        onClick = function(e, button, row)
            if button == "RightButton" then Menu(row, e) end
        end,
        actions = function(row) F.ShowActions(row) end,
        onDoubleClick = function(e) Act(e) end,
        onSort = function(key, reverse)
            local p = G.db.profile
            if p.sortKey == key and reverse == false and p.sortReverse then
                -- A third click goes back to the best matches first.
                key = "best"
            end
            p.sortKey, p.sortReverse = key, reverse
            list:SetSort(key ~= "best" and key or nil, reverse)
            needSort = true
            Show()
        end,
    })
    list:SetPoint("TOPLEFT", page, "TOPLEFT", RAIL + 8, -(TOOLBAR + 6))
    list:SetPoint("BOTTOMRIGHT", page, "BOTTOMRIGHT", -6, 4)
    ShowSort()
    -- The rail lays out once it has a size.
    rail:SetScript("OnShow", function(self) self:UpdateThumb() end)
    C_Timer.After(0, LayoutRail)
end

function F.Shown()
    if searchedAt then
        -- Listings that weren't ready may be now: with the window closed, their updates weren't heard.
        for id in pairs(unready) do dirty[id] = true end
        if not entries[1] then ReadAll() else ReadDirty() end
    end
    F.categories:Choose(CurrentCategory())
    PaintChips() -- My Listing has the All levels switch too
    LayoutRail()
    covered = Covers()
    Show()
    -- Opened by a key or click: search then (with the setting on, or when your group changed since).
    local regrouped = searchedAt and GroupSize() ~= searchedGroup
    if Win.fromInput and not searching and (G.db.profile.searchOnOpen or regrouped) then F.Search() end
end

function F.Apply()
    -- Another profile has a sort, folded sections and column widths of its own. Out of sight, the rows, the rail and
    -- the columns wait until the tab shows.
    needSort = true
    ShowSort()
    if Win.current ~= "find" or not Win.IsOpen() then return end
    local columns = G.db.profile.columns
    if columnsOf ~= columns then
        columnsOf = columns
        LayoutRail()
        list:Layout()
    end
    Show(true)
end

function F.OnEvent(event, id)
    -- Only this tab's searches: other addons and the game's own window search too.
    if event == "LFG_LIST_SEARCH_RESULTS_RECEIVED" then
        if searching or late then Received() elseif searchedAt then Replaced() end
    elseif event == "LFG_LIST_SEARCH_FAILED" then
        if not searching then return end
        searching, failed = false, true
        F.searchButton:SetDisabled(false)
        if Win.current == "find" then Show(true) end
    elseif event == "LFG_LIST_SEARCH_RESULT_UPDATED" then
        if byID[id] or unready[id] then
            dirty[id] = true
            if Win.current == "find" then QueueRedraw() end
        end
    elseif event == "LFG_LIST_AVAILABILITY_UPDATE" or event == "PLAYER_LEVEL_UP" then
        -- The activities for your level may be others now, and the categories too.
        levelKey = nil
        needSort = true
        covered = Covers()
        if F.categories:Update() then F.categories:Choose(CurrentCategory()) end
        if Win.current == "find" then
            LayoutRail()
            Show(true)
        end
    elseif event == "GROUP_ROSTER_UPDATE" or event == "LFG_LIST_ROLE_UPDATE" or event == "PLAYER_ROLES_ASSIGNED" then
        if Win.current == "find" then
            groupQueued = true
            QueueRedraw()
        end
    end
end
